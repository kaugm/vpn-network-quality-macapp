import Foundation

/// The five metrics feeding the Network Quality Score. `nil` means "not measured yet / unknown".
public struct Metrics: Equatable, Sendable {
    /// Median RTT over the latency window.
    public var latencyMs: Double?
    /// Packet loss over the long (5 min) window.
    public var packetLossPct: Double?
    public var jitterMs: Double?
    public var uploadMbps: Double?
    public var downloadMbps: Double?
    /// 95th-percentile RTT over the latency window (spike detection).
    public var latencyP95Ms: Double?
    /// Packet loss over the short (60 s) window, so bursts aren't diluted by the 5-minute average.
    public var recentPacketLossPct: Double?

    public init(latencyMs: Double? = nil, packetLossPct: Double? = nil, jitterMs: Double? = nil,
                uploadMbps: Double? = nil, downloadMbps: Double? = nil,
                latencyP95Ms: Double? = nil, recentPacketLossPct: Double? = nil) {
        self.latencyMs = latencyMs
        self.packetLossPct = packetLossPct
        self.jitterMs = jitterMs
        self.uploadMbps = uploadMbps
        self.downloadMbps = downloadMbps
        self.latencyP95Ms = latencyP95Ms
        self.recentPacketLossPct = recentPacketLossPct
    }
}

public enum MetricKind: String, CaseIterable, Sendable {
    case latency, packetLoss, upload, jitter, download

    /// Weight in percent (sums to 100). Tuned for real-time video over a VPN: loss and jitter
    /// break calls more often than raw latency, and throughput only matters up to what a call uses.
    public var weight: Int {
        switch self {
        case .latency: return 25
        case .packetLoss: return 35
        case .jitter: return 25
        case .upload: return 10
        case .download: return 5
        }
    }

    public var title: String {
        switch self {
        case .latency: return "Latency"
        case .packetLoss: return "Packet Loss"
        case .upload: return "Upload Speed"
        case .jitter: return "Jitter"
        case .download: return "Download Speed"
        }
    }
}

public enum Grade: String, Sendable {
    // Display strings use the typographic minus sign (U+2212).
    case aPlus = "A+", a = "A", aMinus = "A−"
    case bPlus = "B+", b = "B", bMinus = "B−"
    case cPlus = "C+", c = "C", cMinus = "C−"
    case dPlus = "D+", d = "D", dMinus = "D−"
    case f = "F"

    public init(score: Int) {
        switch score {
        case 97...: self = .aPlus
        case 93...96: self = .a
        case 90...92: self = .aMinus
        case 87...89: self = .bPlus
        case 83...86: self = .b
        case 80...82: self = .bMinus
        case 77...79: self = .cPlus
        case 73...76: self = .c
        case 70...72: self = .cMinus
        case 67...69: self = .dPlus
        case 63...66: self = .d
        case 60...62: self = .dMinus
        default: self = .f
        }
    }

    public var interpretation: String {
        switch self {
        case .aPlus, .a, .aMinus: return "Excellent"
        case .bPlus: return "Very good"
        case .b, .bMinus: return "Good"
        case .cPlus, .c: return "Acceptable"
        case .cMinus: return "Marginal"
        case .dPlus, .d, .dMinus: return "Poor"
        case .f: return "Unacceptable"
        }
    }
}

/// Coarse quality band used for colouring (an app-level design decision).
public enum QualityBand: Sendable {
    case good      // >= 80 (A/B range)
    case degraded  // 70-79 (C range)
    case poor      // < 70 (D/F)

    public init(score: Int) {
        if score >= 80 { self = .good } else if score >= 70 { self = .degraded } else { self = .poor }
    }
}

public struct ScoreResult: Equatable, Sendable {
    /// Final 0-100 score after caps; nil when not enough data to score.
    public var score: Int?
    /// True when some metric (typically throughput) is still unknown and the score
    /// was computed from the remaining weights only.
    public var provisional: Bool
    /// Individual 0-100 scores for each metric that is known.
    public var metricScores: [MetricKind: Int]
    /// The cap that limited the score, if any.
    public var capReason: String?

    public init(score: Int?, provisional: Bool, metricScores: [MetricKind: Int], capReason: String?) {
        self.score = score
        self.provisional = provisional
        self.metricScores = metricScores
        self.capReason = capReason
    }

    public var grade: Grade? { score.map(Grade.init(score:)) }
}

public enum Scoring {
    // MARK: Individual metric scores (first matching threshold, best to worst)
    //
    // Thresholds target a video call (Zoom / Teams / Meet) through a VPN tunnel:
    // - Latency is round-trip; calls feel natural up to ~150 ms RTT and usable up to ~250 ms.
    // - Jitter is the mean change between consecutive RTTs; call apps buffer ~20-30 ms easily.
    // - A 1080p call sends ~3-4 Mbps and 720p ~1.5-2.5 Mbps; more bandwidth doesn't improve a call.

    public static func latencyScore(_ ms: Double) -> Int {
        switch ms {
        case ...50: return 100
        case ...100: return 90
        case ...150: return 75
        case ...200: return 55
        case ...300: return 30
        case ...400: return 10
        default: return 0
        }
    }

    /// Points taken off the latency score when latency spikes: p95 more than double the median
    /// and at least 30 ms above it (spikes cause freezes and talk-over even when the median is fine).
    public static let latencySpikePenalty = 10

    public static func latencyScore(median: Double, p95: Double?) -> Int {
        var s = latencyScore(median)
        if let p95, p95 > 2 * median, p95 - median >= 30 { s = max(0, s - latencySpikePenalty) }
        return s
    }

    /// Loss over the long (5-minute) window.
    public static func packetLossScore(_ pct: Double) -> Int {
        if pct <= 0 { return 100 }
        switch pct {
        case ...0.1: return 90
        case ...0.5: return 75
        case ...1: return 50
        case ...2: return 25
        case ...3: return 10
        default: return 0
        }
    }

    /// Loss over the short (60-second) window. Looser steps, because at one probe every 0.5 s
    /// each lost probe is ~0.8% of the window; this catches bursts the 5-minute average hides.
    public static func recentPacketLossScore(_ pct: Double) -> Int {
        switch pct {
        case ...2: return 100
        case ...5: return 75
        case ...10: return 50
        default: return 10
        }
    }

    public static func jitterScore(_ ms: Double) -> Int {
        switch ms {
        case ...10: return 100
        case ...20: return 90
        case ...30: return 75
        case ...50: return 50
        case ...75: return 25
        default: return 0
        }
    }

    public static func uploadScore(_ mbps: Double) -> Int {
        switch mbps {
        case 5...: return 100
        case 3...: return 90
        case 2...: return 75
        case 1.5...: return 50
        case 1...: return 25
        default: return 0
        }
    }

    public static func downloadScore(_ mbps: Double) -> Int {
        switch mbps {
        case 10...: return 100
        case 5...: return 90
        case 3...: return 75
        case 2...: return 50
        case 1...: return 25
        default: return 0
        }
    }

    public static func metricScores(_ m: Metrics) -> [MetricKind: Int] {
        var s: [MetricKind: Int] = [:]
        if let v = m.latencyMs { s[.latency] = latencyScore(median: v, p95: m.latencyP95Ms) }
        switch (m.packetLossPct, m.recentPacketLossPct) {
        case let (long?, recent?): s[.packetLoss] = min(packetLossScore(long), recentPacketLossScore(recent))
        case let (long?, nil): s[.packetLoss] = packetLossScore(long)
        case let (nil, recent?): s[.packetLoss] = recentPacketLossScore(recent)
        case (nil, nil): break
        }
        if let v = m.jitterMs { s[.jitter] = jitterScore(v) }
        if let v = m.uploadMbps { s[.upload] = uploadScore(v) }
        if let v = m.downloadMbps { s[.download] = downloadScore(v) }
        return s
    }

    // MARK: Weakest-link cap
    //
    // A call is only as good as its worst metric: perfect latency doesn't make up for choppy audio
    // from jitter. A weighted average alone would let one bad metric hide (e.g. 40 ms jitter with
    // everything else perfect averages to a B+). So the worst individual metric score limits the
    // overall grade band:
    //
    //   worst metric 90-100 -> no limit
    //   worst metric 75     -> at most 89 (B+, "Very good": not excellent)
    //   worst metric 50-55  -> at most 79 (C+, "Acceptable": noticeable glitches)
    //   worst metric 25-30  -> at most 72 (C-, "Marginal")
    //   worst metric 10     -> at most 66 (D, "Poor")
    //   worst metric 0      -> at most 59 (F, "Unacceptable")

    public static func weakestLinkCap(_ metricScore: Int) -> Int? {
        switch metricScore {
        case 90...: return nil
        case 75...: return 89
        case 50...: return 79
        case 25...: return 72
        case 10...: return 66
        default: return 59
        }
    }

    // MARK: Overall score

    public static func score(_ m: Metrics) -> ScoreResult {
        let scores = metricScores(m)

        // Total connectivity failure: (nearly) every probe lost, so latency/jitter can't be measured.
        let worstLoss = max(m.packetLossPct ?? 0, m.recentPacketLossPct ?? 0)
        if (m.latencyMs == nil || m.jitterMs == nil), m.packetLossPct != nil || m.recentPacketLossPct != nil,
           worstLoss >= 50 {
            return ScoreResult(score: 0, provisional: false, metricScores: scores,
                               capReason: "No replies from the measurement target")
        }

        // Latency, loss and jitter are the core of the score; without them we report "unavailable"
        // rather than penalising (missing = unknown, not zero).
        guard scores[.latency] != nil, scores[.packetLoss] != nil, scores[.jitter] != nil else {
            return ScoreResult(score: nil, provisional: true, metricScores: scores, capReason: nil)
        }

        var weighted = 0      // sum(score * weight%)
        var totalWeight = 0
        for (kind, s) in scores {
            weighted += s * kind.weight
            totalWeight += kind.weight
        }
        let provisional = totalWeight < 100
        // Round half up. Integer maths keeps 93.5 -> 94 exact.
        var final: Int
        if totalWeight == 100 {
            final = (weighted + 50) / 100
        } else {
            final = Int((Double(weighted) / Double(totalWeight)).rounded(.toNearestOrAwayFromZero))
        }

        // Weakest-link cap: the lowest metric score limits the grade (ties go to the heavier weight).
        var capReason: String?
        if let (kind, worst) = scores.min(by: { a, b in a.value != b.value ? a.value < b.value : a.key.weight > b.key.weight }),
           let limit = weakestLinkCap(worst), limit < final {
            final = limit
            capReason = "\(kind.title) limits the grade"
        }
        return ScoreResult(score: final, provisional: provisional, metricScores: scores, capReason: capReason)
    }
}

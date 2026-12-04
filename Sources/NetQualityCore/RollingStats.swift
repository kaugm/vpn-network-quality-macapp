import Foundation

/// One ICMP probe: `rttMs == nil` means the probe was lost.
public struct ProbeSample: Equatable, Sendable {
    public var date: Date
    public var rttMs: Double?
    public init(date: Date, rttMs: Double?) {
        self.date = date
        self.rttMs = rttMs
    }
}

public enum RollingStats {
    /// Median RTT of successful probes in the window.
    public static func latency(_ samples: [ProbeSample]) -> Double? {
        let rtts = samples.compactMap(\.rttMs).sorted()
        guard !rtts.isEmpty else { return nil }
        let mid = rtts.count / 2
        return rtts.count % 2 == 0 ? (rtts[mid - 1] + rtts[mid]) / 2 : rtts[mid]
    }

    /// 95th-percentile RTT of successful probes (nearest-rank); nil with fewer than 20 replies.
    public static func latencyP95(_ samples: [ProbeSample]) -> Double? {
        let rtts = samples.compactMap(\.rttMs).sorted()
        guard rtts.count >= 20 else { return nil }
        let rank = Int((0.95 * Double(rtts.count)).rounded(.up))
        return rtts[rank - 1]
    }

    /// Mean absolute difference between consecutive successful RTTs (RFC 3550-style
    /// inter-arrival variation, without the exponential smoothing).
    public static func jitter(_ samples: [ProbeSample]) -> Double? {
        let rtts = samples.compactMap(\.rttMs)
        guard rtts.count >= 2 else { return nil }
        var total = 0.0
        for i in 1..<rtts.count { total += abs(rtts[i] - rtts[i - 1]) }
        return total / Double(rtts.count - 1)
    }

    /// Percentage of lost probes in the window.
    public static func packetLoss(_ samples: [ProbeSample]) -> Double? {
        guard !samples.isEmpty else { return nil }
        let lost = samples.filter { $0.rttMs == nil }.count
        return Double(lost) / Double(samples.count) * 100
    }
}

/// Smooths the displayed score so it doesn't flap.
///
/// - The score drops only after every raw score for `degradeAfter` seconds has been below it
///   (and then drops to the best of those recent scores).
/// - The score rises only after every raw score for `recoverAfter` seconds has been above it
///   (and then rises to the worst of those recent scores).
public struct Hysteresis: Sendable {
    public var degradeAfter: TimeInterval
    public var recoverAfter: TimeInterval
    public private(set) var displayed: Int?
    private var history: [(date: Date, score: Int)] = []

    public init(degradeAfter: TimeInterval = 15, recoverAfter: TimeInterval = 30) {
        self.degradeAfter = degradeAfter
        self.recoverAfter = recoverAfter
    }

    public mutating func reset() {
        displayed = nil
        history.removeAll()
    }

    @discardableResult
    public mutating func update(raw: Int?, at now: Date = Date()) -> Int? {
        guard let raw else {
            reset()
            return nil
        }
        history.append((now, raw))
        let horizon = max(degradeAfter, recoverAfter)
        history.removeAll { now.timeIntervalSince($0.date) > horizon + 1 }

        guard let current = displayed else {
            displayed = raw
            return raw
        }

        if raw < current, let recent = window(degradeAfter, now: now), recent.allSatisfy({ $0 < current }) {
            displayed = recent.max()
        } else if raw > current, let recent = window(recoverAfter, now: now), recent.allSatisfy({ $0 > current }) {
            displayed = recent.min()
        }
        return displayed
    }

    /// Scores from the last `seconds`, or nil if history doesn't cover that span yet.
    private func window(_ seconds: TimeInterval, now: Date) -> [Int]? {
        guard let oldest = history.first, now.timeIntervalSince(oldest.date) >= seconds else { return nil }
        return history.filter { now.timeIntervalSince($0.date) <= seconds }.map(\.score)
    }
}

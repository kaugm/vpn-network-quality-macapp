import SwiftUI
import NetQualityCore

extension QualityBand {
    var color: Color {
        switch self {
        case .good: return .green
        case .degraded: return .yellow
        case .poor: return .red
        }
    }
}

/// Horizontal inset shared by the dropdown's custom views; used on both sides so margins are even.
let dropdownInset: CGFloat = 14

/// Top of the dropdown: "Network Quality" title, numeric score + grade. A native menu separator follows it.
struct ScoreHeaderView: View {
    @ObservedObject var monitor: Monitor

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            if monitor.paused {
                Text("Network Quality  ").font(.system(size: 13, weight: .bold))
                    + Text("Paused").font(.system(size: 13, weight: .semibold))
            } else if let score = monitor.displayedScore {
                let grade = Grade(score: score)
                HStack(alignment: .firstTextBaseline) {
                    Text("Network Quality  ").font(.system(size: 13, weight: .bold))
                        + Text("\(score)  ").font(.system(size: 13, weight: .semibold)).monospacedDigit()
                        + Text(grade.rawValue).foregroundColor(.secondary)
                    Spacer(minLength: 12)
                    Text(grade.interpretation).foregroundStyle(.secondary)
                }
            } else {
                Text("Network Quality  ").font(.system(size: 13, weight: .bold))
                    + Text(monitor.online ? "Measuring…" : "Offline").font(.system(size: 13, weight: .semibold))
            }
            if let note = scoreNote {
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, dropdownInset)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var scoreNote: String? {
        if monitor.paused { return "Checks paused · showing results from before" }
        if let cap = monitor.result.capReason, monitor.displayedScore == monitor.result.score { return cap }
        if monitor.displayedScore != nil, monitor.result.provisional { return "Provisional · speed not measured yet" }
        if monitor.speedTestRunning { return "Speed test running · its pings aren’t scored" }
        if monitor.speedTestDeferred { return "Speed test paused while microphone is in use" }
        return nil
    }
}

/// The five metrics and the VPN line.
struct MetricsView: View {
    @ObservedObject var monitor: Monitor

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            metricsGrid
            vpnRow
        }
        .font(.system(size: 13))
        .padding(.horizontal, dropdownInset)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Metrics

    private var metricsGrid: some View {
        let scores = monitor.result.metricScores
        let worst = Self.limitingMetric(scores)
        return Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 4) {
            ForEach(MetricKind.allCases, id: \.self) { kind in
                metricRow(kind, score: scores[kind], limiting: kind == worst)
            }
        }
    }

    /// The metric dragging the score down most: lowest individual score (ties go to the heavier weight),
    /// only flagged when it's below 90.
    private static func limitingMetric(_ scores: [MetricKind: Int]) -> MetricKind? {
        scores.filter { $0.value < 90 }
            .min { a, b in a.value != b.value ? a.value < b.value : a.key.weight > b.key.weight }?
            .key
    }

    @ViewBuilder
    private func metricRow(_ kind: MetricKind, score: Int?, limiting: Bool) -> some View {
        let dotColor: Color = score.map { QualityBand(score: $0).color } ?? Color.secondary.opacity(0.4)
        let weight: Font.Weight = limiting ? .semibold : .regular
        GridRow {
            Circle().fill(dotColor).frame(width: 6, height: 6)
            Text(kind.title).fontWeight(weight).fixedSize()
            Text(value(for: kind))
                .monospacedDigit()
                .fontWeight(weight)
                .foregroundStyle(limiting ? Color.primary : Color.secondary)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, 12)
        }
        .help(score.map { "Score \($0)/100 · weight \(kind.weight)%" } ?? "Not measured yet")
    }

    private func value(for kind: MetricKind) -> String {
        let m = monitor.metrics
        switch kind {
        case .latency: return m.latencyMs.map { "\(Int($0.rounded())) ms" } ?? "–"
        case .jitter: return m.jitterMs.map { String(format: $0 < 10 ? "%.1f ms" : "%.0f ms", $0) } ?? "–"
        case .packetLoss:
            // Show the last-minute figure when a recent burst is what's driving the loss score.
            if let recent = m.recentPacketLossPct,
               Scoring.recentPacketLossScore(recent) < (m.packetLossPct.map(Scoring.packetLossScore) ?? 100) {
                return Self.percent(recent) + " (1 min)"
            }
            return m.packetLossPct.map(Self.percent) ?? "–"
        case .upload: return m.uploadMbps.map(Self.mbps) ?? (monitor.speedTestRunning ? "testing…" : "–")
        case .download: return m.downloadMbps.map(Self.mbps) ?? (monitor.speedTestRunning ? "testing…" : "–")
        }
    }

    private static func percent(_ v: Double) -> String {
        v == 0 ? "0%" : String(format: v < 1 ? "%.2f%%" : "%.1f%%", v)
    }

    private static func mbps(_ v: Double) -> String {
        v < 10 ? String(format: "%.1f Mbps", v) : String(format: "%.0f Mbps", v)
    }

    // MARK: VPN

    private var vpnRow: some View {
        let p = Self.vpnPresentation(monitor.vpnStatus)
        return HStack(spacing: 6) {
            Image(systemName: p.symbol).font(.system(size: 15))
            Text(p.title).fixedSize()
            Spacer(minLength: 12)
            // Right-aligned, matching the metric values above.
            if let ip = p.ip { Text(ip).monospacedDigit().fixedSize() }
        }
        .foregroundStyle(.secondary)
        .help(p.detail)
    }

    /// Monochrome presentation shared by the menu bar icon and the dropdown.
    static func vpnPresentation(_ s: VPNStatus) -> (symbol: String, title: String, ip: String?, detail: String) {
        switch s {
        case .protected(let ip):
            return ("checkmark.shield", "VPN verified", ip, "Public IP matches an expected VPN exit")
        case .unprotected(let ip):
            return ("shield.slash", "Not via VPN", ip, "Public IP is not an expected VPN exit")
        case .checking:
            return ("shield", "Checking VPN…", nil, "Looking up public IP")
        case .unknown(let reason, let ip):
            return ("shield.slash", "VPN unverified", ip, reason)
        }
    }
}

/// Leak checks: one row per check, a coloured dot for the verdict and the observed value.
struct LeakCheckView: View {
    @ObservedObject var monitor: Monitor

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Leak check").font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 12)
                Text(summary).foregroundStyle(.secondary)
            }
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 4) {
                ForEach(LeakCheckKind.allCases, id: \.self) { kind in
                    row(kind, monitor.leakReport.outcomes[kind])
                }
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, dropdownInset)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var summary: String {
        let r = monitor.leakReport
        let fails = r.failures.count
        if fails > 0 { return fails == 1 ? "1 issue" : "\(fails) issues" }
        if r.outcomes.count < LeakCheckKind.allCases.count { return "Checking…" }
        let unknown = LeakCheckKind.allCases.count - r.passCount
        return unknown == 0 ? "All clear" : "\(unknown) unconfirmed"
    }

    @ViewBuilder
    private func row(_ kind: LeakCheckKind, _ outcome: LeakOutcome?) -> some View {
        let color: Color = {
            switch outcome {
            case .pass: return .green
            case .fail: return .red
            default: return Color.secondary.opacity(0.4)
            }
        }()
        let failed = outcome?.isFail == true
        GridRow {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(kind.title).fontWeight(failed ? .semibold : .regular).fixedSize()
            Text(outcome?.value ?? "–")
                .monospacedDigit()
                .fontWeight(failed ? .semibold : .regular)
                .foregroundStyle(failed ? Color.primary : Color.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .frame(maxWidth: 190, alignment: .trailing)
                .padding(.leading, 12)
        }
        .help(outcome.map { "\($0.value) · \($0.detail)" } ?? "Not checked yet")
    }
}

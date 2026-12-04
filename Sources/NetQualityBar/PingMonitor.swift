import Foundation
import NetQualityCore

/// Runs a continuous `/sbin/ping` to a target beyond the VPN and records each probe.
/// macOS ping needs no root for intervals >= 0.1 s and prints line-buffered output,
/// including "Request timeout for icmp_seq N" for lost probes.
@MainActor
final class PingMonitor {
    let target: String
    let interval: Double
    private(set) var samples: [ProbeSample] = []
    private var process: Process?
    private var bySeq: [Int: Int] = [:]   // icmp_seq -> index in samples
    private var buffer = ""
    private var restartWork: DispatchWorkItem?
    private var running = false
    /// How long probes are kept (the packet-loss window is the longest one).
    var retention: TimeInterval = 300

    init(target: String, interval: Double = 0.5) {
        self.target = target
        self.interval = interval
    }

    func start() {
        running = true
        launch()
    }

    func stop() {
        running = false
        restartWork?.cancel()
        if let p = process {
            p.terminationHandler = nil
            if p.isRunning { p.terminate() }
        }
        process = nil
    }

    /// Restart (e.g. after a network change). Keeps history unless `clear` is set.
    func restart(clear: Bool) {
        stop()
        if clear { samples.removeAll() }
        start()
    }

    func samples(within seconds: TimeInterval, now: Date = Date()) -> [ProbeSample] {
        samples.filter { now.timeIntervalSince($0.date) <= seconds }
    }

    private func launch() {
        guard running, process == nil else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/sbin/ping")
        // -n: numeric output, -W: per-reply wait (ms) before it is reported as a timeout.
        p.arguments = ["-n", "-i", String(interval), "-W", "2000", target]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        bySeq.removeAll()
        buffer = ""

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else {
                handle.readabilityHandler = nil
                return
            }
            Task { @MainActor in self?.consume(text) }
        }
        p.terminationHandler = { [weak self] _ in
            Task { @MainActor in self?.processExited() }
        }
        do {
            try p.run()
            process = p
        } catch {
            NSLog("NetQualityBar: failed to start ping: \(error)")
            scheduleRestart()
        }
    }

    private func processExited() {
        process = nil
        scheduleRestart()
    }

    private func scheduleRestart() {
        guard running else { return }
        restartWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in self?.launch() }
        }
        restartWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }

    private func consume(_ text: String) {
        buffer += text
        while let nl = buffer.firstIndex(of: "\n") {
            let line = String(buffer[..<nl])
            buffer.removeSubrange(...nl)
            handle(line: line)
        }
        prune()
    }

    private func handle(line: String) {
        let now = Date()
        if line.hasPrefix("Request timeout for icmp_seq"),
           let seq = Int(line.split(separator: " ").last ?? "") {
            if bySeq[seq] == nil {
                bySeq[seq] = samples.count
                samples.append(ProbeSample(date: now, rttMs: nil))
            }
        } else if line.contains("icmp_seq="), let seq = value(of: "icmp_seq=", in: line).flatMap(Int.init),
                  let rtt = value(of: "time=", in: line).flatMap(Double.init) {
            if let idx = bySeq[seq], idx < samples.count {
                // Late reply for a probe already counted as lost: it did arrive, just very slowly.
                if samples[idx].rttMs == nil { samples[idx].rttMs = rtt }
            } else {
                bySeq[seq] = samples.count
                samples.append(ProbeSample(date: now, rttMs: rtt))
            }
        }
    }

    private func value(of key: String, in line: String) -> String? {
        guard let r = line.range(of: key) else { return nil }
        return line[r.upperBound...].split(separator: " ").first.map(String.init)
    }

    private func prune() {
        let cutoff = Date().addingTimeInterval(-retention)
        guard let firstKeep = samples.firstIndex(where: { $0.date >= cutoff }), firstKeep > 0 else { return }
        samples.removeFirst(firstKeep)
        bySeq = bySeq.compactMapValues { $0 >= firstKeep ? $0 - firstKeep : nil }
    }
}

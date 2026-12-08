import AppKit
import Combine
import Network
import NetQualityCore

/// Central state: owns the probes, computes the score and publishes it to the UI.
@MainActor
final class Monitor: ObservableObject {
    // MARK: Settings (UserDefaults)
    enum Keys {
        static let expectedExitIPs = "expectedExitIPs"
        static let pingTarget = "pingTarget"
        static let speedTestMinutes = "speedTestIntervalMinutes"
        static let trustedResolvers = "trustedDNSResolvers"
        static let expectedTimeZone = "expectedTimeZone"
    }

    var expectedExitIPs: [String] {
        get { UserDefaults.standard.stringArray(forKey: Keys.expectedExitIPs) ?? [] }
        set {
            UserDefaults.standard.set(newValue, forKey: Keys.expectedExitIPs)
            objectWillChange.send()
            checkVPN()
        }
    }

    /// DNS resolvers (IPs/CIDRs) that are fine to see besides the VPN exit, e.g. a public resolver
    /// the router reaches through the tunnel.
    var trustedResolvers: [String] {
        get { UserDefaults.standard.stringArray(forKey: Keys.trustedResolvers) ?? [] }
        set {
            UserDefaults.standard.set(newValue, forKey: Keys.trustedResolvers)
            objectWillChange.send()
            runLeakChecks()
        }
    }

    /// The time zone the Mac should report: the VPN exit's, not where you physically are.
    var expectedTimeZone: String? {
        get { UserDefaults.standard.string(forKey: Keys.expectedTimeZone) }
        set {
            UserDefaults.standard.set(newValue, forKey: Keys.expectedTimeZone)
            objectWillChange.send()
            refreshTimeZoneCheck()
        }
    }

    private var leakSettings: LeakChecker.Settings {
        .init(expectedExits: expectedExitIPs, trustedResolvers: trustedResolvers, expectedTimeZone: expectedTimeZone)
    }

    let pingTarget = UserDefaults.standard.string(forKey: Keys.pingTarget) ?? "1.1.1.1"
    private var speedTestInterval: TimeInterval {
        let m = UserDefaults.standard.double(forKey: Keys.speedTestMinutes)
        return (m > 0 ? m : 30) * 60
    }

    // MARK: Windows & cadence
    static let latencyWindow: TimeInterval = 60   // latency + jitter
    static let lossWindow: TimeInterval = 300     // loss needs more probes to be meaningful
    static let scoreTick: TimeInterval = 5
    static let vpnCheckInterval: TimeInterval = 60
    static let timeZoneCheckInterval: TimeInterval = 3600
    static let minProbes = 10
    /// Probes this long after a speed test ends are still ignored: queues take a moment to drain,
    /// and a lost probe is only reported once ping's 2 s reply wait expires.
    static let speedTestSettle: TimeInterval = 3
    /// Scheduled speed tests wait until the microphone has been idle this long, so a test never
    /// saturates the link during a call (or in a short gap between back-to-back calls).
    static let micIdleBeforeSpeedTest: TimeInterval = 120

    // MARK: Published state
    @Published private(set) var metrics = Metrics()
    @Published private(set) var result = ScoreResult(score: nil, provisional: true, metricScores: [:], capReason: nil)
    @Published private(set) var displayedScore: Int?
    @Published private(set) var vpnStatus: VPNStatus = .checking
    @Published private(set) var leakReport = LeakReport()
    @Published private(set) var leakCheckRunning = false
    @Published private(set) var lastSpeedTest: Date?
    @Published private(set) var speedTestRunning = false
    @Published private(set) var online = true
    /// A scheduled speed test is due but waiting because a call seems to be in progress.
    @Published private(set) var speedTestDeferred = false
    /// Checks paused from the menu: no pings, lookups, leak checks or speed tests run, and the
    /// dropdown keeps the last results. Not saved: the app always starts with checks running.
    @Published private(set) var paused = false
    private var micLastActive: Date?

    private let ping: PingMonitor
    private var hysteresis = Hysteresis(degradeAfter: 15, recoverAfter: 30)
    private var timers: [Timer] = []
    private var pathMonitor = NWPathMonitor()
    private var lastPathSignature: String?
    private var nextSpeedTest = Date.distantFuture
    private var vpnTask: Task<Void, Never>?
    private var leakTask: Task<Void, Never>?
    private var links: [LinkInfo] = []
    private let notifier = Notifier()
    /// Periods when a speed test was saturating the link. Probes from these periods measure the
    /// speed test, not the connection, so they're left out of latency, jitter and loss.
    private var excludedPeriods: [(start: Date, end: Date)] = []
    private var speedTestStart: Date?
    /// Last public IPv4 and IPv6 address VPN checks saw (keyed by "is IPv6"), to notice the exit
    /// changing without a local network change.
    private var lastExitIPs: [Bool: String] = [:]

    init() {
        ping = PingMonitor(target: UserDefaults.standard.string(forKey: Keys.pingTarget) ?? "1.1.1.1")
        ping.retention = Self.lossWindow
    }

    func start() {
        ping.start()
        checkVPN()
        scheduleSpeedTest(after: 20)

        addTimer(Self.scoreTick) { $0.recompute() }
        addTimer(Self.vpnCheckInterval) { $0.checkVPN() }
        // Local leak checks (Wi-Fi, links) are cheap: catch a radio being switched on quickly.
        addTimer(10) { $0.refreshLocalLeakChecks() }
        refreshTimeZoneCheck()
        addTimer(Self.timeZoneCheckInterval) { $0.refreshTimeZoneCheck() }
        addTimer(10) { $0.speedTestTick() }

        pathMonitor.pathUpdateHandler = { [weak self] path in
            let sig = "\(path.status)|" + path.availableInterfaces.map(\.name).joined(separator: ",")
            let links = LeakChecker.links(from: path)
            Task { @MainActor in
                self?.links = links
                self?.pathChanged(online: path.status == .satisfied, signature: sig)
            }
        }
        pathMonitor.start(queue: .global(qos: .utility))

        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in if self?.paused == false { self?.networkReset() } }
        }
    }

    // MARK: Pause

    /// Stops every check until `resume()`. The last results stay on screen.
    func pause() {
        guard !paused else { return }
        paused = true
        ping.stop()
        vpnTask?.cancel()
        leakTask?.cancel()
        leakCheckRunning = false
        speedTestDeferred = false
        // A speed test already running is left to finish; nothing new is scheduled while paused.
    }

    /// Starts checking again from scratch: results from before the pause no longer describe the
    /// connection (the Mac may have moved networks or the VPN may have changed meanwhile).
    func resume() {
        guard paused else { return }
        paused = false
        networkReset()
        refreshTimeZoneCheck()
    }

    private func addTimer(_ interval: TimeInterval, _ body: @escaping (Monitor) -> Void) {
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in if let self, !self.paused { body(self) } }
        }
        t.tolerance = interval * 0.1
        RunLoop.main.add(t, forMode: .common)   // keep ticking while the menu is open
        timers.append(t)
    }

    // MARK: Network changes

    private func pathChanged(online: Bool, signature: String) {
        self.online = online
        guard signature != lastPathSignature else { return }
        let first = lastPathSignature == nil
        lastPathSignature = signature
        // While paused, resuming resets anyway.
        if !first && !paused { networkReset() }
    }

    /// Network path changed (Wi-Fi switch, VPN up/down, wake): old measurements no longer apply.
    private func networkReset() {
        vpnStatus = .checking
        // The next VPN check records the new exit IP without counting it as a change.
        lastExitIPs.removeAll()
        resetMeasurements()
        // Give the VPN a moment to settle before checking the exit IP.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.checkVPN() }
    }

    /// Drops latency, jitter, loss and throughput history and starts measuring afresh.
    private func resetMeasurements() {
        hysteresis.reset()
        ping.restart(clear: true)
        metrics = Metrics(uploadMbps: nil, downloadMbps: nil)
        lastSpeedTest = nil
        excludedPeriods.removeAll()
        recompute()
        scheduleSpeedTest(after: 30)
    }

    /// The public exit IP changed without a local network change, e.g. a VPN on the router
    /// connecting or switching servers. Probes lost during the switch-over (and the old path's
    /// throughput) don't describe the new path, so start measuring afresh.
    private func exitIPChanged(from old: String, to new: String) {
        NSLog("NetQualityBar: exit IP changed from \(old) to \(new); resetting measurements")
        resetMeasurements()
    }

    // MARK: Score

    private func recompute() {
        let now = Date()
        excludedPeriods.removeAll { now.timeIntervalSince($0.end) > Self.lossWindow + Self.speedTestSettle }
        let long = ping.samples(within: Self.lossWindow, now: now).filter { !isExcluded($0.date, now: now) }
        let short = long.filter { now.timeIntervalSince($0.date) <= Self.latencyWindow }
        var m = metrics
        if long.count >= Self.minProbes {
            m.latencyMs = RollingStats.latency(short)
            m.latencyP95Ms = RollingStats.latencyP95(short)
            m.jitterMs = RollingStats.jitter(short)
            m.packetLossPct = RollingStats.packetLoss(long)
            // Only judge the short window once it holds enough probes to mean something.
            m.recentPacketLossPct = short.count >= Self.minProbes ? RollingStats.packetLoss(short) : nil
        } else {
            m.latencyMs = nil; m.latencyP95Ms = nil; m.jitterMs = nil
            m.packetLossPct = nil; m.recentPacketLossPct = nil
        }
        metrics = m
        result = Scoring.score(m)
        displayedScore = online ? hysteresis.update(raw: result.score, at: now) : hysteresis.update(raw: nil)
    }

    private func isExcluded(_ date: Date, now: Date) -> Bool {
        if let start = speedTestStart, date >= start { return true }
        return excludedPeriods.contains { date >= $0.start && date <= $0.end.addingTimeInterval(Self.speedTestSettle) }
    }

    // MARK: VPN

    func checkVPN() {
        guard !paused else { return }
        vpnTask?.cancel()
        let expected = expectedExitIPs
        vpnTask = Task { [weak self] in
            let status = await VPNVerifier.check(expected: expected)
            guard !Task.isCancelled, let self else { return }
            if case .unprotected(let ip) = status, !self.isUnprotected(self.vpnStatus) {
                self.notifier.post(id: "vpn", title: "Not via VPN",
                                   body: "Your public IP is \(ip), which isn't an expected VPN exit.")
            }
            self.vpnStatus = status
            // A failed lookup says nothing about the exit: keep the last known IP. Compare per
            // address family: one lookup service can answer over IPv6 when the others fail.
            if let ip = Self.publicIP(of: status) {
                let v6 = ip.contains(":")
                if let previous = self.lastExitIPs[v6], previous != ip {
                    self.exitIPChanged(from: previous, to: ip)
                }
                self.lastExitIPs[v6] = ip
            }
        }
        runLeakChecks()
    }

    private func isUnprotected(_ s: VPNStatus) -> Bool {
        if case .unprotected = s { return true } else { return false }
    }

    // MARK: Leak checks

    func runLeakChecks() {
        guard !paused else { return }
        leakTask?.cancel()
        let settings = leakSettings
        let links = links
        leakCheckRunning = true
        leakTask = Task { [weak self] in
            var report = await LeakChecker.run(settings, links: links)
            guard !Task.isCancelled, let self else { return }
            // The time zone runs on its own hourly schedule: keep its latest result.
            report.outcomes[.timeZone] = self.leakReport.outcomes[.timeZone] ?? LeakChecker.timeZone(settings)
            self.leakCheckRunning = false
            self.apply(report)
        }
    }

    /// Re-evaluates the checks that need no network, keeping the latest network results.
    func refreshLocalLeakChecks() {
        guard !paused else { return }
        var report = leakReport
        for (kind, outcome) in LeakChecker.local(links: links).outcomes {
            report.outcomes[kind] = outcome
        }
        apply(report)
    }

    /// Re-evaluates the time zone check: at launch, hourly, and when the expected zone changes.
    func refreshTimeZoneCheck() {
        guard !paused else { return }
        var report = leakReport
        report.outcomes[.timeZone] = LeakChecker.timeZone(leakSettings)
        apply(report)
    }

    private func apply(_ report: LeakReport) {
        let before = Set(leakReport.failures)
        if report != leakReport { leakReport = report }
        for kind in report.failures where !before.contains(kind) {
            let outcome = report.outcomes[kind]!
            notifier.post(id: "leak.\(kind.rawValue)", title: "Possible leak: \(kind.title)",
                          body: "\(outcome.value) · \(outcome.detail)")
        }
    }

    var currentPublicIP: String? { Self.publicIP(of: vpnStatus) }

    private static func publicIP(of status: VPNStatus) -> String? {
        switch status {
        case .protected(let ip), .unprotected(let ip): return ip
        case .unknown(_, let ip): return ip
        case .checking: return nil
        }
    }

    // MARK: Throughput

    private func scheduleSpeedTest(after seconds: TimeInterval) {
        nextSpeedTest = Date().addingTimeInterval(seconds)
    }

    /// Runs a due speed test unless the microphone is (or was recently) in use.
    /// Manual "Run Speed Test" bypasses this and always runs.
    private func speedTestTick() {
        let now = Date()
        if MicActivity.isInUse() { micLastActive = now }
        guard now >= nextSpeedTest else { speedTestDeferred = false; return }
        if let last = micLastActive, now.timeIntervalSince(last) < Self.micIdleBeforeSpeedTest {
            speedTestDeferred = true
            return
        }
        speedTestDeferred = false
        runSpeedTest()
    }

    func runSpeedTest() {
        guard !speedTestRunning, !paused else { return }
        guard online else { scheduleSpeedTest(after: 60); return }
        speedTestRunning = true
        speedTestDeferred = false
        speedTestStart = Date()
        nextSpeedTest = .distantFuture
        Task { [weak self] in
            let r = await SpeedTester.run()
            guard let self else { return }
            self.speedTestRunning = false
            if let start = self.speedTestStart { self.excludedPeriods.append((start, Date())) }
            self.speedTestStart = nil
            if let r {
                self.metrics.downloadMbps = r.downloadMbps
                self.metrics.uploadMbps = r.uploadMbps
                self.lastSpeedTest = r.date
                self.scheduleSpeedTest(after: self.speedTestInterval)
            } else {
                // Retry later rather than hammering a failing connection.
                self.scheduleSpeedTest(after: 300)
            }
            self.recompute()
        }
    }
}

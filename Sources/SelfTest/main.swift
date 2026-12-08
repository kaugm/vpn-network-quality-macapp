import Foundation
import NetQualityCore

var failures = 0
var checks = 0
func expect(_ c: @autoclosure () -> Bool, _ line: Int = #line) {
    checks += 1
    if !c() { failures += 1; print("FAIL line \(line)") }
}
var tests: [(String, () -> Void)] = []

tests.append(("goodVPNCallScoresAPlus", {
    // 70 ms RTT is normal through a VPN and a call is flawless: shouldn't be marked down much.
    let r = Scoring.score(Metrics(latencyMs: 70, packetLossPct: 0, jitterMs: 8, uploadMbps: 10, downloadMbps: 50))
    expect(r.metricScores[.latency] == 90)
    expect(r.score == 98)   // 97.5 rounds up
    expect(r.grade == .aPlus)
    expect(r.capReason == nil)
    expect(!r.provisional)
}))

tests.append(("weightsSumTo100", {
    expect(MetricKind.allCases.map(\.weight).reduce(0, +) == 100)
}))

tests.append(("mixedConditionsScoreGood", {
    // 18.75 + 26.25 + 22.5 + 9 + 5 = 81.5 -> 82; worst metric 75 caps at 89 (no effect).
    let r = Scoring.score(Metrics(latencyMs: 120, packetLossPct: 0.3, jitterMs: 15, uploadMbps: 4, downloadMbps: 20))
    expect(r.score == 82)
    expect(r.grade == .bMinus)
    expect(r.capReason == nil)
}))

tests.append(("thresholdsAreInclusive", {
    expect(Scoring.latencyScore(50) == 100)
    expect(Scoring.latencyScore(50.1) == 90)
    expect(Scoring.latencyScore(150) == 75)
    expect(Scoring.latencyScore(400) == 10)
    expect(Scoring.latencyScore(401) == 0)
    expect(Scoring.packetLossScore(0) == 100)
    expect(Scoring.packetLossScore(0.1) == 90)
    expect(Scoring.packetLossScore(0.11) == 75)
    expect(Scoring.packetLossScore(3) == 10)
    expect(Scoring.packetLossScore(3.01) == 0)
    expect(Scoring.recentPacketLossScore(2) == 100)
    expect(Scoring.recentPacketLossScore(2.5) == 75)
    expect(Scoring.recentPacketLossScore(10) == 50)
    expect(Scoring.recentPacketLossScore(10.1) == 10)
    expect(Scoring.jitterScore(10) == 100)
    expect(Scoring.jitterScore(30) == 75)
    expect(Scoring.jitterScore(75) == 25)
    expect(Scoring.jitterScore(75.5) == 0)
    expect(Scoring.uploadScore(5) == 100)
    expect(Scoring.uploadScore(1.5) == 50)
    expect(Scoring.uploadScore(0.99) == 0)
    expect(Scoring.downloadScore(10) == 100)
    expect(Scoring.downloadScore(9.9) == 90)
    expect(Scoring.downloadScore(0.99) == 0)
}))

tests.append(("latencySpikesArePenalised", {
    expect(Scoring.latencyScore(median: 40, p95: 100) == 90)   // > 2x and >= 30 ms above
    expect(Scoring.latencyScore(median: 40, p95: 70) == 100)   // < 2x
    expect(Scoring.latencyScore(median: 10, p95: 25) == 100)   // 2.5x but only 15 ms above
    expect(Scoring.latencyScore(median: 40, p95: nil) == 100)
}))

tests.append(("weakestLinkLimitsGrade", {
    // 40 ms jitter, everything else perfect: weighted 87.5 -> 88 (B+) would hide choppy audio.
    let r = Scoring.score(Metrics(latencyMs: 20, packetLossPct: 0, jitterMs: 40, uploadMbps: 50, downloadMbps: 50))
    expect(r.score == 79)
    expect(r.grade == .cPlus)
    expect(r.capReason == "Jitter limits the grade")

    // Everything perfect but 4% loss -> weighted 65, capped at 59 (F).
    let lossy = Scoring.score(Metrics(latencyMs: 10, packetLossPct: 4, jitterMs: 1, uploadMbps: 50, downloadMbps: 50))
    expect(lossy.score == 59)
    expect(lossy.grade == .f)

    // Upload under 1 Mbps can't carry outgoing video.
    let slowUp = Scoring.score(Metrics(latencyMs: 10, packetLossPct: 0, jitterMs: 1, uploadMbps: 0.5, downloadMbps: 50))
    expect(slowUp.score == 59)

    // Worst metric 75 -> at most B+.
    let slowish = Scoring.score(Metrics(latencyMs: 130, packetLossPct: 0, jitterMs: 1, uploadMbps: 50, downloadMbps: 50))
    expect(slowish.score == 89)

    expect(Scoring.weakestLinkCap(90) == nil)
    expect(Scoring.weakestLinkCap(55) == 79)
    expect(Scoring.weakestLinkCap(25) == 72)
    expect(Scoring.weakestLinkCap(10) == 66)
    expect(Scoring.weakestLinkCap(0) == 59)
}))

tests.append(("recentLossBurstIsNotDiluted", {
    // 10 s at 20% loss is only ~0.67% over 5 min, but ~15% over the last minute.
    let r = Scoring.score(Metrics(latencyMs: 20, packetLossPct: 0.67, jitterMs: 3, uploadMbps: 50, downloadMbps: 50,
                                  recentPacketLossPct: 15))
    expect(r.metricScores[.packetLoss] == 10)
    expect(r.score == 66)
    expect(r.capReason == "Packet Loss limits the grade")

    // A single lost probe in the last minute (~0.8%) doesn't trigger it.
    let one = Scoring.score(Metrics(latencyMs: 20, packetLossPct: 0.1, jitterMs: 3, uploadMbps: 50, downloadMbps: 50,
                                    recentPacketLossPct: 0.8))
    expect(one.metricScores[.packetLoss] == 90)
}))

tests.append(("missingThroughputIsProvisionalNotZero", {
    let r = Scoring.score(Metrics(latencyMs: 10, packetLossPct: 0, jitterMs: 1))
    expect(r.score == 100)
    expect(r.provisional)
}))

tests.append(("missingCoreMetricIsUnavailable", {
    let r = Scoring.score(Metrics(latencyMs: 10, uploadMbps: 50, downloadMbps: 50))
    expect(r.score == nil)
}))

tests.append(("totalLossIsZero", {
    let r = Scoring.score(Metrics(packetLossPct: 100))
    expect(r.score == 0)
    // Outage in the last minute: no RTTs, 5-minute loss still low.
    let recent = Scoring.score(Metrics(packetLossPct: 20, recentPacketLossPct: 100))
    expect(recent.score == 0)
}))

tests.append(("gradeBoundaries", {
    expect(Grade(score: 97) == .aPlus)
    expect(Grade(score: 90) == .aMinus)
    expect(Grade(score: 72) == .cMinus)
    expect(Grade(score: 69) == .dPlus)
    expect(Grade(score: 66) == .d)
    expect(Grade(score: 63) == .d)
    expect(Grade(score: 60) == .dMinus)
    expect(Grade(score: 59) == .f)
    expect(Grade(score: 92).rawValue == "A\u{2212}")
}))

tests.append(("rollingStats", {
    let t = Date()
    let s = [10.0, 14, nil, 12, 20].enumerated().map { ProbeSample(date: t + Double($0.offset), rttMs: $0.element) }
    expect(RollingStats.latency(s) == 13)
    expect(RollingStats.packetLoss(s) == 20)
    // diffs: 4, 2, 8 -> mean 14/3
    expect(abs(RollingStats.jitter(s)! - 14.0 / 3.0) < 1e-9)
    expect(RollingStats.latencyP95(s) == nil)   // too few replies
    let many = (1...40).map { ProbeSample(date: t + Double($0), rttMs: Double($0)) }
    expect(RollingStats.latencyP95(many) == 38)  // nearest rank: ceil(0.95 * 40) = 38
}))

tests.append(("hysteresisDelaysChanges", {
    var h = Hysteresis(degradeAfter: 15, recoverAfter: 30)
    let t0 = Date()
    expect(h.update(raw: 90, at: t0) == 90)
    // A single dip doesn't drop the display.
    expect(h.update(raw: 60, at: t0 + 5) == 90)
    expect(h.update(raw: 90, at: t0 + 10) == 90)
    // Sustained degradation for 15 s drops it to the best recent value.
    expect(h.update(raw: 70, at: t0 + 15) == 90)
    expect(h.update(raw: 72, at: t0 + 20) == 90)
    expect(h.update(raw: 71, at: t0 + 25) == 90) // window still includes the 90 at t0+10
    expect(h.update(raw: 71, at: t0 + 30) == 72) // 15 s of 70-72 -> best of them
    // Recovery needs 30 s of consistently higher scores.
    var t = t0 + 35
    for _ in 0..<6 { expect(h.update(raw: 95, at: t) == 72); t += 5 }
    expect(h.update(raw: 95, at: t) == 95)
}))

tests.append(("ipMatching", {
    expect(IPMatcher.matches(ip: "203.0.113.7", entries: ["203.0.113.7"]))
    expect(IPMatcher.matches(ip: "198.51.100.42", entries: ["198.51.100.0/24"]))
    expect(!IPMatcher.matches(ip: "198.51.101.42", entries: ["198.51.100.0/24"]))
    expect(IPMatcher.matches(ip: "2001:db8::1", entries: ["2001:db8::/32"]))
    expect(!IPMatcher.matches(ip: "203.0.113.7", entries: ["2001:db8::/32"]))
    expect(IPMatcher.isValidEntry("10.0.0.0/8"))
    expect(!IPMatcher.isValidEntry("10.0.0.0/33"))
    expect(!IPMatcher.isValidEntry("nope"))
    expect(IPMatcher.parseList("1.2.3.4, 5.6.7.0/24\n::1") == ["1.2.3.4", "5.6.7.0/24", "::1"])
}))

tests.append(("leakIPv6", {
    let exits = ["203.0.113.7", "2001:db8::/32"]
    expect(LeakRules.ipv6(observed: nil, hasGlobalIPv6: false, expected: exits).isPass)
    if case .unknown = LeakRules.ipv6(observed: nil, hasGlobalIPv6: true, expected: exits) {} else { expect(false) }
    expect(LeakRules.ipv6(observed: "2001:db8::5", hasGlobalIPv6: true, expected: exits).isPass)
    expect(LeakRules.ipv6(observed: "3fff::1", hasGlobalIPv6: true, expected: exits).isFail)
    expect(LeakRules.isGlobalIPv6("3fff:0:1::1"))
    expect(!LeakRules.isGlobalIPv6("fe80::1"))
    expect(!LeakRules.isGlobalIPv6("fd00::1"))
    expect(!LeakRules.isGlobalIPv6("1.2.3.4"))
}))

tests.append(("leakDNS", {
    let exits = ["203.0.113.7"]
    expect(LeakRules.dns(resolvers: ["203.0.113.7"], expectedExits: exits, trustedResolvers: []).isPass)
    expect(LeakRules.dns(resolvers: ["172.70.1.2"], expectedExits: exits, trustedResolvers: ["172.64.0.0/13"]).isPass)
    let leak = LeakRules.dns(resolvers: ["203.0.113.7", "181.39.64.96"], expectedExits: exits, trustedResolvers: [])
    expect(leak.isFail)
    expect(leak.value == "181.39.64.96")
    if case .unknown = LeakRules.dns(resolvers: nil, expectedExits: exits, trustedResolvers: []) {} else { expect(false) }
    if case .unknown = LeakRules.dns(resolvers: ["1.1.1.1"], expectedExits: [], trustedResolvers: []) {} else { expect(false) }
}))

tests.append(("leakRoute", {
    let t = ["utun8"]
    expect(LeakRules.isTunnelInterface("utun8") && LeakRules.isTunnelInterface("ipsec0") && LeakRules.isTunnelInterface("ppp0"))
    expect(!LeakRules.isTunnelInterface("en0") && !LeakRules.isTunnelInterface("bridge100"))
    let full = LeakRules.route(v4: ["utun8", "utun8", "utun8"], v6: ["utun8", "utun8"], tunnels: t)
    expect(full.isPass)
    expect(full.value == "utun8")
    expect(LeakRules.route(v4: ["utun8"], v6: [], tunnels: t).isPass)        // no IPv6 route at all
    // Split tunnel: IPv6 leaves over Wi-Fi.
    let v6Leak = LeakRules.route(v4: ["utun8"], v6: ["en0"], tunnels: t)
    expect(v6Leak.isFail)
    expect(v6Leak.value == "IPv6 → en0")
    // Partial AllowedIPs: only some IPv4 destinations go into the tunnel.
    let partial = LeakRules.route(v4: ["utun8", "en0", "utun8"], v6: [], tunnels: t)
    expect(partial.isFail)
    expect(partial.value == "IPv4 → en0")
    // No tunnel on the Mac (VPN on the router, or down): can't judge from here.
    if case .unknown = LeakRules.route(v4: ["en0"], v6: [], tunnels: []) {} else { expect(false) }
    if case .unknown = LeakRules.route(v4: [], v6: [], tunnels: t) {} else { expect(false) }
}))

tests.append(("leakDNSServers", {
    let t = ["utun8"]
    let tunnel = RoutedServer(ip: "10.66.0.1", interface: "utun8")
    expect(LeakRules.dnsServers([tunnel], tunnels: t).isPass)
    let local = LeakRules.dnsServers([tunnel, RoutedServer(ip: "192.168.8.1", interface: "en0")], tunnels: t)
    expect(local.isFail)
    expect(local.value == "192.168.8.1 via en0")
    expect(LeakRules.dnsServers([RoutedServer(ip: "10.9.9.9", interface: nil)], tunnels: t).isFail)
    // A local proxy alone can't be judged here; alongside tunnel servers it's fine.
    if case .unknown = LeakRules.dnsServers([RoutedServer(ip: "127.0.0.1", interface: "lo0")], tunnels: t) {} else { expect(false) }
    expect(LeakRules.dnsServers([tunnel, RoutedServer(ip: "127.0.0.1", interface: "lo0")], tunnels: t).isPass)
    if case .unknown = LeakRules.dnsServers([], tunnels: t) {} else { expect(false) }
    if case .unknown = LeakRules.dnsServers([RoutedServer(ip: "192.168.8.1", interface: "en0")], tunnels: []) {} else { expect(false) }
}))

tests.append(("leakInterfaces", {
    let eth = LinkInfo(name: "en5", type: .wired)
    expect(LeakRules.interfaces([eth, eth]).isPass)
    expect(LeakRules.interfaces([eth, LinkInfo(name: "en0", type: .wifi)]).isFail)
    expect(LeakRules.interfaces([LinkInfo(name: "en0", type: .wifi)]).isFail)
    expect(LeakRules.interfaces([LinkInfo(name: "bridge100", type: .other)]).isFail)
    if case .unknown = LeakRules.interfaces([LinkInfo(name: "lo0", type: .loopback)]) {} else { expect(false) }
}))

tests.append(("leakLocalSettings", {
    expect(LeakRules.wifi(powerOn: true).isFail)
    expect(LeakRules.wifi(powerOn: false).isPass)
    expect(LeakRules.wifi(powerOn: nil).isPass)
    expect(LeakRules.locationServices(enabled: true).isFail)
    expect(LeakRules.locationServices(enabled: false).isPass)
    expect(LeakRules.timeZone(current: "America/Chicago", expected: "America/Chicago", autoTimeZone: false).isPass)
    expect(LeakRules.timeZone(current: "America/Chicago", expected: "America/Chicago", autoTimeZone: true).isFail)
    expect(LeakRules.timeZone(current: "America/Chicago", expected: "America/Chicago", autoTimeZone: true).value == "America/Chicago")
    expect(LeakRules.timeZone(current: "Europe/Lisbon", expected: "America/Chicago", autoTimeZone: true).isFail)
    expect(LeakRules.timeZone(current: "Europe/Lisbon", expected: nil, autoTimeZone: true).isFail)
    if case .unknown = LeakRules.timeZone(current: "America/Chicago", expected: "America/Chicago", autoTimeZone: nil) {} else { expect(false) }
    expect(LeakRules.timeZone(current: "Europe/Lisbon", expected: "America/Chicago", autoTimeZone: nil).isFail)
    if case .unknown = LeakRules.timeZone(current: "Europe/Lisbon", expected: nil, autoTimeZone: false) {} else { expect(false) }
}))

tests.append(("shieldIcon", {
    expect(ShieldIcon.state(vpnVerified: true, leakFailure: false, previous: nil) == .protected)
    expect(ShieldIcon.state(vpnVerified: true, leakFailure: true, previous: nil) == .leak)
    expect(ShieldIcon.state(vpnVerified: false, leakFailure: false, previous: .protected) == .unprotected)
    expect(ShieldIcon.state(vpnVerified: false, leakFailure: true, previous: nil) == .unprotected)
    expect(ShieldIcon.state(vpnVerified: nil, leakFailure: false, previous: nil) == .unprotected)
    expect(ShieldIcon.state(vpnVerified: nil, leakFailure: true, previous: .protected) == .protected)
}))

tests.append(("menuBarShield", {
    // Letter only (+/- live in the dropdown); a dash before the first grade.
    expect(MenuBarShield(icon: .protected, grade: .aPlus).letter == "A")
    expect(MenuBarShield(icon: .protected, grade: .bMinus).letter == "B")
    expect(MenuBarShield(icon: .protected, grade: .f).letter == "F")
    expect(MenuBarShield(icon: .protected, grade: nil).letter == "–")

    // Faded outline only when traffic isn't verified through the VPN; badge only for a leak.
    let ok = MenuBarShield(icon: .protected, grade: .a)
    expect(ok.outlineOpacity == 1 && !ok.leakBadge)
    let leak = MenuBarShield(icon: .leak, grade: .a)
    expect(leak.outlineOpacity == 1 && leak.leakBadge)
    let off = MenuBarShield(icon: .unprotected, grade: .a)
    expect(off.outlineOpacity < 1 && !off.leakBadge && !off.pauseSymbol)

    // Paused: pause symbol instead of a (stale) letter, faded outline, no badge.
    let paused = MenuBarShield(icon: .paused, grade: .a)
    expect(paused.pauseSymbol && paused.letter.isEmpty && paused.outlineOpacity < 1 && !paused.leakBadge)
    expect(!ok.pauseSymbol && !leak.pauseSymbol)
}))

tests.append(("leakReportSummary", {
    let r = LeakReport(outcomes: [
        .wifi: .fail(value: "on", detail: ""), .ipv6: .pass(value: "none", detail: ""),
        .dns: .unknown(value: "", detail: ""), .timeZone: .fail(value: "", detail: ""),
    ])
    expect(r.failures == [.wifi, .timeZone])
    expect(r.passCount == 1)
}))

for (name, t) in tests { t(); print("ran \(name)") }
print("\(checks) checks, \(failures) failures")
exit(failures == 0 ? 0 : 1)

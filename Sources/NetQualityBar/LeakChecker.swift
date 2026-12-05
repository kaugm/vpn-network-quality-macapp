import CoreLocation
import CoreWLAN
import Foundation
import Network
import NetQualityCore

/// Gathers the inputs for each leak check and applies `LeakRules`.
/// The router's kill switch can't be tested from here without taking the tunnel down; see the README.
enum LeakChecker {
    /// IPv6-only hosts: they have no A record, so a successful answer proves IPv6 reaches the internet.
    static let ipv6Services = [
        URL(string: "https://api6.ipify.org")!,
        URL(string: "https://ipv6.icanhazip.com")!,
    ]
    /// Answers with the public IP of the resolver that queried Akamai's servers on our behalf.
    static let dnsWhoamiHost = "whoami.akamai.net"
    static let autoTimeZonePlist = "/Library/Preferences/com.apple.timezone.auto.plist"

    struct Settings: Sendable {
        var expectedExits: [String]
        var trustedResolvers: [String]
        var expectedTimeZone: String?
    }

    static func run(_ s: Settings, links: [LinkInfo]) async -> LeakReport {
        async let v6 = observedIPv6()
        async let resolvers = dnsResolvers()
        async let loc = locationServicesEnabled()
        var r = local(links: links)
        r.outcomes[.ipv6] = LeakRules.ipv6(observed: await v6, hasGlobalIPv6: hasGlobalIPv6(), expected: s.expectedExits)
        r.outcomes[.dns] = LeakRules.dns(resolvers: await resolvers, expectedExits: s.expectedExits, trustedResolvers: s.trustedResolvers)
        r.outcomes[.locationServices] = LeakRules.locationServices(enabled: await loc)
        r.date = Date()
        return r
    }

    /// The cheap checks that need no network: run every 10 s and whenever the menu opens.
    static func local(links: [LinkInfo]) -> LeakReport {
        LeakReport(outcomes: [
            .interfaces: LeakRules.interfaces(links),
            .wifi: LeakRules.wifi(powerOn: wifiPowerOn()),
        ])
    }

    /// The time zone only changes when you travel, so it is checked hourly rather than with the rest.
    static func timeZone(_ s: Settings) -> LeakOutcome {
        NSTimeZone.resetSystemTimeZone()   // TimeZone.current is cached per process
        return LeakRules.timeZone(current: TimeZone.current.identifier,
                                  expected: s.expectedTimeZone,
                                  autoTimeZone: autoTimeZoneOn())
    }

    // MARK: Inputs

    static func links(from path: NWPath) -> [LinkInfo] {
        path.availableInterfaces.map { i in
            let type: LinkType
            switch i.type {
            case .wifi: type = .wifi
            case .cellular: type = .cellular
            case .wiredEthernet: type = .wired
            case .loopback: type = .loopback
            default: type = .other
            }
            return LinkInfo(name: i.name, type: type)
        }
    }

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 6
        c.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        c.urlCache = nil
        return URLSession(configuration: c)
    }()

    /// First IPv6 address any IPv6-only service reports, or nil if none answered.
    static func observedIPv6() async -> String? {
        for url in ipv6Services {
            var req = URLRequest(url: url)
            req.setValue("curl/8", forHTTPHeaderField: "User-Agent")
            if let (data, resp) = try? await session.data(for: req),
               (resp as? HTTPURLResponse)?.statusCode == 200,
               let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
               IPMatcher.bytes(text)?.count == 16 {
                return text
            }
        }
        return nil
    }

    static func hasGlobalIPv6() -> Bool {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return false }
        defer { freeifaddrs(head) }
        for p in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let sa = p.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET6) else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0,
               LeakRules.isGlobalIPv6(String(cString: host)) {
                return true
            }
        }
        return false
    }

    /// Resolves the whoami name through the system resolver (as every app would), with a timeout.
    static func dnsResolvers(timeout: TimeInterval = 6) async -> [String]? {
        await withCheckedContinuation { (cont: CheckedContinuation<[String]?, Never>) in
            let once = Once()
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout) {
                if once.claim() { cont.resume(returning: nil) }
            }
            DispatchQueue.global(qos: .utility).async {
                let result = resolve(dnsWhoamiHost)
                if once.claim() { cont.resume(returning: result) }
            }
        }
    }

    private static func resolve(_ host: String) -> [String]? {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &res) == 0, let first = res else { return nil }
        defer { freeaddrinfo(res) }
        var ips: [String] = []
        for p in sequence(first: first, next: { $0.pointee.ai_next }) {
            var buf = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(p.pointee.ai_addr, p.pointee.ai_addrlen, &buf, socklen_t(buf.count), nil, 0, NI_NUMERICHOST) == 0 {
                let ip = String(cString: buf)
                if !ips.contains(ip) { ips.append(ip) }
            }
        }
        return ips
    }

    static func wifiPowerOn() -> Bool? {
        let ifaces = CWWiFiClient.shared().interfaces() ?? []
        guard !ifaces.isEmpty else { return nil }
        return ifaces.contains { $0.powerOn() }
    }

    /// Off the main thread: this call can block and macOS warns when it runs on main.
    static func locationServicesEnabled() async -> Bool {
        await Task.detached(priority: .utility) { CLLocationManager.locationServicesEnabled() }.value
    }

    static func autoTimeZoneOn() -> Bool? {
        guard let d = NSDictionary(contentsOfFile: autoTimeZonePlist) else { return nil }
        return (d["Active"] as? NSNumber)?.boolValue
    }
}

/// Lets exactly one of two racing callbacks resume a continuation.
private final class Once: @unchecked Sendable {
    private var done = false
    private let lock = NSLock()
    func claim() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}

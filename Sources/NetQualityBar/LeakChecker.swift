import CoreLocation
import CoreWLAN
import Foundation
import Network
import SystemConfiguration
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
        let tunnels = tunnelInterfaces()
        return LeakReport(outcomes: [
            .route: LeakRules.route(v4: routeProbesV4.compactMap(routeInterface),
                                    v6: routeProbesV6.compactMap(routeInterface),
                                    tunnels: tunnels),
            .dnsServers: LeakRules.dnsServers(dnsServers().map { RoutedServer(ip: $0, interface: routeInterface($0)) },
                                              tunnels: tunnels),
            .interfaces: LeakRules.interfaces(links),
            .wifi: LeakRules.wifi(powerOn: wifiPowerOn()),
        ])
    }

    /// Internet destinations whose route is looked up (no packets are sent). They sit in different
    /// parts of the address space, because full-tunnel clients often install 0/1 + 128/1 (or ::/1 +
    /// 8000::/1) routes, and a partial AllowedIPs would cover only some of them.
    static let routeProbesV4 = ["1.1.1.1", "8.8.8.8", "208.67.222.222"]
    static let routeProbesV6 = ["2606:4700:4700::1111", "2001:4860:4860::8888"]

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

    /// The interface the kernel would send traffic to `ip` over, or nil if there's no route.
    /// Connecting a UDP socket only picks a route and a source address; it sends nothing.
    static func routeInterface(_ ip: String) -> String? {
        // A local DNS proxy (127.0.0.1, ::1) never leaves the Mac.
        if let b = IPMatcher.bytes(ip), b.count == 4 ? b[0] == 127 : b == [UInt8](repeating: 0, count: 15) + [1] {
            return "lo0"
        }
        var storage = sockaddr_storage()
        let family: Int32
        let len: socklen_t
        if let b = IPMatcher.bytes(ip), b.count == 4 {
            family = AF_INET
            len = socklen_t(MemoryLayout<sockaddr_in>.size)
            withUnsafeMutableBytes(of: &storage) { raw in
                raw.withMemoryRebound(to: sockaddr_in.self) { p in
                    p[0].sin_len = UInt8(len)
                    p[0].sin_family = sa_family_t(AF_INET)
                    p[0].sin_port = in_port_t(53).bigEndian
                    withUnsafeMutableBytes(of: &p[0].sin_addr) { $0.copyBytes(from: b) }
                }
            }
        } else if let b = IPMatcher.bytes(ip), b.count == 16 {
            family = AF_INET6
            len = socklen_t(MemoryLayout<sockaddr_in6>.size)
            withUnsafeMutableBytes(of: &storage) { raw in
                raw.withMemoryRebound(to: sockaddr_in6.self) { p in
                    p[0].sin6_len = UInt8(len)
                    p[0].sin6_family = sa_family_t(AF_INET6)
                    p[0].sin6_port = in_port_t(53).bigEndian
                    withUnsafeMutableBytes(of: &p[0].sin6_addr) { $0.copyBytes(from: b) }
                }
            }
        } else {
            return nil
        }
        let fd = socket(family, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        let connected = withUnsafePointer(to: &storage) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, len) }
        }
        guard connected == 0 else { return nil }
        var local = sockaddr_storage()
        var localLen = socklen_t(MemoryLayout<sockaddr_storage>.size)
        let named = withUnsafeMutablePointer(to: &local) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &localLen) }
        }
        guard named == 0, let source = addressBytes(of: &local) else { return nil }
        return interfaceAddresses().first { $0.bytes == source }?.name
    }

    /// Tunnel interfaces holding a routable address. macOS keeps several utun interfaces with only
    /// a link-local IPv6 address for its own services; those don't count.
    static func tunnelInterfaces() -> [String] {
        var names: [String] = []
        for a in interfaceAddresses() where LeakRules.isTunnelInterface(a.name) && !names.contains(a.name) {
            let linkLocal = a.bytes.count == 16 ? (a.bytes[0] == 0xFE && a.bytes[1] & 0xC0 == 0x80)
                                                : (a.bytes[0] == 169 && a.bytes[1] == 254)
            if !linkLocal { names.append(a.name) }
        }
        return names
    }

    /// The DNS servers the system resolver uses by default (not per-interface scoped ones).
    static func dnsServers() -> [String] {
        guard let dict = SCDynamicStoreCopyValue(nil, "State:/Network/Global/DNS" as CFString) as? [String: Any],
              let servers = dict["ServerAddresses"] as? [String] else { return [] }
        // Strip a scope suffix such as "fe80::1%en0".
        return servers.map { String($0.split(separator: "%").first ?? Substring($0)) }
    }

    private struct InterfaceAddress { var name: String; var bytes: [UInt8] }

    private static func interfaceAddresses() -> [InterfaceAddress] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(head) }
        var out: [InterfaceAddress] = []
        for p in sequence(first: first, next: { $0.pointee.ifa_next }) {
            guard let sa = p.pointee.ifa_addr, p.pointee.ifa_flags & UInt32(IFF_UP) != 0 else { continue }
            var copy = sockaddr_storage()
            withUnsafeMutableBytes(of: &copy) { dst in
                dst.copyMemory(from: UnsafeRawBufferPointer(start: sa, count: min(Int(sa.pointee.sa_len), dst.count)))
            }
            if let b = addressBytes(of: &copy) {
                out.append(InterfaceAddress(name: String(cString: p.pointee.ifa_name), bytes: b))
            }
        }
        return out
    }

    /// The raw address of an IPv4 or IPv6 socket address.
    private static func addressBytes(of s: inout sockaddr_storage) -> [UInt8]? {
        switch Int32(s.ss_family) {
        case AF_INET:
            return withUnsafeBytes(of: &s) { raw in
                withUnsafeBytes(of: raw.load(as: sockaddr_in.self).sin_addr) { Array($0) }
            }
        case AF_INET6:
            return withUnsafeBytes(of: &s) { raw in
                withUnsafeBytes(of: raw.load(as: sockaddr_in6.self).sin6_addr) { Array($0) }
            }
        default:
            return nil
        }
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

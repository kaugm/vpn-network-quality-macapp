import Foundation

/// The leak checks that run alongside VPN verification. The IPv4 exit check is the VPN row itself;
/// traffic route and DNS servers check that this Mac sends everything into its tunnel, and the rest
/// cover the ways traffic or location can escape even when IPv4 exits through the tunnel.
public enum LeakCheckKind: String, CaseIterable, Sendable {
    case route, dnsServers, ipv6, dns, interfaces, wifi, locationServices, timeZone

    public var title: String {
        switch self {
        case .route: return "Traffic route"
        case .dnsServers: return "DNS servers"
        case .ipv6: return "IPv6"
        case .dns: return "DNS resolver"
        case .interfaces: return "Network links"
        case .wifi: return "Wi-Fi"
        case .locationServices: return "Location Services"
        case .timeZone: return "Time zone"
        }
    }
}

public enum LeakOutcome: Equatable, Sendable {
    /// `value` is a short value for the dropdown; `detail` explains the verdict.
    case pass(value: String, detail: String)
    case fail(value: String, detail: String)
    /// Couldn't decide: not configured yet, or a lookup failed.
    case unknown(value: String, detail: String)

    public var value: String {
        switch self { case .pass(let v, _), .fail(let v, _), .unknown(let v, _): return v }
    }
    public var detail: String {
        switch self { case .pass(_, let d), .fail(_, let d), .unknown(_, let d): return d }
    }
    public var isFail: Bool { if case .fail = self { return true } else { return false } }
    public var isPass: Bool { if case .pass = self { return true } else { return false } }
}

/// Network interface types as reported by Network.framework, kept free of that framework so the
/// rules can be tested.
public enum LinkType: String, Sendable { case wifi, cellular, wired, loopback, other }

public struct LinkInfo: Equatable, Sendable {
    public var name: String
    public var type: LinkType
    public init(name: String, type: LinkType) { self.name = name; self.type = type }
}

/// A DNS server and the interface the kernel would send queries to it over (nil: no route).
public struct RoutedServer: Equatable, Sendable {
    public var ip: String
    public var interface: String?
    public init(ip: String, interface: String?) { self.ip = ip; self.interface = interface }
}

/// Pure decision rules for each leak check. Gathering the inputs lives in the app target.
public enum LeakRules {
    /// Interfaces VPN clients create: WireGuard and most others use utun, IKEv2/IPsec ipsec, L2TP/PPTP ppp.
    public static func isTunnelInterface(_ name: String) -> Bool {
        ["utun", "ipsec", "ppp", "tun", "wg"].contains { name.hasPrefix($0) }
    }

    /// Checks that traffic to the internet is routed into the VPN tunnel, per address family.
    /// - Parameters:
    ///   - v4, v6: the interfaces the kernel picks for a few internet destinations of that family
    ///     (several, so a tunnel that only covers part of the address space is caught); empty when
    ///     that family has no route at all.
    ///   - tunnels: tunnel interfaces on this Mac that hold a routable address.
    public static func route(v4: [String], v6: [String], tunnels: [String]) -> LeakOutcome {
        let v4 = unique(v4), v6 = unique(v6)
        guard !v4.isEmpty || !v6.isEmpty else {
            return .unknown(value: "no route", detail: "No route to the internet")
        }
        let all = unique(v4 + v6)
        guard !tunnels.isEmpty else {
            return .unknown(value: all.joined(separator: ", ") + " (no tunnel)",
                            detail: "No VPN tunnel on this Mac: traffic leaves over \(all.joined(separator: ", ")), so it's only protected if the router tunnels it")
        }
        let bypassV4 = v4.filter { !isTunnelInterface($0) }
        let bypassV6 = v6.filter { !isTunnelInterface($0) }
        if bypassV4.isEmpty && bypassV6.isEmpty {
            let detail = v6.isEmpty
                ? "IPv4 traffic is routed into the VPN tunnel; there's no IPv6 route"
                : v4.isEmpty ? "IPv6 traffic is routed into the VPN tunnel; there's no IPv4 route"
                : "IPv4 and IPv6 traffic is routed into the VPN tunnel"
            return .pass(value: all.joined(separator: ", "), detail: detail)
        }
        var parts: [String] = []
        if !bypassV4.isEmpty { parts.append("IPv4 → " + bypassV4.joined(separator: ", ")) }
        if !bypassV6.isEmpty { parts.append("IPv6 → " + bypassV6.joined(separator: ", ")) }
        let families = [bypassV4.isEmpty ? nil : "IPv4", bypassV6.isEmpty ? nil : "IPv6"].compactMap { $0 }
        return .fail(value: parts.joined(separator: ", "),
                     detail: "\(families.joined(separator: " and ")) traffic bypasses the VPN tunnel (\(tunnels.joined(separator: ", "))). Route all traffic through the tunnel (AllowedIPs = 0.0.0.0/0, ::/0) and turn off split tunnelling.")
    }

    /// Checks that the system's DNS servers are reached through the VPN tunnel. The "DNS resolver"
    /// check then shows where those queries finally come out.
    public static func dnsServers(_ servers: [RoutedServer], tunnels: [String]) -> LeakOutcome {
        guard !servers.isEmpty else {
            return .unknown(value: "none", detail: "No DNS servers configured")
        }
        let shown = servers.map(\.ip).joined(separator: ", ")
        guard !tunnels.isEmpty else {
            return .unknown(value: shown, detail: "No VPN tunnel on this Mac: DNS is only protected if the router tunnels it")
        }
        let bypass = servers.filter { s in
            guard let i = s.interface else { return true }
            return !isTunnelInterface(i) && !i.hasPrefix("lo")
        }
        if !bypass.isEmpty {
            return .fail(value: bypass.map { "\($0.ip) via \($0.interface ?? "no route")" }.joined(separator: ", "),
                         detail: "DNS queries go to a server outside the VPN tunnel, so the local network sees which sites you look up. Set the tunnel's DNS server in the VPN config.")
        }
        if servers.allSatisfy({ $0.interface?.hasPrefix("lo") == true }) {
            return .unknown(value: shown, detail: "DNS goes to a local proxy; the DNS resolver row shows where it forwards queries")
        }
        return .pass(value: shown, detail: "DNS servers are reached through the VPN tunnel")
    }

    private static func unique(_ names: [String]) -> [String] {
        var seen = Set<String>()
        return names.filter { seen.insert($0).inserted }
    }

    /// - Parameters:
    ///   - observed: the IPv6 address an IPv6-only lookup service saw, or nil if every lookup failed.
    ///   - hasGlobalIPv6: whether any local interface holds a global (2000::/3) IPv6 address.
    public static func ipv6(observed: String?, hasGlobalIPv6: Bool, expected: [String]) -> LeakOutcome {
        if let ip = observed {
            if IPMatcher.matches(ip: ip, entries: expected) {
                return .pass(value: ip, detail: "IPv6 leaves through an expected exit")
            }
            return .fail(value: ip, detail: "IPv6 traffic reaches the internet outside the VPN. Disable IPv6 on the router or carry it through the tunnel.")
        }
        if hasGlobalIPv6 {
            return .unknown(value: "unconfirmed", detail: "This Mac has a global IPv6 address, but the IPv6 lookups failed")
        }
        return .pass(value: "none", detail: "No IPv6 connectivity, so nothing can leak over IPv6")
    }

    /// - Parameter resolvers: the public IPs of the resolvers that queried the authoritative server
    ///   for us (from a "whoami" DNS name), or nil if the lookup failed.
    public static func dns(resolvers: [String]?, expectedExits: [String], trustedResolvers: [String]) -> LeakOutcome {
        guard let resolvers, !resolvers.isEmpty else {
            return .unknown(value: "unconfirmed", detail: "Couldn't identify the DNS resolver")
        }
        let allowed = expectedExits + trustedResolvers
        let shown = resolvers.joined(separator: ", ")
        if allowed.isEmpty {
            return .unknown(value: shown, detail: "Add your VPN exit IPs (or trusted resolvers) to judge the DNS resolver")
        }
        let unexpected = resolvers.filter { !IPMatcher.matches(ip: $0, entries: allowed) }
        if unexpected.isEmpty {
            return .pass(value: shown, detail: "DNS lookups come from the VPN exit or a trusted resolver")
        }
        return .fail(value: unexpected.joined(separator: ", "),
                     detail: "DNS lookups come from a resolver that isn't your VPN exit or a trusted resolver. Point the router's DNS through the tunnel.")
    }

    /// Only wired links should carry traffic: Wi-Fi or cellular means the Mac can reach the internet
    /// without going through the router.
    public static func interfaces(_ links: [LinkInfo]) -> LeakOutcome {
        var seen = Set<String>()
        let unique = links.filter { $0.type != .loopback && seen.insert($0.name).inserted }
        guard !unique.isEmpty else { return .unknown(value: "none", detail: "No active network link") }
        let bad = unique.filter { $0.type == .wifi || $0.type == .cellular }
        let shown = unique.map(\.name).joined(separator: ", ")
        if !bad.isEmpty {
            return .fail(value: bad.map { "\($0.name) (\($0.type.rawValue))" }.joined(separator: ", "),
                         detail: "Traffic can leave over a link that bypasses the router")
        }
        if unique.first?.type != .wired {
            return .fail(value: shown, detail: "The primary link isn't wired Ethernet")
        }
        return .pass(value: shown, detail: "Only wired links are active")
    }

    /// - Parameter powerOn: nil when the Mac has no Wi-Fi hardware.
    public static func wifi(powerOn: Bool?) -> LeakOutcome {
        switch powerOn {
        case .some(true): return .fail(value: "on", detail: "The Wi-Fi radio is on: the Mac can join a network or scan nearby access points")
        case .some(false): return .pass(value: "off", detail: "The Wi-Fi radio is off")
        case .none: return .pass(value: "none", detail: "No Wi-Fi hardware")
        }
    }

    public static func locationServices(enabled: Bool) -> LeakOutcome {
        enabled
            ? .fail(value: "on", detail: "Apps and websites you allow can read your physical location")
            : .pass(value: "off", detail: "Location Services are off")
    }

    /// The value shown is always the Mac's current time zone. Passes only when "Set time zone
    /// automatically" is off and the zone matches the expected one; automatic time zone always fails,
    /// because it follows your physical location.
    /// - Parameter autoTimeZone: whether "Set time zone automatically" is on; nil if unknown.
    public static func timeZone(current: String, expected: String?, autoTimeZone: Bool?) -> LeakOutcome {
        if autoTimeZone == true {
            return .fail(value: current, detail: "Automatic time zone is on, so the clock follows your physical location")
        }
        guard let expected, !expected.isEmpty else {
            return .unknown(value: current, detail: "Set the expected time zone in Leak Check Settings")
        }
        if current != expected {
            return .fail(value: current, detail: "Websites can read your time zone; expected \(expected)")
        }
        if autoTimeZone == nil {
            return .unknown(value: current, detail: "Time zone matches, but the automatic time zone setting couldn't be read")
        }
        return .pass(value: current, detail: "Set manually and matches the VPN exit's")
    }

    /// True for global unicast IPv6 (2000::/3), the only addresses that reach the internet directly.
    public static func isGlobalIPv6(_ ip: String) -> Bool {
        guard let b = IPMatcher.bytes(ip), b.count == 16 else { return false }
        return b[0] & 0xE0 == 0x20
    }
}

/// Results of one leak check pass.
public struct LeakReport: Equatable, Sendable {
    public var outcomes: [LeakCheckKind: LeakOutcome]
    public var date: Date

    public init(outcomes: [LeakCheckKind: LeakOutcome] = [:], date: Date = Date()) {
        self.outcomes = outcomes
        self.date = date
    }

    public var failures: [LeakCheckKind] { LeakCheckKind.allCases.filter { outcomes[$0]?.isFail == true } }
    public var passCount: Int { outcomes.values.filter(\.isPass).count }
}

/// The menu bar shield. VPN routing comes first: if traffic isn't verified as leaving through the
/// VPN, the shield is shown as unprotected whatever the leak checks say. Only a verified exit can show leaks.
public enum ShieldIcon: String, Sendable {
    /// Verified exit, no leak check failed.
    case protected = "shield"
    /// Verified exit, but at least one leak check failed.
    case leak = "exclamationmark.shield"
    /// Not via the VPN, VPN down, or the exit couldn't be verified.
    case unprotected = "shield.slash"
    /// Checks paused from the menu: no grade or VPN verdict is current.
    case paused = "pause"

    /// - Parameters:
    ///   - vpnVerified: true if the public IP is an expected exit, false if not (or unverifiable),
    ///     nil while a lookup is in progress.
    ///   - previous: the icon shown before, kept while a lookup is in progress so it doesn't flicker.
    public static func state(vpnVerified: Bool?, leakFailure: Bool, previous: ShieldIcon?) -> ShieldIcon {
        guard let vpnVerified else { return previous ?? .unprotected }
        guard vpnVerified else { return .unprotected }
        return leakFailure ? .leak : .protected
    }
}

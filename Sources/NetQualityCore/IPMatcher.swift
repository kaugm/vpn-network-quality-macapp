import Foundation

/// Matches an IP address against a list of expected VPN exit IPs / CIDR ranges
/// (e.g. "203.0.113.7", "198.51.100.0/24", "2001:db8::/32").
public enum IPMatcher {
    public static func parseList(_ text: String) -> [String] {
        text.split(whereSeparator: { $0 == "," || $0 == "\n" || $0 == " " || $0 == ";" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    public static func isValidEntry(_ entry: String) -> Bool {
        let parts = entry.split(separator: "/", omittingEmptySubsequences: false)
        guard let bytes = bytes(String(parts[0])) else { return false }
        if parts.count == 1 { return true }
        guard parts.count == 2, let prefix = Int(parts[1]) else { return false }
        return prefix >= 0 && prefix <= bytes.count * 8
    }

    public static func matches(ip: String, entries: [String]) -> Bool {
        entries.contains { matches(ip: ip, entry: $0) }
    }

    public static func matches(ip: String, entry: String) -> Bool {
        guard let ipBytes = bytes(ip) else { return false }
        let parts = entry.split(separator: "/", omittingEmptySubsequences: false)
        guard let netBytes = bytes(String(parts[0])), netBytes.count == ipBytes.count else { return false }
        var prefix = netBytes.count * 8
        if parts.count == 2 {
            guard let p = Int(parts[1]), p >= 0, p <= prefix else { return false }
            prefix = p
        }
        var remaining = prefix
        for i in 0..<ipBytes.count where remaining > 0 {
            let bits = min(8, remaining)
            let mask: UInt8 = bits == 8 ? 0xFF : ~(0xFF >> UInt8(bits))
            if ipBytes[i] & mask != netBytes[i] & mask { return false }
            remaining -= bits
        }
        return true
    }

    public static func bytes(_ s: String) -> [UInt8]? {
        var v4 = in_addr()
        if inet_pton(AF_INET, s, &v4) == 1 {
            return withUnsafeBytes(of: &v4) { Array($0) }
        }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, s, &v6) == 1 {
            return withUnsafeBytes(of: &v6) { Array($0) }
        }
        return nil
    }
}

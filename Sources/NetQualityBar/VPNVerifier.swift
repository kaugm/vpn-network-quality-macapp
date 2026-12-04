import Foundation
import NetQualityCore

enum VPNStatus: Equatable {
    case checking
    case protected(ip: String)
    case unprotected(ip: String)
    /// Could not confirm: no expected exit IP configured, lookups failed or disagreed.
    case unknown(reason: String, ip: String?)
}

/// Verifies VPN routing by comparing the externally observed public IP with the
/// user's configured expected VPN exit IP(s)/CIDR(s). A VPN client saying "Connected"
/// is deliberately not considered proof.
enum VPNVerifier {
    static let services = [
        URL(string: "https://api.ipify.org")!,
        URL(string: "https://checkip.amazonaws.com")!,
        URL(string: "https://icanhazip.com")!,
    ]

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 6
        c.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        c.urlCache = nil
        return URLSession(configuration: c)
    }()

    /// Asks two services; their answers must agree. Falls back to the third if one fails.
    static func publicIP() async -> (ip: String?, error: String?) {
        var answers: [String] = []
        for url in services {
            if let ip = await fetch(url) { answers.append(ip) }
            if answers.count == 2 { break }
        }
        switch answers.count {
        case 0: return (nil, "Public IP lookup failed")
        case 1: return (answers[0], nil)
        default:
            return answers[0] == answers[1] ? (answers[0], nil) : (nil, "IP lookups disagree")
        }
    }

    static func check(expected: [String]) async -> VPNStatus {
        let (ip, error) = await publicIP()
        guard let ip else { return .unknown(reason: error ?? "Lookup failed", ip: nil) }
        guard !expected.isEmpty else { return .unknown(reason: "No expected VPN exit IP set", ip: ip) }
        return IPMatcher.matches(ip: ip, entries: expected) ? .protected(ip: ip) : .unprotected(ip: ip)
    }

    private static func fetch(_ url: URL) async -> String? {
        var req = URLRequest(url: url)
        req.setValue("curl/8", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await session.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              IPMatcher.bytes(text) != nil else { return nil }
        return text
    }
}

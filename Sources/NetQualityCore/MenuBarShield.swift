import Foundation

/// What the menu bar shield shows, kept free of AppKit so it can be tested.
///
/// - Inside the shield: the letter of the network grade (`A`–`F`; the +/− and the score are in the
///   dropdown), or `–` before the first grade.
/// - The outline: fully opaque when traffic is verified as leaving through the VPN, faded when the
///   VPN is off, routing is broken or the exit can't be verified.
/// - A round `!` badge on the top-right corner when the VPN is verified but a leak check failed.
/// - While checks are paused: a faded outline with a pause symbol (two bars) in place of the letter,
///   since neither the grade nor the VPN verdict is current.
public struct MenuBarShield: Equatable, Sendable {
    public static let fadedOutlineOpacity: Double = 0.35

    public var letter: String
    public var outlineOpacity: Double
    public var leakBadge: Bool
    /// Draw a pause symbol inside the shield instead of `letter` (which is then empty).
    public var pauseSymbol: Bool

    public init(icon: ShieldIcon, grade: Grade?) {
        pauseSymbol = icon == .paused
        letter = pauseSymbol ? "" : grade.map { String($0.rawValue.prefix(1)) } ?? "–"
        outlineOpacity = icon == .unprotected || icon == .paused ? Self.fadedOutlineOpacity : 1
        leakBadge = icon == .leak
    }
}

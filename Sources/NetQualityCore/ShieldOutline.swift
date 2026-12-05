import CoreGraphics
import Foundation

/// Geometry of the menu bar shield, in an 18 × 18 point box with y pointing down.
///
/// The outline carries the network grade: an A is a solid line, and each lower letter turns a
/// further fifth of it into dots, starting at 12 o'clock and running clockwise. The +/− detail is
/// left to the dropdown. Kept free of AppKit so the layout can be tested.
public enum ShieldOutline {
    public static let size: CGFloat = 18
    public static let lineWidth: CGFloat = 1.5

    /// Share of the outline drawn as dots for a grade. With no grade yet (the first seconds after
    /// launch) the whole outline is dotted, which no real grade produces.
    public static func dottedFraction(for grade: Grade?) -> Double {
        guard let grade else { return 1 }
        switch grade.rawValue.first {
        case "A": return 0
        case "B": return 0.2
        case "C": return 0.4
        case "D": return 0.6
        default: return 0.8
        }
    }

    /// The outline as a closed polyline that starts at 12 o'clock (the top point) and runs
    /// clockwise; the last point repeats the first.
    public static let polyline: [CGPoint] = {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
        var pts = [p(9, 1.4), p(15.4, 3.9), p(15.4, 8.6)]
        pts += cubic(p(15.4, 8.6), p(15.4, 12.5), p(12.7, 15.3), p(9, 16.8))
        pts += cubic(p(9, 16.8), p(5.3, 15.3), p(2.6, 12.5), p(2.6, 8.6))
        pts += [p(2.6, 3.9), p(9, 1.4)]
        return pts
    }()

    public static let length: CGFloat = zip(polyline, polyline.dropFirst()).reduce(0) { $0 + distance($1.0, $1.1) }

    public struct Layout: Equatable, Sendable {
        /// The solid stretch, from the end of the dots back round to 12 o'clock. Empty when fully dotted.
        public var solid: [CGPoint]
        /// Centres of the dots, in clockwise order.
        public var dots: [CGPoint]
        /// True when the solid stretch is the whole outline (draw it as a closed path).
        public var solidIsClosed: Bool
    }

    /// Splits the outline for a dotted share between 0 and 1. Dots are spaced evenly and sit half a
    /// step in from each end of the dotted stretch, so none merges into the solid line.
    public static func layout(dottedFraction: Double) -> Layout {
        let f = CGFloat(min(max(dottedFraction, 0), 1))
        let dotted = f * length
        guard dotted > 0 else { return Layout(solid: polyline, dots: [], solidIsClosed: true) }

        let pitch: CGFloat = 3.15   // centre-to-centre spacing that stays readable at 16–18 pt
        let count = max(1, Int((dotted / pitch).rounded()))
        let step = dotted / CGFloat(count)
        let dots = (0..<count).map { point(at: step / 2 + CGFloat($0) * step) }
        let solid = f < 1 ? stretch(from: dotted, to: length) : []
        return Layout(solid: solid, dots: dots, solidIsClosed: false)
    }

    // MARK: Helpers

    private static func cubic(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint, steps: Int = 24) -> [CGPoint] {
        (1...steps).map { i in
            let t = CGFloat(i) / CGFloat(steps), u = 1 - t
            let x = u * u * u * a.x + 3 * u * u * t * b.x + 3 * u * t * t * c.x + t * t * t * d.x
            let y = u * u * u * a.y + 3 * u * u * t * b.y + 3 * u * t * t * c.y + t * t * t * d.y
            return CGPoint(x: x, y: y)
        }
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(b.x - a.x, b.y - a.y) }

    /// The point `d` along the outline from 12 o'clock.
    public static func point(at d: CGFloat) -> CGPoint {
        var travelled: CGFloat = 0
        for (a, b) in zip(polyline, polyline.dropFirst()) {
            let seg = distance(a, b)
            if travelled + seg >= d, seg > 0 {
                let t = (d - travelled) / seg
                return CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            }
            travelled += seg
        }
        return polyline[polyline.count - 1]
    }

    /// The part of the outline between two distances from 12 o'clock.
    private static func stretch(from start: CGFloat, to end: CGFloat) -> [CGPoint] {
        var pts = [point(at: start)]
        var travelled: CGFloat = 0
        for (a, b) in zip(polyline, polyline.dropFirst()) {
            travelled += distance(a, b)
            if travelled > start && travelled < end { pts.append(b) }
        }
        pts.append(point(at: end))
        return pts
    }
}

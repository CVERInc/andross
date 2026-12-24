import CoreGraphics
import Foundation

/// The andross mark in motion: a phone that rises through the bottom edge of a
/// Mac screen, and a notification that grows out of the top of it.
///
/// Everything is drawn from numbers, in the design system's coordinates: the
/// mark is 96 × 60, centred on the origin, y pointing down, one grid unit = 6.
/// The phone's height *is* the state of the boot, so the mark never claims more
/// than we know: it only reaches the top, and only lights up, once Android says
/// it has finished starting.
public struct LogoPose: Equatable, Sendable {
    /// Height of the phone; 0 is a blank screen, `fullDoor` is all the way up.
    public var door: Double
    /// 0 = still inside the phone, 1 = the finished notification.
    public var note: Double
    /// 0 = at rest, 1 = lit.
    public var light: Double

    public init(door: Double, note: Double, light: Double) {
        self.door = door
        self.note = note
        self.light = light
    }

    public static let atRest = LogoPose(door: LogoMotion.fullDoor, note: 1, light: 0)
    public static let lit = LogoPose(door: LogoMotion.fullDoor, note: 1, light: 1)
}

public enum LogoMotion {
    public static let size = CGSize(width: 96, height: 60)
    public static let fullDoor = 36.0
    /// Where an unfinished boot waits: half a unit short of the top.
    public static let waitingDoor = 33.0

    // MARK: Timing

    private static let recede = 0.42, sink = 0.5, pause = 0.35
    private static let finalRise = 0.35, settle = 0.12, grow = 0.7
    /// Android reports no percentage, so the phone climbs ever more slowly. This
    /// puts it most of the way up around the 16 s a cold boot takes here.
    private static let riseTimeConstant = 9.0

    /// How long `finishing` runs before the mark is lit and still.
    public static let finishDuration = finalRise + settle + grow
    /// How long `failing` runs before the screen is blank.
    public static let failDuration = sink

    /// The boot is under way and nobody knows how far along it is.
    public static func starting(after t: Double) -> LogoPose {
        if t <= 0 { return .atRest }
        if t < recede { return LogoPose(door: fullDoor, note: 1 - t / recede, light: 0) }
        if t < recede + sink {
            return LogoPose(door: fullDoor * (1 - ease((t - recede) / sink)), note: 0, light: 0)
        }
        let climbing = max(0, t - recede - sink - pause)
        return LogoPose(door: waitingDoor * (1 - exp(-climbing / riseTimeConstant)), note: 0, light: 0)
    }

    /// The phone is up: the last stretch, then light and notification together.
    public static func finishing(from start: LogoPose, after t: Double) -> LogoPose {
        if t < finalRise {
            let u = max(0, t / finalRise)
            return LogoPose(door: mix(start.door, fullDoor, ease(u)), note: start.note * (1 - u), light: 0)
        }
        let growing = (t - finalRise - settle) / grow
        if growing <= 0 { return LogoPose(door: fullDoor, note: 0, light: 0) }
        if growing >= 1 { return .lit }
        return LogoPose(door: fullDoor, note: growing, light: ease(growing))
    }

    /// The phone never came up: it sinks back out of sight.
    public static func failing(from start: LogoPose, after t: Double) -> LogoPose {
        let u = min(max(t / sink, 0), 1)
        return LogoPose(door: start.door * (1 - ease(u)), note: start.note * (1 - u), light: 0)
    }

    // MARK: Shape

    /// The Mac screen with the phone cut out of its bottom edge.
    public static func screenPath(door: Double) -> CGPath {
        let path = CGMutablePath()
        if door < 0.05 {
            addPolygon([(-48, -30, 12), (48, -30, 12), (48, 30, 12), (-48, 30, 12)], to: path)
        } else {
            // While it is barely showing, the corners shrink with it so that
            // they never overlap.
            let top = 30 - door, shoulder = min(6, door * 0.6), foot = min(3, door * 0.3)
            addPolygon([(-48, -30, 12), (48, -30, 12), (48, 30, 12), (18, 30, foot),
                        (18, top, shoulder), (-18, top, shoulder), (-18, 30, foot), (-48, 30, 12)], to: path)
        }
        return path
    }

    /// The hole the notification makes, for the phone at full height. It swells
    /// out of the phone's top edge, necks, lets go, and settles flat; the outline
    /// is traced from a smooth union of the two shapes.
    public static func notePath(_ u: Double) -> CGPath {
        let path = CGMutablePath()
        if u <= 0 { return path }
        if u >= 1 {
            addPolygon([(-18, -24, 6), (18, -24, 6), (18, -12, 6), (-18, -12, 6)], to: path)
            return path
        }

        let centre = mix(5, -18, smooth(u / 0.9))
        let ea = mix(17, 18, smooth(u)), eb = mix(10, 6, smooth((u - 0.35) / 0.55))
        let square = smooth((u - 0.5) / 0.5)
        let blend = 7 * smooth(u / 0.25) * (1 - smooth((u - 0.5) / 0.35))

        func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> Double {
            let r = 6.0, p = 3.25
            let a = abs(x) - w + r, b = abs(y) - h + r
            return pow(pow(max(a, 0), p) + pow(max(b, 0), p), 1 / p) + min(max(a, b), 0) - r
        }
        func field(_ x: Double, _ y: Double) -> Double {
            let dy = y - centre
            let phone = box(x, y - 12, 18, 18)
            let e = (x * x / (ea * ea) + dy * dy / (eb * eb)).squareRoot()
            let g = (x * x / pow(ea, 4) + dy * dy / pow(eb, 4)).squareRoot()
            let ellipse = e < 0.01 || g == 0 ? -eb : e * (e - 1) / g
            let note = mix(ellipse, box(x, dy, 18, eb), square)
            let h = blend > 0.01 ? max(blend - abs(phone - note), 0) / blend : 0
            return min(phone, note) - h * h * blend / 4
        }
        /// Half the width of the shape at this height, never wider than the phone.
        func halfWidth(_ y: Double) -> Double {
            var low = 0.0, high = 21.0
            for _ in 0..<14 {
                let mid = (low + high) / 2
                if field(mid, y) < 0 { low = mid } else { high = mid }
            }
            let soft = 3 * (1 - square) * smooth(-(y + 1) / 11)
            guard soft >= 0.01 else { return min(low, 18) }
            let h = max(soft - abs(low - 18), 0) / soft
            return min(low, 18) - h * h * soft / 4
        }
        /// Where the centre line crosses the outline between two heights.
        func crossing(outside: Double, inside: Double) -> Double {
            var out = outside, inn = inside
            for _ in 0..<12 {
                let mid = (out + inn) / 2
                if field(0, mid) < 0 { inn = mid } else { out = mid }
            }
            return inn
        }
        func close(_ half: [CGPoint]) {
            guard let first = half.first else { return }
            path.move(to: first)
            for point in half.dropFirst() { path.addLine(to: point) }
            for point in half.reversed() { path.addLine(to: CGPoint(x: -point.x, y: point.y)) }
            path.closeSubpath()
        }

        let step = 0.25
        var half: [CGPoint] = []
        for row in 0...112 {
            let y = -25 + Double(row) * step
            if field(0, y) < 0 {
                if half.isEmpty, row > 0 {
                    let top = crossing(outside: y - step, inside: y)
                    half.append(CGPoint(x: 0, y: top))
                    for i in 1..<6 {
                        let yy = top + (y - top) * Double(i * i) / 36
                        half.append(CGPoint(x: halfWidth(yy), y: yy))
                    }
                }
                half.append(CGPoint(x: halfWidth(y), y: y))
            } else if !half.isEmpty {
                let bottom = crossing(outside: y, inside: y - step)
                for i in (1..<6).reversed() {
                    let yy = bottom - (bottom - (y - step)) * Double(i * i) / 36
                    half.append(CGPoint(x: halfWidth(yy), y: yy))
                }
                half.append(CGPoint(x: 0, y: bottom))
                close(half)
                half = []
            }
        }
        close(half)
        return path
    }

    // MARK: Helpers

    /// Closed axis-aligned polygon with continuous corners. Each corner is
    /// (x, y, distance from the corner at which the curve starts).
    private static func addPolygon(_ corners: [(x: Double, y: Double, curve: Double)], to path: CGMutablePath) {
        func direction(_ a: (x: Double, y: Double, curve: Double),
                       _ b: (x: Double, y: Double, curve: Double)) -> (x: Double, y: Double) {
            let length = max(abs(b.x - a.x), abs(b.y - a.y))
            return ((b.x - a.x) / length, (b.y - a.y) / length)
        }
        for (i, corner) in corners.enumerated() {
            let into = direction(corners[(i + corners.count - 1) % corners.count], corner)
            let out = direction(corner, corners[(i + 1) % corners.count])
            let r = corner.curve / 1.52866
            func at(_ back: Double, _ ahead: Double) -> CGPoint {
                CGPoint(x: corner.x - into.x * back * r + out.x * ahead * r,
                        y: corner.y - into.y * back * r + out.y * ahead * r)
            }
            if i == 0 { path.move(to: at(1.52866, 0)) } else { path.addLine(to: at(1.52866, 0)) }
            path.addCurve(to: at(0.66993, 0.0655), control1: at(1.08849, 0), control2: at(0.86841, 0))
            path.addLine(to: at(0.63149, 0.07491))
            path.addCurve(to: at(0.07491, 0.63149), control1: at(0.37282, 0.16906), control2: at(0.16906, 0.37282))
            path.addLine(to: at(0.0655, 0.66993))
            path.addCurve(to: at(0, 1.52866), control1: at(0, 0.86841), control2: at(0, 1.08849))
        }
        path.closeSubpath()
    }

    private static func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }

    private static func smooth(_ t: Double) -> Double {
        let t = min(max(t, 0), 1)
        return t * t * (3 - 2 * t)
    }

    private static func ease(_ t: Double) -> Double {
        let t = min(max(t, 0), 1)
        return t < 0.5 ? 4 * t * t * t : 1 - pow(2 - 2 * t, 3) / 2
    }
}

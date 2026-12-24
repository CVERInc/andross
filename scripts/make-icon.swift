#!/usr/bin/env swift
// Renders the andross app icon to assets/icon-1024.png.
// Run via scripts/make-icon.sh, which also packs the .icns.
//
// The mark is a wide capital A on a 16 x 10 grid. The outline is a Mac screen;
// a phone (6 x 6) comes up through the bottom edge, and a notification (6 x 2)
// sits one unit above it. To change the shape, change the numbers below; do not
// nudge points by hand. The full spec lives in the andross design system.

import AppKit

let canvas = 1024
let center = CGFloat(canvas) / 2

// Apple icon grid: the plate is 824 centered in a 1024 canvas.
let plateSide: CGFloat = 824
let plateRadius: CGFloat = 184

// One grid unit. The mark is 16 units wide: 576, about 70% of the plate.
let unit: CGFloat = 36

// How far from each corner the curve starts, in units.
let screenCurve: CGFloat = 2
let phoneCurve: CGFloat = 1
let notificationCurve: CGFloat = 1
let footCurve: CGFloat = 0.5

// A continuous (squircle) corner of radius r starts r * 1.52866 from the corner.
let curveRatio: CGFloat = 1.52866

func rgb(_ hex: UInt32) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1)
}

let ink = rgb(0x141414)

// Lit gradient, top to bottom: nine even steps through OKLCH, so there is no
// visible band where the three brand greens meet.
let litStops: [UInt32] = [
    0x8CF6A5, 0x7CF09A, 0x6AE98E, 0x57E283, 0x3FDB78,
    0x30C96D, 0x1FB763, 0x0AA559, 0x099251,
]

/// One corner of a polygon, and the radius of its continuous curve.
struct Corner {
    let point: CGPoint
    let radius: CGFloat
}

/// Adds a closed axis-aligned polygon with continuous corners.
func addPolygon(_ corners: [Corner], to path: CGMutablePath) {
    func direction(from a: CGPoint, to b: CGPoint) -> CGVector {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let length = max(abs(dx), abs(dy))
        return CGVector(dx: dx / length, dy: dy / length)
    }

    for (index, corner) in corners.enumerated() {
        let previous = corners[(index + corners.count - 1) % corners.count].point
        let next = corners[(index + 1) % corners.count].point
        let incoming = direction(from: previous, to: corner.point)
        let outgoing = direction(from: corner.point, to: next)

        // A point `back` along the incoming edge and `ahead` along the outgoing
        // one, both in radii.
        func at(_ back: CGFloat, _ ahead: CGFloat) -> CGPoint {
            let r = corner.radius
            return CGPoint(
                x: corner.point.x - incoming.dx * back * r + outgoing.dx * ahead * r,
                y: corner.point.y - incoming.dy * back * r + outgoing.dy * ahead * r)
        }

        if index == 0 {
            path.move(to: at(1.52866, 0))
        } else {
            path.addLine(to: at(1.52866, 0))
        }
        path.addCurve(to: at(0.66993, 0.0655), control1: at(1.08849, 0), control2: at(0.86841, 0))
        path.addLine(to: at(0.63149, 0.07491))
        path.addCurve(to: at(0.07491, 0.63149), control1: at(0.37282, 0.16906), control2: at(0.16906, 0.37282))
        path.addLine(to: at(0.0655, 0.66993))
        path.addCurve(to: at(0, 1.52866), control1: at(0, 0.86841), control2: at(0, 1.08849))
    }
    path.closeSubpath()
}

/// A corner of the mark, in grid units from the center of the icon (y down).
func markCorner(_ x: CGFloat, _ y: CGFloat, curve: CGFloat) -> Corner {
    Corner(point: CGPoint(x: center + x * unit, y: center + y * unit),
           radius: curve * unit / curveRatio)
}

let plate = CGMutablePath()
let half = plateSide / 2
addPolygon([
    Corner(point: CGPoint(x: center - half, y: center - half), radius: plateRadius),
    Corner(point: CGPoint(x: center + half, y: center - half), radius: plateRadius),
    Corner(point: CGPoint(x: center + half, y: center + half), radius: plateRadius),
    Corner(point: CGPoint(x: center - half, y: center + half), radius: plateRadius),
], to: plate)

let mark = CGMutablePath()
// The screen, with the phone cut out of its bottom edge.
addPolygon([
    markCorner(-8, -5, curve: screenCurve),
    markCorner(8, -5, curve: screenCurve),
    markCorner(8, 5, curve: screenCurve),
    markCorner(3, 5, curve: footCurve),
    markCorner(3, -1, curve: phoneCurve),
    markCorner(-3, -1, curve: phoneCurve),
    markCorner(-3, 5, curve: footCurve),
    markCorner(-8, 5, curve: screenCurve),
], to: mark)
// The notification, a hole (even-odd).
addPolygon([
    markCorner(-3, -4, curve: notificationCurve),
    markCorner(3, -4, curve: notificationCurve),
    markCorner(3, -2, curve: notificationCurve),
    markCorner(-3, -2, curve: notificationCurve),
], to: mark)

// A bitmap context of exactly 1024 px, so the result does not depend on the
// scale of the display it is rendered on.
guard let sRGB = CGColorSpace(name: CGColorSpace.sRGB),
      let ctx = CGContext(data: nil, width: canvas, height: canvas,
                          bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
      let lit = CGGradient(colorsSpace: sRGB, colors: litStops.map(rgb) as CFArray, locations: nil)
else {
    fatalError("no graphics context")
}

// Work with y pointing down, like the spec.
ctx.translateBy(x: 0, y: CGFloat(canvas))
ctx.scaleBy(x: 1, y: -1)

ctx.addPath(plate)
ctx.setFillColor(ink)
ctx.fillPath()

ctx.saveGState()
ctx.addPath(mark)
ctx.clip(using: .evenOdd)
ctx.drawLinearGradient(lit,
                       start: CGPoint(x: center, y: center - 5 * unit),
                       end: CGPoint(x: center, y: center + 5 * unit),
                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
ctx.restoreGState()

guard let image = ctx.makeImage(),
      let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
else {
    fatalError("failed to encode PNG")
}

let outURL = URL(fileURLWithPath: "assets/icon-1024.png")
try FileManager.default.createDirectory(atPath: "assets", withIntermediateDirectories: true)
try png.write(to: outURL)
print("wrote \(outURL.path) (\(png.count) bytes)")

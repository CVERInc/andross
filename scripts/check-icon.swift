#!/usr/bin/env swift
// Compares two folders of icon PNGs, file by file, and fails when they show
// different pictures. CI uses it to check that the committed icon is still what
// make-icon.swift draws.
//
//   swift scripts/check-icon.swift <committed.iconset> <rendered.iconset>

import AppKit

/// Average difference per channel (0-255) that still counts as the same picture.
///
/// Tools and macOS versions shrink an image a little differently, and that shows
/// only along edges, which fill more of a small icon: so the limit is loose at
/// 16 px and tight at 1024. There it is 0.2, while making the notification half
/// a unit thinner measures 0.39.
func tolerance(side: Int) -> Double { 200 / Double(side) }

func pixels(_ url: URL) -> (size: Int, bytes: [UInt8])? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
          let sRGB = CGColorSpace(name: CGColorSpace.sRGB)
    else { return nil }
    let side = image.width
    var bytes = [UInt8](repeating: 0, count: side * side * 4)
    let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
        guard let ctx = CGContext(data: buffer.baseAddress, width: side, height: side,
                                  bitsPerComponent: 8, bytesPerRow: side * 4, space: sRGB,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return false }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        return true
    }
    return drawn ? (side, bytes) : nil
}

guard CommandLine.arguments.count == 3 else {
    print("usage: check-icon.swift <committed.iconset> <rendered.iconset>")
    exit(2)
}
let committed = URL(fileURLWithPath: CommandLine.arguments[1])
let rendered = URL(fileURLWithPath: CommandLine.arguments[2])
let names = try FileManager.default.contentsOfDirectory(atPath: rendered.path)
    .filter { $0.hasSuffix(".png") }
    .sorted()

var report: [String] = []
var failed = names.isEmpty
for name in names {
    guard let a = pixels(committed.appendingPathComponent(name)),
          let b = pixels(rendered.appendingPathComponent(name)),
          a.size == b.size
    else {
        report.append("\(name) missing or a different size")
        failed = true
        continue
    }
    var sum = 0
    for i in 0..<a.bytes.count { sum += abs(Int(a.bytes[i]) - Int(b.bytes[i])) }
    let mean = Double(sum) / Double(a.bytes.count)
    if mean > tolerance(side: a.size) { failed = true }
    report.append("\(name) \(a.size)px \(String(format: "%.2f", mean))")
}

let summary = report.joined(separator: ", ")
print("::\(failed ? "error" : "notice") title=App icon, mean difference per channel::\(summary)")
exit(failed ? 1 : 0)

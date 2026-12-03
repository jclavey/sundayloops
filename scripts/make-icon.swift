// Traces the flat gold and blue mark in branding/app-icon-mark.png as vector
// paths and builds the app icon from them. The source image is not modified.
//
//   swift scripts/make-icon.swift
//
// Writes branding/derived/app-icon-mark.svg, app-icon-1024.png and AppIcon.icns.

import AppKit
import CoreGraphics
import Foundation
import ImageIO
import simd

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : FileManager.default.currentDirectoryPath)
let source = root.appending(path: "branding/app-icon-mark.png")
let outDir = root.appending(path: "branding/derived")
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

// Mark colours sampled from the artwork, and the icon background.
let gold = SIMD3<Double>(0xCE, 0xA7, 0x53) / 255
let blue = SIMD3<Double>(0x33, 0x74, 0xB0) / 255
let iconBackground = SIMD3<Double>(0x26, 0x29, 0x2E) / 255

// MARK: - Load pixels

guard let src = CGImageSourceCreateWithURL(source as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { fatalError("Can't read \(source.path)") }
let W = image.width, H = image.height
var rgba = [UInt8](repeating: 0, count: W * H * 4)
let ctx = CGContext(data: &rgba, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
ctx.draw(image, in: CGRect(x: 0, y: 0, width: W, height: H))
func pixel(_ x: Int, _ y: Int) -> SIMD3<Double> {
    let i = (y * W + x) * 4
    return SIMD3(Double(rgba[i]), Double(rgba[i + 1]), Double(rgba[i + 2])) / 255
}

// Background: median of the border.
var border: [SIMD3<Double>] = []
for x in stride(from: 0, to: W, by: 4) { border.append(pixel(x, 0)); border.append(pixel(x, H - 1)) }
let bg = SIMD3(border.map(\.x).sorted()[border.count / 2], border.map(\.y).sorted()[border.count / 2], border.map(\.z).sorted()[border.count / 2])

// MARK: - Membership fields

/// How much of `target` (vs background) a pixel holds, 0...1, if it's nearer
/// that colour's line than the other's.
func membership(_ c: SIMD3<Double>, _ target: SIMD3<Double>, _ other: SIMD3<Double>) -> Double {
    func fit(_ t: SIMD3<Double>) -> (Double, Double) {
        let d = t - bg
        let a = max(0, min(1, ((c - bg) * d).sum() / (d * d).sum()))
        let r = c - (bg + a * d)
        return (a, (r * r).sum())
    }
    let (a, e) = fit(target), (b, f) = fit(other)
    if a < 0.08 && b < 0.08 { return 0 }
    return e <= f ? a : 0
}

var goldField = [Double](repeating: 0, count: W * H)
var blueField = goldField
var minX = W, minY = H, maxX = 0, maxY = 0
for y in 0..<H {
    for x in 0..<W {
        let c = pixel(x, y)
        let g = membership(c, gold, blue), b = membership(c, blue, gold)
        goldField[y * W + x] = g
        blueField[y * W + x] = b
        if g > 0.5 || b > 0.5 { minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y) }
    }
}
print("Mark bounds: \(minX),\(minY) – \(maxX),\(maxY) (\(maxX - minX + 1)×\(maxY - minY + 1) px)")

// MARK: - Marching squares at 0.5

typealias P = SIMD2<Double>

func contours(_ f: [Double]) -> [[P]] {
    let x0 = minX - 3, y0 = minY - 3, x1 = maxX + 3, y1 = maxY + 3
    func v(_ x: Int, _ y: Int) -> Double { (x < x0 || y < y0 || x > x1 || y > y1) ? 0 : f[y * W + x] }
    // Edge keys: horizontal edge from (x,y) to (x+1,y) = 2*(y*W+x); vertical (x,y)-(x,y+1) = +1.
    func point(_ key: Int) -> P {
        let e = key / 2, x = e % W, y = e / W
        let a = v(x, y)
        if key % 2 == 0 { let b = v(x + 1, y); return P(Double(x) + (0.5 - a) / (b - a), Double(y)) }
        let b = v(x, y + 1); return P(Double(x), Double(y) + (0.5 - a) / (b - a))
    }
    var next: [Int: Int] = [:]
    for y in (y0 - 1)...y1 {
        for x in (x0 - 1)...x1 {
            let tl = v(x, y) > 0.5, tr = v(x + 1, y) > 0.5, br = v(x + 1, y + 1) > 0.5, bl = v(x, y + 1) > 0.5
            let top = 2 * (y * W + x), bottom = 2 * ((y + 1) * W + x), left = 2 * (y * W + x) + 1, right = 2 * (y * W + x + 1) + 1
            let c = (tl ? 8 : 0) | (tr ? 4 : 0) | (br ? 2 : 0) | (bl ? 1 : 0)
            let centre = (v(x, y) + v(x + 1, y) + v(x + 1, y + 1) + v(x, y + 1)) / 4 > 0.5
            // Segments oriented with "inside" on a consistent side.
            var segs: [(Int, Int)] = []
            switch c {
            case 1: segs = [(left, bottom)]
            case 2: segs = [(bottom, right)]
            case 3: segs = [(left, right)]
            case 4: segs = [(right, top)]
            case 5: segs = centre ? [(left, top), (right, bottom)] : [(left, bottom), (right, top)]
            case 6: segs = [(bottom, top)]
            case 7: segs = [(left, top)]
            case 8: segs = [(top, left)]
            case 9: segs = [(top, bottom)]
            case 10: segs = centre ? [(top, right), (bottom, left)] : [(top, left), (bottom, right)]
            case 11: segs = [(top, right)]
            case 12: segs = [(right, left)]
            case 13: segs = [(right, bottom)]
            case 14: segs = [(bottom, left)]
            default: break
            }
            for (a, b) in segs { next[a] = b }
        }
    }
    var loops: [[P]] = []
    while let start = next.keys.first {
        var loop: [P] = []
        var k = start
        while let n = next.removeValue(forKey: k) { loop.append(point(k)); k = n }
        if loop.count > 8 { loops.append(loop) }
    }
    return loops
}

// MARK: - Smoothing and curve fitting

func area(_ l: [P]) -> Double {
    var a = 0.0
    for i in l.indices { let p = l[i], q = l[(i + 1) % l.count]; a += p.x * q.y - q.x * p.y }
    return a / 2
}

/// Resample at even spacing, smooth lightly, keep sharp tips.
func smooth(_ loop: [P], spacing: Double = 2.0) -> [P] {
    var lengths = [0.0]
    for i in 0..<loop.count { lengths.append(lengths.last! + simd_distance(loop[i], loop[(i + 1) % loop.count])) }
    let total = lengths.last!
    let n = max(8, Int(total / spacing))
    var out: [P] = []
    var j = 0
    for k in 0..<n {
        let s = total * Double(k) / Double(n)
        while lengths[j + 1] < s { j += 1 }
        let t = (s - lengths[j]) / max(lengths[j + 1] - lengths[j], 1e-9)
        out.append(loop[j] + (loop[(j + 1) % loop.count] - loop[j]) * t)
    }
    // Find sharp tips once, before smoothing, and leave them (and their
    // immediate neighbours, lightly) alone.
    let tip: [Bool] = out.indices.map { i in
        let a = out[(i + out.count - 1) % out.count], b = out[i], c = out[(i + 1) % out.count]
        return acos(max(-1, min(1, simd_dot(simd_normalize(b - a), simd_normalize(c - b))))) > 0.8
    }
    for _ in 0..<10 {
        var s = out
        for i in out.indices where !tip[i] {
            let a = out[(i + out.count - 1) % out.count], b = out[i], c = out[(i + 1) % out.count]
            s[i] = b * 0.5 + (a + c) * 0.25
        }
        out = s
    }
    return out
}

/// Closed Catmull-Rom through the points, as cubic Béziers.
func bezier(_ pts: [P]) -> [(P, P, P)] {
    pts.indices.map { i in
        let p0 = pts[(i + pts.count - 1) % pts.count], p1 = pts[i], p2 = pts[(i + 1) % pts.count], p3 = pts[(i + 2) % pts.count]
        return (p1 + (p2 - p0) / 6, p2 - (p3 - p1) / 6, p2)
    }
}

struct Shape { var color: SIMD3<Double>; var loops: [[P]] }
var shapes: [Shape] = []
for (field, color) in [(goldField, gold), (blueField, blue)] {
    let loops = contours(field).filter { abs(area($0)) > 30 }.map { smooth($0) }
    shapes.append(Shape(color: color, loops: loops))
    print("\(color == gold ? "gold" : "blue"): \(loops.count) outlines")
}

// Coordinates relative to the mark's bounding box.
let pad = 2.0
let ox = Double(minX) - pad, oy = Double(minY) - pad
let markW = Double(maxX - minX + 1) + 2 * pad, markH = Double(maxY - minY + 1) + 2 * pad

// MARK: - SVG

func hex(_ c: SIMD3<Double>) -> String {
    String(format: "#%02X%02X%02X", Int((c.x * 255).rounded()), Int((c.y * 255).rounded()), Int((c.z * 255).rounded()))
}
var svg = "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 \(Int(markW)) \(Int(markH))\">\n"
for s in shapes {
    var d = ""
    for loop in s.loops {
        let start = loop[0] - P(ox, oy)
        d += String(format: "M%.2f %.2f", start.x, start.y)
        for (c1, c2, p) in bezier(loop) {
            let a = c1 - P(ox, oy), b = c2 - P(ox, oy), e = p - P(ox, oy)
            d += String(format: "C%.2f %.2f %.2f %.2f %.2f %.2f", a.x, a.y, b.x, b.y, e.x, e.y)
        }
        d += "Z"
    }
    svg += "  <path fill=\"\(hex(s.color))\" fill-rule=\"evenodd\" d=\"\(d)\"/>\n"
}
svg += "</svg>\n"
try svg.write(to: outDir.appending(path: "app-icon-mark.svg"), atomically: true, encoding: .utf8)

// MARK: - Icon

/// macOS icon grid: an 824-unit rounded square centred in 1024, corner radius about 185.
func renderIcon(size: Int) -> CGImage {
    let s = Double(size) / 1024
    let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.interpolationQuality = .high
    c.setShouldAntialias(true)
    let square = CGRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
    c.addPath(CGPath(roundedRect: square, cornerWidth: 185 * s, cornerHeight: 185 * s, transform: nil))
    c.setFillColor(red: iconBackground.x, green: iconBackground.y, blue: iconBackground.z, alpha: 1)
    c.fillPath()
    // Mark: 640 units wide, centred. Image y runs down; CoreGraphics y runs up.
    let scale = 640 * s / markW
    let tx = 512 * s - markW * scale / 2, ty = 512 * s + markH * scale / 2
    for sh in shapes {
        let path = CGMutablePath()
        for loop in sh.loops {
            func m(_ p: P) -> CGPoint { CGPoint(x: tx + (p.x - ox) * scale, y: ty - (p.y - oy) * scale) }
            path.move(to: m(loop[0]))
            for (c1, c2, p) in bezier(loop) { path.addCurve(to: m(p), control1: m(c1), control2: m(c2)) }
            path.closeSubpath()
        }
        c.addPath(path)
        c.setFillColor(red: sh.color.x, green: sh.color.y, blue: sh.color.z, alpha: 1)
        c.fillPath(using: .evenOdd)
    }
    return c.makeImage()!
}

func writePNG(_ img: CGImage, _ url: URL) {
    let d = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(d, img, nil)
    CGImageDestinationFinalize(d)
}

writePNG(renderIcon(size: 1024), outDir.appending(path: "app-icon-1024.png"))
let iconset = FileManager.default.temporaryDirectory.appending(path: "AppIcon-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    writePNG(renderIcon(size: base), iconset.appending(path: "icon_\(base)x\(base).png"))
    writePNG(renderIcon(size: base * 2), iconset.appending(path: "icon_\(base)x\(base)@2x.png"))
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", outDir.appending(path: "AppIcon.icns").path]
try p.run()
p.waitUntilExit()
try? FileManager.default.removeItem(at: iconset)
print(p.terminationStatus == 0 ? "Wrote app-icon-mark.svg, app-icon-1024.png and AppIcon.icns to branding/derived" : "iconutil failed")

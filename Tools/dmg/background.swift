#!/usr/bin/env swift
// Draws the picture behind the icons in the disk image.
// Usage: swift background.swift <scale> <output.png>
//
// Finder writes file names in black in light mode and in white in dark mode, and
// a disk image cannot choose. The water has a brightness that both can be read on.
import AppKit

let scale = CGFloat(Double(CommandLine.arguments[1])!)
// Larger than the window, so a resized window never shows a white edge.
let size = CGSize(width: 1400, height: 900)

let left = CGPoint(x: 160, y: 196), right = CGPoint(x: 560, y: 196)
let horizon: CGFloat = 250

let raw = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
let rep = raw.retagging(with: .sRGB)!
rep.size = size
let context = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = NSGraphicsContext(cgContext: context.cgContext, flipped: true)
let cg = context.cgContext
cg.translateBy(x: 0, y: size.height)
cg.scaleBy(x: 1, y: -1)

func rgb(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}
func gradient(_ stops: [(CGFloat, CGColor)]) -> CGGradient {
    CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: stops.map(\.1) as CFArray, locations: stops.map(\.0))!
}
func fade(_ rect: CGRect, _ stops: [(CGFloat, CGColor)]) {
    cg.saveGState(); cg.clip(to: rect)
    cg.drawLinearGradient(gradient(stops), start: rect.origin, end: CGPoint(x: rect.minX, y: rect.maxY), options: [])
    cg.restoreGState()
}
func glow(_ center: CGPoint, _ radius: CGFloat, _ color: Int, _ alpha: CGFloat) {
    cg.drawRadialGradient(gradient([(0, rgb(color, alpha)), (1, rgb(color, 0))]), startCenter: center, startRadius: 0,
                          endCenter: center, endRadius: radius, options: [])
}
func text(_ string: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: CGColor, at point: CGPoint, centered: Bool = false) {
    let line = NSAttributedString(string: string, attributes: [
        .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: NSColor(cgColor: color)!])
    line.draw(at: CGPoint(x: centered ? point.x - line.size().width / 2 : point.x, y: point.y))
}

// Sky
fade(CGRect(x: 0, y: 0, width: size.width, height: horizon),
     [(0, rgb(0x0A0C11)), (0.55, rgb(0x111A2A)), (1, rgb(0x1D4470))])
cg.saveGState()
cg.clip(to: CGRect(x: 0, y: 0, width: size.width, height: horizon))
glow(CGPoint(x: 360, y: horizon + 10), 330, 0x5CB0FF, 0.42)
var seed: UInt64 = 11
func random() -> CGFloat { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return CGFloat(seed >> 40) / CGFloat(1 << 24) }
for _ in 0..<150 {
    let y = random() * 170, r = 0.35 + random() * 0.6
    cg.setFillColor(rgb(0xFFFFFF, (0.12 + random() * 0.5) * (1 - y / 200)))
    cg.fillEllipse(in: CGRect(x: random() * size.width, y: y, width: r * 2, height: r * 2))
}
cg.restoreGState()

// Water
cg.setFillColor(rgb(0x2B77BE))
cg.fill(CGRect(x: 0, y: horizon, width: size.width, height: size.height - horizon))
for _ in 0..<70 {
    let y = horizon + 6 + pow(random(), 1.6) * 230, w = 14 + random() * 60
    cg.setFillColor(rgb(0x8CC8FF, 0.05 + random() * 0.09))
    cg.fill(CGRect(x: random() * size.width, y: y, width: w, height: 1.2))
}
cg.setFillColor(rgb(0xBFE0FF, 0.55))
cg.fill(CGRect(x: 0, y: horizon - 0.5, width: size.width, height: 1))

// Bridge: the road runs from the app to the Applications folder.
let road: CGFloat = 218, start = left.x + 44, end = right.x - 44
let towers: [CGFloat] = [278, 442], top: CGFloat = 112
func cable(_ x: CGFloat) -> CGFloat {
    if x < towers[0] { let t = (x - start) / (towers[0] - start); return road + (top - road) * pow(t, 1.35) }
    if x > towers[1] { let t = (end - x) / (end - towers[1]); return road + (top - road) * pow(t, 1.35) }
    let t = (x - 360) / (towers[1] - 360); return 176 + (top - 176) * t * t
}
func stroke(_ color: CGColor, _ width: CGFloat, _ build: () -> Void) {
    cg.setStrokeColor(color); cg.setLineWidth(width); cg.setLineCap(.round); cg.beginPath(); build(); cg.strokePath()
}
stroke(rgb(0xDCEBFF, 0.34), 0.8) {
    for x in stride(from: start + 14, to: end - 8, by: 10) where !towers.contains(where: { abs($0 - x) < 5 }) {
        cg.move(to: CGPoint(x: x, y: cable(x))); cg.addLine(to: CGPoint(x: x, y: road))
    }
}
stroke(rgb(0xF6F8FB, 0.92), 2) {
    cg.move(to: CGPoint(x: start, y: road))
    for x in stride(from: start, through: end, by: 1) { cg.addLine(to: CGPoint(x: x, y: cable(x))) }
}
for x in towers {
    cg.setFillColor(rgb(0xF6F8FB))
    for dx in [-6, 3] as [CGFloat] { cg.fill(CGRect(x: x + dx, y: top - 6, width: 3, height: horizon - top + 6)) }
    for y in [top, top + 34, top + 68] { cg.fill(CGRect(x: x - 6, y: y, width: 12, height: 2.5)) }
    fade(CGRect(x: x - 6, y: horizon + 1, width: 12, height: 46), [(0, rgb(0xF6F8FB, 0.22)), (1, rgb(0xF6F8FB, 0))])
}
cg.saveGState()
cg.setShadow(offset: .zero, blur: 16 * scale, color: rgb(0x5CB0FF, 1))
stroke(rgb(0x7CC2FF), 4) { cg.move(to: CGPoint(x: start, y: road)); cg.addLine(to: CGPoint(x: end, y: road)) }
cg.restoreGState()
// Arrow heads on the road, brighter towards the folder.
for (i, x) in [336, 354, 372].enumerated() {
    stroke(rgb(0xFFFFFF, 0.45 + 0.27 * CGFloat(i)), 3.4) {
        cg.move(to: CGPoint(x: CGFloat(x), y: road - 27)); cg.addLine(to: CGPoint(x: CGFloat(x) + 8, y: road - 19))
        cg.addLine(to: CGPoint(x: CGFloat(x), y: road - 11))
    }
}

text("Drag Bridge to Applications", 25, .bold, rgb(0xFFFFFF), at: CGPoint(x: 360, y: 30), centered: true)
text("Windows games on your Mac", 13.5, .medium, rgb(0xB9CDE6), at: CGPoint(x: 360, y: 63), centered: true)

// First start
let panel = CGRect(x: 226, y: 306, width: 446, height: 142)
cg.setFillColor(rgb(0x0B1626, 0.72))
cg.addPath(CGPath(roundedRect: panel, cornerWidth: 16, cornerHeight: 16, transform: nil)); cg.fillPath()
text("macOS blocks the first start", 14.5, .semibold, rgb(0xFFFFFF), at: CGPoint(x: panel.minX + 20, y: panel.minY + 15))
for (i, step) in ["Open Bridge, then click Done", "Go to System Settings > Privacy & Security", "Scroll down and click Open Anyway"].enumerated() {
    let y = panel.minY + 47 + CGFloat(i) * 29
    cg.setFillColor(rgb(0x2480FA)); cg.fillEllipse(in: CGRect(x: panel.minX + 20, y: y, width: 20, height: 20))
    text("\(i + 1)", 11.5, .bold, rgb(0xFFFFFF), at: CGPoint(x: panel.minX + 30, y: y + 2.5), centered: true)
    text(step, 13.5, .medium, rgb(0xE6F0FC), at: CGPoint(x: panel.minX + 52, y: y + 1.5))
}
try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))

#!/usr/bin/env swift
// Generates Bridge's macOS AppIcon.icns (Obsidian Matte + Sapphire Core)
// using exact 256x256 audited vector geometry rendered via CoreGraphics + iconutil.
// Usage: swift Tools/make-icon.swift <output.icns>
import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count == 2 else {
    fputs("Usage: make-icon.swift <output.icns>\n", stderr)
    exit(1)
}
let outPath = CommandLine.arguments[1]
let tmpDir = FileManager.default.temporaryDirectory
    .appendingPathComponent("bridge-icon-\(UUID().uuidString).iconset", isDirectory: true)
try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tmpDir) }

func renderIcon(px: Int) -> Data {
    let size = CGFloat(px)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: px,
        pixelsHigh: px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext
    cg.setAllowsAntialiasing(true)
    cg.setShouldAntialias(true)

    // macOS icon safe inset (~9.7% around squircle)
    let inset = size * 0.097
    let box = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let radius = box.width * 0.225
    let squircle = CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // Outer elevation shadow
    cg.saveGState()
    cg.setShadow(
        offset: CGSize(width: 0, height: -size * 0.022),
        blur: size * 0.044,
        color: NSColor.black.withAlphaComponent(0.45).cgColor
    )
    cg.addPath(squircle)
    cg.setFillColor(CGColor(red: 0.08, green: 0.09, blue: 0.115, alpha: 1.0))
    cg.fillPath()
    cg.restoreGState()

    // Clip to squircle for Obsidian Matte surface + Keystone Link mark
    cg.saveGState()
    cg.addPath(squircle)
    cg.clip()

    let cs = CGColorSpaceCreateDeviceRGB()
    // Obsidian Matte gradient (#272b34 -> #14171d -> #0c0e12)
    let bgColors = [
        CGColor(red: 0.153, green: 0.169, blue: 0.204, alpha: 1.0),
        CGColor(red: 0.078, green: 0.090, blue: 0.114, alpha: 1.0),
        CGColor(red: 0.047, green: 0.055, blue: 0.071, alpha: 1.0),
    ] as CFArray
    let bgGrad = CGGradient(colorsSpace: cs, colors: bgColors, locations: [0.0, 0.55, 1.0])!
    cg.drawLinearGradient(
        bgGrad,
        start: CGPoint(x: box.minX + box.width * 0.18, y: box.maxY),
        end: CGPoint(x: box.maxX - box.width * 0.18, y: box.minY),
        options: []
    )

    // Subtle ambient top-center sheen (recessed studio lighting, never neon)
    let sheenColors = [
        CGColor(red: 0.30, green: 0.62, blue: 1.0, alpha: 0.10),
        CGColor(red: 0.30, green: 0.62, blue: 1.0, alpha: 0.0),
    ] as CFArray
    let sheenGrad = CGGradient(colorsSpace: cs, colors: sheenColors, locations: [0.0, 1.0])!
    cg.drawRadialGradient(
        sheenGrad,
        startCenter: CGPoint(x: box.midX, y: box.midY),
        startRadius: 0,
        endCenter: CGPoint(x: box.midX, y: box.midY),
        endRadius: box.width * 0.52,
        options: []
    )

    // Map 256x256 SVG coordinates cleanly to 62% of the squircle box, optically centered.
    // Note: CoreGraphics Y grows upward; SVG Y grows downward.
    let markSize = box.width * 0.63
    let originX = box.midX - markSize * 0.5
    let originY = box.midY - markSize * 0.5
    let scale = markSize / 256.0
    func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: originX + x * scale, y: originY + (256.0 - y) * scale)
    }

    // Soft grounding drop shadow behind mark
    cg.saveGState()
    cg.setShadow(
        offset: CGSize(width: 0, height: -size * 0.012),
        blur: size * 0.028,
        color: NSColor.black.withAlphaComponent(0.36).cgColor
    )

    // Top-left -> top-right interlocking clasp (white #F6F8FB)
    let arm1 = CGMutablePath()
    arm1.move(to: pt(32, 76))
    arm1.addLine(to: pt(76, 32))
    arm1.addLine(to: pt(196, 32))
    arm1.addLine(to: pt(152, 76))
    arm1.addLine(to: pt(76, 76))
    arm1.addLine(to: pt(76, 164))
    arm1.addLine(to: pt(32, 208))
    arm1.closeSubpath()

    // Bottom-right -> bottom-left interlocking clasp (exact 180-deg mirror, white #F6F8FB)
    let arm2 = CGMutablePath()
    arm2.move(to: pt(224, 180))
    arm2.addLine(to: pt(180, 224))
    arm2.addLine(to: pt(60, 224))
    arm2.addLine(to: pt(104, 180))
    arm2.addLine(to: pt(180, 180))
    arm2.addLine(to: pt(180, 92))
    arm2.addLine(to: pt(224, 48))
    arm2.closeSubpath()

    cg.addPath(arm1)
    cg.addPath(arm2)
    cg.setFillColor(CGColor(red: 0.965, green: 0.973, blue: 0.984, alpha: 1.0))
    cg.fillPath()

    // Central 45-deg Sapphire Keystone Diamond (#4AA3FF -> #2C84FF crisp faceted depth)
    let diamond = CGMutablePath()
    diamond.move(to: pt(128, 92))
    diamond.addLine(to: pt(164, 128))
    diamond.addLine(to: pt(128, 164))
    diamond.addLine(to: pt(92, 128))
    diamond.closeSubpath()

    cg.saveGState()
    cg.addPath(diamond)
    cg.clip()
    let keyColors = [
        CGColor(red: 0.36, green: 0.69, blue: 1.0, alpha: 1.0),
        CGColor(red: 0.14, green: 0.50, blue: 0.98, alpha: 1.0),
    ] as CFArray
    let keyGrad = CGGradient(colorsSpace: cs, colors: keyColors, locations: [0.0, 1.0])!
    cg.drawLinearGradient(keyGrad, start: pt(128, 92), end: pt(128, 164), options: [])
    cg.restoreGState()

    cg.restoreGState()

    // Crisp inner hairline rim for macOS icon polish
    cg.addPath(squircle)
    cg.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.16))
    cg.setLineWidth(max(1.0, size * 0.008))
    cg.strokePath()

    cg.restoreGState()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let sizes: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024),
]

for (name, px) in sizes {
    try renderIcon(px: px).write(to: tmpDir.appendingPathComponent(name))
}

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", tmpDir.path, "-o", outPath]
try proc.run()
proc.waitUntilExit()
guard proc.terminationStatus == 0 else {
    fputs("iconutil failed with status \(proc.terminationStatus)\n", stderr)
    exit(proc.terminationStatus)
}
print("Generated \(outPath)")

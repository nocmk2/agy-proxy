import AppKit
import CoreGraphics
import Foundation

// Renders a crisp, original macOS app icon for AGY Proxy (exact pixel dimensions for .iconset).
guard CommandLine.arguments.count == 2 else {
    fputs("Usage: make-icon.swift <output-dir-for-iconset>\n", stderr)
    exit(2)
}

let iconsetDir = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)

func renderIconPNG(pixels: Int, to url: URL) throws {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixels,
        pixelsHigh: pixels,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        throw NSError(domain: "make-icon", code: 1, userInfo: [NSLocalizedDescriptionKey: "Bitmap allocation failed"])
    }
    rep.size = NSSize(width: pixels, height: pixels)

    NSGraphicsContext.saveGraphicsState()
    guard let gfx = NSGraphicsContext(bitmapImageRep: rep) else {
        NSGraphicsContext.restoreGraphicsState()
        throw NSError(domain: "make-icon", code: 2, userInfo: [NSLocalizedDescriptionKey: "GraphicsContext failed"])
    }
    NSGraphicsContext.current = gfx
    let ctx = gfx.cgContext
    ctx.interpolationQuality = .high
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    let s = CGFloat(pixels)
    let inset = s * 0.09765625
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = rect.width * 0.225
    let bgPath = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // 1. Drop shadow + squircle base
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.014), blur: s * 0.028, color: NSColor.black.withAlphaComponent(0.32).cgColor)
    ctx.addPath(bgPath)
    ctx.setFillColor(NSColor(calibratedRed: 0.07, green: 0.11, blue: 0.20, alpha: 1.0).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // 2. Midnight-indigo to slate-cyan gradient inside squircle
    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let colors = [
        NSColor(calibratedRed: 0.06, green: 0.10, blue: 0.21, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.09, green: 0.22, blue: 0.39, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.11, green: 0.39, blue: 0.56, alpha: 1.0).cgColor,
    ] as CFArray
    if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 0.55, 1.0]) {
        ctx.drawLinearGradient(
            gradient,
            start: CGPoint(x: rect.minX, y: rect.minY),
            end: CGPoint(x: rect.maxX, y: rect.maxY),
            options: []
        )
    }

    let glowColors = [
        NSColor(calibratedRed: 0.35, green: 0.85, blue: 1.0, alpha: 0.26).cgColor,
        NSColor(calibratedRed: 0.35, green: 0.85, blue: 1.0, alpha: 0.0).cgColor,
    ] as CFArray
    if let glow = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0]) {
        let glowCenter = CGPoint(x: rect.maxX - rect.width * 0.22, y: rect.maxY - rect.height * 0.18)
        ctx.drawRadialGradient(
            glow,
            startCenter: glowCenter,
            startRadius: 0,
            endCenter: glowCenter,
            endRadius: rect.width * 0.65,
            options: []
        )
    }

    ctx.addPath(bgPath)
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.16).cgColor)
    ctx.setLineWidth(max(1.0, s * 0.008))
    ctx.strokePath()

    // 3. Concentric tunnel rings
    let center = CGPoint(x: rect.midX, y: rect.midY)
    for (scale, alpha) in [(0.35, 0.12), (0.26, 0.18)] as [(CGFloat, CGFloat)] {
        let r = rect.width * scale
        ctx.setStrokeColor(NSColor(calibratedRed: 0.65, green: 0.92, blue: 1.0, alpha: alpha).cgColor)
        ctx.setLineWidth(max(1.0, s * 0.012))
        ctx.strokeEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
    }

    // 4. Two-tone bolt.shield.fill emblem
    let boltColor = NSColor(calibratedRed: 0.07, green: 0.24, blue: 0.43, alpha: 1.0)
    let symbolPointSize = rect.width * 0.48
    let symConfig = NSImage.SymbolConfiguration(pointSize: symbolPointSize, weight: .semibold)
        .applying(.init(paletteColors: [boltColor, .white]))
    if let symbol = NSImage(systemSymbolName: "bolt.shield.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(symConfig)
    {
        let symSize = symbol.size
        let drawRect = CGRect(
            x: center.x - symSize.width / 2,
            y: center.y - symSize.height / 2,
            width: symSize.width,
            height: symSize.height
        )
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.024, color: NSColor.black.withAlphaComponent(0.30).cgColor)
        symbol.draw(in: drawRect)
        ctx.restoreGState()
    }

    ctx.restoreGState()
    NSGraphicsContext.restoreGraphicsState()

    guard let png = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "make-icon", code: 3, userInfo: [NSLocalizedDescriptionKey: "PNG encoding failed"])
    }
    try png.write(to: url)
}

let specs: [(String, Int)] = [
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

for (filename, px) in specs {
    try renderIconPNG(pixels: px, to: iconsetDir.appendingPathComponent(filename))
}

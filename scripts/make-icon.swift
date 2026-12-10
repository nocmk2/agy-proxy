import AppKit
import CoreGraphics
import Foundation

// Renders a studio-grade modern macOS liquid-glass app icon for AGY Proxy:
// Seamless Apple continuous squircle + deep obsidian/aurora backdrop +
// seamless 3D frosted-glass portal ring with a luminous cyan-white tunnel beam
// threading through it (seamless over/under depth + contact shadow on beam).

guard CommandLine.arguments.count == 2 else {
    fputs("Usage: make-icon.swift <output-dir-for-iconset>\n", stderr)
    exit(2)
}

let iconsetDir = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)

func makeContinuousSquircle(in rect: CGRect) -> CGPath {
    let r = rect.width * 0.225
    let path = CGMutablePath()
    let minX = rect.minX, midX = rect.midX, maxX = rect.maxX
    let minY = rect.minY, maxY = rect.maxY
    let k = r * 1.28

    path.move(to: CGPoint(x: midX, y: maxY))
    path.addLine(to: CGPoint(x: maxX - k, y: maxY))
    path.addCurve(
        to: CGPoint(x: maxX, y: maxY - k),
        control1: CGPoint(x: maxX - r * 0.36, y: maxY),
        control2: CGPoint(x: maxX, y: maxY - r * 0.36)
    )
    path.addLine(to: CGPoint(x: maxX, y: minY + k))
    path.addCurve(
        to: CGPoint(x: maxX - k, y: minY),
        control1: CGPoint(x: maxX, y: minY + r * 0.36),
        control2: CGPoint(x: maxX - r * 0.36, y: minY)
    )
    path.addLine(to: CGPoint(x: minX + k, y: minY))
    path.addCurve(
        to: CGPoint(x: minX, y: minY + k),
        control1: CGPoint(x: minX + r * 0.36, y: minY),
        control2: CGPoint(x: minX, y: minY + r * 0.36)
    )
    path.addLine(to: CGPoint(x: minX, y: maxY - k))
    path.addCurve(
        to: CGPoint(x: minX + k, y: maxY),
        control1: CGPoint(x: minX, y: maxY - r * 0.36),
        control2: CGPoint(x: minX + r * 0.36, y: maxY)
    )
    path.closeSubpath()
    return path
}

func makeTiltedEllipse(
    center: CGPoint,
    rx: CGFloat,
    ry: CGFloat,
    tiltRadians: CGFloat,
    steps: Int = 180
) -> CGPath {
    let path = CGMutablePath()
    let cosT = cos(tiltRadians)
    let sinT = sin(tiltRadians)

    for i in 0..<steps {
        let theta = (CGFloat(i) / CGFloat(steps)) * .pi * 2
        let lx = rx * cos(theta)
        let ly = ry * sin(theta)
        let px = center.x + lx * cosT - ly * sinT
        let py = center.y + lx * sinT + ly * cosT
        if i == 0 {
            path.move(to: CGPoint(x: px, y: py))
        } else {
            path.addLine(to: CGPoint(x: px, y: py))
        }
    }
    path.closeSubpath()
    return path
}

func fillGradient(
    ctx: CGContext,
    path: CGPath,
    colors: [CGColor],
    locations: [CGFloat],
    start: CGPoint,
    end: CGPoint
) {
    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()
    let cs = CGColorSpaceCreateDeviceRGB()
    if let grad = CGGradient(colorsSpace: cs, colors: colors as CFArray, locations: locations) {
        ctx.drawLinearGradient(grad, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
    ctx.restoreGState()
}

func drawSeamlessRing(
    ctx: CGContext,
    outerEllipse: CGPath,
    innerEllipse: CGPath,
    ringBody: CGPath,
    center: CGPoint,
    ry: CGFloat
) {
    let cs = CGColorSpaceCreateDeviceRGB()

    // Base opaque frosted metallic-glass body gradient (alpha = 1.0 ensures seamless over-crossing)
    ctx.saveGState()
    ctx.addPath(ringBody)
    ctx.clip()
    let ringColors: [CGColor] = [
        CGColor(red: 0.94, green: 0.97, blue: 1.00, alpha: 1.0), // bright icy glass top-left
        CGColor(red: 0.63, green: 0.76, blue: 0.96, alpha: 1.0), // cool silver-indigo mid
        CGColor(red: 0.30, green: 0.42, blue: 0.70, alpha: 1.0), // deep sapphire glass shadow
        CGColor(red: 0.68, green: 0.85, blue: 0.99, alpha: 1.0), // bottom-right bounce light
    ]
    if let grad = CGGradient(colorsSpace: cs, colors: ringColors as CFArray, locations: [0.0, 0.36, 0.70, 1.0]) {
        ctx.drawLinearGradient(
            grad,
            start: CGPoint(x: center.x - ry * 0.85, y: center.y + ry),
            end: CGPoint(x: center.x + ry * 0.85, y: center.y - ry),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
    }

    // Subtle specular sheen band across upper-right crest
    let sheen: [CGColor] = [
        CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.62),
        CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.0),
    ]
    if let sg = CGGradient(colorsSpace: cs, colors: sheen as CFArray, locations: [0.0, 1.0]) {
        let sc = CGPoint(x: center.x + ry * 0.42, y: center.y + ry * 0.35)
        ctx.drawRadialGradient(sg, startCenter: sc, startRadius: 0, endCenter: sc, endRadius: ry * 0.75, options: [])
    }

    // Subtle cyan reflection from the beam onto the inner right edge of the glass ring
    let bounce: [CGColor] = [
        CGColor(red: 0.20, green: 0.92, blue: 1.0, alpha: 0.50),
        CGColor(red: 0.20, green: 0.92, blue: 1.0, alpha: 0.0),
    ]
    if let bg = CGGradient(colorsSpace: cs, colors: bounce as CFArray, locations: [0.0, 1.0]) {
        let bc = CGPoint(x: center.x + ry * 0.48, y: center.y + ry * 0.06)
        ctx.drawRadialGradient(bg, startCenter: bc, startRadius: 0, endCenter: bc, endRadius: ry * 0.55, options: [])
    }
    ctx.restoreGState()

    // Crisp glass edge strokes on outer and inner ellipse contours
    ctx.saveGState()
    ctx.addPath(outerEllipse)
    ctx.setLineWidth(3.0)
    ctx.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.48))
    ctx.strokePath()

    ctx.addPath(innerEllipse)
    ctx.setLineWidth(2.5)
    ctx.setStrokeColor(CGColor(red: 0.75, green: 0.93, blue: 1.0, alpha: 0.35))
    ctx.strokePath()
    ctx.restoreGState()
}

func renderMaster1024() throws -> CGImage {
    let pixels = 1024
    let cs = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil,
        width: pixels,
        height: pixels,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: cs,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        throw NSError(domain: "make-icon", code: 1, userInfo: [NSLocalizedDescriptionKey: "CGContext failed"])
    }

    ctx.interpolationQuality = .high
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    let s = CGFloat(pixels)
    let inset = s * 0.09765625 // 100px HIG margin on 1024px canvas
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let squircle = makeContinuousSquircle(in: rect)

    // 1. Elevation shadow beneath squircle
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 32, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.34))
    ctx.addPath(squircle)
    ctx.setFillColor(CGColor(red: 0.04, green: 0.05, blue: 0.11, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // 2. Interior clipped to squircle
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()

    // Rich obsidian-to-midnight-sapphire backdrop
    let bgColors: [CGColor] = [
        CGColor(red: 0.035, green: 0.047, blue: 0.102, alpha: 1.0),
        CGColor(red: 0.062, green: 0.092, blue: 0.195, alpha: 1.0),
        CGColor(red: 0.088, green: 0.155, blue: 0.295, alpha: 1.0),
    ]
    if let bgGrad = CGGradient(colorsSpace: cs, colors: bgColors as CFArray, locations: [0.0, 0.52, 1.0]) {
        ctx.drawLinearGradient(
            bgGrad,
            start: CGPoint(x: rect.minX, y: rect.minY),
            end: CGPoint(x: rect.maxX, y: rect.maxY),
            options: []
        )
    }

    // Soft layered aurora lighting
    let topRightAurora: [CGColor] = [
        CGColor(red: 0.35, green: 0.45, blue: 1.0, alpha: 0.32),
        CGColor(red: 0.35, green: 0.45, blue: 1.0, alpha: 0.0),
    ]
    if let g = CGGradient(colorsSpace: cs, colors: topRightAurora as CFArray, locations: [0.0, 1.0]) {
        let c = CGPoint(x: rect.maxX - rect.width * 0.16, y: rect.maxY - rect.height * 0.12)
        ctx.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: rect.width * 0.65, options: [])
    }

    let bottomLeftAurora: [CGColor] = [
        CGColor(red: 0.04, green: 0.82, blue: 0.96, alpha: 0.24),
        CGColor(red: 0.04, green: 0.82, blue: 0.96, alpha: 0.0),
    ]
    if let g = CGGradient(colorsSpace: cs, colors: bottomLeftAurora as CFArray, locations: [0.0, 1.0]) {
        let c = CGPoint(x: rect.minX + rect.width * 0.18, y: rect.minY + rect.height * 0.18)
        ctx.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: rect.width * 0.58, options: [])
    }

    // Portal geometry (shifted slightly left so the emerging beam + chevron sits optically centered)
    let portalCenter = CGPoint(x: rect.midX - rect.width * 0.055, y: rect.midY)
    let rx: CGFloat = rect.width * 0.178
    let ry: CGFloat = rect.width * 0.295
    let tilt: CGFloat = -0.32
    let halfThickness: CGFloat = rect.width * 0.039

    let midEllipse = makeTiltedEllipse(center: portalCenter, rx: rx, ry: ry, tiltRadians: tilt)
    let outerEllipse = makeTiltedEllipse(center: portalCenter, rx: rx + halfThickness, ry: ry + halfThickness, tiltRadians: tilt)
    let innerEllipse = makeTiltedEllipse(center: portalCenter, rx: rx - halfThickness, ry: ry - halfThickness, tiltRadians: tilt)
    let ringBody = midEllipse.copy(strokingWithWidth: halfThickness * 2, lineCap: .round, lineJoin: .round, miterLimit: 10)

    // Subtle luminous portal interior glow inside the ring aperture
    ctx.saveGState()
    ctx.addPath(innerEllipse)
    ctx.clip()
    let portalGlow: [CGColor] = [
        CGColor(red: 0.10, green: 0.72, blue: 1.0, alpha: 0.24),
        CGColor(red: 0.06, green: 0.24, blue: 0.48, alpha: 0.16),
        CGColor(red: 0.03, green: 0.07, blue: 0.16, alpha: 0.38),
    ]
    if let pg = CGGradient(colorsSpace: cs, colors: portalGlow as CFArray, locations: [0.0, 0.55, 1.0]) {
        ctx.drawRadialGradient(pg, startCenter: portalCenter, startRadius: 0, endCenter: portalCenter, endRadius: ry, options: [])
    }
    ctx.restoreGState()

    // 3. Draw the COMPLETE SEAMLESS PORTAL RING (ambient elevation shadow + full glass ring)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 30, color: CGColor(red: 0.01, green: 0.03, blue: 0.09, alpha: 0.65))
    ctx.addPath(ringBody)
    ctx.setFillColor(CGColor(red: 0.08, green: 0.14, blue: 0.26, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    drawSeamlessRing(
        ctx: ctx,
        outerEllipse: outerEllipse,
        innerEllipse: innerEllipse,
        ringBody: ringBody,
        center: portalCenter,
        ry: ry
    )

    // 4. Draw the LUMINOUS TUNNEL BEAM + sleek minimalist chevron (passes OVER left side of ring)
    let beamStart = CGPoint(x: rect.midX - rect.width * 0.34, y: rect.midY - rect.height * 0.15)
    let beamEnd = CGPoint(x: rect.midX + rect.width * 0.305, y: rect.midY + rect.height * 0.15)
    let beamCurve = CGMutablePath()
    beamCurve.move(to: beamStart)
    beamCurve.addCurve(
        to: beamEnd,
        control1: CGPoint(x: rect.midX - rect.width * 0.11, y: rect.midY - rect.height * 0.03),
        control2: CGPoint(x: rect.midX + rect.width * 0.09, y: rect.midY + rect.height * 0.095)
    )

    let beamWidth: CGFloat = rect.width * 0.076
    let beamStroked = beamCurve.copy(strokingWithWidth: beamWidth, lineCap: .round, lineJoin: .round, miterLimit: 10)

    // Symmetrical sleek chevron emerging cleanly in open space to the upper-right of the ring
    let tip = CGPoint(x: beamEnd.x + rect.width * 0.025, y: beamEnd.y + rect.height * 0.012)
    let wingTop = CGPoint(x: tip.x - rect.width * 0.118, y: tip.y + rect.height * 0.038)
    let wingBottom = CGPoint(x: tip.x - rect.width * 0.056, y: tip.y - rect.height * 0.112)
    let chevronCurve = CGMutablePath()
    chevronCurve.move(to: wingTop)
    chevronCurve.addLine(to: tip)
    chevronCurve.addLine(to: wingBottom)
    let chevronStroked = chevronCurve.copy(strokingWithWidth: beamWidth * 0.78, lineCap: .round, lineJoin: .round, miterLimit: 10)

    // Soft electric-cyan neon bloom around beam + chevron
    for path in [beamStroked, chevronStroked] {
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 40, color: CGColor(red: 0.10, green: 0.85, blue: 1.0, alpha: 0.62))
        ctx.addPath(path)
        ctx.setFillColor(CGColor(red: 0.14, green: 0.86, blue: 1.0, alpha: 0.85))
        ctx.fillPath()
        ctx.restoreGState()
    }

    // Main luminous gradient fill for beam + chevron
    let beamColors: [CGColor] = [
        CGColor(red: 0.09, green: 0.60, blue: 0.98, alpha: 1.0),
        CGColor(red: 0.22, green: 0.90, blue: 1.00, alpha: 1.0),
        CGColor(red: 0.92, green: 0.99, blue: 1.00, alpha: 1.0),
    ]
    fillGradient(ctx: ctx, path: beamStroked, colors: beamColors, locations: [0.0, 0.52, 1.0], start: beamStart, end: tip)
    fillGradient(ctx: ctx, path: chevronStroked, colors: beamColors, locations: [0.0, 0.45, 1.0], start: beamStart, end: tip)

    // Bright specular inner core highlight inside the beam
    let coreStroked = beamCurve.copy(strokingWithWidth: beamWidth * 0.34, lineCap: .round, lineJoin: .round, miterLimit: 10)
    fillGradient(
        ctx: ctx,
        path: coreStroked,
        colors: [
            CGColor(red: 0.72, green: 0.96, blue: 1.0, alpha: 0.55),
            CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.95),
        ],
        locations: [0.0, 1.0],
        start: beamStart,
        end: beamEnd
    )

    // 5. SEAMLESS OVER-CROSSING: Re-draw ONLY the right half of the closed ring OVER the beam!
    // First cast a realistic contact shadow clipped strictly to the beam silhouette!
    let rightHalfClip = CGRect(x: portalCenter.x, y: rect.minY, width: rect.maxX - portalCenter.x, height: rect.height)

    ctx.saveGState()
    ctx.clip(to: rightHalfClip)
    ctx.addPath(beamStroked)
    ctx.clip()
    ctx.setShadow(offset: CGSize(width: -16, height: -8), blur: 24, color: CGColor(red: 0.01, green: 0.04, blue: 0.12, alpha: 0.85))
    ctx.addPath(ringBody)
    ctx.setFillColor(CGColor(red: 0.02, green: 0.05, blue: 0.12, alpha: 0.95))
    ctx.fillPath()
    ctx.restoreGState()

    // Now paint the exact same seamless closed ring clipped to the right crossing zone — ZERO seam!
    let rightCrossingBand = CGRect(
        x: portalCenter.x + rx * 0.15,
        y: rect.midY - ry * 0.65,
        width: rect.width * 0.45,
        height: ry * 1.45
    )
    ctx.saveGState()
    ctx.clip(to: rightCrossingBand)
    drawSeamlessRing(
        ctx: ctx,
        outerEllipse: outerEllipse,
        innerEllipse: innerEllipse,
        ringBody: ringBody,
        center: portalCenter,
        ry: ry
    )
    ctx.restoreGState()

    // 6. Refined macOS liquid-glass inner rim light on the squircle
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.setLineWidth(4.5)
    ctx.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.18))
    ctx.strokePath()
    ctx.restoreGState()

    ctx.restoreGState() // end squircle clip

    guard let cgImage = ctx.makeImage() else {
        throw NSError(domain: "make-icon", code: 2, userInfo: [NSLocalizedDescriptionKey: "makeImage failed"])
    }
    return cgImage
}

func writeDownsampled(_ master: CGImage, pixels: Int, to url: URL) throws {
    let cs = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil,
        width: pixels,
        height: pixels,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: cs,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        throw NSError(domain: "make-icon", code: 3, userInfo: [NSLocalizedDescriptionKey: "Downsample context failed"])
    }
    ctx.interpolationQuality = .high
    ctx.draw(master, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))

    guard let scaled = ctx.makeImage() else {
        throw NSError(domain: "make-icon", code: 4, userInfo: [NSLocalizedDescriptionKey: "Scaled image failed"])
    }
    let rep = NSBitmapImageRep(cgImage: scaled)
    rep.size = NSSize(width: pixels, height: pixels)
    guard let png = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "make-icon", code: 5, userInfo: [NSLocalizedDescriptionKey: "PNG encoding failed"])
    }
    try png.write(to: url)
}

let master = try renderMaster1024()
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
    try writeDownsampled(master, pixels: px, to: iconsetDir.appendingPathComponent(filename))
}

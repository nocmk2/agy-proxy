import AppKit
import CoreGraphics
import Foundation

// Renders a modern macOS liquid-glass app icon for AGY Proxy:
// Deep obsidian continuous squircle + vibrant multicolor iridescent honeycomb hexagonal crystal lattice.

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

/// Pointy-top rounded regular hexagon centered at `center` with circumradius `radius`.
func makeRoundedHexagon(center: CGPoint, radius: CGFloat, cornerRadius: CGFloat) -> CGPath {
    var vertices: [CGPoint] = []
    vertices.reserveCapacity(6)
    for i in 0..<6 {
        // Pointy-top: start at 90 degrees (pi/2)
        let angle = CGFloat.pi / 2.0 + CGFloat(i) * (CGFloat.pi / 3.0)
        vertices.append(CGPoint(
            x: center.x + radius * cos(angle),
            y: center.y + radius * sin(angle)
        ))
    }

    let path = CGMutablePath()
    let count = vertices.count
    for i in 0..<count {
        let prev = vertices[(i + count - 1) % count]
        let curr = vertices[i]
        let next = vertices[(i + 1) % count]

        let v1 = CGPoint(x: prev.x - curr.x, y: prev.y - curr.y)
        let v2 = CGPoint(x: next.x - curr.x, y: next.y - curr.y)
        let len1 = hypot(v1.x, v1.y)
        let len2 = hypot(v2.x, v2.y)
        let d = min(cornerRadius, len1 * 0.45, len2 * 0.45)

        let pStart = CGPoint(x: curr.x + v1.x / len1 * d, y: curr.y + v1.y / len1 * d)
        let pEnd = CGPoint(x: curr.x + v2.x / len2 * d, y: curr.y + v2.y / len2 * d)

        if i == 0 {
            path.move(to: pStart)
        } else {
            path.addLine(to: pStart)
        }
        path.addQuadCurve(to: pEnd, control: curr)
    }
    path.closeSubpath()
    return path
}

struct HexCell {
    let q: Int
    let r: Int
    let ring: Int // 0 = center, 1 = inner 6, 2 = outer accents
}

func axialToPoint(q: Int, r: Int, spacing: CGFloat, origin: CGPoint) -> CGPoint {
    // Pointy-top axial coordinates
    let sqrt3: CGFloat = sqrt(3.0)
    let x = spacing * (sqrt3 * CGFloat(q) + (sqrt3 / 2.0) * CGFloat(r))
    let y = spacing * (1.5 * CGFloat(r))
    return CGPoint(x: origin.x + x, y: origin.y + y)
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
    ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 32, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.36))
    ctx.addPath(squircle)
    ctx.setFillColor(CGColor(red: 0.04, green: 0.05, blue: 0.09, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // 2. Interior clipped to squircle
    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()

    // Deep obsidian-charcoal glass base so the multicolor honeycomb shines like crystal
    let bgColors: [CGColor] = [
        CGColor(red: 0.040, green: 0.048, blue: 0.088, alpha: 1.0),
        CGColor(red: 0.062, green: 0.072, blue: 0.132, alpha: 1.0),
        CGColor(red: 0.078, green: 0.088, blue: 0.165, alpha: 1.0),
    ]
    if let bgGrad = CGGradient(colorsSpace: cs, colors: bgColors as CFArray, locations: [0.0, 0.5, 1.0]) {
        ctx.drawLinearGradient(
            bgGrad,
            start: CGPoint(x: rect.minX, y: rect.minY),
            end: CGPoint(x: rect.maxX, y: rect.maxY),
            options: []
        )
    }

    // Subtle multi-hue ambient backlight behind the honeycomb lattice
    let ambientGlows: [(CGPoint, CGColor, CGFloat)] = [
        (CGPoint(x: rect.minX + rect.width * 0.25, y: rect.maxY - rect.height * 0.24),
         CGColor(red: 0.08, green: 0.88, blue: 0.82, alpha: 0.24), rect.width * 0.52),
        (CGPoint(x: rect.maxX - rect.width * 0.24, y: rect.maxY - rect.height * 0.28),
         CGColor(red: 0.56, green: 0.34, blue: 0.98, alpha: 0.24), rect.width * 0.52),
        (CGPoint(x: rect.maxX - rect.width * 0.26, y: rect.minY + rect.height * 0.22),
         CGColor(red: 0.98, green: 0.38, blue: 0.52, alpha: 0.22), rect.width * 0.50),
        (CGPoint(x: rect.minX + rect.width * 0.28, y: rect.minY + rect.height * 0.24),
         CGColor(red: 0.20, green: 0.55, blue: 0.98, alpha: 0.22), rect.width * 0.48),
    ]
    for (pt, color, radius) in ambientGlows {
        let zero = color.copy(alpha: 0.0) ?? CGColor(red: 0, green: 0, blue: 0, alpha: 0)
        if let g = CGGradient(colorsSpace: cs, colors: [color, zero] as CFArray, locations: [0.0, 1.0]) {
            ctx.drawRadialGradient(g, startCenter: pt, startRadius: 0, endCenter: pt, endRadius: radius, options: [])
        }
    }

    // 3. Full seamless honeycomb crystal lattice (Ring 0 center + Ring 1 primary 6 + Ring 2 all 12 outer neighbors)
    let origin = CGPoint(x: rect.midX, y: rect.midY)
    let spacing: CGFloat = rect.width * 0.142
    let cellRadius: CGFloat = spacing * 0.915
    let cornerRadius: CGFloat = cellRadius * 0.24

    var ring0: [HexCell] = []
    var ring1: [HexCell] = []
    var ring2: [HexCell] = []
    for q in -3...3 {
        for r in -3...3 {
            let sCoord = -q - r
            let dist = max(abs(q), abs(r), abs(sCoord))
            if dist == 0 {
                ring0.append(HexCell(q: q, r: r, ring: 0))
            } else if dist == 1 {
                ring1.append(HexCell(q: q, r: r, ring: 1))
            } else if dist == 2 || dist == 3 {
                ring2.append(HexCell(q: q, r: r, ring: dist))
            }
        }
    }

    // Vibrant continuous crystal spectrum spanning the 7 hero cells:
    // Mint-Emerald -> Electric Cyan -> Vivid Cobalt -> Orchid Violet -> Rose-Magenta -> Warm Amber-Gold
    let spectrumColors: [CGColor] = [
        CGColor(red: 0.14, green: 0.95, blue: 0.74, alpha: 1.0), // mint-emerald
        CGColor(red: 0.10, green: 0.82, blue: 0.99, alpha: 1.0), // electric cyan
        CGColor(red: 0.34, green: 0.48, blue: 0.99, alpha: 1.0), // vivid cobalt
        CGColor(red: 0.72, green: 0.32, blue: 0.98, alpha: 1.0), // orchid violet
        CGColor(red: 0.98, green: 0.30, blue: 0.54, alpha: 1.0), // magenta-rose
        CGColor(red: 1.00, green: 0.70, blue: 0.22, alpha: 1.0), // warm luminous gold
    ]
    let spectrumLocations: [CGFloat] = [0.0, 0.20, 0.42, 0.62, 0.82, 1.0]
    let gradStart = CGPoint(x: rect.minX + rect.width * 0.18, y: rect.maxY - rect.height * 0.18)
    let gradEnd = CGPoint(x: rect.maxX - rect.width * 0.18, y: rect.minY + rect.height * 0.18)

    func drawCrystalCell(_ cell: HexCell) {
        let center = axialToPoint(q: cell.q, r: cell.r, spacing: spacing, origin: origin)
        // Skip outer ring-3 cells completely outside the squircle
        if hypot(center.x - origin.x, center.y - origin.y) > rect.width * 0.76 {
            return
        }
        let rScale: CGFloat = switch cell.ring {
        case 0: 1.03
        case 1: 1.00
        default: 0.96
        }
        let r = cellRadius * rScale
        let hex = makeRoundedHexagon(center: center, radius: r, cornerRadius: cornerRadius * rScale)

        let cellOpacity: CGFloat = switch cell.ring {
        case 0: 1.00
        case 1: 0.95
        case 2: 0.25
        default: 0.12
        }

        // Subtle elevation shadow for ring 0 & 1 crystal tiles
        if cell.ring <= 1 {
            ctx.saveGState()
            ctx.setShadow(
                offset: CGSize(width: 0, height: cell.ring == 0 ? -12 : -8),
                blur: cell.ring == 0 ? 28 : 18,
                color: CGColor(red: 0.01, green: 0.02, blue: 0.06, alpha: cell.ring == 0 ? 0.65 : 0.48)
            )
            ctx.addPath(hex)
            ctx.setFillColor(CGColor(red: 0.06, green: 0.08, blue: 0.15, alpha: cellOpacity))
            ctx.fillPath()
            ctx.restoreGState()
        }

        // Main iridescent spectrum fill clipped to hex
        ctx.saveGState()
        ctx.setAlpha(cellOpacity)
        ctx.addPath(hex)
        ctx.clip()

        if let specGrad = CGGradient(colorsSpace: cs, colors: spectrumColors as CFArray, locations: spectrumLocations) {
            ctx.drawLinearGradient(specGrad, start: gradStart, end: gradEnd, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }

        // Per-cell crystal facet shading (gives each hex individual 3D prism depth!)
        // Top-left bright glass bevel -> bottom-right subtle deep shadow
        let facetTop: [CGColor] = [
            CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: cell.ring == 0 ? 0.42 : (cell.ring == 1 ? 0.28 : 0.16)),
            CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.0),
            CGColor(red: 0.02, green: 0.04, blue: 0.12, alpha: cell.ring == 0 ? 0.18 : 0.26),
        ]
        if let fg = CGGradient(colorsSpace: cs, colors: facetTop as CFArray, locations: [0.0, 0.48, 1.0]) {
            ctx.drawLinearGradient(
                fg,
                start: CGPoint(x: center.x - r * 0.75, y: center.y + r * 0.90),
                end: CGPoint(x: center.x + r * 0.75, y: center.y - r * 0.90),
                options: []
            )
        }

        // Subtle internal faceted crystal highlight wedge on upper-left half of each hex
        let wedge = CGMutablePath()
        wedge.move(to: center)
        wedge.addLine(to: CGPoint(x: center.x, y: center.y + r * 1.1))
        wedge.addLine(to: CGPoint(x: center.x - r * 1.05, y: center.y + r * 0.55))
        wedge.addLine(to: CGPoint(x: center.x - r * 1.05, y: center.y - r * 0.55))
        wedge.closeSubpath()
        ctx.addPath(wedge)
        ctx.setFillColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: cell.ring == 0 ? 0.16 : 0.10))
        ctx.fillPath()

        // Soft glass prism sheen across the center core cell (elevated proxy hub)
        if cell.ring == 0 {
            let coreGlow: [CGColor] = [
                CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.46),
                CGColor(red: 0.88, green: 0.97, blue: 1.0, alpha: 0.16),
                CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.0),
            ]
            if let cg = CGGradient(colorsSpace: cs, colors: coreGlow as CFArray, locations: [0.0, 0.50, 1.0]) {
                let glowOrigin = CGPoint(x: center.x - r * 0.22, y: center.y + r * 0.28)
                ctx.drawRadialGradient(cg, startCenter: glowOrigin, startRadius: 0, endCenter: center, endRadius: r * 1.15, options: [])
            }
        }

        ctx.restoreGState()

        // Crisp luminous glass rim border around each hexagon
        ctx.saveGState()
        ctx.addPath(hex)
        ctx.setLineWidth(cell.ring == 0 ? 4.2 : (cell.ring == 1 ? 2.6 : 1.8))
        ctx.setStrokeColor(CGColor(
            red: 1.0, green: 1.0, blue: 1.0,
            alpha: cell.ring == 0 ? 0.78 : (cell.ring == 1 ? 0.34 : 0.16)
        ))
        ctx.strokePath()
        ctx.restoreGState()
    }

    // Draw outer -> inner -> hero center cell for natural layered depth
    for cell in ring2 { drawCrystalCell(cell) }
    for cell in ring1 { drawCrystalCell(cell) }
    for cell in ring0 { drawCrystalCell(cell) }

    // 4. Subtle macOS liquid-glass inner bezel around squircle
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

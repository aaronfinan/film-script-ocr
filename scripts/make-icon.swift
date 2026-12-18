// Draws the app icon, "Brass brads": a bound script page with an amber scan line reading it.
// Lines above the beam are inked (read); lines below are faint (still to read).
//
// Usage: swift scripts/make-icon.swift <output.iconset folder>
// Writes every macOS icon size, each drawn from the vector design at its own pixel size.
// Sizes of 64 px and under use a simpler version with fewer, bolder lines so they stay readable.
import AppKit

// MARK: Palette
let bgTop = NSColor(srgbRed: 0.15, green: 0.22, blue: 0.30, alpha: 1)
let bgBottom = NSColor(srgbRed: 0.07, green: 0.11, blue: 0.16, alpha: 1)
let paperTop = NSColor(srgbRed: 0.99, green: 0.97, blue: 0.92, alpha: 1)
let paperBottom = NSColor(srgbRed: 0.93, green: 0.90, blue: 0.82, alpha: 1)
let ink = NSColor(srgbRed: 0.17, green: 0.17, blue: 0.20, alpha: 1)
let faint = NSColor(srgbRed: 0.78, green: 0.75, blue: 0.68, alpha: 1)
let amber = NSColor(srgbRed: 1.00, green: 0.73, blue: 0.22, alpha: 1)
let amberHot = NSColor(srgbRed: 1.00, green: 0.93, blue: 0.70, alpha: 1)
let brassLight = NSColor(srgbRed: 0.98, green: 0.86, blue: 0.52, alpha: 1)
let brassDark = NSColor(srgbRed: 0.62, green: 0.44, blue: 0.13, alpha: 1)

/// Apple-style continuous corners: straight sides joined by superellipse quarters, which ease
/// into the curve instead of starting it abruptly like a plain rounded rectangle.
func squircle(_ r: NSRect, radius: CGFloat = 185, n: CGFloat = 4) -> NSBezierPath {
    let p = NSBezierPath()
    let R = radius * 1.5   // continuous corners start further along the side than a circular one
    let corners: [(NSPoint, CGFloat)] = [
        (NSPoint(x: r.maxX - R, y: r.minY + R), -.pi / 2),   // top right (flipped: minY is the top)
        (NSPoint(x: r.maxX - R, y: r.maxY - R), 0),
        (NSPoint(x: r.minX + R, y: r.maxY - R), .pi / 2),
        (NSPoint(x: r.minX + R, y: r.minY + R), .pi),
    ]
    var first = true
    for (c, start) in corners {
        for i in 0...90 {
            let t = start + CGFloat(i) / 90 * (.pi / 2)
            let co = cos(t), si = sin(t)
            let pt = NSPoint(x: c.x + R * (co >= 0 ? 1 : -1) * pow(abs(co), 2 / n),
                             y: c.y + R * (si >= 0 ? 1 : -1) * pow(abs(si), 2 / n))
            if first { p.move(to: pt); first = false } else { p.line(to: pt) }
        }
    }
    p.close()
    return p
}

func bar(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: NSColor) {
    color.setFill()
    NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: h / 2, yRadius: h / 2).fill()
}

func brad(_ c: NSPoint, _ r: CGFloat) {
    let disc = NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
    NSGradient(colors: [brassLight, brassDark])!.draw(in: disc, relativeCenterPosition: NSPoint(x: -0.35, y: -0.35))
    brassDark.withAlphaComponent(0.8).setStroke()
    disc.lineWidth = r * 0.12
    disc.stroke()
}

/// Draws the icon in a 1024 × 1024 space with a top-left origin.
/// `k` is pixels per design unit: shadows are measured in pixels, so they're scaled by hand.
func drawIcon(simple: Bool, k: CGFloat) {
    // Apple's macOS grid: the body is 824 × 824, inset 100, with a soft drop shadow.
    let body = squircle(NSRect(x: 100, y: 100, width: 824, height: 824))
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
    shadow.shadowOffset = NSSize(width: 0, height: -12 * k)   // shadow offsets ignore the flip: negative is down
    shadow.shadowBlurRadius = 24 * k
    shadow.set()
    bgBottom.setFill()
    body.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(colors: [bgTop, bgBottom])!.draw(in: body, angle: 90)

    NSGraphicsContext.saveGraphicsState()
    body.addClip()

    // The page.
    let page = simple ? NSRect(x: 262, y: 186, width: 500, height: 652) : NSRect(x: 282, y: 186, width: 460, height: 652)
    let paper = NSBezierPath(roundedRect: page, xRadius: 18, yRadius: 18)
    NSGraphicsContext.saveGraphicsState()
    let pageShadow = NSShadow()
    pageShadow.shadowColor = NSColor.black.withAlphaComponent(0.45)
    pageShadow.shadowOffset = NSSize(width: 0, height: -14 * k)
    pageShadow.shadowBlurRadius = 26 * k
    pageShadow.set()
    paperBottom.setFill()
    paper.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(colors: [paperTop, paperBottom])!.draw(in: paper, angle: 90)

    let beamY: CGFloat = simple ? 548 : 566
    let holeX = page.minX + (simple ? 66 : 56)

    if simple {
        // Two brads, two read lines (heading and cue), two unread lines.
        brad(NSPoint(x: holeX, y: 290), 40)
        brad(NSPoint(x: holeX, y: 734), 40)
        bar(390, 272, 300, 44, ink)
        bar(470, 382, 190, 44, ink)
        bar(390, 640, 310, 44, faint)
        bar(470, 726, 190, 44, faint)
    } else {
        brad(NSPoint(x: holeX, y: 300), 27)
        // The empty middle hole shows the background through it.
        let hole = NSBezierPath(ovalIn: NSRect(x: holeX - 16, y: 496, width: 32, height: 32))
        NSGradient(colors: [bgBottom, bgTop])!.draw(in: hole, angle: 90)
        brad(NSPoint(x: holeX, y: 724), 27)

        // Screenplay layout: heading, action, cue, dialogue. Read lines in ink.
        bar(392, 262, 230, 22, ink)
        bar(392, 314, 300, 16, ink)
        bar(392, 344, 255, 16, ink)
        bar(498, 398, 118, 16, ink)
        bar(448, 428, 228, 16, ink)
        bar(448, 458, 186, 16, ink)
        // Not read yet: faint.
        bar(392, 616, 296, 16, faint)
        bar(392, 646, 236, 16, faint)
        bar(498, 698, 118, 16, faint)
        bar(448, 728, 216, 16, faint)
        bar(448, 758, 166, 16, faint)
    }

    // The scan beam: a soft glow with a bright core, running past the page edges.
    // An elliptical glow that fades out on every side: a circular radial gradient squashed vertically.
    let glowW: CGFloat = 780, glowH: CGFloat = simple ? 200 : 160
    NSGraphicsContext.saveGraphicsState()
    let squash = NSAffineTransform()
    squash.translateX(by: 512, yBy: beamY)
    squash.scaleX(by: 1, yBy: glowH / glowW)
    squash.concat()
    NSGradient(colors: [amber.withAlphaComponent(simple ? 0.6 : 0.5), amber.withAlphaComponent(0.16), amber.withAlphaComponent(0)],
               atLocations: [0, 0.45, 1], colorSpace: .sRGB)!
        .draw(fromCenter: .zero, radius: 0, toCenter: .zero, radius: glowW / 2, options: [])
    NSGraphicsContext.restoreGraphicsState()

    let coreH: CGFloat = simple ? 40 : 20
    let core = NSRect(x: 214, y: beamY - coreH / 2, width: 596, height: coreH)
    NSGradient(colors: [amber.withAlphaComponent(0.0), amber, amberHot, amber, amber.withAlphaComponent(0.0)],
               atLocations: [0, 0.12, 0.5, 0.88, 1], colorSpace: .sRGB)!
        .draw(in: NSBezierPath(roundedRect: core, xRadius: coreH / 2, yRadius: coreH / 2), angle: 0)

    NSGraphicsContext.restoreGraphicsState()

    // A faint light edge around the body, as on Apple's own icons.
    NSColor.white.withAlphaComponent(0.10).setStroke()
    body.lineWidth = 3
    body.stroke()
}

func png(pixels: Int, simple: Bool) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext
    let k = CGFloat(pixels) / 1024
    // Flip to a top-left origin and scale the 1024 design to this size.
    cg.translateBy(x: 0, y: CGFloat(pixels))
    cg.scaleBy(x: k, y: -k)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
    drawIcon(simple: simple, k: k)
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset")
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for pt in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = pt * scale
        let name = scale == 1 ? "icon_\(pt)x\(pt).png" : "icon_\(pt)x\(pt)@2x.png"
        try png(pixels: px, simple: px <= 64).write(to: out.appendingPathComponent(name))
    }
}
print("Wrote \(out.path)")

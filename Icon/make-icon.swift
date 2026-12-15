// Renders the tailrsync app icon (a sitting cartoon nine-tailed fox) and builds AppIcon.icns.
// Usage: swift Icon/make-icon.swift   (run from the repo root)
import AppKit

let size: CGFloat = 1024
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
                    space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
// Work in top-left coordinates.
ctx.translateBy(x: 0, y: size)
ctx.scaleBy(x: 1, y: -1)

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255, alpha: a)
}
func gradient(_ colors: [CGColor]) -> CGGradient {
    CGGradient(colorsSpace: cs, colors: colors as CFArray, locations: nil)!
}

// Background: macOS icon squircle with a night-sky gradient.
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = CGPath(roundedRect: tile, cornerWidth: 186, cornerHeight: 186, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: rgb(0x000000, 0.35))
ctx.addPath(tilePath); ctx.setFillColor(rgb(0x1C1F45)); ctx.fillPath()
ctx.restoreGState()
ctx.saveGState()
ctx.addPath(tilePath); ctx.clip()
ctx.drawLinearGradient(gradient([rgb(0x2A2466), rgb(0x141633)]),
                       start: CGPoint(x: 512, y: 100), end: CGPoint(x: 512, y: 924), options: [])
// Soft moon glow behind the fox.
ctx.drawRadialGradient(gradient([rgb(0xFFD9A0, 0.35), rgb(0xFFD9A0, 0)]),
                       startCenter: CGPoint(x: 512, y: 470), startRadius: 0,
                       endCenter: CGPoint(x: 512, y: 470), endRadius: 380, options: [])

// A sitting cartoon fox with nine fluffy tails fanned out behind it.
// Every shape gets a thick plum outline, sticker style.
let ink = rgb(0x2A1838)
let outline: CGFloat = 14

/// Fills a path (optionally with a gradient), then outlines it.
func shape(_ path: CGPath, fill: CGColor, gradientColors: [CGColor]? = nil,
           from: CGPoint = .zero, to: CGPoint = .zero, extra: (() -> Void)? = nil) {
    ctx.addPath(path); ctx.setFillColor(fill); ctx.fillPath()
    if gradientColors != nil || extra != nil {
        ctx.saveGState()
        ctx.addPath(path); ctx.clip()
        if let g = gradientColors { ctx.drawLinearGradient(gradient(g), start: from, end: to, options: []) }
        extra?()
        ctx.restoreGState()
    }
    ctx.addPath(path)
    ctx.setLineWidth(outline); ctx.setLineJoin(.round); ctx.setLineCap(.round)
    ctx.setStrokeColor(ink); ctx.strokePath()
}

func ellipse(_ cx: CGFloat, _ cy: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGPath {
    CGPath(ellipseIn: CGRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h), transform: nil)
}

let orangeTop = rgb(0xFFA23F), orangeBottom = rgb(0xEC6A1E), cream = rgb(0xFFF4E4)

// Tails.
let pivot = CGPoint(x: 512, y: 790)
// Angles skip the ears' direction so every tail shows: one up the middle, four each side.
let tailAngles: [CGFloat] = [-80, -63, -46, -30, 0, 30, 46, 63, 80]
let tailLengths: [CGFloat] = [365, 405, 445, 470, 505, 470, 445, 405, 365]
for i in 0..<9 {
    let angle = tailAngles[i] * .pi / 180
    let length = tailLengths[i]
    let w: CGFloat = 50
    let bend: CGFloat = tailAngles[i] * 0.5

    let tail = CGMutablePath()
    tail.move(to: CGPoint(x: -18, y: 0))
    tail.addCurve(to: CGPoint(x: bend, y: -length),
                  control1: CGPoint(x: -w * 1.35, y: -length * 0.3),
                  control2: CGPoint(x: -w * 1.05 + bend, y: -length * 0.97))
    tail.addCurve(to: CGPoint(x: 18, y: 0),
                  control1: CGPoint(x: w * 1.05 + bend, y: -length * 0.97),
                  control2: CGPoint(x: w * 1.35, y: -length * 0.3))
    tail.closeSubpath()

    ctx.saveGState()
    ctx.translateBy(x: pivot.x, y: pivot.y)
    ctx.rotate(by: angle)
    shape(tail, fill: orangeBottom, gradientColors: [rgb(0xD4501A), rgb(0xFF9A3A)],
          from: .zero, to: CGPoint(x: bend, y: -length)) {
        // Fluffy white tip with a scalloped edge.
        let tipY = -length + 72
        ctx.setFillColor(cream)
        ctx.fillEllipse(in: CGRect(x: bend - 90, y: -length - 50, width: 180, height: 112))
        for dx: CGFloat in [-32, 0, 32] {
            ctx.fillEllipse(in: CGRect(x: bend + dx - 22, y: tipY - 22, width: 44, height: 38))
        }
    }
    ctx.restoreGState()
}

// Body: a sitting pear shape with a cream bib.
let body = CGMutablePath()
body.move(to: CGPoint(x: 512, y: 600))
body.addCurve(to: CGPoint(x: 640, y: 850), control1: CGPoint(x: 610, y: 600), control2: CGPoint(x: 665, y: 760))
body.addCurve(to: CGPoint(x: 384, y: 850), control1: CGPoint(x: 600, y: 885), control2: CGPoint(x: 424, y: 885))
body.addCurve(to: CGPoint(x: 512, y: 600), control1: CGPoint(x: 359, y: 760), control2: CGPoint(x: 414, y: 600))
body.closeSubpath()
shape(body, fill: orangeBottom, gradientColors: [orangeTop, orangeBottom],
      from: CGPoint(x: 512, y: 600), to: CGPoint(x: 512, y: 880)) {
    ctx.setFillColor(cream)
    ctx.addPath(ellipse(512, 760, 150, 230)); ctx.fillPath()
}

// Front paws.
for x: CGFloat in [470, 554] {
    shape(ellipse(x, 858, 78, 48), fill: cream)
}

// Head, drawn around (512, 500).
let hx: CGFloat = 512, hy: CGFloat = 500

// Scale the head down a touch so the tails show around it.
ctx.saveGState()
ctx.translateBy(x: 512, y: 515)
ctx.scaleBy(x: 0.9, y: 0.9)
ctx.translateBy(x: -512, y: -500)

// Ears first, so the head overlaps their bases.
for side: CGFloat in [-1, 1] {
    let ear = CGMutablePath()
    ear.move(to: CGPoint(x: hx + side * 150, y: hy - 40))
    ear.addQuadCurve(to: CGPoint(x: hx + side * 165, y: hy - 235), control: CGPoint(x: hx + side * 195, y: hy - 150))
    ear.addQuadCurve(to: CGPoint(x: hx + side * 30, y: hy - 125), control: CGPoint(x: hx + side * 95, y: hy - 205))
    ear.closeSubpath()
    shape(ear, fill: orangeTop) {
        let inner = CGMutablePath()
        inner.move(to: CGPoint(x: hx + side * 135, y: hy - 70))
        inner.addQuadCurve(to: CGPoint(x: hx + side * 155, y: hy - 200), control: CGPoint(x: hx + side * 165, y: hy - 140))
        inner.addQuadCurve(to: CGPoint(x: hx + side * 65, y: hy - 125), control: CGPoint(x: hx + side * 105, y: hy - 180))
        inner.closeSubpath()
        ctx.addPath(inner); ctx.setFillColor(rgb(0x5B2A4C)); ctx.fillPath()
    }
}

// Big round head with fluffy cheek tufts.
let head = CGMutablePath()
head.move(to: CGPoint(x: hx, y: hy - 150))
head.addCurve(to: CGPoint(x: hx + 178, y: hy + 30), control1: CGPoint(x: hx + 120, y: hy - 152), control2: CGPoint(x: hx + 182, y: hy - 70))
head.addLine(to: CGPoint(x: hx + 215, y: hy + 62))   // cheek tuft
head.addCurve(to: CGPoint(x: hx + 120, y: hy + 128), control1: CGPoint(x: hx + 190, y: hy + 105), control2: CGPoint(x: hx + 160, y: hy + 120))
head.addCurve(to: CGPoint(x: hx, y: hy + 145), control1: CGPoint(x: hx + 85, y: hy + 140), control2: CGPoint(x: hx + 40, y: hy + 145))
head.addCurve(to: CGPoint(x: hx - 120, y: hy + 128), control1: CGPoint(x: hx - 40, y: hy + 145), control2: CGPoint(x: hx - 85, y: hy + 140))
head.addCurve(to: CGPoint(x: hx - 215, y: hy + 62), control1: CGPoint(x: hx - 160, y: hy + 120), control2: CGPoint(x: hx - 190, y: hy + 105))
head.addLine(to: CGPoint(x: hx - 178, y: hy + 30))
head.addCurve(to: CGPoint(x: hx, y: hy - 150), control1: CGPoint(x: hx - 182, y: hy - 70), control2: CGPoint(x: hx - 120, y: hy - 152))
head.closeSubpath()
shape(head, fill: orangeTop, gradientColors: [rgb(0xFFAE4A), orangeBottom],
      from: CGPoint(x: hx, y: hy - 150), to: CGPoint(x: hx, y: hy + 150)) {
    // Cream lower face.
    ctx.setFillColor(cream)
    ctx.addPath(ellipse(hx - 85, hy + 95, 230, 150)); ctx.fillPath()
    ctx.addPath(ellipse(hx + 85, hy + 95, 230, 150)); ctx.fillPath()
}

// Big shiny eyes.
for side: CGFloat in [-1, 1] {
    let cx = hx + side * 72, cy = hy + 5
    ctx.addPath(ellipse(cx, cy, 58, 74)); ctx.setFillColor(ink); ctx.fillPath()
    ctx.setFillColor(rgb(0xFFFFFF))
    ctx.fillEllipse(in: CGRect(x: cx - 4, y: cy - 28, width: 22, height: 22))
    ctx.fillEllipse(in: CGRect(x: cx - 18, y: cy + 10, width: 10, height: 10))
}

// Blush.
ctx.setFillColor(rgb(0xFF7B7B, 0.45))
ctx.fillEllipse(in: CGRect(x: hx - 160, y: hy + 48, width: 62, height: 30))
ctx.fillEllipse(in: CGRect(x: hx + 98, y: hy + 48, width: 62, height: 30))

// Nose and a little "w" smile.
let nose = CGMutablePath()
nose.move(to: CGPoint(x: hx - 22, y: hy + 62))
nose.addQuadCurve(to: CGPoint(x: hx + 22, y: hy + 62), control: CGPoint(x: hx, y: hy + 52))
nose.addQuadCurve(to: CGPoint(x: hx - 22, y: hy + 62), control: CGPoint(x: hx, y: hy + 92))
ctx.addPath(nose); ctx.setFillColor(ink); ctx.fillPath()
let mouth = CGMutablePath()
mouth.move(to: CGPoint(x: hx - 30, y: hy + 92))
mouth.addQuadCurve(to: CGPoint(x: hx, y: hy + 88), control: CGPoint(x: hx - 15, y: hy + 108))
mouth.addQuadCurve(to: CGPoint(x: hx + 30, y: hy + 92), control: CGPoint(x: hx + 15, y: hy + 108))
ctx.addPath(mouth); ctx.setLineWidth(8); ctx.setStrokeColor(ink); ctx.strokePath()
ctx.restoreGState()  // head scale
ctx.restoreGState()  // tile clip

// Write the 1024px master, then the .iconset and .icns.
let dir = URL(fileURLWithPath: "Icon")
let master = dir.appendingPathComponent("AppIcon-1024.png")
let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try rep.representation(using: .png, properties: [:])!.write(to: master)

let iconset = dir.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = base * scale
        let name = scale == 1 ? "icon_\(base)x\(base).png" : "icon_\(base)x\(base)@2x.png"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/sips")
        p.arguments = ["-z", "\(px)", "\(px)", master.path, "--out", iconset.appendingPathComponent(name).path]
        p.standardOutput = FileHandle.nullDevice
        try p.run(); p.waitUntilExit()
    }
}
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", dir.appendingPathComponent("AppIcon.icns").path]
try iconutil.run(); iconutil.waitUntilExit()
try? FileManager.default.removeItem(at: iconset)
print("Wrote Icon/AppIcon.icns")

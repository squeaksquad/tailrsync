// Renders the tailrsync app icon (a nine-tailed fox) and builds AppIcon.icns.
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

// Nine tails fanned behind the head, each a curved flame with a pale tip.
let pivot = CGPoint(x: 512, y: 700)
for i in 0..<9 {
    let t = CGFloat(i) / 8                  // 0…1 left to right
    let angle = (-80 + 160 * t) * .pi / 180  // radians from straight up
    let length: CGFloat = 420 - abs(t - 0.5) * 120
    let width: CGFloat = 58
    let bend: CGFloat = (t - 0.5) * 90       // tips curl outward

    let tail = CGMutablePath()
    tail.move(to: .zero)
    tail.addCurve(to: CGPoint(x: bend, y: -length),
                  control1: CGPoint(x: width * 1.1, y: -length * 0.35),
                  control2: CGPoint(x: width * 0.7 + bend, y: -length * 0.85))
    tail.addCurve(to: .zero,
                  control1: CGPoint(x: -width * 0.7 + bend, y: -length * 0.85),
                  control2: CGPoint(x: -width * 1.1, y: -length * 0.35))

    ctx.saveGState()
    ctx.translateBy(x: pivot.x, y: pivot.y)
    ctx.rotate(by: angle)
    ctx.setShadow(offset: CGSize(width: 0, height: 6), blur: 14, color: rgb(0x000000, 0.35))
    ctx.addPath(tail); ctx.setFillColor(rgb(0xE8661C)); ctx.fillPath()
    ctx.setShadow(offset: .zero, blur: 0, color: nil)
    ctx.addPath(tail); ctx.clip()
    ctx.drawLinearGradient(gradient([rgb(0x9E2A14), rgb(0xD9531C), rgb(0xF89A35)]),
                           start: .zero, end: CGPoint(x: bend, y: -length), options: [])
    // Pale tip.
    ctx.setFillColor(rgb(0xFFF3E0))
    ctx.fillEllipse(in: CGRect(x: bend - 80, y: -length - 50, width: 160, height: 135))
    ctx.restoreGState()
}

// Head, scaled down and set low so all nine tails show.
ctx.saveGState()
ctx.translateBy(x: 512, y: 700)
ctx.scaleBy(x: 0.72, y: 0.72)
ctx.translateBy(x: -512, y: -610)

func poly(_ pts: [(CGFloat, CGFloat)], dx: CGFloat = 512, dy: CGFloat = 610) -> CGPath {
    let p = CGMutablePath()
    p.addLines(between: pts.map { CGPoint(x: $0.0 + dx, y: $0.1 + dy) })
    p.closeSubpath()
    return p
}
let earL = poly([(-150, -40), (-175, -205), (-40, -95)])
let earR = poly([(150, -40), (40, -95), (175, -205)])  // same winding as earL so fills union
let face = CGMutablePath()
face.move(to: CGPoint(x: 512 - 165, y: 610 - 95))
face.addQuadCurve(to: CGPoint(x: 512 + 165, y: 610 - 95), control: CGPoint(x: 512, y: 610 - 150))
face.addLine(to: CGPoint(x: 512 + 205, y: 610 + 45))
face.addQuadCurve(to: CGPoint(x: 512, y: 610 + 215), control: CGPoint(x: 512 + 120, y: 610 + 150))
face.addQuadCurve(to: CGPoint(x: 512 - 205, y: 610 + 45), control: CGPoint(x: 512 - 120, y: 610 + 150))
face.closeSubpath()

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: 10), blur: 22, color: rgb(0x000000, 0.45))
// A night-coloured outline separates the head from the tails.
for p in [earL, earR, face] as [CGPath] { ctx.addPath(p) }
ctx.setLineJoin(.round)
ctx.setLineWidth(22); ctx.setStrokeColor(rgb(0x1A1A40)); ctx.strokePath()
ctx.restoreGState()
for p in [earL, earR, face] as [CGPath] { ctx.addPath(p) }
ctx.setFillColor(rgb(0xF0782A)); ctx.fillPath()

// Face shading.
ctx.saveGState()
for p in [earL, earR, face] as [CGPath] { ctx.addPath(p) }
ctx.clip()
ctx.drawLinearGradient(gradient([rgb(0xFFA746), rgb(0xEE7426)]),
                       start: CGPoint(x: 512, y: 400), end: CGPoint(x: 512, y: 830), options: [])
ctx.restoreGState()

// Inner ears.
ctx.setFillColor(rgb(0x3A1E2E))
ctx.addPath(poly([(-137, -55), (-157, -168), (-70, -97)])); ctx.fillPath()
ctx.addPath(poly([(137, -55), (157, -168), (70, -97)])); ctx.fillPath()

// White cheeks and muzzle.
let muzzle = CGMutablePath()
muzzle.move(to: CGPoint(x: 512 - 205, y: 610 + 45))
muzzle.addQuadCurve(to: CGPoint(x: 512, y: 610 + 70), control: CGPoint(x: 512 - 90, y: 610 + 20))
muzzle.addQuadCurve(to: CGPoint(x: 512 + 205, y: 610 + 45), control: CGPoint(x: 512 + 90, y: 610 + 20))
muzzle.addQuadCurve(to: CGPoint(x: 512, y: 610 + 215), control: CGPoint(x: 512 + 120, y: 610 + 150))
muzzle.addQuadCurve(to: CGPoint(x: 512 - 205, y: 610 + 45), control: CGPoint(x: 512 - 120, y: 610 + 150))
ctx.addPath(muzzle); ctx.setFillColor(rgb(0xFFF6EC)); ctx.fillPath()

// Eyes: dark almonds with a glint.
for side: CGFloat in [-1, 1] {
    let eye = CGMutablePath()
    let cx = 512 + side * 78, cy: CGFloat = 610 + 2
    eye.move(to: CGPoint(x: cx - side * 38, y: cy + 10))
    eye.addQuadCurve(to: CGPoint(x: cx + side * 40, y: cy - 16), control: CGPoint(x: cx, y: cy - 30))
    eye.addQuadCurve(to: CGPoint(x: cx - side * 38, y: cy + 10), control: CGPoint(x: cx + side * 8, y: cy + 26))
    ctx.addPath(eye); ctx.setFillColor(rgb(0x24131C)); ctx.fillPath()
    ctx.setFillColor(rgb(0xFFFFFF, 0.9))
    ctx.fillEllipse(in: CGRect(x: cx + side * 6 - 7, y: cy - 12, width: 14, height: 14))
}

// Nose.
let nose = CGMutablePath()
nose.move(to: CGPoint(x: 512 - 26, y: 610 + 178))
nose.addQuadCurve(to: CGPoint(x: 512 + 26, y: 610 + 178), control: CGPoint(x: 512, y: 610 + 168))
nose.addQuadCurve(to: CGPoint(x: 512 - 26, y: 610 + 178), control: CGPoint(x: 512, y: 610 + 212))
ctx.addPath(nose); ctx.setFillColor(rgb(0x24131C)); ctx.fillPath()
ctx.restoreGState()  // head transform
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

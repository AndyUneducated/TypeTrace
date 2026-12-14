// Draws the TypeTrace app icon (direction B: rising bars followed by a text caret)
// and writes every size macOS needs into the asset catalog.
// Usage: swift tools/make_icon.swift
import AppKit

let outDir = "App/Resources/Assets.xcassets/AppIcon.appiconset"

func draw(size: CGFloat) -> NSBitmapImageRep {
    let px = Int(size)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    let s = size / 1024

    // macOS icon grid: 824pt rounded square centred on a 1024pt canvas.
    let plate = CGRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
    let platePath = CGPath(roundedRect: plate, cornerWidth: 186 * s, cornerHeight: 186 * s, transform: nil)

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10 * s), blur: 24 * s,
                  color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.28))
    ctx.addPath(platePath)
    ctx.setFillColor(CGColor(red: 0.31, green: 0.357, blue: 0.835, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(platePath)
    ctx.clip()
    let colors = [CGColor(red: 0.43, green: 0.49, blue: 0.97, alpha: 1),
                  CGColor(red: 0.24, green: 0.27, blue: 0.72, alpha: 1)] as CFArray
    let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: plate.midX, y: plate.maxY),
                           end: CGPoint(x: plate.midX, y: plate.minY), options: [])
    ctx.restoreGState()

    // Three rising bars, then the caret: "what you typed, and where you are now".
    let baseline = 300 * s
    let barWidth = 104 * s
    let gap = 48 * s
    let heights: [CGFloat] = [170, 290, 410]
    var x = 262 * s
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
    for h in heights {
        let bar = CGRect(x: x, y: baseline, width: barWidth, height: h * s)
        ctx.addPath(CGPath(roundedRect: bar, cornerWidth: 26 * s, cornerHeight: 26 * s, transform: nil))
        ctx.fillPath()
        x += barWidth + gap
    }
    let caretWidth = 36 * s
    let caret = CGRect(x: x + 8 * s, y: baseline - 38 * s, width: caretWidth, height: 500 * s)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.72))
    ctx.addPath(CGPath(roundedRect: caret, cornerWidth: caretWidth / 2, cornerHeight: caretWidth / 2, transform: nil))
    ctx.fillPath()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

struct Slot { let point: Int; let scale: Int }
let slots = [16, 32, 128, 256, 512].flatMap { [Slot(point: $0, scale: 1), Slot(point: $0, scale: 2)] }
var images: [String] = []
for slot in slots {
    let name = "icon_\(slot.point)x\(slot.point)\(slot.scale == 2 ? "@2x" : "").png"
    let rep = draw(size: CGFloat(slot.point * slot.scale))
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(outDir)/\(name)"))
    images.append("""
        { "idiom" : "mac", "size" : "\(slot.point)x\(slot.point)", "scale" : "\(slot.scale)x", "filename" : "\(name)" }
    """)
}
let contents = "{\n  \"images\" : [\n\(images.joined(separator: ",\n"))\n  ],\n  \"info\" : { \"author\" : \"xcode\", \"version\" : 1 }\n}\n"
try contents.write(toFile: "\(outDir)/Contents.json", atomically: true, encoding: .utf8)
try draw(size: 1024).representation(using: .png, properties: [:])!
    .write(to: URL(fileURLWithPath: "docs/images/icon.png"))
print("Wrote \(slots.count) icon sizes")

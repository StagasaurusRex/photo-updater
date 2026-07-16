import AppKit

let canvas: CGFloat = 1024
let outputPath = CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : "icon_1024.png"

func symbolImage(_ name: String, pointSize: CGFloat, weight: NSFont.Weight = .medium) -> NSImage {
    let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
    guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
        .withSymbolConfiguration(config) else {
        fatalError("missing symbol \(name)")
    }
    return image
}

func tinted(_ image: NSImage, _ color: NSColor) -> NSImage {
    let result = NSImage(size: image.size)
    result.lockFocus()
    image.draw(in: NSRect(origin: .zero, size: image.size))
    color.set()
    NSRect(origin: .zero, size: image.size).fill(using: .sourceAtop)
    result.unlockFocus()
    return result
}

func draw(_ image: NSImage, center: NSPoint, width: CGFloat) {
    let aspect = image.size.height / image.size.width
    let rect = NSRect(
        x: center.x - width / 2,
        y: center.y - width * aspect / 2,
        width: width,
        height: width * aspect
    )
    image.draw(in: rect)
}

guard let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: Int(canvas), pixelsHigh: Int(canvas),
    bitsPerSample: 8, samplesPerPixel: 4,
    hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0, bitsPerPixel: 0
) else { fatalError("could not create bitmap") }

NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

// Rounded-rect plate per the macOS icon grid: 824x824 centered on a 1024 canvas.
let plate = NSRect(x: 100, y: 100, width: 824, height: 824)
let squircle = NSBezierPath(roundedRect: plate, xRadius: 186, yRadius: 186)
let topColor = NSColor(calibratedRed: 0.45, green: 0.53, blue: 1.00, alpha: 1)
let bottomColor = NSColor(calibratedRed: 0.20, green: 0.16, blue: 0.62, alpha: 1)
NSGradient(starting: topColor, ending: bottomColor)!.draw(in: squircle, angle: -90)

// Photo frame, drawn as a white outline glyph.
let photo = tinted(symbolImage("photo", pointSize: 600, weight: .regular), .white)
draw(photo, center: NSPoint(x: 512, y: 560), width: 620)

// Favorite heart, sitting in the sky of the photo.
let heartColor = NSColor(calibratedRed: 1.00, green: 0.25, blue: 0.40, alpha: 1)
let heart = tinted(symbolImage("heart.fill", pointSize: 130), heartColor)
draw(heart, center: NSPoint(x: 660, y: 660), width: 130)

// Sync badge, bottom-right, overlapping the plate edge Xcode-style.
let badgeCenter = NSPoint(x: 716, y: 310)
let badgeRadius: CGFloat = 152
let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
shadow.shadowBlurRadius = 24
shadow.shadowOffset = NSSize(width: 0, height: -10)
NSGraphicsContext.current?.saveGraphicsState()
shadow.set()
NSColor.white.setFill()
NSBezierPath(ovalIn: NSRect(
    x: badgeCenter.x - badgeRadius, y: badgeCenter.y - badgeRadius,
    width: badgeRadius * 2, height: badgeRadius * 2
)).fill()
NSGraphicsContext.current?.restoreGraphicsState()

let arrows = tinted(symbolImage("arrow.triangle.2.circlepath", pointSize: 200, weight: .semibold), bottomColor)
draw(arrows, center: NSPoint(x: badgeCenter.x, y: badgeCenter.y + 6), width: 208)

NSGraphicsContext.restoreGraphicsState()

guard let png = rep.representation(using: .png, properties: [:]) else {
    fatalError("could not encode png")
}
try png.write(to: URL(fileURLWithPath: outputPath))
print("wrote \(outputPath)")

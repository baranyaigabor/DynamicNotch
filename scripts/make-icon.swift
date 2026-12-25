// Renders the AppIcon set from assets/logo-white.svg.
// Usage: swift scripts/make-icon.swift   (from the repository root)
import AppKit

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let output = root.appending(path: "DynamicNotch/Resources/Assets.xcassets/AppIcon.appiconset")
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
guard let logo = NSImage(contentsOf: root.appending(path: "assets/logo-white.svg")) else { fatalError("logo-white.svg not found") }
logo.size = CGSize(width: 512, height: 512)

func render(_ pixels: Int) throws -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
                                  hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let context = NSGraphicsContext.current!.cgContext
    context.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    let plate = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = NSBezierPath(roundedRect: plate, xRadius: 186, yRadius: 186)
    NSGradient(colors: [NSColor(white: 0.02, alpha: 1), NSColor(srgbRed: 0.12, green: 0.12, blue: 0.16, alpha: 1)])!.draw(in: shape, angle: 90)
    // Glass: a soft sheen in the upper half and a thin bright rim.
    context.saveGState()
    shape.addClip()
    NSGradient(colors: [NSColor(white: 1, alpha: 0.14), NSColor(white: 1, alpha: 0)])!
        .draw(in: NSBezierPath(ovalIn: CGRect(x: -80, y: 560, width: 1184, height: 620)), angle: -90)
    context.restoreGState()
    NSColor(white: 1, alpha: 0.18).setStroke()
    shape.lineWidth = 5
    shape.stroke()
    // The artwork is centred on (256, 259) in its 512 pt square, counted from the top.
    let side: CGFloat = 900
    logo.draw(in: CGRect(x: 512 - side / 2, y: 512 - side / 2 + side * 3 / 512, width: side, height: side))
    return bitmap.representation(using: .png, properties: [:])!
}

var images: [[String: String]] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(points)x\(points)@\(scale)x.png"
        try render(points * scale).write(to: output.appending(path: name))
        images.append(["idiom": "mac", "size": "\(points)x\(points)", "scale": "\(scale)x", "filename": name])
    }
}
let info: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: info, options: [.prettyPrinted, .sortedKeys]).write(to: output.appending(path: "Contents.json"))

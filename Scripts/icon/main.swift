import AppKit

// Draws the app icon at every size macOS wants and writes them as an .iconset
// folder, which `iconutil` turns into AppIcon.icns.
//
// Usage: make-icon <output.iconset>

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: make-icon <output.iconset>\n".utf8))
    exit(2)
}
let outputDirectory = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: colorSpace, components: [red, green, blue, alpha])!
}

let accentStart = color(0.30, 0.78, 1.00)
let accentEnd = color(0.54, 0.42, 1.00)

/// Draws the icon on a 1024-point canvas, scaled to `pixels`.
func drawIcon(pixels: Int) -> CGImage {
    let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                            space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(pixels) / 1024
    // Work in a 1024-point space with the origin at the top-left.
    context.translateBy(x: 0, y: CGFloat(pixels))
    context.scaleBy(x: scale, y: -scale)

    // The rounded square macOS icons sit in.
    let plate = CGRect(x: 100, y: 100, width: 824, height: 824)
    let platePath = CGPath(roundedRect: plate, cornerWidth: 186, cornerHeight: 186, transform: nil)

    // Soft shadow under the plate.
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -12 * scale), blur: 28 * scale, color: color(0, 0, 0, 0.35))
    context.addPath(platePath)
    context.setFillColor(color(0.05, 0.06, 0.12))
    context.fillPath()
    context.restoreGState()

    // Night-sky background.
    context.saveGState()
    context.addPath(platePath)
    context.clip()
    let sky = CGGradient(colorsSpace: colorSpace, colors: [
        color(0.13, 0.17, 0.36), color(0.07, 0.08, 0.19), color(0.03, 0.04, 0.09),
    ] as CFArray, locations: [0, 0.55, 1])!
    context.drawLinearGradient(sky, start: CGPoint(x: 512, y: plate.minY), end: CGPoint(x: 512, y: plate.maxY), options: [])

    // A glow behind the logo.
    let glow = CGGradient(colorsSpace: colorSpace, colors: [
        color(0.30, 0.70, 1.00, 0.42), color(0.45, 0.45, 1.00, 0.14), color(0.45, 0.45, 1.00, 0),
    ] as CFArray, locations: [0, 0.5, 1])!
    context.drawRadialGradient(glow, startCenter: CGPoint(x: 512, y: 512), startRadius: 0,
                               endCenter: CGPoint(x: 512, y: 512), endRadius: 430, options: [])
    context.restoreGState()

    // The logo: a wingsuit flyer.
    let markRect = CGRect(x: 226, y: 226, width: 572, height: 572)
    let mark = LogoGeometry.path(in: markRect)
    context.saveGState()
    context.setShadow(offset: .zero, blur: 46 * scale, color: color(0.30, 0.75, 1.00, 0.55))
    context.addPath(mark)
    context.setFillColor(accentStart)
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(mark)
    context.clip()
    let body = CGGradient(colorsSpace: colorSpace, colors: [
        color(0.62, 0.92, 1.00), accentStart, accentEnd,
    ] as CFArray, locations: [0, 0.35, 1])!
    context.drawLinearGradient(body, start: CGPoint(x: markRect.minX + 60, y: markRect.minY),
                               end: CGPoint(x: markRect.maxX - 40, y: markRect.maxY), options: [])
    context.restoreGState()

    // A thin light edge along the top of the plate.
    context.saveGState()
    context.addPath(platePath)
    context.clip()
    let edge = CGGradient(colorsSpace: colorSpace, colors: [
        color(1, 1, 1, 0.26), color(1, 1, 1, 0.02),
    ] as CFArray, locations: [0, 1])!
    context.addPath(platePath)
    context.setLineWidth(6)
    context.replacePathWithStrokedPath()
    context.clip()
    context.drawLinearGradient(edge, start: CGPoint(x: 512, y: plate.minY), end: CGPoint(x: 512, y: plate.midY), options: [])
    context.restoreGState()

    return context.makeImage()!
}

func writePNG(_ image: CGImage, named name: String) throws {
    let representation = NSBitmapImageRep(cgImage: image)
    guard let data = representation.representation(using: .png, properties: [:]) else {
        throw CocoaError(.fileWriteUnknown)
    }
    try data.write(to: outputDirectory.appendingPathComponent(name))
}

let sizes: [(name: String, pixels: Int)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
]
for size in sizes {
    try writePNG(drawIcon(pixels: size.pixels), named: size.name)
}
print("Wrote \(sizes.count) icon images to \(outputDirectory.path)")

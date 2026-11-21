import AppKit
import Foundation

let directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
func render(_ pixels: Int) -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: pixels * 4, bitsPerPixel: 32)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let context = NSGraphicsContext.current!.cgContext
    context.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    let rect = CGRect(x: 60, y: 60, width: 904, height: 904)
    let background = CGPath(roundedRect: rect, cornerWidth: 200, cornerHeight: 200, transform: nil)
    context.addPath(background)
    context.setFillColor(NSColor(srgbRed: 0.07, green: 0.11, blue: 0.16, alpha: 1).cgColor)
    context.fillPath()
    context.saveGState()
    context.addPath(background); context.clip()
    for radius in [180.0, 300.0, 420.0] {
        context.setStrokeColor(NSColor(srgbRed: 0.27, green: 0.87, blue: 0.72, alpha: 0.18).cgColor)
        context.setLineWidth(8)
        context.strokeEllipse(in: CGRect(x: 512 - radius, y: 512 - radius, width: radius * 2, height: radius * 2))
    }
    context.restoreGState()
    context.setStrokeColor(NSColor(srgbRed: 0.27, green: 0.87, blue: 0.72, alpha: 1).cgColor)
    context.setLineWidth(56); context.setLineCap(.round); context.setLineJoin(.round)
    context.move(to: CGPoint(x: 312, y: 332)); context.addLine(to: CGPoint(x: 312, y: 692))
    context.addLine(to: CGPoint(x: 712, y: 332)); context.addLine(to: CGPoint(x: 712, y: 692)); context.strokePath()
    for point in [CGPoint(x: 312, y: 692), CGPoint(x: 712, y: 332)] {
        context.setFillColor(NSColor(srgbRed: 0.69, green: 1, blue: 0.88, alpha: 1).cgColor)
        context.fillEllipse(in: CGRect(x: point.x - 38, y: point.y - 38, width: 76, height: 76))
    }
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])!
}
for size in [16, 32, 128, 256, 512] {
    try render(size).write(to: directory.appendingPathComponent("icon_\(size)x\(size).png"))
    try render(size * 2).write(to: directory.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
// Native ICNS container with PNG representations; avoids iconutil differences
// across Command Line Tools versions and introduces no extra runtime dependency.
func bigEndianWord(_ value: Int) -> Data {
    var number = UInt32(value).bigEndian
    return withUnsafeBytes(of: &number) { Data($0) }
}
var elements = Data()
for (kind, size) in [("icp4", 16), ("icp5", 32), ("icp6", 64), ("ic07", 128), ("ic08", 256), ("ic09", 512), ("ic10", 1024)] {
    let png = render(size)
    elements.append(Data(kind.utf8)); elements.append(bigEndianWord(png.count + 8)); elements.append(png)
}
var icns = Data("icns".utf8)
icns.append(bigEndianWord(elements.count + 8)); icns.append(elements)
try icns.write(to: directory.deletingLastPathComponent().appendingPathComponent("AppIcon.icns"))

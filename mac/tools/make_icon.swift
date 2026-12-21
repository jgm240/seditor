import AppKit
let out = CommandLine.arguments[1]
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
func render(_ px: Int) -> Data {
    let img = NSImage(size: NSSize(width: px, height: px))
    img.lockFocus()
    let s = CGFloat(px)
    let rect = NSRect(x: s * 0.06, y: s * 0.06, width: s * 0.88, height: s * 0.88)
    let path = NSBezierPath(roundedRect: rect, xRadius: s * 0.2, yRadius: s * 0.2)
    NSGradient(colors: [NSColor(calibratedRed: 0.36, green: 0.33, blue: 0.97, alpha: 1), NSColor(calibratedRed: 0.66, green: 0.34, blue: 0.98, alpha: 1)])!.draw(in: path, angle: -60)
    // our own pencil mark (not an SF Symbol)
    let pencil = NSBezierPath()
    func P(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: s * x, y: s * y) }
    pencil.move(to: P(0.05, 0.5)); pencil.line(to: P(0.22, 0.36)); pencil.line(to: P(0.78, 0.36)); pencil.line(to: P(0.78, 0.64)); pencil.line(to: P(0.22, 0.64)); pencil.close()
    pencil.append(NSBezierPath(roundedRect: NSRect(x: s * 0.82, y: s * 0.36, width: s * 0.13, height: s * 0.28), xRadius: s * 0.02, yRadius: s * 0.02))
    var t = AffineTransform(translationByX: s / 2, byY: s / 2); t.rotate(byDegrees: 45); t.translate(x: -s / 2, y: -s / 2)
    var scale = AffineTransform(translationByX: s / 2, byY: s / 2); scale.scale(0.78); scale.translate(x: -s / 2, y: -s / 2)
    pencil.transform(using: scale); pencil.transform(using: t)
    NSColor.white.setFill(); pencil.fill()
    img.unlockFocus()
    let rep = NSBitmapImageRep(data: img.tiffRepresentation!)!
    return rep.representation(using: .png, properties: [:])!
}
for (name, px) in [("16", 16), ("16@2x", 32), ("32", 32), ("32@2x", 64), ("128", 128), ("128@2x", 256), ("256", 256), ("256@2x", 512), ("512", 512), ("512@2x", 1024)] {
    try! render(px).write(to: URL(fileURLWithPath: "\(out)/icon_\(name.replacingOccurrences(of: "@2x", with: ""))x\(name.replacingOccurrences(of: "@2x", with: ""))\(name.contains("@2x") ? "@2x" : "").png"))
}

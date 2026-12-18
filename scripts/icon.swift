import AppKit

let base = URL(fileURLWithPath: CommandLine.arguments[1])
func rgb(_ n: Int) -> NSColor {
  NSColor(
    srgbRed: CGFloat(n >> 16) / 255, green: CGFloat((n >> 8) & 255) / 255,
    blue: CGFloat(n & 255) / 255, alpha: 1)
}
for size in [16, 32, 128, 256, 512] {
  for zoom in [1, 2] {
    let px = size * zoom
    let image = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: image)!
    NSGraphicsContext.current = context
    let g = context.cgContext
    g.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    g.setShadow(
      offset: CGSize(width: 0, height: -12), blur: 24,
      color: rgb(0x000000).withAlphaComponent(0.38).cgColor)
    let box = NSBezierPath(
      roundedRect: NSRect(x: 94, y: 94, width: 836, height: 836), xRadius: 192, yRadius: 192)
    rgb(0x171719).setFill()
    box.fill()
    g.setShadow(offset: .zero, blur: 0)
    NSGradient(starting: rgb(0x0d0e10), ending: rgb(0x343538))!.draw(in: box, angle: 90)
    NSColor.white.withAlphaComponent(0.17).setStroke()
    box.lineWidth = 5
    box.stroke()
    g.translateBy(x: 512, y: 512)
    for (i, c) in [0xC13228, 0xFF7048, 0xFFF9F1].enumerated() {
      g.saveGState()
      g.translateBy(x: CGFloat(i - 1) * 76, y: CGFloat(1 - i) * 12)
      g.rotate(by: CGFloat(1 - i) * 0.20)
      let shape = NSBezierPath()
      shape.move(to: NSPoint(x: -111, y: 201))
      shape.line(to: NSPoint(x: 193, y: 19))
      shape.curve(
        to: NSPoint(x: 193, y: -19), controlPoint1: NSPoint(x: 209, y: 9),
        controlPoint2: NSPoint(x: 209, y: -9))
      shape.line(to: NSPoint(x: -111, y: -201))
      shape.curve(
        to: NSPoint(x: -150, y: -180), controlPoint1: NSPoint(x: -131, y: -214),
        controlPoint2: NSPoint(x: -150, y: -203))
      shape.line(to: NSPoint(x: -150, y: 180))
      shape.curve(
        to: NSPoint(x: -111, y: 201), controlPoint1: NSPoint(x: -150, y: 203),
        controlPoint2: NSPoint(x: -131, y: 214))
      g.setShadow(
        offset: CGSize(width: -6, height: -4), blur: 16,
        color: rgb(0x000000).withAlphaComponent(0.26).cgColor)
      rgb(c).setFill()
      shape.fill()
      g.restoreGState()
    }
    NSGraphicsContext.current = nil
    let file = "icon_\(size)x\(size)" + (zoom == 1 ? "" : "@2x") + ".png"
    try image.representation(using: .png, properties: [:])!.write(
      to: base.appendingPathComponent(file))
  }
}

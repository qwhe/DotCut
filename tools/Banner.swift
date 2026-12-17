// Render the README's shortcut diagram using the app's own Swift logo.
import AppKit

@main struct Banner {
  static func main() throws {
    let ctx = CGContext(
      data: nil, width: 1600, height: 600, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let mint = 0x93F4CD
    let white = 0xF8FAFB
    func paint(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, _ color: Int) {
      ctx.setFillColor(DotSymbol.color(color))
      ctx.addPath(
        CGPath(
          roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r,
          transform: nil))
      ctx.fillPath()
    }
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    func text(
      _ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ color: Int,
      _ weight: NSFont.Weight, mono: Bool = false
    ) {
      let font =
        mono
        ? NSFont.monospacedSystemFont(ofSize: size, weight: weight)
        : NSFont.systemFont(ofSize: size, weight: weight)
      (s as NSString).draw(
        at: NSPoint(x: x, y: y),
        withAttributes: [.font: font, .foregroundColor: NSColor(cgColor: DotSymbol.color(color))!])
    }
    paint(0, 0, 1600, 600, 38, 0x101618)
    ctx.saveGState()
    ctx.translateBy(x: 1175, y: 555)
    ctx.scaleBy(x: 0.35, y: -0.35)
    ctx.translateBy(x: -154, y: -142)
    DotSymbol.draw(ctx, tile: false)
    ctx.restoreGState()
    text("Dot Cut", 75, 349, 126, white, .bold)
    text("剪长视频，从标记两端开始。", 85, 271, 44, mint, .semibold)
    text("MACOS   /   APPLE SILICON", 87, 510, 22, 0xA4B9B3, .medium, mono: true)
    paint(80, 75, 1440, 110, 18, 0x1C2528)
    paint(417, 75, 768, 110, 0, 0x1F483F)
    for i in 0..<174 {
      let t = Double(i)
      let x = CGFloat(i * 8 + 108)
      let h = CGFloat(9 + abs(sin(t * 0.18) * cos(t * 0.093) + 0.48 * sin(t * 0.83)) * 60)
      paint(x, 130 - h / 2, 4, h, 2, (x > 417 && x < 1185) ? mint : 0x607370)
    }
    for (x, key, label) in [(417, "F", "IN"), (1185, "J", "OUT")] {
      let px = CGFloat(x)
      paint(px - 2, 68, 4, 137, 2, white)
      paint(px - 22, 199, 44, 41, 9, mint)
      text(key, px - 8, 202, 26, 0x14221E, .bold, mono: true)
      text(label, px + 35, 204, 22, white, .semibold, mono: true)
    }
    let data = NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(
      using: .png, properties: [:])!
    try data.write(to: URL(fileURLWithPath: "docs/banner.png"))
  }
}

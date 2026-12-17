import AppKit
import CoreGraphics

struct DotSymbol {
  static func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
      srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
      blue: CGFloat(hex & 255) / 255, alpha: alpha)
  }
  static func draw(_ ctx: CGContext, tile: Bool, flat: Bool = false) {
    func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }
    func fill(_ path: CGPath, _ stops: [Int], _ a: CGPoint, _ b: CGPoint, _ loc: [CGFloat]? = nil) {
      ctx.saveGState()
      ctx.addPath(path)
      ctx.clip(using: .evenOdd)
      let gradient = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
        colors: stops.map { color($0) } as CFArray, locations: loc)!
      ctx.drawLinearGradient(
        gradient, start: a, end: b, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
      ctx.restoreGState()
    }
    func rim(_ p: CGPath, _ shade: Int, _ opacity: CGFloat, _ width: CGFloat) {
      ctx.addPath(p)
      ctx.setLineWidth(width)
      ctx.setStrokeColor(color(shade, opacity))
      ctx.strokePath()
    }
    if tile {
      let square = CGPath(
        roundedRect: CGRect(x: 92, y: 92, width: 840, height: 840), cornerWidth: 192,
        cornerHeight: 192, transform: nil)
      ctx.saveGState()
      ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 24, color: color(0x000000, 0.34))
      ctx.addPath(square)
      ctx.setFillColor(color(0x111319))
      ctx.fillPath()
      ctx.restoreGState()
      fill(square, [0x3A4147, 0x1C2027, 0x0B0E13], pt(370, 92), pt(644, 931), [0, 0.43, 1])
      rim(square, 0xFFFFFF, 0.18, 3)
      ctx.saveGState()
      ctx.addPath(square)
      ctx.clip()
      let light = CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
        colors: [color(0x4CE9B3, 0.12), color(0x23546E, 0)] as CFArray, locations: [0, 1])!
      ctx.drawRadialGradient(
        light, startCenter: pt(600, 810), startRadius: 10, endCenter: pt(600, 810), endRadius: 480,
        options: [])
      ctx.restoreGState()
    }
    ctx.saveGState()
    ctx.translateBy(x: 512, y: 512)
    ctx.rotate(by: 0.065)
    ctx.translateBy(x: -529, y: -515)
    let hand = CGMutablePath()
    hand.move(to: pt(327, 466))
    hand.addLine(to: pt(235, 290))
    hand.addCurve(to: pt(357, 222), control1: pt(193, 205), control2: pt(313, 137))
    hand.addLine(to: pt(459, 418))
    hand.addQuadCurve(to: pt(483, 415), control: pt(474, 445))
    hand.addLine(to: pt(549, 213))
    hand.addCurve(to: pt(684, 255), control1: pt(579, 123), control2: pt(715, 161))
    hand.addLine(to: pt(619, 452))
    hand.addCurve(to: pt(766, 615), control1: pt(674, 476), control2: pt(778, 562))
    hand.addCurve(to: pt(519, 834), control1: pt(754, 749), control2: pt(668, 834))
    hand.addCurve(to: pt(277, 655), control1: pt(403, 834), control2: pt(308, 766))
    hand.addLine(to: pt(259, 592))
    hand.addCurve(to: pt(327, 466), control1: pt(237, 522), control2: pt(268, 476))
    hand.closeSubpath()
    let thumb = CGMutablePath()
    thumb.move(to: pt(272, 640))
    thumb.addLine(to: pt(255, 577))
    thumb.addCurve(to: pt(379, 466), control1: pt(234, 488), control2: pt(306, 438))
    thumb.addLine(to: pt(506, 515))
    thumb.addCurve(to: pt(462, 636), control1: pt(585, 547), control2: pt(554, 665))
    thumb.addLine(to: pt(382, 610))
    thumb.addLine(to: pt(305, 650))
    thumb.closeSubpath()
    func pill(_ a: CGPoint, _ b: CGPoint, _ size: CGFloat) -> CGPath {
      let p = CGMutablePath()
      p.move(to: a)
      p.addLine(to: b)
      return p.copy(strokingWithWidth: size, lineCap: .round, lineJoin: .round, miterLimit: 1)
    }
    let ring = pill(pt(641, 483), pt(596, 573), 123)
    let pinky = pill(pt(759, 548), pt(718, 621), 108)
    let gap: CGFloat = flat ? 31 : 25
    func carve(_ p: CGPath, _ w: CGFloat) {
      ctx.saveGState()
      ctx.setBlendMode(.clear)
      ctx.addPath(p)
      ctx.setLineCap(.round)
      ctx.setLineJoin(.round)
      ctx.setLineWidth(w * 2)
      ctx.strokePath()
      ctx.restoreGState()
    }
    if tile && !flat {
      ctx.setShadow(offset: CGSize(width: 0, height: -16), blur: 23, color: color(0x000000, 0.43))
    }
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    fill(
      hand, [0xCCFFE3, 0x78FAC0, 0x23D8AB, 0x10BEB3], pt(390, 163), pt(625, 834), [0, 0.4, 0.78, 1])
    carve(ring, gap)
    fill(ring, [0xA5FFD6, 0x42E7B1], pt(602, 423), pt(657, 626))
    carve(pinky, gap)
    fill(pinky, [0x9AFFCF, 0x2DD9B6], pt(740, 487), pt(756, 659))
    let thumbGap = CGMutablePath()
    thumbGap.move(to: pt(303, 453))
    thumbGap.addCurve(to: pt(379, 466), control1: pt(334, 448), control2: pt(357, 457))
    thumbGap.addLine(to: pt(506, 515))
    thumbGap.addCurve(to: pt(462, 636), control1: pt(585, 547), control2: pt(554, 665))
    thumbGap.addLine(to: pt(399, 615))
    carve(thumbGap, gap)
    fill(
      thumb, [0xCCFFE3, 0x78FAC0, 0x23D8AB, 0x10BEB3], pt(390, 163), pt(625, 834),
      [0, 0.4, 0.78, 1])
    let dot = CGPath(ellipseIn: CGRect(x: 428, y: 199, width: 82, height: 82), transform: nil)
    fill(dot, [0xFFFFFF, 0xDDFFF2], pt(470, 199), pt(470, 281))
    ctx.endTransparencyLayer()
    ctx.restoreGState()
  }
}

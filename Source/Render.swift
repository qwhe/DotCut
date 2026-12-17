import AppKit

@main struct Renderer {
  static func main() throws {
    let dir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    func png(_ n: Int, _ tile: Bool) -> Data {
      let ctx = CGContext(
        data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
      ctx.translateBy(x: 0, y: CGFloat(n))
      let ratio = CGFloat(n) / (tile ? 1024 : 716)
      ctx.scaleBy(x: ratio, y: -ratio)
      if !tile { ctx.translateBy(x: -154, y: -142) }
      DotSymbol.draw(ctx, tile: tile, flat: n < 100)
      return NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(
        using: .png, properties: [:])!
    }
    func pack(_ type: String, _ body: Data) -> Data {
      var size = UInt32(body.count + 8).bigEndian
      return Data(type.utf8) + Data(bytes: &size, count: 4) + body
    }
    var data = Data()
    for (key, size) in [
      ("icp4", 16), ("icp5", 32), ("ic07", 128), ("ic08", 256), ("ic09", 512), ("ic10", 1024),
      ("ic11", 32), ("ic12", 64), ("ic13", 256), ("ic14", 512),
    ] {
      data += pack(key, png(size, true))
    }
    try pack("icns", data).write(to: dir.appendingPathComponent("DotCut.icns"))
    for size in [32, 64, 384, 1024] {
      try png(size, true).write(to: dir.appendingPathComponent("DotCut-\(size).png"))
    }
    try png(1024, false).write(to: dir.appendingPathComponent("DotMark.png"))
  }
}

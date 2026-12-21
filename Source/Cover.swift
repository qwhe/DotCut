import AppKit
import Foundation
import Vision

struct CoverPick {
  let time: Double
  let name: String?
  let artist: String?
  let source: String?
  let jpeg: Data
}
private struct CoverMetric {
  let time: Double, score: Double
  let card, slate: Bool
  let dark: Bool
  let signature: [UInt8]
  init(_ bytes: UnsafeBufferPointer<UInt8>, _ t: Double) {
    time = t
    var bright = 0
    var centre = 0
    var gold = 0
    var black = 0
    var edges = 0
    var gray = [UInt8](repeating: 0, count: 3600)
    for i in 0..<3600 {
      let p = i * 3
      let x = i % 80
      let y = i / 80
      let r = Int(bytes[p])
      let g = Int(bytes[p + 1])
      let b = Int(bytes[p + 2])
      let v = (r + 2 * g + b) / 4
      gray[i] = UInt8(v)
      if v < 25 { black += 1 }
      if v > 75 {
        bright += 1
        if x >= 5 && x < 75 && y >= 9 && y < 35 {
          centre += 1
          if r > 102 && g > 88 && b * 2 < g { gold += 1 }
        }
      }
      if x > 2 && y > 2 && x < 77 && y < 42 {
        edges += abs(v - Int(gray[i - 1])) + abs(v - Int(gray[i - 80]))
      }
    }
    let signal = StageSignal(bytes)
    slate = signal.slate
    let stage = signal.card || signal.slate
    dark = black > 3100 && centre > 16 && centre * 10 >= bright * 9
    card = stage || dark
    let peak = stage ? 160.0 : (dark ? 145.0 : 0)
    score =
      peak + min(80, Double(edges) / 2000) + min(14, Double(centre) / 10)
      + min(10, Double(gold) / 3) - (bright < 12 ? 120 : 0)
    signature = gray
  }
  func difference(_ f: CoverMetric) -> Double {
    var total = 0
    for i in signature.indices { total += abs(Int(signature[i]) - Int(f.signature[i])) }
    return Double(total) / 3600
  }
}

// Isolate the curved headline and straight team line on a gold-on-blue card.
// Keep the original preview untouched. Coordinates refer to a 16:9 card.
struct SlateLines {
  let image: CGImage
  init?(_ jpg: Data) {
    guard let source = CGImageSourceCreateWithData(jpg as CFData, nil),
      let frame = CGImageSourceCreateImageAtIndex(source, 0, nil),
      abs(Double(frame.width) / Double(frame.height) - 16.0 / 9) < 0.05
    else { return nil }
    let w = 1200
    let h = 675
    var rgb = [UInt8](repeating: 0, count: w * h * 4)
    let ok = rgb.withUnsafeMutableBytes { raw -> Bool in
      guard
        let ctx = CGContext(
          data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
      else { return false }
      ctx.draw(frame, in: CGRect(x: 0, y: 0, width: w, height: h))
      return true
    }
    guard ok else { return nil }
    let height = 320
    var mask = [UInt8](repeating: 255, count: w * height)
    func ink(_ x: Int, _ y: Int) -> Bool {
      let p = (y * w + x) * 4
      let r = Int(rgb[p])
      let g = Int(rgb[p + 1])
      let b = Int(rgb[p + 2])
      return r > 142 && g > 78 && g * 10 > b * 13 && r > b + 65
    }
    // Unroll the arc. Exclude the decorative frame above the credits.
    for x in 108..<1092 {
      let angle = Double(x - w / 2) / 1110
      let sx = sin(angle)
      let cy = cos(angle)
      for y in 0..<184 {
        let radius = 1220 - Double(y)
        let xx = 600 + Int((radius * sx).rounded())
        let yy = 1360 - Int((radius * cy).rounded())
        if yy < 376 && ink(xx, yy) { mask[y * w + x] = 0 }
      }
    }
    for x in 320..<880 { for y in 394..<444 where ink(x, y) { mask[(y - 160) * w + x] = 0 } }
    guard let provider = CGDataProvider(data: Data(mask) as CFData),
      let result = CGImage(
        width: w, height: height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w,
        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [], provider: provider, decode: nil,
        shouldInterpolate: false, intent: .defaultIntent)
    else { return nil }
    image = result
  }
  func recognize() -> (String?, String?) {
    let r = VNRecognizeTextRequest()
    r.recognitionLanguages = ["zh-Hans", "en-US"]
    r.usesLanguageCorrection = false
    r.recognitionLevel = .accurate
    r.minimumTextHeight = 0.055
    guard (try? VNImageRequestHandler(cgImage: image, options: [:]).perform([r])) != nil else {
      return (nil, nil)
    }
    func line(_ top: Bool) -> String? {
      let parts = (r.results ?? []).filter {
        top ? $0.boundingBox.midY > 0.42 : $0.boundingBox.midY < 0.32
      }
      .sorted { $0.boundingBox.midX < $1.boundingBox.midX }
      var result = ""
      for part in parts {
        guard let choice = part.topCandidates(1).first, choice.confidence >= 0.45 else {
          return nil
        }
        result += choice.string
      }
      let text = result.replacingOccurrences(of: " ", with: "")
      return (2...36).contains(text.count) && text.rangeOfCharacter(from: .letters) != nil
        ? text : nil
    }
    return (line(true), line(false))
  }
}

extension Job {
  func jpeg(_ doc: Doc, _ at: Double, width: Int = 0) throws -> Data {
    let pos = min(max(0, at), max(0, doc.duration - 1 / doc.fps))
    var args = [
      "-v", "error", "-nostdin", "-ss", String(pos), "-threads", "3", "-i", doc.url.path, "-map",
      "0:v:0", "-frames:v", "1", "-an",
    ]
    if width > 0 { args += ["-vf", "scale=min(iw\\,\(width)):-2"] }
    let data = try run(
      "ffmpeg", args + ["-threads", "2", "-q:v", "2", "-c:v", "mjpeg", "-f", "image2pipe", "-"])
    guard data.count > 100, data.starts(with: [255, 216]) else { throw Issue("未能提取封面，请重新选择画面。") }
    return data
  }
  private func readTitle(_ jpg: Data, dark: Bool, slate: Bool) -> (String?, String?) {
    let isolated = slate ? SlateLines(jpg)?.recognize() : nil
    if let isolated, isolated.0 != nil && isolated.1 != nil { return isolated }
    let r = VNRecognizeTextRequest()
    r.recognitionLanguages = ["zh-Hans", "en-US"]
    r.usesLanguageCorrection = false
    r.recognitionLevel = .accurate
    r.minimumTextHeight = 0.021
    guard (try? VNImageRequestHandler(data: jpg, options: [:]).perform([r])) != nil else {
      return isolated ?? (nil, nil)
    }
    var lines = [(CGRect, String)]()
    for obs in r.results ?? [] {
      let box = obs.boundingBox
      guard abs(box.midX - 0.5) < 0.36, box.midY > 0.22, box.midY < 0.84,
        let candidate = obs.topCandidates(1).first, candidate.confidence >= 0.62
      else { continue }
      let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
      if (2...46).contains(text.count), text.rangeOfCharacter(from: .letters) != nil {
        lines.append((box, text))
      }
    }
    if slate {
      let headings = lines.filter { $0.0.height > 0.09 && $0.0.midY > 0.46 && $0.0.midY < 0.76 }
        .sorted { $0.0.midX < $1.0.midX }
      let name = headings.map { $0.1 }.joined()
      let team = lines.filter { abs($0.0.midX - 0.5) < 0.08 && abs($0.0.midY - 0.37) < 0.032 }.max {
        $0.0.height < $1.0.height
      }
      return (isolated?.0 ?? (name.isEmpty ? nil : name), isolated?.1 ?? team?.1)
    }
    let titles = lines.filter { $0.0.height > 0.065 && $0.0.midY > 0.4 && $0.0.midY < 0.81 }
    guard let title = titles.max(by: { $0.0.height < $1.0.height }) else { return (nil, nil) }
    let performers = lines.filter { box, _ in
      box.midY < title.0.midY - 0.05 && box.midY > 0.30 && box.height >= 0.025
        && box.height < title.0.height && (dark || abs(box.midX - 0.5) < 0.16)
    }
    return (title.1, performers.max(by: { $0.0.height < $1.0.height })?.1)
  }
  // A cached preview does not imply that a previous naming attempt succeeded.
  func prepareCover(_ d: Doc, _ cut: Cut) throws -> CoverPick {
    var original = cut
    if let t = cut.initialStart {
      original.a = t
      original.b = min(d.duration, max(cut.b, t + 1))
    }
    guard let t = cut.cover else { return try pickCover(d, original) }
    let lookup = cut.needsTitle ? try? pickCover(d, original) : nil
    if let lookup, abs(t - lookup.time) < 0.001 { return lookup }
    return CoverPick(
      time: t, name: lookup?.name, artist: lookup?.artist, source: lookup?.source,
      jpeg: try jpeg(d, t, width: 1280))
  }
  func pickCover(_ d: Doc, _ c: Cut) throws -> CoverPick {
    let span = min(9, c.b - c.a)
    let bytes = try run(
      "ffmpeg",
      [
        "-v", "error", "-nostdin", "-ss", String(c.a), "-threads", "3", "-i", d.url.path, "-t",
        String(span), "-map", "0:v:0", "-an", "-vf", "fps=3,scale=80:45:flags=area,format=rgb24",
        "-f", "rawvideo", "-",
      ])
    var list = [CoverMetric]()
    bytes.withUnsafeBytes { buf in
      let raw = buf.bindMemory(to: UInt8.self)
      for i in 0..<(raw.count / 10800) {
        let n = i * 10800
        let pix = UnsafeBufferPointer(rebasing: raw[n..<(n + 10800)])
        list.append(CoverMetric(pix, c.a + (Double(i) + 0.5) / 3))
      }
    }
    var winner: CoverMetric?
    var high = -Double.infinity
    for i in list.indices {
      let f = list[i]
      let diff = max(
        i > 0 ? f.difference(list[i - 1]) : 18, i + 1 < list.count ? f.difference(list[i + 1]) : 18)
      let quality = f.score - min(24, diff * 2) - min(12, abs(f.time - c.a - 2) * 2)
      if quality > high {
        high = quality
        winner = f
      }
    }
    let t = min(c.b - 1 / d.fps, winner?.time ?? (c.a + c.b) / 2)
    let data = try jpeg(d, t, width: 1600)
    let text = readTitle(data, dark: winner?.dark ?? false, slate: winner?.slate ?? false)
    return CoverPick(
      time: t, name: text.0, artist: text.1, source: text.0 == nil ? nil : "文字识别 · 待确认", jpeg: data)
  }
}

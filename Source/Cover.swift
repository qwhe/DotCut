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
  let card: Bool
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
  private func readTitle(_ jpg: Data, dark: Bool) -> (String?, String?) {
    let r = VNRecognizeTextRequest()
    r.recognitionLanguages = ["zh-Hans", "en-US"]
    r.usesLanguageCorrection = false
    r.recognitionLevel = .accurate
    r.minimumTextHeight = 0.021
    guard (try? VNImageRequestHandler(data: jpg, options: [:]).perform([r])) != nil else {
      return (nil, nil)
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
    let titles = lines.filter { $0.0.height > 0.065 && $0.0.midY > 0.4 && $0.0.midY < 0.81 }
    guard let title = titles.max(by: { $0.0.height < $1.0.height }) else { return (nil, nil) }
    let performers = lines.filter { box, _ in
      box.midY < title.0.midY - 0.05 && box.midY > 0.30 && box.height >= 0.025
        && box.height < title.0.height && (dark || abs(box.midX - 0.5) < 0.16)
    }
    return (title.1, performers.max(by: { $0.0.height < $1.0.height })?.1)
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
    let text = readTitle(data, dark: winner?.dark ?? false)
    return CoverPick(
      time: t, name: text.0, artist: text.1, source: text.0 == nil ? nil : "文字识别 · 待确认", jpeg: data)
  }
}

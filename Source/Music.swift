import Foundation

// Time-aligned music evidence from the centre and stereo difference channels.
private struct SoundScan {
  var bytes = Data(), music = [Bool](), width = [Double]()
  mutating func feed(_ chunk: Data) {
    bytes.append(chunk)
    let samples = bytes.count / 32000
    if samples == 0 { return }
    bytes.withUnsafeBytes { raw in
      let pcm = raw.bindMemory(to: Int16.self)
      for sec in 0..<samples {
        var sum = 0.0
        var diff = 0.0
        for block in 0..<10 {
          let k = sec * 16000 + block * 1600
          var m = 0.0
          var s = 0.0
          for p in stride(from: k, to: k + 1600, by: 2) {
            let l = Double(pcm[p])
            let r = Double(pcm[p + 1])
            m += (l + r) * (l + r)
            s += (l - r) * (l - r)
          }
          sum += log10(m / (800 * 65536.0 * 65536) + 1e-10)
          diff += log10(s / (800 * 65536.0 * 65536) + 1e-10)
        }
        width.append(diff)
        music.append(diff - sum > -16 && diff > -37)
      }
    }
    bytes = Data(bytes.dropFirst(samples * 32000))
  }
  func spans() -> [Range<Int>] {
    var groups = [Range<Int>]()
    var count = 0
    for i in music.indices {
      if i == 0 {
        count = music.prefix(7).filter { $0 }.count
      } else {
        if i >= 7 && music[i - 7] { count -= 1 }
        if i + 6 < music.count && music[i + 6] { count += 1 }
      }
      guard count >= 8 else { continue }
      if let last = groups.last, i - last.upperBound <= 18 {
        groups[groups.count - 1] = last.lowerBound..<(i + 1)
      } else {
        groups.append(i..<(i + 1))
      }
    }
    return groups.filter {
      $0.count >= 78 && $0.count < 1500 && music[$0].filter { $0 }.count * 2 > $0.count
    }
  }
}

private struct CueFrame {
  let t: Double
  var slate: Bool
  var blank: Bool
  var colour: [UInt8]
  var layout: [UInt8]
  init(_ p: UnsafeBufferPointer<UInt8>, time: Double) {
    t = time
    var dark = 0
    var white = 0
    var centre = 0
    var tags = [UInt8](repeating: 0, count: 14400)
    var grid = [Int](repeating: 0, count: 180)
    for i in 0..<14400 {
      let r = Int(p[i * 3])
      let g = Int(p[i * 3 + 1])
      let b = Int(p[i * 3 + 2])
      let x = i % 160
      let y = i / 160
      let h = r + g + b
      if h < 72 { dark += 1 }
      if h > 180 {
        white += 1
        if x >= 18 && x < 142 && y >= 18 && y < 72 { centre += 1 }
      }
      if max(r, g, b) > 118 && max(r, g, b) - min(r, g, b) > 58 {
        let key = (r > 110 ? 4 : 0) + (g > 110 ? 2 : 0) + (b > 110 ? 1 : 0)
        if key != 7 { tags[i] = UInt8(key) }
      }
      let k = (y / 15 * 10 + x / 16) * 3
      grid[k] += r
      grid[k + 1] += g
      grid[k + 2] += b
    }
    colour = tags
    layout = grid.map { UInt8($0 / 240) }
    blank = dark > 14000 && white < 50
    slate = dark > 12500 && centre >= 85 && centre * 10 >= white * 9
  }
  func similar(_ other: CueFrame) -> Bool {
    var err = 0
    for i in layout.indices {
      err += abs(Int(layout[i]) - Int(other.layout[i]))
      if err > layout.count * 10 { return false }
    }
    return true
  }
}
private struct Performance {
  var core: Range<Int>
  var lead: [CueFrame]
  var tail: [CueFrame]
  // Prefer a centred title fading in on black, before any credits.
  func title() -> Double? {
    guard lead.count >= 4 else { return nil }
    for i in 0...(lead.count - 4) where lead[i].slate {
      if lead[i...i + 3].filter({ $0.slate }).count >= 3 && (i == 0 || !lead[i - 1].slate) {
        let fade = i > 0 && lead[i - 1].blank
        if fade || lead[i].t >= Double(core.lowerBound - 23) {
          return max(0, lead[i].t - (fade ? 0.5 : 0.72))
        }
      }
    }
    return nil
  }
  // Look for a matching sequence in other lead-ins, even for full-colour animation.
  func repeated(in all: [Performance]) -> Double? {
    guard lead.count >= 4 else { return nil }
    for i in 0...(lead.count - 4) where lead[i].t < Double(core.lowerBound + 4) && !lead[i].blank {
      let values = lead[i].layout
      guard Int(values.max()!) - Int(values.min()!) > 65 else { continue }
      var count = 1
      for other in all where other.core != core && other.lead.count >= 4 {
        for j in 0...(other.lead.count - 4) where abs(lead[i].t - other.lead[j].t) > 50 {
          if (0..<4).allSatisfy({ lead[i + $0].similar(other.lead[j + $0]) }) {
            count += 1
            break
          }
        }
      }
      if count >= max(2, (all.count + 1) / 2) { return max(0, lead[i].t - 0.25) }
    }
    return nil
  }
  // Learn where fixed-colour graphics return after performances, across the entire frame.
  static func learn(_ all: [Performance]) -> [(Int, UInt8)] {
    var pre = [Int](repeating: 0, count: 14400 * 7)
    var post = pre
    var a = 0
    var b = 0
    for item in all {
      for frame in item.tail {
        let offset = frame.t - Double(item.core.upperBound)
        guard offset < -8 || offset >= 24 else { continue }
        let before = offset < 0
        if before { a += 1 } else { b += 1 }
        for (i, key) in frame.colour.enumerated() where key != 0 {
          if before { pre[i * 7 + Int(key)] += 1 } else { post[i * 7 + Int(key)] += 1 }
        }
      }
    }
    guard min(a, b) > 20 else { return [] }
    let weights = post.indices.map {
      Double(post[$0]) / Double(b) - 2 * Double(pre[$0]) / Double(a)
    }
    let floor = max(0.22, (weights.max() ?? 0) * 0.60)
    return weights.indices.filter { weights[$0] > floor }.map { ($0 / 7, UInt8($0 % 7)) }
  }
  func returnTime(_ spots: [(Int, UInt8)], _ width: [Double]) -> Double? {
    guard spots.count >= 12 else { return nil }
    let hits = tail.filter { frame in
      guard frame.t >= Double(core.upperBound - 2) && frame.t <= Double(core.upperBound + 32) else {
        return false
      }
      return spots.filter { frame.colour[$0.0] == $0.1 }.count * 10 >= spots.count * 6
    }
    for h in hits {
      let next = hits.filter { $0.t > h.t && $0.t <= h.t + 3 }
      if next.count >= 2 || (next.count == 1 && next[0].t == h.t + 0.5) { return h.t }
      // Ignore a single mid-song caption during a stripped-down vocal break.
      let stop = min(width.count, Int(h.t))
      if stop >= 3 && width[(stop - 3)..<stop].allSatisfy({ $0 > -50 })
        && h.t >= Double(core.upperBound + 3)
        && hits.filter({ $0.t > h.t && $0.t <= h.t + 7 }).count >= 2
      {
        return h.t
      }
    }
    return nil
  }
}

extension Job {
  private func window(_ d: Doc, _ range: Range<Int>) throws -> [CueFrame] {
    let first = max(0, range.lowerBound)
    let bytes = try run(
      "ffmpeg",
      [
        "-nostdin", "-v", "error", "-ss", String(first), "-threads", "5", "-skip_frame", "noref",
        "-i", d.url.path, "-t", String(range.upperBound - first), "-map", "0:v:0", "-an", "-vf",
        "fps=2,scale=160:90:flags=fast_bilinear,format=rgb24", "-f", "rawvideo", "-",
      ])
    return bytes.withUnsafeBytes { raw in
      let p = raw.bindMemory(to: UInt8.self)
      var frames = [CueFrame]()
      for i in 0..<(p.count / 43200) {
        let offset = i * 43200
        let time = Double(first) + Double(i) * 0.5
        let pix = UnsafeBufferPointer<UInt8>(rebasing: p[offset..<(offset + 43200)])
        frames.append(CueFrame(pix, time: time))
      }
      return frames
    }
  }
  private func snap(_ d: Doc, _ t: Double) throws -> Double {
    let first = max(0, t - 0.86)
    let bytes = try run(
      "ffmpeg",
      [
        "-nostdin", "-v", "error", "-ss", String(first), "-threads", "4", "-i", d.url.path, "-t",
        "1.35", "-an", "-vf", "fps=25,scale=64:36,format=gray", "-f", "rawvideo", "-",
      ])
    return bytes.withUnsafeBytes { raw in
      let px = raw.bindMemory(to: UInt8.self)
      let n = 64 * 36
      var best = 24.0
      var at = t
      for i in 1..<max(1, px.count / n) {
        let time = first + Double(i) / 25
        var total = 0
        for k in 0..<n { total += abs(Int(px[n * i + k]) - Int(px[n * (i - 1) + k])) }
        let score = Double(total) / Double(n) - abs(time - t) * 17
        if score > best {
          best = score
          at = time
        }
      }
      return (at * d.fps).rounded() / d.fps
    }
  }
  func performances(_ d: Doc, _ report: @escaping (Double, String) -> Void) throws -> [Cut] {
    guard d.audio, d.duration >= 170 else { return [] }
    var sound = SoundScan()
    var last = -10
    report(0, "正在分析声音")
    _ = try run(
      "ffmpeg",
      [
        "-nostdin", "-v", "error", "-i", d.url.path, "-map", "0:a:0", "-ac", "2", "-ar", "8000",
        "-f", "s16le", "-",
      ]
    ) { chunk in
      sound.feed(chunk)
      if sound.music.count - last >= 10 {
        last = sound.music.count
        report(
          min(0.29, Double(last) / d.duration * 0.29),
          "正在分析声音 · " + stamp(Double(last)) + " / " + stamp(d.duration))
      }
    }
    let spans = sound.spans()
    guard spans.count >= 2, spans.count <= 60 else { return [] }
    var all = [Performance]()
    for (i, span) in spans.enumerated() {
      let label = " · \(i+1) / \(spans.count)"
      report(0.30 + 0.59 * Double(i) / Double(spans.count), "正在对比开场画面" + label)
      let lead = try window(d, (span.lowerBound - 45)..<(span.lowerBound + 12))
      report(0.30 + 0.59 * (Double(i) + 0.4) / Double(spans.count), "正在查找演出结尾" + label)
      let tail = try window(d, (span.upperBound - 36)..<(span.upperBound + 58))
      all.append(Performance(core: span, lead: lead, tail: tail))
    }
    report(0.90, "正在比对重复画面")
    let spots = Performance.learn(all)
    let starts = all.map { $0.title() ?? $0.repeated(in: all) }
    let ends = all.map { $0.returnTime(spots, sound.width) }
    guard starts.compactMap({ $0 }).count >= 2 || ends.compactMap({ $0 }).count >= 2 else {
      return []
    }
    var result = [Cut]()
    for i in all.indices where starts[i] != nil || ends[i] != nil {
      if stopped { throw Issue("已取消") }
      let a = max(result.last?.b ?? 0, starts[i] ?? Double(all[i].core.lowerBound) - 8)
      report(0.91 + 0.08 * Double(i) / Double(all.count), "正在核对切点 · \(i+1) / \(all.count)")
      let b = min(
        d.duration, try ends[i].map { try snap(d, $0) } ?? Double(all[i].core.upperBound) + 5)
      if b - a < 30 { continue }
      let note = starts[i] == nil ? "请核对开头" : (ends[i] == nil ? "请核对结尾" : "音乐与画面 · 待确认")
      result.append(Cut(name: String(format: "舞台 %02d", result.count + 1), a: a, b: b, note: note))
    }
    return result
  }
}

extension Job {
  func autoCuts(_ d: Doc, _ dir: URL, _ update: @escaping (Double, String) -> Void) throws -> [Cut]
  {
    var used = 0.0
    let concerts = try performances(d) { p, msg in
      used = p < 0.30 ? p * 0.60 : 0.18 + (p - 0.30) * 0.48
      update(used, msg)
    }
    // A theme song and closing credits alone are not evidence of a concert.
    let middle = (d.duration * 0.15)..<(d.duration * 0.85)
    let interior = concerts.contains { $0.b > middle.lowerBound && $0.a < middle.upperBound }
    if interior {
      update(1, "正在整理演出片段")
      return concerts
    }
    let from = used
    update(from, "正在扫描片头和转场")
    return try scan(d, dir, musicFallback: concerts) { p in
      update(
        from + (1 - from) * p,
        p >= 0.95
          ? "正在核对片段边界" : "正在扫描片头和转场 · " + stamp(p * d.duration / 0.95) + " / " + stamp(d.duration))
    }
  }
}

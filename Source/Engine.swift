import AVFoundation
import AppKit
import CryptoKit
import Foundation
import Vision

struct Cut: Identifiable, Codable {
  var id = UUID()
  var name: String
  var a: Double
  var b: Double
  var note: String
  var enabled = false
  var omit: [Span] = []
  var cover: Double?
  var artist: String?
  var titleSource: String?
  var named: Bool?
  var userCover: Bool?
  var initialStart: Double?
  var displayName: String { [name, artist ?? ""].filter { !$0.isEmpty }.joined(separator: " - ") }
  var duration: Double { b - a - omit.reduce(0) { $0 + $1.b - $1.a } }
  var valid: Bool {
    var cursor = a
    for r in omit {
      if r.a <= cursor || r.b <= r.a || r.b >= b { return false }
      cursor = r.b
    }
    return a >= 0 && duration > 0.15
      && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }
}
struct Span: Codable {
  let a: Double
  let b: Double
}
struct Doc: Codable, Identifiable {
  var id = UUID()
  var url: URL
  var duration: Double
  var fps: Double
  var audio: Bool
  var fingerprint: String
  var cuts: [Cut]
  var hevc: Bool? = nil
  var previewURL: URL? = nil
  var playback: URL { previewURL ?? url }
}
struct Issue: LocalizedError {
  let errorDescription: String?
  init(_ text: String) { errorDescription = text }
}
func stamp(_ x: Double, _ fine: Bool = false) -> String {
  let t = Int((max(x, 0) * 1000).rounded())
  return String(format: "%02d:%02d:%02d", t / 3_600_000, t / 60000 % 60, t / 1000 % 60)
    + (fine ? String(format: ".%03d", t % 1000) : "")
}
func parse(_ text: String) -> Double? {
  let v = text.replacingOccurrences(of: "：", with: ":").components(separatedBy: ":")
  guard v.count <= 3 else { return nil }
  var t = 0.0
  for (i, p) in v.enumerated() {
    guard let n = Double(p), n.isFinite, n >= 0, n < 10_000_000, i == 0 || n < 60 else {
      return nil
    }
    t = t * 60 + n
  }
  return t
}
func fingerprint(_ url: URL) throws -> String {
  let file = try FileHandle(forReadingFrom: url)
  defer { try? file.close() }
  let n = try file.seekToEnd()
  var hash = SHA256()
  for offset in [0, n / 2, n > 65536 ? n - 65536 : 0] {
    try file.seek(toOffset: offset)
    hash.update(data: try file.read(upToCount: 65536) ?? Data())
  }
  return hash.finalize().prefix(12).map { String(format: "%02x", $0) }.joined()
}
final class Job: @unchecked Sendable {
  private let lock = NSLock()
  private var proc: Process?
  private var flag = false
  var stopped: Bool { lock.withLock { flag } }
  func stop() {
    lock.withLock {
      flag = true
      if let p = proc, p.isRunning { p.terminate() }
    }
  }
  func run(_ exe: String, _ args: [String], chunk: ((Data) -> Void)? = nil) throws -> Data {
    let p = Process()
    let pipe = Pipe()
    guard
      let path = ["/opt/homebrew/bin/", "/usr/local/bin/", "/usr/bin/"].map({ $0 + exe }).first(
        where: { FileManager.default.isExecutableFile(atPath: $0) })
    else { throw Issue("找不到 \(exe)，请检查 FFmpeg 安装。") }
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    p.standardOutput = pipe
    let err = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try Data().write(to: err)
    let log = try FileHandle(forWritingTo: err)
    defer {
      try? log.close()
      try? FileManager.default.removeItem(at: err)
    }
    p.standardError = log
    p.standardInput = FileHandle.nullDevice
    try lock.withLock {
      if flag { throw Issue("操作已取消") }
      try p.run()
      proc = p
    }
    var result = Data()
    while true {
      let block = pipe.fileHandleForReading.availableData
      if block.isEmpty { break }
      if let fn = chunk { fn(block) } else { result.append(block) }
    }
    p.waitUntilExit()
    lock.withLock { proc = nil }
    if stopped { throw Issue("操作已取消") }
    guard p.terminationStatus == 0 else {
      throw Issue(String((try? String(contentsOf: err, encoding: .utf8))?.suffix(450) ?? "无法处理视频"))
    }
    return result
  }
  func probe(_ url: URL) throws -> Doc {
    let data = try run(
      "ffprobe",
      [
        "-v", "error", "-show_entries",
        "format=duration:stream=codec_type,avg_frame_rate,codec_name", "-of", "json", url.path,
      ])
    guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
      let meta = obj["format"] as? [String: Any],
      let du = Double(meta["duration"] as? String ?? ""), du.isFinite, du > 0.15,
      let tracks = obj["streams"] as? [[String: Any]],
      let video = tracks.first(where: { $0["codec_type"] as? String == "video" })
    else { throw Issue("没有找到可用的视频轨道或时长。") }
    let hz = (video["avg_frame_rate"] as? String ?? "").split(separator: "/").compactMap {
      Double($0)
    }
    let fps = hz.count == 2 && hz[1] > 0 && hz[0] > 0 ? hz[0] / hz[1] : 25
    return Doc(
      url: url, duration: du, fps: fps,
      audio: tracks.contains { $0["codec_type"] as? String == "audio" },
      fingerprint: try fingerprint(url), cuts: [], hevc: video["codec_name"] as? String == "hevc")
  }
}

final class Reader {
  var stageFrames = [StageSignal]()
  var count: Int { stageFrames.count }
  func frame(_ rgb: UnsafeBufferPointer<UInt8>) { stageFrames.append(StageSignal(rgb)) }
  func read(_ bytes: Data) {
    bytes.withUnsafeBytes { raw in
      let buffer = raw.bindMemory(to: UInt8.self)
      for i in stride(from: 0, to: raw.count - 10799, by: 10800) {
        frame(UnsafeBufferPointer(rebasing: buffer[i..<(i + 10800)]))
      }
    }
  }
}
extension Job {
  func scan(_ doc: Doc, _ dir: URL, progress: @escaping (Double) -> Void) throws -> [Cut] {
    let reader = Reader()
    var buffer = Data()
    _ = try run(
      "ffmpeg",
      [
        "-v", "error", "-nostdin", "-threads", "6", "-skip_frame", "noref", "-i", doc.url.path,
        "-map", "0:v:0", "-an", "-vf", "fps=1,scale=80:45:flags=fast_bilinear,format=rgb24", "-f",
        "rawvideo", "-",
      ]
    ) { b in
      buffer.append(b)
      if buffer.count >= 10800 {
        let n = buffer.count / 10800 * 10800
        reader.read(buffer.prefix(n))
        buffer = Data(buffer.dropFirst(n))
        if reader.count % 10 < 7 { progress(min(0.95, 0.95 * Double(reader.count) / doc.duration)) }
      }
    }
    guard Double(reader.count) > doc.duration * 0.95 else { throw Issue("未能扫描到片尾，可以手动标记范围。") }
    let matches = reader.stageRanges()
    if !matches.isEmpty { return try stageCuts(doc, matches, progress) }
    return []
  }
}

extension Job {
  // AVFoundation writes MP4 edit lists so the player can skip the decoder preroll.
  // Restrict this to simple tracks. Precise mode never copies hidden source frames.
  private func copyRange(_ doc: Doc, _ cut: Cut, _ temp: URL, _ tick: (Double) -> Void) throws {
    let asset = AVURLAsset(url: doc.playback)
    let video = asset.tracks(withMediaType: .video)
    let audio = asset.tracks(withMediaType: .audio)
    guard asset.isPlayable, video.count == 1, video[0].isPlayable,
      audio.count == (doc.audio ? 1 : 0), asset.tracks.count == video.count + audio.count,
      let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough),
      session.supportedFileTypes.contains(.mp4)
    else { throw Issue("素材需要精确导出") }
    session.outputURL = temp
    session.outputFileType = .mp4
    session.timeRange = CMTimeRange(
      start: CMTime(seconds: cut.a, preferredTimescale: 90000),
      duration: CMTime(seconds: cut.duration, preferredTimescale: 90000))
    let done = DispatchSemaphore(value: 0)
    session.exportAsynchronously { done.signal() }
    while done.wait(timeout: .now() + 0.18) == .timedOut {
      if stopped { session.cancelExport() } else { tick(Double(session.progress)) }
    }
    guard session.status == .completed, !stopped else { throw Issue("无法直接复制音画") }
    let result = AVURLAsset(url: temp)
    let tolerance = max(0.045, 1 / doc.fps)
    guard result.isPlayable, result.tracks(withMediaType: .video).first?.isPlayable == true,
      result.tracks(withMediaType: .video).count == 1,
      result.tracks(withMediaType: .audio).count == audio.count,
      result.tracks.allSatisfy({
        abs($0.timeRange.start.seconds) < tolerance
          && abs($0.timeRange.end.seconds - cut.duration) < tolerance
      })
    else { throw Issue("请改用精确导出") }
  }
  private func withProgress(_ args: [String], _ seconds: Double, _ tick: @escaping (Double) -> Void)
    throws
  {
    var pending = ""
    _ = try run("ffmpeg", ["-nostats", "-progress", "pipe:1"] + args) { block in
      pending += String(decoding: block, as: UTF8.self)
      while let i = pending.firstIndex(of: "\n") {
        let line = String(pending[..<i])
        pending.removeSubrange(...i)
        if line.hasPrefix("out_time_us="), let v = Double(line.dropFirst(12)) {
          tick(min(1, max(0, v / 1e6 / seconds)))
        }
      }
    }
  }
  func export(
    _ doc: Doc, _ cut: Cut, _ dir: URL, precise: Bool, verify: Bool, jpg: Bool = false,
    progress: @escaping (Double) -> Void = { _ in }, report: (String) -> Void
  ) throws -> URL {
    guard cut.valid, cut.b <= doc.duration + 0.001 else {
      throw Issue("请检查「\(cut.name)」的时间范围或插播标记。")
    }
    guard try fingerprint(doc.url) == doc.fingerprint else { throw Issue("源文件已变化，请重新导入。") }
    let safe = String(
      cut.displayName.components(
        separatedBy: CharacterSet(charactersIn: "/:\\").union(.controlCharacters)
      ).joined(separator: "-").trimmingCharacters(in: CharacterSet(charactersIn: ". ")).prefix(60))
    guard !safe.isEmpty else { throw Issue("请填写有效的片段名称。") }
    let temp = dir.appendingPathComponent(".dotcut-\(UUID().uuidString).mp4")
    defer { try? FileManager.default.removeItem(at: temp) }
    var args = ["-nostdin", "-n", "-v", "error", "-xerror"]
    let encode = precise || !cut.omit.isEmpty
    let starts = [cut.a] + cut.omit.map { $0.b }
    let stops = cut.omit.map { $0.a } + [cut.b]
    if encode {
      var spec = ""
      var links = ""
      for i in starts.indices {
        args += [
          "-ss", String(starts[i]), "-t", String(stops[i] - starts[i]), "-threads", "3", "-i",
          doc.url.path,
        ]
        spec += "[\(i):v:0]setpts=PTS-STARTPTS[v\(i)];"
        links += "[v\(i)]"
        if doc.audio {
          spec += "[\(i):a:0]asetpts=PTS-STARTPTS[a\(i)];"
          links += "[a\(i)]"
        }
      }
      spec +=
        links + "concat=n=\(starts.count):v=1:a=\(doc.audio ? 1:0)[out]"
        + (doc.audio ? "[sound]" : "")
      args += ["-filter_complex", spec, "-map", "[out]"]
      if doc.audio { args += ["-map", "[sound]", "-c:a", "aac", "-b:a", "192k"] }
      args += [
        "-c:v", "libx264", "-threads", "6", "-preset", "veryfast", "-crf", "17", "-pix_fmt",
        "yuv420p",
      ]
    }
    do {
      let portion = verify ? (encode ? 0.8 : 0.24) : 0.97
      if encode {
        report("精确导出")
        try withProgress(args + ["-movflags", "+faststart", temp.path], cut.duration) {
          progress($0 * portion)
        }
      } else {
        report("复制原始音画")
        try copyRange(doc, cut, temp) { progress($0 * portion) }
      }
      progress(portion)
      let result = try probe(temp)
      guard
        abs(result.duration - cut.duration)
          < (encode ? max(0.12, 2 / doc.fps) : max(0.045, 1 / doc.fps)), doc.audio == result.audio
      else { throw Issue("成片时长或音轨异常。请检查范围并尝试精确导出。") }
      if verify {
        report("检查音画")
        try withProgress(
          [
            "-nostdin", "-v", "error", "-xerror", "-threads", "5", "-i", temp.path, "-map", "0:v:0",
            "-map", "0:a:0?", "-f", "null", "-",
          ], cut.duration
        ) { progress(portion + (0.99 - portion) * $0) }
      }
    } catch {
      guard !encode, !stopped else { throw error }
      try? FileManager.default.removeItem(at: temp)
      report("正在改用精确导出")
      return try export(
        doc, cut, dir, precise: true, verify: verify, jpg: jpg, progress: progress,
        report: { report("改用精确模式 · " + $0) })
    }
    var n = 1
    var dst = dir.appendingPathComponent(safe + ".mp4")
    func sidecar(_ video: URL) -> URL {
      video.deletingPathExtension().appendingPathExtension("jpg")
    }
    while FileManager.default.fileExists(atPath: dst.path)
      || (jpg && FileManager.default.fileExists(atPath: sidecar(dst).path))
    {
      n += 1
      dst = dir.appendingPathComponent(safe + " (\(n)).mp4")
    }
    if stopped { throw Issue("已取消") }
    if jpg {
      report("正在保存封面")
      let data = try jpeg(doc, cut.cover ?? cut.a)
      if stopped { throw Issue("已取消") }
      try data.write(to: sidecar(dst), options: .withoutOverwriting)
    }
    do { try FileManager.default.moveItem(at: temp, to: dst) } catch {
      if jpg { try? FileManager.default.removeItem(at: sidecar(dst)) }
      throw error
    }
    progress(1)
    return dst
  }
}

extension Job {
  func suggest(_ d: Doc, _ dir: URL, automatic: Bool, progress: @escaping (Double) -> Void) throws
    -> [Cut]
  {
    let scanning = automatic && d.duration > 12
    if scanning {
      let suggestions = try autoCuts(d, dir) { p, _ in progress(p) }
      if !suggestions.isEmpty { return suggestions }
    }
    return [
      Cut(
        name: d.url.deletingPathExtension().lastPathComponent, a: 0, b: d.duration,
        note: scanning ? "未匹配 · 整段" : "手动剪辑 · 整段")
    ]
  }
}

extension Job {
  // Keep preview copies separate from the original used for all exports.
  func preparePreview(_ d: Doc, _ folder: URL, _ notify: () -> Void) throws -> URL? {
    func playable(_ url: URL) -> Bool {
      let a = AVURLAsset(url: url)
      return a.isPlayable && a.tracks(withMediaType: .video).first?.isPlayable == true
    }
    if playable(d.url) { return nil }
    notify()
    let dest = folder.appendingPathComponent(d.fingerprint + ".mp4")
    if FileManager.default.fileExists(atPath: dest.path), playable(dest) { return dest }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let temp = folder.appendingPathComponent(UUID().uuidString + ".mp4")
    defer { try? FileManager.default.removeItem(at: temp) }
    var args = [
      "-v", "error", "-nostdin", "-n", "-i", d.url.path, "-map", "0:v:0", "-map", "0:a:0?", "-c",
      "copy",
    ]
    if d.hevc == true { args += ["-tag:v", "hvc1"] }
    _ = try run("ffmpeg", args + [temp.path])
    guard playable(temp) else { throw Issue("系统无法预览这份视频，请换用 H.264 和 AAC 的 MP4。") }
    try FileManager.default.moveItem(at: temp, to: dest)
    return dest
  }

  // Compare one small frame per second. Return seek suggestions only.
  func matches(_ frames: Data, _ start: Double, _ cuts: [Cut]) throws -> [Double] {
    let stride = 32 * 18 * 3
    let count = frames.count / stride
    let ref = min(Int(start), count - 1)
    guard ref >= 0 else { throw Issue("没有读到参考画面。") }
    return try frames.withUnsafeBytes { raw in
      let data = raw.bindMemory(to: UInt8.self)
      let base = ref * stride
      var last = -10
      var hits = [Double]()
      var best = Int.max
      for i in 0..<count {
        if stopped { throw Issue("已取消") }
        var score = 0
        for p in 0..<stride {
          score += abs(Int(data[base + p]) - Int(data[i * stride + p]))
          if score > stride * 22 { break }
        }
        if score > stride * 22 { continue }
        if i - last > 6 {
          hits.append(Double(i))
          best = score
        } else if score < best {
          hits[hits.count - 1] = Double(i)
          best = score
        }
        last = i
      }
      return hits.filter { t in !cuts.contains { abs($0.a - t) < 8 } }
    }
  }
  func similar(_ d: Doc, _ start: Double, _ folder: URL, _ progress: @escaping (Double) -> Void)
    throws -> [Double]
  {
    let file = folder.appendingPathComponent(d.fingerprint + ".rgb")
    if let data = try? Data(contentsOf: file) { return try matches(data, start, d.cuts) }
    var frames = Data()
    var next = 0
    _ = try run(
      "ffmpeg",
      [
        "-v", "error", "-nostdin", "-threads", "5", "-skip_frame", "noref", "-i", d.url.path,
        "-map", "0:v:0", "-an", "-vf", "fps=1,scale=32:18:flags=area,format=rgb24", "-f",
        "rawvideo", "-",
      ]
    ) { block in
      frames.append(block)
      if frames.count >= next {
        next = frames.count + 17280
        progress(min(0.99, Double(frames.count) / 1728 / d.duration))
      }
    }
    guard Double(frames.count) / 1728 > d.duration * 0.95 else { throw Issue("视频没有读完，请重试。") }
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try? frames.write(to: file, options: .atomic)
    return try matches(frames, start, d.cuts)
  }
}

// A full-screen programme card and a matching card above an open stage have
// different layouts. Use the sequence, not the printed name, to reject teasers.
struct StageSignal {
  let card, wide, curtain, closing, fadeIn: Bool
  init(_ rgb: UnsafeBufferPointer<UInt8>) {
    var lettering = 0
    var panel = 0
    var sides = 0
    var warm = 0
    var cool = 0
    for y in 0..<40 {
      for x in 0..<80 {
        let p = (y * 80 + x) * 3
        let r = Int(rgb[p])
        let g = Int(rgb[p + 1])
        let b = Int(rgb[p + 2])
        if y >= 2 && y < 38 && (x < 15 || x >= 65) && r + g + b < 142 { sides += 1 }
        let yellow = r > 145 && g > 80 && 100 * g > 32 * r && b < 135 && b * 115 < g * 100
        let blue = b > 63 && 2 * b > 3 * r && 5 * b > 6 * g
        if y >= 8 && y < 21 && x >= 13 && x < 67 && yellow { lettering += 1 }
        if y >= 22 && x >= 22 && x < 58 && blue { panel += 1 }
        if y < 15 && x >= 25 && x < 55 {
          if yellow { warm += 1 }
          if blue { cool += 1 }
        }
      }
    }
    fadeIn = sides > 790 && panel > 35 && lettering > 3
    card = lettering > 91 && panel > 310 && sides > 950
    wide = sides > 840 && panel < 150
    curtain = warm > 31 && cool > 58 && sides > 648 && panel < 117
    closing = warm > 24 && cool > 39 && sides > 290 && panel < 117
  }
}
extension Reader {
  func stageRanges() -> [(Int, Int)] {
    let frames = stageFrames
    var openings = [Int]()
    var i = 0
    while i < frames.count {
      guard frames[i].card else {
        i += 1
        continue
      }
      let first = i
      while i < frames.count && frames[i].card { i += 1 }
      let next = frames[i..<min(i + 12, frames.count)]
      // An introduction usually cuts back to an interview. A performance
      // instead holds the dark wide shot for several seconds.
      if i - first >= 2 && next.filter({ $0.wide }).count >= 5 { openings.append(first) }
    }
    var ranges = [(Int, Int)]()
    for (index, t) in openings.enumerated() {
      let limit = index + 1 < openings.count ? openings[index + 1] : frames.count
      guard t + 60 < limit else { continue }
      var k = t + 60
      while k < limit {
        if !frames[k].curtain {
          k += 1
          continue
        }
        var a = k
        var b = k
        while a > t + 30 && frames[a - 1].closing { a -= 1 }
        while b + 1 < limit && frames[b + 1].closing { b += 1 }
        if b > a {
          ranges.append((t, b))
          break
        }
        k += 1
      }
    }
    return ranges
  }
}
extension Job {
  // Narrow down the two cuts with full decoding around the coarse positions.
  func stageEdge(_ doc: Doc, _ sec: Int, opening: Bool) throws -> Double {
    let offset = max(0, sec - 1)
    let pixels = try run(
      "ffmpeg",
      [
        "-v", "error", "-nostdin", "-ss", String(offset), "-threads", "4", "-i", doc.url.path, "-t",
        "3", "-map", "0:v:0", "-an", "-vf", "fps=25,scale=80:45:flags=fast_bilinear,format=rgb24",
        "-f", "rawvideo", "-",
      ])
    var marks = [Bool]()
    var fade = [Bool]()
    var changes = [Int]()
    pixels.withUnsafeBytes { buf in
      let bytes = buf.bindMemory(to: UInt8.self)
      for i in 0..<(bytes.count / 10800) {
        let p = i * 10800
        let f = StageSignal(UnsafeBufferPointer(rebasing: bytes[p..<(p + 10800)]))
        marks.append(opening ? f.card : f.closing)
        fade.append(f.fadeIn)
        var delta = 0
        if i > 0 {
          for k in 0..<10800 { delta += abs(Int(bytes[p + k]) - Int(bytes[p + k - 10800])) }
        }
        changes.append(delta / 10800)
      }
    }
    let hits = marks.indices.filter { i in marks[i] && i + 1 < marks.count && marks[i + 1] }
    var time = Double(sec) + (opening ? 0 : 1)
    if opening, var start = hits.first {
      let lo = max(0, start - 16)
      while start > lo && fade[start - 1] { start -= 1 }
      while start > lo && changes[start] < 24 { start -= 1 }
      time = Double(offset) + Double(start) / 25
    }
    if !opening, let end = hits.last {
      let exit = end + 2
      let window = max(1, exit - 3)..<min(changes.count, exit + 11)
      let cut = window.max(by: { changes[$0] < changes[$1] }) ?? exit
      time = Double(offset) + Double(cut < changes.count && changes[cut] > 26 ? cut : exit) / 25
    }
    return max(0, min(doc.duration, (time * doc.fps).rounded() / doc.fps))
  }
  func stageCuts(_ doc: Doc, _ matches: [(Int, Int)], _ progress: (Double) -> Void) throws -> [Cut]
  {
    var output = [Cut]()
    for (idx, pair) in matches.enumerated() {
      progress(0.95 + 0.049 * Double(idx) / Double(matches.count))
      let a = try stageEdge(doc, pair.0, opening: true)
      let b = try stageEdge(doc, pair.1, opening: false)
      guard b > a + 1 else { continue }
      output.append(Cut(name: String(format: "作品 %02d", idx + 1), a: a, b: b, note: "标题卡与落幕 · 待确认"))
    }
    return output
  }
}

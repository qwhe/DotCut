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
  static let stagedNote = "落幕切点 · 待确认"
  var oldAutomaticRange: Bool {
    guard named != true, userCover != true, omit.isEmpty, initialStart == nil || initialStart == a
    else { return false }
    return ["需确认结尾", "疑似快剪 / 预告", "待复核", "标题卡与落幕 · 待确认", "请核对开头", "请核对结尾", "音乐与画面 · 待确认"].contains(
      note)
  }
  var needsTitle: Bool {
    named != true && (artist ?? "").isEmpty
      && name.range(of: "^(片段|舞台|作品) [0-9]+$", options: .regularExpression) != nil
  }
  mutating func applyCover(_ pick: CoverPick, originalStart: Double) {
    if cover == nil {
      cover = pick.time
      if initialStart == nil { initialStart = originalStart }
    }
    if needsTitle, let title = pick.name, !title.isEmpty {
      name = title
      artist = pick.artist
      titleSource = pick.source
    }
  }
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
  var backgroundScan = false
  private var flag = false
  var stopped: Bool { lock.withLock { flag } }
  func stop() {
    lock.withLock {
      flag = true
      if let p = proc, p.isRunning { p.terminate() }
    }
  }
  static let missingTools = "未找到可用的 FFmpeg 和 ffprobe。若已安装，请选择含两个工具的文件夹；可先手剪系统能播放的素材。"
  static func hasTools(in dir: URL) -> Bool {
    ["ffmpeg", "ffprobe"].allSatisfy {
      FileManager.default.isExecutableFile(atPath: dir.appendingPathComponent($0).path)
    }
  }
  static var bundledTools: URL? {
    let dir = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers", isDirectory:true)
    return hasTools(in:dir) ? dir : nil
  }
  static var toolDirectory: URL? {
    #if WITHOUT_TOOLS
    return nil
    #else
    if let dir = bundledTools { return dir }
    var paths = [String]()
    if let custom = UserDefaults.standard.string(forKey:"ffmpegDirectory") { paths.append(custom) }
    // Standalone apps never search ambient PATH or package manager directories.
    if Bundle.main.bundleURL.pathExtension == "app" {
      return paths.map { URL(fileURLWithPath:$0,isDirectory:true) }.first { hasTools(in:$0) }
    }
    let home = FileManager.default.homeDirectoryForCurrentUser.path
    paths += ["/opt/homebrew/bin", "/usr/local/bin", "/opt/local/bin",
      home + "/.local/bin", home + "/bin", "/usr/bin"]
    paths += (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
    return paths.filter { $0.hasPrefix("/") }.map { URL(fileURLWithPath: $0, isDirectory: true) }
      .first { hasTools(in: $0) }
    #endif
  }
  static var hasTools: Bool { toolDirectory != nil }
  func checkTools(in dir: URL) throws {
    for exe in ["ffmpeg", "ffprobe"] {
      _ = try run(exe, ["-version"], directory: dir)
    }
  }
  func nativeDoc(_ url: URL, hash: String = "") throws -> Doc {
    let asset = AVURLAsset(url: url)
    let duration = asset.duration.seconds
    guard duration.isFinite, duration > 0.15, asset.isPlayable,
      let track = asset.tracks(withMediaType: .video).first, track.isPlayable
    else { throw Issue("系统无法直接预览这份视频。") }
    let fps = Double(track.nominalFrameRate)
    let key = hash.isEmpty ? try fingerprint(url) : hash
    return Doc(url: url, duration: duration, fps: fps.isFinite && fps > 0 ? fps : 25,
      audio: !asset.tracks(withMediaType: .audio).isEmpty,
      fingerprint: key, cuts: [])
  }
  func previewDoc(_ url: URL, _ scratch: URL) throws -> Doc {
    if let doc = try? nativeDoc(url) { return doc }
    var doc = try probe(url)
    doc.previewURL = try preparePreview(doc, scratch) {}
    return doc
  }
  func run(_ exe: String, _ args: [String], directory: URL? = nil,
    chunk: ((Data) -> Void)? = nil) throws -> Data {
    let p = Process()
    if backgroundScan { p.qualityOfService = .utility }
    let pipe = Pipe()
    guard let dir = directory ?? Self.toolDirectory else { throw Issue(Self.missingTools) }
    p.executableURL = dir.appendingPathComponent(exe)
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
      do { try p.run() } catch { throw Issue("FFmpeg 工具无法启动（\(exe)）：\(error.localizedDescription)") }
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
      let detail = (try? String(contentsOf: err, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      if p.terminationReason == .uncaughtSignal || detail.isEmpty || detail.contains("dyld:") {
        throw Issue("FFmpeg 工具运行失败（\(exe)）。请检查安装或重新选择工具文件夹。\n" + String(detail.suffix(320)))
      }
      throw Issue(String(detail.suffix(450)))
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
  func scan(_ doc: Doc, _ dir: URL, musicFallback: [Cut] = [], progress: @escaping (Double) -> Void)
    throws -> [Cut]
  {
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
    // Structured full-frame cards take priority over promos in the credits.
    if let pairs = reader.stagedPerformances() {
      return try stageCuts(doc, pairs, progress, structured: true)
    }
    if !musicFallback.isEmpty { return musicFallback }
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
    _ doc: Doc, _ cut: Cut, _ dir: URL, precise: Bool, verify: Bool, jpg: Bool = false, hardware: Bool = false,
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
    if encode && cut.omit.isEmpty {
      // For one interval, seek once and mux directly; concat is for real splices only.
      args += ["-ss", String(cut.a), "-threads", "3", "-i", doc.url.path,
        "-t", String(cut.duration), "-map", "0:v:0"]
      if doc.audio { args += ["-map", "0:a:0", "-c:a", "aac", "-b:a", "192k"] }
      args += ["-c:v", "libx264", "-threads", "6", "-preset", "veryfast", "-crf", "17",
        "-pix_fmt", "yuv420p"]
    } else if encode {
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
        if hardware {
          guard let i = args.firstIndex(of: "-c:v") else { throw Issue("编码参数异常") }
          args.replaceSubrange(i..., with: ["-c:v","h264_videotoolbox","-allow_sw","0","-q:v","80","-pix_fmt","yuv420p"])
        }
        report(hardware ? "精确导出 · 硬件重编码" : "精确导出 · 软件重编码")
        try withProgress(args + ["-movflags", "+faststart", temp.path], cut.duration) {
          progress($0 * portion)
        }
      } else {
        report("复制原始音画")
        try copyRange(doc, cut, temp) { progress($0 * portion) }
      }
      progress(portion)
      let result = try nativeDoc(temp, hash: doc.fingerprint)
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
      throw Issue("未能直接复制音画，未改用重新编码。请切换「精确」后重试。\n" + error.localizedDescription)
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
  let slate, slateMotion, finale, credit, blackout, framed: Bool
  init(_ rgb: UnsafeBufferPointer<UInt8>) {
    var lettering = 0
    var panel = 0
    var sides = 0
    var warm = 0
    var cool = 0
    var red = 0
    var backdrop = 0
    var header = 0
    var border = 0
    var light = 0
    for y in 0..<40 {
      for x in 0..<80 {
        let p = (y * 80 + x) * 3
        let r = Int(rgb[p])
        let g = Int(rgb[p + 1])
        let b = Int(rgb[p + 2])
        if y >= 2 && y < 38 && (x < 15 || x >= 65) && r + g + b < 142 { sides += 1 }
        let yellow = r > 145 && g > 80 && 100 * g > 32 * r && b < 135 && b * 115 < g * 100
        let blue = b > 63 && 2 * b > 3 * r && 5 * b > 6 * g
        if y < 21 && x >= 12 && x < 68 && blue { backdrop += 1 }
        if y < 5 && x >= 34 && x < 46 && min(r, g, b) > 178 { header += 1 }
        if y >= 12 && y < 35 && (x < 3 || x >= 77) && r + g + b < 100 { border += 1 }
        if y >= 22 && y < 34 && x >= 20 && x < 60 && r > 135 && g > 126 && b > 105 { light += 1 }
        if y >= 8 && y < 21 && x >= 13 && x < 67 && yellow { lettering += 1 }
        if y >= 22 && x >= 22 && x < 58 && blue { panel += 1 }
        if y < 15 && x >= 25 && x < 55 {
          if r > 105 && r * 100 > g * 165 && r * 100 > b * 135 { red += 1 }
          if yellow { warm += 1 }
          if blue { cool += 1 }
        }
      }
    }
    // A multi-line title above a blue information panel. The small white
    // header separates full-frame titles from adverts and ordinary blue sets.
    slate = lettering > 58 && panel > 315 && backdrop > 535 && header >= 5 && red < 20
    slateMotion = backdrop > 510 && panel > 120 && red < 24
    framed = border > 50 && sides > 470
    blackout = border > 105 && sides > 720 && backdrop < 160
    finale = warm > 22 && cool > 25 && red > 34 && backdrop > 170 && sides > 220 && panel < 275
    credit =
      red > 140 && sides > 880 && border > 118 && backdrop < 50 && panel < 65 && warm < 22
      && light >= 4
    fadeIn = sides > 790 && panel > 35 && lettering > 3
    card = lettering > 91 && panel > 310 && sides > 950
    wide = sides > 840 && panel < 150
    curtain = warm > 31 && cool > 58 && sides > 648 && panel < 117
    closing = warm > 24 && cool > 39 && sides > 290 && panel < 117
  }
}
extension Reader {
  // Sampled at 1 Hz. Each new card bounds the previous search but never
  // supplies an end time. Intro cards and previews have no matching finale.
  func stagedPerformances() -> [(Int, Int)]? {
    let f = stageFrames
    var starts = [Int]()
    var i = 0
    while i < f.count {
      guard f[i].slate else {
        i += 1
        continue
      }
      let start = i
      while i < f.count && f[i].slate { i += 1 }
      if i - start >= 2 && i - start <= 16 { starts.append(start) }
    }
    guard !starts.isEmpty else { return nil }
    var matches = [(Int, Int)]()
    for (index, start) in starts.enumerated() {
      let limit = index + 1 < starts.count ? starts[index + 1] : f.count
      var k = start + 60
      while k < limit {
        guard f[k].finale || f[k].credit else {
          k += 1
          continue
        }
        let credits = f[k].credit
        let first = k
        while k < limit && (credits ? f[k].credit : f[k].finale) { k += 1 }
        let run = k - first
        // Require the preceding stage blackout or a sustained pull-back.
        // Single dark frames, reaction shots and isolated logos are insufficient.
        let dark = f[(first - 6)..<first].filter { $0.blackout }.count
        let framed = f[first..<k].filter { $0.framed }.count
        let reliable =
          credits
          ? (run >= 5 && dark >= 2)
          : ((3...13).contains(run) && framed >= 1 && (dark >= 1 || framed >= 2))
        if reliable && k < limit && !f[k].slate {
          matches.append((start, k - 1))
          break
        }
      }
    }
    return starts.count >= 2 || !matches.isEmpty ? matches : nil
  }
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
  // A reaction portrait can appear over the curtain several seconds
  // before the cut to the panel. Require a rapid, sustained, asymmetric
  // change in the lower corner while the same closing shot is still up.
  private func reactionStart(_ contrast: [Int], _ finale: [Bool], _ end: Int, _ rate: Double)
    -> Int?
  {
    let hold = max(3, Int(0.36 * rate))
    let rise = max(1, Int(0.16 * rate))
    guard end > 2 * hold + rise else { return nil }
    for i in hold..<(end - hold - rise) where contrast[i] >= 8 && finale[i] {
      guard contrast[(i - hold)..<i].allSatisfy({ abs($0) < 8 }),
        finale[(i - hold)..<(i + rise + hold)].allSatisfy({ $0 })
      else { continue }
      if contrast[(i + rise)..<(i + rise + hold)].allSatisfy({ $0 >= 25 }) {
        // Include the onset of the animated inset in the excluded frames.
        return max(0, i - max(1, Int((rate * 0.08).rounded())))
      }
    }
    return nil
  }
  // Narrow down the two cuts with full decoding around the coarse positions.
  func stageEdge(_ doc: Doc, _ sec: Int, opening: Bool, structured: Bool = false) throws -> Double?
  {
    let lead = structured ? (opening ? 2 : 5) : 1
    let offset = max(0, sec - lead)
    let rate = structured ? max(1, min(60, doc.fps)) : 25
    let pixels = try run(
      "ffmpeg",
      [
        "-v", "error", "-nostdin", "-ss", String(offset), "-threads", "4", "-i", doc.url.path, "-t",
        String(lead + (structured ? 3 : 2)), "-map", "0:v:0", "-an", "-vf",
        "fps=\(rate),scale=80:45:flags=fast_bilinear,format=rgb24", "-f", "rawvideo", "-",
      ])
    var marks = [Bool]()
    var fade = [Bool]()
    var changes = [Int]()
    var contrast = [Int]()
    var finales = [Bool]()
    pixels.withUnsafeBytes { buf in
      let bytes = buf.bindMemory(to: UInt8.self)
      for i in 0..<(bytes.count / 10800) {
        let p = i * 10800
        let f = StageSignal(UnsafeBufferPointer(rebasing: bytes[p..<(p + 10800)]))
        if structured {
          marks.append(opening ? f.slate : (f.finale || f.credit))
          fade.append(f.slateMotion)
          if !opening {
            var diff = 0
            for y in 24..<38 {
              for x in 3..<16 {
                for col in [x, 79 - x] {
                  let j = p + (80 * y + col) * 3
                  let r = Int(bytes[j])
                  let g = Int(bytes[j + 1])
                  let b = Int(bytes[j + 2])
                  if r > 130 && g > 75 && b > 60 && r > g + 13 && r > b + 15 {
                    diff += col == x ? 1 : -1
                  }
                }
              }
            }
            contrast.append(diff)
            finales.append(f.finale)
          }
        } else {
          marks.append(opening ? f.card : f.closing)
          fade.append(f.fadeIn)
        }
        var delta = 0
        if i > 0 {
          for k in 0..<10800 { delta += abs(Int(bytes[p + k]) - Int(bytes[p + k - 10800])) }
        }
        changes.append(delta / 10800)
      }
    }
    let hits = marks.indices.filter { i in marks[i] && i + 1 < marks.count && marks[i + 1] }
    if structured {
      let anchor = Int((Double(sec - offset) + 0.5) * rate)
      guard let near = hits.min(by: { abs($0 - anchor) < abs($1 - anchor) }),
        abs(near - anchor) <= Int(rate * 0.75)
      else { return nil }
      var edge = near
      if opening {
        while edge > 0 && (marks[edge - 1] || fade[edge - 1]) { edge -= 1 }
        // Follow the animated entrance back to a cut or the start of a fade.
        let lo = max(1, edge - Int(rate * 0.32))
        if lo < edge {
          let cut = (lo...edge).max { changes[$0] < changes[$1] }!
          if changes[cut] > 35 {
            edge = cut
          } else {
            while edge > lo && changes[edge - 1] > 2 { edge -= 1 }
          }
        }
      } else {
        // Track only the run around the coarse hit. A second logo after a
        // reaction shot cannot extend the performance into an interview.
        while edge < marks.count && marks[edge] { edge += 1 }
        let lo = max(1, edge - Int(0.14 * rate))
        let hi = min(changes.count, edge + Int(0.42 * rate) + 1)
        guard lo < hi, let cut = (lo..<hi).max(by: { changes[$0] < changes[$1] }),
          changes[cut] > 24
        else { return nil }
        edge = reactionStart(contrast, finales, cut, rate) ?? cut
      }
      return min(
        doc.duration, ((Double(offset) + Double(edge) / rate) * doc.fps).rounded() / doc.fps)
    }
    var time = Double(sec) + (opening ? 0 : 1)
    if opening, var start = hits.first {
      let lo = max(0, start - 16)
      while start > lo && fade[start - 1] { start -= 1 }
      while start > lo && changes[start] < 24 { start -= 1 }
      time = Double(offset) + Double(start) / rate
    }
    if !opening, let end = hits.last {
      let exit = end + 2
      let window = max(1, exit - 3)..<min(changes.count, exit + 11)
      let cut = window.max(by: { changes[$0] < changes[$1] }) ?? exit
      time = Double(offset) + Double(cut < changes.count && changes[cut] > 26 ? cut : exit) / rate
    }
    return max(0, min(doc.duration, (time * doc.fps).rounded() / doc.fps))
  }
  func stageCuts(
    _ doc: Doc, _ matches: [(Int, Int)], _ progress: (Double) -> Void, structured: Bool = false
  ) throws -> [Cut] {
    var output = [Cut]()
    for (idx, pair) in matches.enumerated() {
      progress(0.95 + 0.049 * Double(idx) / Double(matches.count))
      guard let a = try stageEdge(doc, pair.0, opening: true, structured: structured),
        let b = try stageEdge(doc, pair.1, opening: false, structured: structured),
        b > a + 1, a >= (output.last?.b ?? 0)
      else { continue }
      output.append(
        Cut(
          name: String(format: "作品 %02d", output.count + 1), a: a, b: b,
          note: structured ? Cut.stagedNote : "标题卡与落幕 · 待确认"))
    }
    return output
  }
}

import AVKit
import SwiftUI
import UniformTypeIdentifiers

final class Studio: ObservableObject {
  @Published var docs = [Doc]()
  @Published var di = 0
  @Published var ci = 0
  @Published var progress = 0.0
  @Published var busy = false
  @Published var status = "所有分析都在这台 Mac 上完成"
  @Published var problem = ""
  @Published var lastFolder: URL?
  @Published var mark: Double?
  @Published var playing = false
  @Published var speed: Float = 1
  @Published var endFirst = Set<UUID>()
  @Published var renameID: UUID?
  @Published var photos = [UUID: NSImage]()
  @Published var loading = [UUID: UUID]()
  @Published var hover: UUID?
  private var history = [UUID: [([Cut], Int)]]()
  let coverQueue = DispatchQueue(label: "DotCut.cover", qos: .userInitiated)
  var keyMonitor: Any?
  var hasPendingEnd: Bool { source.map { endFirst.contains($0.id) } ?? false }
  var canUndo: Bool {
    beginning != nil || mark != nil || source.flatMap { history[$0.id]?.last } != nil
  }
  var preparing: Bool { queue.contains { loading[$0.1.id] != nil && $0.1.cover == nil } }

  let player = AVPlayer()
  var observer: Any?
  var job = Job()
  var looping = false
  var source: Doc? { docs.indices.contains(di) ? docs[di] : nil }
  var cut: Cut? {
    guard let d = source, d.cuts.indices.contains(ci) else { return nil }
    return d.cuts[ci]
  }
  var queue: [(Doc, Cut)] { docs.flatMap { d in d.cuts.filter { $0.enabled }.map { (d, $0) } } }
  @Published var beginnings = [UUID: Double]()
  @Published var suggestions = [UUID: [Double]]()
  var beginning: Double? { source.flatMap { beginnings[$0.id] } }
  let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(
    "DotCut-" + UUID().uuidString)
  var library = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("Dot Cut/Edits")
  private var request = 0
  private var target: Double?
  var now: Double {
    if let target { return target }
    let v = player.currentTime().seconds
    return v.isFinite ? v : 0
  }
  func versionDir(_ d: Doc) -> URL {
    library.appendingPathComponent("History").appendingPathComponent(d.fingerprint)
  }
  func versions(_ d: Doc) -> [URL] {
    let list =
      (try? FileManager.default.contentsOfDirectory(
        at: versionDir(d), includingPropertiesForKeys: nil)) ?? []
    return list.filter { $0.pathExtension == "json" }.sorted {
      $0.lastPathComponent > $1.lastPathComponent
    }
  }
  // Automatic thumbnail updates must not displace user edits from history.
  private func snapshot(_ d: Doc, _ old: Data) throws {
    let dir = versionDir(d)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let name =
      String(Int64(Date().timeIntervalSince1970 * 1_000_000)) + "-" + UUID().uuidString + ".json"
    try old.write(to: dir.appendingPathComponent(name), options: .atomic)
    for file in versions(d).dropFirst(20) { try? FileManager.default.removeItem(at: file) }
  }
  func store(artwork: Bool = false) {
    do {
      try FileManager.default.createDirectory(at: library, withIntermediateDirectories: true)
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.sortedKeys]
      for d in docs {
        let file = library.appendingPathComponent(d.fingerprint + ".json")
        let data = try encoder.encode(d.cuts)
        if FileManager.default.fileExists(atPath: file.path) {
          let old = try Data(contentsOf: file)
          if old == data { continue }
          if !artwork {
            let saved = try JSONDecoder().decode([Cut].self, from: old)
            if try encoder.encode(saved) != data { try snapshot(d, old) }
          }
        }
        try data.write(to: file, options: .atomic)
      }
    } catch { problem = "剪辑记录保存失败。请先不要关闭窗口，检查磁盘空间和写入权限，再编辑一次以重试保存。" }
  }
  func restore(_ file: URL) {
    guard let d = source, beginning == nil, !busy, versions(d).contains(file) else { return }
    do {
      let cuts = try JSONDecoder().decode([Cut].self, from: Data(contentsOf: file))
      guard cuts.allSatisfy({ $0.valid && $0.b <= d.duration + 0.01 }),
        Set(cuts.map { $0.id }).count == cuts.count
      else { throw Issue("时间范围有误") }
      checkpoint()
      stop()
      mark = nil
      hover = nil
      for c in d.cuts + cuts {
        photos[c.id] = nil
        loading[c.id] = nil
      }
      docs[di].cuts = cuts
      select(di)
      store()
      prepare(docs[di])
      status = "已恢复记录 · 按 ⌘Z 可撤销"
    } catch { problem = "这条记录无法读取，当前剪辑已保留。" }
  }
  init() {
    NotificationCenter.default.addObserver(
      forName: NSApplication.willTerminateNotification, object: nil, queue: .main
    ) { [weak self] _ in
      guard let self else { return }
      self.job.stop()
      try? FileManager.default.removeItem(at: self.scratch)
    }
    observer = player.addPeriodicTimeObserver(
      forInterval: CMTime(seconds: 0.05, preferredTimescale: 600), queue: .main
    ) { [weak self] time in
      guard let self = self else { return }
      if self.playing != (self.player.rate != 0) { self.playing = self.player.rate != 0 }
      guard self.looping, self.playing, let c = self.cut else { return }
      let t = time.seconds
      if t >= c.b {
        self.stop()
        self.seek(max(c.a, c.b - 1 / (self.source?.fps ?? 25)))
      } else if let skip = c.omit.first(where: { $0.a <= t && $0.b > t }) {
        self.seek(skip.b)
      }
    }
  }
  func stop() {
    player.pause()
    looping = false
    playing = false
  }
  func playPause() {
    hover = nil
    if player.rate == 0 {
      looping = false
      player.playImmediately(atRate: speed)
    } else {
      stop()
    }
  }
  func setSpeed(_ value: Float) {
    speed = value
    player.defaultRate = value
    if player.rate != 0 { player.rate = value }
  }
  func move(_ seconds: Double) {
    let t = now
    stop()
    seek(t + seconds)
  }
  func seek(_ t: Double) {
    request += 1
    let token = request
    let at = min(source?.duration ?? 0, max(0, t))
    target = at
    player.seek(
      to: CMTime(seconds: at, preferredTimescale: 90000), toleranceBefore: .zero,
      toleranceAfter: .zero
    ) { [weak self] _ in
      DispatchQueue.main.async { if self?.request == token { self?.target = nil } }
    }
  }
  func preview(_ tail: Bool = false) {
    guard let c = cut, c.valid else { return }
    stop()
    request += 1
    target = nil
    let id = c.id
    let token = request
    player.seek(
      to: CMTime(seconds: tail ? max(c.a, c.b - 10) : c.a, preferredTimescale: 90000),
      toleranceBefore: .zero, toleranceAfter: .zero
    ) { [weak self] done in
      DispatchQueue.main.async {
        guard let s = self, done, s.request == token, s.cut?.id == id else { return }
        s.looping = true
        s.player.playImmediately(atRate: s.speed)
      }
    }
  }
  func select(_ i: Int, _ j: Int? = nil) {
    if i == di, j != nil, beginning != nil {
      hover = nil
      status = markHint
      return
    }
    stop()
    mark = nil
    hover = nil
    di = i
    let unselectedWhole =
      source.map { d in
        d.cuts.count == 1 && !d.cuts[0].enabled && d.cuts[0].duration > d.duration * 0.99
          && d.cuts[0].note == "手动调整"
      } ?? false
    ci = j ?? (beginning == nil && !unselectedWhole ? 0 : -1)
    if let d = source {
      if (player.currentItem?.asset as? AVURLAsset)?.url != d.playback {
        player.replaceCurrentItem(with: AVPlayerItem(url: d.playback))
      }
      seek(cut?.a ?? beginning ?? 0)
    } else {
      player.replaceCurrentItem(with: nil)
    }
  }
  func change(_ fn: (inout Cut) -> Void) {
    guard var c = cut else { return }
    checkpoint()
    fn(&c)
    docs[di].cuts[ci] = c
    store()
  }
  func edge(_ start: Bool, _ time: Double, for id: UUID? = nil) {
    if let id, cut?.id != id { return }
    guard var c = cut, let d = source else { return }
    if start { c.a = max(0, time) } else { c.b = min(time, d.duration) }
    guard c.valid else {
      problem = "结尾要在开头之后，至少留出 0.16 秒。请检查片段名称和跳过的范围。"
      return
    }
    checkpoint()
    stop()
    c.note = "手动调整"
    docs[di].cuts[ci] = c
    store()
    seek(start ? c.a : max(c.a, c.b - 1 / d.fps))
  }
  func skip() {
    guard var c = cut else { return }
    if let a = mark {
      c.omit.append(Span(a: a, b: now))
      c.omit.sort { $0.a < $1.a }
      guard c.valid else {
        problem = "请拖到插播结束处，区间需在片段内且互不重叠。"
        return
      }
      checkpoint()
      mark = nil
      c.note = "手动调整"
      docs[di].cuts[ci] = c
      store()
    } else if now > c.a && now < c.b {
      mark = now
    } else {
      problem = "请先拖到片段中想跳过的地方。"
    }
  }
  func checkpoint() {
    guard let d = source else { return }
    history[d.id, default: []].append((d.cuts, ci))
    if history[d.id]!.count > 40 { history[d.id]!.removeFirst() }
  }
  func undo() {
    if mark != nil {
      mark = nil
      return
    }
    if beginning != nil {
      resetDraft()
      return
    }
    guard let d = source, let state = history[d.id]?.popLast() else { return }
    stop()
    hover = nil
    for old in state.0 where d.cuts.first(where: { $0.id == old.id })?.cover != old.cover {
      photos[old.id] = nil
      loading[old.id] = nil
    }
    docs[di].cuts = state.0
    ci = state.1
    store()
    prepare(docs[di])
    status = "已撤销上一步"
  }
  var markHint: String {
    if beginning == nil { return "空格播放或暂停 · F 标开头，J 标结尾" }
    return hasPendingEnd ? "已标结尾，移到开头按 F 完成，或按 Esc 取消。" : "已标开头，移到结尾按 J 完成，或按 Esc 取消。"
  }
  func newClip() {
    guard beginning == nil else {
      status = markHint
      return
    }
    stop()
    mark = nil
    ci = -1
    request += 1
    target = nil
    if let d = source {
      beginnings[d.id] = nil
      endFirst.remove(d.id)
    }
    status = self.markHint
  }
  func scrub(_ t: Double) {
    stop()
    seek(t)
  }
  func point(_ t: Double, asEnd: Bool? = nil) {
    guard let d = source else { return }
    let pos = min(d.duration, max(0, (t * d.fps).rounded() / d.fps))
    if beginning != nil && (asEnd == nil || hasPendingEnd != asEnd!) {
      finish(pos)
      return
    }
    if beginning == nil {
      ci = -1
      mark = nil
      looping = false
    }
    beginnings[d.id] = pos
    if asEnd == true { endFirst.insert(d.id) } else { endFirst.remove(d.id) }
    status = markHint
  }
  func begin(_ t: Double) { point(t, asEnd: false) }
  func resetDraft() {
    guard let d = source else { return }
    beginnings[d.id] = nil
    endFirst.remove(d.id)
    ci = d.cuts.count - 1
    status = "已取消标记"
  }
  func finish(_ t: Double) {
    guard let d = source, let first = beginning else { return }
    let a = max(0, min(first, t))
    let b = min(d.duration, max(first, t))
    guard b - a > 0.15 else {
      status = "两点太近了，再选一个远一点的位置"
      return
    }
    var n = d.cuts.count + 1
    while d.cuts.contains(where: { $0.name == "片段 \(n)" }) { n += 1 }
    let clip = Cut(name: "片段 \(n)", a: a, b: b, note: "手动剪辑", enabled: true, initialStart: a)
    ci = d.cuts.count - 1
    checkpoint()
    docs[di].cuts.append(clip)
    ci = d.cuts.count
    beginnings[d.id] = nil
    endFirst.remove(d.id)
    suggestions[d.id]?.removeAll { abs($0 - a) < 8 }
    status = "✓ 已添加片段 \(n) · 按 F 开始下一段"
    store()
    prepare(docs[di])
  }
  func rename(_ id: UUID) {
    guard beginning == nil else {
      hover = nil
      status = markHint
      return
    }
    guard let d = source, let j = d.cuts.firstIndex(where: { $0.id == id }) else { return }
    stop()
    hover = nil
    ci = j
    renameID = id
  }
  func nameClip(_ title: String, _ group: String) {
    let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let id = renameID, id == cut?.id, !name.isEmpty else { return }
    change {
      $0.name = name
      $0.artist = group.trimmingCharacters(in: .whitespacesAndNewlines)
      $0.named = true
      $0.titleSource = "手动命名"
    }
    renameID = nil
  }
  func setCover(_ t: Double?) {
    guard let d = source, let c = cut else { return }
    let cover = t.map { min(max(0, $0), max(0, d.duration - 1 / d.fps)) }
    change {
      $0.cover = cover
      $0.userCover = cover != nil
    }
    loading[c.id] = nil
    photos[c.id] = nil
    prepare(docs[di])
    status = cover == nil ? "正在重新选取片头" : "已设为封面 · 剪辑范围不变"
  }
  func prepare(_ d: Doc) {
    for cut in d.cuts where photos[cut.id] == nil && loading[cut.id] == nil {
      let token = UUID()
      let id = cut.id
      loading[id] = token
      coverQueue.async { [weak self] in
        let job = Job()
        let pick: CoverPick? = autoreleasepool {
          if let t = cut.cover {
            guard let bytes = try? job.jpeg(d, t, width: 1280) else { return nil }
            return CoverPick(time: t, name: nil, artist: nil, source: nil, jpeg: bytes)
          }
          var original = cut
          if let t = cut.initialStart {
            original.a = t
            original.b = min(d.duration, max(cut.b, t + 1))
          }
          return try? job.pickCover(d, original)
        }
        DispatchQueue.main.async {
          guard let self, self.loading[id] == token else { return }
          self.loading[id] = nil
          guard let i = self.docs.firstIndex(where: { $0.id == d.id }),
            let j = self.docs[i].cuts.firstIndex(where: { $0.id == id })
          else { return }
          guard let pick, let image = NSImage(data: pick.jpeg) else {
            self.status = "封面未能读取。选中片段后按 C 可指定当前画面。"
            return
          }
          self.photos[id] = image
          var live = self.docs[i].cuts[j]
          if live.cover == nil {
            live.cover = pick.time
            if live.initialStart == nil { live.initialStart = cut.a }
            if live.named != true, let name = pick.name,
              live.name.range(of: "^(片段|舞台|作品) [0-9]+$", options: .regularExpression) != nil
            {
              live.name = name
              live.artist = pick.artist
              live.titleSource = pick.source
            }
            self.docs[i].cuts[j] = live
            self.store(artwork: true)
          }
        }
      }
    }
  }
  func learn() {
    guard let d = source, let c = cut, !busy else { return }
    let worker = start("正在寻找和开头相似的画面…")
    let dir = scratch
    DispatchQueue.global(qos: .userInitiated).async {
      do {
        let hits = try worker.similar(d, c.a, dir) { p in
          DispatchQueue.main.async { self.progress = p }
        }
        DispatchQueue.main.async {
          self.busy = false
          if worker.stopped {
            self.status = "已取消"
            return
          }
          self.suggestions[d.id] = hits
          self.status = hits.isEmpty ? "没找到相似画面，试试把开头设在标题画面上" : "左侧找到 \(hits.count) 处相似画面 · 点一下查看"
        }
      } catch {
        DispatchQueue.main.async {
          self.busy = false
          self.status = "已停止查找"
          if !worker.stopped { self.problem = error.localizedDescription }
        }
      }
    }
  }
  func dropCut() {
    if cut != nil {
      checkpoint()
      docs[di].cuts.remove(at: ci)
      select(di, max(0, ci - 1))
      store()
    }
  }
  func start(_ msg: String) -> Job {
    stop()
    busy = true
    progress = 0
    status = msg
    job = Job()
    return job
  }
  @Published var pending = [URL]()
  @Published var scanning = false
  @Published var scanName = ""
  @Published var scanStart = Date()
  @Published var cancelling = false
  var recent: [URL] {
    (UserDefaults.standard.stringArray(forKey: "lastClips") ?? []).filter {
      FileManager.default.fileExists(atPath: $0)
    }.map { URL(fileURLWithPath: $0) }
  }
  func choose() {
    let p = NSOpenPanel()
    p.canChooseFiles = true
    p.canChooseDirectories = false
    p.allowsMultipleSelection = true
    p.allowedContentTypes = [
      .init(filenameExtension: "mkv") ?? .movie, .movie, .mpeg4Movie, .quickTimeMovie,
      .init(filenameExtension: "m4v") ?? .movie,
    ]
    if p.runModal() == .OK { ask(p.urls) }
  }
  func ask(_ urls: [URL]) {
    guard !busy, pending.isEmpty else { return }
    stop()
    pending = urls.filter { $0.isFileURL }
  }
  func importMode(_ auto: Bool) {
    let files = pending
    pending = []
    load(files, automatic: auto)
  }
  func cancelScan() {
    cancelling = true
    job.stop()
  }
  func applyScan(_ scan: Doc, at i: Int) {
    let old = docs[i]
    guard old.fingerprint == scan.fingerprint else {
      docs[i] = scan
      return
    }
    guard !scan.cuts.isEmpty else { return }
    if i == di { checkpoint() }
    docs[i].cuts = scan.cuts
    docs[i].previewURL = scan.previewURL
    suggestions[old.id] = nil
  }
  func load(_ urls: [URL], automatic: Bool = true, rescan: Bool = false) {
    if rescan && beginning != nil {
      status = markHint
      return
    }
    guard !busy, !urls.isEmpty else { return }
    var seen = Set<URL>()
    let list = urls.filter { $0.isFileURL && seen.insert($0).inserted }
    guard !list.isEmpty else { return }
    let old = docs
    let cache = library
    let worker = start("正在读取视频…")
    let dir = Bundle.main.resourceURL!
    let temp = scratch
    scanName = list[0].lastPathComponent
    scanStart = Date()
    scanning = automatic
    cancelling = false
    DispatchQueue.global(qos: .userInitiated).async {
      var added = [Doc]()
      var errors = [String]()
      var found = 0
      var replaced = false
      for (n, url) in list.enumerated() {
        if worker.stopped { break }
        let name = (list.count > 1 ? "\(n+1) / \(list.count)   ·   " : "") + url.lastPathComponent
        let update: (Double, String) -> Void = { fraction, message in
          DispatchQueue.main.async {
            guard self.job === worker, self.busy else { return }
            self.scanName = name
            self.status = message
            self.progress = max(self.progress, (Double(n) + fraction) / Double(list.count))
          }
        }
        do {
          update(0, "正在读取视频…")
          var d = try worker.probe(url)
          if added.contains(where: { $0.fingerprint == d.fingerprint }) { continue }
          d.previewURL = try worker.preparePreview(d, temp) { update(0.015, "正在准备兼容预览…") }
          let file = cache.appendingPathComponent(d.fingerprint + ".json")
          var saved = [Cut]()
          if !rescan {
            if let existing = old.first(where: { $0.fingerprint == d.fingerprint }) {
              saved = existing.cuts
              d.id = existing.id
            } else if let data = try? Data(contentsOf: file) {
              saved = try JSONDecoder().decode([Cut].self, from: data)
            }
            saved.removeAll {
              !$0.enabled && $0.note.hasSuffix("· 整段") && $0.omit.isEmpty && $0.a == 0
                && $0.b == d.duration && $0.name == url.deletingPathExtension().lastPathComponent
            }
          }
          d.cuts = saved
          if automatic {
            var fresh = [Cut]()
            if d.duration > 12 {
              fresh = try worker.autoCuts(d, dir) { p, msg in update(0.045 + p * 0.945, msg) }
            }
            // Retire superseded automatic guesses only after a successful scan.
            // Manual cuts, custom names and covers remain. store() archives the old list.
            if fresh.contains(where: { $0.note == Cut.stagedNote }),
              d.cuts.contains(where: { $0.oldAutomaticRange })
            {
              d.cuts.removeAll { $0.oldAutomaticRange }
              replaced = true
            }
            found += fresh.count
            for c in fresh
            where !d.cuts.contains(where: { abs($0.a - c.a) < 1 && abs($0.b - c.b) < 2 }) {
              d.cuts.append(c)
            }
          }
          if !worker.stopped {
            added.append(d)
            update(1, "正在整理片段…")
          }
        } catch {
          if !worker.stopped {
            errors.append(url.lastPathComponent + "  " + error.localizedDescription)
          }
        }
      }
      let result = added
      let err = errors
      let total = found
      let updated = replaced
      DispatchQueue.main.async {
        self.busy = false
        self.scanning = false
        self.cancelling = false
        if !result.isEmpty {
          for d in result {
            if let i = self.docs.firstIndex(where: { $0.fingerprint == d.fingerprint })
              ?? self.docs.firstIndex(where: { $0.url == d.url })
            {
              if rescan { self.applyScan(d, at: i) } else { self.docs[i] = d }
              self.prepare(self.docs[i])
            } else {
              self.docs.append(d)
              self.prepare(d)
            }
          }
          let index = self.docs.firstIndex(where: { $0.url == result[0].url }) ?? 0
          self.select(index)
          if !automatic { self.newClip() }
          UserDefaults.standard.set(self.docs.map { $0.url.path }, forKey: "lastClips")
          self.store()
        }
        if worker.stopped {
          self.status = "已取消，已完成的素材仍可编辑"
        } else if result.isEmpty {
          self.status = "没有导入视频"
        } else if rescan {
          self.status = total > 0 ? "重新扫描完成 · 按 ⌘Z 恢复之前的片段" : "未找到新片段，原有剪辑已保留"
        } else if updated {
          self.status = "已更新自动分段 · 旧记录可在「历史版本」恢复"
        } else if automatic {
          self.status = total > 0 ? "找到 \(total) 个候选片段 · 试看后勾选导出" : "没有找到可靠的分段，可以直接手剪"
        } else {
          self.status = self.markHint
        }
        if !err.isEmpty { self.problem = err.joined(separator: "\n") }
      }
    }
  }
  func export(_ precise: Bool, _ verify: Bool, _ jpg: Bool = false) {
    if jpg && preparing {
      status = "封面还在提取，请稍后导出"
      return
    }
    let items = queue
    guard !items.isEmpty else { return }
    if items.contains(where: { !$0.1.valid }) {
      problem = "选中的片段有无效时间或空名称。"
      return
    }
    let p = NSOpenPanel()
    p.canChooseFiles = false
    p.canChooseDirectories = true
    p.canCreateDirectories = true
    p.prompt = "导出到这里"
    p.message = "将导出 \(items.count) 个 MP4" + (jpg ? " 和同名 JPG 封面" : "") + "，同名文件自动编号。"
    if !precise { p.message += " 快剪可能保留播放器隐藏的边界帧。分享敏感内容时请用精确导出。" }
    guard p.runModal() == .OK, let dir = p.url else { return }
    store()
    let worker = start("准备导出…")
    DispatchQueue.global(qos: .userInitiated).async {
      var done = 0
      var errors = [String]()
      for (n, pair) in items.enumerated() {
        if worker.stopped { break }
        do {
          _ = try worker.export(
            pair.0, pair.1, dir, precise: precise, verify: verify, jpg: jpg,
            progress: { fraction in
              DispatchQueue.main.async {
                self.progress = max(self.progress, (Double(n) + fraction) / Double(items.count))
              }
            }
          ) { label in
            DispatchQueue.main.async {
              self.status = "\(label)  ·  \(n+1)/\(items.count)  \(pair.1.name)"
            }
          }
          done += 1
        } catch {
          if !worker.stopped { errors.append(pair.1.name + "\n" + error.localizedDescription) }
        }
      }
      let message = (worker.stopped ? "已停止  ·  " : "") + "已导出 \(done) / \(items.count) 个片段"
      let err = errors
      DispatchQueue.main.async {
        self.busy = false
        self.lastFolder = dir
        self.status = message
        if !err.isEmpty { self.problem = err.joined(separator: "\n\n") }
      }
    }
  }
}

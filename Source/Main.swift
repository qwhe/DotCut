import AVKit
import CoreImage
import SwiftUI
import UniformTypeIdentifiers

let mint = Color(red: 0.52, green: 0.96, blue: 0.78)
let canvas = Color(red: 0.065, green: 0.071, blue: 0.085)
let panel = Color(red: 0.107, green: 0.116, blue: 0.134)
let line = Color.white.opacity(0.085)
let faint = Color.white.opacity(0.62)

struct Player: NSViewRepresentable {
  var engine: AVPlayer
  func makeNSView(context: Context) -> AVPlayerView {
    let v = AVPlayerView()
    v.player = engine
    v.controlsStyle = .floating
    v.showsFullScreenToggleButton = true
    v.allowsPictureInPicturePlayback = true
    return v
  }
  func updateNSView(_ view: AVPlayerView, context: Context) {}
}
struct Pill: ButtonStyle {
  var primary = false
  func makeBody(configuration c: Configuration) -> some View {
    c.label.font(.system(size: 13, weight: .medium)).foregroundStyle(
      primary ? Color.black : Color.white
    ).padding(.horizontal, 14).frame(height: 34)
      .background(primary ? mint : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
      .opacity(c.isPressed ? 0.62 : 1)
  }
}
struct TimeBox: View {
  let label: String
  let t: Double
  let start: Bool
  @ObservedObject var s: Studio
  let id: UUID
  @State var value = ""
  @FocusState var focused: Bool
  func commit() {
    if let n = parse(value) { s.edge(start, n, for: id) } else { s.problem = "请输入秒数或时:分:秒.毫秒。" }
    value = stamp(start ? s.cut?.a ?? t : s.cut?.b ?? t, true)
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 9) {
      HStack {
        Text(label).foregroundStyle(faint)
        Spacer()
        Button("用当前画面") { s.edge(start, s.now) }.foregroundStyle(mint)
      }.font(.system(size: 12)).buttonStyle(.plain)
      HStack {
        Button {
          s.stop()
          s.seek(start ? t : max(0, t - 1 / (s.source?.fps ?? 25)))
        } label: {
          Image(systemName: "scope")
        }.help("定位到此处")
        TextField("", text: $value).font(.system(size: 16, weight: .medium, design: .monospaced))
          .textFieldStyle(.plain).focused($focused).onSubmit {
            commit()
            focused = false
          }.onChange(of: focused) { _, v in if !v && value != stamp(t, true) { commit() } }
        ForEach([-1, 1], id: \.self) { n in
          Button {
            s.edge(start, t + Double(n) / (s.source?.fps ?? 25))
          } label: {
            Image(systemName: n < 0 ? "chevron.left" : "chevron.right").frame(width: 21, height: 24)
              .background(line, in: RoundedRectangle(cornerRadius: 5))
          }.help(n < 0 ? "提前一帧" : "推后一帧")
        }
      }.buttonStyle(.plain)
    }.padding(12).background(panel, in: RoundedRectangle(cornerRadius: 10))
      .onAppear { value = stamp(t, true) }.onChange(of: t) { _, new in value = stamp(new, true) }
  }
}
struct Sidebar: View {
  @ObservedObject var s: Studio
  @State var ask = false
  var body: some View {
    VStack(spacing: 14) {
      HStack {
        Text("素材").font(.headline)
        Spacer()
        Button {
          s.docs.remove(at: s.di)
          s.select(max(0, s.di - 1))
          if s.docs.isEmpty { s.status = "素材已移出，剪辑标记已保留" }
        } label: {
          Image(systemName: "minus.circle")
        }.buttonStyle(.plain).disabled(s.beginning != nil).help("移出当前视频，原文件不变")
      }
      Picker("", selection: Binding(get: { s.di }, set: { s.select($0) })) {
        ForEach(s.docs.indices, id: \.self) { i in Text(s.docs[i].url.lastPathComponent).tag(i) }
      }.labelsHidden().frame(maxWidth: .infinity)
      if let d = s.source {
        HStack {
          Text(stamp(d.duration) + "  ·  \(Int(d.fps.rounded())) fps").font(
            .caption.monospacedDigit()
          ).foregroundStyle(faint)
          Spacer()
          Button("重新扫描") { ask = true }.disabled(s.beginning != nil).buttonStyle(.plain)
            .foregroundStyle(mint).confirmationDialog(
              "找到新片段后会替换当前剪辑，可按 ⌘Z 撤销。", isPresented: $ask, titleVisibility: .visible
            ) {
              Button("重新扫描", role: .destructive) { s.load([d.url], rescan: true) }
            }
        }
        Divider()
        HStack {
          Text("片段  \(d.cuts.count)").font(.headline)
          Spacer()
          Button(d.cuts.allSatisfy { $0.enabled } && !d.cuts.isEmpty ? "取消全选" : "全选") {
            s.checkpoint()
            let enable = !d.cuts.allSatisfy { $0.enabled }
            for i in d.cuts.indices { s.docs[s.di].cuts[i].enabled = enable }
            s.store()
          }.disabled(d.cuts.isEmpty)
          if !d.cuts.isEmpty && s.beginning == nil {
            Button("＋ 新片段") { s.newClip() }.foregroundStyle(mint)
          }
        }.buttonStyle(.plain)
        ScrollViewReader { proxy in
          ScrollView {
            LazyVStack(spacing: 10) {
              if d.cuts.isEmpty {
                VStack(spacing: 10) {
                  Image(systemName: "scissors").font(.title2)
                  Text("剪好的片段会放在这里")
                  Text("选好结尾后自动勾选").font(.caption)
                }.foregroundStyle(faint).padding(.vertical, 32)
              }
              ForEach(Array(d.cuts.enumerated()), id: \.element.id) { i, c in
                ClipCard(s: s, d: d, c: c, index: i).id(c.id)
              }
            }
          }.onChange(of: s.cut?.id) { _, id in
            if let id {
              withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .center) }
            }
          }
        }
        if let hits = s.suggestions[d.id], !hits.isEmpty {
          Divider()
          HStack {
            Text("相似画面 · 点选查看").font(.headline)
            Spacer()
            Button("收起") { s.suggestions[d.id] = nil }.buttonStyle(.plain)
          }
          ScrollView {
            LazyVStack {
              ForEach(hits, id: \.self) { t in
                Button {
                  s.newClip()
                  s.seek(t)
                } label: {
                  HStack {
                    Image(systemName: "play.circle")
                    Text(stamp(t)).monospacedDigit()
                    Spacer()
                    Text("查看").foregroundStyle(mint)
                  }.padding(8).background(line, in: RoundedRectangle(cornerRadius: 7))
                }.buttonStyle(.plain)
              }
            }
          }.frame(maxHeight: 155)
        }
        if !d.cuts.isEmpty {
          Text("勾选导出  ·  双击名称修改  ·  ↑ ↓ 切换").font(.caption).foregroundStyle(faint).fixedSize(
            horizontal: false, vertical: true)
        }
      }
    }.padding(16).frame(width: 298).background(panel)
  }
}
struct VictoryMark: View {
  var body: some View {
    Canvas { context, size in
      context.withCGContext { ctx in
        ctx.saveGState()
        let ratio = min(size.width, size.height) / 716
        ctx.scaleBy(x: ratio, y: ratio)
        ctx.translateBy(x: -154, y: -142)
        DotSymbol.draw(ctx, tile: false, flat: size.width < 50)
        ctx.restoreGState()
      }
    }
  }
}
struct Empty: View {
  @ObservedObject var s: Studio
  var body: some View {
    VStack(spacing: 24) {
      Spacer()
      VictoryMark().frame(width: 106, height: 106).accessibilityHidden(true)
      VStack(spacing: 10) {
        Text("把视频拖到这里").font(.system(size: 28, weight: .semibold))
        Text("导入后，可选自动分段或手动分段").foregroundStyle(faint)
      }.padding(.top, 14)
      Button {
        s.choose()
      } label: {
        Label("选择本地视频", systemImage: "plus").frame(width: 138)
      }.buttonStyle(Pill(primary: true))
      if !s.recent.isEmpty {
        Button("重新打开上次的素材  ↗") { s.ask(s.recent) }.buttonStyle(.plain).foregroundStyle(mint)
      }
      Text("支持多选  ·  MP4、MOV、M4V、MKV").font(.caption).foregroundStyle(faint)
      Spacer()
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(panel.opacity(0.45), in: RoundedRectangle(cornerRadius: 20))
      .overlay(
        RoundedRectangle(cornerRadius: 20).stroke(
          mint.opacity(0.24), style: StrokeStyle(lineWidth: 1, dash: [7, 6]))
      ).padding(28)
  }
}
struct ImportChoice: View {
  @ObservedObject var s: Studio
  func option(_ auto: Bool) -> some View {
    Button {
      s.importMode(auto)
    } label: {
      HStack(spacing: 16) {
        Image(systemName: auto ? "waveform.and.magnifyingglass" : "scissors")
          .font(.system(size: 22, weight: .medium)).foregroundStyle(auto ? mint : Color.white)
          .frame(width: 46, height: 46).background(
            (auto ? mint : Color.white).opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
        VStack(alignment: .leading, spacing: 5) {
          Text(auto ? "自动分段" : "手动分段").font(.system(size: 17, weight: .semibold))
          Text(auto ? "分析声音和重复画面，找出可能的片段" : "空格播放或暂停，F 标开头，J 标结尾").font(.system(size: 13))
            .foregroundStyle(faint)
        }
        Spacer()
        Image(systemName: "chevron.right").foregroundStyle(auto ? mint : faint)
      }.padding(17).background(
        (auto ? mint : Color.white).opacity(0.05), in: RoundedRectangle(cornerRadius: 14)
      )
      .overlay(RoundedRectangle(cornerRadius: 14).stroke(auto ? mint.opacity(0.45) : line))
      .contentShape(Rectangle())
    }.buttonStyle(.plain)
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("想怎么剪？").font(.system(size: 24, weight: .bold))
        Spacer()
        Button {
          s.pending = []
        } label: {
          Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(faint)
        }.buttonStyle(.plain).keyboardShortcut(.cancelAction).help("取消导入")
      }
      Text(
        (s.pending.first?.lastPathComponent ?? "")
          + (s.pending.count > 1 ? " 等 \(s.pending.count) 个视频" : "")
      ).lineLimit(1).truncationMode(.middle).foregroundStyle(faint).padding(.bottom, 8)
      option(true)
      option(false)
      Text("原片和已有标记会保留。自动找到的片段可先试看。").font(.caption).foregroundStyle(faint).padding(.top, 5)
    }.padding(28).frame(width: 488).background(panel).preferredColorScheme(.dark)
  }
}
struct ScanProgress: View {
  @ObservedObject var s: Studio
  var body: some View {
    VStack(spacing: 22) {
      HStack {
        VStack(alignment: .leading, spacing: 9) {
          Text(s.cancelling ? "正在停止…" : "正在自动分段").font(.system(size: 25, weight: .bold))
          Text(s.scanName).font(.system(size: 14)).foregroundStyle(faint).lineLimit(1)
            .truncationMode(.middle)
        }
        Spacer()
        Text("\(Int(min(s.progress,1)*100))%").font(
          .system(size: 50, weight: .bold, design: .rounded)
        ).monospacedDigit().foregroundStyle(mint)
      }
      GeometryReader { g in
        ZStack(alignment: .leading) {
          Capsule().fill(Color.white.opacity(0.11))
          Capsule().fill(mint).frame(width: max(0, min(1, s.progress) * g.size.width)).animation(
            .easeOut(duration: 0.25), value: s.progress)
        }
      }.frame(height: 16).accessibilityLabel("分段进度").accessibilityValue("\(Int(s.progress*100))%")
      HStack(spacing: 10) {
        ProgressView().controlSize(.small)
        Text(s.status).font(.system(size: 14)).monospacedDigit()
        Spacer()
        TimelineView(.periodic(from: s.scanStart, by: 1)) { tick in
          Text("已用时 " + stamp(tick.date.timeIntervalSince(s.scanStart))).font(
            .callout.monospacedDigit()
          ).foregroundStyle(faint)
        }
      }
      Divider()
      HStack {
        Text("正在本机处理，原片保持不变").foregroundStyle(faint)
        Spacer()
        Button("停止分析") { s.cancelScan() }.buttonStyle(Pill()).disabled(s.cancelling)
      }
    }.padding(36).frame(width: 640).background(panel, in: RoundedRectangle(cornerRadius: 22))
      .overlay(RoundedRectangle(cornerRadius: 22).stroke(line))
      .frame(maxWidth: .infinity, maxHeight: .infinity).background(canvas)
  }
}
struct MainView: View {
  @StateObject private var s = Studio()
  @State private var over = false
  @AppStorage("precise") var precise = true
  @AppStorage("verify") var verify = true
  @AppStorage("exportCover") var jpg = false
  @State private var info = false
  @State private var historyOpen = false
  @State private var aboutOpen = false
  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 12) {
        Button {
          aboutOpen = true
        } label: {
          HStack(spacing: 11) {
            VictoryMark().frame(width: 34, height: 34).accessibilityHidden(true)
            Text("Dot Cut").font(.system(size: 21, weight: .bold, design: .rounded))
          }.contentShape(Rectangle())
        }.buttonStyle(.plain).help("关于 Dot Cut").accessibilityLabel("关于 Dot Cut")
        Spacer()
        if s.source != nil {
          Button {
            historyOpen = true
          } label: {
            Label("历史版本", systemImage: "clock.arrow.circlepath")
          }.buttonStyle(.plain).disabled(s.busy || s.beginning != nil || s.mark != nil)
          Button {
            s.undo()
          } label: {
            Label("撤销", systemImage: "arrow.uturn.backward")
          }.buttonStyle(.plain).disabled(!s.canUndo || s.busy).help("撤销 ⌘Z")
        }
        Button {
          info = true
        } label: {
          Image(systemName: "questionmark.circle").font(.title3)
        }.buttonStyle(.plain)
        Button {
          s.choose()
        } label: {
          Label("导入视频", systemImage: "plus")
        }.buttonStyle(Pill()).keyboardShortcut("o").disabled(s.busy)
      }.padding(.horizontal, 22).frame(height: 64)
      Divider()
      Group {
        if s.scanning {
          ScanProgress(s: s)
        } else if let d = s.source {
          HStack(spacing: 0) {
            Sidebar(s: s)
            VStack(spacing: 14) {
              Player(engine: s.player).frame(minHeight: 200, maxHeight: .infinity).clipShape(
                RoundedRectangle(cornerRadius: 12)
              )
              .overlay {
                if !s.playing, s.beginning == nil, let id = s.hover, let photo = s.photos[id],
                  let cut = d.cuts.first(where: { $0.id == id })
                {
                  ZStack(alignment: .bottom) {
                    Color.black
                    Image(nsImage: photo).resizable().scaledToFit()
                    Text(cut.displayName).lineLimit(1).font(.headline).padding(.vertical, 6)
                      .padding(.horizontal, 14).background(.black.opacity(0.7), in: Capsule())
                      .padding(12)
                  }.clipShape(RoundedRectangle(cornerRadius: 12)).allowsHitTesting(false)
                }
              }
              Clock(s: s, d: d, c: s.cut).id(d.id)
              Divider()
              Controls(s: s, d: d)
            }.padding(20).frame(maxWidth: .infinity)
          }
        } else {
          Empty(s: s)
        }
      }.disabled(s.busy && !s.scanning)
      if !s.scanning {
        Divider()
        HStack(spacing: 14) {
          if s.busy {
            ProgressView().controlSize(.small)
            Text(s.status).lineLimit(1)
            Spacer()
            if s.progress > 0 {
              ProgressView(value: s.progress).frame(width: 140)
              Text("\(Int(s.progress*100))%").monospacedDigit()
            }
            Button("停止") { s.job.stop() }.buttonStyle(Pill())
          } else {
            Text(s.status).foregroundStyle(faint).font(.caption).lineLimit(2).help(s.status)
            if let folder = s.lastFolder {
              Button("打开文件夹") { NSWorkspace.shared.open(folder) }.buttonStyle(.plain)
                .foregroundStyle(mint)
            }
            Spacer()
            if !s.docs.isEmpty && (!s.queue.isEmpty || s.cut != nil) {
              Picker("", selection: $precise) {
                Text("智能快剪").tag(false)
                Text("精确").tag(true)
              }.pickerStyle(.segmented).frame(width: 155).labelsHidden().help(
                "快剪优先保留原编码，必要时自动转精确。精确会重新编码，适合分享和严格裁切。")
              Menu {
                Toggle("完整检查音画", isOn: $verify)
                Toggle("同时导出 JPG 封面", isOn: $jpg)
              } label: {
                Label(jpg ? "选项 · JPG" : "选项", systemImage: "slider.horizontal.3")
              }.fixedSize()
              Button {
                s.export(precise, verify, jpg)
              } label: {
                Label(
                  s.naming ? "正在识别名称…" : s.queue.isEmpty ? "请先勾选片段" : "导出 \(s.queue.count) 个片段",
                  systemImage: "square.and.arrow.up"
                ).frame(minWidth: 110)
              }.buttonStyle(Pill(primary: true)).keyboardShortcut("e").disabled(
                s.naming || (jpg && s.preparing) || s.queue.isEmpty
                  || (s.cut == nil && s.beginning != nil)
              ).opacity(s.queue.isEmpty || (s.cut == nil && s.beginning != nil) ? 0.45 : 1)
            }
          }
        }.padding(.horizontal, 22).frame(height: 66)
      }
    }.frame(minWidth: 1000, minHeight: 720).background(canvas).preferredColorScheme(.dark).tint(
      mint
    )
    .overlay {
      if over {
        RoundedRectangle(cornerRadius: 15).stroke(mint, lineWidth: 3).allowsHitTesting(false)
      }
    }
    .onAppear { s.installKeys() }.onDisappear { s.removeKeys() }
    .sheet(isPresented: Binding(get: { s.renameID != nil }, set: { if !$0 { s.renameID = nil } })) {
      if let c = s.cut { RenameSheet(s: s, name: c.name, artist: c.artist ?? "") }
    }
    .dropDestination(for: URL.self) { urls, _ in
      guard !s.busy, s.pending.isEmpty else { return false }
      s.ask(urls)
      return true
    } isTargeted: {
      over = $0
    }
    .alert(
      "请检查", isPresented: Binding(get: { !s.problem.isEmpty }, set: { if !$0 { s.problem = "" } })
    ) {
      Button("知道了") { s.problem = "" }
    } message: {
      Text(s.problem)
    }
    .sheet(isPresented: Binding(get: { !s.pending.isEmpty }, set: { if !$0 { s.pending = [] } })) {
      ImportChoice(s: s)
    }
    .onReceive(NotificationCenter.default.publisher(for: .showDotAbout)) { _ in aboutOpen = true }
    .sheet(isPresented: $aboutOpen) { AboutDotCut() }
    .sheet(isPresented: $historyOpen) { if let d = s.source { VersionsView(s: s, doc: d) } }
    .sheet(isPresented: $info) {
      VStack(alignment: .leading, spacing: 16) {
        Text("剪出想要的片段").font(.title.bold())
        Text("导入视频后选自动分段或手动分段。自动找到的片段需要先勾选，手动剪好的片段会自动勾选。")
        Text("点击或拖动时间轴定位，选 10 秒放大细节。按 F、J 标记两端，也可点「标记这里」再点「完成片段」。按住 ⌥ 拖动绿色把手可修剪。")
        Text("智能快剪可能保留播放器隐藏的边界帧。精确导出会重新编码。导出封面和完整检查在「选项」里。")
        Text("空格  播放或暂停　　F  开头　　J  结尾　　Esc  取消标记")
        Text("← →  逐帧移动　　⇧ ← →  前后 5 秒　　↑ ↓  切换片段")
        Text("回车  改名　　C  换封面　　Delete  删除片段")
        Text("⌘ Z  撤销　　⌘ E  导出勾选的片段")
        Text("悬停在封面上可查看大图。更改剪辑范围后仍保留原封面。勾选「导出封面」后会额外保存同名 JPG。")
        Text("本机处理  ·  首选 H.264 / AAC  ·  需要 FFmpeg 和 FFprobe").foregroundStyle(faint)
        Button("开始剪辑") { info = false }.buttonStyle(Pill(primary: true))
      }.lineSpacing(4).padding(30).frame(width: 500)
    }
  }
}
final class Delegate: NSObject, NSApplicationDelegate {
  func applicationDidFinishLaunching(_ n: Notification) { NSApp.activate(ignoringOtherApps: true) }
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
extension Notification.Name {
  fileprivate static let showDotAbout = Notification.Name("DotCut.showAbout")
}

private struct AboutDotCut: View {
  @Environment(\.dismiss) private var dismiss
  @State private var copied = false
  @State private var showSupport = false
  private let project = URL(string: "https://github.com/qwhe/DotCut")!
  private var version: String {
    let info = Bundle.main.infoDictionary ?? [:]
    let release = info["CFBundleShortVersionString"] as? String ?? "—"
    let build = info["CFBundleVersion"] as? String ?? "—"
    return "v" + release + " (" + build + ")"
  }
  private var support: URL? {
    guard let value = Bundle.main.object(forInfoDictionaryKey: "DotCutSupportURL") as? String,
      let url = URL(string: value), url.scheme == "https", let host = url.host,
      ["ifdian.net", "afdian.com"].contains(host), url.user == nil,
      nil == url.password, url.port == nil, url.query == nil, url.fragment == nil,
      url.path.range(of: #"\A/a/[A-Za-z0-9_-]{1,64}\z"#, options: .regularExpression) != nil
    else { return nil }
    return url
  }
  private func code(_ link: URL) -> NSImage? {
    guard let generator = CIFilter(name: "CIQRCodeGenerator") else { return nil }
    generator.setValue(Data(link.absoluteString.utf8), forKey: "inputMessage")
    generator.setValue("M", forKey: "inputCorrectionLevel")
    guard let pixels = generator.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
      let bitmap = CIContext().createCGImage(pixels, from: pixels.extent)
    else { return nil }
    return NSImage(cgImage: bitmap, size: NSSize(width: 156, height: 156))
  }
  private func nav(_ title: String, _ icon: String, _ suffix: String) -> some View {
    Link(destination: suffix.isEmpty ? project : project.appendingPathComponent(suffix)) {
      HStack(spacing: 6) {
        Image(systemName: icon).foregroundStyle(mint)
        Text(title)
        Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .semibold))
          .foregroundStyle(faint)
      }.frame(maxWidth: .infinity).frame(height: 36).background(
        Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
    }.buttonStyle(.plain)
  }
  private func drawTrack(_ ctx: CGContext, _ size: CGSize) {
    let step: CGFloat = size.width / 72.0
    let start: CGFloat = step * 16.0
    let end: CGFloat = step * 57.0
    ctx.setFillColor(DotSymbol.color(0x93F4CD, 0.09))
    ctx.fill(CGRect(x: start, y: 0, width: end - start, height: size.height))
    for i in 0..<72 {
      let t = Double(i)
      let x: CGFloat = (CGFloat(i) + 0.5) * step
      let wave: Double = sin(t * 0.2) * cos(t * 0.09)
      let height: CGFloat = 3.0 + CGFloat(abs(wave + 0.45 * sin(t * 0.87))) * 15.0
      let box = CGRect(x: x - 1.25, y: (size.height - height) / 2, width: 2.5, height: height)
      ctx.setFillColor(
        x > start && x < end ? DotSymbol.color(0x93F4CD) : DotSymbol.color(0xffffff, 0.22))
      ctx.addPath(CGPath(roundedRect: box, cornerWidth: 1.25, cornerHeight: 1.25, transform: nil))
      ctx.fillPath()
    }
    ctx.setFillColor(DotSymbol.color(0x93F4CD))
    for x in [start, end] { ctx.fill(CGRect(x: x - 1.5, y: 0, width: 3, height: size.height)) }
  }
  private var track: some View {
    Canvas { context, size in context.withCGContext { cg in drawTrack(cg, size) } }.frame(
      height: 32
    ).accessibilityHidden(true)
  }
  var body: some View {
    VStack(spacing: 0) {
      HStack {
        Text("关于 Dot Cut").font(.system(size: 13, weight: .medium)).foregroundStyle(faint)
        Spacer()
        Button {
          dismiss()
        } label: {
          Image(systemName: "xmark.circle.fill").font(.system(size: 19)).foregroundStyle(faint)
        }.buttonStyle(.plain).keyboardShortcut(.cancelAction).accessibilityLabel("关闭")
      }
      VictoryMark().frame(width: 78, height: 78).padding(.top, 2).accessibilityHidden(true)
      Text("Dot Cut").font(.system(size: 34, weight: .bold, design: .rounded)).padding(.top, 7)
      Button {
        NSPasteboard.general.clearContents()
        copied = NSPasteboard.general.setString("Dot Cut " + version, forType: .string)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
      } label: {
        HStack(spacing: 5) {
          Text(copied ? "版本号已复制" : version).monospacedDigit()
          Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.system(size: 10))
        }.font(.system(size: 12)).foregroundStyle(copied ? mint : faint)
      }.buttonStyle(.plain).help("复制版本号").padding(.top, 3)
      Text("长视频里，留下你喜欢的那几段。").font(.system(size: 16, weight: .medium)).padding(.top, 17)
      track.padding(.vertical, 18)
      HStack(spacing: 8) {
        nav("GitHub", "chevron.left.forwardslash.chevron.right", "")
        nav("查看更新", "arrow.down.circle", "releases/latest")
        nav("反馈问题", "bubble.left", "issues/new/choose")
      }.font(.system(size: 12, weight: .medium))
      if let url = support {
        Button {
          showSupport = true
        } label: {
          Label("请我喝杯咖啡", systemImage: "cup.and.saucer.fill")
        }.buttonStyle(Pill(primary: true)).padding(.top, 18)
          .popover(isPresented: $showSupport) {
            VStack(spacing: 12) {
              Text("谢谢你支持 Dot Cut").font(.headline)
              if let qr = code(url) {
                Image(nsImage: qr).interpolation(.none).resizable().frame(width: 156, height: 156)
                  .padding(14).background(Color.white, in: RoundedRectangle(cornerRadius: 9))
                  .accessibilityLabel("爱发电赞助主页二维码")
              }
              Link("打开爱发电主页 ↗", destination: url).foregroundStyle(mint)
              Text("5 元/月，可只支持一个月。").font(.callout)
              Text("自愿赞助，所有功能均可免费使用。").foregroundStyle(faint).font(.caption)
            }.padding(22).preferredColorScheme(.dark)
          }
      } else {
        Link(destination: project) { Label("喜欢 Dot Cut？去 GitHub 点颗星", systemImage: "star") }
          .buttonStyle(.plain).foregroundStyle(mint).padding(.top, 19).font(
            .system(size: 13, weight: .medium))
      }
      Divider().padding(.vertical, 17)
      Text("视频在这台 Mac 上处理，原片不会上传。").foregroundStyle(faint).font(.system(size: 12))
      HStack(spacing: 7) {
        Text("© 2026 qwhe")
        Text("·")
        Link("MIT License", destination: project.appendingPathComponent("blob/main/LICENSE"))
          .buttonStyle(.plain)
        Text("·")
        Text("FFmpeg")
      }.font(.system(size: 11)).foregroundStyle(faint).padding(.top, 6)
    }.padding(.horizontal, 26).padding(.top, 19).padding(.bottom, 22).frame(width: 450)
      .background(
        RadialGradient(
          colors: [Color(red: 0.09, green: 0.18, blue: 0.16), canvas], center: .top, startRadius: 0,
          endRadius: 240)
      )
      .preferredColorScheme(.dark)
  }
}
@main struct DotCut: App {
  @NSApplicationDelegateAdaptor(Delegate.self) var delegate
  var body: some Scene {
    Window("Dot Cut", id: "studio") { MainView() }.defaultSize(width: 1140, height: 790)
      .windowResizability(.contentMinSize)
      .commands {
        CommandGroup(replacing: .appInfo) {
          Button("关于 Dot Cut") { NotificationCenter.default.post(name: .showDotAbout, object: nil) }
        }
      }
  }
}

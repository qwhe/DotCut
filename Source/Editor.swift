import AVKit
import SwiftUI

struct ClipCard: View {
  @ObservedObject var s: Studio
  let d: Doc
  let c: Cut
  let index: Int
  var selected: Bool { s.cut?.id == c.id }
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      ZStack(alignment: .bottomTrailing) {
        Color.black
        if let pic = s.photos[c.id] {
          Image(nsImage: pic).resizable().scaledToFit().frame(
            maxWidth: .infinity, maxHeight: .infinity)
        } else if s.loading[c.id] != nil {
          ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
          Image(systemName: "film").frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(faint)
        }
        Text(stamp(c.duration)).font(.caption.monospacedDigit()).padding(.horizontal, 6).padding(
          .vertical, 3
        ).background(Color.black.opacity(0.76), in: RoundedRectangle(cornerRadius: 5)).padding(6)
      }.frame(width: 242, height: 136).clipShape(RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle()).onTapGesture { s.select(s.di, index) }
        .onHover { inside in
          if !inside && s.hover == c.id { s.hover = nil }
          if inside && s.photos[c.id] != nil { s.hover = c.id }
        }
        .help("点选片段 · 悬停查看大图")
      HStack(spacing: 9) {
        Toggle(
          "导出",
          isOn: Binding(
            get: { c.enabled },
            set: { v in
              if s.source?.id == d.id, let j = s.source?.cuts.firstIndex(where: { $0.id == c.id }) {
                s.checkpoint()
                s.docs[s.di].cuts[j].enabled = v
                s.store()
              }
            })
        ).labelsHidden().toggleStyle(.checkbox)
        VStack(alignment: .leading, spacing: 3) {
          Text(c.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
          Text((c.artist?.isEmpty == false ? c.artist : nil) ?? (c.titleSource ?? c.note))
            .foregroundStyle(faint).font(.caption).lineLimit(1)
        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
          .onTapGesture(count: 2) { s.rename(c.id) }.onTapGesture { s.select(s.di, index) }.help(
            "双击改名")
        if c.userCover == true {
          Image(systemName: "photo.badge.checkmark").foregroundStyle(mint)
        } else if c.titleSource?.contains("待确认") == true {
          Image(systemName: "text.viewfinder").foregroundStyle(.orange).help("文字识别结果，请核对")
        }
      }.padding(.horizontal, 3)
      VStack(alignment:.leading,spacing:6) {
        if let task=s.titleLookups[c.id],task.matches(d,c) {
          if let result=task.result {
            Text("候选 · " + [result.0,result.1 ?? c.artist ?? ""].filter{!$0.isEmpty}.joined(separator:" - "))
              .fixedSize(horizontal:false,vertical:true).foregroundStyle(mint)
            HStack {
              Button("采用标题") { s.acceptTitle(c.id) }.foregroundStyle(mint)
              Spacer()
              Button("保留原名") { s.dismissTitle(c.id) }
            }
          } else {
            HStack {
              if !task.finished { ProgressView().controlSize(.small) }
              Text(task.status).foregroundStyle(faint)
              Spacer()
              Button(task.finished ? "关闭" : "取消") { s.dismissTitle(c.id) }
            }
          }
        } else {
          HStack {
            Button { s.detectTitle(d,c) } label: {
              Label("重新识别标题",systemImage:"text.viewfinder")
            }.foregroundStyle(mint).help("只查找本段片头附近的标题，不重新分段")
            Spacer()
            if selected {
              Button("识别当前画面") { s.detectTitle(d,c,frame:s.now) }
                .help("用播放器当前帧提取候选，不修改剪点和封面")
            }
          }
        }
      }.buttonStyle(.plain).font(.caption).padding(.horizontal,3)
    }.padding(9).frame(width: 260)
      .background(
        selected ? mint.opacity(0.09) : Color.white.opacity(0.035),
        in: RoundedRectangle(cornerRadius: 12)
      )
      .overlay(
        RoundedRectangle(cornerRadius: 12).stroke(
          selected ? mint.opacity(0.72) : line, lineWidth: selected ? 1.5 : 1
        ).allowsHitTesting(false))
  }
}

struct RenameSheet: View {
  @ObservedObject var s: Studio
  @State var name: String
  @State var artist: String
  @FocusState var focus: Bool
  var body: some View {
    VStack(alignment: .leading, spacing: 15) {
      Text("重命名片段").font(.title2.bold())
      VStack(alignment: .leading) {
        Text("片段名称").foregroundStyle(faint)
        TextField("输入名称", text: $name).focused($focus)
      }
      VStack(alignment: .leading) {
        Text("表演者 / 团队").foregroundStyle(faint)
        TextField("选填", text: $artist)
      }
      HStack {
        Spacer()
        Button("取消") { s.renameID = nil }.keyboardShortcut(.cancelAction).buttonStyle(Pill())
        Button("保存") { s.nameClip(name, artist) }.buttonStyle(Pill(primary: true)).keyboardShortcut(
          .defaultAction
        ).disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
    }.textFieldStyle(.roundedBorder).controlSize(.large).padding(26).frame(width: 430)
      .onAppear { focus = true }.preferredColorScheme(.dark)
  }
}

struct ClipLane: View {
  @ObservedObject var s: Studio
  let d: Doc
  let now: Double
  let origin: Double
  let span: Double
  @State var handle: Bool?
  @State var moving: Double?
  func position(_ x: CGFloat, _ width: CGFloat) -> Double {
    let t = origin + min(1, max(0, Double(x / max(1, width)))) * span
    return max(origin, min(origin + span, (t * d.fps).rounded() / d.fps))
  }
  var body: some View {
    GeometryReader { g in
      let width = g.size.width
      let w = width / span
      ZStack(alignment: .leading) {
        RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.065))
        ForEach(d.cuts.filter { $0.b >= origin && $0.a <= origin + span }) { item in
          let selected = s.cut?.id == item.id
          let a = (selected && handle == true ? moving : nil) ?? item.a
          let b = (selected && handle == false ? moving : nil) ?? item.b
          RoundedRectangle(cornerRadius: 4).fill(
            mint.opacity(selected ? 0.78 : (item.enabled ? 0.45 : 0.21))
          )
          .frame(width: max(2, (min(b, origin + span) - max(a, origin)) * w), height: 22).offset(
            x: max(0, a - origin) * w)
          if selected {
            ForEach(item.omit.indices, id: \.self) { i in
              Rectangle().fill(.orange).frame(
                width: max(
                  0, (min(item.omit[i].b, origin + span) - max(item.omit[i].a, origin)) * w),
                height: 20
              ).offset(x: max(0, item.omit[i].a - origin) * w)
            }
            ForEach([true, false], id: \.self) { start in
              Capsule().fill(mint).frame(width: 7, height: 27).overlay(
                Capsule().fill(Color.black.opacity(0.65)).frame(width: 1.5, height: 13)
              )
              .offset(x: ((start ? a : b) - origin) * w - 3.5)
            }
          }
        }
        if let start = s.beginning {
          RoundedRectangle(cornerRadius: 4).fill(mint.opacity(0.35)).frame(
            width: max(0, (min(origin + span, max(start, now)) - max(origin, min(start, now))) * w),
            height: 22
          ).offset(x: max(0, min(start, now) - origin) * w)
          Capsule().fill(mint).frame(width: 5, height: 28).offset(x: (start - origin) * w - 2)
        } else if d.cuts.isEmpty {
          Text("空格播放或暂停，F 标开头，J 标结尾").font(.caption).foregroundStyle(faint).frame(
            maxWidth: .infinity)
        }
        Rectangle().fill(.white).frame(width: 1.5, height: 28).offset(
          x: min(width - 1.5, max(0, (now - origin) * w)))
      }.frame(width: width, height: 30, alignment: .leading).clipped().contentShape(Rectangle())
        .gesture(
          DragGesture(minimumDistance: 0).onChanged { value in
            let at = position(value.location.x, width)
            guard let c = s.cut, s.beginning == nil,
              handle != nil || NSEvent.modifierFlags.contains(.option)
            else {
              s.scrub(at)
              return
            }
            let x = value.startLocation.x
            let left = abs(x - (c.a - origin) * w)
            let right = abs(x - (c.b - origin) * w)
            if handle == nil && min(left, right) < 8 {
              handle = left == right ? x < (c.a - origin) * w : left < right
            }
            if let side = handle, abs(value.translation.width) > 1 {
              let bound = side ? min(at, c.b - 0.16) : max(at, c.a + 0.16)
              moving = bound
              s.scrub(bound)
            } else if handle == nil {
              s.scrub(at)
            }
          }.onEnded { value in
            if let side = handle, let at = moving {
              s.edge(side, at)
            } else {
              s.scrub(position(value.location.x, width))
            }
            handle = nil
            moving = nil
          })
    }.frame(height: 30).help("点击或拖动找画面，F 标开头，J 标结尾。按住 ⌥ 拖动绿色把手可修剪。")
  }
}

struct EditWindow {
  let duration: Double
  var length: Double
  var center: Double
  var span: Double { length <= 0 ? duration : min(length, duration) }
  var start: Double { min(duration - span, max(0, center - span / 2)) }
  var end: Double { start + span }
}
struct Clock: View {
  @ObservedObject var s: Studio
  var d: Doc
  var c: Cut?
  @State private var length = 0.0
  @State private var center = 0.0
  var body: some View {
    TimelineView(.periodic(from: .now, by: 0.1)) { _ in
      let now = min(d.duration, max(0, s.now))
      let range = EditWindow(duration: d.duration, length: length, center: center)
      VStack(spacing: 8) {
        HStack(spacing: 12) {
          Text(stamp(now, true)).foregroundStyle(mint).monospacedDigit()
          Text("/  " + stamp(d.duration)).foregroundStyle(faint).monospacedDigit()
          if let a = s.beginning {
            Text("已选 " + stamp(abs(now - a), true)).foregroundStyle(mint).monospacedDigit()
          }
          Spacer()
          Button {
            s.move(-5)
          } label: {
            Image(systemName: "gobackward.5")
          }.help("后退 5 秒 ⇧←")
          Button {
            s.move(-1 / d.fps)
          } label: {
            Image(systemName: "backward.frame.fill")
          }.help("上一帧 ←")
          Button {
            s.playPause()
          } label: {
            Image(systemName: s.playing ? "pause.fill" : "play.fill").frame(width: 18)
          }.help("播放 / 暂停 · 空格")
          Button {
            s.move(1 / d.fps)
          } label: {
            Image(systemName: "forward.frame.fill")
          }.help("下一帧 →")
          Button {
            s.move(5)
          } label: {
            Image(systemName: "goforward.5")
          }.help("前进 5 秒 ⇧→")
          Picker("倍速", selection: Binding(get: { s.speed }, set: { s.setSpeed($0) })) {
            ForEach([Float(1), 1.5, 2, 3], id: \.self) { n in Text(String(format: "%g×", n)).tag(n)
            }
          }.labelsHidden().frame(width: 68)
        }.buttonStyle(.plain).font(.system(size: 13, weight: .medium))
        HStack(spacing: 12) {
          Text(length == 0 ? "时间轴" : stamp(range.start) + " – " + stamp(range.end)).font(
            .caption.monospacedDigit()
          ).foregroundStyle(faint)
          Spacer()
          ForEach([0.0, 300, 60, 10], id: \.self) { value in
            if value < d.duration {
              Button(value == 0 ? "全片" : value == 300 ? "5 分钟" : value == 60 ? "1 分钟" : "10 秒") {
                center = now
                length = value
              }.buttonStyle(.plain).font(.caption.bold()).foregroundStyle(
                value == length ? mint : faint
              )
              .padding(.horizontal, 6).padding(.vertical, 3).background(
                value == length ? mint.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 5)
              )
            }
          }
        }.help("以当前画面为中心放大时间轴，点全片恢复")
        if length > 0 {
          GeometryReader { g in
            let ratio = g.size.width / d.duration
            ZStack(alignment: .leading) {
              Capsule().fill(Color.white.opacity(0.15)).frame(height: 5)
              RoundedRectangle(cornerRadius: 3).fill(mint.opacity(0.5)).frame(
                width: max(3, range.span * ratio), height: 9
              ).offset(x: range.start * ratio)
              Rectangle().fill(.white).frame(width: 2, height: 12).offset(x: now * ratio)
            }.frame(height: 12).contentShape(Rectangle()).gesture(
              DragGesture(minimumDistance: 0).onChanged { v in
                center = min(d.duration, max(0, v.location.x / ratio))
                s.scrub(center)
              })
          }.frame(height: 12).help("全片导航，拖动可换到其他位置")
        }
        ClipLane(s: s, d: d, now: now, origin: range.start, span: range.span)
          .onChange(of: now) { _, t in
            if length > 0 && (t < range.start - 0.0001 || t > range.end + 0.0001) { center = t }
          }
          .onChange(of: length) { _, _ in center = now }

      }
    }
  }
}

struct Controls: View {
  @ObservedObject var s: Studio
  let d: Doc
  @State private var fine = false
  @State private var chooseCover = false
  @State private var still = 0.0
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 9) {
        Button(s.beginning != nil && !s.hasPendingEnd ? "F   改开头" : "F   标开头") {
          s.point(s.now, asEnd: false)
        }.buttonStyle(Pill(primary: s.beginning == nil || s.hasPendingEnd))
        Button(s.hasPendingEnd ? "J   改结尾" : "J   标结尾") { s.point(s.now, asEnd: true) }.buttonStyle(
          Pill(primary: s.beginning != nil && !s.hasPendingEnd))
        Button(s.beginning == nil ? "标记这里" : "完成片段") { s.point(s.now) }.buttonStyle(.plain)
          .foregroundStyle(faint).help("在两个位置各点一次，自动按时间排序")
        if let a = s.beginning {
          Text(stamp(a, true)).monospacedDigit().foregroundStyle(mint)
          Spacer()
          Button("取消  Esc") { s.resetDraft() }.buttonStyle(.plain)
          Button(s.hasPendingEnd ? "从片头开始" : "一直到片尾") { s.finish(s.hasPendingEnd ? 0 : d.duration) }
            .buttonStyle(Pill())
        } else {
          Spacer()
          if let c = s.cut {
            Button("选封面") {
              still = s.now
              s.stop()
              s.hover = nil
              chooseCover = true
            }.help("挑选片头画面，或按 C 直接用当前画面").sheet(isPresented: $chooseCover) {
              CoverOptions(s: s, doc: d, clip: c, current: still)
            }
            Button(s.looping && s.playing ? "停止试看" : "试看这段") {
              if s.looping && s.playing { s.stop() } else { s.preview() }
            }
            Button("看结尾") { s.preview(true) }.help("从片段结束前 10 秒开始试看")
            Menu {
              Button("恢复自动封面") { s.setCover(nil) }
              Button("找相似开头") { s.learn() }
              Divider()
              Button(s.mark == nil ? "标记跳过的开头" : "跳过到当前位置") { s.skip() }
              if s.mark != nil { Button("取消跳过标记") { s.mark = nil } }
              ForEach(c.omit.indices, id: \.self) { i in
                Button("恢复 " + stamp(c.omit[i].a) + " – " + stamp(c.omit[i].b)) {
                  s.change { $0.omit.remove(at: i) }
                }
              }
              Divider()
              Button("删除片段", role: .destructive) { s.dropCut() }
            } label: {
              Image(systemName: "ellipsis.circle")
            }.menuStyle(.borderlessButton).fixedSize().help("更多操作")
          } else {
            Button("保留整段") {
              s.begin(0)
              s.finish(d.duration)
            }
          }
        }
      }.buttonStyle(Pill())
      if let c = s.cut {
        HStack {
          Button {
            s.rename(c.id)
          } label: {
            Label(c.name, systemImage: "pencil").lineLimit(1)
          }.help("回车重命名")
          Text("·  " + stamp(c.duration, true)).foregroundStyle(faint).monospacedDigit()
          Spacer()
          Button("重设开头") { s.edge(true, s.now) }
          Button("重设结尾") { s.edge(false, s.now) }
          Button("微调") { fine = true }.foregroundStyle(mint).popover(isPresented: $fine) {
            HStack {
              TimeBox(label: "开头", t: c.a, start: true, s: s, id: c.id)
              TimeBox(label: "结尾", t: c.b, start: false, s: s, id: c.id)
            }.frame(width: 580).padding().preferredColorScheme(.dark)
          }
        }.buttonStyle(.plain).font(.callout)
      } else {
        Text(s.markHint).foregroundStyle(faint).font(.callout)
      }
    }.frame(minHeight: 66)
  }
}

extension Studio {
  func installKeys() {
    guard keyMonitor == nil else { return }
    keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
      guard let s = self, let win = NSApp.keyWindow, win === NSApp.mainWindow,
        win.attachedSheet == nil,
        win.firstResponder as? NSTextView == nil, NSApp.modalWindow == nil,
        !s.busy, s.renameID == nil, s.problem.isEmpty, let d = s.source
      else { return e }
      let flags = e.modifierFlags.intersection([.command, .control, .option, .shift])
      let k = e.keyCode
      if flags == .command {
        if k == 6 {
          if !e.isARepeat { s.undo() }
          return nil
        }
        return e
      }
      guard flags.isEmpty || (flags == .shift && (k == 123 || k == 124)) else { return e }
      if e.isARepeat && ![123, 124, 125, 126].contains(k) { return nil }
      switch k {
      case 49, 40: s.playPause()
      case 3: s.point(s.now, asEnd: false)
      case 38: s.point(s.now, asEnd: true)
      case 8: if s.cut != nil { s.setCover(s.now) }
      case 36, 76: if let c = s.cut { s.rename(c.id) }
      case 53:
        if s.mark != nil {
          s.mark = nil
        } else if s.beginning != nil {
          s.resetDraft()
        } else {
          return e
        }
      case 51, 117: if s.beginning != nil { s.resetDraft() } else { s.dropCut() }
      case 123, 124: s.move((k == 123 ? -1.0 : 1.0) * (flags.contains(.shift) ? 5 : 1 / d.fps))
      case 125, 126:
        if s.beginning != nil {
          s.status = s.markHint
          return nil
        }
        if !d.cuts.isEmpty {
          s.select(s.di, min(d.cuts.count - 1, max(0, s.ci + (k == 125 ? 1 : -1))))
        }
      default: return e
      }
      return nil
    }
  }
  func removeKeys() {
    if let keyMonitor {
      NSEvent.removeMonitor(keyMonitor)
      self.keyMonitor = nil
    }
  }
}

struct VersionsView: View {
  @ObservedObject var s: Studio
  let doc: Doc
  @Environment(\.dismiss) var dismiss
  @State private var records = [URL]()
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("历史版本").font(.title2.bold())
      Text(doc.url.lastPathComponent).lineLimit(1).foregroundStyle(faint)
      if records.isEmpty {
        Text("还没有旧版本。下次修改片段后，之前的记录会出现在这里。").padding(.vertical, 24)
      } else {
        ScrollView {
          VStack(spacing: 12) {
            ForEach(records, id: \.self) { file in
              let date = Date(
                timeIntervalSince1970: (Double(file.lastPathComponent.prefix(16)) ?? 0) / 1_000_000)
              let list = (try? Data(contentsOf: file)).flatMap {
                try? JSONDecoder().decode([Cut].self, from: $0)
              }
              HStack {
                VStack(alignment: .leading, spacing: 3) {
                  Text(date.formatted(date: .abbreviated, time: .standard)).monospacedDigit()
                  if let list {
                    Text(
                      "\(list.count) 段 · 已勾选 \(list.filter{$0.enabled}.count) 段　"
                        + list.prefix(3).map { $0.name }.joined(separator: " / ")
                    ).font(.caption).foregroundStyle(faint).lineLimit(1)
                  }
                }
                Spacer()
                Button("恢复") {
                  s.restore(file)
                  dismiss()
                }.disabled(list == nil)
              }.padding(10).background(panel, in: RoundedRectangle(cornerRadius: 9))
            }
          }
        }.frame(maxHeight: 370)
      }
      HStack {
        Text("最多保留 20 个旧版本，恢复后可按 ⌘Z 撤销。").foregroundStyle(faint)
        Spacer()
        Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
      }
    }.padding(24).frame(width: 540).onAppear { records = s.versions(doc) }.preferredColorScheme(
      .dark)
  }
}
struct CoverOptions: View {
  @ObservedObject var s: Studio
  let doc: Doc
  let clip: Cut
  let current: Double
  @Environment(\.dismiss) var dismiss
  @State private var pictures = [Int: NSImage]()
  @State private var loaded = false
  @State private var worker = Job()
  var times: [Double] {
    let length = max(0, clip.b - clip.a - 1 / doc.fps)
    return [
      current, clip.a, clip.a + min(1.5, length * 0.2), clip.a + min(3.5, length * 0.45),
      clip.a + min(6, length * 0.7), clip.a + min(9, length),
    ]
  }
  func load() {
    let job = worker
    let points = times
    let d = doc
    DispatchQueue.global(qos: .userInitiated).async {
      for (index, t) in points.enumerated() {
        if job.stopped { return }
        if let data = try? job.jpeg(d, t, width: 512) {
          DispatchQueue.main.async { if !job.stopped { pictures[index] = NSImage(data: data) } }
        }
      }
      DispatchQueue.main.async { loaded = true }
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("选一张封面").font(.title2.bold())
      Text("点击画面即可换封面，片段起止时间和名称保持不变。").foregroundStyle(faint)
      LazyVGrid(columns: Array(repeating: GridItem(.fixed(220)), count: 3), spacing: 14) {
        ForEach(0..<6, id: \.self) { i in
          Button {
            if s.cut?.id == clip.id { s.setCover(times[i]) }
            dismiss()
          } label: {
            VStack(spacing: 5) {
              ZStack {
                Color.black
                if let image = pictures[i] {
                  Image(nsImage: image).resizable().scaledToFit()
                } else if loaded {
                  Text("未能读取").foregroundStyle(faint)
                } else {
                  ProgressView().controlSize(.small)
                }
              }.frame(width: 218, height: 123).clipShape(RoundedRectangle(cornerRadius: 7))
              Text((i == 0 ? "当前画面  " : "") + stamp(times[i], true)).monospacedDigit().font(
                .caption)
            }
          }.buttonStyle(.plain).disabled(pictures[i] == nil)
        }
      }
      HStack {
        Button("恢复自动封面") {
          if s.cut?.id == clip.id { s.setCover(nil) }
          dismiss()
        }
        Spacer()
        Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
      }
    }.padding(22).frame(width: 730).preferredColorScheme(.dark).onAppear { load() }.onDisappear {
      worker.stop()
    }
  }
}

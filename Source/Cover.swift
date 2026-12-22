import AVFoundation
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
  // Retry low-confidence, widely spaced block lettering on the flattened slate.
  // Keep the credits separate. Require agreement across stroke widths and spacing.
  func retryHeading() -> String? {
    guard let data = image.dataProvider?.data else { return nil }
    let raw = Array(data as Data)
    let w = image.width
    guard w == 1200, raw.count >= 184*w else { return nil }
    var votes = [String: Int]()
    for (radius, gap) in [(2,10),(3,30),(5,30),(6,48)] {
      var pixels = raw
      for y in 7..<184 {
        for x in 96..<1104 where raw[y*w+x] == 0 {
          outer: for dy in -radius...radius {
            for dx in -radius...radius where dx*dx + dy*dy <= radius*radius {
              if raw[(y+dy)*w+x+dx] > 0 {
                pixels[y*w+x] = 255
                break outer
              }
            }
          }
        }
      }
      var runs = [ClosedRange<Int>]()
      for x in 100..<1100 where (0..<184).contains(where: {pixels[$0*w+x] == 0}) {
        if let last = runs.last, x-last.upperBound <= 9 {
          runs[runs.count-1] = last.lowerBound...x
        } else { runs.append(x...x) }
      }
      guard (2...10).contains(runs.count) else { continue }
      let width = max(900,80 + runs.reduce(0){ $0 + $1.count + gap })
      var dst = [UInt8](repeating:255,count:width*230)
      var col = 40
      for run in runs {
        for x in run {
          for y in 0..<184 { dst[(y+20)*width+col] = pixels[y*w+x] }
          col += 1
        }
        col += gap
      }
      guard let provider = CGDataProvider(data:Data(dst) as CFData),
        let img = CGImage(width:width,height:230,bitsPerComponent:8,bitsPerPixel:8,
          bytesPerRow:width,space:CGColorSpaceCreateDeviceGray(),bitmapInfo:[],
          provider:provider,decode:nil,shouldInterpolate:false,intent:.defaultIntent)
      else { continue }
      let r = VNRecognizeTextRequest()
      r.recognitionLanguages = ["zh-Hans"]
      r.usesLanguageCorrection = false
      r.recognitionLevel = .accurate
      try? VNImageRequestHandler(cgImage:img).perform([r])
      let parts = (r.results ?? []).sorted { $0.boundingBox.midX < $1.boundingBox.midX }
      let text = parts.compactMap { $0.topCandidates(1).first?.string }.joined()
        .replacingOccurrences(of:" ",with:"")
      guard text.count == runs.count, text.rangeOfCharacter(from:.letters) != nil else { continue }
      votes[text,default:0] += 1
      if votes[text] == 3 { return text }
    }
    return nil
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
    if !Self.hasTools {
      let generator = AVAssetImageGenerator(asset: AVURLAsset(url: doc.playback))
      generator.appliesPreferredTrackTransform = true
      generator.requestedTimeToleranceBefore = .zero
      generator.requestedTimeToleranceAfter = CMTime(seconds: 1 / doc.fps, preferredTimescale: 90000)
      if width > 0 { generator.maximumSize = CGSize(width: CGFloat(width), height: CGFloat(width)) }
      let cg = try generator.copyCGImage(at: CMTime(seconds: pos, preferredTimescale: 90000), actualTime: nil)
      guard let jpeg = NSBitmapImageRep(cgImage: cg).representation(using: .jpeg, properties: [:])
      else { throw Issue("未能提取封面，请重新选择画面。") }
      return jpeg
    }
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
  // Left-aligned credit cards put the performer above one or two large lines.
  private func creditCard(_ observations:[VNRecognizedTextObservation]) -> (String,String?)? {
    let rows = observations.compactMap { o -> (CGRect,String,Float)? in
      guard let t=o.topCandidates(1).first else { return nil }
      return (o.boundingBox,t.string,t.confidence)
    }
    let titles=rows.filter {
      $0.0.midX < 0.44 && (0.30...0.59).contains($0.0.midY)
        && (0.095...0.22).contains($0.0.height) && $0.1.count <= 42
    }.sorted{$0.0.midY > $1.0.midY}
    guard let top=titles.first, titles.count <= 3, titles.contains(where:{$0.2 >= 0.5}),
      let singer=rows.first(where:{ $0.0.midX < 0.36 && (0.055...0.094).contains($0.0.height)
        && $0.0.midY > top.0.midY+0.08 && $0.0.midY < 0.76 }),
      rows.contains(where:{$0.0.midY < 0.32 && $0.0.height < 0.055 &&
        $0.1.range(of:"原唱|作曲|作词|编曲|演唱|编舞|混音|制作人",options:.regularExpression) != nil})
    else {return nil}
    let name=titles.map{$0.1}.joined()
    guard name.count >= 2, name.rangeOfCharacter(from:.letters) != nil else {return nil}
    return (name,singer.1)
  }
  // For a large, stylized central headline, re-read the lettering separately
  // from the small credit below. Never relax confidence for ordinary subtitles.
  // Long calligraphic lines can have a slanted baseline. Prefer the corrected
  // reading only when it agrees across scales and matches a printed romanization.
  private func checkRomanization(_ im:CGImage,_ text:String) -> String {
    guard text.count>=5,text.allSatisfy({!$0.isASCII}) else {return text}
    var alternatives=[String]()
    for scale in [1.0,0.70] {
      guard let ctx=CGContext(data:nil,width:1600,height:900,bitsPerComponent:8,bytesPerRow:1600,
        space:CGColorSpaceCreateDeviceGray(),bitmapInfo:0) else {return text}
      ctx.translateBy(x:800,y:450)
      ctx.rotate(by:7*CGFloat.pi/180)
      ctx.draw(im,in:CGRect(x:-800,y:-450*scale,width:1600,height:900*scale))
      guard let rotated=ctx.makeImage() else {return text}
      let r=VNRecognizeTextRequest()
      r.recognitionLanguages=["zh-Hans","en-US"]
      r.usesLanguageCorrection=true
      guard (try? VNImageRequestHandler(cgImage:rotated).perform([r])) != nil,
        let alt=r.results?.first?.topCandidates(1).first?.string,alt.count==text.count,alt != text
      else {return text}
      alternatives.append(alt)
    }
    guard let alt=alternatives.first, alternatives.last==alt,
      let crop=im.cropping(to:CGRect(x:im.width/20,y:im.height/45,width:im.width*9/10,height:im.height*43/45)) else {return text}
    let r=VNRecognizeTextRequest()
    r.recognitionLanguages=["zh-Hans","en-US"]
    r.usesLanguageCorrection=true
    guard (try? VNImageRequestHandler(cgImage:crop).perform([r])) != nil else {return text}
    func spell(_ s:String)->String {
      (s.applyingTransform(.mandarinToLatin,reverse:false) ?? s)
        .folding(options:.diacriticInsensitive,locale:Locale(identifier:"en_US"))
        .uppercased().filter{$0.isASCII && $0.isLetter}
    }
    let first=spell(text),second=spell(alt)
    for row in r.results ?? [] {
      let part=(row.topCandidates(1).first?.string ?? "").uppercased().filter{$0.isASCII && $0.isLetter}
      if part.count >= 5 && second.contains(part) && !first.contains(part) {return alt}
    }
    return text
  }
  private func poster(_ jpg:Data,_ observations:[VNRecognizedTextObservation]) -> (String,String?)? {
    let rows=observations.compactMap { o -> (CGRect,String,Float)? in
      guard let t=o.topCandidates(1).first else {return nil}
      return (o.boundingBox,t.string,t.confidence)
    }
    guard let head=rows.first(where:{ abs($0.0.midX-0.5)<0.17 && (0.43...0.64).contains($0.0.midY)
      && (0.20...0.5).contains($0.0.height) }),
      let artist=rows.filter({ abs($0.0.midX-0.5)<0.30 && (0.30...0.43).contains($0.0.midY)
        && (0.032...0.085).contains($0.0.height) && $0.2>=0.3 }).max(by:{$0.0.height<$1.0.height}),
      let source=CGImageSourceCreateWithData(jpg as CFData,nil),
      let im=CGImageSourceCreateImageAtIndex(source,0,nil) else {return nil}
    let latin=head.1.filter{$0.isASCII && $0.isLetter}.count >= 3
    let areas:[CGRect] = latin
      ? [CGRect(x:0,y:190,width:1600,height:520),CGRect(x:160,y:190,width:1280,height:520),CGRect(x:160,y:160,width:1280,height:550)]
      : [CGRect(x:160,y:160,width:1280,height:550),CGRect(x:80,y:140,width:1440,height:620)]
    var votes=[String:Int]()
    var team=artist.1
    for area in areas {
      guard let crop=im.cropping(to:area.applying(CGAffineTransform(scaleX:CGFloat(im.width)/1600,y:CGFloat(im.height)/900))) else {continue}
      let r=VNRecognizeTextRequest()
      r.recognitionLanguages=latin ? ["en-US"]:["zh-Hans","en-US"]
      r.usesLanguageCorrection = !latin
      r.recognitionLevel = .accurate
      guard (try? VNImageRequestHandler(cgImage:crop).perform([r])) != nil else {continue}
      let lines=r.results ?? []
      if !latin,artist.2 < 0.5,let better=lines.first(where:{(0.046...0.11).contains($0.boundingBox.height)})?.topCandidates(1).first,better.confidence>=0.5 {team=better.string}
      guard let t=lines.filter({$0.boundingBox.height>0.2}).max(by:{$0.boundingBox.height<$1.boundingBox.height})?.topCandidates(1).first,
        (2...46).contains(t.string.count),t.string.rangeOfCharacter(from:.letters) != nil else {continue}
      votes[t.string,default:0]+=1
      if votes[t.string] == 2 || (!latin && (t.confidence>=0.9 || t.string == head.1)) {
        return (latin ? t.string : checkRomanization(im,t.string),team)
      }
    }
    return nil
  }
  func titleOnly(_ doc:Doc,_ clip:Cut,frame:Double?,progress:(String)->Void)throws -> (String,String?)? {
    guard !stopped,try fingerprint(doc.url)==doc.fingerprint else {return nil}
    if let frame {
      progress("正在识别当前画面…")
      let b=try jpeg(doc,frame,width:1600)
      let t=readTitle(b,dark:false,slate:false)
      if let name=t.0 {return (name,t.1)}
      let isolated=SlateLines(b)?.recognize()
      if let name=isolated?.0,let team=isolated?.1 {return (name,team)}
      return nil
    }
    let windows=[(clip.a,min(clip.b,clip.a+9)),(max(0,clip.a-6),clip.a),(clip.a+9,min(clip.b,clip.a+18))]
    for (i,pair) in windows.enumerated() where pair.1-pair.0>0.15 {
      if stopped {return nil}
      progress(["正在识别片头…","正在检查开头前 6 秒…","正在检查后续标题卡…"][i])
      var local=clip
      local.a=pair.0
      local.b=pair.1
      let p=try pickCover(doc,local)
      if let title=p.name {return (title,p.artist)}
    }
    return nil
  }
  private func readTitle(_ jpg: Data, dark: Bool, slate: Bool) -> (String?, String?) {
    let flattened = slate ? SlateLines(jpg) : nil
    let isolated = flattened?.recognize()
    if let isolated, isolated.0 != nil && isolated.1 != nil { return isolated }
    let r = VNRecognizeTextRequest()
    r.recognitionLanguages = ["zh-Hans", "en-US"]
    r.usesLanguageCorrection = false
    r.recognitionLevel = .accurate
    r.minimumTextHeight = 0.012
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
      return (isolated?.0 ?? (name.isEmpty ? flattened?.retryHeading() : name), isolated?.1 ?? team?.1)
    }
    if let credit=creditCard(r.results ?? []) {return credit}
    let titles = lines.filter { $0.0.height > 0.065 && $0.0.midY > 0.4 && $0.0.midY < 0.81 }
    guard let title = titles.max(by: { $0.0.height < $1.0.height }) else { return poster(jpg,r.results ?? []) ?? (nil,nil) }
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
    if !Self.hasTools {
      return CoverPick(time: c.a, name: nil, artist: nil, source: nil, jpeg: try jpeg(d, c.a, width: 1280))
    }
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

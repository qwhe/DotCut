import Foundation

@main struct Smoke {
  static func main() throws {
    let directory = URL(fileURLWithPath: CommandLine.arguments[1])
    let job = Job()
    let doc = try job.probe(directory.appendingPathComponent("fixture.mp4"))
    precondition(doc.audio && abs(doc.duration - 8) < 0.1)
    var cut = Cut(name: "Demo", a: 1.12, b: 6.12, note: "test", enabled: true)
    let fast = try job.export(doc, cut, directory, precise: false, verify: true, jpg: true) {
      print($0)
    }
    let first = try job.probe(fast)
    precondition(abs(first.duration - 5) < 0.1 && first.audio)
    let jpg = try Data(contentsOf: fast.deletingPathExtension().appendingPathExtension("jpg"))
    precondition(jpg.starts(with: [0xff, 0xd8]))
    cut.omit = [Span(a: 2, b: 3)]
    let trimmed = try job.export(doc, cut, directory, precise: false, verify: true) { print($0) }
    let second = try job.probe(trimmed)
    precondition(trimmed != fast && abs(second.duration - 4) < 0.1 && second.audio)
    cut.omit = [Span(a: 2, b: 4), Span(a: 3, b: 5)]
    precondition(!cut.valid)
    cut.a = cut.b
    precondition(!cut.valid)
    print("PASS • range validation, export, cover, skipped section and duplicate filename")
  }
}

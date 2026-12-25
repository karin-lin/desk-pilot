// swiftc -swift-version 5 -D WATCH_TEST src/Stream.swift src/Live.swift offline/WatchTests.swift -o build/watch-check
// build/watch-check
#if WATCH_TEST
import ScreenCaptureKit
import CoreVideo

// 仅用于链接 Stream.swift 的其余类型，测试不触发。
protocol Thinker { func ask(_ text: String, image: Data?, _ piece: @escaping (String?) -> Void) async throws -> String }
enum Agent { static func parse(_ raw: String) -> [String: Any]? { fatalError() } }
struct Fail: Error { init(_ text: String, _ code: String = "") {} }
func mono() -> Double { ProcessInfo.processInfo.systemUptime * 1000 }
struct Err: Error { init(_ code: String, _ message: String) {} }
private final class TestFeed: Feed {
  func startCapture() async throws {}
  func stopCapture() async throws {}
}

@main enum WatchTests {
  // 内存内两张 BGRA 假图，全黑背景和一个位置已知的白块。没有 SCStream 实例。
  static func pixels(_ w: Int, _ h: Int, _ box: CGRect) -> CVPixelBuffer {
    var dst: CVPixelBuffer?
    precondition(CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, nil, &dst) == kCVReturnSuccess)
    let px = dst!
    CVPixelBufferLockBaseAddress(px, [])
    defer { CVPixelBufferUnlockBaseAddress(px, []) }
    let base = CVPixelBufferGetBaseAddress(px)!, stride = CVPixelBufferGetBytesPerRow(px)
    for y in 0..<h {
      let row = (base + y * stride).assumingMemoryBound(to: UInt32.self)
      for x in 0..<w { row[x] = box.contains(CGPoint(x: x, y: y)) ? 0xffffffff : 0xff000000 }
    }
    return px
  }

  static func main() async throws {
    let z = CGSize(width: 400, height: 300)
    let legacy = SCStreamConfiguration()
    legacy.width = 800; legacy.height = 600
    print("Legacy 1x case: 400x300 -> 800x600, scalesToFit=\(legacy.scalesToFit), preservesAspectRatio=\(legacy.preservesAspectRatio)")
    for k: CGFloat in [1, 2] {
      let config = Live.plan(z, scale: k)
      precondition(config.scalesToFit && !config.preservesAspectRatio && !config.showsCursor)
      precondition(config.width == Int(z.width * k) && config.height == Int(z.height * k))
      let live = Live(), feed = TestFeed()
      try await live.run(feed, win: 7, size: z, pid: 23)
      let box = CGRect(origin: CGPoint(x: -120, y: 30), size: z)
      let shifted = box.offsetBy(dx: 1, dy: -1)
      let options: [Live.Candidate] = [(23, 7, box, "one"), (31, 8, box, "one")]
      precondition(Live.target(options, pid: 23, box: shifted, title: "one") == 7)
      precondition(Live.target(options, pid: 31, box: box, title: "one") == 8)
      precondition(Live.target(options, pid: 55, box: box, title: "one") == nil)
      precondition(Live.target(options + [(23, 9, box, "one")], pid: 23, box: box, title: "one") == nil)
      precondition(Live.target(options + [(23, 9, box, "two")], pid: 23, box: box, title: "two") == 9)
      precondition(Live.target(options + [(23, 9, box, "two")], pid: 23, box: box, title: "") == nil)
      precondition(!live.touch(pid: 31, window: 7, size: z))
      precondition(!live.touch(pid: 23, window: 8, size: z))
      precondition(live.touch(pid: 23, window: 7, size: z))
      precondition(!live.matches(pid: 31, windows: [7], box: box, area: box))
      precondition(live.matches(pid: 23, windows: [7], box: shifted, area: box))
      precondition(!live.matches(pid: 23, windows: [7], box: shifted.offsetBy(dx: 1, dy: 0), area: box))
      let other = box.insetBy(dx: -10, dy: -10)
      precondition(live.matches(pid: 23, windows: [7], box: box, area: box))
      precondition(!live.matches(pid: 23, windows: [8], box: box, area: box))
      precondition(!live.matches(pid: 23, windows: [7, 8], box: box, area: box))
      precondition(!live.matches(pid: 23, windows: [7], box: other, area: other))
      precondition(!live.matches(pid: 23, windows: [7], box: box, area: other))
      let target = CGRect(x: 300 * k, y: 220 * k, width: 40 * k, height: 30 * k)
      let empty = pixels(config.width, config.height, .zero), changed = pixels(config.width, config.height, target)
      let opening = live.events.revision
      precondition(live.quietSince == nil)
      live.take(empty, from: feed)
      let baseline = live.events.revision
      precondition(baseline != opening && live.quietSince != nil && live.lastChange == 0)
      live.take(empty, from: feed)
      live.take(changed, from: TestFeed())
      precondition(live.events.revision == baseline)
      let waiter = Task { try await live.events.waitForChange(since: baseline, timeoutMS: 1000) }
      try await Task.sleep(nanoseconds: 5_000_000)
      let start = mono()
      live.take(changed, from: feed)
      try await waiter.value
      try await live.events.waitForChange(since: baseline, timeoutMS: 1000)
      precondition(live.events.revision != baseline && live.quietSince == live.lastChange && mono() - start < 900)
      let lines = live.timeline(since: 0, scaleTo: z)
      let boxes = lines.first?["areas"] as? [[Int]]
      print("Watch \(Int(k))x timeline in 400x300: \(boxes ?? [])")
      precondition(boxes == [[300,220,40,30]])
      live.take(empty, from: feed)
      let quiet = live.quietSince, oldRevision = live.events.revision
      let caret = CGRect(x: 100*k, y: 70*k, width: k, height: 18*k)
      live.take(pixels(config.width, config.height, caret), from: feed)
      precondition(live.quietSince == quiet && live.events.revision == oldRevision)
      let dot = CGRect(x: 100*k, y: 70*k, width: 4*k, height: 4*k)
      live.take(pixels(config.width, config.height, dot), from: feed)
      precondition(live.quietSince != quiet && live.events.revision != oldRevision)
      let now = mono()
      precondition(!live.confirmQuestion(window:8,now:now))
      precondition(live.confirmQuestion(window:7,now:now))
      precondition(!live.confirmQuestion(window:7,now:now+20_000))
      let closing = live.events.revision
      if k == 1 { live.stop() } else { live.over(feed) }
      precondition(!live.confirmQuestion(window:7))
      precondition(live.events.revision != closing && live.quietSince == nil)
      precondition(!live.matches(pid: 23, windows: [7], box: box, area: box))
    }
    let large = Live.plan(CGSize(width: 1250, height: 800), scale: 2)
    precondition(large.width == 1000 && large.height == 640 && large.scalesToFit && !large.preservesAspectRatio)
    let fallback = Live.plan(z, scale: 0)
    precondition(fallback.width == 400 && fallback.height == 300)
    print("Watch PASS (native 1x/2x, bounded large output, missing display scale, window identity, 1pt offset, caret ignored, 4pt dot detected)")
  }
}
#endif

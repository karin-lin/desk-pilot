// swiftc -swift-version 5 -D PERCEPTION_TEST src/Perception.swift offline/PerceptionTests.swift -o build/perception-check
// build/perception-check
#if PERCEPTION_TEST
import Foundation

// 刻意不链接真实 Hand、系统输入、捕获或模型。用脚本控制两次读取之间和扫描中的变化。
func mono() -> Double { fatalError("expected injected clock") }
struct Fail: Error {
  let code: String
  init(_ message: String, _ code: String) { self.code = code }
}
final class Hand {
  struct Panes: Equatable { var focus = 1 }
  struct Reins { var human = 0 }
  struct Did { var acted: Double? }
  var shown = Panes(), panes = Panes(), reins = Reins(), did = Did()
  var placed = "page", signature = 1, interactive = 5, cut = false
  var t = 0.0, reads = 0, pauses = false, cancelled = false
  var duringRead: (Hand) throws -> Void = { _ in }
  var onWait: (Hand) -> Void = { _ in }
  func stopped() -> Bool { cancelled }
  func read() throws -> Perception.Readout {
    shown = panes
    reads += 1
    try duringRead(self)
    return ("fresh-\(reads)", interactive, cut)
  }
  func observe(_ verifying: Bool = false) async throws -> String? {
    try await Perception.settle(self, verifying: verifying, now: { self.t }, wait: { dt in
      precondition(dt > 0 && dt <= 10)
      self.t += dt
      self.onWait(self)
    }, blocked: { self.pauses })?.text
  }
}

@main enum PerceptionTests {
  static func main() async throws {
    func check(_ expected: Double, _ count: Int, verifying: Bool = false,
               _ arrange: (Hand) -> Void = { _ in }) async throws {
      let h = Hand()
      arrange(h)
      let result = try await h.observe(verifying)
      precondition(h.t == expected && h.reads == count && result == "fresh-\(count)")
    }
    try await check(24, 2)
    try await check(70, 2, verifying: true)
    try await check(70, 2) { $0.did.acted = 1 }
    try await check(70, 2) { $0.cut = true }
    try await check(70, 2) { $0.interactive = 3 }
    try await check(94, 3) { $0.duringRead = { if $0.reads == 2 { $0.signature += 1 } } }
    try await check(94, 3) { $0.duringRead = { if $0.reads == 2 { $0.placed = "new-page" } } }
    try await check(94, 3) { $0.onWait = { if $0.t == 10 { $0.reins.human += 1 } } }
    try await check(164, 4) { $0.duringRead = { if $0.reads == 2 { $0.panes.focus += 1 } } }
    try await check(164, 4) { $0.duringRead = { if $0.reads == 2 { $0.reins.human += 1 } } }

    let pause = Hand()
    pause.onWait = { $0.pauses = true }
    let paused = try await pause.observe(true)
    precondition(paused == nil && pause.reads == 1 && pause.t == 10)
    let lock = Hand()
    lock.duringRead = { if $0.reads == 2 { $0.pauses = true } }
    let locked = try await lock.observe()
    precondition(locked == nil && lock.reads == 2)
    let stop = Hand()
    stop.onWait = { $0.cancelled = true }
    do { _ = try await stop.observe(true); fatalError("missed stop") }
    catch is CancellationError { precondition(stop.reads == 1 && stop.t == 10) }
    let continuous = Hand()
    continuous.duringRead = { $0.signature += 1 }
    do { _ = try await continuous.observe(); fatalError("accepted moving target") }
    catch let e as Fail { precondition(e.code == "stale_frame" && continuous.t <= 1500 && continuous.t > 1400) }
    let denied = Hand()
    denied.duringRead = { _ in throw Fail("denied", "denied_page") }
    do { _ = try await denied.observe(); fatalError("ignored failure") }
    catch let e as Fail { precondition(e.code == "denied_page" && denied.reads == 1) }
    print("Perception PASS (15 scripted scenarios, virtual ms): stable=24, verification=70, change=94, pause/stop=10, moving rejected at \(continuous.t)")
  }
}
#endif

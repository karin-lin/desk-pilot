import Foundation
import CoreGraphics
// 替身：只有名字和计数，没有任何真的界面、鼠标、键盘
struct Fail: Error { let msg: String, code: String; init(_ m: String, _ c: String = "failed") { msg = m; code = c } }
struct Err: Error { let code: String, msg: String; init(_ c: String, _ m: String) { code = c; msg = m } }
func mono() -> Double { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e6 }
protocol Thinker: AnyObject {
  func ask(_ text: String, image: Data?, piece: @escaping (String?) -> Void) async throws -> String
  func abandon(); func close()
}
enum Latch { static var on = false }
enum Scope: String { case pointer, keyboard, all; var said: String { "你动了" } }
final class SceneFeed { struct Kept {} }
final class Sight { var stops = 0; func stop() { stops += 1 }; func keep(_ t: Double) -> SceneFeed.Kept? { nil } }
final class Grants { func clear() {} }
final class Front { static let shared = Front(); func wanted() {} }
final class Reins {
  struct Cut { var why = "cancelled", scope: Scope? }
  static var mine: () -> Bool? = { false }
  var halted = false, cut = Cut()
  func begin(_ x: Any?, anew: Bool) throws {}
  struct Mark { var keys = 0 }; var keys = 0, no = false, watched = 0; func mark(queued: Bool) -> Mark { Mark(keys: keys) }
  func spurned() throws { if no { throw CancellationError() } }; func watch() { watched += 1 }
  func halt(_ why: String, stop: Bool = false) {}
  func murky() {}
  func slips() -> (maybe: [String], released: [String]) { ([], []) }
  func taps(since: Double) -> Int { 0 }
  func forgive(since: Double) {}
  func touched(_ p: pid_t, since: Double, owner: (CGPoint) -> pid_t?) -> Bool { false }
}
final class Hand {
  struct Panes { var n = 1; func same(_ o: Panes) -> Bool { n == o.n } }
  static let mute = "mute"
  let pid: pid_t = 1, name = "假窗口"
  var did = Did(), panes = Panes(), shown = Panes(), handled: [Int] = []
  var backs = 0, meets = 0, parts = 0, floor: Floor?, asked = false, words = 0
  struct Look { let panes: Panes, words: Int; func same(_ o: Look) -> Bool { panes.same(o.panes) && words == o.words } }; func look() -> Look { Look(panes: panes, words: words) }
  var stopped: () -> Bool = { false }, beforeInput: () throws -> Void = {}
  var ask: (String, [String], CGImage?) async throws -> Int = { _, _, _ in 0 }
  static func owners(_ p: pid_t) -> (CGPoint) -> pid_t? { { _ in nil } }
  func part() { parts += 1 }; func meet(_ p: Panes) { meets += 1 }; func handBack(_ t: Double = 0) { backs += 1 }
}
enum Controller { static func stirs(_ op: String, _ s: [String: Any]) -> Bool { false } }
final class Trace { func add(_ r: [String: Any]) {}; static func code(_ s: String) -> String { "failed" } }
// 第七层用到的名字；这一份不测它，默认关着
struct PastImage {}
protocol Sender: Thinker { func send(_ text: String, image: Data?, past: [PastImage], valid: @escaping () -> Bool, piece: @escaping (String?) -> Void) async throws -> String }
enum Eye { static func jpeg(_ i: CGImage, _ q: Double) -> Data { Data() } }
extension Thinker { func ask(_ t: String, image: Data?) async throws -> String { try await ask(t, image: image, piece: { _ in }) } }

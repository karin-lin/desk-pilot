// 只在 Agent 已经过闸的 looking 内观察。每轮从零开始，不留截图、元素或跨轮缓存。
import Foundation

enum Perception {
  typealias Readout = (text: String, interactive: Int, cut: Bool)
  private struct Scene: Equatable {
    let signature: Int
    let page: String
    let panes: Hand.Panes
    let human: Int
    let interactive: Int
    let cut: Bool
  }

  // 两次新读一致才返回第二份。普通清单先隔 24ms 复读；真动过手、核对结果、
  // 元素太少、截断或观察中有变化时，都保留原来的 70ms。计时用单调时钟。
  static func settle(_ h: Hand, verifying: Bool, now: () -> Double = mono,
                     wait: (Double) async throws -> Void = { try await Task.sleep(nanoseconds: UInt64(ceil($0 * 1e6))) },
                     blocked: () throws -> Bool) async throws -> Readout? {
    func interrupted() throws -> Bool {
      try Task.checkCancellation()
      if try blocked() { return true }
      if h.stopped() { throw CancellationError() }
      return false
    }

    var previous: Scene?
    var deadline: Double?
    var cautious = verifying || h.did.acted != nil
    while true {
      if try interrupted() { return nil }
      let human = h.reins.human
      let reading = try h.read()
      if try interrupted() { return nil }
      let scene = Scene(signature: h.signature, page: h.placed, panes: h.shown,
                        human: human, interactive: reading.interactive, cut: reading.cut)
      // shown 是扫描前的窗口。最后一遍扫描中弹窗、换焦点或有用户输入，也要重读。
      if previous == scene, h.panes == scene.panes {
        if try interrupted() { return nil }
        if human == h.reins.human { return reading }
      }
      let t = now()
      let end = deadline ?? (t + 1500)
      deadline = end
      cautious = cautious || previous != nil || human != h.reins.human || reading.cut || reading.interactive < 4
      previous = scene
      let due = t + (cautious ? 70 : 24)
      guard due <= end else {
        throw Fail("窗口还在变化，暂时无法核对当前界面，等它稳定后再试", "stale_frame")
      }
      // 暂停、锁屏和让开无需等整个复读间隔。同步 AX 调用本身沿用 Hand 的中止检查。
      while true {
        let remaining = due - now()
        if remaining <= 0 { break }
        try await wait(min(10, remaining))
        if try interrupted() { return nil }
      }
    }
  }
}

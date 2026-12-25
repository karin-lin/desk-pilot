import Foundation

// 使用同一入口测上一包和当前版。仅调用内存中的模拟动作，计时包含解析和调度。
private final class SampleStream: Thinker {
  let delay: UInt64
  private let lock = NSLock()
  private var sent = 0.0
  var at: Double { lock.withLock { sent } }
  init(_ index: Int) { delay = UInt64(1 + index % 12) * 1_000_000 }
  func ask(_ text: String, image: Data?) async throws -> String { fatalError("stream expected") }
  func ask(_ text: String, image: Data?, piece: @escaping (String?) -> Void) async throws -> String {
    precondition(image == nil)
    let first = #"{"steps":[{"do":"wait","ms":0}"#
    let end = #",{"do":"menus"}],"done":false}"#
    try await Task.sleep(nanoseconds: delay)
    lock.withLock { sent = mono() }
    piece(first)
    try await Task.sleep(nanoseconds: 2_000_000)
    piece(end)
    return first + end
  }
  func close() {}
  func abandon() {}
}

func latencyBench() async throws {
  var first = [Double](), next = [Double]()
  for i in 0..<72 {
    let a = Agent(), b = SampleStream(i)
    var ops = [String]()
    let r = try await a.round(b, "x", nil) { step in
      let dt = mono() - b.at
      let op = step["do"] as! String
      if op == "wait" { first.append(dt); try await a.waitForStep(0) }
      else { next.append(dt) }
      ops.append(op)
      return (op, false)
    }
    precondition(!r.failed && ops == ["wait", "menus"] && r.json != nil)
  }
  for (label,values) in [("first",first), ("second",next)] {
    let s = values.sorted()
    precondition(s.count == 72 && s[0] >= 0 && Real.dropped == 0)
    print(label, "n", s.count, "p50", String(format:"%.3f",s[35]), "p95",String(format:"%.3f",s[68]), "max", String(format:"%.3f",s[71]),"ms")
  }
}

#if TESTING
import Foundation

// 故意不配合 Task.cancel()：用手动放行的假模型模拟任意迟到顺序。
@MainActor private final class DelayedNomination {
  private var waiting: CheckedContinuation<String, Never>?
  var ready: Bool { waiting != nil }
  private(set) var returned = false
  private(set) var sawCancellation = false
  func infer() async -> String {
    let result = await withCheckedContinuation { waiting = $0 }
    sawCancellation = Task.isCancelled
    returned = true
    return result
  }
  func release(_ result: String) {
    let next = waiting
    waiting = nil
    next?.resume(returning: result)
  }
}

private struct FlowCheckError: Error { let message: String }

@MainActor func trackFlowChecks() async throws {
  func check(_ condition: Bool, _ message: String) throws {
    guard condition else { throw FlowCheckError(message: message) }
  }
  func until(_ condition: () -> Bool) async throws {
    let end = ContinuousClock.now.advanced(by: .seconds(2))
    while !condition() {
      try check(ContinuousClock.now < end, "flow simulation stalled")
      try await Task.sleep(nanoseconds: 500_000)
    }
  }

  let flow = TrackFlow()
  var verified = 0, replaced = 0, interrupted = 0, expired = 0, invalidated = 0
  var mismatched = 0, failed = 0, completions = 0
  let count = 12 * 24
  for i in 0..<count {
    let mode = i % 12
    let worker = mode == 5 ? TrackFlow(testLifetime: .milliseconds(40)) : flow
    let initial = ["A-\(i)", "B-\(i)", "C-\(i)"]
    let target = initial[1], another = initial[2], new = "D-\(i)"
    let latest = (i / 12).isMultiple(of: 2) ? [target, new, another] : [new, another, target]
    let authorized: Set<String> = mode == 3 ? [target, another] : mode == 9 ? [target, new] : [target]
    let model = DelayedNomination()
    var statuses: [String] = [], applied: [String] = []
    worker.run(rows: initial, authorized: authorized, infer: { await model.infer() },
               apply: { id, row in
                 applied.append("\(id)@\(row)")
                 return mode != 10
               }, complete: { statuses.append($0) })
    try check(worker.active, "work not active on return")
    try await until { model.ready }
    worker.moved(latest)
    var nomination = target
    var expected: [String] = [], hits: [String] = []
    var shouldInterrupt = false
    switch mode {
    case 0, 11:
      if mode == 11 { worker.moved(Array(latest.reversed())) }
      let visible = mode == 11 ? Array(latest.reversed()) : latest
      expected = ["verified"]; hits = ["\(target)@\(visible.firstIndex(of: target)!)"]
      verified += 1
    case 1:
      let correction = DelayedNomination()
      worker.run(rows: latest, authorized: [another], infer: { await correction.infer() },
                 apply: { id, row in applied.append("\(id)@\(row)"); return true },
                 complete: { statuses.append("next-" + $0) })
      try check(statuses == ["cancelled"] && worker.active, "old request not closed synchronously")
      try await until { correction.ready }
      worker.moved([another, new, target])
      if (i / 12).isMultiple(of: 2) {
        model.release(target)
        try await until { model.returned }
        try check(worker.active && statuses == ["cancelled"] && applied.isEmpty, "late reply overwrote active correction")
      }
      correction.release(another)
      try await until { !worker.active }
      expected = ["cancelled", "next-verified"]; hits = ["\(another)@0"]
      shouldInterrupt = true; replaced += 1
    case 2, 3:
      worker.moved([new, another]); worker.moved(latest)
      expected = ["stale"]; shouldInterrupt = mode == 2; invalidated += 1
    case 4:
      worker.moved([target, another, target]); worker.moved(latest)
      expected = ["stale"]; shouldInterrupt = true; invalidated += 1
    case 5:
      try await until { !worker.active }
      expected = ["stale"]; shouldInterrupt = true; expired += 1
    case 6, 7:
      worker.cancel()
      if mode == 7 { worker.moved(initial) } // 用户接管后自己滚动
      worker.cancel()
      expected = ["cancelled"]; shouldInterrupt = true; interrupted += 1
    case 8, 9:
      nomination = mode == 8 ? another : new
      expected = ["mismatch"]; mismatched += 1
    default:
      expected = ["failed"]; hits = ["\(target)@\(latest.firstIndex(of: target)!)"]
      failed += 1
    }
    if shouldInterrupt { try check(!worker.active && statuses == expected, "termination waited for model") }
    model.release(nomination)
    try await until { model.returned && !worker.active }
    await Task.yield()
    worker.cancel()
    try check(statuses == expected && applied == hits, "wrong or duplicate delivery at \(i): \(statuses) \(applied)")
    try check(model.sawCancellation == shouldInterrupt, "unexpected cancellation state at \(i)")
    completions += statuses.count
  }

  var responses: [String] = []
  for rows in [[], ["A", "A"], ["A", ""], ["A", " B"], ["A", "B\n"]] as [[String]] {
    flow.run(rows: rows, authorized: ["A"], infer: { fatalError("invalid frame sent") },
             apply: { _,_ in fatalError("invalid frame used") }, complete: { responses.append($0) })
  }
  flow.run(rows: ["A"], authorized: [], infer: { fatalError("no authorization") },
           apply: { _,_ in false }, complete: { responses.append($0) })
  try check(responses == Array(repeating: "stale", count: 5) + ["mismatch"], "invalid initial evidence")
  responses = []
  for status in ["failed", "cancelled"] {
    flow.run(rows: ["A"], authorized: ["A"], infer: {
      if status == "cancelled" { throw CancellationError() }
      throw FlowCheckError(message: "mock provider rejected request")
    }, apply: { _,_ in fatalError("error cannot apply") }, complete: { responses.append($0) })
    try await until { !flow.active }
  }
  try check(responses == ["failed", "cancelled"], "error classification")

  // 替换 A 时它的回调又发起 C，B 尚未开始就必须失效，旧任务不能覆盖 C。
  responses = []
  flow.run(rows: ["A"], authorized: ["A"], infer: { fatalError("obsolete A") },
           apply: { _,_ in false }, complete: { result in
             responses.append("A-" + result)
             flow.run(rows: ["C"], authorized: ["C"], infer: { "C" },
                      apply: { $0 == "C" && $1 == 0 }, complete: { responses.append("C-" + $0) })
           })
  flow.run(rows: ["B"], authorized: ["B"], infer: { fatalError("obsolete B") },
           apply: { _,_ in false }, complete: { responses.append("B-" + $0) })
  try await until { !flow.active }
  try check(responses == ["A-cancelled", "B-cancelled", "C-verified"], "reentrant replacement")
  responses = []
  let lateStart = TrackFlow(testLifetime: .zero)
  lateStart.run(rows: ["A"], authorized: ["A"], infer: { fatalError("expired before model dispatch") },
                apply: { _,_ in fatalError("expired before dispatch") }, complete: { responses.append($0) })
  try await until { !lateStart.active }
  try check(responses == ["stale"], "expired queued step")
  try check(completions == count + replaced, "missing termination")
  print("SIMULATED TrackFlow \(count) runs, verified=\(verified), corrected=\(replaced), cancelled/owner=\(interrupted), expired=\(expired), lost/duplicate=\(invalidated), mismatch=\(mismatched), applyFailed=\(failed), completions=\(completions)/\(count + replaced), wrong or duplicate effects=0, no model or system input")
}
#endif

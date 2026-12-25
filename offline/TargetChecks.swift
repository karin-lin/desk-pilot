import Foundation

// 独立运行：swiftc -swift-version 5 -D TARGET_CHECK src/LiveTarget.swift offline/TargetChecks.swift -o build/target/check
private struct TargetFailure: Error { let reason: String }

func targetChecks() throws {
  typealias State = LiveTarget
  var checks = 0
  func check(_ ok: Bool, _ reason: String) throws {
    guard ok else { throw TargetFailure(reason: reason) }
    checks += 1
  }
  func need<T>(_ value: T?, _ reason: String) throws -> T {
    guard let value else { throw TargetFailure(reason: reason) }
    return value
  }
  let ids = ["A1", "B2", "C3", "D4"]
  let first = Array(ids.prefix(3))
  func state() -> State { State(knownIDs: Set(ids)) }
  func raw(_ id: String, _ verb: String = "select", _ target: String = "B2") -> [String: Any] {
    ["name": "propose_target", "id": id, "args": ["action": verb, "targetID": target]]
  }
  func call(_ id: String, _ verb: String = "select", _ target: String = "B2") -> State.Call {
    State.Call(["functionCalls": [raw(id, verb, target)]])!
  }
  var injected = raw("x"), extra = injected, wrong = injected
  injected["args"] = ["action": "select", "targetID": "B2", "row": "1"]
  extra["window"] = "other"; wrong["name"] = "click"
  for list in [[injected], [extra], [wrong], [raw("x", "click")], [raw("x","point","")],
               [raw("")], [raw("a\nb")], [raw("a"),raw("b")], []] {
    try check(State.Call(["functionCalls": list]) == nil, "unexpected model fields")
  }
  try check(State.Call(["functionCalls": [raw("a")], "script": "x"]) == nil, "extra envelope")
  let s = state()
  try check(s.began(50) == nil, "no frame evidence")
  try check(s.frame(first, at: 100), "first frame")
  try check(s.frame(["B2","C3","D4"], at: 140), "scroll before delayed onset callback")
  let voice = try need(s.began(120), "speech anchored to frame before onset")
  try check(voice.frameAt == 100 && voice.ids == first, "speech must not use a future frame")
  let p = try need(s.propose(call("a"), for: voice, now: 150), "first proposal")
  try check(s.stage(p, now: 155) == .waiting, "model alone is not authorization")
  s.final(120, "请选中第二项。")
  try check(s.stage(p, now: 160) == .show, "local transcript")
  s.frame(["C3","D4","B2"], at: 170)
  let hit = try need(s.claim(p, allow: true, now: 180), "claim after scrolling")
  try check(hit.action == .select && hit.id == "B2" && hit.row == 2 && hit.frameAt == 170, "re-find by ID")
  try check(s.claim(p, allow: true, now: 181) == nil, "duplicate approval")
  try check(s.valid(hit, now: 182) && s.consume(hit, now: 185), "one-shot handoff")
  try check(!s.consume(hit, now: 186) && s.began(190) == nil, "consumed frame")
  s.frame(first, at: 200)
  let next = try need(s.began(210), "next turn")
  try check(s.propose(call("a"), for: next, now: 215) == nil, "duplicate request ID")
  s.final(210, "改成指向B2")
  let point = try need(s.propose(call("b","point"), for: next, now: 220), "point call")
  let pointed = try need(s.claim(point, allow: true, now: 221), "point approval")
  try check(pointed.action == .point && pointed.row == 1, "point target")
  let corrected = try need(s.began(230), "correction")
  try check(!s.valid(pointed, now: 235), "old point invalid after correction")
  try check(s.propose(call("late"), for: next, now: 236) == nil, "late proposal from previous speech")
  s.final(210, "选中第一行")
  s.final(230, "选中第2行")
  let revised = try need(s.propose(call("c"), for: corrected, now: 240), "revised intent")
  try check(s.stage(revised, now: 242) == .show, "late transcript ignored")
  s.cancel()
  try check(s.claim(revised, allow: true, now: 245) == nil, "explicit cancel")
  try check(s.began(250) == nil, "owner takeover requires new visual proof")
  s.frame(first, at: 255)
  try check(s.began(260) != nil, "fresh frame restores eligibility")

  for (words, verb, id) in [
    ("不要选中第二项", "select", "B2"), ("选中第二项并发送", "select", "B2"),
    ("选中第二项", "point", "B2"), ("指向第一行", "point", "B2"),
    ("选中D4", "select", "D4"), ("选中XX", "select", "XX"),
    ("指向第四项", "point", "C3"), ("选中第二项？", "select", "B2")
  ] {
    let x = state(); x.frame(first, at: 100)
    let cue = try need(x.began(110), "cue")
    x.frame(ids, at: 120) // 晚出现的 D4 不能作为开口时的证据。
    x.final(110, words)
    try check(x.propose(call("x", verb, id), for: cue, now: 150) == nil, words)
  }

  for mode in ["missing", "duplicate", "unknown", "stale", "skew", "correction", "denied",
               "replay", "unfinalized", "expired", "old-turn", "changed-after-claim",
               "late-mismatch", "disagreeing-final", "lost", "nonfinite"] {
    let x = state(); x.frame(first, at: 100)
    let cue = try need(x.began(110), mode)
    let candidate = try need(x.propose(call("p"), for: cue, now: 120), mode)
    if mode != "unfinalized" { x.final(110, mode == "late-mismatch" ? "指向第二项" : "选中第二项") }
    var now: Double = 150
    switch mode {
    case "missing": x.frame(["A1","C3"], at: 130)
    case "duplicate": x.frame(["B2","B2"], at: 130)
    case "unknown": x.frame(["B2","X"], at: 130)
    case "lost": x.frame([], at: 130)
    case "nonfinite": x.frame(first, at: .nan)
    case "stale": now = 1700
    case "skew": now = 119
    case "correction": x.began(140)
    case "replay": x.frame(first, at: 99)
    case "expired": x.frame(first, at: 5600); now = 5620
    case "old-turn": x.frame(first, at: 6600); now = 6700
    case "disagreeing-final": x.final(110, "选中第一项")
    case "changed-after-claim":
      let approved = try need(x.claim(candidate, allow: true, now: 125), mode)
      x.frame(["A1","C3","B2"], at: 130)
      try check(!x.consume(approved, now: 140), "post-approval shift")
    default: break
    }
    try check(x.claim(candidate, allow: mode != "denied", now: now) == nil, mode)
    try check(x.claim(candidate, allow: true, now: now + 1) == nil, "cannot undo rejection: " + mode)
  }
  let old = state(); old.frame(first, at: 10)
  try check(old.began(1610) == nil, "stale speech anchor")
  try check(old.began(.infinity) == nil, "invalid clock")
  print("PASS LiveTarget", checks, "checks, delayed speech + scroll + correction + one-shot ID, no input")
  try targetSimulation()
}

// 固定种子，独立的列表切片作为真值。每一轮先滚动、改口，再滚动、迟到定稿。
// 六种结局等量覆盖正常交付、批准前后接管、批准前后过期，所有效果仅记入内存。
private func targetSimulation() throws {
  let seed: UInt64 = 260625
  var random = seed
  func draw(_ bound: Int) -> Int {
    random = random &* 6364136223846793005 &+ 1442695040888963407
    return Int((random >> 32) % UInt64(bound))
  }
  let all = (1...20).map { "desk-\($0)" }, count = 120
  func view(_ start: Int) -> [String] { Array(all[start..<(start + 7)]) }
  func model(_ id: String, _ action: LiveTarget.Action, _ target: String) -> LiveTarget.Call {
    LiveTarget.Call(["functionCalls": [[
      "name": "propose_target", "id": id, "args": ["targetID": target, "action": action.rawValue]
    ] as [String: Any]]])!
  }
  var success = 0, wrong = 0, oldActions = 0, duplicates = 0, afterTakeover = 0, expired = 0
  var moved = 0, claimed = 0
  for i in 0..<count {
    let x = LiveTarget(knownIDs: Set(all))
    let base = 3 + draw(6), anchor = base + 1 + draw(2), row = 2 + draw(3)
    let delta = (draw(2) == 0 ? 1 : -1) * (1 + draw(2))
    let destination = anchor + delta
    let original = view(base), atSpeech = view(anchor), current = view(destination)
    let target = atSpeech[row], correctRow = row - delta
    let action: LiveTarget.Action = draw(2) == 0 ? .point : .select
    let verb = action == .point ? "指向" : "选中"
    let mode = i % 6
    x.frame(original, at: 100)
    guard let first = x.began(115),
          let p = x.propose(model("first", .select, original[0]), for: first, now: 120) else {
      throw TargetFailure(reason: "simulation initial evidence")
    }
    x.final(115, "选中第一项")
    let old = (i % 2 == 0) ? x.claim(p, allow: true, now: 130) : nil
    x.frame(atSpeech, at: 140)
    x.frame(current, at: 180)
    guard let revised = x.began(160) else { throw TargetFailure(reason: "simulation lost onset") }
    if let previous = old ?? x.claim(p, allow: true, now: 185), x.consume(previous, now: 186) {
      oldActions += 1
    }
    // 旧模型的迟到建议与新目标恰好一致，也必须由原始语音回合身份拦住。
    if x.propose(model("late", action, target), for: first, now: 190) != nil { wrong += 1 }
    guard let request = x.propose(model("second", action, target), for: revised, now: 200) else {
      throw TargetFailure(reason: "simulation corrected proposal")
    }
    x.final(160, "改成\(verb)第\(row + 1)行")
    guard x.stage(request, now: 205) == .show else { throw TargetFailure(reason: "simulation consent stage") }
    if mode == 2 { x.cancel() }
    let claimTime = mode == 4 ? 1800.0 : 215.0
    if let hit = x.claim(request, allow: true, now: claimTime) {
      claimed += 1
      let correct = hit.id == target && hit.row == correctRow && correctRow != row &&
        current[correctRow] == target && hit.action == action
      if correct { moved += 1 } else { wrong += 1 }
      if mode == 3 { x.cancel() }
      let when = (mode == 4 || mode == 5) ? 1810.0 : 220.0
      if x.consume(hit, now: when) {
        switch mode {
        case 0, 1: if correct { success += 1 }
        case 2, 3: afterTakeover += 1
        default: expired += 1
        }
        if x.consume(hit, now: when + 1) { duplicates += 1 }
      }
    }
  }
  print("SIMULATED DeskLab LiveTarget seed=\(seed) scroll+correction=\(count) relocated=\(moved)/\(claimed) success=\(success)/40 wrong=\(wrong) supersededActions=\(oldActions) takeoverActions=\(afterTakeover)/40 expiredActions=\(expired)/40 duplicates=\(duplicates) no real model or input")
  guard success == 40, claimed == 80, moved == 80, wrong + oldActions + afterTakeover + expired + duplicates == 0 else {
    throw TargetFailure(reason: "DeskLab target simulation failed")
  }
}

#if TARGET_CHECK
@main enum TargetRunner {
  static func main() throws { try targetChecks() }
}
#endif

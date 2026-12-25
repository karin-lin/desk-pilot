import Foundation

// 旧流即便关掉后仍迟到。只有无历史、无已取动作的首问才可切换。
private final class SlowModel: Thinker {
  weak var agent: Agent?
  let closed = Once(), arrived = Once()
  var started = 0.0, received = 0.0
  var first: Bool
  var previous = false
  init(_ first: Bool) { self.first = first }
  func ask(_ text: String, image: Data?) async throws -> String {
    precondition(image == nil)
    if previous {
      previous = false
      return #"{"steps":[],"done":true,"say":"history"}"#
    }
    if first {
      first = false
      started = mono()
      agent!.interject("corrected-intent")
      try await Task.sleep(nanoseconds: 950_000_000)
      _ = arrived.first()
      return #"{"steps":[],"done":true,"say":"obsolete"}"#
    }
    received = mono()
    precondition(text.components(separatedBy: "corrected-intent").count == 2)
    if agent == nil { precondition(text.contains("Task from the owner: x") && text.contains("earlier-intent")) }
    return #"{"steps":[],"done":true,"ok":true,"say":"updated"}"#
  }
  func abandon() { _ = closed.first() }
  func close() { abandon() }
}

func checkTail() async throws {
  try await checkQueuedHistory()
  try await checkAfterAction()
  let factory = Agent.think
  defer { Agent.think = factory }
  for history in [false,true] {
    let agent = Agent(), old = SlowModel(true), new = SlowModel(false)
    old.agent = agent
    var count = 0
    Agent.think = { _,_ in count += 1; return count == 1 ? old : new }
    if history {
      old.previous = true; agent.arm()
      let prior = await agent.run("y", front: nil)
      precondition(prior.say == "history")
    }
    agent.arm(); agent.interject("earlier-intent")
    let outcome = await agent.run("x", front: nil)
    precondition(outcome.ok && outcome.say == "updated" && outcome.rounds == 2 && agent.leftover().isEmpty)
    let delay = (history ? old.received : new.received) - old.started
    if history {
      precondition(count == 1 && !old.closed.done && old.arrived.done && delay >= 940)
    } else {
      precondition(count == 2 && old.closed.done && !old.arrived.done && delay >= 150 && delay < 450)
      try await Task.sleep(nanoseconds: 900_000_000)
      precondition(old.arrived.done && agent.leftover().isEmpty)
    }
    print("PASS simulated 950 ms tail, prior history", history, "correction to next request", String(format:"%.2f",delay),"ms")
  }
}

private final class PauseOnCompletion: Thinker {
  weak var agent: Agent?
  var calls = 0
  func ask(_ text: String, image: Data?) async throws -> String {
    calls += 1
    agent?.pause()
    return #"{"steps":[],"done":true,"say":"complete"}"#
  }
  func close() {}
  func abandon() {}
}

func boundaryChecks() async throws {
  let factory = Agent.think
  defer { Agent.think = factory }
  let pause = PauseOnCompletion(), a = Agent(), held = Once()
  a.interject("changed")
  let r = try await a.round(pause, "stale", nil, expected: 0) { _ in fatalError() }
  precondition(r.unsent && pause.calls == 0 && a.leftover() == ["changed"])
  a.arm(); pause.agent = a
  a.holding = { if $0 { _ = held.first(); a.resume() } }
  Agent.think = { _,_ in pause }
  let outcome = await a.run("x", front: nil)
  precondition(held.done && outcome.ok && outcome.say == "complete" && pause.calls == 1)
  for mode in ["timeout","stop","words"] {
    let a = Agent(), ran = Once()
    do {
      _ = try await a.openOnce(mode == "timeout" ? 60 : 900) {
        precondition(ran.first())
        if mode == "stop" { a.stop() }
        if mode == "words" { a.interject("changed") }
        try await Task.sleep(nanoseconds: 300_000_000)
        return 1
      }
      preconditionFailure("ignored intervention")
    } catch is CancellationError { precondition(mode == "stop") }
      catch let e as Fail { precondition(mode != "stop" && e.code == "open_unconfirmed") }
    precondition(ran.done)
  }
  print("PASS stale prompt suppressed, pause before completion, delayed launch timeout/stop/correction")
}

private final class PartialText: Thinker {
  let agent: Agent
  init(_ a: Agent) { agent = a }
  func ask(_ text: String, image: Data?) async throws -> String { fatalError("stream expected") }
  func ask(_ text: String, image: Data?, piece: @escaping (String?) -> Void) async throws -> String {
    piece("{")
    agent.interject("please update")
    try await Task.sleep(nanoseconds: 575_000_000)
    return #"{"steps":[],"done":true}"#
  }
  func close() {}
  func abandon() {}
}

private final class BrokenReply: Thinker {
  weak var a: Agent?
  var calls = 0
  func ask(_ text: String, image: Data?) async throws -> String {
    calls += 1
    a?.interject("补充")
    throw Fail("模拟会话断开")
  }
  func close() {}
  func abandon() {}
}

func checkRecovery() async throws {
  let factory = Agent.think
  defer { Agent.think = factory }
  let a = Agent()
  let r = try await a.round(PartialText(a), "x", nil, freshStart: true) { _ in fatalError("stale") }
  precondition(!r.restart && r.first != nil && r.json != nil)
  for failedReconnect in [false, true] {
    let b = Agent(), failure = BrokenReply(), late = SlowModel(true)
    failure.a = b; late.agent = b
    var started = 0
    Agent.think = { _,_ in
      started += 1
      if started > 1 { throw Fail("启动失败") }
      if failedReconnect { return late }
      return failure
    }
    b.arm()
    let outcome = await b.run("x", front: nil)
    let draft = Model.stoppedDraft("草稿", original: "x", late: b.leftover(), hold: .no, blocked: outcome.cut, success: outcome.ok)
    precondition(!outcome.ok && started == (failedReconnect ? 2 : 1))
    precondition(draft == (failedReconnect ? "草稿，x，corrected-intent" : "草稿，x，补充"))
    if failedReconnect { try await Task.sleep(nanoseconds: 900_000_000); precondition(late.arrived.done) }
    b.stop()
    Agent.think = { _,_ in BrokenReply() }
    b.warm()
    precondition(b.session)
  }
  print("PASS no restart after first text, draft restored on reply/connection failure, warm after stop")
}

// 用实际 Wire 排队，模拟 CLI 先交完整 assistant、稍后才交 result。
// 记录进入 ask 的问题和真正写出的问题，二者不能混为一谈。
private final class TailTransport: Thinker, @unchecked Sendable {
  private let lock = NSLock()
  private var calls = 0, lines: [String] = []
  private(set) lazy var wire = Wire(patience: 3) { [weak self] data in
    guard let self else { return }
    self.lock.withLock { self.lines.append(String(decoding:data,as:UTF8.self)) }
  }
  var attempts: Int { lock.withLock { calls } }
  var sent: [String] { lock.withLock { lines } }
  func ask(_ text: String, image: Data?) async throws -> String {
    try await ask(text, image:image) { _ in }
  }
  func ask(_ text: String, image: Data?, piece: @escaping (String?) -> Void) async throws -> String {
    precondition(image == nil)
    lock.withLock { calls += 1 }
    return try await wire.ask(Data(text.utf8),piece)
  }
  func close() { wire.cut(Fail("模拟会话断开")) }
  func abandon() { close() }
  func line(_ value:[String:Any]) throws {
    var data=try JSONSerialization.data(withJSONObject:value)
    data.append(10); wire.feed(data)
  }
  func early(_ raw:String) throws {
    try line(["type":"stream_event","event":["type":"content_block_delta","delta":["type":"text_delta","text":raw]]])
    try line(["type":"assistant","message":["content":[["type":"text","text":raw]]]])
  }
  func result(_ raw:String) throws { try line(["type":"result","result":raw]) }
  func until(_ condition:()->Bool) async throws {
    let start=mono()
    while !condition() {
      if mono()-start > 1800 { throw Fail("模拟传输超时：已尝试 \(attempts)，已写出 \(sent.count)") }
      try await Task.sleep(nanoseconds:1_000_000)
    }
  }
}

private func checkQueuedHistory() async throws {
  let saved=Agent.think
  defer { Agent.think=saved }
  let prior = #"{"steps":[],"done":true,"say":"previous"}"#
  let corrected = #"{"steps":[],"done":true,"say":"corrected"}"#
  for broken in [false,true] {
    let a=Agent(), transport=TailTransport()
    var sessions=0
    Agent.think={ _,_ in sessions+=1; return transport }
    a.arm()
    let history=Task { await a.run("y",front:nil) }
    try await transport.until { transport.sent.count==1 }
    try transport.early(prior)
    let old=await history.value
    precondition(old.ok && old.say=="previous")
    a.arm(); a.interject("first-change")
    let running=Task { await a.run("x",front:nil) }
    try await transport.until { transport.attempts==2 }
    let started=mono()
    a.interject("second-change")
    try await transport.until { transport.attempts==3 }
    let prepared=mono()-started
    precondition(transport.sent.count==1 && sessions==1)
    // 前一轮仍占着传输位置时再改一次，已经撤销的两问都不应写出。
    a.interject("third-change")
    try await transport.until { transport.attempts==4 }
    precondition(transport.sent.count==1 && sessions==1)
    if broken {
      transport.close()
      let failed=await running.value
      precondition(!failed.ok && transport.sent.count==1 && sessions==1)
      precondition(a.leftover()==["first-change","second-change","third-change"])
    } else {
      try transport.result(prior)
      try await transport.until { transport.sent.count==2 }
      let line=transport.sent[1]
      precondition(line.contains("New task from the owner: x") && line.contains("first-change / second-change / third-change"))
      for term in ["first-change","second-change","third-change"] {
        precondition(line.components(separatedBy:term).count==2)
      }
      try transport.result(corrected)
      let result=await running.value
      precondition(result.ok && result.say=="corrected" && result.rounds==1 && sessions==1)
      precondition(transport.sent.count==2 && a.leftover().isEmpty)
    }
    print("PASS same-session Wire queued revisions; disconnect",broken,"replacement prepared",String(format:"%.2f",prepared),"ms; no superseded write")
  }
}

// 已经取走并执行一步时，即便中断也必须等完整答复并收据对账。
private final class AfterActionTail: Thinker {
  let acted=Once()
  var badEnd=false
  func ask(_ text:String,image:Data?) async throws -> String { fatalError("stream required") }
  func ask(_ text:String,image:Data?,piece:@escaping (String?)->Void) async throws -> String {
    let head = #"{"steps":[{"do":"wait","ms":1},"#
    piece(head)
    let deadline=mono()+1500
    while !acted.done && mono()<deadline { try await Task.sleep(nanoseconds:1_000_000) }
    precondition(acted.done)
    if badEnd { throw ContextExpired() }
    try await Task.sleep(nanoseconds:220_000_000)
    let rest = #"{"do":"wait","ms":2}],"done":true}"#
    piece(rest); return head+rest
  }
  func close() {}
  func abandon() {}
}

private func checkAfterAction() async throws {
  for fails in [false,true] {
    let model=AfterActionTail(), a=Agent()
    model.badEnd=fails
    var effects=[Int]()
    do {
      let r=try await a.round(model,"x",nil,freshStart:true) { step in
        effects.append(step["ms"] as! Int)
        a.interject("correction")
        _=model.acted.first()
        return ("already done",false)
      }
      precondition(!fails && !r.restart && r.n==1 && r.cutIn && r.json != nil)
    } catch let e as Fail { precondition(fails && e.code=="reply_started") }
    precondition(effects==[1] && a.leftover()==["correction"])
  }
  print("PASS committed first action counted once, later action suppressed, false unsent error rejected")
}

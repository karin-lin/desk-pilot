// 离线工具。默认离线。仅显式同时指定 --replay 和 --model 时调用无工具模型。
import Foundation
private final class FakeReply: Thinker {
  let answer: String
  init(_ s: String) { answer = s }
  func ask(_ text: String, image: Data?) async throws -> String { answer }
  func close() {}
  func abandon() {}
}

func measure() async throws {
  let first = FakeReply(#"{"steps":[{"do":"wait","ms":5000},{"do":"press","id":2}],"done":true}"#)
  let revised = FakeReply(#"{"steps":[{"do":"press","id":7}],"done":true}"#)
  for mode in ["words", "pause", "stop"] {
    var times: [Double] = []
    for k in 0..<25 {
      let agent = Agent()
      var issued: Task<Double, Never>?, clicks: [Int] = []
      do {
        let r = try await agent.round(first, "original", nil) { step in
          if let id = step["id"] as? Int { clicks.append(id); return ("press", false) }
          issued = Task {
            try? await Task.sleep(nanoseconds: UInt64(15 + k % 10) * 1_000_000)
            let when = mono()
            if mode == "words" { agent.interject("revised") }
            if mode == "pause" { agent.pause() }
            if mode == "stop" { agent.stop() }
            return when
          }
          try await agent.waitForStep(5000)
          return ("wait",false)
        }
        precondition(mode != "stop" && r.cutIn && r.failed && r.did.isEmpty)
      } catch is CancellationError { precondition(mode == "stop") }
      let end = mono()
      guard let issued else { fatalError("wait never started") }
      let delay = end - (await issued.value)
      precondition(delay >= 0 && delay < 500 && clicks.isEmpty)
      times.append(delay)
      if mode == "words" {
        let updates = agent.leftover()
        precondition(updates == ["revised"])
        _ = try await agent.round(revised, updates[0], nil) { step in
          clicks.append(step["id"] as? Int ?? -1); return ("new",false)
        }
        precondition(clicks == [7])
      }
    }
    let sorted = times.sorted()
    print(mode, "count", sorted.count, "p50", String(format:"%.2f",sorted[12]), "p95", String(format:"%.2f",sorted[23]), "max", String(format:"%.2f", sorted[24]), "ms, stale actions 0")
  }
}
// 真正走 Agent.run 两轮。任务名只有一个字符，不能触发按名称打开 App。
private final class RevisedTask: Thinker {
  weak var agent: Agent?
  var calls = 0, sawUpdate = false, expire = false
  func ask(_ text: String, image: Data?) async throws -> String {
    calls += 1
    precondition(image == nil && calls <= (expire ? 3 : 2))
    if calls == 1 {
      agent?.interject("revised-intent")
      return #"{"steps":[],"done":true,"ok":true,"say":"stale"}"#
    }
    precondition(text.components(separatedBy:"revised-intent").count == 2)
    if expire && calls == 2 { throw ContextExpired() }
    sawUpdate = text.contains("revised-intent")
    return #"{"steps":[],"done":true,"ok":true,"say":"new"}"#
  }
  func close() {}
  func abandon() {}
}
func checkRun() async {
  let home = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("build/simulated/"+UUID().uuidString)
  try! FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
  Place.use(home); Turn.at = home; Trace.out = home.appendingPathComponent("runs")
  Perm.fakeAX = true; Perm.fakeLocked = false; Perm.fakeSecret = false
  let m = RevisedTask(), a = Agent()
  m.agent = a; Agent.think = { _,_ in m }; a.arm()
  let result = await a.run("x", front: nil)
  precondition(result.ok && result.say == "new" && result.rounds == 2 && m.sawUpdate && a.leftover().isEmpty)
  let second = RevisedTask(), job = Agent()
  second.agent = job; second.expire = true; Agent.think = { _,_ in second }
  job.arm()
  let replay = await job.run("x",front:nil)
  precondition(replay.ok && second.calls == 3 && second.sawUpdate && replay.rounds == 2 && job.leftover().isEmpty)
  print("PASS: expired unsent image dropped and revised words preserved exactly once on retry")
  precondition(Real.dropped == 0)
  print("PASS: Agent.run rejected stale completion, forwarded the update once and returned the new result")
}

guard !Real.ok else { fatalError("Offline checks require real input to be disabled") }
if CommandLine.arguments.contains("--preview") {
  do { try MainActor.assumeIsolated { try previewPanel() }; exit(0) }
  catch { print(error); exit(1) }
}
if let i = CommandLine.arguments.firstIndex(of:"--replay"), i+1 < CommandLine.arguments.count {
  Task.detached {
    do {
      try await Replay.run(CommandLine.arguments[i+1], online: CommandLine.arguments.contains("--model"), count:CommandLine.arguments.contains("--four") ? 4 : 2)
      exit(0)
    } catch { print("Replay failed",error); exit(1) }
  }
  dispatchMain()
}
if CommandLine.arguments.contains("--mock-clicks") { exit(SelfTest.run("gate,audit,reach") ? 0 : 1) }
if CommandLine.arguments.contains("--measure") {
  Task.detached {
    do { checkCarry(); try await nativeChecks(); try await decisionChecks(); try voiceV6Checks();try targetChecks(); try timingV6Checks();try await agnesChecks(); try await agnesStreamChecks(); try await trackFlowChecks(); try await rtcChecks(); try endpointChecks(); try await checkContext(); await checkRun(); try await measure(); try await latencyBench(); checkVoiceRouting(); try await StreamChecks.run(); try await checkCapture(); try await checkTail(); try await boundaryChecks(); try await checkRecovery(); exit(0) }
    catch { print("Unexpected error",error); exit(1) }
  }
  dispatchMain()
}
exit(SelfTest.run("stream") ? 0 : 1)

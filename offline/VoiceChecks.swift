// 只注入识别回调。故意不处理排队的界面消息，验证旧动作已经被拦住。
import Foundation

func checkVoiceRouting() {
  let agent = Agent(), route = VoiceRoute()
  route.connect(agent) { $0 == "改成回声" }
  var previews = 0, stops = 0, finals: [String] = [], failures = 0
  var stopTicket: VoiceRoute.Ticket?
  route.send = { ticket, event in
    switch event {
    case .preview(_, let started): if started { previews += 1 }
    case .finalText(let text): finals.append(text)
    case .stop: stops += 1; stopTicket = ticket
    case .failure: failures += 1
    case .again: break // 合并版新增：喊停那句的后半句
    }
  }
  agent.arm()
  let first = route.ticket()
  route.receive(first, "改成回声", busy: true)
  route.receive(first, "打开", busy: true)
  precondition(!agent.hearingCorrection)
  route.receive(first, "改成", busy: true)
  route.receive(first, "改成红", busy: true)
  precondition(agent.hearingCorrection && previews == 1 && finals.isEmpty && agent.leftover().isEmpty)
  route.receive(first, "改成红色", busy: true, final: true)
  route.receive(first, "停", busy: true)
  route.receive(first, "改成蓝色", busy: true, final: true)
  precondition(stops == 0 && finals == ["改成红色"])
  let second = route.ticket()
  route.receive(second, "换成", busy: true, settled: true)
  route.resolve(first) { preconditionFailure("旧定稿放行了新改口") }
  precondition(agent.hearingCorrection && previews == 2)
  route.markPause(); agent.pause()
  precondition(!route.mayResume(second))
  route.resolve(second) { precondition(agent.finishCorrection(confirmed: true)) }
  precondition(!agent.startCorrection("改成") && !route.mayResume(second))
  precondition(route.mayResume(route.ticket()))
  agent.resume()
  let old = route.ticket()
  route.receive(old, "等一下", busy: true)
  route.resolve(old, expired: true) { precondition(agent.finishCorrection(confirmed: false)) }
  route.receive(old, "等一下继续", busy: true, final: true)
  precondition(!route.current(old) && !agent.startCorrection("改成") && finals.count == 1)
  let stale = route.ticket()
  route.invalidate { agent.arm() }
  route.receive(stale, "改成", busy: true)
  route.receive(stale, "停", busy: true)
  route.failed(stale, "旧回调")
  precondition(!agent.hearingCorrection && stops == 0 && failures == 0 && !route.current(stale))
  let stop = route.ticket()
  route.receive(stop, "停", busy: true)
  route.receive(stop, "停一下", busy: true, final: true)
  precondition(stops == 1 && finals.count == 1)
  let interrupted = route.ticket()
  route.receive(interrupted, "改成", busy: true)
  let failure = route.cancelCapture()
  route.failed(failure, "模拟识别中断")
  route.receive(interrupted, "改成红色", busy: true, final: true)
  precondition(failures == 1 && finals.count == 1 && agent.hearingCorrection)
  route.invalidate { precondition(agent.finishCorrection(confirmed: false)) }
  precondition(!agent.startCorrection("改成"))
  agent.resume()
  let direct = route.ticket()
  route.receive(direct, "改成绿色", busy: true, final: true)
  precondition(agent.hearingCorrection && finals == ["改成红色", "改成绿色"])
  route.resolve(direct) { precondition(agent.finishCorrection(confirmed: true)) }
  route.beginTask { agent.arm() }
  let last = route.ticket()
  route.receive(last, "改成金色", busy: false, final: true)
  let end = route.finishTask()
  precondition(end.pending && end.finals == ["改成金色"] && !route.current(last))
  route.beginTask { agent.arm() }
  route.receive(last, "停", busy: true)
  route.failed(last, "旧任务出错")
  let delivered = route.ticket()
  route.receive(delivered, "已经收到", busy: true, final: true)
  route.acknowledge(delivered)
  precondition(route.finishTask().finals.isEmpty && stops == 1 && failures == 1)
  route.beginTask { agent.arm() }
  route.receive(route.ticket(), "不对", busy: true)
  let broken = route.cancelCapture()
  let interruptedEnd = route.finishTask()
  route.failed(broken, "收尾后才发出的中断")
  precondition(interruptedEnd.pending && interruptedEnd.finals.isEmpty && failures == 1)
  agent.arm()
  precondition(Model.stoppedDraft("", original: "原任务", late: [], hold: .soon, blocked: false) == "原任务")
  precondition(Model.stoppedDraft("草稿", original: "原任务", late: end.finals, hold: .yes, blocked: false) == "草稿，改成金色")
  precondition(Model.stoppedDraft("", original: "原任务", late: [], hold: .no, blocked: true) == "原任务")
  precondition(Model.stoppedDraft("", original: "原任务", late: [], hold: .no, blocked: false) == nil)
  for word in ["等一下", "等等！", "先别", "不对", "改成…", "換成", "wait a second", "ちょっと待って"] {
    precondition(Words.route(word, busy: true, paused: false) == .pause)
    precondition(Words.route(word, busy: true, paused: true) == .pause)
    precondition(Words.route(word, busy: false, paused: false) == .ignore)
  }
  for text in ["等一下，先打开文档", "不对，改成蓝色", "改成金色"] {
    precondition(Words.route(text, busy: true, paused: false) == .say(text))
  }
  route.beginTask { agent.arm() }
  let across = route.ticket(), staleFinal = route.ticket()
  _ = route.finishTask()
  route.beginTask { agent.arm() }
  route.receive(staleFinal, "改成绿色", busy: true, final: true)
  route.receive(staleFinal, "停", busy: true)
  precondition(stops == 1 && !agent.hearingCorrection)
  route.receive(across, "停", busy: true)
  route.receive(across, "停一下", busy: true, final: true)
  precondition(stops == 2 && !route.current(across) && stopTicket.map(route.current) == true)
  let muted = route.ticket()
  _ = route.cancelCapture()
  route.receive(muted, "停", busy: true)
  precondition(stops == 2 && !route.current(muted))
  _ = route.finishTask()
  for automatic in [true, false] {
    route.beginTask { agent.arm() }
    let gap = route.ticket()
    _ = route.finishTask()
    route.receive(gap, "停", busy: false, final: true)
    var armed = false
    let started = route.beginTask(automatic: automatic) { armed = true; agent.arm() }
    precondition(started == !automatic && armed == started)
    _ = route.finishTask()
  }
  var times: [Double] = []
  for _ in 0..<100 {
    let ticket = route.ticket(), start = DispatchTime.now().uptimeNanoseconds
    route.receive(ticket, "改成", busy: true)
    precondition(agent.hearingCorrection)
    times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
    route.resolve(ticket) { precondition(agent.finishCorrection(confirmed: true)) }
  }
  times.sort()
  print("voice simulated partial → agent barrier, n=100, p50", times[49], "p95", times[94], "max", times[99], "ms")
}

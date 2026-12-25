import AVFoundation
import Foundation

final class Say: Thinker { // 假模型：按给定节奏吐字
  let parts: [(Double, String)]; let l = NSLock(); private var end_: Double?
  var ended: Double? { l.withLock { end_ } }
  init(_ p: [(Double, String)]) { parts = p }
  func ask(_ t: String, image: Data?, piece: @escaping (String?) -> Void) async throws -> String {
    var all = ""; for (ms, s) in parts { if ms > 0 { try? await Task.sleep(nanoseconds: UInt64(ms * 1e6)) }; all += s; piece(s) }
    l.withLock { end_ = mono() }; return all }
  func abandon() {}; func close() {}
}
final class Cut: Thinker { func ask(_ t: String, image: Data?, piece: @escaping (String?) -> Void) async throws -> String { piece("{\"steps\":[{\"do\":\"press\",\"id\":1}"); await nap(20); throw Fail("断了", "no_reply") }; func abandon() {}; func close() {} }
final class Again: Thinker { func ask(_ t: String, image: Data?, piece: @escaping (String?) -> Void) async throws -> String { piece("{\"steps\":[{\"do\":\"press\",\"id\":1}"); await nap(30); piece(nil); let s = "{\"steps\":[{\"do\":\"press\",\"id\":7}],\"done\":true,\"say\":\"ok\"}"; piece(s); await nap(20); return s }; func abandon() {}; func close() {} }
func plan2(_ b: Cut) -> Cut { b }
func plan(_ n: Int, gap: Double = 0) -> Say {
  Say(script(Array(repeating: gap, count: n), gap)) }
func script(_ gaps: [Double], _ last: Double) -> [(Double, String)] {
  var out: [(Double, String)] = [(0, "{\"steps\":[")]
  for (i, g) in gaps.enumerated() { let head: String = i == 0 ? "" : ","; out.append((g, head + "{\"do\":\"press\",\"id\":\(i + 1)}")) }
  out.append((last, "],\"done\":true,\"say\":\"ok\"}")); return out }

// 照 Panel 的接法：同样的先后，界面队列换成自己的一条
final class Pane {
  let agent = Agent(), route = VoiceRoute(), hand = Hand(), ui = DispatchQueue(label: "ui"); let l = NSLock()
  private var press_: [Int] = [], logs_: [String] = [], input_ = "", calls_ = 0
  var pressed: [Int] { l.withLock { press_ } }; var logs: [String] { l.withLock { logs_ } }; var input: String { l.withLock { input_ } }; var calls: Int { l.withLock { calls_ } }
  var before: (Int, Int) -> Void = { _, _ in }, after: (Int) throws -> Void = { _ in }, passed: (Double, Double) -> Void = { _, _ in }
  var handled: (VoiceRoute.Ticket) -> Void = { _ in }, lost = 0
  init() {
    route.connect(agent) { $0 == "自己念的" }
    agent.log = { [unowned self] s, _ in l.withLock { logs_.append(s) } }
    agent.attach(hand); agent.lost = { [unowned self] in lost += 1 }
    route.send = { [agent, route] ticket, event in
      if case .stop = event { agent.stop() }
      self.ui.async {
        defer { switch event { case .preview, .stop: break; default: self.handled(ticket); route.release(ticket) } }
        if !route.current(ticket) {
          if case .finalText(let words) = event, route.claimDraft(ticket) { route.markPause(); agent.pause(); self.l.withLock { self.input_ = words } }
          return
        }
        switch event {
        case .preview, .again: break
        case .stop: _ = route.discardSpeech { agent.finishCorrection(confirmed: false) }
        case .failure: _ = route.discardSpeech { agent.finishCorrection(confirmed: false) }
        case .finalText(let t):
          route.acknowledge(ticket); var ok = false
          defer { route.resolve(ticket) { _ = agent.finishCorrection(confirmed: ok) } }
          if t == "自己念的" { return }
          switch Words.route(t, busy: true, paused: agent.paused) {
          case .ignore: break
          case .stop: agent.stop()
          case .pause: ok = true; route.markPause(); agent.pause()
          case .resume: ok = true; agent.resume()
          case .say(let s): ok = true; agent.interject(s) }
        } } }
    }
  func start(spoken: VoiceRoute.Ticket? = nil) -> Bool { route.beginTask(spoken: spoken) { agent.arm() } }
  func round(_ b: Thinker) async throws -> Agent.Round {
    try await agent.round(b, "x", nil) { [self] s in
      let id = s["id"] as? Int ?? 0; let k = l.withLock { calls_ += 1; return calls_ }
      before(id, k); let t0 = mono(); try hand.beforeInput(); passed(t0, mono()); try after(id)
      hand.did.touch(); hand.did.finish(); l.withLock { press_.append(id) }; return ("按 \(id)", false) } }
  func hear(_ t: VoiceRoute.Ticket, _ s: String, final: Bool = false) { route.receive(t, s, busy: agent.running, final: final) }
}
final class Slot: @unchecked Sendable { private let l = NSLock(); private var x: VoiceRoute.Ticket?; var t: VoiceRoute.Ticket? { get { l.withLock { x } } set { l.withLock { x = newValue } } } }
func nap(_ ms: Double) async { try? await Task.sleep(nanoseconds: UInt64(ms * 1e6)) }
let tl = NSLock(); var good = 0, bad: [String] = []
func ok(_ n: String, _ c: Bool, _ extra: @autoclosure () -> String = "") { tl.withLock { if c { good += 1 } else { bad.append(n + " " + extra()) } } }
func why(_ f: () async throws -> Void) async -> String { do { try await f(); return "ok" } catch is CancellationError { return "cancel" } catch let e as Fail { return e.code } catch { return "\(error)" } }

func basics() async throws {
  await withTaskGroup(of: Void.self) { g in
    g.addTask { let p = Pane(); _ = p.start(); let r = try! await p.round(plan(3)); ok("没说话照常做完", p.pressed == [1,2,3] && !r.failed && p.calls == 3) }
    // 语气词：说的时候不动，说完接着做，一步不多一步不少；模型那边照常说完；revision 不变
    g.addTask { let p = Pane(); _ = p.start(); let rev = p.agent.rev, b = plan(3, gap: 5), t = p.route.begin(); p.hear(t, "嗯")
      let w = Task { try await p.round(b) }; await nap(200); ok("说话时一步没动，连核对都没开始", p.pressed.isEmpty && p.calls == 0); ok("模型照常说完", b.ended != nil)
      p.hear(t, "嗯", final: true); let r = try! await w.value; ok("语气词说完接着做", p.pressed == [1,2,3] && !r.failed && !r.cutIn && p.agent.rev == rev, "\(p.pressed)") }
    // 不是改口词的后半句
    g.addTask { let p = Pane(); _ = p.start(); let t = p.route.begin(); p.hear(t, "红"); let w = Task { try await p.round(plan(2)) }; await nap(120); let a = p.pressed
      p.hear(t, "红色", final: true); let r = try! await w.value; ok("「红色」进插话，旧步骤没做", a.isEmpty && p.pressed.isEmpty && r.cutIn && p.agent.told == ["红色"], "\(p.pressed) \(p.agent.told)") }
    g.addTask { let p = Pane(); _ = p.start(); let t = p.route.begin(); p.hear(t, "改成"); let r = try! await p.round(plan(2)); ok("改口词当场停这一轮", p.pressed.isEmpty && r.failed && p.agent.hearingCorrection)
      p.hear(t, "改成蓝色", final: true); await nap(30); ok("改口定稿后放开", p.agent.floor.state() == .free && p.agent.told == ["改成蓝色"] && !p.agent.hearingCorrection) }
    g.addTask { let p = Pane(); _ = p.start(); let t = p.route.begin(); let w = Task { try await p.round(plan(2)) }; await nap(60); p.hear(t, "停"); let s = await why { _ = try await w.value }; p.ui.sync {}; let tail = p.agent.floor.has(t); p.route.alive(t); p.hear(t, "停不是这个", final: true); ok("喊停：当场停；同一口气的后半句说完才放开", s == "cancel" && p.pressed.isEmpty && tail && p.agent.floor.state() == .free, "\(s) \(tail)") }
    g.addTask { let p = Pane(); _ = p.start(); let t = p.route.begin(); p.hear(t, "把"); let w = Task { try await p.round(plan(2)) }; await nap(60); let t0 = mono(); p.agent.stop(); let s = await why { _ = try await w.value }, d = mono() - t0; ok("说到一半点停：马上停", s == "cancel" && d < 200 && p.pressed.isEmpty, "\(s) \(d)") }
    g.addTask { let p = Pane(); _ = p.start(); let t = p.route.begin(); p.hear(t, "把"); let w = Task { try await p.round(plan(2)) }; await nap(60); let t0 = mono(); p.agent.interject("打字改的"); let r = try! await w.value, d = mono() - t0; ok("说到一半又打字改：不等说完就停旧步骤", r.cutIn && d < 200 && p.pressed.isEmpty, "\(d)") }
    // 新话交进来和放开之间，动手前那一问正好插进来
    g.addTask { let p = Pane(); var leak = 0; let q = DispatchQueue(label: "q"); for _ in 0..<3000 { _ = p.start(); let t = p.route.begin(); p.hear(t, "把"); let s = DispatchSemaphore(value: 0); q.async { p.agent.interject("红色"); p.route.release(t); s.signal() }
        spin: while true { do { try p.hand.beforeInput(); leak += 1; break spin } catch let e as Fail where e.code == "owner_speaking" { continue } catch { break spin } }; s.wait() }; ok("放开时新话一定已经在了", leak == 0, "\(leak)") }
    // 一直没字
    g.addTask { let p = Pane(); _ = p.start(); let t = p.route.begin(); let w = Task { try await p.round(plan(2)) }; await nap(450); let early = p.pressed; p.hear(t, "", final: true); let r = try! await w.value; ok("一直没字：等识别答复，不按时间放", early.isEmpty && p.pressed == [1,2] && !r.failed && !p.agent.paused) }
    g.addTask { let p = Pane(); _ = p.start(); let t = p.route.begin(); let w = Task { try await p.round(plan(2)) }; for _ in 0..<40 { await nap(45); p.route.alive(t) }; let early = p.pressed.isEmpty && !p.agent.paused; p.hear(t, "嗯", final: true); let r = try! await w.value; ok("人声一直在、识别很慢（超过断线时限两倍多）：不放也不误暂停", early && p.pressed == [1,2] && !r.failed) }
    g.addTask { let p = Pane(); _ = p.start(); let a = p.route.begin(); p.hear(a, "嗯"); let b = p.route.begin(); let w = Task { try await p.round(plan(2)) }; await nap(60); p.hear(a, "嗯", final: true); p.hear(a, "", final: true); p.route.release(a); await nap(150); let mid = p.pressed.isEmpty; p.hear(b, "", final: true); let r = try! await w.value; ok("新一句刚开口还没字，旧句迟到的结果放不开它", mid && p.pressed == [1,2] && !r.failed) }
    g.addTask { let p = Pane(); _ = p.start(); let a = p.route.begin(); await nap(500); let b = p.route.begin(); let w = Task { try await p.round(plan(1)) }; await nap(350); ok("旧句断了只丢旧句，新句照样拦着", p.agent.paused && p.agent.floor.has(b) && !p.agent.floor.has(a) && p.pressed.isEmpty); _ = try? await w.value }
    g.addTask { let p = Pane(); _ = p.start(); let t = p.route.begin(); let w = Task { try await p.round(plan(2)) }; await nap(60); p.hand.words = 9; p.hear(t, "", final: true); let r = try! await w.value; ok("等的时候界面上的字变了：不做", p.pressed.isEmpty && r.failed && p.calls == 0) }
    g.addTask { let p = Pane(); _ = p.start(); var t: VoiceRoute.Ticket?; p.before = { _, k in if k == 1 { t = p.route.begin(); p.hand.did.late = true } }; let w = Task { try await p.round(plan(2)) }; await nap(60); p.hear(t!, "", final: true); let r = try! await w.value; ok("写过一次可能迟到：不写第二遍", p.calls == 1 && p.pressed.isEmpty && r.failed && r.res.first?.contains("do not just repeat") == true, "\(r.res)") }
    g.addTask { let p = Pane(); _ = p.start(); var t: VoiceRoute.Ticket?; p.before = { _, k in if k == 1 { t = p.route.begin(); p.hand.asked = true } }; let w = Task { try await p.round(plan(1)) }; await nap(60); if p.agent.reins.watched > 0 { p.agent.reins.no = true; p.agent.reins.halted = true }; p.hear(t!, "", final: true); let r = try? await w.value; ok("等他说话时他按 ⇧ 反悔：不做", p.pressed.isEmpty && (r == nil || r!.failed)) }
    g.addTask { let p = Pane(); _ = p.start(); let t = p.route.begin(); p.agent.confirm = { _, _, _ in 0 }; let w = Task { await why { _ = try await p.hand.ask("点", ["做", "不做"], nil) } }; await nap(150); p.agent.reins.keys += 1; p.hear(t, "", final: true); let s = await w.value; ok("点了「做」还在说话，又按了键：重新看", s == "stale_frame", s) }
    g.addTask { let p = Pane(); _ = p.start(); let t = p.route.begin(), b = Cut(); let w = Task { await why { _ = try await p.round(plan2(b)) } }; await nap(80); p.hear(t, "", final: true); let s = await w.value; ok("说话时模型那边断了：一步没做", p.pressed.isEmpty && s != "ok", "\(s) \(p.pressed)") }
    g.addTask { let p = Pane(); _ = p.start(); let t = p.route.begin(), b = Again(); let w = Task { try await p.round(b) }; await nap(120); p.hear(t, "", final: true); let r = try! await w.value; ok("说话时模型从头重说了一遍：旧的那一步不做", p.pressed.isEmpty && r.json == nil && r.n == 0, "\(p.pressed) \(r.n)") }
    g.addTask { let p = Pane(); _ = p.start(); var t: VoiceRoute.Ticket?; p.before = { _, k in if k == 1 { t = p.route.begin(); p.hand.did.waited() } }; let w = Task { try await p.round(plan(2)) }; await nap(60); p.hear(t!, "", final: true); let r = try! await w.value; ok("让过他一回鼠标又开口：不自动重来，记成他在说话", p.calls == 1 && p.pressed.isEmpty && r.failed && r.hushed && r.cutIn && r.res.contains { $0.contains("2 and later not run") }, "\(r.res)") }
    g.addTask { let f = Floor(), k = NSObject(); let n = f.stamp()!; f.take(k); f.free(k); ok("领号以后开过口、又说完了：这一号作废", !f.holds(n) && f.stamp() != nil && f.holds(f.stamp()!)); f.take(k); let m = f.stamp(); f.free(k); ok("他在说话时领不到号", m == nil) }
    g.addTask { let p = Pane(); _ = p.start(); let t = p.route.begin(); p.hear(t, "自己念的"); let w = Task { try await p.round(plan(1)) }; await nap(100); let early = p.pressed; p.hear(t, "自己念的", final: true); let r = try! await w.value; ok("自己念的：认完就放，不算新话", early.isEmpty && p.pressed == [1] && !r.failed && p.agent.told.isEmpty) }
    g.addTask { let p = Pane(); _ = p.start(); let t = p.route.begin(); let w = Task { try await p.round(plan(1)) }; for i in 0..<9 { await nap(150); p.hear(t, String(repeating: "嗯", count: i + 1)) }; let early = p.pressed.isEmpty && !p.agent.paused; p.hear(t, "嗯", final: true); let r = try! await w.value; ok("说完了、识别还在一点点出字：不算断", early && p.pressed == [1] && !r.failed) }
    // 识别卡住
    g.addTask { let p = Pane(); _ = p.start(); let t = p.route.begin(); p.hear(t, "把那个"); let t0 = mono(), r = try! await p.round(plan(2)), d = mono() - t0
      ok("识别卡住就暂停", p.pressed.isEmpty && r.failed && p.agent.paused && p.logs.count == 1 && d >= Floor.stall - 30, "\(d) \(p.logs)")
      p.agent.resume(); let r2 = try! await p.round(plan(2)); ok("点继续以后不会再停一次", p.pressed == [1,2] && !r2.failed) }
    // 核对到临动手才开口
    g.addTask { let p = Pane(); _ = p.start(); var t: VoiceRoute.Ticket?; p.hand.handled = [7]
      p.before = { id, k in if k == 2 { ok("重来用新账", !p.hand.did.vowed) }; if id == 1, k == 1 { p.hand.did.swore(); p.hand.handled.append(9); t = p.route.begin(); p.hear(t!, "嗯") } }
      let w = Task { try await p.round(plan(2)) }; await nap(120); ok("临动手开口：没按下去", p.pressed.isEmpty && p.calls == 1); p.hear(t!, "嗯", final: true); let r = try! await w.value
      ok("说完重来一遍，只按一次", p.pressed == [1,2] && !r.failed && p.calls == 3 && p.hand.backs == 1 && p.hand.handled == [7] && p.hand.meets >= 3, "\(p.pressed) \(p.calls) \(p.hand.backs) \(p.hand.handled)") }
    g.addTask { let p = Pane(); _ = p.start(); var t: VoiceRoute.Ticket?; p.before = { _, k in if k == 1 { t = p.route.begin(); p.hear(t!, "红") } }
      let w = Task { try await p.round(plan(2)) }; await nap(80); p.hear(t!, "红色", final: true); let r = try! await w.value; ok("临动手开口又有新话：不重来", p.pressed.isEmpty && p.calls == 1 && r.cutIn) }
    g.addTask { let p = Pane(); _ = p.start(); var t: VoiceRoute.Ticket?; p.before = { _, k in if k == 1 { t = p.route.begin(); p.hear(t!, "嗯") } }
      let w = Task { try await p.round(plan(2)) }; await nap(80); p.hand.panes.n = 2; p.hear(t!, "嗯", final: true); let r = try! await w.value; ok("等的时候窗口换了：不做", p.pressed.isEmpty && r.failed && p.calls == 1 && r.hushed && r.cutIn, "\(p.pressed)") }
    // 已经碰过的不重来
    g.addTask { let p = Pane(); _ = p.start(); var t: VoiceRoute.Ticket?; p.after = { id in if t == nil { p.hand.did.touch(); t = p.route.begin(); p.hear(t!, "嗯"); try p.hand.beforeInput() } }
      let r = try! await p.round(plan(2)); ok("做了一半的不重来", p.calls == 1 && p.pressed.isEmpty && r.failed && r.res.first?.contains("do not just repeat") == true, "\(r.res)") }
    // 确认框
    g.addTask { let p = Pane(); _ = p.start(); var asked = 0; let t = p.route.begin(); p.hear(t, "嗯"); p.agent.confirm = { _, _, _ in asked += 1; return 0 }
      var got = -1; let w = Task { got = try await p.hand.ask("点", ["做", "不做"], nil) }; await nap(150); let early = got; p.hear(t, "嗯", final: true); _ = try? await w.value; ok("边说边点「做」：等说完才算，只问一次", early == -1 && got == 0 && asked == 1) }
    g.addTask { let p = Pane(); _ = p.start(); let t = p.route.begin(); p.hear(t, "红"); p.agent.confirm = { _, _, _ in 0 }
      let w = Task { await why { _ = try await p.hand.ask("点", ["做", "不做"], nil) } }; await nap(120); p.hear(t, "红色", final: true); let s = await w.value; ok("点了「做」又说了新话：不做", s == "owner_busy", s) }
    // 打开 App、网页
    g.addTask { let p = Pane(); _ = p.start(); var opened = 0; let t = p.route.begin(); p.hear(t, "嗯"); let w = Task { try await p.agent.openOnce(1000) { opened += 1 } }; await nap(100); let a = opened; p.hear(t, "嗯", final: true); _ = try? await w.value; ok("打开 App 也等", a == 0 && opened == 1) }
    g.addTask { let p = Pane(); _ = p.start(); var opened = 0, looks = 0, t: VoiceRoute.Ticket?; let w = Task { await why { try await p.agent.openOnce(1000, ready: { looks += 1; if looks == 1 { t = p.route.begin() } }) { opened += 1 } } }; await nap(150); let a = opened, n = looks; p.hear(t!, "", final: true); let s = await w.value; ok("等完以后、请求发出前才开口：不开，说完从头核对再开一次", a == 0 && n == 1 && opened == 1 && looks == 2 && s == "ok", "\(a) \(n) \(opened) \(looks) \(s)") }
    g.addTask { let p = Pane(); _ = p.start(); var opened = 0; _ = p.route.begin(); let s = await why { try await p.agent.openOnce(1000) { opened += 1 } }; ok("打开前识别卡住：暂停，不开", opened == 0 && p.agent.paused && s != "ok", "\(opened) \(s)") }
    g.addTask { let p = Pane(); _ = p.start(); var opened = 0; let t = p.route.begin(); p.hear(t, "不要"); let w = Task { await why { try await p.agent.openOnce(1000) { opened += 1 } } }; await nap(60); p.hear(t, "不要打开那个", final: true); let s = await w.value; ok("打开前有新话：不开", opened == 0 && s == "owner_busy", s) }
    // 两句紧挨着
    g.addTask { let p = Pane(); _ = p.start(); let a = p.route.begin(); p.hear(a, "嗯"); let b = p.route.begin(); p.hear(b, "把"); let w = Task { try await p.round(plan(2)) }; p.hear(a, "嗯", final: true); await nap(100); let mid = p.pressed; p.hear(b, "把它改红", final: true); let r = try! await w.value
      ok("前一句处理完不放开后一句", mid.isEmpty && p.pressed.isEmpty && r.cutIn && p.agent.told == ["把它改红"]) }
    // 第一句开工时第二句已经在说：进草稿并暂停
    g.addTask { let p = Pane(); let a = p.route.begin(); p.route.receive(a, "打开备忘录", busy: false); let b = p.route.begin(); p.route.receive(a, "打开备忘录", busy: false, final: true); let s = p.start(spoken: a); p.hear(b, "新建")
      let w = Task { try await p.round(plan(2)) }; await nap(120); let mid = p.pressed; p.hear(b, "新建一条", final: true); let r = try! await w.value; ok("开工时第二句在说：一步不动，进草稿", s && mid.isEmpty && p.pressed.isEmpty && r.failed && p.agent.paused && p.input == "新建一条", "\(s) \(p.pressed) \(p.input)") }
    // 收音没了
    g.addTask { let p = Pane(); _ = p.start(); let t = p.route.begin(); p.hear(t, "把"); let w = Task { try await p.round(plan(2)) }; await nap(60); _ = p.route.cancelCapture(); let r = try! await w.value; ok("话没处理完他就关麦：暂停，不放行旧步骤", p.pressed.isEmpty && r.failed && p.agent.paused && p.agent.floor.state() == .free && p.logs.count == 1, "\(p.pressed)"); p.agent.resume(); let r2 = try! await p.round(plan(2)); ok("关麦以后点继续：照常做", p.pressed == [1,2] && !r2.failed) }
    g.addTask { let p = Pane(); _ = p.start(); let w = Task { try await p.round(plan(3, gap: 20)) }; _ = p.route.cancelCapture(); let r = try! await w.value; ok("没人说话时关麦：不受影响", p.pressed == [1,2,3] && !r.failed && !p.agent.paused && !p.logs.contains { $0.contains("断") }, "\(p.pressed) \(r.failed) \(p.agent.paused) \(p.logs)") }
    g.addTask { let p = Pane(); _ = p.start(); let t = p.route.begin(); p.hear(t, "下一件先"); p.agent.over(); _ = p.route.cancelCapture(); ok("任务刚做完就断：不自动开下一件", p.route.finishTask().pending && p.logs.isEmpty) }
    g.addTask { let p = Pane(); _ = p.start(); let t = p.route.begin(); p.hear(t, "下一件先"); p.agent.over(); p.route.lose(t); ok("任务刚做完来源自己停了：也不自动开下一件", p.route.finishTask().pending) }
    g.addTask { let p = Pane(); _ = p.start(); p.agent.over(); _ = p.route.cancelCapture(); ok("任务做完、没人说话时关麦：照常开下一件", !p.route.finishTask().pending) }
    g.addTask { let p = Pane(); _ = p.start(); let t = p.route.begin(); p.hear(t, "把"); let w = Task { try await p.round(plan(2)) }; await nap(60); p.route.failed(p.route.cancelCapture(), "设备变了"); let r = try! await w.value; ok("设备断了且听到过字：暂停", p.pressed.isEmpty && r.failed && p.agent.paused && p.lost == 1, "\(p.pressed)") }
    g.addTask { let p = Pane(); _ = p.start(); _ = p.route.begin(); let w = Task { try await p.round(plan(2)) }; await nap(40); p.route.failed(p.route.cancelCapture(), "设备变了"); let r = try! await w.value; ok("还没出字就断了：也暂停", p.pressed.isEmpty && r.failed && p.agent.paused && p.lost == 1) }
    g.addTask { let p = Pane(); _ = p.start(); let t = p.route.begin(); p.hear(t, "改成"); p.route.failed(p.route.cancelCapture(), "x"); await nap(40); ok("改口中断只走原来那条路", p.agent.paused && p.logs.isEmpty && p.agent.floor.state() == .free, "\(p.logs)") }
    g.addTask { let p = Pane(); _ = p.start(); let t = p.route.begin(); p.hear(t, "改成"); p.route.resolve(t, expired: true) { _ = p.agent.finishCorrection(confirmed: false) }; let a = p.agent.paused && p.agent.floor.has(t); p.agent.resume(); let w = Task { try await p.round(plan(2)) }; for _ in 0..<20 { await nap(45); p.route.alive(t) }; let mid = p.pressed.isEmpty; p.hear(t, "改成蓝色的那个", final: true); let r = try! await w.value; ok("改口超时：暂停；他边说边点继续：说完以前不动，说完了那句交不进去，再停下等他", a && mid && p.pressed.isEmpty && r.failed && p.agent.paused && p.agent.told.isEmpty, "\(a) \(mid) \(p.pressed)") }
    // 临动手才开口，等他说完这一会儿模型那边断了、或从头重说了：回来也不能照旧按下去
    g.addTask { let p = Pane(), t = Slot(); _ = p.start(); p.before = { _, k in if k == 1 { t.t = p.route.begin() } }; let w = Task { await why { _ = try await p.round(Cut()) } }; await nap(120); p.hear(t.t!, "", final: true); let s = await w.value; ok("临动手才开口、等的时候模型断了：不按", p.pressed.isEmpty && s == "no_reply", "\(s) \(p.pressed)") }
    g.addTask { let p = Pane(), t = Slot(); _ = p.start(); p.before = { _, k in if k == 1 { t.t = p.route.begin() } }; let w = Task { try await p.round(Again()) }; await nap(140); p.hear(t.t!, "", final: true); let r = try! await w.value; ok("临动手才开口、等的时候模型从头重说：旧的那一步不按", p.pressed.isEmpty && r.json == nil && r.failed && r.res.first?.contains("从头重说") == true, "\(p.pressed) \(r.res)") }
    // 换了任务，旧句没有归处
    g.addTask { let p = Pane(); _ = p.start(); let t = p.route.begin(); p.hear(t, "停", final: true); p.ui.sync {}; ok("只在定稿里听出停：停下，不留", p.agent.stopped && p.agent.floor.state() == .free) }
    g.addTask { let p = Pane(); _ = p.start(); let t = p.route.begin(); _ = p.route.finishTask(); p.route.receive(t, "停", busy: false, final: true); ok("收尾空当里只在定稿听出停：不留", p.agent.floor.state() == .free) }
    g.addTask { let p = Pane(); _ = p.start(); let t = p.route.begin(); p.hear(t, "停"); p.ui.sync {}; p.hear(t, "停不是"); p.hear(t, "停不是这"); let mid = p.agent.floor.has(t); p.hear(t, "停不是这个", final: true); ok("喊停以后又冒出没说完的字：不放，定稿才放", mid && p.agent.floor.state() == .free) }
    g.addTask { let p = Pane(); _ = p.start(); let t = p.route.begin(); p.hear(t, "把"); p.route.failed(p.route.cancelCapture(), "设备变了"); p.ui.sync {}; let was = p.agent.paused; p.agent.resume(); p.agent.over(); ok("断了、点过继续、做完了：照常开下一件", was && !p.route.finishTask().pending) }
    g.addTask { let p = Pane(); _ = p.start(); let t = p.route.begin(); p.hear(t, "把"); p.route.lose(t); let was = p.agent.paused; p.agent.resume(); p.agent.over(); ok("来源断了、点过继续、做完了：照常开下一件", was && !p.route.finishTask().pending) }
    g.addTask { let p = Pane(); _ = p.start(); let t = p.route.begin(); p.hear(t, "把"); _ = p.route.finishTask(); _ = p.route.beginTask(automatic: true) { p.agent.arm() }; let held = p.agent.floor.state() == .held; p.hear(t, "把它", final: true); ok("跨任务的句子：说时停着，定稿丢弃后放开", held && p.agent.floor.state() == .free) }
    g.addTask { let p = Pane(); _ = p.start(); let t = p.route.begin(); p.hear(t, "停"); p.hear(t, "停", final: true); p.ui.sync {}; ok("停过的句子说完不留", p.agent.floor.state() == .free) }
    for (tail, stops) in [("停停停", false), ("停，应该", true)] { g.addTask { let p = Pane(); _ = p.start(); let t = p.route.begin(); p.hear(t, "停"); p.ui.sync {}; _ = p.route.finishTask(); _ = p.start(); let w = Task { try await p.round(plan(2)) }; await nap(120); let mid = p.pressed.isEmpty; p.hear(t, tail, final: true); let r = try? await w.value; ok("喊停后同一口气还在说，他又打字开了新任务：说完以前不动；末了只是喊停（\(!stops)）就接着做，还有别的话就停下等他", mid && p.pressed == (stops ? [] : [1, 2]) && r?.failed == stops && p.agent.paused == stops, "\(tail) \(mid) \(p.pressed) \(p.agent.paused)") } }
    g.addTask { let p = Pane(); _ = p.start(); let t = p.route.begin(); p.hear(t, "嗯"); _ = p.route.finishTask(); p.route.receive(t, "停", busy: false); p.route.receive(t, "停", busy: false, final: true); ok("收尾空当里喊停也不留", p.agent.floor.state() == .free) }
    g.addTask { let p = Pane(); _ = p.start(); let t = p.route.begin(); p.hear(t, "把"); _ = p.route.discardSpeech { false }; let had = p.agent.floor.has(t), was = p.agent.paused; p.hear(t, "把", final: true); ok("话没听完就清空：暂停，说完才放", had && was && p.agent.floor.state() == .free); let u = p.route.begin(); p.hear(u, "把"); p.route.invalidate(); ok("作废后不留", p.agent.floor.state() == .free) }
  }
}

// —— 合成声音走真的 Voice / Ear ——
func tone(_ t: Double) -> Float { var x = 0.0; for k in 1...6 { let f = 150.0 * Double(k); x += sin(2.0 * Double.pi * f * t) / Double(k) }; return Float(x * 0.12) }
final class FakeSource: DeviceSource {
  var running = false, changed: () -> Void = {}; var sink: ((AVAudioPCMBuffer) -> Void)?
  func permit() async throws {}; func start(_ s: @escaping (AVAudioPCMBuffer) -> Void) throws { sink = s; running = true }; func stop() { running = false }
  private var n = 0
  func play(_ frames: Int, voiced: Bool) { let b = AVAudioPCMBuffer(pcmFormat: pcm16k, frameCapacity: AVAudioFrameCount(frames))!; b.frameLength = AVAudioFrameCount(frames)
    for i in 0..<frames { let t = Double(n + i) / 16000; b.floatChannelData![0][i] = voiced ? tone(t) : 0 }; n += frames; sink?(b) }
}
final class EndSource: AudioSource { // 不是设备：放完就停
  var running = false, changed: () -> Void = {}; var sink: ((AVAudioPCMBuffer) -> Void)?
  func permit() async throws {}; func start(_ s: @escaping (AVAudioPCMBuffer) -> Void) throws { sink = s; running = true }; func stop() { running = false }
}
final class FakeEar: Transcriber { var got: (String) -> Void; var words: String, bad = false, slow = 30.0; init(_ g: @escaping (String) -> Void, _ w: String) { got = g; words = w }
  func feed(_ s: [Float]) { if !words.isEmpty { got(words) } }; func settle() async -> (String, [String]) { (words, []) }
  func close() async throws -> String { await nap(slow); if bad { throw Fail("识别坏了") }; return words }; func cancel() async {} }
func sound() async {
  func rig(_ words: String, bad: Bool = false, keep: Bool = true) async -> (Pane, Voice, FakeSource) { let p = Pane(), v = Voice(), s = FakeSource()
    // Voice 自带的 route 换不掉：直接用它的
    v.route.connect(p.agent) { _ in false }; let r = v.route, a = p.agent
    r.send = { t, e in if case .stop = e { a.stop() }; p.ui.async { defer { switch e { case .preview, .stop: break; default: r.release(t) } }; guard r.current(t) else { return }
      if case .finalText(let x) = e, case .say(let y) = Words.route(x, busy: true, paused: false) { a.interject(y) } } }
    v.busy = { a.running }; v.quickEndpoint = true; v.make = { s }; v.transcriber = { _, g in let f = FakeEar(g, words); f.bad = bad; return f }
    _ = r.beginTask { a.arm() }; await v.start(lang: "zh-CN", keep: keep); return (p, v, s) }
  do { let (p, v, s) = await rig(""); for _ in 0..<30 { s.play(320, voiced: false) }; ok("安静时放行", p.agent.floor.state() == .free); var n = 0; while p.agent.floor.state() == .free, n < 60 { s.play(320, voiced: true); n += 1 }
    ok("合成人声 \(n * 20) 毫秒内就停手，还没有任何文字", n > 0 && n <= 15); print("合成人声到停手：\(n * 20) 毫秒的声音"); v.close(); ok("还在出声就关麦：暂停，不留", p.agent.floor.state() == .free && p.agent.paused) }
  do { let (p, v, s) = await rig("红色"); for _ in 0..<30 { s.play(320, voiced: false) }; for _ in 0..<30 { s.play(320, voiced: true) }; await nap(30); let held = p.agent.floor.state() == .held; for _ in 0..<40 { s.play(320, voiced: false) }; var seen = false; for _ in 0..<100 { if p.agent.floor.state() == .free { seen = p.agent.told == ["红色"]; break }; await nap(2) }; ok("整条链：说完交进插话才放开", held && seen, "\(held) \(p.agent.told)"); v.close() }
  do { var miss = 0; await withTaskGroup(of: Bool.self) { g in for i in 0..<60 { g.addTask { let (p, v, s) = await rig(i % 2 == 0 ? "把" : ""); for _ in 0..<30 { s.play(320, voiced: true) }; for _ in 0..<200 where !p.agent.floor.busy { await nap(1) }; s.changed(); let ok = p.agent.paused && p.agent.floor.state() == .free; v.close(); return ok } }; for await x in g where !x { miss += 1 } }; ok("设备变化当场暂停 ×60（一半还没出字）", miss == 0, "漏 \(miss)") }
  do { let (p, v, s) = await rig(""); for _ in 0..<20 { s.play(320, voiced: true) }; for _ in 0..<45 { s.play(320, voiced: true); await nap(20) }; ok("一直有人声、一个字没认出来：一直拦着，也不算断", p.agent.floor.state() == .held && !p.agent.paused, "\(p.agent.floor.state())"); v.close() }
  do { let (p, v, s) = await rig("嗯"); for _ in 0..<30 { s.play(320, voiced: true) }; await nap(20); var all = p.agent.floor.state() == .held; for _ in 0..<15 { s.play(320, voiced: false); all = all && p.agent.floor.state() == .held }; await nap(20); all = all && p.agent.floor.state() == .held; for _ in 0..<20 { s.play(320, voiced: true) }; all = all && p.agent.floor.state() == .held; for _ in 0..<60 { s.play(320, voiced: false) }; await nap(150); ok("话中间停 0.3 秒：不放开；真说完才放", all && p.agent.floor.state() == .free && !p.agent.paused); v.close() }
  do { let (p, v, s) = await rig("把", bad: true); for _ in 0..<30 { s.play(320, voiced: true) }; await nap(20); for _ in 0..<40 { s.play(320, voiced: false) }; await nap(120); ok("识别报错且听到过字：暂停", p.agent.paused && p.agent.floor.state() == .free); v.close() }
  do { let p = Pane(), v = Voice(), f = EndSource(); v.route.connect(p.agent) { _ in false }; v.make = { f }; v.transcriber = { _, g in FakeEar(g, "把") }; _ = v.route.beginTask { p.agent.arm() }; await v.start(lang: "zh-CN", keep: true)
    let s = FakeSource(); s.sink = f.sink; for _ in 0..<30 { s.play(320, voiced: true) }; await nap(30); let held = p.agent.floor.state() == .held; f.running = false; DispatchQueue.main.async { f.changed() }; await nap(80); ok("声音来源自己停了、没有定稿：暂停", held && p.agent.floor.state() == .free && p.agent.paused, "\(held) \(p.agent.floor.state())") }
}

// 像真人说话：每秒四个音节一起一伏，每 1.2 秒停 0.25 秒
extension FakeSource { func speak(_ k: Int) { let b = AVAudioPCMBuffer(pcmFormat: pcm16k, frameCapacity: 320)!; b.frameLength = 320; for i in 0..<320 { let t = Double(k * 320 + i) / 16000, u = t.truncatingRemainder(dividingBy: 1.45); b.floatChannelData![0][i] = u > 1.2 ? 0 : tone(t) * Float(0.15 + 0.85 * abs(sin(4 * Double.pi * u))) }; sink?(b) } }
func long() async {
  // 一口气说过 45 秒：换段的时候不能漏出空当。换段前后按真实快慢喂，识别答复 30 毫秒就回来
  func breath(_ flat: Bool) async -> (held: Bool, Agent, FakeSource, Voice, Int) { let p = Pane(), v = Voice(), s = FakeSource(); v.route.connect(p.agent) { _ in false }; let r = v.route; var ends = 0; let l = NSLock()
    r.send = { t, e in p.ui.async { if case .preview = e { return }; l.withLock { ends += 1 }; r.release(t) } }; v.busy = { p.agent.running }; v.quickEndpoint = true; v.make = { s }; v.transcriber = { _, g in FakeEar(g, "") }; _ = r.beginTask { p.agent.arm() }; await v.start(lang: "zh-CN", keep: true)
    for _ in 0..<30 { s.play(320, voiced: false) }; var k = 0; func feed(_ n: Int) { for _ in 0..<n { if flat { s.play(320, voiced: true) } else { s.speak(k) }; k += 1 } }
    feed(2230); await nap(60); var held = p.agent.floor.state() == .held; for _ in 0..<45 { feed(1); for _ in 0..<5 { await nap(1.5); if p.agent.floor.state() != .held { held = false } } }
    return (held, p.agent, s, v, l.withLock { ends }) }
  async let x = breath(false), y = breath(true); let (a, b) = await (x, y)
  var k = 9000, on = a.held; for _ in 0..<2300 { a.2.speak(k); k += 1 }; await nap(80); on = on && a.1.floor.state() == .held // 再说 46 秒，又换一次段
  for _ in 0..<60 { a.2.play(320, voiced: false) }; await nap(100); ok("一口气说过 45 秒两回：换段不放开，真说完才放", on && a.4 == 1 && a.1.floor.state() == .free && !a.1.paused, "\(a.held) \(on) \(a.4) \(a.1.floor.state())"); a.3.close()
  ok("平着不变的声音满 45 秒：换段那一刻也不漏", b.held && b.4 >= 1, "\(b.held) \(b.4)"); for _ in 0..<60 { b.2.play(320, voiced: true) }; await nap(100); ok("一直平着不变：按背景算，放开，不永远卡住", b.1.floor.state() == .free && !b.1.paused, "\(b.1.floor.state())"); b.3.close()
}
func once() async { // 按一次说一句：说完、识别还没回，他又按了一次说话
  let (p, v, s) = await { () async -> (Pane, Voice, FakeSource) in let p = Pane(), v = Voice(), s = FakeSource(); v.route.connect(p.agent) { _ in false }; let r = v.route, a = p.agent; r.send = { t, e in p.ui.async { defer { switch e { case .preview, .stop: break; default: r.release(t) } }; guard r.current(t) else { return }; if case .finalText(let x) = e { a.interject(x) } } }; v.make = { s }; v.transcriber = { _, g in let f = FakeEar(g, "别发给张三"); f.slow = 250; return f }; _ = r.beginTask { a.arm() }; await v.start(lang: "zh-CN", keep: false); return (p, v, s) }()
  for _ in 0..<30 { s.play(320, voiced: false) }; for _ in 0..<30 { s.play(320, voiced: true) }; await nap(20); let w = Task { try await p.round(plan(2)) }; await nap(20); var n = 0; while s.running, n < 80 { s.play(320, voiced: false); n += 1; await nap(0.2) }
  let held = p.agent.floor.state() == .held; _ = v.route.discardSpeech { p.agent.finishCorrection(confirmed: false) }; let r = try! await w.value; await nap(300); ok("说完又按一次说话：上一句没认完，暂停，不放行旧步骤", held && p.pressed.isEmpty && r.failed && p.agent.paused && p.agent.floor.state() == .free, "\(held) \(p.pressed) \(p.agent.paused) \(p.agent.floor.state())"); v.close()
}

// —— 随机乱序 ——
struct RNG: RandomNumberGenerator { var s: UInt64; mutating func next() -> UInt64 { s &+= 0x9E3779B97F4A7C15; var z = s; z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB; return z ^ (z >> 31) } }
final class Utter { var began = 0.0, heard: Double?, last = 0.0, done: Double?; let say: Bool; init(_ s: Bool) { say = s } }
func one(_ seed: UInt64) async -> (Int, Int, String?) {
  var g = RNG(s: seed); let p = Pane(); _ = p.start(); let l = NSLock(); var us: [ObjectIdentifier: Utter] = [:], keep: [VoiceRoute.Ticket] = [], fault: String?
  p.handled = { t in l.withLock { us[ObjectIdentifier(t)]?.done = mono() } }
  p.passed = { a, b in l.withLock { for u in us.values where u.began > 0 && u.began < a {
    if let d = u.done { if u.say, d < b { fault = "新话交进来以后还在做旧步骤" }; continue }
    if b - max(u.last, u.began) < Floor.stall - 60 { fault = "还没说完就动手" } } } }
  let steps = Int.random(in: 1...6, using: &g)
  let gaps: [Double] = (0..<steps).map { _ in Double(Int.random(in: 0...12, using: &g)) }, think = Say(script(gaps, 1))
  var ev: [(Double, Int, Double, Double)] = []
  for _ in 0..<Int.random(in: 0...4, using: &g) { let a = Int.random(in: 0...25, using: &g), k = Int.random(in: 0...9, using: &g), b = Int.random(in: 0...25, using: &g), c = Int.random(in: 0...12, using: &g); ev.append((Double(a), k, Double(b), Double(c))) }
  let work = Task { try await p.round(think) }
  let talk = Task { for (w, kind, len, tail) in ev { await nap(w); let u = Utter(kind >= 6 && kind < 8); let t = p.route.begin(); l.withLock { keep.append(t); us[ObjectIdentifier(t)] = u; u.began = mono() }
      let text = u.say ? "红色" : kind == 8 ? "停" : kind == 9 ? "改成" : "嗯"
      if kind == 0 { await nap(len); p.hear(t, "", final: true); continue } // 没听出字：只有一个空的定稿
      await nap(len / 2); if kind != 8 { p.hear(t, text); l.withLock { u.heard = mono(); u.last = u.heard! } }; await nap(len / 2); let f = Task { await nap(tail); p.hear(t, kind == 9 ? "改成绿色" : text, final: true) }; if kind % 2 == 0 { await f.value } } }
  let limit = Task { await nap(6000); return true }
  let r = await why { _ = try await work.value }; limit.cancel(); await talk.value
  let done = p.pressed; if done != Array(1...max(1, done.count)).prefix(done.count).map({ $0 }) { fault = "步骤乱序或重复 \(done)" }
  if r != "ok" && r != "cancel" { fault = "意外结束 \(r)" }
  let plainOnly = ev.allSatisfy { $0.1 < 6 }; if plainOnly, done.count != steps { fault = "只有噪声和语气词，却没做完 \(done.count)/\(steps)" }
  return (done.count, ev.count, fault)
}
func chaos(_ n: Int, _ base: UInt64) async { var press = 0, talk = 0, faults: [String] = []
  await withTaskGroup(of: (UInt64, (Int, Int, String?)).self) { g in var k = 0; func add() { let s = base + UInt64(k); k += 1; g.addTask { (s, await one(s)) } }
    for _ in 0..<min(n, 48) { add() }
    while let (s, x) = await g.next() { press += x.0; talk += x.1; if let f = x.2 { faults.append("种子 \(s)：\(f)") }; if k < n { add() } } }
  print("随机 \(n) 组：按了 \(press) 步，插进 \(talk) 句，违规 \(faults.count)"); faults.prefix(5).forEach { print("  ", $0) }; ok("随机乱序", faults.isEmpty, "\(faults.count)") }

@main enum Main { static func main() async throws {
  let n = CommandLine.arguments.count > 1 ? Int(CommandLine.arguments[1])! : 2000
  if n == 0 { Floor.stall = 700; await long(); await once(); for b in bad { print("没过：", b) }; print("长句 过 \(good) 没过 \(bad.count)"); exit(bad.isEmpty ? 0 : 1) } // 长句要算很多声音，另起一个进程，不和掐时间的那些抢
  Floor.stall = 700; try await basics(); await sound()
  Floor.stall = 500; await chaos(n, 1)
  for b in bad { print("没过：", b) }; print("过 \(good) 没过 \(bad.count)"); exit(bad.isEmpty ? 0 : 1) } }

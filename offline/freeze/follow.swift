import AppKit
// “停，往回一点，点第二个”：停是当场的事，后半句是新的一件。真小窗、真任务队列、真停手层；假清单、假模型、假识别
// 一张能滚的长清单：40 行，一屏 4 行，行高 50。滚动条一动，看得见的行跟着换；点哪行记哪行
final class Roll { let w: World; private let l = NSLock(); private var v = 0.0, hits_: [String] = [], moves_: [(seq: Int, by: Double)] = []; var moved: (Int) -> Void = { _ in }, partly = false /* 露出一截的行也列出来，和真的列表一样 */, sticky = false /* 这个 App 不听准话：总停在半行上 */, deaf = false /* 点了行，App 不回话 */, cover: CGFloat = 0 /* 上面压着多高的表头或工具栏 */, hitAt = 0.0, rows: [AXUIElement] = []; let table: AXUIElement
  static func name(_ k: Int) -> String { String(format: "木屋 %02d", k + 1) }
  init(_ w: World, at: Double = 0, buttons: Bool = false) { self.w = w; v = at; table = Tree.make("AXTable", axv(CGRect(x: 100, y: 400, width: 700, height: 2000)))
    rows = (0..<40).map { k in let e = Tree.make(buttons ? "AXButton" : "AXRow", ["AXTitle": Self.name(k), "AXEnabled": true], acts: buttons ? ["AXPress"] : []); let hit = { [weak self] in self?.l.withLock { self?.hits_.append(Self.name(k)); self?.hitAt = mono() } }
      Tree.at(e)!.act = { a in if a == "AXPress" { hit() }; return .success }; Tree.at(e)!.set = { [weak self] a, _ in if a == "AXSelected" { hit(); if self?.deaf == true { return .cannotComplete } }; return .success }; return e }
    let area = (Tree.at(w.win)!.a["AXChildren"] as! [AXUIElement]).last!; Tree.at(area)!.a["AXChildren"] = [table]
    Tree.at(w.bar)!.a["AXValue"] = NSNumber(value: at); Tree.at(w.bar)!.set = { [weak self] k, x in guard let self, k == "AXValue", let x0 = (x as? NSNumber)?.doubleValue else { return .success }; let x = sticky ? ((x0 * 36).rounded(.down) + 0.5) / 36 : x0; let n: Int = l.withLock { self.moves_.append((Seam.clock, x - self.v)); self.v = x; return self.moves_.count }; Tree.at(w.bar)!.a[k] = NSNumber(value: x); place(); moved(n); return .success }
    place() }
  private func place() { let up = CGFloat(l.withLock { v }) * 1800; var see: [AXUIElement] = []; for (k, e) in rows.enumerated() { let r = CGRect(x: 100, y: 400 + cover + CGFloat(k) * 50 - up, width: 700, height: 50); for (a, b) in axv(r) { Tree.at(e)!.a[a] = b }; if partly ? r.maxY > 401 && r.minY < 599 : r.minY >= 399.5 && r.maxY <= 600.5 { see.append(e) } }; Tree.l.withLock { Tree.at(table)!.a["AXVisibleRows"] = see; Tree.at(table)!.a["AXChildren"] = see } }
  var hits: [String] { l.withLock { hits_ } }; var down: Int { l.withLock { moves_.filter { $0.by > 0 }.count } }; var up: Int { l.withLock { moves_.filter { $0.by < 0 }.count } }
  func downs(after s: Int) -> Int { l.withLock { moves_.filter { $0.by > 0 && $0.seq > s }.count } }
  // 上面压着表头或工具栏：底下的行照样列出来，可他看不见
  func hide(_ h: CGFloat, toolbar: Bool) { let top = 400 + cover; cover += h; partly = true; let c = Tree.make(toolbar ? "AXToolbar" : "AXGroup", axv(CGRect(x: 100, y: top, width: 700, height: h))); Tree.l.withLock { if toolbar { let n = Tree.at(w.win)!; n.a["AXChildren"] = [c] + (n.a["AXChildren"] as! [AXUIElement]) } else { Tree.at(table)!.a["AXHeader"] = c } }; place() }
  func nudge(_ x: Double) { l.withLock { v = x }; Tree.at(w.bar)!.a["AXValue"] = NSNumber(value: x); place() } // 他自己滚的
  var second: String { let up = l.withLock { v } * 1800; return Self.name(Int((up / 50 - 0.02).rounded(.up)) + 1) } } // 此刻看得见的第二行
// 假模型只看得到交给它的字：从清单里挑第二行
func pick(_ t: String, _ k: Int = 1) -> [String: Any] { let part = t.components(separatedBy: "\n\nApp: ").last ?? t, ids = part.split(separator: "\n").compactMap { s -> Int? in s.contains("\"木屋 ") ? Int(s.prefix { $0 != ":" }) : nil }; return ["do": "press", "id": ids.indices.contains(k) ? ids[k] : 999] }
let slide: [String: Any] = ["do": "scroll", "dir": "down", "pages": 1], back: [String: Any] = ["do": "scroll", "dir": "up", "pages": 0.5]
let cry = "停，往回一点，点第二个"
// 旧任务一直往下滚；带着“往回一点”的那件先往回滚，看过新清单再点第二行
@MainActor final class Show { let r: Rig, roll: Roll; private(set) var old = 0, new: [String] = []; let gate = NSLock()
  // stopAt：第几次往下滚落地时开口喊停。word：先听到的字
  init(front: Bool = true, stopAt: Int = 3, first: String = "停", buttons: Bool = false, slow: DispatchSemaphore? = nil /* 喊停的那一下，App 迟迟不回话：任务一直没收完场 */, _ then: ((Show, VoiceRoute.Ticket) -> Void)? = nil) {
    final class Turn2 { var following = false, ours = false, n = 0 }; let s = Turn2()
    r = Rig(front: front) { _, t, _ in if t.contains("Task from the owner: ") || t.contains("New task from the owner: ") { s.following = !t.contains("owner: 往下找木屋"); s.ours = t.components(separatedBy: "owner: ").last!.prefix(40).contains("往回"); s.n = 0 }; s.n += 1
      if !s.following { return reply([slide], done: false) }; if !s.ours { return enough } // 别的事：不关这张列表
      if t.contains("already did the first part") { s.n = 10; return t.contains("点 木屋") ? enough : reply([pick(t)]) } // 本机做过哪几步写在话里，读得懂的都不会重做；点完看到“第 1 步 ok”也不会再点一下
      return s.n == 1 ? reply([back], done: false) : s.n == 2 ? reply([pick(t)]) : enough }
    roll = Roll(r.w, buttons: buttons); if stopAt > 0 { let once = Once(); roll.moved = { [unowned self] n in guard n == stopAt, once.first() else { return }; let t = r.w.route.begin(); r.w.route.receive(t, first, busy: true); DispatchQueue.main.async { self.r.mark("喊停"); self.t = t; then?(self, t) }; _ = slow?.wait(timeout: .now() + 2) } } }
  var t: VoiceRoute.Ticket?
  func go(keep: Bool = true) async { if keep { await hearOn(r, Cue([]), Tape()) }; r.start("往下找木屋") }
  func finish(_ s: String = cry, _ busy: Bool? = nil) { guard let t else { print("  （还没喊停：\(r.why())）"); return }; let rt = r.w.route, b = busy ?? r.m.agent.running; r.mark("说完"); elsewhere { rt.receive(t, s, busy: b, final: true) } }
  var tasks: [String] { r.m.tasks.jobs.map { "\($0.title)·\($0.state.rawValue)" } }
  var good: Bool { roll.downs(after: r.at("喊停")) == 0 && roll.up == 1 && roll.hits.count == 1 && roll.hits[0] == want }
  var want: String { roll.second }
  func story() -> String { "往下 \(roll.down) 往上 \(roll.up) 点了 \(roll.hits) 应点 \(want) 会话 \(r.b.sessions) 问 \(r.b.asked.count) 任务 \(tasks) 框里「\(r.m.input)」 停 \(r.m.hold) 忙 \(r.m.busy) 行 \(r.m.lines.map(\.text)) 结果 \(r.m.result as Any) 弹框 \(r.m.ask?.text ?? "没有") 状态 \(r.m.status) \(r.story(24))" }
  // 没接着办：只滚过停以前那几下，什么都没点
  var still: Bool { roll.up == 0 && roll.hits.isEmpty && roll.downs(after: r.at("喊停")) == 0 } }

func words() {
  for (s, want) in [(cry, "往回一点，点第二个"), ("停。往回一点。点第二个。", "往回一点。点第二个。"), ("停停停，往回滚", "往回滚"), ("啊，停一下，回到上面", "回到上面"), ("停往回一点点第二个", "往回一点点第二个"), ("停，不对，点第三个", "不对，点第三个"), ("停下来，帮我打开第二个", "帮我打开第二个"), ("停，过头了，往回一点", "过头了，往回一点"), ("别动，往回一点", "往回一点"), ("停止，往上滚一点", "往上滚一点"), ("停，別點那個，點第二個", "別點那個，點第二個"), ("stop, go back a bit and click the second one", "go back a bit and click the second one"), ("Stop. Open the last one", "Open the last one"), ("ストップ、少し戻って、二番目をクリック", "少し戻って、二番目をクリック"), ("停，选第二个，别选第一个", "选第二个，别选第一个"), ("停，刚才那个，点它", "刚才那个，点它"), ("停，上一个是什么", "上一个是什么"), ("停，等一下，往回一点", "等一下，往回一点"), ("停，不是这个，点第二个", "不是这个，点第二个"), ("停，把第二个删了", "把第二个删了"), ("停，点第二个就行了", "点第二个就行了"), ("停，点取消", "点取消"), ("停，他说错了，点第二个", "他说错了，点第二个")] { let g = Words.rest(s); ok("后半句·接着办：\(s)", g == .go(want), "\(g)") }
  for s in ["停", "停停停", "停一下", "停下来吧", "停，算了，不要了", "停，别做了", "停，别念了", "停，别点了", "停止滚动", "停止", "stop", "stop scrolling", "stop it now", "ストップ", "嗯，停", "停，嗯", "听一下", "别动别动，请一下"] { let g = Words.rest(s); ok("后半句·只是喊停：\(s)", g == .none, "\(g)") }
  for s in ["停车场那几张是哪天拍的", "停止播放音乐", "停止打开网页", "停止往下滚", "停，别点那个", "停，不要点第二个", "停，别，点第二个", "停，我接个电话", "停，等会再点第二个", "停，我自己来点第二个", "停，点错了", "停，选错了", "停，滚太快了", "停，第二天再说", "停，别点第二个，第三个也别点", "别动合同那几个", "停，别动合同那几个", "停，那个，我接个电话", "停，下面有人找我", "stopwatch please", "stop, don't click the second", "停，算了，回头再点第二个", "停，合同那几个", "停播第二集", "停第二个", "stop, I'll click the second one later", "停，先别点第二个", "别动，点心在桌上", "停，点第二个，不对", "停，往回一点，等一下", "停，点第二个，不要了", "停，点第二个，取消", "停，点第二个不要了", "停，往回一点等一下", "stop, click the second one, wait", "停，再点就删掉了", "停，点第二个干嘛", "停，第二个点错了", "停，往下滚过头了", "停，打开的不是这个", "停，打开错了", "停，翻到了", "停翻到了", "停，选中了", "停，下一步我想想", "停，他说，点第二个"] { let g = Words.rest(s); ok("后半句·说不准就不办：\(s)", g == .keep, "\(g)") }
}

@MainActor func follows() async { Reflex.on = false; defer { Reflex.on = true } // 先照“全交给 Claude”跑一遍；本机快速通道在后面单独跑
  if part() { words() }
  // —— 一、主场景：滚着的时候喊停，旧的不再滚；后半句当新的一件，先往回、看过新清单、点看得见的第二行 ——
  for (ms, name) in [(-1, "和喊停一起定稿"), (0, "马上说完"), (30, "还在收场时说完"), (400, "收完场以后才说完")] { guard part() else { continue }
    let s = Show(first: ms < 0 ? "" : "停"); if ms < 0 { let once = Once(); s.roll.moved = { n in guard n == 3, once.first() else { return }; let t = s.r.w.route.begin(); s.r.w.route.receive(t, cry, busy: true, final: true); DispatchQueue.main.async { s.r.mark("喊停"); s.t = t } } }
    await s.go(); _ = await s.r.until { s.r.at("喊停") >= 0 }; if ms > 0 { await s.r.pass(UInt64(ms)) }; if ms >= 0 { s.finish() }
    let y = await s.r.until(6) { s.roll.hits.count > 0 && !s.r.m.busy }; await s.r.pass(40); let q = s.r.b.asked.first { $0.contains("往回一点，点第二个") } ?? ""
    ok("后半句·滚着喊停（\(name)）：旧的一下不再滚，往回滚一次，点中看得见的第二行", y && s.good && s.roll.down == 3, s.story())
    ok("后半句·（\(name)）新会话拿到新要求和前情：做过什么、别接着做旧的", q.hasPrefix("Task from the owner: 往回一点，点第二个\n\nContext only") && q.contains("往下找木屋") && q.contains("往下滚 1 page(s)") && q.contains("Do not resume") && s.r.b.sessions == 2, "\(q.prefix(700)) 会话 \(s.r.b.sessions)")
    ok("后半句·（\(name)）收得干净：原话不留在输入框，前一件记成中断、这一件记成完成，不停着", s.r.m.input.isEmpty && s.tasks == ["往下找木屋·中断", "往回一点，点第二个·完成"] && s.r.m.hold == .no && s.r.m.result?.1 == true && !s.r.w.route.hears(s.t ?? s.r.open("")), s.story()); await s.r.end() }
  // —— 二、不该接着办的 ——
  for (say, box) in [("停", false), ("停，别做了", false), ("停，别念了", false), ("停车场那几张是哪天拍的", true), ("停，别点那个", true), ("停，我接个电话", true), ("别动合同那几个", true)] { guard part() else { continue }; let s = Show(); await s.go(); _ = await s.r.until { s.t != nil }; s.finish(say); _ = await s.r.idle(); await s.r.pass(120)
    ok("后半句·「\(say)」：只停，\(box ? "话放进输入框，不执行" : "什么都不留，也不另起一件")", s.still && s.r.m.input.contains(say) == box && s.r.m.tasks.jobs.count == 1 && !s.r.m.agent.floor.busy && !s.r.m.busy, s.story()); await s.r.end() }
  // 说完以前、开工以前他又做了别的：后半句不算数，话留在输入框
  for how in ["又喊一声停", "点停", "按两次 Esc", "Claude Code 那边按了停", "关麦", "静音", "收会话"] { for late in [false, true] { guard part() else { continue }; let s = Show(); await s.go(); _ = await s.r.until { s.t != nil }; if late { _ = await s.r.idle() }
      switch how { case "又喊一声停": let b = s.r.open("B"); let rt = s.r.w.route; elsewhere { rt.receive(b, "停", busy: true, final: true) }
      case "点停": s.r.m.stop(); case "按两次 Esc": let ag = s.r.m.agent, rt = s.r.w.route; elsewhere { Main.brake(ag, rt) } /* 键盘监听线程上真跑的就是它 */; case "Claude Code 那边按了停": Latch.set(); case "关麦": s.r.m.hush(); case "静音": s.r.m.voice.close(); default: s.r.m.endSession() }
      s.finish(); _ = await s.r.idle(); await s.r.pass(150); let gone = ["关麦", "静音", "收会话"].contains(how); Latch.clear()
      ok("后半句·说完以前\(how)（\(late ? "已经收完场" : "还没收场")）：不执行\(gone ? "" : "，话放进输入框")", s.still && (gone || s.r.m.input.contains("往回一点")) && !s.r.m.agent.floor.busy && !s.r.m.busy, s.story()); await s.r.end() } }
  // 「停」刚听出来、小窗还没轮到处理，就连按两次 Esc：把主线程按住，让这两件事一定排在它前面
  if part() { let s = Show(stopAt: 0), once = Once(); s.roll.moved = { [unowned s] n in guard n == 3, once.first() else { return }; let rt = s.r.w.route, t = rt.begin(), held = DispatchSemaphore(value: 0), go = DispatchSemaphore(value: 0); DispatchQueue.main.async { held.signal(); _ = go.wait(timeout: .now() + 1) }; _ = held.wait(timeout: .now() + 1); rt.receive(t, "停", busy: true); Main.brake(s.r.m.agent, rt); DispatchQueue.main.async { s.r.mark("喊停"); s.t = t }; go.signal() }
    await s.go(); _ = await s.r.until { s.t != nil }; _ = await s.r.idle(); await s.r.pass(40); s.finish(); await s.r.pass(150); ok("后半句·刚喊停就连按两次 Esc：不执行，话放进输入框", s.still && s.r.m.input.contains("往回一点") && s.r.m.tasks.jobs.count == 1 && !s.r.m.busy, s.story()); await s.r.end() }
  // 前一句还没定稿，收完场三秒以后又单喊了一声停：那声停没有任务可停，可后半句也不能再办
  if part() { let s = Show(); await s.go(); _ = await s.r.until { s.t != nil }; _ = await s.r.idle(); await s.r.pass(40); VT.add(3_100); let b = s.r.open("B"); s.r.hear(b, "停", final: true, "B"); await s.r.pass(40); s.finish(); await s.r.pass(150); ok("后半句·收完场三秒以后又喊了一声停：不执行，话放进输入框", s.still && s.r.m.input.contains("往回一点") && s.r.m.tasks.jobs.count == 1 && !s.r.m.busy, s.story()); await s.r.end() }
  // 旧任务已经返回、小窗还没轮到收尾，就在这个空当连按两次 Esc：把主线程占住，空当才一定碰得上
  if part() { let gate = DispatchSemaphore(value: 0), s = Show(slow: gate); await s.go(); _ = await s.r.until { s.t != nil }; s.finish(); _ = await s.r.until { s.r.m.lines.contains { $0.text.contains("停下后接着做") } }; let ag = s.r.m.agent, e = mono(); gate.signal(); while ag.running, mono() - e < 2000 { usleep(200) }; let hit = !ag.running && s.r.m.busy; Main.brake(ag, s.r.w.route); _ = await s.r.idle(); await s.r.pass(150)
    ok("后半句·旧任务刚返回、还没收尾时连按两次 Esc：不执行，话放进输入框", hit && s.still && s.r.m.input.contains("往回一点") && s.r.m.tasks.jobs.count == 1 && !s.r.m.busy, "空当 \(hit) \(s.story())"); await s.r.end() }
  // 单次说话时用鼠标点停：麦当场关，这句就断了，不执行
  if part() { let s = Show(); await s.go(keep: false); _ = await s.r.until { s.t != nil }; s.r.m.stop(); s.finish(); _ = await s.r.idle(); await s.r.pass(120); ok("后半句·单次说话时点停：麦关了，后半句不执行", s.still && s.r.m.mic == .off && !s.r.m.agent.floor.busy, s.story()); await s.r.end() }
  // 往下找：回的话一字不差、清单一直在变，不算原地打转；滚不动了还一样，照旧三次就停
  if part() { let s = Show(stopAt: 0); s.r.b.swap = { n, _, _ in n <= 6 ? reply([slide], done: false) : enough }; await s.go(); let y = await s.r.idle(); ok("往下找·回的话一字不差，清单在变：接着滚", y && s.roll.down == 6 && s.r.m.result?.1 == true, s.story()); await s.r.end() }
  if part() { let s = Show(stopAt: 0); Tree.at(s.r.w.bar)!.set = { _, _ in s.r.w.bump("空滚"); return .success }; await s.go(); let y = await s.r.idle(); ok("往下找·滚了三次清单一点没变：照旧停下", y && s.r.w.count("空滚") == 2 && s.r.m.result?.0.contains("没变化") == true, "空滚 \(s.r.w.count("空滚")) \(s.story())"); await s.r.end() }
  // 已经说完、还没开工的空当里又喊停：也不做
  for (how, late) in [("喊停", false), ("点停", false), ("Esc", false), ("暂停", false), ("喊停", true), ("点停", true), ("Esc", true), ("关麦", true)] { guard part() else { continue }; let s = Show(); await s.go(); _ = await s.r.until { s.t != nil }; let t = s.t!, rt = s.r.w.route; if late { _ = await s.r.idle(); await s.r.pass(60) }
    let m = s.r.m; m.lines = []; elsewhere { rt.receive(t, cry, busy: true, final: true) }; s.r.mark("说完") // 主线程还没轮到：排在后面
    func act() { s.r.mark(m.busy ? "插在收场前" : "插在收场后"); switch how { case "喊停": let b = rt.begin(); elsewhere { rt.receive(b, "停", busy: true, final: true) }; case "点停": m.stop(); case "Esc": Main.brake(m.agent, rt); case "关麦": m.hush(); default: m.pause() } }
    if late { act() } else { DispatchQueue.main.async { act() } }
    _ = await s.r.until { s.r.at("插在收场前") >= 0 || s.r.at("插在收场后") >= 0 }; _ = await s.r.until(3) { !m.busy || m.hold == .yes }; await s.r.pass(150); let held = m.hold == .yes && s.tasks.last == "往回一点，点第二个·暂停"
    ok("后半句·说完了还没开工又\(how)（\(late ? "已经收完场" : "还没收场")）：不执行\(how == "关麦" ? "" : "，也不悄悄丢")", s.still && (held || how == "关麦" && !m.busy || !m.busy && (m.input.contains("往回一点") || m.lines.contains { $0.text.contains("往回一点") })), s.story())
    if held { m.resume(); let y = await s.r.until(6) { s.roll.hits.count > 0 && !m.busy }; ok("后半句·暂停住的后半句：点继续就照做，只做一次", y && s.good, s.story()) }; await s.r.end() }
  // 第二行是个按钮：点之前照旧弹框问他，后半句不等于替他点了头
  for how in ["点做", "点不做", "喊停"] { guard part() else { continue }; let s = Show(buttons: true), m = s.r.m; await s.go(); _ = await s.r.until { s.t != nil }; s.finish(); let up = await s.r.until(6) { m.ask != nil }, none = s.roll.hits.isEmpty, says = m.ask?.text ?? ""
    switch how { case "点做": m.ask?.answer(0); case "点不做": m.ask?.answer((m.ask?.options.count ?? 1) - 1); default: let b = s.r.open("B"), rt = s.r.w.route; elsewhere { rt.receive(b, "停", busy: true, final: true) } }
    let y = await s.r.idle(); await s.r.pass(80); ok("后半句·要点的是按钮：先弹框，\(how)以后\(how == "点做" ? "才点，只点一次" : "什么都没点")", up && none && y && says.contains("木屋") && s.roll.up == 1 && s.roll.hits.count == (how == "点做" ? 1 : 0) && m.ask == nil, "\(says) \(s.story())"); await s.r.end() }
  // 45 秒长句：哪一段喊停都不自动接着办
  for seg in [1, 2] { guard part() else { continue }; let s = Show(stopAt: 0); let once = Once(); s.roll.moved = { n in guard n == 3, once.first() else { return }; let rt = s.r.w.route; var t = rt.begin(); if seg == 2 { let b = rt.begin(after: t); rt.receive(t, "嗯", busy: true, final: true); t = b } else { _ = rt.begin(after: t) }; rt.receive(t, "停", busy: true); DispatchQueue.main.async { s.r.mark("喊停"); s.t = t } }
    await s.go(); _ = await s.r.until { s.t != nil }; s.finish(); _ = await s.r.idle(); await s.r.pass(150)
    ok("后半句·说了 45 秒以上的长句（第 \(seg) 段喊停）：不自动开工，话放进输入框", s.still && s.r.m.tasks.jobs.count == 1 && s.r.m.input.contains("往回一点"), s.story()); await s.r.end() }
  // 说完以后、收场以前又补一句不是要做什么的：先不办
  for say in ["算了", "别点第二个", "我接个电话"] { guard part() else { continue }; let gate = DispatchSemaphore(value: 0), s = Show(slow: gate); await s.go(); _ = await s.r.until { s.t != nil }; s.finish("停，点第二个"); _ = await s.r.until { s.r.m.lines.contains { $0.text.contains("停下后接着做") } }; let b = s.r.open("B"); s.r.hear(b, say, final: true, "B"); _ = await s.r.until(1) { s.r.m.input.contains("点第二个") }; gate.signal(); _ = await s.r.idle(); await s.r.pass(120)
    ok("后半句·说完「停，点第二个」又说「\(say)」：不办，话留在输入框", s.still && s.r.m.input.contains("停，点第二个") && s.r.m.tasks.jobs.count == 1 && !s.r.m.busy && !s.r.m.agent.floor.busy, s.story()); await s.r.end() }
  // 输入框里他自己打了一半的字：不能当成放回来的原话清掉
  for late in [false, true] { guard part() else { continue }; let s = Show(); await s.go(); s.r.m.input = "顺便把标题改了"; _ = await s.r.until { s.t != nil }; if late { _ = await s.r.idle(); await s.r.pass(40) }; s.finish(); let y = await s.r.until(6) { s.roll.hits.count > 0 && !s.r.m.busy }; await s.r.pass(40)
    ok("后半句·他打了一半的字（\(late ? "已经收完场" : "还没收场")）：后半句照做，字还在", y && s.good && s.r.m.input == "顺便把标题改了", s.story()); await s.r.end() }
  // 喊停那一刻正做着的那一步：前情里也有
  if part() { let s = Show(stopAt: 1); await s.go(); _ = await s.r.until { s.t != nil }; s.finish(); _ = await s.r.until(6) { s.roll.hits.count > 0 && !s.r.m.busy }; let q = s.r.b.asked.first { $0.contains("owner: 往回一点") } ?? ""
    ok("后半句·头一步正做着就喊停：前情写着做过这一步", s.good && q.contains("Done before the stop, oldest first: 往下滚 1 page(s).") && !q.contains("Nothing had been done"), "\(q.prefix(500)) \(s.story())"); await s.r.end() }
  // 刚念完“要哪个”，他说“停，选第二个”：不执行，可也不能像没听见
  for (say, box) in [("要选第一个，还是选第二个？", "选第二个"), ("已经选第二个了", "")] { guard part() else { continue }; let r = Rig { _, _, _ in enough.replacingOccurrences(of: "好了", with: say) }; r.start("一件小事"); _ = await r.idle(); r.m.speak.pretend(say); r.m.voice.busy = { false }; let rt = r.w.route, t = rt.begin(); elsewhere { rt.receive(t, "停", busy: false); rt.receive(t, "停，选第二个", busy: false, final: true) }; await r.pass(120)
    ok("后半句·和刚念的一样（刚念的\(box.isEmpty ? "不是" : "是")在问他）：不执行，\(box.isEmpty ? "不出声" : "放进输入框让他定")", r.m.input == box && r.m.tasks.jobs.count == 1 && !r.m.agent.floor.busy, "框里「\(r.m.input)」 \(r.why())"); await r.end() }
  // 小窗自己念出来的：不算
  if part() { let s = Show(); await s.go(); _ = await s.r.until { s.t != nil }; s.r.m.speak.pretend(cry); s.finish(); _ = await s.r.idle(); await s.r.pass(100); ok("后半句·是小窗自己念的：不算", s.still && s.r.m.tasks.jobs.count == 1, s.story()); await s.r.end() }
  // 喊停以后、说完以前，他打字开了新的一件：后半句不混进去，那件停下等他
  if part() { let s = Show(); await s.go(); _ = await s.r.until { s.t != nil }; _ = await s.r.idle(); s.r.b.swap = { _, _, _ in reply([["do": "wait", "ms": 400], slide], done: false) }; s.r.m.input = "打字交的新事"; s.r.m.submit(); await s.r.pass(60); s.finish(); let p = await s.r.until { s.r.m.hold == .yes }
    ok("后半句·停下以后他已经打字开了别的：不混进去，新的那件停下等他", p && s.roll.up == 0 && s.roll.hits.isEmpty && s.r.m.input.contains("往回一点") && !s.r.b.asked.contains { $0.contains("往回一点") }, s.story()); await s.r.end() }
  // 排着的别的任务：不因为后半句做完了就自动开
  for late in [false, true] { guard part() else { continue }; let gate = late ? nil : DispatchSemaphore(value: 0), s = Show(slow: gate); await s.go(); s.r.m.input = "排着的第二件"; s.r.m.submit(queue: true); _ = await s.r.until { s.t != nil }; if late { _ = await s.r.idle() }; s.finish(); if let gate { _ = await s.r.until { s.r.m.lines.contains { $0.text.contains("停下后接着做") } }; gate.signal() }; let y = await s.r.until(6) { s.roll.hits.count > 0 && !s.r.m.busy }; await s.r.pass(100)
    ok("后半句·排着的别的任务（\(late ? "已经收完场" : "还没收场")）：后半句做完以后照旧等他点", y && s.good && s.r.m.tasks.held && s.r.m.tasks.queue.map(\.title) == ["排着的第二件"] && !s.r.b.asked.contains { $0.contains("排着的第二件") }, s.story()); await s.r.end() }
  // 后半句那件照样停得住，也照样能再接一句
  if part() { let s = Show(); await s.go(); _ = await s.r.until { s.t != nil }; var hit = 0; let w = s.r.w, rt = w.route; let old = s.roll.moved; s.roll.moved = { n in old(n); if n == 4 { let b = rt.begin(); rt.receive(b, "停", busy: true); DispatchQueue.main.async { s.r.mark("第二次喊停"); hit = 1; elsewhere { rt.receive(b, "停，点第一个", busy: true, final: true) } } } }
    s.r.b.swap = { n, t, _ in t.contains("owner: 点第一个") ? reply([pick(t, 0)]) : t.contains("owner: 往回一点") ? reply([back], done: false) : t.contains("owner: 往下找木屋") || !t.contains("Task from") && s.roll.up == 0 ? reply([slide], done: false) : t.contains("1 ok") && s.roll.hits.isEmpty ? reply([pick(t)]) : enough }
    s.finish(); let y = await s.r.until(6) { s.roll.hits.count > 0 && !s.r.m.busy }; await s.r.pass(60)
    ok("后半句·接着办的那件又被喊停，再接一句：只做最后说的", y && hit == 1 && s.roll.up == 1 && s.roll.hits == [Roll.name(Int(s.roll.second.suffix(2))! - 2)] && s.tasks.count == 3 && s.tasks.last == "点第一个·完成", s.story()); await s.r.end() }
  // —— 三、停顿以后另说的一句 ——
  for (ms, say, run) in [(0, "往回一点，点第二个", true), (300, "往回一点，点第二个", true), (0, "我接个电话", false)] { guard part() else { continue }; let gate = ms == 0 ? DispatchSemaphore(value: 0) : nil, s = Show(slow: gate); await s.go(); _ = await s.r.until { s.t != nil }; _ = await s.r.until { s.r.m.lines.contains { $0.text == "听到你喊停" } } /* 小窗已经知道他喊停了。比这还早的那几毫秒里另开口的，照规矩只放进输入框 */; let early = ms == 0 ? s.r.open("B") : nil /* 前一句还没定稿就又开口：收场会等他 */; s.finish("停"); if ms > 0 { await s.r.pass(UInt64(ms)) }; let b = early ?? s.r.open("B"); s.r.hear(b, say, final: true, "B"); if let gate { _ = await s.r.until(1) { s.r.m.lines.contains { $0.text.contains(say) } }; gate.signal() }; let y = await s.r.until(run ? 6 : 1) { s.roll.hits.count > 0 && !s.r.m.busy }; await s.r.pass(60); let q = s.r.b.asked.first { $0.contains("owner: " + say) } ?? ""
    ok("后半句·喊停以后\(ms == 0 ? "没收完场" : "收完场了")，另说「\(say)」：\(run ? "照做，带文字前情" : "不自动做，退回输入框")", run ? y && s.good && q.contains("Context only") : !y && s.still && s.r.m.input.contains(say), s.story()); await s.r.end() }
  // 前情只管一会儿、只用一回
  if part() { let s = Show(); await s.go(); _ = await s.r.until { s.t != nil }; s.finish("停"); _ = await s.r.idle(); VT.add(16_000); s.r.m.input = "过了一会儿的新事"; s.r.b.swap = { _, _, _ in enough }; s.r.m.submit(); _ = await s.r.idle(); let q = s.r.b.asked.last ?? ""
    ok("后半句·喊停十五秒以后的新任务：不带前情", q.contains("过了一会儿的新事") && !q.contains("Context only"), "\(q.prefix(300))"); await s.r.end() }
  if part() { let s = Show(); await s.go(); _ = await s.r.until { s.t != nil }; s.finish(); _ = await s.r.until(6) { s.roll.hits.count > 0 && !s.r.m.busy }; s.r.b.swap = { _, _, _ in enough }; s.r.m.input = "再来一件"; s.r.m.submit(); _ = await s.r.idle(); let q = s.r.b.asked.last ?? ""
    ok("后半句·前情只用一回：再下一件不带", q.contains("再来一件") && !q.contains("Context only"), "\(q.prefix(300))"); await s.r.end() }
  // 刚做完、正在收尾时喊的“停，…”：没有可停的了，后半句照接
  if part() { let r = Rig { n, t, w in t.contains("往回一点") ? enough : enough }; r.start("一件小事"); _ = await r.idle(); r.m.voice.busy = { false }; let t = r.w.route.begin(); let rt = r.w.route; elsewhere { rt.receive(t, "停", busy: false); rt.receive(t, cry, busy: false, final: true) }; let y = await r.until { r.b.asked.contains { $0.contains("往回一点，点第二个") } }; _ = await r.idle()
    ok("后半句·刚做完时喊的：没有可停的，后半句照接，还在原来的会话里", y && r.b.sessions == 1 && r.m.tasks.jobs.count == 2 && r.b.asked.last!.hasPrefix("New task from the owner: 往回一点"), "\(r.b.asked.map { $0.prefix(60) }) \(r.story())"); await r.end() }
  // —— 四、真的收音那条路：合成声音进来，喊停时不关麦，说完自己关 ——
  for keep in [true, false] { guard part() else { continue }; let s = Show(stopAt: 0), tape = Tape(), lines = Cue([cry], early: [0: "停"]), r = s.r; r.m.voice.make = { tape }; r.m.voice.transcriber = { _, got in let x = lines.make(); x.got = got; return x }; await r.m.voice.start(lang: "zh-CN", keep: keep); _ = await r.until { r.m.mic == .listening }
    await Task.detached { tape.calm(1) }.value; let once = Once(); s.roll.moved = { n in if n == 3, once.first() { DispatchQueue.main.async { r.mark("喊停") }; Thread.detachNewThread { tape.talk(1.6); DispatchQueue.main.async { r.mark("嘴停了") }; tape.calm(1.6) } } }
    await s.go(keep: false); let y = await r.until(8) { s.roll.hits.count > 0 && !r.m.busy }; await r.pass(60)
    ok("后半句·真收音（\(keep ? "连续对话" : "单次说话")）：边说边停，后半句听得全、照着做\(keep ? "" : "，说完麦就关")", y && s.roll.hits == [s.want] && s.roll.up == 1 && (keep ? r.m.mic == .listening : r.m.mic == .off), "麦 \(r.m.mic) 段 \(lines.begun)/\(lines.done) \(s.story())"); await r.end() }
  // 单次说话喊停以后一直说不完：到点关麦，不执行
  if part() { Knob.more = 200_000_000; let s = Show(stopAt: 0), tape = Tape(), lines = Cue([cry], early: [0: "停"], stuck: [0]), r = s.r; r.m.voice.make = { tape }; r.m.voice.transcriber = { _, got in let x = lines.make(); x.got = got; return x }; await r.m.voice.start(lang: "zh-CN", keep: false); _ = await r.until { r.m.mic == .listening }; await Task.detached { tape.calm(1) }.value; let once = Once(); s.roll.moved = { n in if n == 3, once.first() { DispatchQueue.main.async { r.mark("喊停") }; Thread.detachNewThread { tape.talk(1.2) } } }
    await s.go(keep: false); let y = await r.until(4) { r.at("喊停") >= 0 && r.m.mic == .off }; await r.pass(80); lines.stuck = []; await r.pass(80)
    ok("后半句·单次说话喊停以后一直没说完：到点自己关麦，不执行", y && s.still && !r.m.agent.floor.busy && !r.m.busy, "麦 \(r.m.mic) \(s.story())"); Knob.more = 10_000_000_000; await r.end() }
  await seen(); await dice(); Reflex.on = true; await reflex(); await dice()
}
// —— 五、开着看屏：喊停时看见的画面跟着后半句走，看屏照样当场关 ——
@MainActor func seen() async {
  for how in ["照常", "换了窗口", "过了 15 秒", "没开看屏", "停顿以后另说"] { guard part() else { continue }
    let t = await Stage.up(look: false, on: nil) { _, _ in enough }, r = t.r, roll = Roll(r.w), rt = r.w.route; await hearOn(r, Cue([]), Tape()); t.s.show(red); if how == "没开看屏" { r.m.agent.sight.stop() }
    var mine: VoiceRoute.Ticket?; let once = Once(); roll.moved = { n in if n == 2, once.first() { let k = rt.begin(); k.clock.start(mono()); rt.receive(k, "停", busy: true); DispatchQueue.main.async { r.mark("喊停"); mine = k } } }
    t.c.say = { [weak t] _, _ in let a = t?.c.mains.last?.text ?? ""; return a.contains("owner: 往下找木屋") ? reply([slide], done: false) : a.contains("owner: 往回一点") ? reply([back], done: false) : roll.up == 0 ? reply([slide], done: false) : roll.hits.isEmpty ? reply([pick(a)]) : enough }
    await r.pass(160); r.start("往下找木屋"); _ = await r.until { mine != nil }; let shut = !r.m.agent.sight.state.0; r.w.d.shot = { sheet }
    if how == "换了窗口" { t.same.on = false }; if how == "过了 15 秒" { VT.add(16_000) }
    if how == "停顿以后另说" { r.hear(mine, "停", final: true); _ = await r.idle(); let b = r.open("B"); b.clock.start(mono()); r.hear(b, "往回一点，点第二个", final: true, "B") } else { r.hear(mine, cry, final: true) }
    let y = await r.until(6) { roll.hits.count > 0 && !r.m.busy }, q = t.c.mains.first { $0.text.contains("owner: 往回一点") }, want = how == "照常"
    ok("后半句·看屏（\(how)）：看屏当场关；\(want ? "开口时看见的那张跟过去，标明只作参考" : "不带过往画面")，照样做对", y && shut && roll.hits == [roll.second] && roll.up == 1 && !r.m.agent.sight.state.0 && (want ? q?.all.first == "红" && q!.all.count == 2 && q!.text.contains("Never use for actions") && t.c.mains.last!.all.count < 2 : !(q?.all.contains("红") ?? true)), "\(shut) \(q?.all ?? []) \(roll.hits) \(roll.second) \(roll.up) 会话 \(t.c.mains.map { $0.text.prefix(60) }) 任务 \(r.m.tasks.jobs.map { "\($0.title)·\($0.state.rawValue)" }) 框 \(r.m.input) 状态 \(r.m.status) 麦 \(r.m.mic) \(t.story())"); await t.end() } }
// —— 六、乱来：喊停的时刻、说完的时刻、中间夹的事都随机。不管怎么排：旧的不再动，后半句最多做一次，撤过就不做，话不丢 ——
@MainActor func dice() async { var ran = 0, didIt = 0, boxed = 0, slow = 0.0, bad: [String] = []; var seed = UInt64(shard.0 + 1) &* 0x9E37_79B9_7F4A_7C15; func roll6(_ n: Int) -> Int { seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17; return Int(seed % UInt64(n)) }
  for i in 0..<25 { let at = 1 + roll6(4), wait = [0, 0, 5, 20, 60, 200][roll6(6)], extra = ["", "", "", "点停", "喊停", "Esc", "打字", "暂停", "再说一句"][roll6(9)], gap = [0, 0, 10, 60, 150][roll6(5)], s = Show(front: roll6(2) == 0, stopAt: at), r = s.r; await s.go(); guard await r.until(15, { s.t != nil }) else { bad.append("第 \(i) 局没喊上停 \(s.story())"); r.m.stop(); _ = await r.idle(); await r.end(); continue }
    if wait > 0 { await r.pass(UInt64(wait)) }; let before = roll6(2) == 0; var cancelled = false
    func also() async { let done = s.roll.up > 0 || s.roll.hits.count > 0; switch extra { case "点停": r.m.stop(); cancelled = !done || r.m.busy; case "喊停": let b = r.open("B"), rt = r.w.route; elsewhere { rt.receive(b, "停", busy: r.m.agent.running, final: true) }; cancelled = true; case "Esc": Main.brake(r.m.agent, r.w.route); cancelled = true; case "打字": r.m.input = "打字的"; r.m.submit(); case "暂停": if r.m.busy { r.m.pause(); cancelled = true }; case "再说一句": let b = r.open("B"); r.hear(b, "嗯", final: true, "B"); default: break } }
    if before { await also(); if gap > 0 { await r.pass(UInt64(gap)) }; s.finish() } else { s.finish(); if gap > 0 { await r.pass(UInt64(gap)) }; await also() }
    _ = await r.until(3) { !r.m.busy || r.m.hold == .yes }; await r.pass(60); _ = await r.until(3) { !r.m.busy || r.m.hold == .yes }; ran += 1
    func seen() -> Bool { s.roll.up > 0 || !s.roll.hits.isEmpty || r.b.asked.contains { $0.contains("owner: 往回一点") } || extra == "暂停" && s.tasks.last == "往回一点，点第二个·暂停" || r.m.input.contains("往回一点") || r.m.lines.contains { $0.text.contains("往回一点") } }; let t0 = mono(); _ = await r.until(3, seen); slow = max(slow, mono() - t0)
    let name = "第 \(i) 局 停在 \(at) 等 \(wait) 夹「\(extra)」\(before ? "前" : "后") 隔 \(gap)", acted = s.roll.up > 0 || !s.roll.hits.isEmpty, asked = r.b.asked.filter { $0.contains("owner: 往回一点") }.count
    if s.roll.downs(after: r.at("喊停")) > 0 && extra != "打字" { bad.append(name + "：旧的又滚了 " + s.story()) }
    if s.roll.up > 1 || s.roll.hits.count > 1 || asked > 1 { bad.append(name + "：后半句做了不止一次 " + s.story()) }
    if cancelled, before, acted { bad.append(name + "：撤过了还是做了 " + s.story()) }
    if !acted, asked == 0, !(extra == "暂停" && s.tasks.last == "往回一点，点第二个·暂停"), !r.m.input.contains("往回一点"), !r.m.lines.contains(where: { $0.text.contains("往回一点") }) { bad.append(name + "：话丢了 " + s.story()) }
    if extra.isEmpty, !s.good { bad.append(name + "：没夹别的却没做成 " + s.story()) }
    if r.m.agent.floor.busy { bad.append(name + "：还挡着 " + s.story()) }
    if acted { didIt += 1 } else { boxed += 1 }; await r.end() }
  for b in bad.prefix(4) { print("  ✗ \(b)") }; ok("后半句·随机 \(ran) 局（\(Reflex.on ? "本机快速通道" : "全交给 Claude")）：旧的不再动、最多做一次、撤过不做、话不丢", bad.isEmpty && ran >= 24 && didIt > 3 && boxed > 1, "违规 \(bad.count)，做了 \(didIt)，没做 \(boxed)"); print(String(format: "  话最晚过了 %.0f 毫秒才出现", slow)) }
// —— 七、本机快速通道：一听就懂的小动作不问 Claude ——
@MainActor func reflex() async {
  func same(_ a: [Reflex.Move]?, _ b: [Reflex.Move]?) -> Bool { a == b }
  if part() { typealias M = Reflex.Move
    for (s, want) in [("往回一点，点第二个", [M.back(pages: 0.3), .pick(2)]), ("往回一点。点第二个。", [.back(pages: 0.3), .pick(2)]), ("往上滚一点", [.scroll(up: true, pages: 0.3)]), ("再往下翻两页", [.scroll(up: false, pages: 2)]), ("往下翻一页吧", [.scroll(up: false, pages: 1)]), ("往下走一点", [.scroll(up: false, pages: 0.3)]), ("再往回一点", [.back(pages: 0.3)]), ("往回滚", [.back(pages: 0.3)]), ("滚回去", [.back(pages: 0.3)]), ("下半页", [.scroll(up: false, pages: 0.5)]), ("滚动往下一点", [.scroll(up: false, pages: 0.3)]), ("往回", [.back(pages: 0.3)]), ("往回滚一点点", [.back(pages: 0.15)]), ("点第3个", [.pick(3)]), ("然后点一下第十二行", [.pick(12)]), ("上一点", [.scroll(up: true, pages: 0.3)]), ("往上一点，再选第一条", [.scroll(up: true, pages: 0.3), .pick(1)]), ("滚回一点", [.back(pages: 0.3)])] { let g = Reflex.parse(s); ok("快速·认得：\(s)", same(g, want), "\(g as Any)") }
    for s in ["点第二个红色的", "往回一点，点刚才那个", "点第二集", "打开第二个", "别点第二个", "往回一点再说", "上", "下", "回", "点", "点第几个", "往下找木屋", "第二个", "上一个", "点最后一个", "点第二个和第三个", "往回一点，把它删掉", "点第零个", "上课第一个", "回一下", "上点", "下点", "往上级汇报一下", "回一下消息", "下一点雨", "点第二个文件夹", "", "选第二个，拖到第一个", "下面第二个", "下一页", "翻到上一页吧", "翻下一页", "翻页", "接着往下走", "往下走", "往下", "往上", "往下移一点", "往下挪一点", "退下吧", "拉下", "退回"] { let g = Reflex.parse(s); ok("快速·不认得就交给 Claude：\(s)", g == nil, "\(g as Any)") } }
  if part() { let a = CGRect(x: 100, y: 400, width: 700, height: 200); func col(_ y: CGFloat, _ hs: [CGFloat] = [50, 50, 50, 50, 50], x: CGFloat = 100, from: Int = 10) -> [Reflex.Line] { var t = y; return hs.enumerated().map { i, h in defer { t += h }; return .init(id: from + i, r: CGRect(x: x, y: t, width: 700, height: h)) } }
    ok("快速·第几个：整行对齐", Reflex.nth(2, col(400, [50, 50, 50, 50]), in: a) == 11); ok("快速·第几个：头一行只露一条边，不算", Reflex.nth(2, col(360), in: a) == 12); ok("快速·第几个：头一行几乎全露，算", Reflex.nth(2, col(392), in: a) == 11)
    ok("快速·第几个：头一行露一半，数不准", Reflex.nth(2, col(375), in: a) == nil); ok("快速·第几个：要的那行在底下只露一半，数不准", Reflex.nth(4, col(425), in: a) == nil && Reflex.nth(3, col(425), in: a) == 12); ok("快速·第几个：没有那么多行", Reflex.nth(9, col(400), in: a) == nil)
    ok("快速·第几个：别处还有一列（侧栏），不猜", Reflex.nth(2, col(400) + [.init(id: 1, r: CGRect(x: 0, y: 420, width: 90, height: 20))], in: a) == nil && Reflex.nth(2, [.init(id: 1, r: CGRect(x: 0, y: 400, width: 90, height: 50))] + col(450, [50, 50, 50]), in: a) == nil && Reflex.nth(2, [.init(id: 1, r: CGRect(x: 100, y: 400, width: 700, height: 50)), .init(id: 2, r: CGRect(x: 300, y: 450, width: 400, height: 50))], in: a) == nil); ok("快速·第几个：夹着矮的标题行，不猜", Reflex.nth(2, col(400, [22, 50, 50, 50]), in: a) == nil); ok("快速·第几个：行里套着行，不猜", Reflex.nth(2, col(400) + col(405, x: 100, from: 30), in: a) == nil); ok("快速·第几个：中间、最上面空着一行的地方（可能有一行没字），不猜", Reflex.nth(3, [col(400, [50, 50])[0], col(400, [50, 50])[1], .init(id: 12, r: CGRect(x: 100, y: 550, width: 700, height: 50))], in: a) == nil && Reflex.nth(2, col(450, [50, 50, 50]), in: a) == nil && Reflex.nth(2, col(410, [50, 50, 50]), in: a) == 11); ok("快速·第几个：没有能滚的地方，不猜", Reflex.nth(2, col(400), in: nil) == nil && Reflex.nth(1, [], in: a) == nil) }
  if part() { let a = CGRect(x: 100, y: 400, width: 700, height: 200); func col(_ y: CGFloat, _ h: CGFloat = 50, _ n: Int = 5) -> [Reflex.Line] { (0..<n).map { .init(id: $0, r: CGRect(x: 100, y: y + CGFloat($0) * h, width: 700, height: h)) } }
    var bad: [String] = []; for h in [18, 24, 33, 50, 72] as [CGFloat] { for y in stride(from: 330 as CGFloat, through: 420, by: 7) { for up in [true, false] { for n in [0.15, 0.3, 0.5] { let p = Reflex.snug(n, up: up, col(y, h, 9), in: a, of: 200), d = CGFloat(p) * 170, t = (y + (up ? d : -d) - 400) / h, far = abs(d - CGFloat(n) * 170); if abs(t - t.rounded()) > 0.001 || d < h * 0.29 || far > max(h * 0.501, h * 1.3 - CGFloat(n) * 170) { bad.append("高 \(h) 起 \(y) \(up) \(n)：\(d) 差 \(far) 停 \(t)") } } } } }
    ok("快速·滚一点：总停在整行上，离他说的不超过半行（太短的至少挪得出一截）", bad.isEmpty, "\(bad.prefix(4))"); ok("快速·滚一点：一整页以上、行太高、数不清几列的，照原来的滚", Reflex.snug(1, up: true, col(375), in: a, of: 200) == 1 && Reflex.snug(0.3, up: true, col(375, 120), in: a, of: 200) == 0.3 && Reflex.snug(0.3, up: true, col(375) + col(380), in: a, of: 200) == 0.3 && Reflex.snug(0.3, up: true, [], in: a, of: 200) == 0.3)
    ok("快速·第几个：看得见的地方以外，紧挨着的是同一张列表，隔开的不是", Reflex.nth(2, col(300, 50, 9), in: a) == 3 && Reflex.nth(2, col(400, 50, 4) + [.init(id: 90, r: CGRect(x: 100, y: 700, width: 700, height: 50))], in: a) == nil) }
  // 上面压着表头、工具栏：底下的行不算数
  for bar in ["表头", "工具栏", "工具栏和表头"] { guard part() else { continue }; let s = Show(); if bar != "表头" { s.roll.hide(28, toolbar: true) }; if bar != "工具栏" { s.roll.hide(24, toolbar: false) }; await s.go(); _ = await s.r.until { s.t != nil }; let old = s.r.b.asked.count; s.finish(); let y = await s.r.until(6) { s.roll.hits.count > 0 && !s.r.m.busy }; await s.r.pass(40); ok("快速·上面压着\(bar)：点中的是他看得见的第二行", y && s.roll.hits == [s.roll.second] && s.roll.up == 1 && s.r.b.asked.count == old, s.story()); await s.r.end() }
  // 主场景：旧的 3 问以后，一句都没再问 Claude
  for (at, partly, clear) in [(3, false, true), (3, true, true), (1, true, true), (2, true, true), (4, true, true), (2, true, false)] { guard part() else { continue }; let s = Show(stopAt: at); s.roll.partly = partly; if !clear { s.r.b.swap = { _, t, _ in t.contains("already did the first part") ? reply([pick(t)]) : s.roll.hits.count > 0 ? enough : reply([slide], done: false) } }; await s.go(); _ = await s.r.until { s.t != nil }; let old = s.r.b.asked.count, t0 = mono(); if !clear { s.roll.sticky = true }; s.finish(); let y = await s.r.until(6) { s.roll.hits.count > 0 && !s.r.m.busy }; await s.r.pass(40)
    let want = s.want, more = s.r.b.asked.count - old, q = s.r.b.asked.last ?? ""
    if clear { ok("快速·滚着喊停再点第二个（第 \(at) 下\(partly ? "，露一截的行也在" : "")）：本机直接做对，没问 Claude", y && s.roll.up == 1 && s.roll.hits == [want] && more == 0 && s.r.m.result?.1 == true && s.tasks.last == "往回一点，点第二个·完成" && s.roll.downs(after: s.r.at("喊停")) == 0, "应点 \(want) 多问 \(more) \(s.story())"); print(String(format: "  耗时 说完到点中 %.0f 毫秒", s.roll.hitAt - t0)) }
    else { ok("快速·停在半行上、数不准：滚完交给 Claude，告诉它滚过了，它不再滚", y && s.roll.up == 1 && s.roll.hits.count == 1 && more >= 1 && s.r.b.asked.dropFirst(old).first.map { $0.hasPrefix("Task from the owner: 往回一点，点第二个") && $0.contains("already did the first part") && $0.contains("往上滚") && $0.contains("Context only") } == true, "\(q.prefix(500)) \(s.story())") }; await s.r.end() }
  // 滚完、点以前他又说话、喊停、按停：不点
  for how in ["喊停", "点停", "开口插话", "他自己滚了"] { guard part() else { continue }; let s = Show(); await s.go(); _ = await s.r.until { s.t != nil }; let rt = s.r.w.route, m = s.r.m, once = Once(), old = s.roll.moved, got = Box(), n0 = s.r.b.asked.count; s.r.b.swap = { _, _, _ in enough }
    s.roll.moved = { n in old(n); if n == 4, once.first() { switch how { case "喊停": let b = rt.begin(); rt.receive(b, "停", busy: true, final: true); case "点停": m.agent.stop(); case "开口插话": got.t = rt.begin(); default: s.roll.nudge(0.6) } } }
    s.finish(); if how == "开口插话" { _ = await s.r.until { got.t != nil }; await s.r.pass(120); let quiet = s.roll.hits.isEmpty; s.r.hear(got.t, "不对，点红色的", final: true); _ = await s.r.idle(); let q = s.r.b.asked.dropFirst(n0).first ?? ""; ok("快速·滚完、点以前插话：说完以前不点，整件连新话交给 Claude", quiet && s.roll.hits.isEmpty && q.contains("往回一点，点第二个") && q.contains("already did the first part") && q.contains("点红色的"), "\(quiet) \(q.prefix(400)) \(s.story())") }
    else { _ = await s.r.until { s.roll.up >= 1 }; _ = await s.r.idle(); await s.r.pass(80); ok("快速·滚完、点以前\(how)：\(how == "他自己滚了" ? "照新看到的清单点第二行" : "不点")", how == "他自己滚了" ? s.roll.hits == [s.roll.second] : s.roll.hits.isEmpty && s.roll.up == 1, s.story()) }; await s.r.end() }
  // 滚完那一刻他的新话已经到了、还没拿去问：第二下不照旧稿点
  if part() { let s = Show(); await s.go(); _ = await s.r.until { s.t != nil }; let rt = s.r.w.route, once = Once(), old = s.roll.moved, n0 = s.r.b.asked.count; s.r.b.swap = { _, _, _ in enough }
    s.roll.moved = { n in old(n); if n == 4, once.first() { let b = rt.begin(); rt.receive(b, "不对，点红色的", busy: true, final: true); let g = DispatchSemaphore(value: 0); DispatchQueue.main.async { DispatchQueue.main.async { g.signal() } }; _ = g.wait(timeout: .now() + 1) } }
    s.finish(); _ = await s.r.until { s.r.b.asked.count > n0 }; _ = await s.r.idle(); let q = s.r.b.asked.dropFirst(n0).first ?? ""; ok("快速·滚完那一刻新话已经到了：第二下不照旧稿点，连新话交给 Claude", s.roll.up == 1 && s.roll.hits.isEmpty && q.contains("往回一点，点第二个") && q.contains("already did the first part") && q.contains("点红色的"), "\(q.prefix(500)) \(s.story())"); await s.r.end() }
  // 不知道刚才往哪滚：不猜
  for how in ["没滚过", "他自己滚过"] { guard part() else { continue }; let s = Show(stopAt: 0), r = s.r; r.b.swap = { n, _, _ in how == "没滚过" || n > 1 ? enough : reply([slide], done: false) }; if how == "他自己滚过" { await s.go(); _ = await r.idle(); s.roll.nudge(0.02) }; let n0 = r.b.asked.count; r.start("往回一点"); _ = await r.idle(); ok("快速·\(how)就说往回一点：不知道是哪边，交给 Claude", s.roll.up == 0 && r.b.asked.count == n0 + 1, s.story()); await r.end() }
  // 还没选好 App：头一问给了 Claude，后面就都归它，本机不半路再滚一遍
  if part() { let s = Show(stopAt: 0), r = s.r, a = r.m.agent; a.reset(); r.b.swap = { n, _, w in if n == 1 { a.pretend(Hand(.current), sheet, area); try? a.held!.read(); a.held!.known = mono(); return reply([slide], done: false) }; return enough }; r.start("往下滚一点"); let y = await r.idle(); ok("快速·还没选好 App：Claude 滚过了，本机不再滚一遍", y && s.roll.down == 1 && r.b.asked.count == 2 && !r.b.asked[1].contains("already did"), s.story()); await r.end() }
  // 点了没回话：不说成做过了，也不自己再点一次
  if part() { let s = Show(stopAt: 0), r = s.r; s.roll.deaf = true; r.b.swap = { _, _, _ in enough }; r.start("点第二个"); let y = await r.idle(), q = r.b.asked.first ?? ""; ok("快速·点了 App 没回话：照实告诉 Claude，不说成做过了，不再点", y && s.roll.hits.count == 1 && r.b.asked.count == 1 && q.contains("did not go through cleanly") && q.contains("NOT CONFIRMED") && !q.contains("already did"), "\(q.prefix(500)) \(s.story())"); await r.end() }
  // 清单里是按钮、不是行：不自己数
  if part() { let s = Show(stopAt: 0, buttons: true), r = s.r; r.b.swap = { _, _, _ in enough }; r.start("点第二个"); _ = await r.idle(); ok("快速·不是一行一行的列表：交给 Claude", s.roll.hits.isEmpty && r.b.asked.count == 1 && r.m.ask == nil, s.story()); await r.end() }
  // 本机做完以后，下一件头一回问 Claude：还是新会话的开场，菜单照给
  if part() { let s = Show(stopAt: 0), r = s.r; r.b.swap = { _, _, _ in enough }; r.start("往下滚一点"); let a = await r.idle(), n = r.b.asked.count; r.start("别的事"); _ = await r.idle(); let q = r.b.asked.last ?? ""; ok("快速·本机做完一件，下一件才头一回问 Claude：开场和菜单一样不少", a && n == 0 && s.roll.down == 1 && q.hasPrefix("Task from the owner: 别的事") && q.contains("Menus:"), "\(n) \(q.prefix(300)) \(s.story())"); await r.end() }
  // 说了一次“往回一点”还不够，再说：接着往同一边，不弹回去
  if part() { let s = Show(), r = s.r; await s.go(); _ = await r.until { s.t != nil }; let n0 = r.b.asked.count; s.finish("停，往回一点"); _ = await r.until(6) { s.roll.up == 1 && !r.m.busy }; for t in ["再往回一点", "往回滚一点"] { r.start(t); _ = await r.idle() }
    ok("快速·一连说三次往回：都往同一边，没问 Claude", s.roll.up == 3 && s.roll.downs(after: r.at("喊停")) == 0 && r.b.asked.count == n0, "\(r.b.asked.count - n0) \(s.story())"); await r.end() }
  // Claude 照着“往回”滚过以后：再说往回，本机说不清是哪边，交给它
  if part() { let s = Show(stopAt: 0), r = s.r; r.b.swap = { _, t, _ in t.contains("owner: 往回一点，点刚才那个") ? reply([back], done: false) : enough }; r.start("往下滚两页"); _ = await r.idle(); r.start("往回一点，点刚才那个"); _ = await r.idle(); let n0 = r.b.asked.count; r.start("再往回一点"); _ = await r.idle()
    ok("快速·Claude 往回滚过以后再说往回：不反着滚，交给 Claude", s.roll.down == 1 && s.roll.up == 1 && r.b.asked.count == n0 + 1, "\(r.b.asked.count - n0) \(s.story())"); await r.end() }
  // 上一件是 Claude 收的场：“第二个”是答它的，不是眼前第二行
  for (say, done, next, mine) in [("有两份：六月的和七月的，要哪个", false, "选第二个", false), ("找到两个：湖畔和山顶", true, "点第二个", false), ("还有很多，要我继续往下找吗？", true, "往下滚一点", false), ("看完了", true, "往下滚一点", true)] { guard part() else { continue }; let s = Show(stopAt: 0), r = s.r; r.b.swap = { n, _, _ in n == 1 ? "{\"steps\":[],\"done\":\(done),\"ok\":true,\"say\":\"\(say)\"}" : enough }; r.start("打开那份报告"); _ = await r.idle(); r.start(next); _ = await r.idle()
    ok("快速·Claude 刚说完「\(say)」，他说「\(next)」：\(mine ? "本机直接做" : "交给 Claude，本机不点不滚")", s.roll.hits.isEmpty && s.roll.down == (mine ? 1 : 0) && r.b.asked.count == (mine ? 1 : 2) && (mine || r.b.asked[1].hasPrefix("New task from the owner: " + next)), s.story()); await r.end() }
  // 早就到头了：不说成做完了
  if part() { let s = Show(stopAt: 0), r = s.r; r.b.swap = { _, _, _ in enough }; r.start("往上滚一点"); _ = await r.idle(); let q = r.b.asked.first ?? ""; ok("快速·早就到头了，滚不动：告诉 Claude 没动，不说成做完了", r.b.asked.count == 1 && q.contains("already at that end, nothing moved") && !q.contains("already did"), "\(q.prefix(400)) \(s.story())"); await r.end() }
  // “停，往回一点”以后“接着找”：Claude 头一回收到话，得知道找什么、停下以后又滚过
  for cut in [false, true] { guard part() else { continue }; let s = Show(), r = s.r; await s.go(); _ = await r.until { s.t != nil }; let old = s.roll.moved, once = Once(), rt = r.w.route; s.roll.moved = { n in old(n); if cut, n == 4, once.first() { let b = rt.begin(); rt.receive(b, "停", busy: true, final: true) } }
    s.finish("停，往回一点"); _ = await r.until(6) { s.roll.up == 1 }; _ = await r.idle(); await r.pass(60); r.b.swap = { _, _, _ in enough }; r.start("接着找"); _ = await r.idle(); let q = r.b.asked.last ?? ""; r.start("再来一件"); _ = await r.idle(); let z = r.b.asked.last ?? ""
    ok("快速·本机往回滚完\(cut ? "（那一下也被喊停）" : "")，再说「接着找」：前情还在，连本机滚的那下一起给，只给一回", s.roll.up == 1 && q.hasPrefix("Task from the owner: 接着找") && q.contains("往下找木屋") && q.contains("After the stop") && q.contains("往上滚") && z.contains("再来一件") && !z.contains("Context only"), "\(q.prefix(700)) \(s.story())"); await r.end() }
}

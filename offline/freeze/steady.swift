import AppKit
// 开着好几天会遇到的事：会话自己断了、攒满了、报错了，管道堵了，存档那把锁换了人，装了新 App，还有收场那几秒里他又动了一下。12-25 稳定性检查补的
@MainActor func steadies() async {
  // 照台词念的会话。over：那头断了没有；fail：这个会话每问都报错
  final class Line2: Thinker { var over = false, fail: Fail?; let b: Script; private(set) var shut = false; init(_ b: Script) { self.b = b }; func abandon() { shut = true }; func close() { shut = true }
    func ask(_ t: String, image: Data?) async throws -> String { try await ask(t, image: image) { _ in } }
    func ask(_ t: String, image: Data?, piece: @escaping (String?) -> Void) async throws -> String { if over { throw Fail("Claude 会话断了，可能需要重新登录") }; if let fail { throw fail }; return try await b.ask(t, image: image, piece: piece) } }
  func lines(_ r: Rig, _ f: ((Int, Line2) -> Void)? = nil) -> () -> [Line2] { let l = NSLock(); var all: [Line2] = []; let b = r.b; Agent.think = { _, _ in l.withLock { let x = Line2(b); all.append(x); f?(all.count, x); return x } }; return { l.withLock { all } } }

  // 一、闲着的时候会话自己断了：下一件换个新的，不白失败一次
  if part() { let r = Rig { _, _, _ in enough }; let all = lines(r); r.start("甲"); _ = await r.idle(); all().last?.over = true; r.start("乙"); let done = await r.idle()
    ok("稳·闲着时会话断了：下一件照样做成", done && r.m.result?.1 == true && all().count == 2 && all()[0].shut, "\(r.m.result as Any) 开了 \(all().count) 个"); await r.end() }
  if part() { let r = Rig { _, _, _ in enough }; let all = lines(r); r.start("甲"); _ = await r.idle(); all().last?.over = true; r.m.agent.warm(); ok("稳·唤出小窗时就把断了的换掉", all().count == 2 && all()[0].shut && !all()[1].shut, "开了 \(all().count) 个"); await r.end() }
  // 二、它自己报错收场的（比如“太长了”）：换会话，下一件不再跟着失败
  if part() { let r = Rig { _, _, _ in enough }; let all = lines(r) { n, x in if n == 1 { x.fail = Fail("Prompt is too long", "claude_error") } }; r.start("甲"); _ = await r.idle(); let one = r.m.result?.1; r.start("乙"); let done = await r.idle()
    ok("稳·会话报错以后换新的，下一件做成", done && one == false && r.m.result?.1 == true && all().count == 2, "\(one as Any) \(r.m.result as Any) 开了 \(all().count) 个"); await r.end() }
  if part() { var w: Wire!; w = Wire { _ in w.feed(Data("{\"type\":\"result\",\"is_error\":true,\"result\":\"Prompt is too long\"}\n".utf8)) }; var c = ""; do { _ = try await w.ask(Data("x\n".utf8)) { _ in } } catch let e as Fail { c = e.code } catch {}; ok("稳·报错收场认得出是会话报的", c == "claude_error" && !w.over, c) }
  if part() { let r = Rig { _, _, _ in enough }; _ = lines(r) { n, x in if n == 1 { x.fail = Fail("Overloaded", "claude_error") } }; r.start("把三行改成蓝色"); _ = await r.idle(); r.start("再试一次"); _ = await r.idle(); let q = r.b.asked.first ?? ""
    ok("稳·报错换了会话，他说“再试一次”：知道前一件是什么、没做成", q.contains("再试一次") && q.contains("把三行改成蓝色") && q.contains("not done"), "\(q.prefix(500))"); await r.end() }
  if part() { let r = Rig { n, _, w in n == 2 ? reply([["do": "press", "id": w.id("取消")]], done: false) : enough }, m = r.m; whenPressed(r.w) { onMain { m.stop() } }; r.start("先做完的那件"); _ = await r.idle(); r.start("被停的那件"); _ = await r.idle(); let cut = m.result?.1; VT.add(16_000); r.start("再试一次"); _ = await r.idle(); let q = r.b.asked.last ?? ""
    let a = q.range(of: "\"先做完的那件\" -> done"), b = q.range(of: "\"被停的那件\" -> stopped partway, not finished"); ok("稳·停下一件、过了一会儿说“再试一次”：知道最近那件是被停的，没做完", cut == false && q.contains("再试一次") && a != nil && b != nil && a!.lowerBound < b!.lowerBound, "\(cut as Any) \(q.prefix(700))"); await r.end() }
  if part() { let r = Rig { n, _, w in n == 2 ? reply([["do": "press", "id": w.id("取消")]], done: false) : enough }, m = r.m; whenPressed(r.w) { onMain { m.stop() } }; r.start("先做完的那件"); _ = await r.idle(); r.start("被停的那件"); _ = await r.idle(); r.start("再试一次"); _ = await r.idle(); let q = r.b.asked.last ?? ""
    ok("稳·刚停下就说“再试一次”：被停的那件只说一遍", q.components(separatedBy: "被停的那件").count == 2 && q.contains("Context only") && q.contains("\"先做完的那件\" -> done"), "\(q.prefix(900))"); await r.end() }
  // 三、攒满了：两件之间换新的，前面的结论带过去；它正等他回答的时候不换
  if part() { let full = Agent.full; Agent.full = 50; defer { Agent.full = full }; let r = Rig { n, _, _ in "{\"steps\":[],\"done\":true,\"ok\":true,\"say\":\"结论\(n)\"}" }; let all = lines(r); r.start("第一件事"); _ = await r.idle(); r.start("第二件事"); let done = await r.idle(); let two = r.b.asked.last ?? ""
    ok("稳·会话攒满就换，结论带过去", done && all().count >= 2 && all()[0].shut && r.m.result?.1 == true && two.contains("第一件事") && two.contains("结论1") && two.contains("earlier tasks in this window"), "开了 \(all().count) 个 \(two.prefix(500))"); await r.end() }
  if part() { let full = Agent.full; Agent.full = 50; defer { Agent.full = full }; let r = Rig { n, _, _ in "{\"steps\":[],\"done\":true,\"ok\":true,\"say\":\"\(n == 1 ? "要红的还是蓝的？" : "好了")\"}" }; let all = lines(r); r.start("第一件事"); _ = await r.idle(); let n = all().count; r.start("红的"); _ = await r.idle()
    ok("稳·它正等他回答：先不换", n == 1 && !(r.b.asked.last ?? "").contains("earlier tasks in this window"), "开了 \(n) 个 \(r.b.asked.last?.prefix(300) ?? "")"); await r.end() }
  if part() { let r = Rig { _, _, _ in enough }; let all = lines(r); for i in 0..<6 { r.start("第 \(i) 件"); _ = await r.idle() }; ok("稳·没攒满就一直用同一个", all().count == 1, "开了 \(all().count) 个"); await r.end() }

  // 四、管道堵住：写不出去也不能把“60 秒没有回答”和喊停一起堵死
  if part() { let hold = DispatchSemaphore(value: 0); let w = Wire(patience: 0.2) { _ in hold.wait() }; let got = Take2(); Task.detached { do { _ = try await w.ask(Data("x\n".utf8)) { _ in }; got.put("答了") } catch { got.put((error as? Fail)?.msg ?? "\(error)") } }
    let s = await got.wait(3); for _ in 0..<4 { hold.signal() }; ok("稳·那头不读，写堵住了：到点照样说没有回答", s.contains("60 秒没有回答"), s) }
  if part() { let hold = DispatchSemaphore(value: 0); let w = Wire { _ in hold.wait() }; let got = Take2(); Task.detached { do { _ = try await w.ask(Data("x\n".utf8)) { _ in }; got.put("答了") } catch { got.put(error is CancellationError ? "停了" : "\(error)") } }; try? await Task.sleep(nanoseconds: 50_000_000); w.cut(CancellationError())
    let s = await got.wait(3), o = w.over; for _ in 0..<4 { hold.signal() }; ok("稳·写堵住的时候喊停：当场不等了", s == "停了" && o, s) }

  // 五、任务存档
  let dir = URL(fileURLWithPath: CommandLine.arguments[1]), fm = FileManager.default
  func saved(_ d: URL) -> [String] { ((try? JSONSerialization.jsonObject(with: Data(contentsOf: d.appendingPathComponent("tasks.json")))) as? [String: Any])?["jobs"].flatMap { $0 as? [[String: Any]] }?.compactMap { $0["title"] as? String } ?? [] }
  if part() { let d = dir.appendingPathComponent("档一"), t = Tasks(d); _ = t.add("甲"); let tmp = d.appendingPathComponent(".tasks.tmp"); try! fm.createDirectory(at: tmp.appendingPathComponent("x"), withIntermediateDirectories: true); _ = t.add("乙"); let bad = t.trouble; try! fm.moveItem(at: tmp, to: d.appendingPathComponent("挪开")); _ = t.add("丙")
    ok("稳·存档写不进去过，后来写成了：提醒撤掉", bad != nil && t.trouble == nil && saved(d) == ["甲", "乙", "丙"], "\(bad as Any) \(t.trouble as Any) \(saved(d))") }
  if part() { let d = dir.appendingPathComponent("档二"); var a: Tasks? = Tasks(d); _ = a!.add("先开的"); let b = Tasks(d), warned = b.trouble; let j = b.add("后开的"); let one = saved(d); a = nil; b.set(j.id, .done); let two = saved(d)
    ok("稳·先开的那份退出以后，后开的接着存档", warned != nil && one == ["先开的"] && two == ["先开的", "后开的"] && b.trouble == nil && b.held, "\(warned as Any) \(one) \(two) \(b.trouble as Any) 等点 \(b.held)") }

  if part() { let d = dir.appendingPathComponent("档三"); var a: Tasks? = Tasks(d); _ = a!.add("他排着的"); let b = Tasks(d); a = nil; let j = b.add("新交的"); let held = b.held, all = b.queue.map(\.title); b.set(j.id, .running); b.set(j.id, .done); let then = b.next
    ok("稳·接手的时候手上正交着新的：别人排着的等他点，不顺着做掉", held && b.held && then == nil && all.contains("他排着的") && saved(d).contains("他排着的"), "\(held) \(all) \(then as Any)"); b.hold(false); ok("稳·他点了开始才轮到它", b.next?.title == "他排着的", "\(b.next as Any)") }
  if part() { let d = dir.appendingPathComponent("档四"); var a: Tasks? = Tasks(d); let x = a!.add("做完的"); a!.set(x.id, .done); let b = Tasks(d); a = nil; b.forget(); ok("稳·接手以后点“删除所有操作记录”：盘上那份也删干净", saved(d) == [] && b.jobs.isEmpty, "\(saved(d)) \(b.jobs.map(\.title))") }

  // 六、开着小窗的时候装了新 App
  if part() { let app = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Applications/新装的那个.app"); _ = Apps.find("新装的那个"); try? fm.createDirectory(at: app, withIntermediateDirectories: true); let soon = Apps.find("新装的那个"); VT.add(11_000); let later = Apps.find("新装的那个")
    ok("稳·开着的时候新装的 App 也找得到", soon == nil && later?.lastPathComponent == "新装的那个.app", "\(soon as Any) \(later as Any)") }

  // 七、收场那几秒
  let far = { (w: World) in reply([["do": "press", "id": w.id("画布")]], done: false) } // 这个按钮只能用真鼠标点，会把 App 拿到最前面
  // 真鼠标点过那一下以后，他的手一直没停：时钟怎么快进都不算停手，机器再忙也不会漏出一个空当
  func hands(_ r: Rig) -> () async -> Void { let rein = r.m.agent.reins, was = (Reins.patience, Reins.gap), alive = Alive(), w = r.w; Reins.patience = 1e12; let t = Task.detached { while !alive.over { if w.d.front == me, w.n(.leftMouseUp) > 0 { Reins.gap = 1e11; rein.human(.pointer, "mouse") }; try? await Task.sleep(nanoseconds: 2_000_000) } }; return { alive.over = true; _ = await t.value; (Reins.patience, Reins.gap) = was } }
  let three3 = "{\"steps\":[],\"done\":true,\"ok\":true,\"say\":\"三点\"}"
  if part() { let r = Rig(front: false) { n, _, w in n == 1 ? far(w) : three3 }; r.yes(); let off = hands(r)
    r.start("现在几点？"); let early = await r.until(4) { r.m.busy && r.m.result?.0 == "三点" }; let away = r.w.d.front == me; r.m.stop(); let done = await r.idle(); await off()
    ok("稳·等他停手送他回去的时候：答案先给他；这时点停，不把问过的话又放回来", early && away && done && r.m.input.isEmpty && r.m.result?.0 == "三点" && r.m.tasks.recent.first?.state == .done, "早 \(early) 在前 \(away) 「\(r.m.input)」 \(r.why())"); await r.end() }
  if part() { let r = Rig(front: false) { n, _, w in n == 1 ? far(w) : three3 }; r.yes(); r.start("现在几点？"); let done = await r.idle(); ok("稳·没人动：答案照给，送回原来的窗口", done && r.m.result?.0 == "三点" && r.w.d.front == 77 && r.m.input.isEmpty, "\(r.w.d.front) \(r.why())"); await r.end() }
  if part() { let r = Rig(front: false) { n, _, w in n == 1 ? far(w) : three3 }; let all = lines(r); r.yes(); r.m.agent.pretendAllowed("许过的"); let off = hands(r)
    r.start("现在几点？"); let early = await r.until(4) { r.m.busy && r.m.result?.0 == "三点" }; let n = r.m.agent.granted; let t = r.open("停"); r.hear(t, "停", final: true); let done = await r.idle(); await off()
    ok("稳·答案念着的时候说“停”：不念了，会话和许可还在", early && done && all().last?.shut == false && r.m.agent.granted == n && n > 0 && r.m.result?.0 == "三点", "早 \(early) 收了 \(all().map(\.shut)) 许可 \(n)→\(r.m.agent.granted) \(r.why())"); await r.end() }
  // 八、他切走了，又说“给我看看”：再拿上来
  if part() { let r = Rig { n, _, w in n == 1 ? reply([["do": "press", "id": w.id("取消")]], done: false) : enough }; let w = r.w, a = r.m.agent; whenPressed(w) { w.d.front = 77; w.d.up(77); a.interject("放到前面给我看看") }; r.start("点一下"); let done = await r.idle()
    ok("稳·他切走以后又说给我看看：再放上来", done && r.w.d.front == me, "\(r.w.d.front) \(r.why())"); await r.end() }
  // 九、没能放到最前面：结果里说清楚
  if part() { let r = Rig(front: false) { _, _, _ in enough }; r.m.agent.reins.sees = { false }; r.start("打开给我看"); let done = await r.idle(); ok("稳·没能放到最前面：结果里照实说", done && r.m.result?.1 == true && r.m.result?.0.contains("没能放到最前面") == true && r.w.d.front == 77, r.why()); r.m.agent.reins.sees = { true }; await r.end() }
  // 十、喊停那句的后半句做完，照样送他回最开始那儿
  if part() { let w = World(front: false); let b = Script(w) { n, _, w in if n == 1 { return far(w) }; if n == 2 { w.agent.stop() }; return enough }; Agent.think = { _, _ in Fresh(b) }; w.agent.arm(); let a = await w.agent.run("现在几点？", front: nil); let mid = w.d.front; w.agent.arm(); let z = await w.agent.run("再看一眼几点？", front: nil, follow: true)
    ok("稳·后半句做完也送他回原来的窗口", a.cut && mid == me && z.ok && w.d.front == 77, "\(a) \(mid) \(z) \(w.d.front)"); w.bye() }
  if part() { let w = World(front: false); let b = Script(w) { n, _, w in if n == 1 { return far(w) }; if n == 2 { w.agent.stop() }; return enough }; Agent.think = { _, _ in Fresh(b) }; w.agent.arm(); let a = await w.agent.run("现在几点？", front: nil); let mid = w.d.front; w.agent.arm(); let z = await w.agent.run("往回一点", front: nil, follow: true)
    ok("稳·后半句是“往回一点”：留在这扇窗，不把他送走", a.cut && mid == me && w.d.front == me, "\(a) \(mid) \(z) \(w.d.front)"); w.bye() }
  if part() { let w = World(front: false); let b = Script(w) { n, _, w in if n == 1 { return far(w) }; if n == 2 { w.agent.stop() }; if n == 3 { w.d.front = 88; Home.shared.leaving(88, nil, to: me) { _ in false }; w.d.raise(me) }; return enough }; Agent.think = { _, _ in Fresh(b) }; w.agent.arm(); let a = await w.agent.run("现在几点？", front: nil); w.agent.arm(); let z = await w.agent.run("往回一点", front: nil, follow: true) /* 不能说“给我看看”：那样本来就不送，测不到这一处 */
    ok("稳·后半句是要看的，中途又换了个 App：不把他送到中间那个去", a.cut && b.asked.count >= 3 && w.d.front == me, "\(a) \(z) \(w.d.front)"); w.bye() }
  func keyed(_ w: World, _ p: pid_t) { let was = Reins.front; Reins.front = { p }; w.agent.reins.human(.keyboard, "key"); Reins.front = was }
  // 等 App 打开的那几秒：它自己跳到最前面，做完照样送他回去；他自己点开的、去了别处的，不动
  for (what, back, act) in [("他什么也没碰", 77, { _ in }), ("他在原来的窗口里点了一下、按了回车", 77, { w in w.agent.reins.human(.all, "mouse down", at: CGPoint(x: 1200, y: 600)); keyed(w, 77); Front.shared.hinted(); VT.add(1200) }),
    ("他点了 Dock 上的图标", me, { w in w.agent.reins.human(.all, "mouse down", at: CGPoint(x: 60, y: 1000)); Front.shared.hinted(); VT.add(1200) }), ("他去了第三个 App 里打字", me, { w in keyed(w, 88); VT.add(1200) }), ("他自己切过去的", me, { _ in Front.shared.hinted(); VT.add(20) }),
    ("他 ⌘Tab 去了第三个 App，只看不动", me, { w in keyed(w, 77); Front.shared.hinted(); Front.shared.came(88, his: true); VT.add(1200) }), ("他 ⌘Tab 去别处看了一眼又回来了", 77, { w in keyed(w, 77); Front.shared.came(88, his: true); VT.add(900); keyed(w, 88); Front.shared.hinted(); Front.shared.came(77, his: true); VT.add(1200) }), ("问不出他点的是谁", me, { w in w.d.mute = true; w.agent.reins.human(.all, "mouse down", at: CGPoint(x: 1200, y: 600)); VT.add(1200) }),
    ("只有打开以前答“这次允许”点过一下", 77, { _ in }), ("它跳出来他就点了进去", me, { _ in }), ("它跳出来盖到光标底下，他手上的滚轮还没停", 77, { _ in }), ("打开以前点过“这次允许”，它跳出来以后他又按了回车", 77, { _ in })] as [(String, pid_t, (World) -> Void)] where part() {
    let w = World(front: false); fakeID = "com.example.fake"; fakeOpened = { [unowned w] in VT.add(50); act(w); w.d.raise(me); Front.shared.came(me, his: what.hasPrefix("他自己") || what.contains("打开以前")); if what.hasPrefix("它跳出来他就") { VT.add(5); w.agent.reins.human(.all, "mouse down", at: CGPoint(x: 450, y: 500)); VT.add(5) }; if what.hasPrefix("它跳出来盖到") { VT.add(5); w.agent.reins.human(.all, "scroll", at: CGPoint(x: 450, y: 500)); VT.add(5) }; if what.hasPrefix("打开以前") { VT.add(5); Front.shared.hinted() } }; if what.contains("打开以前") { Front.shared.hinted() }; let b = Script(w) { n, _, _ in n == 1 ? reply([["do": "open_url", "url": "https://example.com/"]], done: false) : three3 }; Agent.think = { _, _ in b }; w.agent.arm(); let j = Task { await w.agent.run("现在几点？", front: nil) }; let t = Task.detached { for _ in 0..<400 { try? await Task.sleep(nanoseconds: 5_000_000); VT.add(100) } }; let z = await j.value; t.cancel(); fakeOpened = nil; fakeID = nil
    ok("稳·等 App 打开时\(what)：\(back == 77 ? "做完送他回去" : "留在那儿")", z.ok && b.asked.count == 2 && w.d.front == back, "\(z) 问了 \(b.asked.count) 次 在 \(w.d.front) \(b.asked.last?.prefix(260) ?? "")"); w.bye() }
  // 十一、干着活点“结束会话”：收完场再清，不抢着清
  if part() { let r = Rig { n, _, w in n == 1 ? reply(three(w)) : enough }; let all = lines(r), m = r.m; whenPressed(r.w) { onMain { m.endSession() } }; r.start("甲"); let done = await r.idle(); await r.pass(20); let gone = !r.m.agent.session && r.m.agent.granted == 0 && all().allSatisfy(\.shut); r.start("乙"); let next = await r.idle()
    ok("稳·干着活结束会话：清干净，下一件照常", done && gone && next && r.m.result?.1 == true, "\(gone) \(r.why())"); await r.end() }

  // 十二、清空只能逐字打的框
  for works in [true, false] where part() { let w = World(front: true); w.hook = { [unowned w] e, _ in if e.t == .keyDown, e.key == 51, works { Tree.at(w.stubborn)!.a["AXValue"] = "" } }; let b = Script(w) { n, _, w in n == 1 ? reply([["do": "type", "id": w.id("说明"), "text": ""]], done: false) : enough }; Agent.think = { _, _ in b }; w.agent.arm(); _ = await w.agent.run("清空说明", front: nil); let told = b.asked.last ?? ""
    ok("稳·清空网页输入框：\(works ? "真的删掉" : "没删掉就照实说")", works ? w.text(w.stubborn) == "" && told.contains("1 ok") : told.contains("没清空") && !told.contains("1 ok"), "「\(w.text(w.stubborn))」 \(told.prefix(300)) \(w.evs.filter { $0.t == .keyDown }.map(\.key))"); w.bye() }
  if part() { let w = World(front: true); w.hook = { [unowned w] e, _ in if e.t == .keyDown, e.key != 51 { (Tree.l.withLock { Tree.all[me] })!.a["AXFocusedUIElement"] = w.btn } }; let b = Script(w) { n, _, w in n == 1 ? reply([["do": "type", "id": w.id("说明"), "text": ""]], done: false) : enough }; Agent.think = { _, _ in b }; w.agent.arm(); _ = await w.agent.run("清空说明", front: nil); let told = b.asked.last ?? "", ks = w.evs.filter { $0.t == .keyDown }.map(\.key)
    ok("稳·清空的时候焦点跑了：不按删除", !ks.isEmpty && !ks.contains(51) && !told.contains("1 ok"), "\(ks) \(told.prefix(300))"); w.bye() }
  if part() { let w = World(front: true); let b = Script(w) { n, _, w in n == 1 ? reply([["do": "type", "id": w.id("说明")]], done: false) : enough }; Agent.think = { _, _ in b }; w.agent.arm(); _ = await w.agent.run("填说明", front: nil); let told = b.asked.last ?? ""
    ok("稳·漏写了要打什么：不当成清空", w.text(w.stubborn) == "旧字" && w.n(.keyDown) == 0 && told.contains("没写要打什么"), "「\(w.text(w.stubborn))」 \(told.prefix(300))"); w.bye() }
  // 十三、几千行的表格里找能滚的地方：不一格一格问
  func area2(_ w: World) -> (Bool, Int) { Seam.start(-1, nil); let a = w.hand.mainArea(w.win); return (a != nil, Seam.names.count) }
  if part() { let w = World(front: true), scr = (Tree.at(w.win)!.a["AXChildren"] as! [AXUIElement]).last!; let table = Tree.make("AXTable", [:], kids: (0..<3000).map { _ in Tree.make("AXRow") }); Tree.at(w.win)!.a["AXChildren"] = [table, scr] /* 表格就放在窗口里，外面没有滚动区包着：网页和 Electron 做的 App 多是这样 */; let (hit, n) = area2(w); ok("稳·几千行的表格：找滚动区只问几十次", hit && n < 200, "问了 \(n) 次"); w.bye() }
  // 侧栏在外层、正文埋得深：铺得再开也要找全，挑大的那块。App 卡住没找完就交空的，不拿侧栏顶替，也不转去借真鼠标
  func deep() -> (World, AXUIElement, AXUIElement) { let w = World(front: true), side = Tree.make("AXScrollArea", axv(CGRect(x: 100, y: 100, width: 80, height: 300))), main = Tree.make("AXScrollArea", axv(CGRect(x: 180, y: 100, width: 600, height: 500))); var x = Tree.make("AXGroup", [:], kids: [main] + (0..<2000).map { _ in Tree.make("AXGroup") }); for _ in 0..<5 { x = Tree.make("AXGroup", [:], kids: [x]) }; Tree.at(w.win)!.a["AXChildren"] = [side, x]; return (w, side, main) }
  if part() { let (w, side, main) = deep(); let a = w.hand.mainArea(w.win); Seam.start(12) { _ in VT.add(9_000) }; let b = w.hand.mainArea(w.win), late = w.hand.skimmed; Seam.start(12) { _ in VT.add(9_000) }; var why = ""; do { try await w.hand.scroll("down", pages: 1) } catch { why = (error as? Fail)?.msg ?? "\(error)" }; Seam.start(-1, nil)
    ok("稳·找滚动区：铺得很开也找全；App 卡住没找完，不拿侧栏顶替", a.map { CFEqual($0, main) } == true && b == nil && late && why.contains("回得太慢") && w.n(.scrollWheel) == 0, "\(a.map { CFEqual($0, side) } as Any) \(b == nil) \(late) \(why)"); w.bye() }
  if part() { let w = World(front: true); w.agent.stop(); let (_, n) = area2(w); ok("稳·已经喊停：不再往下找", n < 10, "问了 \(n) 次"); w.bye() }

  if part() { let (w, _, main) = deep(); Tree.at(main)!.dead = 1500; Tree.at(main)!.deadOn = "AXPosition"; let a = w.hand.mainArea(w.win); ok("稳·找滚动区：都找到了，比大小的时候才卡住：也不拿侧栏顶替", a == nil && w.hand.skimmed, "\(a == nil) \(w.hand.skimmed)"); w.bye() }
  // 一大层都是空的，或者正文里头还有几千样：停得下来，也问得完
  func flat() -> World { let w = World(front: true); Tree.at(w.win)!.a["AXChildren"] = (0..<3000).map { _ in Tree.make("AXGroup") }; return w }
  if part() { let w = flat(); Seam.start(3500) { _ in w.agent.stop() }; let a = w.hand.mainArea(w.win), n = Seam.names.count, s = w.hand.skimmed; Seam.start(-1, nil); w.bye(); let v = flat(); Seam.start(3500) { _ in VT.add(9_000) }; let b = v.hand.mainArea(v.win), m = Seam.names.count, late = v.hand.skimmed; Seam.start(-1, nil)
    ok("稳·找滚动区：一整层都是空的，找到一半喊停、超时，当场不问了", a == nil && !s && n < 3520 && b == nil && late && m < 3520, "停 \(n) \(s) 超时 \(m) \(late)"); v.bye() }
  if part() { let (w, _, main) = deep(); Tree.at(main)!.a["AXChildren"] = (0..<5000).map { _ in Tree.make("AXGroup", [:], kids: [Tree.make("AXStaticText")]) }; Seam.start(-1, nil); let a = w.hand.mainArea(w.win), n = Seam.names.count; ok("稳·找滚动区：找到正文就行，不钻进去数里头的几千样", a.map { CFEqual($0, main) } == true && n < 4200, "问了 \(n) 次"); w.bye() }
  for (ms, blank) in [(1500.0, true), (0.0, false)] where part() { let (w, side, _) = deep(); let kid = (Tree.at(w.win)!.a["AXChildren"] as! [AXUIElement])[1]; let stuck = (Tree.at(kid)!.a["AXChildren"] as! [AXUIElement])[0]; Tree.at(stuck)!.dead = ms; let a = w.hand.mainArea(w.win)
    ok("稳·找滚动区：正文那一支\(blank ? "等满了也没答上来，交空的，不拿侧栏顶替" : "当场说问不了，当它没有，照旧找别的")", blank ? a == nil && w.hand.skimmed : a.map { CFEqual($0, side) } == true && !w.hand.skimmed, "\(a == nil) \(w.hand.skimmed)"); w.bye() }

  // 十三之二、点了继续，“接着做了”的通知还在路上，这时他那句话没能算进来又停了一次：晚到的通知不能把按钮盖回“暂停”，不然他点继续没人理，一直停着（12-25 全量叠加里撞见一次）
  if part() { let r = Rig { n, _, w in n == 1 ? reply(three(w)) : enough }, a = r.m.agent, old = a.holding, go = DispatchSemaphore(value: 0), seen = DispatchSemaphore(value: 0); let l = NSLock(); var off = 0, on = 0
    a.holding = { b in if b { let k = l.withLock { on += 1; return on }; if k == 2 { seen.signal(); _ = go.wait(timeout: .now() + 3) } } else if l.withLock({ off += 1; return off }) == 1 { a.speechLost(heard: true) }; old(b) }
    whenPressed(r.w) { onMain { r.m.pause() } }; r.start(); let p = await r.until { r.m.hold == .yes }; r.m.resume(); let q = await r.until { r.m.lines.contains { $0.text.contains("没能算进来") } }; elsewhere { _ = seen.wait(timeout: .now() + 2) }; await r.pass(30); let shown = r.m.hold; r.m.resume(); go.signal(); let done = await r.idle(4)
    ok("稳·刚点继续又停下：按钮不能变回「暂停」，再点继续就接着做", p && q && shown != .no && done && r.m.result?.1 == true, "\(p) \(q) 按钮 \(shown) 做完 \(done) \(r.m.hold) \(r.m.status)"); if !done { r.m.stop(); _ = await r.idle(1) }; await r.end() }
  // 十四、给 Claude Code 的接口
  if part() { let c = Controller(), h = c.hook(.current); func go() -> Bool { do { try h.beforeInput(); return true } catch { return !(error is CancellationError) } }; c.reins.resume(); try? c.reins.begin(nil); let before = go(); c.halt(latch: false); ok("稳·接口·两下写字之间按了停：后一下不写", before && !go(), "\(before)") }
  for (what, mine) in [("他在原来的窗口里忙他的", false), ("他点了 Dock 上的图标", true)] where part() { let app = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Applications/接口开的那个.app"); let box = app.appendingPathComponent("Contents"); try? fm.createDirectory(at: box, withIntermediateDirectories: true); try? PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.example.opened", "CFBundlePackageType": "APPL"], format: .xml, options: 0).write(to: box.appendingPathComponent("Info.plist")); VT.add(11_000)
    let w = World(front: false), c = Controller(); c.confirm = { _, _, _ in 0 }; c.reins.sees = { true }; c.reins.resume(); fakeID = "com.example.opened"; fakeOpened = { [unowned w, unowned c] in VT.add(50); let was = Reins.front; Reins.front = { 77 }; c.reins.human(.all, "mouse down", at: mine ? CGPoint(x: 60, y: 1000) : CGPoint(x: 1200, y: 600)); Reins.front = was; Front.shared.hinted(); VT.add(1200); w.d.raise(me); Front.shared.came(me, his: false) }
    var why = ""; Home.shared.forget(); do { _ = try await c.openApp("接口开的那个"); let up = w.d.front == me; VT.add(5_000); let o = try c.finish(); why = "\(up) \(o)" } catch { why = "\(error)" }; fakeOpened = nil; fakeID = nil
    ok("稳·接口·等 App 打开时\(what)：\(mine ? "留在那儿" : "做完送他回去")", why.hasPrefix("true") && w.d.front == (mine ? me : 77), "\(why) 在 \(w.d.front)"); w.bye() }
  if part() { func key(_ s: String) -> String { do { try Controller.check(["do": "key", "keys": s], framed: true, last: true); return "ok" } catch { return (error as? Err)?.code ?? "?" } }; let ks = ["cmd++", "乱写", "cmd+s", "return", "down"], got = ks.map(key); ok("稳·接口·按键写错：整批开工前就拦下", got == ["bad_args", "bad_args", "ok", "ok", "ok"], "\(got)") }
  if part() { let half = NSString(characters: [0x6807, 0xD83D], length: 2) as String; let after: [String: Any] = ["window": half, "n": Double.infinity]; let o = MCPServer.text(["status": "completed", "steps": [["i": 1, "ok": true]], "after": after]); let s = ((o["content"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
    ok("稳·接口·标题里剩半个表情：做过什么照样说", s.contains("completed") && s.contains("steps") && s.contains("标") && !s.contains("rejected"), s) }
  if part() { let f = CGRect(x: 0, y: 25, width: 1000, height: 800), g = CGRect(x: 300, y: 80, width: 900, height: 700); func w(_ xs: [(CGRect, String, Bool)], _ t: String, web: Bool = true) -> String { do { return try Controller.which(xs.map { (r: $0.0, title: $0.1, on: $0.2) }, f, t, web: web).map { "\($0)" } ?? "没有" } catch { return (error as? Err)?.code ?? "?" } }
    var got: [String] = []; got.append(w([(g, "乙", true), (f, "甲", true)], "甲 - Google Chrome")); got.append(w([(f, "乙", true), (f, "甲", true)], "甲 - Google Chrome - 我")); got.append(w([(f, "乙", true), (f, "丙", true)], "甲")); got.append(w([(f, "乙", true), (f, "丙", true)], "甲", web: false))
    got.append(w([(f, "GitHub", true), (f, "GitHub - 仓库", true)], "GitHub - 仓库 - Google Chrome")); got.append(w([(f, "收件箱", true), (f, "收件箱", true)], "收件箱"))
    got.append(w([(f, "", false), (f, "", true)], "甲")); got.append(w([(f, "甲", false), (f, "甲", true)], "甲")); got.append(w([(g, "甲", true)], "甲")); got.append(w([], "甲"))
    ok("稳·接口·两扇浏览器窗口叠在一起：按标题分，分不清就不截", got == ["1", "1", "no_window", "0", "1", "no_window", "1", "1", "没有", "没有"], "\(got)") }
  if part() { let f = CGRect(x: 0, y: 25, width: 1000, height: 800), g = f.offsetBy(dx: 22, dy: 22); func w(_ r: CGRect, _ t: String, web: Bool = true, strict: Bool = true) -> Bool { ((try? Controller.which([(r: r, title: t, on: true)], f, "甲 - Google Chrome", web: web, strict: strict)) ?? nil) != nil }
    let got = [w(f, "甲"), w(g, "甲"), w(f, "乙"), w(f, ""), w(f, "乙", web: false), w(g, "乙", strict: false)]; ok("稳·接口·整屏截图：选定的那扇在别的桌面上，不拿眼前这扇顶替", got == [true, false, false, true, true, true], "\(got)") }
  if part() { let a = CGRect(x: 700, y: 40, width: 360, height: 60), b = CGRect(x: 700, y: 104, width: 360, height: 160); let one = MCPServer.clear(a, [], bottom: 900), two = MCPServer.clear(a, [a], bottom: 900), three = MCPServer.clear(a, [b, a], bottom: 900), full = MCPServer.clear(a, [CGRect(x: 700, y: 0, width: 360, height: 880)], bottom: 900)
    ok("稳·接口·几个会话的小条错开，不叠在一起", one == a && !two.intersects(a) && !three.intersects(a) && !three.intersects(b) && full == a, "\(one) \(two) \(three) \(full)") }
  if part() { let s = CGRect(x: 0, y: 900, width: 1920, height: 1055) /* 外接屏在主屏上方，左下角为原点 */, top = 900.0, w = CGRect(x: 1544, y: top - s.maxY + 12, width: 360, height: 60), c = MCPServer.column(w, s, top: top); ok("稳·接口·副屏在主屏上方：那块屏上别人的小条也看得见", c.intersects(w) && c.minY == -1055 && c.height == 1055, "\(w) \(c)") }
}
final class Take2: @unchecked Sendable { private let l = NSLock(); private var v = ""; func put(_ s: String) { l.withLock { if v.isEmpty { v = s } } }; var s: String { l.withLock { v } }
  func wait(_ t: Double) async -> String { let e = Date().addingTimeInterval(t); while s.isEmpty, Date() < e { try? await Task.sleep(nanoseconds: 2_000_000) }; return s } }
final class Alive: @unchecked Sendable { private let l = NSLock(); private var v = false; var over: Bool { get { l.withLock { v } } set { l.withLock { v = newValue } } } }

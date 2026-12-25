// 自检：接管。他挪鼠标、敲键盘、点拖滚，各打断谁；断了以后松了什么、做到哪儿、还许不许接着做。
// “他动了”全是模拟的，鼠标键盘事件全交给假接收器：不真发、不抢前台、不开窗口。真人的手还没验过，别把这里过了当成真机过了。
import AppKit

extension SelfTest {
  static func takeover(_ t: (String, Bool) -> Void) {
    #if TESTING
    Reins.table = { ([], []) }; let pressing = Reins.pressing, patience = Reins.patience, gap = Reins.gap; Reins.pressing = { false }; Reins.gap = 150; Perm.fakeLocked = false; Perm.fakeAX = true; defer { Reins.pressing = pressing; Reins.patience = patience; Reins.gap = gap; Perm.fakeLocked = nil; Perm.fakeAX = nil }
    let home = Place.dir, tmp = FileManager.default.temporaryDirectory.appendingPathComponent("dp-take-\(getpid())"); Place.use(tmp.appendingPathComponent("before")); Latch.set(); Latch.clear(); _ = Latch.news() /* 装作前一组在别的文件夹里按过停：不能害得第九段第一批动作被退回 */; Place.use(tmp); Turn.at = tmp; defer { Place.use(home); Turn.at = nil; try? FileManager.default.removeItem(at: tmp) }
    let hand = Hand(NSRunningApplication.current), pass = ticket(hand)!, at = CGPoint(x: 100, y: 100)
    // 假接收器：记下每个事件是什么、发给谁、在哪儿；光标跟着自己放的位置走，除非测试说他把鼠标挪走了
    struct Ev { let type: CGEventType, pid: pid_t, p: CGPoint, key: Int, flags: CGEventFlags }
    final class Rig { let i: Input, r = Reins(), l = NSLock(); var log: [Ev] = [], pos = CGPoint(x: 1, y: 1), his: CGPoint?
      init(_ i: Input = Input()) { self.i = i; r.sees = { true }; r.drop = { i.releaseAll() }
        i.sink = { [unowned self] e, pid in l.withLock { log.append(Ev(type: e.type, pid: pid, p: e.location, key: Int(e.getIntegerValueField(.keyboardEventKeycode)), flags: e.flags)); if ![CGEventType.keyDown, .keyUp, .flagsChanged, .scrollWheel].contains(e.type) { pos = e.location } } }; i.cursor = { [unowned self] in l.withLock { his ?? pos } } }
      var all: [Ev] { l.withLock { log } }; func n(_ t: CGEventType) -> Int { all.filter { $0.type == t }.count }
      func move(_ p: CGPoint) { l.withLock { his = p } } }
    // 走一遍真的动作代码。when：第几次问“还能不能动”时，他动了什么。返回：结果、做到哪儿、松开了什么
    func go(_ g: Rig, _ c: Channel, at k: Int = -1, _ his: @escaping () -> Void = {}, _ f: @escaping (Motions) throws -> Void) -> (String, Did, [String]) { let did = Did(); try? g.r.begin(nil, work: true); var n = 0
      let live = { n += 1; if n == k { his() }; if c == .pointer, g.i.foreign() { g.r.take(.pointer, "cursor moved away") }; if g.r.halted { throw CancellationError() } }
      let r = code(wait { try g.i.open(pass); try g.r.grab(c); defer { g.i.releaseAll(); g.r.free() }; try f(Motions(I: g.i, did: did, live: live)); did.finish() }); return (r, did, g.r.end()) }

    // 一、是不是自己发的：暗号和进程号两样都要对
    func ev(_ type: CGEventType, tag: Int64 = 0, pid: Int64 = 0, dx: Int64 = 0, key: Int64 = 0, flags: CGEventFlags = [], _ more: (CGEvent) -> Void = { _ in }) -> CGEvent { let e: CGEvent = type == .scrollWheel ? CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(dx), wheel2: 0, wheel3: 0)! : [.keyDown, .keyUp, .flagsChanged].contains(type) ? CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(key), keyDown: type != .keyUp)! : CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: .zero, mouseButton: .left)!
      e.type = type; e.flags = flags; e.setIntegerValueField(.eventSourceUserData, value: tag); e.setIntegerValueField(.eventSourceUnixProcessID, value: pid); if type != .scrollWheel { e.setIntegerValueField(.mouseEventDeltaX, value: dx) }; more(e); return e }
    let me = Int64(getpid()); do { let e = ev(.leftMouseDown, tag: 7, pid: 4321); t("模拟事件的进程号和暗号写得进去", e.getIntegerValueField(.eventSourceUnixProcessID) == 4321 && e.getIntegerValueField(.eventSourceUserData) == 7) }
    do { let made = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: .zero, mouseButton: .left)!; print("自己造的事件，没发出去时进程号栏是 \(made.getIntegerValueField(.eventSourceUnixProcessID))（自己是 \(me)），⌘ 键的事件类型是 \(CGEvent(keyboardEventSource: nil, virtualKey: 55, keyDown: true)!.type.rawValue)") }
    t("两样都对才是自己", Tap.mine(ev(.leftMouseDown, tag: Safety.tag, pid: me))); t("别的程序抄了暗号也不算自己", !Tap.mine(ev(.leftMouseDown, tag: Safety.tag, pid: 4321))); t("进程号对、暗号不对不算自己", !Tap.mine(ev(.leftMouseDown, tag: Safety.tag ^ 1, pid: me)) && !Tap.mine(ev(.leftMouseDown, pid: me))); t("真硬件不算自己", !Tap.mine(ev(.leftMouseDown)))
    Guard.adopt(4322); t("自己的守护补发的松开算自己", Tap.mine(ev(.leftMouseUp, tag: Safety.tag, pid: 4322)) && !Tap.mine(ev(.leftMouseUp, pid: 4322))); t("暗号每次启动都不一样，不是写死的", Safety.tag != 0x4445534B && Safety.tag > 1 << 39)

    // 二、他动的是什么
    let ear = Tap { _ in }, idle = Input(); var now = 1000.0; func hear(_ e: CGEvent, _ i: Input? = nil, after ms: Double = 300) -> String { now += ms; guard let s = ear.sift(e.type, e, i ?? idle, now: now) else { return "不理" }; return s.scope?.rawValue ?? "只是在用" }
    t("挪鼠标：手抖不算，累计四个点才算", hear(ev(.mouseMoved, dx: 2)) == "不理" && hear(ev(.mouseMoved, dx: 1), after: 10) == "不理" && hear(ev(.mouseMoved, dx: 1), after: 10) == "pointer" && hear(ev(.mouseMoved, dx: 3)) == "不理")
    t("别的程序挪一点也算", hear(ev(.mouseMoved, pid: 4321, dx: 1)) == "pointer")
    for k in [CGEventType.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp] { t("点 \(k.rawValue)", hear(ev(k)) == "all") }; for k in [CGEventType.leftMouseDragged, .rightMouseDragged, .otherMouseDragged] { t("拖 \(k.rawValue)", hear(ev(k, dx: 9)) == "all") }
    do { let g = Rig(); try? g.i.open(pass); g.i.mouse(.leftMouseDown, at); t("我们正按着时，他挪鼠标被系统报成拖动，仍算挪", hear(ev(.leftMouseDragged, dx: 9), g.i) == "pointer"); g.i.releaseAll() }
    t("滚", hear(ev(.scrollWheel, dx: 5)) == "all"); t("惯性在滚不算", hear(ev(.scrollWheel, dx: 5) { $0.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 2) }) == "不理"); t("手指刚搭上触控板，还没滚", hear(ev(.scrollWheel)) == "只是在用")
    t("敲键盘", hear(ev(.keyDown, key: 4)) == "keyboard" && Fingers.has(4, after: 0)); t("松开普通键只说明他在", hear(ev(.keyUp, key: 4)) == "只是在用" && !Fingers.has(4, after: 0)); t("按下和松开 ⌘ 都算敲键盘", hear(ev(.flagsChanged, key: 55, flags: .maskCommand)) == "keyboard" && Fingers.has(55, after: 0) && hear(ev(.flagsChanged, key: 55)) == "keyboard" && !Fingers.has(55, after: 0))
    do { let g = Rig(); try? g.i.open(pass); g.i.key(55, true, .maskCommand); t("自己按下 ⌘ 的回声不算他", hear(ev(.flagsChanged, key: 55, flags: .maskCommand), g.i) == "不理" && hear(ev(.flagsChanged, key: 56, flags: .maskShift), g.i) == "keyboard"); Fingers.note(56, false); g.i.releaseAll() }
    do { let s = ear.sift(.keyDown, ev(.keyDown, key: 53), idle, now: 9e9)!; t("报给模型的话里没有按了哪个键 \(s.by)", s.key == 53 && !s.by.contains("53")); Fingers.note(53, false) }

    // 三、谁打断谁：三种范围 × 三种正在做的
    for (s, want) in [(Scope.pointer, [false, true, false]), (.keyboard, [false, true, true]), (.all, [false, true, true])] { for (c, w) in zip([Channel.none, .pointer, .keys], want) { let g = Rig(); try? g.r.begin(nil, work: true); if c != .none { try? g.r.grab(c) }; let m = g.r.mark(queued: false); g.r.human(s, "test"); var kept = true; do { try g.r.check(m) } catch { kept = false }
      t("\(s) 对正在用 \(c) 的", g.r.halted == w && g.r.mustLook == w && kept == !w) } }
    do { let g = Rig(), h = g.r.human; g.r.human(.pointer, ""); let a = g.r.human; g.r.human(nil, ""); let b = g.r.human; g.r.human(.keyboard, ""); let c = g.r.human; g.r.human(.all, ""); t("只有敲、点、拖、滚才让旧画面作废", a == h && b == h && c == h + 1 && g.r.human == h + 2) }

    // 四、鼠标动作断在哪一刻
    do { let g = Rig(), (r, d, rel) = go(g, .pointer) { try $0.click(at) }; t("没人动就点完 \(r)", r == "ok" && d.effect == "done" && rel.isEmpty && g.all.map(\.type) == [.mouseMoved, .mouseMoved, .leftMouseDown, .leftMouseUp]) }
    for k in 1...3 { let g = Rig(), (r, d, rel) = go(g, .pointer, at: k, { g.r.human(.pointer, "t") }) { try $0.click(at) }; t("点之前他挪了鼠标，这一下不按 \(k) \(r)", r == "停了" && d.effect == "none" && rel.isEmpty && g.n(.leftMouseDown) == 0) }
    for k in 1...3 { let g = Rig(), (r, d, _) = go(g, .pointer, at: k, { g.r.human(.pointer, "t") }) { try $0.drag([at, CGPoint(x: 160, y: 100)]) }; t("拖之前他挪了鼠标，不开始拖 \(k) \(r)", r == "停了" && d.effect == "none" && g.n(.leftMouseDown) == 0 && g.n(.leftMouseDragged) == 0) }
    do { let g = Rig(); g.move(CGPoint(x: 700, y: 20)); let (r, d, _) = go(g, .pointer) { try $0.click(at) }; t("没听见他动，但光标不在刚放的地方，也不按 \(r)", r == "停了" && d.effect == "none" && g.n(.leftMouseDown) == 0 && g.r.cut.scope == .pointer) }
    do { let g = Rig(), away = CGPoint(x: 500, y: 60), (r, d, rel) = go(g, .pointer, at: 8, { g.move(away); g.r.human(.pointer, "t") }) { try $0.drag([at, CGPoint(x: 160, y: 100), CGPoint(x: 160, y: 200)]) }, ups = g.all.filter { $0.type == .leftMouseUp }, last = g.all.last!
      t("拖到一半他挪了鼠标：只松一次、松在他那儿、之后不再动 \(r) \(d.json)", r == "停了" && ups.count == 1 && ups[0].p == away && last.type == .leftMouseUp && rel == ["leftButton"] && d.effect == "partial" && d.progress["of"] as? Int == 2 && d.progress["points"] as? Int == 0 && !g.i.held) }
    do { let g = Rig(), (r, d, _) = go(g, .pointer, at: 4, { g.r.human(.all, "t") }) { try $0.click(at, count: 2) }; t("双击中间他点了：说清只点了一下 \(r) \(d.json)", r == "停了" && d.effect == "partial" && d.progress["clicks"] as? Int == 1 && d.progress["of"] as? Int == 2 && g.n(.leftMouseDown) == 1 && g.n(.leftMouseUp) == 1) }
    do { let g = Rig(), (r, d, rel) = go(g, .pointer, at: 6, { g.r.human(.keyboard, "t") }) { try $0.hold(at, ms: 3000) }; t("按住的时候他敲了键盘 \(r) \(d.json)", r == "停了" && rel == ["leftButton"] && d.effect == "partial" && g.n(.leftMouseUp) == 1) }
    do { let g = Rig(), (r, d, _) = go(g, .pointer, at: 6, { g.r.human(.all, "t") }) { try $0.scroll(at, dy: 600) }; t("滚到一半他也滚了 \(r) \(d.json)", r == "停了" && d.effect == "partial" && d.progress["dy"] as? Int == 120 && d.progress["ofDy"] as? Int == 600 && g.n(.scrollWheel) == 2) }

    // 五、键盘动作：挪鼠标不打断，敲键盘和点都打断。发给单个 App 的备用逐字输入也一样
    for pid in [pid_t(0), 4321] { let who = pid == 0 ? "全局" : "只发给一个 App"
      do { let g = Rig(), (r, d, _) = go(g, .keys, at: 3, { g.move(.zero); g.r.human(.pointer, "t") }) { try $0.type("你好abc", to: pid) }; t("\(who)打字时他挪鼠标，接着打 \(r)", r == "ok" && d.effect == "done" && g.n(.keyDown) == 5 && g.n(.keyUp) == 5 && g.all.allSatisfy { $0.pid == pid }) }
      for s in [Scope.keyboard, .all] { let g = Rig(), (r, d, _) = go(g, .keys, at: 4, { g.r.human(s, "t") }) { try $0.type("你好abc", to: pid) }; t("\(who)打字时他\(s == .all ? "点了" : "敲了") \(r) \(d.json)", r == "停了" && d.effect == "partial" && d.progress["typed"] as? Int == 3 && d.progress["of"] as? Int == 5 && g.n(.keyDown) == 3 && g.n(.keyUp) == 3 && !g.i.held) } }
    do { let g = Rig(), (r, d, rel) = go(g, .keys, at: 3, { g.r.human(.keyboard, "t") }) { try $0.key(124, ms: 3000) }; t("按住方向键时他敲了键盘 \(r) \(rel)", r == "停了" && rel == ["key124"] && d.effect == "partial" && g.n(.keyDown) == 1 && g.n(.keyUp) == 1) }
    do { let g = Rig(), (r, _, _) = go(g, .keys) { try $0.key(1, [(55, .maskCommand), (56, .maskShift)]) }; t("组合键按下和松开成对 \(r) \(g.all.map(\.key))", r == "ok" && g.all.map(\.key) == [55, 56, 1, 1, 56, 55] && !g.i.held) }

    // 六、只松自己的。他在我们之后也按上了同一个键，就交给他去松
    do { let g = Rig(); try? g.i.open(pass); g.i.key(55, true, .maskCommand); g.i.key(56, true, [.maskCommand, .maskShift]); usleep(2000); Fingers.note(55, true); let rel = g.i.releaseAll(), n = g.all.count; t("他也按着 ⌘：不替他松 \(rel)", rel == ["key55 left to the owner", "key56"] && n == 3 && !g.i.held)
      g.i.tooLong(mono() + 5000); let a = g.all.count; Fingers.note(55, false); g.i.tooLong(mono() + 11_000); t("他自己松了就不用管", a == n && g.all.count == n) }
    do { let g = Rig(); g.i.isDown = { Fingers.has($0, after: -1e18) }; try? g.i.open(pass); g.i.key(55, true, .maskCommand); usleep(2000); Fingers.note(55, true); g.i.releaseAll(); let n = g.all.count, mine = g.i.leftToOwner; g.i.tooLong(mono() + 11_000); g.i.tooLong(mono() + 30_000); let m = g.all.count; Fingers.note(55, false); t("交给他以后永远不补松，他松了才划掉 \(mine)", m == n && mine == ["key55"] && g.i.leftToOwner.isEmpty) }
    do { let g = Rig(); Fingers.note(55, true, mono() - 60_000); try? g.i.open(pass); g.i.key(55, true, .maskCommand); let rel = g.i.releaseAll(); Fingers.note(55, false); t("很早以前没听见松开的旧记录，不能害得我们不松 \(rel)", rel == ["key55"] && g.all.count == 2) }
    do { let g = Rig(); try? g.i.open(pass); g.i.mouse(.leftMouseDown, at); let rel = g.i.releaseAll(); g.i.mouse(.leftMouseUp, at); t("他手里的鼠标不碰：没按着就不发松开", rel == ["leftButton"] && g.n(.leftMouseUp) == 1) }

    // 七、排着队的按冲突清
    func queued(_ s: Scope?, _ uses: Set<Channel>, queued q: Bool = true) -> String { let r = Reins(); r.drop = { [] }; let m = r.mark(queued: q); if let s { r.human(s, "t") }; return code(Result { try r.begin(m, uses, work: true) }) + (r.mustLook ? "+要先看" : "") }
    t("他挪了鼠标：排着的鼠标动作作废，键盘和后台的照做", queued(.pointer, [.pointer]) == "owner_took_over+要先看" && queued(.pointer, [.keys]) == "ok" && queued(.pointer, []) == "ok")
    t("他敲了或点了：排着的鼠标键盘动作都作废，后台的照做", [Scope.keyboard, .all].allSatisfy { s in queued(s, [.pointer]) == "owner_took_over+要先看" && queued(s, [.keys]) == "owner_took_over+要先看" && queued(s, []) == "ok" }); t("没人动就照做", queued(nil, [.pointer, .keys]) == "ok"); t("前面没有事在做的，不算排队，只是等他停手", queued(.pointer, [.pointer], queued: false) == "ok")
    do { let r = Reins(); r.drop = { [] }; let m = r.mark(queued: true); r.halt("cancelled"); t("喊过停，排着的不管用什么都作废", code(Result { try r.begin(m, []) }) == "cancelled") }

    // 八、等他停手
    do { let r = Reins(); r.drop = { [] }; Reins.patience = 100; Reins.pressing = { true }; let a = code(Result { try r.calm({ false }) }); Reins.pressing = { false }; let b = code(Result { try r.calm({ false }) }); t("手里还按着东西也算在用 \(a) \(b)", a == "owner_busy" && b == "ok"); r.human(nil, "t"); let c = code(Result { try r.calm({ false }) }), d = code(Result { try r.calm({ true }) }); t("刚松开键也多等一会儿，等的时候喊得停 \(c) \(d)", c == "owner_busy" && d == "停了"); Reins.patience = patience }
    do { let r = Reins(); r.drop = { [] }; r.sees = { true }; try? r.begin(nil); try? r.calm({ false }); r.human(.pointer, "t"); let a = code(Result { try r.grab(.pointer) }); let s = Reins(); s.drop = { [] }; let b = code(Result { try s.grab(.pointer) }); t("核对的那一会儿他动过就让开；听不见他就不动 \(a) \(b)", a == "停了" && r.cut.why == "owner_took_over" && b == "no_takeover_detection") }

    // 九、整批走一遍控制器：只有“做一步”换成假的，前后的规矩都是真的
    let g = Rig(.shared); defer { Input.shared.sink = nil; Input.shared.cursor = { CGEvent(source: nil)?.location } }
    let blank = CGContext(data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!, map = Map(display: 1, region: CGRect(x: 0, y: 0, width: 400, height: 400), px: CGSize(width: 40, height: 40))
    final class Ctl { let c = Controller(); var frame = "", done: [String] = [], on: (String) -> Void = { _ in }, wiped = 0, sig = 1, inside = 0 }
    // on：每一步里“问一次能不能动”时叫一声，测试在这里让他动。鼠标步是真的点击代码，键盘步是真的打字代码
    func ctl() -> Ctl { let x = Ctl(), c = x.c; c.canSeeOwner = true; c.canSeeKeys = true; c.wipe = { x.wiped += 1 }; Reins.pressing = { false }
      c.pretend(hand, at: { x.sig }) { [unowned x] op, s, did in let ch = Controller.channel(op), c = x.c, name = s["label"] as? String ?? s["text"] as? String ?? op
        if ch == .none { did.touch(); x.on(name); x.done.append(name); return }
        try c.reins.next(ch); try c.calm(hand); try c.open(pass, ch); defer { Input.shared.releaseAll(); c.reins.free() }; var n = 0
        let m = Motions(I: .shared, did: did, live: { n += 1; x.on("\(name)#\(n)"); if c.stopped { throw CancellationError() } }); if ch == .pointer { try m.click(at) } else { try m.type(s["text"] as? String ?? "") }; x.done.append(name); x.on("\(name) done") }
      x.frame = c.pretend(blank, map); return x }
    func click(_ n: String) -> [String: Any] { ["do": "click", "x": 5, "y": 5, "label": n] }; func press(_ n: String) -> [String: Any] { ["do": "press", "id": 0, "label": n] }; func text(_ n: String) -> [String: Any] { ["do": "text", "text": n] }
    var serial = 0; func act(_ x: Ctl, _ steps: [[String: Any]], id: String? = nil, mark: Reins.Mark? = nil) -> [String: Any] { serial += 1; let id = id ?? "a\(serial)"; switch wait(9000, { try await x.c.act(["actionId": id, "frameId": x.frame, "steps": steps], mark: mark) }) { case .success(let o)?: return o; case .failure(let e)?: return ["status": "refused", "code": (e as? Err)?.code ?? (e as? Fail)?.code ?? "\(e)"]; case nil: return ["status": "卡死"] } }
    func step(_ o: [String: Any], _ i: Int) -> [String: Any] { let s = o["steps"] as? [[String: Any]] ?? []; return s.indices.contains(i) ? s[i] : [:] }; func st(_ d: [String: Any], _ k: String) -> String { d[k] as? String ?? "" }

    do { let x = ctl(); x.on = { if $0 == "b#4" { x.c.reins.human(.pointer, "mouse moved") } }; let o = act(x, [press("a"), click("b"), click("c")]), s2 = step(o, 1); _ = s2
      t("都没断就都做完 \(st(o, "status"))", st(o, "status") == "completed" && x.done == ["a", "b", "c"]) } // 一下单击只问三次，第四次不会来：确认计数没数错
    do { let x = ctl(); x.on = { if $0 == "b#3" { x.c.reins.human(.pointer, "mouse moved") } }; let n = g.n(.leftMouseDown), o = act(x, [press("a"), click("b"), click("c")], id: "same"), s1 = step(o, 0), s2 = step(o, 1)
      t("做完的留着，断的那步说清楚，后面的不做 \(o)", st(o, "status") == "interrupted" && st(o, "code") == "owner_took_over" && st(o, "scope") == "pointer" && st(s1, "status") == "completed" && st(s1, "effect") == "done" && st(s2, "status") == "interrupted" && st(s2, "effect") == "none" && st(s2, "scope") == "pointer" && o["notRun"] as? Int == 1 && x.done == ["a"] && g.n(.leftMouseDown) == n)
      let a = s2["startedAtMs"] as? Double ?? 0, b = s2["endedAtMs"] as? Double ?? 0, s = s1["endedAtMs"] as? Double ?? 0; t("每一步都有真实的起止时间", a >= s && b >= a && mono() - b < 5000 && (o["startedAtMs"] as? Double ?? 9e18) <= s)
      let again = act(x, [press("a"), click("b"), click("c")], id: "same"); t("同一个编号不会再做一遍", again["duplicate"] as? Bool == true && x.done == ["a"]); let by = act(x, [press("d")]); t("断了以后没看过，按编号的后台动作也不收 \(st(by, "code"))", st(by, "code") == "look_first" && x.done == ["a"])
      x.c.reins.looked(since: x.c.reins.cut.at - 1); let early = st(act(x, [press("d")]), "code"); x.c.reins.looked(since: mono()); x.on = { _ in }; let ok = act(x, [press("d")]); t("断之前就开始的“看”不算数，之后看的才算 \(early)", early == "look_first" && st(ok, "status") == "completed" && x.done == ["a", "d"]) }
    do { let x = ctl(); x.on = { if $0 == "你好世界#4" { x.c.reins.human(.keyboard, "key") } }; let o = act(x, [text("你好世界")]), s = step(o, 0), p = s["progress"] as? [String: Any] ?? [:]; t("打字断在半路，报打了几个 \(s)", st(s, "effect") == "partial" && p["typed"] as? Int == 3 && p["of"] as? Int == 4 && x.c.reins.mustLook) }
    // 两步之间他动过：已经用过真鼠标的，剩下冲突的不做；后台那步照做
    do { let x = ctl(); x.on = { if $0 == "b" { x.c.reins.human(.pointer, "mouse moved") } }; let o = act(x, [click("a"), press("b"), click("c")]); t("两步之间他挪了鼠标：后台那步照做，下一次点不做 \(x.done)", x.done == ["a", "b"] && st(step(o, 1), "status") == "completed" && st(step(o, 2), "code") == "owner_took_over" && st(step(o, 2), "effect") == "none") }
    do { let x = ctl(); x.on = { if $0 == "b" { x.c.reins.human(.pointer, "mouse moved") } }; Reins.patience = 3000; let o = act(x, [click("a"), press("b"), text("c")]); t("两步之间他只挪了鼠标，打字不冲突，等他停手接着打 \(x.done) \(st(o, "status"))", x.done == ["a", "b", "c"] && st(o, "status") == "completed"); Reins.patience = patience }
    do { let x = ctl(); x.on = { _ in x.c.reins.human(.all, "mouse down") }; let o = act(x, [press("a"), press("b"), press("c")]); t("全在后台做的，他随便用，不受影响", st(o, "status") == "completed" && x.done == ["a", "b", "c"] && !x.c.reins.mustLook) }
    // 排在后面的：前一件还在做的时候他动了
    do { let x = ctl(); let m = x.c.reins.mark(queued: true); x.on = { if $0 == "a" { x.c.reins.human(.pointer, "mouse moved") } }; let a = act(x, [press("a")]), c = act(x, [press("c")], mark: m), b = act(x, [click("b")], mark: m); t("排着的点击作废，排着的后台动作照做 \(st(b, "code")) \(x.done)", st(a, "status") == "completed" && st(b, "code") == "owner_took_over" && st(c, "status") == "completed" && x.done == ["a", "c"])
      x.c.reins.looked(since: mono()); let d = act(x, [press("d")], mark: m); t("前面夹着一批被退回的，排在它后面的后台动作也不照旧计划做 \(st(d, "code"))", st(d, "code") == "stale_elements" && x.done == ["a", "c"]) }
    do { let x = ctl(); let m = x.c.reins.mark(queued: true); x.on = { if $0 == "a#2" { x.c.reins.human(.pointer, "mouse moved") } }; _ = act(x, [click("a")]); let c = act(x, [press("c")], mark: m); t("前一件被他打断，后面排着的都作废，后台的也是 \(st(c, "code"))", st(c, "code") == "owner_took_over" && x.done.isEmpty) }
    // 停
    do { let x = ctl(); x.on = { if $0 == "a done" { x.c.halt(latch: false, clean: true) } }; let o = act(x, [click("a"), click("b")]); t("这一步刚做完就喊停：做完了的还是做完了 \(st(step(o, 0), "status")) \(st(o, "status"))", st(step(o, 0), "status") == "completed" && st(step(o, 0), "effect") == "done" && st(o, "status") == "interrupted" && st(o, "code") == "cancelled" && x.done == ["a"] && x.wiped == 1 && !Input.shared.held && !x.c.live.running)
      t("停了以后，要重新看过才动", st(act(x, [press("c")]), "code") == "look_first"); x.c.reins.looked(since: mono()); x.on = { _ in }; t("看过就能接着用", st(act(x, [press("c")]), "status") == "completed") }
    do { let x = ctl(); x.c.halt(latch: false); t("只是松手：批注留着", x.wiped == 0); x.c.halt(latch: true); let a = st(act(x, [press("a")]), "code"); x.c.resume(); let b = st(act(x, [press("a")]), "code"); t("按停收掉批注，锁死不收动作，点继续以后旧编号也不能用 \(a) \(b)", x.wiped == 1 && a == "stopped_by_owner" && b == "stale_elements") }
    do { let x = ctl(); x.on = { if $0 == "a#3" { x.c.reins.human(.keyboard, "key"); x.c.halt(latch: true) } }; let o = act(x, [click("a")]); t("先被接管、又连按两次 Esc：说的是按了停 \(st(o, "code"))", st(o, "code") == "stopped_by_owner"); x.c.resume() }
    // 旧画面
    do { let x = ctl(); x.c.reins.human(.pointer, "t"); let a = x.c.stale(x.frame); x.c.reins.human(.keyboard, "t"); t("他只挪鼠标，画面还能用；敲了就得重看", a == "ok" && x.c.stale(x.frame) == "stale_frame") }
    // 手上这件事卡住的时候，状态照样问得出来
    do { let x = ctl(), gate = DispatchSemaphore(value: 0), at2 = DispatchSemaphore(value: 0); x.on = { if $0 == "b" { at2.signal(); _ = gate.wait(timeout: .now() + 5) } }; let ran = DispatchSemaphore(value: 0); DispatchQueue.global().async { _ = act(x, [press("a"), press("b")], id: "slow"); ran.signal() }
      _ = at2.wait(timeout: .now() + 5); let s = mono(), i = x.c.info(), ms = mono() - s, f = i["inFlight"] as? [String: Any] ?? [:]; gate.signal(); _ = ran.wait(timeout: .now() + 5); t("在途状态随时答得出 \(f) \(Int(ms)) 毫秒", st(f, "actionId") == "slow" && f["step"] as? Int == 2 && f["of"] as? Int == 2 && st(f, "do") == "press" && st(f, "state") == "running" && ms < 200 && x.c.info()["inFlight"] == nil) }
    do { let x = ctl(); x.c.reins.human(.pointer, "t"); let ran = DispatchSemaphore(value: 0); DispatchQueue.global().async { _ = act(x, [click("a")]); ran.signal() }; usleep(60_000); let f = x.c.info()["inFlight"] as? [String: Any] ?? [:]; _ = ran.wait(timeout: .now() + 5); t("在等他停手的时候也说得清 \(st(f, "state"))", st(f, "state") == "waiting_for_owner" && x.done == ["a"]) }

    // 十、借鼠标键盘要先问
    do { let h = Hand(NSRunningApplication.current); var asked = 0, reply = 0; h.ask = { q, _, _ in asked += 1; return reply }; func b() -> String { code(wait { try await h.borrow(.pointer) }) }
      let one = b(), two = b(), n = asked; h.renew(); let three = b(), m = asked; t("“借这一次”管一批：同一批里不再问，换一批重新问 \(n) \(m)", [one, two, three].allSatisfy { $0 == "ok" } && n == 1 && m == 2); h.renew(); reply = 1; let four = b(); h.renew(); let five = b(); t("说了都可以就不再问 \(asked)", four == "ok" && five == "ok" && asked == 3)
      h.grants.clear(); h.renew(); reply = 2; t("按过停就收回，不借就不做", b() == "not_lent" && asked == 4); Hand.backgroundOnly = true; t("仅后台模式不问也不做", b() == "failed" && asked == 4); Hand.backgroundOnly = false }
    // 十一、测试版没有拿到许可，什么真事件都发不出去
    do { let i = Input(); let a = code(Result { try i.open(pass) }), b = code(Result { try hand.front() }); func ok(_ s: Double) -> Bool { Real.allows("\(Date().timeIntervalSince1970 + s)") }
      t("没有许可：不开门、不抢前台 \(a) \(b)", a == "no_real_input" && b == "no_real_input" && !i.ready); t("许可过期、超过两小时、写坏了都不算", !ok(-1) && !ok(7300) && ok(600) && !Real.allows("写坏了") && !Real.allows(nil) && !Real.ok) }
    t("事件源写明了不压他的鼠标键盘", Input().gentle)

    // 十二、小窗：被他打断只停这一步，不是整件停；喊停才是整件停
    do { final class Says: Thinker { let s: String; init(_ s: String) { self.s = s }; func ask(_ text: String, image: Data?) async throws -> String { s }; func abandon() {}; func close() {} }
      let plan = #"{"steps":[{"do":"press","id":1},{"do":"press","id":2},{"do":"press","id":3}],"done":true,"ok":true,"say":"x"}"#; let a = Agent(); var ran: [Int] = []
      let r = wait { try await a.round(Says(plan), "", nil) { s in let k = s["id"] as? Int ?? 0; if k == 2 { a.reins.take(.pointer, "t"); throw CancellationError() }; ran.append(k); return ("\(k)", false) } }; if case .success(let o)? = r { t("小窗：第二步被他打断，第三步不做，回答照样收完 \(o.res)", o.taken && o.failed && ran == [1] && o.res.count == 3 && o.res[1].contains("INTERRUPTED") && o.json != nil && !a.stopped) } else { t("小窗：被打断不能当成停 \(code(r))", false) }
      let b = Agent(), r2 = wait { try await b.round(Says(plan), "", nil) { _ in b.stop(); throw CancellationError() } }; t("小窗：喊停就是整件停 \(code(r2))", code(r2) == "停了" && b.stopped) }

    // 十三、几条线程真的同时来：一边打字点击，一边他乱动。每一轮完了都什么也没按着，按下和松开成对
    do { let g = Rig(); Reins.gap = 0; defer { Reins.gap = 150 }; var bad = 0, cut = 0; for k in 0..<60 { let his = DispatchWorkItem { usleep(UInt32((k * 731) % 24_000)); g.r.human([Scope.pointer, .keyboard, .all][k % 3], "t") }; let a = go(g, k % 2 == 0 ? .pointer : .keys) { m in DispatchQueue.global().async(execute: his); if k % 2 == 0 { try m.click(at) } else { try m.type("abcd") } }; his.wait(); if a.0 == "停了" { cut += 1 } else if a.0 != "ok" { bad += 1 }; if g.i.held { bad += 1 }; usleep(1000) }
      t("乱动六十轮，什么都没卡住 断 \(cut) 坏 \(bad)", bad == 0 && cut > 5 && g.n(.leftMouseDown) == g.n(.leftMouseUp) && g.n(.keyDown) == g.n(.keyUp)) }
    #endif
  }
}

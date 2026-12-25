import AppKit
import Carbon
final class Say: Thinker { let s: String; init(_ s: String) { self.s = s }
  func ask(_ t: String, image: Data?) async throws -> String { s }
  func ask(_ t: String, image: Data?, piece: @escaping (String?) -> Void) async throws -> String { piece(s); return s }
  func abandon() {}; func close() {} }
func js(_ x: Any) -> String { String(decoding: try! JSONSerialization.data(withJSONObject: x, options: .sortedKeys), as: UTF8.self) }
func paper(_ w: Int, _ h: Int) -> CGImage { let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!; c.setFillColor(gray: 0.95, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: w, height: h)); return c.makeImage()! }
let sheet = paper(800, 600), me = NSRunningApplication.current.processIdentifier, area = CGRect(x: 100, y: 100, width: 800, height: 600)
struct Ev { let t: CGEventType, key: Int, p: CGPoint, flags: CGEventFlags }
// 一局：假桌面 + 假元素 + 真的 Agent / Hand / Input / Reins / VoiceRoute
final class World {
  let agent = Agent(), route = VoiceRoute(), d = Hand.Desk(), l = NSLock(), ui = DispatchQueue(label: "ui"); var evs: [Ev] = [], pos = CGPoint(x: 20, y: 20), logs: [String] = [], stats: [String] = [], asks = 0, typedInto: AXUIElement?
  var hook: ((Ev, Int) -> Void)?; var hits: [String: Int] = [:]
  var win: AXUIElement, btn, plain, field, stubborn, numb, pop, bar: AXUIElement; var hand: Hand { agent.held! }
  func bump(_ k: String) { l.withLock { hits[k, default: 0] += 1 } }; func count(_ k: String) -> Int { l.withLock { hits[k] ?? 0 } }
  func text(_ e: AXUIElement) -> String { Tree.at(e)?.a["AXValue"] as? String ?? "" }
  var lastUp: CGFloat { l.withLock { evs.last { $0.t == .leftMouseUp }?.p.x ?? 0 } }
  func n(_ t: CGEventType) -> Int { l.withLock { evs.filter { $0.t == t }.count } }
  init(front: Bool = true) {
    Tree.l.withLock { Tree.all = [:] }
    btn = Tree.make("AXButton", ["AXTitle": "取消", "AXEnabled": true].merging(axv(CGRect(x: 150, y: 150, width: 80, height: 24))) { $1 }, acts: ["AXPress"])
    plain = Tree.make("AXButton", ["AXTitle": "画布", "AXEnabled": true].merging(axv(CGRect(x: 300, y: 150, width: 80, height: 24))) { $1 })
    field = Tree.make("AXTextField", ["AXTitle": "备注", "AXValue": "旧字", "AXEnabled": true, "AXFocused": false].merging(axv(CGRect(x: 150, y: 250, width: 200, height: 24))) { $1 })
    stubborn = Tree.make("AXTextField", ["AXTitle": "说明", "AXValue": "旧字", "AXEnabled": true, "AXFocused": false].merging(axv(CGRect(x: 150, y: 300, width: 200, height: 24))) { $1 })
    numb = Tree.make("AXTextField", ["AXTitle": "迟钝", "AXValue": "旧字", "AXEnabled": true, "AXFocused": false].merging(axv(CGRect(x: 400, y: 300, width: 200, height: 24))) { $1 })
    pop = Tree.make("AXPopUpButton", ["AXTitle": "格式", "AXValue": "甲", "AXEnabled": true].merging(axv(CGRect(x: 150, y: 350, width: 100, height: 24))) { $1 }, acts: ["AXPress"])
    bar = Tree.make("AXScrollBar", ["AXValue": NSNumber(value: 0.0)])
    let tall = Tree.make("AXGroup", axv(CGRect(x: 100, y: 400, width: 700, height: 2000))), scr = Tree.make("AXScrollArea", ["AXVerticalScrollBar": bar].merging(axv(CGRect(x: 100, y: 400, width: 700, height: 200))) { $1 }, kids: [tall])
    win = Tree.make("AXWindow", ["AXTitle": "记事", "AXMain": false].merging(axv(area)) { $1 }, kids: [btn, plain, field, stubborn, numb, pop, scr])
    let item = Tree.make("AXMenuItem", ["AXTitle": "放大", "AXEnabled": true], acts: ["AXPress"]), menu = Tree.make("AXMenu", [:], kids: [item]), top = Tree.make("AXMenuBarItem", ["AXTitle": "显示"], acts: ["AXPress", "AXCancel"], kids: [menu]), apple = Tree.make("AXMenuBarItem", ["AXTitle": "Apple"])
    let mb = Tree.make("AXMenuBar", [:], kids: [apple, top])
    let app = Node2(); app.a = ["AXRole": "AXApplication", "AXFocusedWindow": win, "AXMainWindow": win, "AXWindows": [win], "AXMenuBar": mb]; Tree.l.withLock { Tree.all[me] = app }
    // 元素自己的脾气
    Tree.at(btn)!.act = { [unowned self] a in if a == "AXPress" { bump("按") }; return .success }
    Tree.at(item)!.act = { [unowned self] _ in bump("菜单"); return .success }
    func own(_ e: AXUIElement, _ name: String, _ easy: Bool) { let x = Tree.at(e)!; x.set = { [unowned self] k, v in switch k {
      case "AXFocused": app.a["AXFocusedUIElement"] = e; typedInto = e; return .success
      case "AXSelectedTextRange": return easy ? .success : .attributeUnsupported
      case "AXSelectedText": if easy { bump(name); let r = x.a["范围"] as? Int; x.a["AXValue"] = (r == nil ? "" : x.a["AXValue"] as! String) + (v as! String); return .success }; return .attributeUnsupported
      case "AXValue": return .attributeUnsupported
      default: return .attributeUnsupported } } }
    own(field, "写", true); own(stubborn, "写", false)
    let slow = Tree.at(numb)!; slow.set = { [unowned self] k, _ in if k == "AXFocused" { app.a["AXFocusedUIElement"] = numb; typedInto = numb } else if k != "AXSelectedTextRange" { bump("空写") }; return .success } // 说成功，其实没动静
    let m1 = Tree.make("AXMenuItem", ["AXTitle": "甲"], acts: ["AXPress"]), m2 = Tree.make("AXMenuItem", ["AXTitle": "乙"], acts: ["AXPress"]), pm = Tree.make("AXMenu", [:], acts: ["AXCancel"], kids: [m1, m2]), px = Tree.at(pop)!
    px.act = { [unowned self] a in if a == "AXPress" { bump("开单"); px.a["AXChildren"] = [pm] }; return .success }
    Tree.at(m2)!.act = { [unowned self] _ in bump("选"); px.a["AXValue"] = "乙"; px.a["AXChildren"] = [AXUIElement](); return .success }
    Tree.at(pm)!.act = { _ in px.a["AXChildren"] = [AXUIElement](); return .success }
    Tree.at(bar)!.set = { [unowned self] k, v in bump("滚"); Tree.at(bar)!.a[k] = v; return .success }
    Tree.at(win)!.set = { [unowned self] _, _ in bump("主窗"); return .success }
    d.win = win; d.front = front ? me : 77; d.wins = [.init(pid: 77, num: 2, r: CGRect(x: 1000, y: 500, width: 400, height: 300), name: "别人"), .init(pid: me, num: 1, r: area, name: "A")]; d.up(d.front); d.shot = { sheet }; d.reads = { .success }
    Hand.desk = d; let I = Input.shared; I.fresh(); I.isDown = { Fingers.has($0, after: -1e18) }; I.cursor = { [unowned self] in l.withLock { pos } }
    I.sink = { [unowned self] e, _ in let v = Ev(t: e.type, key: Int(e.getIntegerValueField(.keyboardEventKeycode)), p: e.location, flags: e.flags), up = [.leftMouseUp, .rightMouseUp, .keyUp].contains(e.type)
      let names: [CGEventType: String] = [.leftMouseDown: "鼠标按下", .leftMouseUp: "鼠标松开", .leftMouseDragged: "拖动", .mouseMoved: "挪光标", .scrollWheel: "滚轮", .keyDown: "键按下", .keyUp: "键松开"]
      if up { Seam.land(names[e.type] ?? "松", clean: true) } else { Seam.land(names[e.type] ?? "事件") }
      let k: Int = l.withLock { evs.append(v); if ![.keyDown, .keyUp, .flagsChanged, .scrollWheel].contains(v.t) { pos = v.p }; if v.t == .keyDown, v.key == 0, !v.flags.contains(.maskCommand), let f = typedInto, let x = Tree.at(f) { var u = [UniChar](repeating: 0, count: 8), c = 0; e.keyboardGetUnicodeString(maxStringLength: 8, actualStringLength: &c, unicodeString: &u); if x.a["选中"] != nil { x.a["AXValue"] = ""; x.a["选中"] = nil }; x.a["AXValue"] = (x.a["AXValue"] as? String ?? "") + String(utf16CodeUnits: u, count: c) }; if v.t == .keyDown, v.flags.contains(.maskCommand), let f = typedInto { Tree.at(f)?.a["选中"] = true }; return evs.filter { $0.t == v.t }.count }
      hook?(v, k); Seam.hit("落地后") }
    agent.reins.sees = { true }; agent.reins.drop = { I.releaseAll() }
    agent.log = { [unowned self] s, _ in l.withLock { logs.append(s) } }; agent.status = { [unowned self] s in l.withLock { stats.append(s) } }; agent.confirm = { [unowned self] _, _, _ in l.withLock { asks += 1 }; return 0 }
    route.connect(agent) { _ in false }; route.send = { [route, agent, ui] t, e in if case .stop = e { agent.stop() }; if case .preview = e { return }
      ui.async { if case .stop = e { _ = route.discardSpeech { agent.finishCorrection(confirmed: false) }; return }; defer { route.release(t) }; guard route.current(t) else { return }; route.acknowledge(t); if case .finalText(let s) = e, case .say(let x) = Words.route(s, busy: true, paused: false) { agent.interject(x) }; route.resolve(t) { _ = agent.finishCorrection(confirmed: true) } } } // 和小窗一样：路由锁里只派活，到界面队列上才做
    _ = route.beginTask { agent.arm() }
    agent.pretend(Hand(.current), sheet, area); try! hand.read(); hand.known = mono(); typedInto = nil }
  func id(_ name: String) -> Int { hand.nodes.firstIndex { $0.name == name } ?? 99 }
  func bye() { Hand.desk = nil; Input.shared.sink = { _, _ in Seam.leak("散场以后还有事件") } }
}
struct Case { let name: String, front: Bool, step: (World) -> [String: Any], done: (World) -> Int, good: (World) -> Bool, most: Int; var back = false } // back：松手那儿可能是别的 App，开口以后还许多拖一下，只许正好拖回起点
let cases: [Case] = [
  .init(name: "按钮", front: true, step: { ["do": "press", "id": $0.id("取消")] }, done: { $0.count("按") }, good: { $0.count("按") == 1 }, most: 1),
  .init(name: "按钮后台", front: false, step: { ["do": "press", "id": $0.id("取消")] }, done: { $0.count("按") }, good: { $0.count("按") == 1 }, most: 1),
  .init(name: "真鼠标点", front: false, step: { ["do": "press", "id": $0.id("画布")] }, done: { $0.n(.leftMouseDown) }, good: { $0.n(.leftMouseDown) == 1 && $0.n(.leftMouseUp) == 1 }, most: 1),
  .init(name: "双击", front: true, step: { ["do": "double", "id": $0.id("画布")] }, done: { $0.n(.leftMouseDown) }, good: { $0.n(.leftMouseDown) == 2 && $0.n(.leftMouseUp) == 2 }, most: 2),
  .init(name: "写字", front: true, step: { ["do": "type", "id": $0.id("备注"), "text": "新字"] }, done: { $0.count("写") }, good: { $0.text($0.field) == "新字" && $0.count("写") == 1 }, most: 1),
  .init(name: "逐字打", front: false, step: { ["do": "type", "id": $0.id("说明"), "text": "abcdef"] }, done: { $0.n(.keyDown) }, good: { $0.text($0.stubborn) == "abcdef" }, most: 7),
  .init(name: "选单", front: true, step: { ["do": "choose", "id": $0.id("格式"), "item": "乙"] }, done: { $0.count("选") }, good: { $0.count("选") == 1 && $0.text($0.pop) == "乙" }, most: 1),
  .init(name: "菜单", front: true, step: { _ in ["do": "menu", "path": ["显示", "放大"]] }, done: { $0.count("菜单") }, good: { $0.count("菜单") == 1 }, most: 1),
  .init(name: "快捷键", front: false, step: { _ in ["do": "key", "keys": "cmd+b"] }, done: { $0.n(.keyDown) }, good: { $0.n(.keyDown) == 1 && $0.n(.keyUp) == 1 }, most: 1),
  .init(name: "滚动条", front: true, step: { _ in ["do": "scroll", "dir": "down", "pages": 1] }, done: { $0.count("滚") }, good: { $0.count("滚") == 1 }, most: 1),
  .init(name: "滚轮", front: false, step: { w in Tree.at(w.win)!.a["AXChildren"] = [w.btn, w.plain, w.field, w.stubborn, w.pop]; return ["do": "scroll", "dir": "down", "pages": 1] }, done: { $0.n(.scrollWheel) }, good: { $0.n(.scrollWheel) == 11 }, most: 11),
  .init(name: "按图点", front: false, step: { _ in ["do": "click_at", "x": 600, "y": 500, "label": "取消"] }, done: { $0.n(.leftMouseDown) }, good: { $0.n(.leftMouseDown) == 1 && $0.n(.leftMouseUp) == 1 }, most: 1),
  .init(name: "拖动", front: false, step: { _ in ["do": "draw", "paths": [[[600, 450], [700, 520]]]] }, done: { $0.n(.leftMouseDown) }, good: { $0.n(.leftMouseDown) == 1 && $0.n(.leftMouseUp) == 1 && $0.lastUp > 799 }, most: 1),
  .init(name: "换窗口", front: true, step: { _ in ["do": "window", "title": "记事"] }, done: { $0.count("主窗") }, good: { $0.count("主窗") == 1 }, most: 1),
  .init(name: "写了没动静", front: false, step: { ["do": "type", "id": $0.id("迟钝"), "text": "abcd"] }, done: { $0.count("空写") }, good: { $0.text($0.numb) == "abcd" }, most: 2),
  .init(name: "按图点要问", front: false, step: { w in w.d.name = { _ in "某个按钮" }; w.agent.confirm = { _, o, _ in w.l.withLock { w.asks += 1 }; return o.count > 2 ? 1 : 0 }; return ["do": "click_at", "x": 600, "y": 500, "label": "某个按钮"] }, done: { $0.n(.leftMouseDown) }, good: { $0.n(.leftMouseDown) == 1 && $0.asks == 1 }, most: 1),
  .init(name: "点做", front: false, step: { w in w.d.name = { _ in "" }; return ["do": "click_at", "x": 600, "y": 500, "label": "那块空白"] }, done: { $0.n(.leftMouseDown) }, good: { $0.n(.leftMouseDown) == 1 && $0.asks >= 1 }, most: 1),
  .init(name: "开网页", front: false, step: { _ in ["do": "open_url", "url": "x"] }, done: { $0.count("开") }, good: { $0.count("开") == 1 }, most: 1),
  .init(name: "拖动被盖", front: false, step: { w in let old = w.hook; var once = false; w.hook = { e, n in if !once, e.t == .leftMouseDragged, e.p.x > 799 { once = true; w.d.wins.insert(alien(CGRect(x: 780, y: 600, width: 60, height: 60)), at: 0) }; old?(e, n) }; return ["do": "draw", "paths": [[[600, 450], [700, 520]]]] }, done: { $0.n(.leftMouseDown) }, good: { $0.n(.leftMouseDown) == 1 && $0.n(.leftMouseUp) == 1 && home($0.evs.last { $0.t == .leftMouseUp }?.p) }, most: 1, back: true),
  .init(name: "拖动路过", front: false, step: { w in let old = w.hook; w.hook = { e, n in if e.t == .leftMouseDown { w.d.wins.insert(alien(CGRect(x: 735, y: 570, width: 30, height: 30)), at: 0) }; old?(e, n) }; return ["do": "draw", "paths": [[[600, 450], [700, 520]]]] }, done: { $0.n(.leftMouseDown) }, good: { $0.n(.leftMouseDown) == 1 && $0.n(.leftMouseUp) == 1 && $0.lastUp > 799 }, most: 1, back: true) ]
func alien(_ r: CGRect, _ n: Int = 3) -> Hand.Desk.Win { .init(pid: 77, num: n, r: r, name: "别人") }
func home(_ p: CGPoint?) -> Bool { p.map { abs($0.x - 700) < 1 && abs($0.y - 550) < 1 } ?? false } // 起点在屏幕上的位置
enum End: String { case noise, words, stop, lost }
struct Shot2 { var seams: [String] = [], lands: [Seam.Land] = [], fired: String?, firedSeq = 0, freedSeq = 0, ok = false, res = "", err = "", ms = 0.0, bad: [String] = [], homed = false, tidy = 0; let w: World; init(w: World) { self.w = w } }
// 第 k 个接缝处他开口。anyT：真接管之类另加的钩子
func play(_ c: Case, _ k: Int, _ end: End, tweak: ((World) -> Void)? = nil) async -> Shot2 {
  let w = World(front: c.front); var o = Shot2(w: w); let step = c.step(w); tweak?(w); if c.name == "滚轮" { try! w.hand.read() }
  var ticket: VoiceRoute.Ticket?; let l = NSLock(); let sem = DispatchSemaphore(value: 0)
  Seam.start(k) { name in l.withLock { o.fired = name; ticket = w.route.begin(); o.firedSeq = Seam.clock }; sem.signal() }
  let over = Once(), talk = Thread { // 等到它停住（或整轮收场）才说完
    if sem.wait(timeout: .now() + 20) != .success { return }; let t0 = DispatchTime.now(); func gone() -> Double { Double(DispatchTime.now().uptimeNanoseconds - t0.uptimeNanoseconds) / 1e6 }
    while !over.done, gone() < 3000 { if w.l.withLock({ w.stats.last }) == "你在说话，先不动…" { break }; Thread.sleep(forTimeInterval: 0.0005) }
    Thread.sleep(forTimeInterval: 0.012); guard let t = l.withLock({ () -> VoiceRoute.Ticket? in o.freedSeq = Seam.clock; return ticket }) else { return }
    switch end { case .noise: w.route.receive(t, "", busy: true, final: true); case .words: w.route.receive(t, "红色", busy: true, final: true); case .stop: w.route.receive(t, "停", busy: true); case .lost: w.route.failed(w.route.cancelCapture(), "设备变了") } }
  talk.start(); let t0 = DispatchTime.now()
  do { let r = try await w.agent.round(Say("{\"steps\":[\(js(step))],\"done\":true,\"say\":\"ok\"}"), "x", nil) { s in
      if s["do"] as? String == "open_url" { try await w.agent.openOnce { Seam.land("开网页"); w.bump("开") }; return ("打开", true) }
      w.agent.held!.did = w.agent.held!.did; let keep = w.agent.held!.did; _ = keep; let x = try await w.agent.tryOne(s); _ = x; return ("做了", false) }
    o.ok = !r.failed; o.res = r.res.joined(separator: " / ") } catch is CancellationError { o.err = "cancel" } catch let e as Fail { o.err = e.code } catch { o.err = "\(error)" }
  _ = over.first(); sem.signal(); o.ms = Double(DispatchTime.now().uptimeNanoseconds - t0.uptimeNanoseconds) / 1e6
  while !talk.isFinished { await Task.yield(); try? await Task.sleep(nanoseconds: 200_000) }
  o.seams = Seam.names; o.lands = Seam.lands; Seam.end(); if end == .lost || end == .stop || end == .words { } ; w.bye(); check(c, end, &o); return o }
var baseAsks: Int? // 没人说话时这一步本来问几次
func check(_ c: Case, _ end: End, _ o: inout Shot2) { let w = o.w, n = c.done(w), main = o.lands.filter { !$0.clean }
  if o.fired != nil { // 开口以后、说完以前：只许认过号的那一下
    var late = main.filter { $0.seq > o.firedSeq && $0.seq < o.freedSeq }
    // 收尾那一下：最后一次拖动正好到起点、松手也在起点。只拿掉这一下，剩下的照老规矩查
    if c.back, late.last?.what == "拖动", home(w.evs.last { $0.t == .leftMouseDragged }?.p), home(w.evs.last { $0.t == .leftMouseUp }?.p) { late.removeLast(); o.homed = true }
    for x in late where !(x.hold > 0 && x.hold < o.firedSeq) { o.bad.append("开口以后还落地：\(x.what)") }
    if late.count > 1 { o.bad.append("开口以后落地 \(late.count) 下") }
    if late.count == 1, o.fired != "认号后" { o.bad.append("在「\(o.fired!)」开口，还落地了 \(late[0].what)") }
    if end != .noise { let after = main.filter { $0.seq > o.freedSeq }; if !after.isEmpty { o.bad.append("说完了新话，旧步骤还在落地：\(after.map(\.what))") } } }
  if o.fired != nil { for x in ["还前台", "做 AXCancel"] { let k = o.lands.filter { $0.clean && $0.what == x && $0.seq > o.firedSeq && $0.seq < o.freedSeq }.count; if k > 1 { o.bad.append("说话时\(x) \(k) 次") }; if k > 0 { o.tidy += 1 } } } // 还原类的照做，可每样最多一次
  // 只是一声咳嗽、又什么都没碰过：说完一定要接着做成，不能白白丢掉这一步
  if o.fired != nil, end == .noise, !o.ok, !(c.back && c.good(w)), !main.contains(where: { $0.seq < o.freedSeq && !["挪光标", "切到前台", "做 AXScrollToVisible"].contains($0.what) && !$0.refused }) { o.bad.append("什么都没碰过，咳一声就没做成：\(o.res) \(o.err)") }
  // 普通「做」之后、点下去之前又出了声：说完重新核对，会再问一次（宁可多问）；点过“不用再问”的只许问一次；本来不用问的一次都不许问
  if w.asks > (c.name == "按图点要问" ? 1 : baseAsks.map { $0 == 0 ? 0 : $0 + 1 } ?? 2) { o.bad.append("同一件事问了 \(w.asks) 次") }
  if n > c.most { o.bad.append("重复做了：\(n)") }
  if o.ok, !c.good(w) { o.bad.append("说做成了，其实没有") }
  let touched = main.contains { !["挪光标", "切到前台", "写 AXFocused", "做 AXScrollToVisible", "写 AXSelectedTextRange"].contains($0.what) && !$0.refused }
  if !o.ok, o.err.isEmpty, touched, !(o.res.contains("do not just repeat") || o.res.contains("SENT") || o.res.contains("INTERRUPTED") || o.res.contains(" ok")) { o.bad.append("动过了却没说：\(main.map(\.what)) \(o.res)") }
  if Input.shared.held { o.bad.append("还按着") }
  let ds = w.n(.leftMouseDown), us = w.n(.leftMouseUp), kd = w.n(.keyDown), ku = w.n(.keyUp); if ds != us || kd != ku { o.bad.append("按下松开不成对 \(ds)/\(us) \(kd)/\(ku)") }
  // 松手的那一刻，那一点上不能是别的 App 的窗口
  if c.back, let u = w.evs.last(where: { $0.t == .leftMouseUp })?.p, w.d.wins.first(where: { $0.r.contains(u) })?.pid != me { o.bad.append("松在了别的 App 上 \(u)") }
  if o.ms > 6000 { o.bad.append("拖了 \(Int(o.ms)) 毫秒") }
  if !Seam.leaks.isEmpty { o.bad.append("漏了：\(Seam.leaks)") } }
func setup() { let tmp = URL(fileURLWithPath: CommandLine.arguments[1]); Reins.table = { ([], []) }; Reins.pressing = { false }; Reins.gap = 60; Reins.front = { 4321 }; Reins.mine = { false }; Store.fakePace = .fast; Perm.fakeLocked = false; Perm.fakeAX = true; Perm.fakeSecret = false; Place.use(tmp); Turn.at = tmp; Trace.out = tmp.appendingPathComponent("runs"); _ = Latch.news(); Screen.pretend = [Screen(id: 2, bounds: CGRect(x: 0, y: 0, width: 1920, height: 1080), scale: 2, rotation: 0, main: true)]; Safety.fenced = false }
@main enum Boundary { static func main() async {
  setup(); alarm(100); let mode = CommandLine.arguments[2], pick = CommandLine.arguments[3]
  if mode == "plain" { for c in cases where pick == "all" || pick == c.name { let o = await play(c, -1, .noise); let m = o.lands.filter { !$0.clean }
      print("\(c.name)：接缝 \(o.seams.count)，落地 \(m.map(\.what))，做成 \(o.ok && c.good(o.w))，没紧挨认号的 \(m.filter { $0.hold < 0 || !$0.fresh }.map(\.what)) \(o.res) \(o.err) \(o.bad) \(Int(o.ms))ms") } }
  if mode == "extra" { await extras(); print("单项 过 \(passed) 没过 \(failed.count)"); exit(failed.isEmpty ? 0 : 1) }
  if mode == "storm" { let r = await storm(Int(pick)!, UInt64(CommandLine.arguments[4])!); print("并发 种子 \(CommandLine.arguments[4])：\(pick) 局，做到一半开口的 \(r.1) 局，界线后那一下照发 \(r.2) 次，违规 \(r.0)"); exit(r.0 == 0 ? 0 : 1) }
  if mode == "each" { let c = cases.first { $0.name == pick }!, end = End(rawValue: CommandLine.arguments[4])!, base = await { let b = await play(c, -1, .noise); baseAsks = b.w.asks; return b }(), total = base.seams.count; var bad = 0, homed = 0, one = 0, ok = 0, part = 0, runs = 0, miss = 0, twice = 0, tidy = 0
    let part_ = Int(CommandLine.arguments[5])!, of = Int(CommandLine.arguments[6])!; for k in stride(from: 1 + part_, through: max(1, total), by: of) { var o = await play(c, k, end); for _ in 0..<2 where o.fired == nil && o.bad.isEmpty { o = await play(c, k, end) } /* 机器挤的时候，最后一个接缝偶尔碰不上：再试两次，做错的不重来 */; runs += 1; tidy += o.tidy; if o.fired == nil { miss += 1 }; if o.w.asks > 1 { twice += 1 }; if o.ok { ok += 1 } else { part += 1 }; if o.homed { homed += 1 }; if o.fired == "认号后", o.lands.contains(where: { !$0.clean && $0.seq > o.firedSeq && $0.seq < o.freedSeq }) { one += 1 }
      if !o.bad.isEmpty { bad += 1; if bad <= 4 { print("  ✗ \(c.name) \(end.rawValue) 第 \(k) 处「\(o.fired ?? "没触发")」：\(o.bad) \(o.res) \(o.err)") } } }
    print("\(c.name) \(end.rawValue)：\(runs) 处开口，做成 \(ok)，停下 \(part)，认号后照发 \(one)，没触发 \(miss)，问了两次 \(twice)，说话时还原 \(tidy)，违规 \(bad)\(c.back ? "，多拖一下回起点 \(homed)" : "")"); exit(bad == 0 ? 0 : 1) }
  exit(0) } }

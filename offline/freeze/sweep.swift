import AppKit
// 语音冻结和手动暂停、真接管叠在一起，在每个接缝上来一遍。走真小窗：Model → Agent → Hand → Input，最后落在假接收端
enum Mix: String, CaseIterable { case talkPause = "开口再暂停", pauseTalk = "暂停再开口", talkTake = "开口再接管", takeTalk = "接管再开口", takeHold = "接管还按着", talkTalk = "A再B", fixPause = "改口加暂停", fixTime = "改口超时", talkStop = "开口喊停", stopTalk = "点停再开口", talkOnly = "只开口", takeOnly = "只接管" }
// 流水上的记号。哪条线程都能记
final class Diary: @unchecked Sendable { private let l = NSLock(); private var x: [(Int, String)] = [], v: [String: Int] = [:]; var asks: [Int] = [], a: VoiceRoute.Ticket?, b: VoiceRoute.Ticket?, fired: String?
  @discardableResult func note(_ s: String) -> Int { let k = Seam.clock; l.withLock { x.append((k, s)); v[s] = k }; return k }
  func at(_ s: String) -> Int { l.withLock { v[s] ?? -1 } }; var all: [(Int, String)] { l.withLock { x } }
  func ask() { let k = Asked.take(note("问模型")); l.withLock { asks.append(k) } }; var seen: String? { l.withLock { fired } }; func fire(_ s: String) { l.withLock { fired = s } } }
struct Seen3 { var bad: [String] = [], fired: String?, seams = 0, ok = false, homed = false, late = 0, redo = false, kept: String?, old: String?, askOld = false, same = false, next = false, ms = 0.0, tidy = 0, gap = false, boxed = false, again = false; var story = "" }
@MainActor func mixOne(_ c: Case, _ k: Int, _ m: Mix, _ word: String) async -> Seen3 {
  var o = Seen3(); let d = Diary(), t0 = DispatchTime.now(); Dog.pat("\(c.name)·\(m.rawValue)·「\(word)」第 \(k) 处", d); let L = Fingers.left; Knob.fix = [.fixPause, .fixTime].contains(m) ? 40_000_000 : 10_000_000_000
  let needsLook = ["按图点", "拖动", "按图点要问", "点做", "拖动被盖", "拖动路过"].contains(c.name); var step: [String: Any] = [:], named = "", looked = true; let inside = k % 2 == 0 // 他点的是目标窗口里头，还是别的窗口
  func now(_ w: World) -> String { var s = step; if !named.isEmpty { s["id"] = w.id(named) }; return reply([s]) }
  let fire: (World, String) -> Void = { w, name in d.fire(name); let route = w.route; guard !Thread.isMainThread else { d.note("主线程上的接缝"); return }
    func open(_ s: String) -> VoiceRoute.Ticket { let over = !w.agent.running; let t = route.begin(); d.note("开口" + s); if over { d.note("开口时已经收尾") }; return t } // 任务刚返回、小窗还没记上做完的那几微秒里开口：这句交不进去，单独数
    func click(_ ms: Int, _ s: String, _ f: @escaping @MainActor () -> Void) { let q = DispatchSemaphore(value: 0); DispatchQueue.main.async { MainActor.assumeIsolated { f() }; d.note(s); q.signal() }; _ = q.wait(timeout: .now() + .milliseconds(ms)) }
    func take() { Hook.later { w.agent.reins.human(.all, "mouse down", at: inside ? CGPoint(x: 450, y: 500) : CGPoint(x: 1200, y: 600)); d.note("接管") } }
    switch m {
    case .talkOnly: d.a = open("A")
    case .talkPause: d.a = open("A"); click(1000, "点暂停") { rig!.m.pause() }
    case .pauseTalk: click(1000, "点暂停") { rig!.m.pause() }; d.a = open("A")
    case .talkTake: d.a = open("A"); take()
    case .takeTalk: take(); d.a = open("A")
    case .takeOnly: take()
    case .takeHold: Fingers.note(L, true); take(); d.a = open("A")
    case .talkTalk: d.a = open("A"); d.b = open("B")
    case .fixPause: d.a = open("A"); route.receive(d.a!, "改成", busy: true); click(1000, "点暂停") { rig!.m.pause() }
    case .fixTime: d.a = open("A"); route.receive(d.a!, "改成", busy: true)
    case .talkStop: d.a = open("A"); let a = d.a!; Hook.later { route.receive(a, "停", busy: true); d.note("喊停") } // 识别在另一条线程上：发事件的那把锁里不能自己叫自己
    case .stopTalk: click(40, "点停") { rig!.m.stop() }; d.a = open("A") }
    d.note("都到齐") }
  let r = Rig(front: c.front, look: needsLook) { n, _, w in d.ask(); if n == 1 { let s = now(w); Seam.start(k) { fire(w, $0) }; return s }; if c.done(w) + web(c) > 0 { return enough }; if needsLook, looked { looked = false; return reply([["do": "look"]], done: false) }; looked = true; return now(w) }
  rig = r; let w = r.w, keep = w.agent.confirm; step = c.step(w); w.agent.confirm = keep; if c.name == "滚轮" { try! w.hand.read() }; if c.name == "开网页" { step["url"] = "https://example.com/" }; if let i = step["id"] as? Int { named = w.hand.nodes[i].name }
  let lastPassed = Seam.lands.count; _ = lastPassed; r.yes(); r.start(); func land() -> [Seam.Land] { Seam.lands.filter { !$0.clean } }
  _ = await r.until(4) { d.at("都到齐") >= 0 || !r.m.busy }; o.fired = d.seen; var free = Int.max, block = d.at("开口A"); let first = d.at("都到齐")
  if o.fired != nil { if first < 0 { o.bad.append("记号没到齐") }
    if [.talkTake, .takeTalk, .takeHold, .takeOnly].contains(m) { _ = await r.until(1) { d.at("接管") >= 0 } }
    if [.stopTalk].contains(m) { _ = await r.until(1) { d.at("点停") >= 0 }; block = min(max(block, 0), d.at("点停")) }
    func held(_ s: String) async { if r.m.busy { let y = await r.until(1.5) { r.m.hold == .yes || !r.m.busy || !w.agent.running /* 已经没做成、收场了，只是在等他说完 */ }; if !y { o.bad.append("\(s)：该停住没停住 \(r.m.hold)") } } }
    func still(_ s: String) { if r.m.busy, r.m.hold == .no { o.bad.append("\(s) 把手动暂停解开了") } }
    func over(_ s: String) { r.hear(s == "B" ? d.b : d.a, s == "B" ? "" : word, final: true); d.note("说完" + s); DispatchQueue.main.async { d.note("交到" + s) } /* 定稿要排队经过主线程才到任务手里：到了以后才谈得上“还拿旧的去问” */ }
    switch m {
    case .talkOnly: await r.pass(12); free = d.note("放开"); over("A")
    case .talkPause: await held("开口再暂停"); await r.pass(6); over("A"); await r.pass(12); still("A 说完"); free = d.note("放开"); r.m.resume()
    case .pauseTalk: await held("暂停再开口"); await r.pass(4); r.m.resume(); d.note("点继续"); await r.pass(12); free = d.note("放开"); over("A")
    case .talkTake, .takeTalk: await r.pass(12); _ = await r.until(1) { r.m.status != "看界面…" } /* 钟要往前拨 5 秒：别拨在它读界面的半当中，那会当成界面一直没稳下来 */; VT.add(5000); await r.pass(6); free = d.note("放开"); over("A")
    case .takeOnly: await r.pass(12); _ = await r.until(1) { r.m.status != "看界面…" }; VT.add(2000); await r.pass(6); VT.add(3000)
    case .takeHold: await r.pass(12); _ = await r.until(1) { r.m.status != "看界面…" }; VT.add(2000); await r.pass(6); o.late = w.n(.leftMouseUp); d.note("他松手"); Fingers.note(L, false); _ = await r.until(1) { r.m.status != "看界面…" }; VT.add(2000); await r.pass(4); free = d.note("放开"); over("A")
    case .talkTalk: await r.pass(6); over("A"); await r.pass(12); free = d.note("放开"); over("B")
    case .fixPause: await r.pass(70); await held("改口加暂停"); still("超时"); over("A"); await r.pass(12); still("A 说完"); free = d.note("放开"); r.m.resume()
    case .fixTime: await held("改口超时"); r.m.resume(); d.note("点继续"); await r.pass(12); free = d.note("放开"); let live = r.m.busy && w.agent.running; over("A"); if word == "红色的那个", live { await held("交不进去的话说完"); await r.pass(12); if r.m.busy, w.agent.running, !r.m.lines.contains(where: { $0.text.contains("没能算进来") }) { o.bad.append("停下了却没说为什么") }; o.again = r.m.hold == .yes; free = d.note("再点继续"); r.m.resume() }
    case .talkStop, .stopTalk: if m == .talkStop { _ = await r.until(1) { d.at("喊停") >= 0 } }; _ = await r.until(2) { !r.m.busy }; await r.pass(6); r.hear(d.a, m == .talkStop ? "停，打开别的" : "", final: true); d.note("说完A"); await r.pass(20) }
  }
  if !(await r.idle(6)) { o.bad.append("没收场 \(r.m.hold) \(r.m.status)"); r.m.stop(); _ = await r.idle(1) }
  o.seams = Seam.names.count; let main = land(), n = c.done(w) + web(c); o.ok = r.m.result?.1 == true; o.homed = false
  if o.fired != nil, first >= 0 {
    var late = main.filter { $0.seq > block && $0.seq < free }
    if c.back, ![.talkStop, .stopTalk, .talkTake, .takeTalk, .takeHold].contains(m), late.last?.what == "拖动", home(w.evs.last { $0.t == .leftMouseDragged }?.p), home(w.evs.last { $0.t == .leftMouseUp }?.p) { late.removeLast(); o.homed = true }
    for x in late where !(x.hold > 0 && x.hold < block) { o.bad.append("挡着的时候还落地：\(x.what)") }; if late.count > 1 { o.bad.append("挡着的时候落地 \(late.count) 下") }; if late.count == 1 { if o.fired != "认号后" { o.bad.append("在「\(o.fired!)」挡住，还落地了 \(late[0].what)") }; o.redo = true }
    // 放开以后的新动作，必须是重新问过模型的。只有没话要说的一声响，才许接着做原来那一步
    // 他点在别的窗口上、这一步还没碰过东西：等他停手以后接着做，是原来就有的规矩（和说话无关）
    let took = [.talkTake, .takeTalk, .takeHold].contains(m), fresh = !main.contains { $0.seq < block && !$0.refused && !["挪光标", "切到前台", "做 AXScrollToVisible", "写 AXFocused"].contains($0.what) }
    let quiet = word.isEmpty && ([.talkOnly, .talkTalk].contains(m) || took && !inside && fresh), told = word == "红色的那个" && [.talkOnly, .talkPause, .pauseTalk, .talkTake, .takeTalk, .takeHold, .talkTalk].contains(m), heardAt = r.b.asked.dropFirst(needsLook ? 1 : 0).firstIndex { $0.contains(word) }.map { $0 - (needsLook ? 1 : 0) }, next = told ? heardAt.flatMap { d.asks.indices.contains($0) ? d.asks[$0] : nil } ?? Int.max : d.asks.first { $0 > (o.again ? d.at("说完A") : block) } ?? Int.max /* 又停过一次：得是那以后重新问的 */, after = main.filter { $0.seq > free }; if m == .takeOnly { let z = d.at("接管"), ask = d.asks.first { $0 > z } ?? Int.max; o.kept = main.first { $0.seq > z && $0.seq < ask && !($0.hold > 0 && $0.hold < z) }?.what }
    else if !quiet, let x = after.first(where: { $0.seq < next }) { if took, word.isEmpty { let e = mono(); o.old = x.what; o.askOld = true; _ = e } else { o.bad.append("放开以后旧步骤接着做：\(x.what)") } }
    if told { if heardAt == nil { if r.m.input.contains(word), r.m.result?.1 == false { o.boxed = true } else if d.at("开口时已经收尾") >= 0 { o.gap = true } else { o.bad.append("他说的话没送到模型") } }; if let z = d.asks.first(where: { $0 > d.at("交到" + (m == .talkTalk ? "B" : "A")) }), heardAt != nil, z < next { o.bad.append("说了新话以后，旧任务又没带着这句去问了一次") } } // 送到的那次之前，不许拿旧情况再问
    for x in ["还前台", "做 AXCancel"] { let k = Seam.lands.filter { $0.clean && $0.what == x && $0.seq > block && $0.seq < free }.count; if k > 1 { o.bad.append("挡着的时候\(x) \(k) 次") }; if k > 0 { o.tidy += 1 } } // 只是还原，照做；可每样最多一次
    if [.talkStop, .stopTalk].contains(m) { if !after.isEmpty || r.m.result?.1 == true && main.contains(where: { $0.seq > block }) { o.bad.append("喊停以后还动了") }; if d.asks.contains(where: { $0 > d.at("说完A") && d.at("说完A") > 0 }) { o.bad.append("喊停以后又去问模型") } }
    else { if n == 0, !(main.contains { $0.what == "鼠标按下" }) { o.bad.append("最后没做成，也没说：\(r.m.result as Any)") }; if r.m.hold != .no { o.bad.append("收场了还显示停着") } }
    if m == .fixTime, word == "红色的那个", r.b.asked.contains(where: { $0.contains(word) }) { o.bad.append("作废的话还是进了任务") }
    if m == .takeHold, main.contains(where: { $0.seq > block && $0.seq < d.at("他松手") && !($0.hold > 0 && $0.hold < block) }) { o.bad.append("他按着的时候还在动") }
  } else if k > 0, first < 0 { o.bad.append("没触发") }
  if n > c.most { o.bad.append("重复做了 \(n)") }; // 任务正好收尾时插进来、模型没看到的话，会另起一件（原来就有的规矩）。只许就这一件、只许是他说的那句、喊停以后不许
  let more = r.m.tasks.jobs.map(\.title).filter { $0 != "点一下" }; if r.m.tasks.jobs.count != 1, ![.talkStop, .stopTalk].contains(m), more == [word], !r.b.asked.prefix(d.asks.count - 1).contains(where: { $0.contains(word) }) { o.next = true } else if r.m.tasks.jobs.count != 1 { o.bad.append("多出了任务 \(r.m.tasks.jobs.map(\.title))") }
  if Input.shared.held { o.bad.append("还按着 \(Input.shared.holding)") }
  let ds = w.n(.leftMouseDown), us = w.n(.leftMouseUp), kd = w.n(.keyDown), ku = w.n(.keyUp), lent = m == .takeHold ? 1 : 0; if ds - us < 0 || ds - us > lent || kd != ku { o.bad.append("按下松开不成对 \(ds)/\(us) \(kd)/\(ku)") }
  if c.back, [.talkOnly, .talkTalk, .fixTime, .talkPause, .pauseTalk, .fixPause].contains(m), let u = w.evs.last(where: { $0.t == .leftMouseUp })?.p, w.d.wins.first(where: { $0.r.contains(u) })?.pid != me { o.bad.append("松在了别的 App 上 \(u)") }
  if !Seam.leaks.isEmpty { o.bad.append("漏了 \(Seam.leaks)") }
  if !o.bad.isEmpty { o.story = (Seam.lands.map { ($0.seq, $0.what) } + d.all.map { ($0.0, "【\($0.1)】") }).sorted { $0.0 < $1.0 }.suffix(26).map(\.1).joined(separator: " ") + " 结果 \(r.m.result as Any)" }
  Fingers.note(L, false); await r.end(); rig = nil
  if o.askOld { var q = await mixOne(c, k, .takeOnly, ""); for _ in 0..<2 where q.kept == nil { redone += 1; q = await mixOne(c, k, .takeOnly, "") } /* 对照偶尔会先多问一次模型再动手（两百多次里一次，12-25 查清）：三遍都不接着做，才算“没人说话时不会” */; if q.kept == nil { o.bad.append("放开以后旧步骤接着做：\(o.old!)，没人说话时不会") } else { o.same = true } }
  o.ms = Double(DispatchTime.now().uptimeNanoseconds - t0.uptimeNanoseconds) / 1e6; return o }
// 看门：一局卡住 8 秒就说清卡在哪，不空等
enum Dog { private static let l = NSLock(); private static var at = Date(), what = "", d: Diary?
  static func pat(_ s: String, _ x: Diary? = nil) { l.withLock { at = Date(); what = s; if let x { d = x } } }
  static func start(_ stay: Double) { Thread.detachNewThread { while true { Thread.sleep(forTimeInterval: 0.2); let x: (String, Diary?)? = l.withLock { Date().timeIntervalSince(at) > 8 ? (what, d) : nil }; if let x { print("  卡住 \(x.0)「\(x.1?.seen ?? "")」 \((Seam.lands.map { ($0.seq, $0.what) } + (x.1?.all ?? []).map { ($0.0, "【\($0.1)】") }).sorted { $0.0 < $1.0 }.suffix(24).map(\.1).joined(separator: " "))"); fflush(stdout); Thread.sleep(forTimeInterval: stay); _exit(3) } } } } }
@MainActor var rig: Rig?
@MainActor var redone = 0 // “只接管”那局对照重来过几次
func web(_ c: Case) -> Int { c.name == "开网页" ? Seam.lands.filter { $0.what == "开网页" }.count : 0 }
@main enum Wiring { @MainActor static func main() async { setvbuf(stdout, nil, _IOLBF, 0); setup(); alarm(170); let A = CommandLine.arguments, mode = A[2]
  if mode == "panel" { if A.count > 4 { shard = (Int(A[3])!, Int(A[4])!) }; await panels() }
  if mode == "follow" { if A.count > 4 { shard = (Int(A[3])!, Int(A[4])!) }; await follows() }
  if mode == "see" { if A.count > 4 { shard = (Int(A[3])!, Int(A[4])!) }; await seen() }
  if mode == "reflex" { if A.count > 4 { shard = (Int(A[3])!, Int(A[4])!) }; await reflex() }
  if mode == "steady" { if A.count > 4 { shard = (Int(A[3])!, Int(A[4])!) }; await steadies() }
  if mode == "soak" { alarm(3500); await soak(Int(A[3])!, UInt64(A[4])!) }
  if mode == "page" { if A.count > 4 { shard = (Int(A[3])!, Int(A[4])!) }; await pages() }
  if mode == "target" { if A.count > 4 { shard = (Int(A[3])!, Int(A[4])!) }; await targets() }
  if mode == "vision" { if A.count > 4 { shard = (Int(A[3])!, Int(A[4])!) }; await visions() }
  if mode == "mix" { Seam.offMain = true; Dog.start(ProcessInfo.processInfo.environment["STAY"].flatMap(Double.init) ?? 0); let c = cases.first { $0.name == A[3] }!, from = Int(A[4])!, by = Int(A[5])!, mixes = A.count > 6 ? A[6].split(separator: ",").compactMap { Mix(rawValue: String($0)) } : Mix.allCases.filter { $0 != .takeOnly }, words = ["", "红色的那个", "继续"]
    let base = await mixOne(c, -1, .talkOnly, ""); if !base.bad.isEmpty { print("  ✗ \(c.name) 没人说话时就不对 \(base.bad) \(base.story)") }; var total = 0.0, runs = 0, bad = 0, one = 0, homed = 0, same = 0, next = 0, slow = 0.0, tidy = 0, gap = 0, boxed = 0, again = 0, per: [String: Int] = [:]
    var redo = 0; for (j, m) in mixes.enumerated() { for k in stride(from: 1 + (from + j) % by, through: max(1, base.seams), by: by) { let word = words[(k / max(1, by) + j) % 3]; var o = await mixOne(c, k, m, word); for _ in 0..<2 where o.bad == ["没触发"] { redo += 1; o = await mixOne(c, k, m, word) } /* 最后一两个接缝机器忙时偶尔走不到：没插上话就等于没测，重来 */; runs += 1; total += o.ms; slow = max(slow, o.ms); if o.redo { one += 1 }; if o.homed { homed += 1 }; if o.same { same += 1 }; tidy += o.tidy; if o.gap { gap += 1 }; if o.boxed { boxed += 1 }; if o.again { again += 1 }; if o.next { next += 1 }; if o.ms > 1500 { print("  慢 \(m.rawValue) 第 \(k) 处「\(o.fired ?? "")」\(Int(o.ms)) 毫秒") }; if !o.bad.isEmpty { bad += 1; per[m.rawValue, default: 0] += 1; if per[m.rawValue]! <= 2 { print("  ✗ \(c.name)·\(m.rawValue)·「\(words[(k / max(1, by) + j) % 3])」第 \(k) 处「\(o.fired ?? "没触发")」\(o.bad) \(o.story)") } } } }
    print("\(c.name)：接缝 \(base.seams)，跑了 \(runs) 局，界线前那一下照发 \(one)，多拖一下回起点 \(homed)，和没人说话时一样照做 \(same)，收尾时插的话另起一件 \(next)，说话时还原 \(tidy)，收尾那几微秒开口没接住 \(gap)，没做成时留在输入框 \(boxed)，交不进去的话又停下一次 \(again)，没走到重来 \(redo)，对照重来 \(redone)，主线程上略过 \(Seam.skipped)，最慢 \(Int(slow)) 毫秒，平均 \(Int(total / Double(max(1, runs))))，违规 \(bad) \(per)"); fflush(stdout); _exit(bad == 0 && base.bad.isEmpty && Seam.leaks.isEmpty ? 0 : 1) }
  print("接线 过 \(passed) 没过 \(failed.count) 漏 \(Seam.leaks)"); fflush(stdout); _exit(failed.isEmpty && Seam.leaks.isEmpty ? 0 : 1) } }

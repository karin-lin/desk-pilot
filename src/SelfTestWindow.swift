// 自检：按下前再认一次窗口；听不见他、或者焦点说不准，就停下，不换输入位置。
// 全部用假桌面、假事件接收器、假时钟、合成的窗口清单：不真发、不抢前台、不开窗口、不截他的屏幕。弹出来的框、密码框都是模拟的。
// 真 App 弹框要多久、系统到底把按下送给了哪扇窗，真机上都没验过，别把这里过了当成真机过了。
import AppKit

extension SelfTest {
  #if TESTING
  // 窗口怎么变
  enum WChange: String, CaseIterable { case mine = "同一个 App 弹框", other = "别的 App 弹框", grab = "别的 App 弹框并抢到最前面", away = "窗口挪走", nudge = "窗口挪了一点" }
  // 什么时候变
  enum WWhen: String, CaseIterable { case early = "刚开始滑", arrive = "刚滑到", gap = "最后一次检查之后", after = "刚按下", later = "按下后看过一眼之后" }
  // 假桌面上发生的事，一件一件按先后记下来，每件都带着那一刻起点、落点上是哪扇窗。裁判只看这本账，不问被测代码怎么想
  final class WStage { enum Kind: String { case read, move, down, drag, up, wheel, end } // read：被测代码读了一次窗口清单
    struct Look: Equatable { let top: Int, own: Int, r: CGRect } // 最上面是几号窗；目标 App 自己的是几号；1 号窗此刻在哪儿
    struct Beat { let kind: Kind, p: CGPoint, a: Look, z: Look }
    let d = Hand.Desk(), me: pid_t, home: CGRect, a: CGPoint, z: CGPoint, l = NSLock() // l：按下以后那一眼在另一条线上，也往账上记
    var beats: [Beat] = [], changed = false, when: (WStage, Kind) -> Bool = { _, _ in false }, change: (WStage) -> Void = { _ in }, each: ((WStage, Kind, CGPoint) -> Void)?
    init(_ me: pid_t, _ home: CGRect) { self.me = me; self.home = home; a = CGPoint(x: home.minX + 401, y: home.minY + 301); z = CGPoint(x: home.minX + 521, y: home.minY + 301); d.front = 77
      d.veil = Self.veil; d.wins = [Hand.Desk.Win(pid: 77, num: 2, r: home.offsetBy(dx: 60, dy: 60), name: "别人"), Hand.Desk.Win(pid: me, num: 1, r: home, name: "A")]; d.read = { [weak self] in self?.note(.read) } }
    // 跟手小图（层级 500）不接鼠标，不算窗口
    func look(_ q: CGPoint) -> Look { let ws = d.wins.filter { $0.layer < 500 && !$0.clear }, one = ws.first { $0.num == 1 }; return Look(top: ws.first { $0.r.contains(q) }?.num ?? 0, own: ws.first { $0.pid == me && $0.r.contains(q) }?.num ?? 0, r: one?.r ?? .null) }
    // 真机上常年铺在最上面的三层：远程控制软件在两块屏上各一层，程序坞在主屏上一层。都盖满整块屏，都不接鼠标
    static let veil = [Hand.Desk.Win(pid: 958, num: 801, r: SelfTest.two[0].bounds, name: "远程控制", layer: 2_147_483_631, clear: true), .init(pid: 958, num: 802, r: SelfTest.two[1].bounds, name: "远程控制", layer: 2_147_483_631, clear: true), .init(pid: 745, num: 803, r: SelfTest.two[0].bounds, name: "程序坞", layer: 20, clear: true)]
    func note(_ k: Kind, _ p: CGPoint = .zero) { let b = Beat(kind: k, p: p, a: look(a), z: look(z)); l.withLock { beats.append(b) }; each?(self, k, p); if k != .end, !changed, when(self, k) { changed = true; change(self) } }
    func hear(_ e: CGEvent) { let k: Kind; switch e.type { case .mouseMoved: k = .move; case .leftMouseDown, .rightMouseDown: k = .down; case .leftMouseDragged: k = .drag; case .leftMouseUp, .rightMouseUp: k = .up; case .scrollWheel: k = .wheel; default: return }; note(k, e.location) }
    func n(_ k: Kind) -> Int { l.withLock { beats.reduce(0) { $1.kind == k ? $0 + 1 : $0 } } }
    var reads: Int { beats.prefix { $0.kind != .down }.filter { $0.kind == .read }.count } // 按下之前读过几次窗口清单
    func shift(_ dx: CGFloat, _ dy: CGFloat) { d.wins = d.wins.map { w in w.num == 1 ? Hand.Desk.Win(pid: w.pid, num: 1, r: w.r.offsetBy(dx: dx, dy: dy), name: w.name) : w } }
    func hit(_ c: WChange, _ box: CGRect) { switch c {
      case .mine: d.wins.insert(Hand.Desk.Win(pid: me, num: 9, r: box, name: "A", title: "确定吗"), at: 0)
      case .other: d.wins.insert(Hand.Desk.Win(pid: 88, num: 9, r: box, name: "通知"), at: 0)
      case .grab: d.wins.insert(Hand.Desk.Win(pid: 88, num: 9, r: box, name: "通知"), at: 0); d.front = 88
      case .away: shift(0, home.height + 100)
      case .nudge: shift(12, 9) } } }
  // 一次动作的结果：做成什么样、为什么、要不要先看新画面、有没有还按着
  struct WRun { let s: WStage, status: String, code: String, note: String, mustLook: Bool, held: Bool, out: [String: Any] }
  struct WDice { var s: UInt64; mutating func roll(_ n: Int) -> Int { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return Int(s % UInt64(n)) } } // 种子写死，每次掷出来都一样

  // 裁判。九条规矩，任何一条不对就写一句
  static func judge(_ r: WRun, drag: Bool = false, twice: Bool = false) -> [String] { var bad: [String] = []; let s = r.s, b = s.beats, good = WStage.Look(top: 1, own: 1, r: s.home)
    func start(_ i: Int) -> Bool { b[i].a == good }; func goal(_ i: Int) -> Bool { !drag || (b[i].z.top == 1 && b[i].z.own == 1) }; func all(_ k: WStage.Kind) -> [Int] { b.indices.filter { b[$0].kind == k } }
    let downs = all(.down), ups = all(.up), drags = all(.drag), moves = all(.move), end = b.count - 1
    // 一、每一下按之前，光标到位以后必须又看过一次；最后那一眼要是已经不对，就不许按。二、按下以后紧接着再看一眼；那一眼不对就得说“说不准”、带上原因、不再接着动
    for i in downs { let seen = b[..<i].lastIndex { $0.kind == .read } ?? -1, moved = b[..<i].lastIndex { $0.kind == .move || $0.kind == .up } ?? -1
      if seen < moved { bad.append("按下前没有再看一次") } else if seen >= 0, !start(seen) || !goal(seen) { bad.append("看得见不对，还是按了") }
      if b[i + 1].kind != .read { bad.append("按下后没有马上再看") } else if !start(i + 1) { if r.status != "unknown" || r.note.isEmpty { bad.append("按下后看得出变了，却报 \(r.status)") }; if b[(i + 1)...].contains(where: { $0.kind == .down || $0.kind == .drag }) { bad.append("已经说不准了还接着动") } } }
    // 三、按在别处、放在别处的，绝不许说做完了，也不许说一点没做
    let astray = downs.contains { !start($0) } || ups.contains { drag && b[$0].p == s.z && !goal($0) }; if astray, r.status != "unknown" { bad.append("落在了别处，却报 \(r.status)") }
    // 四、按下和抬起成对，最后什么都没按着。五、拖到头松手，前后都看过一眼
    if downs.count != ups.count || r.held { bad.append("按下 \(downs.count) 次、抬起 \(ups.count) 次，还按着：\(r.held)") }; if !drags.isEmpty, let u = ups.last, b[u - 1].kind != .read || (goal(u - 1) && b[u + 1].kind != .read) { bad.append("松手前后没有都看一眼") }
    // 九、松手前那一眼，落点最上面已经是别的 App 的、起点还好好的，就不许松在落点
    if !drags.isEmpty, let u = ups.last, b[u].p == s.z, b[u - 1].z.top != b[u - 1].z.own, b[u - 1].a.top == b[u - 1].a.own { bad.append("看得出落点是别的 App 的，还松在那儿") }
    // 六、说不准的、做了一半的、光标都滑过去了才认出不对的，都要先看新画面
    if r.status == "unknown" || r.status == "partial" || (r.status == "rejected" && !moves.isEmpty && ["covered", "stale_frame"].contains(r.code)), !r.mustLook { bad.append("没要求先看新画面") }
    // 七、没做完要有道理：起点、落点确实被动过，或者前台确实换了
    if r.status != "completed", !(s.changed && (!start(end) || !goal(end) || s.d.front != s.me)) { bad.append("什么都没碍着，却没做完：\(r.status) \(r.code)") }
    // 八、话要对得上：说做完就真做完了，说没做就一下都没按
    switch r.status { case "completed": if downs.count != (twice ? 2 : 1) || (drag && (drags.isEmpty || b[ups.last ?? 0].p != s.z)) { bad.append("说做完了，其实没做完") }
    case "rejected": if !downs.isEmpty || !["covered", "stale_frame", "focus_lost"].contains(r.code) { bad.append("说没做，可是按了 \(downs.count) 下，原因 \(r.code)") }
    case "unknown", "partial": break
    default: bad.append("结果是 \(r.status) \(r.code)") }
    return bad }
  #endif

  static func window(_ t: (String, Bool) -> Void) {
    #if TESTING
    let tidy = quiet("window"), down = Input.shared.isDown, b = Bench(.shared), hand = Hand(NSRunningApplication.current), me = hand.pid; Screen.pretend = two
    let sink = Input.shared.sink!, cursor = Input.shared.cursor; var stage: WStage?, haste = 0.0 // haste：假时钟。每问一次光标在哪，就往前拨这么多毫秒，慢档也不用真等
    Input.shared.sink = { e, pid in stage?.hear(e); sink(e, pid) }; Input.shared.cursor = { if haste > 0 { monoAhead += haste }; return cursor() }
    func wall() -> Double { mono() - monoAhead }; func drain() { let t = wall(); while Peek.busy > 0, wall() - t < 5000 { usleep(2_000) } }; Motions.gap = 5000 // 自检机忙的时候两下之间会隔得久，只在专测那一条里用真的限度
    defer { drain(); Motions.gap = 450; tidy(); Screen.pretend = nil; Hand.desk = nil; Perm.fakeNoScreen = false; Perm.fakeSecret = false; Input.shared.sink = nil; Input.shared.cursor = { CGEvent(source: nil)?.location }; Input.shared.isDown = down }
    let homes = [CGRect(x: 100, y: 100, width: 800, height: 600), CGRect(x: -1800, y: -200, width: 1600, height: 900)], sides = ["主屏", "左边副屏"], sheets = homes.map { paper(Int($0.width / 2), Int($0.height / 2)) }, paces: [(Pace, String)] = [(.fast, "快"), (.balanced, "正常"), (.deliberate, "慢")]
    var serial = 0, count = 0, names = Set<String>(), last: [String: Int] = [:], total: [String: Int] = [:] // last：没有变化的时候，按下之前读几次窗口清单；total：一共记下几件事
    func tell(_ name: String, _ bad: [String]) { count += 1; let twin = !names.insert(name).inserted, ok = bad.isEmpty && !twin; t(ok ? name : "\(name)：\(twin ? "名字重了；" : "")\(bad.count) 处不对，\(bad.prefix(4).joined(separator: "；"))", ok) }
    func set(_ p: Pace) { Store.fakePace = p; haste = p == .fast ? 0 : p == .balanced ? 30 : 100 }
    func around(_ q: CGPoint) -> CGRect { CGRect(x: q.x - 55, y: q.y - 40, width: 110, height: 80) } // 盖住这一点，盖不到另一头
    func at(_ w: WWhen, _ reads: Int) -> (WStage, WStage.Kind) -> Bool { switch w {
      case .early: return { s, k in k == .move && s.n(.move) == 1 }
      case .arrive: return { s, k in k == .move && s.beats.reduce(0) { $1.kind == .move && $1.p == s.a ? $0 + 1 : $0 } == 2 }
      case .gap: return { s, k in k == .read && s.n(.down) == 0 && s.n(.read) == reads }
      case .after: return { _, k in k == .down }
      case .later: return { s, k in k == .read && s.n(.down) == 1 } } }
    // 该是什么结果、该按几下：独立写死的，不从被测代码里来
    func expect(_ w: WWhen, _ c: WChange, drag: Bool, twice: Bool) -> (String, Int) { switch w { case .early, .arrive: return ("rejected", 0); case .gap, .after: return ("unknown", 1); case .later: return twice ? ("partial", 1) : drag && c == .away ? ("unknown", 1) : ("completed", 1) } }
    func differs(_ r: WRun, _ want: (String, Int)) -> [String] { (r.s.changed ? [] : ["变化没撞上"]) + (r.status == want.0 && r.s.n(.down) == want.1 ? [] : ["要 \(want.0)、按 \(want.1) 下，得 \(r.status) \(r.code)、按 \(r.s.n(.down)) 下"]) }
    func begin(_ s: WStage) { drain(); b.wipe(); b.hook = nil; b.move(nil); b.stuck = nil; b.put(CGPoint(x: s.a.x - 30, y: s.a.y - 26)); Hand.desk = s.d; stage = s }

    let fake = AXUIElementCreateApplication(99999) // 没有这个进程：叫它做什么都不会有事
    func thing(_ role: String, _ name: String) -> Target { var t = Target(); t.role = role; t.names = [name]; t.edit = role == "TextField"; return t }

    // Claude Code 那条路
    let ops: [(op: String, word: String, drag: Bool, twice: Bool)] = [("click", "单击", false, false), ("double_click", "双击", false, true), ("right_click", "右键", false, false), ("hold", "按住", false, false), ("drag", "拖动", true, false)]
    let line: [[Double]] = [[200, 150], [260, 150]]
    func step(_ op: String) -> [String: Any] { op == "drag" ? ["do": "drag", "label": "取消", "path": line] : op == "hold" ? ["do": "hold", "x": 200, "y": 150, "label": "取消", "ms": 40] : ["do": op, "x": 200, "y": 150, "label": "取消"] }
    func screen(_ s: WStage, _ side: Int, window: Bool = true, wins has: Set<Int>? = nil) -> (Controller, String) { let c = Controller(), i = sheets[side], m = Map(display: Screen.pick(nil, homes[side], two)!.id, region: homes[side], px: CGSize(width: i.width, height: i.height)), wins: Set<Int> = has ?? (window ? [1] : [1, 2])
      c.canSeeOwner = true; c.canSeeKeys = true; begin(s); hand.did = Did(); c.pretend(hand, at: { 1 }) { (i, m) }; c.fakeWins = wins; hand.grants.waive("lend"); return (c, c.pretend(i, m, window: window, wins: wins)) }
    func send(_ c: Controller, _ steps: [[String: Any]], _ frame: String) -> [String: Any] { serial += 1; let id = "w\(serial)"; switch wait(9000, { try await c.act(["actionId": id, "frameId": frame, "steps": steps]) }) { case .success(let o)?: return o; case .failure(let e)?: return ["status": "refused", "code": (e as? Err)?.code ?? (e as? Fail)?.code ?? "\(e)"]; case nil: return ["status": "卡死"] } }
    func act(_ s: WStage, _ c: Controller, _ steps: [[String: Any]], _ frame: String) -> WRun { let o = send(c, steps, frame); s.note(.end); stage = nil; let one = (o["steps"] as? [[String: Any]])?.first ?? [:], p = one["progress"] as? [String: Any] ?? [:]
      return WRun(s: s, status: o["status"] as? String ?? "", code: one["code"] as? String ?? o["code"] as? String ?? "", note: p["note"] as? String ?? "", mustLook: c.reins.mustLook, held: Input.shared.held, out: o) }
    func cc(_ op: String, _ side: Int, _ prep: (WStage) -> Void = { _ in }) -> WRun { let s = WStage(me, homes[side]); prep(s); let (c, f) = screen(s, side); return act(s, c, [step(op)], f) }

    // 小窗那条路：按坐标点、连点两下、画一笔，还有按编号按不动时退到真鼠标
    let mini: [(op: String, word: String, drag: Bool, twice: Bool)] = [("click_at", "单击", false, false), ("double", "双击", false, true), ("draw", "画一笔", true, false), ("button", "按编号退到真鼠标", false, false), ("open", "按编号双击退到真鼠标", false, true)]
    let tap: [String: Any] = ["do": "click_at", "x": 200, "y": 150, "label": "取消"]
    func small(_ op: String, _ side: Int, strokes: Int = 1, _ prep: (WStage, Agent) -> Void = { _, _ in }) -> (r: WRun, a: Agent) { let s = WStage(me, homes[side]), a = Agent(), i = sheets[side], spot = CGRect(x: s.a.x - 20, y: s.a.y - 10, width: 40, height: 20); s.d.shot = { i }; s.d.box = { _ in spot }; s.d.what = { _ in thing("Button", "取消") }; a.reins.sees = { true }; begin(s); a.pretend(hand, i, homes[side])
      let h = a.held!, paths = (0..<strokes).map { k in line.map { [$0[0], $0[1] + Double(k * 10)] } }; h.did = Did(); h.ask = { _, _, _ in 0 }; prep(s, a); Perm.fakeNoScreen = ["button", "open"].contains(op); defer { Perm.fakeNoScreen = false }
      let r = wait(9000) { switch op { case "click_at": _ = try await a.tryOne(tap); case "draw": _ = try await a.tryOne(["do": "draw", "paths": paths]); case "double": try await h.click(s.a, label: "取消", count: 2); case "open": try await h.double(Node(el: fake, role: "Button", name: "取消", value: "", depth: 1)); case "scroll": _ = try await a.tryOne(["do": "scroll", "dir": "down", "pages": 1]); default: try await h.press(Node(el: AXUIElementCreateApplication(99999), role: "Button", name: "取消", value: "", depth: 1)) } }
      s.note(.end); stage = nil; let did = h.did; var status = "卡死"; if case .success? = r { did.finish(); status = did.effect == "unknown" ? "unknown" : "completed" } else if case .failure? = r { status = did.effect == "none" ? "rejected" : "partial" }
      return (WRun(s: s, status: status, code: code(r), note: did.progress["note"] as? String ?? "", mustLook: a.reins.mustLook, held: Input.shared.held, out: [:]), a) }

    // 一、没有变化：照样做完，发出去的事件和次序跟以前一样，每一下前后都看过
    func shape(_ op: String, _ ks: [CGEventType]) -> Bool { switch op { case "double_click", "double", "open": return ks == [.leftMouseDown, .leftMouseUp, .leftMouseDown, .leftMouseUp]; case "right_click": return ks == [.rightMouseDown, .rightMouseUp]; case "drag", "draw": return ks.count > 3 && ks.first == .leftMouseDown && ks.last == .leftMouseUp && ks.dropFirst().dropLast().allSatisfy { $0 == .leftMouseDragged }; default: return ks == [.leftMouseDown, .leftMouseUp] } }
    for o in ops { var bad: [String] = []; for (p, _) in paces { set(p); for side in 0..<2 { let r = cc(o.op, side), ks = b.kinds, slid = ks.prefix { $0 == .mouseMoved }.count; if p == .fast, side == 0 { last[o.op] = r.s.reads; total[o.op] = r.s.beats.count - 1 }
        if r.status != "completed" || (p == .fast ? slid != 2 : slid < 3) || !shape(o.op, Array(ks.dropFirst(slid))) { bad.append("\(p.rawValue) \(sides[side])：\(r.status) \(r.code)，滑 \(slid) 步，事件 \(ks.map(\.rawValue))") }; bad += judge(r, drag: o.drag, twice: o.twice) } }
      tell("没有变化·\(o.word)：照样做完，事件和次序不变", bad) }
    for o in mini { var bad: [String] = []; for (p, _) in paces { set(p); for side in 0..<2 { let r = small(o.op, side).r, ks = b.kinds, slid = ks.prefix { $0 == .mouseMoved }.count; if p == .fast, side == 0 { last[o.op] = r.s.reads }
        if r.status != "completed" || (p == .fast ? slid != 2 : slid < 3) || ks.last != .mouseMoved || !shape(o.op, Array(ks.dropFirst(slid).dropLast())) { bad.append("\(p.rawValue) \(sides[side])：\(r.status) \(r.code)，滑 \(slid) 步，事件 \(ks.map(\.rawValue))") }; bad += judge(r, drag: o.drag, twice: o.twice) } }
      tell("没有变化·小窗\(o.word)：照样做完，光标放回原处", bad) }

    // 二、五种动作 × 三档快慢 × 五种变化 × 两块屏 × 每个时刻。慢两档不重复“看过一眼之后”：按下以后走的是同一段代码，和快慢无关
    for (p, name) in paces { set(p); for o in ops { for (i, c) in WChange.allCases.enumerated() { var bad: [String] = []
      for (j, w) in WWhen.allCases.enumerated() where p == .fast || w != .later { for side in 0..<2 where p != .deliberate || side == (i + j) % 2 { // 最慢那档两块屏轮着来
        let r = cc(o.op, side) { s in s.when = at(w, last[o.op] ?? 0); s.change = { $0.hit(c, around($0.a)) } }
        bad += (differs(r, expect(w, c, drag: o.drag, twice: o.twice)) + judge(r, drag: o.drag, twice: o.twice)).map { "\(sides[side])·\(w.rawValue)：\($0)" } } }
      tell("\(name)·\(o.word)·\(c.rawValue)", bad) } } }
    set(.fast)

    // 三、拖动的落点：起点好好的，另一头变了
    func drop(_ name: String, _ want: (String, Int), _ whens: [(WStage, WStage.Kind) -> Bool], _ kinds: [WChange], dragged: Bool, home: Bool = false) { // home：看得出是别的 App 的，要拖回起点松
      var bad: [String] = []; for (i, w) in whens.enumerated() { for c in kinds { for side in 0..<2 { let r = cc("drag", side) { s in s.when = w; s.change = { $0.hit(c, around($0.z)) } }
      bad += (differs(r, want) + judge(r, drag: true) + ((r.s.n(.drag) > 0) == dragged ? [] : ["拖了 \(r.s.n(.drag)) 步"]) + (r.s.beats.last { $0.kind == .up }?.p == (!dragged ? nil : home && c != .mine ? r.s.a : r.s.z) ? [] : ["松在了别处"])).map { "\(sides[side])·\(c.rawValue)·第 \(i + 1) 个时刻：\($0)" } } } }; tell(name, bad) }
    let boxes: [WChange] = [.mine, .other, .grab]
    drop("拖动·落点上弹框·还在滑：不按", ("rejected", 0), [at(.early, 0), at(.arrive, 0)], boxes, dragged: false)
    drop("拖动·落点上弹框·最后一次检查之后：说不准", ("unknown", 1), [at(.gap, last["drag"] ?? 0)], boxes, dragged: true, home: true)
    drop("拖动·落点上弹框·拖到一半：说不准", ("unknown", 1), [{ s, k in k == .drag && s.n(.drag) == 3 }], boxes, dragged: true, home: true)
    drop("拖动·落点上弹框·松手那一刻：说不准", ("unknown", 1), [{ s, k in k == .read && s.n(.drag) > 0 && s.n(.up) == 0 }], boxes, dragged: true)
    drop("拖动·落点上弹框·松手后看过才弹：算做完", ("completed", 1), [{ s, k in k == .read && s.n(.up) == 1 }], boxes, dragged: true)
    drop("拖动·拖到一半窗口自己挪走：说不准", ("unknown", 1), [{ s, k in k == .drag && s.n(.drag) == 3 }], [.away], dragged: true)
    do { var bad: [String] = []; for side in 0..<2 { let r = cc("drag", side) { s in var was = s.a; s.each = { s, k, p in if k == .drag { s.shift(p.x - was.x, p.y - was.y); was = p } } }; bad += (r.status == "completed" ? [] : ["\(r.status) \(r.code)"]) + judge(r, drag: true) }; tell("拖标题栏，窗口跟着走：不误报", bad) }
    do { var bad: [String] = []; for side in 0..<2 { let r = cc("drag", side) { s in s.each = { s, k, p in if k == .drag { s.d.wins.removeAll { $0.num == 500 }; s.d.wins.insert(Hand.Desk.Win(pid: s.me, num: 500, r: CGRect(x: p.x - 30, y: p.y - 10, width: 80, height: 24), layer: 500), at: 0) } } }; bad += (r.status == "completed" ? [] : ["\(r.status) \(r.code)"]) + judge(r, drag: true) }; tell("拖的时候系统画的跟手小图：不算挡着", bad) }

    // 四、弹在别处、碍不着这一下的：不误报
    for o in ops { var bad: [String] = []; for c in [WChange.mine, .other] { for (i, w) in WWhen.allCases.enumerated() { let r = cc(o.op, i % 2) { s in s.when = at(w, last[o.op] ?? 0); s.change = { $0.hit(c, CGRect(x: $0.home.minX + 20, y: $0.home.minY + 20, width: 60, height: 40)) } }
      bad += (differs(r, ("completed", o.twice ? 2 : 1)) + judge(r, drag: o.drag, twice: o.twice)).map { "\(c.rawValue)·\(w.rawValue)：\($0)" } } }
      tell("弹在别处·\(o.word)：照样做完", bad) }
    for o in mini { var bad: [String] = []; for (c, w) in [(WChange.mine, WWhen.early), (.mine, .gap), (.mine, .later), (.other, .arrive)] { let r = small(o.op, 0) { s, _ in s.when = at(w, last[o.op] ?? 0); s.change = { $0.hit(c, CGRect(x: $0.home.minX + 20, y: $0.home.minY + 20, width: 60, height: 40)) } }.r
      bad += (differs(r, ("completed", o.twice ? 2 : 1)) + judge(r, drag: o.drag, twice: o.twice)).map { "\(c.rawValue)·\(w.rawValue)：\($0)" } }
      tell("弹在别处·小窗\(o.word)：照样做完", bad) }

    // 五、随机：框多大、弹在哪儿、在第几件事之后弹，都是掷出来的（种子写死）。只由裁判判
    var ends: [String: Int] = [:]
    for (i, o) in ops.enumerated() { let seed = UInt64(20_261_223 + i * 7919); var dice = WDice(s: seed), bad: [String] = []; for k in 0..<30 { let side = dice.roll(2), c = WChange.allCases[dice.roll(5)], n = dice.roll(max(1, total[o.op] ?? 1)) + 1, dx = CGFloat(dice.roll(241) - 120), dy = CGFloat(dice.roll(161) - 80), w = CGFloat(40 + dice.roll(220)), h = CGFloat(30 + dice.roll(160))
        let r = cc(o.op, side) { s in s.when = { s, _ in s.beats.count == n }; s.change = { $0.hit(c, CGRect(x: $0.a.x + dx - w / 2, y: $0.a.y + dy - h / 2, width: w, height: h)) } }; ends[r.status, default: 0] += 1; bad += ((r.s.changed ? [] : ["变化没撞上"]) + judge(r, drag: o.drag, twice: o.twice)).map { "第 \(k) 局（\(c.rawValue)，第 \(n) 件事之后）：\($0)" } }
      tell("随机三十局·\(o.word)（种子 \(seed)）", bad) }
    tell("随机的那些局里，做完、不按、说不准三种都撞上过", ["completed", "rejected", "unknown"].allSatisfy { ends[$0, default: 0] > 0 } ? [] : ["\(ends)"])

    // 六、小窗：同样的变化、同样的时刻
    for o in mini { for (i, c) in WChange.allCases.enumerated() { var bad: [String] = []; for (j, w) in WWhen.allCases.enumerated() { let r = small(o.op, (i + j) % 2) { s, _ in s.when = at(w, last[o.op] ?? 0); s.change = { $0.hit(c, around($0.a)) } }.r
        bad += (differs(r, expect(w, c, drag: o.drag, twice: o.twice)) + judge(r, drag: o.drag, twice: o.twice)).map { "\(w.rawValue)：\($0)" } }
      tell("小窗·\(o.word)·\(c.rawValue)", bad) } }
    for o in mini.dropLast() { var bad: [String] = []; for (p, name) in paces.dropFirst() { set(p); for c in [p == .balanced ? WChange.mine : .other] { for w in [WWhen.early, .arrive, .gap] { let r = small(o.op, 1) { s, _ in s.when = at(w, last[o.op] ?? 0); s.change = { $0.hit(c, around($0.a)) } }.r
        bad += (differs(r, expect(w, c, drag: o.drag, twice: o.twice)) + judge(r, drag: o.drag, twice: o.twice)).map { "\(name)·\(c.rawValue)·\(w.rawValue)：\($0)" } } } }; set(.fast)
      tell("小窗·\(o.word)·慢下来也一样", bad) }
    // 一切到前台它自己就弹了个框：图里没有，开始滑之前就认出来
    do { var bad: [String] = []; for o in mini { let r = small(o.op, 0) { s, a in let h = a.held!, calm = h.calm; h.calm = { c in try calm(c); if s.d.raised > 0, !s.changed { s.changed = true; s.hit(.mine, around(s.a)) } } }.r; bad += (differs(r, ("rejected", 0)) + (r.code == "covered" && r.mustLook && r.s.n(.move) == 0 ? [] : ["\(r.code)，挪了 \(r.s.n(.move)) 下，要先看：\(r.mustLook)"])).map { "\(o.word)：\($0)" } }; tell("小窗·切到前台时冒出来的同 App 新窗口：不滑、不点，要先看", bad) }
    do { let r = small("draw", 0, strokes: 3) { s, _ in s.when = at(.gap, last["draw"] ?? 0); s.change = { $0.hit(.other, around($0.a)) } }.r; tell("小窗·画三笔，第一笔说不准：后两笔不画", differs(r, ("unknown", 1)) + (r.s.n(.up) == 1 && r.s.n(.drag) == 0 ? [] : ["抬起 \(r.s.n(.up)) 次、拖 \(r.s.n(.drag)) 步"])) }
    do { let r = small("button", 0) { s, _ in var asked = 0; let box = s.d.box!; s.changed = true; s.d.box = { e in asked += 1; return box(e)?.offsetBy(dx: asked > 1 ? 30 : 0, dy: 0) } }.r; tell("小窗·按钮自己挪了位置：不点", differs(r, ("rejected", 0)) + (r.code == "changed" ? [] : [r.code])) }
    do { let (r, a) = small("click_at", 0) { s, _ in s.when = at(.gap, last["click_at"] ?? 0); s.change = { $0.hit(.other, around($0.a)) } }; let more = code(wait(9000) { try await a.tryOne(tap) }); tell("小窗·说不准以后：不看新画面不再点", differs(r, ("unknown", 1)) + (more == "stale_frame" && a.tried?.look == true && b.n(.leftMouseDown) == 1 ? [] : ["再点一次得 \(more)，一共按了 \(b.n(.leftMouseDown)) 下"])) }
    do { let (r, a) = small("click_at", 0) { s, _ in s.when = at(.early, 0); s.change = { $0.hit(.other, around($0.a)) } }; tell("小窗·临按下认出不对：下一轮自动附新画面", differs(r, ("rejected", 0)) + (r.code == "covered" && a.tried?.look == true ? [] : ["\(r.code)，附新图：\(a.tried?.look == true)"])) }

    // 七、认出不对以后：不看新画面不许再动；同一批里后面的不做；滑之前就盖着的照旧规矩，不逼它重看
    for (name, w, want) in [("临按下认出不对", WWhen.early, ("rejected", 0)), ("按下后说不准", .gap, ("unknown", 1))] { let s = WStage(me, homes[0]); s.when = at(w, last["click"] ?? 0); s.change = { $0.hit(.mine, around($0.a)) }; let (c, f) = screen(s, 0), r = act(s, c, [step("click")], f), more = send(c, [step("click")], f); tell("\(name)以后：不先 observe 不许再动", differs(r, want) + (more["code"] as? String == "look_first" && r.out["next"] != nil && b.n(.leftMouseDown) == want.1 ? [] : ["再动一次得 \(more["code"] ?? "")"])) }
    do { let s = WStage(me, homes[0]); s.when = at(.gap, last["click"] ?? 0); s.change = { $0.hit(.other, around($0.a)) }; let (c, f) = screen(s, 0), r = act(s, c, [step("click"), step("click")], f); tell("说不准的那一步后面的不做", differs(r, ("unknown", 1)) + (r.out["notRun"] as? Int == 1 ? [] : ["没做的有 \(r.out["notRun"] ?? "")"])) }
    do { var bad: [String] = []; for whole in [false, true] { let s = WStage(me, homes[0]); s.hit(.mine, around(s.a)); s.changed = true; s.d.wins = s.d.wins.filter { $0.pid == me } + s.d.wins.filter { $0.pid != me }; let (c, f) = screen(s, 0, window: !whole), r = act(s, c, [step("click")], f); bad += (differs(r, ("rejected", 0)) + (r.code == "covered" && !r.mustLook && r.s.n(.move) == 0 ? [] : ["\(r.code)，挪了 \(r.s.n(.move)) 下，要先看：\(r.mustLook)"])).map { "\(whole ? "整屏的图" : "单个窗口的图")：\($0)" } }; tell("滑之前就盖着、图里没有的框：不滑不按，也不逼它重看", bad) }

    // 八、输入焦点。听不见他、最前面是谁读不出、焦点在哪读不出：目标在他面前的时候，一次都不许换
    enum Fault: String, CaseIterable { case secret = "密码框开着", deaf = "监听停了", lost = "最前面读不出", blind = "焦点读不出" }
    func focus(_ op: String, front: Bool, _ f: Fault?, stale: Bool = false) -> (code: String, d: Hand.Desk) { let s = WStage(me, homes[0]), (c, _) = screen(s, 0); if front { s.d.raise(me); s.d.raised = 0 }; hand.ask = { _, _, _ in 0 }; Perm.fakeNoScreen = true; if stale { c.reins.sees = { true } } // stale：平常记着的那份还说听得见
      switch f { case .secret?: Perm.fakeSecret = true; case .deaf?: c.hears = { false }; case .lost?: s.d.lost = true; case .blind?: s.d.reads = { .cannotComplete }; case nil: break }; defer { Perm.fakeSecret = false; Perm.fakeNoScreen = false; hand.ask = { _, o, _ in o.count - 1 }; stage = nil }
      let field = Node(el: AXUIElementCreateApplication(99999), role: "TextField", name: "备注", value: "", depth: 1); s.d.what = { _ in thing("TextField", "备注") }; s.d.named = { _ in fake }; if op == "打字" { s.d.text = { _ in "原来的字" } }
      return (code(wait(9000) { switch op { case "点输入框": try await hand.press(field); case "打字", "打字，读不出原文": try await hand.type(field, "abc", append: false); case "换主窗口": try hand.pick("另一扇"); default: try hand.front() } }), s.d) }
    func still(_ x: (code: String, d: Hand.Desk), _ want: String) -> [String] { x.code == want && x.d.focused == 0 && x.d.raised == 0 && b.all.isEmpty ? [] : ["要 \(want)，得 \(x.code)，换焦点 \(x.d.focused) 次、换前台 \(x.d.raised) 次、发出 \(b.all.count) 个事件"] }
    for op in ["点输入框", "打字", "打字，读不出原文", "换主窗口"] { for f in Fault.allCases { tell("目标在最前面·\(f.rawValue)·\(op)：不换焦点", still(focus(op, front: true, f), f == .secret || f == .deaf ? "no_takeover_detection" : "focus_unknown")) } }
    for f in [Fault.secret, .deaf, .blind] { tell("目标在后台·\(f.rawValue)·打字要抢前台：不抢，也不换焦点", still(focus("打字，读不出原文", front: false, f), f == .blind ? "focus_unknown" : "no_takeover_detection")) }
    do { var n: [Int] = []; for op in ["点输入框", "打字"] { for f in [Fault.secret, .deaf, .blind] { n.append(focus(op, front: false, f).d.focused) } }; tell("目标在后台，换它自己的焦点碍不着他打字：照旧", n == Array(repeating: 1, count: 6) ? [] : ["换焦点 \(n) 次"]) }
    for op in ["点输入框", "打字", "打字，读不出原文"] { let x = focus(op, front: true, nil); tell("什么都正常·\(op)：照样换焦点", x.d.focused == 1 ? [] : ["换焦点 \(x.d.focused) 次，\(x.code)"]) }
    tell("记着的还说听得见、现查已经听不见：不换焦点", still(focus("点输入框", front: true, .secret, stale: true), "no_takeover_detection"))
    tell("记着的还说听得见、现查已经听不见：不抢前台", still(focus("换到前台", front: false, .secret, stale: true), "no_takeover_detection"))
    do { Perm.fakeSecret = nil; let on = mono(), r = wait(3000) { Perm.secretNow(100) { false } }, ms = mono() - on; Perm.fakeSecret = false; var got: Bool?; if case .success(let v)? = r { got = v }; tell("主线程卡住、现查问不到：一百毫秒左右就当听不见", Thread.isMainThread && got == true && ms > 80 && ms < 1500 ? [] : ["得 \(got.map(String.init) ?? "没回来")，\(Int(ms)) 毫秒，主线程：\(Thread.isMainThread)"]) }
    do { Perm.fakeSecret = nil; let got = [true, false].map { v in Perm.secretNow(100) { v } }; Perm.fakeSecret = false; tell("就在主线程上：当场问到", got == [true, false] ? [] : ["\(got)"]) }

    // 九、用真鼠标真键盘的时候，最前面是谁读不出来
    func unclear(_ r: WRun) -> [String] { r.status == "rejected" && r.code == "focus_unknown" && r.s.n(.down) == 0 && !r.mustLook ? [] : ["\(r.status) \(r.code)，按了 \(r.s.n(.down)) 下，要先看：\(r.mustLook)"] }
    do { var bad: [String] = []; for o in ops { let r = cc(o.op, 0) { $0.d.lost = true }; bad += unclear(r) + (r.s.d.raised == 0 && b.all.isEmpty ? [] : ["\(o.word)：换前台 \(r.s.d.raised) 次、发出 \(b.all.count) 个事件"]) }; for step in [["do": "key", "keys": "down"], ["do": "text", "text": "abc"]] { let s = WStage(me, homes[0]); s.d.lost = true; let (c, f) = screen(s, 0), r = act(s, c, [step], f); bad += unclear(r) + (s.d.raised == 0 && b.all.isEmpty ? [] : ["\(step)：发出 \(b.all.count) 个事件"]) }; tell("一开始就读不出最前面：点、拖、按键、打字都不动", bad) }
    do { var bad: [String] = []; for o in mini { let r = small(o.op, 0) { s, _ in s.d.lost = true }.r; bad += unclear(r) + (r.s.d.raised == 0 && b.all.isEmpty ? [] : ["\(o.word)：换前台 \(r.s.d.raised) 次、发出 \(b.all.count) 个事件"]) }; tell("小窗·一开始就读不出最前面：不动", bad) }
    do { var bad: [String] = []; for (p, _) in paces { set(p); for o in ops { bad += unclear(cc(o.op, 1) { s in s.when = at(.early, 0); s.change = { $0.d.lost = true } }) }; for o in mini { bad += unclear(small(o.op, 1) { s, _ in s.when = at(.early, 0); s.change = { $0.d.lost = true } }.r) } }; set(.fast); tell("滑到一半读不出最前面：不按", bad) }
    do { var bad: [String] = []; for op in ["hold", "drag"] { let r = cc(op, 0) { s in s.when = at(.later, 0); s.change = { $0.d.lost = true } }; bad += r.status == "completed" && r.s.changed && r.s.n(.up) == 1 && !r.held ? [] : ["\(op)：\(r.status) \(r.code)，撞上：\(r.s.changed)"] }; tell("已经按着的时候读不出最前面：不半路松手", bad) }

    // 十、第二轮核查补的。拖动：落点上已经是别的 App 的，就拖回起点松
    func box(_ s: WStage, _ pid: pid_t, _ r: CGRect, _ layer: Int = 0) { s.d.wins.insert(Hand.Desk.Win(pid: pid, num: 9, r: r, name: "框", layer: layer), at: 0) }
    func upAt(_ r: WRun) -> CGPoint? { r.s.beats.last { $0.kind == .up }?.p }
    func dropped(_ r: WRun) -> [Int] { (((r.out["steps"] as? [[String: Any]])?.first?["progress"] as? [String: Any])?["droppedAt"] as? [Int]) ?? [] }
    let mid: (WStage, WStage.Kind) -> Bool = { s, k in k == .drag && s.n(.drag) == 3 }
    do { var bad: [String] = []; for c in [WChange.other, .grab] { let r = cc("drag", 1) { s in s.when = mid; s.change = { $0.hit(c, around($0.z)) } }; bad += differs(r, ("unknown", 1)) + judge(r, drag: true) + (upAt(r) == r.s.a && r.note.contains("where it started") && dropped(r) == [200, 150] && r.mustLook ? [] : ["松在 \(String(describing: upAt(r)))，\(r.note)，\(dropped(r))"]) }; tell("拖动·落点被别的 App 盖住：拖回起点松，说得清松在哪、为什么", bad) }
    do { let r = cc("drag", 0) { s in s.when = mid; s.change = { box($0, 88, CGRect(x: $0.a.x - 55, y: $0.a.y - 40, width: 230, height: 80)) } }; tell("拖动·落点和起点都被盖住：原地松，照实报", differs(r, ("unknown", 1)) + judge(r, drag: true) + (upAt(r) == r.s.z && r.note.contains("right there") && dropped(r) == [260, 150] && r.mustLook ? [] : ["松在 \(String(describing: upAt(r)))，\(r.note)，\(dropped(r))"])) }
    do { let r = cc("drag", 0) { s in s.when = mid; s.change = { s in for p in [s.a, s.z] { s.d.wins.insert(Hand.Desk.Win(pid: 88, num: p == s.a ? 9 : 10, r: CGRect(x: p.x - 12, y: p.y - 12, width: 24, height: 24), name: "框"), at: 0) } } }; tell("拖动·两头都被盖住、半路还露着：走 MCP 的照旧原地松，不多拖", differs(r, ("unknown", 1)) + judge(r, drag: true) + (upAt(r) == r.s.z && r.note.contains("right there") && r.s.n(.up) == 1 && r.mustLook ? [] : ["松在 \(String(describing: upAt(r)))，\(r.note)"])) }
    func homeward(_ poke: @escaping (Controller) -> Void) -> WRun { let s = WStage(me, homes[0]); s.when = mid; s.change = { $0.hit(.other, around($0.z)) }; let (c, f) = screen(s, 0); b.hook = { h, k in h.type == .leftMouseDragged && k == 24 ? { poke(c) } : nil }; return act(s, c, [step("drag")], f) }
    do { let r = homeward { $0.reins.human(.pointer, "mouse moved") }; tell("拖动·往回拖的时候他一动：当场停，只松一次", r.status == "interrupted" && r.s.n(.up) == 1 && !r.held && r.s.n(.drag) < 32 && r.mustLook ? [] : ["\(r.status) \(r.code)，松了 \(r.s.n(.up)) 次，拖了 \(r.s.n(.drag)) 步，还按着：\(r.held)"]) }
    do { let r = homeward { _ in Input.shared.tooLong(mono() + 11_000) }; tell("拖动·往回拖的时候按住太久：自动松开，停下", r.status == "timeout" && r.s.n(.up) == 1 && !r.held && r.s.n(.drag) < 32 && r.mustLook ? [] : ["\(r.status) \(r.code)，松了 \(r.s.n(.up)) 次，拖了 \(r.s.n(.drag)) 步，还按着：\(r.held)"]) }
    do { var bad: [String] = []; for c in [WChange.mine, .other] { let r = small("draw", 0) { s, _ in s.when = at(.early, 0); s.change = { $0.hit(c, around($0.z)) } }.r, q = small("draw", 0) { s, _ in s.when = mid; s.change = { $0.hit(c, around($0.z)) } }.r
      bad += (differs(r, ("rejected", 0)) + judge(r, drag: true) + differs(q, ("unknown", 1)) + judge(q, drag: true) + (upAt(q) == (c == .mine ? q.s.z : q.s.a) ? [] : ["松在 \(String(describing: upAt(q)))"])).map { "\(c.rawValue)：\($0)" } }; tell("小窗·画线的落点上弹框：还在滑就不画；是别的 App 的拖回起点松，它自己的照旧松", bad) }
    do { let s = WStage(me, homes[0]), h = homes[0]; s.d.wins = [.init(pid: me, num: 1, r: CGRect(x: h.minX, y: h.minY, width: 460, height: 600), name: "A"), .init(pid: me, num: 3, r: CGRect(x: h.minX + 480, y: h.minY, width: 320, height: 600), name: "A")]; var was = s.a; s.each = { s, k, p in if k == .drag { s.shift(p.x - was.x, p.y - was.y); was = p } }
      let (c, f) = screen(s, 0, window: false, wins: [1, 3]), r = act(s, c, [step("drag")], f); tell("整屏的图·拖标题栏盖到它另一扇窗上：算做完", r.status == "completed" && s.beats.last?.z.top == 1 && upAt(r) == s.z && !r.mustLook ? [] : ["\(r.status) \(r.code) \(r.note)，落点上是 \(s.beats.last?.z.top ?? -1) 号"]) }

    // 按下去自己弹出来的菜单（层级 101）不算；按之前就弹着的照样算；别的 App 的菜单照样算
    func popup(_ pid: pid_t, _ w: WWhen, _ op: String) -> WRun { let set: (WStage) -> Void = { s in s.when = at(w, 0); s.change = { box($0, pid, around($0.a), 101) } }; return op == "click_at" ? small(op, 0) { s, _ in set(s) }.r : cc(op, 0, set) }
    for (name, pid, w, want) in [("按下弹出它自己的菜单：不算挡着", me, WWhen.after, ("completed", 1)), ("按下之前就弹着它自己的菜单：不按", me, .early, ("rejected", 0)), ("按下弹出别的 App 的菜单：说不准", 88, .after, ("unknown", 1))] { tell(name, ["click", "right_click", "hold", "click_at"].flatMap { op in differs(popup(pid, w, op), want).map { "\(op)：\($0)" } }) }
    // 不在窗口清单里的三样：只有临按下那一刻认得出
    do { var bad: [String] = []; for (n, put) in [("程序坞", { (s: WStage) in s.d.dock.append(around(s.a)) }), ("自己的小窗", { (s: WStage) in s.d.panel.append(around(s.a)) }), ("露出桌面", { (s: WStage) in s.d.bare.append(around(s.a)) })] { for r in [cc("click", 0) { s in s.when = at(.early, 0); s.change = put }, cc("drag", 0) { s in s.when = at(.arrive, 0); s.change = put }, small("click_at", 0) { s, _ in s.when = at(.arrive, 0); s.change = put }.r] { bad += (differs(r, ("rejected", 0)) + (r.code == "covered" && r.mustLook ? [] : ["\(r.code)，要先看：\(r.mustLook)"])).map { "\(n)：\($0)" } } }; tell("临按下冒出程序坞、自己的小窗、露出桌面：不按，要先看", bad) }

    // 等他停手、读焦点、问人的那几秒里变了
    func stand(front: Bool = true, field: Bool = false, _ prep: (WStage, Controller) -> Void = { _, _ in }, _ op: @escaping () async throws -> Void) -> (code: String, d: Hand.Desk) { monoAhead += 4000; let s = WStage(me, homes[0]), (c, _) = screen(s, 0); if front { s.d.raise(me); s.d.raised = 0 }; hand.did = Did(); // 假时钟先拨过三秒：上一条刚切过前台，不能带到这一条来
       hand.ask = { _, _, _ in 0 }; Perm.fakeNoScreen = true; s.d.what = { _ in field ? thing("TextField", "备注") : thing("Button", "取消") }; s.d.acts = ["AXPress"]; s.d.answer = .success; s.d.named = { _ in fake }; s.d.menu = { (fake, $0) }; prep(s, c)
      defer { Perm.fakeSecret = false; Perm.fakeNoScreen = false; hand.ask = { _, o, _ in o.count - 1 }; stage = nil }; return (code(wait(9000, op)), s.d) }
    func after(_ twist: @escaping () -> Void) { let calm = hand.calm; hand.calm = { ch in try calm(ch); twist() } }
    func node(_ role: String, _ name: String) -> Node { Node(el: fake, role: role, name: name, value: "", depth: 1) }
    func safe(_ x: (code: String, d: Hand.Desk), _ want: String, raised: Int = 0) -> [String] { x.code == want && x.d.focused == 0 && x.d.pressed == 0 && x.d.raised == raised && b.all.isEmpty ? [] : ["要 \(want)，得 \(x.code)，换焦点 \(x.d.focused) 次、换前台 \(x.d.raised) 次、叫它做了 \(x.d.pressed) 次、发出 \(b.all.count) 个事件"] }
    let deafen: () -> Void = { Perm.fakeSecret = true }, word = "abc"
    tell("等他停手的那几秒里听不见了·换前台：不换", safe(stand(front: false, { _, _ in after(deafen) }) { try hand.front() }, "no_takeover_detection"))
    tell("等他停手的那几秒里听不见了·按按钮：不按", safe(stand({ _, _ in after(deafen) }) { try await hand.press(node("Button", "取消")) }, "no_takeover_detection"))
    tell("打字切完前台才听不见：不换焦点", safe(stand(front: false, field: true, { s, _ in s.d.risen = deafen }) { try await hand.type(node("TextField", "备注"), word, append: false) }, "no_takeover_detection", raised: 1))
    let swaps: [(String, () async throws -> Void)] = [("点输入框", { try await hand.press(node("TextField", "备注")) }), ("打字", { try await hand.type(node("TextField", "备注"), word, append: false) }), ("换主窗口", { try hand.pick("另一扇") })]
    for (n, op) in swaps { tell("读焦点的时候他又敲了一下·\(n)：不换", safe(stand(field: true, { s, c in s.d.text = { _ in "原来的字" }; s.d.reads = { c.reins.human(.keyboard, "key"); return .success } }, op), "owner_busy")) }
    tell("读焦点的时候他点进了密码框：不换焦点", safe(stand(field: true, { s, _ in s.d.reads = { deafen(); return .success } }, swaps[0].1), "no_takeover_detection"))
    do { var until = 0.0, read = 0.0; let x = stand(field: true, { s, c in s.d.reads = { read = mono(); return .success }; hand.grants.clear(); hand.renew(); hand.ask = { _, _, _ in Thread.detachNewThread { for _ in 0..<8 { c.reins.human(.keyboard, "key"); until = mono(); usleep(25_000) } }; usleep(30_000); return 0 } }) { try await hand.type(node("TextField", "备注"), word, append: false) }; hand.renew()
      tell("点完「借」接着打字：等他停了才换焦点", x.d.focused == 1 && read > until + 50 ? [] : ["\(x.code)，换焦点 \(x.d.focused) 次，离他最后一次敲键 \(Int(read - until)) 毫秒"]) }

    // 替元素按：听不见的时候，最前面那个 App 的什么都不按。最后一条说明这几条路真的走得到按那一下
    let acts: [(String, () async throws -> Void)] = [("按按钮", { try await hand.press(node("Button", "取消")) }), ("选一行", { try await hand.press(node("Row", "一行")) }), ("点菜单", { try await hand.menu(["显示", "放大"]) }), ("开下拉", { try await hand.choose(node("PopUpButton", "城市"), "东京") })]
    for (n, op) in acts { tell("听不见·它在最前面·\(n)：不按", safe(stand({ _, _ in deafen() }, op), "no_takeover_detection") + safe(stand({ _, c in c.hears = { false } }, op), "no_takeover_detection")) }
    tell("什么都正常·按钮、选行、菜单、下拉：真的按得到", acts.flatMap { n, op in let x = stand({ s, _ in if n == "选一行" { s.d.acts = [] } }, op); return x.d.pressed > 0 ? [] : ["\(n)：\(x.code)"] })
    tell("开下拉之前他点进了密码框：不开", safe(stand({ s, _ in s.d.what = { _ in deafen(); return thing("Button", "取消") } }, acts[3].1), "no_takeover_detection"))
    do { var n = 0; tell("找菜单的时候他点进了密码框：不点", safe(stand({ s, _ in s.d.menu = { p in n += 1; if n == 2 { deafen() }; return (fake, p) } }, acts[2].1), "no_takeover_detection")) }

    // 问输入焦点在哪，对方怎么答才算读得出；抬窗口之前也过这一关；按键之前也过这一关
    do { var bad: [String] = []; for (e, ok) in [(AXError.success, true), (.noValue, true), (.cannotComplete, false), (.attributeUnsupported, false), (.apiDisabled, false), (.invalidUIElement, false), (.failure, false), (.notImplemented, false)] { let x = stand(field: true, { s, _ in s.d.reads = { e } }, swaps[0].1); if ok ? x.d.focused != 1 : !safe(x, "focus_unknown").isEmpty { bad.append("答 \(e.rawValue)：\(x.code)，换焦点 \(x.d.focused) 次") } }; tell("问输入焦点在哪：答了、说没有，才算读得出；别的六种都不换", bad) }
    do { func lift(_ prep: (WStage, Controller) -> Void) -> (String, Int) { let s = WStage(me, homes[0]); s.hit(.mine, around(s.a)); s.changed = true; s.d.win = fake; let (c, f) = screen(s, 0); prep(s, c); let r = act(s, c, [step("click")], f); Perm.fakeSecret = false; return (r.code, s.d.focused) }
      let got = [lift { s, _ in s.d.risen = deafen }, lift { s, _ in s.d.reads = { .cannotComplete } }, lift { s, c in s.d.reads = { c.reins.human(.keyboard, "key"); return .success } }, lift { _, _ in }]; tell("抬窗口之前：听不见、读不出、他又敲了，都不抬；都正常才抬一次", got.map(\.0) == ["no_takeover_detection", "focus_unknown", "owner_busy", "covered"] && got.map(\.1) == [0, 0, 0, 1] ? [] : ["\(got)"]) }
    do { var bad: [String] = []; for k in [["do": "key", "keys": "down"], ["do": "key", "keys": "cmd+a"], ["do": "key", "keys": "down", "ms": 40]] as [[String: Any]] { let s = WStage(me, homes[0]); s.d.reads = { .cannotComplete }; let (c, f) = screen(s, 0), r = act(s, c, [k], f); if r.status != "rejected" || r.code != "focus_unknown" || !b.all.isEmpty { bad.append("\(k)：\(r.status) \(r.code)，发出 \(b.all.count) 个事件") } }
      do { let s = WStage(me, homes[0]), a = Agent(); a.reins.sees = { true }; begin(s); a.pretend(hand, sheets[0], homes[0]); s.d.reads = { .cannotComplete }; let x = code(wait(9000) { try await a.tryOne(["do": "key", "keys": "down"]) }); stage = nil; if x != "focus_unknown" || !b.all.isEmpty { bad.append("小窗：\(x)，发出 \(b.all.count) 个事件") } }; tell("焦点读不出·按键、快捷键、按住：都不按", bad) }

    do { func late(_ turn: @escaping (Int, WStage, Controller) -> Void, own: Bool = true) -> (String, Int, pid_t, Double) { let s = WStage(me, homes[0]); s.hit(.mine, around(s.a)); s.changed = true; if own { s.d.win = fake }; let (c, f) = screen(s, 0); var n = 0, on = mono(); s.d.asked = { [unowned s, unowned c] in n += 1; s.d.mute = n == 1; if n == 2 { on = mono() }; turn(n, s, c) }; let r = act(s, c, [step("click")], f); return (r.code, s.d.focused, s.d.front, mono() - on) }
      let a = late { _, _, _ in }, z = late({ n, _, c in if n == 2 { c.reins.human(.keyboard, "key") } }, own: false); tell("头一眼系统没答上来、再问才知道被它自己另一扇盖着：照样去抬；抬的时候他敲了键：马上让开，前台还回去", a.0 == "covered" && a.1 == 1 && z.0 == "owner_took_over" && z.2 == 77 && z.3 < 250 && b.all.isEmpty ? [] : ["\(a) \(z)"]) }
    // 前台换过来了，窗口晚一点才升上来。数的是换过前台以后读了几次窗口清单
    do { func slow(_ turn: @escaping (Int, WStage, Controller) -> Void) -> (WRun, Double) { let s = WStage(me, homes[0]); s.changed = true; s.d.slow = true; let (c, f) = screen(s, 0); var n = 0, on = mono(); s.each = { [unowned c] s, k, _ in if k == .read, s.d.raised == 1 { n += 1; if n == 1 { on = mono() }; turn(n, s, c) } }; let r = act(s, c, [step("click")], f); return (r, mono() - on) }
      func how(_ x: (WRun, Double)) -> String { "\(x.0.status) \(x.0.code)，按了 \(x.0.s.n(.down)) 下，最前面 \(x.0.s.d.front)" }
      let up = slow { n, s, _ in if n == 4 { s.d.up(me) } }, never = slow { _, _, _ in }, typed = slow { n, _, c in if n == 2 { c.reins.human(.keyboard, "key") } }, halt = slow { n, _, c in if n == 2 { c.reins.halt("cancelled", stop: true) } }
      tell("切到前台、窗口晚一点才升上来：等到了照样点；一直不升，等 0.4 秒就不点、前台还回去；等的时候他敲了键、喊了停：马上停", how(up) == "completed ，按了 1 下，最前面 \(me)" && how(never) == "rejected covered，按了 0 下，最前面 77" && never.1 >= 398 && never.1 < 2000 && how(typed) == "interrupted owner_took_over，按了 0 下，最前面 77" && typed.1 < 250 && how(halt) == "interrupted cancelled，按了 0 下，最前面 \(me)" && halt.1 < 250 ? [] : [up, never, typed, halt].map { "\(how($0))，\(Int($0.1)) 毫秒" }) }

    // 滚动：滑到位再认一次，滚完看一眼
    func wheel(_ mini: Bool, _ prep: @escaping (WStage) -> Void = { _ in }) -> WRun { if mini { return small("scroll", 0) { s, _ in s.d.win = fake; prep(s) }.r }; let s = WStage(me, homes[0]); prep(s); let (c, f) = screen(s, 0); return act(s, c, [["do": "scroll", "x": 200, "y": 150, "dy": 300]], f) }
    tell("滚动·没有变化：照样滚完", [false, true].flatMap { m in let r = wheel(m); return r.status == "completed" && r.s.n(.wheel) == (m ? 11 : 5) && !r.mustLook ? [] : ["\(m)：\(r.status) \(r.code)，滚了 \(r.s.n(.wheel)) 下"] })
    tell("滚动·滑过去的时候冒出来的框：不滚", [false, true].flatMap { m in [WChange.mine, .other].flatMap { c in let r = wheel(m) { s in s.when = at(.early, 0); s.change = { $0.hit(c, around($0.a)) } }; return differs(r, ("rejected", 0)) + (r.s.n(.wheel) == 0 && r.code == "covered" && r.mustLook ? [] : ["\(m)·\(c.rawValue)：\(r.code)，滚了 \(r.s.n(.wheel)) 下"]) } })
    tell("滚动·滚到一半冒出来的框：说不准，要先看", [false, true].flatMap { m in [WChange.mine, .other].flatMap { c in let r = wheel(m) { s in s.when = { s, k in k == .wheel && s.n(.wheel) == 2 }; s.change = { $0.hit(c, around($0.a)) } }; return differs(r, ("unknown", 0)) + (r.note.contains("scroll") && r.mustLook ? [] : ["\(m)·\(c.rawValue)：\(r.note)，要先看：\(r.mustLook)"]) } })

    // 图里是哪扇窗、一进门有哪几扇窗
    do { var bad: [String] = []; for op in ["button", "open"] { let r = small(op, 0) { s, a in s.d.raise(me); s.d.raised = 0; let h = a.held!, calm = h.calm; h.calm = { c in try calm(c); if !s.changed { s.changed = true; s.hit(.mine, around(s.a)) } } }.r; bad += differs(r, ("rejected", 0)) + (r.code == "covered" && r.mustLook && r.s.n(.move) == 0 ? [] : ["\(op)：\(r.code)，挪了 \(r.s.n(.move)) 下"]) }; tell("按编号点、双击·等他停手的时候冒出来的同 App 新窗口：不点", bad) }
    do { let s = WStage(me, homes[0]), a = Agent(), i = sheets[0]; s.d.shot = { i }; a.reins.sees = { true }; begin(s); a.pretend(hand, i, homes[0]); let h = a.held!, line = [s.a, s.z], low = line.map { CGPoint(x: $0.x, y: $0.y + 20) }; h.did = Did(); h.ask = { _, _, _ in 0 }; s.when = { _, k in k == .up }; s.change = { $0.hit(.mine, around($0.a)) }; let x = code(wait(9000) { try await h.drag([line, low]) }); stage = nil; tell("画两笔·第一笔以后冒出来的同 App 新窗口：第二笔不画", x == "covered" && s.n(.down) == 1 && a.reins.mustLook ? [] : ["\(x)，按了 \(s.n(.down)) 下"]) }
    do { let r = small("click_at", 0) { s, _ in s.changed = true; s.d.main = homes[0]; box(s, me, around(s.a), 3) }.r; tell("那一点早就压着它自己的浮动小面板、图里没画：不点", differs(r, ("rejected", 0)) + (r.code == "covered" && r.mustLook && r.s.n(.move) == 0 ? [] : ["\(r.code)，挪了 \(r.s.n(.move)) 下"])) }

    // 开网址：浏览器就在他面前的时候
    func visit(_ ps: [pid_t], typing: Int = 0, _ prep: (WStage) -> Void = { _ in }, then: @escaping () -> Void = {}) -> (String, Double, Double) { let s = WStage(me, homes[0]), a = Agent(); a.reins.sees = { true }; begin(s); prep(s); var until = 0.0; if typing > 0 { Thread.detachNewThread { for _ in 0..<typing { a.reins.human(.keyboard, "key"); until = mono(); usleep(25_000) }; then() }; usleep(10_000) }; let on = mono(), x = code(wait(9000) { try a.tryGently(ps) }), end = mono(); usleep(typing > 0 && end - on < 100 ? 250_000 : 0); Perm.fakeSecret = false; stage = nil; return (x, end - on, end - until) }
    do { let x = visit([55, 77], { _ in deafen() }), y = visit([55, 77], typing: 4, then: deafen); tell("开网址·浏览器在他面前：听不见就不开，等他停手那几秒才听不见也不开", x.0 == "no_takeover_detection" && y.0 == "no_takeover_detection" ? [] : ["\(x) \(y)"]) }
    do { let x = visit([77], typing: 8), y = visit([55], typing: 8); tell("开网址·他正在浏览器里打字：等他停了才开；浏览器不在最前面就不用等", x.0 == "ok" && x.1 > 200 && x.2 > 50 && y.0 == "ok" && y.1 < 100 ? [] : ["\(x) \(y)"]) }
    tell("开网址·最前面是谁读不出来：不开", visit([77]) { $0.d.lost = true }.0 == "focus_unknown" ? [] : ["没停"])

    // 说给他听的话
    do { final class Says: Thinker { func ask(_ text: String, image: Data?) async throws -> String { #"{"steps":[{"do":"click_at","x":1,"y":1}],"done":false,"say":"x"}"# }; func abandon() {}; func close() {} }; var bad: [String] = []
      for (why, w) in [(Hand.mute, "没收到回音"), ("the window at that spot changed right as the click went out, so it may have landed on a different window", "可能点到了别的窗口"), ("there was no answer about which window was at that spot when the click went out, so it may have landed on a different window", "没问出按在了谁的窗口上"), ("another app's window came up over the drop point, so it was dragged back and let go where it started", "拖回原处"), ("another app's window came up over the drop point, and the starting point is covered too, so it was dragged partway back and let go over this app's own window, not where it started; look where it ended up", "退到半路"), ("another app's window came up over the drop point, and what is at the starting point now is not this app's window either, so it was let go right there and may have landed on a different window", "只能松在那里"), ("the window under the pointer changed while scrolling, so part of it may have scrolled a different window", "滚到了别的窗口")] { let s = WStage(me, homes[0]), a = Agent(); a.reins.sees = { true }; begin(s); a.pretend(hand, sheets[0], homes[0]); var said = ""; a.log = { x, _ in said += x }; let r = wait(9000) { try await a.round(Says(), "", nil) { _ in a.held?.did.doubt(why); return ("点", false) } }; stage = nil
        if case .success? = r, said.contains(w), said.contains("没收到回音") == (w == "没收到回音"), a.reins.mustLook { continue }; bad.append("\(w)：说的是 \(said)，要先看：\(a.reins.mustLook)") }; tell("小窗·说给他听的话：没回音、点到别处、拖回来、滚到别处，各说各的，都要先看", bad) }

    // 十一、第三轮核查补的。按编号的那几样走控制器：清单由自检给，窗口清单照假桌面读
    final class Line: Thinker { let s: String; init(_ x: String) { s = x }; func ask(_ text: String, image: Data?) async throws -> String { s }; func abandon() {}; func close() {} }
    let button = node("Button", "取消"), field = node("TextField", "备注"), press = #"{"steps":[{"do":"press","id":0}],"done":false,"say":"x"}"#
    func byID(_ steps: [[String: Any]], _ n: Node, front: Bool = true, _ prep: (WStage, Controller) -> Void = { _, _ in }) -> WRun { monoAhead += 4000; let s = WStage(me, homes[0]), (c, _) = screen(s, 0), i = sheets[0], spot = CGRect(x: s.a.x - 20, y: s.a.y - 10, width: 40, height: 20); if front { s.d.raise(me); s.d.raised = 0 }
      s.d.box = { _ in spot }; s.d.what = { _ in thing(n.role, n.name) }; hand.ask = { _, _, _ in 0 }; Perm.fakeNoScreen = true; defer { Perm.fakeSecret = false; Perm.fakeNoScreen = false; hand.ask = { _, o, _ in o.count - 1 } }
      c.fakeSig = nil; let f = c.pretend(i, Map(display: 2, region: homes[0], px: CGSize(width: i.width, height: i.height)), window: true, wins: [1]); c.pretend(list: [n], hand.panes); prep(s, c); return act(s, c, steps, f) }
    // 小窗走完整的一轮：先核对窗口，再动手
    func turn(front: Bool, says: String? = nil, _ prep: (WStage, Agent) -> Void, _ go: @escaping (WStage, Hand) async throws -> Void) -> (res: [String], s: WStage, a: Agent) { let x = rounds(front: front, says: says, prep, go); return (x.r?.res ?? [x.code], x.s, x.a) }
    func rounds(front: Bool, says: String? = nil, _ prep: (WStage, Agent) -> Void, _ go: @escaping (WStage, Hand) async throws -> Void) -> (r: Agent.Round?, code: String, s: WStage, a: Agent) { monoAhead += 4000; let s = WStage(me, homes[0]), a = Agent(), spot = CGRect(x: s.a.x - 20, y: s.a.y - 10, width: 40, height: 20); a.reins.sees = { true }; begin(s); a.pretend(hand, sheets[0], homes[0]); let h = a.held!; if front { s.d.raise(me); s.d.raised = 0 }
      s.d.box = { _ in spot }; s.d.what = { _ in thing("Button", "取消") }; h.ask = { _, _, _ in 0 }; h.pretendShown([1]); Perm.fakeNoScreen = true; prep(s, a); defer { Perm.fakeSecret = false; Perm.fakeNoScreen = false; stage = nil }
      let r = wait(9000) { try await a.round(Line(says ?? press), "", nil) { _ in try await go(s, h); return ("点", false) } }; if case .success(let x)? = r { return (x, "ok", s, a) }; return (nil, code(r), s, a) }

    // 按之前先亮给他看的那 90、400 毫秒，还有核对完到真动手之间：冒出来的同 App 新窗口，都没看过
    do { var bad: [String] = []; for (p, name) in paces { set(p); for op in ["press", "double"] { let r = byID([["do": op, "id": 0]], button) { s, _ in let was = s.d.box!; var asked = 0; s.d.box = { e in asked += 1; if asked == 1 { s.changed = true; s.hit(.mine, around(s.a)) }; return was(e) } }
      bad += (differs(r, ("rejected", 0)) + (r.code == "window_changed" && b.all.isEmpty ? [] : ["\(r.code)，发出 \(b.all.count) 个事件"])).map { "\(name)·\(op)：\($0)" } } }; set(.fast); tell("按编号·先亮给他看的那一会儿里冒出来的同 App 新窗口：不点", bad) }
    do { var bad: [String] = []; for op in ["press", "double"] { let r = byID([["do": op, "id": 0]], button) { s, _ in let was = s.d.box!; var asked = 0, base = -9; s.d.box = { e in asked += 1; if asked == 1 { base = s.n(.read) }; return was(e) }; s.when = { s, k in k == .read && s.n(.read) == base + 2 }; s.change = { $0.hit(.mine, around($0.a)) } }
      bad += (differs(r, ("rejected", 0)) + (r.code == "covered" && r.mustLook && r.s.n(.move) == 0 ? [] : ["\(r.code)，挪了 \(r.s.n(.move)) 下，要先看：\(r.mustLook)"])).map { "\(op)：\($0)" } }; tell("按编号·核对完才冒出来的同 App 新窗口：不点，要先看", bad) }
    do { let r = turn(front: true, { _, _ in }) { s, h in s.changed = true; s.hit(.mine, around(s.a)); try await h.press(button) }; tell("小窗·核对完、动手前冒出来的同 App 新窗口：不点，要先看", r.res.first?.hasPrefix("1 FAILED") == true && b.all.isEmpty && r.a.reins.mustLook ? [] : ["\(r.res)，发出 \(b.all.count) 个事件，要先看：\(r.a.reins.mustLook)"]) }

    // 刚把它拿到最前面就停下了：前台还不还
    let write: [String: Any] = ["do": "type", "id": 0, "text": "abc"]
    func lent(_ twist: @escaping (WStage, Controller) -> AXError) -> WRun { byID([write], field, front: false) { s, c in s.d.reads = { s.d.front == me ? twist(s, c) : .success } } } // 拿到前面以后，问它输入焦点在哪的那一刻
    func left(_ r: WRun, _ want: String, _ who: pid_t, _ raised: Int) -> [String] { r.status == "rejected" && r.code == want && r.s.d.front == who && r.s.d.raised == raised && r.s.d.focused == 0 && b.all.isEmpty ? [] : ["要 \(want)、最前面 \(who)、换 \(raised) 次，得 \(r.status) \(r.code)、\(r.s.d.front)、\(r.s.d.raised) 次，换焦点 \(r.s.d.focused) 次，发出 \(b.all.count) 个事件"] }
    tell("刚拿到最前面就停下·他接着敲了键、点进了密码框、焦点读不出：都还给原来那个", left(lent { _, c in c.reins.human(.keyboard, "key"); return .success }, "owner_busy", 77, 2) + left(lent { _, _ in deafen(); return .success }, "no_takeover_detection", 77, 2) + left(lent { _, _ in .cannotComplete }, "focus_unknown", 77, 2))
    tell("刚拿到最前面就停下·他在挪鼠标、他点过：不还；他自己切走了、本来就在最前面：不动", left(lent { _, c in c.reins.human(.pointer, "mouse moved"); return .cannotComplete }, "focus_unknown", me, 1) + left(lent { _, c in c.reins.human(.all, "mouse down"); c.reins.human(.keyboard, "key"); return .success }, "owner_busy", me, 1)
      + left(lent { s, c in s.d.front = 88; c.reins.human(.keyboard, "key"); return .success }, "owner_busy", 88, 1) + left(byID([write], field) { s, _ in s.d.reads = { .cannotComplete } }, "focus_unknown", me, 0))
    do { func second(_ twist: @escaping (Controller) -> AXError) -> (String, pid_t, Int) { let r = byID([step("click"), write], field, front: false) { s, c in s.d.reads = { s.d.front == me ? twist(c) : .success } }; return ((r.out["steps"] as? [[String: Any]])?.last?["code"] as? String ?? r.status, r.s.d.front, r.s.d.raised) }
      let x = second { c in c.reins.human(.keyboard, "key"); return .success }, y = second { _ in .cannotComplete }; tell("两步·点成了、第二步才停下：他敲了键才还，只是焦点读不出不还", x == ("owner_busy", 77, 2) && y == ("focus_unknown", me, 1) ? [] : ["\(x) \(y)"]) }
    do { let x = cc("click", 0) { s in s.when = at(.early, 0); s.change = { $0.hit(.mine, around($0.a)) } }, y = cc("double_click", 0) { s in s.when = at(.later, 0); s.change = { $0.hit(.mine, around($0.a)) } }; tell("点之前认出不对：前台还回去；双击做了一半：不还", differs(x, ("rejected", 0)) + differs(y, ("partial", 1)) + (x.s.d.front == 77 && x.s.d.raised == 2 && y.s.d.front == me && y.s.d.raised == 1 ? [] : ["\(x.s.d.front) \(x.s.d.raised)，\(y.s.d.front) \(y.s.d.raised)"])) }
    do { set(.balanced); let x = cc("click", 0) { s in s.when = at(.early, 0); s.change = { _ in deafen() } }; Perm.fakeSecret = false; set(.deliberate); haste = 0; let s = WStage(me, homes[0]), (c, f) = screen(s, 0); b.hook = { h, k in h.type == .mouseMoved && k == 2 ? { c.reins.halt("cancelled", stop: true) } : nil }; let y = act(s, c, [step("click")], f); b.hook = nil; set(.fast) // 喊停那一下在另一条线程上，所以这里照真时间慢慢滑，给它留够时间
      func how(_ r: WRun) -> String { "\(r.status) \(r.code)，最前面 \(r.s.d.front)，按了 \(r.s.n(.down)) 下" }; tell("滑到一半听不见了：前台还回去；他喊停的：不还", how(x) == "interrupted no_takeover_detection，最前面 77，按了 0 下" && how(y) == "interrupted cancelled，最前面 \(me)，按了 0 下" ? [] : [how(x), how(y)]) }
    do { func typing(_ twist: @escaping (Agent) -> AXError) -> [String] { let r = turn(front: false, { s, a in s.d.what = { _ in thing("TextField", "备注") }; s.d.reads = { s.d.front == me ? twist(a) : .success } }) { _, h in try await h.type(field, word, append: false) }; return r.res.first?.hasPrefix("1 FAILED") == true && r.s.d.front == 77 && r.s.d.raised == 2 && b.all.isEmpty ? [] : ["\(r.res)，最前面 \(r.s.d.front)，换了 \(r.s.d.raised) 次"] }
      tell("小窗·刚拿到最前面就停下：他接着敲了键、焦点读不出，都还回去", typing { a in a.reins.human(.keyboard, "key"); return .success } + typing { _ in .cannotComplete }) }

    // 图里早就弹着的菜单（层级 101）：点的就是里头的一项，不能说成按下去以后变了
    func item(_ op: String, whole: Bool, gone: Bool = false) -> WRun { let s = WStage(me, homes[0]); box(s, me, around(s.a), 101); s.d.wins = s.d.wins.filter { $0.pid == me } + s.d.wins.filter { $0.pid != me }; s.d.main = homes[0]; let (c, f) = screen(s, 0, window: !whole, wins: whole ? [1, 2, 9] : [1, 9]); if gone { s.when = at(.after, 0); s.change = { $0.d.wins.removeAll { $0.num == 9 } } }
      return act(s, c, [op == "scroll" ? ["do": "scroll", "x": 200, "y": 150, "dy": 300] : step(op)], f) }
    tell("图里早就弹着的菜单·单击、右键、按住、滚动：照样做完，不逼它重看", [false, true].flatMap { w in ["click", "right_click", "hold", "scroll"].flatMap { op in let r = item(op, whole: w); return r.status == "completed" && !r.mustLook ? [] : ["\(w ? "整屏" : "单窗")·\(op)：\(r.status) \(r.code) \(r.note)，要先看：\(r.mustLook)"] } })
    tell("按下那一刻菜单自己收了：说不准", ["click", "right_click", "hold"].flatMap { op in let r = item(op, whole: false, gone: true); return (differs(r, ("unknown", 1)) + (r.mustLook ? [] : ["没要求先看"])).map { "\(op)：\($0)" } })

    // 拖动：落点、起点各自变了，说的话要对得上
    do { let s = WStage(me, homes[0]); s.d.wins = [Hand.Desk.Win(pid: me, num: 3, r: CGRect(x: s.z.x - 50, y: s.z.y - 90, width: 240, height: 200), name: "A")] + s.d.wins.filter { $0.pid == me } + s.d.wins.filter { $0.pid != me }; s.d.main = homes[0]; s.when = at(.after, 0); s.change = { s in s.d.wins = s.d.wins.filter { $0.num == 1 } + s.d.wins.filter { $0.num != 1 } }
      let (c, f) = screen(s, 0, window: false, wins: [1, 2, 3]), r = act(s, c, [step("drag")], f); tell("拖动·起点那扇只是被抬到前面、盖住了落点：不算跟着过来，说不准", differs(r, ("unknown", 1)) + (upAt(r) == s.z && r.note.contains("dropped on a different window") && r.mustLook ? [] : ["松在 \(String(describing: upAt(r)))，\(r.note)，要先看：\(r.mustLook)"])) }
    do { let r = cc("drag", 0) { s in s.when = mid; s.change = { s in s.hit(.other, around(s.z)); s.d.wins.insert(Hand.Desk.Win(pid: me, num: 10, r: around(s.a), name: "A", title: "新框"), at: 0) } }; tell("拖动·拖回起点、起点上冒出了它自己的新框：松在那儿，但不说回到了原处", differs(r, ("unknown", 1)) + (upAt(r) == r.s.a && !r.note.contains("where it started") && dropped(r) == [200, 150] && Agent.hedge(r.note).contains("可能点到了别的窗口") && r.mustLook ? [] : ["松在 \(String(describing: upAt(r)))，\(r.note)，\(dropped(r))"])) }
    // 换主窗口：看过之后他敲过，就不换；又看过一次，就能换
    do { func swap(_ again: Bool) -> String { monoAhead += 4000; let s = WStage(me, homes[0]), h = Hand(NSRunningApplication.current), who = Reins.front; begin(s); s.d.raise(me); s.d.named = { _ in fake }; h.reins.sees = { true }; Reins.front = { me }; defer { Reins.front = who; stage = nil }; _ = try? h.read(); h.reins.human(.keyboard, "key"); if again { monoAhead += 200; h.known = mono() }; return code(Result { try h.pick("另一扇") }) }
      let got = [swap(false), swap(true)]; tell("换主窗口·看过之后他敲过就不换，再看过一次又能换", got == ["stale_elements", "ok"] ? [] : ["\(got)"]) }

    // 松手的时候分不清是不是连他的也松了，窗口又同时变了：两样都要说
    func blur(_ op: String, _ prep: @escaping (WStage) -> Void = { _ in }) -> WRun { let I = Input.shared; var n: UInt32 = 0; I.fresh(); I.nap = {}; I.witness = prove(Witness { $0 == .leftMouseDown ? n : 0 }, .leftMouseDown) { n += 1 }; defer { I.witness = nil; I.nap = { usleep(2000) }; I.fresh() }; return cc(op, 0) { s in s.each = { _, k, _ in if k == .down { n += 2 } }; prep(s) } }
    func both(_ r: WRun, _ at: CGPoint, _ ok: (String) -> Bool) -> [String] { r.status == "interrupted" && r.code == "unclear_owner" && r.out["maybeReleasedOwners"] as? [String] == ["leftButton"] && upAt(r) == at && r.mustLook && ok(r.note) ? [] : ["\(r.status) \(r.code)，松在 \(String(describing: upAt(r)))，\(r.note)，\(r.out["maybeReleasedOwners"] ?? "没写")"] }
    do { let r = blur("drag") { s in s.when = { s, k in k == .read && s.n(.drag) > 0 && s.n(.up) == 0 }; s.change = { $0.hit(.mine, around($0.z)) } }; tell("松手分不清·落点上同时弹了框：两样都说", (r.s.changed ? [] : ["变化没撞上"]) + both(r, r.s.z) { $0.contains("dropped on a different window") }) }
    do { let r = blur("drag") { s in s.when = mid; s.change = { $0.hit(.other, around($0.z)) } }; tell("松手分不清·正拖回起点：松在哪儿、为什么，也都说", (r.s.changed ? [] : ["变化没撞上"]) + both(r, r.s.a) { $0.contains("where it started") } + (dropped(r) == [200, 150] ? [] : ["\(dropped(r))"])) }
    do { let r = blur("drag"); tell("松手分不清·窗口没变：不多说窗口的事", both(r, r.s.z) { !$0.contains("window") }) }
    do { let r = blur("click"), p = (r.out["steps"] as? [[String: Any]])?.first?["progress"] as? [String: Any]; tell("松手分不清·单击：照实写点了一下", both(r, r.s.a) { $0.isEmpty } + (p?["clicks"] as? Int == 1 ? [] : ["\(p ?? [:])"])) }
    // 十二、第四轮核查补的（11 条）
    // 列完清单它自己又弹出的菜单、补全列表（层级 101）盖住了目标：不算窗口变了，可退到真鼠标时不许点上去。列清单时就弹着的，点的就是里头的一项，照样点
    func menu(_ s: WStage, _ p: CGPoint) { s.d.main = homes[0]; s.d.wins.insert(Hand.Desk.Win(pid: me, num: 9, r: around(p), name: "A", layer: 101), at: 0) }
    let unseen: (WRun) -> [String] = { r in differs(r, ("rejected", 0)) + (r.code == "covered" && r.mustLook && b.all.isEmpty ? [] : ["\(r.code)，发出 \(b.all.count) 个事件，要先看：\(r.mustLook)"]) }
    do { var bad: [String] = []; for (p, name) in paces { set(p); for op in ["press", "double"] { bad += unseen(byID([["do": op, "id": 0]], button) { s, _ in s.changed = true; menu(s, s.a) }).map { "\(name)·\(op)：\($0)" }
      bad += unseen(byID([["do": op, "id": 0]], button) { s, _ in let was = s.d.box!; var asked = 0; s.d.box = { e in asked += 1; if asked == 1 { s.changed = true; menu(s, s.a) }; return was(e) } }).map { "\(name)·\(op)·亮给他看时：\($0)" } } }; set(.fast); tell("按编号·列完清单、亮给他看时才弹出的菜单盖住了目标：不点，要先看", bad) }
    do { var bad: [String] = []; for (op, n) in [("press", 1), ("double", 2)] { let r = byID([["do": op, "id": 0]], button) { s, c in menu(s, s.a); c.pretend(list: [button], hand.panes) }; if r.status != "completed" || r.s.n(.down) != n || r.mustLook { bad.append("\(op)：\(r.status) \(r.code)，按了 \(r.s.n(.down)) 下") } }
      let far = byID([["do": "press", "id": 0]], button) { s, _ in menu(s, s.z) }; if far.status != "completed" || far.s.n(.down) != 1 { bad.append("菜单没盖着目标：\(far.status) \(far.code)") }; tell("按编号·列清单时就弹着的菜单、后来弹出但没盖着目标的：照样点", bad) }
    do { let x = turn(front: true, { s, _ in menu(s, s.a) }) { _, h in try await h.press(button) }, sent = b.all.count, y = turn(front: true, { s, a in menu(s, s.a); a.held!.pretendShown([1]) }) { _, h in try await h.press(button) }
      tell("小窗·列完清单才弹出的菜单盖住了目标：不点，要先看；早就弹着的照样点", (x.res.first?.hasPrefix("1 FAILED") == true && sent == 0 && x.a.reins.mustLook ? [] : ["\(x.res)，发出 \(sent) 个事件，要先看：\(x.a.reins.mustLook)"]) + (y.res == ["1 ok"] && y.s.n(.down) == 1 ? [] : ["\(y.res)，按了 \(y.s.n(.down)) 下"])) }
    // 核对窗口一共读好几次清单：不管夹在哪两次中间冒出来，都不能点上去
    do { var bad: [String] = []; for k in 1...4 { let r = byID([["do": "press", "id": 0]], button) { s, _ in let was = s.d.box!; var asked = 0, base = -9; s.d.box = { e in asked += 1; if asked == 1 { base = s.n(.read) }; return was(e) }; s.when = { s, x in x == .read && s.n(.read) == base + k }; s.change = { $0.hit(.mine, around($0.a)) } }
      bad += (differs(r, ("rejected", 0)) + (["window_changed", "covered"].contains(r.code) ? [] : [r.code])).map { "第 \(k) 次之后：\($0)" } }; tell("按编号·核对窗口那几次读清单中间冒出来的同 App 新窗口：都不点", bad) }

    // 按编号退到真鼠标：一下都没按、他只是挪了一下，一样让一回；慢档、他又挪一次、他点了，照旧停
    do { var bad: [String] = []; func nudged(_ op: String, _ f: @escaping (Controller, Int) -> Void) -> WRun { byID([["do": op, "id": 0]], button) { _, c in b.hook = { h, k in h.type == .mouseMoved ? { f(c, k) } : nil } } }
      func again(_ r: WRun) -> Int { (r.out["steps"] as? [[String: Any]])?.first?["waitedAgain"] as? Int ?? 0 }; func say(_ r: WRun) -> String { "\(r.status) \(r.code)，让了 \(again(r)) 回，按了 \(r.s.n(.down)) 下，要先看：\(r.mustLook)" }
      for (p, name) in paces { set(p); for (op, n) in [("press", 1), ("double", 2)] { let slow = p == .deliberate, one = nudged(op) { c, k in if k == 1 { c.reins.human(.pointer, "mouse moved") } }, more = nudged(op) { c, _ in c.reins.human(.pointer, "mouse moved") }, tap = nudged(op) { c, k in if k == 1 { c.reins.human(.all, "mouse down") } }
        if slow ? one.status != "interrupted" || again(one) != 0 || one.s.n(.down) != 0 || !one.mustLook : one.status != "completed" || again(one) != 1 || one.s.n(.down) != n || one.mustLook || one.held { bad.append("\(name)·\(op)·挪一下：\(say(one))") }
        if more.status != "interrupted" || more.s.n(.down) != 0 || again(more) != (slow ? 0 : 1) || !more.mustLook { bad.append("\(name)·\(op)·一直挪：\(say(more))") }
        if tap.status != "interrupted" || tap.s.n(.down) != 0 || again(tap) != 0 || !tap.mustLook { bad.append("\(name)·\(op)·点了：\(say(tap))") } } }; set(.fast); b.hook = nil; tell("按编号·滑过去的时候他挪了一下：等他停手只点一次；慢档、一直挪、他点了：照旧停", bad) }

    // 刚把它拿到最前面，他在别的窗口上滚了一下、接着打字：那不是在用它，照样让开、还前台。滚的、点的走真正的监听那条路
    let aside = CGPoint(x: homes[0].maxX + 30, y: homes[0].maxY + 30) // 只有别人那扇窗在那儿
    func hear(_ r: Reins, _ y: CGEventType, _ p: CGPoint) { let e = heard(y); e.location = p; if let x = Tap({ _ in }).sift(y, e, Input()) { r.human(x.scope, x.by, at: x.at) } }
    func thenTypes(_ who: pid_t, _ f: @escaping (WStage, Reins) -> Void) -> [String] { left(lent { s, c in f(s, c.reins); c.reins.human(.keyboard, "key"); return .success }, "owner_busy", who, who == me ? 1 : 2) }
    tell("刚拿到最前面·他在别的窗口上滚了一下、又打字：还给原来那个", thenTypes(77) { _, r in hear(r, .scrollWheel, aside) })
    tell("刚拿到最前面·他在它的窗口上滚过、点过再打字，或者打了字再点它：都不还", thenTypes(me) { s, r in hear(r, .scrollWheel, s.a) } + thenTypes(me) { s, r in hear(r, .leftMouseDown, s.a); hear(r, .leftMouseUp, s.a) } + left(lent { s, c in c.reins.human(.keyboard, "key"); c.reins.human(.all, "mouse down", at: s.a); return .success }, "owner_busy", me, 1))
    tell("刚拿到最前面·他点过它，又在别处一路滚了两千下、再打字：还记得他点过，不还", thenTypes(me) { s, r in r.human(.all, "mouse down", at: s.a); for _ in 0..<2000 { r.human(.all, "scroll", at: aside) } })

    // 按编号让开以后、等他停手的时候他又动了：点了、滚了、敲了都不接着按，哪怕是在别的窗口上；只是又挪了一下的，等他停手照按
    func waited(_ r: WRun) -> [Int] { (r.out["steps"] as? [[String: Any]] ?? []).map { $0["waitedAgain"] as? Int ?? 0 } }; func how(_ r: WRun) -> String { "\(r.status) \(r.code)，让了 \(waited(r)) 回，按了 \(r.s.n(.down)) 下，要先看：\(r.mustLook)" }
    func yields(_ steps: [[String: Any]], front: Bool = true, _ f: @escaping (Reins) -> Void) -> WRun { defer { b.hook = nil }; return byID(steps, button, front: front) { _, c in b.hook = { h, k in h.type == .mouseMoved && k == 1 ? { let r = c.reins; r.human(.pointer, "mouse moved"); let t = wall(); while r.halted, wall() - t < 1000 { usleep(1_000) }; f(r) } : nil } } }
    do { var bad: [String] = []; for front in [true, false] { let where_ = front ? "本来就在最前面" : "刚拿到最前面"
        for (n, scope, f) in [("点了", "all", { hear($0, .leftMouseDown, aside); hear($0, .leftMouseUp, aside) }), ("滚了", "all", { hear($0, .scrollWheel, aside) }), ("敲了", "keyboard", { $0.human(.keyboard, "key") })] as [(String, String, (Reins) -> Void)] { let r = yields([["do": "press", "id": 0]], front: front, f); if r.status != "interrupted" || r.code != "owner_took_over" || r.out["scope"] as? String != scope || waited(r) != [1] || r.s.n(.down) != 0 || !r.mustLook { bad.append("\(where_)·\(n)：\(how(r)) \(r.out["scope"] ?? "")") } }
        let r = yields([["do": "press", "id": 0]], front: front) { $0.human(.pointer, "mouse moved") }; if r.status != "completed" || waited(r) != [1] || r.s.n(.down) != 1 { bad.append("\(where_)·又挪了一下：\(how(r))") } }
      let r = yields([["do": "press", "id": 0]]) { $0.stir() }, m = (r.out["steps"] as? [[String: Any]])?.first?["message"] as? String ?? ""; if r.status != "rejected" || r.code != "stale_elements" || !m.contains("显示器变了") || m.contains("点过") || waited(r) != [1] || r.s.n(.down) != 0 || r.mustLook { bad.append("换了显示器：\(how(r)) \(m)") }
      tell("按编号·让开以后他又点了、滚了、敲了，哪怕在别的窗口上：不接着按，照他拿回去了说；换了显示器：不按，不说成他点过；只是又挪了一下：照按", bad) }
    do { let r = yields([["do": "press", "id": 0], step("click")]) { _ in }; tell("同一批里按编号的让过他一回，后面照画面点的照样做", r.status == "completed" && waited(r) == [1, 0] && r.s.n(.down) == 2 ? [] : [how(r)]) }
    // 正好夹在“看门关没关”和“问停没停”中间他挪了一下：算他挪了，不说成按住超过 10 秒
    do { var once = false; let r = byID([["do": "press", "id": 0]], button) { _, c in Input.shared.peeked = { if !once, c.reins.now == .pointer { once = true; c.reins.human(.pointer, "mouse moved") } } }; Input.shared.peeked = nil; tell("按编号·正好夹在看门和问停中间他挪了一下：等他停手照按，不说成按住超时", once && r.status == "completed" && waited(r) == [1] && r.s.n(.down) == 1 ? [] : [how(r)]) }
    do { let l = NSLock(); var said: [String] = []; let r = byID([["do": "press", "id": 0]], button) { _, c in c.state = { x in l.withLock { said.append(x) } }; b.hook = { h, k in h.type == .mouseMoved && k == 1 ? { c.reins.human(.pointer, "mouse moved") } : nil } }, got = l.withLock { said.filter { $0.contains("停手") } }; b.hook = nil
      tell("按编号·让开以后小条上写明停手后会接着做", r.status == "completed" && waited(r) == [1] && got == ["停手后接着做"] ? [] : ["\(how(r)) \(got)"]) }
    // 等的时候他把光标停到小条上：写明要挪开才接着做，挪开就接着
    do { let bar = CGRect(x: 1600, y: 10, width: 200, height: 40), on = CGPoint(x: 1700, y: 30), l = NSLock(); var said: [String] = []; defer { b.hook = nil; b.move(nil) }; let r = byID([["do": "press", "id": 0]], button) { s, c in s.d.panel = [bar]; c.state = { x in l.withLock { said.append(x) } }
        b.hook = { h, k in h.type == .mouseMoved && k == 1 ? { let r = c.reins; r.human(.pointer, "mouse moved"); let t = wall(); while r.halted, wall() - t < 1000 { usleep(1_000) }; usleep(20_000); b.move(on); usleep(150_000); b.move(nil) } : nil } }, got = l.withLock { said.filter { $0.contains("停手") || $0.contains("挪开") } }
      tell("按编号·等的时候他把光标停到小条上：写明挪开才接着做，挪开就接着按", r.status == "completed" && waited(r) == [1] && got == ["停手后接着做", "挪开光标就接着做"] ? [] : ["\(how(r)) \(got)"]) }
    // 刚等完他停手、还没动手的那一丝空隙。那一刻小条上写回“正在操作”，趁这一下点
    do { var armed = false; let r = byID([["do": "press", "id": 0]], button) { _, c in c.state = { x in if armed, x.hasPrefix("正在操作") { armed = false; hear(c.reins, .leftMouseDown, aside); hear(c.reins, .leftMouseUp, aside) } }; b.hook = { h, k in h.type == .mouseMoved && k == 1 ? { armed = true; c.reins.human(.pointer, "mouse moved") } : nil } }; b.hook = nil
      tell("按编号·让开以后刚等完他停手，他点了别处：不按，照他拿回去了说，不说成画面旧了", !armed && r.status == "interrupted" && r.code == "owner_took_over" && r.out["scope"] as? String == "all" && waited(r) == [1] && r.s.n(.down) == 0 && r.mustLook ? [] : ["\(how(r)) \(armed)"]) }
    // 答完「借」、还没点下去，他按了一下 ⇧：就是不要，前台也不换；接着打字母的，等他停了照点
    do { defer { Reins.gap = 60 }; Reins.gap = 400; var got: [String] = []; for (front, by) in [(false, "modifier key"), (true, "modifier key"), (false, "key")] { let r = byID([["do": "press", "id": 0], ["do": "wait", "ms": 1]], button, front: front) { _, c in hand.grants.clear(); c.pretendAsk(hand) { _ in c.reins.human(.all, "mouse down"); c.reins.human(.all, "mouse up"); Thread.detachNewThread { usleep(150_000); c.reins.human(.keyboard, by) }; return 0 } }
        got.append("\(front) \(r.status) \(r.code) \(r.out["scope"] as? String ?? "") 按 \(r.s.n(.down)) 换 \(r.s.d.raised) \(r.mustLook)") }; hand.grants.waive("lend")
      tell("按编号·答完「借」他按一下 ⇧：不点，前台也不换，照他拿回去了说；接着打字母的，等他停了照点", got == ["false interrupted owner_took_over keyboard 按 0 换 0 true", "true interrupted owner_took_over keyboard 按 0 换 0 true", "false completed   按 1 换 1 false"] ? [] : got) }
    // 答完「借」、App 刚拿到最前面，他才按那一下 ⇧：一样是“不要”，原因照说 modifier key（Claude 再来之前要先问他），前台还给他。敲的是普通键的，照旧
    do { var got: [String] = []; for (op, by, late) in [("press", "modifier key", false), ("type", "modifier key", false), ("press", "modifier key", true), ("type", "modifier key", true), ("press", "key", false), ("type", "key", false)] { let typing = op == "type", r = byID([typing ? write : ["do": op, "id": 0]], typing ? field : button, front: false) { s, c in hand.grants.clear(); c.pretendAsk(hand) { _ in c.reins.human(.all, "mouse down"); c.reins.human(.all, "mouse up"); return 0 }
          var once = false; func hits() { if s.d.front == me, !once { once = true; usleep(1500); c.reins.human(.keyboard, by); if late { monoAhead += 3500 } /* 那个 App 答话慢，过了三秒才查出来 */ } }; if typing { s.d.reads = { hits(); return .success } } else { s.d.risen = hits } }
        got.append("\(op) \(by)\(late ? "，晚" : "")：\(r.status) \(r.code) \((r.out["by"] as? String ?? "").prefix(16)) 最前面 \(r.s.d.front) 换 \(r.s.d.raised) 焦点 \(r.s.d.focused) 发出 \(b.all.count) \(r.mustLook)") }; hand.grants.waive("lend")
      let tail = " 最前面 77 换 2 焦点 0 发出 0 ", want = ["press modifier key：interrupted owner_took_over modifier key\(tail)true", "type modifier key：interrupted owner_took_over modifier key\(tail)true", "press modifier key，晚：interrupted owner_took_over modifier key\(tail)true", "type modifier key，晚：interrupted owner_took_over modifier key\(tail)true", "press key：interrupted owner_took_over key, right after\(tail)true", "type key：rejected owner_busy \(tail)false"]
      tell("按编号·答完「借」、刚切到前台他才按 ⇧：说成“不要”，不说成“正忙，等一等再来”；敲普通键的照旧；前台都还给他", got == want ? [] : got) }
    // 同一批第二步：弹过框的，他答完、手离开按钮的那几下不算拿回去；没弹过的，中间挪了、等他停手的时候又挪了，都算
    do { defer { Reins.gap = 60 }; var got: [String] = []; for mode in ["弹过框", "弹过框，答完按 ⇧", "没弹框，刚开头挪", "没弹框，等的时候挪"] { let boxed = mode.hasPrefix("弹过框"); Reins.gap = boxed ? 400 : 60 /* 他答完到手离开，要在“停满一秒”以内 */; var asked = 0, left = false, k = 0; let r = byID([["do": "press", "id": 0], ["do": "press", "id": 0]], node("Button", boxed ? "删除" : "取消")) { s, c in let what = s.d.what!; func moved() { c.reins.human(.pointer, "mouse moved") }
          s.d.what = { e in if left { left = false; if mode.hasSuffix("⇧") { c.reins.human(.keyboard, "modifier key") } else { moved() } }; return what(e) }; if boxed { c.pretendAsk(hand) { _ in asked += 1; c.reins.human(.all, "mouse down"); c.reins.human(.all, "mouse up"); left = true; return 0 } }
          let calm = hand.calm; hand.calm = { ch in if ch == .pointer { k += 1; if k == 2, mode == "没弹框，等的时候挪" { moved() } }; try calm(ch) }; if mode == "没弹框，刚开头挪" { b.hook = { h, i in h.type == .leftMouseUp && i == 1 ? { left = true } : nil } } }; b.hook = nil
        got.append("\(r.status) \(r.out["scope"] as? String ?? "") 按 \(r.s.n(.down)) 问 \(asked)") }
      tell("按编号·第二步弹过框的，他手离开按钮不算拿回去，按了 ⇧ 的算；没弹框的，刚开头挪了、等的时候挪了都算", got == ["completed  按 2 问 2", "interrupted keyboard 按 1 问 2", "interrupted pointer 按 1 问 0", "interrupted pointer 按 1 问 0"] ? [] : got) }
    // 小窗整轮：让开一回照样只按一次；让开以后光标停到小窗上的，记下来；做成以后下一步不受牵连；等的时候按了暂停马上停
    do { let bar = CGRect(x: 1600, y: 10, width: 200, height: 40), on = CGPoint(x: 1700, y: 30), keep = Reins.patience; defer { Reins.patience = keep; b.hook = nil; b.move(nil) }; let two = #"{"steps":[{"do":"press","id":0},{"do":"press","id":0}],"done":false,"say":"x"}"#
      func go(_ says: String? = nil, most: Double = 5000, done: @escaping () -> Void = {}, _ f: @escaping (Agent) -> Void) -> (res: [String], mark: String, n: Int, ms: Double) { Reins.patience = most; let from = wall(), x = rounds(front: true, says: says, { s, a in s.d.panel = [bar]; a.reins.who = "你"; b.hook = { h, k in h.type == .mouseMoved && k == 1 ? { a.reins.human(.pointer, "mouse moved"); let t = wall(); while a.reins.halted, wall() - t < 1000 { usleep(1_000) }; usleep(20_000); f(a) } : nil } }) { _, h in try await h.press(button); done() }; b.hook = nil; b.move(nil); return (x.r?.res ?? [x.code], "\(x.r?.taken ?? false) \(x.r?.parked ?? false)", x.s.n(.down), wall() - from) }
      func again() -> (res: [String], mark: String, n: Int) { let x = rounds(front: true, { s, a in s.d.panel = [bar]; b.hook = { h, k in h.type == .mouseMoved && k <= 2 ? { a.reins.human(.pointer, "mouse moved") } : nil } }) { _, h in try await h.press(button) }; b.hook = nil; b.move(nil); return (x.r?.res ?? [x.code], "\(x.r?.taken ?? false) \(x.r?.parked ?? false)", x.s.n(.down)) }
      let twice = again(), once = go { _ in }, park = go(most: 400) { _ in b.move(on) }, then = go(two, done: { b.put(on) }) { _ in }, rest = go { a in b.move(on); usleep(100_000); a.pause() }; var bad: [String] = []
      if once.res != ["1 ok"] || once.mark != "false false" || once.n != 1 { bad.append("挪一下：\(once)") }; if twice.res.first?.contains("INTERRUPTED by the owner (pointer") != true || twice.mark != "true true" || twice.n != 0 { bad.append("让过一回又挪：\(twice)") }; if park.res.first?.contains("自己的小窗上") != true || park.mark != "true true" || park.n != 0 { bad.append("停到小窗上：\(park)") }
      if then.res != ["1 ok", "2 ok"] || then.n != 2 { bad.append("下一步：\(then)") }; if rest.res.first?.contains("暂停") != true || rest.mark.hasPrefix("true") == false || rest.n != 0 || rest.ms > 2500 { bad.append("按了暂停：\(rest)") }
      tell("小窗整轮·让开一回只按一次；光标停到小窗上的记下来、不拽走；做成以后下一步开始时光标正好在小窗上，照做；等的时候按了暂停，马上停", bad) }
    // 真走一遍“看”（只有读清单这一下是假的）：清单上写着几号，就按得到几号；自己按过的开关变了样，沿用旧号；它自己变了、有一批没做成的，往后编
    do { let other = Node(el: AXUIElementCreateApplication(99998), role: "Button", name: "取消", value: "", depth: 1); func tick(_ v: String) -> Node { Node(el: AXUIElementCreateApplication(99997), role: "CheckBox", name: "记住我", value: v, depth: 1) }; var bad: [String] = []
      _ = byID([["do": "wait", "ms": 1]], button) { s, c in let near = s.d.box!, far = CGRect(x: s.z.x - 20, y: s.z.y - 10, width: 40, height: 20); s.d.box = { CFEqual($0, other.el) ? far : near($0) }
        func look(_ ns: [Node]) -> [Int] { s.d.tree = { ns }; guard case .success(let x)? = wait(5000, { try await c.observe(["mode": "elements"]) }) else { return [-1, -1] }; let k = (x.0["elements"] as? String ?? "").split(separator: "\n").compactMap { Int($0.prefix { $0 != ":" }) }; return k.count == ns.count ? k : [-1, -1] }
        func press(_ i: Int) -> String { serial += 1; let id = "v\(serial)"; switch wait(9000, { try await c.act(["actionId": id, "steps": [["do": "press", "id": i]]]) }) { case .success(let o)?: return o["status"] as? String ?? ""; case .failure(let e)?: return (e as? Err)?.code ?? "\(e)"; case nil: return "卡死" } }
        let a = look([button, other]), same = look([button, other]), hit = press(a[1]), spot = b.all.first { $0.type == .leftMouseDown }?.p; if a[0] < 1 || a != same || hit != "completed" || spot.map({ Input.near($0, s.z) }) != true { bad.append("头一份 \(a)，再看 \(same)，按 \(a[1])：\(hit) \(String(describing: spot))") }
        s.d.acts = ["AXPress"]; s.d.answer = .success; let c1 = look([tick(""), other]), did = press(c1[0]), c2 = look([tick("1"), other]), c3 = look([tick("0"), other]); if c1[0] <= a[1] || did != "completed" || s.d.pressed != 1 || c2 != c1 || c3[0] <= c1[1] { bad.append("开关：\(c1) \(did)，我们按过 \(c2)，它自己变 \(c3)") }
        let wrong = press(9999), stale = press(c3[0]), c4 = look([tick("0"), other]), again = press(c4[1]); if wrong != "unknown_element" || stale != "stale_elements" || c4[0] <= c3[1] || again != "completed" || s.d.pressed != 2 { bad.append("写错以后：\(wrong) \(stale) \(c4) \(again)") } }
      tell("真看一遍清单：写着几号就按得到几号；自己按过的开关沿用旧号；它自己变了、有一批没做成的，往后编、旧号不认", bad) }
    // 清单重列过、编号往后挪了：按新号按到的是那一个，照旧号写的整批不做
    do { let other = Node(el: AXUIElementCreateApplication(99998), role: "Button", name: "取消", value: "", depth: 1); func pick(_ i: Int) -> WRun { byID([["do": "press", "id": i]], button) { s, c in let near = s.d.box!, far = CGRect(x: s.z.x - 20, y: s.z.y - 10, width: 40, height: 20); s.d.box = { CFEqual($0, other.el) ? far : near($0) }; _ = c.relist([button, other], "", hand.panes) } }
      func hit(_ r: WRun, _ p: (WStage) -> CGPoint) -> Bool { r.status == "completed" && r.s.n(.down) == 1 && b.all.first { $0.type == .leftMouseDown }.map { Input.near($0.p, p(r.s)) } == true }
      let two = pick(2), ok2 = hit(two) { $0.z }, one = pick(1), ok1 = hit(one) { $0.a }, old = pick(0); tell("清单重列以后：按新号按到的是那一个；照旧号写的整批不做", ok1 && ok2 && old.code == "stale_elements" && b.all.isEmpty ? [] : [how(one), how(two), how(old)]) }
    // 刚切到前台、等他停手的时候他敲了键，正好卡在“三秒以内”那条线上：头一问说是、再问就过了三秒，也照样让开。读窗口清单那一下把假时钟往前拨四秒
    do { func edge(_ s: WStage, _ h: Hand, _ r: Reins, _ tell: (@escaping () -> Void) -> Void) -> [String] { var armed = false; let was = s.d.read; s.d.read = { was?(); if armed { armed = false; monoAhead += 4000 } }; let up = code(Result { try h.front() }); r.human(.all, "scroll", at: aside); r.human(.pointer, "mouse moved"); tell { if !armed { armed = true; r.human(.keyboard, "key") } }
        let got = code(Result { try h.calm(.pointer) }); return up == "ok" && got == "停了" && r.halted && r.cut.scope == .keyboard && !armed ? [] : ["\(up) \(got)，停了：\(r.halted)，说的是 \(r.cut.scope?.rawValue ?? "")，拨过钟：\(!armed)"] }
      let s = WStage(me, homes[0]), (c, _) = screen(s, 0), one = edge(s, hand, c.reins) { f in c.state = { if $0.contains("停手") { f() } } }; stage = nil
      let z = WStage(me, homes[0]), a = Agent(); a.reins.sees = { true }; begin(z); a.pretend(hand, sheets[0], homes[0]); let two = edge(z, a.held!, a.reins) { f in a.status = { if $0.contains("停手") { f() } } }; stage = nil; tell("刚切到前台、等的时候他敲了键，正好卡在三秒那条线上：两条路都让开，不当成他停手了", one + two) }

    // 先切了前台才弹的确认框（⌘ 回车要问）：他点「不」，一下没按，前台还回去。想了八秒、走过去点那一下，都不算他要用它
    func refuses(_ f: @escaping (WStage, Reins) -> Void) -> (res: [String], s: WStage, a: Agent) { turn(front: false, { s, a in let r = a.reins; a.held!.ask = { _, o, _ in f(s, r); monoAhead += 8000; r.human(.pointer, "mouse moved"); r.human(.all, "mouse down", at: aside); r.human(.all, "mouse up", at: aside); r.forgive(since: mono() - 700); return o.count - 1 } }) { _, h in try await h.key("cmd+return") } }
    func back(_ r: (res: [String], s: WStage, a: Agent), _ who: pid_t) -> [String] { r.res.first?.hasPrefix("1 FAILED") == true && b.all.isEmpty && r.s.d.front == who && r.s.d.raised == (who == me ? 1 : 2) ? [] : ["\(r.res)，最前面 \(r.s.d.front)，换了 \(r.s.d.raised) 次，发出 \(b.all.count) 个事件"] }
    tell("先切前台才弹的确认框·他想了八秒、点「不」：一下没按，前台还给原来那个", back(refuses { _, _ in }, 77))
    tell("先切前台才弹的确认框·框还开着的时候他点过它：不还", back(refuses { s, r in r.human(.all, "mouse down", at: s.a) }, me))
    // 第一步把它拿到最前面、做成了，他接着打字；第二步发现窗口变了，不做就退出来：前台也要还
    do { let two = #"{"steps":[{"do":"press","id":0},{"do":"press","id":0}],"done":false,"say":"x"}"#; func second(_ types: Bool) -> (res: [String], s: WStage, a: Agent) { turn(front: false, says: two, { _, _ in }) { s, h in try await h.press(button); if types { h.reins.human(.keyboard, "key") }; s.hit(.mine, around(s.z)) } }
      func ok(_ r: (res: [String], s: WStage, a: Agent), _ who: pid_t) -> [String] { r.res.first == "1 ok" && r.res.last?.hasPrefix("2 NOT RUN") == true && r.s.d.front == who && r.s.d.raised == (who == me ? 1 : 2) && r.s.n(.down) == 1 ? [] : ["\(r.res)，最前面 \(r.s.d.front)，换了 \(r.s.d.raised) 次，按了 \(r.s.n(.down)) 下"] }
      tell("小窗两步·第一步做成、他接着打字，第二步窗口变了没做：前台还回去；他没打字就不动", ok(second(true), 77) + ok(second(false), me)) }
    // 看过以后他滚的是它的窗口：里头的东西挪了，手里的编号不算数。滚别人的不碍事
    do { func rolled(_ p: CGPoint) -> WRun { byID([["do": "press", "id": 0]], button) { _, c in hear(c.reins, .scrollWheel, p) } }; let x = rolled(CGPoint(x: homes[0].minX + 20, y: homes[0].minY + 20)), n = b.all.count, y = rolled(aside)
      tell("看过以后他滚了它的窗口：旧编号不点；滚的是别人的窗口：照样点", (x.code == "stale_elements" && n == 0 ? [] : ["滚它的：\(x.status) \(x.code)，发出 \(n) 个事件"]) + (y.status == "completed" && y.s.n(.down) == 1 ? [] : ["滚别人的：\(y.status) \(y.code)"])) }

    // 十三、不接鼠标的透明层（上面每一条都已经压着三层了），单独再查几样
    let hole = CGPoint(x: 1900, y: 1070) // 什么窗都没有的地方
    do { let s = WStage(me, homes[0]); s.d.raise(me); Hand.desk = s.d; let got = Hand.tops([s.a, aside, hole]), who = Hand.owners(me), them = [who(s.a), who(aside), who(hole), who(s.a)]; box(s, 88, around(s.a), 1000); let over = Hand.tops([s.a, s.z]), past = Hand.tops([s.a], through: [9]); s.d.mute = true; let dumb = Hand.tops([s.a]), nobody = [Hand.owners(me)(s.a), Hand.owners(55)(s.a)]
      tell("按下去会落到哪扇窗：透明层当它不在，接鼠标的照算，说好不算的往下找，没有窗的地方是桌面，说不出来是零", got == [1, 2, Hand.Desk.floor] && over == [9, 1] && past == [1] && dumb == [0] && Hand.tops([]).isEmpty ? [] : ["\(got) \(over) \(past) \(dumb)"])
      tell("那一点上是谁的窗口：不认成铺在上面的那几层；桌面算没有，说不出来的算正在问的那个", them == [me, 77, nil, me] && nobody == [me, 55] ? [] : ["\(them) \(nobody)"]) }
    do { let up = [Hand.flip(CGPoint(x: -100, y: -300), 1080), Hand.flip(CGPoint(x: 5, y: 1080), 1080)], next = [0: 5, 5: 7, 7: 1], down = Hand.walk([hole], [7], { _, n in next[n] ?? 0 }, { $0 == 5 }), loop = Hand.walk([hole], [], { _, _ in 5 }, { $0 == 5 })
      tell("真问系统的那条路：坐标上下翻过来；自己的小窗、说好不算的都往下找；绕不出来就算说不出", up == [CGPoint(x: -100, y: 1380), CGPoint(x: 5, y: 0)] && down == [1] && loop == [0] ? [] : ["\(up) \(down) \(loop)"]) }
    do { let s = WStage(me, homes[0]); s.d.raise(me); Hand.desk = s.d; var n = 0; s.d.asked = { n += 1; monoAhead += 300 }; let who = Hand.owners(me), got = [who(aside), who(hole), who(aside)]; tell("问一次就要等到头的：后面的不问了，算正在问的那个", got == [77, me, 77] && n == 1 ? [] : ["\(got)，问了 \(n) 次"]) }
    do { let r = byID([["do": "press", "id": 0]], button) { s, c in s.changed = true; s.d.owner = { _ in me }; s.d.mute = true; hear(c.reins, .leftMouseDown, aside); hear(c.reins, .leftMouseUp, aside) }; tell("他点过一下、系统又说不出点在谁那儿：当他动过，旧编号不点", r.code == "stale_elements" && b.all.isEmpty ? [] : ["\(r.status) \(r.code)，发出 \(b.all.count) 个事件"]) }
    do { var bad: [String] = []; let one = WStage(me, homes[0]); one.d.raise(me); one.d.owner = { _ in me }; Hand.desk = one.d; let sure = code(Result { try hand.assertOnTop(one.a) }); one.d.mute = true; let dumb = code(Result { try hand.assertOnTop(one.a) }); if sure != "ok" || dumb != "covered" { bad.append("直接查：\(sure) \(dumb)") }
      for o in ops { let r = cc(o.op, 0) { $0.d.mute = true; $0.d.owner = { _ in me } }; bad += (r.status == "rejected" && r.code == "covered" && b.all.isEmpty ? [] : ["\(r.status) \(r.code)，发出 \(b.all.count) 个事件"]).map { "\(o.word)：\($0)" } }
      for o in mini { let r = small(o.op, 0) { s, _ in s.d.mute = true; s.d.owner = { _ in me } }.r; bad += (r.status == "rejected" && r.code == "covered" && b.all.isEmpty ? [] : ["\(r.status) \(r.code)，发出 \(b.all.count) 个事件"]).map { "小窗\(o.word)：\($0)" } }; tell("系统说不出那一点是哪扇窗：点、拖、按编号都不动", bad) }
    do { var bad: [String] = []; for o in ops { for (w, want) in [(WWhen.early, ("rejected", 0)), (.gap, ("unknown", 1)), (.after, ("unknown", 1))] { let r = cc(o.op, 1) { s in s.when = at(w, last[o.op] ?? 0); s.change = { $0.d.mute = true; $0.d.owner = { _ in me } } }; bad += (differs(r, want) + (r.mustLook ? [] : ["没要求先看"])).map { "\(o.word)·\(w.rawValue)：\($0)" } } }; tell("滑到一半系统说不出来了：不按；按下以后说不出来：说不准，都要先看", bad) }
    do { var bad: [String] = []; func first(_ s: WStage) { var n = 0; s.changed = true; s.d.asked = { [unowned d = s.d] in n += 1; d.mute = n == 1 } }
      for o in ops { bad += differs(cc(o.op, 0) { first($0) }, ("completed", o.twice ? 2 : 1)).map { "\(o.word)：\($0)" } }; for o in mini { bad += differs(small(o.op, 0) { s, _ in first(s) }.r, ("completed", o.twice ? 2 : 1)).map { "小窗\(o.word)：\($0)" } }; tell("头一眼系统没答上来、再问就答得上：照样做完，不白停", bad) }
    do { var n = 0; let r = cc("click", 0) { s in s.changed = true; s.d.asked = { [unowned s] in if s.n(.down) > 0 { n += 1; s.d.mute = true } } }; tell("按下以后系统答不出来：只问一遍就松手，不多等", differs(r, ("unknown", 1)) + (n == 1 && r.mustLook ? [] : ["问了 \(n) 遍，要先看：\(r.mustLook)"])) }
    // 这一下才点出来的菜单，正好在读完清单、还没问系统之间弹出来：编号不在清单里，也认得出是它自己的菜单
    do { var bad: [String] = []; for op in ["click", "right_click", "hold"] { var n = 0, pre = 0; func run(_ k: Int) -> WRun { n = 0; return cc(op, 0) { s in s.d.torn = { [unowned s] in n += 1; if s.n(.down) == 0 { pre = n }; if n == k { s.changed = true; menu(s, s.a) } } } }; _ = run(0); let r = run(pre + 1); bad += (differs(r, ("completed", 1)) + (r.mustLook ? ["还要先看"] : [])).map { "\(op)：\($0)" } }; tell("点出来的菜单正好夹在读清单和问系统之间：不算变了", bad) }
    do { var bad: [String] = []; func flash(_ op: String, _ gone: Int, _ who: pid_t, _ layer: Int) -> WRun { var n = 0; return cc(op, 0) { s in s.d.torn = { [unowned s] in if s.n(.down) == 1, !s.changed { s.changed = true; s.d.wins.insert(Hand.Desk.Win(pid: who, num: 9, r: around(s.a), name: "通知", layer: layer), at: 0) } }; s.d.asked = { [unowned s] in if s.changed { n += 1; if n == gone { s.d.wins.removeAll { $0.num == 9 } } } } } }
      for (who, layer, word) in [(88, 0, "别的 App 的框"), (me, 0, "它自己的另一扇窗"), (88, 101, "别的 App 的菜单")] as [(pid_t, Int, String)] { bad = []; for op in ["click", "right_click", "hold"] { for k in [2, 3] { let r = flash(op, k, who, layer); bad += (differs(r, ("unknown", 1)) + (r.mustLook ? [] : ["没要求先看"])).map { "\(op)·问到第 \(k) 遍收起：\($0)" } } }; tell("按下那一瞬冒出来、点完马上收起的\(word)：说不准，不说成没事", bad) } }
    // 按下以后读清单要很久（真机上见过半秒）：到点就松手，不等它。按在了谁上，头一问已经答了
    do { let lag: UInt32 = 320_000; var bad: [String] = []
      func late(_ s: WStage, _ us: UInt32, _ then: @escaping (WStage) -> Void = { _ in }) { var hit = false; s.d.torn = { [weak s] in guard let s, !hit, s.n(.down) == 1 else { return }; hit = true; usleep(us); then(s) } }
      func pop(_ s: WStage, _ who: pid_t, _ layer: Int) { s.changed = true; s.d.wins.insert(Hand.Desk.Win(pid: who, num: 9, r: around(s.a), name: "通知", layer: layer), at: 0) }
      func sure(_ op: String, _ r: WRun, _ want: (String, Int), look: Bool) -> [String] { drain(); return (differs(r, want) + (r.mustLook == look ? [] : [look ? "没要求先看" : "还要先看"]) + (want.0 == "unknown" && r.s.n(.drag) > 0 ? ["还拖了"] : [])).map { "\(op)：\($0)" } }
      for op in ["click", "right_click", "double_click", "hold"] { var up = -1; let r = cc(op, 0) { s in s.changed = true; late(s, lag) { up = $0.n(.up) } }; bad += sure(op, r, ("completed", op == "double_click" ? 2 : 1), look: false) + (up > 0 ? [] : ["\(op)：看完的时候还没松手（松了 \(up) 次）"]) }; tell("按下以后读清单要很久：到点就松手，不拖成长按，按对了就算做成", bad)
      // 按下就冒出来，松手就不在了：被这一下点掉了。stays：一直在
      func brief(_ op: String, _ who: pid_t, _ layer: Int, stays: Bool = false) -> WRun { cc(op, 0) { s in late(s, lag); s.each = { s, k, _ in if k == .down, !s.changed { pop(s, who, layer) } else if k == .up, !stays { s.d.wins.removeAll { $0.num == 9 } } } } }
      for (who, layer, stays, word) in [(88, 0, false, "别的 App 的框，被这一下点掉了"), (me, 0, false, "它自己的另一扇窗，被这一下点掉了"), (88, 0, true, "别的 App 的框，一直在")] as [(pid_t, Int, Bool, String)] { bad = []; for op in ["click", "right_click", "double_click", "hold", "drag"] { bad += sure(op, brief(op, who, layer, stays: stays), ("unknown", 1), look: true) }; tell("按下就冒出来、读清单又很久·\(word)：说不准，不接着动", bad) }
      bad = []; for op in ["click", "right_click", "hold"] { bad += sure(op, brief(op, me, 101, stays: true), ("completed", 1), look: false) }; tell("按下弹出它自己的菜单、读清单又很久：等清单认出来，算做成", bad)
      bad = []; for op in ["click", "right_click", "hold"] { let r = cc(op, 0) { s in s.changed = true; late(s, lag); s.each = { s, k, _ in if k == .up { s.d.wins.removeAll { $0.num == 1 } } } }; bad += sure(op, r, ("completed", 1), look: false) }; tell("点的就是它自己那扇、一松手它就关了，读清单又很久：算做成，不误报", bad)
      // 头一问松手以前没答、松手以后才答：那时候框已经被点掉了，作不得数。松手那一下故意拖半秒，让答案正好在这当中回来
      bad = []; for op in ["click", "right_click", "double_click", "hold", "drag"] { var hit = false; let r = cc(op, 0) { s in s.d.asked = { [weak s] in guard let s, !hit, s.n(.down) == 1 else { return }; hit = true; usleep(600_000) }; s.each = { s, k, _ in if k == .down, !s.changed { pop(s, 88, 0) } else if k == .up { s.d.wins.removeAll { $0.num == 9 }; usleep(500_000) } } }; bad += sure(op, r, ("unknown", 1), look: true) }
      Motions.late = 60; let never = brief("click", me, 101, stays: true); Motions.late = 5000; bad += sure("清单一直没读完", never, ("unknown", 1), look: true); tell("按在了谁上，松手以前没答、松手以后才答，或者一直没答：说不准", bad)
      // 头一问答完才冒出来：按下刚发出去就问了，系统可能还没送到。读清单又很久，只有临松手再问一遍才认得出
      func nick(_ op: String, _ who: pid_t, _ layer: Int, stays: Bool) -> WRun { var hit = false; return cc(op, 0) { s in s.d.torn = { [weak s] in guard let s, !hit, s.n(.down) == 1 else { return }; hit = true; pop(s, who, layer); usleep(700_000) }; s.each = { s, k, _ in if k == .up, !stays { s.d.wins.removeAll { $0.num == 9 } } } } }
      for (who, layer, stays, word) in [(88, 0, false, "别的 App 的框，松手就不在了"), (me, 0, false, "它自己的另一扇窗，松手就不在了"), (88, 101, true, "别的 App 的菜单，一直在")] as [(pid_t, Int, Bool, String)] { bad = []; for op in ["click", "right_click", "double_click", "hold", "drag"] { bad += sure(op, nick(op, who, layer, stays: stays), ("unknown", 1), look: true) }; tell("头一问答完才冒出来、读清单又很久·\(word)：临松手再问一遍，算说不准", bad) }
      bad = []; for op in ["click", "right_click", "hold"] { bad += sure(op, nick(op, me, 101, stays: true), ("completed", 1), look: false) }; tell("头一问答完才弹出它自己的菜单、读清单又很久：去清单里认出来，算做成", bad)
      // 第二问答不出来（主线程忙着）：没看出变。按满，临松手再问一遍，那时还答不出来才算说不准
      func dumb(_ op: String, _ mute: @escaping (Int) -> Bool) -> (r: WRun, ms: Double) { var n = 0, down = 0.0, up = 0.0; let s = WStage(me, homes[0]); s.changed = true; s.d.asked = { [weak s] in guard let s, s.n(.down) > 0 else { return }; n += 1; s.d.mute = mute(n) }; s.each = { _, k, _ in if k == .down { down = wall() } else if k == .up { up = wall() } }
        let (c, f) = screen(s, 0), r = act(s, c, [op == "hold" ? ["do": "hold", "x": 200, "y": 150, "label": "取消", "ms": 400] : step(op)], f); return (r, up - down) }
      bad = []; for op in ["click", "right_click", "hold", "drag"] { let (r, ms) = dumb(op) { $0 == 2 }; bad += sure(op, r, ("completed", 1), look: false) + (op == "hold" && ms < 395 ? ["按住只按了 \(Int(ms)) 毫秒"] : []) }; tell("按下以后第二问答不出来：不算变了，按满，临松手再问一遍", bad)
      bad = []; for op in ["click", "right_click", "hold", "drag"] { bad += sure(op, dumb(op) { $0 >= 2 }.r, ("unknown", 1), look: true) }; tell("按下以后第二问答不出来，临松手还是答不出来：说不准", bad)
      do { var down = 0.0, up = 0.0; let r = cc("drag", 0) { s in late(s, 1_500_000); s.each = { s, k, _ in if k == .down { down = wall(); pop(s, 88, 0) } else if k == .up, up == 0 { up = wall() } } }; tell("拖动·按在了别的框上、读清单又很久：按着最多再等 0.2 秒就松手", sure("drag", r, ("unknown", 1), look: true) + (up - down < 900 ? [] : ["按了 \(Int(up - down)) 毫秒才松"])) }
      do { let s = WStage(me, homes[0]); var up = 0.0; late(s, 1_500_000); let (c, f) = screen(s, 0); s.each = { s, k, _ in if k == .down, !s.changed { pop(s, 88, 0) } else if k == .up { up = wall(); DispatchQueue.global().async { usleep(60_000); c.reins.human(.all, "mouse down") } } }; let r = act(s, c, [step("click")], f), took = wall() - up; drain(); tell("松手以后等清单的时候他动手了：不等到底", took < 1000 && ["unknown", "interrupted"].contains(r.status) && r.mustLook && s.n(.down) == 1 && !r.held ? [] : ["等了 \(Int(took)) 毫秒，\(r.status) \(r.code)，按了 \(s.n(.down)) 下"]) }
      do { var go = 1e6; for _ in 0..<3 where go > 330 { var down = 0.0, first = 0.0; let r = cc("drag", 0) { s in s.changed = true; late(s, 420_000); s.each = { _, k, _ in if k == .down { down = wall() } else if k == .drag, first == 0 { first = wall() } } }; drain(); if r.status == "completed" { go = min(go, first - down) } }; tell("拖动·起点上读清单要很久：头一问说还是那扇就起拖，不在原地按着等", go < 330 ? [] : ["按下以后 \(Int(go)) 毫秒才起拖"]) }
      do { var hit = false; Motions.gap = 450; let r = cc("double_click", 0) { s in s.changed = true; s.d.torn = { [weak s] in guard let s, !hit, s.n(.up) == 1 else { return }; hit = true; usleep(500_000) } }; Motions.gap = 5000; tell("双击·第二下要等很久才能按：不按，照实说只点了一下", r.status == "partial" && r.code == "no_reply" && r.s.n(.down) == 1 && r.s.n(.up) == 1 && r.mustLook ? [] : ["\(r.status) \(r.code)，按了 \(r.s.n(.down)) 下"]) }
      func span(_ pop: Bool = false) -> Double { var down = 0.0, up = 0.0, hit = false; let s = WStage(me, homes[0]); s.changed = true; s.each = { _, k, _ in if k == .down { down = mono() } else if k == .up { up = mono() } }; s.d.torn = { [unowned s] in if s.n(.down) == 1, !hit { hit = true; if pop { s.hit(.other, around(s.a)) } else { usleep(250_000) } } }; let (c, f) = screen(s, 0); _ = act(s, c, [["do": "hold", "x": 200, "y": 150, "label": "取消", "ms": 400]], f); return up - down }
      let best = (0..<3).reduce(1e6) { k, _ in k < 460 ? k : min(k, span()) }; tell("按住多久从按下那一刻算，看得慢不往上加", best >= 395 && best < 460 ? [] : ["要 400 毫秒，按了 \(Int(best))"])
      let cut = (0..<3).reduce(1e6) { k, _ in k < 200 ? k : min(k, span(true)) }; tell("按住的时候看到换了一扇：当场松手，不按满", cut > 0 && cut < 200 ? [] : ["按了 \(Int(cut)) 毫秒才松"]) }
    // 按下以前那一眼太慢：看完已经旧了，再认一遍；三遍都慢就不按
    do { var bad: [String] = []; for op in ["click", "hold", "drag", "scroll"] { var n = 0, pre = 0, seen = 0; func run(_ slow: @escaping (Int) -> Bool) -> WRun { n = 0; seen = 0; return cc(op, 0) { s in s.changed = true; s.d.torn = { [unowned s] in n += 1; if s.n(.down) + s.n(.wheel) == 0 { seen = n; if slow(n) { usleep(150_000) } } } } }; _ = run { _ in false }; pre = seen
        let one = run { $0 == pre }; if one.status != "completed" || seen <= pre { bad.append("\(op)·慢一次：\(one.status) \(one.code)，慢完又看了 \(seen - pre) 遍") }
        let all = run { $0 >= pre }; if all.status != "rejected" || all.code != "no_reply" || all.s.n(.down) + all.s.n(.wheel) != 0 { bad.append("\(op)·每次都慢：\(all.status) \(all.code)，按了 \(all.s.n(.down) + all.s.n(.wheel)) 下") } }; tell("按下前那一眼太慢：重新认一遍再按；三遍都慢就不按", bad) }
    do { var n = 0, pre = 0; func run(_ slow: Bool) -> WRun { n = 0; return cc("click", 0) { s in s.changed = true; s.d.torn = { [weak s] in guard let s, s.n(.down) == 0 else { return }; n += 1; if !slow { pre = n } else if n >= pre { usleep(600_000) } } } }; _ = run(false); let r = run(true); tell("按下前那一眼每次都要很久：满一秒就不再认，不按", r.status == "rejected" && r.code == "no_reply" && r.s.n(.down) == 0 && n == pre + 2 /* 每一遍看两眼：再认一遍就停，不会有第三遍 */ ? [] : ["\(r.status) \(r.code)，按了 \(r.s.n(.down)) 下，多看了 \(n - pre) 眼"]) }
    do { var bad: [String] = []; for op in ["button", "open"] { var n = 0, pre = 0; func run(_ slow: Bool) -> WRun { n = 0; return small(op, 0) { s, _ in let was = s.d.box!; s.changed = true; s.d.box = { e in was(e)?.offsetBy(dx: slow && n >= pre ? 30 : 0, dy: 0) }; s.d.torn = { [weak s] in guard let s, s.n(.down) == 0 else { return }; n += 1; if !slow { pre = n } else if n == pre { usleep(150_000) } } }.r }; _ = run(false); let r = run(true); bad += (differs(r, ("rejected", 0)) + (r.code == "changed" ? [] : ["原因 \(r.code)"])).map { "\(op)：\($0)" } }; tell("小窗·认窗口认得慢，这当中按钮挪了一行：重新量过，不点", bad) }
    // 量位置要问对方 App，它忙起来很久才答。这当中别的 App 跑到了最前面，没盖住那一点：编号都没变，也不许按
    do { var bad: [String] = []; for op in ["button", "open"] { var n = 0, pre = 0; func run(_ go: Bool) -> WRun { n = 0; return small(op, 0) { s, _ in let was = s.d.box!; s.d.box = { [weak s] e in if let s, s.n(.down) == 0 { n += 1; if !go { pre = n } else if n == pre { s.changed = true; s.d.front = 88 } }; return was(e) } }.r }; _ = run(false); let r = run(true); bad += (differs(r, ("rejected", 0)) + (r.code == "focus_lost" ? [] : ["原因 \(r.code)"])).map { "\(op)：\($0)" } }; tell("小窗·临按下量位置的时候，别的 App 跑到了最前面：不点", bad) }
    // 冒出来的是不接鼠标的（录屏的红框、气泡提示）：点下去还是落在它下面，照样做完
    func film(_ s: WStage, _ pid: pid_t, _ r: CGRect) { s.d.wins.insert(Hand.Desk.Win(pid: pid, num: 9, r: r, name: "提示", layer: 25, clear: true), at: 0) }
    do { var bad: [String] = []; for o in ops { for (i, w) in WWhen.allCases.enumerated() { let r = cc(o.op, i % 2) { s in s.when = at(w, last[o.op] ?? 0); s.change = { film($0, 88, around($0.a)); film($0, 88, around($0.z)) } }; bad += (differs(r, ("completed", o.twice ? 2 : 1)) + judge(r, drag: o.drag, twice: o.twice)).map { "\(o.word)·\(w.rawValue)：\($0)" }
        let q = cc(o.op, 0) { s in s.when = at(w, last[o.op] ?? 0); s.change = { film($0, me, around($0.a)) } }; bad += differs(q, ("completed", o.twice ? 2 : 1)).map { "\(o.word)·\(w.rawValue)·它自己的气泡：\($0)" } } }
      for o in mini.dropLast(2) { let r = small(o.op, 0) { s, _ in s.when = at(.arrive, 0); s.change = { film($0, 88, around($0.a)) } }.r; bad += differs(r, ("completed", o.twice ? 2 : 1)).map { "小窗\(o.word)：\($0)" } }; tell("冒出来的框不接鼠标：不管什么时候冒出来，都照样做完", bad) }
    do { var bad: [String] = []; for o in ops { let r = cc(o.op, 0) { s in s.changed = true; s.d.veil.insert(Hand.Desk.Win(pid: 88, num: 9, r: two[0].bounds, name: "截图", layer: 1000), at: 0) }; bad += (differs(r, ("rejected", 0)) + (r.code == "covered" && b.all.isEmpty ? [] : ["\(r.code)，发出 \(b.all.count) 个事件"])).map { "\(o.word)：\($0)" }
        let q = cc(o.op, 0) { s in s.when = at(.arrive, 0); s.change = { $0.d.veil.insert(Hand.Desk.Win(pid: 88, num: 9, r: two[0].bounds, name: "截图", layer: 1000), at: 0) } }; bad += (q.s.changed && q.status == "rejected" && q.code == "covered" && q.s.n(.down) == 0 && q.mustLook ? [] : ["\(q.status) \(q.code)，按了 \(q.s.n(.down)) 下"]).map { "\(o.word)·滑到了才盖上来：\($0)" } }
      tell("盖满整块屏、可是接鼠标的（截图工具正在框选）：不点", bad) }
    do { var bad: [String] = []; func lie(_ s: WStage, _ q: CGPoint) { s.changed = true; s.d.owner = { _ in me }; s.d.veil.insert(Hand.Desk.Win(pid: 88, num: 9, r: around(q), name: "盖着的", layer: 3), at: 0) }; func none(_ r: WRun, _ w: String) { bad += (differs(r, ("rejected", 0)) + (r.code == "covered" && b.all.isEmpty ? [] : ["\(r.code)，发出 \(b.all.count) 个事件"])).map { "\(w)：\($0)" } }
      for o in ops { none(cc(o.op, 0) { lie($0, $0.a) }, o.word); if o.drag { none(cc(o.op, 1) { lie($0, $0.z) }, o.word + "的落点") } }; for o in mini { none(small(o.op, 0) { s, _ in lie(s, s.a) }.r, "小窗" + o.word) }; tell("辅助功能说露出来的是目标、系统说按下去会落到别的 App：不点", bad) }
    do { let bar = Hand.barHosts; defer { Hand.barHosts = bar }; func icon(_ r: CGRect, _ layer: Int = 25, _ host: Set<pid_t> = [88]) -> String { Hand.barHosts = { host }; let s = WStage(me, homes[0]); s.d.wins.insert(Hand.Desk.Win(pid: 88, num: 9, r: r, name: "控制中心", layer: layer), at: 0); s.d.owner = { _ in me }; Hand.desk = s.d; return code(Result { try hand.assertOnTop(CGPoint(x: r.midX, y: r.midY)) }) }; let tops = two.map { CGRect(x: $0.bounds.minX + 300, y: $0.bounds.minY, width: 40, height: 30) }
      let yes = tops.map { icon($0) }, no = [icon(tops[0].offsetBy(dx: 0, dy: 200)), icon(tops[0], 0), icon(CGRect(x: 300, y: tops[0].minY, width: 40, height: 400)), icon(tops[0], 25, [])]; tell("菜单栏上的小图标挂在控制中心名下、辅助功能说是目标的：能点；不贴着顶边的、不是那一层的、太高的、不是控制中心的不行", yes == ["ok", "ok"] && no == ["covered", "covered", "covered", "covered"] ? [] : ["\(yes) \(no)"]) }
    // 问落点要到主线程上问
    do { let l = NSLock(), s = DispatchSemaphore(value: 0); var busy = "没回来", took = 0.0, free: Int?, done = false
      Thread.detachNewThread { let on = mono(), v = Hand.ask({ 1 }, ms: 60); l.withLock { busy = v.map { "\($0)" } ?? "说不出来"; took = mono() - on }; s.signal() }; let back = s.wait(timeout: .now() + 1.5) == .success // 主线程就堵在这一句上
      Thread.detachNewThread { let v = Hand.ask({ Thread.isMainThread ? 2 : 3 }, ms: 1000); l.withLock { free = v; done = true } }; let end = Date().addingTimeInterval(1.5); while !l.withLock({ done }), Date() < end { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }
      tell("主线程忙着：问落点等不到就算说不出来，不死等；空下来照样问得到", back && busy == "说不出来" && took >= 55 && took < 900 && free == 2 && Hand.ask({ 4 }) == 4 ? [] : ["\(back) \(busy) \(took) \(String(describing: free))"]) }
    // 清单刚读完、还没问系统的那一刻冒出来的：编号不在清单里，也认得出。按下之前每一眼都试一遍；按下以后那一眼的，说不准
    do { var bad: [String] = []; func tear(_ op: String, _ k: Int, _ c: WChange?) -> (r: WRun, before: Int, all: Int) { var n = 0, pre = 0; let hook: (WStage) -> Void = { s in s.d.torn = { n += 1; if s.n(.down) == 0 { pre = n }; if n == k, let c { s.changed = true; s.hit(c, around(s.a)) } } }; let r = op == "click" ? cc(op, 0, hook) : small(op, 0) { s, _ in hook(s) }.r; return (r, pre, n) }
      for op in ["click", "click_at", "button"] { let base = tear(op, 0, nil); if base.before < 3 || base.all <= base.before { bad.append("\(op)：按下前只看了 \(base.before) 眼，一共 \(base.all) 眼") }
        for k in 1...max(1, base.before) { for c in [WChange.mine, .other] { let r = tear(op, k, c).r; bad += (differs(r, ("rejected", 0)) + (r.code == "covered" ? [] : [r.code])).map { "\(op)·第 \(k) 眼·\(c.rawValue)：\($0)" } } }
        let r = tear(op, base.before + 1, .other).r; bad += (differs(r, ("unknown", 1)) + (r.mustLook ? [] : ["没要求先看"])).map { "\(op)·按下以后那一眼：\($0)" } }
      tell("清单刚读完、还没问系统的那一刻冒出来的框：按下前哪一眼都认得出、不按；按下后的说不准", bad) }

    // 十四、卡住的键：系统说一直按着，其实没人按。满 120 毫秒没动静就算（真的是五秒），最多等 400
    func held<T>(_ keys: [CGKeyCode], _ hard: [String] = [], flow: Bool = true, _ f: () -> T) -> T { let a = Reins.pressing, c = Reins.table, d = Reins.repeats, e = Reins.proof, g = Reins.patience, h = Reins.hint; defer { Reins.pressing = a; Reins.table = c; Reins.repeats = d; Reins.proof = e; Reins.patience = g; Reins.hint = h }
      Reins.pressing = { !keys.isEmpty || !hard.isEmpty }; Reins.table = { (keys, hard) }; Reins.repeats = { flow }; Reins.proof = 120; Reins.patience = 400; Reins.hint = 40; return f() }
    func calmly(_ r: Reins, _ during: ((Reins) -> Void)? = nil) -> (code: String, ms: Double, said: [String], msg: String) { var said: [String] = []; if let during { Thread.detachNewThread { usleep(60_000); during(r) } }; let on = mono(), x = Result { try r.calm({ false }, stuck: { said.append($0) }) }; var msg = ""; if case .failure(let e) = x { msg = (e as? Fail)?.msg ?? "" }; return (code(x), mono() - on, said, msg) }
    func rein(_ sees: Bool = true) -> Reins { let r = Reins(); r.drop = { [] }; r.sees = { sees }; return r }
    do { let no: (CGMouseButton) -> Bool = { _ in false }, g = Reins.sort({ [0, 57].contains($0) }, no, []), h = Reins.sort({ [0, 55, 63, 104].contains($0) }, { $0 == .left }, .maskCommand)
      tell("显示按着的分两堆：普通键一堆；鼠标按钮、⌘、fn、かな一堆，它们没有连发；大写锁定不算", g.keys == [0] && g.hard.isEmpty && h.keys == [0] && h.hard == ["鼠标左键", "⌘", "fn", "かな"] && [0, 49, 126, 200].map(Keys.called) == ["A", "空格", "↑", "200 号键"] ? [] : ["\(g) \(h)"]) }
    do { let r = rein(), a = held([0]) { calmly(r) }, c = held([0]) { calmly(r) }; tell("一个普通键显示一直按着、满这么久没动静：当它卡住，不再等他；第二次不用重等。等的时候说得出是哪个键", a.code == "ok" && a.ms >= 118 && a.ms < 330 && a.said == ["「A」像是卡住了"] && c.code == "ok" && c.ms < 60 && c.said.isEmpty ? [] : ["\(a) \(c)"]) }
    do { let r = rein(), a = held([0]) { calmly(r) { $0.human(.keyboard, "key") } }; tell("等的时候听到他敲了一下键：从头算起", a.code == "ok" && a.ms >= 176 ? [] : ["\(a)"]) }
    do { let r = rein(); Thread.detachNewThread { for _ in 0..<70 { r.human(.keyboard, "key"); usleep(8_000) } }; let a = held([0]) { Reins.hint = 250; return calmly(r) }; tell("他真按着不放、一直有连发：等到头也不动，也不说成卡住了", a.code == "owner_busy" && a.said.isEmpty ? [] : ["\(a)"]) }
    do { let a = held([0], ["⌘"]) { calmly(rein()) }, c = held([], ["鼠标左键"]) { calmly(rein()) }; tell("鼠标按钮、⌘ 显示按着：一律当真，等到头也不动，说得出是哪个，也不说成卡住了", a.code == "owner_busy" && a.msg.contains("「⌘」「A」一直按着") && c.code == "owner_busy" && c.msg.contains("「鼠标左键」一直按着") && a.said == ["「⌘」「A」显示还按着，请松开"] ? [] : ["\(a) \(c)"]) }
    do { let a = held([0], flow: false) { calmly(rein()) }, c = held([0]) { calmly(rein(false)) }; Fingers.note(0, true); let d = held([0]) { calmly(rein()) }; Fingers.note(0, false); tell("系统关了连发、听不见他、听到过他按下：都不当成卡住，等到头也不动，也不说成卡住了", [a, c, d].allSatisfy { $0.code == "owner_busy" && $0.msg.contains("「A」一直按着") && $0.said == ["「A」显示还按着，请松开"] } ? [] : ["\(a) \(c) \(d)"]) }
    do { let r = rein(); _ = held([0]) { calmly(r) }; let two = held([0, 1]) { calmly(r) }; _ = held([5]) { r.using }; let again = held([0]) { calmly(r) }; r.blind("t"); let deaf = held([0]) { calmly(r) }, q = rein(); _ = held([0]) { q.using }; monoAhead += 600; let gap = held([0]) { calmly(q) }; _ = held([]) { q.using }; let off = held([0]) { calmly(q) }; Fingers.note(0, true); _ = held([0]) { q.using }; Fingers.note(0, false); let his = held([0]) { calmly(q) }, g = rein(); _ = held([0]) { calmly(g) }; g.sees = { false }; _ = held([0]) { g.using }; g.sees = { true }; let ear = held([0]) { calmly(g) }
      tell("又多了一个键、松开过一次、监听断过一次、隔了半秒没看、中间什么都没按着、听到过他按下、有一阵听不见：都要重新证明", [two, again, deaf, gap, off, his, ear].allSatisfy { $0.code == "ok" && $0.ms >= 118 } ? [] : ["\(two) \(again) \(deaf) \(gap) \(off) \(his) \(ear)"]) }
    do { let r = rein(), fresh = held([0]) { r.using }; _ = held([0]) { calmly(r) }; let then = held([0]) { (r.using, r.stuckKeys) }, real = held([], ["⌘"]) { r.using }; tell("算不算他在用：没证明之前算，证明是卡住的就不算；⌘ 按着照样算", fresh && !then.0 && then.1 == ["A"] && real ? [] : ["\(fresh) \(then) \(real)"]) }
    do { let r: (WRun, [String], [String]) = held([0]) { let s = WStage(me, homes[0]), (c, f) = screen(s, 0); var said: [String] = []; c.state = { said.append($0) }; let x = act(s, c, [step("click")], f); return (x, c.info()["stuckKeys"] as? [String] ?? [], said) }
      tell("有个键卡着·点一下：照样做完，一个键盘事件都不发、不替谁松；状态里写着是哪个键，小条上叫他一声", r.0.status == "completed" && r.0.s.n(.down) == 1 && b.kinds.allSatisfy { [.mouseMoved, .leftMouseDown, .leftMouseUp].contains($0) } && r.1 == ["A"] && r.2.contains("「A」像是卡住了") ? [] : ["\(r.0.status) \(r.0.code)，事件 \(b.kinds.map(\.rawValue))，\(r.1)，\(r.2)"]) }
    t("前面正好三百一十三条，名字都不重", count == 313 && names.count == 313)
    #endif
  }
}

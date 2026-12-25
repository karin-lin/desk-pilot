// 同一个键、同一个鼠标按钮，他和我们都按着的时候：谁该松、松没松错、错了说没说出来。
// 只有假事件、假接收端、假时钟：一个真事件都不发，也不看真键盘真鼠标。裁判另写，只看模拟里的手指、系统那张表和先后次序，不问被测的代码“你觉得是谁的”。
// 这些全是模拟。真系统的回声带不带暗号、事件自己写的时间准不准、系统数得准不准，这里一条都证明不了。
import AppKit

#if TESTING
private final class Said: Thinker { let s: String; init(_ x: String) { s = x }; func ask(_ text: String, image: Data?) async throws -> String { s }; func abandon() {}; func close() {} } // 一口气把步骤说完的假大脑
#endif

extension SelfTest {
  #if TESTING
  final class VWorld { let c = Controller(), d = Hand.Desk(); var sig = 1, img: CGImage, map: Map, frame = ""; init(_ i: CGImage, _ m: Map) { img = i; map = m } }
  // 旁证（系统自己数的次数）是什么样子
  enum Aid: String { case none = "没有旁证", good = "旁证管用", deaf = "旁证管用、监听一直没跟上", slow = "旁证慢半拍", dead = "旁证失灵", apart = "旁证不数自己发的" }
  // 让一份假旁证信得过：自己的三下，系统数得准，监听也都听见了，抬手时再对一次
  @discardableResult static func prove(_ w: Witness, _ k: CGEventType, _ more: () -> Void) -> Witness { for _ in 0..<3 { more(); w.heard(k, own: true); w.heard(.keyUp) }; return w }
  // 一种世界：暗号以前带回来过没有、旁证什么样、事件上有没有写自己的时间
  struct Sky { let hot: Bool, aid: Aid, stamped: Bool, prior: Bool; init(_ h: Bool, _ a: Aid, _ s: Bool, _ p: Bool = false) { hot = h; aid = a; stamped = s; prior = p }
    var name: String { (hot ? "学过暗号" : "没学过暗号") + "／" + aid.rawValue + "／事件" + (stamped ? "写着" : "没写") + "时间" + (prior ? "／紧跟着上一步，上一步的回声全丢了" : "") } }
  static let skies = [Sky(false, .none, true), Sky(false, .none, false), Sky(true, .none, true), Sky(true, .none, false), Sky(false, .good, true), Sky(false, .good, false), Sky(true, .good, true), Sky(true, .good, false),
    Sky(false, .deaf, true), Sky(true, .deaf, false), Sky(false, .slow, false), Sky(true, .slow, true), Sky(false, .dead, true), Sky(true, .dead, false), Sky(false, .apart, false), Sky(true, .apart, true), Sky(true, .good, true, true), Sky(true, .good, false, true), Sky(true, .none, true, true)]

  // 他和我们按同一个键的全部先后。C 等停手 G 开门 A 我们按下 E 回声（带暗号） e 回声（暗号没了） Z 我们正常抬手 R 收尾
  // P 他手指按下 s 监听认出来 h 喊停 r 他按着不放的连发 u 他抬手（听见） v 他抬手（漏听） U 他抬手、w 过后才听见 T 过五秒。what：k 普通键、c 是 ⌘、m 鼠标左键
  static func sequences() -> [(what: Character, family: String, ops: [Character])] { typealias R = [(Character, Character)]
    let base: R = [("C", "G"), ("G", "A"), ("A", "Z")], echo: R = [("A", "E")], bare: R = [("A", "e")], his: R = [("P", "s"), ("s", "h")]
    let all: [(String, String, R, String)] = [("全听得见", "CGAEZPsh", base + echo + his, ""), ("回声没带暗号", "CGAeZPsh", base + bare + his, ""), ("回声丢了", "CGAZPsh", base + his, ""), ("他按下漏听", "CGAEZP", base + echo, ""),
      ("他按下漏听但听到连发", "CGAEZPr", base + echo + [("P", "r")], ""), ("他按下漏听后来抬手", "CGAEZPu", base + echo + [("P", "u")], ""), ("他快点一下", "CGAEZPUshw", base + echo + his + [("P", "U"), ("h", "w"), ("U", "w")], ""),
      ("他以前抬手漏听", "CGAEZ", base + echo, "PshvT"), ("全听得见且他中途抬手", "CGAEZPshu", base + echo + his + [("h", "u")], "")]
    func topo(_ left: [Character], _ rel: R, _ head: [Character], _ out: inout [[Character]]) { if left.isEmpty { out.append(head); return }
      for x in left where !rel.contains(where: { $0.1 == x && left.contains($0.0) }) { topo(left.filter { $0 != x }, rel, head + [x], &out) } }
    var out: [(what: Character, family: String, ops: [Character])] = []
    for what in ["k", "c", "m"] as [Character] { for (n, items, rel, pre) in all where what == "k" || !n.contains("连发") { var o: [[Character]] = []; topo(Array(items), rel, [], &o)
      for x in o { if let s = x.firstIndex(of: "s"), let h = x.firstIndex(of: "h"), x[(s + 1)..<h].contains(where: { "Eewu".contains($0) }) { continue }; out.append((what, n, Array(pre) + x + ["R"])) } } }
    return out }

  // 他按一下、抬起、又按住不放。Q 又按下去 q 监听听到这一下。全部先后有上万种，写死种子抽 n 种，三种键轮着来
  static func twice(_ n: Int) -> [(what: Character, family: String, ops: [Character])] { var d = Dice(s: 20_261_223), out: [(what: Character, family: String, ops: [Character])] = []
    let rel: [(Character, Character)] = [("C", "G"), ("G", "A"), ("A", "Z"), ("A", "E"), ("P", "s"), ("s", "h"), ("P", "U"), ("h", "w"), ("U", "w"), ("U", "Q"), ("Q", "q"), ("w", "q")]
    while out.count < n { var left = Array("CGAEZPshUwQq"), x: [Character] = []; while !left.isEmpty { let ok = left.filter { c in !rel.contains { $0.1 == c && left.contains($0.0) } }, c = ok[d.roll(ok.count)]; x.append(c); left.removeAll { $0 == c } }
      if x[(x.firstIndex(of: "s")! + 1)..<x.firstIndex(of: "h")!].contains(where: { "Eewq".contains($0) }) { continue }; out.append((["k", "c", "m"][out.count % 3], "按抬又按", x + ["R"])) }
    return out }

  // 把一种先后走一遍。假系统和裁判在这里；归不归自己、松不松、停不停，全是正式用的那份代码在做
  final class Play { let i: Input, ear: Tap, pass: Pass, sky: Sky, what: Character, ops: [Character], c: CGKeyCode, ch: Channel, kind: CGEventType, r = Reins()
    // 真相：他的手指、系统那张表、每一下发生在什么时候
    var t = 0.0, his = false, table = false, hisAt = 0.0, reAt = 0.0 /* 他第二次按下 */, ourAt = 0.0, upAt = 0.0, times: [Double] = [], downs = 0, ups = 0, after = 0, extra = 0, wrong: [String] = [], misread: [(waiting: Bool, earlier: Bool)] = []
    // 走到哪儿了
    var k = -1, done: [Bool], live = true, sent = false, echoed = false, knew = false, stopped = false, trusted = false, naps = 0, seen: Tap.Seen?, jobs: [(at: Double, f: () -> Void)] = []
    init(_ i: Input, _ ear: Tap, _ pass: Pass, _ sky: Sky, _ what: Character, _ ops: [Character]) { self.i = i; self.ear = ear; self.pass = pass; self.sky = sky; self.what = what; self.ops = ops; done = ops.map { _ in false }
      c = what == "m" ? Fingers.left : what == "c" ? 55 : 40; ch = what == "m" ? .pointer : .keys; kind = what == "m" ? .leftMouseDown : what == "c" ? .flagsChanged : .keyDown }
    var count: UInt32 { switch sky.aid { case .none, .dead: return 0; case .slow: return UInt32(times.filter { $0 <= t - 4 }.count); default: return UInt32(times.count) } }
    func run() { i.fresh(); Fingers.note(c, false); if sky.hot { _ = i.mine(c, true, tagged: true, 0) }
      i.clock = { [unowned self] in self.t }; i.isDown = { [unowned self] _ in self.table }; i.cursor = { CGPoint(x: 50, y: 50) }; i.nap = { [unowned self] in self.nap() }; i.later = { [unowned self] ms, f in self.jobs.append((self.t + ms, f)) }
      i.sink = { [unowned self] e, _ in self.land(e) }; i.witness = sky.aid == .none ? nil : Witness { [unowned self] in $0 == self.kind ? self.count : 0 }
      // 动手之前先让旁证自己证明：自己的三下、他的三下，每一下隔十毫秒抬手再对一次。慢的、失灵的、不数自己的，到这里都该信不过
      if let w = i.witness { for j in 0..<6 { t = Double(j) * 20 - 200; if j > 2 || sky.aid != .apart { times.append(t) }; w.heard(kind, own: j < 3); t += 10; w.heard(.keyUp) }; t = 0; trusted = w.trusts(kind) }
      if sky.prior { try? i.open(pass); _ = press(true); t += 25; _ = press(false); i.releaseAll(); t += 30; downs = 0; ups = 0; naps = 0 }
      r.sees = { true }; r.drop = { [unowned self] in self.i.releaseAll() }; Reins.pressing = { [unowned self] in self.table }; Reins.table = { ([], []) }; Reins.gap = 1e8; try? r.begin(nil, work: true)
      for j in ops.indices where !done[j] { k = j; done[j] = true; step(ops[j]) }; Fingers.note(c, false); Reins.pressing = { false } }
    // 事件真到了系统那儿。他的手指正按着同一个，就是松错了；是哪一种错，只看那一刻他那一下处理到哪儿了
    func land(_ e: CGEvent) { let d: Bool; switch e.type { case .leftMouseDown, .keyDown: d = true; case .leftMouseUp, .keyUp: d = false; case .flagsChanged: d = e.flags.contains(.maskCommand); default: return }
      if d { downs += 1; ourAt = t; if stopped { after += 1 } } else { ups += 1; if ups > downs { extra += 1 }; if his { wrong.append(knew ? "听到以后还松" : ops.contains("s") ? "还没处理到" : "没听到") } }
      table = d; if d || what == "c", sky.aid != .apart { times.append(t) } }
    func finger(_ d: Bool) { his = d; table = d; if d { hisAt = t } else { upAt = t }; if d || what == "c" { times.append(t) } }
    func press(_ d: Bool) -> Bool { let p = CGPoint(x: 50, y: 50), ok = what == "m" ? i.mouse(d ? .leftMouseDown : .leftMouseUp, p) : i.key(c, d, what == "c" && d ? .maskCommand : []); if !ok, let x = i.refusal() { r.refused(x) }; stopped = r.halted; return ok }
    func sift(_ d: Bool, mine: Bool, at when: Double, again: Bool = false) -> Tap.Seen? { let type: CGEventType = what == "m" ? d ? .leftMouseDown : .leftMouseUp : what == "c" ? .flagsChanged : d ? .keyDown : .keyUp
      let f: CGEventFlags = what != "c" || !d ? [] : mine ? .maskCommand : CGEventFlags(rawValue: CGEventFlags.maskCommand.rawValue | 0x8), at = sky.stamped ? UInt64(when * 1000) : 0
      return ear.sift(type, heard(type, key: what == "m" ? 0 : Int(c), flags: f, mine: mine) { $0.timestamp = at; if again { $0.setIntegerValueField(.keyboardEventAutorepeat, value: 1) } }, i, now: t) }
    func tell(_ s: Tap.Seen?) { if let s { r.human(s.scope, s.by); stopped = r.halted } }
    func good(_ f: () throws -> Void) -> Bool { do { try f(); return true } catch { return false } }
    func due() { while !jobs.isEmpty { let j = jobs.removeFirst(); t = max(t, j.at); j.f() } }
    // 抬手前等监听跟上的那一会儿：监听接着处理排在后面、已经发生了的事
    func nap() { naps += 1; if sky.aid != .deaf { for j in ops.indices where j > k && !done[j] && "Eeshrwq".contains(ops[j]) { let o = ops[j], need: Character? = o == "q" ? "Q" : o == "s" || o == "r" ? "P" : o == "h" ? "s" : o == "w" ? "U" : nil
        if (o == "E" || o == "e") && downs == 0 { break }; if let need, let n = ops.firstIndex(of: need), !done[n] { break }
        done[j] = true; step(o); if o == "s", let h = ops.firstIndex(of: "h") { done[h] = true; step("h") }; return } }
      t += 2 }
    func step(_ o: Character) { t += 3; switch o {
      case "C": if live { live = good { try r.calm(for: ch, { false }) } }
      case "G": if live { live = good { try i.open(pass); try r.grab(ch) }; stopped = r.halted }
      case "A": if live { sent = press(true); live = sent }
      case "E", "e": if downs > 0 { echoed = true; tell(sift(true, mine: o == "E", at: ourAt)) }
      case "Z": if sent { _ = press(false) }
      case "R": i.releaseAll(); due()
      case "P": finger(true)
      case "s": knew = true; seen = sift(true, mine: false, at: hisAt); if seen == nil { misread.append((downs > 0 && !echoed, hisAt < ourAt - 1)) }
      case "h": tell(seen)
      case "r": tell(sift(true, mine: false, at: t, again: true))
      case "u": finger(false); tell(sift(false, mine: false, at: t))
      case "v", "U": finger(false)
      case "w": tell(sift(false, mine: false, at: upAt))
      case "T": t += 5000; Reins.gap = 0; due()
      case "Q": let a = hisAt; finger(true); reAt = hisAt; hisAt = a; knew = false
      case "q": knew = true; tell(sift(true, mine: false, at: reAt))
      default: break } } }

  // 写死种子的骰子（SplitMix64）
  struct Dice { var s: UInt64; mutating func roll(_ n: Int) -> Int { s = s &+ 0x9E37_79B9_7F4A_7C15; var z = s; z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9; z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB; return Int((z ^ (z >> 31)) % UInt64(n)) } }
  // 六个键和按钮混在一起，他和我们各按各的，监听时快时慢、时有漏听，还夹着喊停、监听断掉、按太久、安全输入开开关关
  final class Mess { static let keys: [CGKeyCode] = [40, 41, 55, 56, Fingers.left, Fingers.right]; let i: Input, ear: Tap, pass: Pass, loss: Int, secure: Bool, bare: Bool, r = Reins(); var d: Dice
    var t = 1000.0, his: Set<CGKeyCode> = [], table: Set<CGKeyCode> = [], q: [(c: CGKeyCode, d: Bool, mine: Bool, at: Double)] = [], n: [UInt32: UInt32] = [:], downs: [CGKeyCode: Int] = [:], ups: [CGKeyCode: Int] = [:], wrong: [CGKeyCode] = [], err: [String] = []
    var lastDown = 0.0, any = -1e9, grab = false, sec = false, stopped = false, cut = false, presses = 0, jobs: [(at: Double, f: () -> Void)] = []
    init(_ i: Input, _ ear: Tap, _ pass: Pass, seed: UInt64, aid: Bool, loss: Int, secure: Bool, bare: Bool = false) { self.bare = bare; self.i = i; self.ear = ear; self.pass = pass; self.loss = loss; self.secure = secure; d = Dice(s: seed); i.fresh(); for c in Self.keys { Fingers.note(c, false) }
      i.clock = { [unowned self] in self.t }; i.isDown = { [unowned self] in self.table.contains($0) }; i.cursor = { .zero }; i.nap = { [unowned self] in if !self.deliver() { self.t += 2 } }; i.later = { [unowned self] ms, f in self.jobs.append((self.t + ms, f)) }; i.sink = { [unowned self] e, _ in self.land(e) }
      i.witness = aid ? Witness { [unowned self] in self.n[$0.rawValue] ?? 0 } : nil; if let w = i.witness { for k in Witness.kinds { prove(w, k) { self.n[k.rawValue, default: 0] += 1 } } }; r.sees = { [unowned self] in !self.sec }; r.drop = { [unowned self] in self.i.releaseAll() }; Reins.pressing = { [unowned self] in !self.table.isEmpty }; Input.shared.isDown = { [unowned self] in self.table.contains($0) }; Reins.gap = 0; Reins.pulse = 0 }
    static func kind(_ c: CGKeyCode) -> CGEventType { c == Fingers.left ? .leftMouseDown : c == Fingers.right ? .rightMouseDown : c == 55 || c == 56 ? .flagsChanged : .keyDown }
    func note(_ c: CGKeyCode, _ d: Bool, _ mine: Bool) { let k = Self.kind(c); if d { table.insert(c) } else { table.remove(c) }; if d || k == .flagsChanged { n[k.rawValue, default: 0] += 1 }; q.append((c, d, mine, t)) }
    func land(_ e: CGEvent) { let c: CGKeyCode, d: Bool; switch e.type { case .leftMouseDown: (c, d) = (Fingers.left, true); case .leftMouseUp: (c, d) = (Fingers.left, false); case .rightMouseDown: (c, d) = (Fingers.right, true); case .rightMouseUp: (c, d) = (Fingers.right, false)
        case .keyDown, .keyUp, .flagsChanged: c = CGKeyCode(e.getIntegerValueField(.keyboardEventKeycode)); d = e.type == .keyDown || e.type == .flagsChanged && e.flags.contains(Fingers.mods[c] ?? .maskHelp); default: return }
      if d { presses += 1; downs[c, default: 0] += 1; lastDown = t; if stopped { err.append("停了还按") } } else { ups[c, default: 0] += 1; if ups[c]! > downs[c] ?? 0 { err.append("没按过就松") }; if his.contains(c) { wrong.append(c) } }; note(c, d, true) }
    func finger(_ c: CGKeyCode, _ d: Bool) { if d { his.insert(c) } else { his.remove(c) }; note(c, d, false) }
    func deliver() -> Bool { if q.isEmpty { return false }; let e = q.removeFirst(), k = Self.kind(e.c); if sec && (k == .keyDown || k == .flagsChanged) || d.roll(100) < loss { return true }
      let type: CGEventType = k == .leftMouseDown ? e.d ? .leftMouseDown : .leftMouseUp : k == .rightMouseDown ? e.d ? .rightMouseDown : .rightMouseUp : k == .flagsChanged ? .flagsChanged : e.d ? .keyDown : .keyUp
      if let s = ear.sift(type, heard(type, key: e.c < 0xF000 ? Int(e.c) : 0, flags: e.d ? Fingers.mods[e.c] ?? [] : [], mine: e.mine && !bare) { $0.timestamp = bare ? 0 : UInt64(e.at * 1000) }, i, now: t) { any = t; r.human(s.scope, s.by); stopped = r.halted }; return true }
    func press(_ c: CGKeyCode, _ d: Bool) { let ok = c == Fingers.left ? i.mouse(d ? .leftMouseDown : .leftMouseUp, .zero) : c == Fingers.right ? i.mouse(d ? .rightMouseDown : .rightMouseUp, .zero) : i.key(c, d, d ? Fingers.mods[c] ?? [] : []); if !ok, let x = i.refusal() { r.refused(x) }; stopped = r.halted }
    func due(_ all: Bool = false) { while let j = jobs.first, all || j.at <= t { jobs.removeFirst(); t = max(t, j.at); j.f() } }
    func drain() { while deliver() {} }
    func holding(_ c: CGKeyCode) -> Bool { i.holding.contains(Input.name(c)) }
    func run(_ steps: Int) { for _ in 0..<steps { t += Double(1 + d.roll(4)); due(); let x = d.roll(100), c = Self.keys[d.roll(6)]; switch x {
        case 0..<12: if !his.contains(c) { finger(c, true) }
        case 12..<34: let h = Self.keys.filter(his.contains); if !h.isEmpty { finger(h[d.roll(h.count)], false) }
        case 34..<46: if !grab, table.isEmpty, !i.held, t - any >= 1000, !sec { try? r.begin(nil, work: true); try? r.calm(for: .keys, { false }); try? i.open(pass); try? r.grab(.keys); grab = true; stopped = r.halted }
        case 46..<62: if grab, !r.halted, !holding(c) { press(c, true) }
        case 62..<72: let h = Self.keys.filter(holding); if !h.isEmpty { press(h[d.roll(h.count)], false) }
        case 72..<88: for _ in 0..<(1 + d.roll(3)) { _ = deliver() }
        case 88..<91: t += Double(d.roll(100))
        case 91..<95: drain(); t += 1500
        case 95: r.halt("cancelled", stop: true); stopped = true
        case 96: q = []; any = t; cut = true; r.blind("listening had stopped"); i.unlearn(); stopped = r.halted
        case 97: i.releaseAll(); r.free(); _ = r.end(); grab = false
        case 98: drain(); if i.held { t = max(t, lastDown + 10_001); i.tooLong(t) }
        default: if secure { sec.toggle(); if sec, grab { r.listen(); stopped = r.halted } } }
        if r.halted, i.held { err.append("停了还按着") } }
      sec = false; drain(); i.releaseAll(); r.free(); _ = r.end(); if i.held { err.append("收尾还按着") }; drain(); due(true); for c in Self.keys where his.contains(c) { finger(c, false) }; drain(); due(true); for c in Self.keys { Fingers.note(c, false) }; Reins.pressing = { false } } }

  // 小实验台：钟、系统那张表、系统数的次数，全由自检说了算
  final class Lab { let i = Input(), ear = Tap { _ in }, pass: Pass; var t = 1000.0, down: Set<CGKeyCode> = [], sent: [String] = [], n: [UInt32: UInt32] = [:], naps = 0, onNap: (Int) -> Void = { _ in }, jobs: [() -> Void] = [], sticky = false // sticky：系统那张表迟迟不改
    init(_ p: Pass) { pass = p; i.clock = { [unowned self] in self.t }; i.isDown = { [unowned self] in self.down.contains($0) }; i.cursor = { .zero }; i.nap = { [unowned self] in self.naps += 1; self.t += 2; self.onNap(self.naps) }; i.later = { [unowned self] _, f in self.jobs.append(f) }
      i.sink = { [unowned self] e, pid in let c: CGKeyCode, d: Bool; switch e.type { case .leftMouseDown: (c, d) = (Fingers.left, true); case .leftMouseUp: (c, d) = (Fingers.left, false); case .rightMouseDown: (c, d) = (Fingers.right, true); case .rightMouseUp: (c, d) = (Fingers.right, false)
          case .keyDown, .keyUp, .flagsChanged: c = CGKeyCode(e.getIntegerValueField(.keyboardEventKeycode)); d = e.type == .keyDown || e.type == .flagsChanged && e.flags.contains(Fingers.mods[c] ?? .maskHelp); default: return }
        self.sent.append((d ? "+" : "-") + Input.name(c)); if pid == 0 { if d { self.down.insert(c) } else if !self.sticky { self.down.remove(c) } } } }
    func reset(aid: Bool = false, open: Bool = true) { i.fresh(); t = 1000; down = []; sent = []; n = [:]; naps = 0; onNap = { _ in }; jobs = []; sticky = false; for c in [40, 41, 55, Fingers.left, Fingers.right] as [CGKeyCode] { Fingers.note(c, false) }
      i.witness = aid ? Witness { [unowned self] in self.n[$0.rawValue] ?? 0 } : nil; if let w = i.witness { for k in Witness.kinds { prove(w, k) { count(k) } } }; if open { try? i.open(pass) } }
    func put(_ c: CGKeyCode, _ d: Bool) -> Bool { c == Fingers.left ? i.mouse(d ? .leftMouseDown : .leftMouseUp, .zero) : c == Fingers.right ? i.mouse(d ? .rightMouseDown : .rightMouseUp, .zero) : i.key(c, d, d ? Fingers.mods[c] ?? [] : []) }
    // 监听听到一下。pid：事件上写的是哪个进程；at：事件自己写的时间
    @discardableResult func hear(_ type: CGEventType, _ c: CGKeyCode = 40, mine: Bool = false, pid: Int64? = nil, at: Double? = nil, again: Bool = false, flags: CGEventFlags = []) -> Tap.Seen? { ear.sift(type, heard(type, key: Int(c), flags: flags, mine: mine) { if let pid { $0.setIntegerValueField(.eventSourceUnixProcessID, value: pid) }; $0.timestamp = at.map { UInt64($0 * 1000) } ?? 0; if again { $0.setIntegerValueField(.keyboardEventAutorepeat, value: 1) } }, i, now: t) }
    func count(_ k: CGEventType, _ by: UInt32 = 1) { n[k.rawValue, default: 0] += by }
    func run() -> Int { var k = 0; while !jobs.isEmpty, k < 9 { let q = jobs; jobs = []; for f in q { f() }; k += 1 }; return k } }
  #endif

  static func owner(_ say: (String, Bool) -> Void) {
    #if TESTING
    var total = 0, names: Set<String> = []; func t(_ s: String, _ ok: Bool) { total += 1; names.insert(s); say(s, ok) }
    func eq<T: Equatable>(_ s: String, _ a: T, _ b: T) { t(a == b ? s : "\(s)：要 \(b)，得 \(a)", a == b) }
    func none(_ s: String, _ bad: [String]) { t(bad.isEmpty ? s : "\(s)：有 \(bad.count) 次不对，比如 \(bad.prefix(3).joined(separator: "；"))", bad.isEmpty) }
    let tidy = quiet("owner"), born = Tap.born, pulse = Reins.pulse, down = Input.shared.isDown, b = Bench(.shared), hand = Hand(NSRunningApplication.current), pass = ticket(hand)!, L = Fingers.left, R = Fingers.right; Screen.pretend = two
    defer { tidy(); Tap.born = born; Reins.pulse = pulse; Screen.pretend = nil; Hand.desk = nil; Perm.fakeSecret = false; let i = Input.shared; i.sink = nil; i.cursor = { CGEvent(source: nil)?.location }; i.isDown = down; i.witness = nil; i.nap = { usleep(2000) }; i.echoes = false; i.fresh(); for c in Mess.keys + [49] { Fingers.note(c, false) } }

    // 一、事件自己写的时间，信不信得过（2 条）
    do { let e = heard(.keyDown, key: 40); func at(_ back: Double) -> Double? { e.timestamp = UInt64(Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) - back * 1e6); return born(e) }; let far = at(3000), ahead = at(-1000), a = mono(), near = at(5) ?? 0, z = mono(); e.timestamp = 0
      eq("事件没写时间、写的离现在超过两秒、写在将来：都不采信", [born(e) == nil, far == nil, ahead == nil], [true, true, true]); t("写着五毫秒前的，换算到我们的钟上对得上", near >= a - 5.1 && near <= z - 4.9) }
    Tap.born = { $0.timestamp == 0 ? nil : Double($0.timestamp) / 1000 }; Input.shared.isDown = { _ in false }
    let x = Lab(pass), i = x.i

    // 二、是自己的还是他的（9 条）
    x.reset(); _ = x.put(40, true); eq("写着别的程序进程号的，正等着自己的回声也不当成自己的", [i.mine(40, true, tagged: false, 1001, other: true), i.mine(40, true, tagged: false, 1002)], [false, true])
    x.reset(); _ = x.put(40, true); eq("监听上也一样，还说得出是哪个程序", x.hear(.keyDown, pid: 4321)?.by, "key, sent by another program (pid 4321)")
    x.reset(); _ = x.put(40, true); x.hear(.keyDown, mine: true); _ = x.put(41, true); t("暗号带回来过，同一类再来不带的就是他的", x.hear(.keyDown, 41) != nil)
    x.reset(); _ = x.put(L, true); x.hear(.leftMouseDown, mine: true); _ = x.put(40, true); t("只在鼠标上带回来过，键盘照旧数", i.learned && x.hear(.keyDown) == nil)
    x.reset(); _ = x.put(40, true); x.hear(.keyDown, mine: true); _ = x.put(55, true); eq("只在普通键上带回来过，⌘⇧⌥⌃ 照旧数", i.mine(55, true, tagged: false, 1001), true)
    x.reset(); _ = x.put(40, true); x.hear(.keyDown, mine: true); _ = x.put(41, true); let mypid = Int64(getpid()), own = x.hear(.keyDown, 41, pid: mypid) == nil; do { let two = x.hear(.keyDown, 41, pid: mypid) == nil; x.t += 500; t("进程号就是自己的，暗号没了也一律算自己的：多出来的、来晚了的都算", own && two && x.hear(.keyDown, 41, pid: mypid) == nil && x.hear(.keyDown, 41, pid: mypid, again: true) == nil && !Fingers.has(41, after: -1e18)) }
    x.reset(); _ = x.put(40, true); eq("事件写的时间比我们那一下早，不是自己的；差不到一毫秒的不较真", [i.mine(40, true, tagged: false, 1003, born: 998), i.mine(40, true, tagged: false, 1003, born: 999.5)], [false, true])
    x.reset(); _ = i.mine(40, true, tagged: true, 1000); let knew = i.learned; i.unlearn(); _ = x.put(41, true); t("监听断过，学过的就不算数，从头数起", knew && !i.learned && i.mine(41, true, tagged: false, 1001))
    x.reset(); _ = Input.shared.mine(40, true, tagged: true); let was = Input.shared.learned; do { let r = Reins(); r.drop = { [] }; r.blind("listening had stopped") }; t("监听断过的消息，传得到真正在用的那一份", was && !Input.shared.learned)

    // 三、按下之前（11 条）
    for c in [L, R, 40, 55] as [CGKeyCode] { x.reset(); x.down = [c]; let ok = x.put(c, true), why = i.refusal(); t("\(Input.name(c)) 已经按着，又不是我们按的：不按，说得出原因", !ok && x.sent.isEmpty && !i.held && why == .held(c) && i.refusal() == nil) }
    x.reset(); x.down = [40]; t("只发给一个程序的键碰不到他手里的，不用查", i.key(40, true, to: 4321) && i.refusal() == nil)
    x.reset(open: false); x.down = [40]; t("门关着就只是没按，不说成他按着", !x.put(40, true) && i.refusal() == nil)
    func again(_ clear: Int, wait: Double = 0) -> [Int] { x.reset(); _ = x.put(L, true); x.sticky = true; _ = x.put(L, false); x.sticky = false; x.t += wait; x.onNap = { if $0 == clear { x.down = [] } }; let ok = x.put(L, true); return [ok ? 1 : 0, x.naps] }
    eq("双击的第二下：自己刚松的，系统那张表还没改过来，等它", again(3), [1, 3]); eq("等了六十毫秒还按着，就当他按着的", again(99), [0, 30]); eq("早就松过的不等", again(1, wait: 300), [0, 0])
    x.reset(); _ = x.put(L, true); x.sticky = true; _ = x.put(L, false); x.sticky = false; x.hear(.leftMouseUp, L, mine: true); x.onNap = { if $0 == 3 { x.down = [] } }; eq("回声比系统那张表先到，照样等那张表", [x.put(L, true) ? 1 : 0, x.naps], [1, 3])
    x.reset(); _ = x.put(L, true); x.sticky = true; _ = x.put(L, false); x.sticky = false; do { i.settled(L); let a = x.naps, ok = x.put(L, true), c = x.naps; _ = x.put(L, true); eq("认窗口之前先等过的，真按下时不再等；再下一次照等", [a, ok ? 1 : 0, c, x.naps], [30, 0, 30, 60]) }

    // 先等那张表，再认窗口，认完马上按（4 条）
    func order(_ stale: Bool, _ go: (Motions, @escaping () -> Void) throws -> Void) -> [String] { var log: [String] = []; x.reset(); if stale { _ = x.put(L, true); x.sticky = true; _ = x.put(L, false) }; x.sticky = true; let sink = i.sink; defer { i.sink = sink }; i.sink = { sink?($0, $1); if $0.type == .leftMouseDown { log.append("按") } else if $0.type == .leftMouseUp { log.append("松") } }
      x.onNap = { _ in log.append("等"); if log.filter({ $0 == "等" }).count % 3 == 0 { x.down = [] } }; try? go(Motions(I: i, did: Did(), live: {})) { log.append("认") }; return log }
    eq("双击：第二下先等系统那张表，再认窗口，认完马上按", order(false) { m, sure in try m.click(.zero, count: 2, sure: sure) }, ["认", "按", "松", "等", "等", "等", "认", "按", "松"])
    eq("刚松过又要点一下：先等，再认，认完马上按", order(true) { m, sure in try m.click(.zero, sure: sure) }, ["等", "等", "等", "认", "按", "松"])
    eq("刚松过又要按住：先等，再认，认完马上按", order(true) { m, sure in try m.hold(.zero, ms: 1, sure: sure) }, ["等", "等", "等", "认", "按", "松"])
    eq("刚松过又要拖：先等，再认，认完马上按", order(true) { m, sure in try m.drag([.zero, CGPoint(x: 9, y: 0)], sure: sure) }, ["等", "等", "等", "认", "按", "松"])

    // 四、抬手之前（6 条）
    for c in [L, R, 40, 55] as [CGKeyCode] { x.reset(); _ = x.put(c, true); Fingers.note(c, true, x.t + 1); x.t += 5; let ok = x.put(c, false), why = i.refusal(), n = Input.name(c); t("\(n) 他后来也按上了：不松，交给他，说得出原因", !ok && x.sent == ["+" + n] && !i.held && why == .his(c) && i.tally() == [n + " left to the owner"] && i.leftToOwner == [n]) }
    x.reset(); Fingers.note(40, true, 500); _ = x.put(40, true); t("很早以前漏听他松手的旧记录，不能害得我们该松不松", x.put(40, false) && x.sent == ["+key40", "-key40"])
    x.reset(aid: true); _ = x.put(40, true); x.count(.keyDown); x.hear(.keyDown, mine: true); t("平平常常一按一松：不等，也不多说", x.put(40, false) && x.naps == 0 && i.refusal() == nil && i.unsure().isEmpty && i.tally().isEmpty)

    // 五、旁证：自己证明对得上才信（23 条），信了以后怎么用（8 条）
    do { var n: UInt32 = 0, w = Witness { _ in 0 }; func new() { w = Witness { $0 == .keyDown ? n : 0 } }; func one(_ own: Bool, _ by: UInt32 = 1) -> Bool { n &+= by; w.heard(.keyDown, own: own); w.heard(.keyUp); return w.trusts(.keyDown) }
      new(); eq("连着对上三次、里头有一次是自己发的，才信", [one(true), one(false), one(false)], [false, false, true]); new(); t("对上的全是他的，再多次也不信", !(0..<20).contains { _ in one(false) })
      new(); t("听到以后才加一的（数得慢）：再多次也不信", !(0..<40).contains { w.heard(.keyDown, own: $0 % 2 == 0); w.heard(.mouseMoved); n += 1; w.heard(.keyUp); return w.trusts(.keyDown) } && w.missing(.keyDown) == 0)
      new(); t("不数我们自己发的：再多次也不信", !(0..<40).contains { one($0 % 2 == 0, $0 % 2 == 0 ? 0 : 1) }); new(); t("把我们自己发的多数一遍的：再多次也不信", !(0..<40).contains { one($0 % 4 == 3, $0 % 4 == 3 ? 2 : 1) })
      new(); eq("信了以后有一次听到的比系统数的多：马上不信，三次以后再信", [one(true), one(true), one(true), one(true, 0), one(true), one(true), one(true)], [false, false, true, false, false, false, true])
      w.sync(); eq("重新对底数，信不信得过不变", [w.trusts(.keyDown), w.missing(.keyDown) == 0], [true, true]); n += 3; w.heard(.keyDown); w.heard(.keyDown); eq("系统数了三下、听到两下，差一下；别的类不受影响", [w.missing(.keyDown), w.missing(.leftMouseDown)], [1, 0])
      n += 1; w.sync(); w.heard(.keyDown); let a = w.trusts(.keyDown), c = [one(true), one(true), one(true)].last!; eq("对底数那一刻正好有一下在路上：自己发现对不上，从头来，底数也改对了", [a, c, w.missing(.keyDown) == 0], [false, true, true])
      w.hung(.keyDown); w.hung(.keyDown); w.hung(.leftMouseDown); let two = w.trusts(.keyDown); w.hung(.keyDown); eq("连着三次等满了都没等来：这一类从头证明", [two, w.trusts(.keyDown), one(true), one(true), one(true)], [true, false, false, false, true])
      for _ in 0..<4 { w.hung(.keyDown); w.hung(.keyDown); w.fine(.keyDown) }; let b1 = w.trusts(.keyDown); for _ in 0..<4 { w.hung(.keyDown); w.hung(.keyDown); _ = one(false) }; eq("中间有一次不用等，或者事后补来了，就重新数起", [b1, w.trusts(.keyDown)], [true, true])
      n = .max - 1; new(); let far = [one(true), one(true), one(true)].last!; n &+= 2; eq("次数数到头绕回去也对", [far ? 1 : 0, w.missing(.keyDown)], [1, 2])
      var m: UInt32 = 0; let v = prove(Witness { $0 == .leftMouseDown ? m : 0 }, .leftMouseDown) { m += 1 }; eq("四类各证明各的", Witness.kinds.map(v.trusts), [true, false, false, false])
      eq("左键、右键、普通键抬起来，都能拿来再对一次", [CGEventType.leftMouseUp, .rightMouseUp, .keyUp].map { up in var m: UInt32 = 0; let v = Witness { $0 == .flagsChanged ? m : 0 }; for _ in 0..<3 { m += 1; v.heard(.flagsChanged, own: true); v.heard(up) }; return v.trusts(.flagsChanged) }, [true, true, true]) }
    x.reset(); i.witness = Witness { [unowned x] in x.n[$0.rawValue] ?? 0 }; _ = x.put(40, true); x.count(.keyDown, 2); x.hear(.keyDown, mine: true); t("一开始不信：明明差一下，也和没有旁证一样，不等、不停、不说", x.put(40, false) && x.naps == 0 && i.refusal() == nil && i.unsure().isEmpty)
    do { x.reset(); var made = 0; func on() { i.attach { made += 1; return Witness { [unowned x] in x.n[$0.rawValue] ?? 0 } } }; on(); let w = i.witness!; prove(w, .keyDown) { x.count(.keyDown) }; let a = w.trusts(.keyDown); x.count(.keyDown); on(); eq("监听开成了才接上；断了重开还是那一份：底数重新对，信不信不变", [made == 1, a, i.witness === w, w.trusts(.keyDown), w.missing(.keyDown) == 0], [true, true, true, true, true]) }
    func three(_ mine: Bool) -> Bool { for _ in 0..<3 { x.count(.keyDown); x.hear(.keyDown, mine: mine); x.hear(.keyUp, mine: mine) }; return i.witness!.trusts(.keyDown) }
    x.reset(aid: true); x.count(.keyDown); i.unlearn(); eq("监听断过：旁证只重新对底数，不用从头证明", [i.witness!.trusts(.keyDown), i.witness!.missing(.keyDown) == 0], [true, true])
    x.reset(); i.witness = Witness { [unowned x] in x.n[$0.rawValue] ?? 0 }; eq("真的听着：全是他的不算，有了自己的才算", [three(false), three(true)], [false, true])
    x.reset(aid: true); x.count(.keyDown); try? i.open(pass); _ = x.put(40, true); x.count(.keyDown); x.hear(.keyDown, mine: true); t("开门时重新对底数：门外漏听的不算到这一步头上", x.put(40, false) && x.naps == 0 && i.unsure().isEmpty)
    x.reset(aid: true); _ = x.put(L, true); x.count(.leftMouseDown); _ = x.put(L, false); x.t += 30; try? i.open(pass); _ = x.put(L, true); x.count(.leftMouseDown); x.hear(.leftMouseDown, L, mine: true); x.count(.leftMouseDown); do { let ok = x.put(L, false); t("上一步没听回来的旧账，盖不住这一步他的一下", !ok && x.naps == 75 && i.refusal() == .unclear(L) && i.unsure() == ["leftButton"]) }
    x.reset(aid: true); do { var got: [Int] = []; for _ in 0..<4 { try? i.open(pass); x.naps = 0; _ = x.put(L, true); x.count(.leftMouseDown, 2); x.hear(.leftMouseDown, L, mine: true); x.t += 30; got.append(x.put(L, false) ? x.naps : -x.naps); x.hear(.leftMouseUp, L, mine: true); x.t += 300; _ = i.refusal() }; eq("信了以后系统忽然每下多数一次：白停三次以后就不再信", got, [-75, -75, -75, 0]) }
    x.reset(); i.witness = Witness { [unowned x] in x.n[$0.rawValue] ?? 0 }; do { var ok = true; for _ in 0..<12 { ok = x.put(40, true) && ok; x.hear(.keyDown, mine: true); x.count(.keyDown); x.t += 30; ok = x.put(40, false) && ok; x.hear(.keyUp, mine: true); x.t += 300 }; t("数得慢的，真的按十二下：不等、不停、不说", ok && x.naps == 0 && i.unsure().isEmpty) }
    x.reset(aid: true); _ = x.put(40, true); x.hear(.keyDown, mine: true); x.count(.keyDown); t("不数我们自己发的：自己一按就清零，退回没有旁证", x.put(40, false) && x.naps == 0 && i.unsure().isEmpty && !i.witness!.trusts(.keyDown))
    x.reset(aid: true); x.count(.keyDown); x.hear(.keyDown); x.hear(.keyDown, again: true); x.count(.keyDown); eq("连发系统不数，我们也不数", i.witness?.missing(.keyDown), 1)
    x.reset(aid: true); _ = x.put(40, true); x.count(.keyDown); x.hear(.keyDown, mine: true); x.count(.keyDown); x.onNap = { if $0 == 5 { x.hear(.keyDown) } }; do { let ok = x.put(40, false); t("他那一下还在路上：等到听见，就交给他", !ok && x.naps == 5 && i.refusal() == .his(40) && x.sent == ["+key40"]) }
    x.reset(aid: true); _ = x.put(40, true); x.count(.keyDown); x.hear(.keyDown, mine: true); x.count(.keyDown); do { let ok = x.put(40, false); t("等满 150 毫秒还没听见：松掉自己那一下，原因是说不准", !ok && x.naps == 75 && x.sent == ["+key40", "-key40"] && i.refusal() == .unclear(40) && !i.held); eq("写明可能也松掉了他手里的；报过一次就清", [i.doubts, i.unsure(), i.unsure()], [["key40"], ["key40"], []]) }
    x.reset(aid: true); _ = x.put(40, true); x.count(.keyDown); t("自己那一下还没听回来，不算成他的", x.put(40, false) && x.naps == 0)
    x.reset(aid: true); _ = x.put(55, true); x.count(.flagsChanged); x.hear(.flagsChanged, 55, mine: true, flags: .maskCommand); _ = x.put(55, false); x.count(.flagsChanged); _ = x.put(55, true); x.count(.flagsChanged); t("⌘ 按下松开系统都数，两头都还没听回来也不误会", x.put(55, false) && x.naps == 0)
    x.reset(aid: true); _ = x.put(L, true); x.count(.leftMouseDown); x.count(.keyDown, 4); t("他在打字，不耽误松鼠标", x.put(L, false) && x.naps == 0)
    x.reset(aid: true); _ = x.put(40, true); x.count(.keyDown); x.hear(.keyDown, mine: true); x.count(.keyDown); do { let rel = i.releaseAll(); t("停手的时候不等，当场松，说不准的只记下来", rel == ["key40"] && x.naps == 0 && i.unsure() == ["key40"]) }

    // 六、松开以后才知道的（14 条）
    func after(_ more: () -> Void) -> [String] { x.reset(); _ = x.put(40, true); x.hear(.keyDown, mine: true); x.t += 50; _ = x.put(40, false); more(); return i.unsure() }
    eq("自己的松开还没听回来，先听到他按：写明可能也松了他的", after { x.t += 5; x.hear(.keyDown, at: 1040) }, ["key40"]); eq("事件写着是我们松开以后才按的，不算", after { x.t += 20; x.hear(.keyDown, at: 1060) }, [])
    eq("没写时间的，四分之一秒以内都算上", after { x.t += 200; x.hear(.keyDown) }, ["key40"]); eq("没写时间、过了四分之一秒的，不算", after { x.t += 300; x.hear(.keyDown) }, []); eq("自己的松开已经听回来了，他再按就是新的一下", after { x.t += 5; x.hear(.keyUp, mine: true); x.t += 5; x.hear(.keyDown) }, [])
    eq("松开以后一秒内听到他一直按着的连发：写明", after { x.t += 600; x.hear(.keyDown, again: true) }, ["key40"]); eq("过了一秒才来的连发，不算", after { x.t += 1200; x.hear(.keyDown, again: true) }, [])
    eq("监听断的时候，刚松过、还没听回来的写明；听回来了的不写", [after { i.unlearn() }, after { x.hear(.keyUp, mine: true); i.unlearn() }], [["key40"], []])
    eq("没听到他按下，却听到他抬手，几秒内我们刚松过同一个：写明", after { x.t += 800; x.hear(.keyUp) }, ["key40"]); eq("过了五秒才抬手的，不算", after { x.t += 5200; x.hear(.keyUp) }, [])
    eq("听到过他按下的，抬手就是平常的事", after { x.t += 300; x.hear(.keyDown); x.t += 50; x.hear(.keyUp) }, [])
    x.reset(); _ = x.put(40, true); x.t += 3; x.hear(.keyDown); x.t += 3; _ = x.put(40, false); x.t += 3; x.hear(.keyUp, mine: true); do { let s = x.hear(.keyDown, mine: true); t("先当成自己的那次，后来知道是他的：中间我们松过，就写明", s?.by == "key" && i.unsure() == ["key40"]) }
    // 同一次松开只说一遍（3 条）
    func aired(_ more: () -> Void) -> [[String]] { x.reset(); _ = x.put(40, true); x.hear(.keyDown, mine: true); x.t += 600; x.hear(.keyDown, again: true); _ = x.put(40, false); _ = i.refusal(); let a = i.unsure(); more(); return [a, i.unsure()] }
    eq("已经写明过的那次松开，后来又听到他抬手、听到连发、听到他早先的按下、监听断了：都不再说第二遍", [aired { x.t += 800; x.hear(.keyUp) }, aired { x.t += 300; x.hear(.keyDown, again: true) }, aired { x.t += 5; x.hear(.keyDown, at: 1040) }, aired { i.unlearn() }], Array(repeating: [["key40"], []], count: 4)); Fingers.note(40, false)
    eq("写明过以后又松了一次，那是新的一回：照样说", aired { x.t += 800; x.hear(.keyUp); x.t += 300; _ = x.put(40, true); x.hear(.keyDown, mine: true); _ = x.put(40, false); x.t += 5; x.hear(.keyDown) }, [["key40"], ["key40"]]); Fingers.note(40, false)
    x.reset(); do { let r = Reins(); r.drop = { i.releaseAll() }; r.sees = { true }; try? r.begin(nil, work: true); try? r.grab(.keys); _ = x.put(40, true); x.hear(.keyDown, mine: true); r.sees = { false }; Reins.pulse = 0; r.listen(); Reins.pulse = pulse; let a = r.slips(i).maybe; x.t += 800; x.hear(.keyUp); eq("听不见的时候松开的，写明过一遍，后来听到他抬手也不再说", [a, r.slips(i).maybe], [["key40"], []]) }
    x.reset(); do { let s = x.hear(.keyDown, again: true); t("听到连发却没记着他按着：补上", s?.scope == .keyboard && Fingers.has(40, after: 1000)); x.t += 500; x.hear(.keyDown, again: true); let moved = Fingers.has(40, after: 1001); Fingers.note(40, false); t("已经记着的不改时间；自己的连发不理", !moved && x.hear(.keyDown, mine: true, again: true) == nil && !Fingers.has(40, after: -1e18)) }

    // 他快点了一下同一个，按下、抬手、我们自己的回声挤在一起才听到（3 条）
    func tapped(_ c: CGKeyCode, _ d: CGEventType, _ u: CGEventType, _ f: CGEventFlags = []) -> Bool { x.reset(); _ = x.put(c, true); x.t += 1; let a = x.hear(d, c, flags: f); x.t += 1; x.hear(u, c); x.t += 1; let b = x.hear(d, c, mine: true, flags: f), his = Fingers.has(c, after: -1e18), ok = x.put(c, false)
      return a == nil && (b?.scope == .keyboard || b?.scope == .all) && !his && ok && x.sent.count == 2 && !i.held && i.refusal() == nil }
    t("他快点一下同一个，按下、抬手、我们的回声挤在一起才听到：算他动过，不算他还按着，自己那一下照样松开", [tapped(40, .keyDown, .keyUp), tapped(55, .flagsChanged, .flagsChanged, [.maskCommand]), tapped(Fingers.left, .leftMouseDown, .leftMouseUp), tapped(Fingers.right, .rightMouseDown, .rightMouseUp)] == [true, true, true, true])
    x.reset(); _ = x.put(40, true); x.t += 25; _ = x.put(40, false); x.t += 30; _ = x.put(40, true); x.t += 1; x.hear(.keyDown); x.t += 1; x.hear(.keyUp); x.t += 1; x.hear(.keyDown, mine: true); do { let his = Fingers.has(40, after: -1e18), ok = x.put(40, false); t("上一步的回声全丢了，他又快点一下：他的抬手就算被当成我们的，也记得有人松过手，不会卡住", !his && ok && !i.held && x.sent == ["+key40", "-key40", "+key40", "-key40"]) }
    x.reset(); _ = x.put(40, true); x.t += 1; x.hear(.keyDown, pid: 4321); x.t += 1; x.hear(.keyUp, pid: 4321); x.t += 1; x.hear(.keyDown, mine: true); do { let his = Fingers.has(40, after: -1e18), ok = x.put(40, false); t("别的程序快点一下同一个键，然后才听到自己的回声：也不算它还按着，照样松开", !his && ok && !i.held && x.sent == ["+key40", "-key40"]) }

    // 说不准是谁按着的：没暗号的连发、写着别的程序的按下（9 条）
    x.reset(); _ = x.put(40, true); do { let s = x.hear(.keyDown, again: true), his = Fingers.has(40, after: -1e18), ok = x.put(40, false); t("自己的回声还没到，来了没暗号的连发：照样算有人动了，但不记成他按着", s?.scope == .keyboard && !his); t("抬手时照松，停下，写明说不准（不交给他，免得没人松）", !ok && x.naps == 75 && x.sent == ["+key40", "-key40"] && i.refusal() == .unclear(40) && i.unsure() == ["key40"] && !i.held) }
    x.reset(); _ = x.put(L, true); do { let s = x.hear(.leftMouseDown, L, pid: 4321), ok = x.put(L, false); t("自己的回声还没到，来了写着别的程序的按下：一样，照松、停下、写明", s?.scope == .all && !ok && x.sent == ["+leftButton", "-leftButton"] && i.refusal() == .unclear(L) && i.unsure() == ["leftButton"]) }
    x.reset(); _ = x.put(L, true); x.hear(.leftMouseDown, L, pid: 4321); x.onNap = { if $0 == 5 { x.hear(.leftMouseDown, L, mine: true) } }; do { let ok = x.put(L, false); t("等的时候自己的回声到了：那一次就是他的，交给他", !ok && x.naps == 5 && x.sent == ["+leftButton"] && i.refusal() == .his(L)) }; Fingers.note(L, false)
    x.reset(); _ = x.put(40, true); x.hear(.keyDown, mine: true); x.t += 5; x.hear(.keyDown, pid: 4321); do { let ok = x.put(40, false); t("自己的回声已经到了，再来写着别的程序的按下：就是他的，照旧交给他", !ok && x.sent == ["+key40"] && i.refusal() == .his(40)); Fingers.note(40, false) }
    x.reset(); _ = x.put(40, true); x.hear(.keyDown, mine: true); x.t += 600; do { let s = x.hear(.keyDown, again: true), his = Fingers.has(40, after: -1e18), ok = x.put(40, false); t("自己的回声已经到了，再来没暗号的连发：说不准是他的还是系统给我们续的，照松、停下、写明（不交给他，免得没人松）", s?.scope == .keyboard && !his && !ok && x.sent == ["+key40", "-key40"] && i.refusal() == .unclear(40) && i.unsure() == ["key40"] && !i.held) }
    x.reset(); x.hear(.keyDown, again: true); x.hear(.leftMouseDown, L, pid: 4321); eq("我们没按着的时候，这两种照旧记成他按着（他可能在用远程软件）", [Fingers.has(40, after: -1e18), Fingers.has(L, after: -1e18)], [true, true]); Fingers.note(40, false); Fingers.note(L, false)
    x.reset(); _ = x.put(40, true); x.hear(.keyDown, again: true); do { let rel = i.releaseAll(); t("停手的时候有说不准的：当场松，写明", rel == ["key40"] && x.naps == 0 && i.unsure() == ["key40"]) }
    x.reset(); _ = x.put(40, true); x.hear(.keyDown, again: true); _ = x.put(40, false); _ = i.refusal(); _ = i.unsure(); x.t += 300; _ = x.put(40, true); x.hear(.keyDown, mine: true); t("上一下的说不准，不带到下一下", x.put(40, false) && i.unsure().isEmpty)

    // 告诉守护的话（2 条）
    do { var log: [String] = []; x.reset(open: false); i.told = { log.append($0) }; try? i.open(pass); _ = x.put(40, true); eq("开门时就把守护起好，不等到第一次按下", log, ["=", "+K40"]); var all: [[String]] = []
      for c in [L, R, 40] as [CGKeyCode] { for stop in [false, true] { x.reset(); log = []; _ = x.put(c, true); Fingers.note(c, true, x.t + 1); x.t += 5; if stop { i.releaseAll() } else { _ = x.put(c, false) }; all.append(log); Fingers.note(c, false) } }; i.told = nil
      eq("交给他的，守护那边记成交给他的，不划掉（正常抬手、停手两条路都是）", all, [["+L", "^L"], ["+L", "^L"], ["+R", "^R"], ["+R", "^R"], ["+K40", "^K40"], ["+K40", "^K40"]]) }

    // 七、交给他以后跟到底（13 条）
    func given(aid: Bool = false) { x.reset(aid: aid); _ = x.put(40, true); x.count(.keyDown); x.hear(.keyDown, mine: true); x.count(.keyDown); x.hear(.keyDown); i.releaseAll() }
    given(); x.hear(.keyUp); eq("他松手了，系统那张表还显示按着：补松一次", [x.run(), x.sent.filter { $0 == "-key40" }.count, x.down.count], [1, 1, 0]); eq("补松了什么也说得出", i.tally(), ["key40 left to the owner", "key40 after the owner let go"]); x.hear(.keyDown); x.hear(.keyUp); eq("补过就不再跟", [x.run(), x.sent.count], [0, 2])
    given(); x.down = []; x.hear(.keyUp); eq("他松手、表里也松了：不补", [x.run(), x.sent.count], [1, 1]); given(); x.hear(.keyUp); x.hear(.keyDown); eq("他松了又按上：不补", [x.run(), x.sent.count], [1, 1]); Fingers.note(40, false)
    given(aid: true); x.hear(.keyUp); x.count(.keyDown); eq("旁证说还有一下没听到：等三轮再补，也写明说不准", [x.run(), x.sent.count, i.unsure().count], [3, 2, 1])
    given(); i.tooLong(x.t + 60_000); i.releaseAll(); eq("听不到他松手就一直不补：分不清的时候不动他手里的（剩下的风险：可能卡住）", [x.run(), x.sent.count], [0, 1]); Fingers.note(40, false)

    given(); x.hear(.keyUp); x.hear(.keyDown); _ = x.run(); do { let n = x.sent.count; x.hear(.keyUp); eq("他松了又按上、再松：这时补松", [n, x.run(), x.sent.count, x.down.count], [1, 1, 2, 0]) }
    do { var log: [String] = []; func tail(_ f: () -> Void) -> [String] { x.reset(); i.told = { log.append($0) }; _ = x.put(40, true); x.hear(.keyDown, mine: true); x.hear(.keyDown); i.releaseAll(); log = []; f(); i.told = nil; Fingers.note(40, false); return log }
      eq("交给他的收尾了才叫守护划掉：补松了、表里已经松了、问状态时看见松了；他又按上的还不划", [tail { x.hear(.keyUp); _ = x.run() }, tail { x.down = []; x.hear(.keyUp); _ = x.run() }, tail { x.down = []; _ = i.leftToOwner }, tail { x.hear(.keyUp); x.hear(.keyDown); _ = x.run() }], [["-K40"], ["-K40"], ["-K40"], []]) }
    do { func reg(_ s: [String]) -> [String] { var h: [String] = []; for l in s { Guard.apply(l, &h) }; return h }
      eq("守护的登记：交给他的另记一处；又自己按上就改回来；划掉两处都划；没登记过也记得住；乱写的不理", [reg(["+L", "^L"]), reg(["+K40", "^K40", "+K40"]), reg(["+K40", "^K40", "-K40"]), reg(["^K40", "^K40"]), reg(["^", "^K99999", "?+K40", "K40"])], [["^L"], ["K40"], [], ["^K40"], []]) }
    do { typealias E = Guard.Ear; let e: E = ["K1": (true, 0), "K2": (false, 0), "K3": (false, 970), "K5": (false, 0)], d = Guard.due(["K1", "K2", "K3", "K4", "K5"], e, 1000) { $0 != "K5" }
      eq("守护补不补：他还按着、刚松不到 40 毫秒、没听到过他的，都等；松够了、表里还按着的才补；表里松了的不用管", [d.up, d.wait], [["K2"], ["K1", "K3", "K4"]])
      let s = Guard.split(["L", "K1", "^K2", "K9"], e); eq("本体断的时候：登记成自己的、可听到他也按着，算他的", [s.own, s.given], [["L", "K9"], ["K1", "K2"]]) }
    do { func ev(_ t: CGEventType, _ k: CGKeyCode, tag: Int64 = 0, _ f: CGEventFlags = []) -> CGEvent { let e = CGEvent(keyboardEventSource: nil, virtualKey: k, keyDown: t != .keyUp)!; e.type = t; e.flags = f; e.setIntegerValueField(.eventSourceUserData, value: tag); return e }
      Guard.learn(77); for (t, e) in [(.keyDown, ev(.keyDown, 40)), (.keyUp, ev(.keyUp, 41)), (.keyUp, ev(.keyUp, 40, tag: 77)), (.keyDown, ev(.keyDown, 42, tag: 77)), (.flagsChanged, ev(.flagsChanged, 55, .maskCommand)), (.flagsChanged, ev(.flagsChanged, 56))] as [(CGEventType, CGEvent)] { Guard.got(t, e, 5) }
      let h = Guard.his; Guard.got(.tapDisabledByTimeout, ev(.keyDown, 40)); eq("守护听谁：带暗号的不算他的，⌘ 按下松开分得清；监听断过就全忘掉", [h.filter { $0.value.down }.keys.sorted(), h.filter { !$0.value.down }.keys.sorted(), Guard.his.keys.sorted()], [["K40", "K55"], ["K41", "K56"], []]); Guard.learn(0) }

    // 八、告诉缰绳（4 条）
    func rein(_ f: (Reins) -> Void) -> (Reins, Double) { let r = Reins(), t0 = mono(); r.drop = { [] }; r.sees = { true }; try? r.begin(nil, work: true); try? r.grab(.keys); f(r); return (r, t0) }
    do { let c = rein { $0.refused(.held(L)) }.0.cut; eq("他正按着鼠标：算他接管", [c.why, c.scope?.rawValue ?? "", c.by], ["owner_took_over", "all", "mouse down"]) }; do { let c = rein { $0.refused(.his(55)) }.0.cut; eq("他也按着 ⌘：算他敲了键盘，只说是哪一类", [c.why, c.scope?.rawValue ?? "", c.by], ["owner_took_over", "keyboard", "modifier key"]) }
    do { let (r, t0) = rein { $0.refused(.unclear(40)) }, c = r.cut; t("说不准：停手，单给一个原因，不说成他动了，先看一眼才许再动", r.halted && c.why == "unclear_owner" && c.scope == nil && c.by == "key" && r.mustLook && r.unsettled(since: t0)) }
    do { let r = rein { $0.human(.all, "scroll"); $0.refused(.unclear(40)) }.0; eq("已经因为他动了停下的，不改口", [r.cut.why, r.cut.by], ["owner_took_over", "scroll"]) }

    // 九、走真的动作代码（7 条）
    func go(_ b: Bench, _ c: Channel, at k: Int = -1, _ his: @escaping () -> Void = {}, _ f: @escaping (Motions) throws -> Void) -> (String, Did) { let did = Did(); try? b.r.begin(nil, work: true); var n = 0
      let live = { n += 1; if n == k { his() }; b.r.listen(); if c == .pointer, b.i.foreign() { b.r.take(.pointer, "cursor moved away") }; if b.r.halted { throw CancellationError() } }
      let r = code(wait(9000) { try b.i.open(pass); try b.r.grab(c); defer { b.i.releaseAll(); b.r.free() }; try f(Motions(I: b.i, did: did, live: live, taken: b.r.refused)); did.finish() }); return (r, did) }
    let spot = CGPoint(x: 100, y: 100)
    do { let b = Bench(); Fingers.note(L, true); let (r, d) = go(b, .pointer) { try $0.click(spot) }; Fingers.note(L, false); t("他正按着左键时来点一下：只挪了光标，一下都不按", r == "停了" && b.kinds == [.mouseMoved, .mouseMoved] && b.r.cut.why == "owner_took_over" && b.r.cut.scope == .all && d.effect == "none") }
    do { let b = Bench(), (r, _) = go(b, .pointer, at: 4, { Fingers.note(L, true) }) { try $0.hold(spot, ms: 40) }; let tail = b.r.end(); Fingers.note(L, false); t("按到一半他也按上了、监听还没喊停：抬手时交给他", r == "停了" && b.n(.leftMouseDown) == 1 && b.n(.leftMouseUp) == 0 && b.r.cut.why == "owner_took_over" && !b.i.held && tail.isEmpty) }
    do { let b = Bench(); var n: UInt32 = 0; b.i.nap = {}; b.i.witness = prove(Witness { $0 == .keyDown ? n : 0 }, .keyDown) { n += 1 }; b.hook = { h, _ in if h.type == .keyDown { n += 2 }; return nil }; let (r, d) = go(b, .keys) { try $0.key(49, ms: 20) }; t("按住一个键，松的时候说不准：停手，不算做完", r == "停了" && b.n(.keyUp) == 1 && b.r.cut.why == "unclear_owner" && ["partial", "unknown"].contains(d.effect) && b.i.unsure() == ["key49"]) }
    do { let b = Bench(); b.hook = { h, _ in if h.type == .keyUp, h.key == 8 { Fingers.note(55, true) }; return nil }; let (r, d) = go(b, .keys) { try $0.key(8, [(55, .maskCommand)]) }; Fingers.note(55, false); t("组合键最后松 ⌘ 时他正按着：这一步算做完，⌘ 交给他，后面停手", r == "ok" && d.effect == "done" && b.r.halted && b.all.map(\.key) == [55, 8, 8]) }
    do { let b = Bench(), (r, d) = go(b, .pointer) { try $0.click(spot, count: 2) }; t("没有人碰的时候，双击照旧，一下不多一下不少", r == "ok" && d.effect == "done" && b.kinds == [.mouseMoved, .mouseMoved, .leftMouseDown, .leftMouseUp, .leftMouseDown, .leftMouseUp] && !b.r.halted && b.i.unsure().isEmpty) }
    do { let b = Bench(); b.r.sees = { !Perm.secret }; Perm.fakeSecret = true; let (r, _) = go(b, .keys) { try $0.key(49, ms: 20) }; Perm.fakeSecret = false; t("安全键盘输入开着：一下都不按", r == "no_takeover_detection" && b.all.isEmpty) }
    do { let b = Bench(); b.r.sees = { !Perm.secret }; let (r, _) = go(b, .keys, at: 2, { Perm.fakeSecret = true }) { try $0.key(49, ms: 600) }; Perm.fakeSecret = false; t("按着的时候安全键盘输入开了：马上停手，松开自己的", r == "停了" && b.n(.keyDown) == 1 && b.n(.keyUp) == 1 && b.r.cut.why == "no_takeover_detection" && !b.i.held) }

    // 十、怎么收尾都不留（5 条）
    let ways: [(String, (Reins) -> Void)] = [("喊停", { $0.halt("cancelled", stop: true) }), ("退出", { _ in i.quit() }), ("按太久", { _ in i.tooLong(x.t + 11_000) }), ("监听断了", { $0.blind("listening had stopped") })]
    for (n, f) in ways { x.reset(); let r = Reins(); r.sees = { true }; r.drop = { i.releaseAll() }; try? r.begin(nil, work: true); try? r.grab(.keys); for c in [L, 40, 55] as [CGKeyCode] { _ = x.put(c, true) }; Fingers.note(55, true, x.t + 1); f(r); let s = x.sent.filter { $0.hasPrefix("-") }
      t("\(n)：自己按着的全松开、各松一次，他也按着的 ⌘ 不碰，之后按不下去", !i.held && s.sorted() == ["-key40", "-leftButton"] && !x.put(41, true)); Fingers.note(55, false) }

    x.reset(aid: true); for (c, k) in [(L, .leftMouseDown), (R, .rightMouseDown)] as [(CGKeyCode, CGEventType)] { _ = x.put(c, true); x.count(k); x.hear(k, c, mine: true); x.count(k) }; do { let rel = i.releaseAll(); t("停手时左键、右键说不准，也都写", rel == ["leftButton", "rightButton"] && x.naps == 0 && i.unsure() == ["leftButton", "rightButton"]) }

    // 十一、从头到尾走一遍控制器，看结果里怎么说；小窗那条路也看（15 条）
    do { let me = hand.pid, I = Input.shared; var serial = 0; I.fresh(); I.nap = {}; Reins.patience = 1500; Reins.gap = 60; Reins.pulse = pulse; I.isDown = { Fingers.has($0, after: -1e18) }; let area = CGRect(x: 100, y: 100, width: 800, height: 600)
      func world() -> VWorld { let w = VWorld(paper(800, 600), Map(display: 2, region: area, px: area.size)), c = w.c; c.canSeeOwner = true; c.canSeeKeys = true; w.d.front = 77; w.d.wins = [.init(pid: me, num: 1, r: area, name: "A"), .init(pid: 77, num: 2, r: CGRect(x: 1500, y: 800, width: 100, height: 100), name: "别人")]; Hand.desk = w.d
        hand.did = Did(); c.pretend(hand, at: { [unowned w] in w.sig }) { [unowned w] in (w.img, w.map) }; c.fakeWins = [1]; hand.grants.waive("lend"); w.frame = c.pretend(w.img, w.map, window: true, wins: [1]); b.wipe(); b.hook = nil; b.move(nil); b.stuck = nil; b.put(CGPoint(x: 20, y: 20)); return w }
      func act(_ w: VWorld, _ steps: [[String: Any]]) -> [String: Any] { serial += 1; let id = "o\(serial)"; switch wait(9000, { try await w.c.act(["actionId": id, "frameId": w.frame, "steps": steps]) }) { case .success(let o)?: return o; case .failure(let e)?: return ["status": "refused", "code": (e as? Err)?.code ?? (e as? Fail)?.code ?? "\(e)"]; case nil: return ["status": "卡死"] } }
      func click(_ x: Double) -> [String: Any] { ["do": "click", "x": x, "y": 50, "label": "取消"] }; func may(_ o: [String: Any]) -> [String] { o["maybeReleasedOwners"] as? [String] ?? [] }; func s(_ o: [String: Any], _ k: String) -> String { o[k] as? String ?? "" }
      do { let w = world(), o = act(w, [click(50)]); t("平平常常点一下：做完了，结果里没有“可能松了他的”这一栏", s(o, "status") == "completed" && o["maybeReleasedOwners"] == nil && b.kinds == [.mouseMoved, .mouseMoved, .leftMouseDown, .leftMouseUp])
        I.late(L, 0, born: 0); let a = may(w.c.info()), c = may(w.c.info()), v = world(), o2 = act(v, [click(60)]); eq("后来才知道松错过：查状态看得到，下一次的结果带上，带过就清", [a, c, may(o2), may(v.c.info())], [["leftButton"], ["leftButton"], ["leftButton"], []]) }
      do { let w = world(); var n: UInt32 = 0; I.witness = prove(Witness { $0 == .leftMouseDown ? n : 0 }, .leftMouseDown) { n += 1 }; b.hook = { h, _ in if h.type == .leftMouseDown { n += 2 }; return nil }; let o = act(w, [click(50), click(60)]), o2 = act(w, [click(70)]); I.witness = nil
        t("松的时候说不准：停下，后面的不做，写明可能也松了他的，要求先看", s(o, "status") == "interrupted" && s(o, "code") == "unclear_owner" && may(o) == ["leftButton"] && o["notRun"] as? Int == 1 && !s(o, "message").isEmpty && s(o, "next").contains("observe") && b.n(.leftMouseDown) == 1 && b.n(.leftMouseUp) == 1); eq("没看过之前不许再动", s(o2, "code"), "look_first") }
      do { let w = world(); Fingers.note(L, true); let o = act(w, [click(50)]); Fingers.note(L, false); t("他正按着左键：一下都不按，算他接管", s(o, "code") == "owner_took_over" && s(o, "scope") == "all" && b.kinds == [.mouseMoved, .mouseMoved] && may(o).isEmpty) }
      do { let w = world(); Fingers.note(L, true); let r = code(wait(9000) { try await hand.click(CGPoint(x: 150, y: 150), label: "取消") }), c = w.c.reins.cut; Fingers.note(L, false); t("小窗走的那条路·他正按着左键：一下都不按，也算他接管", r == "停了" && b.n(.leftMouseDown) == 0 && b.n(.leftMouseUp) == 0 && c.why == "owner_took_over" && c.scope == .all && c.by == "mouse down") }
      do { let w = world(); b.hook = { h, k in if h.type == .leftMouseDragged, k == 2 { Perm.fakeSecret = true }; return nil }; let o = act(w, [["do": "drag", "label": "取消", "path": [[10, 10], [400, 10], [400, 300]]]]); Perm.fakeSecret = false; t("拖到一半听不见他了：停手松开，一样写明可能也松了他的", s(o, "code") == "no_takeover_detection" && may(o) == ["leftButton"] && b.n(.leftMouseUp) == 1 && !I.held) }
      // 小窗：一步做成了、没做成，事后听出来可能松了他的，都要当场说一遍，只说一遍
      func small(_ bad: Bool) -> [String] { let w = world(); I.fresh(); _ = act(w, [click(50)]); I.late(L, 0, born: 0); let x = #"{"steps":[{"do":"press","id":1},{"do":"press","id":2}],"done":true,"say":"好"}"#
        switch wait(9000, { try await Agent().round(Said(x), "", nil) { _ in if bad { throw Fail("按不到") }; return ("按", false) } }) { case .success(let r)?: return r.res; default: return ["没说完"] } }
      let told = "   what the owner was holding may have been let go too: leftButton"; eq("小窗：做成了，可能松了他的也说，只说一遍", small(false), ["1 ok", told, "2 ok"]); eq("小窗：没做成，可能松了他的也说", small(true), ["1 FAILED: 按不到", told])
      // 最后一下松开以后，监听还要一会儿才处理到他那一下：先等自己的松开听回来再下结论。k：等了几次
      var k = 0; func late() { I.fresh(); I.echoes = true; k = 0; let ear = Tap { _ in }; func e(_ y: CGEventType, _ mine: Bool) { _ = ear.sift(y, heard(y, key: 0, flags: [], mine: mine) { $0.timestamp = 0 }, I) }
        I.nap = { k += 1; if k == 1 { e(.leftMouseDown, true) } else if k == 2 { e(.leftMouseDown, false) } else if k == 3 { e(.leftMouseUp, true) } } }
      func calm() { I.nap = {}; I.echoes = false; Fingers.note(L, false) }
      do { let w = world(); late(); let o = act(w, [click(50)]); calm(); t("最后一步松错了：等自己的松开听回来再下结论，当次结果就写明", s(o, "status") == "completed" && may(o) == ["leftButton"] && k == 3) }
      late(); I.nap = { k += 1 }; do { try? I.open(pass); _ = I.mouse(.leftMouseDown, .zero); _ = I.mouse(.leftMouseUp, .zero); let q = Reins(); q.sees = { false }; _ = q.slips(); let deaf = k; q.sees = { true }; _ = q.slips(); I.releaseAll(); calm(); eq("听不见的时候不等；听得见却一直没听回来的，最多等 25 次（五十毫秒）", [deaf, k], [0, 25]) }
      func round(_ f: @escaping (Agent) throws -> Void) -> (res: [String], log: [String]) { let ag = Agent(); var log: [String] = []; ag.log = { m, _ in log.append(m) }; ag.reins.sees = { true }; ag.reins.drop = { I.releaseAll() }; _ = world(); let x = #"{"steps":[{"do":"press","id":1}],"done":true,"say":"好"}"#
        switch wait(9000, { try await ag.round(Said(x), "", nil) { _ in try f(ag); return ("按", false) } }) { case .success(let r)?: return (r.res, log); case .failure(is CancellationError)?: return (["停了"], log); default: return (["没说完"], log) } }
      func down(_ ag: Agent) { try? ag.reins.begin(nil, work: true); try? I.open(pass); try? ag.reins.grab(.pointer); _ = I.mouse(.leftMouseDown, .zero) }
      let said = "你手里按着的可能也被我松掉了，重新按一下"
      late(); do { let r = round { ag in down(ag); _ = I.mouse(.leftMouseUp, .zero); ag.reins.free() }; calm(); t("小窗：最后一步松错了，也是等听回来再说", r.res == ["1 ok", told] && r.log.contains(said) && k == 3) }
      I.fresh(); do { let r = round { ag in down(ag); ag.reins.sees = { false }; Reins.pulse = 0; ag.reins.listen(); Reins.pulse = pulse; throw CancellationError() }; calm(); t("小窗：听不见的时候松开的，和控制器那边一样写明", r.res.last == told && r.res.first?.hasPrefix("1 INTERRUPTED (no_takeover_detection)") == true && r.log.contains(said)) }
      I.fresh(); do { let r = round { ag in down(ag); I.late(L, 0, born: 0); _ = I.mouse(.leftMouseUp, .zero); I.late(L, mono(), born: 0); ag.stop(); throw CancellationError() }; calm(); t("小窗：喊停的时候说不准的，也当场说", r.res == ["停了"] && r.log.contains(said)) }; Latch.clear()
      do { let w = world(); I.fresh(); var n: UInt32 = 0; I.witness = prove(Witness { $0 == .leftMouseDown ? n : 0 }, .leftMouseDown) { n += 1 }; b.hook = { h, k in if h.type == .leftMouseDown { n += 2 }; if h.type == .leftMouseDragged, k == 2 { let q = w.c.reins; DispatchQueue.global().async { q.halt("cancelled", stop: true) } }; return nil }
        let o = act(w, [["do": "drag", "label": "取消", "path": [[10, 10], [400, 10], [400, 300]]]]); I.witness = nil; t("控制器：喊停的时候说不准的，结果里一样写明", s(o, "code") == "cancelled" && may(o) == ["leftButton"] && !I.held) } }

    // 十二、他和我们按同一个键的全部先后，在十六种世界里各走一遍，另有三种紧跟在上一步后面（1 + 19 × 7 + 3 条）
    // 写死的数是另写的 Python 模型算出来的：还没处理到、听到以后还松、没听到、其中结果里没标明的、卡住的
    let all = sequences(); eq("先后一共有这么多种", all.count, 5034); Reins.patience = -1; let quietly: [String] = ["CGAEZR", "CGAZER", "CGAZR"], bare = ["CGAeZR", "CGAZeR"]; var jammed = 0, owned = 0, marks: [String: [Int]] = [:], faith: [String] = []
    let want: [[Int]] = [[93, 54, 29, 21, 0], [93, 54, 29, 21, 0], [87, 0, 29, 9, 0], [87, 0, 29, 9, 0], [0, 27, 29, 0, 0], [0, 27, 29, 0, 0], [0, 0, 29, 0, 0], [0, 0, 29, 0, 0], [93, 54, 29, 0, 0], [87, 0, 29, 0, 0], [93, 54, 29, 21, 0], [87, 0, 29, 9, 0], [93, 54, 29, 21, 0], [87, 0, 29, 9, 0], [93, 54, 29, 21, 0], [87, 0, 29, 9, 0], [0, 0, 29, 0, 0], [0, 0, 29, 0, 0], [87, 0, 29, 9, 0]]
    for (at, sky) in skies.enumerated() { var pressed = 0, dirty: [String] = [], confused: [String] = [], odd: [String] = [], mute: [String] = [], jam: [String] = [], stuck = 0, wrong: [String: Int] = [:], silent: [String: Int] = [:], fuss: [String] = []
      for o in all { let p = Play(i, x.ear, pass, sky, o.what, o.ops); p.run(); let who = "\(o.family) \(o.what) \(String(o.ops))", told = !i.unsure().isEmpty, notes = i.tally(); if p.downs > 0 { pressed += 1 }
        var h = Hasher(); h.combine(p.wrong); h.combine(told); h.combine(notes); h.combine(p.r.cut.why); h.combine([p.r.halted, p.table, i.held]); h.combine([p.downs, p.ups, p.naps]); marks[sky.name, default: []].append(h.finalize()); if p.trusted != (sky.aid == .good || sky.aid == .deaf) { faith.append(who) }
        if i.held || p.after > 0 || p.extra > 0 { dirty.append(who) }
        // 听到了他那一下，却当成自己的：只有自己那一下的回声还没到、又没有别的凭据的时候才说得过去
        if p.misread.contains(where: { sky.hot || !$0.waiting || sky.stamped && $0.earlier }) { confused.append(who) }
        if let w = p.wrong.first { wrong[w, default: 0] += 1; if !(w == "没听到" || w == "还没处理到" && sky.aid != .good || w == "听到以后还松" && !sky.hot && !p.misread.isEmpty) { odd.append(who) }
          if !told { silent[w, default: 0] += 1; if sky.aid == .good || sky.aid == .deaf || !(w == "没听到" || !sky.hot && !o.ops.contains("E") && !o.ops.contains("e")) { mute.append(who) } } }
        if p.downs > 0, p.table, !p.his { stuck += 1; if sky.hot || sky.stamped || !o.ops.contains("U") || !notes.contains(where: { $0.hasSuffix("left to the owner") }) { jam.append(who) } } }
      // 他根本没按的时候
      for w in ["k", "c", "m"] as [Character] { for o in quietly + bare { let p = Play(i, x.ear, pass, sky, w, Array(o)); p.run(); let told = !i.unsure().isEmpty, notes = i.tally()
        if sky.hot, bare.contains(o) { if !sky.prior, p.table { jammed += 1; if notes == [Input.name(p.c) + " left to the owner"] { owned += 1 } }; continue }
        if p.downs != 1 || p.ups != 1 || p.table || i.held || told || p.r.halted { fuss.append("\(w) \(o)") } } }
      func list(_ d: [String: Int]) -> String { d.isEmpty ? "0" : d.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: "、") }
      print("owner：\(sky.name)：按下去 \(pressed) 种；误放：\(list(wrong))；其中结果里没标明：\(list(silent))；卡住 \(stuck)")
      eq("\(sky.name)：误放、没标明、卡住的数，和模型算的一样", ["还没处理到", "听到以后还松", "没听到"].map { wrong[$0] ?? 0 } + [silent.values.reduce(0, +), stuck], want[at])
      none("\(sky.name)：收尾后不留按着的，停手后不再按，没按过的不松", dirty); none("\(sky.name)：听到他按了就认得出，除非自己的回声还没到、又没有别的凭据", confused); none("\(sky.name)：误放只剩说得清的那几种", odd)
      none("\(sky.name)：误放的都标明了，除非完全没听到他（没学过暗号时，还有自己的回声丢了的）", mute); none("\(sky.name)：没有卡住，除非没学过暗号、没写时间、他又只快点了一下", jam); none("\(sky.name)：他没按的时候，不乱停不乱报", fuss) }
    none("数得准的旁证证明得了自己；慢半拍的、失灵的、不数自己发的，都证明不了", faith)
    none("证明不了自己的旁证：每一种先后都和没有旁证一模一样", skies.filter { [.slow, .dead, .apart].contains($0.aid) && marks[$0.name] != marks[Sky($0.hot, .none, $0.stamped).name] }.map(\.name))
    eq("剩下的风险照实记着：学过暗号以后回声又没了暗号，会当成他的、交给他、没人松；结果里都写着交给他了", [jammed, owned], [8 * 3, 8 * 3])

    // 十二之二、他按一下、抬起、又按住不放：抽六百种，十九种世界各走一遍（5 条）。裁判和上面一样。比只按一下多出一种误放：他第一下的处理还没走完，第二下又按住了，监听还没轮到，这时接管就松了手。旁证管用也只能标明，拦不住
    do { let some = twice(600); var dirty: [String] = [], odd: [String] = [], mute: [String] = [], jam: [String] = [], wrong: [String: Int] = [:], quiet = 0, played = 0, rare = 0
      for sky in skies { for o in some { let p = Play(i, x.ear, pass, sky, o.what, o.ops); p.run(); let who = "\(sky.name) \(o.what) \(String(o.ops))", told = !i.unsure().isEmpty; _ = i.tally(); played += 1
        if i.held || p.after > 0 || p.extra > 0 { dirty.append(who) }
        if let w = p.wrong.first { wrong[w, default: 0] += 1; if w == "还没处理到", sky.aid == .good, told { rare += 1 } else if !(w == "还没处理到" && sky.aid != .good || w == "听到以后还松" && !sky.hot && !p.misread.isEmpty) { odd.append(w + " " + who) }; if !told { quiet += 1; if sky.aid == .good || sky.aid == .deaf || sky.hot { mute.append(who) } } }
        p.finger(false); if p.table { jam.append(who) } } }
      print("owner：按、抬、又按住：走了 \(played) 遍；误放 \(wrong.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: "、"))；没标明 \(quiet)")
      none("按、抬、又按住：收尾后不留按着的，停手后不再按，没按过的不松", dirty); none("按、抬、又按住：误放只剩说得清的那几种", odd); eq("按、抬、又按住：旁证管用时也拦不住的有这么多种，都标明了", rare, 18); none("按、抬、又按住：误放的都标明了，除非没学过暗号又没有旁证", mute); none("按、抬、又按住：他最后抬手以后，什么都不卡住", jam) }

    // 十三、好几个键混着来，乱序漏听，种子写死（7 条）
    do { let seed: UInt64 = 20_261_223_000; func mess(_ name: String, aid: Bool, loss: Int, secure: Bool, bare: Bool = false) -> (err: [String], mute: [String], jam: [String], sum: [Int]) { var err: [String] = [], mute: [String] = [], jam: [String] = [], wrong = 0, stuck = 0, n = 0, quiet = 0
        for k in 0..<400 { let m = Mess(i, x.ear, pass, seed: seed + UInt64(k), aid: aid, loss: loss, secure: secure, bare: bare); m.run(120); let said = i.unsure(), lost = m.wrong.filter { !said.contains(Input.name($0)) }; n += m.presses; wrong += m.wrong.count; quiet += lost.count; stuck += m.table.count
          if !m.err.isEmpty { err.append("第 \(k) 次：\(m.err[0])") }; if !lost.isEmpty { mute.append("第 \(k) 次：\(Input.name(lost[0]))") }; if !m.table.isEmpty, !m.cut { jam.append("第 \(k) 次") } }
        print("owner：乱按 400 回／\(name)：按下 \(n) 下，误放 \(wrong)，没标明 \(quiet)，最后卡住 \(stuck)"); return (err, mute, jam, [wrong, quiet, stuck]) }
      let a = mess("不漏听、没有旁证", aid: false, loss: 0, secure: false), c = mess("漏听三成、旁证管用", aid: true, loss: 30, secure: false), d = mess("漏听一成、旁证管用、安全输入开开关关", aid: true, loss: 10, secure: true)
      let e = mess("暗号没了、不带时间、不漏听", aid: false, loss: 0, secure: false, bare: true), f = mess("暗号没了、不带时间、漏听三成", aid: false, loss: 30, secure: false, bare: true)
      eq("乱按：误放、没标明、卡住各多少，照实写死（暗号没了又漏听三成的，有 6 次松错了没标明）", [a, c, d, e, f].map { $0.sum }, [[27, 0, 0], [27, 0, 0], [17, 0, 0], [28, 0, 0], [34, 6, 0]])
      none("乱按：停了不再按、不留按着的，没按过的不松", a.err + c.err + d.err + e.err + f.err); none("乱按、不漏听：松错了的每一次都标明", a.mute); none("乱按、不漏听、暗号没了又不带时间：松错了的也都标明", e.mute); none("乱按、不漏听：没有卡住，除非监听断过", a.jam); t("骰子是写死的，每次都一样", { () -> [Int] in var d = Dice(s: 1); return [d.roll(1000), d.roll(1000), d.roll(1000)] }() == [465, 519, 590]) }

    eq("这一组正好这么多条，名字不重样", [total + 1, names.count], [287, 286])
    #endif
  }
}

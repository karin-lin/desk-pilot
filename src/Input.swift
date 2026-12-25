// 真实鼠标键盘。按下的键和按钮都登记，任何结束方式都统一松开。
import AppKit

final class Input {
  static let shared = Input(); private let lock = NSLock(); private var closed = 0 // 关过几次门：核对到一半被喊停，门就不能再打开
  // keys：按着哪些键、发给谁（0 是全局，别的是只发给那一个进程）、什么时候按下的。left、right：鼠标左右键什么时候按下的，空着就是没按。passed：他也按上了、交给他去松的键和鼠标按钮
  private var keys: [CGKeyCode: (to: pid_t, t: Double)] = [:], passed: Set<CGKeyCode> = [], left: Double?, right: Double?, shut = false, at = CGPoint.zero, since = 0.0, trail: [CGPoint] = [], upAt = -1e9, gone: [String] = [], drop: CGPoint?
  var cursor: () -> CGPoint? = { CGEvent(source: nil)?.location }
  // 系统那张表里，这个键或鼠标按钮此刻是不是按着（分不出是谁按的）
  var isDown: (CGKeyCode) -> Bool = { let s = CGEventSourceStateID.combinedSessionState; return $0 == Fingers.left ? CGEventSource.buttonState(s, button: .left) : $0 == Fingers.right ? CGEventSource.buttonState(s, button: .right) : CGEventSource.keyState(s, key: $0) }
  static func name(_ c: CGKeyCode) -> String { c == Fingers.left ? "leftButton" : c == Fingers.right ? "rightButton" : "key\(c)" }
  // 监听听到一次按下或松开，是自己的还是他的。光看暗号不够：系统会不会把暗号原样带回来，没有文档保证。所以数个数：自己发出去几次、听回来几次，多出来的那次就是他的，不管谁先谁后
  // 只在数不出来的时候才数。先认得出的先认：写着别的程序的（other）绝不是自己；自己按的那个下去之前就有的（born 早于最早那次发出）不是自己；
  // 同一类事件带着暗号回来过（taught），说明暗号带得回来，再来不带的就是他的。进程号就是自己的（own），暗号没了也一律算自己的
  private struct Beat: Hashable { let c: CGKeyCode, down: Bool }
  // 事件分四类：左键、右键、普通键、⌘⇧⌥⌃。系统数次数、带不带暗号，都按这四类各算各的
  private static func kind(_ c: CGKeyCode) -> CGEventType { c == Fingers.left ? .leftMouseDown : c == Fingers.right ? .rightMouseDown : Fingers.mods[c] != nil ? .flagsChanged : .keyDown }
  private var taught: Set<UInt32> = [] // 哪几类的暗号带回来过。监听断过就忘掉重学
  private var owed: [Beat: [Double]] = [:], lent: [Beat: [Double]] = [:] // owed：发出去还没听回来的。lent：没带暗号、先当成自己的那几次；随后带暗号的又来了，就说明刚才那次是他的
  private var pending: [Beat: [Double]] = [:] // 这次开门以后发出、还没听回来的。只给旁证减：开门时底数重新对过，上一步的旧账已经数在里头，再减一次就会盖住他这一下
  private var echoed: Set<CGKeyCode> = [], fog: [CGKeyCode: Double] = [:] // echoed：现在按着的这一下，自己的回声认出来了。fog：按着的时候来了一次说不准是谁的，什么时候来的，见 hazy
  private var raised: [CGKeyCode: Double] = [:], past: Set<CGKeyCode> = [] // raised：最近一次听到不带暗号的松手，哪怕当成了自己的也记。past：刚认出来是他的那次按下，他早就松手了，见 bygone
  private func owe(_ c: CGKeyCode, _ down: Bool) { let k = Beat(c: c, down: down), n = clock(); owed[k, default: []].append(n); pending[k, default: []].append(n); fog[c] = nil; if down { echoed.remove(c) } }
  func mine(_ c: CGKeyCode, _ down: Bool, tagged: Bool, _ now: Double = mono(), other: Bool = false, own: Bool = false, born: Double? = nil) -> Bool { if !down, !tagged, !own { lock.withLock { raised[c] = now } }; if other { return false }; return lock.withLock { let k = Beat(c: c, down: down); func back() { if var p = pending[k] { p.removeFirst(); pending[k] = p.isEmpty ? nil : p } }; var q = (owed[k] ?? []).filter { now - $0 < 250 }, s = (lent[k] ?? []).filter { now - $0 < 250 }; defer { owed[k] = q.isEmpty ? nil : q; lent[k] = s.isEmpty ? nil : s }
    if !down, tagged || own, var f = freed[c], !f.isEmpty { f.removeFirst(); freed[c] = f } // 自己那一下松开回来了
    if down, tagged || own { echoed.insert(c); if let f = fog.removeValue(forKey: c), raised[c] ?? -1e18 <= f { Fingers.note(c, true, now) } } // 自己的回声到了：刚才说不准的那一次就是他的。那以后又听到过松手，就不算他还按着
    if tagged || own { taught.insert(Self.kind(c).rawValue); if let x = s.first { s.removeFirst(); if down { if x <= lastUp[c] ?? -1e18 { belated(c) }; if raised[c] ?? -1e18 > x { past.insert(c) } }; return false }; if !q.isEmpty { q.removeFirst() }; back(); return true } // 换回来的那次是他早先按的：听到它以后我们又松过，那一下多半也松了他手里的
    if q.isEmpty || taught.contains(Self.kind(c).rawValue) || born.map({ $0 < q[0] - 1 }) ?? false { return false }; q.removeFirst(); s.append(now); back(); return true } } // 四分之一秒还没听回来的不等了：那是漏听，不能拿它去顶他的下一次
  // 刚认出来是他按下的那一次，其实他早就松手了（他快点了一下，松手比我们自己的回声先听到）：算他动过，不算他还按着。记成按着的话，我们自己那一下就交给了他，再也没人松
  func bygone(_ c: CGKeyCode) -> Bool { lock.withLock { past.remove(c) != nil } }
  // 默认的事件源会在发完事件后的 0.25 秒里压住真鼠标真键盘，他正好在动就会丢几下，也听不出来他动了：写明不许压。文档这么说，真机上还没验收
  private let src: CGEventSource? = { let s = CGEventSource(stateID: .combinedSessionState); s?.localEventsSuppressionInterval = 0; s?.userData = Safety.tag
    for k in [CGEventSuppressionState.eventSuppressionStateSuppressionInterval, .eventSuppressionStateRemoteMouseDrag] { s?.setLocalEventsFilterDuringSuppressionState([.permitLocalMouseEvents, .permitLocalKeyboardEvents, .permitSystemDefinedEvents], state: k) }; return s }()
  var gentle: Bool { guard let src else { return false }; return src.localEventsSuppressionInterval == 0 && [CGEventSuppressionState.eventSuppressionStateSuppressionInterval, .eventSuppressionStateRemoteMouseDrag].allSatisfy { src.getLocalEventsFilterDuringSuppressionState($0).isSuperset(of: [.permitLocalMouseEvents, .permitLocalKeyboardEvents]) } }
  // 光标不在自己最近放过的任何位置上 = 有人动了鼠标。不依赖事件监听，事件被系统合并也漏不掉
  func begin() { lock.withLock { trail = [] } }
  // 开门：只认安全闸发的通行证，开门前再核对一次目标没变。门没开，任何按下、移动、滚动都发不出去；松开永远可以
  private var go = false
  // 他没在说话。每一下按下、移动、滚动发出前，在这把锁里问；松开不问
  private var clear: () -> Bool = { true }; func heed(_ f: @escaping () -> Bool) { lock.withLock { clear = f } }
  // 他开口的时候，拖着的东西正停在别的 App 上：只许再拖一下、只许到这一点，好松在自己的窗口里。开一次门只有一回，用掉就没有了；门关了照样发不出去
  private var last1: CGPoint?, spent = false
  func lastly(_ p: CGPoint) { lock.withLock { last1 = spent ? nil : p } }
  private func spend(_ t: CGEventType, _ p: CGPoint) -> Bool { guard t == .leftMouseDragged, left != nil, last1 == p else { return false }; last1 = nil; spent = true; return true }
  // 核对要读界面，对方卡住时能拖几秒；这几秒里喊的停以前会被“开门”盖掉，照样点下去
  func open(_ p: Pass) throws { if !dry { try Real.check() }; _ = Self.nets; let n = lock.withLock { closed }; try p.check(); note("="); try lock.withLock { if n != closed || shut { throw CancellationError() }; trail = []; drop = nil; said = nil; pending = [:]; witness?.sync(); clear = { true }; last1 = nil; spent = false; go = true } }
  #if TESTING
  var peeked: (() -> Void)? // 自检用：正要看门开没开的那一刻叫一声
  #endif
  var ready: Bool {
    #if TESTING
    peeked?()
    #endif
    return lock.withLock { go && !shut } }
  func foreign() -> Bool { let t = lock.withLock { trail }; guard t.count > 1, let l = cursor() else { return false }; return !t.contains { Self.near($0, l) } }
  static func near(_ a: CGPoint, _ b: CGPoint) -> Bool { abs(a.x - b.x) + abs(a.y - b.y) < 4 } // 和监听那边一样：不到 4 个点当成桌子震了一下
  // 放过去以后等光标真的到那儿，最多等五分之一秒。读不出光标在哪就不等
  func landed(_ p: CGPoint, within ms: Double = 200) -> Bool { let t = mono(); while true { guard let c = cursor() else { return true }; if Self.near(c, p) { return true }; if mono() - t > ms { return false }; usleep(4000) } }
  func lost(_ p: CGPoint) { lock.withLock { trail = [p, p] } } // 没到：从现在起，不在 p 就算有人在动
  var moved: Bool { lock.withLock { !trail.isEmpty } } // 这次开门以后挪没挪过光标
  var dropped: CGPoint? { lock.withLock { drop } } // 最近一次替自己松开鼠标是在哪儿
  // —— 同一个键他也按着怎么办 —— 系统那张表分不出是谁按的，所以宁可停手也不猜。按下前已经按着的，不按；抬手前他也按上了的，不松、交给他；松了才发现说不准的，停手并写明
  // held：要按的那个已经按着，不是我们按的。his：按到一半他也按上了同一个。unclear：松是松了，可监听没跟上，说不准是不是连他手里的也松了
  enum Refusal: Equatable { case held(CGKeyCode), his(CGKeyCode), unclear(CGKeyCode); var key: CGKeyCode { switch self { case .held(let c), .his(let c), .unclear(let c): return c } } }
  private var said: Refusal?, freed: [CGKeyCode: [Double]] = [:], lastUp: [CGKeyCode: Double] = [:], maybe: [String] = [], aired: [CGKeyCode: Double] = [:] // freed：我们发出去、还没听回来的那几次松开。lastUp：最近一次发它的松开。maybe：那一下说不定连他手里的也松掉了。aired：已经报过的是哪一次松开
  private func free(_ c: CGKeyCode) { let n = clock(); freed[c] = (freed[c] ?? []).filter { n - $0 < 2000 } + [n]; lastUp[c] = n }
  func refusal() -> Refusal? { lock.withLock { let r = said; said = nil; return r } } // 刚才那一下为什么没成，问过就清。绝不在这把锁里去叫 Reins：它那边是先锁自己再来松手的
  func unsure(also x: [String] = []) -> [String] { lock.withLock { let r = maybe + x.filter { !maybe.contains($0) }; maybe = []; for (c, t) in lastUp where r.contains(Self.name(c)) { aired[c] = t }; return r } } // 上次报过以后，哪些松开可能也松掉了他手里的。also：听不见的时候松开的，不管听出来什么，也一起报
  var doubts: [String] { lock.withLock { maybe } }
  var witness: Witness? // 旁证：系统自己数的按下次数。监听开成了才接上，它自己证明对得上才算数，不算数就和没有一样。自检里不开监听，所以没有，只喂假的
  func attach(_ make: () -> Witness) { lock.withLock { if let w = witness { w.sync() } else { witness = make() } } } // 断了重开也走这里：只重新对底数
  private func suspect(_ c: CGKeyCode) { let n = Self.name(c); if !maybe.contains(n) { maybe.append(n) } }
  private func belated(_ c: CGKeyCode) { if aired[c] == nil || aired[c] != lastUp[c] { suspect(c) } } // 松开以后才听出来的。那一次松开已经报过了，就不再报第二遍，不然会算到下一批头上
  // 自己从什么时候起按着它。只算走全局的：发给单个进程的不进那张表，也碰不到他手里的
  private func when(_ c: CGKeyCode) -> Double? { c == Fingers.left ? left : c == Fingers.right ? right : keys[c].flatMap { $0.to == 0 ? $0.t : nil } }
  // 系统数到的比听到的多，又不是自己那几下还没听回来：有一下没听到，多半是他的。旁证还信不过的时候永远答不是
  private func strange(_ c: CGKeyCode) -> Bool { guard let w = witness else { return false }; let k = Self.kind(c), n = clock()
    return w.missing(k) > pending.reduce(0) { $0 + (Self.kind($1.key.c) == k && ($1.key.down || k == .flagsChanged) ? $1.value.filter { n - $0 < 250 }.count : 0) } }
  // 双击的第二下：自己刚松过同一个，系统那张表可能还没改过来，等它一会儿（最多 60 毫秒），别把自己刚松的当成他按着的。看的是什么时候松的，不看回声：回声可能比那张表还快
  private func settle(_ c: CGKeyCode, early: Bool = false) { if lock.withLock({ defer { waited = nil }; return waited.map { $0.c == c && $0.t >= lastUp[c] ?? -1e18 && clock() - $0.t < 1000 } ?? false }) { return }
    for _ in 0..<30 { if lock.withLock({ !go && !early || shut || when(c) != nil || clock() - (lastUp[c] ?? -1e9) > 250 || !isDown(c) }) { return }; nap() } }
  private var waited: (c: CGKeyCode, t: Double)?
  // 认窗口之前先叫它：该等的先等完，认完就直接按，不再等
  func settled(_ c: CGKeyCode) { settle(c, early: true); lock.withLock { waited = (c, clock()) } }
  private func blocked(_ c: CGKeyCode) -> Bool { guard go, !shut, when(c) == nil, isDown(c) else { return false }; said = .held(c); return true }
  // 我们正按着它的时候，来了一次说不准是谁的：没暗号的连发（again），或者自己那一下的回声还没认出来时、写着别的程序的按下。可能是他，也可能就是我们那一下被系统续了一下、转了一手。
  // 不记成他按着（万一是我们的，就没人松了），只记下说不准：抬手时照松、停下、写明。连发不看自己的回声到没到：系统会不会给程序按住的键续连发、带不带暗号，都没有查清。代价是真是他的那种也会被松掉，所以一定写明
  func hazy(_ c: CGKeyCode, again: Bool = false) -> Bool { lock.withLock { guard when(c) != nil, again || !echoed.contains(c) else { return false }; fog[c] = clock(); return true } }
  // 抬手之前先等监听跟上，最多 150 毫秒。没有旁证、旁证还信不过，就没法比，当作跟上了；已经知道他也按着，也不用等。等满了还差着的告诉旁证一声：老是这样，就是它自己数错了
  private func caught(_ c: CGKeyCode) -> Bool { func ok() -> Bool { lock.withLock { when(c).map { Fingers.has(c, after: $0) } ?? true || !strange(c) && fog[c] == nil } }; let w = witness, k = Self.kind(c); if lock.withLock({ when(c) == nil }) { return true }
    for _ in 0..<75 { if ok() { w?.fine(k); return true }; nap() }; if ok() { w?.fine(k); return true }; if lock.withLock({ strange(c) }) { w?.hung(k) }; return false }
  private func given(_ c: CGKeyCode) -> Bool { guard let t = when(c), Fingers.has(c, after: t) else { return false }; if c == Fingers.left { left = nil } else if c == Fingers.right { right = nil } else { keys[c] = nil }
    passed.insert(c); note("^" + Self.wire(c)); gone.append(Self.name(c) + " left to the owner"); said = .his(c); return true }
  private static func wire(_ c: CGKeyCode) -> String { c == Fingers.left ? "L" : c == Fingers.right ? "R" : "K\(c)" } // 和守护说话时怎么叫它
  private func done(_ c: CGKeyCode) { passed.remove(c); if when(c) == nil { note("-" + Self.wire(c)) } } // 交给他的那一个收尾了，守护那边也划掉。自己又按上的不说：守护那边已经重新记成自己按着的
  private func vague(_ c: CGKeyCode) -> Bool { suspect(c); said = .unclear(c); return false } // 已经松出去了，收不回来：记下来、停手。数先不重对：同一刻还按着的别的键，松的时候也说不准
  // 我们那一下松开还没听回来，先听到他按了同一个：事件是按先后来的，所以他按在我们松开之前，那一下多半把他手里的也松掉了。补不回来，只能事后写明。
  // 事件写着自己的时间、又明明在我们松开之后的，不算。连发（again）只说明他一直按着，不知道从什么时候起，松开以后一秒内听到的都写上
  func late(_ c: CGKeyCode, _ now: Double, born: Double?, again: Bool = false) { lock.withLock { if again ? now - (lastUp[c] ?? -1e9) < 1000 : (freed[c] ?? []).contains(where: { f in now - f < 2000 && (born.map { $0 < f + 1 } ?? (now - f < 250)) }) { belated(c) } } }
  // 交给他以后跟到底：他松手了，过一会儿系统那张表还显示按着、又没有人按着，那就是我们那一下没人松，补松一次。听不到他松手就不补：分不清的时候不去动他手里的
  // known：记没记着他按着。没记着却听到他抬手，就是他按下那一次漏听了：几秒内我们刚松过同一个的话，那一下多半也松了他手里的
  func lifted(_ c: CGKeyCode, _ now: Double, known: Bool) { if lock.withLock({ if !known, now - (lastUp[c] ?? -1e9) < 5000 { belated(c) }; return passed.contains(c) }) { later(40) { [weak self] in self?.mend(c, 3) } } }
  private func mend(_ c: CGKeyCode, _ tries: Int) { let again = lock.withLock { () -> Bool in guard passed.contains(c), !Fingers.has(c, after: -1e18) else { return false } // 他又按上了：先不补，接着跟，等他再松手
      guard when(c) == nil, isDown(c) else { done(c); return false } // 已经松了、自己又按着：不用补，也不用再跟
      let odd = strange(c); if odd, tries > 1 { return true } // 有一下没听到，可能正是他又按上了：再等等
      passed.remove(c); if c == Fingers.left || c == Fingers.right { let r = c == Fingers.right; if r { right = clock() } else { left = clock() }; point(r ? .rightMouseUp : .leftMouseUp, cursor() ?? at) } else { keys[c] = (0, clock()); press(c, false, Fingers.flags()) }
      gone.append(Self.name(c) + " after the owner let go"); if odd { suspect(c) }; return false }
    if again { later(40) { [weak self] in self?.mend(c, tries - 1) } } }
  // 监听断过：断的那一会儿漏了什么不知道，从头学、从头数。旁证只重新对底数：断的是监听，不是它数错了。刚松过、还没听回来的，也说不准是不是松了他手里的
  func unlearn() { lock.withLock { let n = clock(); for (c, f) in freed where n - (f.last ?? -1e9) < 1000 { belated(c) }; freed = [:]; taught = []; witness?.sync() } }
  // 读“可能松了他的”（unsure）之前，先等自己最后那几下松开听回来：排在它们前头的他的按下，到那时才听得到。最多 50 毫秒；没有松开过、已经听回来了，不等
  func heardOut() { if dry && !echoes { return }; for _ in 0..<25 { if lock.withLock({ let n = clock(); return !owed.contains { !$0.key.down && $0.value.contains { n - $0 < 250 } } }) { return }; nap() } }
  private static func after(_ ms: Double, _ f: @escaping () -> Void) { DispatchQueue.global(qos: .userInteractive).asyncAfter(deadline: .now() + ms / 1000, execute: f) }
  #if TESTING
  var clock: () -> Double = { mono() }, nap: () -> Void = { usleep(2000) }, later: (Double, @escaping () -> Void) -> Void = Input.after // 自检换成假时钟，不真等
  func fresh(taught keep: Bool = false) { lock.withLock { keys = [:]; passed = []; left = nil; right = nil; shut = false; at = .zero; since = 0; trail = []; upAt = -1e9; gone = []; drop = nil; owed = [:]; lent = [:]; go = false; said = nil; freed = [:]; lastUp = [:]; maybe = []; aired = [:]; pending = [:]; echoed = []; fog = [:]; raised = [:]; past = []; waited = nil; if !keep { taught = [] } } } // 自检用：几万次模拟共用一个，每次从头来
  var learned: Bool { lock.withLock { !taught.isEmpty } }
  var echoes = false // 自检的假接收端没有回声，heardOut 默认不等；要看它的自检自己打开
  #else
  private let clock: () -> Double = { mono() }, nap: () -> Void = { usleep(2000) }, later: (Double, @escaping () -> Void) -> Void = Input.after
  private let echoes = true
  #endif
  func tally() -> [String] { lock.withLock { let r = gone; gone = []; return r } } // 上次问过以后，除了正常抬手以外替自己松开过什么
  #if TESTING
  var sink: ((CGEvent, pid_t) -> Void)? // 自检用：事件交给它，不真发，也不惊动守护
  private var dry: Bool { sink != nil }
  #else
  private let dry = false
  #endif
  private func send(_ e: CGEvent?, _ pid: pid_t = 0) { e?.setIntegerValueField(.eventSourceUserData, value: Safety.tag)
    #if TESTING
    if let sink { if let e { sink(e, pid) }; return }
    if !Real.ok { Real.drop(); return } // 门已经不让开了，这里再拦一道：测试版漏掉哪条路都发不出去。发不出去也要记一笔，不悄悄丢掉：说明有条路绕过了假接收端
    #endif
    if pid == 0 { e?.post(tap: .cghidEventTap) } else { e?.postToPid(pid) } }
  // 告诉守护按下、松开了什么。"=" 是开门的时候：先把它起好，免得第一次按下才起，正好夹在认完窗口和真按下之间
  private func note(_ s: String) {
    #if TESTING
    told?(s)
    #endif
    if !dry { if s == "=" { Guard.ready() } else { Guard.note(s) } } }
  #if TESTING
  var told: ((String) -> Void)? // 自检用：本来要告诉守护的，抄一份给它
  #endif
  var last: CGPoint { lock.withLock { at } }
  var held: Bool { lock.withLock { left != nil || right != nil || !keys.isEmpty } }
  // 说给 Claude 听的：按着什么、按了多久
  var grip: [[String: Any]] { lock.withLock { let n = clock(); return ([(Fingers.left, left), (Fingers.right, right)].compactMap { c, t in t.map { (c, $0) } } + keys.sorted { $0.key < $1.key }.map { ($0.key, $0.value.t) }).map { ["what": Self.name($0.0), "heldMs": Int(n - $0.1)] } } }
  // 自己这一刻按着什么；哪些因为他也按上了、已经交给他。他松手了就划掉，监听漏听了就看系统那张表
  var holding: [String] { lock.withLock { (left == nil ? [] : [Self.name(Fingers.left)]) + (right == nil ? [] : [Self.name(Fingers.right)]) + keys.keys.sorted().map(Self.name) } }
  var leftToOwner: [String] { lock.withLock { passed.filter { !isDown($0) }.sorted().forEach { done($0) }; return passed.filter { Fingers.has($0, after: -1e18) }.sorted().map(Self.name) } }
  // 登记、告诉守护、真按，在同一把锁里一口气做完：别的线程来松键时，要么都没发生，要么都发生了。
  // 按下先告诉守护再真按，松开先真松再告诉：任何一刻被强杀，守护那边都不会漏
  // 返回发没发出去：门已经关了、或者根本没按着，就是没发
  // 按下、松开各多问一句“他是不是也按着”；为什么没成，用 refusal() 问。统一松手（letGo）不走这里：接管跑在监听线程上，得当场松，等不得
  @discardableResult func mouse(_ t: CGEventType, _ p: CGPoint, clicks: Int = 1, flags: CGEventFlags = []) -> Bool { let c = t == .rightMouseDown || t == .rightMouseUp ? Fingers.right : Fingers.left
    switch t { case .leftMouseDown, .rightMouseDown: settle(c); return lock.withLock { !blocked(c) && point(t, p, clicks, flags) }
    case .leftMouseUp, .rightMouseUp: let ok = caught(c); return lock.withLock { !given(c) && point(t, p, clicks, flags) && (ok || vague(c)) }
    default: return lock.withLock { point(t, p, clicks, flags) } } }
  @discardableResult private func point(_ t: CGEventType, _ p: CGPoint, _ clicks: Int = 1, _ flags: CGEventFlags = []) -> Bool {
    let r = t == .rightMouseDown || t == .rightMouseUp, down = t == .leftMouseDown || t == .rightMouseDown, up = t == .leftMouseUp || t == .rightMouseUp; if up ? (r ? right : left) == nil : shut || !go || !(clear() || spend(t, p)) { return false } // 没按着就不发松开：人接管后自己正按着鼠标，多发一下会把他手里的松掉
    if down || up { let n = clock(); if r { right = down ? n : nil } else { left = down ? n : nil }; owe(r ? Fingers.right : Fingers.left, down); if up { upAt = n; free(r ? Fingers.right : Fingers.left) } else { since = n; note(r ? "+R" : "+L") } }; at = p; trail.append(p); if trail.count > 24 { trail.removeFirst() }
    let e = CGEvent(mouseEventSource: src, mouseType: t, mouseCursorPosition: p, mouseButton: r ? .right : .left); e?.setIntegerValueField(.mouseEventClickState, value: Int64(clicks)); e?.flags = flags // 没说要按着什么就清空： 人正好按着 ⌘ 或 ⇧ 时，不能把点击变成别的意思
    send(e); if up { note(r ? "-R" : "-L") }; return true }
  // to 不是 0：只发给那一个进程，不进全局的键盘，所以不用惊动守护；但一样登记，一样会被统一松开
  @discardableResult func key(_ c: CGKeyCode, _ down: Bool, _ f: CGEventFlags = [], to pid: pid_t = 0) -> Bool { if down { if pid == 0 { settle(c) }; return lock.withLock { !(pid == 0 && blocked(c)) && press(c, true, f, [], pid) } }
    let ok = caught(c); return lock.withLock { !given(c) && press(c, false, f) && (ok || vague(c)) } }
  @discardableResult private func press(_ c: CGKeyCode, _ down: Bool, _ f: CGEventFlags = [], _ u: [UInt16] = [], _ pid: pid_t = 0) -> Bool { if down ? shut || !go || !clear() : keys[c] == nil { return false }; let to = down ? pid : keys[c]?.to ?? 0
    if down { since = clock(); keys[c] = (to, since); if to == 0 { note("+K\(c)") } } else { keys[c] = nil; if to == 0 { free(c) } }; if to == 0 { owe(c, down) }
    let e = CGEvent(keyboardEventSource: src, virtualKey: c, keyDown: down); if !u.isEmpty { e?.keyboardSetUnicodeString(stringLength: u.count, unicodeString: u) }; e?.flags = f; send(e, to); if !down, to == 0 { note("-K\(c)") }; return true }
  func holds(_ c: CGKeyCode) -> Bool { lock.withLock { keys[c]?.to == 0 } }
  var button: Bool { lock.withLock { left != nil || right != nil } }
  // 自己正按着鼠标，或者刚松开不到四分之一秒：这时他光是挪鼠标，系统也会报成“拖动”。他自己也按着按钮，那就是真的在拖
  func dragging(_ now: Double = mono()) -> Bool { lock.withLock { left != nil || right != nil || abs(now - upAt) < 250 } && !Fingers.has(Fingers.left, after: -1e18) && !Fingers.has(Fingers.right, after: -1e18) }
  // 收尾：先全松开，再把光标放回他原来的地方。他动过、此刻听不见他、自己没挪过光标，都不放
  func leave(_ was: CGPoint?, back ok: Bool) { let f = foreign(); lock.withLock { let b = ok && !f && go && !trail.isEmpty; _ = letGo(); if b, let was { point(.mouseMoved, was) }; go = false; closed += 1 } }
  // 滚轮事件自带位置：刚挪过光标时系统记的还是旧位置，要写明滚在哪儿
  @discardableResult func wheel(_ dy: Int32, _ dx: Int32 = 0) -> Bool { lock.withLock { if shut || !go || !clear() { return false }; let e = CGEvent(scrollWheelEvent2Source: src, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0); if let p = trail.last { e?.location = p }; e?.flags = []; send(e); return true } }
  // 逐字输入借用键码 0，也是一次真按下：2026-12-22 上午就是它没登记，断线时卡住过
  @discardableResult func unicode(_ s: String, to pid: pid_t = 0) -> Bool { let u = Array(s.utf16); return lock.withLock { if !press(0, true, [], u, pid) { return false }; if Self.linger > 0 { usleep(Self.linger) }; return press(0, false, [], u) } }
  static var linger: UInt32 = 0 // 只在测试版里会变：每个字多按一会儿，“正按着就断线”才次次都撞得上
  @discardableResult func releaseAll() -> [String] { lock.withLock { go = false; closed += 1; return letGo() } }
  // 只松自己按着的。没有别人也按着的当场松。
  // 他在我们之后也按上了同一个键或同一个鼠标按钮，就交给他去松：替他松掉，他正按着的 ⌘ 会失灵、正拖着的东西会掉。真机上（2026-12-23）他松手并不会把我们按的那一下也松掉，系统会一直当它按着，所以要跟到底：本体还在就由 lifted 补松，本体没了由守护补
  private func letGo() -> [String] { let k = keys, here = left != nil || right != nil ? cursor() ?? at : at; var out: [String] = [] // 在光标现在的地方松，不把鼠标从人手里拽回去
    func pass(_ c: CGKeyCode) { passed.insert(c); note("^" + Self.wire(c)); out.append(Self.name(c) + " left to the owner") }
    func doubt(_ c: CGKeyCode) { if strange(c) || fog[c] != nil { suspect(c) } } // 这里不能等，说不准的只记下来
    if let t = left { if Fingers.has(Fingers.left, after: t) { left = nil; pass(Fingers.left) } else { doubt(Fingers.left); point(.leftMouseUp, here); out.append(Self.name(Fingers.left)) } }
    if let t = right { if Fingers.has(Fingers.right, after: t) { right = nil; pass(Fingers.right) } else { doubt(Fingers.right); point(.rightMouseUp, here); out.append(Self.name(Fingers.right)) } }
    for (c, h) in k.sorted(by: { $0.key < $1.key }) { if h.to == 0, Fingers.has(c, after: h.t) { keys[c] = nil; pass(c) } else { if h.to == 0 { doubt(c) }; press(c, false, Fingers.flags { $0 != c && Fingers.has($0, after: -1e18) }); out.append(Self.name(c)) } }
    if !out.isEmpty { gone += out; if out.contains(where: { $0.hasSuffix("Button") }) { drop = here } }; return out }
  // 退出前用这个：光松开不够，别的线程可能正要按下一个键，所以从此不再按任何东西
  func quit() { lock.withLock { shut = true; _ = letGo() } }
  // 看门狗：按住超过 10 秒一定松开。连同“正常退出时先松开”一起，第一次开门时自己装上，小窗和 CC 接口都漏不掉；不走主线程，界面卡住也照样松
  private static var timer: DispatchSourceTimer?
  private static let nets: Void = { atexit { Input.shared.quit() }; let t = DispatchSource.makeTimerSource(queue: .global(qos: .userInteractive)); t.schedule(deadline: .now() + 1, repeating: 1); t.setEventHandler { Input.shared.tooLong() }; t.resume(); timer = t }()
  func watchdog() { _ = Self.nets }
  func tooLong(_ now: Double = mono()) { lock.withLock { if left != nil || right != nil || !keys.isEmpty, now - since > 10_000 { go = false; closed += 1; _ = letGo() } } }
}

// 崩溃松键：同一个程序带 --guard 另起一个小进程，从管道收“按下 / 松开”。本体一死（强杀、崩溃）管道就断，它把还按着的松开再退出。
// 交给他的（^）不能当场松：等听到他松手，系统那张表还显示按着，才补松一次。听不到他松手就不动，最多等十分钟。
enum Guard {
  private static let lock = NSLock(); private static var fd: Int32 = -1, held: [String] = [], all: Set<pid_t> = []
  static var pids: Set<pid_t> { lock.withLock { all } } // 起过的守护都算自己人：换下来的旧守护也可能正在补松
  static func apply(_ s: String, _ h: inout [String]) { let k = String(s.dropFirst()); guard k == "L" || k == "R" || (k.hasPrefix("K") && UInt16(k.dropFirst()) != nil) else { return }
    let to = s.hasPrefix("+") ? k : s.hasPrefix("^") ? "^" + k : ""; guard !to.isEmpty || s.hasPrefix("-") else { return }
    if !to.isEmpty, h.contains(to) { return }; h.removeAll { $0 == k || $0 == "^" + k }; if !to.isEmpty { h.append(to) } } // 一个键只记一处：自己按着的，或者交给他的（前面带 ^）
  static func ready() { lock.withLock { if fd < 0 { start() } } } // 开门时先起好
  // 还没起就现起；守护自己没了就换一个，并把还按着的重新登记
  static func note(_ s: String) { lock.withLock { apply(s, &held); if fd >= 0, put(s) { return }; if held.isEmpty { return }; start(); for k in held { _ = put(k.hasPrefix("^") ? k : "+" + k) } } }
  private static func put(_ s: String) -> Bool { let b = Array((s + "\n").utf8); return fd >= 0 && write(fd, b, b.count) == b.count }
  private static func start() { if fd >= 0 { close(fd); fd = -1 }; var p: [Int32] = [0, 0]; guard let exe = Bundle.main.executableURL, pipe(&p) == 0 else { return }
    for x in p { _ = fcntl(x, F_SETFD, FD_CLOEXEC) } // 写端不能被别的子进程带走，否则本体死了管道也不断
    _ = fcntl(p[1], F_SETNOSIGPIPE, 1); _ = fcntl(p[1], F_SETFL, O_NONBLOCK)
    let k = Process(); k.executableURL = exe; k.arguments = ["--mcp", "--guard"]; k.standardInput = FileHandle(fileDescriptor: p[0], closeOnDealloc: false); k.standardOutput = FileHandle.nullDevice; k.standardError = FileHandle.nullDevice
    do { try k.run(); fd = p[1]; all.insert(k.processIdentifier); _ = put("=\(Safety.tag)") } catch { close(p[1]) }; close(p[0]) } // 暗号走管道，不放在命令行参数里：那里谁都看得见
  #if TESTING
  static func learn(_ t: Int64) { ear.withLock { sign = t; heard = [:] } } // 自检用：换个暗号，从头听
  static func adopt(_ p: pid_t) { lock.withLock { _ = all.insert(p) } } // 自检用：假装这个进程是起过的守护
  static func cut() { lock.withLock { if fd >= 0 { close(fd); fd = -1 }; held = [] } } // 自检用：管道断掉，等于本体突然死了
  #endif
  static func run() -> Never { setsid(); var h: [String] = [], tag: Int64 = 0; while let l = readLine() { if l.hasPrefix("="), let t = Int64(l.dropFirst()) { tag = t; ear.withLock { sign = t } } else { hint(l); apply(l, &h); listen(!h.isEmpty) } } // setsid：连整组一起杀的时候它还在
    let s = split(h, his); if !s.own.isEmpty { up(s.own, tag, force: true); usleep(120_000); up(s.own.filter { his[$0]?.down != true }, tag, force: false) } // 第二遍：防第一遍赶在系统处理“按下”之前。这一会儿里他自己按上的不动
    follow(s.given, tag); exit(0) }
  // —— 交给他的，跟到底 ——
  // 只在本体按着什么、或者有交给他还没收尾的时候才听；只在内存里记哪个键、按下还是松开，不写到任何地方
  typealias Ear = [String: (down: Bool, t: Double)]
  private static let ear = NSLock(); private static var heard: Ear = [:], port: CFMachPort?, on = false, sign: Int64 = 0
  static var his: Ear { ear.withLock { heard } }
  static func got(_ t: CGEventType, _ e: CGEvent, _ now: Double = mono()) { let c = CGKeyCode(truncatingIfNeeded: e.getIntegerValueField(.keyboardEventKeycode)), k: String, down: Bool
    switch t {
    case .leftMouseDown, .leftMouseUp: k = "L"; down = t == .leftMouseDown
    case .rightMouseDown, .rightMouseUp: k = "R"; down = t == .rightMouseDown
    case .keyDown, .keyUp: k = "K\(c)"; down = t == .keyDown
    case .flagsChanged: k = "K\(c)"; down = Tap.pressed(c, e.flags)
    case .tapDisabledByTimeout, .tapDisabledByUserInput: ear.withLock { heard = [:]; if on, let port { CGEvent.tapEnable(tap: port, enable: true) } }; return // 断过：漏了什么不知道，从头听
    default: return }
    ear.withLock { if sign != 0, e.getIntegerValueField(.eventSourceUserData) == sign { return }; heard[k] = (down, now) } } // 带暗号的是我们自己发的。连发也算他按着：真机上他松手以后，系统不会替我们那一下续连发
  private static func listen(_ yes: Bool) { if yes == ear.withLock({ on }) { return }
    #if TESTING
    if getenv("DESKPILOT_GUARD_DRY") != nil || !Real.ok { return } // 自检和没有真输入许可的时候不开监听
    #endif
    ear.withLock { heard = [:]; on = yes; if let port { CGEvent.tapEnable(tap: port, enable: yes); return }; if !yes { return }
      guard Perm.ax || Perm.listen else { on = false; return }
      let kinds: [CGEventType] = [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .keyDown, .keyUp, .flagsChanged]
      guard let p = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: kinds.reduce(CGEventMask(0)) { $0 | (1 << CGEventMask($1.rawValue)) }, callback: { _, t, e, _ in Guard.got(t, e); return Unmanaged.passUnretained(e) }, userInfo: nil), let src = CFMachPortCreateRunLoopSource(nil, p, 0) else { on = false; return }
      port = p; Thread.detachNewThread { CFRunLoopAddSource(CFRunLoopGetCurrent(), src, .commonModes); CFRunLoopRun() } } }
  // 本体断的那一刻，哪些该松、哪些是他的。登记成自己的、可是听到他也按着：本体还没来得及交，也算交给他了
  static func split(_ h: [String], _ his: Ear) -> (own: [String], given: [String]) { (h.filter { !$0.hasPrefix("^") && his[$0]?.down != true }, h.filter { $0.hasPrefix("^") || his[$0]?.down == true }.map { $0.hasPrefix("^") ? String($0.dropFirst()) : $0 }) }
  // 交给他的里头，这一刻该补松哪几个、还要等哪几个。表里已经松了的不用管；没听到他松手的一直等；听到了也先等 40 毫秒，让系统把他那一下处理完
  static func due(_ g: [String], _ his: Ear, _ now: Double, _ isDown: (String) -> Bool) -> (up: [String], wait: [String]) { let left = g.filter(isDown), up = left.filter { k in his[k].map { !$0.down && now - $0.t >= 40 } ?? false }; return (up, left.filter { !up.contains($0) }) }
  private static func follow(_ list: [String], _ tag: Int64) { var g = list, tries: [String: Int] = [:], limit = 600_000.0, table = isDown
    #if TESTING
    if getenv("DESKPILOT_GUARD_DRY") != nil { limit = 500; table = { _ in true } }
    #endif
    let end = mono() + limit; while !g.isEmpty, mono() < end { let d = due(g, his, mono(), table); g = d.wait
      if !d.up.isEmpty { up(d.up, tag, force: true, after: true); let n = mono(); for k in d.up { tries[k, default: 0] += 1; if tries[k]! < 3 { g.append(k); ear.withLock { if heard[k]?.down == false { heard[k]!.t = n } } } } } // 补完过一会儿再看一眼，还显示按着就再补，最多三次
      usleep(10_000) }
    #if TESTING
    log("end")
    #endif
  }
  private static func isDown(_ k: String) -> Bool { let st = CGEventSourceStateID.combinedSessionState; return k == "L" ? CGEventSource.buttonState(st, button: .left) : k == "R" ? CGEventSource.buttonState(st, button: .right) : CGEventSource.keyState(st, key: CGKeyCode(k.dropFirst()) ?? 0) }
  private static func hint(_ l: String) {
    #if TESTING
    if l.hasPrefix("?") { let k = String(l.dropFirst(2)); ear.withLock { heard[k] = (l.hasPrefix("?+"), mono()) } } // 自检用：假装听到他按下（?+）、松开（?-）
    #endif
  }
  #if TESTING
  private static func log(_ s: String) { if let f = getenv("DESKPILOT_GUARD_DRY") { let d = open(String(cString: f) + ".later", O_WRONLY | O_CREAT | O_APPEND, 0o600), b = Array((s + "\n").utf8); if d >= 0 { _ = write(d, b, b.count); close(d) } } }
  #endif
  private static func up(_ h: [String], _ tag: Int64, force: Bool, after: Bool = false) {
    #if TESTING
    if let f = getenv("DESKPILOT_GUARD_DRY") { if after { log(h.joined(separator: " ")) } else if force { try? h.joined(separator: " ").write(toFile: String(cString: f), atomically: true, encoding: .utf8) }; return } // 自检用：该松哪些写进文件，不真发
    if !Real.ok { return }
    #endif
    let p = CGEvent(source: nil)?.location ?? .zero, st = CGEventSourceStateID.combinedSessionState, his = Fingers.flags { !h.contains("K\($0)") && CGEventSource.keyState(st, key: $0) } // 不是我们按的 ⌘⇧⌥⌃ 要照样写上，不然他手里的会失灵
    for k in h { let e: CGEvent?, r = k == "R", c = CGKeyCode(k.dropFirst()) ?? 0
      if k == "L" || r { if !force, !isDown(k) { continue }; e = CGEvent(mouseEventSource: nil, mouseType: r ? .rightMouseUp : .leftMouseUp, mouseCursorPosition: p, mouseButton: r ? .right : .left) }
      else { if !force, !isDown(k) { continue }; e = CGEvent(keyboardEventSource: nil, virtualKey: c, keyDown: false) }
      e?.flags = k.hasPrefix("K") ? his : []; e?.setIntegerValueField(.eventSourceUserData, value: tag); e?.post(tap: .cghidEventTap) } }
}

// 自己的状态放哪。只有测试版能换地方：正式版要是能换，等于给了绕过“已停止”的办法
enum Place { private(set) static var dir: URL = {
    #if TESTING
    let a = CommandLine.arguments; for k in ["--state-dir", "--tasks-dir"] { if let i = a.lastIndex(of: k), i + 1 < a.count { return URL(fileURLWithPath: a[i + 1]) } }
    #endif
    return Trace.dir.deletingLastPathComponent() }()
    #if TESTING
    static func use(_ u: URL) { dir = u; Latch.forget() } // 换了地方，那边按过几次停跟这边没关系。不忘掉的话，整套自检连着跑，前一组按过的停会让后一组第一批动作当成“别处刚按了停”退回来（12-24）
    #endif
  }
// “已停止”写在盘上：换个进程、重开接口都还是停着。只有真人点“继续”才删。
// 本进程自己也记一份：盘上那个文件被别的程序删了不算数，要在这个进程自己的小条上点“继续”。
// 不靠系统通知互相转告：那种通知谁都能发，一行脚本就能冒充他点了“继续”（12-22 第三次审查实测）
// 停过几次另记在一个只会变长的文件里：别的进程按的停、又点了继续，这边中间没被问到也查得出来
enum Latch { private static var path: String { Place.dir.appendingPathComponent("stopped").path }; private static var tape: String { Place.dir.appendingPathComponent("stops").path }; private static let l = NSLock(); private static var memory = false, seen: Int?
  private static var count: Int { var s = stat(); return stat(tape, &s) == 0 ? Int(s.st_size) : 0 }
  // 上次问过以后，别处有没有按过停
  static func news() -> Bool { let n = count; return l.withLock { defer { seen = n }; return seen.map { $0 != n } ?? false } }
  #if TESTING
  static var asked: (() -> Void)?
  static func forget() { l.withLock { seen = nil } }
  #endif
  static var on: Bool {
    #if TESTING
    asked?()
    #endif
    return l.withLock { memory } || access(path, F_OK) == 0 }
  static func set() { l.withLock { memory = true }; try? FileManager.default.createDirectory(at: Place.dir, withIntermediateDirectories: true); let f = open(path, O_CREAT | O_WRONLY | O_CLOEXEC, 0o600); if f >= 0 { Darwin.close(f) }; let t = open(tape, O_CREAT | O_WRONLY | O_APPEND | O_CLOEXEC, 0o600); if t >= 0 { _ = write(t, ".", 1); Darwin.close(t) }; let n = count; l.withLock { seen = n } }
  static func clear() { l.withLock { memory = false }; unlink(path) } }

// 全机同一时间只允许一个控制者（小窗、命令行、CC 接口之间互斥）。进程死了系统自动放锁。
// 锁文件里写着最近一次是谁、第几回动的手。看过以后别的控制者动过，旧编号、旧画面就不能再用
final class Turn { private var fd: Int32 = -1, known: String?, idle = false /* 拿到锁一看别人动过，什么都没做就要放回去：不盖章 */; private(set) var others = false
  private static let me = "\(getpid())-\(UInt32.random(in: 0 ... .max))"; private static var n = 0
  private static var path: String { (at ?? Trace.dir.deletingLastPathComponent()).appendingPathComponent("controller.lock").path }
  // 开始看的时候记下。交回：上次看过、动过以后，别的控制者动过没有
  @discardableResult func look() -> Bool { let was = known, now = (try? String(contentsOfFile: Self.path, encoding: .utf8)) ?? ""; defer { known = now; others = false }; return others || was.map { $0 != now } ?? false }
  private func stamp() { Self.n += 1; let s = "\(Self.me) \(Self.n)", b = Array(s.utf8); ftruncate(fd, 0); _ = pwrite(fd, b, b.count, 0); known = s }
  #if TESTING
  static var at: URL? // 自检时换个地方放锁，不去碰他真的那一把
  #else
  static let at: URL? = nil
  #endif
  // peek：别人动过的话只看一眼就放回去，不做事也不盖章。不然两边轮着来，被退回的那一趟又把对方的画面作废，谁都没动也一直互相退
  func take(peek: Bool = false) -> Bool { if Latch.on { return false }; if fd >= 0 { return true }; // 小窗、命令行、CC 接口动手前都要过这里
    let d = Self.at ?? Trace.dir.deletingLastPathComponent(); try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    let f = open(d.appendingPathComponent("controller.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600); guard f >= 0 else { return false }; if flock(f, LOCK_EX | LOCK_NB) != 0 { Darwin.close(f); return false }; fd = f
    if let known, known != ((try? String(contentsOfFile: Self.path, encoding: .utf8)) ?? "") { others = true }; idle = peek && others; if !idle { stamp() }; return true }
  // 没拿到是因为什么：锁死了还说“另一个控制者正在操作”，人会去找一个不存在的程序
  var why: String { Latch.on ? "已经按了停止，点“继续”以后再来。" : "另一个控制者（比如 Claude Code）正在操作，等它停下再来。" }
  func drop() { if fd >= 0 { if !idle { stamp() }; idle = false; flock(fd, LOCK_UN); Darwin.close(fd); fd = -1 } }
}

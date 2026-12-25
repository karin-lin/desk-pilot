// 分辨真人和自己：只听不拦。自己发的要两样都对上：暗号是这次启动抽的那个，发出它的进程是自己或自己的守护。只对上一样的，和真人、别的自动化工具一样，都算别人在用电脑。
// 不申请新权限：没有键盘监听权限时只听鼠标。
import AppKit

final class Tap {
  // scope 为空：只说明他在用（松开一个普通键、手指搭在触控板上），不打断什么。by 里只写哪一类、哪个进程，不写按了哪个键
  struct Seen { let kind: CGEventType; let key: Int; let from: Int64; let moved: Double; var scope: Scope? = .all, at: CGPoint? = nil, switches = false, plain = false // plain：大写锁定、fn 这类，不是 ⌘⇧⌥⌃。at：点、拖、滚在哪（敲键盘的、光挪鼠标的没有）。switches：可能是在切换 App（点了一下、按着 ⌘ 或 ⌃ 敲键、回车）
    var by: String { let n: [CGEventType: String] = [.mouseMoved: "mouse moved", .leftMouseDown: "mouse down", .rightMouseDown: "mouse down", .otherMouseDown: "mouse down", .leftMouseUp: "mouse up", .rightMouseUp: "mouse up", .otherMouseUp: "mouse up", .leftMouseDragged: "mouse dragged", .rightMouseDragged: "mouse dragged", .otherMouseDragged: "mouse dragged", .scrollWheel: "scroll", .keyDown: "key", .keyUp: "key", .flagsChanged: "modifier key"]
      return (plain ? "key" : n[kind] ?? "input \(kind.rawValue)") + (from == 0 ? "" : ", sent by another program (pid \(from))") } }
  private var port: CFMachPort?, sum = 0.0, at = 0.0, waiting = false; private let w = NSLock(), g = NSRecursiveLock() /* port 和 keyboard 有好几条线程在读写 */, f: (Seen) -> Void; private(set) var keyboard = false
  var reopened: () -> Void = {} // 监听后来才补开成功时叫一声
  var missed: (String) -> Void = { _ in } // 监听断过一下时叫一声：断的那一会儿他动没动，没人知道
  init(_ f: @escaping (Seen) -> Void) { self.f = f }
  deinit { if let p = port { CFMachPortInvalidate(p) } }
  func start() -> Bool { _ = Perm.secret; let ok = open(); if !keyboard || !ok { again() }; return ok }
  // 还听得见没有。系统嫌慢、睡一觉醒来都可能悄悄把监听停掉：停了当场重开，开不了就老实说看不见，不能以为没人在用就去动鼠标
  var alive: Bool { var cut = false; let ok: Bool = g.withLock { guard let p = port else { return open() }; if CFMachPortIsValid(p) { if CGEvent.tapIsEnabled(tap: p) { return true }; cut = true; CGEvent.tapEnable(tap: p, enable: true); if CGEvent.tapIsEnabled(tap: p) { return true } }; cut = true; return open() }
    if cut { missed("listening had stopped"); if !keyboard { again() } }; return ok }
  // 能不能分清是他还是我：监听活着、键盘也听得到、没有被“安全键盘输入”挡住
  var clear: Bool { alive && keyboard && !Perm.secret }
  #if TESTING
  func hurt(_ kill: Bool) { if let p = port { if kill { CFMachPortInvalidate(p) } else { CGEvent.tapEnable(tap: p, enable: false) } } } // 自检用：停掉它，或者整个弄坏
  #endif
  // 程序先开、授权后给的话，键盘监听当时没开成，连按两次 Esc 就一直没反应：每两秒看一眼，能开了自己重开
  private func again() { if w.withLock({ waiting }) { return }; w.withLock { waiting = true }; DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [weak self] in guard let self else { return }; self.w.withLock { self.waiting = false }; if Perm.ax || Perm.listen, self.open() { self.reopened() } else { self.again() } } }
  private func open() -> Bool { g.withLock { make() } }
  private func make() -> Bool {
    let keys = Perm.ax || Perm.listen
    let kinds: [CGEventType] = [.mouseMoved, .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp, .rightMouseDragged, .otherMouseDown, .otherMouseUp, .otherMouseDragged, .scrollWheel] + (keys ? [.keyDown, .keyUp, .flagsChanged] : [])
    let mask = kinds.reduce(CGEventMask(0)) { $0 | (1 << CGEventMask($1.rawValue)) }
    let new = CGEvent.tapCreate(tap: .cgSessionEventTap /* 系统说明：硬件的和远程控制的都从这一层进会话；只听硬件那层，屏幕共享来的听不见。两层都听的话一下 Esc 会数成两下 */, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: mask, callback: { _, t, e, me in
      let s = Unmanaged<Tap>.fromOpaque(me!).takeUnretainedValue(); if t == .tapDisabledByTimeout || t == .tapDisabledByUserInput { if let p = s.g.withLock({ s.port }) { CGEvent.tapEnable(tap: p, enable: true) }; s.missed("the system switched listening off for a moment") } else { s.got(t, e) }; return Unmanaged.passUnretained(e) }, userInfo: Unmanaged.passUnretained(self).toOpaque())
    guard let new, let src = CFMachPortCreateRunLoopSource(nil, new, 0) else { return false }
    let old = port; port = new; keyboard = keys; if let old { CFMachPortInvalidate(old) }
    Input.shared.attach { Witness { CGEventSource.counterForEventType(.combinedSessionState, eventType: $0) } } // 能听见了才有得比
    Thread.detachNewThread { CFRunLoopAddSource(CFRunLoopGetCurrent(), src, .commonModes); CGEvent.tapEnable(tap: new, enable: true); CFRunLoopRun() }; return true
  }
  private func got(_ t: CGEventType, _ e: CGEvent) { if let s = sift(t, e) { f(s) } }
  static func mine(_ e: CGEvent) -> Bool { let p = e.getIntegerValueField(.eventSourceUnixProcessID); return e.getIntegerValueField(.eventSourceUserData) == Safety.tag && (p == Int64(getpid()) || Guard.pids.contains(pid_t(truncatingIfNeeded: p))) }
  // 事件自己记的是什么时候的事，换算到我们的钟上。文档说单位是开机以来的纳秒，真机上没验过：没写、或者离现在超过两秒，就当不知道
  static var born: (CGEvent) -> Double? = { let t = $0.timestamp, age = (Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) - Double(t)) / 1e6; return t == 0 || age < 0 || age > 2000 ? nil : mono() - age }
  // 左右两个同名的键要分开看：松开左 ⌘ 时右 ⌘ 还按着，“⌘ 亮着”不等于左边这个还按着。真硬件的事件带着分左右的标记（IOLLEvent.h 的 NX_DEVICE…KEYMASK）；程序发的没有，才看总的
  private static let hops = [54, 55, 58, 61, 59, 62] // 左右 ⌘⌥⌃：按了可能是在切 App。⇧、大写锁定、fn 不是：⇧ 他切中英文天天按，正好这时后台有 App 自己跳到最前面，不能当成他切过去的
  private static let side: [CGKeyCode: (one: UInt64, both: UInt64)] = [59: (0x1, 0x2001), 62: (0x2000, 0x2001), 56: (0x2, 0x6), 60: (0x4, 0x6), 55: (0x8, 0x18), 54: (0x10, 0x18), 58: (0x20, 0x60), 61: (0x40, 0x60)]
  static func pressed(_ c: CGKeyCode, _ f: CGEventFlags) -> Bool { guard let m = Fingers.mods[c], let s = side[c] else { return false }; return f.rawValue & s.both != 0 ? f.rawValue & s.one != 0 : f.contains(m) }
  // 一个事件算不算他动了、算哪一类。返回空 = 自己发的、惯性、手抖，不理
  func sift(_ t: CGEventType, _ e: CGEvent, _ I: Input = .shared, now n: Double = mono()) -> Seen? {
    let me = Self.mine(e), pid = e.getIntegerValueField(.eventSourceUnixProcessID), from = me ? 0 : pid, own = pid != 0 && (pid == Int64(getpid()) || Guard.pids.contains(pid_t(truncatingIfNeeded: pid))), again = t == .keyDown && e.getIntegerValueField(.keyboardEventAutorepeat) != 0
    defer { if !again { I.witness?.heard(t, own: own) } } // 系统数次数时不数连发
    // 他按下、松开了一个键或鼠标按钮：先记账，再看是不是我们刚松过它、是不是我们交给他的那个
    func his(_ c: CGKeyCode, _ down: Bool) -> Bool { let b = me ? nil : Self.born(e); if I.mine(c, down, tagged: me, n, other: pid != 0 && !own, own: own, born: b) { return false }; if down, pid != 0, !own, I.hazy(c) { return true }
      let known = Fingers.has(c, after: -1e18); if !(down && I.bygone(c)) { Fingers.note(c, down, n) }; if down { I.late(c, n, born: b) } else { I.lifted(c, n, known: known) }; return true }
    func seen(_ s: Scope?, _ d: Double = 0, _ k: Int = -1) -> Seen { Seen(kind: t, key: k, from: from, moved: d, scope: s, at: [.mouseMoved, .keyDown, .keyUp, .flagsChanged].contains(t) ? nil : e.location, switches: t == .leftMouseDown || t == .leftMouseUp || t == .otherMouseDown || t == .keyDown && (!e.flags.intersection([.maskCommand, .maskControl]).isEmpty || k == 36 || k == 76)) }
    switch t {
    case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp: let c = t == .leftMouseDown || t == .leftMouseUp ? Fingers.left : Fingers.right, down = t == .leftMouseDown || t == .rightMouseDown
      return his(c, down) ? seen(.all) : nil
    case .scrollWheel: if me || e.getIntegerValueField(.scrollWheelEventMomentumPhase) != 0 { return nil } // 手已经离开触控板，是惯性在滚
      return seen([CGEventField.scrollWheelEventDeltaAxis1, .scrollWheelEventDeltaAxis2, .scrollWheelEventPointDeltaAxis1, .scrollWheelEventPointDeltaAxis2].allSatisfy { e.getIntegerValueField($0) == 0 } ? nil : .all) // 手指刚搭上触控板，还没滚
    case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged: if me { return nil }; if n - at > 200 { sum = 0 }; at = n
      sum += Double(abs(e.getIntegerValueField(.mouseEventDeltaX)) + abs(e.getIntegerValueField(.mouseEventDeltaY)))
      // 真硬件（进程号 0）累计动 4 个点才算，免得桌子震一下就停；别的程序发来的一律算。我们自己正按着按钮时，系统会把他挪鼠标报成“拖动”
      let d = from == 0 ? sum : 99; return d < 4 ? nil : seen(t == .mouseMoved || I.dragging(n) ? .pointer : .all, d)
    case .keyDown, .keyUp, .flagsChanged: let k = Int(e.getIntegerValueField(.keyboardEventKeycode)), c = CGKeyCode(truncatingIfNeeded: k)
      if again { if me || own { return nil }; if !Fingers.has(c, after: -1e18), !I.hazy(c, again: true) { Fingers.note(c, true, n); I.late(c, n, born: nil, again: true) }; return seen(.keyboard) } // 听到连发却没记着他按着：按下那一次漏听了，补上。我们自己正按着同一个的时候不补，只算说不准。 按着不放的连发，不算又按了一次：不报是哪个键，不然按住 Esc 不放会被当成连按两次
      let on = t == .flagsChanged ? Self.pressed(c, e.flags) : t == .keyDown; if !his(c, on) { return nil }
      if t != .keyUp { var s = seen(.keyboard, 0, t == .keyDown ? k : -1); if t == .flagsChanged { s.plain = Fingers.mods[c] == nil; s.switches = Self.hops.contains(k) }; return s }; return seen(nil, 0, -1) // 松开一个普通键不改变什么，只说明他手还在键盘上
    default: return me ? nil : seen(.all) } }
}
// 旁证：系统自己数着“按下”一共来过多少次（⌘⇧⌥⌃ 按下松开都数，连发不数），和监听听到的次数比一比，就知道有没有漏听、有没有还没处理到的。
// 真机上数得准不准、快不快、算不算我们自己发的，都没验过。所以不直接信，要它自己证明：四类各算各的，连着对上三次、里头至少一次是我们自己发的，才算数。
// 听到的比系统数的还多，就是它数得慢、或者有的不数：清零，底数挪到对齐，重新来。系统数的比听到的多，可能只是还没处理到：不加也不清。对不上它自己会关掉，关掉以后和没有旁证一样。
// 对上的那一下，等下一次别的按下或抬手来了再看一眼，还对得上才记上一次：听到以后才加一的那种，底数挪过以后每次听到时都“正好”，过后才露馅
final class Witness { private struct Book { var base: UInt32 = 0, got: UInt32 = 0, fit = 0, fresh = false, ours = false, own = false, duds = 0 } // fit：连着对上几次。fresh：刚对上，还没再看过。ours：刚才那一下是不是自己发的。own：对上的里头有没有自己发的。duds：连着几次等满了也没等来
  static let kinds: [CGEventType] = [.leftMouseDown, .rightMouseDown, .keyDown, .flagsChanged], ups: [CGEventType] = [.leftMouseUp, .rightMouseUp, .keyUp]
  private let l = NSLock(), count: (CGEventType) -> UInt32; private var books: [UInt32: Book] = [:]
  init(count: @escaping (CGEventType) -> UInt32) { self.count = count; align() }
  private func align() { for k in Self.kinds { var b = books[k.rawValue] ?? Book(); b.base = count(k); b.got = 0; b.fresh = false; books[k.rawValue] = b } }
  func sync() { l.withLock { align() } } // 开门时重新对底数，信不信得过不变
  // 抬手前等满 150 毫秒还差着一下，叫一声 hung；不用等、或者等到了，叫一声 fine。等满以后才补来的，heard 那里也会抹掉。连着三次都没补来，多半是系统从哪一刻起多数了：这一类从头证明，不然每点一下都白停
  func hung(_ t: CGEventType) { l.withLock { guard var b = books[t.rawValue] else { return }; b.duds += 1; if b.duds >= 3 { b.fit = 0; b.own = false; b.duds = 0 }; books[t.rawValue] = b } }
  func fine(_ t: CGEventType) { l.withLock { books[t.rawValue]?.duds = 0 } }
  // 听到一下。own：是不是我们自己发的。光标移动和滚动不拿来对：来得太密，也来得太快
  func heard(_ t: CGEventType, own: Bool = false) { guard Self.kinds.contains(t) || Self.ups.contains(t) else { return }; l.withLock {
    for k in Self.kinds where k != t { guard var b = books[k.rawValue], b.fresh else { continue }; b.fresh = false; if count(k) &- b.base == b.got { b.fit += 1; b.own = b.own || b.ours }; books[k.rawValue] = b }
    guard var b = books[t.rawValue] else { return }; b.got &+= 1; let n = count(t) &- b.base; b.fresh = n == b.got; b.ours = own; if b.fresh { b.duds = 0 }
    if n < b.got { b.fit = 0; b.own = false; b.base = b.base &- (b.got &- n) }; books[t.rawValue] = b } }
  private func proven(_ t: CGEventType) -> Bool { books[t.rawValue].map { $0.fit >= 3 && $0.own } ?? false }
  func trusts(_ t: CGEventType) -> Bool { l.withLock { proven(t) } }
  // 系统数到了、监听还没听到的有几下。还信不过就当没有
  func missing(_ t: CGEventType) -> Int { l.withLock { guard proven(t), let b = books[t.rawValue] else { return 0 }; return Int(Int32(bitPattern: count(t) &- b.base &- b.got)) } } }
// 一秒内连按两次 Esc（和 Skydive 帮助中心写的一样）。只在监听线程上判断，不经过主线程：界面卡住的时候才最需要它
final class Esc { private let l = NSLock(); private var last = -1e9, armed = false
  func arm(_ on: Bool) { l.withLock { armed = on } }
  func hit(_ now: Double = mono()) -> Bool { l.withLock { let yes = armed && now - last <= 1000; last = yes ? -1e9 : now; return yes } } }

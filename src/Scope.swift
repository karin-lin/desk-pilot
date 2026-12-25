// 接管：他一动，和他冲突的就让开。他动的是什么、打断谁、排着的哪些作废、做到了哪儿，都在这里说了算。
// 这里不发事件、不读界面，所以每一条规矩都能用模拟的“他动了”查一遍，不用真碰鼠标键盘。
import AppKit

// 他动的是什么：只挪鼠标 / 敲键盘 / 点、拖、滚
enum Scope: String { case pointer, keyboard, all
  // 挪鼠标只打断用鼠标的；敲键盘和点、拖、滚，鼠标键盘两样都打断。按元素编号在后台做的两样都不用，不从中间打断
  func hits(_ c: Channel) -> Bool { c == .pointer || (c == .keys && self != .pointer) }
  var said: String { switch self { case .pointer: return "你动了鼠标"; case .keyboard: return "你敲了键盘"; case .all: return "你点了、拖了或滚了" } } }
// 自己这一步用的是什么
enum Channel: String { case none, pointer, keys }

// 他手上正按着哪些键、哪个鼠标按钮（从监听里记的）。只用来分清一件事：我们要松的那个，他后来是不是也按上了
enum Fingers { private static let l = NSLock(); private static var down: [CGKeyCode: Double] = [:]
  static let left: CGKeyCode = 0xF000, right: CGKeyCode = 0xF001 // 鼠标左右键借两个不会有的键码，和键盘记在一本账里
  static let mods: [CGKeyCode: CGEventFlags] = [54: .maskCommand, 55: .maskCommand, 56: .maskShift, 60: .maskShift, 58: .maskAlternate, 61: .maskAlternate, 59: .maskControl, 62: .maskControl]
  // 还按着的那些 ⌘⇧⌥⌃ 合起来是什么。我们松自己的键时要照样写上，不然系统会以为他手里的也松了
  static func flags(_ on: (CGKeyCode) -> Bool = { has($0, after: -1e18) }) -> CGEventFlags { mods.reduce(into: []) { if on($1.key) { $0.formUnion($1.value) } } }
  static func note(_ k: CGKeyCode, _ on: Bool, _ t: Double = mono()) { l.withLock { down[k] = on ? t : nil } }
  // 监听断过：断的那一会儿他松没松，没听见。只留系统那张表里还按着的
  static func sweep(_ on: (CGKeyCode) -> Bool) { l.withLock { down = down.filter { on($0.key) } } }
  static func has(_ k: CGKeyCode, after t: Double) -> Bool { l.withLock { down[k].map { $0 >= t } ?? false } } } // 只认我们按下之后他才按的：漏听过一次“松开”的旧记录不能害得我们该松不松

// 缰绳。监听线程、收请求的线程、做事的线程都会来，全部在一把锁里；松手也在锁里做，“停了”和“松了”之间没有缝。
// 几个计数各管一件事：gen 变了，之前排着队的全作废；pointer / keys 变了，说明他动过和那一样冲突的；human 变了，旧画面不能再拿来点；epoch 变了，旧元素编号作废
final class Reins {
  struct Mark { let gen: Int, pointer: Int, keys: Int, queued: Bool, stops: Int } // queued：到的时候前面还有事在做，它是没看到那件事的结果就发来的
  struct Cut { var why = "cancelled", by = "", scope: Scope?, at = -1e9 }
  static var patience = 8000.0, gap = 1000.0
  // 手里正按着鼠标或任何一个键没松，也算正在用：监听开始之前就按下的、按着不动不再发事件的，都只有这里看得见。只在我们自己什么都没按的时候问。
  // 这张表分不出是谁按的（12-22 实测：程序发的按下，“硬件”那张表里也显示按着），所以只当“有东西按着，先别动”用，不拿它决定替谁松
  static var pressing: () -> Bool = { let s = CGEventSourceStateID.combinedSessionState; return some({ CGEventSource.keyState(s, key: $0) }, { CGEventSource.buttonState(s, button: $0) }, CGEventSource.flagsState(s)) }
  static func some(_ key: (CGKeyCode) -> Bool, _ button: (CGMouseButton) -> Bool, _ f: CGEventFlags) -> Bool { (0..<5).contains { CGMouseButton(rawValue: $0).map(button) ?? false } || !f.intersection([.maskCommand, .maskShift, .maskAlternate, .maskControl]).isEmpty || (0..<128).contains { $0 != 57 && key($0) } } // 57 是大写锁定：是个开关，亮着不等于按着
  // 同一张表，分两堆说清楚按着的是哪几个。keys：普通键，真按着不放系统会不停地发连发。hard：鼠标按钮、⌘⇧⌥⌃、fn、英数かな，按着也没有连发
  static var table: () -> (keys: [CGKeyCode], hard: [String]) = { let s = CGEventSourceStateID.combinedSessionState; return sort({ CGEventSource.keyState(s, key: $0) }, { CGEventSource.buttonState(s, button: $0) }, CGEventSource.flagsState(s)) }
  static func sort(_ key: (CGKeyCode) -> Bool, _ button: (CGMouseButton) -> Bool, _ f: CGEventFlags) -> (keys: [CGKeyCode], hard: [String]) {
    let mute = Set(Fingers.mods.keys).union([63, 102, 104]), on = (0..<128).map { CGKeyCode($0) }.filter { $0 != 57 && key($0) }; var hard = ["鼠标左键", "鼠标右键", "鼠标中键", "鼠标侧键", "鼠标侧键"].enumerated().filter { CGMouseButton(rawValue: UInt32($0.offset)).map(button) ?? false }.map(\.element)
    for s in [(CGEventFlags.maskCommand, "⌘"), (.maskShift, "⇧"), (.maskAlternate, "⌥"), (.maskControl, "⌃")].filter({ f.contains($0.0) }).map(\.1) + on.filter(mute.contains).map(Keys.called) where !hard.contains(s) { hard.append(s) }
    return (on.filter { !mute.contains($0) }, hard) }
  // 显示按着的是哪几个，给人看的：「A」「⌘」。说不出是哪个就空着
  static func pinned() -> String { let d = table(); return (d.hard + d.keys.map(Keys.called)).prefix(4).map { "「\($0)」" }.joined() }
  // —— 卡住的键 —— 有的程序只发“按下”不发“松开”，或者正按着的时候断了线，那张表就一直说那个键按着，哪怕没人碰键盘（12-23 真机：「A」这样挂了十几分钟，一下都没点成）。
  // 真按着一个普通键，系统会不停地发连发。所以一直听得见、满五秒一个键盘事件和点按都没有、也从没听到谁按下它，就当它是卡住的，不算他在用。只是不算，从头到尾不替谁松。
  // 只对普通键这么推：hard 那一堆没有连发，还会改变我们点下去的意思，一律当真；系统把连发关了也不推。会推错的只剩一种：没听到按下（开始听之前、断线那一下、密码框开着的时候按的，或者被别的程序拦走了）、又没有连发的。要么他中间碰过别的键（连发会跟着别的键走）、然后一动不动按满五秒，要么是别的程序替他按着不放（手柄改键、远程控制）
  static var proof = 5000.0, hint = 1500.0 /* 等了多久还显示按着，就告诉他是哪个键 */, repeats: () -> Bool = { NSEvent.keyRepeatDelay + NSEvent.keyRepeatInterval < 3 }
  private var ghosts: Set<CGKeyCode> = [], hunch: (keys: [CGKeyCode], from: Double, seen: Double, hands: Double) = ([], 0, 0, 0) // hunch：从什么时候起一直是这几个键、一直没动静；最近一次看是什么时候
  // 按着的是不是全都是卡住的
  private func idle() -> Bool { let d = Self.table(); if !d.hard.isEmpty || d.keys.isEmpty { return l.withLock { ghosts.formIntersection(d.keys); hunch.keys = []; return false } }
    let ear = sees(), his = d.keys.contains { Fingers.has($0, after: -1e18) }, flow = Self.repeats(), n = mono()
    return l.withLock { if !ear || his { ghosts = []; hunch.keys = []; return false }; ghosts.formIntersection(d.keys); if ghosts.isSuperset(of: d.keys) { return true } // 松开过一次、听不见过、听到过他按下，都不再算卡住，下次重新证明
      if !flow { return false }; if hunch.keys != d.keys || hunch.hands != hands || n - hunch.seen > 500 { hunch = (d.keys, n, n, hands); return false }; hunch.seen = n
      if n - hunch.from < Self.proof { return false }; ghosts.formUnion(d.keys); return true } }
  // 像不像是卡住的（只管话怎么说）：只剩普通键，听得见，系统开着连发，又没听到过谁按下它
  private func likely() -> Bool { let d = Self.table(); return d.hard.isEmpty && sees() && Self.repeats() && !d.keys.contains { Fingers.has($0, after: -1e18) } }
  // 他手里是不是按着东西：系统说按着，又不是卡住的
  private func gripped() -> Bool { if Self.pressing() { return !idle() }; l.withLock { ghosts = []; hunch.keys = [] }; return false }
  var stuckKeys: [String] { let g = l.withLock { ghosts }; return g.isEmpty ? [] : Self.table().keys.filter(g.contains).map(Keys.called) }
  var drop: () -> [String] = { Input.shared.releaseAll() }
  var who = "机主" // 报给他自己看的话里写“你”
  var sees: () -> Bool = { false } // 此刻听不听得见他在用鼠标键盘。没人接上监听就当听不见，听不见就不动真鼠标真键盘
  static var pulse = 40.0 // 正在用真鼠标真键盘的时候，隔多少毫秒核对一次还听得见
  // 听不见的时候跟人怎么说
  var deaf: String { Perm.typingSecret ? "有程序开着“安全键盘输入”（多半是正停在密码框里，或者终端开了那个选项）。这时系统不让任何程序听键盘，看不到\(who)有没有在打字，不动真鼠标真键盘" : "看不到\(who)有没有在用鼠标键盘，不动真鼠标真键盘" }
  private let l = NSLock()
  private var gen = 0, nPointer = 0, nKeys = 0, nMods = 0 /* 按过、松过几回 ⌘⇧⌥⌃ */, nHuman = 0, nEpoch = 0, nStop = 0, stopWhy = "cancelled"
  private var any = -1e9, hands = -1e9 /* 除了光挪鼠标以外的最近一次 */, tPointer = -1e9, tKeys = -1e9, heard = -1e9, last: (scope: Scope?, by: String, why: String) = (.pointer, "", "owner_took_over"), hard: (scope: Scope?, by: String, why: String) = (.all, "", "owner_took_over") /* 除了光挪鼠标以外的最近一次：只用键盘的时候和它冲突的是这个 */
  private var tType = -1e9, tMove = -1e9 /* 最近一次光挪鼠标 */, tClick = -1e9 /* 最近一次点、拖、滚 */, dim = -1e9 /* 最近一次“做到一半、说不准”是什么时候 */, touches: [(t: Double, pid: pid_t, p: CGPoint?, mouse: Bool, press: Bool)] = [] // 他敲过、点过的：什么时候、当时最前面是谁、点在哪、是不是鼠标、是不是按下去（滚轮、拖、松开不算）。一路滚下来一秒上百条，留够四千条，免得把更早点过的那一下挤掉
  static var front: () -> pid_t = { Front.shared.current } // 监听线程上问的，不能现查系统
  private var on = false, last_ = Cut(), look = false, busy = false, channel = Channel.none, used = false, base = (0, 0), calmed = (0, 0), fell: [String] = []

  var halted: Bool { l.withLock { on } }
  var cut: Cut { l.withLock { last_ } }
  var human: Int { l.withLock { nHuman } }
  var settled: Int { l.withLock { calmed.0 } } // 上回等到他停手的那一刻，他一共动过几次鼠标
  var moved: String { l.withLock { hard.why == "no_takeover_detection" } ? "监听刚断过一下，不知道 \(who) 动没动过，没有动，重新 observe" : "\(who) 刚动过鼠标或键盘，重新 observe" } // 真人计数对不上的时候跟 Claude 怎么说
  func stray(since n: Int) -> Bool { l.withLock { nPointer != n } } // 从那以后他又动过鼠标没有
  var epoch: Int { l.withLock { nEpoch } }
  var using: Bool { l.withLock { mono() - any < Self.gap } || gripped() }
  var mustLook: Bool { l.withLock { look } }
  var now: Channel { l.withLock { channel } }
  // —— 还没按下去，他又挪了一下鼠标 ——
  // 真鼠标的一步，从“等他停手”到“按下去”要零点几秒：核对画面、切前台、滑过去。这当中他要是又挪了一下鼠标，当场让开；等他停手满一秒，从头核对一遍再接着做，不用整批退回去重来（12-23 18:00：他点完“借”手还没离开鼠标，三下一下都没点成）。
  // 只让一回：头一下多半是手还没离开；再碰一下，就当他真要拿回去，照旧停下。慢档不让，那一档就是给他留着拦的；这一步问过他“做不做”的也不让，点完头手又动，可能是反悔
  // 让不让只在这里判，差一样都照旧停下：什么都还没按；这一批之前没用过真鼠标真键盘；断就断在他挪了鼠标上，而且监听真听见了（没听见，就不知道是谁在动、什么时候停手）；从 eve 到现在只断过这一回；他没点过、没敲过、没滚过；没喊过停；旧画面、旧编号没有因为别的事作废；此刻听得见他
  struct Eve { let gen: Int, human: Int, keys: Int, epoch: Int, stops: Int, used: Bool, cut: Cut } // 这一步动手以前是什么样
  static let tries = 1 // 一步最多这样让几回
  func eve() -> Eve { l.withLock { Eve(gen: gen, human: nHuman, keys: nKeys, epoch: nEpoch, stops: nStop, used: used, cut: last_) } }
  // 答应了：这回打断不算数，从现在起重新等他停手，交回“真人计数”：放过的这一下不算在里头，不然同一批后面照画面做的步子会被说成“他动过”。排着队的那几批照旧作废，不跟着恢复
  func again(_ e: Eve, _ did: Did) -> Int? { guard did.effect == "none", !did.vowed, did.waits < Self.tries, Store.pace != .deliberate, sees() else { return nil }
    let end = mono() + 50; while l.withLock({ on && last_.scope == .pointer && nPointer == calmed.0 }), mono() < end { usleep(4_000) } // 光标跑了，和监听听见是他，谁先谁后不一定：最多等监听 50 毫秒
    let k: Int? = l.withLock { guard on, !e.used, fell.isEmpty, last_.why == "owner_took_over", last_.scope == .pointer, nPointer != calmed.0, gen == e.gen + 1, nHuman == e.human + 1, nKeys == e.keys, nEpoch == e.epoch, nStop == e.stops else { return nil }
      on = false; look = false; used = false; channel = .none; last_ = e.cut; nudged = gen; nHuman = e.human; mercy = nKeys; any = mono(); tPointer = any; return nHuman } // 上面刚认过正好多了一
    if k != nil { did.waited(); let there = Self.mine() ?? false; l.withLock { perch = !there } }; return k } // 问不出来的（主线程正忙）当不在上面：顶多多等他一会儿
  func unwatch() { l.withLock { perch = false; mercy = nil; veto = nil } } // 这一步结束了
  // 让开那一刻，他一共点过、敲过、滚过几次。这一步里再多出来一次，就是他真要拿回去：按打断算，要先看一眼，也不附新画面。说成“画面旧了”，等于叫 Claude 拿新画面马上再点一次（借用框里写着“不要就按一下 ⇧”）
  private var mercy: Int?
  func spurned() throws { try l.withLock { guard mercy.map({ $0 != nKeys }) ?? false || veto.map({ $0 != nMods }) ?? false else { return }; seize(hard.scope, hard.by, hard.why); throw CancellationError() } }
  // 他刚答应借：框上写着“不要就按一下 ⇧”，从这一刻到点下去都算数，头一回等他停手的那一秒也算。只认 ⌘⇧⌥⌃：他接着打的字多半是打给别处的，照旧等他停。监听断过一下的也算：按没按过，没听见
  private var veto: Int?
  func watch() { l.withLock { veto = nMods } }
  static var mine: () -> Bool? = { Hand.onMine } // 光标是不是正停在自己的小条、小窗上，问不出来是空的。要问主线程，不能在锁里叫
  private var stay = false, born = 0 // stay：下一批动手前，光标要是停在自己的小条上，就等他挪开。两种情形会记：上回就是等他挪开、没等到；上回没做成是因为他（linger，还有 begin 里排队那一支）。他挪开过、答过我们的框、喊过停，就不算了。born：开工那一刻一共喊过几次停
  // 这一步没做成，是因为他：他多半正往小条上去按“停”，不能下一批又从他手里拽走（小窗那边是 Agent 的 parked，一个道理）。他动鼠标、敲键盘拦下来的都记（停的牌子立着，last_ 里有 scope 就是他动的）；牌子没立的看 worn：让开以后他一直没停手、等满了也没做成，或者头一回等他停手的时候他点了、敲了，这一批因此退回。
  // 不问断的那一刻光标在哪：他可能是两步中间自己赶到小条上的。开工以后喊过停的不记：停已经收到了
  func linger(worn: Bool = false) { l.withLock { if nStop == born, (on ? last_.scope != nil : worn) { stay = true } } }
  // 新的一批开工：他早就停了手，光标也明确不在小条上，那就是挪开过了，上面那个记号作废。不然他后来随手把光标搁上去，又要白等
  func left() { guard l.withLock({ stay && mono() - any >= Self.gap }), Self.mine() == false else { return }; l.withLock { if mono() - any >= Self.gap { stay = false } } }
  private var perch = false // 放过以后他把光标停到了自己的小条上：多半正要按“停”，不从他手里拽走（见 calm）。放过那一刻就在上面的不算
  private var nudged = -1; private var cause: String { nudged == gen ? "owner_took_over" : last_.why } // 排着队的为什么作废。放过的那一回也要说得出，是他动过
  func mark(queued: Bool) -> Mark { l.withLock { Mark(gen: gen, pointer: nPointer, keys: nKeys, queued: queued, stops: nStop) } }

  // —— 他动了 —— s 为空：只说明他在（比如松开一个键），多等一会儿，不打断也不作废什么
  func human(_ s: Scope?, _ by: String, at p: CGPoint? = nil) { let f = s == nil || s == .pointer ? 0 : Self.front(); l.withLock { rested(); any = mono(); if s != .pointer { hands = any }; guard let s else { return }
    last = (s, by, "owner_took_over"); nPointer += 1; tPointer = any; if s == .keyboard { tType = any } else if s == .pointer { tMove = any } else { tClick = any }; if s != .pointer { hard = last; nKeys += 1; if by.hasPrefix("modifier key") { nMods += 1 }; tKeys = any; nHuman += 1; touches.append((any, f, p, s == .all, s != .all || by == "mouse down")); if touches.count > 4096 { touches.removeFirst() } }
    if s.hits(channel) { seize(s, by) } } }
  // 不是从监听知道的：比如光标不在自己放的地方了
  func take(_ s: Scope, _ by: String) { l.withLock { seize(s, by) } }
  // 监听断过一下（系统嫌慢把它关了、被弄坏了）：断的那一会儿他动没动，没人知道。正在用真鼠标真键盘的当场停手松开，排着的、旧画面也都不算数。照实说是听不见，不说成“他动了”
  func blind(_ by: String) { l.withLock { ghosts = []; any = mono(); hands = any; tPointer = any; tKeys = any; last = (nil, by, "no_takeover_detection"); hard = last; nPointer += 1; nKeys += 1; nMods += 1; nHuman += 1; if channel != .none { seize(nil, by, last.why) } }; Fingers.sweep { Input.shared.isDown($0) }; Input.shared.unlearn() }
  // 输入那边没按下去、没松开的原因。要按的他正按着、按到一半他也按上了，都算他接管；松是松了、可分不清是不是连他的也松了，算说不准。都要停手，后面的不做。只说是哪一类，不说是哪个键
  func refused(_ r: Input.Refusal) { let m = r.key == Fingers.left || r.key == Fingers.right, by = m ? "mouse down" : Fingers.mods[r.key] != nil ? "modifier key" : "key"
    if case .unclear = r { l.withLock { seize(nil, by, "unclear_owner") } } else { take(m ? .all : .keyboard, by) } }
  // 刚才替自己松开过什么（released），我们松开的里头哪些可能连他手里的也松掉了（maybe）。控制器和小窗都从这里问，两边说的才一样。听不见的时候松开的，一样说不准
  func slips(_ I: Input = .shared) -> (maybe: [String], released: [String]) { if sees() { I.heardOut() }; let rel = I.tally(), deaf = l.withLock { on && last_.why == "no_takeover_detection" }
    return (I.unsure(also: deaf ? rel.filter { !$0.contains(" ") } : []), rel) }
  // 动作做到一半，隔一会儿核对一次还听得见。听不见了就当场停手，不能闭着眼接着做
  func listen() { if l.withLock({ if on || channel == .none || mono() - heard < Self.pulse { return true }; heard = mono(); return false }) || sees() { return }; l.withLock { if channel != .none { seize(nil, Perm.typingSecret ? "secure keyboard entry turned on" : "listening stopped", "no_takeover_detection") } } }
  private func seize(_ s: Scope?, _ by: String, _ why: String = "owner_took_over") { if on { return }; on = true; last_ = Cut(why: why, by: by, scope: s, at: mono()); gen += 1; nHuman += 1; look = true; fell += drop() }
  // 喊停、取消、睡眠、锁屏、换显示器。stale：旧画面、旧编号也不能再用。先到的原因算数，除非后来的更重（force）
  // stop：是人或 Claude 喊的停（不是显示器变了这类）。喊停之前就发来、还没轮到的“看一眼”“画一笔”也不许再做
  @discardableResult func halt(_ why: String, stale: Bool = false, force: Bool = false, stop: Bool = false) -> [String] { l.withLock { if stop { stay = false; nStop += 1; stopWhy = why }
    if !on || stale || force { last_ = Cut(why: why, at: mono()) }; on = true; gen += 1; if stale { nHuman += 1; nEpoch += 1 }; if busy { look = true }; let r = drop(); fell += r; return r } }
  // 他点了“继续”：停着的时候发来、还排着的，不能自己做起来
  func resume() { l.withLock { gen += 1; nHuman += 1; nEpoch += 1 } }
  // 显示器变了，手上又没在动：不用停，旧画面、旧编号作废就行
  func stir() { l.withLock { nHuman += 1; nEpoch += 1 } }
  // 有一步只做了一半，或者发出去了但说不准，又不是被他打断的：旧画面、旧编号不算数，要先看一眼才许再动。没人打断，所以不写进“最近一次打断”
  func murky() { l.withLock { look = true; nHuman += 1; dim = mono() } }
  // 看、画这类不动手的：发来之后喊过停，就不做了
  func going(_ m: Mark?) throws { try l.withLock { if let m, m.stops != nStop { throw Err(stopWhy, "发来以后喊过停，没有做。要接着来就重新 observe") } } }
  // 从 t 起断过没有：他动过、监听断过，或者有一步停在了一半
  func unsettled(since t: Double) -> Bool { l.withLock { dim > t || last_.at > t && (last_.scope != nil || ["no_takeover_detection", "unclear_owner"].contains(last_.why)) } }
  func taps(since t: Double) -> Int { l.withLock { touches.filter { $0.t >= t }.count } } // 从 t 起他点过、敲过、滚过几下。监听断过的不算在里头：那不是他点的
  func typed(since t: Double) -> Bool { l.withLock { tType > t } } // 从 t 起他敲过键盘没有
  // 从 t 起他在这个 App 的窗口上点过、拖过、滚过没有。在别的窗口上滚一下不算，那不是要用它。不知道在哪儿的算点过：宁可不动他的前台
  func clicked(_ pid: pid_t, since t: Double, press: Bool = false /* 只认按下去的 */, owner: (CGPoint) -> pid_t?) -> Bool { let q = l.withLock { touches.filter { $0.mouse && $0.t > t && ($0.press || !press) } }; return q.contains { x in (x.p.map { owner($0) ?? x.pid } ?? pid) == pid } }
  func moused(since t: Double) -> Bool { l.withLock { max(tMove, tClick) > t } } // 碰过鼠标没有，光挪一下也算
  // 从 t 起，他有没有在这个 App 里敲过、点过。点的看那一点现在是谁的窗口（没窗口就看当时最前面是谁），敲的看当时最前面是谁
  func touched(_ pid: pid_t, since t: Double, owner: (CGPoint) -> pid_t?) -> Bool { let q = l.withLock { touches.filter { $0.t > t } }; return q.contains { x in (x.p.flatMap(owner) ?? x.pid) == pid } }
  // 从 t 起他去过别处没有：点了 Dock、别的 App，或者在别的 App 里敲过。to 是后来盖到最前面的那个：点的地方现在归它，说不清当时点的是谁，不算
  func strayed(from pid: pid_t, to now: pid_t, since t: Double, owner: (CGPoint) -> pid_t?) -> Bool { let q = l.withLock { touches.filter { $0.t > t && $0.press } }; return q.contains { x in let o: pid_t? = x.p.map(owner) ?? x.pid; return o != pid && o != now && o != getpid() } }

  // —— 开工和收工 ——
  func check(_ m: Mark?) throws { try l.withLock { if let m, m.gen != gen { throw Err(cause, "排队的时候被打断了，没有做。重新 observe 再决定") } } }
  // 到这一刻为止喊过停就不开工；和清掉停止标记放在同一把锁里，停不会从缝里漏过去。uses：这一批打算用鼠标还是键盘；排队期间他动过冲突的，整批不做
  func begin(_ m: Mark?, _ uses: Set<Channel> = [], work: Bool = false, anew: Bool = false) throws { try l.withLock {
    if let m, m.gen != gen { throw Err(cause, "排队的时候被打断了，没有做。重新 observe 再决定") }
    if let m, m.queued, uses.contains(.pointer) && m.pointer != nPointer || uses.contains(.keys) && m.keys != nKeys { let w = m.keys != nKeys ? hard : last; look = true; if w.scope != nil { stay = true } /* 他排队的时候动的，一样可能正往小条上去 */; last_ = Cut(why: w.why, by: w.by, scope: w.scope, at: mono()); throw Err(w.why, w.scope == nil ? "排队的时候监听断过，不知道机主动没动过，这一批没有做。重新 observe 再决定" : "排队的时候机主用了鼠标或键盘，和他冲突的这一批没有做。重新 observe 再决定") }
    on = false; busy = work; used = false; born = nStop; channel = .none; base = (nPointer, nKeys); calmed = base; fell = []; perch = false; mercy = nil; veto = nil; excused = false; if anew { stay = false } /* anew：小窗新的一轮，它自己另记着（见 Agent 的 parked）。Claude Code 那边换 App、守着看也走到这儿，那时他还停在小条上，不能忘 */ } }
  // 收工。返回这一批里因为打断松开过什么
  func end() -> [String] { l.withLock { busy = false; channel = .none; let r = fell; fell = []; return r } }
  func clear() { l.withLock { on = false } } // 只是要看：清掉停止标记，“得先看一眼”的记号留着，看成了才清

  // —— 每次要用真鼠标真键盘 ——
  // 这一批已经动过手，两步之间他又用了：剩下冲突的不做了。还没动过手的只是多等他一会儿。刚答完框的，光挪鼠标的不算（excused）
  func next(_ c: Channel) throws { try l.withLock { if on { throw CancellationError() }; if used, (c == .keys || excused) ? base.1 != nKeys : base.0 != nPointer { let w = base.1 != nKeys ? hard : last /* 点了、敲了又挪开的，说点了、敲了 */; seize(w.scope, w.by, w.why); throw CancellationError() } } }
  // 他停手满一秒、手里也没按着东西才动；等太久就不抢。c 是 keys：只是往已经在最前面的 App 里打字，他光挪鼠标不碍事，不用等
  // stuck：等了一会儿还显示有键按着、这一会儿又什么都没听到（真按着普通键会一直有连发），叫一声，带上是哪几个。真机上（2026-12-23）轻按一下不一定松得开，不这么劝他。鼠标按钮、⌘ 这些没有连发，没动静说明不了卡住，只说还按着；普通键听到过他按下的、系统关了连发的、听不见他的，也一样
  func calm(for c: Channel = .pointer, _ stopped: () -> Bool, waiting: (Bool) -> Void = { _ in }, stuck: (String) -> Void = { _ in }) throws { let t = mono(); var told: Bool? /* 上回说的是哪一样：等他停手，还是等他把光标从自己的小条、小窗上挪开。换了一样就再说一遍 */, named = false
    while true { if stopped() { throw CancellationError() }; try spurned(); let held = gripped(), sits = c == .pointer && l.withLock({ perch || stay }) && (Self.mine() ?? true) // App 已经在最前面、只往里打字的，和在后台做的，都不碰光标，不用等
      if !held, !sits, l.withLock({ if mono() - (c == .keys ? hands : any) < Self.gap { return false }; calmed = (nPointer, nKeys); if c == .pointer { stay = false }; return true }) { return }
      if mono() - t > Self.patience { if sits { l.withLock { if nStop == born { stay = true } } } /* 正好这一瞬间喊了停的不记 */; let s = held ? Self.pinned() : ""; throw Fail(held ? "电脑显示\(s.isEmpty ? "有键或鼠标按钮" : s)一直按着没松：可能是\(who)正按着，也可能是卡住了（手上没按着就是卡住了，轻按一下不一定松得开）。没有抢" : sits ? "\(who)的光标一直停在 DeskPilot 自己的\(who == "你" ? "小窗" : "小条")上，没有从手里拿走。过一阵重新看一遍再试" : "\(who)正在用鼠标或键盘，等了一会儿没停，没有抢（最近听到的是 \(l.withLock { last.by })）。过一阵重新看一遍再试", "owner_busy") }; if told != sits { told = sits; waiting(sits) }; if held, !named, mono() - t > Self.hint, l.withLock({ mono() - hands > Self.hint }) { let s = Self.pinned(); if !s.isEmpty { named = true; stuck(s + (likely() ? "像是卡住了" : "显示还按着，请松开")) } }; usleep(20_000) } }
  // 从这一刻起算“正在用”。等他停手到现在，核对界面可能花了几百毫秒：这期间他动过冲突的，就让给他
  func grab(_ c: Channel) throws { guard sees() else { throw Fail(deaf, "no_takeover_detection") }
    try l.withLock { if on { throw CancellationError() }; channel = c; heard = mono(); let t = c == .pointer ? tPointer : tKeys
      if (c == .pointer ? calmed.0 != nPointer : calmed.1 != nKeys) || mono() - t < Self.gap { let w = c == .keys || calmed.1 != nKeys ? hard : last; seize(w.scope, w.by, w.why); throw CancellationError() } } }
  // 只用键盘的那一步里他挪了鼠标：碍不着打字，可后面还要用鼠标的，就是他拿回去了，不能在这儿抹平。这一批头一回动手的，重新数
  // acted：真发出去过没有。临按下被拦住、什么都没发的，不算用过，不然他说话时碰一下鼠标就被当成“用过以后他又动了”
  func free(_ acted: Bool = true) { l.withLock { if channel != .none, acted { base = (channel == .keys && used ? base.0 : nPointer, nKeys); used = true }; channel = .none } }
  // 他刚答完我们弹的框，手要从按钮上离开：光挪鼠标的不算拿回去，管到他头一回停满一秒为止。点了、敲了（连 ⇧ 在内）的照算
  private var excused = false; private func rested() { if excused, mono() - any >= Self.gap { excused = false; base.0 = nPointer } }
  func forgive(since t: Double = 1e18) { l.withLock { base = (nPointer, nKeys); calmed = base; excused = true; stay = false; if veto != nil { veto = nMods } /* 又答应了一回：答这个框之前按过的 ⇧ 不算“不要” */; touches.removeAll { $0.t >= t } } } // 他刚点完确认框：从问他起的这几下是在答我们，不算抢，也不算动了那个 App
  // 打断之后，要等一次从打断之后才开始的“看”成功了，才许再动
  func looked(since t: Double) { l.withLock { if last_.at <= t, dim <= t { look = false } } } }

// 这一步做到哪儿了。被打断时照实说：none 一点没做，partial 做了一部分，done 做完了，unknown 发出去了但说不准。
// partial 和 unknown 都不能直接重来，要先看现在的画面
final class Did { private let l = NSLock(); private var fx = "none", more: [String: Any] = [:], spot: [String: Any] = [:], facts: [String: Any] = [:], vague = false, first: Double?
  func at(_ d: [String: Any]) { l.withLock { spot = d } } // 鼠标落在哪儿：图上的像素、桌面的点、哪块屏，只供查账
  func touch(_ k: [String: Any] = [:]) { l.withLock { if first == nil { first = mono() }; if fx == "none" { fx = "unknown" }; more.merge(k) { $1 } } }
  func part(_ k: [String: Any]) { l.withLock { if first == nil { first = mono() }; fx = "partial"; more.merge(k) { $1 } } }
  // 发出去了，对方没说成没成，也读不回来：照实说不准，后面的不接着做，更不能换条路再来一遍
  func doubt(_ why: String) { l.withLock { if first == nil { first = mono() }; fx = "unknown"; vague = true; more["note"] = why } }
  func also(_ k: [String: Any]) { l.withLock { more.merge(k) { $1 } } } // 只补一句，不改做到哪儿
  func fact(_ k: [String: Any]) { l.withLock { facts.merge(k) { $1 } } } // 做成了也要说的：比如字打进了哪个框
  var late = false // 写过一次、对方说成了却没看到变：可能迟到
  func finish() { l.withLock { fx = vague ? "unknown" : "done" } }
  func back() { l.withLock { fx = "none"; more = [:]; vague = false; first = nil } } // 试了一条路，确认一点没起作用，换下一条
  private var n = 0; func waited() { l.withLock { n += 1 } }; var waits: Int { l.withLock { n } } // 还没按下去他又挪了鼠标，等他停手重来过几回
  private var oath = false; func swore() { l.withLock { oath = true } }; var vowed: Bool { l.withLock { oath } } // 这一步问过他“做不做”
  var hazy: Bool { l.withLock { vague } } // 说过“说不准”
  var acted: Double? { l.withLock { first } } // 真动手是哪一刻：前面可能在等他停手、等他点确认框
  var effect: String { l.withLock { fx } }
  var progress: [String: Any] { l.withLock { more } }
  var json: [String: Any] { l.withLock { ["effect": fx].merging(["partial", "unknown"].contains(fx) && !more.isEmpty ? ["progress": more] : [:]) { $1 }.merging(fx != "none" && !spot.isEmpty ? ["at": spot] : [:]) { $1 }.merging(fx == "none" ? [:] : facts) { $1 } } }
  // 给小窗里的模型看的一句话
  var said: String { l.withLock { switch fx { case "none": return "nothing was done yet"; case "done": return "it had finished"; default: return more.isEmpty ? "it may or may not have taken effect" : "partly done: " + more.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ") } } } }

// 动作快慢，只有他能在菜单里改，模型改不了。三档的叫法照 Skydive 帮助中心（Deliberate / Balanced / Fast，默认中间那档）；每一档具体多快人家没公开，下面的数是我们自己定的
enum Pace: String, CaseIterable { case deliberate, balanced, fast
  var said: String { switch self { case .deliberate: return "慢：看得清要点哪儿，来得及拦"; case .balanced: return "正常（默认）"; case .fast: return "快：光标直接到位" } }
  // 光标滑过去用多少毫秒，0 是直接到位；到了以后、按下之前再停多久
  func travel(_ d: Double) -> Double { d < 4 || self == .fast ? 0 : self == .balanced ? min(420, 90 + d * 0.3) : min(1400, 350 + d * 0.9) }
  var dwell: Double { self == .deliberate ? 250 : 0 }
  var lead: Double { switch self { case .deliberate: return 400; case .balanced: return 90; case .fast: return 0 } } // 按编号在后台按的，鼠标不动：先把蓝箭头放过去，隔多少毫秒再按
  var stroke: Double { self == .deliberate ? 9 : 3 } // 拖的时候每一小步隔几毫秒
  func letter(_ n: Int) -> Double { self == .deliberate ? max(5, min(40, 12_000 / Double(max(1, n)))) : 5 } // 打字每个字隔几毫秒，字多就快一点，别拖到超时
}

// 按下以后看的那一眼，放到另一条线上去看：手上正按着，等不起它。平常几毫秒看完，真机上约九下有一下要半秒（12-23 量的，慢在读窗口清单），以前看完才松手，点一下就成了长按。分两问：
// 头一问只问系统“按在了谁上”，不读清单，快。这一问要在松手以前答：松了手，被这一下点掉的框已经不在了，再问就以为什么都没变过；第二问读清单细比，可以松了手再等
// 头一问是按下刚发出去就问的，系统可能还没把按下送到，这当中弹出来的框它看不见。所以清单还没比完就要松手（起拖）的，再问一遍（last），两遍都对才算
final class Peek { private let one = DispatchSemaphore(value: 0), two = DispatchSemaphore(value: 0), l = NSLock(); private var top: Bool?, all: Bool?, done = false, again: (() -> (same: Bool?, menu: () -> Bool?))?
  #if TESTING
  private static let k = NSLock(); private static var n = 0; static var busy: Int { k.withLock { n } } // 还有几眼没看完。自检用：上一局的没看完，下一局先别开
  #endif
  init(_ f: @escaping (Peek) -> Bool?) { // 交空的：看完了，可是说不出来
    #if TESTING
    Self.k.withLock { Self.n += 1 }
    #endif
    DispatchQueue.global(qos: .userInteractive).async { let v = Lag.of("look") { f(self) }; self.l.withLock { self.all = v; self.done = true }; self.one.signal(); self.two.signal()
      #if TESTING
      Self.k.withLock { Self.n -= 1 }
      #endif
    } }
  func heard(_ same: Bool, again f: (() -> (same: Bool?, menu: () -> Bool?))? = nil) { l.withLock { top = same; again = f }; one.signal() } // 头一问的答案：还是不是刚认过的那扇。again：把这句再问一遍；答的是别的，menu 去清单里认是不是它自己刚弹的菜单
  var seen: (top: Bool?, all: Bool?) { l.withLock { (top, all) } }
  var now: Bool? { seen.all }; var over: Bool { l.withLock { done } }
  func first(_ ms: Double) { if seen.top == nil, !over, ms > 0 { _ = one.wait(timeout: .now() + .milliseconds(Int(ms))) } }
  func wait(_ ms: Double) { if !over, ms > 0 { _ = two.wait(timeout: .now() + .milliseconds(Int(ms))) } }
  // 临松手（起拖）这一刻知道的。清单比完了的照它；没比完、头一问说还是那扇的，再问一遍：答的是别的，就另起一眼去认（next）；答不出来，算说不准
  func last() -> (top: Bool?, all: Bool?, next: Peek) { let (w, f) = l.withLock { ((top, all), again) }; guard w.0 == true, w.1 == nil, let f else { return (w.0, w.1, self) }; let r = f(); return (r.same, nil, r.same == false ? Peek { _ in r.menu() } : self) } }
// 哪一句超过 0.1 秒就记一笔，写进耗时流水：只有步骤名和毫秒数
enum Lag { private static let l = NSLock(); private static var a: [String] = []
  static func of<T>(_ n: String, _ f: () throws -> T) rethrows -> T { let t = mono(); defer { let d = mono() - t; if d > 100 { l.withLock { if a.count < 20 { a.append("\(n) \(Int(d))") } } } }; return try f() }
  static func take() -> [String] { l.withLock { defer { a = [] }; return a } } }

// 真鼠标真键盘的每一种动作，Claude Code 那边和小窗用的是同一份。每发一下之前都问一次“还能不能动”（live），做到哪儿随时记着
struct Motions { let I: Input, did: Did, live: () throws -> Void; var px: (CGPoint) -> [Int]? = { [Int($0.x), Int($0.y)] }, pace = Pace.fast, room: [CGRect] = [], taken: (Input.Refusal) -> Void = { _ in }, hushed: () -> Bool = { false } // hushed：他开口了没有（说完了也算）。taken：那一下因为他也按着而没成，告诉缰绳。px：报进度时换成模型看的那张图的像素；没有图就不报位置，免得它拿桌面的点当图上的用。room：每块屏占的地方，空着就不管
  // 没成：门已经被关上了，或者他也按着，原因让 live 说。sent：这一下真发出去以后要补记的事；发出去了、只是分不清是不是连他的也松了的，也先记完再停手，不然就少说了
  private func must(_ ok: Bool, sent: () -> Void = {}) throws { if ok { sent(); return }; let r = I.refusal(); if case .unclear? = r { sent() }; if let r { taken(r) }; try live(); throw CancellationError() }
  private func on(_ p: CGPoint) -> Bool { room.isEmpty || room.contains { $0.contains(p) } } // 两块屏之间空着的地方不放光标：系统会把它夹到屏边，回头一看就像是他动的
  private func spot(_ p: CGPoint, _ k: [String: Any]) -> [String: Any] { px(p).map { k.merging(["at": $0]) { $1 } } ?? k }
  private func rest(_ ms: Double) throws { let t = mono(); while mono() - t < ms { try live(); usleep(8000) } }
  // 从光标现在的地方滑过去，慢起慢停，让他看得见要去哪儿
  private func glide(_ p: CGPoint) throws { guard pace != .fast, let a = I.cursor() else { return }; let ms = pace.travel(hypot(p.x - a.x, p.y - a.y)), t = mono()
    while true { let k = ms > 0 ? (mono() - t) / ms : 1; if k >= 1 { return }; try live(); let e = k * k * (3 - 2 * k), q = CGPoint(x: a.x + (p.x - a.x) * e, y: a.y + (p.y - a.y) * e); if on(q) { try must(I.mouse(.mouseMoved, q)) }; usleep(8000) } }
  // 到了以后把光标放两次再问一次：光标要是不在刚放的地方，就是他在动，这一下不按
  private func place(_ p: CGPoint) throws { try glide(p); for _ in 0..<2 { try live(); try must(I.mouse(.mouseMoved, p)); usleep(8000) }; if !I.landed(p) { I.lost(p) }; try rest(pace.dwell); try live() }
  func move(_ p: CGPoint) throws { do { try place(p) } catch { if I.moved { did.part(["moved": "part of the way"]) }; throw error } }
  // 按下以后马上再看一眼：那儿还是不是刚认过的那扇窗。认完到真按下还差几毫秒，这条缝补不上，只能照实说可能点到了别的窗口；不重来，也不接着按
  // 点击、按住不等它看完：到点就松。w 是松手以前那一刻已经知道的：清单比完了的，照它；头一问说还是那扇的，就是按在它上面了，不再等清单（松手以后的变化是这一下自己点出来的）；
  // 说是别的，再等清单认是不是它自己刚弹的菜单；一句都没答的，算说不准：松手以后才答的，作不得数
  static let most = 95.0, more = 130.0; static var late = 5000.0, gap = 450.0 // most：松手以前最多陪它等多久；more：头一问还没答，再多按这么久；late：松手以后最多等清单多久，他一动手就不等了；gap：双击的两下最多隔多久（系统默认半秒以内才算双击）
  private func patient(_ eye: Peek, _ ms: Double) -> Bool? { let t = mono(); while !eye.over, mono() - t < ms, still() { eye.wait(20) }; return eye.now } // 边等边认他有没有动手
  private func still() -> Bool { do { try live(); return true } catch { return (error as? Fail)?.code == "owner_speaking" } } // 他只是开口：这里不发东西，接着等，不然点准了也说成可能点错
  private func tell(_ w: (top: Bool?, all: Bool?, next: Peek), _ what: String, down: Bool = false) -> Bool { let same: Bool? = w.top.flatMap { w.all ?? ($0 ? true : patient(w.next, down ? 200 : Self.late)) }; /* down：手上还按着（起拖以前），最多再等 0.2 秒 */ if same == true { return true }; did.doubt(same == nil ? "there was no answer about which window was at that spot when \(what) went out, so it may have landed on a different window" : "the window at that spot changed right as \(what) went out, so it may have landed on a different window"); return false }
  // sure：每次临按下再认一次窗口，不对就抛，不按。kept：按下以后那儿还是不是那扇
  func click(_ p: CGPoint, count: Int = 1, right: Bool = false, flags: CGEventFlags = [], sure: () throws -> Void = {}, kept: @escaping (Peek) -> Bool? = { $0.heard(true); return true }) throws { let b = right ? Fingers.right : Fingers.left; try place(p); Lag.of("settle") { I.settled(b) }; try Lag.of("sure", sure); var at = 0.0; func wall() -> Double { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e6 } // settled：该等系统那张按键表的先等完，再认窗口，认完马上按
    for c in 1...count { if c > 1 { I.settled(b); try live(); try sure(); if wall() - at > Self.gap { throw Fail("双击的两下隔得太久，系统会当成两次单击，第二下没有点。先看新画面", "no_reply") } }; at = wall(); try must(I.mouse(right ? .rightMouseDown : .leftMouseDown, p, clicks: c, flags: flags)); let eye = Peek(kept); did.touch(["clicks": c - 1, "of": count]); Lag.of("nap") { usleep(25_000) }; eye.wait(Self.most); eye.first(Self.more); let w = eye.last(); if Lag.of("cursor", I.foreign) { try live() }
      try must(Lag.of("up") { I.mouse(right ? .rightMouseUp : .leftMouseUp, p, clicks: c, flags: flags) }) { did.part(["clicks": c, "of": count]) }; if !tell(w, "the click") { return }; if c < count { usleep(25_000) } } }
  func hold(_ p: CGPoint, ms: Double, sure: () throws -> Void = {}, kept: @escaping (Peek) -> Bool? = { $0.heard(true); return true }) throws { try place(p); I.settled(Fingers.left); try sure(); try must(I.mouse(.leftMouseDown, p)); let t = mono(), eye = Peek(kept); did.touch(); eye.wait(min(ms, Self.most))
    while eye.now != false, mono() - t < ms { did.part(["heldMs": Int(mono() - t), "of": Int(ms)]); try Lag.of("live", live); usleep(10_000) }; eye.first(Self.more); let w = eye.last(); if Lag.of("cursor", I.foreign) { try live() }; try must(Lag.of("up") { I.mouse(.leftMouseUp, p) }); _ = tell(w, "the press") }
  // 按住、沿路走、松开是一个动作：按住从不跨到下一步，断线、被打断都不会留着。rests：到每个点以后按着不动停多久（等文件夹弹开、等长按生效）
  // landed：松手前、松手后（真）各看一眼，落点最上面是谁。home：起点最上面现在是谁
  enum Drop { case same, own, alien, unknown } // 就是认过的那扇（或者起点那扇跟着过来了）；目标 App 的另一扇；别的 App 的，或者什么窗口都没有；系统没答上来
  // 停在别的 App 上了（落点被盖住，或者他开口时正走到那儿）：在那儿松手，东西会掉进去。直线拖回起点再松；起点上也不是它的窗口了，就退到走过的路上离起点最近、还露着它自己窗口的那一处；一处都没有，才在原地松。
  // 起点上换成了它自己刚弹出来的框，照样拖回去（总比掉进别的 App 好），但不能说回到了原处。每一小步照样问一次 live：他一动、喊停、按住太久，都当场停
  // 他开口了就不再一步步走：剩下的收成一下，直接到要松手的那一点，然后松手。Input 那边也只放这一下
  // walked：走过的点，从起点数起。ours：这几点上露着的是不是它自己的窗口，空就是系统说不出来
  private func back(_ z: CGPoint, _ a: CGPoint, _ walked: [CGPoint], _ flags: CGEventFlags, _ why: String, _ home: () -> Drop, _ ours: ([CGPoint]) -> [Bool?]) throws { var q = z; did.doubt(why)
    func firm() throws { do { try live() } catch let e as Fail where e.code == "owner_speaking" {} } // 收尾时他开口不算拦
    func start() -> Drop { let s = home(); return s == .unknown ? home() : s } // 没答上来就再问一次
    let s = start(), goal: CGPoint? = s == .same || s == .own ? a : { func look(_ n: Int) -> CGPoint? { let few = stride(from: 0, to: walked.count, by: max(1, (walked.count + n - 1) / n)).map { walked[$0] }; return zip(few, ours(few)).first { $1 == true }?.0 }; return look(12) ?? look(60) ?? (s == .unknown ? a : nil) /* 哪儿都问不出来：回起点。那里按下以前刚认过是它自己的 */ }() // 先抽十来处看；一处都没有，再细看一遍（按着鼠标，不能一点一点全问）
    if let goal { for j in 1...12 { if hushed() { break }; try firm(); let t = CGFloat(j) / 12, p = j == 12 ? goal : CGPoint(x: z.x + (goal.x - z.x) * t, y: z.y + (goal.y - z.y) * t); if on(p) { if !I.mouse(.leftMouseDragged, p, flags: flags) { if hushed() { break }; try must(false) }; q = p }; usleep(3000) }
      if q != goal { try firm(); I.lastly(goal); try must(I.mouse(.leftMouseDragged, goal, flags: flags)); q = goal; usleep(30_000) } } // 一下跳过去的，多等一会儿让对方跟上
    try firm(); let h: Drop = q == a ? start() : goal == nil ? .alien : ours([q]).first.map { $0.map { $0 ? .own : .alien } ?? .unknown } ?? .alien; try must(I.mouse(.leftMouseUp, q, flags: flags)) { if let b = px(q) { did.also(["droppedAt": b]) }
      did.doubt(why + (h == .unknown ? q == a ? ", so it was dragged back and let go where it started, but whose window is there now could not be checked, so it may have landed on a different window" : ", so it was dragged partway back, but whose window is there now could not be checked, so it may have landed on a different window; look where it ended up" : h == .same ? ", so it was dragged back and let go where it started" : h == .alien ? ", and what is at \(q == a || goal == nil ? "the starting point now" : "the point it was dragged back to") is not this app's window either, so it was let go right there and may have landed on a different window" : q == a ? ", so it was dragged back, but another window of this app had come up over the starting point too, so it may have landed on a different window" : ", and the starting point \(s == .unknown ? "could not be checked" : "is covered too"), so it was dragged partway back and let go over this app's own window, not where it started; look where it ended up")) } }
  // 起拖以前要知道按在了谁上。清单慢的那几次，头一问说还是那扇就先拖：在原地按上半秒，有的 App 会当成长按
  func drag(_ ps: [CGPoint], rests: [Double] = [], flags: CGEventFlags = [], sure: () throws -> Void = {}, kept: @escaping (Peek) -> Bool? = { $0.heard(true); return true }, landed: (Bool) -> Drop = { _ in .same }, home: () -> Drop = { .same }, ours: ([CGPoint]) -> [Bool?] = { _ in [] }) throws { var walked: [CGPoint] = []; guard let a = ps.first, let z = ps.last, ps.count > 1 else { return }; let (hops, nap) = Self.plan(ps, rests, pace); try place(a); I.settled(Fingers.left); try sure(); try must(I.mouse(.leftMouseDown, a, flags: flags)); do { did.part(spot(a, ["points": 0, "of": ps.count - 1])); let eye = Peek(kept); eye.wait(Self.most); eye.first(300); if !tell(eye.last(), "the press", down: true) { try must(I.mouse(.leftMouseUp, a, flags: flags)); return }; Lag.of("nap") { usleep(30_000) }
    func hold(_ i: Int) throws { if rests.indices.contains(i) { try rest(rests[i]) } }; try hold(0)
    for (i, (a, b)) in zip(ps, ps.dropFirst()).enumerated() { let k = hops[i]
      for j in 1...k { try live(); let t = CGFloat(j) / CGFloat(k), q = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t); if on(q) { try must(I.mouse(.leftMouseDragged, q, flags: flags)); walked.append(q); did.part(spot(q, ["points": j == k ? i + 1 : i, "of": ps.count - 1])) }; usleep(nap) }; try hold(i + 1) }
    try live(); let at = landed(false); if at == .alien { try back(z, a, walked, flags, "another app's window came up over the drop point", home, ours); return }
    try must(I.mouse(.leftMouseUp, z, flags: flags)) { let h = at == .same ? landed(true) : at; if h == .unknown { did.doubt("whose window is at the drop point could not be checked, so it may have been dropped on a different window") } else if h != .same { did.doubt("the window at the drop point was not the one checked before, so it may have been dropped on a different window") } } } catch { var why = error
      // 他开口时正停在别的 App 上：多拖一下回到自己窗口里再松。喊停、他动手的不走这里，当场松
      if (error as? Fail)?.code == "owner_speaking", I.button, let one = ours([I.last]).first { let mine = one ?? ours([I.last]).first.flatMap { $0 } /* 没答上来就再问一次 */; if mine == nil { did.doubt("the owner started speaking in the middle of the drag, and it could not be checked whose window was under it, so it may have been let go on a different window") }
        if mine == false { do { try back(I.last, a, walked, flags, "the owner started speaking while this was over another app's window", home, ours) } catch { why = error } } }
      I.releaseAll(); if let q = I.dropped, let b = px(q) { did.also(["droppedAt": b]) }; throw why } } // 半路断了：先松手，再说清楚松在哪儿。那里不一定是我们最后走到的地方
  // 每一段分几小步、每小步隔多少微秒。按住满 10 秒会被看门狗强制松开，所以路再长也要在那之前走完
  static func plan(_ ps: [CGPoint], _ rests: [Double], _ pace: Pace) -> (hops: [Int], nap: UInt32) { let d = zip(ps, ps.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }, step = max(6, d.reduce(0, +) / 1000), hops = d.map { max(2, Int($0 / step)) }
    return (hops, UInt32(max(300, min(pace.stroke, (6500 - min(3000, rests.reduce(0, +))) / Double(max(1, hops.reduce(0, +)))) * 1000))) }
  // 正数往下、往右
  func scroll(_ p: CGPoint, dy: Int, dx: Int = 0, sure: () throws -> Void = {}, kept: () -> Bool = { true }) throws { try place(p); try sure(); var y = dy, x = dx
    while y != 0 || x != 0 { try live(); let d = max(-60, min(60, y)), e = max(-60, min(60, x)); try must(I.wheel(Int32(-d), Int32(-e))); y -= d; x -= e; did.part(["dy": dy - y, "ofDy": dy, "dx": dx - x, "ofDx": dx]); usleep(8000) }
    if !kept() { did.doubt("the window under the pointer changed while scrolling, so part of it may have scrolled a different window") } }
  // pid 不是 0 就只发给那一个进程。every：隔两个字看一眼光标还在不在原来的框里；对方答得慢就隔八个，跑掉最多错几个字
  func type(_ s: String, to pid: pid_t = 0, every: (Int) throws -> Void = { _ in }) throws { let n = s.count, nap = UInt32(pace.letter(n) * 1000); var gap = 2
    for (i, c) in s.enumerated() { try live(); if i % gap == 0 { let t = mono(); try every(i); gap = mono() - t > 8 ? 8 : 2 }; try must(I.unicode(String(c), to: pid)); did.part(["typed": i + 1, "of": n]); usleep(nap) } }
  func key(_ c: CGKeyCode, _ mods: [(CGKeyCode, CGEventFlags)] = [], flags: CGEventFlags = [], ms: Double = 0, to pid: pid_t = 0) throws { var f = flags; try live(); for m in mods { f.insert(m.1); try must(I.key(m.0, true, f, to: pid)) }
    try must(I.key(c, true, f, to: pid)); did.touch(); usleep(15_000); let t = mono(); while mono() - t < ms { did.part(["heldMs": Int(mono() - t), "of": Int(ms)]); try live(); usleep(10_000) }
    try must(I.key(c, false, f, to: pid)); for m in mods.reversed() { f.remove(m.1); if !I.key(m.0, false, f, to: pid), let r = I.refusal() { taken(r) } } } }

// 测试版默认碰不到真鼠标真键盘，也抢不了前台。要他亲口定好时间，把截止时刻（两小时以内）写进环境变量才放行；“几秒没动”不算同意。正式版不受这一条限制
enum Real {
  #if TESTING
  private static let l = NSLock(); private static var n = 0
  static func drop() { l.withLock { n += 1 } }; static var dropped: Int { l.withLock { n } } // 没有假接收端、也没有许可，却想发真事件的次数。自检跑完要是不等于零，就算没过
  static var ok: Bool { allows(getenv("DESKPILOT_REAL_INPUT_UNTIL").map { String(cString: $0) }) }
  static func allows(_ s: String?) -> Bool { guard let s, let t = Double(s) else { return false }; let n = Date().timeIntervalSince1970; return n < t && t < n + 7200 } // 单独拆出来，自检直接喂字，不用真去设那个变量
  #else
  static let ok = true
  #endif
  static func check() throws { if !ok { throw Fail("测试版没有拿到用真鼠标真键盘的许可，没有动", "no_real_input") } } }

// 连续画面 + 动作提议的规矩，写成一台状态机。只管“此刻许不许”，不管怎么截图、怎么联网、怎么动手：画面是占位的泛型，时间由外面给。
// 只在离线检查里编译。没有接到小窗、没有接到 NativeAV：那边收到 toolCall 仍然当场断开。
// 默认谁提的动作都拒绝（allow 不给就是只读）。
//
// 三样东西各有各的代号，动手前全部对一遍：
//   连接 link：断过、重连过，旧连接迟到的回话一律不理；
//   绑定 binding：换了窗口、重新授权，旧窗口的画面和按旧画面提的动作全作废；
//   轮次 turn：他说了新话、停、暂停、接管、模型那边被打断，都换一轮，上一轮提的动作作废。
// 里面的毫秒数都是自拟的，没有用真服务量过。
import Foundation

final class LiveTurn<Image> {
  struct Limits { var frame = 1_500.0 /* 一帧等着发，超过这么久就不发了 */, basis = 4_000.0 /* 提动作时依据的那一帧最多多旧 */, send = 2_000.0 /* 一帧发这么久还没完，当连接卡死 */, offer = 3_000.0 /* 提了这么久还没动手，作废 */, run = 10_000.0 /* 一次动作最长 */; var waits = false /* 模型提完动作就停下等结果、一次提的几个在同一条消息里来：官方文档的写法，没用真服务量过，所以默认不信，要等它那句收尾、再问一次才认下一轮。量过成立再设 true，每个动作少等一轮 */ }
  struct Frame { let id: UInt64, binding: UInt64, window: UInt32, taken: Double, image: Image }
  enum Block: Hashable, CaseIterable { case paused, owner, stopped } // 三样各放各的：谁拦的谁来放，别人放不开
  enum No: String { case readOnly = "read_only", busy, unseen = "no_frame_seen", stale = "stale_frame", window = "window_changed", turn = "turn_over", blocked, expired, cancelled, link = "link_closed" }
  enum Done: Equatable { case nothing(No) /* 一点没动 */, partial(No) /* 动了一半 */, sent /* 都发出去了，还没看到生效 */, seen /* 后来的画面里看到了 */ }
  struct Reply: Equatable { let id: String, done: Done }
  // 几个时刻分开记，谁也不能代替谁：定下来要动、第一下和最后一下发出去、动手的函数返回、拍到变化的那一帧、那一帧送到模型
  struct Marks { var offered = 0.0, committed = 0.0, first: Double?, last: Double?, returned: Double?, changedFrame: UInt64?, changedTaken: Double?, changedSent: Double? }
  struct Report { let id: String, binding: UInt64; var done: Done, marks: Marks }
  enum Commit: Equatable { case go(UInt64), wait /* 他正说着：没说新话的话，说完还能接着 */, no([Reply]) }
  private struct Offer { let id: String, what: String, binding: UInt64, turn: UInt64, basis: Seen, at: Double }
  private struct Seen { let id: UInt64, binding: UInt64, taken: Double, sent: Double }
  private struct Run { let token: UInt64, offer: Offer; var marks: Marks, halt: No?, pieces = 0 }

  private let l = NSLock(), limits: Limits, allow: ((String) -> Bool)?
  private var serial: UInt64 = 0, link: UInt64 = 0, binding: UInt64 = 0, turn: UInt64 = 0, moves: UInt64 = 0, tokens: UInt64 = 0, lastFrame: UInt64 = 0
  private var window: UInt32?, slot: Frame?, sending: (f: Frame, link: UInt64, at: Double)?, delivered: Seen?, basis: Seen?
  private var lastTaken = -Double.infinity, need = -Double.infinity // need：这一刻以后拍的才算数。动过手、他动过、恢复过，都往后挪
  private var known: [UInt64: (taken: Double, binding: UInt64, sent: Double?)] = [:]
  private var voices: Set<UInt64> = [], blocks: Set<Block> = [], offer: Offer?, run: Run?, answered: Set<String> = [], report_: Report?
  // 协议不给回话编号，只能自己数。按官方文档的写法：送一次话，回一轮，末了来一个“说完”；被我们新送的话打断的那一轮，也是先“被打断”再“说完”。没用真服务验证过
  private var due = 0 // 送出去的话，还有几轮没说完。只有剩最后一轮的时候，冒出来的字才是在答最新那次
  private var owed = true, calls: Set<String> = [] // owed：有新情况（他的话、停过、换过窗口）还没告诉它。calls：这一轮里它提的、还没回结果的动作。两样各销各的
  private var spoke = false, stale = false // spoke：这一轮出过字了。stale：打断的时候它正说到一半，那半句的尾巴不算数
  private var given: Seen? // 送话那一刻已经送到的最新一帧。它这一轮最多只敢当看过这一帧：后来才到的，说不准它看没看
  private(set) var replaced = 0, aged = 0 // 背压：被更新的一帧顶掉的、等太久没发的
  #if LIVE_TURN_TEST
  var trace: ((String, UInt64, Double) -> Void)? // 在锁里按先后记：测试拿它另外核一遍
  private func note(_ s: String, _ n: UInt64 = 0, _ t: Double = 0) { trace?(s, n, t) }
  #else
  private func note(_ s: String, _ n: UInt64 = 0, _ t: Double = 0) {}
  #endif
  init(_ limits: Limits = .init(), allow: ((String) -> Bool)? = nil) { self.limits = limits; self.allow = allow }
  var report: Report? { l.withLock { report_ } }
  var connectedLink: UInt64 { l.withLock { link } } // 0：没连着
  var state: String { l.withLock { run != nil ? "running" : offer != nil ? "offered" : "idle" } }

  // 了结一个提议。每个提议只了结一次，不会有两份回话
  private func settle(_ no: No) -> [Reply] { guard let o = offer else { return [] }; offer = nil; answered.insert(o.id); report_ = Report(id: o.id, binding: o.binding, done: .nothing(no), marks: Marks(offered: o.at)); note("了结", o.basis.id); return [Reply(id: o.id, done: .nothing(no))] }
  // 有事打断：排着的作废，手上的不许再发下一下。已经发出去的收不回来，由 finish 照实报
  private func disturb(_ no: No, newTurn: Bool = true) -> [Reply] { moves &+= 1; if run != nil, run!.halt == nil { run!.halt = no }; guard newTurn else { return [] }; anew(); return settle(no) }
  private func anew() { next(); owed = true }
  private func next() { turn &+= 1; basis = nil; given = nil; if spoke { stale = true }; spoke = false }

  // —— 连接 ——
  func connect() -> (link: UInt64, replies: [Reply]) { l.withLock { let r = cut(); serial &+= 1; link = serial; answered = []; due = 0; owed = true; calls = []; stale = false; spoke = false; given = nil; note("连上", link); return (link, r) } }
  private func cut() -> [Reply] { guard link != 0 else { return [] }; let r = disturb(.link); link = 0; sending = nil; slot = nil; delivered = nil; note("断开"); return r } // 重连以后从头来：旧动作不接着做，旧画面不补发
  @discardableResult func drop(_ k: UInt64) -> [Reply] { l.withLock { k == link ? cut() : [] } }
  // —— 窗口 ——
  func bind(_ w: UInt32?) -> (binding: UInt64, replies: [Reply]) { l.withLock { let r = disturb(.window); binding &+= 1; window = w; slot = nil; delivered = nil; lastTaken = -.infinity; note("绑定", binding); return (binding, r) } }
  // —— 画面进来：只留最新一帧，旧的直接顶掉，不排队 ——
  @discardableResult func push(_ image: Image, binding b: UInt64, window w: UInt32, taken: Double, now: Double) -> UInt64? { l.withLock {
    guard b == binding, w == window, taken.isFinite, taken <= now + 2, now - taken <= limits.frame, taken > lastTaken, !quiet else { return nil }
    lastTaken = taken; lastFrame &+= 1; if slot != nil { replaced += 1 }; slot = Frame(id: lastFrame, binding: b, window: w, taken: taken, image: image)
    known[lastFrame] = (taken, b, nil); if lastFrame > 256 { known[lastFrame - 256] = nil }; note("收帧", lastFrame, taken); return lastFrame } }
  // 停着、暂停着不往外送画面，和连续看屏现在的规矩一样。他在说话、我们在动手，画面照送
  private var quiet: Bool { blocks.contains(.paused) || blocks.contains(.stopped) }
  // —— 画面出去：同时只有一帧在路上 ——
  func next(_ now: Double) -> Frame? { l.withLock { guard link != 0, sending == nil, !quiet, let f = slot else { return nil }; slot = nil
    guard now - f.taken <= limits.frame else { aged += 1; note("过期", f.id); return nil }; sending = (f, link, now); note("发帧", f.id, now); return f } }
  @discardableResult func sent(_ id: UInt64, link k: UInt64, ok: Bool, now: Double) -> [Reply] { l.withLock { guard k == link, let s = sending, s.f.id == id else { return [] }; sending = nil
    guard ok else { return cut() }; note("到了", id); guard s.f.binding == binding else { return [] } // 发到一半换了窗口：不算模型看过新窗口
    delivered = Seen(id: id, binding: s.f.binding, taken: s.f.taken, sent: now); known[id]?.sent = now; note("送到", id, now)
    if report_?.marks.changedFrame == id { report_?.marks.changedSent = now }; return [] } }
  // —— 模型说话 ——
  // 模型开始出这一轮的第一个字（或第一个提议）时叫。协议不说它看到了哪一帧，只能往保守里算：送话的时候已经送完的那一帧
  func began(_ k: UInt64) { l.withLock { guard k == link, k != 0, due == 1, !owed, calls.isEmpty, !stale, !spoke else { return }; spoke = true; basis = given; note("模型开口", basis?.id ?? 0) } }
  func ended(_ k: UInt64) { l.withLock { guard k == link else { return }; due = max(0, due - 1); basis = nil; spoke = false; stale = false; calls = []; note("模型说完") } }
  // 是我们新送的话打断的，新情况它已经收到了；不是的话（due 只剩它自己这一轮），当有我们不知道的新情况
  @discardableResult func interrupted(_ k: UInt64) -> [Reply] { l.withLock { guard k == link else { return [] }; let r = disturb(.turn, newTurn: false) + settle(.turn); let g = given; next(); if due <= 1 { owed = true } else { given = g }; note("模型被打断"); return r } }
  // 送话给模型。result：这是它提的哪个动作的结果，它接着原来那一轮说；不填就是另起一轮（他的新话、恢复以后的现状）
  func asked(_ k: UInt64, result id: String? = nil) { l.withLock { guard k == link, k != 0 else { return }
    if let id { guard limits.waits, calls.remove(id) != nil, calls.isEmpty, due == 1 else { return } } else { owed = false; due += 1 } // 那一轮早完了才送到的结果，不算它又看了一眼
    given = delivered; note(id != nil ? "送结果" : "送话", given?.id ?? 0) } }
  // 同时只许一个：前一个没了结，后来的当场回绝。同一个编号再来一次，不理，也不再回话
  func propose(_ k: UInt64, id: String, _ what: String, now: Double) -> [Reply] { l.withLock {
    guard k == link, k != 0, !answered.contains(id), offer?.id != id, run?.offer.id != id else { return [] }; note("模型提动作", limits.waits ? 1 : 0)
    if limits.waits { spoke = false }; if !calls.isEmpty { stale = true }; calls.insert(id) // 结果送回去以前，它再说什么都不算新一轮。一次提了好几个的，说不准它等不等齐，这一轮剩下的都不认
    func no(_ x: No) -> [Reply] { answered.insert(id); note("回绝"); return [Reply(id: id, done: .nothing(x))] }
    guard let allow, allow(what) else { return no(.readOnly) }; guard offer == nil, run == nil else { return no(.busy) }
    if let x = why(basis, now) { return no(x) }
    offer = Offer(id: id, what: what, binding: binding, turn: turn, basis: basis!, at: now); note("提议", basis!.id, now); return [] } }
  @discardableResult func cancel(_ k: UInt64, id: String) -> [Reply] { l.withLock { guard k == link else { return [] }; if offer?.id == id { return settle(.cancelled) }; if run?.offer.id == id, run!.halt == nil { run!.halt = .cancelled; moves &+= 1 }; return [] } }
  private func why(_ b: Seen?, _ now: Double) -> No? { if !blocks.isEmpty || !voices.isEmpty { return .blocked }; if window == nil { return .window }; guard let b else { return .unseen }; if b.binding != binding { return .window }; return b.taken <= need || now - b.taken > limits.basis ? .stale : nil }

  // —— 动手：先领号，外面去核对真窗口，最后认号。认号那一刻就是界线 ——
  func stamp() -> UInt64? { l.withLock { voices.isEmpty && blocks.isEmpty ? moves : nil } }
  func commit(_ id: String, _ stamp: UInt64?, now: Double) -> Commit { l.withLock {
    guard let o = offer, o.id == id, run == nil else { return .no([]) }
    if now - o.at > limits.offer { return .no(settle(.expired)) }
    if !voices.isEmpty { return .wait }
    if o.binding != binding { return .no(settle(.window)) }; if o.turn != turn { return .no(settle(.turn)) }; if let x = why(o.basis, now) { return .no(settle(x)) }
    guard let stamp, stamp == moves else { return .wait } // 核对的工夫有过动静：重新领号、重新核对
    offer = nil; tokens &+= 1; run = Run(token: tokens, offer: o, marks: Marks(offered: o.at, committed: now), halt: nil); note("认号", o.basis.id, now); return .go(tokens) } }
  // 每发一下之前都问。拦过一次，这次动作就到此为止：说完了也不接着发，免得把旧动作从半截续下去
  func go(_ token: UInt64, now: Double) -> Bool { l.withLock { guard run?.token == token, run!.halt == nil, voices.isEmpty, blocks.isEmpty else { return false }
    if now - run!.marks.committed > limits.run { run!.halt = .expired; return false }
    run!.pieces += 1; if run!.marks.first == nil { run!.marks.first = now }; run!.marks.last = now; note("发一下", token, now); return true } }
  // whole：该发的都发完了。没发完就照实说做了一半。以后要再动手，得先看过这一刻以后拍的画面
  func finish(_ token: UInt64, whole: Bool, now: Double) -> [Reply] { l.withLock { guard let r = run, r.token == token else { return [] }; run = nil; need = max(need, now); next(); moves &+= 1; answered.insert(r.offer.id)
    if due != 1 || !calls.contains(r.offer.id) { owed = true } // 换了连接、那一轮说完了、又有新话排着：这个结果没法再当“这一轮的动作结果”送回去了，算有新情况没告诉它
    let done: Done = whole && r.pieces > 0 ? .sent : r.pieces > 0 ? .partial(r.halt ?? .cancelled) : .nothing(r.halt ?? .cancelled); var m = r.marks; m.returned = now
    report_ = Report(id: r.offer.id, binding: r.offer.binding, done: done, marks: m); note("做完", token, now); return [Reply(id: r.offer.id, done: done)] } }
  // 外面看过第 id 帧，说 action 那个动作预期的变化已经出现。只认手上这份报告，早一个动作迟到的效果不会记到后一个头上。只有最后一下发出去以后拍的才算；同一窗口才算
  @discardableResult func observe(_ id: UInt64, action: String, now: Double) -> Bool { l.withLock { guard let r = report_, r.id == action, r.done == .sent, let f = known[id], f.binding == r.binding, f.binding == binding, let last = r.marks.last, f.taken > last else { return false }
    report_!.done = .seen; report_!.marks.changedFrame = id; report_!.marks.changedTaken = f.taken; report_!.marks.changedSent = f.sent /* 就是这一帧送到的时刻；还没送到就空着 */; note("见效", id, f.taken); return true } }

  // —— 他 ——
  func open(_ v: UInt64) { l.withLock { voices.insert(v); _ = disturb(.blocked, newTurn: false); note("开口", v) } } // 只拦，不作废：也许只是咳一声
  func close(_ v: UInt64, words: Bool, now: Double) -> [Reply] { l.withLock { guard voices.remove(v) != nil else { return [] }; note(words ? "说完有话" : "说完没话", v); return words ? disturb(.turn) : [] } } // 只放这一句
  func block(_ b: Block) -> [Reply] { l.withLock { blocks.insert(b); if quiet { slot = nil }; note("拦 \(b)"); return disturb(.blocked) } }
  func unblock(_ b: Block, now: Double) { l.withLock { guard blocks.remove(b) != nil else { return }; need = max(need, now); moves &+= 1; note("放 \(b)", 0, now) } }
  // —— 钟 ——
  func tick(_ now: Double) -> [Reply] { l.withLock { if let s = sending, now - s.at > limits.send { return cut() }; if let o = offer, now - o.at > limits.offer { return settle(.expired) }; if let r = run, r.halt == nil, now - r.marks.committed > limits.run { run!.halt = .expired }; return [] } }
}

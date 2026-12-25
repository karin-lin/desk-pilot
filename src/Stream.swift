// 边收边做：模型的回答是一个字一个字到的，每说完整一步就先交出来做，不等整段说完。
import Foundation

// 从 {"steps":[{…},{…}],"say":…} 里逐个取出步骤。按字节走、只认最外层的 steps，所以引号里的括号、转义、中文、代码块围栏都不会看错。
// 有一处看不懂就再也不往外交，绝不猜；整段到齐后还要和一次性解析的结果对一遍账（Reply.end）
struct Steps {
  private enum Want { case key, colon, value, comma }
  private(set) var all: [[String: Any]] = [], broken = false
  private var cur: [UInt8] = [], depth = 0, quoted = false, esc = false, key = "", want = Want.key, seen = false, inside = false, gap = true, shut = false // cur：正在收的那个键名或那一步
  mutating func feed(_ s: String) { for c in s.utf8 { if broken || shut { return }; take(c) } }
  private mutating func take(_ c: UInt8) {
    let ch = Character(UnicodeScalar(c)), step = inside && depth >= 3
    if depth == 0 { if ch == "{" { depth = 1 }; return } // 前面的客套话和围栏跳过
    if step || quoted { cur.append(c) }
    if quoted {
      if esc { esc = false } else if ch == "\\" { esc = true } else if ch == "\"" { quoted = false
        if depth == 1, want == .key { guard let k = try? JSONSerialization.jsonObject(with: Data(cur), options: .fragmentsAllowed) as? String else { broken = true; return }; key = k; want = .colon } else if depth == 1 { want = .comma } }
      return }
    if [" ", "\n", "\r", "\t"].contains(ch) { return }
    if depth == 1 { // 最外层：键、冒号、值、逗号
      switch ch {
      case "\"": if want == .key || want == .value { quoted = true; cur = [c] } else { broken = true }
      case ":": if want == .colon { want = .value } else { broken = true }
      case ",": if want == .comma { want = .key } else { broken = true }
      case "}": shut = true
      case "{", "[": if want != .value { broken = true; return }; depth = 2; if key == "steps" { if ch != "[" || seen { broken = true }; seen = true; inside = true; gap = true }
      default: if want == .value || want == .comma { want = .comma } else { broken = true } } // 数字、true、false、null
      return }
    if inside, depth == 2 { // 步骤和步骤之间：只能是逗号，而且每一步必须是一个对象
      switch ch {
      case "{": if gap { gap = false; cur = [c]; depth = 3 } else { broken = true }
      case ",": if gap { broken = true } else { gap = true }
      case "]": inside = false; depth = 1; want = .comma
      default: broken = true }
      return }
    switch ch {
    case "\"": quoted = true
    case "{", "[": depth += 1
    case "}", "]": depth -= 1
      if step, depth == 2 { if let s = try? JSONSerialization.jsonObject(with: Data(cur)) as? [String: Any] { all.append(s) } else { broken = true } } else if depth == 1 { want = .comma }
    default: break }
  }
}

// 先读版本，再检查条件。注册等待时在同一把锁下复查版本，避免漏掉其间的通知。
// 所有状态在锁内更新，锁外恢复等待者。每次等待有独立编号，超时、取消、主动通知只有一个能取走它。
final class ChangeSignal: @unchecked Sendable {
  private let lock = NSLock()
  private var version: UInt64 = 0, serial: UInt64 = 0
  private var waiting: [UInt64: CheckedContinuation<Void, Never>] = [:]
  var revision: UInt64 { lock.withLock { version } }

  func wake() {
    let pending = lock.withLock {
      version &+= 1
      let pending = waiting
      waiting = [:]
      return pending
    }
    for c in pending.values { c.resume() }
  }

  private func resume(_ id: UInt64) {
    let pending = lock.withLock { waiting.removeValue(forKey: id) }
    pending?.resume()
  }

  func waitForChange(since observed: UInt64, timeoutMS: Int = 8) async throws {
    try Task.checkCancellation()
    guard timeoutMS > 0 else { return }
    let deadline = DispatchTime.now() + .milliseconds(timeoutMS)
    let id = lock.withLock { serial &+= 1; return serial }
    await withTaskCancellationHandler {
      await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
        let registered = lock.withLock {
          guard version == observed, !Task.isCancelled else { return false }
          waiting[id] = c
          return true
        }
        guard registered else { c.resume(); return }
        DispatchQueue.global().asyncAfter(deadline: deadline) { [self] in resume(id) }
      }
    } onCancel: { self.resume(id) }
    try Task.checkCancellation()
  }
}

// 每问独立的发送许可。仅在真正写出前可撤回；一旦领走，即使写入失败也不能猜测是否送达。
// TaskLocal 只沿本次 ask 传递，经过 ContextTurn 仍指向同一个请求，不按队首猜哪一问。
final class SendPermit: @unchecked Sendable {
  static let current = TaskLocal<SendPermit?>(wrappedValue:nil)
  private let lock = NSLock()
  private var posted = false, withdrawn = false
  private var onWithdraw: (() -> Void)?
  func waiting(_ cancel: @escaping () -> Void) {
    let revoked = lock.withLock {
      if !withdrawn && !posted { onWithdraw = cancel }
      return withdrawn
    }
    if revoked { cancel() }
  }
  func claim() -> Bool {
    lock.withLock {
      guard !withdrawn else { return false }
      posted = true; onWithdraw = nil; return true
    }
  }
  func withdraw() {
    let cancel: (() -> Void)? = lock.withLock {
      guard !posted, !withdrawn else { return nil }
      withdrawn = true; defer { onWithdraw = nil }; return onWithdraw
    }
    cancel?()
  }
  var committed: Bool { lock.withLock { posted } }
}

// 一轮回答：那头一边说，这头一边取。可变状态都由 lock 保护，恢复等待者时已解锁。
final class Reply: @unchecked Sendable {
  enum Next { case step([String: Any]), wait, end }
  private let lock = NSLock(); let began = mono(); private var steps = Steps(), text = "", taken = 0, spoiled = false, over: Result<String, Error>?, json: [String: Any]?, _first: Int?, _ms: Int?
  private let permit = SendPermit()
  init(_ b: Thinker, _ msg: String, _ img: Data?) {
    Task.detached {
      do {
        let reply = try await SendPermit.current.withValue(self.permit) {
          try await b.ask(msg, image: img) { self.hear($0) }
        }
        self.end(.success(reply))
      } catch { self.end(.failure(error)) }
    }
  }
  func withdrawUnsent() {
    if lock.withLock({ over == nil && _first == nil && taken == 0 }) { permit.withdraw() }
  }
  var canRestartFresh: Bool {
    lock.withLock { over == nil && _first == nil && taken == 0 && !spoiled }
  }
  var clock: Int { Int(mono()-began) } // 从问出去算起，过了多少毫秒
  var first: Int? { lock.withLock { _first } } // 第一个字
  var ms: Int { lock.withLock { _ms } ?? clock } // 整段说完
  var done: Bool { lock.withLock { over != nil } }
  var void: Bool { lock.withLock { spoiled } } // 中途从头重说过，或者和最后整段对不上
  private let changes = ChangeSignal()
  var revision: UInt64 { changes.revision }
  func wake() { changes.wake() }
  func waitForChange(since observed: UInt64) async throws {
    try Task.checkCancellation()
    if !done { try await changes.waitForChange(since: observed) }
  }

  private func hear(_ s: String?) {
    defer { wake() }
    lock.withLock { if over != nil { return }
    // 同一问里重新开口（断线重试）：还没照着做就重新收；已经做了几步，就不再往下做，留到最后按对不上账处理
    guard let s else { if taken > 0 { spoiled = true } else { steps = Steps(); text = "" }; return }
    if _first == nil { _first = clock }; text += s; if !spoiled { steps.feed(s) } } }
  private func end(_ r: Result<String, Error>) {
    defer { wake() }
    lock.withLock { _ms = clock
    if case .success(let raw) = r {
      if raw.utf8.starts(with: text.utf8) { steps.feed(String(decoding: raw.utf8.dropFirst(text.utf8.count), as: UTF8.self)) } // 有时不给碎片，只给最后整段
      if let j = Agent.parse(raw), !spoiled, !steps.broken, (steps.all as NSArray).isEqual(to: j["steps"] as? [[String: Any]] ?? []) { json = j } else { spoiled = true } }
    // 只有确实未送出的请求可以按 ContextExpired 重新观察。已有输出就不能重放。
    if case .failure(let e) = r, e is ContextExpired, _first != nil || taken > 0 || permit.committed {
      over = .failure(Fail("会话已经开始回复，无法安全重试。请核对已执行的步骤。", "reply_started"))
    } else { over = r } } }
  func next() -> Next { lock.withLock {
    if case .failure? = over { return .end }
    if !spoiled, !steps.broken, taken < steps.all.count { taken += 1; return .step(steps.all[taken - 1]) }
    return over == nil ? .wait : .end } }
  // 说到现在为止，是不是和上次那段一字不差
  func echoes(_ last: String) -> Bool { lock.withLock { switch over { case .success(let raw)?: return raw == last; case .failure?: return false; case nil: return last.utf8.starts(with: text.utf8) } } }
  // 整段。json 为空 = 不是能用的 JSON，或者和边收边取的步骤对不上
  func whole() throws -> (raw: String, json: [String: Any]?) { try lock.withLock { (try over!.get(), json) } }
}

// 和 claude 命令行之间的那根线：一行一个 JSON。一次只有一问在路上，上一问没收尾，下一问先排着，所以上一轮的尾巴绝不会被当成下一轮的回答
// 仅在数据尚未写入传输层时抛出，允许不带历史图重新观察。
struct ContextExpired: Error {}
final class Wire {
  private final class Turn { var permit: SendPermit?; var posted: () -> Void = {}; var valid: () -> Bool = { true }; let line: Data, piece: (String?) -> Void; var give: ((Result<String, Error>) -> Void)?, said = "", at = DispatchTime.now()
    init(_ l: Data, _ p: @escaping (String?) -> Void, _ g: @escaping (Result<String, Error>) -> Void) { line = l; piece = p; give = g }
    func finish(_ r: Result<String, Error>) { let g = give; give = nil; g?(r) } }
  // pen：只管往管道里写。那头不读的时候写会堵住，跟别的事排在一条队上，“60 秒没有回答”和喊停就都轮不到了
  private let q = DispatchQueue(label: "brain"), pen = DispatchQueue(label: "brain.pen"), send: (Data) throws -> Void, patience: Double; private var buf = Data(), turns: [Turn] = []; private var dead: Error? { didSet { gone.withLock { _over = dead != nil } } }
  private let gone = NSLock(); private var _over = false; var over: Bool { gone.withLock { _over } } // 会话已经断了：不用等到问的时候才知道
  init(patience: Double = 60, _ send: @escaping (Data) throws -> Void) { self.patience = patience; self.send = send }
  func ask(_ line: Data, _ piece: @escaping (String?) -> Void) async throws -> String {
    try await ask(line, piece, valid: { true })
  }
  func ask(_ line: Data, _ piece: @escaping (String?) -> Void, valid: @escaping () -> Bool, posted: @escaping () -> Void = {}) async throws -> String {
    let permit = SendPermit.current.get()
    return try await withCheckedThrowingContinuation { c in q.async { [self] in
      if let dead { c.resume(throwing: dead); return }
      let t = Turn(line, piece) { c.resume(with: $0) }
      t.valid = valid; t.posted = posted; t.permit = permit
      turns.append(t)
      permit?.waiting { [weak self, weak t] in
        guard let self, let t else { return }
        self.q.async { self.withdrawQueued(t) }
      }
      watch(t); if turns.count == 1 { post(t) }
    } }
  }
  // 队首一旦开始写就必须等对应的 result，不能让迟到的回复落到下一问。
  private func withdrawQueued(_ t: Turn) {
    guard let i = turns.firstIndex(where: { $0 === t }), i > 0 else { return }
    turns.remove(at:i); t.finish(.failure(ContextExpired()))
  }
  private func post(_ t: Turn) {
    guard t.valid(), t.permit?.claim() != false else {
      turns.removeFirst()
      t.finish(.failure(ContextExpired()))
      while let next = turns.first {
        if next.give != nil { post(next); break }
        turns.removeFirst()
      }
      return
    }
    t.at = .now(); pen.async { [self] in if over { return } /* 排着没写的时候已经喊停、断线：不再发出去 */; do { try send(t.line); t.posted() } catch { q.async { self.drop(Fail("Claude 会话断了")) } } } }
  // 60 秒一点动静都没有才算没回答。不等了以后它还占着位置：迟到的那段要由它吞掉
  private func watch(_ t: Turn) { q.asyncAfter(deadline: t.at + patience) { [weak self, weak t] in guard let self, let t, t.give != nil else { return }; if t.at + self.patience > .now() { self.watch(t) } else { t.finish(.failure(Fail("Claude 60 秒没有回答"))) } } }
  private func drop(_ e: Error) { dead = dead ?? e; let all = turns; turns = []; for t in all { t.finish(.failure(dead!)) } }
  func cut(_ e: Error) { q.async { self.drop(e) } } // 会话断了，或者人喊停不等了：在等的全部立刻返回，之后再问也直接失败
  func feed(_ d: Data) { q.async { [self] in buf.append(d); while let i = buf.firstIndex(of: 10) { let l = Data(buf[buf.startIndex..<i]); buf = Data(buf[buf.index(after: i)...]); got(l) } } }
  private func got(_ l: Data) {
    guard let t = turns.first, let j = try? JSONSerialization.jsonObject(with: l) as? [String: Any] else { return }; t.at = .now()
    if j["type"] as? String == "result" { turns.removeFirst(); let s = j["result"] as? String ?? ""
      t.finish((j["is_error"] as? Bool) == true ? .failure(Fail(s.isEmpty ? "Claude 没有回答" : s, "claude_error")) : .success(s))
      while let n = turns.first { if n.give == nil { turns.removeFirst(); continue }; post(n); break }; return }
    // 整段字到齐后，命令行还要跑 0.3 秒左右的收尾钩子才报这一问结束。是完整的 JSON 就先交卷，但位置还占着，等它真结束了才放下一问。
    // 必须和一路收到的字一样：掉登录、额度挡住这类报错也长成一段回答，但它没有一路说过来，要等结束那行说明是出错
    if j["type"] as? String == "assistant", !t.said.isEmpty, let c = (j["message"] as? [String: Any])?["content"] as? [[String: Any]], c.last?["text"] as? String == t.said, Agent.parse(t.said) != nil { t.finish(.success(t.said)); return }
    guard t.give != nil, j["type"] as? String == "stream_event", let e = j["event"] as? [String: Any] else { return }
    switch e["type"] as? String {
    case "content_block_delta": if let d = e["delta"] as? [String: Any], d["type"] as? String == "text_delta", let s = d["text"] as? String, !s.isEmpty { t.said += s; t.piece(s) }
    case "message_start": again(t)
    case "content_block_start": if (e["content_block"] as? [String: Any])?["type"] as? String == "text" { again(t) } // 最后的整段只算最后一块字
    default: break } }
  private func again(_ t: Turn) { if !t.said.isEmpty { t.said = ""; t.piece(nil) } }
}

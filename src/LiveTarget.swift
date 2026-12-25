import Foundation

// DeskLab 一张列表、一次连接对应一个实例。只处理内存中的行号和稳定 ID。
// 画面和语音时间均为本地单调时钟的毫秒数。模型不能指定行号、坐标或窗口。
final class LiveTarget: @unchecked Sendable {
  enum Action: String { case point, select }
  enum Stage { case waiting, show, discard }

  struct Call {
    static let name = "propose_target"
    let id: String, action: Action, targetID: String
    init?(_ value: Any?) {
      guard let root = value as? [String: Any], root.count == 1,
            let calls = root["functionCalls"] as? [[String: Any]], calls.count == 1,
            let call = calls.first, call.count == 3, call["name"] as? String == Self.name,
            let id = call["id"] as? String, Self.identifier(id),
            let args = call["args"] as? [String: Any], args.count == 2,
            let verb = args["action"] as? String, let action = Action(rawValue: verb),
            let target = args["targetID"] as? String, Self.identifier(target) else { return nil }
      self.id = id; self.action = action; targetID = target
    }
    fileprivate static func identifier(_ text: String) -> Bool {
      (1...128).contains(text.utf8.count) && text.utf8.allSatisfy {
        (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) ||
          $0 == 45 || $0 == 95 || $0 == 46
      }
    }
  }

  // 在发给模型前由本地保存。旧回合的迟到回复不能借新回合的语音作证。
  final class Cue: Sendable {
    let onset: Double, frameAt: Double, ids: [String]
    fileprivate init(_ onset: Double, _ frame: Frame) {
      self.onset = onset; frameAt = frame.at; ids = frame.ids
    }
    var declaration: [String: Any] {
      let fields: [String: Any] = [
        "action": ["type": "STRING", "enum": ["point", "select"]],
        "targetID": ["type": "STRING", "enum": ids]
      ]
      return ["name": Call.name, "parameters": [
        "type": "OBJECT", "properties": fields, "required": ["action", "targetID"]
      ] as [String: Any]]
    }
  }
  final class Proposal: Sendable {
    let call: Call, at: Double
    fileprivate init(_ call: Call, _ at: Double) { self.call = call; self.at = at }
  }
  final class Hit: Sendable {
    let action: Action, id: String, row: Int, frameAt: Double
    fileprivate init(_ call: Call, _ frame: Frame, _ index: Int) {
      action = call.action; id = call.targetID; row = index; frameAt = frame.at
    }
  }
  fileprivate struct Frame { let ids: [String], at: Double }
  private let known: Set<String>, lock = NSLock()
  private var history: [Frame] = [], seen: Set<String> = []
  private var cue: Cue?, pending: Proposal?, claimed: Hit?, spoken: (Action, String)?
  private var lastOnset = -1.0, lastFrame = -1.0, lastNow = -1.0
  private static let frameAge = 1600.0, turnAge = 6500.0, approvalAge = 5500.0

  init(knownIDs: Set<String>) { known = knownIDs }

  private func clear() { cue = nil; pending = nil; claimed = nil; spoken = nil }
  // 接管、失焦、断线后不能再用接管前的旧列表给下一句作证。
  func cancel() { lock.withLock { clear(); history.removeAll() } }

  // 新快照的顺序就是可见行顺序。拒绝无法唯一定位的整个快照，不能退回上一张。
  @discardableResult func frame(_ ids: [String], at time: Double) -> Bool {
    lock.withLock {
      guard time.isFinite, time >= 0, time > lastFrame else {
        clear(); history.removeAll(); return false
      }
      lastFrame = time
      guard (1...100).contains(ids.count), Set(ids).count == ids.count,
            ids.allSatisfy({ Call.identifier($0) && known.contains($0) }) else {
        clear(); history.removeAll(); return false
      }
      if claimed != nil || (cue.map { time <= $0.onset } ?? false) { clear() }
      history.removeAll { time - $0.at >= Self.frameAge }
      if history.count >= 128 { history.removeFirst() }
      history.append(Frame(ids: ids, at: time))
      return true
    }
  }

  // 开口时间可能比本地检测回调早。只使用开口前已有的最后一张，不能借用之后出现的画面。
  @discardableResult func began(_ onset: Double) -> Cue? {
    lock.withLock {
      guard onset.isFinite, onset >= 0, onset > lastOnset else { return nil }
      clear(); lastOnset = onset
      guard let anchor = history.last(where: { $0.at <= onset }),
            onset - anchor.at < Self.frameAge else { return nil }
      let ticket = Cue(onset, anchor)
      cue = ticket
      return ticket
    }
  }

  // 只接受明确的本地定稿。序数在开口那张图上解析一次，此后只按 ID 追踪。
  private static func intent(_ words: String, ids: [String]) -> (Action, String)? {
    guard words.utf8.count <= 256 else { return nil }
    var text = words.trimmingCharacters(in: .whitespacesAndNewlines)
    if let last = text.last, "。！!.".contains(last) { text.removeLast() }
    for prefix in ["请帮我", "帮我", "请", "改成", "改为"] where text.hasPrefix(prefix) {
      text.removeFirst(prefix.count); break
    }
    let action: Action
    if text.hasPrefix("指向") { action = .point }
    else if text.hasPrefix("选中") { action = .select }
    else { return nil }
    let target = text.dropFirst(2).trimmingCharacters(in: .whitespaces)
    if ids.contains(target) { return (action, target) }
    guard target.hasPrefix("第"), let unit = target.last, "项行个".contains(unit) else { return nil }
    let number = String(target.dropFirst().dropLast())
    let han = ["零","一","二","三","四","五","六","七","八","九"]
    func ordinal(_ n: Int) -> String {
      if n == 100 { return "一百" }
      if n < 10 { return han[n] }
      return (n < 20 ? "" : han[n / 10]) + "十" + (n % 10 == 0 ? "" : han[n % 10])
    }
    guard let i = ids.indices.first(where: { number == String($0 + 1) || number == ordinal($0 + 1) }) else { return nil }
    return (action, ids[i])
  }

  func final(_ onset: Double, _ words: String) {
    lock.withLock {
      guard let cue, cue.onset == onset else { return }
      guard let intent = Self.intent(words, ids: cue.ids) else { clear(); return }
      if let spoken, spoken != intent { clear(); return }
      spoken = intent
    }
  }

  private func fresh(_ now: Double) -> Bool {
    guard now.isFinite, now >= lastNow, let cue, now >= cue.onset, now - cue.onset < Self.turnAge,
          let frame = history.last, now >= frame.at, now - frame.at < Self.frameAge else { return false }
    lastNow = now
    return true
  }

  func propose(_ call: Call, for ticket: Cue, now: Double) -> Proposal? {
    lock.withLock {
      guard seen.count < 1024, seen.insert(call.id).inserted, cue === ticket, pending == nil else { return nil }
      guard fresh(now), ticket.ids.contains(call.targetID) else { clear(); return nil }
      if let spoken, spoken != (call.action, call.targetID) { clear(); return nil }
      let p = Proposal(call, now)
      pending = p
      return p
    }
  }

  private func inspect(_ p: Proposal, now: Double) -> Stage {
    guard pending === p, claimed == nil else { return .discard }
    guard fresh(now), now - p.at < Self.approvalAge else { clear(); return .discard }
    guard let spoken else { return .waiting }
    guard spoken == (p.call.action, p.call.targetID),
          history.last?.ids.contains(p.call.targetID) == true else { clear(); return .discard }
    return .show
  }

  func stage(_ p: Proposal, now: Double) -> Stage { lock.withLock { inspect(p, now: now) } }

  // 本地批准后只可领取一次。滚动、插入、重排都以当前帧重新找行。
  func claim(_ p: Proposal, allow: Bool, now: Double) -> Hit? {
    lock.withLock {
      guard pending === p, claimed == nil else { return nil }
      guard allow, inspect(p, now: now) == .show, let frame = history.last,
            let row = frame.ids.firstIndex(of: p.call.targetID) else { clear(); return nil }
      let hit = Hit(p.call, frame, row)
      claimed = hit
      return hit
    }
  }

  private func current(_ hit: Hit, _ now: Double) -> Bool {
    guard claimed === hit else { return false }
    guard fresh(now), let pending, now - pending.at < Self.approvalAge,
          let frame = history.last, frame.at == hit.frameAt, frame.ids[hit.row] == hit.id else {
      clear(); return false
    }
    return true
  }
  func valid(_ hit: Hit, now: Double) -> Bool { lock.withLock { current(hit, now) } }

  // 仅交付一次内存结果。执行后下一句必须有新的画面证据。
  func consume(_ hit: Hit, now: Double) -> Bool {
    lock.withLock {
      guard current(hit, now) else { return false }
      clear(); history.removeAll()
      return true
    }
  }
}

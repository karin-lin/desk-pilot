// 任务存档：排着的、正在做的、最近做完的。只存在本机；做完就删掉原话，只留短标题。
import Foundation

struct Job: Codable, Identifiable, Equatable {
  enum State: String, Codable { case queued = "排队", running = "进行中", paused = "暂停", done = "完成", failed = "失败", cut = "中断" }
  let id: String; var title: String; var text: String?; var state: State; var note = ""; let at: Date; var ended: Date?; var run: String? // run：运行记录的文件名
  var live: Bool { state == .running || state == .paused }
  var over: Bool { !live && state != .queued }
}

final class Tasks {
  static let real = Trace.dir.deletingLastPathComponent()
  private struct File: Codable { var v = 1; var jobs: [Job] }
  private(set) var jobs: [Job] = [], held = false, trouble: String? // held：排着的要等人点才开始
  var changed: () -> Void = {}
  private static let jam = "任务存档写不进去。", twin = "已经开着一个 DeskPilot，这里的任务不会存档。", torn = "任务存档读不了，已经另存一份，从空的开始。"
  private let dir: URL, file: URL; private var fd: Int32 = -1

  init(_ d: URL = Tasks.real) {
    dir = d; file = d.appendingPathComponent("tasks.json"); let fm = FileManager.default
    try? fm.createDirectory(at: d, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    // 同时开两个程序时只让第一个管存档，不然后开的会把前一个正在做的标成中断
    grab(); guard fd >= 0 else { trouble = Self.twin; return }
    guard let old = kept() else { return }; jobs = old; held = !queue.isEmpty; save()
  }
  private func grab() { fd = open(dir.appendingPathComponent("tasks.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600); if fd >= 0, flock(fd, LOCK_EX | LOCK_NB) != 0 { Darwin.close(fd); fd = -1 } }
  // 盘上存着的。没有、或者读不懂，返回空
  private func kept() -> [Job]? { guard let b = try? Data(contentsOf: file) else { return nil }
    let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
    guard let f = try? dec.decode(File.self, from: b) else { // 读不懂就挪开留着，不能直接盖掉
      try? FileManager.default.moveItem(at: file, to: dir.appendingPathComponent("tasks-坏了-\(Int(Date().timeIntervalSince1970)).json")); trouble = Self.torn; return nil }
    // 上次没做完的一律算中断，绝不自动接着做：界面早就变了，会话也没了
    return f.jobs.map { var j = $0; if j.live { j.state = .cut; j.text = nil; j.ended = Date(); j.note = "程序关掉时还没做完" }; return j } }
  deinit { if fd >= 0 { Darwin.close(fd) } }

  static func short(_ s: String) -> String { let t = s.split(whereSeparator: \.isWhitespace).joined(separator: " "); return t.count <= 40 ? t : String(t.prefix(39)) + "…" }
  var queue: [Job] { jobs.filter { $0.state == .queued } }
  var next: Job? { held ? nil : queue.first }
  var recent: [Job] { jobs.filter(\.over).sorted { ($0.ended ?? $0.at) > ($1.ended ?? $1.at) } }

  func add(_ text: String) -> Job { if trouble == Self.torn { trouble = nil } /* 他已经看着小窗接着派活了，那句提醒不用一直挂着 */; if queue.isEmpty { held = false }; let j = Job(id: UUID().uuidString, title: Self.short(text), text: text, state: .queued, at: Date()); jobs.append(j); save(); return j }
  // 同一口气的后半句：接到还没开始的那件后面
  func extend(_ id: String, _ more: String) -> Bool { guard let i = jobs.firstIndex(where: { $0.id == id && $0.state == .queued }), let t = jobs[i].text else { return false }; jobs[i].text = t + "，" + more; jobs[i].title = Self.short(t + "，" + more); save(); return true }
  func hold(_ on: Bool) { let h = on && !queue.isEmpty; if h != held { held = h; changed() } }
  func drop(_ id: String) { jobs.removeAll { $0.id == id && $0.state == .queued }; if queue.isEmpty { held = false }; save() }
  func forget() { takeOver() /* 先接手再删，不然删完又把盘上做完的并回来 */; jobs.removeAll(where: \.over); save() } // 说明页的“删除所有操作记录”：做完的都忘掉，排着的和正在做的留着
  func set(_ id: String, _ s: Job.State? = nil, note: String? = nil, run: String? = nil) {
    guard let i = jobs.firstIndex(where: { $0.id == id }), !jobs[i].over else { return } // 结束了的不再改：晚到的进度不能把“中断”改回“进行中”
    if let s { jobs[i].state = s; if jobs[i].over { jobs[i].text = nil; jobs[i].ended = Date() } }
    if let note { jobs[i].note = note }; if let run { jobs[i].run = run }; if queue.isEmpty { held = false }; save() }

  // 先开的那份退出以后，接着由这份管存档：它存着的并进来，它排着没做的也留着，要等人点才开始。这边手上正有别的在做也一样：做完了不能顺着把它的也做了
  private func takeOver() { guard fd < 0 else { return }; grab(); guard fd >= 0 else { return }; trouble = nil; let mine = Set(jobs.map(\.id)), old = (kept() ?? []).filter { !mine.contains($0.id) }; if old.contains(where: { $0.state == .queued }) { held = true }; jobs = old + jobs }
  // 先写临时文件再换名：什么时候被杀，磁盘上不是旧的就是新的，不会是半截
  private func save() {
    defer { changed() }
    takeOver(); guard fd >= 0 else { return }
    let old = Set(recent.dropFirst(50).map(\.id)); if !old.isEmpty { jobs.removeAll { old.contains($0.id) } }
    let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.prettyPrinted, .sortedKeys]; let tmp = dir.appendingPathComponent(".tasks.tmp").path
    unlink(tmp); let f = open(tmp, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, 0o600) // 一开始就是 0600，不先宽后严
    guard f >= 0, let d = try? e.encode(File(jobs: jobs)) else { if f >= 0 { Darwin.close(f) }; trouble = Self.jam; return }
    let ok = d.withUnsafeBytes { b -> Bool in var n = 0; while n < b.count { let w = write(f, b.baseAddress! + n, b.count - n); if w <= 0 { return false }; n += w }; return true } && fsync(f) == 0
    Darwin.close(f); if !ok || rename(tmp, file.path) != 0 { unlink(tmp); trouble = Self.jam } else if trouble == Self.jam { trouble = nil }
  }
}

import SwiftUI
import AVFoundation
import ScreenCaptureKit
// 专用测试 App。任务循环、停手层、本机快速通道、语音断句都是 src/ 里的原样代码；
// 桌面是内存里的一张合成列表，所有动作只有一个出口（Seam.land → Lab.landed），只改这张列表，碰不到真鼠标、真键盘和别的窗口

// 测试 App 里永远不该走到的地方：走到就记一笔并停下
enum Knob { static let fix: UInt64 = 10_000_000_000, more: UInt64 = 10_000_000_000 } // 和正式源码里一样，都是 10 秒
enum Fenced {
  static func screen(_ a: Bool, onScreenWindowsOnly: Bool) async throws -> SCShareableContent { Seam.leak("录屏"); throw Fail("测试 App 没有录屏") }
  static func net(configuration c: URLSessionConfiguration, delegate: URLSessionDelegate?, delegateQueue: OperationQueue?) -> URLSession { Seam.leak("联网"); fatalError("测试 App 不联网") }
  static func program() -> Process { Seam.leak("起别的程序"); fatalError("测试 App 不起别的程序") }
}

// 120 行合成列表，一屏 6 行。滚动条一动，看得见的行跟着换；点哪行记哪行
final class Board: @unchecked Sendable {
  static let n = 120, high: CGFloat = 50, area = CGRect(x: 100, y: 400, width: 700, height: 300), range = CGFloat(n) * high - area.height
  static func name(_ k: Int) -> String { String(format: "木屋 %03d", k + 1) }
  private let l = NSLock(); private var v = 0.0, hits_: [(row: Int, at: Double)] = [], moves_: [Double] = []; private var rows: [AXUIElement] = []; private let w: World, table: AXUIElement
  var changed: () -> Void = {}
  var top: CGFloat { CGFloat(l.withLock { v }) * Self.range }; var hits: [(row: Int, at: Double)] { l.withLock { hits_ } }; var downs: Int { l.withLock { moves_.filter { $0 > 0 }.count } }; var ups: Int { l.withLock { moves_.filter { $0 < 0 }.count } }; var bottom: Bool { l.withLock { v > 0.9999 } }
  var second: Int { Int((top / Self.high - 0.02).rounded(.up)) + 1 } // 此刻看得见的第二行
  init(_ w: World) { self.w = w; table = Tree.make("AXTable", axv(CGRect(x: 100, y: 400, width: 700, height: CGFloat(Self.n) * Self.high)))
    rows = (0..<Self.n).map { k in let e = Tree.make("AXRow", ["AXTitle": Self.name(k), "AXEnabled": true])
      Tree.at(e)!.act = { _ in .success }; Tree.at(e)!.set = { [weak self] a, _ in if a == "AXSelected", let self { self.l.withLock { self.hits_.append((k, mono())) }; self.changed() }; return .success }; return e }
    let win = Tree.at(w.win)!, scroll = (win.a["AXChildren"] as! [AXUIElement]).last!; win.a["AXChildren"] = [scroll]; for (k, x) in axv(Self.area) { Tree.at(scroll)!.a[k] = x }; Tree.at(scroll)!.a["AXChildren"] = [table]
    Tree.at(w.bar)!.a["AXValue"] = NSNumber(value: 0.0)
    Tree.at(w.bar)!.set = { [weak self] k, x in guard let self, k == "AXValue", let x = (x as? NSNumber)?.doubleValue else { return .success }; self.l.withLock { self.moves_.append(x - self.v); self.v = x }; Tree.at(self.w.bar)!.a[k] = NSNumber(value: x); self.place(); self.changed(); return .success }
    place() }
  private func place() { let up = top; var see: [AXUIElement] = []
    Tree.l.withLock { for (k, e) in rows.enumerated() { let r = CGRect(x: 100, y: 400 + CGFloat(k) * Self.high - up, width: 700, height: Self.high); for (a, b) in axv(r) { Tree.at(e)!.a[a] = b }; if r.maxY > 401, r.minY < Self.area.maxY - 1 { see.append(e) } }; Tree.at(table)!.a["AXVisibleRows"] = see } }
}

func answer(_ steps: [[String: Any]], done: Bool, _ say: String) -> String { js(["steps": steps, "done": done, "ok": true, "say": say]) }

@MainActor final class Lab: ObservableObject {
  nonisolated static let task = "往下找木屋", cry = "停，往回一点，点第二个", noClaude = "这句本机听不懂，要交给 Claude。测试 App 没接 Claude，什么都没做。"
  nonisolated(unsafe) static var mic = false, breath: VoiceRoute.Ticket?, tell: (String, Bool) -> Void = { _, _ in }
  nonisolated static func landed(_ s: String, _ clean: Bool) { tell(["写 AXValue": "动作：滚动列表", "写 AXSelected": "动作：点一行"][s] ?? "动作：" + s, false) } // 唯一的假动作接收端
  nonisolated static func leaked(_ s: String) { tell("拦下：" + s, true) }
  struct Note: Identifiable { let id = UUID(), at = Date(), text: String, bad: Bool }
  let m: Model, w: World, board: Board; private let brain: Script; private let start = Date()
  @Published var notes: [Note] = []; @Published var took: String?; @Published var micOn = false; @Published var micNote = ""
  private var typedAt: Double?, counted = 0, off: Task<Void, Never>?

  init(_ dir: URL) {
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); Self.mic = false; Self.breath = nil
    Reins.table = { ([], []) }; Reins.pressing = { false }; Reins.gap = 60; Reins.front = { 4321 }; Reins.mine = { false }; Store.fakePace = .fast; Perm.fakeLocked = false; Perm.fakeAX = true; Perm.fakeSecret = false; Place.use(dir); Turn.at = dir; Trace.out = dir.appendingPathComponent("runs"); _ = Latch.news()
    Screen.pretend = [Screen(id: 2, bounds: CGRect(x: 0, y: 0, width: 1920, height: 1080), scale: 2, rotation: 0, main: true)]; Safety.fenced = false
    m = Model(dir); m.shy = true; m.talk = false; w = World(front: true, wire: (m.agent, m.voice.route)); let b = Board(w); board = b
    final class Turn3 { var ours = false }; let turn = Turn3()
    // 假 Claude：只会一件事，“往下找木屋”一直往下滚；别的话一律说没接
    let s = Script(w) { _, t, _ in if t.contains("ask from the owner: ") { turn.ours = t.contains("owner: " + Lab.task) }
      if !turn.ours { return answer([], done: true, Lab.noClaude) }; if b.bottom { return answer([], done: true, "滚到底了，没有找到") }
      try? await Task.sleep(nanoseconds: 1_000_000_000); return answer([["do": "scroll", "dir": "down", "pages": 0.6]], done: false, "接着找") }
    brain = s; Agent.think = { _, _ in Fresh(s) }; Seam.start(-1, nil)
    m.agent.show = { _, _, _ in } // 不在真桌面上画提示框
    Self.tell = { [weak self] s, bad in DispatchQueue.main.async { self?.note(s, bad) } }
    b.changed = { [weak self] in DispatchQueue.main.async { self?.look() } } }
  func note(_ s: String, _ bad: Bool = false) { notes.append(Note(text: s, bad: bad)); if notes.count > 400 { notes.removeFirst(200) } }
  private func look() { objectWillChange.send(); let h = board.hits; guard h.count > counted, let x = h.last else { return }; counted = h.count
    var s = "点中 \(Board.name(x.row))"; if let t = typedAt { s += "，从这句送进去算 \(Int(x.at - t)) 毫秒" } else if let c = Self.breath?.clock.snapshot, let v = c.lastVoice, let f = c.final { s += "，从最后一声算 \(Int(x.at - v)) 毫秒（其中等安静加识别 \(Int(f - v))，识别完到点中 \(Int(x.at - f))）" }
    took = s; note(s); typedAt = nil }
  func begin() { guard !m.busy else { return }; took = nil; typedAt = nil; note("开始：" + Self.task); m.input = Self.task; m.submit() }
  func halt() { note("按了停"); m.stop() }
  // 打字代替说话：从开口、出字到定稿，走的是和说话同一条路，只是没有声音和识别
  func say(_ s: String) { let s = s.trimmingCharacters(in: .whitespacesAndNewlines); guard !s.isEmpty else { return }; took = nil; note("当作说了：「\(s)」"); let r = m.voice.route, ag = m.agent, head = String(s.prefix { !"，,。、 ".contains($0) })
    DispatchQueue.global(qos: .userInitiated).async { let t = r.begin(); r.receive(t, head, busy: ag.running); Darwin.usleep(300_000); DispatchQueue.main.async { self.typedAt = mono(); DispatchQueue.global(qos: .userInitiated).async { r.receive(t, s, busy: ag.running, final: true) } } } }
  // 麦克风：默认关。点了才开，系统这时才会问；五分钟没关就自己关
  func openMic() { guard m.mic == .off else { return }; guard MicSource.hasInput else { micNote = MicSource.missing; note(MicSource.missing); return }
    Self.mic = true; typedAt = nil; micNote = "正在开麦克风…"; Task { await m.voice.start(lang: "zh-CN", keep: true); micOn = m.mic == .listening; if !micOn { Self.mic = false; try? await Task.sleep(nanoseconds: 100_000_000) }; micNote = micOn ? "麦克风停了，要用再点一次" : (m.result?.0 ?? "没开成"); note(micOn ? "麦克风开了" : "麦克风没开成：" + micNote) }
    off?.cancel(); off = Task { try? await Task.sleep(nanoseconds: 300_000_000_000); if !Task.isCancelled { closeMic("五分钟到了，自己关了") } } }
  func closeMic(_ why: String = "") { off?.cancel(); off = nil; m.voice.close(); Self.mic = false; micOn = false; micNote = why; note("麦克风关了 " + why) }
  func bye() { off?.cancel(); m.voice.close(); Self.mic = false; if m.busy { m.stop() }; m.bye() }
  var listening: Bool { m.mic == .listening }
  var record: String { let f = DateFormatter(); f.dateFormat = "HH:mm:ss.SSS"; return "DeskPilot 测试 App \(Lab.version)\n" + notes.map { "\(f.string(from: $0.at)) \($0.text)" }.joined(separator: "\n") + "\n—— 小窗里的记录 ——\n" + m.lines.map { ($0.ok ? "" : "✗ ") + $0.text }.joined(separator: "\n") + "\n结果 \(m.result?.0 ?? "无") 输入框「\(m.input)」" }
  nonisolated static var version: String { Bundle.main.object(forInfoDictionaryKey: "源码指纹") as? String ?? "无界面自检" }
}

struct Chip: View { let name: String, value: String; var hot = false
  var body: some View { HStack(spacing: 5) { Circle().fill(hot ? Color.red : Color.green).frame(width: 7, height: 7); Text(name).foregroundStyle(.secondary); Text(value) }.font(.system(size: 11)).padding(.horizontal, 9).padding(.vertical, 5).background(Color.primary.opacity(0.05), in: Capsule()) } }

struct ListView: View { @ObservedObject var lab: Lab
  var body: some View { let top = lab.board.top, first = max(0, Int(top / Board.high)), last = min(Board.n - 1, first + 7), hit = lab.board.hits.last?.row
    ZStack(alignment: .topLeading) { ForEach(first...last, id: \.self) { k in
        HStack { Text(Board.name(k)).font(.system(size: 14, weight: k == hit ? .semibold : .regular)); Spacer(); if k == hit { Text("点中").font(.system(size: 11)) } }
          .foregroundStyle(k == hit ? Color.white : .primary).padding(.horizontal, 14).frame(width: 380, height: Board.high - 1).background(k == hit ? Color.accentColor : Color.primary.opacity(k % 2 == 0 ? 0.035 : 0.0)).offset(y: CGFloat(k) * Board.high - top) } }
      .frame(width: 380, height: Board.area.height, alignment: .topLeading).clipped().overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.12))).clipShape(RoundedRectangle(cornerRadius: 8))
      .overlay(alignment: .topTrailing) { Capsule().fill(Color.primary.opacity(0.25)).frame(width: 4, height: 34).offset(x: -3, y: 4 + (Board.area.height - 42) * top / Board.range) }.allowsHitTesting(false) } }

struct LabView: View { @ObservedObject var lab: Lab; @ObservedObject var m: Model; @State private var words = Lab.cry; var again: () -> Void = {}
  init(_ lab: Lab, again: @escaping () -> Void = {}) { self.lab = lab; m = lab.m; self.again = again }
  var body: some View { VStack(alignment: .leading, spacing: 12) {
    HStack(spacing: 8) { Chip(name: "真鼠标键盘", value: "没接"); Chip(name: "录屏", value: "没接"); Chip(name: "联网", value: "系统禁止"); Chip(name: "麦克风", value: lab.listening ? "正在听" : "关", hot: lab.listening); Spacer(); Text("源码 \(Lab.version)").font(.system(size: 10, design: .monospaced)).foregroundStyle(.tertiary) }
    HStack(alignment: .top, spacing: 18) {
      VStack(alignment: .leading, spacing: 10) { ListView(lab: lab)
        HStack { Button("开始往下滚") { lab.begin() }.disabled(m.busy); Button("停（Esc）") { lab.halt() }.keyboardShortcut(.cancelAction); Spacer(); Button("重来") { again() } }
        Text("这张列表是假的，动作只改它，不会动你的鼠标。").font(.system(size: 11)).foregroundStyle(.secondary) }.frame(width: 380)
      VStack(alignment: .leading, spacing: 10) {
        Button(lab.listening ? "关麦克风" : "打开麦克风") { lab.listening ? lab.closeMic() : lab.openMic() }
        Text(lab.listening ? "正在听。声音只在本机识别，不保存、不外传。五分钟后自己关。" : lab.micNote.isEmpty ? "麦克风默认关着。点了才开，第一次系统会问你。" : lab.micNote).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        Text("滚着的时候说：「\(Lab.cry)」").font(.system(size: 13, weight: .medium))
        HStack { TextField("没麦克风就打字代替", text: $words).textFieldStyle(.roundedBorder).onSubmit { lab.say(words) }; Button("当作说了") { lab.say(words) } }
        VStack(alignment: .leading, spacing: 5) {
          if !m.partial.isEmpty { Text("听到：\(m.partial)") }
          Text(lab.took ?? "还没点中").font(.system(size: 13, weight: .semibold)).foregroundStyle(lab.took == nil ? .secondary : .primary)
          Text(m.busy ? (m.status.isEmpty ? "在做" : m.status) : m.result?.0 ?? "没有任务").foregroundStyle(.secondary)
          if !m.input.isEmpty { Text("放进输入框、没有执行：「\(m.input)」").foregroundStyle(.orange) }
          if let a = m.ask { Text(a.text); HStack { ForEach(Array(a.options.enumerated()), id: \.offset) { i, o in Button(o) { a.answer(i) } } } } }
          .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(10).background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
        HStack { Text("动作记录").font(.system(size: 11)).foregroundStyle(.secondary); Spacer(); Button("复制记录") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(lab.record, forType: .string) }.controlSize(.small) }
        VStack(alignment: .leading, spacing: 2) { ForEach(lab.notes.suffix(9)) { n in Text(n.text).lineLimit(1).foregroundStyle(n.bad ? .red : .primary) } }.font(.system(size: 11, design: .monospaced)).frame(maxWidth: .infinity, minHeight: 130, alignment: .topLeading) } } }
    .padding(18).frame(width: 860, height: 470, alignment: .topLeading) } }

#if !CHECK
final class Shell: NSObject, NSApplicationDelegate, NSWindowDelegate { var win: NSWindow!, lab: Lab!; let dir = FileManager.default.temporaryDirectory.appendingPathComponent("playground-\(getpid())"); private var k = 0
  func applicationDidFinishLaunching(_ n: Notification) { MainActor.assumeIsolated {
    let bar = NSMenu(), a = NSMenuItem(), e = NSMenuItem(), am = NSMenu(), em = NSMenu(title: "编辑"); am.addItem(withTitle: "退出", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"); a.submenu = am
    em.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x"); em.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c"); em.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v"); em.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"); e.submenu = em; bar.addItem(a); bar.addItem(e); NSApp.mainMenu = bar
    win = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 860, height: 470), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false); win.title = "DeskPilot 测试（假列表）"; win.isReleasedWhenClosed = false; fresh(); win.center(); win.makeKeyAndOrderFront(nil); NSApp.activate() } }
  // 重来：旧的一整套收掉，另起一套
  @MainActor func fresh() { if let l = lab { l.bye(); l.w.bye() }; k += 1; lab = Lab(dir.appendingPathComponent("\(k)")); win.contentView = NSHostingView(rootView: LabView(lab) { [weak self] in self?.fresh() }) }
  func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
  func applicationWillTerminate(_ n: Notification) { MainActor.assumeIsolated { lab?.bye() }; try? FileManager.default.removeItem(at: dir) } }
@main enum Entry { @MainActor static let shell = Shell(); @MainActor static func main() { let a = NSApplication.shared; a.setActivationPolicy(.regular); a.delegate = shell; a.run() } }
#endif

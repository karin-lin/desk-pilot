// 说明页：要哪些权限、什么会发出去、什么留在这台 Mac。第一次打开先看它，以后从菜单栏随时能看。
// 只讲、只查，不替机主做决定：系统的提示框和设置页都要他点了按钮才出现。
import AppKit
import SwiftUI

// 这次开机以来小窗问了 Claude 几次、附了几张图。只记数，不记内容；重启电脑从零算
enum Sent {
  static var load: () -> [String: Any] = { Store.d.dictionary(forKey: "sent") ?? [:] }, save: ([String: Any]) -> Void = { Store.d.set($0, forKey: "sent") } // 自检换成内存里的
  private static let lock = NSLock()
  static var boot: String = { var n = 0; sysctlbyname("kern.bootsessionuuid", nil, &n, nil, 0); var b = [CChar](repeating: 0, count: n + 1); sysctlbyname("kern.bootsessionuuid", &b, &n, nil, 0); return String(cString: b) }()
  static var now: (asks: Int, images: Int) { let s = load(); return s["boot"] as? String == boot ? (s["asks"] as? Int ?? 0, s["images"] as? Int ?? 0) : (0, 0) }
  static func add(image: Bool) { add(count: image ? 1 : 0) }
  static func add(count: Int) { lock.withLock { let n = now; save(["boot": boot, "asks": n.asks + 1, "images": n.images + count]) } }

  // Claude Code 那边已经有流水（Metrics），直接数它：开机以来带画面的回答有几次。只给测试窗口用的那种不算
  static var bootAt: Double { var t = timeval(), n = MemoryLayout<timeval>.size; sysctlbyname("kern.boottime", &t, &n, nil, 0); return Double(t.tv_sec) }
  static func toCC(_ log: String, since: Double) -> Int { log.split(separator: "\n").filter { l in
    guard let j = try? JSONSerialization.jsonObject(with: Data(l.utf8)) as? [String: Any] else { return false }
    return (j["t"] as? Double ?? 0) >= since * 1000 && (j["imageBytes"] as? Int ?? 0) > 0 && j["lab"] as? Bool != true }.count }
  static func toCC() -> Int { ["metrics.jsonl.old", "metrics.jsonl"].reduce(0) { n, f in n + toCC((try? String(contentsOf: Place.dir.appendingPathComponent(f), encoding: .utf8)) ?? "", since: bootAt) } }
}

// 操作记录有哪些、怎么删。只认 DeskPilot 自己写的那几种文件名。“已停止”的记号绝不能一起删：删了等于替他点了“继续”。锁和设置也不碰
enum Records {
  private static func plain(_ u: URL, _ kind: mode_t) -> Bool { var s = stat(); return lstat(u.path, &s) == 0 && s.st_mode & S_IFMT == kind } // 软链接不认，免得顺着它删到别处
  private static func pick(_ d: URL, _ ok: (String) -> Bool) -> [URL] { guard plain(d, S_IFDIR) else { return [] }
    return ((try? FileManager.default.contentsOfDirectory(atPath: d.path)) ?? []).filter(ok).map { d.appendingPathComponent($0) }.filter { plain($0, S_IFREG) } }
  static func runs(_ d: URL = Trace.out) -> [URL] { pick(d) { $0.hasSuffix(".jsonl") && $0.dropLast(6).allSatisfy { $0.isNumber || $0 == "-" } } }
  static func rest(_ d: URL = Place.dir) -> [URL] { pick(d) { ["metrics.jsonl", "metrics.jsonl.old"].contains($0) || ($0.hasPrefix("tasks-坏了-") && $0.hasSuffix(".json")) } }
  static func wipe(_ all: [URL]) -> Int { all.filter { unlink($0.path) == 0 }.count }
}

// Claude 每次收到提问都会先跑他自己装的钩子。这里只看装了几个、有没有额度守门，不改它们；他哪天拆了，这句话也就跟着变
enum Hooks {
  static func read(_ u: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/settings.json")) -> [String] {
    guard let b = try? Data(contentsOf: u), let j = try? JSONSerialization.jsonObject(with: b) as? [String: Any], let h = (j["hooks"] as? [String: Any])?["UserPromptSubmit"] as? [[String: Any]] else { return [] }
    return h.flatMap { $0["hooks"] as? [[String: Any]] ?? [] }.compactMap { $0["command"] as? String } }
  static func say(_ c: [String]) -> [String] {
    if c.isEmpty { return [] }
    let all = "每次提问都会先经过你给 Claude 装的 \(c.count) 个本机钩子，它们看得到提问的全文，包括窗口里的文字。"
    let kept = "额度到线、提问被「额度守门」拦下时，那次提问的前 4000 字会存进 ~/infra/quota-guard/runtime.json。那边不会自动清，这里也删不掉。"
    return c.contains { $0.contains("quota-guard") } ? [all, kept] : [all] }
}

extension Perm.Kind {
  var icon: String { switch self { case .ax: "cursorarrow.click"; case .screen: "macwindow"; case .mic: "mic"; case .speech: "waveform" } }
  var use: String { switch self {
    case .ax: "读窗口里的按钮和文字，替你点、替你打字。"
    case .screen: "给正在操作的那个窗口拍张图，看清画布、图片这些读不出字的地方。"
    case .mic: "手动开始收音。普通语音在本地识别。使用 GPT-Live 或 Gemini Live 时需另行确认发送原声。"
    case .speech: "把你说的话变成文字，只在这台 Mac 上做。" } }
  var without: String { switch self {
    case .ax: "不给：它动不了手，派的任务都做不了。"
    case .screen: "不给：按钮和文字照样能读能点，只是看不了图。"
    case .mic: "不给：改成打字，别的都一样。"
    case .speech: "不用给：现在用的是系统自带的本机识别，不需要这一项。" } }
}

@MainActor final class Guide: ObservableObject {
  enum Page: String, CaseIterable { case perms = "权限", data = "数据去向" }
  static let shared = Guide()
  @Published var page = Page.perms; @Published var sure = false; @Published var told = ""; @Published var cc = 0
  // 下面这些平时问真的，画图和自检时换成假的
  var state: (Perm.Kind) -> Perm.State = { Perm.state($0) }, sent: () -> (asks: Int, images: Int) = { Sent.now }, hooks = Hooks.read(), model: () -> String = { Store.model }
  var files: () -> [URL] = { Records.runs() + Records.rest() }
  var busy: () -> Bool = { false }, forget: () -> Void = {} // 接小窗：手上有没有活；任务列表在内存里还有一份，要让它自己清
  private var win: Sheet?, after: () -> Void = {}, clock: Timer?
  // 每秒重问一次：他在系统设置里拨了开关，这边自己就变。页面关着就不查
  func watch(_ on: Bool) { clock?.invalidate(); clock = on ? Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.objectWillChange.send() } } : nil }

  // 第一次打开才自己出来。测试时换了存档目录，就不出来打扰人
  static var due: Bool { !Store.d.bool(forKey: "welcomed") && Place.dir == Tasks.real }
  final class Sheet: NSPanel { var shut: () -> Void = {}; override var canBecomeKey: Bool { true }; override func cancelOperation(_ s: Any?) { shut() }
    override func keyDown(with e: NSEvent) { if e.keyCode == 53 { shut() } else { super.keyDown(with: e) } }
    override func setFrame(_ r: NSRect, display: Bool) { var n = r; if isVisible, frame.height > 0 { n.origin.y = frame.maxY - r.height }; super.setFrame(n, display: display) } } // 换页变高时上边缘不动
  // 普通层级、靠右放：不能盖住系统的提示框，他在系统设置里拨开关时也看得到这边变成“已经给了”
  func open(_ p: Page = .perms, focus: Bool = true, then: @escaping () -> Void = {}) {
    page = p; sure = false; told = ""; hooks = Hooks.read(); if win?.isVisible != true { after = then }
    Task { cc = await Task.detached { Sent.toCC() }.value }
    if win == nil { let w = Sheet(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false), v = NSHostingController(rootView: GuideView(g: self)); v.sizingOptions = [.preferredContentSize]; w.contentViewController = v
      w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = true; w.isFloatingPanel = false; w.level = .normal; w.hidesOnDeactivate = false; w.isMovableByWindowBackground = true; w.isReleasedWhenClosed = false; w.collectionBehavior = [.moveToActiveSpace]; w.shut = { [weak self] in self?.close() }; win = w }
    guard let w = win, let s = NSScreen.main?.visibleFrame else { return }; w.layoutIfNeeded(); let z = w.contentViewController!.view.fittingSize
    w.setFrame(NSRect(x: s.maxX - z.width - 12, y: s.maxY - z.height - 40, width: z.width, height: z.height), display: true)
    w.orderFrontRegardless(); if focus { w.makeKey() }; watch(true) }
  func close() { Store.d.set(true, forKey: "welcomed"); watch(false); win?.orderOut(nil); let f = after; after = {}; f() }

  func wipe() { sure = false; guard !busy() else { told = "手上这件事做完才能删。"; return }
    let all = files(), n = Records.wipe(all); forget(); told = n == all.count ? "删好了，\(n) 份。" : "删了 \(n) 份，还有 \(all.count - n) 份删不掉。" }
}

struct GuideView: View { @ObservedObject var g: Guide
  static let home = "~/Library/Application Support/DeskPilot"
  private func small(_ t: String, _ f: @escaping () -> Void) -> some View { Button(t, action: f).buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(.secondary) }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(alignment: .firstTextBaseline) { Text(g.page == .perms ? "DeskPilot 要用到的权限" : "什么会发出去，什么留在这里").font(.system(size: 18, weight: .medium)); Spacer(); tabs }
      if g.page == .perms { perms } else { data }
    }.padding(.horizontal, 22).padding(.vertical, 20).frame(width: 580, alignment: .leading)
      .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18)).overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.primary.opacity(0.08))).padding(14) }

  private var tabs: some View { HStack(spacing: 2) { ForEach(Guide.Page.allCases, id: \.self) { p in
    Button { g.page = p; g.sure = false; g.told = "" } label: { Text(p.rawValue).font(.system(size: 12, weight: g.page == p ? .semibold : .regular)).foregroundStyle(g.page == p ? .primary : .secondary).padding(.horizontal, 10).padding(.vertical, 4).background(.primary.opacity(g.page == p ? 0.1 : 0), in: Capsule()).contentShape(Capsule()) }.buttonStyle(.plain) } } }

  // ———— 权限 ————
  @ViewBuilder private var perms: some View {
    Text("你不点按钮，它不会去要任何权限。用到哪一项，再给哪一项。").font(.system(size: 13)).foregroundStyle(.secondary)
    VStack(alignment: .leading, spacing: 14) { ForEach(Perm.Kind.allCases, id: \.self) { k in row(k, g.state(k)) } }
    HStack(alignment: .bottom) { Text("「屏幕录制」打开后要重开一次 DeskPilot 才生效。\n给了以后随时能在系统设置的「隐私与安全性」里关掉。").font(.system(size: 11)).foregroundStyle(.secondary).lineSpacing(2); Spacer(); done } }
  private var done: some View { Button("知道了") { g.close() }.keyboardShortcut(.defaultAction) }
  private func row(_ k: Perm.Kind, _ s: Perm.State) -> some View { HStack(alignment: .top, spacing: 12) {
    Image(systemName: k.icon).font(.system(size: 15)).foregroundStyle(.secondary).frame(width: 22, height: 18)
    VStack(alignment: .leading, spacing: 3) { Text(k.rawValue).font(.system(size: 14, weight: .medium)); Text(k.use).font(.system(size: 13)); Text(k.without).font(.system(size: 12)).foregroundStyle(.secondary) }.fixedSize(horizontal: false, vertical: true)
    Spacer(minLength: 10); status(k, s) } }
  private func mark(_ i: String, _ t: String, _ c: Color) -> some View { HStack(spacing: 4) { Image(systemName: i).font(.system(size: 11)); Text(t).font(.system(size: 12)) }.foregroundStyle(c) }
  @ViewBuilder private func status(_ k: Perm.Kind, _ s: Perm.State) -> some View { VStack(alignment: .trailing, spacing: 5) { switch s {
    case .yes: mark("checkmark.circle.fill", "已经给了", .green); small("去设置里看") { g.ask(k) }
    case .no, .unasked: mark("exclamationmark.circle", "还没给", .orange); Button("去打开") { g.ask(k) }.controlSize(.small).help(s == .unasked ? "会弹出系统自己的询问框" : "会打开系统设置里的那一页，开关由你来拨")
    case .unneeded: Text("用不到").font(.system(size: 12)).foregroundStyle(.tertiary) } }.fixedSize() }

  // ———— 数据去向 ————
  private func block(_ t: String, _ r: String = "", _ ls: [String]) -> some View { VStack(alignment: .leading, spacing: 5) {
    HStack(alignment: .firstTextBaseline) { Text(t).font(.system(size: 13, weight: .semibold)); Spacer(); Text(r).font(.system(size: 12)).foregroundStyle(.secondary) }
    ForEach(ls, id: \.self) { l in HStack(alignment: .firstTextBaseline, spacing: 8) { Circle().fill(.secondary.opacity(0.5)).frame(width: 4, height: 4).offset(y: -3); Text(l).font(.system(size: 12)).foregroundStyle(.secondary).lineSpacing(2).fixedSize(horizontal: false, vertical: true) } } } }
  @ViewBuilder private var data: some View { let n = g.sent(), m = ["haiku": "Haiku", "sonnet": "Sonnet", "opus": "Opus"][g.model()] ?? g.model()
    VStack(alignment: .leading, spacing: 8) {
      block("会发给 Claude", "模型 \(m)，算在你自己的 Claude 订阅里", [
        "你派的任务和中途插的话。说的话先在本机变成文字，再发文字。",
        "你允许过的 App：窗口标题、窗口里的文字、按钮和菜单名，按需附窗口截图。连续看屏时，语音提问还可能附两张历史画面；做事时画面一变，也会发当时那张去核对（菜单里能关）。没允许的 App 最多带上一个名字。",
        "从 Claude Code 里用它时，画面和文字由它去发，它还会在 ~/.claude/projects 存一份图。"])
      Text("本次开机以来，小窗问 Claude  \(n.asks) 次，附了 \(n.images) 张图；交给 Claude Code \(g.cc) 次画面。").font(.system(size: 12, weight: .medium)).padding(.leading, 12) }
    block("原生音视频", "默认关闭", ["逐次确认的翻页模式只允许滚动一页。单独授权的 DeskLab 语音演练最多自动翻页 3 次。动作状态返回所选服务。","确认后向 OpenAI GPT-Live（变化时每秒最多 6 帧）或 Google Gemini Live（每秒 1 帧）发送原声和授权窗口，最长 19 秒。Agnes AI 只在另行确认后分析单帧。","可能另计 API 费用，不在上方 Claude 计数中。避开敏感窗口和他人谈话，点停止看屏即退出。"])
    block("本机处理", "", ["普通语音任务在本机转写，不保存录音。首次使用某种语言可能需要下载识别模型。","DeskPilot 不保存 API 密钥。"])
    VStack(alignment: .leading, spacing: 8) {
      block("留在这台 Mac", "", ["操作记录：小窗最近 50 次，加上 Claude Code 那边每次调用的用时。只记是哪种动作、成没成、用了多久，不记你说的话和窗口里的内容。", "任务列表：最近做完的 50 件，只留开头 40 个字。还排着的留原话，做完就删。", "都在 \(Self.home)"])
      wipeRow.padding(.leading, 12) }
    block("还要知道的", "", Hooks.say(g.hooks) + ["不想用了：退出，把 DeskPilot 拖进废纸篓，删掉上面那个文件夹和 ~/Library/Preferences/com.karin.deskpilot.settings.plist，再到系统设置里去掉权限。"])
    HStack { Spacer(); done } }
  @ViewBuilder private var wipeRow: some View { let n = g.files().count
    if g.sure { HStack(spacing: 8) { Text("删掉全部 \(n) 份记录和做完的任务标题？删了找不回来。").font(.system(size: 12)); Spacer(); Button("删掉") { g.wipe() }.controlSize(.small); Button("不删") { g.sure = false }.controlSize(.small) }.padding(10).background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10)) }
    else { HStack(spacing: 14) { Button("删除所有操作记录") { g.sure = true; g.told = "" }.controlSize(.small); small("打开文件夹") { try? FileManager.default.createDirectory(at: Trace.dir, withIntermediateDirectories: true); NSWorkspace.shared.open(Trace.dir) }; Text(g.told.isEmpty ? "现在有 \(n) 份" : g.told).font(.system(size: 12)).foregroundStyle(.tertiary) } } }
}
extension Guide { func ask(_ k: Perm.Kind) { Perm.ask(k); objectWillChange.send() } }

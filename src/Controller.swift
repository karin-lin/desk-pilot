// 控制器：给 CC 用的唯一入口。看（observe / inspect）、动（act）、松手、停、批注。
import AppKit
import ScreenCaptureKit

struct Err: Error { let code: String, msg: String; init(_ c: String, _ m: String) { code = c; msg = m } }

final class Controller {
  static let version = "2.0.2"
  // window：按窗口截的还是按整屏截的；wins：画面里画了哪几个窗口；windows、human：截之前的窗口指纹和真人计数，动手前拿来比；box：那时窗口在哪儿；page：那时在哪个网页；focus：那时光标在哪个框里；cut：窗口有一截没画出来；off：截图服务报的位置和窗口清单对不上的那几扇，各差多少（画面的范围照清单写）
  struct Frame { var id = ""; let map: Map; let img: CGImage; let time: Double; let windows: Int; let human: Int; let window: Bool; let wins: Set<Int>; let asked: CGRect?; let side: Double /* 当初怎么截的，核对时照样再截一张 */; var box = CGRect.null, page = "", focus: Spot?, cut = false, off: [Int: [Int]] = [:], veiled = false /* 地址栏的候选列表涂掉了 */ }
  struct Spot { let el: AXUIElement, r: CGRect?, role: String
    init(_ e: AXUIElement) { el = e; r = axFrame(e); role = axStr(e, "AXRole") }
    #if TESTING
    init(_ e: AXUIElement, role k: String) { el = e; r = nil; role = k } // 假的框没有真东西可问
    #endif
    func same(_ o: Spot) -> Bool { CFEqual(el, o.el) || r != nil && r == o.r && role == o.role } } // 网页重画以后对象是新的，位置和类型没变就还是那个框
  private var frames: [Frame] = [], n = 0, done: [String: (steps: Int, out: [String: Any])] = [:], order: [String] = []; private let grants = Grants()
  private var once: [String: String] = [:] { didSet { let v = Array(once.values); board { $0.approved = v } } }
  private var hand: Hand? { didSet { let v = hand?.name ?? ""; board { $0.app = v } } }
  private var listed: [Node] = [], listedAt = 0.0, listedEpoch = 0, listedPlace = "", listedPage = "", listedFrom = 0, nextID = 0   // 模型手里那份元素清单。只认它的编号：后来为了核对又读过一遍的话，编号会错位。listedFrom：这一份从几号编起；nextID：下一份新编号从几号起
  private let memo = Read.Memo(); private var texts: (frame: String, list: [Read.Text]) = ("", [])   // 元素太稀时补的“看得见的字”，编号 t0、t1…，只认最近那张画面的
  private var acted: (seen: Double, at: Double)?, waited = 0.0, paused = 0.0, drift = 0.0   // 从看到动隔了多久；这一批等人回答花了多久、等他停手花了多久
  private var lookedAt = 0.0, lookedPanes = Hand.Panes(), listedPanes = Hand.Panes(), asks = 0, told = 0   // 最近一次看（带不带清单都算）是什么时候、那时有哪几扇窗；问过人几次
  private var expect: Spot?, scrolled: [CGRect] = []   // 上一步之后光标该在哪个框里；这一批里滚过哪几块
  private let lock = NSLock(); private var _revoke = false // 按过停止，之前给的许可都要收回
  // 他动了没有、打断了谁、排着的还算不算数，全归它管（Scope.swift）
  let reins = Reins()
  // 贴在外面的牌子：做事的那条线程只管写，收请求的线程随时来读，不用排队等手上这件事做完
  struct Doing { var id = "", step = 0, of = 0, op = "", channel = Channel.none, at = 0.0, state = "" }
  struct Board { var app = "", approved: [String] = [], doing: Doing?, waiting = 0 }
  private let bl = NSLock(); private var _board = Board(); private func board(_ f: (inout Board) -> Void) { bl.withLock { f(&_board) } }
  private func now(_ s: String) { board { $0.doing?.state = s } }
  let turn = Turn()
  var confirm: (String, [String], CGImage?) async -> Int = { _, o, _ in o.count - 1 }
  var state: (String) -> Void = { _ in }
  var dismiss: () -> Void = {}   // 停的时候把还挂着的确认框一起撤掉（按“不做”处理）
  var show: (CGRect, String, Double) -> Void = { _, _, _ in }
  var wipe: () -> Void = {}                 // 收掉屏幕上的批注
  var through: (Bool) -> Void = { _ in }    // 真鼠标要点东西的那一会儿，自己的小条让鼠标穿过去
  var overlay: ([String: Any], (Double, Double) -> CGPoint?) throws -> String = { _, _ in "" }

  // —— 人的动作 ——
  var canSeeOwner = false, canSeeKeys = false, hears: () -> Bool = { true }   // hears：监听此刻还活着没有
  private var seen = 0, answers = 0, checked = false, gentle = false   // seen：这一批认可的“真人计数”；answers：里头有几下是在答我们弹的框；checked：这一批的画面核对过没有；gentle：上一步只是打字、挪光标，界面不会大变
  // 辅助功能的等待上限要设在“全系统”那个对象上才管得到每一个元素，只设在 App 上时窗口和按钮仍是默认的 6 秒：对方一卡死，读十几个属性就是一分多钟
  init() { Hand.brisk(); reins.sees = { [weak self] in guard let self else { return false }; return self.canSeeOwner && self.canSeeKeys && self.hears() && !Perm.secret } }
  @discardableResult private func stop(_ why: String, latch: Bool = false, stale: Bool = false, loud: Bool = false) -> [String] {
    if latch { Latch.set(); lock.withLock { _revoke = true } } // 先锁死再作废排队的：中间就算有一件刚好开工，也会看见锁
    let r = reins.halt(why, stale: stale, force: latch, stop: loud); live.events.wake(); Front.shared.wanted(); dismiss(); state(latched ? "已停止" : "空闲"); return r }
  // 按停、CC 说停、睡眠、锁屏：批注收掉，本机的画面流也关掉，什么都不留在后面。只是松手（release）或者取消一个请求，批注留着
  @discardableResult func halt(latch: Bool, clean: Bool = false) -> [String] { let r = stop(latch ? "stopped_by_owner" : "cancelled", latch: latch, stale: latch, loud: latch || clean); if latch || clean { wipe(); live.stop() }; return r }
  // 睡眠、锁屏、换显示器：当场停下松手，排着队的也作废，旧画面旧编号都不能再用，之后不会自己接着做
  func interrupt(_ why: String) { stop(why, stale: true); wipe(); live.stop() }
  func resume() { Latch.clear(); reins.resume(); state("空闲") }     // 只有小窗上的“继续”能调用。停着的时候发来、还排着队的，不能因为点了“继续”就自己做起来
  var latched: Bool { Latch.on }
  var hasApp: Bool { hand != nil }
  var why: String { reins.cut.why }
  var stopped: Bool { if reins.halted { return true }; if !Latch.on { return false }; sync(); if !reins.halted { reins.halt("stopped_by_owner", stale: true, stop: true) }; return true } // 停的记号刚立、原因还没记下的那一瞬间被问到：当场补记，不然报出去的是上一次的原因
  static let backdrop = CGColor(red: 0.15, green: 0.15, blue: 0.15, alpha: 1) // 要一直留着：系统的设置项只记地址不保管，用临时的颜色会崩
  private var shown = false // 让开的那一刻，小条上已经写了“停手后接着做”，等的时候不再写一遍
  private var trippedAt = 0.0 /* 那是什么时候 */, unread = false // unread：换到这个 App 以后还没列过它的清单
  private func trip() { tripped = true; trippedAt = mono() }
  private var tripped = false // 上一个动手的请求（act、open_app）没做成，那以后 Claude 还没另外看过一眼
  // 每次要动真鼠标真键盘、或把 App 拿到最前面之前：等他停手，等不到就不抢。喊停以后更不能再抢。刚切到前台他就敲键盘的，不等，马上让开
  func calm(_ h: Hand, _ c: Channel = .pointer) throws { let t = mono(); var told = shown ? "停手后接着做" : ""; shown = false; defer { paused += mono() - t; if !told.isEmpty { state("正在操作 \(h.name)"); now("running") } }; try h.yield()
    do { try reins.calm(for: c, { self.stopped || h.over }) { sits in let s = sits ? "挪开光标就接着做" : h.did.waits > 0 ? "停手后接着做" : "等你停手满一秒"; if s != told { told = s; self.state(s); self.now("waiting_for_owner") } } stuck: { self.state($0) } } catch is CancellationError { throw h.yielded() } } // 不是喊停，就是他敲了键（over 刚问过，不再问第二遍：再问可能正好过了那三秒）
  // 开真鼠标真键盘的门：先核对目标没变，再看核对的这一会儿他动过没有，动过就让给他
  func open(_ p: Pass, _ c: Channel = .pointer) throws { try Input.shared.open(p); try reins.grab(c); board { $0.doing?.channel = c } }

  // —— 权限 ——
  static var labOnly = false // 只许碰测试窗口：不看总是允许名单，也不弹确认
  // --only 包名[,包名]：除了测试窗口，只许请求这几个 App，别的一律不碰，也不弹确认。包名要一字不差（不分大小写）。写了 --only 却没给名字，按一个都不许算
  static var only: Set<String>?
  static func onlyList(_ a: [String]) -> Set<String>? { let at = a.indices.filter { a[$0] == "--only" }; if at.isEmpty { return a.contains { $0.hasPrefix("--only=") } ? [] : nil }
    return Set(at.flatMap { i -> [String] in guard a.indices.contains(i + 1), !a[i + 1].hasPrefix("-") else { return [] }; return a[i + 1].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty } }) }
  static func offered(_ id: String) -> Bool { Safety.labIDs.contains(id) || (only?.contains(id.lowercased()) ?? true) }
  private func allowed(_ id: String) -> Bool { if Self.labOnly { return Safety.labIDs.contains(id) }; return Safety.labIDs.contains(id) || once[id] != nil }
  // 每个会话第一次用某个 App 都问。不看盘上的“总是允许”：CC 有命令行，那份设置它自己就能改
  func allow(_ id: String, _ name: String) async throws {
    if Safety.appDenied(id: id, name: name) { throw Err("denied_app", "\(name) 在永久禁止名单里") }; if allowed(id) { return }; if Self.labOnly { throw Err("lab_only", "现在是仅测试窗口模式，不能碰 \(name)") }
    if !Self.offered(id) { throw Err("app_not_enabled", "机主只放开了指定的几个 App，\(name) 不在里面。停下告诉他，别换别的办法") }
    asks += 1; state("等你确认"); now("waiting_for_confirmation"); switch await confirm("Claude Code 想操作「\(name)」。它窗口里的画面和文字会发给 Claude。", ["这次会话允许", "不允许"], nil) { case 0: if stopped { throw CancellationError() }; reins.forgive() /* 他刚在小条上答完，光标就在那儿，不是停着要按“停” */; now("running"); once[id] = name; default: if stopped { throw CancellationError() }; throw Err("not_approved", "机主没有允许操作 \(name)") } }

  // 测试窗口只认这三个名字。没开着的，只替他开 DeskLab：在后台打开放在 DeskPilot 旁边的那一份，编号对不上的不开。另外两个不替他开：DeskWeb 那头没人喂话就自己退出，DeskShop 一启动可能抢到最前面
  static let labs = ["DeskLab": "com.karin.desklab", "DeskWeb": "com.karin.deskweb", "DeskShop": "com.karin.desklab.shop"]
  static func beside(_ name: String, _ here: URL = Bundle.main.bundleURL) -> URL? { guard name == "DeskLab", let id = labs[name] else { return nil }; let u = here.deletingLastPathComponent().appendingPathComponent(name + ".app"); return Bundle(url: u)?.bundleIdentifier == id ? u : nil }
  // 换一双手：停没停、他让不让、要不要问，都接到这一个会话上
  func hook(_ r: NSRunningApplication) -> Hand {
    let h = Hand(r); h.stopped = { [weak self] in self?.stopped ?? true }; h.pointerBusy = { [weak self] b in self?.through(b) }; h.grants = grants; h.reins = reins
    h.beforeInput = { [weak self] in if self?.stopped ?? true { throw CancellationError() } } // 打字分好几下写：两下之间他按了停，后一下也不写
    h.calm = { [weak self, weak h] c in if let self, let h { try self.calm(h, c) } }; h.ask = { [weak self] q, o, pic in guard let self else { return o.count - 1 }; return try await self.question(q, o, pic) }
    return h }
  func openApp(_ name: String, mark: Reins.Mark? = nil) async throws -> [String: Any] {
    try ready(); let fell = (tripped, trippedAt); trip(); try reins.begin(mark); let at = mono(); board { $0.doing = Doing(step: 1, of: 1, op: "open_app", at: at, state: "running") }; defer { board { $0.doing = nil }; calmDown() }
    let lab = Self.labs[name], place: URL?; if let lab { place = NSRunningApplication.runningApplications(withBundleIdentifier: lab).first?.bundleURL ?? Self.beside(name) } else { place = Apps.find(name) }
    guard let u = place else { throw Err("no_such_app", lab == nil ? "没找到「\(Self.short(name))」。换成它在“应用程序”里显示的名字再试一次，还找不到就告诉机主，别接着猜" : "测试窗口 \(name) 没开着，这边也开不了它，请机主打开以后再来") }
    let id = Bundle(url: u)?.bundleIdentifier ?? "", nm = FileManager.default.displayName(atPath: u.path).replacingOccurrences(of: ".app", with: ""); try await allow(id, nm)
    let c = NSWorkspace.OpenConfiguration(); c.activates = false; c.addsToRecentItems = false
    let b4 = Hand.frontmost ?? 0, t0 = mono(), his = b4 > 0 ? Home.window(b4) : nil
    let r: NSRunningApplication; if let x = NSRunningApplication.runningApplications(withBundleIdentifier: id).first, Hand(x).window != nil { r = x } else { if stopped { throw CancellationError() }; guard turn.take() else { throw Err("busy", "另一个控制者正在操作这台电脑，先不打开新的 App") }; defer { turn.drop() }; r = try await within(15_000, nm, stopped: { [weak self] in self?.stopped ?? true }) { try await NSWorkspace.shared.openApplication(at: u, configuration: c) } }
    if Safety.appDenied(id: r.bundleIdentifier, name: r.localizedName ?? "") || r.bundleIdentifier != id { throw Err("denied_app", "打开以后发现它不是 \(nm)，没有操作") } // 以真正跑起来的那个为准
    let h = hook(r)
    let end = Date().addingTimeInterval(6); while h.window == nil, Perm.ax, Date() < end { if stopped { throw CancellationError() }; try await Task.sleep(nanoseconds: 60_000_000) }
    guard h.window != nil else { throw Perm.ax ? Err("no_window", "\(nm) 没有打开的窗口") : Err("no_accessibility_permission", "没有辅助功能权限，看不到 \(nm) 的窗口") }; if b4 != h.pid, Hand.frontmost == h.pid, !Front.shared.led(to: h.pid, from: b4, since: t0, reins) { Home.shared.leaving(b4, his, to: h.pid) { [reins] in reins.touched($0.over, since: $0.at, owner: Hand.owners($0.over)) } }; adopt(h); (tripped, trippedAt) = fell; return ["app": h.name, "bundleId": id] } // 等到窗口才换过去：没打开成的，手上还是原来那个 App、原来那份清单

  // —— 做完 ——
  // Claude 说这件事做完了：把他送回我们把 App 拿上来以前的那扇窗。他自己换过窗口、正用着这个 App、手还没停、听不见他的，都不动，照实说为什么
  func finish(mark: Reins.Mark? = nil) throws -> [String: Any] {
    try ready(); guard Home.shared.way != nil else { return ["returned": false, "why": "nothing_to_return"] }
    guard turn.take(peek: true) else { throw Err("busy", "另一个控制者正在操作这台电脑，没有换窗口") }; defer { turn.drop() }
    try reins.begin(mark); let at = mono(); board { $0.doing = Doing(step: 1, of: 1, op: "done", at: at, state: "running") }; defer { board { $0.doing = nil }; if !latched { state("空闲") } }
    let why = try Home.shared.back(reins, { self.stopped }) { self.state("等你停手就送你回去"); self.now("waiting_for_owner") }
    return why.map { ["returned": false, "why": $0] } ?? ["returned": true] }

  // 换到这个 App：手里原来的清单不是它的
  private func adopt(_ h: Hand) {
    if hand !== h { live.stop(); liveWindow = nil; gotAt = 0 }
    hand = h; listed = []; listedAt = 0; lookedAt = 0; unread = true }

  // —— 看 ——

  // 压在主窗口前面、又不是另一扇正式窗口的：菜单、气泡、补全列表、贴着窗口的面板。它们是单独的窗口，不一起截的话模型看不见，却会点进去。ws 从前到后，proper 是这个 App 正式窗口的位置
  static func extras(_ ws: [(num: Int, r: CGRect, layer: Int)], main: Int, proper: [CGRect]) -> Set<Int> { let k = ws.firstIndex { $0.num == main } ?? 0, box = ws.first { $0.num == main }?.r ?? .null
    func near(_ a: CGRect, _ b: CGRect) -> Bool { abs(a.minX - b.minX) + abs(a.minY - b.minY) + abs(a.width - b.width) + abs(a.height - b.height) < 4 }
    return Set(ws.enumerated().filter { i, w in w.num != main && w.r.width > 8 && w.r.height > 8 && (w.layer == 101 || i < k && w.r.intersects(box) && !proper.contains { near($0, w.r) }) }.map(\.element.num)) }
  // 目标 App 的窗口有没有变（多了弹窗、挪了位置、换了窗口）。前后次序不算：抬窗口本来就会改次序
  private func windowSig() -> Int {
    #if TESTING
    if let fakeSig { return fakeSig() }
    #endif
    var h = Hasher(); h.combine(Screen.sig); if let p = hand?.pid { let sk = Set(hand?.skirts().map(\.num) ?? []); for w in Hand.onscreen().filter({ $0.pid == p && !sk.contains($0.num) }).sorted(by: { $0.num < $1.num }) { h.combine(w.num); for v in [w.r.minX, w.r.minY, w.r.width, w.r.height] { h.combine(Int(v)) } } }
    if let w = hand?.window { h.combine(CFHash(w)) }; return h.finalize() }
  // 按过停止，说明他觉得哪里不对：点“继续”以后，网站、“不用再问”、别的 App 都要重新同意，只留手上这一个
  private func ready() throws { sync(); if lock.withLock({ defer { _revoke = false }; return _revoke }) { grants.clear(); once = once.filter { $0.key == hand?.bundleID } }
    if latched { reins.resume(); throw Err("stopped_by_owner", "机主按了停止。只有他在小窗上点“继续”才能恢复，不要重试") }; if Perm.locked { throw Err("screen_locked", "屏幕锁着，等机主解锁") } }
  // 停止是全机共用的：在小窗、在别的会话的小条上按的停，哪怕中间已经又点了继续，这边也按自己被按停处理。许可收回，旧画面、旧编号作废
  private func sync() { if Latch.news() { lock.withLock { _revoke = true }; reins.halt("stopped_by_owner", stale: true, stop: true) } }
  // 一件事到的时候先对一下表：别处按过停没有，再记下此刻的几个数
  func arrive(queued: Bool) -> Reins.Mark { sync(); return reins.mark(queued: queued) }
  // 看的时候也可能要问人（网站）：问完了小条要变回“空闲”
  private func calmDown() { if asks != told { told = asks; if !latched { state("空闲") } } }

  // 指纹在读窗口位置之前取：截的那一会儿窗口挪了，拿这张去点会被当成旧画面，不会点偏。刚好在动（弹出的动画、他刚松手）就等它停一下重截，最多两回。
  // 截图服务报的位置和窗口清单对不上（off），也当它还在动：12-24 真窗口里，刚打开的窗口头一张左边、上边各多出 1 点多，六秒后要点之前再截一张，范围对不上，没点成。范围现在照清单写（placed），等它站稳只是免得拍到动画半路的样子。拍满三张还差那么多，就记下这扇窗一直这样，以后差得一样就不为它等
  private var loose: [Int: [Int]] = [:]
  private func capture(region: CGRect?, window: Bool, display: CGDirectDisplayID?, maxSide: Double, keep: Bool = true) async throws -> Frame { var k = 0
    while true { let sig = windowSig(), hu = reins.human, f = try await shoot(region: region, window: window, display: display, maxSide: maxSide, keep: keep, sig, hu); k += 1
      #if TESTING
      if !f.off.isEmpty { bl.withLock { wobble.append(f.off.keys.sorted().map { "\($0) 号 \(f.off[$0]!)" }.joined(separator: "；")) } }
      #endif
      if k > 2 || windowSig() == sig && f.off.allSatisfy({ loose[$0.key] == $0.value }) { loose.merge(f.off) { $1 }; return keep ? store(f) : f }; try await Task.sleep(nanoseconds: 100_000_000) } }
  // 截图服务的那几扇里，哪扇是选定的。位置最近的不止一扇时靠标题分（辅助功能给的标题后面可能多带一截“ - Google Chrome”，所以只比开头），再不行看哪扇在屏上。浏览器还分不清就不截：另一扇开着什么网页，没问过他
  // strict：整屏那张的名单里没有别的桌面上的窗口，选定的可能根本不在里头。位置要对得上，浏览器的标题也要对得上，不能拿剩下的那扇顶替
  static func which(_ ws: [(r: CGRect, title: String, on: Bool)], _ f: CGRect, _ title: String, web: Bool, strict: Bool = false) throws -> Int? {
    func gap(_ a: CGRect) -> CGFloat { abs(a.minX - f.minX) + abs(a.minY - f.minY) + abs(a.width - f.width) + abs(a.height - f.height) }
    guard let near = ws.map({ gap($0.r) }).min(), near < (strict ? 8.001 : 60) else { return nil }; var k = ws.indices.filter { gap(ws[$0].r) <= near + 1 }; if k.count == 1, !strict || !web || title.isEmpty || ws[k[0]].title.isEmpty { return k[0] }
    // 按开头比的，只认对得最长的：“GitHub”也是“GitHub - 某仓库”的开头
    let same = k.filter { ws[$0].title == title }, some = k.filter { !ws[$0].title.isEmpty && title.hasPrefix(ws[$0].title) }, long = some.map { ws[$0].title.count }.max() ?? 0, head = some.filter { ws[$0].title.count == long }; let named = same.isEmpty ? head : same
    if strict, web, named.isEmpty { return nil }
    if !named.isEmpty { k = named }; let on = k.filter { ws[$0].on }; if !on.isEmpty { k = on }
    if web, k.count > 1 { throw Err("no_window", "这个浏览器有两扇窗口叠在同一个位置，分不清哪扇是选定的，没有截。请机主把其中一扇挪开一点再看") }; return k.first }
  // 窗口在哪儿照窗口清单，鼠标点下去也是照它；截图服务报的会慢一拍，清单里没有的（不在屏上）才用它说的
  static func placed(_ g: (num: Int, r: CGRect), _ list: [(num: Int, r: CGRect)]) -> CGRect { list.first { $0.num == g.num }?.r ?? g.r }
  // 哪几扇窗两边说的位置不一样：左、上、宽、高各差多少，单位 0.1 点。四舍五入都是 0 就算一样；清单里没有的不比
  static func loose(_ got: [(num: Int, r: CGRect)], _ list: [(num: Int, r: CGRect)]) -> [Int: [Int]] { var o: [Int: [Int]] = [:]; for g in got { let d = astray(g.r, placed(g, list)); if !d.isEmpty { o[g.num] = d } }; return o }
  static func astray(_ a: CGRect, _ b: CGRect) -> [Int] { let d = [a.minX - b.minX, a.minY - b.minY, a.width - b.width, a.height - b.height].map { Int(($0 * 10).rounded()) }; return d.contains { $0 != 0 } ? d : [] }
  static func said(_ r: CGRect) -> String { func n(_ v: CGFloat) -> String { let k = (v * 10).rounded() / 10; return k == k.rounded() ? "\(Int(k))" : "\(k)" }; return "\(n(r.minX)),\(n(r.minY)) \(n(r.width))×\(n(r.height))" }
  private func shoot(region: CGRect?, window: Bool, display: CGDirectDisplayID?, maxSide: Double, keep: Bool, _ sig: Int, _ hu: Int) async throws -> Frame {
    #if TESTING
    if let fakeShot { let (i, m) = fakeShot(); var at = m, off: [Int: [Int]] = [:]
      if let got = fakeGot?() { let here = Hand.onscreen().map { (num: $0.num, r: $0.r) }; at = Map(display: m.display, region: Self.placed(got[0], here), px: m.px); off = Self.loose(got, here) }
      return Frame(map: at, img: i, time: mono(), windows: sig, human: hu, window: window, wins: fakeWins, asked: region, side: maxSide, off: off) }
    #endif
    guard Perm.screen else { throw Err("no_screen_permission", "没有屏幕录制权限") }
    let halted = { [weak self] in self?.stopped ?? true }, content = try await within(6000, "截图服务", stopped: halted) { try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: !window) }, screens = Screen.all(); guard !screens.isEmpty else { throw Err("no_display", "没有亮着的显示器") }
    let cfg = SCStreamConfiguration(), filter: SCContentFilter, area: CGRect, disp: Screen, box = hand.flatMap { $0.window.flatMap(axFrame) }; var wins: Set<Int> = [], cut = false, off: [Int: [Int]] = [:]
    func inside(_ r: CGRect, _ o: CGPoint) -> CGRect { CGRect(x: r.minX - o.x, y: r.minY - o.y, width: r.width, height: r.height) }
    if window {
      guard let h = hand, let w = h.window, let f = axFrame(w) else { throw Err("no_window", "先用 open_app 选定 App") }
      let mine = content.windows.filter { $0.owningApplication?.processID == h.pid }
      guard let k = try Self.which(mine.map { ($0.frame, $0.title ?? "", $0.isOnScreen) }, f, axStr(w, "AXTitle"), web: Safety.isBrowser(h.bundleID)) else { throw Err("no_window", "截不到这个窗口") }; let s = mine[k]
      wins = [Int(s.windowID)]
      // 右键菜单、下拉菜单、气泡是另外的窗口：开着的时候连它们一起截，不然模型看不见，也就点不到。比主窗口还大的不撑大画面
      let list = Hand.onscreen().filter { $0.pid == h.pid }, up = Self.extras(list.map { ($0.num, $0.r, $0.layer) }, main: Int(s.windowID), proper: h.proper), menus = h.bar() == nil ? nil : Set(list.filter { $0.layer == 101 }.map(\.num)) /* 光标在地址栏里：弹出来的只截菜单，候选列表不截 */, pop = mine.filter { $0.isOnScreen && up.contains(Int($0.windowID)) && menus?.contains(Int($0.windowID)) != false }
      let got = ([s] + pop).map { (num: Int($0.windowID), r: $0.frame) }, here = list.map { (num: $0.num, r: $0.r) }, at = got.map { Self.placed($0, here) }, home = at[0]; off = Self.loose(got, here)
      if !pop.isEmpty, s.isOnScreen, let c = Screen.cover(home, at.dropFirst().filter { $0.width * $0.height <= home.width * home.height }, screens), let sd = content.displays.first(where: { $0.displayID == c.screen.id }) {
        disp = c.screen; cut = c.cut; wins.formUnion(pop.map { Int($0.windowID) })
        filter = SCContentFilter(display: sd, including: [s] + pop); area = region?.intersection(c.area) ?? c.area; cfg.sourceRect = inside(area, c.screen.bounds.origin)
      } else {
        guard let d = Screen.pick(nil, home, screens) else { throw Err("no_display", "没有亮着的显示器") }; disp = d
        filter = SCContentFilter(desktopIndependentWindow: s); area = region?.intersection(home) ?? home; cfg.ignoreShadowsSingleWindow = true
        if region != nil { cfg.sourceRect = inside(area, home.origin) } }
    } else {
      guard let s = Screen.pick(display, box, screens), let sd = content.displays.first(where: { $0.displayID == s.id }) else { throw Err("no_display", "没有这个显示器") }
      // 只有允许过的 App 会出现在画面里；其余（含禁止名单、自己的浮层）一律不入镜
      let ok = content.applications.filter { allowed($0.bundleIdentifier) && !Safety.appDenied(id: $0.bundleIdentifier, name: $0.applicationName) }
      // 浏览器的窗口只放正在操作、网址刚核对过的那一个，别的窗口开着什么网页没人看过。
      // 一定要把放进去的窗口一个个点名：“按 App 放、再写几个例外窗口”那种写法，例外里如果有不该看的 App 的窗口，反而会被放进画面（12-22 实测出过一次）
      let pids = Set(ok.map(\.processID)), own = hand.flatMap { h -> CGWindowID? in guard Safety.isBrowser(h.bundleID), let w = h.window, let f = axFrame(w) else { return nil }; let ws = content.windows.filter { $0.owningApplication?.processID == h.pid }; return (try? Self.which(ws.map { ($0.frame, $0.title ?? "", $0.isOnScreen) }, f, axStr(w, "AXTitle"), web: true, strict: true)).flatMap { $0 }.map { ws[$0].windowID } }
      let show = content.windows.filter { w in guard w.frame.intersects(s.bounds), let a = w.owningApplication, pids.contains(a.processID) else { return false }; if !Safety.isBrowser(a.bundleIdentifier) { return true }
        return w.windowID == own }
      guard !show.isEmpty else { throw Err("no_window", own == nil && hand.map { Safety.isBrowser($0.bundleID) } == true ? "选定的浏览器窗口不在显示器 \(s.id) 当前的桌面上，或者分不清是哪一扇，没有截" : "显示器 \(s.id) 上没有允许过的窗口" + (box.flatMap { b in screens.first { $0.id != s.id && $0.bounds.intersects(b) } }.map { "，选定的窗口在显示器 \($0.id)" } ?? "")) }; wins = Set(show.map { Int($0.windowID) })
      filter = SCContentFilter(display: sd, including: show); cfg.backgroundColor = Self.backdrop; disp = s; area = region?.intersection(s.bounds) ?? s.bounds; cfg.sourceRect = inside(area, s.bounds.origin)
    }
    guard area.width >= 4, area.height >= 4 else { throw Err("bad_region", "区域太小或在画面外") }
    Eye.plan(area.size, scale: filter.pointPixelScale > 0 ? Double(filter.pointPixelScale) : disp.scale, maxSide: maxSide, cfg)
    if let h = hand, Safety.isBrowser(h.bundleID) { cfg.includeChildWindows = false } // 系统默认连子窗口一起截；要的菜单上面已经点了名
    let shade = hand?.veil() ?? [], page = keep ? hand?.here ?? "" : "", focus = keep ? hand.flatMap { axEl($0.app, "AXFocusedUIElement") }.map(Spot.init) : nil, t = mono()
    let raw: CGImage = try await within(6000, "截图服务", stopped: halted) { try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg) }, veil = shade + (hand?.veil() ?? []) // 截之前、截完各量一次：截的那一会儿它可能正在变大
    guard let img = Eye.paint(raw, veil, area) else { throw Err("no_window", "画面没遮好，没有交出去，重新 observe") }
    return Frame(map: Map(display: disp.id, region: area, px: CGSize(width: img.width, height: img.height)), img: img, time: t, windows: sig, human: hu, window: window, wins: wins, asked: region, side: maxSide, box: box ?? .null, page: page, focus: focus, cut: cut, off: off, veiled: !veil.isEmpty) }
  // 只有交给模型的画面才编号存着；盯屏和核对用的不占位置
  private func store(_ f: Frame) -> Frame { n += 1; var g = f; g.id = "f\(n)"; frames.append(g); if frames.count > 6 { frames.removeFirst() }; return g }

  // Claude 会把超限的图缩小（长边、28 像素一格的格数都有上限），坐标就会对不上。所以出图前就压到上限以内，保证一比一。
  static func fit(_ s: CGSize, scale: Double, maxSide: Double) -> (Int, Int) { var k = min(scale, min(maxSide, 1568) / max(s.width, s.height))
    while true { let w = max(1, Int((s.width * k).rounded())), h = max(1, Int((s.height * k).rounded())); if ((w + 27) / 28) * ((h + 27) / 28) <= 1560 { return (w, h) }; k *= 0.99 } }

  // 本机盯着看：模型接口收不了视频流，所以由本机开着画面流盯，有动静才回给模型一张图，外加时间线和中间一闪而过的样子
  let live = Live()
  private var liveWindow: AXUIElement?, gotAt = 0.0
  // 只在刚截过同一窗口、系统窗口号和 AX 身份都匹配时复用。watch 没有刚截的图，重新认窗。
  private func liven(_ captured: Frame? = nil) async throws {
    do {
      guard Perm.screen else { throw Err("no_screen_permission", "没有屏幕录制权限") }
      guard let h = hand, let w = h.window, let box = axFrame(w) else { throw Err("no_window", "先用 open_app 选定 App") }
      if let old = liveWindow, CFEqual(old, w) {
        if let f = captured, Live.near(f.box, box), let id = f.wins.first,
           live.matches(pid: h.pid, windows: f.wins, box: f.box, area: f.map.region),
           live.touch(pid: h.pid, window: CGWindowID(clamping: id), size: f.map.region.size) { return }
      } else { live.stop(); liveWindow = nil }
      let content = try await within(6000, "截图服务", stopped: { [weak self] in self?.stopped ?? true }) {
        try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
      }
      try Task.checkCancellation()
      if stopped { throw Err(why, "观察被打断") }
      let mine = content.windows.filter { $0.owningApplication?.processID == h.pid }
      let list: [Live.Candidate] = mine.map { (h.pid, $0.windowID, $0.frame, $0.title ?? "") }
      guard hand === h, let current = h.window, CFEqual(w, current), let now = axFrame(current), Live.near(box, now),
            let id = Live.target(list, pid: h.pid, box: now, title: axStr(w, "AXTitle")),
            let target = mine.first(where: { $0.windowID == id }) else {
        throw Err("no_window", "无法唯一确认正在看的窗口，请等窗口稳定后重试")
      }
      try await live.start(target)
      liveWindow = w
    } catch {
      live.stop(); liveWindow = nil; throw error
    }
  }
  private func sameStream(_ f: Frame) -> Bool {
    guard f.window, let h = hand, let expected = liveWindow, let current = h.window, CFEqual(expected, current),
          let box = axFrame(current), Live.near(box, f.box) else {
      live.stop(); liveWindow = nil
      return false
    }
    return live.matches(pid: h.pid, windows: f.wins, box: f.box, area: f.map.region)
  }
  func watch(_ a: [String: Any], mark: Reins.Mark? = nil) async throws -> ([String: Any], [Data]) {
    try ready(); guard let h = hand else { throw Err("no_window", "先用 open_app 选定 App") }; try reins.begin(mark); let since = mono()
    let until = try Self.str(a, "until") ?? "change", want = try Self.str(a, "text") ?? "", limit = try min(15_000, max(200, Self.num(a, "timeoutMs") ?? 5000)); guard ["change", "stable", "text"].contains(until) else { throw Err("bad_args", "until 只有 change / stable / text") }
    if until == "text", want.isEmpty { throw Err("bad_args", "until text 需要 text") }
    state("正在看 \(h.name)"); defer { if !latched { state("空闲") } }
    return try await looking(h) { try await liven(); let t0 = mono(), n0 = live.frames; var met = false, read = 0.0, stableAt: Double?
      func active() throws {
        try Task.checkCancellation()
        if self.stopped { throw Err(self.why, "观察被打断") }
        guard self.live.running else { throw Err("no_window", "窗口关了，或者录屏被系统停了") }
      }
      // 先拿版本再查条件，注册等待前恰好来的变化也不会漏。25ms 只用来兜底检查外部停止。
      func wait(_ revision: UInt64, until end: Double) async throws {
        let remaining = end - mono()
        if remaining > 0 { try await self.live.events.waitForChange(since: revision, timeoutMS: min(25, Int(ceil(remaining)))) }
      }
      while mono() - t0 < limit {
        let revision = live.events.revision
        try active()
        let c = live.lastChange, now = mono()
        if until == "change", c > t0 { met = true; break }
        var end = t0 + limit
        if until == "stable", let quiet = live.quietSince {
          let due = max(quiet, t0) + 400
          if now >= due { stableAt = quiet; met = true; break }
          end = min(end, due)
        }
        if until == "text" {
          if c > read || now - read >= 500 { read = now; if (try? h.scan().text.contains(want)) == true { met = true; break } }
          end = min(end, read + 500)
        }
        try await wait(revision, until: end)
      }
      let took = mono() - t0
      if until == "change", met {
        let end = mono() + 120 // 保留变完再拍的时间，期间喊停也立即醒
        while mono() < end { let revision = live.events.revision; try active(); try await wait(revision, until: end) }
      }
      try active()
      let f = try await capture(region: nil, window: true, display: nil, maxSide: 1400), had = panes(h)
      try active()
      let same = sameStream(f)
      if !same || (until == "stable" && stableAt != live.quietSince) { met = false }
      let (line, pics): ([[String: Any]], [([String: Any], Data)]) = same ? seen(since: t0, f) : ([], [])
      gotAt = f.time
      var o = describe(f); o["met"] = met; o["watchedMs"] = took.rounded(); o["looks"] = live.frames - n0; o["changes"] = line; if !pics.isEmpty { o["passing"] = pics.map(\.0); o["passingNote"] = "Small pictures after the main one, oldest first: states that appeared and were gone again. Not usable for coordinates." }
      lookedAt = since; lookedPanes = had; h.known = since; reins.looked(since: since); tripped = false; return (o, [Self.jpeg(f.img)] + pics.map(\.1)) } }
  // 两次“看”之间闪过又消失的画面，也附给模型。画面流开不了不影响正常的看
  private func missed(_ o: inout [String: Any], _ f: Frame) async -> [Data] { let t = gotAt; gotAt = f.time; let was = live.running
    do { try await liven(f) } catch { return [] }
    guard was, t > 0, mono() - t < Live.keep, sameStream(f) else { return [] }
    let p = seen(since: t, f).1.suffix(2); if !p.isEmpty { o["passing"] = p.map(\.0); o["passingNote"] = "Small pictures after the main one: states that appeared since your last frame and are gone again. Not usable for coordinates." }; return p.map(\.1) }
  // 从某一刻到现在发生过什么：变化的时间和位置（坐标按最后那张图），以及出现过又消失的画面。浏览器不附中间画面：中途可能跳去过没问过的网站
  private func seen(since t: Double, _ f: Frame) -> ([[String: Any]], [([String: Any], Data)]) {
    return (live.timeline(since: t, scaleTo: f.map.px), Safety.isBrowser(hand?.bundleID ?? "") ? [] : live.passing(since: t, limit: 3).map { (["fromMs": max(0, $0.from).rounded(), "toMs": $0.to.rounded()], Self.jpeg($0.img)) }) }
  // 看之前先过网页那一关；没过就把画面流也关掉
  private func looking<T>(_ h: Hand, _ f: () async throws -> T) async throws -> T { do { return try await h.looking(f) } catch let e as Fail where ["denied_page", "not_approved", "stale_frame"].contains(e.code) { live.stop(); throw e } }
  static func jpeg(_ i: CGImage) -> Data { Eye.jpeg(i) }
  // 两种坐标分开写清楚：图片像素（动手用）和桌面的点（只供参考）。光标在这张图的哪个像素也一并给，不用模型自己换算
  static func where_(_ m: Map, mouse p: CGPoint) -> [String: Any] { let r = m.region; func k(_ v: Double) -> Double { (v * 10_000).rounded() / 10_000 }
    return ["coordinates": "act takes x,y as pixels of THIS picture: x 0-\(Int(m.px.width) - 1), y 0-\(Int(m.px.height) - 1) from its top left. Pass them as you see them, never convert. imageOnDesktop, mouse x,y and displays are desktop points instead: 0,0 is the top left of the main display, and a display to its left or above has negative values. Those are for your information, never for act.",
      "imageOnDesktop": ["x": k(r.minX), "y": k(r.minY), "width": k(r.width), "height": k(r.height)], "pointsPerPixel": [k(r.width / m.px.width), k(r.height / m.px.height)], "mouse": ["x": k(p.x), "y": k(p.y), "inImage": m.inside(p).map { $0 as Any } ?? NSNull()] as [String: Any]] }
  static func note(window: Bool, cut: Bool, off: Bool, veiled: Bool = false) -> String { "Only approved apps are drawn; overlays and other apps are left out, so something may be covering this window." + (window ? "" : " The menu bar is not drawn either: use the menu step for it. You can only click windows of the selected app; open_app the other one first.") + (cut ? " Part of this window is on another display or off screen and is not drawn." : "") + (veiled ? " The address bar and the suggestions under it are covered in grey on purpose: they show the owner's browsing history. Nothing in there can be read or clicked. Press return to open what you typed, or escape to give up; up, down and tab are refused there." : "") + (off ? " Part of this picture lies outside every display: a click there is refused (off_screen)." : "") }
  private func describe(_ f: Frame) -> [String: Any] { let all = Screen.all(), r = f.map.region, lit = all.reduce(0) { let x = $1.bounds.intersection(r); return $0 + (x.isNull ? 0 : x.width * x.height) }
    return ["frameId": f.id, "capturedAtMs": f.time.rounded(), "ageMs": (mono() - f.time).rounded(), "image": ["width": f.img.width, "height": f.img.height], "displayId": f.map.display, "displays": all.map(\.json), "app": hand?.name ?? "", "window": hand.flatMap { $0.window.map { axStr($0, "AXTitle") } } ?? "", "windows": hand?.titles ?? [], "document": hand?.document ?? "", "appInFront": hand.map { Hand.frontmost == $0.pid } ?? false,
      "note": Self.note(window: f.window, cut: f.cut, off: lit < r.width * r.height - 1, veiled: f.veiled)].merging(Self.where_(f.map, mouse: CGEvent(source: nil)?.location ?? .zero)) { $1 } }

  // tail：不是 Claude 自己要看的，是做完一批顺手附上的那一眼。附上了不等于它看过：同一条消息里跟着发来的下一批，写的时候还没这张图
  func observe(_ a: [String: Any], mark: Reins.Mark? = nil, tail: Bool = false) async throws -> ([String: Any], [Data]) { defer { calmDown() }
    try ready(); try reins.going(mark); reins.clear(); if turn.look() { reins.stir(); trip() } /* 上次看过以后别的控制者动过：旧画面、旧编号都不算数了，只写了菜单的也要先看过，哪怕这一眼没看成，或者只看图没列清单 */; let since = mono(), mode = try Self.str(a, "mode") ?? "window", did = try Self.num(a, "displayId"); var out: [String: Any] = [:], img: [Data] = [], had: Hand.Panes? // had：图截完、清单还没读的那一刻有哪几扇窗。读一遍要几百毫秒，这当中弹出来的图里、清单里都没有，不能算看过
    guard ["window", "display", "elements"].contains(mode) else { throw Err("bad_args", "mode 只有 window / display / elements") }; if mode == "elements", hand == nil { throw Err("no_window", "先用 open_app 选定 App") }
    let words = try mode == "elements" || Self.flag(a, "elements") ?? true
    func look() async throws { var got: Frame?; had = nil
      if mode != "elements" { let f = try await capture(region: nil, window: mode == "window", display: did.map { UInt32(clamping: Int(max(0, min(4e9, $0)))) }, maxSide: 1400); had = hand.map(panes); out = describe(f); if a["transform"] as? Bool == true { out["transform"] = f.map.json }; got = f; img = [Self.jpeg(f.img)]; if mode == "window" { img += await missed(&out, f) } }
      if words, let h = hand { let t = mono(), ep = reins.epoch, own = h.handled /* 读一遍就清空，先留下 */, p = had ?? panes(h); had = p; let r = try h.read(), s = list(h.nodes, cut: r.cut, h.placed, p, at: t, ep, own: own); out["elements"] = h.nodes.isEmpty ? r.text : s
        // 元素太稀（游戏、自绘界面）就本机认一遍画面上的字，平时不跑
        if mode == "window", let f = got, let s = h.spots(), Read.sparse(s, f.img, f.map.region) { let ts = Read.fresh(await memo.look(f.img), s, f.map.px, f.map.region); texts = (f.id, ts); if !ts.isEmpty { out["texts"] = Read.list(ts); out["textsNote"] = "Few elements here, so this is text read from the picture. Click one with {do:'click',id:'t3'} and this frameId." } } } }
    if let h = hand { try await looking(h, look); lookedAt = since; lookedPanes = had ?? panes(h); h.known = since } else { try await look() }
    reins.looked(since: since); if !tail { tripped = false }; return (out, img) }
  // 记下新清单，编好号写成字。编号不重复用：每份都从 0 编的话，一条消息里连发两批、第二批照旧清单写的 7 号，会按到新清单的 7 号上去。
  // 只有一种情形沿用原来的号：从上一份到现在没断过、没有哪一批没做成、他没在这个 App 里点过敲过，别的控制者也没动过，还是同一页、同样几扇窗，一个个对下来就是原来那几个元素、名字也没变；
  // 输入框里的字、开关的状态要是变了，还得是我们自己动的那个（own）：别人改的 Claude 没看过，沿用旧号就绕开了“内容变了就不动手”那道检查（Hand.intact）
  private func list(_ ns: [Node], cut: Bool, _ place: String, _ p: Hand.Panes, at t: Double, _ ep: Int, own: [AXUIElement] = []) -> String { func kind(_ n: Node) -> Substring { n.role.prefix { $0 != "(" } } // 后面括号里的“灰的”“选中的”不算
    func known(_ n: Node, _ old: Node) -> Bool { n.value == old.value || !Hand.guarded(n) || own.contains { CFEqual($0, n.el) } }
    let his = hand.map { reins.touched($0.pid, since: listedAt, owner: Hand.owners($0.pid)) } ?? false
    let same = listedAt > 0 && ep == listedEpoch && !reins.unsettled(since: listedAt) && !his && place == listedPlace && p.same(listedPanes) && ns.count == listed.count && zip(ns, listed).allSatisfy { $0.name == $1.name && kind($0) == kind($1) && CFEqual($0.el, $1.el) && known($0, $1) }
    if !same { listedFrom = nextID }; nextID = listedFrom + ns.count; unread = false
    listed = ns; listedAt = t; listedEpoch = ep; listedPlace = place; listedPanes = p; listedPage = String(place.split(separator: "\n", omittingEmptySubsequences: false).dropLast().joined(separator: "\n")); return Hand.listing(ns, cut: cut, from: listedFrom) }
  func inspect(_ a: [String: Any], mark: Reins.Mark? = nil) async throws -> ([String: Any], [Data]) { try reins.going(mark); defer { calmDown() }
    try ready(); if reins.halted { throw Err("look_first", "刚停过，或者刚被打断，先 observe 再细看") }; let f = try frame(Self.str(a, "frameId"), fresh: false); func d(_ k: String) throws -> Double { guard let v = try Self.num(a, k) else { throw Err("bad_args", "缺 \(k)") }; return v }
    let x = try d("x"), y = try d("y"), w = try d("width"), h = try d("height"); if f.windows != windowSig() { throw Err("stale_frame", "窗口或显示器变了，重新 observe") } // 窗口挪走了，那块区域就不是模型想看的东西了
    guard w > 0, h > 0, let p = f.map.global(x, y), let q = f.map.global(min(x + w, f.map.px.width - 1), min(y + h, f.map.px.height - 1)) else { throw Err("bad_region", "区域要在那张图片里面") }
    let r = CGRect(x: p.x, y: p.y, width: q.x - p.x, height: q.y - p.y); func shot() async throws -> Frame { try await capture(region: r, window: f.window, display: f.map.display, maxSide: 1568) }
    let g: Frame; if let hand { g = try await looking(hand, shot) } else { g = try await shot() }; var o = describe(g); if a["transform"] as? Bool == true { o["transform"] = g.map.json }
    o["partOf"] = ["frameId": f.id, "x": x, "y": y, "width": w, "height": h, "note": "To act on what you see here, use this new frameId with pixels of this picture, not of the earlier one."] as [String: Any]; return (o, [Self.jpeg(g.img)]) }

  // less、idle：这一批里他答我们的框动了几下、答了多久，都不算
  private func frame(_ id: String?, fresh: Bool, less: Int = 0, _ idle: Double = 0) throws -> Frame {
    guard let f = frames.last(where: { $0.id == id }) else { throw Err("unknown_frame", "没有这张画面，重新 observe") }
    if fresh { if mono() - f.time - idle > 45_000 { throw Err("stale_frame", "画面超过 45 秒了，重新 observe") }; if f.human + less != reins.human { throw Err("stale_frame", "这张画面之后机主动过、监听断过，或者有一批没做成，用最新的那张，手上没有就重新 observe") }; if f.windows != windowSig() { throw Err("stale_frame", "窗口或显示器变了，重新 observe") }; if !f.page.isEmpty, f.page != hand?.here { throw Err("stale_frame", "网页换了一页，重新 observe") } }
    return f }
  // 动手前照样再截一张，和模型当时看到的比：要点的那一小块（拖动是两头）不一样就不动；整个界面换了样子也不动
  // lifted：刚把它切到最前面的，那一小块对不上时这么说
  private func sameAt(_ ps: [CGPoint], _ f: Frame, lifted: String? = nil) async throws -> Frame { let m = f.map, now = try await again(f)
    for (i, p) in ps.enumerated() { let r = CGRect(x: p.x - 28, y: p.y - 14, width: 56, height: 28).intersection(m.region), a = m.pixel(r.origin), b = m.pixel(CGPoint(x: r.maxX, y: r.maxY))
      // 照原样把整张再截一遍，在同一块像素上比：只截那一小块的话，缩放时落点差一点点，没变的画面也会看着不一样（12-22 真窗口实测，平均差 2.8）
      let box = CGRect(x: a.x + 0.5, y: a.y + 0.5, width: b.x - a.x, height: b.y - a.y).integral.intersection(CGRect(origin: .zero, size: m.px))
      guard let old = f.img.cropping(to: box), let new = now.img.cropping(to: box) else { throw Err("stale_frame", "要点的那一小块在画面边上，裁不出来，没法核对，重新 observe") }
      let d = Eye.differ(old, new); drift = max(drift, d.mean, d.share * 100)
      if Eye.changed(old, new) { throw Err("stale_frame", lifted ?? (i > 0 ? "要拖过去的那个位置已经变了，没有拖，重新 observe" : "那个位置的画面已经变了，重新 observe")) } }
    try await samePage(f, now); return now }
  private func again(_ f: Frame) async throws -> Frame { let now = try await capture(region: f.asked, window: f.window, display: f.map.display, maxSide: f.side, keep: false); guard now.map.px == f.map.px, Self.astray(now.map.region, f.map.region).isEmpty else { throw Err("stale_frame", "照原样再截一张，范围和你看的那张对不上（\(Self.said(f.map.region)) 变成 \(Self.said(now.map.region))），没有动，重新 observe") }; return now }
  // 整个界面是不是已经换了样子（跳了一页、换了标签、弹出一大块）。一多半都变了才多截一张，看它是停在新样子上，还是一直在动（放视频）
  private func samePage(_ f: Frame, _ now: Frame) async throws { guard Eye.spread(f.img, now.img) > 0.5 else { return }; try await Task.sleep(nanoseconds: 120_000_000); if Eye.turned(f.img, now.img, try await again(f).img) { throw Err("stale_frame", "整个界面换了样子，已经不是你看的那一页，没有动，重新 observe") } }
  // 用键盘之前：光标还在你看画面时的那个框里吗（这一批前面还没动过才比），界面还是那一页吗（上一步只是打字、挪光标就不用再截）
  private func sameFocus(_ f: Frame, _ h: Hand) async throws { let now = spot(h)
    if acted == nil, let a = f.focus, let now, !a.same(now) { throw Err("focus_lost", "光标已经不在你看画面时的那个框里了，没有动键盘，重新 observe") }
    if let a = expect, let now, !a.same(now), Safety.textRoles.contains(String(now.role.dropFirst(2))) { throw Err("focus_lost", "上一步之后光标自己跑到了另一个输入框，没有动键盘，重新 observe") }
    if !gentle { try await samePage(f, try await again(f)) } }
  // 这一步之后界面只会小改：打字、挪光标、全选、拷贝、撤销、跳到下一格
  static func soft(_ op: String, _ s: [String: Any]) -> Bool { if op == "text" { return true }; guard op == "key", let c = Safety.combo(s["keys"] as? String ?? "") else { return false }; if c.mods == ["cmd"] { return ["a", "c", "x", "v", "z"].contains(c.key) }
    return c.mods.isDisjoint(with: ["cmd", "ctrl"]) && (["left", "right", "up", "down", "home", "end", "pageup", "pagedown", "delete", "forwarddelete", "space", "tab"].contains(c.key) || c.key.count == 1) }
  // 点“看得见的字”之前：那一小块重新截、重新认，字还是那几个字才点
  private func sameText(_ t: Read.Text, _ f: Frame) async throws { let m = f.map, r = Read.patch(t, m.px), kx = m.region.width / m.px.width, ky = m.region.height / m.px.height
    let now = try await capture(region: CGRect(x: m.region.minX + r.minX * kx, y: m.region.minY + r.minY * ky, width: r.width * kx, height: r.height * ky), window: f.window, display: m.display, maxSide: max(r.width, r.height), keep: false)
    if !Read.still(t, now.img, r) { throw Err("stale_frame", "那个位置的字变了，重新 observe") } }

  // —— 参数：类型不对、布尔当数字、无穷大，都明说，不猜 ——
  static func num(_ d: [String: Any], _ k: String) throws -> Double? { guard let v = d[k], !(v is NSNull) else { return nil }; guard let x = number(v) else { throw Err("bad_args", "\(k) 要是数字") }; return x }
  static func str(_ d: [String: Any], _ k: String) throws -> String? { guard let v = d[k], !(v is NSNull) else { return nil }; guard let s = v as? String else { throw Err("bad_args", "\(k) 要是文字") }; return s }
  static func flag(_ d: [String: Any], _ k: String) throws -> Bool? { guard let v = d[k], !(v is NSNull) else { return nil }; guard let b = v as? Bool else { throw Err("bad_args", "\(k) 要是 true 或 false") }; return b }
  static func number(_ v: Any) -> Double? { guard let x = v as? NSNumber, CFGetTypeID(x) != CFBooleanGetTypeID(), x.doubleValue.isFinite else { return nil }; return x.doubleValue }
  static func short(_ s: String, _ n: Int = 40) -> String { let t = s.split(whereSeparator: \.isWhitespace).joined(separator: " "); return t.count > n ? t.prefix(n) + "…" : t } // 进确认框的字：压成一行、限长，免得把按钮挤出屏幕或冒充别的内容
  // 按着 ⌘ 或 ⇧ 点：多选、连选。⌥ 常会换成另一个命令（“全部关闭”），⌃ 点等于右键，都不给
  static func held(_ s: [String: Any]) throws -> CGEventFlags { var f: CGEventFlags = []
    for w in (try str(s, "mods") ?? "").lowercased().split(whereSeparator: { "+, ".contains($0) }) { switch w { case "cmd", "command", "⌘": f.insert(.maskCommand); case "shift", "⇧": f.insert(.maskShift); default: throw Err("bad_args", "mods 只能是 cmd、shift；右键用 right_click") } }
    return f }
  static let byID: Set<String> = ["press", "double", "type", "append", "choose"], byPoint: Set<String> = ["click", "double_click", "right_click", "hold", "move", "drag", "scroll", "text", "key"], maxText = 20_000
  // 先把整批查一遍，有一步写错就整批不做，免得做到一半才发现
  static func check(_ s: [String: Any], framed: Bool, last: Bool, px: CGSize? = nil) throws {
    func bad(_ m: String) -> Err { Err("bad_args", m) }
    guard let op = try str(s, "do") else { throw bad("缺 do") }; guard byID.contains(op) || byPoint.contains(op) || ["menu", "window", "wait"].contains(op) else { throw bad("不认识的动作 \(short(op))") }
    let onText = ["click", "double_click", "right_click", "hold"].contains(op) && Read.id(s["id"]) != nil // 点“看得见的字”：id 写 t 编号，不用坐标
    for k in onText ? ["ms"] : ["id", "x", "y", "dy", "dx", "ms"] { _ = try num(s, k) }
    func need(_ k: String) throws { if try num(s, k) == nil { throw bad("\(op) 缺 \(k)") } }
    func word(_ k: String, _ most: Int, empty: Bool = false) throws { guard let v = try str(s, k), empty || !v.isEmpty else { throw bad("\(op) 缺 \(k)") }; if v.count > most { throw Err("too_long", "\(k) 最多 \(most) 个字，这次有 \(v.count) 个") } }
    if byID.contains(op) { guard let v = try num(s, "id"), v >= 0, v < 1_000_000_000, v == v.rounded() else { throw bad("\(op) 的 id 要是清单里的编号") } }
    if byPoint.contains(op), !framed { throw bad("\(op) 需要 frameId") }
    if !(try held(s)).isEmpty, !["click", "double_click", "drag"].contains(op) { throw bad("mods 只能用在 click、double_click、drag 上") }
    switch op {
    case "type", "append": try word("text", maxText, empty: true) // 空字可以，等于清空；没写 text 不行
    case "text": try word("text", maxText)
    case "choose": try word("item", 200)
    case "key": try word("keys", 40); guard let c = Safety.combo(s["keys"] as? String ?? ""), Keys.code(c.key) != nil else { throw bad("不认识按键 \(short(s["keys"] as? String ?? ""))") }; if (try num(s, "ms") ?? 0) > 0, !c.mods.isEmpty { throw bad("按住（ms）只能用在单个键上，不能和 ⌘⇧⌥⌃ 一起：按住的那几秒里他打的字全会变成快捷键") }
    case "window": try word("title", 500); if !last { throw bad("window 要放在最后一步，换完窗口要重新看") }
    case "menu": guard let p = s["path"] as? [String], (1...6).contains(p.count), p.allSatisfy({ !$0.isEmpty && $0.count <= 200 }) else { throw bad("menu 的 path 要是 1 到 6 个菜单名") }
    case "drag": try word("label", 200); guard let p = s["path"] as? [[Any]], (2...400).contains(p.count), p.allSatisfy({ (2...3).contains($0.count) && $0.allSatisfy { number($0) != nil } }) else { throw bad("drag 的 path 要是 2 到 400 个 [x, y]，或者 [x, y, 到了以后按着停几毫秒]") }
      let w = p.map { $0.count > 2 ? number($0[2]) ?? 0 : 0 }; guard w.allSatisfy({ (0...3000).contains($0) }), w.reduce(0, +) <= 3000 else { throw bad("drag 每个点停留 0 到 3000 毫秒，合计最多 3000") }
    case "click", "double_click", "right_click", "hold": if onText { if s["label"] != nil { try word("label", 200, empty: true) } } else { try need("x"); try need("y"); try word("label", 200) }
    case "move": try need("x"); try need("y")
    default: break }
    if let px, byPoint.contains(op), !onText { let ps = op == "drag" ? (s["path"] as? [[Any]] ?? []).map { (number($0[0]), number($0[1])) } : [(try num(s, "x"), try num(s, "y"))]
      for (x, y) in ps { if let x, x < 0 || x >= px.width { throw Err("bad_coordinates", "x 不在那张图片里（宽 \(Int(px.width))）") }; if let y, y < 0 || y >= px.height { throw Err("bad_coordinates", "y 不在那张图片里（高 \(Int(px.height))）") } } } }

  // —— 动 ——
  static func channel(_ op: String) -> Channel { ["text", "key"].contains(op) ? .keys : byPoint.contains(op) ? .pointer : .none }
  // 这一步怎么算：一点没做才叫 rejected；做了一部分是 partial；发出去了说不准成没成是 unknown。后两样都不能直接重来
  static func verdict(_ code: String, _ effect: String) -> String { code == "timeout" ? "timeout" : ["partial", "unknown"].contains(effect) ? effect : "rejected" }
  // 做完以后可能弹出东西、换掉界面的那几种：下一步动手前多隔一小会儿，弹窗慢半拍出来也看得见
  static func stirs(_ op: String, _ s: [String: Any]) -> Bool { ["press", "double", "menu", "choose", "click", "double_click", "right_click", "hold", "drag"].contains(op) || op == "key" && !soft(op, s) }
  // 这些动作做完以后光标该在哪个框里：打字的就在那个框；按按钮、选下拉、干等的不会挪光标。跑到别的输入框去了，是 App 自己挪的，接着打就打错地方
  private var typing: Spot? // 这一步打字的那个框，动手以前量的：重画过、按同名重新找到的，和清单里那个不是同一个对象
  private func landing(_ op: String, _ s: [String: Any], _ h: Hand, _ was: Spot?) -> Spot? { let k = ((s["id"] as? NSNumber)?.intValue ?? -1) - listedFrom, n = listed.indices.contains(k) ? listed[k] : nil
    switch op { case "type", "append": return typing ?? n.map { Spot($0.el) }; case "choose": return was; case "wait": return expect; case "press": return n.map { x in Safety.textRoles.contains(where: x.role.hasPrefix) } == false ? was : nil; default: return nil } }
  private func spot(_ h: Hand) -> Spot? {
    #if TESTING
    if let fakeSpot { return fakeSpot() }; if fakeOne != nil || Hand.desk != nil { return nil }
    #endif
    return axEl(h.app, "AXFocusedUIElement").map(Spot.init) }
  private func panes(_ h: Hand) -> Hand.Panes {
    #if TESTING
    if let fakeSig { return Hand.Panes(nums: [fakeSig()]) }
    #endif
    return h.panes }
  // 没开工就退回的（参数写错、编号是旧的、另一边正占着……）也算没做成：同一条消息里跟着发来的下一批，是照着“这一批做成了”写的，手里的画面和编号一样作废，话里也说清楚要重新看
  func act(_ a: [String: Any], mark: Reins.Mark? = nil) async throws -> [String: Any] { var void = true
    do { return try await batch(a, mark, &void) } catch { guard void else { throw error }; trip(); reins.stir(); guard let x = error as? Err, !x.msg.contains("observe"), !["stopped_by_owner", "screen_locked", "no_accessibility_permission"].contains(x.code) else { throw error }; throw Err(x.code, x.msg + "。手里的画面和编号也作废了，先重新 observe") } }
  // void：这一趟要不要把旧画面、旧编号作废。一开工就不归这里管了，做完自己会算
  private func batch(_ a: [String: Any], _ mark: Reins.Mark?, _ void: inout Bool) async throws -> [String: Any] {
    try ready(); try reins.check(mark); guard let aid = try Self.str(a, "actionId"), !aid.isEmpty, aid.count <= 200 else { throw Err("bad_args", "缺 actionId（1 到 200 个字）") }
    guard let steps = a["steps"] as? [[String: Any]], (1...12).contains(steps.count) else { throw Err("bad_args", "steps 要 1 到 12 步，每步一个对象") }
    let key = String(decoding: (try? JSONSerialization.data(withJSONObject: steps, options: .sortedKeys)) ?? Data(), as: UTF8.self).hashValue
    if let old = done[aid] { if old.steps != key { throw Err("action_id_reused", "这个 actionId 已经用在另一批步骤上，这次没做，换一个新的") }; var o = old.out; o["duplicate"] = true; if o["status"] as? String != "completed" { o["note"] = "这是上次的结果，这次没有再做。要再做，就照最新的画面换一个新的 actionId" }; return o }
    // 上一批停在一半：现在是什么样子还没人看过。按编号的也不行，编号对应的东西可能已经变了
    if reins.mustLook { void = false; throw Err("look_first", "上一批停在一半（被打断了，或者有一步说不准成没成），现在的样子还没看过。先 observe，再决定剩下的怎么做，不要接着旧计划") }
    let f = try Self.str(a, "frameId").map { try frame($0, fresh: false) }; for (i, s) in steps.enumerated() { do { try Self.check(s, framed: f != nil, last: i == steps.count - 1, px: f?.map.px) } catch let e as Err { throw Err(e.code, "第 \(i + 1) 步：\(e.msg)。整批都没做") } }
    guard let h = hand else { throw Err("no_window", "先用 open_app 选定 App") }; guard Perm.ax else { throw Err("no_accessibility_permission", "没有辅助功能权限") }
    let ops = steps.map { $0["do"] as? String ?? "" }, ids = ops.contains(where: Self.byID.contains), page = h.here
    // 上一批没做成，这一批又只写了菜单，不带编号、也没带那以后的画面：看不出是看过结果才写的，还是同一条消息里跟着发来的，不做
    if tripped, ops.contains("menu"), !ids, f.map({ $0.time < trippedAt }) ?? true { void = false; throw Err("look_first", "上一批没做成，或者别的控制者刚动过这台电脑；这一批只写了菜单，看不出是不是看过现在的样子才写的，没有做。带上那以后截的画面的 frameId 再发，没有就先 observe") }
    if ids, unread { throw Err("unknown_element", "换到 \(h.name) 以后还没列过它的清单，手里的编号不是它的。整批都没做，先 observe") }
    if ids, listedEpoch != reins.epoch { throw Err("stale_elements", "列过清单以后停过、睡过、换过显示器，有一批没做成，或者别的控制者动过，旧编号作废，重新 observe（要带 elements）") }
    if ids, page != listedPage { throw Err("stale_elements", "网页已经换了一页，旧编号是上一页的，重新 observe") }
    // 编号是照着列清单那一刻的界面给的；菜单命令落在现在的主窗口上，照着最近一次看的算。从那以后断过、窗口多了少了、他在这个 App 里动过，都先重新看
    for (on, t, p) in [(ids, listedAt, listedPanes), (ops.contains("menu"), lookedAt, lookedPanes)] where on && t > 0 { if reins.unsettled(since: t) { throw Err("stale_elements", "上次看过之后被打断过，或者有一步说不准成没成，旧编号作废，重新 observe（要带 elements）") }
      if !panes(h).same(p) { throw Err("stale_elements", "看过之后窗口变了（多了一扇、少了一扇，或者换了焦点），没有动，重新 observe") }
      if reins.touched(h.pid, since: t, owner: Hand.owners(h.pid)) { throw Err("stale_elements", "看过之后机主在 \(h.name) 里敲过或点过，手里的编号可能对不上了，没有动，重新 observe") } }
    // 编号不在最近那份清单里的，整批都不做：是照更早那份写的，或者写错了
    if ids, listedAt > 0 { for (i, s) in steps.enumerated() where Self.byID.contains(ops[i]) { let k = (s["id"] as? NSNumber)?.intValue ?? -1; if !listed.indices.contains(k - listedFrom) { throw k < nextID ? Err("stale_elements", "第 \(i + 1) 步：编号 \(k) 是更早那份清单里的。整批都没做，手里的编号也作废了，重新 observe") : Err("unknown_element", "第 \(i + 1) 步：没有编号 \(k) 的元素，先 observe。整批都没做") } } }
    if Overlay.editing { throw Err("owner_busy", "机主正在整理屏幕上的批注，等他弄完") }; guard turn.take(peek: true) else { try ready(); throw Err("busy", "另一个控制者正在操作这台电脑") }
    defer { _ = reins.end(); board { $0.doing = nil }; Input.shared.releaseAll(); turn.drop(); if !latched { state("空闲") } }
    if turn.others { reins.murky(); throw Err("stale_elements", "你看过以后，另一个控制者（小窗，或者别的 Claude Code 会话）动过这台电脑，旧画面、旧编号都不算数，重新 observe") }
    try reins.begin(mark, Set(ops.map(Self.channel)), work: true); void = false; reins.left(); Input.shared.begin(); _ = Input.shared.tally(); h.renew(); seen = reins.human; answers = 0; checked = false; gentle = false; acted = nil; waited = 0; paused = 0; drift = 0; expect = nil; scrolled = []; shown = false; state("正在操作 \(h.name)")
    let start = mono(), sig = windowSig(), had = panes(h), most = Store.pace == .deliberate ? 60_000.0 : 30_000; var res: [[String: Any]] = [], status = "completed", ended = 0.0, stirred = false
    for (i, s) in steps.enumerated() {
      let op = ops[i], did = Did(), t = mono(), idle = waited + paused; h.did = did; var r: [String: Any] = ["step": i + 1, "do": op]; board { $0.doing = Doing(id: aid, step: i + 1, of: steps.count, op: op, at: t, state: "running") }
      var fell = true; do { if stopped { throw CancellationError() }
        if i > 0, op != "wait" { func same() -> Bool { Self.byPoint.contains(op) ? windowSig() == sig : panes(h).same(had) }
          if stirred { while mono() - ended < 90 { try await Task.sleep(nanoseconds: 10_000_000) } }
          for _ in 0..<8 where !same() { try await Task.sleep(nanoseconds: 50_000_000) } // 下拉菜单收起要一点时间，等它恢复
          func his() throws { let ch = Self.channel(op); if ch != .none { try reins.next(ch) } } // 是他动的手（拖了、点了那扇窗），就照他拿回去了说，不说成窗口自己变的
          if !same() { try his(); throw Err("window_changed", "上一步之后窗口变了，后面的没做，重新 observe") }
          if !page.isEmpty, h.here != page { try his(); throw Err("window_changed", "上一步之后换了一页，后面的没做，重新 observe") } } // 跨到新的一页，照旧计划点下去就是盲点
        if mono() - start - waited > most { throw Err("timeout", "这一批超过 \(Int(most / 1000)) 秒") }
        let was = spot(h); typing = nil; try await one(op, s, h, f, did); did.finish(); expect = landing(op, s, h, was); if op != "wait" { gentle = Self.soft(op, s); stirred = Self.stirs(op, s); ended = mono() }
        fell = false; r["status"] = "completed"; if did.effect == "unknown" { r["status"] = "unknown"; status = "unknown" } } // 整步做完了就是做完了，哪怕紧接着被喊停。发出去了没回音的不算做完，后面的不接着做
      catch _ where reins.halted { r["status"] = "interrupted"; status = "interrupted" } // 停的牌子已经立着：这一步自己报的“光标跑了”“被盖住了”“读回来对不上”，多半是他动了或者喊停带出来的，一律照牌子上的原因说。做到哪儿在 progress 里，不丢
      catch let e as Err { status = Self.verdict(e.code, did.effect); r["status"] = status; r["code"] = e.code; r["message"] = e.msg }
      catch let e as Fail { status = Self.verdict(e.code, did.effect); r["status"] = status; r["code"] = e.code; r["message"] = e.msg }
      catch is CancellationError { r["status"] = "interrupted"; status = "interrupted" }
      catch { status = Self.verdict("", did.effect); r["status"] = status; r["code"] = "internal"; r["message"] = Self.short("\(error)", 200) } // 截图服务之类的意外也要记账，否则同一个编号重发会把前几步再做一遍
      let code = r["code"] as? String; if fell || reins.halted { reins.linger(worn: code == "owner_busy" && did.waits > 0 || code == "stale_frame" && reins.taps(since: t) > 0) } // 因为他没做成的，还有他正好一动、成了“说不准”的：下一批动手前，光标要是停在小条上就等着
      h.part(); if fell { h.handBack(t) } // 没做完就停了：刚拿到最前面的，看看要不要还给他
      if acted == nil, let x = did.acted { acted = (Self.byPoint.contains(op) ? f?.time ?? 0 : lookedAt, x) }
      if status == "interrupted" { r.merge(broken) { $1 } }; r["startedAtMs"] = t.rounded(); r["endedAtMs"] = mono().rounded(); r["ms"] = (mono() - t).rounded(); if let x = did.acted { r["actedAtMs"] = x.rounded() }; if waited + paused - idle >= 1 { r["waitedMs"] = (waited + paused - idle).rounded() }; if did.waits > 0 { r["waitedAgain"] = did.waits }; r.merge(did.json) { $1 }; res.append(r); if status != "completed" { break } }
    // 停在一半、又不是他打断的（打断那边自己会记）：先看一眼才许再动
    // 这一步一点没做成的，不逼它先看，可旧画面、旧编号也不再认：一条消息里连发两批的，第二批是照着“前一批做成了”写的，不能接着做
    if status != "completed" { trip() } else if ids || ops.contains(where: { $0 == "menu" || Self.byPoint.contains($0) }) { tripped = false } /* 只等一等、换个窗口的一批，看不出它看过上一批的结果 */; if !["completed", "interrupted"].contains(status) { if ["partial", "unknown"].contains(res.last?["effect"] as? String ?? "") { reins.murky() } else { reins.stir() } }
    _ = reins.end(); Input.shared.releaseAll(); let (may, rel) = reins.slips(); var out: [String: Any] = ["actionId": aid, "status": status, "startedAtMs": start.rounded(), "endedAtMs": mono().rounded(), "steps": res, "notRun": steps.count - res.count, "released": rel]
    if !may.isEmpty { out["maybeReleasedOwners"] = may } // 我们松开的那一下，可能连他手里的也松掉了
    if status == "interrupted" { out.merge(broken) { $1 } }; if let acted, acted.seen > 0 { out["seenToActMs"] = (acted.at - acted.seen).rounded() }; if waited > 0 { out["confirmMs"] = waited.rounded() }; if reins.mustLook { out["next"] = "observe first; do not repeat the unfinished step before looking" }
    #if TESTING
    out["drift"] = (drift * 100).rounded() / 100
    #endif
    done[aid] = (key, out); order.append(aid); if order.count > 200 { done[order.removeFirst()] = nil }
    return out }
  // 为什么断的：原因，是他动的话还有哪一类、从哪听来的
  private var broken: [String: Any] { let c = reins.cut; var o: [String: Any] = ["code": c.why]; if let s = c.scope { o["scope"] = s.rawValue; o["by"] = c.by }; if c.why == "no_takeover_detection" { o["message"] = reins.deaf }; if c.why == "unclear_owner" { o["by"] = c.by; o["message"] = "松开的时候监听没跟上，分不清机主是不是也按着同一个键或鼠标按钮。已经停下，后面的没有做；他手里的可能也被松掉了。先 observe" }; return o }

  // 安全闸要问人的时候走这里：等多久不算进这一批的时间。确认前后的复核在闸里做
  private func question(_ q: String, _ o: [String], _ pic: CGImage?) async throws -> Int { let t = mono(); asks += 1; state("等你确认"); now("waiting_for_confirmation"); let i = await confirm("Claude Code 想" + q, o, pic), end = mono(); try? await Task.sleep(nanoseconds: 50_000_000) // 他点按钮那一下的“松开”可能还在路上
    waited += mono() - t; if stopped { throw CancellationError() }; state("正在操作 \(hand?.name ?? "")"); now("running"); Input.shared.begin(); let his = reins.taps(since: t) /* 只扣他答话的那几下。框开着的时候监听断过，不知道他干了什么，不扣 */; reins.forgive(since: end - 700)
    if let h = hand, reins.touched(h.pid, since: t, owner: Hand.owners(h.pid)) { reins.murky(); throw Err("stale_frame", "等你确认的时候机主在 \(h.name) 里动过，没有接着做，重新 observe") }
    answers += his; seen += his; return i } // 刚点完“做”，手还在鼠标上：要动真鼠标的话再等他停手
  private func element(_ i: Int, _ h: Hand) throws -> Node { let k = i - listedFrom; guard listed.indices.contains(k) else { throw Err("unknown_element", "没有编号 \(i) 的元素，先 observe") }; return try h.find(listed[k], listedPlace) }
  private struct Nudge: Error {} // 核对画面的时候他又挪了一下鼠标：光标、前台都还没动过
  private func one(_ op: String, _ s: [String: Any], _ h: Hand, _ f: Frame?, _ did: Did) async throws {
    #if TESTING
    if let fakeOne { return try await fakeOne(op, s, did) }
    #endif
    let ch = Self.channel(op); if ch != .none, !reins.sees() { throw Err("no_takeover_detection", reins.deaf) }
    func num(_ k: String) -> Double? { (s[k] as? NSNumber)?.doubleValue }; let text = s["text"] as? String ?? ""
    if op == "wait" { let end = mono() + min(5000, max(0, num("ms") ?? 300)); while mono() < end { if stopped { throw CancellationError() }; try await Task.sleep(nanoseconds: 20_000_000) }; return }
    if Self.byID.contains(op) { // 按元素编号：一般不动鼠标、不抢前台；要抢的时候 Hand 自己会先等人停手
      let node = try element(Int(num("id") ?? -1), h), lead = Store.pace.lead; if ["type", "append"].contains(op) { typing = Spot(node.el) }; if let r = h.box(node.el) { show(r, "", 0.7 + lead / 1000) }; let t = mono(); while mono() - t < lead { if stopped { throw CancellationError() }; try await Task.sleep(nanoseconds: 10_000_000) } // 先让他看见要按哪儿，再按
      h.meet(listedPanes); if !panes(h).same(listedPanes) { throw Err("window_changed", "正要按的时候窗口变了（多了一扇、少了一扇，或者换了焦点），没有动，重新 observe") } // 亮给他看的这一会儿里弹出来的，没看过
      switch op { case "press": try await h.press(node); case "double": try await h.double(node); case "choose": try await h.choose(node, s["item"] as? String ?? ""); default: try await h.type(node, text, append: op == "append") }
      return }
    if op == "window" { try h.pick(s["title"] as? String ?? ""); return }
    if op == "menu" { try await h.menu(s["path"] as? [String] ?? []); return }
    // 以下要用真实鼠标键盘：必须有新鲜画面，App 必须真的在最前面
    guard let f else { throw Err("bad_args", "\(op) 需要 frameId") }
    // 画面新不新只在这一批第一次用到它的时候查。之后（他点了确认框、等过他停手）只看两样：除了答我们的那一下，他又点过敲过没有；窗口变没变
    func fresh() throws { if checked { return }; _ = try frame(f.id, fresh: true, less: answers, waited); seen = f.human + answers; checked = true }
    func still() throws { if seen != reins.human { throw Err("stale_frame", reins.moved) }; if f.windows != windowSig() { throw Err("stale_frame", "窗口或显示器变了，重新 observe") } }
    try reins.next(ch); try fresh(); let asked = asks, was = ch == .keys && !h.lent ? h.focus() : nil; try await h.borrow(ch) // 过期的画面不用问人、也不用等人，直接说
    // 等他停手前后各问一次 next：这一批已经用过真鼠标的，从上一步做完到此刻他又动过，剩下的就不做了，不能当成“等他停手”等过去
    if let was, asks != asked, h.focus() != was { throw Err("stale_frame", "等你确认的时候光标换了地方，或者框里的字变了，没有动，重新 observe") }; try calm(h, h.softly(ch)); try reins.next(ch); try still()
    let I = Input.shared; var on = false, marks: [Hand.Under] = [], rest = 0, fronted = false, base: Frame? // marks：aim 查过的每一点上是哪扇窗，临按下、按下以后都拿它比。rest：核对之前等到他停手的那一刻，他一共动过几次鼠标。fronted：这一步把它切到最前面过。base：让开以后、等他停手的时候照原样拍的一张
    func pt(_ x: Double?, _ y: Double?) throws -> CGPoint { guard let x, let y, let p = f.map.global(x, y) else { throw Err("bad_coordinates", "坐标不在那张图片里") }; return p }
    func live() throws { reins.listen(); if ch == .pointer, I.foreign() { reins.take(.pointer, "cursor moved away") }; let shut = on && !I.ready; if stopped { throw CancellationError() }; if shut { throw Err("timeout", "按住超过 10 秒，已经自动松开，这一步只做了一部分，分成几步做") } // 先看门关没关，再问停没停：他一动，那边是先记下原因再关门的。反过来问，正好夹在两问中间就会把“他动了鼠标”说成“按住超时”（12-23 18:00 真出过）
      if !I.button { guard let now = Hand.frontmost else { throw Err("focus_unknown", "看不出此刻最前面是哪个 App，没有接着动，重新 observe") }; if now != h.pid { throw Err("focus_lost", "\(h.name) 不在最前面了") } } } // 正按着的时候不因为这个松手：按下以后的拖动和松开，系统都送给按下时的那个窗口
    let m = Motions(I: I, did: did, live: live, px: f.map.inside, pace: Store.pace, room: Screen.all().map(\.bounds), taken: reins.refused)
    // 窗口还在截图时的地方没有。滚动和挪光标不比画面，也要查这个
    func steady() throws { if !f.box.isNull, let w = h.frame, abs(w.minX - f.box.minX) + abs(w.minY - f.box.minY) + abs(w.width - f.box.width) + abs(w.height - f.box.height) > 2 { throw Err("stale_frame", "窗口挪了或变了大小（\(Self.said(f.box)) 变成 \(Self.said(w))），重新 observe") } }
    func note(_ p: CGPoint) { did.at(["pixel": f.map.inside(p).map { $0 as Any } ?? NSNull(), "desktop": [p.x, p.y].map { ($0 * 10).rounded() / 10 }, "displayId": Int(Screen.at(p)?.id ?? 0)]) }
    func grab(_ p: Pass) throws { try open(p, ch); on = true }; defer { I.releaseAll(); reins.free(); through(false) }
    func settle() throws { try reins.next(ch); try calm(h, h.softly(ch)); try reins.next(ch); rest = reins.settled; try still(); try steady() }
    // 让开过一回、重来的那趟多查两样：还在那一页；整扇窗和让开时拍的那张比，没有哪一片变了。要点的那一小块另外和模型看的那张比（sameAt）
    func sameSince(_ now: Frame?) async throws { if did.waits == 0 { return }; if !f.page.isEmpty, f.page != h.here { throw Err("stale_frame", "网页换了一页，重新 observe") }
      guard let base else { if ["move", "scroll"].contains(op) { return }; throw Err("stale_frame", "让开的那一刻没拍成对照的画面，没法确认界面没变，没有动，重新 observe") } // 挪光标、滚动本来就不拍
      let x: Frame; if let now { x = now } else { x = try await again(f) }; if Eye.spread(base.img, x.img) >= 0.03 { throw Err("stale_frame", "让开的这一会儿界面变了，没有动，重新 observe") } }
    // 从 settle 到现在他又挪过鼠标：刚核对过的画面是他动之前的，不能照着按下去
    func quiet() throws { if ch == .pointer, reins.stray(since: rest) { throw Nudge() } }
    // 从等他停手到按下去这一段，两种重来。① 光标、前台都还没动过，他又挪了一下鼠标（Nudge）：不算打断，重新等他停手、重新核对；这一批已经用过真鼠标的，照旧算他拿回去了（next）。已经让过一回的也算：光标、前台那时都动过了，再碰就是真要。
    // ② 什么都还没按、他只是又挪了一下鼠标：松手让开，等他停了再从头核对一遍。别的打断照旧停下（怎么判在 Reins.again）。让开以后他点过、敲过、滚过的，不管这一趟自己报的是什么，都照他拿回去说（spurned）
    func patiently(_ go: () async throws -> Void) async throws { let t = mono(); defer { reins.unwatch() }; while true { let eve = reins.eve(); do { return try await go() }
      catch is Nudge { if did.waits > 0 { try reins.spurned(); reins.take(.pointer, "mouse moved"); throw CancellationError() }; try reins.next(ch); if mono() - t > Reins.patience { throw Fail("\(reins.who) 一直在动鼠标，每回核对到一半又动了，没有抢。过一阵重新看一遍再试", "owner_busy") } }
      catch is CancellationError { I.releaseAll(); through(false); on = false; guard let k = reins.again(eve, did) else { throw CancellationError() }; I.begin(); seen = k; shown = true; state("停手后接着做"); now("waiting_for_owner")
        if !["move", "scroll"].contains(op) { try await Task.sleep(nanoseconds: 120_000_000); base = try? await again(f) } } // 反正要等他停手满一秒，这一张不多花时间。先停一停，让刚切到前台的变色、他手底下的高亮落定
      catch { try reins.spurned(); try reins.next(ch); throw error } } }
    // 切到前台后，那一点上最上面的得是画面里画过的窗口（同一个 App 可能有几个窗口叠着）；没给点就看光标在哪个窗口。不对就把选定的抬上来
    func aim(_ ps: [CGPoint]) throws { try h.hush(h.softly(ch)); try reins.next(ch); try still(); try quiet()
      // 这几样先查，再动前台：反正点不成，就别把他正看着的窗口换掉
      for p in ps where Screen.at(p) == nil { throw Err("off_screen", "那个位置在所有屏幕外面（窗口有一截伸出去了），光标到不了，没有动。先请机主把窗口挪进来，或者按元素编号操作") }
      // 整屏的画面里可能有好几个 App：看到的那一点是谁的窗口，就得是选定的这个；一扇窗都没有的（灰底、菜单栏那一条），画面里根本没画出那里是什么。不然一切到前台，点到的是从没给它看过的地方
      var under: [Int] = []; if !f.window { let ws = Hand.onscreen().filter { f.wins.contains($0.num) }; for p in ps { guard let w = ws.first(where: { $0.r.contains(p) }) else { throw Err("covered", "那一点在画面里没有窗口（灰底，或者菜单栏那一条），没有动。菜单用 menu 这一步；别的 App 先 open_app") }
        if w.pid != h.pid { throw Err("covered", "你看到的那一点是「\(w.name)」的窗口，不是 \(h.name) 的，没有动。要点它就先 open_app \(w.name)") }; under.append(w.num) } }
      let far = Hand.frontmost != h.pid; try h.front { try reins.next(ch); if seen != reins.human { throw Err("stale_frame", reins.moved) }; if did.waits > 0 { throw Err("focus_lost", "让开的这一会儿最前面换成了别的 App，没有再切回来，重新 observe") }; try quiet() }; if far { fronted = true }; if ch == .pointer { through(true) } // 小条只在真要用鼠标的这一会儿让开；用键盘的时候照样点得到“停”和确认按钮
      let ends = ps.count > 12 ? [ps[0], ps[ps.count - 1]] + stride(from: 1, to: ps.count - 1, by: max(1, ps.count / 10)).map { ps[$0] } : ps
      func ok() -> Bool { if ps.isEmpty { return h.window.flatMap { w in axEl(h.app, "AXFocusedWindow").map { CFEqual($0, w) } } ?? true }; marks = h.under(ps) // 查的和记下的是同一份清单
        return marks.enumerated().allSatisfy { i, u in u.top != 0 && u.mine != 0 && (f.window ? f.wins.contains(u.mine) : u.mine == under[i]) } }
      var raised = false; func raise() throws { if !raised, f.window, let w = h.window, !marks.contains(where: { $0.top == 0 }) { raised = true; try h.lift(w); AXUIElementPerformAction(w, "AXRaise" as CFString) } } // 系统还没答上来的时候不知道要不要抬，先不抬
      if !ok() { try raise(); let end = mono() + 400; while !ok() { try h.yield(); try raise(); if mono() > end { throw Err("covered", marks.contains { $0.top == 0 } ? "系统说不出那一点上是哪扇窗口，没有动，重新 observe" : "那一点被同一个 App 的另一扇窗口挡着，画面里没有画它，没有动，重新 observe") }; usleep(30_000) } }
      for p in ends { try h.assertOnTop(p) } }
    switch op {
    case "click", "double_click", "right_click", "move", "hold", "drag":
      var word: Read.Text?; if let k = Read.id(s["id"]) { guard texts.frame == f.id, texts.list.indices.contains(k) else { throw Err("unknown_element", "这张画面里没有编号 t\(k) 的字，先 observe") }; word = texts.list[k] }
      let path = op == "drag" ? s["path"] as? [[NSNumber]] ?? [] : [], pts = op == "drag" ? try path.map { try pt($0[0].doubleValue, $0[1].doubleValue) } : [try pt(word.map { Double($0.box.midX) } ?? num("x"), word.map { Double($0.box.midY) } ?? num("y"))]; guard let p = pts.first, let z = pts.last else { throw Err("bad_args", "缺坐标") }
      // 辅助功能说不出那里是什么，就看画面上写着什么，一起交给安全闸：模型说“确定”，画面写着“支付”，按“支付”问
      let px = f.map.pixel(p), drawn = word?.words ?? (["move", "drag"].contains(op) || !h.target(at: p, label: "").name.isEmpty ? "" : Read.under(px, f.img))
      let label = [drawn, s["label"] as? String ?? ""].filter { !$0.isEmpty }.joined(separator: " / "), pass = op == "drag" ? try await h.pass(drag: p, z, label: label) : ["move", "right_click"].contains(op) ? try await h.pass(hover: p) : try await h.pass(point: p, label: label, double: op == "double_click")
      try await patiently { try settle(); if op != "move", pts.contains(where: { q in scrolled.contains { $0.contains(q) } }) { throw Err("stale_frame", "这一批里刚滚过那一块，那里的东西已经挪了，没有动，重新 observe") }
      var now: Frame?; do { if let word { try await sameText(word, f) } else if op != "move" { now = try await sameAt(op == "drag" ? [p, z] : [p], f, lifted: fronted ? "\(h.name) 刚被切到最前面，那里和你看的画面对不上了：可能只是默认按钮、选中的行变了颜色，也可能真变了。没有动，重新 observe" : nil) } // 只有让开过、重来的那一趟才会是刚切过的
      try await sameSince(now) } catch { try quiet(); throw error } // 对不上，可他手正好又动了一下：多半是碰出来的高亮，当他动了，等他停手重新核对
      try aim(pts); try live(); // 先比画面再切前台：窗口一到最前面，默认按钮、选中的行都会变色，那不算变了
      try grab(pass); note(z); show(CGRect(x: p.x - 12, y: p.y - 12, width: 24, height: 24), "", 0.7)
      let fl = try Self.held(s), a = marks[0], e = marks[marks.count - 1]; func sure() throws { try h.recheck(op == "drag" ? [a, e] : [a], live) }
      switch op { case "move": try m.move(p)
      case "hold": try m.hold(p, ms: min(5000, max(0, num("ms") ?? 500)), sure: sure, kept: { h.kept(a, $0) })
      case "drag": try m.drag(pts, rests: path.map { $0.count > 2 ? $0[2].doubleValue : 0 }, flags: fl, sure: sure, kept: { h.kept(a, $0) }, landed: { h.landing(a, e, after: $0) }, home: { h.homely(a) })
      default: try m.click(p, count: op == "double_click" ? 2 : 1, right: op == "right_click", flags: fl, sure: sure, kept: { h.kept(a, $0) }) } }
    case "scroll": let p = try pt(num("x") ?? f.map.px.width / 2, num("y") ?? f.map.px.height / 2); let pass = try await h.pass(hover: p); try await patiently { try settle(); try await sameSince(nil); try aim([p]); try live(); try grab(pass); note(p); scrolled.append(h.pane(at: p))
      try m.scroll(p, dy: Int(max(-4000, min(4000, num("dy") ?? (num("dx") == nil ? 400 : 0)))), dx: Int(max(-4000, min(4000, num("dx") ?? 0))), sure: { try h.recheck([marks[0]], live) }, kept: { h.kept(marks[0]) }) }
    // 过闸、再等他停手、开门，然后才读框里的字、写进去：从开门起他一动就算抢，写之前他换了选区也不会写错
    case "text": let words = Safety.lines(text); try steady(); try await sameFocus(f, h); try aim([]); try live(); let pass = try await h.pass(text: words); try aim([]); try live()
      guard let e = axEl(h.app, "AXFocusedUIElement") else { throw Err("no_focus", "没有光标所在的输入框") }
      try grab(pass); try live(); let raw = axAttr(e, "AXValue") as? String, was = raw ?? "", want = Self.picked(e).flatMap { NSMaxRange($0) <= was.utf16.count ? (was as NSString).replacingCharacters(in: $0, with: words) : nil }; did.fact(["into": "\(axStr(e, "AXRole").replacingOccurrences(of: "AX", with: "")) \(Hand.q(h.focus().target.name, 40))"])
      // 读不出原文的框不先试这条路：写进去了也看不出来，再打一遍就是两份
      let addr = h.bar() != nil; if addr { h.typing(want ?? words) } // 浏览器地址栏：只逐字打，打完删掉自动补全的那一截，报错里也不带框里的字
      if raw != nil, !addr { did.touch(); if try h.ended(AXUIElementSetAttributeValue(e, "AXSelectedText" as CFString, words as CFString), e, old: was, want: want, words: words) { return } }
      // 逐字打，只发给这一个 App：隔两个字看一眼光标还在不在原来的框里，跑进别的框（比如密码框）就停
      func inside() -> Bool { guard let x = axEl(h.app, "AXFocusedUIElement") else { return false }; return CFEqual(x, e) || (axStr(x, "AXSubrole") != "AXSecureTextField" && axFrame(x) == axFrame(e)) }
      let t = mono(), most = 25_000 + Double(words.count) * Store.pace.letter(words.count); try m.type(words, to: h.pid) { i in if !inside() { throw Err("focus_lost", "光标跑到别处去了，只打进去 \(i) 个字，重新 observe") }; if mono() - t > most { throw Err("timeout", "逐字打太慢，只打进去 \(i) 个字，重新 observe") } }; if addr { try h.trim(e, inside) { try m.key(117, flags: [], to: h.pid) } }; usleep(80_000)
      try h.typed(e, was: was, words: words, want: want, hush: addr)
    case "key": guard let c = Safety.combo(s["keys"] as? String ?? ""), let code = Keys.code(c.key) else { throw Err("bad_args", "不认识按键 \(Self.short(s["keys"] as? String ?? ""))") }
      try steady(); try await sameFocus(f, h); try aim([]); try live(); let pass = try await h.pass(key: c); try aim([]); try live(); let n = NSPasteboard.general.changeCount; try grab(pass)
      // 只发给目标 App，⌘⇧⌥⌃ 写在标志里，不去按全局的那几个键：他自己的 ⌘ 不受影响，别的程序也听不到。只有要按住的走全局：有的 App 靠查“这个键此刻按着没有”
      let ms = min(5000, max(0, num("ms") ?? 0)); try h.aware(); try m.key(code, flags: Hand.flags(c.mods), ms: ms, to: ms > 0 ? 0 : h.pid)
      if c.mods.contains("cmd"), ["c", "x"].contains(c.key) { Hand.mine(since: n) }
    default: throw Err("bad_args", "不认识的动作 \(op)") } }
  // 选中了哪一段（没选就是光标的位置，长度 0）
  private static func picked(_ e: AXUIElement) -> NSRange? { guard let v = axAttr(e, "AXSelectedTextRange"), CFGetTypeID(v) == AXValueGetTypeID() else { return nil }; var r = CFRange(); return AXValueGetValue(v as! AXValue, .cfRange, &r) && r.location >= 0 && r.length >= 0 ? NSRange(location: r.location, length: r.length) : nil }

  func draw(_ a: [String: Any], mark: Reins.Mark? = nil) throws -> [String: Any] {
    if !["clear", "erase", "list"].contains(a["op"] as? String ?? "") { try ready(); try reins.going(mark) } // 停了以后还能擦，不能再画
    for k in ["x", "y", "width", "height", "lineWidth", "seconds", "id", "dx", "dy", "radius"] { if let v = try Self.num(a, k), abs(v) > 1_000_000 { throw Err("bad_args", "\(k) 太大") } }
    if let t = try Self.str(a, "text"), t.count > 500 { throw Err("too_long", "批注最多 500 个字") }; if let p = a["path"] as? [Any], p.count > 5000 { throw Err("too_long", "一笔最多 5000 个点") }
    let f = try Self.str(a, "frameId").map { try frame($0, fresh: false) }; var b = a; b["_pid"] = hand.map { Int($0.pid) }
    if let f, ["box", "arrow", "stroke", "label", "erase"].contains(a["op"] as? String ?? ""), f.windows != windowSig() { throw Err("stale_frame", "窗口或显示器变了，照旧画面画会圈错地方，重新 observe") }
    if let m = f?.map, let r = try Self.num(a, "radius") { b["radius"] = r * m.region.width / m.px.width } // 橡皮多大也是图片像素
    if a["op"] as? String == "move", let m = f?.map { b["dx"] = (try Self.num(a, "dx") ?? 0) * m.region.width / m.px.width; b["dy"] = (try Self.num(a, "dy") ?? 0) * m.region.height / m.px.height } // 挪的距离也是图片像素，换成桌面的点
    // 框贴着图的右边或下边时，右下角正好等于图宽、图高，退回最后一个像素；再往外就是写错了
    return ["result": try overlay(b) { x, y in guard let m = f?.map else { return nil }; func edge(_ v: Double, _ n: Double) -> Double { v >= n && v < n + 0.5 ? n - 1 : v }; return m.global(edge(x, m.px.width), edge(y, m.px.height)) }] }
  // 随时能问，不排队：只读牌子，不碰界面，手上那件事卡住了也答得出来
  func info() -> [String: Any] { let b = bl.withLock { _board }, c = reins.cut
    var o: [String: Any] = ["version": Self.version, "accessibility": Perm.ax, "screenRecording": Perm.screen, "stoppedByOwner": latched, "screenLocked": Perm.locked, "app": b.app, "displays": Screen.all().map(\.json), "approvedApps": b.approved, "seesOwnerMouse": canSeeOwner, "seesOwnerKeys": canSeeKeys, "holding": Input.shared.held, "held": Input.shared.grip, "leftToOwner": Input.shared.leftToOwner, "listening": reins.sees(), "speed": Store.pace.rawValue, "nowMs": mono().rounded(), "mustObserve": reins.mustLook]
    if !reins.sees() { o["whyNotListening"] = reins.deaf }; let may = Input.shared.doubts; if !may.isEmpty { o["maybeReleasedOwners"] = may }; let dead = reins.stuckKeys; if !dead.isEmpty { o["stuckKeys"] = dead } // 显示按着、其实没人按的：没当成他在用，也没替谁松
    if let d = b.doing { o["inFlight"] = ["actionId": d.id, "step": d.step, "of": d.of, "do": d.op, "channel": reins.now.rawValue, "startedAtMs": d.at.rounded(), "state": reins.halted ? "stopping" : d.state] as [String: Any] }
    if c.at > 0 { var x: [String: Any] = ["code": c.why, "atMs": c.at.rounded()]; if let s = c.scope { x["scope"] = s.rawValue; x["by"] = c.by }; o["lastInterruption"] = x }
    #if TESTING
    let z = bl.withLock { wobble }; if !z.isEmpty { o["wobble"] = z }
    #endif
    return o }

  #if TESTING
  // 自检用：把一批动作真的走一遍，只有“做一步”那一下换成假的。不开窗口、不发真输入
  var fakeOne: ((String, [String: Any], Did) async throws -> Void)?, fakeSig: (() -> Int)?, fakeShot: (() -> (CGImage, Map))?, fakeWins: Set<Int> = [], fakeGot: (() -> [(num: Int, r: CGRect)])? // fakeGot：截图服务说那几扇窗在哪儿
  var wobble: [String] = [] // 有哪几回截图服务和窗口清单说的位置对不上，真窗口测试拿来看
  func pretendLook() async throws -> (id: String, region: CGRect, img: CGImage) { let f = try await capture(region: nil, window: true, display: nil, maxSide: 1400); return (f.id, f.map.region, f.img) }
  // “做一步”用真代码，只有截图、窗口清单、前台和鼠标键盘事件是假的
  func pretend(_ h: Hand, at sig: @escaping () -> Int, shot: @escaping () -> (CGImage, Map)) { hand = h; h.stopped = { [weak self] in self?.stopped ?? true }; h.reins = reins; h.calm = { [weak self, weak h] c in if let self, let h { try self.calm(h, c) } }; fakeSig = sig; fakeShot = shot }
  func pretend(_ h: Hand, at sig: @escaping () -> Int, _ f: @escaping (String, [String: Any], Did) async throws -> Void) { hand = h; h.stopped = { [weak self] in self?.stopped ?? true }; h.reins = reins; fakeSig = sig; fakeOne = f }
  func pretend(_ i: CGImage, _ m: Map, window: Bool = true, wins: Set<Int> = []) -> String { store(Frame(map: m, img: i, time: mono(), windows: windowSig(), human: reins.human, window: window, wins: wins, asked: nil, side: 1400)).id }
  // 按编号的那几样：清单里有什么、列清单的时候有哪几扇窗
  func relist(_ ns: [Node], _ place: String, _ p: Hand.Panes, own: [AXUIElement] = []) -> String { list(ns, cut: false, place, p, at: mono(), reins.epoch, own: own) }
  func pretendAsk(_ h: Hand, _ f: @escaping (String) async -> Int) { confirm = { q, _, _ in await f(q) }; h.ask = { [weak self] q, o, pic in guard let self else { return o.count - 1 }; return try await self.question(q, o, pic) } } // 问人走真的那条路，只有“他点了哪个”是假的
  func pretendOpened(_ h: Hand) { adopt(h) }
  var fakeSpot: (() -> Spot?)? // 光标此刻在哪个框里
  func pretend(list: [Node], _ p: Hand.Panes) { listed = list; listedFrom = 0; nextID = list.count; listedAt = mono(); listedEpoch = reins.epoch; listedPlace = ""; listedPage = hand?.here ?? ""; listedPanes = p }
  func stale(_ id: String) -> String { do { _ = try frame(id, fresh: true); return "ok" } catch { return (error as? Err)?.code ?? "?" } }
  #endif
}

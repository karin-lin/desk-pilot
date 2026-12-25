// 手：读界面元素、点击、打字、菜单、快捷键、拖拽。能走辅助功能就走，不抢前台、不动鼠标。
import AppKit
import ApplicationServices

struct Node { let el: AXUIElement; let role: String; let name: String; let value: String; let depth: Int; var shown: String? /* 写给模型看的内容和真的不一样时（地址栏开着候选），写这个 */; var from: AXUIElement? /* 重画过、按同名重新找到的：清单里原来那个 */ }
struct Fail: Error { let msg: String, code: String; init(_ m: String, _ c: String = "failed") { msg = m; code = c } }

func axAttr(_ e: AXUIElement, _ k: String) -> CFTypeRef? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e, k as CFString, &v) == .success ? v : nil }
func axEl(_ e: AXUIElement, _ k: String) -> AXUIElement? { guard let v = axAttr(e, k), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }; return (v as! AXUIElement) }
func axStr(_ e: AXUIElement, _ k: String) -> String { axAttr(e, k) as? String ?? "" }
func axFrame(_ e: AXUIElement) -> CGRect? {
  guard let p = axAttr(e, "AXPosition"), let s = axAttr(e, "AXSize"), CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
  var o = CGPoint.zero, z = CGSize.zero; AXValueGetValue(p as! AXValue, .cgPoint, &o); AXValueGetValue(s as! AXValue, .cgSize, &z); return CGRect(origin: o, size: z)
}

final class Hand {
  let running: NSRunningApplication, pid: pid_t, app: AXUIElement, name: String, bundleID: String
  private(set) var nodes: [Node] = []
  private(set) var windowTitle = ""
  static var backgroundOnly = false // 测试时打开：任何要抢前台的动作都直接报失败
  var stopped: () -> Bool = { false }
  var captureInvalidation: () -> (() -> Bool) = { { false } }
  // 小窗在输入边界复查插话，MCP 继续沿用自己的抢占逻辑。
  var beforeInput: () throws -> Void = {}
  var floor: Floor? // 他在不在说话。只有小窗接上
  var pointerBusy: (Bool) -> Void = { _ in }
  var ask: (String, [String], CGImage?) async throws -> Int = { _, o, _ in o.count - 1 } // 问人：最后一个选项永远是“不”；没接上确认框就等于没人同意
  var grants = Grants()
  var reins = Reins(), did = Did() // 他动了没有；这一步做到哪儿了
  // 要抢前台、动真鼠标真键盘之前：他正在用就等。往已经在最前面的 App 里打字，他光挪鼠标不碍事，只等他停下敲键盘和点击
  var calm: (Channel) throws -> Void = { _ in }
  func softly(_ c: Channel) -> Channel { c == .keys && Self.frontmost == pid ? .keys : .pointer }
  var px: (CGPoint) -> [Int]? = { _ in nil } // 报“做到哪儿”时换成模型看的那张图的像素。没有图就不报位置
  static var frontmost: pid_t? {
    #if TESTING
    if let desk { return desk.lost ? nil : desk.front }
    #endif
    return NSWorkspace.shared.frontmostApplication?.processIdentifier }
  #if TESTING
  // 自检用的假桌面：有哪些窗口、谁在最前面、点下去是谁的、那里叫什么、光标在哪，都由测试说了算。有它在，一个真窗口都不看、一个真事件都不发
  final class Desk { var shade: (() -> [CGRect])? /* 地址栏的候选列表在哪儿 */; struct Win { let pid: pid_t, num: Int, r: CGRect; var name = "", title = "", layer = 0, clear = false /* 不接鼠标：看着在上面，点下去落到它下面那扇 */ }
    var veil: [Win] = [] /* 常年铺在最上面的那几层 */, mute = false /* 系统说不出那一点是哪扇窗 */, deep = 0 /* 正在一眼里头 */, torn: (() -> Void)? /* 一眼里头：清单刚读完、还没问系统 */; static let floor = 9_000_001 /* 桌面那扇的编号：什么窗都没有的地方，系统答的是它 */
    var asked: (() -> Void)? /* 每问一点叫一声 */
    func below(_ p: CGPoint, _ n: Int) -> Int { asked?(); if mute { return 0 }; let ws = veil + wins, i = n == 0 ? 0 : (ws.firstIndex { $0.num == n } ?? ws.count) + 1; return ws.dropFirst(i).first { !$0.clear && $0.r.contains(p) }?.num ?? Self.floor }
    var wins: [Win] = [] /* 从前到后 */, front: pid_t = 0, bare: [CGRect] = [] /* 露出桌面的地方 */, name: (CGPoint) -> String = { _ in "取消" }, focus = Focus(), raised = 0, shot: (() -> CGImage)? /* 截图截到什么 */, owner: (CGPoint) -> pid_t? = { _ in nil } /* 系统说那一点露出来的是谁；空着就按窗口清单 */
    var lost = false /* 最前面是谁读不出来 */, reads: () -> AXError = { .success } /* 问它输入焦点在哪，它怎么答 */, focused = 0 /* 换过几次输入焦点、主窗口 */, read: (() -> Void)? /* 窗口清单每读完一次叫一声 */, box: ((AXUIElement) -> CGRect?)? /* 假元素在哪儿 */, what: ((AXUIElement) -> Target)? /* 假元素是什么 */, text: ((AXUIElement) -> String?)? /* 假输入框里写着什么 */
    var win: AXUIElement? /* 它的窗口 */, main: CGRect? /* 选定的窗口在哪儿；空着就是它最前面那扇 */, named: ((String) -> AXUIElement)? /* 按名字找窗口 */, menu: (([String]) -> (item: AXUIElement, titles: [String]))? /* 按名字找菜单 */, acts: [String] = [] /* 元素会哪几样 */, answer = AXError.actionUnsupported /* 叫元素做，它怎么答 */, pressed = 0 /* 叫过几次 */, dock: [CGRect] = [] /* 程序坞 */, panel: [CGRect] = [] /* 自己的小窗 */, risen: (() -> Void)? /* 刚把谁换到最前面 */
    var slow = false /* 前台换了，窗口先不动，等自检来抬 */, tree: (() -> [Node])? /* 读清单读到什么 */, find: ((Node) -> Node)? /* 重画过，按同名重新找到的是哪个 */
    func up(_ p: pid_t) { wins = wins.filter { $0.pid == p } + wins.filter { $0.pid != p } }
    func raise(_ p: pid_t) { front = p; raised += 1; if !slow { up(p) }; risen?() } }
  static var desk: Desk?
  func pretendShown(_ n: Set<Int>) { shown = Panes(nums: n, all: Self.desk.map { d in n.union(d.wins.filter { $0.pid == pid }.map(\.num)) }) } // 自检用：读清单的时候有哪几扇窗。菜单按这一刻假桌面上有的算
  #endif

  // 问界面最多等 1.5 秒。要设在“全系统”那个对象上才管得到每一个元素：只设在 App 上时，窗口和按钮仍是默认的 6 秒，对方一卡死，读十几个属性就是一分多钟，按“停”也收不了场
  static func brisk() { AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 1.5) }
  init(_ r: NSRunningApplication) {
    running = r; pid = r.processIdentifier; name = r.localizedName ?? "?"; bundleID = r.bundleIdentifier ?? ""
    app = AXUIElementCreateApplication(pid); AXUIElementSetMessagingTimeout(app, 1.5)
    // Electron / Chrome 默认不给界面结构，要先开口要
    AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
    if Safety.isBrowser(bundleID) { AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue) }
  }

  // 选定某个窗口后一直用它；一旦 App 自己换了焦点窗口（比如弹出对话框），就跟着 App 走
  private var chosen: (AXUIElement, AXUIElement?)?
  // 浏览器别的窗口开着什么网页，没问过的不外传，只说自己这一个
  var titles: [String] {
    #if TESTING
    if let d = Self.desk { return d.wins.filter { $0.pid == pid }.map(\.title) }
    #endif
    return Safety.isBrowser(bundleID) ? window.map { [axStr($0, "AXTitle")] } ?? [] : (axAttr(app, "AXWindows") as? [AXUIElement] ?? []).map { axStr($0, "AXTitle") }.filter { !$0.isEmpty } }
  // ———— 浏览器地址栏的候选列表 ————
  // 光标正在地址栏里（浏览器自己的输入框，不是网页里的）
  func bar() -> (el: AXUIElement, r: CGRect)? {
    #if TESTING
    if Self.desk != nil { return nil }
    #endif
    guard Safety.isBrowser(bundleID), let e = axEl(app, "AXFocusedUIElement"), ["AXTextField", "AXComboBox"].contains(axStr(e, "AXRole")), !isInWeb(e), let r = axFrame(e) else { return nil }; return (e, r) }
  // 窗口清单里哪几扇是候选列表：压在主窗口前面、贴着地址栏、差不多和它一样宽。网站要权限的小气泡窄得多，不算
  static func skirts(_ ws: [(num: Int, r: CGRect, layer: Int)], main: CGRect, bar b: CGRect) -> [(num: Int, r: CGRect)] { guard let k = ws.firstIndex(where: { near($0.r, main) }) else { return [] }
    return ws[..<k].filter { $0.layer < 101 && $0.r.minY > b.minY - 24 && $0.r.minY < b.maxY + 24 && $0.r.maxY > b.maxY + 8 && $0.r.intersection(CGRect(x: b.minX, y: $0.r.minY, width: b.width, height: 1)).width >= b.width * 0.8 }.map { ($0.num, $0.r) } }
  func skirts() -> [(num: Int, r: CGRect)] { guard let b = bar(), let m = window.flatMap(axFrame) else { return [] }; return Self.skirts(Self.onscreen().filter { $0.pid == pid }.map { ($0.num, $0.r, $0.layer) }, main: m, bar: b.r) }
  // 自动补全：打进去的字后面，浏览器自己续上、还选中着的那一截
  static func tail(_ v: String, _ sel: NSRange?) -> Int? { guard let s = sel, s.location > 0, s.length > 0, NSMaxRange(s) >= v.utf16.count, s.location < v.utf16.count else { return nil }; return s.location }
  private static func picked(_ e: AXUIElement) -> NSRange? { guard let v = axAttr(e, "AXSelectedTextRange"), CFGetTypeID(v) == AXValueGetTypeID() else { return nil }; var r = CFRange(); return AXValueGetValue(v as! AXValue, .cfRange, &r) && r.location >= 0 && r.length >= 0 ? NSRange(location: r.location, length: r.length) : nil }
  private(set) var barText = "" // 最近一次打进地址栏的字
  // 候选开着、或者自动补全续了一截的时候，地址栏里写着什么只说自己打进去的那部分
  static func said(_ v: String, open: Bool, tail k: Int?, typed: String) -> String? { if !open, k == nil { return nil }; if !typed.isEmpty, v.hasPrefix(typed) { return v == typed ? nil : typed }; return "(地址栏的候选开着，没读)" }
  // 画面里要涂掉的几块（桌面的点）：候选列表，和它开着时的地址栏。两条路各找各的：窗口清单按位置认，界面结构按网址认，哪条认出来都涂
  func veil() -> [CGRect] {
    #if TESTING
    if let d = Self.desk { return d.shade?() ?? [] }
    #endif
    guard Safety.isBrowser(bundleID) else { return [] }; let b = bar(); var out = skirts().map(\.r); let end = mono() + 200
    for w in axAttr(app, "AXWindows") as? [AXUIElement] ?? [] where b != nil || axStr(w, "AXSubrole") != "AXStandardWindow" { var q = [w], i = 0; while i < q.count, i < 600, mono() < end { let e = q[i]; i += 1; if axStr(e, "AXRole") == "AXWebArea" { if Safety.hint(axURL(e)), let r = axFrame(e) { out.append(r) }; continue }; q += axAttr(e, "AXChildren") as? [AXUIElement] ?? [] } }
    if let b, !out.isEmpty || Self.tail(axStr(b.el, "AXValue"), Self.picked(b.el)) != nil { out.append(b.r.insetBy(dx: -4, dy: -4)) }; return out }
  // 候选列表自己也可能被系统报成“当前窗口”：那不是要操作的窗口
  private func hinting(_ w: AXUIElement) -> Bool { if axStr(w, "AXSubrole") == "AXStandardWindow" { return false }; var q = [w], i = 0; while i < q.count, i < 80 { let e = q[i]; i += 1; if axStr(e, "AXRole") == "AXWebArea" { if Safety.hint(axURL(e)) { return true }; continue }; q += axAttr(e, "AXChildren") as? [AXUIElement] ?? [] }; return false }
  // 选定的窗口此刻在桌面上的哪儿
  var frame: CGRect? {
    #if TESTING
    if let d = Self.desk { return d.main ?? d.wins.first { $0.pid == pid }?.r }
    #endif
    return window.flatMap(axFrame) }
  func pick(_ t: String) throws { try polite(max(placedAt, known)); let w = try named(t); try beforeInput(); try lift(w); did.touch(); usleep(80_000); chosen = (w, axEl(app, "AXFocusedWindow")) }
  // 换主窗口。写之前那一刻再过一遍
  func lift(_ w: AXUIElement) throws { try mayFocus(); try beforeInput()
    #if TESTING
    Self.desk?.focused += 1
    #endif
    AXUIElementSetAttributeValue(w, "AXMain" as CFString, kCFBooleanTrue) }
  private func named(_ t: String) throws -> AXUIElement {
    #if TESTING
    if let f = Self.desk?.named { return f(t) }
    #endif
    let ws = (axAttr(app, "AXWindows") as? [AXUIElement] ?? []).filter { !CFEqual($0, app) }
    guard let w = ws.first(where: { axStr($0, "AXTitle") == t }) ?? ws.first(where: { axStr($0, "AXTitle").localizedCaseInsensitiveContains(t) }) else { throw Fail("没有叫“\(t)”的窗口，有：\(titles.joined(separator: "、"))") }
    return w }
  var window: AXUIElement? {
    #if TESTING
    if let d = Self.desk { return d.win }
    #endif
    if let (w, f) = chosen { let now = axEl(app, "AXFocusedWindow"); if axAttr(w, "AXRole") != nil, (now == nil && f == nil) || (now != nil && (CFEqual(now!, w) || f.map { CFEqual($0, now!) } ?? false)) { return w }; chosen = nil }
    return normal }
  // 保存有没有成功的真凭据：文稿的“已编辑”标记 + 磁盘文件的修改时间。只看时间，不读文件内容。
  var document: String { guard let w = window else { return "" }; var o: [String] = []
    if let b = axEl(w, "AXCloseButton"), let e = axAttr(b, "AXEdited") as? Bool { o.append("unsaved changes: \(e ? "yes" : "no")") }
    if let d = axAttr(w, "AXDocument") as? String, let u = URL(string: d), u.isFileURL, let m = (try? FileManager.default.attributesOfItem(atPath: u.path))?[.modificationDate] as? Date { o.append("file on disk \(u.lastPathComponent) last written \(Int(max(0, Date().timeIntervalSince(m)))) s ago") }
    return o.joined(separator: ", ") }
  // 屏幕锁着时系统拿“应用本身”冒充窗口，当成没有窗口
  private func real(_ e: AXUIElement?) -> AXUIElement? { e.flatMap { CFEqual($0, app) ? nil : $0 } }
  private var normal: AXUIElement? { let w = first; guard Safety.isBrowser(bundleID), let w, hinting(w) else { return w }; return ([real(axEl(app, "AXMainWindow"))].compactMap { $0 } + (axAttr(app, "AXWindows") as? [AXUIElement] ?? [])).first { !CFEqual($0, app) && !hinting($0) } }
  private var first: AXUIElement? { real(axEl(app, "AXFocusedWindow")) ?? real(axEl(app, "AXMainWindow")) ?? (axAttr(app, "AXWindows") as? [AXUIElement])?.first { !CFEqual($0, app) } }

  static let keep: Set<String> = ["AXButton", "AXTextField", "AXTextArea", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXMenuButton", "AXMenuItem", "AXLink", "AXStaticText", "AXComboBox",
    "AXSlider", "AXIncrementor", "AXDisclosureTriangle", "AXRow", "AXTab", "AXColorWell", "AXHeading", "AXSearchField", "AXCell", "AXImage", "AXSwitch", "AXToggle"]
  static let keys = ["AXRole", "AXSubrole", "AXTitle", "AXDescription", "AXValue", "AXPlaceholderValue", "AXHelp", "AXChildren", "AXEnabled", "AXVisibleRows", "AXURL", "AXSelected"] as CFArray

  // 读当前窗口。限 700 个元素、1.2 秒，超了就截断并说明。
  @discardableResult func read() throws -> (text: String, interactive: Int, cut: Bool) { nodes = []; windowTitle = ""; handled = []; let t = mono(), w = panes, r = try scan(); nodes = r.nodes; windowTitle = r.title; placed = place; placedAt = t; shown = w; return (r.text, r.interactive, r.cut) }
  // 现在在哪一页：浏览器看网址，别的 App 没有。页内的 #… 只是跳到同一页的另一段，不算换页；#/ 和 #! 是单页网站自己的换页，要算
  static func page(_ u: URL?) -> String { guard let s = u?.absoluteString else { return "" }; guard let i = s.firstIndex(of: "#") else { return s }; let f = s[i...].dropFirst(); return f.hasPrefix("/") || f.hasPrefix("!") ? s : String(s[..<i]) }
  var here: String { Safety.isBrowser(bundleID) ? urls().map(Self.page).joined(separator: "\n") : "" }
  // 再加上窗口标题：用来判断“按同名重新找”还算不算同一个界面
  var place: String { Self.place(here, window.map { axStr($0, "AXTitle") } ?? "") }
  static func place(_ page: String, _ title: String) -> String { page + "\n" + title.replacingOccurrences(of: "\n", with: " ") } // 最后一行是标题：标题自己带换行的（文件名里就能有）换成空格，不然“在哪一页”切错，按编号的永远对不上
  private(set) var placed = "", placedAt = 0.0, shown = Panes(); var known = 0.0 /* 最近一次看（只看画面也算） */ // 读这份清单的时候在哪一页、什么时候读的、有哪几扇窗
  // 元素没了，按同类型同名字重新找：必须还是同一个界面、而且只有一个。换了一页以后同名的“继续”是另一个“继续”，不能当成原来那个按下去
  static func again(_ role: String, _ name: String, _ now: [(role: String, name: String)], samePage: Bool) -> Int? { let hit = now.indices.filter { now[$0].role == role && now[$0].name == name }; return samePage && hit.count == 1 ? hit[0] : nil }
  // 在新读到的里头认出原来那一个。内容照清单里的写：拿现在的和现在的比，被别的什么改过就看不出来了（见 intact）
  static func refound(_ n: Node, in now: [Node], samePage: Bool) -> Node? { again(n.role, n.name, now.map { ($0.role, $0.name) }, samePage: samePage).map { Node(el: now[$0].el, role: now[$0].role, name: now[$0].name, value: n.value, depth: n.depth, from: n.el) } }
  // 只看，不动 nodes：确认前后各看一眼时，不能把模型手里的编号弄乱
  func scan() throws -> (nodes: [Node], title: String, text: String, interactive: Int, cut: Bool, sig: Int) {
    #if TESTING
    if let f = Self.desk?.tree { let ns = f(); return (ns, "", Self.listing(ns, cut: false), ns.count, false, 0) }
    #endif
    var nodes: [Node] = [], interactive = 0, visited = 0, cut = false; let end = Date().addingTimeInterval(1.2)
    guard let w = window else { return ([], "", "(这个 App 现在没有打开的窗口)", 0, false, 0) }
    let windowTitle = axStr(w, "AXTitle")
    func walk(_ e: AXUIElement, _ depth: Int) throws {
      if stopped() { throw CancellationError() }
      if nodes.count >= 700 || visited > 6000 || Date() > end { cut = true; return }
      if depth > 100 { cut = true; return } // 线程的栈只有 544 KB；有的 App 子元素里有它自己，不拦会一直走到崩
      visited += 1
      var arr: CFArray?
      guard AXUIElementCopyMultipleAttributeValues(e, Self.keys, AXCopyMultipleAttributeOptions(), &arr) == .success, let v = arr as? [AnyObject], v.count == 12 else { return }
      let role = v[0] as? String ?? "", sub = v[1] as? String ?? ""
      if role == "AXWebArea", Safety.hostDenied(v[10] as? URL) { throw Fail("这个网页在永久禁止名单里（交易、支付、密码类），我不看也不点。", "denied_page") }
      if role == "AXWebArea", Safety.hint(v[10] as? URL) { return } // 地址栏的候选列表：一个字都不列
      if sub == "AXSecureTextField" { return } // 密码框：不读、不列、模型不知道它存在
      var kids = v[7] as? [AXUIElement] ?? []
      if let rows = v[9] as? [AXUIElement], !rows.isEmpty { kids = rows }
      if Self.keep.contains(role) {
        let val: String = (v[4] as? String) ?? (v[4] as? NSNumber).map { $0.stringValue } ?? ""
        var n = [v[2], v[3], v[5], v[6]].compactMap { $0 as? String }.first { !$0.isEmpty } ?? ""
        var value = val
        if role == "AXStaticText" || role == "AXHeading" { if n.isEmpty { n = val }; value = "" }
        if n.isEmpty, ["AXRow", "AXCell", "AXLink", "AXButton"].contains(role) { n = Self.innerText(e) }
        let useless = n.isEmpty && value.isEmpty && ["AXStaticText", "AXImage", "AXCell", "AXRow", "AXHeading"].contains(role)
        if !useless {
          if !["AXStaticText", "AXImage", "AXHeading"].contains(role) { interactive += 1 }
          var r = String(role.dropFirst(2)); if sub == "AXSearchField" { r = "SearchField" }
          if (v[8] as? Bool) == false { r += "(disabled)" }
          if (v[11] as? Bool) == true { r += "(selected)" }
          nodes.append(Node(el: e, role: r, name: n, value: value, depth: depth))
        }
        if ["AXButton", "AXLink", "AXCheckBox", "AXRadioButton"].contains(role) { return }
      }
      for c in kids { try walk(c, depth + 1) }
    }
    try walk(w, 0)
    // 候选开着的时候，地址栏那一行只写自己打进去的
    if let b = bar(), let i = nodes.firstIndex(where: { CFEqual($0.el, b.el) }) { nodes[i].shown = Self.said(nodes[i].value, open: !veil().isEmpty, tail: Self.tail(nodes[i].value, Self.picked(b.el)), typed: barText) }
    var h = Hasher(); h.combine(windowTitle); for n in nodes { h.combine(n.role); h.combine(n.name); h.combine(n.value) }
    return (nodes, windowTitle, Self.listing(nodes, cut: cut), interactive, cut, h.finalize())
  }
  // 清单写成字：一行一个，编号从 from 起，最多写 450 行
  static func listing(_ nodes: [Node], cut: Bool, from: Int = 0) -> String { let lines = nodes.prefix(450).enumerated().map { i, n in
      "\(from + i): \(n.role) \(q(n.name, 90))" + { let v = n.shown ?? n.value; return v.isEmpty || v == n.name ? "" : " = \(q(v, 400))" }() }
    return (lines + (cut || nodes.count > 450 ? ["(元素太多，后面的没列出来，可以滚动或搜索)"] : [])).joined(separator: "\n") }
  static func q(_ s: String, _ n: Int) -> String { let t = s.replacingOccurrences(of: "\n", with: "⏎"); return "\"" + (t.count > n ? t.prefix(n) + "…" : t) + "\"" }
  static func innerText(_ e: AXUIElement, _ d: Int = 0) -> String {
    if d > 3 { return "" }
    for c in (axAttr(e, "AXChildren") as? [AXUIElement] ?? []).prefix(6) {
      for k in ["AXValue", "AXTitle", "AXDescription"] { let s = axStr(c, k); if !s.isEmpty { return s } }
      let s = innerText(c, d + 1); if !s.isEmpty { return s }
    }
    return ""
  }
  var signature: Int { var h = Hasher(); h.combine(windowTitle); for n in nodes { h.combine(n.role); h.combine(n.name); h.combine(n.value) }; return h.finalize() }

  func node(_ i: Int?) throws -> Node {
    guard let i, nodes.indices.contains(i) else { throw Fail("没有编号 \(i.map(String.init) ?? "空") 的元素") }; return try find(nodes[i], placed) }
  // 元素现在叫什么。取法要和 scan 一样
  static func nameNow(_ n: Node) -> String { if let s = ["AXTitle", "AXDescription", "AXPlaceholderValue", "AXHelp"].lazy.map({ axStr(n.el, $0) }).first(where: { !$0.isEmpty }) { return s }
    if n.role.hasPrefix("StaticText") || n.role.hasPrefix("Heading") { let v = axAttr(n.el, "AXValue"); return v as? String ?? (v as? NSNumber)?.stringValue ?? "" }
    return ["Row", "Cell", "Link", "Button"].contains { n.role.hasPrefix($0) } ? innerText(n.el) : "" }
  // 清单里的元素，动手前再认一次：名字变了就不动；灰不灰看现在，不看当时；界面重画过的，还是同一个界面、同类型同名字的只有一个，才用它。只看不改清单，不然后面几步的编号全错位
  func find(_ n: Node, _ was: String) throws -> Node {
    #if TESTING
    if let d = Self.desk, d.what != nil { return d.find?(n) ?? n } // 假元素没有真东西可认
    #endif
    if axAttr(n.el, "AXRole") == nil { guard let x = Self.refound(n, in: try scan().nodes, samePage: place == was) else { throw Fail("“\(n.name)” 已经不在界面上了，或者换了一页，重新看一遍", "stale_element") }; if handled.contains(where: { CFEqual($0, n.el) }) { handled.append(x.el) } /* 重画以前自己动过的，重画以后还算 */; return x }
    guard Self.nameNow(n) == n.name else { throw Fail("“\(n.name)” 那个元素的文字变了，没有动，重新看一遍", "stale_element") }
    return Node(el: n.el, role: n.role.replacingOccurrences(of: "(disabled)", with: "") + (axAttr(n.el, "AXEnabled") as? Bool == false ? "(disabled)" : ""), name: n.name, value: n.value, depth: n.depth) }

  // —— 目标 App 有哪几扇窗、谁在最前面 ——
  // 窗口清单里的一扇：谁的、几号、在哪儿、叫什么、第几层。从前到后排
  typealias Listed = (pid: pid_t, num: Int, r: CGRect, name: String, title: String, layer: Int)
  static func onscreen() -> [Listed] {
    #if TESTING
    if let d = desk { defer { if d.deep == 0 { d.read?() } else { d.torn?() } }; return (d.veil + d.wins).map { ($0.pid, $0.num, $0.r, $0.name, $0.title, $0.layer) } }
    #endif
    let dock = Lag.of("dock") { NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier } // 按进程认，不按名字：中文系统里它叫“程序坞”
    return Lag.of("list") { CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? [] }.compactMap { w in
      guard (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.01, let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b), let p = w[kCGWindowOwnerPID as String] as? pid_t, p != getpid(), p != dock else { return nil }
      let o = w[kCGWindowOwnerName as String] as? String ?? ""; if o == "Window Server" { return nil }
      return (p, w[kCGWindowNumber as String] as? Int ?? 0, r, o, w[kCGWindowName as String] as? String ?? "", w[kCGWindowLayer as String] as? Int ?? 0) } }
  // 每一点上按下去，系统会交给哪扇窗（编号）。清单只说谁排在前面，说不出谁不接鼠标：远程控制、录屏、桌面小工具常年在最上面铺着透明的一层，照清单看，屏幕上每一点都是它们的（12-23 真机上 280 个点全认错）。所以问系统，它会跳过不接鼠标的。只是问，不点
  // 问到自己的小窗（操作的时候它不接鼠标）、through 里说好不算的，就接着往它下面问。答 0：系统说不出来
  static func walk(_ ps: [CGPoint], _ through: Set<Int>, _ ask: (CGPoint, Int) -> Int, _ ours: (Int) -> Bool) -> [Int] { ps.map { p in var n = ask(p, 0), k = 0; while n != 0, through.contains(n) || ours(n) { k += 1; n = k < 50 ? ask(p, n) : 0 }; return n } }
  static func flip(_ p: CGPoint, _ top: CGFloat) -> NSPoint { NSPoint(x: p.x, y: top - p.y) } // 我们从主屏左上角往下数，它从主屏左下角往上数
  static func tops(_ ps: [CGPoint], through: Set<Int> = [], ms: Int = 300) -> [Int] {
    if ps.isEmpty { return [] }
    #if TESTING
    if let d = desk { return walk(ps, through, d.below, { _ in false }) }
    #endif
    func real() -> [Int] { MainActor.assumeIsolated { let top = NSScreen.screens.first?.frame.maxY ?? 0; return walk(ps, through, { NSWindow.windowNumber(at: flip($0, top), belowWindowWithWindowNumber: $1) }, { (NSApp as NSApplication?)?.window(withWindowNumber: $0) != nil }) } }
    return Lag.of("spot") { ask(real, ms: ms) } ?? ps.map { _ in 0 } }
  // 到主线程上问一句。主线程忙着就不死等：手上可能正按着鼠标，等不起。这么多毫秒还轮不到就答空，当“说不出来”，停手
  static func ask<T>(_ f: @escaping () -> T, ms: Int = 300) -> T? { if Thread.isMainThread { return f() }; let s = DispatchSemaphore(value: 0), l = NSLock(); var r: T?; DispatchQueue.main.async { let v = f(); l.withLock { r = v }; s.signal() }
    return s.wait(timeout: .now() + .milliseconds(ms)) == .success ? l.withLock { r } : nil }
  // 看一眼：里头读清单、问系统几次，都算同一眼。清单读完到问系统隔着几毫秒（主线程忙的时候最多 300），这当中冒出来的窗，编号不在清单里，比的时候对不上，算变了
  static func glance<T>(_ f: () throws -> T) rethrows -> T {
    #if TESTING
    if let d = desk { d.deep += 1; defer { d.deep -= 1; if d.deep == 0 { d.read?() } }; return try f() }
    #endif
    return try f() }
  // 那一点上是谁的窗口。桌面、程序坞、菜单栏都算没有。只用来问“他动过 me 没有”，所以系统说不出来的算 me 的：当他动过，重新看一遍，不能当没事。要连着问好多个点：窗口清单只读一次，用到才读；同一点只问一次
  static func owners(_ me: pid_t) -> (CGPoint) -> pid_t? { var ws: [Listed]?, had: [SIMD2<Double>: pid_t?] = [:], tired = false /* 主线程忙着，问一次就要等到头：后面的不问了，当说不出来 */; return { p in let k = SIMD2(Double(p.x.rounded()), Double(p.y.rounded())); if let x = had[k] { return x }; if tired { return me }
    if ws == nil { ws = onscreen() }; let t = mono(), n = tops([p])[0], w = n == 0 ? me : ws!.first { $0.num == n }?.pid; had.updateValue(w, forKey: k); tired = mono() - t > 250; return w } }
  static func near(_ a: CGRect, _ b: CGRect) -> Bool { abs(a.minX - b.minX) + abs(a.minY - b.minY) + abs(a.width - b.width) + abs(a.height - b.height) < 4 }
  // 那一点外面最近的滚动区；找不到就算整个窗口
  func pane(at p: CGPoint) -> CGRect { let all = frame ?? .infinite
    #if TESTING
    if Self.desk != nil { return all }
    #endif
    var e: AXUIElement?; AXUIElementCopyElementAtPosition(app, Float(p.x), Float(p.y), &e); for _ in 0..<30 { guard let x = e else { break }; if ["AXScrollArea", "AXWebArea"].contains(axStr(x, "AXRole")), let r = axFrame(x) { return r.intersection(all) }; e = axEl(x, "AXParent") }; return all }
  // 这个 App 的正式窗口各在哪儿
  var proper: [CGRect] {
    #if TESTING
    if let d = Self.desk { return d.wins.filter { $0.pid == pid && $0.layer == 0 }.map(\.r) }
    #endif
    return (axAttr(app, "AXWindows") as? [AXUIElement] ?? []).compactMap(axFrame) }
  // 按编号动手只看两样有没有变：屏上有它哪几扇窗、焦点在哪扇。位置大小不算，他挪一下窗口不碍事；菜单、气泡不算；他切去别的桌面、一扇都看不见的时候也不算变
  struct Panes: Equatable { var nums: Set<Int> = [], focus = 0, all: Set<Int>? = nil /* 连菜单、气泡在内一共有哪几扇；空着就是没记 */; func same(_ o: Panes) -> Bool { focus == o.focus && (nums == o.nums || nums.isEmpty || o.nums.isEmpty) } }
  // 等他说话的前后各看一眼：窗口、焦点、整窗文字，有一样不同或者读不出，就不能照旧往下做
  struct Look: Equatable { let panes: Panes, focus: Focus, page: String, sig: Int?; func same(_ o: Look) -> Bool { sig != nil && self == o } }
  func look() -> Look { Look(panes: panes, focus: focus(), page: here, sig: (try? scan())?.sig) }
  var panes: Panes { let sk = Set(skirts().map(\.num)), ws = Self.onscreen().filter { $0.pid == pid && !sk.contains($0.num) }; return Panes(nums: Set(ws.filter { $0.layer < 20 }.map(\.num)), focus: window.map { Int(bitPattern: CFHash($0)) } ?? 0, all: Set(ws.map(\.num))) }

  // ———— 动作。每一个都先过闸（Gate.swift），真正动手的那几个是私有的，还要拿着通行证 ————
  func press(_ n: Node) async throws { let old = start // 一进门就记下它有哪几扇窗：问人、等他停手、试按那几秒里冒出来的，模型都没看过
    if n.role.contains("(disabled)") { throw Fail("“\(n.name)” 是灰的，按不了") }; if Self.toggles.contains(where: n.role.hasPrefix) { try intact(n) }
    try await push(n, await pass(at: axFrame(n.el), { self.target(n.el) }, { Safety.press($0) }), old) }
  func double(_ n: Node) async throws { let old = start
    let p = try await pass(at: axFrame(n.el), { self.target(n.el) }, { Safety.press($0, double: true) }); try polite(); try p.check(); did.touch()
    switch Self.took(poke(n.el, "AXOpen")) { case .yes: return; case .unsure: did.doubt(Self.mute); return; case .no: did.back() }
    try await tap(n, 2, p, old) }
  static let toggles = ["CheckBox", "RadioButton", "Switch", "Toggle", "DisclosureTriangle"]
  // 框里的字、开关的状态和清单里写的不一样了：别的什么改过它，照旧清单会抹掉那次改动，或者把开关拨反。这份清单以后自己动过的不比
  var handled: [AXUIElement] = []
  static func guarded(_ n: Node) -> Bool { Safety.textRoles.contains(where: n.role.hasPrefix) || toggles.contains(where: n.role.hasPrefix) } // 内容变没变要紧的那几类：输入框、开关
  private func keep(_ n: Node) { handled.append(n.el); if let o = n.from { handled.append(o) } } // 重新找到的，清单里原来那个也记上：再重画一次还是照它找
  func intact(_ n: Node) throws { if handled.contains(where: { CFEqual($0, n.el) }) { return }; let v = axAttr(n.el, "AXValue"), now = v as? String ?? (v as? NSNumber)?.stringValue ?? ""; if now != n.value { throw Fail("“\(n.name)” 现在的内容和清单里的不一样了，没有动，重新看一遍", "stale_element") } }
  private func push(_ n: Node, _ p: Pass, _ old: Set<Int>) async throws { try polite(); try p.check(); keep(n)
    // 每条路只走一次：做成了、没回音，都到此为止；对方明说不会，才换下一条
    func go(_ f: () -> AXError) throws -> Bool { try beforeInput(); did.touch(); switch Self.took(f()) { case .yes: return true; case .unsure: did.doubt(Self.mute); return true; case .no: did.back(); return false } }
    if Safety.textRoles.contains(where: n.role.hasPrefix) { try mayFocus(); if try go({ focusOn(n.el) }) { usleep(30_000); if let e = axEl(app, "AXFocusedUIElement"), !CFEqual(e, n.el) { did.fact(["focusConfirmed": false]) }; return } }
    let a = acts(n.el)
    if a.contains("AXPress"), try go({ poke(n.el, "AXPress") }) { return }
    if n.role.hasPrefix("Row") || n.role.hasPrefix("Cell"), try go({ poke(n.el, "AXSelected", set: true) }) { return }
    if a.contains("AXPick"), try go({ poke(n.el, "AXPick") }) { return }
    try await tap(n, 1, p, old) }
  private func acts(_ e: AXUIElement) -> [String] {
    #if TESTING
    if let d = Self.desk { return d.acts }
    #endif
    var a: CFArray?; AXUIElementCopyActionNames(e, &a); return a as? [String] ?? [] }
  // 叫元素做一件事；set：把它的某一项设成“是”
  private func poke(_ e: AXUIElement, _ a: String, set: Bool = false) -> AXError {
    #if TESTING
    if let d = Self.desk { d.pressed += 1; return d.answer }
    #endif
    return set ? AXUIElementSetAttributeValue(e, a as CFString, kCFBooleanTrue) : AXUIElementPerformAction(e, a as CFString) }
  // 按编号退到真鼠标：先借、切到前台、滚到看得见、等他停手，最后才量它在哪，按下去之前再量一次。先量再等的话，列表里插进一行就点到旁边去了
  private func tap(_ n: Node, _ count: Int, _ p: Pass, _ old: Set<Int>) async throws {
    func at() throws -> CGPoint { guard let f = box(n.el), f.width > 1, f.height > 1 else { throw Fail("“\(n.name)” 按不到，没有点") }; return CGPoint(x: f.midX, y: f.midY) }
    try await borrow(.pointer); try front { try reins.next(.pointer) }; try beforeInput(); AXUIElementPerformAction(n.el, "AXScrollToVisible" as CFString); usleep(80_000)
    try using(.pointer, p, patient: true) { m in let c = try at(), u = try mark([c], old); try m.click(c, count: count, sure: { try recheck(u, m.live) { if !Input.near(try at(), c) { throw Fail("“\(n.name)” 刚挪了位置，没有点，重新看一遍", "changed") } } }, kept: { self.kept(u[0], $0) }) } }
  func box(_ e: AXUIElement) -> CGRect? {
    #if TESTING
    if let f = Self.desk?.box { return f(e) }
    #endif
    return axFrame(e) }

  // 写完读回来算哪一种。now 为空：读不出
  enum Wrote: Equatable { case done, same, other, blank }
  // want 为空：不知道光标在哪，说不出该变成什么样，就看这段字是不是正好多了一处
  static func wrote(_ now: String?, old: String, want: String?, words: String = "") -> Wrote { guard let now else { return .blank }; if let want { return now == want ? .done : now == old ? .same : .other }; return now == old ? .same : landed(now, was: old, words: words) ? .done : .other }
  // 逐字打完读回来：这段字比原来正好多出现一处，才算打进去了一遍
  static func landed(_ now: String, was: String, words: String) -> Bool { func n(_ s: String) -> Int { s.components(separatedBy: words).count - 1 }; return words.isEmpty || n(now) == n(was) + 1 }
  // App 更新慢半拍很常见：最多等 0.3 秒，对上了马上走；到时候还一字没变，才算真的没写进去
  static func settle(_ e: AXUIElement, old: String, want: String?, words: String) -> Wrote { let t = mono(); while true { let w = wrote(axAttr(e, "AXValue") as? String, old: old, want: want, words: words); if w == .done || mono() - t > 300 { return w }; usleep(20_000) } }
  // 直接写进去这一下的结果。返回真：到此为止（写成了，或者说不准）；返回假：确实一字没变，可以换下一条路。变了却对不上的，停下，绝不再打第二遍
  func ended(_ r: AXError, _ e: AXUIElement, old: String, want: String?, words: String = "") throws -> Bool {
    switch Self.settle(e, old: old, want: want, words: words) { case .done: return true
    case .other: did.doubt("the text changed, but not to what was asked"); throw Fail("写进去以后和要求的不一样，没有再打第二遍，重新看一遍：\(Self.q(axStr(e, "AXValue"), 60))", "text_mismatch")
    case .blank: did.doubt("the text could not be read back"); return true
    case .same: if Self.took(r) == .unsure { did.doubt(Self.mute); return true }; did.back(); if Self.took(r) == .yes { did.late = true }; return false } }
  // 打字：先直接写值再读回来核对，网页和不认的控件退回到逐字输入。
  func type(_ n: Node, _ words: String, append: Bool) async throws { try intact(n)
    let text = Safety.lines(words), pass = try await pass(at: axFrame(n.el), { Typing(self.target(n.el)) }, { Safety.type($0.t, text: text) }); try polite(); try intact(n); try pass.check(); keep(n)
    let web = Safety.isBrowser(bundleID) || isInWeb(n.el), raw = value(n.el), old = raw ?? "", want = append ? old + text : text
    did.fact(["into": "\(n.role) \(Self.q(n.name, 40))"]); if raw == want { did.fact(["note": "it already said exactly this"]); return }
    if !web, raw != nil { try mayFocus(); try beforeInput(); did.touch(); focusOn(n.el)
      // 先走“选中再替换”，和真人打字同一条路，App 才知道文稿改过、才能保存和撤销
      var range = append ? CFRange(location: (old as NSString).length, length: 0) : CFRange(location: 0, length: (old as NSString).length)
      try beforeInput()
      if let r = AXValueCreate(.cfRange, &range), AXUIElementSetAttributeValue(n.el, "AXSelectedTextRange" as CFString, r) == .success {
        try beforeInput()
        if try ended(AXUIElementSetAttributeValue(n.el, "AXSelectedText" as CFString, text as CFString), n.el, old: old, want: want) { return }
      }
      try beforeInput(); did.touch(); if try ended(AXUIElementSetAttributeValue(n.el, "AXValue" as CFString, want as CFString), n.el, old: old, want: want) { return } }
    if text.contains(where: { "\n\t".contains($0) }) { throw Fail("这个输入框只能逐字打，里面不自动打换行和制表符（可能会直接提交，或者跳到下一个控件把它按下去）") }
    try await borrow(.keys); try hush(softly(.keys)); try untouched(); try mayFocus(bringing: true); try front { try reins.next(.keys) }; try pass.check(); try mayFocus(); try beforeInput(); focusOn(n.el); usleep(60_000) // 他点完“借”可能接着打字：再等他停一次
    let addr = Safety.isBrowser(bundleID) && !isInWeb(n.el); if addr { barText = want }
    func inside() -> Bool { guard let f = axEl(app, "AXFocusedUIElement"), axStr(f, "AXSubrole") != "AXSecureTextField" else { return false }; return CFEqual(f, n.el) || (axStr(f, "AXRole").hasPrefix("AXText") || axStr(f, "AXRole") == "AXComboBox") && axFrame(f) == axFrame(n.el) }
    guard inside() else { throw Fail("光标没进到输入框，没有打字") }
    if raw != nil, axStr(n.el, "AXValue") != old { did.doubt("the earlier write arrived late"); throw Fail("刚才写的那一下现在才生效，没有再打第二遍，重新看一遍", "text_mismatch") }
    // 只发给这一个 App，但一样要领许可、一样登记、他一敲键盘或一点鼠标就停。读不出原来有没有字的，也先全选，免得接在后面又打一遍
    try using(.keys, pass) { m in if !append, raw == nil || !old.isEmpty { try m.key(Keys.code("a") ?? 0, flags: .maskCommand, to: pid); if raw != nil { did.also(["oldText": "selected, the first letter typed replaces all of it"]) } } else if append { try m.key(125, flags: .maskCommand, to: pid) }
      if text.isEmpty, !append { try beforeInput(); guard inside() else { throw Fail("光标不在那个框里了，没有清空，重新看一遍", "focus_lost") } /* 焦点要是跑到列表里，这一下删的就是整个列表 */; try m.key(51, flags: [], to: pid) } // 要的是清空：全选以后没有字可打，得按一下删除
      try m.type(text, to: pid) { i in try beforeInput(); if i > 0, !inside() { throw Fail("打到一半光标跑到别处去了，只打进去 \(i) 个字，重新看一遍", "focus_lost") } }
      if addr { try trim(n.el, inside) { try beforeInput(); try m.key(117, flags: [], to: pid) } } } // 光标跑进别的框（比如密码框）就停
    usleep(80_000); try typed(n.el, was: append ? old : "", words: text, hush: addr) }
  // 地址栏打完：自动补全续上来的那一截（多半来自浏览记录）删掉，免得回车打开的是别的网址。续得慢半拍，所以多看几眼
  func trim(_ e: AXUIElement, _ inside: () -> Bool, looks: Int = 12, tail: ((AXUIElement) -> Bool)? = nil, _ del: () throws -> Void) rethrows { let has = tail ?? { Self.tail(axStr($0, "AXValue"), Self.picked($0)) != nil }; for _ in 0..<looks { usleep(40_000); if inside(), has(e) { try del(); usleep(40_000) } } }
  func typing(_ s: String) { barText = s }
  // 逐字打完的核对：读得出就必须对得上，空的也不算对；读不出就照实写没核对过
  func typed(_ e: AXUIElement, was: String, words: String, want: String? = nil, hush: Bool = false) throws { guard let now = axAttr(e, "AXValue") as? String else { did.fact(["verified": false]); return }; if let want, now == want { return }
    if words.isEmpty, was.isEmpty, !now.allSatisfy(\.isWhitespace) { did.doubt("the box is still not empty"); throw Fail("没清空，框里还有字", "text_mismatch") }
    if !Self.landed(now, was: was, words: words) { did.doubt("what was typed does not match"); throw Fail("打完字读回来对不上" + (hush ? "" : "：\(Self.q(now, 60))"), "text_mismatch") } }
  private func isInWeb(_ e: AXUIElement) -> Bool { var c: AXUIElement? = e; for _ in 0..<40 { guard let x = c else { return false }; if axStr(x, "AXRole") == "AXWebArea" { return true }; c = axEl(x, "AXParent") }; return false }

  // 下拉菜单：先看清选项真正叫什么再决定问不问；选完一定读回当前值核对。
  func choose(_ n: Node, _ item: String) async throws {
    let role = String(n.role.prefix { $0 != "(" }); guard ["PopUpButton", "MenuButton"].contains(role) else { throw Fail(role == "ComboBox" ? "“\(n.name)” 是能打字的下拉框，用 type" : "“\(n.name)” 不是下拉框，选不了", "bad_args") }; try polite()
    let open = try await pass(at: axFrame(n.el), { self.target(n.el) }, { Safety.press($0) }); func now() -> String { axStr(n.el, "AXValue") }; if now() == item { return }
    func close() { for m in (axAttr(n.el, "AXChildren") as? [AXUIElement] ?? []) { AXUIElementPerformAction(m, "AXCancel" as CFString) } }
    func all() -> [(AXUIElement, String)] { Self.menuItems(n.el).map { ($0, axStr($0, "AXTitle")) }.filter { !$0.1.isEmpty } }
    func find(_ l: [String]) -> String? { if l.contains(item) { return item }; let k = Safety.tight(item), h = l.filter { Safety.tight($0) == k }, p = h.isEmpty && !k.isEmpty ? l.filter { Safety.tight($0).contains(k) } : h; return Set(p).count == 1 ? p[0] : nil } // 只对上半截的，必须只有一个
    var list = all().map(\.1), tapped = false, left = false; defer { if left { close() } } // 只收自己打开、又没用上的菜单
    if list.isEmpty { try polite(); try open.check(); did.touch(); _ = poke(n.el, "AXPress"); tapped = true; left = true; for _ in 0..<20 where list.isEmpty { if stopped() { throw CancellationError() }; usleep(80_000); list = all().map(\.1) } }
    guard let want = find(list) else { throw Fail("下拉菜单里没有“\(item)”，有：\(list.prefix(25).joined(separator: "、"))") }
    // 要问的先把菜单收起来，问完重新打开，只认刚才给人看过的那个名字
    let v = Safety.choose(want, role: role, app: bundleID); if v != .ok, tapped { close(); left = false; usleep(150_000); tapped = false }
    let go = try await pass(at: axFrame(n.el), { self.target(n.el) }, { _ in v }); let was = now(), popup = role == "PopUpButton"; if !tapped { try polite() }; try go.check(); did.touch(); if !tapped { _ = poke(n.el, "AXPress"); left = true }
    var taps = 0, at = mono(), shut = false
    for _ in 0..<40 { if stopped() { throw CancellationError() }; usleep(80_000); let m = all().first { $0.1 == want }?.0, v = axAttr(n.el, "AXValue") as? String; if m == nil, taps > 0 { shut = true; left = false }
      switch Self.step(open: m != nil, shut: shut, taps: taps, since: mono() - at, value: v, was: was, want: want, popup: popup) {
      case .press:
        try Self.pressChoice(check: beforeInput) { _ = AXUIElementPerformAction(m!, "AXPress" as CFString) }
        taps += 1; at = mono()
      case .wait: continue
      case .done: left = false; return
      case .wrong: throw Fail("选了“\(want)”，读回来却是“\(v ?? "")”，没有再选，重新看一遍", "choice_mismatch")
      case .unsure: did.doubt("“\(want)” was pressed, but its value could not be confirmed"); return } }
    if taps == 0 { throw Fail("菜单打开后没看到“\(want)”") }; did.doubt("“\(want)” was pressed, but its value could not be confirmed")
  }
  // 下拉框的下一步。菜单还没弹稳就去点，系统会说“成功”但其实没选上，所以还列得出来就隔一会儿再点，最多三次；
  // 点过以后菜单收起来了（列不出来了），就算点到了：以后只读，绝不重新打开再选一遍
  // 菜单已经展开了，初次按下和重试都要重新核对。
  static func pressChoice(check: () throws -> Void, action: () -> Void) rethrows {
    try check()
    action()
  }
  enum Pick: Equatable { case press, wait, done, wrong, unsure }
  static func step(open: Bool, shut: Bool, taps: Int, since: Double, value: String?, was: String, want: String, popup: Bool) -> Pick {
    if taps > 0, popup, value == want { return .done }; if taps == 0 { return open ? .press : .wait }
    if !shut { return open && taps < 3 && since >= 320 ? .press : .wait }
    if !popup { return .done } // 按钮式的菜单没有“当前值”可读
    if since < 800 { return .wait }; if let value, !value.isEmpty, value != was { return .wrong }; return .unsure }
  // 辅助功能的回话算哪一种。没回音、说不清的，对方可能已经做了，绝不换条路再来一遍；明说不支持、元素没了，才是没做
  enum Took: Equatable { case yes, no, unsure }
  static func took(_ r: AXError) -> Took { switch r { case .success: return .yes; case .actionUnsupported, .attributeUnsupported, .parameterizedAttributeUnsupported, .notImplemented, .invalidUIElement, .illegalArgument, .apiDisabled, .noValue: return .no; default: return .unsure } }
  static let mute = "sent, but the app did not answer whether it worked"
  static func menuItems(_ e: AXUIElement, _ d: Int = 0) -> [AXUIElement] {
    if d > 3 { return [] }
    return (axAttr(e, "AXChildren") as? [AXUIElement] ?? []).flatMap { axStr($0, "AXRole") == "AXMenuItem" ? [$0] : menuItems($0, d + 1) } }

  // 菜单栏：按名字一层层找到那一项，返回沿途真正的名字
  private func locate(_ path: [String]) throws -> (item: AXUIElement, titles: [String]) {
    #if TESTING
    if let f = Self.desk?.menu { return f(path) }
    #endif
    guard let bar = axEl(app, "AXMenuBar"), !path.isEmpty else { throw Fail("这个 App 没有菜单栏") }
    var level = axAttr(bar, "AXChildren") as? [AXUIElement] ?? [], titles: [String] = [], hit: AXUIElement?; let apple = level.first
    func clean(_ s: String) -> String { Safety.norm(s).replacingOccurrences(of: "…", with: "").replacingOccurrences(of: "...", with: "").trimmingCharacters(in: .whitespaces) }
    for (i, p) in path.enumerated() {
      guard let h = level.first(where: { clean(axStr($0, "AXTitle")) == clean(p) }) else { if Safety.isBrowser(bundleID) { throw Fail("菜单里没有“\(p)”") }; throw Fail("菜单里没有“\(p)”，这一层有：\(level.map { axStr($0, "AXTitle") }.filter { !$0.isEmpty }.prefix(40).joined(separator: "、"))") }
      if i == 0, let apple, CFEqual(h, apple) { throw Fail("苹果菜单（关机、强制退出、系统设置）只由机主自己点", "denied") }
      hit = h; titles.append(axStr(h, "AXTitle")); level = (axAttr(h, "AXChildren") as? [AXUIElement] ?? []).flatMap { axAttr($0, "AXChildren") as? [AXUIElement] ?? [] } }
    return (hit!, titles) }
  func menu(_ path: [String]) async throws {
    struct Look: Equatable { let titles: [String], clip: Safety.Clip? } // 粘贴还要看剪贴板；别的菜单不看，免得人一复制东西就算“变了”
    func look() throws -> Look { let t = try locate(path).titles; return Look(titles: t, clip: Safety.isPaste(t.last ?? "") ? Self.clip() : nil) }
    let p = try await pass(look, { l in l.clip.map { Safety.key(Combo(mods: ["cmd"], key: "v"), Focus(), app: self.bundleID, clip: $0) } ?? Safety.menu(l.titles, app: self.bundleID) })
    try polite(max(placedAt, known)); var (hit, titles) = try locate(path), top: AXUIElement?; defer { if let top { AXUIElementPerformAction(top, "AXCancel" as CFString) } } // 自己点开的顶层菜单，不管怎么离开都收起来
    // 后台 App 的菜单灰不灰往往是过期状态：先切到前台让它刷新一次，还是灰的才算真的灰。听不见他的时候不切
    if (axAttr(hit, "AXEnabled") as? Bool) == false { if !Self.backgroundOnly, lent, reins.sees() { try front { try reins.next(.keys) }; usleep(120_000) }; (hit, titles) = try locate(path)
      if (axAttr(hit, "AXEnabled") as? Bool) == false { let t = try locate([path[0]]).item; try polite(max(placedAt, known)); try beforeInput(); _ = poke(t, "AXPress"); top = t; usleep(150_000)
        if (axAttr(hit, "AXEnabled") as? Bool) != true { throw Fail("菜单“\(titles.last ?? "")”现在是灰的") } } }
    try polite(max(placedAt, known)); try p.check(); let n = NSPasteboard.general.changeCount; try beforeInput(); did.touch(); let r = poke(hit, "AXPress") // 找菜单、切前台又花了一会儿：真按之前再看一次他
    switch Self.took(r) { case .yes: top = nil; case .unsure: did.doubt(Self.mute); return; case .no: did.back(); throw Fail("菜单“\(titles.last ?? "")”点不动（\(r.rawValue)）") }
    if ["拷贝", "复制", "剪切", "copy", "cut", "コピー", "カット"].contains(where: Safety.tight(titles.last ?? "").hasPrefix) { Self.mine(since: n) } }
  // 复制之后剪贴板编号变了，说明里面是自己刚复制的东西，之后粘贴它不用问
  static func mine(since n: Int) { for _ in 0..<15 { let c = NSPasteboard.general.changeCount; if c != n { copied = c; return }; usleep(20_000) } }
  func menus() -> String {
    guard let bar = axEl(app, "AXMenuBar") else { return "(没有菜单栏)" }
    // 浏览器的历史、书签、窗口菜单里是他看过的网页标题，不列
    let own: Set<String> = ["历史", "历史记录", "歷史記錄", "history", "履歴", "书签", "書籤", "bookmarks", "ブックマーク", "窗口", "視窗", "window", "ウインドウ", "ウィンドウ", "标签页", "tab", "タブ", "个人资料", "用户个人资料", "profiles", "people", "プロファイル"], browser = Safety.isBrowser(bundleID)
    return (axAttr(bar, "AXChildren") as? [AXUIElement] ?? []).dropFirst().filter { !browser || !own.contains(Safety.tight(axStr($0, "AXTitle"))) }.map { top in
      let items = (axAttr(top, "AXChildren") as? [AXUIElement] ?? []).flatMap { axAttr($0, "AXChildren") as? [AXUIElement] ?? [] }.map { axStr($0, "AXTitle") }.filter { !$0.isEmpty }
      return "\(axStr(top, "AXTitle")): \(items.prefix(45).joined(separator: " | "))" }.joined(separator: "\n")
  }

  // 窗口里最大的那块能滚的地方
  // 太慢没找完的，交回空：只找到一半时，手上那块多半是侧栏，滚它、在它里头数第几个都是错的
  private(set) var skimmed = false
  func mainArea(_ w: AXUIElement) -> AXUIElement? { skimmed = false
    // 一层一层往里找，外面的先找到。表格、列表、网页里头不再往下：几千行一格一格问过去，要好几秒，期间按“停”都没反应
    // 找到一块就不再往它里头找：里头的不会比它大，正文几千样，问到时限也问不完
    var found: [AXUIElement] = [], layer = [w]; let end = mono() + 4000
    // 等满了还没答上来的，不能当成“没有”：没答的那一支多半正是正文
    func ask(_ e: AXUIElement, _ k: String) -> CFTypeRef? { let t = mono(); var v: CFTypeRef?; if AXUIElementCopyAttributeValue(e, k as CFString, &v) == .cannotComplete, mono() - t > 1000 { skimmed = true }; return v }
    func enough() -> Bool { if !skimmed, mono() > end { skimmed = true }; return skimmed || stopped() }
    for _ in 0...12 { var next: [AXUIElement] = []
      for e in layer { if enough() { return nil }; let kids = ask(e, "AXChildren") as? [AXUIElement] ?? []; if skimmed { return nil }
        for x in kids { if enough() { return nil }; let r = ask(x, "AXRole") as? String ?? ""; if skimmed { return nil }; if r == "AXScrollArea" { found.append(x); continue }; if !["AXTable", "AXOutline", "AXList", "AXWebArea"].contains(r) { next.append(x) } } }
      if next.isEmpty { break }; layer = next }
    // 比大小的时候才卡住的，也一样：正文那块问不出多大，不能让侧栏赢
    var best: AXUIElement?, most = -1.0; for e in found { if enough() { return nil }; let t = mono(), f = axFrame(e); if f == nil, mono() - t > 1000 { skimmed = true; return nil }; let a = f.map { $0.width * $0.height } ?? 0; if a > most { (best, most) = (e, a) } }
    return best }
  // 上一回自己滚的是哪边、滚到了哪儿。“往回一点”靠它；滚动条不在那儿了（他自己滚过、换了窗口）就不作数
  private var rolled: (win: AXUIElement, up: Bool, to: Double)?
  private(set) var ended = false // 上一回滚：早就到头了，一点没动
  func unroll() { rolled = nil } // 说不清“往回”是哪边了
  var backwards: Bool? { guard let r = rolled, let w = window, CFEqual(w, r.win), let a = mainArea(w), let b = axEl(a, "AXVerticalScrollBar"), let v = axAttr(b, "AXValue") as? NSNumber, abs(v.doubleValue - r.to) < 0.005 else { return nil }; return !r.up }
  static let page = 0.85 // 一页滚动区高度的几成：留一点上一页的尾巴
  // back：这一下本身就是“往回”。他再说“再往回一点”，还是这个方向，不能弹回去
  func scroll(_ dir: String, pages: Double, back: Bool = false) async throws {
    let old = start, p = try await pass({ 0 }, { _ in .ok }); guard let w = window else { throw Fail("没有窗口") }
    let up = dir == "up", best = mainArea(w); rolled = nil; ended = false; if best == nil, skimmed { throw Fail("\(name) 回得太慢，没找全哪儿能滚，没有动。过一会儿再试") }
    if let a = best, let bar = axEl(a, "AXVerticalScrollBar"), let v = axAttr(bar, "AXValue") as? NSNumber, let af = axFrame(a) {
      let content = (axAttr(a, "AXChildren") as? [AXUIElement] ?? []).compactMap { axFrame($0)?.height }.max() ?? af.height * 3
      let step = pages * af.height * Self.page / max(1, content - af.height)
      try beforeInput()
      let to = min(1, max(0, v.doubleValue + (up ? -step : step))), r = AXUIElementSetAttributeValue(bar, "AXValue" as CFString, NSNumber(value: to))
      if r == .success { did.touch(); rolled = (w, back ? !up : up, to); ended = abs(to - v.doubleValue) < 1e-6; return }; if r == .cannotComplete { did.doubt(Self.mute); return } } // 没回音的可能迟到，不能再滚一遍
    try await borrow(.pointer); try front { try reins.next(.pointer) }; try using(.pointer, p) { m in guard let f = box(w) else { throw Fail("滚不动") }; let c = CGPoint(x: f.midX, y: f.midY), u = try mark([c], old); try m.scroll(c, dy: Int(max(1, min(80, pages * 8))) * (up ? -80 : 80), sure: { try recheck(u, m.live) }, kept: { self.kept(u[0]) }) }
  }

  // ---- 以下会把 App 拿到最前面 ----
  // sure：等完他停手、真要换之前，再问一句叫它的那边，不行就抛，不换。这一批已经用过真鼠标真键盘、那以后他又动过的（reins.next），就在这儿停。查在换之后就晚了：他刚点的窗口已经被换掉
  func front(for c: Channel = .pointer, _ sure: () throws -> Void = {}) throws {
    if Self.backgroundOnly { throw Fail("这一步要把 \(name) 拿到最前面，现在是仅后台模式，没做") }
    #if TESTING
    if Self.desk == nil { try Real.check() }
    #endif
    try beforeInput(); Front.shared.wanted(); if try ahead() == pid { return }
    try hearing(); try hush(c); try hearing(); try sure() // 听不见他在不在打字，就不换他面前的窗口：他接着敲的字会进到这里。等他停手那几秒里他可能点进了密码框，所以真换之前再问一次
    let was = try ahead(); if was == pid { return }; try beforeInput(); lifted = (was, mono()); spent = 0
    var far = true // 假桌面上的编号可能正好是个真程序，不去问它的窗口
    #if TESTING
    far = Self.desk == nil
    #endif
    Home.shared.leaving(was, far ? Home.window(was) : nil, to: pid) { [reins] in reins.touched($0.over, since: $0.at, owner: Self.owners($0.over)) }
    #if TESTING
    if let d = Self.desk { d.raise(pid); if d.slow { try risen() }; return }
    #endif
    running.activate(options: []); AXUIElementSetAttributeValue(app, "AXFrontmost" as CFString, kCFBooleanTrue)
    for _ in 0..<25 { if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid { usleep(60_000); try risen(); return }; usleep(30_000); if stopped() { throw CancellationError() } }
    throw Fail("\(name) 没能切到最前面，为了不误点别的窗口，这一步没做")
  }
  // 他说要看的 App：放到最前面，就留在那儿。不是借来用的，所以做完不还、也不送他回去。
  // 只等他不敲、不点，不等光标：他刚在小窗里打完字，光标多半还停在小窗上，也不碰它
  func show() throws { did = Did(); try front(for: .keys); lifted = nil; Home.shared.forget() }
  // 前台换过来了，窗口有时晚一点才升上来：等到最上面那扇普通窗口是它的，最多再等 400 毫秒。等不到也往下走，盖没盖住后面还会认。等的时候他敲了键就马上让开：那些字正往这里进
  private func risen() throws { let end = mono() + 400; while let t = Self.onscreen().first(where: { $0.layer == 0 }), t.pid != pid, mono() < end { if stopped() { throw CancellationError() }; try yield(); usleep(20_000) } }
  // 刚把目标拿到最前面，他就敲了键盘：那些字本来是打给原来那个 App 的。马上让开，不等他停手；前台由 handBack 还回去。只管三秒以内：他挪鼠标、点了、自己已经切走的，都不动他的窗口
  private var lifted: (pid: pid_t, at: Double)?
  // 问他一句，记下问了多久、什么时候答完。先切了前台才问的，他说「不」，前台照样要还：等他答话的时间不算在六秒里，走过去点那一下、点完一秒内的挪动，都不算他要用它
  private var spent = 0.0, answered = -1e18
  func asking(_ q: String, _ o: [String], _ pic: CGImage?) async throws -> Int { let t = mono(); defer { answered = mono(); spent += answered - t }; return try await ask(q, o, pic) }
  var over: Bool { guard let l = lifted else { return false }; return mono() - l.at < 3000 && Self.frontmost == pid && reins.typed(since: l.at) && !reins.clicked(pid, since: l.at, owner: Self.owners(pid)) }
  func yield() throws { if over { throw yielded() } }
  // 先把“他敲了键盘”记下再停。牌子已经立着的，不改上面的原因。答完“借”以后按的那一下 ⇧ 是“不要”，照那个说（spurned；同一批第二步起由 next 说）：Claude 再来之前要先问他
  func yielded() -> CancellationError { try? reins.spurned(); try? reins.next(.keys); reins.take(.keyboard, "key, right after \(name) came to the front"); return CancellationError() }
  // 停下来以后前台还不还。两种要还：① 拿到前面以后他敲了键盘，不管是被打断停的，还是我们自己先停的；② 就是这一步（began 以后）把它拿到前面的，什么都没做就停了，不管为什么停：放着不管，他接着敲的字全会进到这里。
  // 他点过的不还，那是他自己要用它；他只是在挪鼠标，②也不还，可能正要去点它。他喊停、锁屏这类停下的，②也不管
  func handBack(_ began: Double = .infinity) { guard let l = lifted, l.pid != 0, l.pid != pid, mono() - l.at - spent < 6000, Self.frontmost == pid, !reins.clicked(pid, since: l.at, owner: Self.owners(pid)) else { return }; let c = reins.cut
    let typed = over || c.scope == .keyboard && c.at > l.at && c.at - l.at < 3000, idle = l.at >= began && did.effect == "none" && !reins.moused(since: max(l.at, answered + 1000)) && (!reins.halted || c.why == "no_takeover_detection" || c.by.hasPrefix("modifier key")) // 按 ⇧ 是说“不要”，不是要用它
    guard typed || idle else { return }; lifted = nil; Home.shared.undone(l.pid)
    #if TESTING
    if let d = Self.desk { d.raise(l.pid); return }
    #endif
    Front.shared.put(l.pid) }
  // 借真鼠标真键盘。每次会话第一次要用之前先问他：“他有几秒没动”不等于他同意让出来。按过停止就收回，要重新问
  var lent: Bool { Self.lab || once || grants.waived("lend") }
  #if TESTING
  static var lab: Bool { Real.ok && getenv("DESKPILOT_ASK_LEND") == nil } // 测试版拿到真输入许可，就是他已经安排好了，不再问；要验收这个确认框本身，就设上 DESKPILOT_ASK_LEND
  #else
  static let lab = false
  #endif
  // “借这一次”管这一批动作（小窗是这一轮）：一批里每一步都再问一遍，等于逼他答应整个会话
  private var once = false; func renew() { once = false }; private(set) var asked = false // 这一步问过他借不借
  func borrow(_ c: Channel) async throws { if c == .none || lent { return }; if Self.backgroundOnly { throw Fail("这一步要用真\(c == .keys ? "键盘" : "鼠标")，现在是仅后台模式，没做") }; let age = grants.age
    let i = try await asking("借用你的鼠标和键盘\n「\(name)」这一步没法在后台做：要把它拿到最前面，用真的" + (c == .keys ? "键盘打字。打字的时候，你敲一下键盘或者点一下，它就停；光挪鼠标不停。不要就按一下 ⇧，或者点“停”。" : "鼠标点。你一动，它就让开；要是还没点下去，等你停手满一秒可能再试一次，不要就按一下 ⇧，或者点“停”。"), ["借这一次", "这次会话都可以", "不借"], nil)
    if stopped() { throw CancellationError() }; if i > 1 { throw Fail("机主没有借出鼠标键盘，这一步没做。换成按元素编号的动作，或者请他自己来", "not_lent") }; once = true; if i == 1 { grants.waive("lend", age) }; asked = true; reins.watch() }
  // 看过以后他在这个 App 里敲过、点过没有（他在用别的 App 不算）。动过的话，编号、坐标、想好的计划都可能对不上了
  func untouched(_ t: Double? = nil) throws { let t = t ?? placedAt; if t > 0, reins.touched(pid, since: t, owner: Self.owners(pid)) { throw Fail("看过以后机主在 \(name) 里敲过或点过，手里的编号可能对不上了，没有动，重新看一遍", "stale_elements") } }
  // 在后台动之前：目标正好在最前面，说明他可能正用着它，先等他停手，免得把他的光标、选中的字从手底下换掉
  private func polite(_ t: Double? = nil) throws { if try ahead() == pid { try hearing(); try hush(.keys); try hearing() }; try untouched(t) }
  // 等他停手，并记下到那一刻他一共敲过、点过几次：之后多出来一次，就是他又动了
  private var quiet = -1
  func hush(_ c: Channel) throws { var k: Int; repeat { k = reins.mark(queued: false).keys; try calm(c) } while k != reins.mark(queued: false).keys; quiet = k }
  // 此刻最前面是谁。系统没说（正在切换、最前面那个刚退出）就停下，不猜
  private func ahead() throws -> pid_t { guard let p = Self.frontmost else { throw Fail("看不出此刻最前面是哪个 App，没有动，过一会儿重新看一遍", "focus_unknown") }; return p }
  // 要动的正好是他面前那个，或者要把它拿到他面前：得当场确定听得见他打字，听不见就不动
  private func hearing() throws { if Perm.secretNow() || !reins.sees() { throw Fail(reins.deaf + "，也不换他面前的输入位置", "no_takeover_detection") } }
  // 换输入焦点、换主窗口之前再过一遍：从 polite 到这里又读了几百毫秒界面。目标不在最前面就不碍他打字；在最前面（或者马上要拿到最前面），听不见他、焦点此刻在哪都读不出来、上次等他停手以后他又敲过点过，都不换。
  // 读焦点可能拖一秒多，所以先读它，另外两样放在后面问
  func mayFocus(bringing: Bool = false) throws { guard try ahead() == pid || bringing else { return }; let clear = focusReadable; try hearing(); if !clear { throw Fail("读不出 \(name) 的输入焦点此刻在哪，没有去换，重新看一遍", "focus_unknown") }
    if reins.mark(queued: false).keys != quiet { try reins.spurned(); throw Fail("刚要换的时候机主又在敲字或点击，没有换他面前的输入位置，过一会儿重新看一遍", "owner_busy") } }
  // 按键会落在焦点上：焦点在哪都读不出来，就不按
  func aware() throws { if !focusReadable { throw Fail("读不出 \(name) 的输入焦点此刻在哪，没有按，重新看一遍", "focus_unknown") } }
  // 没有焦点也算读得出；对方不答、不认这个问题，都算读不出
  private var focusReadable: Bool { let r = focusAnswer(); return r == .success || r == .noValue }
  private func focusAnswer() -> AXError {
    #if TESTING
    if let d = Self.desk { return d.reads() }
    #endif
    var v: CFTypeRef?; return AXUIElementCopyAttributeValue(app, "AXFocusedUIElement" as CFString, &v) }
  private func value(_ e: AXUIElement) -> String? {
    #if TESTING
    if let f = Self.desk?.text { return f(e) }
    #endif
    return axAttr(e, "AXValue") as? String }
  @discardableResult private func focusOn(_ e: AXUIElement) -> AXError {
    #if TESTING
    Self.desk?.focused += 1
    #endif
    return AXUIElementSetAttributeValue(e, "AXFocused" as CFString, kCFBooleanTrue) }
  // 一段真鼠标 / 真键盘：等他停手 → 开门（目标再核对一遍）→ 做 → 不管怎么结束都松手。他中途动了冲突的，监听那边会当场关门松手，这里下一次问 live 就停下
  // patient：什么都还没按、他又挪了一下鼠标的，等他停手从头再来一遍（怎么判在 Reins.again）。只给每次都现量位置、现认窗口的用
  private func using(_ c: Channel, _ p: Pass, patient: Bool = false, _ body: (Motions) throws -> Void) throws { var pardon: Int?; defer { reins.unwatch() }; while true { let eve = reins.eve()
    do { try used(c, p, pardon, body); if did.hazy { reins.murky() }; return } catch { if ["partial", "unknown"].contains(did.effect) { reins.murky() }; if patient, error is CancellationError, let k = reins.again(eve, did) { pardon = k; continue }; try reins.spurned(); if reins.halted { throw CancellationError() }; throw error } } } // 做了一半就停的：旧画面、旧编号都不算数。停的牌子已经立着的，不管这一步自己报的是什么错，都照停处理
  // pardon：让过他一回以后那一刻的真人计数。再等他停手的时候他点了、敲了、滚了，哪怕是在别的窗口上，都不接着做：外面 using 会照“他拿回去了”说（spurned）。剩下的是显示器变了、屏幕锁过这类
  private func used(_ c: Channel, _ p: Pass, _ pardon: Int?, _ body: (Motions) throws -> Void) throws {
    let I = Input.shared; try reins.next(c); try calm(softly(c)); try reins.next(c); try untouched(); if let pardon, reins.human != pardon { throw Fail("让开的这一会儿显示器变了、屏幕锁过，或者手里的画面作废了，没有接着动，重新看一遍", "stale_elements") }; let was = I.cursor(); try I.open(p); defer { I.leave(was, back: c == .pointer && !reins.halted && reins.sees()); reins.free(did.effect != "none"); if c == .pointer { usleep(30_000); pointerBusy(false) } } // 光标放回原处；人已经在动鼠标了，就不从他手里拽回去。放回去就算用完了：后面这 30 毫秒他动，不算打断这一步
    let turn = floor?.stamp(); try beforeInput(); func clear() -> Bool { guard let floor else { return true }; return turn.map(floor.holds) ?? false }; I.heed(clear) // 从这里到做完，他一开口，下一下就发不出去；已经按下的只松开
    if c == .pointer { if let was, let here = I.cursor(), !Input.near(was, here) { reins.take(.pointer, "cursor moved while checking"); throw CancellationError() }; pointerBusy(true) } // 开门前核对界面的那几百毫秒里他动了鼠标：让开
    try reins.grab(c); func live() throws { reins.listen(); if c == .pointer, I.foreign() { reins.take(.pointer, "cursor moved away") }; let shut = !I.ready; if stopped() || reins.halted { throw CancellationError() }; if shut { throw Fail("按住超过 10 秒，已经自动松开，这一步只做了一部分", "timeout") }; if !clear() { throw Fail("你在说话，这一步先停下", "owner_speaking") } // 先看门、再问停没停，和 Controller 那边一个道理
      if c == .pointer, !I.button, try ahead() != pid { throw Fail("\(name) 不在最前面了，没有接着动", "focus_lost") } } // 正按着的时候不因为这个松手：按下以后的拖动和松开，系统都送给按下时的那个窗口，半路松手反而留下半截
    try body(Motions(I: I, did: did, live: live, px: px, pace: Store.pace, room: Screen.all().map(\.bounds), taken: reins.refused, hushed: { !clear() })) }
  // 点之前确认：这个点上最上面的窗口确实属于目标 App，不是别的 App 盖在上面。
  // 自己的小条、小窗正接着鼠标时也算盖住，不然会点到“停”或确认按钮上
  // 光标此刻是不是停在自己的小条、小窗上。主线程没空答的交空的：算不算，由问的那边定
  static var onMine: Bool? { guard let p = Input.shared.cursor() else { return false }
    #if TESTING
    if let d = desk { return d.panel.contains { $0.contains(p) } }
    #endif
    return ask { blocks(p) } }
  static func ownBlocks(_ p: CGPoint) -> Bool { ask { blocks(p) } ?? true } // 问不出来的当是：宁可不点
  private static func blocks(_ p: CGPoint) -> Bool { MainActor.assumeIsolated { let q = NSPoint(x: p.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - p.y); return (NSApp as NSApplication?)?.windows.contains { $0.isVisible && !$0.ignoresMouseEvents && $0.alphaValue > 0.01 && $0.frame.contains(q) } ?? false } }
  // 这一点能不能点：得在亮着的屏上，露出来的得是目标 App。owner：系统说那一点上是谁（问不出来就是 0）；regular：它是不是一个正式的 App（不是输入法、菜单栏小工具那类）；top：窗口清单里盖在最上面的是谁
  static func land(_ p: CGPoint, me: pid_t, id: String, owner: pid_t, ownerID: String, regular: Bool = false, top: pid_t?, _ all: [Screen]) throws {
    if Screen.at(p, all) == nil { throw Fail("那个位置在所有屏幕外面（窗口有一截伸出去了），光标到不了，没有动。先请机主把窗口挪进来，或者按元素编号操作", "off_screen") }
    if owner == me { return }; if ownerID == "com.apple.dock" { throw Fail("那个位置是程序坞，没有点", "covered") }
    if ownerID == "com.apple.finder", id != ownerID { throw Fail("那里露出来的是桌面，不是这个窗口（窗口伸到别的屏上的那一截不会显示），没有点", "covered") }
    if owner != 0, regular { throw Fail("那里露出来的是另一个 App，不是这个窗口，没有点", "covered") } // 目标的窗口在清单里排最前，不等于那一截真的显示着
    guard top == me else { throw Fail("那个位置被别的窗口盖住了，没有点", "covered") } }
  static var barHosts: () -> Set<pid_t> = { Set(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.controlcenter").map(\.processIdentifier)) }
  // alone：模型看的图里只有选定的这一扇窗。压在它上面的要是同一个 App 的另一扇正式窗口，模型没看过那里，也不能点
  func assertOnTop(_ p: CGPoint, alone: Bool = false) throws { let all = Screen.all(), (list, n) = Self.glance { (Self.onscreen(), Screen.at(p, all) == nil ? 0 : Self.tops([p])[0]) }, top = list.first { $0.num == n }?.pid // 桌面、程序坞、菜单栏不在清单里，算空着：都不是目标的
    if n == 0, Screen.at(p, all) != nil { throw Fail("系统说不出那一点上是哪扇窗口，没有点，重新看一遍", "covered") }
    // 辅助功能说露出来的是目标，不等于按下去就是它：上面可能盖着一层辅助功能看不见、却接鼠标的。菜单栏右边那排小图标除外：窗口都挂在“控制中心”名下，图标还是各 App 自己的（12-23 真机上 36 扇全是这样）。别的程序贴着顶边的小窗不算
    func ours() throws { if let t = list.first(where: { $0.num == n }), t.pid != pid, !(t.layer == Int(CGWindowLevelForKey(.statusWindow)) && t.r.height < 60 && all.contains { abs($0.bounds.minY - t.r.minY) < 2 } && Self.barHosts().contains(t.pid)) { throw Fail("系统说那一点按下去会落到别的 App 的窗口上，没有点，重新看一遍", "covered") } }
    if alone, let f = frame, let t = list.first(where: { $0.pid == pid && $0.r.contains(p) }), t.layer == 0, !Self.near(t.r, f), proper.contains(where: { Self.near($0, t.r) }) { throw Fail("那一点被同一个 App 的另一扇窗口挡着，图里没有画它，没有点，重新看一遍", "covered") }
    #if TESTING
    if let d = Self.desk { let bare = d.bare.contains { $0.contains(p) }, dock = d.dock.contains { $0.contains(p) }; if d.panel.contains(where: { $0.contains(p) }) { throw Fail("那个位置被 DeskPilot 自己的小窗挡住了，没有点", "covered") }
      try Self.land(p, me: pid, id: bundleID, owner: bare ? 1 : dock ? 2 : d.owner(p) ?? top ?? 0, ownerID: bare ? "com.apple.finder" : dock ? "com.apple.dock" : "", regular: !bare && !dock, top: top, all); return try ours() }
    #endif
    if Screen.at(p, all) != nil, Self.ownBlocks(p) { throw Fail("那个位置被 DeskPilot 自己的小窗挡住了，没有点", "covered") }
    var hit: AXUIElement?; var owner: pid_t = 0
    if Lag.of("ax", { AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(p.x), Float(p.y), &hit) }) == .success, let hit { AXUIElementGetPid(hit, &owner) }
    let who = owner == 0 || owner == pid ? nil : NSRunningApplication(processIdentifier: owner)
    try Self.land(p, me: pid, id: bundleID, owner: owner, ownerID: who?.bundleIdentifier ?? "", regular: who?.activationPolicy == .regular && owner != getpid(), top: top, all); try ours() }
  // 一点上此刻是哪扇窗：top 最上面、接得到鼠标的那扇（系统说的，见 tops；说不出来是 0），mine 目标 App 自己的那扇、r 它在哪儿。编号是系统给的，新弹出来的一定是新编号。拖东西时系统画的跟手小图（层级 500）不算。menus 为假：目标 App 自己弹出来的菜单那一层（101）也不算
  struct Under { let p: CGPoint, top: Int, mine: Int, r: CGRect }
  func under(_ ps: [CGPoint], menus: Bool = true, _ all: [Listed]? = nil) -> [Under] { Self.glance { let all = all ?? Self.onscreen(), skip = Set(all.filter { $0.layer == Int(CGWindowLevelForKey(.draggingWindow)) || !menus && $0.pid == pid && $0.layer == 101 }.map(\.num)), ws = all.filter { !skip.contains($0.num) }
    return zip(ps, Self.tops(ps, through: skip)).map { p, n in let t = ws.first { $0.num == n }, m = t?.pid == pid ? t : ws.first { $0.pid == pid && $0.r.contains(p) }; return Under(p: p, top: n, mine: m?.num ?? 0, r: m?.r ?? .null) } } }
  private static func same(_ a: Under, _ b: Under) -> Bool { a.top == b.top && a.mine == b.mine && (a.r == b.r || near(a.r, b.r)) }
  // 临按下再认一次：光标滑过去、停一停的这零点几秒到一秒里，什么都可能弹出来。比编号放在最后，离按下最近；认出不对就不按，而且要先看新画面。
  // 挡不住的：① 认完到系统真收到按下还差几毫秒，这时才弹的，按下以后再看一眼（kept）才知道，而且弹的要是它自己的菜单，会当成是这一下点出来的，看不出来；② 弹出来又马上没了的；③ 同一扇窗里自己换了内容（网页弹层），编号没变；④ 程序坞、自己的小窗不在清单里，只有 assertOnTop 那一刻认得出；⑤ 读清单慢的那几次，窗口在最后几毫秒里自己挪了一截：只问得出按在了哪扇上，问不出挪没挪。只挪光标不按东西，不走这里
  // 这里不再查“它的焦点窗口是不是换了一扇”：那一点上换没换，编号说得清；它在别处弹个小框碍不着这一下
  // 最后那一眼看得慢，看完已经旧了：再认一遍。三遍都慢，或者一秒还没认完，就不按。also：按编号点的，每认一遍都重新量它在哪（认得慢，列表里可能又插进一行）
  static var stale = 120.0
  func recheck(_ us: [Under], _ live: () throws -> Void, also: () throws -> Void = {}) throws { let began = mono(); for _ in 0..<3 {
    do { for u in us { try assertOnTop(u.p) } } catch { reins.murky(); throw error }
    try also(); try live() /* 量位置要问对方 App，它忙起来能卡一秒多，这当中别的 App 可能到了最前面：量完再认前台 */; let t = mono(), now = under(us.map(\.p)), slow = mono() - t > Self.stale; for (a, b) in zip(us, now) where !Self.same(a, b) { reins.murky()
      throw a.top != b.top || a.mine != b.mine ? Fail("临按下的时候，那一点上换了一扇窗口（刚弹出来的，或者挪过来的），没有按，重新看一遍", "covered") : Fail("临按下的时候窗口挪了地方，没有按，重新看一遍", "stale_frame") }; if !slow { try beforeInput(); return }; if mono() - began > 1000 { break } }
    throw Fail("临按下的时候认窗口认得太慢，认完可能又变了，没有按，过一会儿重新看一遍", "no_reply") }
  // 按下、滚完以后再看一眼。先连它自己的菜单一起比（点的就是早就弹着的那张菜单里的一项），对不上再撇开菜单比（这一下才点出来的菜单不算挡着）。两样都对不上才是变了：手里的画面和编号都不算数，先看过才许再动
  // 系统说不出来就不再问第二遍：手上可能正按着，一遍最多等 300 毫秒。答的那扇不在清单里，多半是菜单正好在读完清单、还没问系统之间弹出来：重读一次再比，而且头一眼答的那扇这回得在清单里、真是它自己的菜单（101 层）。已经不见了的、是别人的，这一下可能就落在它上面，算说不准
  // eye：正按着的时候看的。读清单以前先单独问一句按在了谁上，马上告诉那边（见 Peek）：答的不是原来那扇，就得还在清单里、真是它自己的菜单。算不算说不准由那边定，这里不替它记
  // 临松手那边会把这一句再问一遍，手上按着，最多等 0.12 秒。头一问说还是那扇、清单也读了，只是后面那一问答不出来（主线程忙着）：没看出变，也没比完，交空的，不当成变了
  func kept(_ a: Under) -> Bool { let ok = watch(a, a.top) == true; if !ok { reins.murky() }; return ok }
  func kept(_ a: Under, _ eye: Peek) -> Bool? { let hit = Self.tops([a.p])[0]; if hit == 0 { return false }; eye.heard(hit == a.top) { let n = Self.tops([a.p], ms: 120)[0]; return (n == 0 ? nil : n == a.top, { Self.onscreen().contains { $0.num == n && $0.pid == self.pid && $0.layer == 101 } }) }; return watch(a, hit) }
  private func watch(_ a: Under, _ hit: Int) -> Bool? { func once() -> (ok: Bool, top: Int, ws: [Listed]) { Self.glance { let ws = Self.onscreen(), u = under([a.p], ws)[0]; return (Self.same(a, u) || u.top != 0 && Self.same(a, under([a.p], menus: false, ws)[0]), u.top, ws) } }
    var r = once(), ok = r.ok; let n = r.top; if n == 0, hit == a.top { return nil }; if n != 0, n != a.top, !r.ws.contains(where: { $0.num == n }) { r = once(); ok = r.ok && r.ws.contains { $0.num == n && $0.pid == pid && $0.layer == 101 } }
    if hit != a.top, !r.ws.contains(where: { $0.num == hit && $0.pid == pid && $0.layer == 101 }) { ok = false }; return ok }
  // 拖到头了，落点上是谁。只比是哪扇，不比地方：拖标题栏本来就会挪窗口。起点那扇真的挪过地方、跟着过来了，也算对；没挪、只是被抬到前面盖住了落点的不算，那是松错了窗口。after：已经松手了
  func landing(_ a: Under, _ z: Under, after: Bool) -> Motions.Drop { var u = under([z.p], menus: !after)[0]; if u.top == 0 { u = under([z.p], menus: !after)[0] } /* 没答上来就再问一次 */; if u.top == 0 { reins.murky(); return .unknown }; func on(_ x: Under) -> Bool { x.top == u.top && x.mine == u.mine }; if on(z) || on(a) && !Self.near(a.r, u.r) { return .same }; reins.murky(); return u.top == u.mine ? .own : .alien }
  // 起点上现在是谁：还是原来那扇，换成了它的另一扇，还是已经不是它的窗口了
  func homely(_ a: Under) -> Motions.Drop { let u = under([a.p])[0]; if u.top == 0 { return .unknown }; return u.top == a.top && u.mine == a.mine ? .same : u.top != 0 && u.top == u.mine ? .own : .alien }
  // 这几点上露着的是不是它自己的窗口。系统说不出来就答空
  func ours(_ ps: [CGPoint]) -> [Bool?] { under(ps).map { $0.top == 0 ? nil : $0.top == $0.mine } }
  // 图里那扇窗是几号。找不到是 0
  func number(_ r: CGRect) -> Int { Self.onscreen().first { $0.pid == pid && Self.near($0.r, r) }?.num ?? 0 }
  // 目标 App 此刻有哪几扇窗
  private var own: Set<Int> { Set(Self.onscreen().filter { $0.pid == pid }.map(\.num)) }
  // 这一步开头它有哪几扇窗。控制器和小窗在核对“窗口变没变”之前先叫一声 meet：核对的时候没变，那时记下的就都是看过的，之后才冒出来的一扇都不在里面。做完这一步叫 part 忘掉。没人记过，就算进门这一刻的
  // seen：列清单、截图那一刻有哪几扇。菜单、补全列表、气泡那几层后来才冒出来的不算窗口变了，可也没人看过：单独记下，盖住了目标就不点
  private var met: Set<Int>?, strayed: Set<Int> = []; private var start: Set<Int> { met ?? own }
  func meet(_ seen: Panes? = nil) { let ws = Self.onscreen().filter { $0.pid == pid }; strayed = seen?.all.map { all in Set(ws.filter { $0.layer >= 20 && !all.contains($0.num) }.map(\.num)) } ?? []; met = Set(ws.map(\.num)).subtracting(strayed) }
  func part() { met = nil; strayed = []; asked = false; reins.unwatch() }
  // 开始滑之前：先记下这几点是哪扇窗，再查能不能点。known：图里那一扇，或者这一步开头它有哪几扇窗（一扇都看不见就不比）。不在里面的，模型没看过，不点
  private func mark(_ ps: [CGPoint], _ known: Set<Int>) throws -> [Under] { var us = under(ps); if us.contains(where: { $0.top == 0 }) { us = under(ps) } /* 头一次没答上来，再问一次 */; for u in us { try assertOnTop(u.p, alone: true); if u.top == 0 { throw Fail("系统说不出那一点上是哪扇窗口，没有点，重新看一遍", "covered") }; if u.mine != 0, strayed.contains(u.mine) || !known.isEmpty && !known.contains(u.mine) { reins.murky(); throw Fail("那一点上是 \(name) 的另一扇窗口，图里没有画它，没有点，重新看一遍", "covered") } }; return us }
  // 按坐标点。label 是模型说的“那里是什么”，same 由调用方给：点之前比一下那一块画面还是不是模型看到的样子。
  // 次序：过闸（可能要问人）→ 借 → 等他停手 → 比画面 → 切前台 → 点。画面要最后比，又要赶在切前台之前：窗口一到最前面，默认按钮、选中的行都会变色
  func click(_ p: CGPoint, label: String, count: Int = 1, only: Int = 0, same: () async throws -> Void = {}) async throws { let old = only != 0 ? [only] : start, g = try await pass(point: p, label: label, double: count > 1)
    try await borrow(.pointer); try calm(.pointer); try await same(); try beforeInput(); try front { try reins.next(.pointer) }; try using(.pointer, g) { m in let u = try mark([p], old); try m.click(p, count: count, sure: { try recheck(u, m.live) }, kept: { self.kept(u[0], $0) }) } } // 自己的小窗要等 pointerBusy 才让开鼠标，所以盖没盖住在里面查
  func pass(point p: CGPoint, label: String, double: Bool = false) async throws -> Pass { try await pass(at: CGRect(x: p.x - 28, y: p.y - 14, width: 56, height: 28), { self.target(at: p, label: label) }, { Safety.press($0, double: double) }) }
  func pass(drag a: CGPoint, _ b: CGPoint, label: String) async throws -> Pass { func r(_ p: CGPoint) -> CGRect { CGRect(x: p.x - 28, y: p.y - 14, width: 56, height: 28) }; return try await pass(at: r(a), to: r(b), { [self.target(at: a, label: label), self.target(at: b, label: "")] }, { Safety.drag($0[0], $0[1]) }) }
  func drag(_ paths: [[CGPoint]], only: Int = 0, same: (CGPoint) async throws -> Void = { _ in }) async throws { let all = paths.filter { $0.count > 1 }, old = only != 0 ? [only] : start // 只在第一笔之前记一次
    for (i, path) in all.enumerated() { let ends = [path.first!, path.last!], g = try await pass(drag: ends[0], ends[1], label: ""); try await borrow(.pointer); try calm(.pointer); for p in ends { try await same(p) }; try beforeInput(); try front { try reins.next(.pointer) }
      try using(.pointer, g) { m in let us = try mark(ends, old); if path.contains(where: { Screen.at($0) == nil }) { throw Fail("这条线有一段在所有屏幕外面，光标到不了，没有动", "off_screen") }; try m.drag(path, sure: { try recheck(us, m.live) }, kept: { self.kept(us[0], $0) }, landed: { landing(us[0], us[1], after: $0) }, home: { homely(us[0]) }, ours: ours) }
      if did.effect == "unknown" { return }; did.part(["strokes": i + 1, "ofStrokes": all.count]) } }
  static let codes: [String: CGKeyCode] = ["a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21,
    "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "return": 36, "enter": 36, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44,
    "n": 45, "m": 46, ".": 47, "tab": 48, "space": 49, "`": 50, "delete": 51, "backspace": 51, "escape": 53, "esc": 53, "left": 123, "right": 124, "down": 125, "up": 126, "home": 115, "end": 119, "pageup": 116, "pagedown": 121, "forwarddelete": 117]
  struct Press: Equatable { let focus: Focus, clip: Safety.Clip? }
  // 按键看两样：光标此刻在哪、默认按钮是哪个；粘贴再看剪贴板
  func pass(key c: Combo) async throws -> Pass { try await pass({ Press(focus: self.focus(), clip: c.key == "v" ? Self.clip() : nil) }, { Safety.key(c, $0.focus, app: self.bundleID, clip: $0.clip ?? .init()) }) }
  func pass(text: String) async throws -> Pass { try await pass({ self.focus() }, { Safety.text($0, text: text, app: self.bundleID) }) }
  func key(_ combo: String) async throws { guard let c = Safety.combo(combo) else { throw Fail("不认识按键 \(combo)", "bad_args") }
    try await borrow(.keys); try front { try reins.next(.keys) }; let p = try await pass(key: c), n = NSPasteboard.general.changeCount; try key(combo, p); if c.mods.contains("cmd"), ["c", "x"].contains(c.key) { Self.mine(since: n) } }
  private func key(_ combo: String, _ p: Pass) throws { guard let c = Safety.combo(combo), let code = Keys.code(c.key) else { throw Fail("不认识按键 \(combo)", "bad_args") }
    try front { try reins.next(.keys) }; try using(.keys, p) { try aware(); try $0.key(code, flags: Self.flags(c.mods), to: pid) } }
  // ⌘⇧⌥⌃ 写在这一下按键的标志里、只发给目标 App，不单独按下：全局的键盘状态不变，他正按着、正要按的不受影响
  static func flags(_ mods: Set<String>) -> CGEventFlags { let all: [String: CGEventFlags] = ["cmd": .maskCommand, "shift": .maskShift, "opt": .maskAlternate, "ctrl": .maskControl]; return mods.reduce(into: []) { $0.formUnion(all[$1] ?? []) } }
}

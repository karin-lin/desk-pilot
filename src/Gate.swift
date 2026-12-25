// 闸：动手前的最后一关。Claude Code 和小窗两个入口都只能从这里过，问不问由这里说了算。
// 顺序写死：看网页 → 现读目标 → 判断 → 该问就问 → 问完全部重来一遍，前后一样才发通行证 → 真动手前再核对一次。
import AppKit
import ApplicationServices

// 通行证。真正动手的函数都要它，而它只能在这个文件里造出来：哪条路忘了过闸，编译都过不去
struct Pass { fileprivate let still: () throws -> Void; func check() throws { try still() } }
// 这次会话里他点过“不用再问”的网站和问题，会话一结束、或者他一按停就清空
final class Grants { private let l = NSLock(); private var sites: Set<String> = [], asked: Set<String> = [], cleared = 0 // 喊停可能来自语音线程，和正在过闸的那条线程撞上，所以要锁
  var count: Int { l.withLock { sites.count + asked.count } }
  // age：问他之前先记下清过几次。他点了“不用再问”马上又按停的话，停在前、记在后，那次就不算
  var age: Int { l.withLock { cleared } }
  func site(_ h: String) -> Bool { l.withLock { sites.contains(h) } }; func add(site h: String, _ n: Int? = nil) { l.withLock { if n == nil || n == cleared { sites.insert(h) } } }
  func waived(_ k: String) -> Bool { l.withLock { asked.contains(k) } }; func waive(_ k: String, _ n: Int? = nil) { l.withLock { if n == nil || n == cleared { asked.insert(k) } } }
  func clear() { l.withLock { cleared += 1; sites = []; asked = [] } } }

func axURL(_ e: AXUIElement, _ k: String = "AXURL") -> URL? { let v = axAttr(e, k); return v as? URL ?? (v as? String).flatMap(URL.init(string:)) }

extension Hand {
  // ———— 过闸 ————
  // to：拖动的落点。确认框里的小图截落点，问完以后两头都重看
  func pass<T: Equatable>(at r: CGRect? = nil, to q: CGRect? = nil, _ look: @escaping () throws -> T, _ judge: (T) -> Verdict) async throws -> Pass {
    if Safety.isBrowser(bundleID) { try await page() }; let was = try look() // 别的 App 里嵌的网页，看目标时会查到它在哪一页
    let still = { [stopped, beforeInput] in if stopped() { throw CancellationError() }; guard try look() == was else { throw Fail("动手前那个位置变了，没有做，重新看一遍", "changed") }; if stopped() { throw CancellationError() }; try beforeInput() } // 读界面要几百毫秒，这期间喊的停也算
    switch judge(was) {
    case .ok: break
    case .deny(let w): throw Fail(w, "denied")
    case .ask(let what, let waive): did.swore() // 他说过“不用再问”的那一类也算：不弹框，推一下鼠标就是他最顺手的拦法，不能让开以后自己再来
      // 网页和聊天里只免掉一模一样的这一问，换个按钮照样问；本机 App 里免掉这个 App 的同类问题
      let narrow = Safety.isBrowser(bundleID) || Safety.isChat(bundleID), key = grantKey + (narrow ? "|" + what : ""), age = grants.age; if waive, grants.waived(key) { break }
      let before = try await scene(), i = try await asking("\(what)\n在：\(name)\(Safety.isBrowser(bundleID) ? " · " + Safety.say(host) : "")\n窗口：\(Safety.say(before.title, 60))" + (waive ? "" : "\n这一步可能收不回来。"), waive ? ["做", narrow ? "这个不用再问" : "这次都不用问", "不做"] : ["做", "不做"], before.around(q ?? r))
      if stopped() { throw CancellationError() }; if i >= (waive ? 2 : 1) { throw Fail("机主没同意：\(what.hasPrefix("在地址栏里打开") ? "在地址栏里打开这个网址" : what)", "refused") }
      // 人想了多久，界面就有多久可能变：网页、目标、整个窗口全部重看，只要变过，点了“做”也不做
      if Safety.isBrowser(bundleID) { try await page() }; guard try look() == was, case let after = try await scene(), after.same(before, r), q == nil || after.same(before, q) else { throw Fail("等你确认的时候界面变了，没有做，重新看一遍", "changed_while_asking") }
      do { try beforeInput() } catch let e as Fail where ["owner_speaking", "picture_wait"].contains(e.code) { if waive, i == 1 { grants.waive(key, age) }; throw e } // 他点过“不用再问”，只是正好又出了声：先记下
      if waive, i == 1 { grants.waive(key, age) } }
    Front.shared.quietly(pid); return Pass(still: still) }
  private var host: String { urls().first.flatMap { $0?.host } ?? "" }
  private var grantKey: String { bundleID + "|" + host }

  // 整个窗口此刻的样子：文字的指纹加一张小图
  struct Scene { let title: String, sig: Int, img: CGImage?, frame: CGRect; var veil: [CGRect] = []
    // 文字比整个窗口；画面只比目标附近，不然窗口角上有个小图标在转就永远点不成。没有目标位置的（按键、菜单）看有没有一大片变了
    func same(_ o: Scene, _ r: CGRect?) -> Bool { guard sig == o.sig, frame == o.frame, (img == nil) == (o.img == nil) else { return false }; guard let a = Eye.paint(img, veil + o.veil, frame), let b = Eye.paint(o.img, veil + o.veil, frame) else { return true }
      let k = frame.width > 1 ? CGFloat(a.width) / frame.width : 1
      if r != nil, let x = around(r), let y = o.around(r) { if Eye.changed(x, y, k) { return false }; if let x = tight(r), let y = o.tight(r) { return !Eye.changed(x, y, k) }; return true }; return Eye.spread(a, b) < 0.03 } // 先比大一圈，再比正中那一小块：画布上只变一个字，放在大一圈里看不出来
    private func tight(_ r: CGRect?) -> CGImage? { guard let img, let r, frame.width > 1 else { return nil }; let k = CGFloat(img.width) / frame.width, b = CGRect(x: r.midX - 28, y: r.midY - 14, width: 56, height: 28).intersection(frame); return b.isNull ? nil : img.cropping(to: CGRect(x: (b.minX - frame.minX) * k, y: (b.minY - frame.minY) * k, width: b.width * k, height: b.height * k)) }
    // 目标附近那一小块，放进确认框给人看
    func around(_ r: CGRect?) -> CGImage? { guard let img, let r, frame.width > 1 else { return nil }; let k = CGFloat(img.width) / frame.width
      let b = CGRect(x: r.midX - 130, y: r.midY - 45, width: 260, height: 90).union(r.width < 400 && r.height < 160 ? r.insetBy(dx: -8, dy: -8) : .null).intersection(frame); return b.isNull ? nil : img.cropping(to: CGRect(x: (b.minX - frame.minX) * k, y: (b.minY - frame.minY) * k, width: b.width * k, height: b.height * k)) } }
  func scene() async throws -> Scene { let r = try scan(); guard Perm.screen else { return Scene(title: r.title, sig: r.sig, img: nil, frame: .zero) }; let v = veil(), (i, f) = try await Eye.window(self, maxSide: 1400); return Scene(title: r.title, sig: r.sig, img: i, frame: f, veil: v + veil()) }

  // ———— 网页 ————
  // 当前窗口里每一块最外层网页的网址。浏览器里一块都没有就返回一个空的，意思是“认不出来”。别的 App 只粗看一眼：它们的窗口可能有几千行，嵌着的网页另有逐个元素的检查
  func urls() -> [URL?] { let browser = Safety.isBrowser(bundleID), most = browser ? 2500 : 300, limit = browser ? 500.0 : 80
    func find(_ w: AXUIElement?) -> [URL?] { guard let w else { return [] }; var q = [w], i = 0, out: [URL?] = []; let end = mono() + limit
      while i < q.count, i < most, mono() < end { let e = q[i]; i += 1; let r = axStr(e, "AXRole"); if r == "AXWebArea" { let u = axURL(e); if Safety.hint(u) { continue }; out.append(u); if browser { out += Self.frames(e).filter(Safety.hostDenied) }; continue }
        if ["AXStaticText", "AXButton", "AXTextField", "AXImage", "AXMenuButton", "AXPopUpButton", "AXCheckBox", "AXScrollBar", "AXSlider", "AXTable", "AXOutline"].contains(r) { continue }; q += axAttr(e, "AXChildren") as? [AXUIElement] ?? [] }
      return out }
    var o = find(window); if !browser { return o }
    if o.isEmpty, inDialog(window) { o = find(axEl(app, "AXMainWindow")) } // 浏览器的存储、打印面板里没有网页，看它底下那一页
    return o.isEmpty ? [nil] : o }
  // 网页里嵌着的框架（支付页常这样嵌）：请浏览器自己按“框架”找，比逐个元素翻快得多。只挑出禁止的那些，普通广告框不管
  private static func frames(_ e: AXUIElement) -> [URL?] { var v: CFTypeRef?
    let q: [String: Any] = ["AXSearchKey": "AXFrameSearchKey", "AXDirection": "AXDirectionNext", "AXResultsLimit": 60, "AXImmediateDescendantsOnly": false, "AXVisibleOnly": false]
    guard AXUIElementCopyParameterizedAttributeValue(e, "AXUIElementsForSearchPredicate" as CFString, q as CFDictionary, &v) == .success, let l = v as? [AXUIElement] else { return [] }
    return l.map { f in axURL(f) ?? (axAttr(f, "AXChildren") as? [AXUIElement] ?? []).lazy.compactMap { axURL($0) }.first } }
  // 每次看、每次动都要先过这里：没问过的网站先问，永久禁止的不看不点
  @discardableResult func page(_ known: [URL?]? = nil) async throws -> [URL?] {
    var u = known ?? urls()
    // 刚打开的浏览器要过一会儿才把网页交出来：最多等 1.5 秒，还认不出就不看
    if known == nil, Safety.isBrowser(bundleID) { let end = mono() + 1500; while u.contains(where: { $0 == nil }), mono() < end { if stopped() { throw CancellationError() }; try await Task.sleep(nanoseconds: 100_000_000); u = urls() } }
    if u.contains(where: Safety.hostDenied) { throw Fail("这个网页在永久禁止名单里（交易、支付、密码类），我不看也不点。", "denied_page") }
    if !Safety.isBrowser(bundleID) { return u }
    for x in u { switch Safety.page(x) { case .ok: continue; case .deny(let w): throw Fail(w, x == nil ? "page_unknown" : "denied_page")
      case .site(let h): let age = grants.age; if grants.site(h) { continue }
        let i = try await asking("看和操作网站「\(Safety.say(h, 80))」。\n这个网站的画面和文字会发给 Claude。", ["这次会话允许", "不允许"], nil)
        if stopped() { throw CancellationError() }; if i != 0 { throw Fail("机主没有允许看网站 \(h)", "not_approved") }; guard urls() == u else { throw Fail("等你确认的时候网页变了，重新看一遍", "changed_while_asking") }; grants.add(site: h, age) } }
    return u }
  // 截图和读界面都包在里面：前后各查一次网址，中途跳走的画面不外传
  func looking<T>(_ body: () async throws -> T) async throws -> T { let u = try await page(), r = try await body(); if Safety.isBrowser(bundleID), urls() != u { throw Fail("看的时候网页跳转了，重新看一遍", "stale_frame") }; return r }

  // ———— 现读：它现在叫什么、是什么、在哪儿、通向哪里 ————
  private static func names(_ e: AXUIElement, _ role: String) -> [String] { (["AXTitle", "AXDescription"] + (Safety.textRoles.contains(role) ? [] : ["AXValue"]) + ["AXHelp", "AXPlaceholderValue"]).map { axStr(e, $0) }.filter { !$0.isEmpty }.map { String($0.prefix(300)) } }
  // 提示字正好和标题、说明一样的不算：那条名字不是只来自提示字
  private static func ghost(_ e: AXUIElement) -> String { let g = String(axStr(e, "AXPlaceholderValue").prefix(300)); return ["AXTitle", "AXDescription", "AXHelp"].contains { axStr(e, $0).prefix(300) == g } ? "" : g }
  private static func role(_ e: AXUIElement) -> String { let r = String(axStr(e, "AXRole").dropFirst(2)); return ["AXSearchField": "SearchField", "AXSwitch": "Switch"][axStr(e, "AXSubrole")] ?? r } // 开关在系统里报的是“勾选框”，细分类才写着是开关
  func inDialog(_ w: AXUIElement?) -> Bool { guard let w else { return false }; if axStr(w, "AXRole") == "AXSheet" || ["AXDialog", "AXSystemDialog"].contains(axStr(w, "AXSubrole")) { return true }; return (axAttr(w, "AXModal") as? Bool) == true }
  func target(_ e: AXUIElement?, label: String = "") -> Target {
    #if TESTING
    if let e, let f = Self.desk?.what { return f(e) }
    #endif
    var t = Target(); t.app = bundleID; t.label = label; guard let e else { t.found = false; t.web = Safety.isBrowser(bundleID); t.dialog = inDialog(window); return t }
    t.role = Self.role(e); t.secure = axStr(e, "AXSubrole") == "AXSecureTextField"; t.names = Self.names(e, t.role); t.ghost = Self.ghost(e); t.url = axURL(e); if t.role == "WebArea" { t.url = nil }
    if !t.secure, t.names.isEmpty, ["Button", "Link", "Row", "Cell", "MenuItem", "Group", "MenuButton"].contains(t.role) { let s = Self.innerText(e); if !s.isEmpty { t.names = [s] } }
    var c: AXUIElement? = e, up = 0, web = false, known = Safety.controls.contains(t.role) || Safety.passive.contains(t.role) || Safety.textRoles.contains(t.role) || t.role == "MenuItem"
    while let x = c, up < 60 { let raw = axStr(x, "AXRole"); if raw == "AXApplication" || raw.isEmpty { break }
      if up <= 3 { for k in ["AXIdentifier", "AXDOMIdentifier"] { let s = axStr(x, k); if !s.isEmpty { t.hints.append(String(s.prefix(200))) } } }
      // 点到的常是按钮里面的字或图标：往外找三层，真正接住这一下的是外面那个
      if up > 0, up <= 3 { let r = Self.role(x); if ["Button", "Link", "MenuItem", "Row", "Cell", "CheckBox", "RadioButton", "MenuButton", "PopUpButton", "Tab"].contains(r) { t.names += Self.names(x, r); if !known { t.role = r; known = true } }; if t.url == nil, r != "WebArea" { t.url = axURL(x) } }
      if raw == "AXWebArea" { t.web = true; if !web { web = true; t.page = axURL(x) } }
      if raw == "AXSheet" || ["AXDialog", "AXSystemDialog", "AXApplicationDialog", "AXApplicationAlertDialog"].contains(axStr(x, "AXSubrole")) { t.dialog = true }
      if raw == "AXWindow" { if inDialog(x) { t.dialog = true }; break }; c = axEl(x, "AXParent"); up += 1 }
    if t.url == nil, ["Row", "Cell", "Group", "Image"].contains(t.role) { t.url = Self.linked(e) } // 访达的一行，文件地址在里层
    t.edit = Safety.textRoles.contains(t.role) || axEl(e, "AXEditableAncestor") != nil; if t.names.contains(where: Safety.isPaste) { t.clip = Self.clip() }
    var seen = Set<String>(); t.names = t.names.filter { seen.insert($0).inserted }; return t }
  private static func linked(_ e: AXUIElement, _ d: Int = 0) -> URL? { if d > 3 { return nil }; for c in (axAttr(e, "AXChildren") as? [AXUIElement] ?? []).prefix(8) { if let u = axURL(c) ?? linked(c, d + 1) { return u } }; return nil }
  func target(at p: CGPoint, label: String) -> Target {
    #if TESTING
    if let d = Self.desk { var t = Target(); t.app = bundleID; t.role = "Button"; t.names = [d.name(p)].filter { !$0.isEmpty }; t.label = label; return t }
    #endif
    var e: AXUIElement?; AXUIElementCopyElementAtPosition(app, Float(p.x), Float(p.y), &e); return target(e, label: label) }
  func focus() -> Focus {
    #if TESTING
    if let d = Self.desk { return d.focus }
    #endif
    let e = axEl(app, "AXFocusedUIElement"); var f = Focus(); f.target = target(e); if let e { let r = f.target.role
      f.text = Safety.textRoles.contains(r) || axEl(e, "AXEditableAncestor") != nil; f.value = f.target.secure ? "" : String(axStr(e, "AXValue").prefix(2000)); f.bar = f.text && !f.target.web && Safety.isBrowser(bundleID)
      f.search = f.text && (r == "SearchField" || f.target.names.contains { n in ["搜索", "搜尋", "查找", "検索", "search", "find"].contains { Safety.tight(n).hasPrefix($0) } }) }
    // 默认按钮：对话框和有些设置窗口里，焦点不管在哪，回车都会按下它
    var w = e; for _ in 0..<60 { guard let x = w else { break }; if ["AXSheet", "AXWindow"].contains(axStr(x, "AXRole")) { break }; w = axEl(x, "AXParent") }
    if let x = w ?? window, let b = axEl(x, "AXDefaultButton") { f.fallback = target(b) }
    return f }
  // 挪过去、滚动、开右键菜单：不替人做决定，只查网页和密码框。菜单里的东西等点的时候再判断
  func pass(hover p: CGPoint) async throws -> Pass { try await pass({ self.target(at: p, label: "") }, Safety.hover) }
  // 剪贴板是不是自己刚复制的、有没有标成机密。只看编号和类型，不读内容
  nonisolated(unsafe) static var copied = -1
  static func clip() -> Safety.Clip { let b = NSPasteboard.general; return Safety.Clip(ours: b.changeCount == copied, secret: (b.types ?? []).contains { t in ["conceal", "sensitive", "password", "keepass", "bitwarden"].contains { t.rawValue.lowercased().contains($0) } }) }
}

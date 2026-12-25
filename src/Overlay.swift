// 批注层：每个显示器一层透明窗，平时不接鼠标、不抢焦点、不进给模型看的截图。
// 批注按“哪块显示器 + 屏内坐标”存：显示器换了位置跟着走，拔掉先藏着，插回来还在。
// 画在某个窗口上的批注跟着那个窗口走；窗口关了，批注也就过时了，自动删掉。
import AppKit

@MainActor final class Overlay {
  static let shared = Overlay()
  struct Item { var id: Int; var screen: String; var pts: [CGPoint]; var rect: CGRect?; var text: String; var color: NSColor; var width: CGFloat; var arrow = false, flash = false, hidden = false; var until: Date?; var win: CGWindowID = 0, at = CGRect.zero
    var kind: String { rect != nil ? "box" : pts.count > 1 ? (arrow ? "arrow" : "stroke") : "label" } }
  struct Disp: Equatable { let key: String; let r: CGRect } // r 是全局坐标：主屏左上角为原点
  nonisolated(unsafe) private(set) static var editing = false // 用户正在挪笔迹，这时控制器不许点

  final class Sheet: NSPanel { override var canBecomeKey: Bool { Overlay.editing }; override var canBecomeMain: Bool { false } }
  final class View: NSView { var key = ""
    override var isFlipped: Bool { true }; override var acceptsFirstResponder: Bool { true }; override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
    override func draw(_ d: NSRect) { Overlay.shared.paint(self) }
    override func mouseDown(with e: NSEvent) { window?.makeKey(); window?.makeFirstResponder(self); Overlay.shared.grab(convert(e.locationInWindow, from: nil), key) }
    override func mouseDragged(with e: NSEvent) { Overlay.shared.pull(convert(e.locationInWindow, from: nil)) }
    override func keyDown(with e: NSEvent) { switch e.keyCode { case 53: Overlay.shared.edit(false); case 51, 117: Overlay.shared.drop(); default: break } } }

  private var wins: [(win: Sheet, view: View)] = [], items: [Item] = [], next = 1, disps: [Disp] = [], ticker: Timer?, picked: Int?, from = CGPoint.zero, touched = Date()
  static let above = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1) // 小条和小窗永远在批注上面：批注不能盖住“停”和确认框
  var changed: () -> Void = {} // 批注多了少了、整理模式开了关了，让小条跟着更新
  static let colors: [String: NSColor] = ["blue": .systemBlue, "red": .systemRed, "green": .systemGreen, "orange": .systemOrange, "purple": .systemPurple]
  var count: Int { items.filter { !$0.flash }.count }

  private init() { NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in MainActor.assumeIsolated { Overlay.shared.layout() } } }
  static func dress(_ w: NSPanel) { w.isOpaque = false; w.backgroundColor = .clear; w.hasShadow = false; w.level = .screenSaver; w.hidesOnDeactivate = false; w.isReleasedWhenClosed = false; w.animationBehavior = .none; w.ignoresMouseEvents = true
    w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]; w.sharingType = .none
    #if TESTING
    if ProcessInfo.processInfo.environment["DESKPILOT_SHOW_OVERLAY"] != nil { w.sharingType = .readOnly } // 只为了测试时能给批注层自己拍照
    #endif
  }

  // —— 显示器 ——
  static func displays() -> [Disp] { Screen.all().map { s in Disp(key: CGDisplayCreateUUIDFromDisplayID(s.id).map { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String } ?? "\(s.id)", r: s.bounds) } }
  private func disp(_ k: String) -> Disp? { disps.first { $0.key == k } }
  private func home(_ p: CGPoint) -> Disp? { disps.first { $0.r.contains(p) } ?? disps.min { gap(p, $0.r) < gap(p, $1.r) } }
  private func gap(_ p: CGPoint, _ r: CGRect) -> CGFloat { hypot(max(r.minX - p.x, 0, p.x - r.maxX), max(r.minY - p.y, 0, p.y - r.maxY)) }
  // 程序坞变宽、别的 App 启动时系统也会发“显示器变了”，真变了才重铺
  func layout() { let now = Self.displays(); if now == disps, wins.count == now.count { return }; disps = now; wins.forEach { $0.win.orderOut(nil) }; wins = []; guard let top = NSScreen.screens.first?.frame.maxY else { return }
    for d in disps { let w = Sheet(contentRect: NSRect(x: d.r.minX, y: top - d.r.maxY, width: d.r.width, height: d.r.height), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false), v = View(); v.key = d.key; Self.dress(w); w.contentView = v; wins.append((w, v)) }
    refresh() }
  private func refresh() { let n = count; items.removeAll { $0.until.map { $0 <= Date() } ?? false }; if disps.isEmpty || wins.isEmpty { if !items.isEmpty { layout() }; return }
    if items.isEmpty, Self.editing { edit(false); return }
    for (w, v) in wins { v.needsDisplay = true; if items.isEmpty { w.orderOut(nil) } else { w.orderFrontRegardless() } }
    if items.isEmpty { ticker?.invalidate(); ticker = nil } else if ticker == nil { ticker = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { _ in MainActor.assumeIsolated { Overlay.shared.tick() } } }
    if n != count || n == 0 { changed() } }

  // —— 加、挪、擦 ——
  @discardableResult func add(rect: CGRect? = nil, pts: [CGPoint] = [], text: String = "", color: String = "blue", width: CGFloat = 2.5, arrow: Bool = false, flash: Bool = false, on pid: pid_t? = nil, hold: Double) -> Int {
    guard NSApp != nil, let p = rect.map({ CGPoint(x: $0.midX, y: $0.midY) }) ?? pts.first else { return 0 }; if disps.isEmpty { disps = Self.displays() }; guard let d = home(p) else { return 0 }
    let id = next; next += 1; func l(_ q: CGPoint) -> CGPoint { CGPoint(x: q.x - d.r.minX, y: q.y - d.r.minY) }
    var i = Item(id: id, screen: d.key, pts: pts.map(l), rect: rect?.offsetBy(dx: -d.r.minX, dy: -d.r.minY), text: String(text.prefix(300)), color: Self.colors[color] ?? .systemBlue, width: min(20, max(1, width)), arrow: arrow, flash: flash, until: hold > 0 ? Date().addingTimeInterval(hold) : nil)
    if let pid, let w = Self.front().first(where: { $0.pid == pid && $0.r.contains(p) }) { i.win = w.num; i.at = w.r; i.hidden = Self.covered(p, w.num) }
    items.append(i); if count > 60, let k = items.firstIndex(where: { !$0.flash }) { items.remove(at: k) }; refresh()
    if hold > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + hold + 0.02) { self.refresh() } }; if !flash { changed() }; return id }
  // 动手提示：圈一下目标，代理光标滑过去。带文字的是给人看的标注，不动光标
  func show(_ r: CGRect, text: String = "", hold: Double) { add(rect: r, text: text, flash: text.isEmpty, hold: hold); if text.isEmpty { point(CGPoint(x: r.midX, y: r.midY)) } }
  private func shift(_ k: Int, _ dx: CGFloat, _ dy: CGFloat) { items[k].pts = items[k].pts.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }; items[k].rect = items[k].rect?.offsetBy(dx: dx, dy: dy)
    // 挪到别的屏幕上了就改归那块屏，不然原来那块一拔它就跟着没了
    guard let o = disp(items[k].screen), let c = items[k].rect.map({ CGPoint(x: $0.midX, y: $0.midY) }) ?? items[k].pts.first, let n = home(CGPoint(x: c.x + o.r.minX, y: c.y + o.r.minY)), n != o else { return }
    let ox = o.r.minX - n.r.minX, oy = o.r.minY - n.r.minY; items[k].screen = n.key; items[k].pts = items[k].pts.map { CGPoint(x: $0.x + ox, y: $0.y + oy) }; items[k].rect = items[k].rect?.offsetBy(dx: ox, dy: oy) }
  func move(_ id: Int, _ dx: CGFloat, _ dy: CGFloat) -> Bool { guard let k = items.firstIndex(where: { $0.id == id && !$0.flash }) else { return false }; shift(k, dx, dy); refresh(); return true }
  func clear(_ id: Int? = nil) { if id == nil { tuck() }; items.removeAll { id == nil || $0.id == id }; refresh(); changed() }
  // 橡皮：碰到的那一段线擦掉，剩下的断成几截；框和名牌碰到就整个去掉
  func erase(_ p: CGPoint, _ r: CGFloat) -> Int { var out: [Item] = [], hit = 0
    for i in items { guard !i.flash, !i.hidden, let o = disp(i.screen) else { out.append(i); continue }; let q = CGPoint(x: p.x - o.r.minX, y: p.y - o.r.minY)
      if i.pts.count > 1 { let all = Self.fine(i.pts, q, r); var run: [CGPoint] = [], parts: [[CGPoint]] = []
        for g in all { if hypot(g.x - q.x, g.y - q.y) > r { run.append(g) } else { if run.count > 1 { parts.append(run) }; run = [] } }; if run.count > 1 { parts.append(run) }
        if parts.count == 1, parts[0].count == all.count { out.append(i); continue }; hit += 1
        for (n, s) in parts.enumerated() { var j = i; j.pts = s; if n < parts.count - 1 { j.text = ""; j.arrow = false }; if n > 0 { j.id = next; next += 1 }; out.append(j) } }
      else if near(i, q, r) { hit += 1 } else { out.append(i) } }
    items = out; refresh(); if hit > 0 { changed() }; return hit }
  // 只在橡皮碰得到的那几段加密。整条都加密的话，两千个点的长线会变成近百万个点，主线程卡住，“停”和连按 Esc 跟着没反应
  static func fine(_ a: [CGPoint], _ q: CGPoint, _ r: CGFloat) -> [CGPoint] { guard var p = a.first else { return [] }; var o = [p]; for b in a.dropFirst() { if off(q, p, b) > r { o.append(b) } else { o += dense([p, b], 3).dropFirst() }; p = b }; return o }
  // 点到线段的距离
  static func off(_ q: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat { let x = b.x - a.x, y = b.y - a.y, l = x * x + y * y, t = l == 0 ? 0 : min(1, max(0, ((q.x - a.x) * x + (q.y - a.y) * y) / l)); return hypot(a.x + t * x - q.x, a.y + t * y - q.y) }
  static func dense(_ a: [CGPoint], _ step: CGFloat) -> [CGPoint] { guard let f = a.first else { return [] }; var o = [f]; for (p, q) in zip(a, a.dropFirst()) { let n = max(1, Int(ceil(hypot(q.x - p.x, q.y - p.y) / step))); for k in 1...n { let t = CGFloat(k) / CGFloat(n); o.append(CGPoint(x: p.x + (q.x - p.x) * t, y: p.y + (q.y - p.y) * t)) } }; return o }
  private func near(_ i: Item, _ q: CGPoint, _ r: CGFloat) -> Bool {
    if let t = tag(i, disp(i.screen)?.r.size ?? .zero)?.1, t.insetBy(dx: -r, dy: -r).contains(q) { return true }
    if let b = i.rect?.insetBy(dx: -6, dy: -6) { return b.insetBy(dx: -r, dy: -r).contains(q) && !b.insetBy(dx: min(r, b.width / 2), dy: min(r, b.height / 2)).contains(q) }
    return i.pts.count > 1 ? zip(i.pts, i.pts.dropFirst()).contains { Self.off(q, $0, $1) <= r + i.width / 2 } : i.pts.contains { hypot($0.x - q.x, $0.y - q.y) <= r } }

  // —— 跟着窗口走 ——
  // 屏幕上的普通窗口，从前到后，不含自己
  private static func front() -> [(num: CGWindowID, pid: pid_t, r: CGRect)] { (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []).compactMap { w in
    guard let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != getpid(), (w[kCGWindowLayer as String] as? Int) == 0, let b = w[kCGWindowBounds as String] as? NSDictionary, let r = CGRect(dictionaryRepresentation: b), let n = w[kCGWindowNumber as String] as? CGWindowID else { return nil }; return (n, pid, r) } }
  private static func covered(_ p: CGPoint, _ win: CGWindowID, _ list: [(num: CGWindowID, pid: pid_t, r: CGRect)]? = nil) -> Bool { (list ?? front()).first { $0.r.contains(p) }?.num != win }
  private func center(_ i: Item) -> CGPoint? { guard let o = disp(i.screen), let c = i.rect.map({ CGPoint(x: $0.midX, y: $0.midY) }) ?? i.pts.first else { return nil }; return CGPoint(x: c.x + o.r.minX, y: c.y + o.r.minY) }
  private func tick() { var dirty = false; let list = items.contains { $0.win != 0 } ? Self.front() : []
    for k in items.indices where items[k].win != 0 { var hide = true
      if let w = list.first(where: { $0.num == items[k].win }) { let old = items[k].at
        if w.r.origin != old.origin { shift(k, w.r.minX - old.minX, w.r.minY - old.minY); items[k].at = w.r; dirty = true }
        hide = center(items[k]).map { Self.covered($0, w.num, list) } ?? true } // 被别的窗口盖住就先藏起来，不飘在别的 App 上面
      else if (CGWindowListCopyWindowInfo([.optionIncludingWindow], items[k].win) as? [Any])?.isEmpty ?? true { items[k].until = .distantPast; dirty = true; continue } // 窗口关了：标记过时，删掉
      if items[k].hidden != hide { items[k].hidden = hide; dirty = true } }
    if dirty { refresh() }
    if Self.editing, Date().timeIntervalSince(touched) > 60 { edit(false) } }

  // —— 用户自己整理：只有人能打开。鼠标不在批注上时照样穿过去，不挡别的操作 ——
  private var hover: Timer?
  func edit(_ on: Bool) { let on = on && count > 0; guard on != Self.editing else { return }; Self.editing = on; picked = nil; touched = Date(); hover?.invalidate(); hover = nil
    if on { hover = Timer.scheduledTimer(withTimeInterval: 1 / 30, repeats: true) { _ in MainActor.assumeIsolated { Overlay.shared.sense() } } } else { for (w, _) in wins { w.ignoresMouseEvents = true; if w.isKeyWindow { w.resignKey() } } }
    refresh(); changed() }
  private func sense() { guard let m = CGEvent(source: nil)?.location, NSEvent.pressedMouseButtons == 0 else { return }; let over = disps.first { $0.r.contains(m) }
    for (w, v) in wins { w.ignoresMouseEvents = !(v.key == over?.key && over.map { hit(CGPoint(x: m.x - $0.r.minX, y: m.y - $0.r.minY), $0.key) != nil } ?? false) } }
  private func hit(_ q: CGPoint, _ key: String) -> Int? { guard let d = disp(key) else { return nil }
    return items.last { i in guard !i.flash, !i.hidden, let o = disp(i.screen) else { return false }; return near(i, CGPoint(x: q.x + d.r.minX - o.r.minX, y: q.y + d.r.minY - o.r.minY), 9) }?.id }
  fileprivate func grab(_ q: CGPoint, _ key: String) { touched = Date(); picked = hit(q, key); from = q; refresh() }
  fileprivate func pull(_ q: CGPoint) { touched = Date(); if let p = picked { _ = move(p, q.x - from.x, q.y - from.y); from = q } } // 看光标实际到了哪，不累加系统报的位移：那个会按加速度放大，顶到屏幕边还在涨
  fileprivate func drop() { touched = Date(); if let p = picked { picked = nil; clear(p) } }

  // —— 画 ——
  private func tag(_ i: Item, _ area: CGSize) -> (NSAttributedString, CGRect)? { guard !i.text.isEmpty else { return nil }
    let s = NSAttributedString(string: i.text, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.white]), z = s.boundingRect(with: CGSize(width: 320, height: 400), options: [.usesLineFragmentOrigin, .usesFontLeading]).size, w = ceil(z.width) + 16, h = ceil(z.height) + 7
    let p = i.rect.map { CGPoint(x: $0.minX - 6, y: $0.maxY + 11) } ?? (i.pts.count > 1 ? CGPoint(x: i.pts.last!.x + 10, y: i.pts.last!.y + 8) : i.pts.first ?? .zero)
    return (s, CGRect(x: min(max(4, p.x), max(4, area.width - w - 4)), y: min(max(4, p.y), max(4, area.height - h - 4)), width: w, height: h)) }
  fileprivate func paint(_ v: View) { guard let d = disp(v.key) else { return }
    for i in items where !i.hidden { guard let o = disp(i.screen) else { continue }; NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
      let t = NSAffineTransform(); t.translateX(by: o.r.minX - d.r.minX, yBy: o.r.minY - d.r.minY); t.concat(); i.color.set()
      if let r = i.rect { let p = NSBezierPath(roundedRect: r.insetBy(dx: -6, dy: -6), xRadius: 8, yRadius: 8); i.color.withAlphaComponent(0.1).setFill(); p.fill(); p.lineWidth = i.width; p.stroke() }
      if i.pts.count > 1 { let p = NSBezierPath(); p.lineWidth = i.width; p.lineCapStyle = .round; p.lineJoinStyle = .round; p.move(to: i.pts[0]); i.pts.dropFirst().forEach { p.line(to: $0) }
        if i.arrow, let e = i.pts.last, let k = i.pts.lastIndex(where: { hypot($0.x - e.x, $0.y - e.y) >= 10 }), let b = Self.dense(Array(i.pts[k...]), 3).last(where: { hypot($0.x - e.x, $0.y - e.y) >= 10 }) { let a = atan2(e.y - b.y, e.x - b.x), n = 9 + i.width * 2; for k in [CGFloat(2.6), -2.6] { p.move(to: e); p.line(to: CGPoint(x: e.x + cos(a + k) * n, y: e.y + sin(a + k) * n)) } }; p.stroke() }
      if let (s, r) = tag(i, o.r.size) { i.color.setFill(); NSBezierPath(roundedRect: r, xRadius: 8, yRadius: 8).fill(); s.draw(with: r.insetBy(dx: 8, dy: 3.5), options: [.usesLineFragmentOrigin, .usesFontLeading]) }
      if Self.editing, !i.flash { let box = ([i.rect?.insetBy(dx: -6, dy: -6), tag(i, o.r.size)?.1] + i.pts.map { CGRect(origin: $0, size: .zero) }).compactMap { $0 }.reduce(CGRect.null) { $0.union($1) }.insetBy(dx: -6, dy: -6), p = NSBezierPath(roundedRect: box, xRadius: 6, yRadius: 6)
        p.setLineDash([5, 4], count: 2, phase: 0); p.lineWidth = i.id == picked ? 2 : 1; NSColor.labelColor.withAlphaComponent(i.id == picked ? 0.9 : 0.35).setStroke(); p.stroke() } } }

  // —— 代理光标：蓝色箭头加名牌，和用户自己的鼠标分得开。只表示“正在动哪里”，不接鼠标 ——
  final class Cursor: NSView { override var isFlipped: Bool { true }; static var hold = false // 正按着鼠标或键：名牌上写出来
    override func draw(_ d: NSRect) { let p = NSBezierPath(); for (k, q) in [(3.0, 3.0), (3, 20), (7.4, 16.2), (10.4, 22.6), (13.2, 21.4), (10.2, 15), (15.8, 14.6)].enumerated() { let c = CGPoint(x: q.0, y: q.1); k == 0 ? p.move(to: c) : p.line(to: c) }; p.close(); p.lineJoinStyle = .round; p.lineWidth = 3; NSColor.white.setStroke(); p.stroke(); NSColor.systemBlue.setFill(); p.fill()
      let s = NSAttributedString(string: Self.hold ? "Claude 按住" : "Claude", attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.white]), z = s.size(), r = CGRect(x: 15, y: 21, width: z.width + 12, height: z.height + 4); NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2).fill(); s.draw(at: CGPoint(x: r.minX + 6, y: r.minY + 2)) } }
  private lazy var cursor: NSPanel = { let w = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 130, height: 44), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false); Self.dress(w); w.contentView = Cursor(); return w }()
  private var trailer: Timer?, gone = Date()
  private func tuck() { guard trailer != nil else { return }; trailer?.invalidate(); trailer = nil; cursor.orderOut(nil) } // 停了就当场收掉，不让人以为还在动
  private func spot(_ p: CGPoint) -> NSRect { NSRect(x: p.x - 3, y: (NSScreen.screens.first?.frame.maxY ?? 0) - p.y - cursor.frame.height + 3, width: cursor.frame.width, height: cursor.frame.height) }
  func point(_ p: CGPoint) { guard NSApp != nil else { return }; gone = Date().addingTimeInterval(1.6)
    if cursor.isVisible, cursor.alphaValue > 0.5 { NSAnimationContext.runAnimationGroup { c in c.duration = 0.16; c.timingFunction = CAMediaTimingFunction(name: .easeOut); cursor.animator().setFrame(spot(p), display: true) } } else { cursor.setFrame(spot(p), display: true); cursor.alphaValue = 1 }
    cursor.orderFrontRegardless(); if trailer == nil { trailer = Timer.scheduledTimer(withTimeInterval: 1 / 60, repeats: true) { _ in MainActor.assumeIsolated { Overlay.shared.trail() } } } }
  private func trail() { let h = Input.shared.held; if h != Cursor.hold { Cursor.hold = h; cursor.contentView?.needsDisplay = true }; if h, let m = CGEvent(source: nil)?.location { cursor.setFrame(spot(m), display: true); gone = Date().addingTimeInterval(1.6) } // 拖拽时跟着走
    else if Date() > gone { trailer?.invalidate(); trailer = nil; NSAnimationContext.runAnimationGroup({ $0.duration = 0.25; cursor.animator().alphaValue = 0 }) { MainActor.assumeIsolated { if self.trailer == nil { self.cursor.orderOut(nil) } } } } }

  // —— 给工具用的入口。坐标是某张画面的像素，map 负责换成屏幕坐标 ——
  func run(_ a: [String: Any], _ map: (Double, Double) -> CGPoint?) -> String {
    func d(_ k: String) -> Double? { (a[k] as? NSNumber).map(\.doubleValue).flatMap { $0.isFinite && abs($0) <= 1_000_000 ? $0 : nil } }; let text = a["text"] as? String ?? "", color = a["color"] as? String ?? "blue", width = CGFloat(d("lineWidth") ?? 2.5), hold = min(3600, max(0, d("seconds") ?? 15)), id = d("id").map { Int($0) }, pid = (a["_pid"] as? NSNumber)?.int32Value
    func made(_ n: Int) -> String { "id \(n)" + (items.last?.hidden == true ? "（窗口现在被别的窗口盖着，等它露出来才看得见）" : "") }
    switch a["op"] as? String ?? "" {
    case "clear": clear(id); return "剩 \(count) 个"
    case "list": return items.filter { !$0.flash }.map { "id \($0.id) \($0.kind)\($0.text.isEmpty ? "" : " \($0.text)")" }.joined(separator: "; ")
    case "move": return move(id ?? 0, d("dx") ?? 0, d("dy") ?? 0) ? "moved" : "没有这个批注"
    case "update": guard let k = items.firstIndex(where: { $0.id == id && !$0.flash }) else { return "没有这个批注" }; if a["text"] != nil { items[k].text = String(text.prefix(300)) }; if a["color"] != nil { items[k].color = Self.colors[color] ?? .systemBlue }; if a["seconds"] != nil { items[k].until = hold > 0 ? Date().addingTimeInterval(hold) : nil }; refresh(); return "updated"
    case "erase": guard let x = d("x"), let y = d("y"), let p = map(x, y) else { return "坐标不对，或缺 frameId" }; return "擦到 \(erase(p, min(200, max(2, d("radius") ?? 12)))) 个，剩 \(count) 个"
    case "box": guard let x = d("x"), let y = d("y"), let p = map(x, y), let q = map(x + (d("width") ?? 0), y + (d("height") ?? 0)) else { return "坐标不对，或缺 frameId" }; return made(add(rect: CGRect(x: p.x, y: p.y, width: q.x - p.x, height: q.y - p.y), text: text, color: color, width: width, on: pid, hold: hold))
    case "stroke", "arrow", "label": let raw = a["path"] as? [[NSNumber]] ?? (d("x").flatMap { x in d("y").map { [[NSNumber(value: x), NSNumber(value: $0)]] } } ?? []), ps = raw.compactMap { $0.count == 2 ? map($0[0].doubleValue, $0[1].doubleValue) : nil }
      guard !ps.isEmpty, ps.count == raw.count, ps.count <= 2000 else { return "缺 path、有坐标不在那张图里，或缺 frameId" }; if a["op"] as? String != "label", ps.count < 2 { return "线至少要两个点" }; if a["op"] as? String == "label", text.isEmpty { return "label 要有 text" }
      return made(add(pts: a["op"] as? String == "label" ? [ps[0]] : ps, text: text, color: color, width: width, arrow: a["op"] as? String == "arrow", on: pid, hold: hold))
    #if TESTING
    case "edit": edit(a["on"] as? Bool ?? true); return Self.editing ? "editing" : "not editing"
    #endif
    default: return "op 要是 box / stroke / arrow / label / move / update / erase / list / clear" } }
}

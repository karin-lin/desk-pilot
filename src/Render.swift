#if TESTING
// 离屏画界面，屏幕锁着也能看版式。只在测试版里
import SwiftUI
@MainActor enum Render {
  // 放进一个从不上屏的窗口里画：输入框、灰字、磨砂底都跟真的一样（ImageRenderer 画不了输入框，浅色下灰字还会变黑）
  static func image<V: View>(_ v: V, dark: Bool = false) -> CGImage? { _ = NSApplication.shared; let h = NSHostingView(rootView: v.background(Color(white: dark ? 0.12 : 0.82))), z = h.fittingSize, w = NSWindow(contentRect: NSRect(origin: .zero, size: z), styleMask: .borderless, backing: .buffered, defer: true)
    w.isReleasedWhenClosed = false; w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); w.contentView = h; h.layoutSubtreeIfNeeded(); RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    guard let r = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(z.width * 2), pixelsHigh: Int(z.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }; r.size = z; h.cacheDisplay(in: h.bounds, to: r); return r.cgImage }
  static func save<V: View>(_ v: V, _ path: String, dark: Bool = false) { if let i = image(v, dark: dark), let d = NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:]) { try? d.write(to: URL(fileURLWithPath: path)) } }
  // 说明页：权限和数字都是假的，画图不去问系统
  static func guide(_ p: Guide.Page, _ s: [Perm.State], _ f: (Guide) -> Void = { _ in }) -> some View { let g = Guide(); g.page = p; g.state = { k in s[Perm.Kind.allCases.firstIndex(of: k)!] }; g.sent = { (12, 3) }; g.cc = 5; g.model = { "haiku" }; g.hooks = ["a", "b", "c", "/quota-guard/"]; g.files = { (0..<10).map { URL(fileURLWithPath: "/没有/\($0)") } }; f(g); return GuideView(g: g) }
  static func pill(_ f: (PillModel) -> Void) -> some View { let m = PillModel(); f(m); return Pill(m: m).frame(width: 400) }
  static func panel(_ f: (Model) -> Void) -> some View { let m = Model(FileManager.default.temporaryDirectory.appendingPathComponent("render-\(UUID().uuidString)")); f(m); return PanelView(m: m) }
  static func guides(_ dir: String) { let ok: [Perm.State] = [.yes, .yes, .yes, .unneeded], none: [Perm.State] = [.no, .no, .unasked, .unneeded]
    save(guide(.perms, ok), dir + "/guide-ok.png"); save(guide(.perms, none), dir + "/guide-missing.png"); save(guide(.perms, none), dir + "/guide-missing-dark.png", dark: true)
    save(guide(.data, ok), dir + "/guide-data.png"); save(guide(.data, ok), dir + "/guide-data-dark.png", dark: true); save(guide(.data, ok) { $0.sure = true }, dir + "/guide-data-delete.png") }
  static func all(_ dir: String) { guides(dir); let pic = SelfTest.label("Send", (0, 0.48, 1), 1, 4)
    save(VStack(alignment: .leading, spacing: 16) {
      pill { $0.using = true }; pill { $0.state = "正在操作 DeskLab" }; pill { $0.using = true; $0.notes = 3 }; pill { $0.using = true; $0.notes = 3; $0.editing = true }; pill { $0.latched = true }
      pill { $0.state = "等你确认"; $0.ask = Model.Ask(text: "Claude Code 想点「Send」\n在：Google Chrome · example.com\n窗口：Order form\n这一步可能收不回来。", options: ["做", "不做"], image: pic) { _ in } }
      pill { $0.state = "等你确认"; $0.ask = Model.Ask(text: "Claude Code 想点「Archive this conversation…」（Claude 说它是「归档」）\n在：Mail\n窗口：收件箱", options: ["做", "这次都不用问", "不做"], image: pic) { _ in } }
      pill { $0.state = "等你确认"; $0.ask = Model.Ask(text: "Claude Code 想看和操作网站「example.com」。\n这个网站的画面和文字会发给 Claude。", options: ["这次会话允许", "不允许"]) { _ in } } }.padding(20), dir + "/pill.png")
    save(VStack(spacing: 8) {
      panel { _ in }; panel { $0.missing = ["辅助功能", "屏幕录制"] }; panel { $0.busy = true; $0.status = "看界面…"; $0.lines = [.init(text: "切到 计算器", ok: true), .init(text: "点 等于", ok: true)] }
      panel { $0.busy = true; $0.hold = .yes }; panel { $0.locked = true }
      panel { $0.busy = true; $0.ask = Model.Ask(text: "要点「发送」\n在：邮件\n窗口：新邮件\n这一步可能收不回来。", options: ["做", "不做"], image: pic) { _ in } }
      panel { $0.result = ("算好了，结果是 1,024。", true); $0.detail = "6.2 秒 · 2 轮" }; panel { $0.result = ("没找到「导出」，这个版本的菜单里没有。", false); $0.detail = "9.8 秒 · 3 轮" } }.padding(20), dir + "/panel.png") }
}
#endif

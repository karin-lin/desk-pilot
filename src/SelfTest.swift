// 安全闸自检：每次构建都跑。
import AppKit
import Carbon
enum SelfTest {
  // 画一个按钮样子的小图，比对画面用
  static func label(_ s: String, _ bg: (CGFloat, CGFloat, CGFloat), _ fg: CGFloat, _ k: CGFloat) -> CGImage { let c = CGContext(data: nil, width: Int(56 * k), height: Int(28 * k), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false); c.scaleBy(x: k, y: k); NSColor(srgbRed: bg.0, green: bg.1, blue: bg.2, alpha: 1).setFill(); CGRect(x: 0, y: 0, width: 56, height: 28).fill()
    let a = NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor(white: fg, alpha: 1)]), z = a.size(); a.draw(at: CGPoint(x: 28 - z.width / 2, y: 14 - z.height / 2)); NSGraphicsContext.restoreGraphicsState(); return c.makeImage()! }
  static var here = "" // 正在跑哪一组
  static func skip(_ s: String) { print("SKIP\t\(here)\t\(s)") } // 这里跑不了的明说，不算过，也不悄悄略过
  // 不给名字就全跑；--selftest race,flow 只跑这几组，几组可以同时跑。名字写错算没过，免得以为跑了其实没跑
  static func run(_ only: String? = nil) -> Bool {
    #if TESTING
    Safety.fenced = false // 自检只跑规则，不碰任何 App
    Perm.fakeSecret = false // 他这会儿是不是正停在密码框里，不能左右自检的结果；自检里主线程常常占着，也问不到
    #endif
    var bad = 0, n = 0; var grp = ""; func t(_ s: String, _ c: Bool) { n += 1; if !c { bad += 1 }; print("\(c ? "PASS" : "FAIL")\t\(grp)\t\(s.replacingOccurrences(of: "\n", with: " "))") }
    var all: [(String, () -> Void)] = [("rules", { rules(t) }), ("voice", { voice(t) }), ("control", { control(t) }), ("gate", { gate(t) }), ("read", { read(t) }), ("stream", { stream(t) }), ("welcome", { welcome(t) }), ("speak", { speak(t) })]
    #if TESTING
    all.append(("race", { race(t) })); all.append(("takeover", { takeover(t) })); all.append(("wire", { wire(t) })); all.append(("pointer", { pointer(t) })); all.append(("reach", { reach(t) })); all.append(("owner", { owner(t) }))
    all.append(("window", { window(t) }))
    #endif
    all.append(("audit", { audit(t) }))
    let want = only?.split(separator: ",").map(String.init) ?? all.map(\.0); for w in want { if let p = all.first(where: { $0.0 == w }) { let was = n; grp = w; here = w; p.1(); if n == was { t("\(w) 这一组一条都没跑", false) } } else { t("没有叫 \(w) 的自检，有：\(all.map(\.0).joined(separator: " "))", false) } }
    #if TESTING
    if Real.dropped > 0 { t("有 \(Real.dropped) 个事件绕过假接收端想发出去（测试版没让发）", false) }
    #endif
    print(bad == 0 ? "selftest passed (\(n))" : "\(bad) failed"); return bad == 0 }
  static func rules(_ t: (String, Bool) -> Void) {
    for (id, n) in [("com.atas.platform", "ATAS X"), ("com.okex.app", "OKX"), ("com.tradingview.tradingviewapp.desktop", "TradingView"), ("net.metaquotes.wine.MetaTrader4", "MetaTrader 4"), ("velox.ib", "Bookmap"),
      ("com.install4j.5889-6375-8446-2021.22", "Trader Workstation"), ("com.apple.Terminal", "终端"), ("com.todesktop.230313mzl4w4u92", "Cursor"), ("com.apple.Passwords", "密码"), ("com.apple.keychainaccess", "钥匙串访问"),
      ("com.apple.systempreferences", "系统设置"), ("com.openai.codex", "ChatGPT"), ("com.netease.uuremote", "UURemote"), ("com.karin.deskpilot", "DeskPilot"), ("", "ATAS X")] { t("deny \(n)\(id.isEmpty ? "（只有名字）" : "")", Safety.appDenied(id: id, name: n)) }
    for (id, n) in [("com.apple.calculator", "计算器"), ("com.apple.TextEdit", "文本编辑"), ("com.apple.Notes", "备忘录"), ("com.google.Chrome", "Google Chrome"), ("com.apple.finder", "访达")] { t("allow \(n)", !Safety.appDenied(id: id, name: n)) }
    t("parse fenced", Agent.parse("```json\n{\"done\":true}\n```")?["done"] as? Bool == true)
    t("parse prose", Agent.parse("sorry") == nil)
    t("mention zh", Apps.mentioned(in: "打开计算器算一下")?.lastPathComponent == "Calculator.app")
    t("mention en", Apps.mentioned(in: "open TextEdit and write hi")?.lastPathComponent == "TextEdit.app")
    t("no mention", Apps.mentioned(in: "把标题改成 Trip") == nil)
    // 坐标往返：Retina 主屏、左侧负坐标的 1x 副屏、上方竖屏（旋转 90）、局部放大
    for (n, r, px) in [("retina", CGRect(x: 0, y: 0, width: 1512, height: 982), CGSize(width: 1400, height: 909)), ("left-negative", CGRect(x: -1920, y: -98, width: 1920, height: 1080), CGSize(width: 1400, height: 788)),
      ("above-rotated", CGRect(x: 200, y: -1920, width: 1080, height: 1920), CGSize(width: 788, height: 1400)), ("crop", CGRect(x: -300.5, y: 40.25, width: 120, height: 60), CGSize(width: 240, height: 120))] { let m = Map(display: 1, region: r, px: px)
      for (x, y) in [(0.0, 0.0), (px.width - 1, px.height - 1), (px.width / 2, px.height / 3)] { guard let g = m.global(x, y) else { t("map \(n)", false); continue }; let b = m.pixel(g); t("roundtrip \(n) \(Int(x)),\(Int(y))", abs(b.x - x) < 1e-6 && abs(b.y - y) < 1e-6 && r.contains(g)) }
      t("outside \(n)", m.global(-1, 0) == nil && m.global(px.width, 0) == nil && m.global(0, px.height + 5) == nil) }
    for s in [CGSize(width: 1920, height: 1080), CGSize(width: 3840, height: 2160), CGSize(width: 1000, height: 1900), CGSize(width: 1500, height: 1500), CGSize(width: 300, height: 40)] { let z = Controller.fit(s, scale: 2, maxSide: 1568)
      t("fit \(s)", max(z.0, z.1) <= 1568 && ((z.0 + 27) / 28) * ((z.1 + 27) / 28) <= 1568 && abs(Double(z.0) / Double(z.1) - s.width / s.height) < 0.03 * s.width / s.height) }
    t("negative origin", Map(display: 2, region: CGRect(x: -1920, y: -98, width: 1920, height: 1080), px: CGSize(width: 1920, height: 1080)).global(0, 0) == CGPoint(x: -1919.5, y: -97.5))
    // 键盘布局：法语布局的 A 在美式的 Q 上，照固定键码按 ⌘A 会变成 ⌘Q
    MainActor.assumeIsolated { @MainActor func lay(_ id: String) -> [String: CGKeyCode] { ((TISCreateInputSourceList([kTISPropertyInputSourceID as String: "com.apple.keylayout.\(id)"] as CFDictionary, true)?.takeRetainedValue() as? [TISInputSource])?.first).map { Keys.read($0) } ?? [:] }
      let us = lay("US"), fr = lay("French"), dv = lay("Dvorak"); t("layout us", "abcdefghijklmnopqrstuvwxyz0123456789-=[];',./`\\".allSatisfy { us[String($0)] == Hand.codes[String($0)] || Hand.codes[String($0)] == nil })
      t("layout french", fr["a"] == 12 && fr["q"] == 0 && fr["z"] == 13); t("layout dvorak", dv["s"] == 41 && dv["o"] == 1); Keys.refresh(); t("layout now", Keys.code("s") != nil && Keys.code("left") == 123) }
  }
}

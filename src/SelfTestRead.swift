// 自检：认字（图是代码画的，不截屏幕）。只在这里跑几次真识别，其余都是纯函数。
import AppKit
extension SelfTest {
  struct Word { let s: String, x: CGFloat, y: CGFloat, size: CGFloat, ink: CGFloat } // y 从上往下数；ink 是字的灰度
  static func screen(_ w: Int, _ h: Int, _ bg: CGFloat, _ ws: [Word], _ more: () -> Void = {}) -> CGImage { let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false); NSColor(white: bg, alpha: 1).setFill(); CGRect(x: 0, y: 0, width: w, height: h).fill()
    for t in ws { let a = NSAttributedString(string: t.s, attributes: [.font: NSFont.systemFont(ofSize: t.size), .foregroundColor: NSColor(white: t.ink, alpha: 1)]); a.draw(at: CGPoint(x: t.x, y: CGFloat(h) - t.y - a.size().height)) }; more(); NSGraphicsContext.restoreGraphicsState(); return c.makeImage()! }
  static func read(_ t: (String, Bool) -> Void) {
    // 中英日混排：普通、深色底、低对比度、小字
    let words = ["开始游戏", "Continue", "设置", "お気に入り", "Quit Game", "支付", "ログイン", "Inventory", "删除账户", "設定を開く"]
    func page(_ bg: CGFloat, _ ink: CGFloat, _ z: CGFloat) -> CGImage { screen(900, 300, bg, words.enumerated().map { Word(s: $1, x: 30 + CGFloat($0 % 5) * 172, y: 40 + CGFloat($0 / 5) * 120, size: z, ink: ink) }) }
    for (n, bg, ink, z, most) in [("白底", 1, 0.1, 20, 0), ("深色底", 0.11, 0.92, 20, 0), ("低对比度", 0.2, 0.42, 20, 1), ("小字", 1, 0.2, 12, 1)] as [(String, CGFloat, CGFloat, CGFloat, Int)] {
      let got = Read.texts(page(bg, ink, z)), lost = words.enumerated().filter { i, w in !got.contains { Safety.tight($0.text) == Safety.tight(w) && abs($0.box.minX - 30 - CGFloat(i % 5) * 172) < 14 && abs($0.box.midY - 40 - CGFloat(i / 5) * 120 - z * 0.6) < 14 } }.map(\.element)
      t("认字 \(n)，没认对 \(lost)，认成 \(got.map(\.text))", lost.count <= most) }
    t("俄文长相的字母换回来", Read.latin("Тyре Рау 支付") == "Type Pay 支付" && Safety.risky(Read.latin("Рау now")))
    // 只重认变了的那一块：别处的结果原样留着，变了的字换成新的，消失的字去掉
    let base = words.enumerated().map { Word(s: $1, x: 40 + CGFloat($0 % 4) * 330, y: 60 + CGFloat($0 / 4) * 260, size: 20, ink: 0.1) }, m = Read.Memo(), a = m.texts(screen(1400, 900, 1, base)); t("第一次整张认 \(a.count)", m.redone == 1 && a.count == words.count)
    t("画面没变直接用旧的", m.texts(screen(1400, 900, 1, base)) == a && m.redone == 0)
    var b = base; b[5] = Word(s: "取消订单", x: b[5].x, y: b[5].y, size: 20, ink: 0.1); let c = m.texts(screen(1400, 900, 1, b)).map(\.text); t("只重认一小块 \(m.redone) \(c)", m.redone > 0 && m.redone < 0.05 && c.contains("取消订单") && !c.contains("支付") && c.count == words.count)
    b.remove(at: 7); let d = m.texts(screen(1400, 900, 1, b)).map(\.text); t("没了的字去掉 \(d)", d.count == words.count - 1 && !d.contains("Inventory") && m.redone < 0.05)
    _ = m.texts(screen(1400, 900, 0, b.map { Word(s: $0.s, x: $0.x, y: $0.y, size: 20, ink: 0.9) })); t("整张都变了就整张重认", m.redone == 1); _ = m.texts(screen(700, 450, 1, [])); t("换了大小就整张重认", m.redone == 1)
    // 动手前再认一遍：字没变给出位置，背景变了不要紧；换了字、没了都不点
    let px = CGSize(width: 900, height: 300), old = page(1, 0.1, 20); if let p = Read.texts(old).first(where: { $0.text == "支付" }) { let r = Read.patch(p, px); func ok(_ i: CGImage) -> Bool { Read.still(p, i.cropping(to: r)!, r) }
      func swap(_ s: String, _ dx: CGFloat = 0, _ bg: CGFloat = 1) -> CGImage { screen(900, 300, bg, words.enumerated().map { Word(s: $0 == 5 ? s : $1, x: 30 + CGFloat($0 % 5) * 172 + ($0 == 5 ? dx : 0), y: 40 + CGFloat($0 / 5) * 120, size: 20, ink: 0.1) }) }
      t("字没变就点它", ok(old)); t("背景变了字没变，照点", ok(swap("支付", 0, 0.8))); t("字换了不点", !ok(swap("取消"))); t("字没了不点", !ok(swap(""))); t("字挪走了不点", !ok(swap("支付", 60)))
      t("一点上写着什么 \(Read.under(CGPoint(x: p.box.midX, y: p.box.midY), old))", Read.under(CGPoint(x: p.box.midX, y: p.box.midY), old).contains("支付") && Read.under(CGPoint(x: 880, y: 280), old).isEmpty)
      // 画布上写着“支付”也要问；其他读法里有危险字也要问
      func gate(_ l: String) -> Verdict { Safety.press(Target(app: "com.example.game", label: l)) }; t("画布上的支付要问", gate(p.words) == .ask("点一个读不出名字的地方，Claude 说它是「\(Safety.say(p.words))」", waive: false))
      let odd = Read.Text(text: "支村", box: p.box, sure: 0.3, others: ["支付"]); if case .ask(_, false) = gate(odd.words) {} else { t("拿不准的字，另一种读法危险也要问", false) } } else { t("认不出支付", false) }
    // 要不要认字
    let f = CGRect(x: 100, y: 100, width: 700, height: 450); func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: 100 + x / 2, y: 100 + y / 2, width: w / 2, height: h / 2) }
    let pic = screen(1400, 900, 1, base), all = base.map { Read.Spot(role: "Button", name: $0.s, value: "", box: rect($0.x, $0.y, 140, 30)) }, lights = (0..<3).map { Read.Spot(role: "Button", name: $0 == 2 ? "缩放" : "", value: "", box: CGRect(x: 107 + CGFloat($0) * 20, y: 106, width: 14, height: 16)) }
    t("元素齐全不认字", !Read.sparse(all + lights, pic, f)); t("只有红黄绿三个按钮要认字", Read.sparse(lights, pic, f)); t("一个元素都没有要认字", Read.sparse([], pic, f)); t("少了两个不认字 \(Read.bare(Array(all.dropLast(2)), pic, f))", !Read.sparse(Array(all.dropLast(2)), pic, f)); t("大半没盖住要认字", Read.sparse(Array(all.prefix(3)), pic, f))
    t("一张图片铺满窗口等于没说", Read.sparse([Read.Spot(role: "Image", name: "canvas", value: "", box: f)], pic, f)); t("一大块能读的正文不认字", !Read.sparse([Read.Spot(role: "TextArea", name: "", value: "正文", box: f)], pic, f)); t("空白窗口不认字", !Read.sparse(lights, screen(1400, 900, 1, []), f))
    // 光标在闪不算变，换一个字、按钮变灰都算变
    for k: CGFloat in [1, 1.45, 2] { func tile(_ s: String, _ ink: CGFloat, _ bar: CGFloat = 0) -> CGImage { screen(Int(56 * k), Int(28 * k), 1, [Word(s: s, x: 6 * k, y: 6 * k, size: 13 * k, ink: ink)]) { if bar > 0 { NSColor.systemBlue.setFill(); CGRect(x: (bar * k).rounded(), y: (6 * k).rounded(), width: (2 * k).rounded(), height: (16 * k).rounded()).fill() } } }
      let a = tile("¥10", 0.1); t("光标在闪不算变 x\(k)", !Eye.changed(a, tile("¥10", 0.1, 34)) && !Eye.changed(tile("¥10", 0.1, 34), a)); t("换一个字算变 x\(k) \(Eye.differ(a, tile("¥19", 0.1)))", Eye.changed(a, tile("¥19", 0.1)) && Eye.changed(tile("第3关", 0.1), tile("第8关", 0.1)))
      t("变灰算变 x\(k)", Eye.changed(a, tile("¥10", 0.7))); t("打了字又有光标算变 x\(k)", Eye.changed(a, tile("¥19", 0.1, 38))) }
    // 清单和编号
    let one = Read.Text(text: "买\n入", box: CGRect(x: 10, y: 20, width: 40, height: 20), sure: 0.3, others: []); t("清单写法 \(Read.list([one]))", Read.list([one]) == "t0: Text \"买⏎入\" at 30,30 (unsure)")
    for (v, want) in [("t12", 12), ("t0", 0), ("12", nil), ("t", nil), ("t-1", nil), ("t1.5", nil), ("T3", nil), ("t99999", nil), ("t٣", nil)] as [(String, Int?)] { t("编号 \(v)", Read.id(v) == want) }; t("元素编号不当成字的编号", Read.id(12) == nil && Read.id(nil) == nil)
    t("元素里已有的字不重复列", Read.fresh([Read.Text(text: words[0], box: CGRect(x: base[0].x, y: base[0].y, width: 80, height: 24), sure: 1, others: []), one], all, CGSize(width: 1400, height: 900), f) == [one])
  }
}

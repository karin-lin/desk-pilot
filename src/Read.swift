// 读：本机认画面上的字（Vision，离线、免费）。游戏、自绘界面、远程桌面几乎不给辅助功能元素，用这份“看得见的字”补上，编号 t0、t1…
// 整张窗口图认一遍要 0.2 到 0.5 秒，所以只在元素清单太稀时才跑，而且之后只重认变了的那几块。
import AppKit
import ApplicationServices
import Vision

enum Read {
  // box 是那张截图里的像素，左上角为原点。others 是识别器的其他读法，只交给安全闸：把“支付”认成别的字时，还有机会被拦下来问
  struct Text: Equatable { let text: String, box: CGRect, sure: Double, others: [String]
    var words: String { ([text] + others).joined(separator: " / ") }
    func moved(_ dx: CGFloat, _ dy: CGFloat) -> Text { Text(text: text, box: box.offsetBy(dx: dx, dy: dy), sure: sure, others: others) } }

  // 只能用精确档：快速档 30 毫秒，但完全不认中文和日文。语言要自动判断：写死语言表的话只有排第一的认得准（中文在前漏假名，日文在前把“登录”认成“登景”）
  static func texts(_ i: CGImage) -> [Text] { let r = VNRecognizeTextRequest(); r.recognitionLevel = .accurate; r.recognitionLanguages = ["zh-Hans", "ja-JP", "en-US"]; r.automaticallyDetectsLanguage = true; r.usesLanguageCorrection = false // 纠错会把按钮上的缩写和编号改成“像话”的词
    guard (try? VNImageRequestHandler(cgImage: i).perform([r])) != nil else { return [] }; let w = CGFloat(i.width), h = CGFloat(i.height)
    let all = (r.results ?? []).compactMap { o -> Text? in let c = o.topCandidates(3), b = o.boundingBox; guard let f = c.first, f.string.contains(where: { $0.isLetter || $0.isNumber }) else { return nil } // 图标常被认成一两个符号，不列
      return Text(text: latin(f.string), box: CGRect(x: b.minX * w, y: (1 - b.maxY) * h, width: b.width * w, height: b.height * h), sure: Double(f.confidence), others: c.dropFirst().map { latin($0.string) }) }
    return inOrder(all) }
  // 自动判断语言偶尔会把 Type 认成长得一样的俄文字母（12-22 测试窗口里真出过），换回来，不然安全闸认不出危险词
  private static let twins = Dictionary(uniqueKeysWithValues: zip("АВЕКМНОРСТУХІЅЈаеорсухіѕјкт", "ABEKMHOPCTYXISJaeopcyxisjkt"))
  static func latin(_ s: String) -> String { String(s.map { twins[$0] ?? $0 }) }
  // 从上到下、从左到右，和人看的顺序一样
  private static func inOrder(_ t: [Text]) -> [Text] { t.sorted { let a = Int($0.box.midY / 12), b = Int($1.box.midY / 12); return a != b ? a < b : $0.box.minX < $1.box.minX } }

  // —— 上一张认过的图：没变的地方直接用旧结果 ——
  final class Memo { private let q = DispatchQueue(label: "read", qos: .userInitiated); private var raw: [UInt8] = [], size = CGSize.zero, list: [Text] = []
    private(set) var redone = 0.0 // 这次重认了多大一份画面，0 是全用旧的，1 是整张重认
    // 认字会占住线程，放到自己的队列里，别堵着别的事
    func look(_ i: CGImage) async -> [Text] { await withCheckedContinuation { c in q.async { c.resume(returning: self.texts(i)) } } }
    func forget() { q.sync { raw = []; list = [] } }
    func texts(_ i: CGImage) -> [Text] { let z = CGSize(width: i.width, height: i.height), now = Read.bytes(i), old = raw, whole = CGRect(origin: .zero, size: z); defer { raw = now; size = z }
      func all() -> [Text] { redone = 1; list = Read.texts(i); return list }
      if old.isEmpty || size != z { return all() }
      let hit = Read.diff(old, now, i.width, i.height); if hit.isEmpty { redone = 0; return list }
      // 碰到的旧字连整行一起重认：只认半截会认错。连到一起的并成一块
      var areas = hit; while true { var n: [CGRect] = []
        for a in areas { var r = list.filter { $0.box.intersects(a) }.reduce(a) { $0.union($1.box) }; while let k = n.firstIndex(where: { $0.intersects(r) }) { r = r.union(n.remove(at: k)) }; n.append(r) }
        if n == areas { break }; areas = n }
      // 块太小识别器会什么都认不出来，四周多留一点
      let cuts = areas.map { $0.insetBy(dx: -max(12, (200 - $0.width) / 2), dy: -max(12, (72 - $0.height) / 2)).intersection(whole).integral }, share = cuts.reduce(0) { $0 + $1.width * $1.height } / (z.width * z.height)
      if share > 0.4 || cuts.count > 5 { return all() }
      var keep = list.filter { t in !areas.contains { $0.intersects(t.box) } }; redone = Double(share)
      for c in cuts { guard let p = i.cropping(to: c) else { continue }
        for t in Read.texts(p).map({ $0.moved(c.minX, c.minY) }) where !keep.contains(where: { Read.over($0.box, t.box) }) { keep.append(t) } } // 边上带进来的半截旧字不要
      list = Read.inOrder(keep); return list } }
  private static func over(_ a: CGRect, _ b: CGRect) -> Bool { let x = a.intersection(b); return !x.isNull && x.width * x.height > 0.3 * min(a.width * a.height, b.width * b.height) }
  static func bytes(_ i: CGImage) -> [UInt8] { let w = i.width, h = i.height; var b = [UInt8](repeating: 0, count: w * h * 4)
    b.withUnsafeMutableBytes { CGContext(data: $0.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h)) }; return b }
  // 哪几块不一样。直接比原始像素：不动的窗口连着截，每个字节都一样，差一点就是真的变了
  static func diff(_ a: [UInt8], _ b: [UInt8], _ w: Int, _ h: Int) -> [CGRect] { let side = 24, cols = (w + side - 1) / side, rows = (h + side - 1) / side; var on = [Bool](repeating: false, count: cols * rows)
    a.withUnsafeBytes { p in b.withUnsafeBytes { q in for y in 0..<h { let o = y * w * 4; if memcmp(p.baseAddress! + o, q.baseAddress! + o, w * 4) == 0 { continue }
      for c in 0..<cols where !on[y / side * cols + c] { let x = c * side * 4; if memcmp(p.baseAddress! + o + x, q.baseAddress! + o + x, min(side, w - c * side) * 4) != 0 { on[y / side * cols + c] = true } } } } }
    var out: [CGRect] = []; for s in on.indices where on[s] { var todo = [s], l = cols, t = rows, r = 0, d = 0; on[s] = false // 挨着的格子归成一块
      while let k = todo.popLast() { let x = k % cols, y = k / cols; l = min(l, x); r = max(r, x); t = min(t, y); d = max(d, y)
        for (u, v) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] where u >= 0 && v >= 0 && u < cols && v < rows && on[v * cols + u] { on[v * cols + u] = false; todo.append(v * cols + u) } }
      out.append(CGRect(x: l * side, y: t * side, width: (r - l + 1) * side, height: (d - t + 1) * side).intersection(CGRect(x: 0, y: 0, width: w, height: h))) }
    return out }

  // —— 要不要认字 ——
  struct Spot { let role: String, name: String, value: String, box: CGRect } // box：桌面上的位置（点）
  // 画面上有内容的地方，有多大一份没有元素盖着。空白不算：网页留白多，按窗口面积算会天天误报
  static func bare(_ s: [Spot], _ i: CGImage, _ f: CGRect) -> Double { let gx = 56, gy = 36, k = 5, w = gx * k, h = gy * k; var g = [UInt8](repeating: 0, count: w * h); guard f.width > 0, f.height > 0 else { return 0 }
    let c = CGContext(data: &g, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0); c?.interpolationQuality = .medium; c?.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
    // 没名字没内容的元素、铺满大半个窗口的图片，都等于没告诉模型那里有什么
    let boxes = s.filter { !($0.name.isEmpty && $0.value.isEmpty) && !($0.role.hasPrefix("Image") && $0.box.width * $0.box.height > 0.1 * f.width * f.height) }.map { $0.box.insetBy(dx: -3, dy: -3) }; var busy = 0, open = 0
    for y in 1..<gy { for x in 0..<gx { var lo = 255, hi = 0; for j in 0..<k { for u in 0..<k { let v = Int(g[(y * k + j) * w + x * k + u]); lo = min(lo, v); hi = max(hi, v) } }; if hi - lo < 20 { continue }; busy += 1 // 最上面一行是标题栏，不算
      let p = CGPoint(x: f.minX + (CGFloat(x) + 0.5) * f.width / CGFloat(gx), y: f.minY + (CGFloat(y) + 0.5) * f.height / CGFloat(gy)); if !boxes.contains(where: { $0.contains(p) }) { open += 1 } } }
    return busy < 6 ? 0 : Double(open) / Double(busy) }
  // 能点的（有名字的）不到 3 个，漏一点就要补；够 3 个的，要大半没盖住才补
  static func sparse(_ s: [Spot], _ i: CGImage, _ f: CGRect) -> Bool { let light = CGRect(x: f.minX, y: f.minY, width: 90, height: 30) // 左上角红黄绿三个按钮谁都有，不算数
    let n = s.filter { x in !x.name.isEmpty && !["StaticText", "Image", "Heading"].contains(where: x.role.hasPrefix) && !light.contains(x.box) }.count; return bare(s, i, f) > (n < 3 ? 0.15 : 0.5) }

  // —— 给模型看的清单 ——
  // 写法跟元素清单一样，编号带 t，不会和元素编号弄混。坐标默认是那张图的像素（小窗用千分比，传 kx ky 换算），同样的字有好几处时靠它分
  static func list(_ ts: [Text], _ kx: CGFloat = 1, _ ky: CGFloat = 1) -> String { ts.prefix(200).enumerated().map { "t\($0): Text \(Hand.q($1.text, 90)) at \(Int($1.box.midX * kx)),\(Int($1.box.midY * ky))" + ($1.sure < 0.4 ? " (unsure)" : "") }.joined(separator: "\n") + (ts.count > 200 ? "\n(字太多，后面的没列出来)" : "") }
  static func id(_ v: Any?) -> Int? { guard let s = v as? String, s.hasPrefix("t"), (2...5).contains(s.count), s.dropFirst().allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }; return Int(s.dropFirst()) }
  // 元素清单里已经有的字不重复列
  static func fresh(_ ts: [Text], _ s: [Spot], _ px: CGSize, _ f: CGRect) -> [Text] { let k = px.width / max(1, f.width), have = s.map { (CGRect(x: ($0.box.minX - f.minX) * k, y: ($0.box.minY - f.minY) * k, width: $0.box.width * k, height: $0.box.height * k).insetBy(dx: -4, dy: -4), Safety.tight($0.name + " " + $0.value)) }
    return ts.filter { t in let w = Safety.tight(t.text); return !have.contains { $0.0.contains(CGPoint(x: t.box.midX, y: t.box.midY)) && $0.1.contains(w) } } }

  // —— 动手前 ——
  // 要重新截的那一小块（图片像素，整像素）
  static func patch(_ t: Text, _ px: CGSize) -> CGRect { t.box.insetBy(dx: -max(16, (200 - t.box.width) / 2), dy: -max(16, (72 - t.box.height) / 2)).integral.intersection(CGRect(origin: .zero, size: px)) }
  // 字还是那几个字，而且还盖着原来要点的那个点，才算没变。背景在动没关系，字换了、没了、挪走了都按画面变了处理
  static func still(_ t: Text, _ now: CGImage, _ area: CGRect) -> Bool { let k = Safety.tight(t.text), sx = area.width / CGFloat(now.width), sy = area.height / CGFloat(now.height), p = CGPoint(x: t.box.midX, y: t.box.midY); if k.isEmpty { return false }
    return texts(now).contains { let b = $0.box; return Safety.tight($0.text) == k && CGRect(x: area.minX + b.minX * sx, y: area.minY + b.minY * sy, width: b.width * sx, height: b.height * sy).contains(p) } }
  // 按坐标点的时候，那一点上画着什么字。模型说“确定”，画面上写的是“支付”，就得按“支付”来问
  static func under(_ p: CGPoint, _ i: CGImage) -> String { let r = CGRect(x: p.x - 150, y: p.y - 40, width: 300, height: 80).integral.intersection(CGRect(x: 0, y: 0, width: i.width, height: i.height)); guard !r.isNull, let c = i.cropping(to: r) else { return "" }
    return texts(c).filter { $0.box.offsetBy(dx: r.minX, dy: r.minY).insetBy(dx: -10, dy: -10).contains(p) }.map(\.words).joined(separator: " / ") }
}

extension Hand {
  // 元素各在哪儿。限 25 毫秒：元素多到这点时间量不完，清单就不算稀，返回空
  func spots() -> [Read.Spot]? { let end = mono() + 25; var o: [Read.Spot] = []; let k = ["AXPosition", "AXSize"] as CFArray
    for n in nodes { if mono() > end { return nil }; var a: CFArray?; var p = CGPoint.zero, z = CGSize.zero
      guard AXUIElementCopyMultipleAttributeValues(n.el, k, AXCopyMultipleAttributeOptions(), &a) == .success, let v = a as? [AnyObject], v.count == 2, CFGetTypeID(v[0]) == AXValueGetTypeID(), CFGetTypeID(v[1]) == AXValueGetTypeID(), AXValueGetValue(v[0] as! AXValue, .cgPoint, &p), AXValueGetValue(v[1] as! AXValue, .cgSize, &z) else { continue }
      o.append(Read.Spot(role: n.role, name: n.name, value: n.value, box: CGRect(origin: p, size: z))) }
    return o }
}

// 眼：只截目标 App 的那一个窗口，别的窗口不会进画面。
// 颜色一律按 sRGB 出图：不写明的话跟着显示器走，窗口换块屏或显示器换个颜色设置，同一个红会变样，前后两张就对不上（12-22 实测）
import AppKit
import ScreenCaptureKit

enum Eye {
  // 只把系统异步请求交给后台。已过期的结果不再回写 Hand、缓存或模型消息。
  static func bounded<T>(until deadline: Double, stopped: @escaping () -> Bool,
                         revised: @escaping () -> Bool, _ work: @escaping () async throws -> T) async throws -> T {
    func check() throws {
      try Task.checkCancellation()
      if stopped() { throw CancellationError() }
      if revised() { throw Fail("要求有变，放弃旧画面", "owner_busy") }
      if mono() >= deadline { throw Fail("截图服务超时，请重新观察窗口", "no_reply") }
    }
    try check()
    do {
      let result = try await within(deadline - mono(), "截图服务", stopped: { stopped() || revised() }, work)
      try check()
      return result
    } catch {
      try check()
      if let e = error as? Err { throw Fail(e.msg, e.code) }
      throw error
    }
  }

  // 整个窗口的图，和它在桌面上的位置（点）
  static func window(_ h: Hand, maxSide: CGFloat = 1400, expectedWindow: CGWindowID? = nil) async throws -> (img: CGImage, frame: CGRect) {
    #if TESTING
    if let s = Hand.desk?.shot, let f = h.frame { guard let i = paint(s(), h.veil(), f) else { throw Fail("画面没遮好，没有交出去", "no_window") }; return (i, f) }
    #endif
    guard Perm.screen else { throw Fail("还没有“屏幕录制”权限，看不了图", "no_screen_permission") }
    let deadline = mono() + 6000, stopped = h.stopped, revised = h.captureInvalidation()
    var was: [Int] = []; for turn in 0..<3 { guard let w = h.window, let f = axFrame(w) else { throw Fail("没有可以看的窗口", "no_window") }
    let title = axStr(w, "AXTitle"), c = try await bounded(until: deadline, stopped: stopped, revised: revised) {
      try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
    }
    let mine = c.windows.filter { $0.owningApplication?.processID == h.pid }, k: Int? // 认窗口和给 Claude Code 截图用同一套：叠着的浏览器窗口分不清就不截
    do { k = try Controller.which(mine.map { ($0.frame, $0.title ?? "", $0.isOnScreen) }, f, title, web: Safety.isBrowser(h.bundleID)) } catch let e as Err { throw Fail(e.msg, e.code) }
    guard let k else { throw Fail("截不到这个窗口", "no_window") }; let sw = mine[k]
    if let expectedWindow, expectedWindow != sw.windowID { throw Fail("观察窗口已切换", "stale_frame") }
    let r = Controller.placed((Int(sw.windowID), sw.frame), Hand.onscreen().map { ($0.num, $0.r) }), d = Controller.astray(sw.frame, r) // 范围照窗口清单写，截图服务报的会慢一拍（见 Controller.capture）
    if turn < 2, !d.isEmpty, d != was { was = d; try await Task.sleep(nanoseconds: 100_000_000); if h.stopped() { throw CancellationError() }; continue } // 两边对不上，多半是刚弹出来还在动：等一下再截，最多两回；连着两回差得一样就不等了
    let f2 = SCContentFilter(desktopIndependentWindow: sw), cfg = plan(r.size, scale: Double(f2.pointPixelScale), maxSide: Double(maxSide)); cfg.ignoreShadowsSingleWindow = true; if Safety.isBrowser(h.bundleID) { cfg.includeChildWindows = false } // 系统默认连弹出来的子窗口一起截，候选列表就是
    let veil = h.veil(), raw = try await bounded(until: deadline, stopped: stopped, revised: revised) {
      try await SCScreenshotManager.captureImage(contentFilter: f2, configuration: cfg)
    }
    guard let selected = h.window, CFEqual(w, selected), axFrame(selected) == f else {
      throw Fail("截图时窗口已经切换或移动，需要重新观察", "stale_frame")
    }
    guard let image = paint(raw, veil + h.veil(), r) else { throw Fail("画面没遮好，没有交出去", "no_window") } // 截之前、截完各量一次
    return (image, r) }; throw Fail("截不到这个窗口", "no_window") }
  // 把几块（桌面的点）涂成一片灰。frame：这张图在桌面上的位置。画不出来就交空的，绝不把没涂的交出去
  static func paint(_ i: CGImage?, _ rs: [CGRect], _ frame: CGRect) -> CGImage? { guard let i else { return nil }; let hit = rs.filter { $0.intersects(frame) }; if hit.isEmpty { return i }; guard frame.width > 0, frame.height > 0 else { return nil }
    guard let c = CGContext(data: nil, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height)); c.setFillColor(CGColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 1)); let kx = CGFloat(i.width) / frame.width, ky = CGFloat(i.height) / frame.height
    for r in hit { let b = CGRect(x: (r.minX - frame.minX) * kx, y: (r.minY - frame.minY) * ky, width: r.width * kx, height: r.height * ky).integral; c.fill(CGRect(x: b.minX, y: CGFloat(i.height) - b.maxY, width: b.width, height: b.height)) }; return c.makeImage() }
  // 截图开哪些开关、要多大的图，只有这一处说了算。画面必须正好铺满整张图，坐标才换得回去：系统默认只缩小不放大（SCStream.h 的 scalesToFit），1 倍屏上要一张两倍大的图，画面就只占左上角一块，换算会错一倍。
  // 大小压到模型不会再缩的范围里，它看到的像素就是我们换算用的像素
  @discardableResult static func plan(_ s: CGSize, scale: Double, maxSide: Double, _ c: SCStreamConfiguration = .init()) -> SCStreamConfiguration { let z = Controller.fit(s, scale: scale, maxSide: maxSide); c.width = z.0; c.height = z.1; c.scalesToFit = true; c.preservesAspectRatio = false; c.showsCursor = false; c.colorSpaceName = CGColorSpace.sRGB; return c }
  static func jpeg(_ i: CGImage, _ q: Double = 0.75) -> Data { NSBitmapImageRep(cgImage: i).representation(using: .jpeg, properties: [.compressionFactor: q]) ?? Data() }

  // ———— 两张图一不一样 ————
  private static func pixels(_ i: CGImage, _ w: Int, _ h: Int) -> [UInt8] { var b = [UInt8](repeating: 0, count: w * h * 4); let c = CGContext(data: &b, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue); c?.interpolationQuality = .medium; c?.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h)); return b }
  // 整个窗口：分成 48×48 格取变化最大的一格，小地方变了也看得出来。带颜色：绿的买变成红的卖，亮度几乎一样。只有一两格轻微变化多半是输入光标在闪，不算；光标跨在几格中间时，再按原始像素看是不是一根竖条
  static func delta(_ a: CGImage, _ b: CGImage) -> Double { if a.width != b.width || a.height != b.height { return 255 }; let z = cells(a, b, 48, 48), top = z.max() ?? 0, on = z.indices.filter { z[$0] > 6 }; if on.count < 3 && top <= 45 { return 0 }; if on.count > 12 { return top }
    let w = CGFloat(a.width) / 48, h = CGFloat(a.height) / 48, r = on.reduce(CGRect.null) { $0.union(CGRect(x: CGFloat($1 % 48) * w, y: CGFloat($1 / 48) * h, width: w, height: h)) }.insetBy(dx: -w, dy: -h).integral.intersection(CGRect(x: 0, y: 0, width: a.width, height: a.height))
    if let x = a.cropping(to: r), let y = b.cropping(to: r), caret(x, y, 2) { return 0 }; return top }
  // 整个窗口有多大一片变了：0 到 1
  static func spread(_ a: CGImage, _ b: CGImage) -> Double { if a.width != b.width || a.height != b.height { return 1 }; let z = cells(a, b, 48, 48); return Double(z.filter { $0 > 6 }.count) / Double(z.count) }
  // 是不是换了一个样子：和模型看到的比，一多半都变了，而且新样子自己是停住的。视频、动画在播时每一张都不一样，不算换页
  static func turned(_ was: CGImage, _ now: CGImage, _ again: CGImage) -> Bool { spread(was, now) > 0.5 && spread(now, again) < 0.15 }
  // 一小块：要点的那个按钮。mean 是平均差，share 是明显变了的格子占多少
  static func differ(_ a: CGImage, _ b: CGImage) -> (mean: Double, share: Double) { let z = cells(a, b, 28, 14); return (z.reduce(0, +) / Double(z.count), Double(z.filter { $0 > 40 }.count) / Double(z.count)) }
  // 12-22 用真截图校准：同样截法截两次一个字节都不差；只换一个字最小 mean 0.52；光标一闪却有 mean 4.4 到 8.2，比换字还大，只能靠形状排除。
  // 前提是两张图截法一样（同样范围、同样大小）：一张整窗里裁、一张单截小块，缩放不是整数倍时没变也会差到 mean 13.8
  // k：一个点合几个像素，不写就当这一小块宽 56 点
  static func changed(_ a: CGImage, _ b: CGImage, _ k: CGFloat? = nil) -> Bool { let d = differ(a, b); return (d.mean > 0.3 || d.share > 0.002) && !caret(a, b, k ?? CGFloat(a.width) / 56) }
  // 只是输入光标在闪：变了的像素正好填满一根细竖条，宽不过 3 点、高过 9 点。k 是一个点合几个像素
  static func caret(_ a: CGImage, _ b: CGImage, _ k: CGFloat) -> Bool { let w = a.width, h = a.height; guard w == b.width, h == b.height else { return false }; let x = pixels(a, w, h), y = pixels(b, w, h); var l = w, r = -1, t = h, d = -1, n = 0
    for j in 0..<h { for i in 0..<w { let o = (j * w + i) * 4; if max(abs(Int(x[o]) - Int(y[o])), abs(Int(x[o + 1]) - Int(y[o + 1])), abs(Int(x[o + 2]) - Int(y[o + 2]))) > 24 { l = min(l, i); r = max(r, i); t = min(t, j); d = max(d, j); n += 1 } } }
    let u = r - l + 1, v = d - t + 1; return n > 0 && CGFloat(u) <= 3 * k + 1 && CGFloat(v) >= 9 * min(1, k) && Double(n) >= 0.85 * Double(u * v) }
  private static func cells(_ a: CGImage, _ b: CGImage, _ w: Int, _ h: Int) -> [Double] { let x = pixels(a, w, h), y = pixels(b, w, h); var o = [Double](repeating: 0, count: w * h)
    for i in 0..<(w * h) { var top = 0; for c in 0..<3 { let d = Int(x[i * 4 + c]) - Int(y[i * 4 + c]); top = max(top, abs(d)) }; o[i] = Double(top) }; return o }
  // 点之前：那一点周围 56×28 点的画面，和模型当时看到的还一样吗。对齐到整像素再比，不然错开半个像素也会不一样
  static func same(_ p: CGPoint, _ old: CGImage, _ new: CGImage, _ frame: CGRect) -> Bool { guard old.width == new.width, old.height == new.height, frame.width > 0 else { return false }; let k = CGFloat(old.width) / frame.width
    let r = CGRect(x: (p.x - frame.minX - 28) * k, y: (p.y - frame.minY - 14) * k, width: 56 * k, height: 28 * k).integral.intersection(CGRect(x: 0, y: 0, width: old.width, height: old.height)); guard !r.isEmpty, let a = old.cropping(to: r), let b = new.cropping(to: r) else { return false }; return !changed(a, b) }
}

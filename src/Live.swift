// 连续看：本机开着目标窗口的画面流（最多每秒 12 帧），只留最近 15 秒，只在内存里，不落盘。
// 模型接口收不了视频，所以由本机盯着，再用“时间线 + 几张中间画面”告诉模型发生过什么，一闪而过的提示也不会漏。
import AppKit
import CoreMedia
import ScreenCaptureKit

// 只认第一次：回话、超时、喊停谁先到算谁的，后到的不理（同一个等待回两次会直接崩）
final class Once { private let l = NSLock(); private var gone = false; func first() -> Bool { l.withLock { if gone { return false }; gone = true; return true } }; var done: Bool { l.withLock { gone } } }
// 系统的截图服务、打开 App 偶尔会一直不回话：最多等这么久，喊停也立刻不等了，后到的结果扔掉
func within<T>(_ ms: Double, _ what: String, stopped: @escaping () -> Bool = { false }, _ f: @escaping () async throws -> T) async throws -> T {
  try await withCheckedThrowingContinuation { k in let o = Once()
    Task.detached { do { let v = try await f(); if o.first() { k.resume(returning: v) } } catch { if o.first() { k.resume(throwing: error) } } }
    Task.detached { let end = mono() + ms; while !o.done { if stopped() { if o.first() { k.resume(throwing: CancellationError()) }; return }
      if mono() > end { if o.first() { k.resume(throwing: Err("no_reply", "\(what)一直没回话，这次没做，过一会儿再试")) }; return }; try? await Task.sleep(nanoseconds: 20_000_000) } } } }

protocol Feed: AnyObject { func startCapture() async throws; func stopCapture() async throws }
extension SCStream: Feed {}

final class Live: NSObject, SCStreamOutput, SCStreamDelegate {
  struct Change { let t: Double; let boxes: [CGRect] }             // 流画面里的像素
  struct Scene { let from: Double; var to: Double; let img: CGImage } // 一种停住过的样子
  static let keep = 15_000.0, maxScenes = 24
  private let q = DispatchQueue(label: "live"), lock = NSLock()
  let events = ChangeSignal()
  private var stream: Feed?, owner: pid_t = 0, win: CGWindowID = 0, size = CGSize.zero, last: CGImage?, raw: [UInt8] = [], changes: [Change] = [], scenes: [Scene] = [], used = 0.0, seen = 0, shown = 0.0 /* 最近一张画面是什么时候的。没变化的时候系统也会来报一声 */
  var running: Bool { lock.withLock { stream != nil } }
  var frames: Int { lock.withLock { seen } }
  var beat: Double { lock.withLock { stream == nil ? 0 : shown } }

  // AX、窗口清单和截屏服务各自取整。允许 1pt 误差，进程和窗口号仍须精确一致。
  static func near(_ a: CGRect, _ b: CGRect) -> Bool {
    !a.isEmpty && !b.isEmpty && abs(a.minX - b.minX) <= 1 && abs(a.minY - b.minY) <= 1 &&
      abs(a.width - b.width) <= 1 && abs(a.height - b.height) <= 1
  }
  typealias Candidate = (pid: pid_t, id: CGWindowID, frame: CGRect, title: String)
  static func target(_ list: [Candidate], pid: pid_t, box: CGRect, title: String) -> CGWindowID? {
    let same = list.filter { $0.pid == pid && $0.id != 0 && near($0.frame, box) }
    if same.count == 1 { return same[0].id }
    // 重叠窗口只能靠唯一标题区分。绝不按清单顺序猜。
    guard !title.isEmpty else { return nil }
    let named = same.filter { $0.title == title }
    return named.count == 1 ? named[0].id : nil
  }
  func touch(pid: pid_t, window: CGWindowID, size z: CGSize) -> Bool {
    lock.withLock {
      guard stream != nil, owner == pid, win == window, size == z else { return false }
      used = mono(); return true
    }
  }
  // timeline 按整张缓冲区换算坐标。1× 屏上的小窗口不能按 2× 留空白边；
  // 跨屏或宽高取整后也要铺满，和 Eye.plan 的单窗截图一致。
  static func plan(_ z: CGSize, scale: CGFloat) -> SCStreamConfiguration {
    let c = SCStreamConfiguration(), k = min(scale > 0 ? scale : 1, 2, 1000 / max(z.width, z.height))
    c.width = max(2, Int((z.width * k).rounded()))
    c.height = max(2, Int((z.height * k).rounded()))
    c.scalesToFit = true
    c.preservesAspectRatio = false
    c.minimumFrameInterval = CMTime(value: 1, timescale: 12); c.queueDepth = 3; c.showsCursor = false; c.colorSpaceName = CGColorSpace.sRGB; c.ignoreShadowsSingleWindow = true; c.pixelFormat = kCVPixelFormatType_32BGRA
    return c
  }
  // 同一个窗口已经在看就接着用；换了窗口或大小就重开
  func start(_ w: SCWindow) async throws {
    guard let pid = w.owningApplication?.processID else { throw Err("no_window", "认不出窗口所属应用") }
    let z = w.frame.size
    if touch(pid: pid, window: w.windowID, size: z) { return }
    let filter = SCContentFilter(desktopIndependentWindow: w)
    let c = Self.plan(z, scale: CGFloat(filter.pointPixelScale))
    let s = SCStream(filter: filter, configuration: c, delegate: self); try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: q); try await run(s, win: w.windowID, size: z, pid: pid) }
  // 先登记再开。以前是开好了才登记：正在开的时候喊停，停的那一下什么也没看见，录屏随后照样开着
  func run(_ s: Feed, win w: CGWindowID, size z: CGSize, pid: pid_t = 0) async throws {
    stop(); lock.withLock { stream = s; owner = pid; win = w; size = z; seen = 0; shown = 0; used = mono() }
    do { try await within(4000, "录屏服务") { try await s.startCapture(); if !self.owns(s) { try? await s.stopCapture(); throw CancellationError() } } } catch { over(s); throw error }
    Task.detached { [weak self] in while let me = self, me.owns(s) { try? await Task.sleep(nanoseconds: 2_000_000_000); me.rest() } }
    let end = mono() + 400
    while true {
      let revision = events.revision
      guard lock.withLock({ last == nil && stream === s }) else { break }
      let remaining = end - mono()
      if remaining <= 0 { break }
      try await events.waitForChange(since: revision, timeoutMS: Int(ceil(remaining)))
    }
  }
  private func owns(_ s: AnyObject) -> Bool { lock.withLock { stream === s } }
  private func empty() -> Feed? { let x = stream; stream = nil; last = nil; changes = []; scenes = []; return x }
  func stop() { if let s = lock.withLock({ empty() }) { events.wake(); Task.detached { try? await s.stopCapture() } } } // 不等系统回话，免得它不回时后面的请求全卡住
  // 20 秒没人用就自己关，不一直开着录屏
  // 确认问答算一次主动使用。定时取图不续时，过期就不能复活。
  func confirmQuestion(window: CGWindowID, now: Double = mono()) -> Bool {
    lock.withLock {
      guard stream != nil, win == window, now >= used, now-used < 20_000 else { return false }
      used=now; return true
    }
  }
  private func rest() {
    let ended=lock.withLock { mono()-used >= 20_000 ? empty() : nil }
    if let ended { events.wake(); Task.detached { try? await ended.stopCapture() } }
  }
  // 窗口关了、权限被收回：留着的那些画面也一起扔掉，不占内存
  func over(_ s: AnyObject) {
    if lock.withLock({ stream === s && empty() != nil }) { events.wake() }
  }
  func stream(_ s: SCStream, didStopWithError e: Error) { over(s) }
  func stream(_ s: SCStream, didOutputSampleBuffer b: CMSampleBuffer, of t: SCStreamOutputType) { if t == .screen { receive(b, from: s) } }
  func receive(_ b: CMSampleBuffer, from s: AnyObject) {
    guard b.isValid, let a = (CMSampleBufferGetSampleAttachmentsArray(b, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first, let st = (a[.status] as? Int).flatMap(SCFrameStatus.init) else { return }
    let t = a[.displayTime] as? UInt64; if st == .idle { if let t { idle(Self.when(t), from: s) } /* 没写时刻的不算数：按现在记，会把路上那张新的当成旧的丢掉 */; return }; guard st == .complete, let px = b.imageBuffer else { return }; take(px, from: s, at: Self.when(t)) }
  // 系统给的是开机钟的刻度，换成我们的钟。没给、或者写着以后，就按现在算
  static func when(_ ticks: UInt64?) -> Double { let now = mono(), t = mach_absolute_time(); guard let ticks, ticks < t else { return now }; var b = mach_timebase_info_data_t(); mach_timebase_info(&b); return now - Double(t - ticks) * Double(b.numer) / Double(b.denom) / 1e6 }
  func idle(_ at: Double, from s: AnyObject) { lock.withLock { if stream === s, last != nil { shown = max(shown, at) } } }
  func take(_ px: CVPixelBuffer, from s: AnyObject, at: Double? = nil) {
    let at = at ?? mono(); defer { idle(at, from: s) } // 比完、收好了才算看过
    guard lock.withLock({ if stream !== s || at < shown { return false } /* 比看过的还旧：迟到的，不要 */; seen += 1; return true }) else { return } // 上一个窗口的尾巴帧不要，不然会混进下一个窗口的“一闪而过”里
    // 画面没变也会按时送帧：先逐行比原始像素，一模一样就丢掉，盯着不动的窗口几乎不耗电
    CVPixelBufferLockBaseAddress(px, .readOnly); defer { CVPixelBufferUnlockBaseAddress(px, .readOnly) }; guard let p = CVPixelBufferGetBaseAddress(px) else { return }
    let w = CVPixelBufferGetWidth(px), h = CVPixelBufferGetHeight(px), bpr = CVPixelBufferGetBytesPerRow(px), row = w * 4, fresh = raw.count != row * h; if fresh { raw = [UInt8](repeating: 0, count: row * h) }
    var bands: [(Int, Int)] = []; raw.withUnsafeMutableBytes { m in for y in 0..<h where memcmp(p + y * bpr, m.baseAddress! + y * row, row) != 0 { if let l = bands.last, y - l.1 <= 16 { bands[bands.count - 1].1 = y } else { bands.append((y, y)) }; memcpy(m.baseAddress! + y * row, p + y * bpr, row) } }
    let old = lock.withLock { last }; if bands.isEmpty, old != nil { return }
    guard let img = raw.withUnsafeMutableBytes({ CGContext(data: $0.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: row, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)?.makeImage() }) else { return }
    let now = mono()
    guard let old else {
      let opened = lock.withLock { () -> Bool in
        guard stream === s else { return false }
        last = img; scenes = [Scene(from: now, to: now, img: img)]; return true
      }
      if opened { events.wake() }
      return
    }
    let boxes = bands.flatMap { Self.parts(old, img, CGRect(x: 0, y: $0.0, width: w, height: $0.1 - $0.0 + 1)) }; guard !boxes.isEmpty else { return } // 重画了但看上去没变，或者只是输入光标在闪
    let changed = lock.withLock { () -> Bool in
      guard stream === s else { return false }
      last = img; changes.append(Change(t: now, boxes: boxes)); changes.removeAll { now - $0.t > Self.keep }
      // 上一种样子到此为止；停留不到 120 毫秒的是动画中间帧，不留
      if let l = scenes.last { scenes[scenes.count - 1].to = now; if now - l.from < 120, scenes.count > 1 { scenes.removeLast() } }
      scenes.append(Scene(from: now, to: now, img: img)); scenes.removeAll { $0.to > $0.from && now - $0.to > Self.keep }; if scenes.count > Self.maxScenes { scenes.removeFirst() }
      return true
    }
    if changed { events.wake() }
  }

  // 两张图在某一块里真正变了的几处。只忽略细长的输入光标，保留小圆点、状态灯和角标
  static func parts(_ a: CGImage, _ b: CGImage, _ area: CGRect? = nil) -> [CGRect] { let r = area ?? CGRect(x: 0, y: 0, width: b.width, height: b.height); guard a.width == b.width, a.height == b.height, let x = a.cropping(to: r), let y = b.cropping(to: r) else { return [r] }
    let w = min(400, Int(r.width)), h = min(200, Int(r.height)), sx = r.width / CGFloat(w), sy = r.height / CGFloat(h); func g(_ i: CGImage) -> [UInt8] { var v = [UInt8](repeating: 0, count: w * h); let c = CGContext(data: &v, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0); c?.interpolationQuality = .medium; c?.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h)); return v }
    let p = g(x), q = g(y); var out: [CGRect] = [], l = -1, e = -1, t = h, d = -1
    func flush() { if l >= 0 { let o = CGRect(x: r.minX + CGFloat(l) * sx, y: r.minY + CGFloat(t) * sy, width: CGFloat(e - l + 1) * sx, height: CGFloat(d - t + 1) * sy); if !(o.width <= 6 && o.height <= 70 && o.height >= max(8, 3 * o.width)) { out.append(o) } }; l = -1; t = h; d = -1 }
    for i in 0..<w { var u = h, v = -1; for j in 0..<h where abs(Int(p[j * w + i]) - Int(q[j * w + i])) > 18 { u = min(u, j); v = j }; if v < 0 { continue }; if l >= 0, CGFloat(i - e) * sx > 24 { flush() }; if l < 0 { l = i }; e = i; t = min(t, u); d = max(d, v) }
    flush(); return out }

  // —— 给控制器用 ——
  // 切窗、缩放、菜单撑大了最终画面时，不能把先前单窗流的变化套在新图上。
  func matches(pid: pid_t, windows: Set<Int>, box: CGRect, area: CGRect) -> Bool {
    lock.withLock {
      stream != nil && owner == pid && windows == [Int(win)] && Self.near(box, area)
        && Self.near(CGRect(origin: area.origin, size: size), area)
    }
  }
  var quietSince: Double? { lock.withLock { scenes.last?.from } }
  var lastChange: Double { lock.withLock { changes.last?.t ?? 0 } }
  // 从某一刻起的变化，挨得近的并成一段；坐标换成那张大图的像素
  func timeline(since t: Double, scaleTo px: CGSize) -> [[String: Any]] { let (c, z) = lock.withLock { (changes.filter { $0.t >= t }, last.map { CGSize(width: $0.width, height: $0.height) } ?? .zero) }; guard z.width > 0 else { return [] }
    var o: [(a: Double, b: Double, r: [CGRect])] = []; for x in c { if let l = o.last, x.t - l.b < 150 { var m = l.r; for b in x.boxes { if let k = m.firstIndex(where: { $0.insetBy(dx: -12, dy: -12).intersects(b) }) { m[k] = m[k].union(b) } else if m.count < 6 { m.append(b) } }; o[o.count - 1] = (l.a, x.t, m) } else { o.append((x.t, x.t, Array(x.boxes.prefix(6)))) } }
    let kx = px.width / z.width, ky = px.height / z.height
    return o.suffix(20).map { ["atMs": ($0.a - t).rounded(), "forMs": ($0.b - $0.a).rounded(), "areas": $0.r.map { [$0.minX * kx, $0.minY * ky, $0.width * kx, $0.height * ky].map { Int($0.rounded()) } }] } }
  // 中间出现过、最后又不见了的样子：和开头、结尾都不一样才算
  func passing(since t: Double, limit: Int) -> [(from: Double, to: Double, img: CGImage)] { let s = lock.withLock { scenes.filter { $0.to >= t || $0 .from >= t } }; guard s.count > 2, let a = s.first, let z = s.last else { return [] }
    func same(_ p: CGImage, _ q: CGImage) -> Bool { Self.parts(p, q).isEmpty }
    var o: [Scene] = []; for x in s.dropFirst().dropLast() where x.to - x.from >= 200 && !same(a.img, x.img) && !same(z.img, x.img) && !(o.last.map { same($0.img, x.img) } ?? false) { o.append(x) }
    return o.sorted { $0.to - $0.from > $1.to - $1.from }.prefix(limit).sorted { $0.from < $1.from }.map { ($0.from - t, $0.to - t, $0.img) } }
}

#if !WATCH_TEST
extension Live {
  // 以语音起点为基准，保留说话时看到的第一种状态及最近一个变化，
  // 与当前画面相同的跳过。首帧和中间帧都只能作为上下文。
  func history(from start: Double, before end: Double, current: CGImage?) -> [PastImage] {
    guard end >= start, end-start <= Self.keep, let current else { return [] }
    let pool = lock.withLock { scenes.filter {
      $0.from < end && $0.to > start && $0.to <= end && $0.to - $0.from >= 120
    } }
    var selected = [Scene]()
    for frame in pool where !Self.parts(frame.img, current).isEmpty {
      if let last = selected.last, Self.parts(last.img, frame.img).isEmpty { continue }
      if selected.count == 2 { selected.removeLast() }
      selected.append(frame)
    }
    return selected.map { PastImage(jpeg: Eye.jpeg($0.img, 0.53), ms: Int(max(0,$0.from-start))) }
  }
  func latestImage() -> CGImage? { lock.withLock { last } }
  // 喊停时马上要关了：挑出开口前半秒（人看见到喊出来要一会儿）和此刻的样子。只拿引用，不比对、不压缩，不耽误停手
  func glimpse(_ onset: Double, now: Double = mono()) -> [Scene] {
    var s = lock.withLock { scenes }; if let l = s.last { s[s.count - 1].to = max(now, l.to) }
    s = s.filter { $0.to > onset - 1000 && $0.from <= now && $0.to - $0.from >= 120 }
    guard let z = s.last else { return [] }
    let a = s.last { $0.from <= onset - 500 } ?? s[0]
    return a.img === z.img ? [z] : [a, z] }
}
#endif

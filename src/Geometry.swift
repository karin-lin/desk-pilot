// 坐标：图片像素 ↔ 全局坐标（主屏左上角为原点，单位是点）。截图像素绝不直接当点用。
import AppKit

struct Map: Equatable {
  let display: CGDirectDisplayID; let region: CGRect /* 全局点 */; let px: CGSize /* 图片像素 */
  func global(_ x: Double, _ y: Double) -> CGPoint? {
    guard x >= 0, y >= 0, x < px.width, y < px.height else { return nil }
    return CGPoint(x: region.minX + (x + 0.5) * region.width / px.width, y: region.minY + (y + 0.5) * region.height / px.height) }
  func pixel(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - region.minX) * px.width / region.width - 0.5, y: (p.y - region.minY) * px.height / region.height - 0.5) }
  // 桌面上的一点落在这张图的哪一个像素里；不在图里就是空
  func inside(_ p: CGPoint) -> [Int]? { guard region.contains(p) else { return nil }; let x = Int((p.x - region.minX) * px.width / region.width), y = Int((p.y - region.minY) * px.height / region.height); return x < Int(px.width) && y < Int(px.height) ? [x, y] : nil }
  var json: [String: Any] { ["originX": region.minX, "originY": region.minY, "pointsPerPixelX": region.width / px.width, "pointsPerPixelY": region.height / px.height, "formula": "global = origin + (pixel + 0.5) * pointsPerPixel"] }
}
struct Screen { let id: CGDirectDisplayID; let bounds: CGRect; let scale: Double; let rotation: Double; let main: Bool
  static func all() -> [Screen] {
    #if TESTING
    if let pretend { return pretend }
    #endif
    var n: UInt32 = 0; CGGetActiveDisplayList(0, nil, &n); var ids = [CGDirectDisplayID](repeating: 0, count: Int(n)); CGGetActiveDisplayList(n, &ids, &n)
    return ids.map { d in let b = CGDisplayBounds(d), m = CGDisplayCopyDisplayMode(d)
      return Screen(id: d, bounds: b, scale: m.map { times(CGSize(width: $0.pixelWidth, height: $0.pixelHeight), b.size) } ?? 1, rotation: CGDisplayRotation(d), main: CGDisplayIsMain(d) != 0) } }
  // 一个点合几个像素：长边比长边。屏幕竖着放的时候，系统给的像素尺寸有没有跟着转，文档没写清楚；这样两种都算得对
  static func times(_ px: CGSize, _ b: CGSize) -> Double { let d = max(b.width, b.height); return d > 0 ? max(px.width, px.height) / d : 1 }
  // 这一点在哪块亮着的屏上，都不在就是空。窗口可以伸到屏幕外面，光标到不了那儿：系统会把它夹在屏边，点到别的东西上
  static func at(_ p: CGPoint, _ all: [Screen] = all()) -> Screen? { all.first { $0.bounds.contains(p) } }
  // 看哪一块屏：点了名就听点名的；没点名就看这个框占得最多的那块；都不沾边才是主屏
  static func pick(_ id: CGDirectDisplayID?, _ r: CGRect?, _ all: [Screen] = all()) -> Screen? { if let id { return all.first { $0.id == id } }
    func share(_ s: Screen) -> CGFloat { guard let x = r?.intersection(s.bounds), !x.isNull else { return 0 }; return x.width * x.height }
    if let b = all.max(by: { share($0) < share($1) }), share(b) > 0 { return b }; return all.first { $0.main } ?? all.first }
  // 窗口连同它开着的菜单、气泡一起截：一次只能截一块屏上的，菜单在哪块就截哪块。cut：有一截在这块屏外面，没截进来
  static func cover(_ w: CGRect, _ pops: [CGRect], _ all: [Screen] = all()) -> (screen: Screen, area: CGRect, cut: Bool)? { let p = pops.reduce(CGRect.null) { $0.union($1) }
    guard let s = pick(nil, p.isNull ? w : p, all) else { return nil }; let whole = w.union(p), a = whole.intersection(s.bounds); return a.isNull ? nil : (s, a, a != whole) }
  #if TESTING
  static var pretend: [Screen]? // 自检用：假装接着这几块屏
  #endif
  static var fake = 0 // 只在测试版里会变：假装显示器换过
  // 显示器配置的指纹：编号、位置、大小、缩放、旋转
  static var sig: Int { var h = Hasher(); h.combine(fake); for s in all() { h.combine(s.id); for v in [s.bounds.minX, s.bounds.minY, s.bounds.width, s.bounds.height, s.scale, s.rotation] { h.combine(v) } }; return h.finalize() }
  var json: [String: Any] { ["displayId": id, "x": bounds.minX, "y": bounds.minY, "width": bounds.width, "height": bounds.height, "scale": scale, "rotation": rotation, "main": main] }
}
// 睡眠时也在走的钟：合盖一小时再打开，旧画面不能还算“刚看过”
#if TESTING
var monoAhead = 0.0 // 自检用的假时钟：比真的快多少毫秒。只往前拨
func mono() -> Double { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e6 + monoAhead }
#else
func mono() -> Double { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e6 }
#endif

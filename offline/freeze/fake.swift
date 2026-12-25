import AppKit
import ApplicationServices
import Carbon
// —— 假系统：同名函数盖住系统的，元素、窗口、事件全在内存里 ——
enum VT { private static let l = NSLock(); private static var a = 0.0; static var ahead: Double { l.withLock { a } }; static func add(_ ms: Double) { l.withLock { a += ms } } }
@discardableResult func usleep(_ us: UInt32) -> Int32 { Seam.hit("睡"); VT.add(Double(us) / 1000); sched_yield(); return 0 }
func vsleep(_ ns: UInt64) async throws { Seam.hit("睡"); VT.add(Double(ns) / 1e6); await Task.yield(); if Task.isCancelled { throw CancellationError() } }
// 数接缝、记落地。只数做事的那条线程（旁边看窗口的那条不数）
enum Seam {
  struct Land { let what: String, clean: Bool, seq: Int, hold: Int, fresh: Bool; var refused = false }
  static func refused() { l.withLock { if on, !lands_.isEmpty { lands_[lands_.count - 1].refused = true } } } // 对方明说不会做：等于没碰过
  private static let l = NSLock(); private static var n = 0, target = -1, on = false, seq = 0, holdSeq = -1, holdUsed = true, seamsSince = 0
  private static var fire: ((String) -> Void)?, names_: [String] = [], lands_: [Land] = [], leaks_: [String] = []
  static var names: [String] { l.withLock { names_ } }
  static var lands: [Land] { l.withLock { lands_ } }
  static var leaks: [String] { l.withLock { leaks_ } }
  static var clock: Int { l.withLock { seq += 1; return seq } }
  private static var side: Bool { String(cString: __dispatch_queue_get_label(nil)).contains("user-interactive") }
  static func start(_ t: Int, _ f: ((String) -> Void)?) { l.withLock { n = 0; target = t; fire = f; on = true; names_ = []; lands_ = []; holdSeq = -1; holdUsed = true; seamsSince = 0 } }
  static func end() { l.withLock { on = false; fire = nil } }
  static var offMain = false; private static var skipped_ = 0; static var skipped: Int { l.withLock { skipped_ } } // 扫小窗时，界面主线程自己看一眼状态的那几处不是动手的地方，不在那里插话，只计数
  static func hit(_ s: String) { if side { return }; if offMain, Thread.isMainThread { l.withLock { if on { skipped_ += 1 } }; return }; let f: ((String) -> Void)? = l.withLock { guard on else { return nil }; n += 1; names_.append(s); if s != "认号后" { seamsSince += 1 }; return n == target ? fire : nil }; f?(s) }
  static func held() { if side { return }; l.withLock { seq += 1; holdSeq = seq; holdUsed = false; seamsSince = 0 } }
  static func land(_ s: String, clean: Bool = false) { l.withLock { guard on else { return }; seq += 1; lands_.append(Land(what: s, clean: clean, seq: seq, hold: holdUsed ? -1 : holdSeq, fresh: seamsSince == 0)); if !clean { holdUsed = true } }; hit("落地 " + s) }
  static func leak(_ s: String) { l.withLock { leaks_.append(s) } }
}
// 这一问是什么时候放行的（最后一次查有没有新话）。照“问出去”的时候记会晚：机器忙时线程隔一会儿才轮到，中间他说完的话就显得在这一问前面
enum Asked { private static let l = NSLock(); private static var t = 0; static func mark() { let k = Seam.clock; l.withLock { t = k } }; static func take(_ now: Int) -> Int { l.withLock { defer { t = 0 }; return t > 0 ? t : now } } }
var fakeOpened: (() -> Void)?, fakeID: String? // 测试用：打开 App 或网页的那一刻；打开来的那个自称是谁
final class Node2 { var dead: Double? /* 问它什么都答不上来：先等这么多毫秒，再报没问成 */, deadOn: String? /* 只有问这一样才答不上来 */; var a: [String: Any] = [:], acts: [String] = [], set: ((String, Any) -> AXError)?, act: ((String) -> AXError)? }
enum Tree { static let l = NSRecursiveLock(); static var all: [pid_t: Node2] = [:]; static var next: pid_t = 800_000
  static func id(_ e: AXUIElement) -> pid_t { var p: pid_t = 0; AXUIElementGetPid(e, &p); return p }
  static func make(_ role: String, _ a: [String: Any] = [:], acts: [String] = [], kids: [AXUIElement] = []) -> AXUIElement { l.withLock { next += 1; let n = Node2(); n.a = a; n.a["AXRole"] = role; n.acts = acts; n.a["AXChildren"] = kids; all[next] = n; return AXUIElementCreateApplication(next) } }
  static func at(_ e: AXUIElement) -> Node2? { l.withLock { all[id(e)] } } }
func axv(_ r: CGRect) -> [String: Any] { var p = r.origin, s = r.size; return ["AXPosition": AXValueCreate(.cgPoint, &p)!, "AXSize": AXValueCreate(.cgSize, &s)!] }
@discardableResult func AXUIElementCopyAttributeValue(_ e: AXUIElement, _ k: CFString, _ v: UnsafeMutablePointer<CFTypeRef?>) -> AXError { Seam.hit("读"); return Tree.l.withLock { guard let n = Tree.all[Tree.id(e)] else { return .invalidUIElement }; if let d = n.dead, n.deadOn == nil || n.deadOn == k as String { VT.add(d); return .cannotComplete }; guard let x = n.a[k as String] else { return .noValue }; v.pointee = x as AnyObject; return .success } }
@discardableResult func AXUIElementCopyMultipleAttributeValues(_ e: AXUIElement, _ ks: CFArray, _ o: AXCopyMultipleAttributeOptions, _ out: UnsafeMutablePointer<CFArray?>) -> AXError { Seam.hit("读"); return Tree.l.withLock { guard let n = Tree.all[Tree.id(e)] else { return .invalidUIElement }; out.pointee = (ks as! [String]).map { n.a[$0].map { $0 as AnyObject } ?? NSNull() } as CFArray; return .success } }
@discardableResult func AXUIElementCopyActionNames(_ e: AXUIElement, _ out: UnsafeMutablePointer<CFArray?>) -> AXError { Seam.hit("读"); out.pointee = (Tree.at(e)?.acts ?? []) as CFArray; return .success }
@discardableResult func AXUIElementCopyElementAtPosition(_ e: AXUIElement, _ x: Float, _ y: Float, _ out: UnsafeMutablePointer<AXUIElement?>) -> AXError { Seam.hit("读"); return .noValue }
@discardableResult func AXUIElementCopyParameterizedAttributeValue(_ e: AXUIElement, _ k: CFString, _ p: CFTypeRef, _ out: UnsafeMutablePointer<CFTypeRef?>) -> AXError { .noValue }
@discardableResult func AXUIElementSetMessagingTimeout(_ e: AXUIElement, _ t: Float) -> AXError { .success }
@discardableResult func AXUIElementSetAttributeValue(_ e: AXUIElement, _ k: CFString, _ v: CFTypeRef) -> AXError { let k = k as String
  if ["AXManualAccessibility", "AXEnhancedUserInterface"].contains(k) { return .success } // 打开界面结构，不算动作
  Seam.land("写 " + k); let r: AXError = Tree.l.withLock { guard let n = Tree.all[Tree.id(e)] else { return .invalidUIElement }; if let f = n.set { return f(k, v) }; guard n.a[k] != nil else { return .attributeUnsupported }; n.a[k] = v; return .success }; if Hand.took(r) == .no { Seam.refused() }; Seam.hit("落地后"); return r }
@discardableResult func AXUIElementPerformAction(_ e: AXUIElement, _ a: CFString) -> AXError { let a = a as String
  Seam.land("做 " + a, clean: a == "AXCancel"); let r: AXError = Tree.l.withLock { guard let n = Tree.all[Tree.id(e)] else { return .invalidUIElement }; if let f = n.act { return f(a) }; return n.acts.contains(a) ? .success : .actionUnsupported }; if Hand.took(r) == .no { Seam.refused() }; Seam.hit("落地后"); return r }
@discardableResult func AXUIElementIsAttributeSettable(_ e: AXUIElement, _ k: CFString, _ out: UnsafeMutablePointer<DarwinBoolean>) -> AXError { Seam.hit("读"); out.pointee = DarwinBoolean(Tree.at(e)?.a[k as String] != nil); return .success }
func AXIsProcessTrusted() -> Bool { true }
func IsSecureEventInputEnabled() -> Bool { false }
func CGWindowListCopyWindowInfo(_ o: CGWindowListOption, _ w: CGWindowID) -> CFArray? { [] as CFArray }
func fakeOpen(_ u: [URL], withApplicationAt a: URL, configuration: NSWorkspace.OpenConfiguration) async throws -> NSRunningApplication { Seam.land("开网页"); fakeOpened?(); return .current }
func fakeOpenApp(_ a: URL, configuration: NSWorkspace.OpenConfiguration) async throws -> NSRunningApplication { Seam.land("开应用"); fakeOpened?(); return .current }
final class FakePaste { static let general = FakePaste(); var changeCount = 1; func string(forType t: NSPasteboard.PasteboardType) -> String? { nil }; var types: [NSPasteboard.PasteboardType]? { [] } }
func fakeTap(tap: CGEventTapLocation, place: CGEventTapPlacement, options: CGEventTapOptions, eventsOfInterest: CGEventMask, callback: @escaping CGEventTapCallBack, userInfo: UnsafeMutableRawPointer?) -> CFMachPort? { Seam.leak("真监听"); return nil }

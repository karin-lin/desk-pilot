// 键盘布局：同一个字母在不同布局上不在同一个键位（法语布局的 A 在美式的 Q 上，照美式键位按 ⌘A 就成了 ⌘Q，会把 App 退掉）。
// 所以按当前布局反查键位，查不到的（方向键、功能键）才用固定键码。
import Carbon
import Foundation

enum Keys {
  private static let l = NSLock(); nonisolated(unsafe) private static var map: [String: CGKeyCode] = [:]
  static func code(_ k: String) -> CGKeyCode? { (k.count == 1 ? l.withLock { map[k] } : nil) ?? Hand.codes[k] }
  // 反过来：这个键码是键盘上的哪个，给人看的
  private static let odd: [CGKeyCode: String] = [36: "回车", 48: "Tab", 49: "空格", 51: "退格", 53: "Esc", 54: "⌘", 55: "⌘", 56: "⇧", 58: "⌥", 59: "⌃", 60: "⇧", 61: "⌥", 62: "⌃", 63: "fn", 102: "英数", 104: "かな", 117: "删除", 123: "←", 124: "→", 125: "↓", 126: "↑"]
  static func called(_ c: CGKeyCode) -> String { if let s = odd[c] { return s }; let m = l.withLock { map }.filter { $0.value == c && $0.key.count == 1 }.keys.min() ?? Hand.codes.filter { $0.value == c }.keys.min { ($0.count, $0) < ($1.count, $1) }; return m?.uppercased() ?? "\(c) 号键" }
  // 读布局的系统函数只能在主线程用：启动时读一次，切换输入法时再读
  @MainActor static func watch() { refresh(); DistributedNotificationCenter.default().addObserver(forName: .init(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil, queue: .main) { _ in MainActor.assumeIsolated { refresh() } } }
  @MainActor static func refresh() { if let s = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue() { let m = read(s); l.withLock { map = m } } }
  @MainActor static func read(_ s: TISInputSource) -> [String: CGKeyCode] {
    guard let p = TISGetInputSourceProperty(s, kTISPropertyUnicodeKeyLayoutData) else { return [:] }
    let d = Unmanaged<CFData>.fromOpaque(p).takeUnretainedValue() as Data; var m: [String: CGKeyCode] = [:]
    d.withUnsafeBytes { b in guard let lay = b.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return }
      for c in UInt16(0)...UInt16(50) { var dead: UInt32 = 0, n = 0, u = [UniChar](repeating: 0, count: 4)
        guard UCKeyTranslate(lay, c, UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 4, &n, &u) == noErr, n == 1, u[0] > 32 else { continue }
        let s = String(utf16CodeUnits: u, count: 1).lowercased(); if m[s] == nil { m[s] = CGKeyCode(c) } } }
    return m }
}

// 权限只查询，不自动弹窗申请；只有机主在小窗或说明页里点了按钮，才会弹系统提示、打开系统设置。
import AppKit
import AVFoundation
import Carbon.HIToolbox
enum Perm {
  static var fakeNoAX = false, fakeNoScreen = false // 只在测试版里会被打开
  static var ax: Bool { fakeAX ?? (!fakeNoAX && AXIsProcessTrusted()) }
  static var screen: Bool { !fakeNoScreen && CGPreflightScreenCaptureAccess() }
  static var listen: Bool { !fakeNoAX && CGPreflightListenEventAccess() }
  static var fakeLocked: Bool?, fakeAX: Bool?, fakeSecret: Bool? // 自检用：屏幕这会儿真锁着没有、有没有授权、他是不是正停在密码框里，不能左右自检的结果
  // “安全键盘输入”开着没有（密码框、终端的那个选项）。苹果 TN2150：只要有一个程序开着，不管它在前台还是后台，系统都不再把键盘事件交给任何监听程序。这时听不见他打字，连按 Esc 也听不见
  // 系统头文件写着 IsSecureEventInputEnabled 不是线程安全的：只在主线程上问，每 0.2 秒一次，别处读记下来的。两秒没更新（主线程卡住了）也当听不见
  private static let sl = NSLock(); private static var sec = (on: false, at: -1e9), timer: DispatchSourceTimer?
  private static func poll() { let v = IsSecureEventInputEnabled(); sl.withLock { sec = (v, mono()) } }
  private static let polling: Void = { DispatchQueue.main.async { poll() }; let t = DispatchSource.makeTimerSource(queue: .main); t.schedule(deadline: .now() + 0.2, repeating: 0.2); t.setEventHandler { poll() }; t.resume(); timer = t }()
  static var secret: Bool { if let fakeSecret { return fakeSecret }; _ = polling; if Thread.isMainThread { poll() }; return sl.withLock { sec.on || mono() - sec.at > 2000 } }
  // 换他面前的输入位置之前现查一次，不用上面记着的那份（最多旧 0.2 秒）。只能在主线程上问：派过去，最多等 ms 毫秒，等不到就当听不见
  static func secretNow(_ ms: Int = 100, _ ask: @escaping () -> Bool = { IsSecureEventInputEnabled() }) -> Bool { if let fakeSecret { return fakeSecret }; func now() { let v = ask(); sl.withLock { sec = (v, mono()) } }
    if Thread.isMainThread { now() } else { let s = DispatchSemaphore(value: 0); DispatchQueue.main.async { now(); s.signal() }; if s.wait(timeout: .now() + .milliseconds(ms)) == .timedOut { return true } }; return sl.withLock { sec.on } }
  static var typingSecret: Bool { fakeSecret ?? sl.withLock { sec.on } } // 说原因用：真的是有程序开着，不是没问到
  static var locked: Bool { fakeLocked ?? ((CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue ?? false }

  enum Kind: String, CaseIterable { case ax = "辅助功能", screen = "屏幕录制", mic = "麦克风", speech = "语音识别"
    var pane: String { switch self { case .ax: "Accessibility"; case .screen: "ScreenCapture"; case .mic: "Microphone"; case .speech: "SpeechRecognition" } } }
  enum State { case yes, no, unasked, unneeded } // unasked：系统还没问过他；unneeded：现在的做法用不到
  // 只查不问，每秒查一次也不会弹东西
  static func state(_ k: Kind) -> State { switch k {
    case .ax: return ax ? .yes : .no
    case .screen: return screen ? .yes : .no
    case .mic: let s = AVCaptureDevice.authorizationStatus(for: .audio); return s == .authorized ? .yes : s == .notDetermined ? .unasked : .no
    case .speech: return .unneeded } } // Voice.swift 用的 SpeechTranscriber 全在本机，没有这项授权也出字；哪天换成 SFSpeechRecognizer 就要改这里

  // 会弹系统提示、会打开系统设置的只有这一处，只能接在人点的按钮后面
  static func ask(_ k: Kind) {
    #if TESTING
    asked.append(k)
    #else
    switch k { // 先让系统登记一次，设置那一页的名单里才有 DeskPilot
    case .ax: _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    case .screen: CGRequestScreenCaptureAccess()
    case .mic: if state(k) == .unasked { AVCaptureDevice.requestAccess(for: .audio) { _ in }; return } // 没问过的，系统自己的框里就能给
    case .speech: break }
    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(k.pane)")!)
    #endif
  }
  #if TESTING
  static var asked: [Kind] = [] // 测试版不弹框、不开系统设置，只记下点了哪个
  #endif
}

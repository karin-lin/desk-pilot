import AppKit
import ScreenCaptureKit

// 每次明确开启时绑定一个可见窗口。没有授权、网页、临时授权和后台切换均不续看。
final class SceneFeed {
  private final class Session {
    let live = Live()
    var active = false
    var window: CGWindowID = 0
    var app:NSRunningApplication?
    var check: ((Hand?) -> Bool)?
    var fits: ((Hand) -> Bool)? // 还是不是当初授权的那个窗口。不管画面流开没开着
  }
  private let lock = NSLock()
  private var session: Session?
  var changed: (String?) -> Void = { _ in }
  var state: (Bool,Bool) { lock.withLock { (session != nil, session?.active == true) } }
  private func owns(_ s: Session) -> Bool { lock.withLock { session === s } }
  static func allowed(_ app: NSRunningApplication) -> Bool {
    guard !app.isTerminated, let id = app.bundleIdentifier, app.processIdentifier != getpid(),
          !Safety.isBrowser(id), !Safety.appDenied(id:id,name:app.localizedName ?? ""),
          Safety.labIDs.contains(id) || Store.apps[id] != nil else { return false }
    return Perm.ax && Perm.screen && !Latch.on && !Perm.locked && !Perm.secretNow()
  }
  func stop() { if let s = lock.withLock({ session }) { retire(s) } }
  // 喊停时留下的一两张：看屏照样当场关，只给同一句话的后半句用一回。15 秒过期，换了窗口也不用
  struct Kept { fileprivate let window: CGWindowID, onset: Double, scenes: [Live.Scene], fits: (Hand) -> Bool
    func bind(_ h: Hand) -> Binding? {
      let valid = { mono() - onset <= Live.keep && fits(h) }
      guard valid() else { return nil }
      return Binding(window: window) { base, _, image in
        guard valid() else { throw ContextExpired() }
        let past = scenes.filter { !Live.parts($0.img, image).isEmpty }.map { PastImage(jpeg: Eye.jpeg($0.img, 0.53), ms: Int(max(-Live.keep, $0.from - onset))) }
        return ContextTurn(base, past, valid: valid) } } }
  func keep(_ onset: Double) -> Kept? {
    guard let (s, fits) = lock.withLock({ session.flatMap { s in s.active ? s.fits.map { (s, $0) } : nil } }), s.live.running else { return nil }
    let seen = s.live.glimpse(onset); return seen.isEmpty ? nil : Kept(window: s.window, onset: onset, scenes: seen, fits: fits) }
  private func retire(_ s: Session, _ reason: String? = nil) {
    let removed = lock.withLock { () -> Bool in
      guard session === s else { return false }
      session = nil; s.check = nil; return true
    }
    s.live.stop()
    if removed { changed(reason) }
  }
  func start(_ app: NSRunningApplication) {
    stop()
    let s = Session();s.app=app
    lock.withLock { session = s }; changed(nil)
    Task.detached { [self] in
      defer { retire(s) }
      guard owns(s), Self.allowed(app) else { return }
      let h = Hand(app)
      do {
        guard let window = h.window, let frame = axFrame(window) else { throw CancellationError() }
        let content = try await within(4000,"单窗观察",stopped:{ !self.owns(s) }) {
          try await SCShareableContent.excludingDesktopWindows(true,onScreenWindowsOnly:true)
        }
        let mine = content.windows.filter { $0.owningApplication?.processID == h.pid }
        let list: [Live.Candidate] = mine.map { (h.pid, $0.windowID, $0.frame, $0.title ?? "") }
        guard let id = Live.target(list,pid:h.pid,box:frame,title:axStr(window,"AXTitle")),
              let target = mine.first(where: { $0.windowID == id }) else { throw CancellationError() }
        let fits: (Hand) -> Bool = { hand in
          guard hand.pid == h.pid, let front = Hand.frontmost, front == h.pid || front == getpid(),
                Self.allowed(app), let w = hand.window, CFEqual(window,w),
                let now = axFrame(w), Live.near(now,frame) else { return false }
          let visible = Hand.onscreen().filter { $0.pid == h.pid && Live.near($0.r,frame) }
          return visible.count == 1 && visible.first?.num == Int(id) && !hand.urls().contains(where:Safety.hostDenied)
        }
        let same: (Hand?) -> Bool = { [weak s] other in
          guard let s, fits(other ?? h) else { return false }
          if other != nil { return s.live.touch(pid:h.pid,window:id,size:target.frame.size) }
          return true
        }
        try await h.looking {
          guard same(nil), self.owns(s) else { throw CancellationError() }
          try await s.live.start(target)
        }
        guard owns(s), s.live.running, same(nil) else { throw CancellationError() }
        lock.withLock { if session === s { s.window = id; s.check = same; s.fits = fits; s.active = true } }
        changed(nil)
        while owns(s), s.live.running {
          try await Task.sleep(nanoseconds:300_000_000)
          if !owns(s) { return }
          if !same(nil) { retire(s,"窗口或授权状态已变化，已停止连续看屏。"); return }
        }
        retire(s,"观察流结束或闲置超时，已停止连续看屏。")
      } catch { retire(s,"无法持续确认同一个授权窗口，已停止看屏。") }
    }
  }

  // 在截图前绑定本轮，在 Claude 真的从队列取走消息前再次检查。
  struct Binding {
    let window: CGWindowID
    let request: (Thinker,Double,CGImage) throws -> Thinker
  }
  // 同一观察会话才能续流。只读检查不延长闲置时限。
  struct Lease {
    let alive: () -> Bool
    let frame: () -> CGImage?
    var confirm: () -> Bool = { false }
    var subject:String = ""
    var isDeskLab=false
    var perform: ((PageDirection,CGImage,@escaping ()->Bool,@escaping ()->Bool) async throws -> String)?
  }
  func lease() -> Lease? {
    guard let (s,same) = lock.withLock({ session.flatMap { s in s.check.map { (s,$0) } } }) else { return nil }
    let alive = { [weak self] in self?.owns(s) == true && s.live.running }
    return Lease(alive:alive,frame:{
      guard alive(), same(nil), alive() else { return nil }
      return s.live.latestImage()
    },confirm:{
      alive() && same(nil) && s.live.confirmQuestion(window:s.window) && alive()
    }, subject: (s.app?.localizedName ?? "当前应用")+" · 窗口 "+String(s.window),isDeskLab:s.app?.bundleIdentifier=="com.karin.desklab",perform:{ dir,picture,issued,valid in
      guard let app=s.app,valid(),alive(),same(nil),s.live.latestImage() === picture else {throw CancellationError()}
      let hand=Hand(app)
      hand.stopped = { !valid() || !alive() }
      hand.beforeInput = {
        guard valid(),alive(),same(nil),s.live.latestImage() === picture,valid() else {throw CancellationError()}
      }
      let status=try await hand.nativePage(dir,issued:{
        valid() && alive() && same(nil) && s.live.latestImage() === picture && issued()
      },valid:{valid() && alive() && s.live.latestImage() === picture})
      guard alive(),same(nil) else {return "unverified"}
      return status
    })
  }
  // 给动作之间复核用。画面、时刻、窗口核对都出自同一个看屏会话：会话换了、窗口变了就不再算数
  func eyes(_ h: Hand) -> Recheck.Eyes? {
    guard let (s,same) = lock.withLock({ session.flatMap { s in s.check.map { (s,$0) } } }) else { return nil }
    let alive = { [weak self] in self?.owns(s) == true && s.live.running && same(h) && self?.owns(s) == true }
    guard alive() else { return nil }
    return Recheck.Eyes(alive: alive, frame: { s.live.latestImage() }, beat: { s.live.beat }, events: s.live.events)
  }
  func bind(_ h: Hand) -> Binding? {
    guard let (s,same) = lock.withLock({ session.flatMap { s in s.check.map { (s,$0) } } }) else { return nil }
    let valid = { [weak self] in self?.owns(s) == true && s.live.running && same(h) && self?.owns(s) == true }
    guard valid() else { retire(s); return nil }
    return Binding(window:s.window) { base, start, image in
      guard valid() else { throw ContextExpired() }
      let frames = s.live.history(from:start,before:mono(),current:image)
      return ContextTurn(base,frames,valid:{ mono()-start <= Live.keep && valid() })
    }
  }
}

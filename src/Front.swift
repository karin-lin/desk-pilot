// 前台归他。后台的 App 被按了一下就弹对话框、开新窗口时，系统常把它带到最前面，他正打着的字就会打进去（12-22 在测试窗口里查出来的）。
// 不是我们要的、也不是他自己切过去的，就马上把原来那个还回去。
import AppKit

final class Front { static let shared = Front()
  private let l = NSLock(); private var pid: pid_t = 0, last: pid_t = 0, cur: pid_t = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0, until = 0.0, left = 0, hisAt = -1e9, byHim = -1e9 /* 换到 cur 要是他自己换的：他那一下是什么时候 */, trail: [(t: Double, pid: pid_t)] = [] /* 最近谁到过最前面 */
  private init() { NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: nil) { [weak self] n in
    if let self, let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication { self.came(a.processIdentifier, his: self.l.withLock { mono() - self.hisAt < 600 } || Self.his) } } }
  var current: pid_t { l.withLock { cur } } // 此刻最前面是谁：听切换通知记着的，监听线程上也能问
  func hinted() { l.withLock { hisAt = mono() } } // 监听听到他点了、按了 ⌘ 组合键或回车：紧跟着的切换算他自己切的
  // 从 t 起等 p 打开，它跑到最前面了：是不是他自己切过去的，或者他已经不在原来那扇窗里了。一直在原来那扇窗里忙他的（打字、回车、点两下），不算；t 以前点的（比如刚答完“这次允许”）也不算
  // 算的：系统通知来的时候认出来的；等的时候点过 Dock；人在第三个 App 里，哪怕只是切过去看（看完又回来了的不算）；它跳出来以后，他已经点进它里头。问不出他点的是谁，也算：宁可不送，不把他拽走
  func led(to p: pid_t, from b4: pid_t, since t: Double, _ reins: Reins) -> Bool { let (his, away, back, up) = l.withLock { (cur == p ? byHim >= t : hisAt >= t && mono() - hisAt < 600 /* 通知还没到 */, trail.last { $0.t > t && ![p, getpid()].contains($0.pid) }.map { $0.pid != b4 } ?? false, trail.last { $0.pid == b4 && $0.t > t }?.t ?? t /* 回到原来那扇窗以后才算 */, trail.last { $0.pid == p && $0.t > t }?.t) }
    return his || away || reins.strayed(from: b4, to: p, since: back, owner: Hand.owners(0)) || up.map { reins.clicked(p, since: $0, press: true, owner: Hand.owners(0)) } ?? false }
  // 刚要在后台动它：接下来一秒半里它自己跑到最前面，不算他要的。它本来就在最前面，就没什么可还的
  func quietly(_ p: pid_t, now: pid_t? = NSWorkspace.shared.frontmostApplication?.processIdentifier) { l.withLock { pid = p; last = now ?? 0; until = last == 0 || last == p ? 0 : mono() + 1500; left = 3 } }
  // 自己要把它拿到最前面（动真鼠标真键盘）：这回不还
  func wanted() { l.withLock { until = 0 } }
  // 他刚点过鼠标，或者刚松开 ⌘（切换 App）：是他自己切的
  private static var his: Bool { func ago(_ t: CGEventType) -> Double { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: t) }; return ago(.leftMouseDown) < 0.6 || ago(.flagsChanged) < 0.15 }
  var put: (pid_t) -> Void = { AXUIElementSetAttributeValue(AXUIElementCreateApplication($0), "AXFrontmost" as CFString, kCFBooleanTrue) }
  // 最多还三次：两边抢来抢去的话，让给那个 App
  // 来的是别的 App：以后要还，就还给它，也就是“目标跳出来之前谁在最前面”。他自己切到我们动的那个：是他要的，不还了
  func came(_ p: pid_t, his: Bool) { Home.shared.came(p); let back: pid_t? = l.withLock { cur = p; byHim = !his ? -1e9 : mono() - hisAt < 600 ? hisAt : mono(); trail.append((mono(), p)); if trail.count > 32 { trail.removeFirst() }; guard mono() < until else { return nil }; if p != pid { last = p; return nil }; if his { until = 0; return nil }; guard left > 0 else { return nil }; left -= 1; return last }; if let back { put(back) } }
}

// 做完把他送回原来的窗口（12-24 机主定：App 浮上来是正常的，查到答案就回去做他的下一步）。
// 只记“我们把 App 拿到最前面之前，他在哪个 App、哪扇窗”。只在内存里，不记名字、不记标题，也不告诉 Claude。
final class Home { static let shared = Home()
  struct Way { let pid: pid_t, win: AXUIElement?, over: pid_t, at: Double; var strayed = false } // over：盖在他上面的那个 App；at：什么时候拿上来的；strayed：那以后又换过前台，不是我们换的
  private let l = NSLock(); private var w: Way?
  static let late = 700.0 // 系统的切换通知会晚到一点，刚拿上来这一会儿听到的不算他切的
  var way: Way? { l.withLock { w } }
  func forget() { l.withLock { w = nil } }
  // 马上要把 over 拿到最前面，此刻最前面是 from。一件事用到两个 App 的（Chrome 换备忘录）：from 是我们自己拿上来的、他也没碰过，就还是送回最开始那儿
  func leaving(_ from: pid_t, _ win: @autoclosure () -> AXUIElement?, to over: pid_t, his: (Way) -> Bool) { guard from != over, from > 0 else { return }
    let old = way; if let o = old, o.over == from, !o.strayed, !his(o) { l.withLock { w = o.pid == over ? nil : Way(pid: o.pid, win: o.win, over: over, at: mono()) }; return }
    let x = win(); l.withLock { w = Way(pid: from, win: x, over: over, at: mono()) } }
  // 没做成、前台已经还给 p 了：那儿就是最开始那个就不用再送；是一件事里前一个 App，就还记着从它送回去
  func undone(_ p: pid_t) { l.withLock { if let x = w { w = x.pid == p ? nil : Way(pid: x.pid, win: x.win, over: p, at: mono(), strayed: x.strayed) } } }
  // 前台换了。换成我们拿上来的那个、自己的小条，或者刚拿上来那一会儿晚到的通知，都不算；别的都当他自己换过窗口，不再送
  func came(_ p: pid_t) { l.withLock { guard let x = w, p != x.over, p != getpid(), mono() - x.at > Self.late else { return }; w?.strayed = true } }
  // 他那扇窗：只拿一个记号，不读标题和内容。永久禁止的 App（交易、密码这些）连记号也不拿，回去的时候只把那个 App 换到前面
  static func window(_ p: pid_t) -> AXUIElement? { guard let r = NSRunningApplication(processIdentifier: p), !Safety.appDenied(id: r.bundleIdentifier, name: r.localizedName ?? "") else { return nil }
    let a = AXUIElementCreateApplication(p); AXUIElementSetMessagingTimeout(a, 0.3); return axEl(a, "AXFocusedWindow") }
  // 真的送回去。返回空：回去了；不然是为什么没动。他自己换过窗口、正用着这个 App、手还没停、听不见他的，都不动
  func back(_ reins: Reins, _ stopped: () -> Bool, waiting: () -> Void) throws -> String? {
    guard let w = way else { return "nothing_to_return" }; func no(_ why: String) -> String { forget(); return why }
    func his() -> String? { guard let x = way, !x.strayed, Hand.frontmost == w.over else { return "owner_moved_on" }; return reins.touched(w.over, since: w.at, owner: Hand.owners(w.over)) ? "owner_is_using_it" : nil }
    if let y = his() { return no(y) }; guard reins.sees() else { return no("no_takeover_detection") }
    // 等他停手再换：他的手可能正往这扇窗上点，这时候换掉就点到别处去了
    do { try reins.calm(for: .pointer, stopped) { _ in waiting() } } catch let e as Fail where e.code == "owner_busy" { return no("owner_busy") }
    if stopped() { throw CancellationError() }; if let y = his() { return no(y) }
    #if TESTING
    if let d = Hand.desk { d.raise(w.pid); forget(); return nil }
    #endif
    if Self.gone(w.pid) { return no("window_gone") }
    if let v = w.win { AXUIElementSetMessagingTimeout(v, 0.5); AXUIElementPerformAction(v, "AXRaise" as CFString); AXUIElementSetAttributeValue(v, "AXMain" as CFString, kCFBooleanTrue) }
    Front.shared.wanted(); Front.shared.put(w.pid); let end = mono() + 800; while Hand.frontmost != w.pid, mono() < end { usleep(20_000) }
    if Hand.frontmost == w.pid { forget(); return nil }; return no("did_not_switch") }
  static func gone(_ p: pid_t) -> Bool { NSRunningApplication(processIdentifier: p)?.isTerminated ?? true }
}

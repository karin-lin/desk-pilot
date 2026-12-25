// 自检：停止和正在做的事撞在一起时会不会出事。事件都交给假的接收器，不真发鼠标键盘；要用测试开关，只在测试版里跑。
import AppKit
import ApplicationServices

extension SelfTest {
  #if TESTING
  // 自检在主线程上跑，等异步的结果：等不到就算卡死
  static func wait<T>(_ ms: Int = 5000, _ f: @escaping () async throws -> T) -> Result<T, Error>? { let s = DispatchSemaphore(value: 0); var r: Result<T, Error>?; Task.detached { do { r = .success(try await f()) } catch { r = .failure(error) }; s.signal() }; return s.wait(timeout: .now() + .milliseconds(ms)) == .success ? r : nil }
  static func code<T>(_ r: Result<T, Error>?) -> String { switch r { case nil: return "卡死"; case .success: return "ok"; case .failure(let e): return (e as? Err)?.code ?? (e as? Fail)?.code ?? (e is CancellationError ? "停了" : "\(e)") } }
  // 通行证只有闸能发，所以走真的闸，只是“看目标”换成自己的：第几次看时做什么由测试说了算
  static func ticket(_ hand: Hand, _ stop: @escaping () -> Bool = { false }, _ recheck: @escaping () -> Void = {}) -> Pass? { var n = 0; hand.stopped = stop; let look = { () -> Int in n += 1; if n == 2 { recheck() }; return 0 }, r = wait { try await hand.pass(look, { _ in .ok }) }; if case .success(let p)? = r { return p }; return nil }
  #endif
  static func race(_ t: (String, Bool) -> Void) {
    #if TESTING
    let home = Place.dir, tmp = FileManager.default.temporaryDirectory.appendingPathComponent("dp-race-\(getpid())"); Place.use(tmp); defer { Place.use(home); try? FileManager.default.removeItem(at: tmp) } // 别碰他真的“已停止”记号
    let hand = Hand(NSRunningApplication.current)
    func ticket(_ stop: @escaping () -> Bool = { false }, _ recheck: @escaping () -> Void) -> Pass? { Self.ticket(hand, stop, recheck) }
    func rig() -> (Input, () -> [CGEventType]) { let i = Input(), l = NSLock(); var log: [CGEventType] = []; i.sink = { e, _ in l.withLock { log.append(e.type) } }; i.cursor = { nil }; return (i, { l.withLock { log } }) }
    let at = CGPoint(x: 5, y: 5)

    // 一、核对目标的那一会儿喊停：门不能再打开
    do { let (i, log) = rig(); var halted = false; let p = ticket({ halted }, { halted = true; i.releaseAll() }); var no = false; do { try i.open(p!) } catch { no = true }
      i.mouse(.mouseMoved, at); i.mouse(.leftMouseDown, at); i.mouse(.leftMouseUp, at); i.wheel(9); i.key(0, true); i.key(0, false); t("核对时喊停，之后一个事件都不发 \(no) \(log().count)", no && log().isEmpty) }
    do { let (i, log) = rig(); try? i.open(ticket {}!); i.mouse(.leftMouseDown, at); i.mouse(.leftMouseUp, at); t("没人喊停时照常按下松开", log() == [.leftMouseDown, .leftMouseUp]) }
    // 二、按着的时候被接管：只松一次。多松一次会把人手里正按着的松掉
    do { let (i, log) = rig(); try? i.open(ticket {}!); i.mouse(.leftMouseDown, at); i.key(55, true); i.releaseAll(); let n = log().count; i.mouse(.leftMouseUp, at); i.key(55, false); i.mouse(.rightMouseUp, at); t("接管以后不再多发松开 \(n)", n == 4 && log().count == 4 && !i.held) }
    // 三、几个线程抢着按、同时有人喊停：停完什么都没按着，也再没有新的按下
    do { let (i, log) = rig(); let p = ticket {}!; for _ in 0..<40 { try? i.open(p); let g = DispatchGroup(); for k in 0..<4 { DispatchQueue.global().async(group: g) { if k == 3 { usleep(50); i.releaseAll() } else { for _ in 0..<6 { i.mouse(.leftMouseDown, at); i.key(CGKeyCode(k), true); i.key(CGKeyCode(k), false); i.mouse(.leftMouseUp, at) } } } }; g.wait(); i.releaseAll() }
      let l = log(), n = l.count, last = l.last { $0 == .leftMouseDown || $0 == .leftMouseUp }, kd = l.filter { $0 == .keyDown }.count, ku = l.filter { $0 == .keyUp }.count; i.mouse(.leftMouseDown, at); t("边按边停不漏松 \(n) \(kd)/\(ku)", kd > 0 && kd == ku && last == .leftMouseUp && !i.held && log().count == n) }
    // 四、看门狗：按住太久当场松开，之后也不许再按
    do { let (i, log) = rig(); try? i.open(ticket {}!); i.mouse(.leftMouseDown, at); i.tooLong(); let still = i.held; i.tooLong(mono() + 11_000); i.mouse(.leftMouseDragged, at); t("按住太久自动松开", still && !i.held && !i.ready && log() == [.leftMouseDown, .leftMouseUp]) }
    // 五、退出以后什么都按不下去，松开照样发得出
    do { let (i, log) = rig(); try? i.open(ticket {}!); i.key(55, true); i.quit(); i.key(0, true); var no = false; do { try i.open(ticket {}!) } catch { no = true }; t("退出以后不再按", no && log().count == 2 && !i.held) }

    // 六、控制器：核对目标时真人动了鼠标，不从他手里抢
    var sent = 0; let sl = NSLock(); Input.shared.sink = { _, _ in sl.withLock { sent += 1 } }; Input.shared.cursor = { nil }; defer { Input.shared.sink = nil }
    let pressing = Reins.pressing; Reins.pressing = { false }; Perm.fakeLocked = false; defer { Reins.pressing = pressing; Perm.fakeLocked = nil } // 他这会儿是不是真按着什么、屏幕是不是真锁着，都不能影响自检
    func ctl() -> Controller { let c = Controller(); c.canSeeOwner = true; c.canSeeKeys = true; return c }
    do { let c = ctl(), p = ticket { c.reins.human(.pointer, "test") }!; let r = code(wait { try c.open(p) }); Input.shared.mouse(.mouseMoved, at); Input.shared.mouse(.leftMouseDown, at); t("核对时真人动了鼠标就让给他 \(r) \(sent)", r == "停了" && c.why == "owner_took_over" && sent == 0) }
    do { let c = ctl(), p = ticket {}!; let r = code(wait { try c.open(p) }); Input.shared.mouse(.mouseMoved, at); t("没人动就照常 \(r)", r == "ok" && sent == 1); Input.shared.releaseAll() }
    // 七、停了以后不许再把窗口抢到最前面；他还在动就等
    do { let c = Controller(); c.halt(latch: false); t("停了不再抢前台", code(wait { try c.calm(hand) }) == "停了") }
    do { let c = Controller(); let was = Reins.patience; Reins.patience = 150; defer { Reins.patience = was }; let first = code(wait { try c.calm(hand) }); c.reins.human(.pointer, "test"); let r = code(wait { try c.calm(hand) }); t("两步之间他又动了鼠标，照样等 \(first) \(r)", first == "ok" && r == "owner_busy") }
    // 八、停着的时候发来的请求，点“继续”以后也不许自己做起来；重新发的可以
    do { let c = Controller(); c.halt(latch: true); let g = c.reins.mark(queued: false); c.resume(); let old = code(wait { try await c.act(["actionId": "a", "steps": [["do": "menu", "path": ["x"]]]], mark: g) }), new = code(wait { try await c.act(["actionId": "a", "steps": [["do": "menu", "path": ["x"]]]], mark: c.reins.mark(queued: false)) }); t("停着时发来的作废 \(old) \(new)", old == "stopped_by_owner" && new == "no_window") }
    do { let c = Controller(), g = c.reins.mark(queued: false); c.halt(latch: false); t("排队的打开 App 也作废", code(wait { try await c.openApp("没有这个 App", mark: g) }) == "cancelled" && code(wait { try await c.openApp("没有这个 App", mark: c.reins.mark(queued: false)) }) == "no_such_app") }
    do { let c = Controller(); c.confirm = { _, _, _ in c.halt(latch: false); return 0 }; t("点“允许”的同时喊停，不算允许", code(wait { try await c.allow("com.example.none", "假的") }) == "停了") }
    do { let c = Controller(); c.halt(latch: true); t("锁死时说的是停止，不是别人占着", !Turn().take() && Turn().why.contains("停止")); c.resume(); t("继续以后能拿到控制权的说法", Turn().why.contains("控制者")) }

    // 九、录屏：开到一半喊停、开不起来、中途被系统收回
    final class Fake: Feed { let l = NSLock(), delay: UInt64, bad: Bool; var on = false, starts = 0; init(_ ms: UInt64 = 0, bad: Bool = false) { delay = ms; self.bad = bad }
      func startCapture() async throws { l.withLock { starts += 1 }; if delay > 0 { try? await Task.sleep(nanoseconds: delay * 1_000_000) }; if bad { throw Err("x", "x") }; l.withLock { on = true } }
      func stopCapture() async throws { l.withLock { on = false } }; var open: Bool { l.withLock { on } } }
    func frame(_ v: UInt8) -> CVPixelBuffer { var b: CVPixelBuffer?; CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &b); CVPixelBufferLockBaseAddress(b!, []); memset(CVPixelBufferGetBaseAddress(b!)!, Int32(v), CVPixelBufferGetDataSize(b!)); CVPixelBufferUnlockBaseAddress(b!, []); return b! }
    do { let v = Live(), s = Fake(120); DispatchQueue.global().asyncAfter(deadline: .now() + 0.04) { v.stop() }; let r = code(wait { try await v.run(s, win: 1, size: .zero) }); usleep(60_000); t("录屏开到一半喊停就真的关掉 \(r)", r == "停了" && !v.running && !s.open) }
    do { let v = Live(), s = Fake(bad: true); let r = code(wait { try await v.run(s, win: 1, size: .zero) }); t("录屏开不起来不留尾巴 \(r)", r == "x" && !v.running) }
    do { let v = Live(), a = Fake(), b = Fake(); _ = wait { try await v.run(a, win: 1, size: .zero) }; v.take(frame(10), from: a); let one = v.frames; _ = wait { try await v.run(b, win: 2, size: .zero) }; v.take(frame(200), from: a); v.take(frame(10), from: b); usleep(30_000)
      t("换窗口以后，上一个窗口的尾巴帧不算 \(one) \(v.frames)", one == 1 && v.frames == 1 && v.lastChange == 0 && !a.open && b.open); v.over(b); t("被系统收回就不算在看", !v.running); v.take(frame(1), from: b); t("收回以后的帧不要", v.frames == 1); v.stop() }
    // 十、系统服务一直不回话：到点就放手，喊停马上放手
    do { let s = mono(), r = code(wait { try await within(150, "测试") { try await Task.sleep(nanoseconds: 3_000_000_000) } }), a = mono() - s; var halted = false; DispatchQueue.global().asyncAfter(deadline: .now() + 0.1) { halted = true }; let s2 = mono(), r2 = code(wait { try await within(3000, "测试", stopped: { halted }) { try await Task.sleep(nanoseconds: 3_000_000_000) } }), b = mono() - s2
      t("系统不回话不跟着卡死 \(r) \(Int(a)) \(r2) \(Int(b))", r == "no_reply" && a < 1000 && r2 == "停了" && b < 1000) }

    // 十一、对方不读回复：收请求的线程不跟着堵；退出前等一小会儿就走
    do { var p: [Int32] = [0, 0]; pipe(&p); let o = Out(p[1]), big = Data(repeating: 65, count: 300_000), s = mono(); o.put(big, wait: false); for _ in 0..<1200 { o.put(Data("x\n".utf8), wait: false, spare: true) }; let used = mono() - s, more = o.put(Data("x\n".utf8), wait: false, spare: true), must = o.put(Data("y\n".utf8), wait: false), f = o.flush(100); t("回复没人读也不堵，有编号的不丢 \(Int(used))", used < 500 && !more && must && !f)
      var got = 0, b = [UInt8](repeating: 0, count: 65536); while got < 300_000 + 1000 * 2 { let k = Darwin.read(p[0], &b, b.count); if k <= 0 { break }; got += k }; t("对方又开始读，一条不少 \(got)", got == 300_000 + 1000 * 2 && o.flush(1000)); close(p[0]); close(p[1]) }
    // 十二、收消息：超长的扔掉、后面的照收，最后一行没换行也算
    do { var p: [Int32] = [0, 0]; pipe(&p); let w = p[1]; DispatchQueue.global().async { for s in ["{}\n", String(repeating: "x", count: 300_000) + "\n", "\n", "ok\n", "tail"] { let b = Array(s.utf8); var i = 0; while i < b.count { i += write(w, Array(b[i...]), b.count - i) } }; close(w) }
      let l = Lines(p[0], most: 100_000); var got: [String] = []; while let g = l.next() { if case .line(let b) = g { got.append(String(decoding: b, as: UTF8.self)) } else { got.append("长") } }; t("超长消息不装进内存、不误伤后面的 \(got)", got == ["{}", "长", "", "ok", "tail"]); close(p[0]) }
    t("结果里有无穷大也不崩，别的照样交出去", ((MCPServer.text(["scale": Double.infinity, "ok": 1])["content"] as? [[String: Any]])?.first?["text"] as? String ?? "") == #"{"ok":1,"scale":null}"#); let o = Once(); t("同一个框只认第一次回答", o.first() && !o.first())

    // 急停和监听
    do { let e = Esc(); let off = [e.hit(0), e.hit(100)]; e.arm(true); t("连按两次 Esc", off == [false, false] && !e.hit(5000) && e.hit(5600) && !e.hit(5700) && !e.hit(6701) && e.hit(7701)) }
    do { let ear = Tap { _ in }; if ear.start() { ear.hurt(false); let a = ear.alive; ear.hurt(true); let b = ear.alive; usleep(50_000); t("监听被停掉、弄坏都能自己接上", a && b && ear.alive) } else { skip("监听被停掉、弄坏都能自己接上（没有权限开监听）") } }
    // 批注：很长的线不能把主线程卡住（“停”和连按 Esc 都在主线程上），擦出来的结果和原来一样
    do { let zig = (0..<2000).map { CGPoint(x: $0 % 2 == 0 ? 0 : 1400, y: Double($0) / 2) }, q = CGPoint(x: 700, y: 500), s = mono(), f = MainActor.assumeIsolated { Overlay.fine(zig, q, 12) }, ms = mono() - s, line = [CGPoint(x: 0, y: 0), CGPoint(x: 300, y: 0)], keep = { (a: [CGPoint]) in a.filter { hypot($0.x - 150, $0.y) > 12 }.map(\.x) }
      let (one, two) = MainActor.assumeIsolated { (Overlay.fine(line, CGPoint(x: 150, y: 0), 12), Overlay.dense(line, 3)) }; t("长线擦一下不卡 \(f.count) 点 \(Int(ms)) 毫秒", f.count < 40_000 && ms < 300 && keep(one) == keep(two) && MainActor.assumeIsolated { Overlay.off(CGPoint(x: 5, y: 7), .zero, CGPoint(x: 10, y: 0)) == 7 && Overlay.off(CGPoint(x: -3, y: 4), .zero, CGPoint(x: 10, y: 0)) == 5 && Overlay.fine([], .zero, 1).isEmpty }) }

    // 十三、崩溃松键：真的起一个守护进程，本体的管道一断，它得把还按着的都松开（写进文件，不真发）
    do { let f = tmp.appendingPathComponent("guard").path; try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true); setenv("DESKPILOT_GUARD_DRY", f, 1); for s in ["+L", "+K55", "+K0", "-K0", "+K40", "^K40", "+K41", "^K41", "?+K41", "?-K41", "+K42", "?+K42"] { Guard.note(s) }; usleep(300_000); let early = FileManager.default.fileExists(atPath: f); Guard.cut(); var got = ""; for _ in 0..<100 where got.isEmpty { usleep(30_000); got = (try? String(contentsOfFile: f, encoding: .utf8)) ?? "" }; unsetenv("DESKPILOT_GUARD_DRY"); t("本体一断，守护把还按着的松开「\(got)」", !early && got == "L K55")
      var rest = ""; for _ in 0..<100 where !rest.hasSuffix("end\n") { usleep(30_000); rest = (try? String(contentsOfFile: f + ".later", encoding: .utf8)) ?? "" }; t("交给他的不当场松；听到他松了手才补，没听到的、他还按着的不动「\(rest.replacingOccurrences(of: "\n", with: "，"))」", rest == "K41\nK41\nK41\nend\n") }
    #endif
  }
}

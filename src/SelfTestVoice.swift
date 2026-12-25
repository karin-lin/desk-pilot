// 自检：语音状态、任务存档（不碰麦克风、不碰屏幕）。后半段是测试遥控，只编进测试版。
import AVFoundation

// 只会说一句话的假识别器：只验证流程，不验证识别
private final class Parrot: Transcriber {
  var got: (String) -> Void = { _ in }; let text: String; init(_ t: String) { text = t }
  func feed(_ s: [Float]) {}
  func settle() async -> (String, [String]) { (text, []) }
  func close() async throws -> String { text }
  func cancel() async {}
}

extension SelfTest {
  private static func calm(_ s: Double) -> [Float] { [Float](repeating: 0, count: Int(s * 16000)) }
  // 像嗓音的声音：140Hz 加泛音，一秒起伏四次。不是真人，只算模拟
  private static func talk(_ s: Double) -> [Float] { (0..<Int(s * 16000)).map { let x = Float($0) / 16000 * 2 * .pi; return 0.12 * (0.6 + 0.4 * sin(x * 4)) * (sin(x * 140) + 0.6 * sin(x * 280) + 0.4 * sin(x * 420)) } }
  private static func noise(_ s: Double, _ a: Float) -> [Float] { var r: UInt32 = 7; return (0..<Int(s * 16000)).map { _ in r = r &* 1664525 &+ 1013904223; return (Float(r >> 8) / Float(1 << 23) - 1) * a } } // 固定种子，每次一样
  private static func until(_ s: Double = 3, _ c: () -> Bool) -> Bool { let e = Date().addingTimeInterval(s); while !c(), Date() < e { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)) }; return c() }

  static func voice(_ t: (String, Bool) -> Void) {
    for s in ["停", "停下", "停一下。", "别动！", "Stop", "stop it", "ストップ", "止めて。", "啊，停一下", "停，先别发", "婷婷婷"] { t("stop \(s)", Words.isStop(s, settled: false)) }
    for s in ["不要停", "听一下", "听一下这首歌", "嗯", "改成红色", "你说停的时候", ""] { t("not stop \(s)", !Words.isStop(s, settled: false)) }
    for s in ["听一下。", "听", "婷婷", "请一下", "Stol", "快停下。", "先停一下", "赶紧停"] { t("homophone \(s)", Words.isStop(s, settled: true)) }
    for s in ["先停掉音乐再改标题", "婷婷的消息回一下", "快停车场在哪"] { t("not stop, whole \(s)", !Words.isStop(s, settled: true)) }
    t("alternatives", Words.isStop("有一下", ["有一下", "停一下"], settled: true) && !Words.isStop("把标题改成红色", ["停一下"], settled: true) && !Words.isStop("听一下这首歌", settled: true))
    for (s, b, p, w) in [("停", true, false, Words.Heard.stop), ("停", false, false, .ignore), ("嗯", true, false, .ignore), ("啊", false, false, .ignore), ("you", false, false, .ignore), ("", true, false, .ignore), ("改成红色的", true, false, .say("改成红色的")), ("打开计算器", false, false, .say("打开计算器")),
      ("暂停", true, false, .pause), ("继续", true, true, .resume), ("暂停播放音乐", true, false, .say("暂停播放音乐")), ("行", false, false, .ignore), ("继续", true, false, .say("继续"))] { t("route \(s) busy=\(b) paused=\(p)", Words.route(s, busy: b, paused: p) == w) }

    func hear(_ s: [Float], once: Bool = false) -> String { var e = Ear(once: once), o = ""; for i in stride(from: 0, to: s.count, by: 1600) { for x in e.take(Array(s[i..<min(i + 1600, s.count)])) { switch x { case .begin: o += "B"; case .pause: o += "p"; case .back: o += "b"; case .end: o += "E"; case .silent: o += "S"; case .full: o += "F"; case .audio: break } } }; return o }
    t("three sentences", hear(calm(1) + talk(0.6) + calm(1.2) + talk(0.6) + calm(1.2) + talk(0.6) + calm(1.2)) == "BpEBpEBpE")
    t("pause inside a sentence", hear(calm(0.6) + talk(0.6) + calm(0.5) + talk(0.6) + calm(1.2)) == "BpbpE")
    t("one shot ends once", hear(calm(0.6) + talk(0.6) + calm(1.2) + talk(0.6) + calm(1.2), once: true) == "BpE")
    t("one shot long speech keeps listening", hear(calm(0.6) + talk(60) + calm(1.2), once: true) == "BEBpE"); t("one shot gives up after three minutes", hear(calm(0.6) + talk(200) + calm(1.2), once: true) == "BEBEBEBF")
    t("one shot nobody spoke", hear(calm(7.5), once: true) == "S")
    t("white noise", hear(noise(4, 0.1)) == ""); t("loud noise burst", hear(calm(1) + noise(1, 0.3) + calm(1)) == "")
    t("clicks", hear((0..<12).flatMap { _ in noise(0.012, 0.5) + calm(0.2) }) == "")
    t("speech over noise", hear(zip(noise(4, 0.02), calm(1.5) + talk(1) + calm(1.5)).map(+)) == "BpE")

    func say(_ w: String, busy: Bool) -> ([String], Int) { let v = Voice(); var heard: [String] = [], stops = 0, done = false; let l = NSLock()
      v.make = { FileSource(calm(0.6) + talk(0.6) + calm(1.2), fast: true) }; v.transcriber = { _, _ in Parrot(w) }; v.busy = { busy }
      v.heard = { x in l.withLock { heard.append(x) } }; v.stopNow = { l.withLock { stops += 1 } }; v.ended = { l.withLock { done = true } }
      Task.detached { await v.start(lang: "zh-CN", keep: false) }; _ = until { l.withLock { done } }; t("one shot really closes \(w)", until(1) { v.state == .off }); return l.withLock { (heard, stops) } }
    var r = say("停一下", busy: true); t("barge-in stops once, not a task", r.0 == [] && r.1 == 1)
    r = say("改成红色", busy: true); t("other words pass through", r.0 == ["改成红色"] && r.1 == 0)
    r = say("打开计算器", busy: false); t("idle speech", r.0 == ["打开计算器"] && r.1 == 0)

    let v = Voice(); var src: [FileSource] = []; v.make = { let s = FileSource(); src.append(s); return s }; v.transcriber = { _, _ in Parrot("") }
    t("voice starts off", v.state == .off); Task.detached { await v.start(lang: "zh-CN", keep: true) }; t("voice listening", until { v.state == .listening }); usleep(150_000)
    v.mute(); let n = FileSource.blocks; t("mute stops capture", v.state == .muted && src.last?.running == false); usleep(250_000); t("no audio while muted", FileSource.blocks == n)
    Task.detached { await v.unmute() }; t("unmute", until { v.state == .listening }); v.close(); t("close", v.state == .off && !src.contains { $0.running })

    // 真引擎、假输入：离线渲染，不碰任何声音设备。只证明“停引擎、拆监听”这段代码有效，不等于测过真麦克风
    let e = AVAudioEngine(), p = AVAudioPlayerNode(); var got = 0
    do { try e.enableManualRenderingMode(.offline, format: pcm16k, maximumFrameCount: 4096); e.attach(p); e.connect(p, to: e.mainMixerNode, format: pcm16k)
      func pull() throws { let b = AVAudioPCMBuffer(pcmFormat: pcm16k, frameCapacity: 16000)!, o = AVAudioPCMBuffer(pcmFormat: e.manualRenderingFormat, frameCapacity: 4096)!; b.frameLength = 16000; p.scheduleBuffer(b, completionHandler: nil); p.play(); for _ in 0..<4 { _ = try e.renderOffline(4096, to: o) }; usleep(60_000) }
      let s = MicSource { (e, p) }; try s.start { _ in got += 1 }; try pull(); t("engine tap works", s.running && got > 0)
      s.stop(); let k = got; t("engine stopped", !s.running && !e.isRunning); try e.start(); try pull(); t("tap removed", got == k); e.stop()
    } catch { t("offline engine \(error)", false) }

    let fm = FileManager.default, d = fm.temporaryDirectory.appendingPathComponent("deskpilot-selftest-\(getpid())"), f = d.appendingPathComponent("tasks.json"); defer { try? fm.removeItem(at: d) }
    var a: Tasks? = Tasks(d); let long = String(repeating: "很长的指令\n", count: 20), x = a!.add("第一件"), y = a!.add(long), z = a!.add("第三件")
    t("queue order", a!.queue.map(\.id) == [x.id, y.id, z.id] && a!.next?.id == x.id); t("title 40", y.title.count == 40 && !y.title.contains("\n"))
    a!.set(x.id, .running); a!.set(y.id, .running); a!.set(y.id, .paused); t("second instance does not touch the archive", Tasks(d).trouble != nil && a!.jobs.filter(\.live).count == 2)
    a = nil; let b = Tasks(d) // 等于程序没来得及收尾就没了
    t("reopen: running and paused become cut", b.jobs.filter { $0.state == .cut && $0.text == nil }.count == 2); t("reopen: queue waits for a click", b.next == nil && b.held && b.queue.map(\.id) == [z.id] && b.queue[0].text == "第三件")
    b.set(x.id, .running); t("finished stays finished", b.jobs.first { $0.id == x.id }?.state == .cut); b.hold(false); t("click releases the queue", b.next?.id == z.id)
    for i in 0..<60 { let j = b.add("旧 \(i)"); b.set(j.id, .running); b.set(j.id, .done) }; t("keeps 50", b.recent.count == 50 && b.recent[0].title == "旧 59" && b.queue.count == 1); t("done keeps only the title", b.recent.allSatisfy { $0.text == nil })
    t("0600", ((try? fm.attributesOfItem(atPath: f.path))?[.posixPermissions] as? Int) == 0o600 && !fm.fileExists(atPath: d.appendingPathComponent(".tasks.tmp").path))
    let c = d.appendingPathComponent("bad"); try? fm.createDirectory(at: c, withIntermediateDirectories: true); try? Data("{半截".utf8).write(to: c.appendingPathComponent("tasks.json"))
    let g = Tasks(c); t("broken archive is kept aside", g.trouble != nil && g.jobs.isEmpty && ((try? fm.contentsOfDirectory(atPath: c.path)) ?? []).contains { $0.hasPrefix("tasks-坏了") })
    for m in ["没有叫“机密”的窗口，有：甲、乙", "输入后核对不上，现在是“机密”", "机密 在永久禁止名单里", "机密"] { t("log code only \(m)", Trace.code(m).allSatisfy { $0.isASCII && ($0.isLowercase || $0 == "_") }) }
  }
}

#if TESTING
import AppKit
import Combine

// 照剧本回答，不花额度。剧本一行一个 {"after": 秒, "reply": {…}}；步骤里写 name 就去最新列表里按名字找编号
final class Script: Thinker {
  static var rows: [[String: Any]] = []; private static var at = 0; private static let turn = NSLock()
  private var wait: CheckedContinuation<String, Error>?; private let lock = NSLock()
  private func give(_ r: Result<String, Error>) { let w: CheckedContinuation<String, Error>? = lock.withLock { let x = wait; wait = nil; return x }; w?.resume(with: r) }
  func ask(_ text: String, image: Data?) async throws -> String {
    let (n, row): (Int, [String: Any]) = Self.turn.withLock { let n = Self.at; Self.at += 1; return (n, n < Self.rows.count ? Self.rows[n] : [:]) }
    Remote.out(["ev": "prompt", "n": n, "text": text])
    var j = row["reply"] as? [String: Any] ?? ["steps": [], "done": true, "ok": true, "say": "好了"]
    j["steps"] = (j["steps"] as? [[String: Any]] ?? []).map { s -> [String: Any] in var s = s
      if s["id"] == nil, let w = s["name"] as? String, let r = text.range(of: "(?m)^\\d+(?=: \\w+\\S* \"\(NSRegularExpression.escapedPattern(for: w))\")", options: .regularExpression) { s["id"] = Int(text[r]) }; return s }
    let s = String(decoding: try JSONSerialization.data(withJSONObject: j), as: UTF8.self), after = row["after"] as? Double ?? 0.2
    return try await withCheckedThrowingContinuation { c in lock.withLock { wait = c }; DispatchQueue.global().asyncAfter(deadline: .now() + after) { self.give(.success(s)) } } }
  func abandon() { give(.failure(CancellationError())) }
  func close() {}
}

// 测试遥控：标准输入一行一个命令，标准输出一行一个事件。不注册快捷键、不弹小窗、不抢焦点，声音只来自文件
@MainActor final class Remote {
  static var shared: Remote?; nonisolated(unsafe) private static var mic: FileSource?; private nonisolated static let ink = NSLock()
  nonisolated static func out(_ x: [String: Any]) { var y = x; y["t"] = mono(); if let b = try? JSONSerialization.data(withJSONObject: y, options: .sortedKeys) { ink.withLock { FileHandle.standardOutput.write(b + Data([10])) } } }
  private static let veiled = Agent.veiled
  private let d: Main, lab: Bool; private var m: Model { d.m }; private var subs: [Any] = []
  init(_ d: Main, lab: Bool, script: String?) {
    self.d = d; self.lab = lab; d.quietly = true; d.m.shy = true; Hand.backgroundOnly = true; m.talk = false; let v = d.m.voice
    if let script { Script.rows = ((try? String(contentsOfFile: script, encoding: .utf8)) ?? "").split(separator: "\n").compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }; Agent.think = { _, _ in Script() } }
    v.make = { let s = FileSource(); s.began = { Remote.out(["ev": "clip", "at": $0]) }; Remote.mic = s; return s }
    let c = v.changed, s = v.stopNow, h = v.heard, f = v.failed
    v.changed = { Remote.out(["ev": "mic", "state": v.state.rawValue]); c() }; v.stopNow = { s(); Remote.out(["ev": "stop"]) }; v.heard = { Remote.out(["ev": "heard", "text": $0]); h($0) }; v.failed = { Remote.out(["ev": "failed", "text": $0]); f($0) }
    subs = [m.$busy.sink { Remote.out(["ev": "busy", "on": $0]) }, m.$hold.sink { Remote.out(["ev": "hold", "is": $0.rawValue]) }]
    d.ready = { Remote.out(["ev": "ready", "pid": getpid()]); Thread.detachNewThread { while let l = readLine() { onMain { self.run(l) } }; onMain { NSApp.terminate(nil) } } }
  }
  private var target: NSRunningApplication? { lab ? NSRunningApplication.runningApplications(withBundleIdentifier: "com.karin.desklab").first : nil } // 绝不拿真的前台 App 当目标
  private func run(_ line: String) {
    let p = line.split(separator: " ", maxSplits: 1).map(String.init), x = p.count > 1 ? p[1] : ""; m.front = target; defer { m.front = target }
    switch p.first ?? "" {
    case "type": m.input = x
    case "enter": m.submit()
    case "cmdenter": m.submit(queue: true)
    case "mic": m.toggleVoice()
    case "talk": m.talk = x == "on"
    case "play": do { try Self.mic?.play(URL(fileURLWithPath: x)) } catch { Self.out(["ev": "failed", "text": "\(error)"]) }
    case "mute", "unmute": m.toggleMute()
    case "pause": m.pause()
    case "resume": m.resume()
    case "stop": m.stop()
    case "end": m.leave()
    case "go": m.runQueue()
    case "latch": Latch.set()
    case "veil": let v = Self.veiled; Agent.veiled = x == "on" ? { _ in true } : v
    case "away": m.away()
    case "grant": m.agent.pretendAllowed(x)
    case "unlock": m.unlock()
    case "answer": m.ask?.answer(Int(x) ?? 0)
    case "show": m.shy = false; d.show(focus: x == "focus")
    case "hide": d.hide()
    case "shy": m.shy = x != "off"
    case "key": let k: (UInt16, NSEvent.ModifierFlags, String) = x == "esc" ? (53, [], "\u{1b}") : x == "cmd+return" ? (36, .command, "\r") : (36, [], "\r")
      if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: k.1, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: d.panel.windowNumber, context: nil, characters: k.2, charactersIgnoringModifiers: k.2, isARepeat: false, keyCode: k.0) { NSApp.postEvent(e, atStart: false) }
    case "dump": onMain { Self.out(self.dump()) }
    case "quit": NSApp.terminate(nil)
    default: Self.out(["ev": "failed", "text": "不认识的命令 \(line)"]) } }
  private func dump() -> [String: Any] {
    func j(_ a: [Job]) -> [[String: Any]] { a.map { ["title": $0.title, "state": $0.state.rawValue, "note": $0.note, "run": $0.run ?? ""] } }
    let w = d.item.button?.window?.frame ?? .zero, top = NSScreen.screens.first?.frame.maxY ?? 0
    return ["ev": "dump", "iconRect": [w.minX, top - w.maxY, w.width, w.height], "mic": m.mic.rawValue, "running": Self.mic?.running ?? false, "blocks": FileSource.blocks, "icon": d.item.button?.toolTip ?? "", "busy": m.busy, "hold": m.hold.rawValue, "input": m.input, "partial": m.partial, "status": m.status, "lines": m.lines.map(\.text), "result": m.result?.0 ?? "", "ok": m.result?.1 ?? false, "locked": m.locked,
      "queue": j(m.tasks.queue), "recent": j(m.tasks.recent), "held": m.tasks.held, "visible": d.panel.isVisible, "key": d.panel.isKeyWindow, "win": d.panel.windowNumber, "asking": m.ask != nil, "grants": m.agent.granted, "session": m.agent.session] }
}
#endif

import AppKit
let a = CommandLine.arguments
func opt(_ k: String) -> String? { a.firstIndex(of: k).flatMap { a.indices.contains($0 + 1) ? a[$0 + 1] : nil } }
if a.contains("--selftest") { exit(SelfTest.run(opt("--selftest").flatMap { $0.hasPrefix("-") ? nil : $0 }) ? 0 : 1) }
if let f = opt("--voice-file") { // 拿音频文件走一遍整条语音流水线。默认只听第一句；--every 一句一行，并写出会被当成什么
  setvbuf(stdout, nil, _IOLBF, 0); let v = Voice(), t0 = Date(), every = a.contains("--every"), busy = a.contains("--busy")
  v.make = { try FileSource(URL(fileURLWithPath: f), fast: true) }; v.busy = { busy }; v.stopNow = { print("stop") }; v.ended = { exit(0) }; v.failed = { print("error: \($0)"); exit(1) }
  v.heard = { print("text: \($0)  (\(String(format: "%.2f", Date().timeIntervalSince(t0)))s)" + (every ? "  \(Words.route($0, busy: busy, paused: false))" : "")) }
  Task { await v.start(lang: opt("--lang") ?? "zh-CN", keep: every) }; RunLoop.main.run()
}
#if TESTING
if let dir = opt("--render") { MainActor.assumeIsolated { Render.all(dir) }; exit(0) } // 把小条和小窗的几种样子画成图片，不上屏幕
if let t = opt("--task") { // 命令行测试：只有 --allow 列出的 App 会放行，危险动作一律拒绝（除非 --yes-risky）
  Hand.backgroundOnly = !a.contains("--front")
  setvbuf(stdout, nil, _IOLBF, 0)
  let ok = Set((opt("--allow") ?? "").split(separator: ",").map(String.init)), ag = Agent()
  ag.log = { print($1 ? "  ·" : "  ✗", $0) }
  ag.confirm = { q, o, _ in let yes = ok.contains { q.hasPrefix("要操作「\($0)」") } || (a.contains("--yes-risky") && !q.hasPrefix("要操作")); print("  ? \(q.replacingOccurrences(of: "\n", with: " ")) -> \(yes ? o[0] : o.last!)"); return yes ? 0 : o.count - 1 }
  let esc = Esc(); esc.arm(true); let ear = Tap { if $0.key == 53, esc.hit() { ag.stop() }; if $0.switches { Front.shared.hinted() }; ag.reins.human($0.scope, $0.by, at: $0.at) }; ear.missed = { ag.reins.blind($0) }; ag.reins.sees = { ear.clear }; if !Hand.backgroundOnly { _ = ear.start() } // 听得见人才许动真鼠标真键盘
  if let s = opt("--stop-after").flatMap(Double.init) { DispatchQueue.global().asyncAfter(deadline: .now() + s) { ag.stop() } }
  if let n = opt("--stop-at-step").flatMap(Int.init) { var k = 0; ag.log = { print($1 ? "  ·" : "  ✗", $0); k += 1; if k == n { ag.stop() } } }
  if let w = opt("--say-after"), let s = opt("--say") { DispatchQueue.global().asyncAfter(deadline: .now() + (Double(w) ?? 1)) { print("  > 插话：\(s)"); ag.interject(s) } }
  Task.detached { let r = await ag.run(t, front: NSWorkspace.shared.frontmostApplication); print("\(r.ok ? "OK" : "NOT-OK") \(String(format: "%.2f", r.seconds))s \(r.rounds) rounds | \(r.say)"); ag.reset(); exit(r.ok ? 0 : 1) }
  RunLoop.main.run()
}
#endif
let app = NSApplication.shared; MainActor.assumeIsolated { Keys.watch() }; Hand.brisk()
Controller.labOnly = a.contains("--lab-only"); Controller.only = Controller.onlyList(a)
#if TESTING
Safety.labStrict = a.contains("--strict"); Perm.fakeNoAX = a.contains("--fake-no-ax"); Perm.fakeNoScreen = a.contains("--fake-no-screen")
#endif
if a.contains("--mcp") { MainActor.assumeIsolated { let d = MCPServer(); app.delegate = d; app.setActivationPolicy(.accessory); withExtendedLifetime(d) { app.run() } }; exit(0) }
let dir = opt("--tasks-dir").map { URL(fileURLWithPath: $0) } // 任务存档和运行记录换个地方放，测试用
if let dir { Trace.out = dir.appendingPathComponent("runs") }
MainActor.assumeIsolated { let d = Main(dir)
  #if TESTING
  d.auto = opt("--gui-task")
  if a.contains("--remote") { guard dir != nil else { print("--remote 必须带 --tasks-dir"); exit(2) }; Remote.shared = Remote(d, lab: a.contains("--lab"), script: opt("--script")) }
  #endif
  app.delegate = d; app.setActivationPolicy(.accessory); withExtendedLifetime(d) { app.run() } }

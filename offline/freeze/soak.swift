import AppKit
// 长跑：同一个小窗不重开，连着做几百件事，中间随便打断。看两样：每件都收得了场；内存、线程、句柄、存档不跟着件数涨
struct Dice { var s: UInt64; mutating func roll(_ n: Int) -> Int { s = s &* 6364136223846793005 &+ 1442695040888963407; return Int((s >> 33) % UInt64(n)) } }
struct Load { var mb = 0.0, threads = 0, files = 0, disk = 0
  static func now(_ dir: String) -> Load { var o = Load(); var i = task_vm_info_data_t(), n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    _ = withUnsafeMutablePointer(to: &i) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n) } }; o.mb = Double(i.phys_footprint) / 1_048_576
    var l: thread_act_array_t?, k: mach_msg_type_number_t = 0; if task_threads(mach_task_self_, &l, &k) == KERN_SUCCESS, let l { o.threads = Int(k); for j in 0..<Int(k) { mach_port_deallocate(mach_task_self_, l[j]) }; vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: l)), vm_size_t(Int(k) * MemoryLayout<thread_t>.stride)) }
    o.files = (0..<2048).filter { fcntl(Int32($0), F_GETFD) >= 0 }.count
    if let e = FileManager.default.enumerator(atPath: dir) { while let _ = e.nextObject() { o.disk += (e.fileAttributes?[.size] as? Int) ?? 0 } }; return o }
  var s: String { String(format: "%.1f MB，线程 %d，句柄 %d，存档 %d KB", mb, threads, files, disk / 1024) } }
@MainActor func soak(_ n: Int, _ seed: UInt64) async {
  let dir = CommandLine.arguments[1]; var die = Dice(s: seed &* 77 &+ 5); final class Mind { var kind = "", step = 0 }; let mind = Mind()
  let r = Rig { _, t, _ in
    if t.contains("Task from the owner: ") || t.contains("New task from the owner: ") { mind.step = 0; mind.kind = String(t.components(separatedBy: "owner: ").last!.prefix(30)) }; mind.step += 1
    if t.contains("The owner just said: ") { mind.kind = "点第三个"; mind.step = 1 }
    if mind.kind.hasPrefix("往下找") { return mind.step > 6 ? enough : reply([slide], done: false) }
    if mind.step > 1 { return enough }; return reply([pick(t, mind.kind.hasPrefix("点第三个") ? 2 : 1)]) }
  let roll = Roll(r.w), m = r.m; r.yes(); await hearOn(r, Cue([]), Tape()); var bad: [String: Int] = [:], tally: [String: Int] = [:], first: Load?, slow = 0.0
  func no(_ s: String, _ i: Int, _ k: String) { bad[s, default: 0] += 1; if bad[s]! <= 2 { print("✗ 第 \(i) 件「\(k)」\(s)：\(String(r.why().prefix(900)))") } }
  for i in 0..<n {
    let kinds = ["做完", "停了接着说", "点停", "暂停再继续", "改口", "他动鼠标", "排两件", "一声响"], k = kinds[die.roll(kinds.count)]; tally[k, default: 0] += 1; r.wipe(); roll.nudge(0); let hits = roll.hits.count, at = 1 + die.roll(3), t0 = DispatchTime.now().uptimeNanoseconds; var stopped = -1, once = Once()
    func atScroll(_ f: @escaping () -> Void) { once = Once(); let base = roll.down, o = once; roll.moved = { _ in if roll.down - base >= at, o.first() { f() } } }
    switch k {
    case "做完": r.start("点第二个")
    case "排两件": r.start("往下找木屋"); r.start("点第二个")
    case "停了接着说": var t: VoiceRoute.Ticket?; atScroll { t = r.w.route.begin(); r.w.route.receive(t!, "停", busy: true); stopped = Seam.clock }; r.start("往下找木屋"); _ = await r.until(5) { t != nil || !m.busy }; await r.pass(UInt64(die.roll(30))); if let t { let b = m.agent.running; elsewhere { r.w.route.receive(t, cry, busy: b, final: true) } } else { no("没滚到就完了", i, k) }
    case "点停": let g = Once(); atScroll { DispatchQueue.main.async { if g.first() { m.stop(); stopped = Seam.clock } } }; r.start("往下找木屋"); _ = await r.until(5) { stopped >= 0 || !m.busy }
    case "暂停再继续": var hit = false; atScroll { DispatchQueue.main.async { m.pause(); hit = true } }; r.start("往下找木屋"); _ = await r.until(5) { hit || !m.busy }; await r.pass(UInt64(die.roll(20))); m.resume()
    case "改口": var t: VoiceRoute.Ticket?; atScroll { t = r.w.route.begin(); r.w.route.receive(t!, "改成", busy: true) }; r.start("往下找木屋"); _ = await r.until(5) { t != nil || !m.busy }; await r.pass(UInt64(die.roll(20))); if let t { let b = m.agent.running; elsewhere { r.w.route.receive(t, "改成点第三个", busy: b, final: true) } }
    case "他动鼠标": var hit = false; atScroll { Hook.later { r.w.agent.reins.human(.all, "mouse down", at: CGPoint(x: 1200, y: 600)); hit = true } }; r.start("往下找木屋"); _ = await r.until(5) { hit || !m.busy }; await r.pass(10); VT.add(5000)
    default: var t: VoiceRoute.Ticket?; atScroll { t = r.w.route.begin() }; r.start("往下找木屋"); _ = await r.until(5) { t != nil || !m.busy }; await r.pass(UInt64(die.roll(30))); if let t { let b = m.agent.running; elsewhere { r.w.route.receive(t, "", busy: b, final: true) } } }
    // 收场：都要自己做完；停在暂停上的（他动了鼠标、交不进去的话）点一次继续
    await r.pass(6); var y = await r.until(8) { !m.busy || m.hold == .yes }; if m.busy, m.hold == .yes { m.resume(); VT.add(5000); y = await r.until(8) { !m.busy } }
    if !y { no("8 秒还没收场", i, k); m.stop(); if !(await r.idle(3)) { no("点停也停不下来", i, k); break } }
    if k == "停了接着说" { _ = await r.until(4) { roll.hits.count > hits && !m.busy } }
    if k == "排两件" { _ = await r.until(4) { roll.hits.count > hits && !m.busy } }
    if m.hold != .no { no("做完了还挂着暂停", i, k); m.resume() }; if m.ask != nil { no("做完了还弹着框", i, k) }; if case .free = m.agent.floor.state() {} else { no("做完了还在等他说话", i, k); m.agent.floor.clear() }
    if stopped >= 0, roll.downs(after: stopped) > 0 { no("喊停以后还往下滚", i, k) }; if !Seam.leaks.isEmpty { no("有真调用漏出来", i, k); break }
    if ["做完", "停了接着说", "改口", "排两件"].contains(k), roll.hits.count != hits + 1 { no("该点一次，点了 \(roll.hits.count - hits) 次", i, k) }
    roll.moved = { _ in }; m.input = ""; slow = max(slow, Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9)
    if i % max(1, n / 12) == 0 || i == n - 1 { let l = Load.now(dir); if i >= n / 4, first == nil { first = l }; print("第 \(i) 件：\(l.s)，小窗里 \(m.lines.count) 行，任务 \(m.tasks.jobs.count) 件") } }
  await r.pass(200); let z = Load.now(dir), a = first ?? z; print("各种打断：\(tally.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: "，"))；最慢一件 \(String(format: "%.1f", slow)) 秒")
  print("后四分之三涨了：\(String(format: "%.1f", z.mb - a.mb)) MB，线程 \(z.threads - a.threads)，句柄 \(z.files - a.files)，存档 \((z.disk - a.disk) / 1024) KB")
  let kinds = bad.sorted { $0.key < $1.key }; for (s, c) in kinds { print("✗ \(s)：\(c) 次") }; print(bad.isEmpty ? "过 \(n) 没过 0" : "没过 \(bad.values.reduce(0, +))"); await r.end(); exit(bad.isEmpty ? 0 : 1) }

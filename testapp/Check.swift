import SwiftUI
// 无界面自检：和测试 App 同一份代码，只换掉入口。不开窗口、不碰麦克风，在笼子里跑
@main enum Check { @MainActor static var good = 0, bad = 0
  @MainActor static func ok(_ n: String, _ c: Bool, _ x: @autoclosure () -> String = "") { if c { good += 1; print("  ✓ \(n)") } else { bad += 1; print("  ✗ \(n) \(x())") } }
  @MainActor static func until(_ s: Double, _ c: () -> Bool) async -> Bool { let e = Date().addingTimeInterval(s); while !c(), Date() < e { try? await Task.sleep(nanoseconds: 2_000_000) }; return c() }
  @MainActor static func pass(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
  @MainActor static func shot(_ l: Lab, _ f: String) { let r = ImageRenderer(content: LabView(l).background(Color.white).environment(\.colorScheme, .light)); r.scale = 2; if let i = r.cgImage, let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: f) as CFURL, "public.png" as CFString, 1, nil) { CGImageDestinationAddImage(d, i, nil); print("  图 \(CGImageDestinationFinalize(d))") } else { print("  图没画出来") } }
  @MainActor static func main() async { setvbuf(stdout, nil, _IOLBF, 0); alarm(100); let base = URL(fileURLWithPath: CommandLine.arguments[1]), mode = CommandLine.arguments[2]; var l = Lab(base.appendingPathComponent("1"))
    func story() -> String { "滚 \(l.board.downs)/\(l.board.ups) 点 \(l.board.hits.map { Board.name($0.row) }) 应点 \(Board.name(l.board.second)) 忙 \(l.m.busy) 停 \(l.m.hold) 结果 \(l.m.result as Any) 框「\(l.m.input)」 状态 \(l.m.status) 小窗 \(l.m.lines.map(\.text)) 流水 \(l.notes.suffix(30).map(\.text))" }
    func again() { l.bye(); l.w.bye(); l = Lab(base.appendingPathComponent(UUID().uuidString)) }
    if mode == "main" {
      await pass(0.5); var refused = ""; do { try await MicSource().permit() } catch { refused = "\(error)" }
      ok("刚打开：麦克风关、没任务、一个动作都没有", l.m.mic == .off && !Lab.mic && !l.m.busy && l.notes.isEmpty && Seam.lands.isEmpty, story()); ok("没点过“打开麦克风”：代码自己要开也开不了", refused.contains("麦克风没开"), refused); shot(l, base.appendingPathComponent("刚打开.png").path)
      l.begin(); let y = await until(8) { l.board.downs >= 3 }; l.say(Lab.cry); await pass(0.2); let d0 = l.board.downs; let h = await until(6) { !l.board.hits.isEmpty }; await pass(1.5)
      ok("滚着时说“停，往回一点，点第二个”：不再往下滚，往回一次，点中看得见的第二行，只点一次", y && h && l.board.downs == d0 && l.board.ups == 1 && l.board.hits.count == 1 && l.board.hits[0].row == l.board.second, story())
      ok("流水里“点”只有一条，没有一条是真调用漏出来的", Seam.lands.filter { $0.what == "写 AXSelected" }.count == 1 && Seam.leaks.isEmpty && !l.notes.contains(where: \.bad), "\(Seam.lands.map(\.what)) \(Seam.leaks)"); print("  \(l.took ?? "没有耗时")"); shot(l, base.appendingPathComponent("点中以后.png").path)
      l.say("点第三个"); _ = await until(4) { l.board.hits.count == 2 }; await pass(0.5); ok("接着说“点第三个”：点中第三行", l.board.hits.count == 2 && l.board.hits.last?.row == l.board.second + 1, story()) }
    if mode == "stop" { l.begin(); _ = await until(8) { l.board.downs >= 2 }; l.halt(); await pass(0.1); let d = l.board.downs; await pass(2.5); ok("按停：不再滚，什么都没点", l.board.downs == d && l.board.ups == 0 && l.board.hits.isEmpty && !l.m.busy, story())
      l.begin(); let y = await until(8) { l.board.downs > d }; ok("停了以后还能再开始", y, story()); l.say("停"); await pass(0.1); let e = l.board.downs; await pass(2); ok("只说“停”：停下，不自动做别的", l.board.downs == e && l.board.hits.isEmpty && !l.m.busy, story())
      again(); l.begin(); _ = await until(8) { l.board.downs >= 2 }; l.say("停，点第二个，不对"); await pass(2.5); ok("说完又反悔：不点", l.board.hits.isEmpty && !l.m.busy, story()) }
    if mode == "other" { l.say("把木屋都改成红色"); _ = await until(4) { l.m.result != nil }; ok("本机听不懂的：说没接 Claude，什么都不动", l.m.result?.0 == Lab.noClaude && Seam.lands.isEmpty, story())
      l.say("往下滚一点"); let y = await until(4) { l.board.downs == 1 }; await pass(0.6); ok("没任务时说“往下滚一点”：滚一次", y && l.board.downs == 1 && l.board.hits.isEmpty, story())
      again(); l.say("点第二个"); let z = await until(4) { !l.board.hits.isEmpty }; await pass(0.5); ok("重来以后说“点第二个”：点中第二行", z && l.board.hits.map(\.row) == [1], story()) }
    if mode == "long" { l.begin(); let y = await until(60) { l.m.result != nil }; let d = l.board.downs; await pass(2); ok("没人喊停：滚满 16 轮自己停（产品自带的上限），什么都没点", y && d == 16 && l.board.downs == d && l.board.hits.isEmpty && !l.m.busy && l.m.result?.0.contains("16 轮") == true, story()) }
    l.bye(); print("过 \(good) 没过 \(bad)"); exit(bad == 0 ? 0 : 1) } }

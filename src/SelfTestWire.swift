// 自检：说话接到小窗和语音以后。声音来自内存，不给辅助功能权限，所以任务一开工就如实报“做不了”，不会碰任何 App。
#if TESTING
import AVFoundation

private final class Deaf: Transcriber { var got: (String) -> Void = { _ in }; func feed(_ s: [Float]) {}; func settle() async -> (String, [String]) { ("", []) }; func close() async throws -> String { "" }; func cancel() async {} }

extension SelfTest {
  static func wire(_ t: (String, Bool) -> Void) { MainActor.assumeIsolated {
    func spin(_ s: Double = 5, _ c: () -> Bool) -> Bool { let e = Date().addingTimeInterval(s); while !c(), Date() < e { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.003)) }; return c() }
    guard Voices.find("zh-CN") != nil, Store.speak, Store.lang == "zh-CN" else { skip("整组（没有中文音色，或者开关关着）"); return }
    let fm = FileManager.default, d = fm.temporaryDirectory.appendingPathComponent("deskpilot-wire-\(getpid())"), was = Perm.fakeNoAX; Perm.fakeNoAX = true; defer { Perm.fakeNoAX = was; try? fm.removeItem(at: d) }
    let old = Trace.out; Trace.out = d.appendingPathComponent("runs"); defer { Trace.out = old }
    let m = Model(d); m.shy = true; m.talk = true; var said: [String] = [], from = 0.0, stopped = 0.0
    m.speak.told = { said.append($0) }; m.speak.make = { let x = AVAudioEngine(), p = AVAudioPlayerNode(); try x.enableManualRenderingMode(.offline, format: pcm16k, maximumFrameCount: 4096); x.attach(p); return (x, p) }
    m.voice.transcriber = { _, _ in Deaf() }; var sound: [Float] = []; m.voice.make = { from = mono(); return FileSource(sound) }
    @MainActor func open() { m.toggleVoice(); _ = spin { m.mic == .listening } }

    open(); m.voice.heard("随便做点什么"); t("speaks the result of a spoken task", spin { said.last?.contains("我动不了") == true } && spin { m.speak.playing } && !m.busy)
    m.toggleMute(); t("mute silences it", !m.speak.playing); m.toggleMute(); _ = spin { m.mic == .listening }
    let n = said.count; m.input = "打字派的"; m.submit(); t("typed task", spin { !m.busy && m.result != nil }); t("typed task stays silent", !spin(0.4) { said.count > n })
    m.voice.heard("再来"); _ = spin { m.speak.playing }; m.stop(); t("stop silences it", !m.speak.playing)
    m.voice.heard("再来"); _ = spin { m.speak.playing }; Task { _ = await m.agent.confirm("要点「发送」\n在：邮件\n窗口：机密", ["做", "不做"], nil) }
    t("reads the question, not the window title", spin { said.last == "要点「发送」，请在小窗里点一下。" } && spin { m.speak.playing }); m.ask?.answer(1); t("answering silences it", !m.speak.playing)
    m.voice.heard("再来"); _ = spin { m.speak.playing }; m.voice.heard("我动不了"); t("its own words are not a task", !spin(0.3) { m.busy }); m.hush(); t("hiding silences it", !m.speak.playing && m.mic == .off)

    // 他开口到停声，走真的 Voice：一秒安静以后开始说，每 0.1 秒来一块，和真麦克风一样
    sound = [Float](repeating: 0, count: 16000) + (0..<16000).map { let x = Float($0) / 16000 * 2 * .pi; return 0.1 * (0.6 + 0.4 * sin(x * 4)) * (sin(x * 140) + 0.6 * sin(x * 280) + 0.4 * sin(x * 420)) }
    let h = m.voice.talking; m.voice.talking = { h($0); if $0 { stopped = mono() } }; open(); m.voice.heard("再来"); _ = spin(0.9) { m.speak.playing }; let on = m.speak.playing
    t("he speaks, it stops", on && spin(3) { stopped > 0 } && !m.speak.playing); print("wire: 开口到停声 \(Int(stopped - from - 1000)) 毫秒（含 100 毫秒一块的采集延迟）"); m.endSession()
  } }
}
#endif

// 自检：说明页。不弹系统框、不开设置页、不碰真的记录和设置，全在临时目录里做。
import AppKit
import SwiftUI
extension SelfTest {
  static func welcome(_ t: (String, Bool) -> Void) {
    let fm = FileManager.default, tmp = fm.temporaryDirectory.appendingPathComponent("welcome-\(UUID().uuidString)"), home = tmp.appendingPathComponent("home"), runs = home.appendingPathComponent("runs"), out = tmp.appendingPathComponent("outside"); defer { try? fm.removeItem(at: tmp) }
    for d in [runs, out] { try? fm.createDirectory(at: d, withIntermediateDirectories: true) }
    func put(_ d: URL, _ n: String) { try? Data("x".utf8).write(to: d.appendingPathComponent(n)) }; func has(_ d: URL, _ n: String) -> Bool { fm.fileExists(atPath: d.appendingPathComponent(n).path) }
    // 删记录：只删自己写的，“已停止”的记号、锁、任务存档、别人的文件和软链接都得留着
    let mine = ["20261222-094907-640.jsonl", "20261222-094913-839.jsonl"], keep = ["notes.txt", "我的.jsonl"], rest = ["metrics.jsonl", "metrics.jsonl.old", "tasks-坏了-1766360000.json"], stay = ["stopped", "controller.lock", "tasks.lock", "tasks.json", "别的.json"]
    for n in mine + keep { put(runs, n) }; for n in rest + stay { put(home, n) }; put(out, "20261222-000000-000.jsonl")
    try? fm.createSymbolicLink(at: runs.appendingPathComponent("20261222-111111-111.jsonl"), withDestinationURL: out.appendingPathComponent("20261222-000000-000.jsonl"))
    let all = Records.runs(runs) + Records.rest(home); t("records list", all.count == mine.count + rest.count); t("records wipe", Records.wipe(all) == all.count && Records.runs(runs).isEmpty && Records.rest(home).isEmpty)
    t("records keep", keep.allSatisfy { has(runs, $0) } && stay.allSatisfy { has(home, $0) } && has(out, "20261222-000000-000.jsonl"))
    let link = tmp.appendingPathComponent("link"); try? fm.createSymbolicLink(at: link, withDestinationURL: out); t("records linked folder", Records.runs(link).isEmpty); t("records no folder", Records.runs(tmp.appendingPathComponent("没有")).isEmpty)
    // 计数：重启电脑从零算
    let real = (Sent.load, Sent.save), boot = Sent.boot; var mem: [String: Any] = [:]; Sent.load = { mem }; Sent.save = { mem = $0 }; defer { (Sent.load, Sent.save) = real; Sent.boot = boot }
    t("sent zero", Sent.now == (0, 0)); Sent.add(image: true); Sent.add(image: false); Sent.add(image: false); t("sent count", Sent.now == (3, 1)); t("boot id", boot.count > 30); Sent.boot = "重启过了"; t("sent reboot", Sent.now == (0, 0)); Sent.add(image: true); t("sent again", Sent.now == (1, 1))
    let log = [#"{"t":2000,"imageBytes":9}"#, #"{"t":999,"imageBytes":9}"#, #"{"t":2000,"imageBytes":0}"#, #"{"t":2000,"imageBytes":9,"lab":true}"#, #"{"t":3000,"imageBytes":9,"lab":false}"#, "半截{"].joined(separator: "\n"); t("cc count", Sent.toCC(log, since: 1) == 2); t("boot time", Sent.bootAt > 1_700_000_000 && Sent.bootAt < Date().timeIntervalSince1970)
    // 钩子：没装就不提，装了额度守门才说那 4000 字
    let js = tmp.appendingPathComponent("s.json"); try? Data(#"{"hooks":{"UserPromptSubmit":[{"hooks":[{"command":"a.py"},{"command":"/x/quota-guard/quota.py hook-prompt"}]},{"hooks":[{"command":"b"}]}],"Stop":[{"hooks":[{"command":"c"}]}]}}"#.utf8).write(to: js)
    let h = Hooks.read(js); t("hooks read", h.count == 3); t("hooks say", Hooks.say(h).count == 2 && Hooks.say(h)[0].contains(" 3 个") && Hooks.say(h)[1].contains("4000")); t("hooks other", Hooks.say(["a.py"]).count == 1); t("hooks none", Hooks.say([]).isEmpty && Hooks.read(tmp.appendingPathComponent("没有.json")).isEmpty)
    // 每项都写了用途和退路，不用箭头
    for k in Perm.Kind.allCases { t("perm text \(k)", !k.use.isEmpty && k.without.hasPrefix("不") && !(k.use + k.without).contains { "→↗›>".contains($0) } && NSImage(systemSymbolName: k.icon, accessibilityDescription: nil) != nil) }
    // 任务列表：做完的忘掉，排着的留着，盘上也查不到做完的那句
    let td = tmp.appendingPathComponent("tasks"), ts = Tasks(td), j1 = ts.add("做完的那件"); ts.set(j1.id, .done); _ = ts.add("还排着的"); ts.forget(); let disk = (try? String(contentsOf: td.appendingPathComponent("tasks.json"), encoding: .utf8)) ?? ""
    t("tasks forget", ts.recent.isEmpty && ts.queue.count == 1 && disk.contains("还排着的") && !disk.contains("做完的那件"))
    #if TESTING
    MainActor.assumeIsolated { let g = Guide(); Perm.asked = []
      for _ in 0..<3 { for k in Perm.Kind.allCases { _ = g.state(k) } }; for s in [Perm.State.yes, .no, .unasked, .unneeded] { g.state = { _ in s }; for p in Guide.Page.allCases { g.page = p; t("draw \(p) \(s)", Render.image(GuideView(g: g)) != nil) } }
      t("looking never asks", Perm.asked.isEmpty); g.ask(.mic); t("button asks once", Perm.asked == [.mic]); Perm.asked = []
      var gone = 0, on = true; put(runs, mine[0]); g.files = { Records.runs(runs) }; g.forget = { gone += 1 }; g.busy = { on }; g.wipe(); t("busy keeps", gone == 0 && has(runs, mine[0])); on = false; g.sure = true; g.wipe(); t("wipe", gone == 1 && !g.sure && !has(runs, mine[0]) && has(runs, "notes.txt")) }
    // Esc 只关说明页自己
    MainActor.assumeIsolated { var n = 0; let w = Guide.Sheet(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true); w.isReleasedWhenClosed = false; w.contentView = NSHostingView(rootView: GuideView(g: Guide())); w.shut = { n += 1 }
      if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53) { w.sendEvent(e) }; t("esc closes guide", n == 1) }
    // 每秒刷新：什么都不点，只等一秒多，“还没给”要自己变成“已经给了”；关了就不再变
    MainActor.assumeIsolated { var given = false; let g = Guide(); g.state = { _ in given ? .yes : .no }; let h = NSHostingView(rootView: GuideView(g: g)), w = NSWindow(contentRect: NSRect(origin: .zero, size: h.fittingSize), styleMask: .borderless, backing: .buffered, defer: true); w.isReleasedWhenClosed = false; w.contentView = h
      func pic(_ s: Double) -> Data? { RunLoop.main.run(until: Date().addingTimeInterval(s)); guard let r = h.bitmapImageRepForCachingDisplay(in: h.bounds) else { return nil }; h.cacheDisplay(in: h.bounds, to: r); return r.representation(using: .png, properties: [:]) }
      g.watch(true); let a = pic(0.1); given = true; let b = pic(1.2); g.watch(false); given = false; let c = pic(1.2); t("refresh each second", a != nil && a != b); t("closed stops looking", b == c) }
    #endif
  }
}

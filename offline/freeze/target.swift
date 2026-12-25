import AppKit
import VideoToolbox
// 目标从 A 挪到 B，A 原地留作诱饵：照旧画面想好、还没发出去的那一下点 A 必须作废，按新画面只点一次 B。没变化的对照照样点 A
// 真的：Agent 主循环、动作前的复核、Hand；假的：40 行合成列表（唯一收动作的地方）、画出来的画面、假模型
func still(_ p: Paint) -> CGImage { var i: CGImage?; VTCreateCGImageFromCVPixelBuffer(p.px, options: nil, imageOut: &i); return i! }
@MainActor func targets() async {
  let a = Roll.name(1), b = Roll.name(3)
  // 一、只有像素变：蓝 = 目标在 A，红 = 目标在 B。假模型只看交给它的那张图
  for moved in [true, false] { guard part() else { continue }
    final class Box: @unchecked Sendable { weak var c: CLI? }; let box = Box(), once = Once()
    let t = await Stage.up { _, w in let s = box.c?.mains.last, d = s?.text.contains("ok") == true && s?.text.contains("木屋 0") == true && !Seam.lands.filter { $0.what == "写 AXSelected" }.isEmpty
      if d { return enough }; switch s?.shade { case "蓝": return reply([["do": "press", "id": w.id(a)]]); case "红": return reply([["do": "press", "id": w.id(b)]]); default: return reply([["do": "look"]], done: false) } }
    let roll = Roll(t.r.w), s = t.s, now = Flag(); box.c = t.c; s.show(blue); let A0 = still(blue), B0 = still(red); t.r.w.d.shot = { now.on ? A0 : B0 }
    t.c.heard = { q in guard !q.check, q.shade == "蓝", once.first() else { return }; t.r.w.ui.async { t.cue.put("照旧画面在想") }; if moved { now.on = false; s.show(red) } } // 旧的那一下正在路上，画面换了
    t.r.start("点一下目标那行"); let y = await t.r.idle(8); await t.r.pass(300) // 等假接收端排空：晚到的也要看见
    let seen = t.c.mains.map(\.shade), stays = (Tree.at(roll.table)!.a["AXVisibleRows"] as? [AXUIElement])?.contains { CFEqual($0, roll.rows[1]) } == true
    if moved { ok("目标·画面里从 A 挪到 B：想好没发的那下作废，A 一次没点，B 只点一次", y && roll.hits == [b] && stays && seen.contains("蓝") && seen.contains("红") && t.c.checked.contains("红"), "点了 \(roll.hits) 诱饵还在 \(stays) 看过 \(seen) \(t.story())") }
    else { ok("目标·画面没变的对照：照样点 A，只点一次", y && roll.hits == [a] && !seen.contains("红"), "点了 \(roll.hits) 看过 \(seen) \(t.story())") }
    await t.end() }
  // 出厂时复核关着：只有像素变、清单一个字没变，就看不出来，照点 A。这是已知取舍，写成一条免得以后说成“都拦得住”
  if part() { final class Box: @unchecked Sendable { weak var c: CLI? }; let box = Box(), once = Once()
    let t = await Stage.up(on: nil) { _, w in !Seam.lands.filter { $0.what == "写 AXSelected" }.isEmpty ? enough : box.c?.mains.last?.shade == "蓝" ? reply([["do": "press", "id": w.id(a)]]) : reply([["do": "look"]], done: false) }
    let roll = Roll(t.r.w), s = t.s, now = Flag(); box.c = t.c; s.show(blue); let A0 = still(blue), B0 = still(red); t.r.w.d.shot = { now.on ? A0 : B0 }
    t.c.heard = { q in if q.shade == "蓝", once.first() { now.on = false; s.show(red) } }; t.r.start("点一下目标那行"); let y = await t.r.idle(8); await t.r.pass(300)
    ok("目标·出厂不开复核时，只有像素变是拦不住的：点的还是 A（已知取舍）", y && roll.hits == [a], "点了 \(roll.hits) \(t.story())"); await t.end() }
  // 二、清单上的字变：记号从 A 行挪到 B 行（复核关着，出厂就是这样）
  for moved in [true, false] { guard part() else { continue }
    final class Box: @unchecked Sendable { weak var roll: Roll? }; let box = Box(), once = Once()
    let r = Rig { _, t, _ in guard let q = box.roll else { return enough }; if !q.hits.isEmpty { return enough }
      let id = (t.components(separatedBy: "\n\nApp: ").last ?? t).split(separator: "\n").first { $0.contains("【目标】") }.flatMap { Int($0.prefix { $0 != ":" }) } ?? 999
      if once.first(), moved { Tree.l.withLock { Tree.at(q.rows[1])!.a["AXTitle"] = a; Tree.at(q.rows[3])!.a["AXTitle"] = b + "【目标】" } } // 想好了还没交出来，记号挪了
      return reply([["do": "press", "id": id]]) }
    let roll = Roll(r.w); box.roll = roll; Tree.at(roll.rows[1])!.a["AXTitle"] = a + "【目标】"
    r.start("点带记号的那行"); let y = await r.idle(8); await r.pass(300)
    ok(moved ? "目标·清单上的记号从 A 挪到 B：想好没发的那下作废，A 一次没点，B 只点一次" : "目标·记号没挪的对照：照样点 A，只点一次", y && roll.hits == [moved ? b : a], "点了 \(roll.hits) \(r.why())"); await r.end() }
}

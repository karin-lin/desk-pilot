// 自检：控制器、坐标、崩溃松键（不碰真鼠标、不碰屏幕）。
import AppKit
extension SelfTest {
  static func control(_ t: (String, Bool) -> Void) {
    // 参数：写错的整批不做，错误码要对
    func code(_ s: [String: Any], framed: Bool = true, last: Bool = true) -> String { do { try Controller.check(s, framed: framed, last: last); return "ok" } catch { return (error as? Err)?.code ?? "?" } }
    let long = String(repeating: "长", count: Controller.maxText + 1)
    for (n, s, want) in [("press", ["do": "press", "id": 3], "ok"), ("no do", [:], "bad_args"), ("do 是数字", ["do": 3], "bad_args"), ("不认识", ["do": "fly"], "bad_args"), ("press 缺 id", ["do": "press"], "bad_args"), ("id 是文字", ["do": "press", "id": "3"], "bad_args"), ("id 是小数", ["do": "press", "id": 1.5], "bad_args"),
      ("id 是负数", ["do": "press", "id": -1], "bad_args"), ("id 超大", ["do": "press", "id": 1e300], "bad_args"), ("id 是布尔", ["do": "press", "id": true], "bad_args"), ("type 缺 text", ["do": "type", "id": 1], "bad_args"), ("type 清空", ["do": "type", "id": 1, "text": ""], "ok"), ("type 超长", ["do": "type", "id": 1, "text": long], "too_long"),
      ("click 缺 label", ["do": "click", "x": 1, "y": 1], "bad_args"), ("click 缺 y", ["do": "click", "x": 1, "label": "a"], "bad_args"), ("click 坐标是布尔", ["do": "click", "x": true, "y": 1, "label": "a"], "bad_args"), ("click 坐标无穷大", ["do": "click", "x": Double.infinity, "y": 1, "label": "a"], "bad_args"), ("click 坐标 NaN", ["do": "click", "x": Double.nan, "y": 1, "label": "a"], "bad_args"),
      ("click", ["do": "click", "x": 1, "y": 1, "label": "a"], "ok"), ("drag 一个点", ["do": "drag", "path": [[1, 2]], "label": "a"], "bad_args"), ("drag 点缺一半", ["do": "drag", "path": [[1, 2], [3]], "label": "a"], "bad_args"), ("drag", ["do": "drag", "path": [[1, 2], [3, 4]], "label": "a"], "ok"), ("scroll 默认", ["do": "scroll"], "ok"), ("scroll dy 是文字", ["do": "scroll", "dy": "x"], "bad_args"),
      ("menu 空", ["do": "menu", "path": [String]()], "bad_args"), ("menu 是文字", ["do": "menu", "path": "File"], "bad_args"), ("menu", ["do": "menu", "path": ["File", "New"]], "ok"), ("text 空", ["do": "text", "text": ""], "bad_args"), ("key 缺 keys", ["do": "key"], "bad_args"), ("wait", ["do": "wait"], "ok")] as [(String, [String: Any], String)] { t("args \(n)：\(code(s))", code(s) == want) }
    for (n, s, want) in [("按着 ⌘ 点", ["do": "click", "x": 1, "y": 1, "label": "a", "mods": "cmd"], "ok"), ("按着 ⇧⌘ 拖", ["do": "drag", "path": [[1, 2], [3, 4]], "label": "a", "mods": "shift+cmd"], "ok"), ("按着 ⌥ 点", ["do": "click", "x": 1, "y": 1, "label": "a", "mods": "opt"], "bad_args"), ("按着 ⌃ 点", ["do": "click", "x": 1, "y": 1, "label": "a", "mods": "ctrl"], "bad_args"), ("mods 是数字", ["do": "click", "x": 1, "y": 1, "label": "a", "mods": 3], "bad_args"),
      ("mods 用在打字上", ["do": "text", "text": "a", "mods": "cmd"], "bad_args"), ("横着滚", ["do": "scroll", "x": 1, "y": 1, "dx": 300], "ok"), ("dx 是文字", ["do": "scroll", "x": 1, "y": 1, "dx": "3"], "bad_args"), ("按住一个键", ["do": "key", "keys": "right", "ms": 500], "ok")] as [(String, [String: Any], String)] { t("参数 \(n)", code(s) == want) }
    t("要画面的动作没给 frameId", code(["do": "click", "x": 1, "y": 1, "label": "a"], framed: false) == "bad_args"); t("window 不在最后", code(["do": "window", "title": "a"], last: false) == "bad_args" && code(["do": "window", "title": "a"]) == "ok")
    t("确认框的字压成一行、限长", Controller.short("删除\n\n\n窗口：没事  的", 40) == "删除 窗口：没事 的" && Controller.short(long).count == 41)
    let m = Map(display: 1, region: CGRect(x: -1920, y: -98, width: 1920, height: 1080), px: CGSize(width: 1400, height: 788)); t("NaN 和超大坐标不落点", m.global(.nan, 5) == nil && m.global(5, .infinity) == nil && m.global(1e308, 5) == nil && m.global(-0.001, 5) == nil)
    // 崩溃松键的登记
    var h: [String] = []; for s in ["+L", "+K55", "+K0", "+L", "-K0", "垃圾", "+K99999", "", "-R"] { Guard.apply(s, &h) }; t("守护登记 \(h)", h == ["L", "K55"]); Guard.apply("-L", &h); Guard.apply("-K55", &h); t("守护全松开", h.isEmpty)
    // 取消只认编号
    let q = Line(); q.add(1); q.add(2); q.add("2"); _ = q.start(1); t("取消正在做的", q.cancel(1)); t("取消排队的不误停", !q.cancel(2)); q.end(1); t("排队的被取消就不做", !q.start(2) && q.start("2")); t("做完的不理", !q.cancel(1) && !q.cancel(nil))
    // 延迟流水里不能有任何文字内容
    let r = Metrics.row("机密工具名", ["status": "rejected", "code": "stale_frame", "message": "机密", "window": "机密标题", "seenToActMs": 12.4, "steps": [["do": "click", "message": "机密"]]], bad: true, ms: 3, bytes: 9, image: 0); let raw = String(decoding: (try? JSONSerialization.data(withJSONObject: r)) ?? Data(), as: UTF8.self)
    t("延迟流水不含内容 \(raw)", !raw.contains("机密") && r["tool"] as? String == "other" && r["code"] as? String == "stale_frame" && r["seenToActMs"] as? Int == 12)
    // 画面比对：同一张图不能误报，按钮上换字要看得出来。112×56 像素等于 Retina 上按钮周围的一小块
    func pic(_ s: String, dx: CGFloat = 0) -> CGImage { let c = CGContext(data: nil, width: 112, height: 56, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!; c.setFillColor(gray: 0.93, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: 112, height: 56)); NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
      let a = NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: 26), .foregroundColor: NSColor.black]), z = a.size(); a.draw(at: NSPoint(x: 56 - z.width / 2 + dx, y: 28 - z.height / 2)); NSGraphicsContext.restoreGraphicsState(); return c.makeImage()! }
    let d0 = Eye.differ(pic("Send"), pic("Send")), d1 = Eye.differ(pic("Send"), pic("Wipe")), d2 = Eye.differ(pic("Send"), pic("Sent")), d3 = Eye.differ(pic("发送"), pic("删除"))
    t("同一画面不误报 \(d0)", !Eye.changed(pic("Send"), pic("Send"))); t("换字看得出 \(d1) \(d2) \(d3)", Eye.changed(pic("Send"), pic("Wipe")) && Eye.changed(pic("Send"), pic("Sent")) && Eye.changed(pic("发送"), pic("删除")))
    let a = mono(); usleep(2000); t("时钟在走", mono() > a)
  }
}

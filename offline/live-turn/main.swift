// 实时画面状态机的离线检查。画面是数字，时间是编的，没有录屏、没有网络、没有键鼠
import Foundation
var bad = 0, n = 0; let quietly = CommandLine.arguments.contains("--short")
func t(_ s: String, _ ok: Bool, _ more: @autoclosure () -> String = "") { n += 1; if !ok { bad += 1; print("没过 " + s + "：" + more()) } else if !quietly { print("过   " + s) } }
typealias T = LiveTurn<Int>
// 一套现成的：连上、绑好、送到一帧、模型开口
final class Kit { let m: T; var basis: UInt64 = 0, now = 1000.0, link: UInt64 = 0, b: UInt64 = 0; let w: UInt32 = 7; var out: [T.Reply] = []
  init(_ allow: ((String) -> Bool)? = { _ in true }) { var lim = T.Limits(); lim.waits = true; m = T(lim, allow: allow); link = m.connect().link; b = m.bind(w).binding; m.trace = { [unowned self] s, x, _ in if s == "提议" { basis = x } } }
  @discardableResult func shot(_ taken: Double? = nil) -> UInt64? { m.push(1, binding: b, window: w, taken: taken ?? now, now: now) }
  @discardableResult func deliver() -> UInt64? { guard let f = m.next(now) else { return nil }; now += 40; out += m.sent(f.id, link: link, ok: true, now: now); return f.id }
  // 看一眼、告诉它、等它开口：它提过动作就送结果，没提过就等它说完再另起一轮
  var calling: String?, open = false
  @discardableResult func see(_ shot0: Bool = true) -> UInt64? { now += 10; var x: UInt64?; if shot0 { shot(); x = deliver() }; tell(); m.began(link); return x }
  func tell() { if let x = calling { m.asked(link, result: x); calling = nil } else { if open { m.ended(link) }; m.asked(link); open = true } }
  func user() { m.asked(link); open = true } // 他的新话，不等它说完就送
  func end() { m.ended(link); open = false; calling = nil }
  func ask(_ id: String) { calling = id; out += m.propose(link, id: id, "press", now: now) }
  func start(_ id: String) -> UInt64? { if case .go(let k) = m.commit(id, m.stamp(), now: now) { return k }; return nil }
  // 没有就给个空的：改坏的程序也要跑到底，好知道是哪一条没过
  func take(_ t: Double) -> T.Frame { m.next(t) ?? T.Frame(id: 0, binding: 0, window: 0, taken: 0, image: 0) }; var rep: T.Report { m.report ?? T.Report(id: "", binding: 0, done: .nothing(.busy), marks: .init()) }
  func why(_ id: String) -> String { out.filter { $0.id == id }.map { "\($0.done)" }.joined(separator: "|") } }
func no(_ x: T.No) -> String { "\(T.Done.nothing(x))" }

// 默认拒绝
do { let k = Kit(nil); k.see(); k.ask("a"); t("没给许可：一律回绝只读", k.why("a") == no(.readOnly) && k.start("a") == nil && k.m.state == "idle") }
do { let k = Kit({ $0 == "look" }); k.see(); k.ask("a"); t("许可里没有的动作：回绝", k.why("a") == no(.readOnly)) }
// 正常一趟：几个时刻分得开
do { let k = Kit(); let f0 = (k.see() ?? 0); k.ask("a"); k.now += 5; let r = (k.start("a") ?? 0); k.now += 5; let g1 = k.m.go(r, now: k.now); k.now += 30; k.shot(); let f1 = k.deliver(); let g2 = k.m.go(r, now: k.now); k.now += 7; k.out += k.m.finish(r, whole: true, now: k.now)
  let e1 = k.m.observe(f1!, action: "a", now: k.now); k.now += 100; let f2 = (k.shot() ?? 0); let e2 = k.m.observe(f2, action: "a", now: k.now); let before = k.rep.marks.changedSent; k.now += 3; k.deliver(); let q = k.rep, x = q.marks
  t("动作做到一半，新画面照样送得出去", f1 != nil && f1! > f0); t("做完只报“发出去了”，不报“生效了”", k.why("a") == "sent" && g1 && g2)
  t("最后一下以前拍的那帧不能证明生效", !e1); t("最后一下以后拍的才行", e2 && q.done == .seen)
  t("五个时刻各是各的", x.offered < x.committed && x.committed < (x.first ?? -1) && (x.first ?? -1) < (x.last ?? -1) && (x.last ?? -1) < (x.returned ?? -1) && (x.returned ?? -1) < (x.changedTaken ?? -1) && (x.changedTaken ?? -1) < (x.changedSent ?? -1) && before == nil, "\(x)") }
// 动过手以后，得先看过新画面
do { let k = Kit(); k.see(); k.ask("a"); let r = (k.start("a") ?? 0); _ = k.m.go(r, now: k.now); k.now += 5; k.out += k.m.finish(r, whole: true, now: k.now); k.tell(); k.m.began(k.link); k.ask("c"); t("送了结果、画面还是旧的：回绝", k.why("c") == no(.stale), k.why("c")); k.m.began(k.link); k.ask("b"); t("结果还没送就再提：回绝", k.why("b") == no(.stale) || k.why("b") == no(.unseen), k.why("b")); k.end(); k.see(); k.ask("d"); t("看过新画面以后再提：收", k.m.state == "offered") }
// 同时只许一个，同一个编号不做第二遍
do { let k = Kit(); k.see(); k.ask("a"); k.ask("b"); t("前一个还排着：第二个回绝", k.why("b") == no(.busy)); let r = (k.start("a") ?? 0); k.ask("c"); k.ask("a"); k.ask("b"); t("正做着：再来的回绝，重复的不理", k.why("c") == no(.busy) && k.why("a") == "" && k.out.filter { $0.id == "b" }.count == 1); _ = k.m.go(r, now: k.now); k.out += k.m.finish(r, whole: true, now: k.now); k.see(); k.ask("a"); t("做完的编号再来：不理，不再做", k.m.state == "idle" && k.out.filter { $0.id == "a" }.count == 1) }
// 窗口
do { let k = Kit(); k.see(); k.ask("a"); k.out += k.m.bind(8).replies; t("排着的时候换窗口：作废", k.why("a") == no(.window)); t("旧绑定的画面不收", k.shot() == nil) }
do { let k = Kit(); k.see(); k.ask("a"); let r = (k.start("a") ?? 0); let g = k.m.go(r, now: k.now); k.out += k.m.bind(8).replies; let g2 = k.m.go(r, now: k.now); k.out += k.m.finish(r, whole: false, now: k.now); t("做到一半换窗口：停，报做了一半", g && !g2 && k.why("a") == "\(T.Done.partial(.window))") }
do { let k = Kit(); k.now += 10; k.shot(); let f = k.take(k.now); k.b = k.m.bind(k.w).binding; _ = k.m.sent(f.id, link: k.link, ok: true, now: k.now); k.tell(); k.m.began(k.link); k.ask("a"); t("发到一半重新绑定：那一帧不算看过", k.why("a") == no(.unseen), k.why("a")) }
do { let k = Kit(); t("别的窗口的画面不收", k.m.push(1, binding: k.b, window: 9, taken: k.now, now: k.now) == nil); _ = k.m.bind(nil); k.tell(); k.m.began(k.link); k.ask("a"); t("没绑窗口：回绝", k.why("a") == no(.window)) }
// 过期、背压
do { let k = Kit(); for _ in 0..<30 { k.now += 80; k.shot() }; let f = k.take(k.now); t("攒了三十帧：只发最新一帧", f.id == 30 && k.m.replaced == 29 && k.m.next(k.now) == nil); k.now += 10; k.shot(); t("路上有一帧：下一帧等着", k.m.next(k.now) == nil); _ = k.m.sent(f.id, link: k.link, ok: true, now: k.now); t("到了才发下一帧", k.m.next(k.now)?.id == 31) }
do { let k = Kit(); k.shot(); k.now += 1501; t("等太久的帧不发", k.m.next(k.now) == nil && k.m.aged == 1); t("倒着来的帧不收", k.shot(k.now) != nil && k.shot(k.now - 5) == nil && k.shot(k.now) == nil); t("时间不对的帧不收", k.shot(k.now + 50) == nil && k.shot(.nan) == nil && k.shot(k.now - 1600) == nil) }
do { let k = Kit(); k.see(); k.now += 4001; k.ask("a"); t("依据的画面太旧：回绝", k.why("a") == no(.stale)) }
do { let k = Kit(); k.see(); k.ask("a"); k.now += 3001; t("提了太久没动：作废", k.start("a") == nil || false); k.out += k.m.tick(k.now); t("只了结一次", k.m.state != "offered" && k.out.filter { $0.id == "a" }.count <= 1) }
do { let k = Kit(); k.see(); k.ask("a"); k.now += 3001; k.out += k.m.tick(k.now); t("钟走到了也作废", k.why("a") == no(.expired)) }
do { let k = Kit(); k.see(); k.ask("a"); k.shot(k.now + 1); _ = k.m.next(k.now + 1); k.now += 2100; k.out += k.m.tick(k.now); t("一帧发不完：当连接卡死，全作废", k.why("a") == no(.link) && k.m.next(k.now) == nil) }
do { let k = Kit(); k.see(); k.ask("a"); let r = (k.start("a") ?? 0); _ = k.m.go(r, now: k.now); k.now += 10_001; let g = k.m.go(r, now: k.now); k.out += k.m.finish(r, whole: false, now: k.now); t("一次动作太长：停", !g && k.why("a") == "\(T.Done.partial(.expired))") }
// 说话：只拦，不作废；说了新话才作废
do { let k = Kit(); k.see(); k.ask("a"); k.m.open(1); t("开口：不动", k.m.stamp() == nil && k.m.commit("a", nil, now: k.now) == .wait); k.m.open(2); k.out += k.m.close(1, words: false, now: k.now); t("旧句放不开新句", k.m.stamp() == nil && k.m.commit("a", nil, now: k.now) == .wait); k.out += k.m.close(1, words: false, now: k.now); k.out += k.m.close(2, words: false, now: k.now); t("都说完、没新话：接着做", k.start("a") != nil) }
do { let k = Kit(); k.see(); k.ask("a"); k.m.open(1); k.out += k.m.close(1, words: true, now: k.now); t("说了新话：作废", k.why("a") == no(.turn)) }
do { let k = Kit(); k.see(); k.ask("a"); let s = k.m.stamp(); k.m.open(1); k.out += k.m.close(1, words: false, now: k.now); t("核对的工夫开过口又说完：重新领号", k.m.commit("a", s, now: k.now) == .wait && k.start("a") != nil) }
do { let k = Kit(); k.see(); k.ask("a"); let r = (k.start("a") ?? 0), g = k.m.go(r, now: k.now); k.m.open(1); let g2 = k.m.go(r, now: k.now); k.out += k.m.close(1, words: false, now: k.now); let g3 = k.m.go(r, now: k.now); k.out += k.m.finish(r, whole: false, now: k.now); t("动到一半开口：停；说完也不从半截续", g && !g2 && !g3 && k.why("a") == "\(T.Done.partial(.blocked))") }
do { let k = Kit(); k.see(); k.ask("a"); k.m.open(1); k.now += 10; k.shot(); t("他说话的时候画面照送", k.deliver() != nil) }
// 暂停、接管、停：各放各的
do { let k = Kit(); k.see(); k.ask("a"); k.out += k.m.block(.paused); t("暂停：排着的作废、画面不送", k.why("a") == no(.blocked) && k.shot(k.now + 1) == nil && k.m.next(k.now) == nil); k.m.open(1); k.out += k.m.close(1, words: false, now: k.now); t("说完话放不开暂停", k.m.stamp() == nil); k.m.unblock(.owner, now: k.now); k.m.unblock(.stopped, now: k.now); t("别的放不开暂停", k.m.stamp() == nil); k.m.open(2); k.m.unblock(.paused, now: k.now); t("点继续放不开正说着的话", k.m.stamp() == nil); k.out += k.m.close(2, words: false, now: k.now); t("都放了才算放", k.m.stamp() != nil)
  k.ask("b"); t("恢复以后没看过新画面：回绝", k.why("b") == no(.unseen)); k.end(); k.see(); k.ask("c"); t("恢复以后看过新画面：收", k.m.state == "offered") }
for b in T.Block.allCases { let k = Kit(); k.see(); k.ask("a"); let r = (k.start("a") ?? 0); _ = k.m.go(r, now: k.now); k.out += k.m.block(b); let g = k.m.go(r, now: k.now); k.m.unblock(b, now: k.now); let g2 = k.m.go(r, now: k.now); k.out += k.m.finish(r, whole: false, now: k.now); t("动到一半\(b)：停，放开也不续", !g && !g2 && k.why("a") == "\(T.Done.partial(.blocked))") }
// 提完动作还接着说的模型（waits 不成立时）
do { var lim = T.Limits(); lim.waits = false; let m = T(lim, allow: { _ in true }), k = m.connect().link, b = m.bind(7).binding; func see(_ t: Double) { m.push(1, binding: b, window: 7, taken: t, now: t); if let f = m.next(t) { m.sent(f.id, link: k, ok: true, now: t + 5) }; m.asked(k); m.began(k) }
  see(1000); _ = m.propose(k, id: "a", "press", now: 1010); if case .go(let r) = m.commit("a", m.stamp(), now: 1011) { _ = m.go(r, now: 1012); _ = m.finish(r, whole: true, now: 1013) }; see(1100); let r = m.propose(k, id: "b", "press", now: 1110); m.ended(k); m.began(k); let r2 = m.propose(k, id: "c", "press", now: 1120); t("提完还接着说的模型：那句没收尾前不认新一轮，收尾后认", r == [T.Reply(id: "b", done: .nothing(.unseen))] && r2.isEmpty && m.state == "offered", "\(r) \(r2)") }
// 断线、重连
do { let k = Kit(); k.see(); k.ask("a"); k.shot(k.now + 1); let f = k.take(k.now + 1), old = k.link; let c = k.m.connect(); k.out += c.replies; k.link = c.link; t("断线：排着的作废", k.why("a") == no(.link)); _ = k.m.sent(f.id, link: old, ok: true, now: k.now); k.tell(); k.m.began(k.link); k.ask("b"); t("旧连接迟到的回执不算数", k.why("b") == no(.unseen)); t("旧连接迟到的提议不理", k.m.propose(old, id: "z", "press", now: k.now).isEmpty && k.m.state == "idle"); _ = k.m.interrupted(old); _ = k.m.drop(old); t("旧连接的打断、断开不碰新连接", { k.now += 10; k.shot(); return k.deliver() != nil }()) }
do { let k = Kit(); k.see(); k.ask("a"); let r = (k.start("a") ?? 0); _ = k.m.go(r, now: k.now); k.out += k.m.drop(k.link); let g = k.m.go(r, now: k.now); k.link = k.m.connect().link; let g2 = k.m.go(r, now: k.now); t("动到一半断线：停，连回来也不续", !g && !g2) }
do { let k = Kit(); k.see(); let old = k.link; k.link = k.m.connect().link; k.b = k.m.bind(k.w).binding; k.see(); k.ask("a"); k.now += 5; k.shot(); let f = k.take(k.now); let a = k.m.interrupted(old), b = k.m.drop(old), c = k.m.cancel(old, id: "a"); _ = k.m.sent(f.id, link: old, ok: false, now: k.now); k.m.ended(old); t("旧连接的打断、断开、撤回、发送失败，都碰不到新连接排着的动作", a.isEmpty && b.isEmpty && c.isEmpty && k.m.state == "offered" && k.m.next(k.now) == nil && k.start("a") != nil) }
do { let k = Kit(); let old = k.b; k.b = k.m.bind(k.w).binding; t("同一扇窗重新绑定：旧的那路画面不收", k.m.push(1, binding: old, window: k.w, taken: k.now, now: k.now) == nil && k.shot() != nil) }
do { let k = Kit(); t("第一帧就太旧：不收", k.shot(k.now - 1600) == nil && k.shot(k.now - 1400) != nil) }
// 模型那边
do { let k = Kit(); k.see(); k.out += k.m.interrupted(k.link); k.m.began(k.link); k.ask("a"); t("模型被打断、新情况还没送过去：回绝", k.why("a") == no(.unseen)); k.end(); k.see(); k.ask("b"); t("送过去以后：收", k.m.state == "offered") }
do { let k = Kit(); k.see(); k.m.open(1); k.out += k.m.close(1, words: true, now: k.now); k.now += 5; k.shot(); k.deliver(); k.user(); k.m.began(k.link); k.ask("a"); t("他说了新话，模型旧的半句还没收尾：提议不算", k.why("a") == no(.unseen)); k.out += k.m.interrupted(k.link); k.m.ended(k.link); k.m.began(k.link); k.ask("b"); t("旧的半句收尾以后：收", k.m.state == "offered", k.why("b")) }
do { let k = Kit(); k.tell(); k.now += 5; k.shot(); k.deliver(); k.user(); k.m.began(k.link); k.ask("a"); t("先问的还没冒字又问一次：头一次迟到的回话不算在答后一次", k.why("a") == no(.unseen)); k.m.ended(k.link); k.m.began(k.link); k.ask("b"); t("头一次收尾以后才认后一次的", k.m.state == "offered", k.why("b")) }
do { let k = Kit(); k.see(); k.ask("a"); let r = (k.start("a") ?? 0); _ = k.m.go(r, now: k.now); k.now += 5; k.out += k.m.finish(r, whole: true, now: k.now); k.tell(); k.now += 5; k.shot(); let f = k.deliver(); k.m.began(k.link); k.ask("b"); t("送完结果才到的画面，不算它看过", f != nil && k.why("b") == no(.unseen) || k.why("b") == no(.stale), k.why("b")) }
do { let k = Kit(); k.see(); k.ask("a"); k.m.open(1); k.out += k.m.close(1, words: true, now: k.now); k.now += 5; k.shot(); let f1 = (k.deliver() ?? 0); k.user(); k.m.ended(k.link); k.now += 5; k.shot(); let f2 = (k.deliver() ?? 0); k.m.asked(k.link, result: "a"); k.m.began(k.link); k.ask("b"); let r = k.start("b"); t("那一轮早完了才送到的结果：不算它又看了一眼", r != nil && f2 > f1 && k.basis == f1, "\(k.basis) \(f1) \(f2)") }
do { let k = Kit(); k.see(); k.ask("a"); k.ask("b"); k.m.asked(k.link, result: "b"); k.m.began(k.link); let r = (k.start("a") ?? 0); _ = k.m.go(r, now: k.now); k.now += 5; k.out += k.m.finish(r, whole: true, now: k.now); k.now += 5; k.shot(); k.deliver(); k.m.asked(k.link, result: "a"); k.m.began(k.link); k.ask("c"); t("一次提两个：这一轮剩下的都不认", k.why("c") == no(.unseen), k.why("c")); k.end(); k.see(); k.ask("d"); t("说完再问：认", k.m.state == "offered", k.why("d")) }
do { let k = Kit(); k.see(); k.ask("a"); let r = (k.start("a") ?? 0); _ = k.m.go(r, now: k.now); k.now += 5; k.out += k.m.finish(r, whole: true, now: k.now); k.see(); k.ask("b"); let r2 = (k.start("b") ?? 0); _ = k.m.go(r2, now: k.now); k.now += 5; k.out += k.m.finish(r2, whole: true, now: k.now); k.now += 5; let f = (k.shot() ?? 0); t("前一个动作迟到的效果，不记到后一个头上", !k.m.observe(f, action: "a", now: k.now) && k.rep.done == .sent && k.m.observe(f, action: "b", now: k.now)) }
do { let k = Kit(); k.see(); k.ask("a"); let r = (k.start("a") ?? 0); _ = k.m.go(r, now: k.now); k.now += 5; k.out += k.m.finish(r, whole: true, now: k.now); k.now += 5; k.shot(); let f = (k.deliver() ?? 0), at = k.now; k.now += 50; k.shot(); let g = (k.deliver() ?? 0), later = k.now; k.now += 9; let ok = k.m.observe(f, action: "a", now: k.now); let x = k.rep.marks; t("两帧都送到了再说前一帧见效：记前一帧送到的时刻", ok && g > f && x.changedFrame == f && x.changedSent == at && at < later, "\(x)") }
do { let k = Kit(); k.tell(); k.m.began(k.link); k.now += 10; k.shot(); k.deliver(); k.m.began(k.link); k.ask("a"); t("模型先开口、画面后到：那一帧不算它看过", k.why("a") == no(.unseen)) }
do { let k = Kit({ $0 == "press" }); k.see(); k.out += k.m.propose(k.link, id: "a", "erase", now: k.now); k.ask("b"); t("一条消息里提两个，头一个不许、第二个许：第二个照收", k.why("a") == no(.readOnly) && k.m.state == "offered", k.why("b")) }
do { let k = Kit(); k.see(); k.ask("a"); k.out += k.m.interrupted(k.link); t("模型被打断：排着的当场了结，不占着位子等过期", k.m.state == "idle" && k.why("a") == no(.turn)) }
do { let k = Kit(); k.see(); k.ask("a"); let r = (k.start("a") ?? 0); _ = k.m.go(r, now: k.now); k.link = k.m.connect().link; k.calling = nil; k.open = false; k.tell(); k.now += 5; k.out += k.m.finish(r, whole: false, now: k.now); k.m.began(k.link); k.ask("x"); let w0 = k.why("x"); k.now += 5; k.shot(); let f = k.deliver(); k.tell(); k.m.began(k.link); k.ask("y")
  t("断线以后旧动作才收尾，只送了别的结果：它不知道做了一半，接着提的不收", f != nil && w0 != "" && k.why("y") == no(.unseen), k.why("y")); k.end(); k.see(); k.ask("z"); t("现状说过以后：收", k.m.state == "offered", k.why("z")) }
do { let k = Kit(); k.see(); k.ask("a"); let r = (k.start("a") ?? 0); _ = k.m.go(r, now: k.now); k.user(); k.out += k.m.interrupted(k.link); k.m.ended(k.link); k.m.began(k.link); k.ask("b"); let w0 = k.why("b"); k.now += 5; k.out += k.m.finish(r, whole: false, now: k.now); k.now += 5; k.shot(); let f = k.deliver(); k.m.asked(k.link, result: "b"); k.m.began(k.link); k.ask("c")
  t("他插了话旧动作才收尾，先送后一个的结果：它不知道前一个做到哪，接着提的不收", f != nil && w0 == no(.busy) && k.why("c") == no(.unseen), "\(w0) \(k.why("c"))"); k.end(); k.see(); k.ask("d"); t("前一个的结果说过以后：收", k.m.state == "offered", k.why("d")) }
do { let k = Kit(); k.see(); k.ask("a"); let r = (k.start("a") ?? 0); _ = k.m.go(r, now: k.now); k.user(); k.now += 5; k.out += k.m.finish(r, whole: false, now: k.now); k.out += k.m.interrupted(k.link); k.m.ended(k.link); k.m.began(k.link); k.ask("b"); let w0 = k.why("b"); k.now += 5; k.shot(); let f = k.deliver(); k.m.asked(k.link, result: "b"); k.m.began(k.link); k.ask("c")
  t("新话先送、旧动作后收尾：新话里没说到它做到哪，接着提的不收", f != nil && w0 != "" && k.why("c") == no(.unseen), "\(w0) \(k.why("c"))") }
t("没量过以前，默认不信它提完就等", T.Limits().waits == false)
do { let k = Kit(); k.see(); k.ask("a"); k.out += k.m.cancel(k.link, id: "a"); t("模型撤回还没做的：作废", k.why("a") == no(.cancelled) && k.start("a") == nil); k.end(); k.see(); k.ask("b"); let r = (k.start("b") ?? 0); _ = k.m.go(r, now: k.now); _ = k.m.cancel(k.link, id: "b"); let g = k.m.go(r, now: k.now); k.out += k.m.finish(r, whole: false, now: k.now); t("模型撤回正在做的：停，照实说做了一半", !g && k.why("b") == "\(T.Done.partial(.cancelled))") }
do { let k = Kit(); k.see(); k.ask("a"); let r = (k.start("a") ?? 0); k.out += k.m.finish(r, whole: true, now: k.now); t("一下都没发却说做完：不算", k.why("a") == no(.cancelled)) }
do { let k = Kit(); k.see(); k.ask("a"); let r = (k.start("a") ?? 0); _ = k.m.go(r, now: k.now); k.out += k.m.finish(r, whole: true, now: k.now); k.out += k.m.finish(r, whole: true, now: k.now); k.now += 10; let f = (k.shot() ?? 0); _ = k.m.bind(8); t("换了窗口就不能拿旧窗口的帧说生效", !k.m.observe(f, action: "a", now: k.now) && k.out.filter { $0.id == "a" }.count == 1) }

// —— 裁判。只看流水和假服务那边的真相，不问状态机 ——
struct Dice { var s: UInt64; mutating func next(_ k: Int) -> Int { s = s &* 6364136223846793005 &+ 1442695040888963407; return Int((s >> 33) % UInt64(k)) } }
// 服务那边这一轮开始想的时候，真知道些什么：最新看过哪一帧、我们告诉过它第几件事、哪几次动手的结果（按次记：送来的是哪一次的，就只知道哪一次的）
struct Knows { var frame: UInt64 = 0, news = 0, acts: Set<UInt64> = [] }
final class Judge { var bad: [String] = [], voices: Set<UInt64> = [], blocks: Set<String> = [], running = false, offered = false, halted = false, inFlight: UInt64?, link = false, taken: [UInt64: Double] = [:], bound: [UInt64: UInt64] = [:], arrived: Set<UInt64> = [], binding: UInt64 = 0, need = -1e18, step = 0, newest: UInt64 = 0, last: UInt64 = 0, commits = 0, pieces = 0, during = 0, frames = 0
  var news = 0, acts: Set<UInt64> = [] // 他说了新话、停过、换过窗口、断过；动过哪几次手
  var truth: Knows? // 正在提、正要动的这一个，服务那边当时真知道什么。没有假服务的局不填
  func say(_ s: String) { if bad.count < 5 { bad.append("第 \(step) 步 " + s) } }
  func take(_ s: String, _ k: UInt64, _ t: Double) { step += 1; let w = s.split(separator: " ").map(String.init)
    switch w[0] {
    case "连上": link = true; news += 1
    case "断开": link = false; inFlight = nil; news += 1; if running { halted = true }; if offered { say("断线了提议还在") }
    case "绑定": binding = k; news += 1; if running { halted = true }
    case "收帧": taken[k] = t; bound[k] = binding; newest = k; if !blocks.isDisjoint(with: ["paused", "stopped"]) { say("停着还收帧") }
    case "发帧": frames += 1; if running { during += 1 }; if inFlight != nil { say("两帧同时在路上") }; inFlight = k; if k != newest { say("发的不是最新一帧") }; if k <= last { say("帧号倒着走") }; last = k; if bound[k] != binding { say("发了旧窗口的帧") }; if t - (taken[k] ?? -1e18) > 1500 { say("发了过期的帧") }; if !blocks.isDisjoint(with: ["paused", "stopped"]) { say("停着还往外送画面") }; if !link { say("没连上就发") }
    case "到了": inFlight = nil
    case "送到": arrived.insert(k)
    case "模型被打断": if running { halted = true }
    case "提议": if offered || running { say("同时两个提议") }; offered = true; check("提议", k, t)
    case "了结": offered = false
    case "认号": commits += 1; if running { say("同时两个动作") }; if !offered { say("没提议就动手") }; check("认号", k, t); offered = false; running = true; halted = false
    case "发一下": pieces += 1; if !running || halted { say("拦过还接着发") }; if !voices.isEmpty { say("他正说着还发") }; if !blocks.isEmpty { say("拦着还发") }
    case "做完": running = false; need = max(need, t); acts.insert(k)
    case "开口": voices.insert(k); if running { halted = true }
    case "说完有话": voices.remove(k); news += 1; if running { halted = true }
    case "说完没话": voices.remove(k)
    case "拦": blocks.insert(w[1]); news += 1; if running { halted = true }
    case "放": blocks.remove(w[1]); need = max(need, t)
    default: break } }
  func check(_ s: String, _ f: UInt64, _ t: Double) { if !voices.isEmpty || !blocks.isEmpty { say(s + "时有人拦着") }; if !link { say(s + "时没连上") }; if bound[f] != binding { say(s + "依据的是旧窗口") }; if (taken[f] ?? -1e18) <= need { say(s + "依据的是动手、恢复以前拍的") }; if t - (taken[f] ?? -1e18) > 4000 { say(s + "依据的画面太旧") }; if !arrived.contains(f) { say(s + "依据的帧没送到过") }
    if let k = truth { if k.frame < f { say(s + "：当它看过第 \(f) 帧，其实它只看到第 \(k.frame) 帧") }; if k.news < news { say(s + "：最新的情况它还不知道（知道 \(k.news)，已有 \(news)）") }; if !k.acts.isSuperset(of: acts) { say(s + "：有一次动手的结果它还不知道") } } } }

// —— 乱叫一气：不管先后合不合理，规矩都不能破 ——
func shuffle(_ seed: UInt64, _ steps: Int, _ allow: Bool = true, waits: Bool = true) -> Judge {
  var d = Dice(s: seed &* 0x9E3779B97F4A7C15 | 1), now = 1000.0, id = 0, v: UInt64 = 0, fly: [(UInt64, UInt64)] = [], voices: [UInt64] = [], offers: [String] = [], stamp: UInt64?, token: UInt64?, got: [String: Int] = [:]; var lim = T.Limits(); lim.waits = waits; let m = T(lim, allow: allow ? { _ in true } : nil), j = Judge(); m.trace = j.take
  var link = m.connect().link, b = m.bind(7).binding, w: UInt32 = 7, olds: [UInt64] = [], ids: [UInt64] = []
  func rep(_ r: [T.Reply]) { for x in r { got[x.id, default: 0] += 1 } }
  func beat() { now += 20; if let f = m.push(1, binding: b, window: w, taken: now, now: now) { ids.append(f) }; if let f = m.next(now) { fly.append((f.id, link)) }; if let x = fly.popLast() { rep(m.sent(x.0, link: x.1, ok: true, now: now)) } }
  for _ in 0..<steps { now += Double(d.next(60)); if d.next(200) == 0 { now += 5000 }
    switch d.next(34) {
    case 0...3: if let f = m.push(1, binding: d.next(12) == 0 ? b &- 1 : b, window: w, taken: now - Double(d.next(40)) + (d.next(20) == 0 ? 90 : 0), now: now) { ids.append(f) }
    case 4...6: if let f = m.next(now) { fly.append((f.id, link)) }
    case 7...9: if !fly.isEmpty { let x = fly.remove(at: d.next(fly.count)); rep(m.sent(x.0, link: x.1, ok: d.next(25) != 0, now: now)) }
    case 10: m.ended(link); m.ended(link); beat(); m.asked(link); m.began(link)
    case 11: m.began(d.next(6) == 0 ? (olds.last ?? 0) : link)
    case 12: m.ended(link)
    case 13: beat(); m.asked(link, result: d.next(2) == 0 ? offers.last : nil); m.began(link)
    case 14...16: id += 1; let s = d.next(6) == 0 ? "p\(max(1, id - 1 - d.next(3)))" : "p\(id)"; if d.next(8) != 0 { rep(m.propose(link, id: s, "press", now: now)); offers.append(s) } else { rep(m.propose(olds.last ?? 0, id: s, "press", now: now)) }
    case 17: stamp = m.stamp()
    case 18...20: if let s = offers.last { let st = d.next(3) == 0 ? stamp : m.stamp(); switch m.commit(s, st, now: now) { case .go(let k): token = k; case .wait: break; case .no(let r): rep(r) } }
    case 21...23: if let k = token { _ = m.go(k, now: now) }
    case 24: if let k = token { rep(m.finish(k, whole: d.next(2) == 0, now: now)); if d.next(2) == 0 { token = nil } }
    case 25: v += 1; voices.append(v); m.open(v)
    case 26...27: if !voices.isEmpty { let x = voices.remove(at: d.next(voices.count)); rep(m.close(x, words: d.next(3) == 0, now: now)) }
    case 28: rep(m.block(T.Block.allCases[d.next(3)]))
    case 29...30: for x in T.Block.allCases where d.next(3) != 0 { m.unblock(x, now: now) }
    case 31: if d.next(3) == 0 { olds.append(link); let c = m.connect(); link = c.link; rep(c.replies) } else if d.next(2) == 0 { rep(m.interrupted(link)) } else { rep(m.cancel(link, id: offers.last ?? "")) }
    case 32: if d.next(3) == 0 { w = UInt32(d.next(3) + 7); let c = m.bind(w); b = c.binding; rep(c.replies) } else { rep(m.tick(now)) }
    default: if let f = ids.last { _ = m.observe(f, action: m.report?.id ?? "", now: now) } } }
  if let x = got.first(where: { $0.value > 1 }), olds.isEmpty { j.say("\(x.key) 回了 \(x.value) 次") }
  return j }
let rounds = CommandLine.arguments.dropFirst().compactMap(Int.init).first ?? 20_000, base = UInt64(CommandLine.arguments.dropFirst().compactMap(Int.init).dropFirst().first ?? 1)
do { var wrong = 0, commits = 0, pieces = 0, frames = 0, during = 0, first = ""; for i in 0..<rounds { let j = shuffle(base &* 1_000_003 &+ UInt64(i), 120, waits: i % 2 == 0); commits += j.commits; pieces += j.pieces; frames += j.frames; during += j.during; if !j.bad.isEmpty { wrong += 1; if first.isEmpty { first = "种子 \(i)：\(j.bad)" } } }
  t("乱叫 \(rounds) 局、每局 120 步：违规 0", wrong == 0, "\(wrong) 局 \(first)"); t("乱叫的局里真动过手、动手时真送过画面", commits > rounds / 40 && pieces > rounds / 40 && during > rounds / 400, "\(commits) \(pieces) \(during)"); print("     动手 \(commits) 次、发 \(pieces) 下、送帧 \(frames)、其中动手期间 \(during)") }
do { var c = 0; for i in 0..<2000 { c += shuffle(UInt64(i) &+ 77, 120, false).commits }; t("默认拒绝：乱叫 2000 局，一次都没动", c == 0, "\(c)") }

// —— 假的模型服务：自己记每一轮是在答哪次送话、开始想的时候真看过哪一帧。收和发各排各的队，都有延迟，按先后到 ——
// 它的脾气是照官方文档写的，没连过真服务。哪一条不成立，下面都单独试
struct Manner { var waits = true /* 提完动作停下等结果 */, closes = true /* 被打断的那一轮末了还会来一个“说完” */, merges = false /* 连着两次送话并成一轮答 */, each = false /* 一次提好几个，回一个结果就接着说，不等齐 */, own = false /* 自己听见人声就另起一轮（没用手动断句） */, split = false /* 一次提的几个，分几条消息来 */ }
final class Server { enum Up { case frame(UInt64), said(Int, Set<UInt64>), result(String, UInt64?) }; enum Down { case word, tool([String]), done, cut, revoke(String) }
  private struct Turn { var k: Knows, waiting: Set<String> = [], words = 0, one = false /* 提的几个里已经回了一个 */ }
  let how: Manner, link: UInt64; var up: [Up] = [], down: [Down] = [], calls: [String: Knows] = [:]; private var all = Knows(), cur: Turn?, name = 0
  init(_ how: Manner, _ link: UInt64) { self.how = how; self.link = link }
  private func chop() { guard let c = cur else { return }; down.append(.cut); for x in c.waiting.sorted() { down.append(.revoke(x)) }; if how.closes { down.append(.done) }; cur = nil }
  func hear() { guard !up.isEmpty else { return }; switch up.removeFirst() {
    case .frame(let f): all.frame = max(all.frame, f)
    case .said(let n, let a): all.news = max(all.news, n); all.acts.formUnion(a); if how.merges, let c = cur, c.words == 0, c.waiting.isEmpty { cur!.k = all } else { chop(); cur = Turn(k: all) }
    case .result(let id, let a): if let a { all.acts.insert(a) }; if how.waits, cur?.waiting.remove(id) != nil, how.each || cur!.waiting.isEmpty { cur!.k = all; cur!.one = true } } } // 结果到了接着说：这时候又看了一眼
  func think(_ d: inout Dice) { if cur == nil { if how.own, d.next(6) == 0 { cur = Turn(k: all) }; return }; if how.waits, !cur!.waiting.isEmpty, !(how.each && cur!.one) { return }
    switch d.next(8) { case 0...2: cur!.words += 1; down.append(.word)
    case 3...5: var ids: [String] = []; cur!.one = false; for _ in 0..<(d.next(5) == 0 ? 2 : 1) { name += 1; let id = "\(link).\(name)"; calls[id] = cur!.k; cur!.waiting.insert(id); cur!.words += 1; ids.append(id) }; if how.split { for x in ids { down.append(.tool([x])) } } else { down.append(.tool(ids)) }
    case 6: down.append(.done); cur = nil
    default: if d.next(4) == 0 { chop() } } } } // 它自己断了一下
func serve(_ seed: UInt64, _ steps: Int, _ how: Manner, limits waits: Bool) -> (j: Judge, replies: [String: Int], seen: Int) {
  var d = Dice(s: seed &* 0x9E3779B97F4A7C15 | 1), now = 1000.0, v: UInt64 = 0, voices: [UInt64] = [], token: UInt64?, stamp: UInt64?, offer = "", acting = "", left = 0, owe: [String] = [], got: [String: Int] = [:], fly: UInt64?, tell = true, seen = 0, which: [String: UInt64] = [:] /* 哪个编号是哪一次动手 */; var lim = T.Limits(); lim.waits = waits
  let m = T(lim, allow: { _ in true }), j = Judge(); m.trace = j.take; var s = Server(how, m.connect().link), old: Server?, w: UInt32 = 7, b = m.bind(7).binding, ids: [UInt64] = []
  func rep(_ r: [T.Reply]) { for x in r { got[x.id, default: 0] += 1; if x.id.hasPrefix("\(s.link).") { owe.append(x.id) } else { tell = true } } /* 旧连接上的动作，结果没法按编号送给新连接：写进现状里说 */ }
  func shoot() { if let f = m.push(1, binding: b, window: w, taken: now, now: now) { ids.append(f) }; if fly == nil, let f = m.next(now) { fly = f.id; s.up.append(.frame(f.id)) } }
  func landed(_ ok: Bool = true) { if let f = fly { fly = nil; rep(m.sent(f, link: s.link, ok: ok, now: now)) } }
  func say() { m.asked(s.link); s.up.append(.said(j.news, j.acts)); tell = false }
  func answer() { guard !owe.isEmpty else { return }; let id = owe.removeFirst(); m.asked(s.link, result: id); if !lim.waits { tell = true }; s.up.append(.result(id, which[id])) }
  func heard(_ s: Server) { guard !s.down.isEmpty else { return }; switch s.down.removeFirst() {
    case .word: m.began(s.link)
    case .tool(let all): for id in all { m.began(s.link); j.truth = s.calls[id]; let r = m.propose(s.link, id: id, "press", now: now); j.truth = nil; rep(r); if r.isEmpty, m.state == "offered" { offer = id } }
    case .done: m.ended(s.link)
    case .cut: rep(m.interrupted(s.link)); tell = true
    case .revoke(let id): rep(m.cancel(s.link, id: id)) } }
  for _ in 0..<steps { now += Double(d.next(25)); if d.next(400) == 0 { now += 4500 }
    switch d.next(40) {
    case 0...5: shoot()
    case 6...9: landed(d.next(60) != 0)
    case 10...15: s.hear()
    case 16...20: s.think(&d)
    case 21...26: heard(s)
    case 27: if let o = old { heard(o); o.think(&d) } // 旧连接上迟到的
    case 28...29: if tell || d.next(6) == 0 { say() }
    case 30...31: answer()
    case 32...33: if m.state == "offered" { let st = d.next(3) == 0 ? stamp : m.stamp(); j.truth = s.calls[offer]; switch m.commit(offer, st, now: now) { case .go(let k): token = k; acting = offer; which[offer] = k; left = 1 + d.next(4); case .wait: break; case .no(let r): rep(r) }; j.truth = nil } else { stamp = m.stamp() }
    case 34...36: if let k = token { if left > 0, m.go(k, now: now) { left -= 1 } else { rep(m.finish(k, whole: left == 0, now: now)); token = nil } }
    case 37: switch d.next(12) { case 0...1: v += 1; voices.append(v); m.open(v); case 2...6: if !voices.isEmpty { let words = d.next(3) == 0; rep(m.close(voices.removeFirst(), words: words, now: now)); if words { tell = true } }
      case 7: rep(m.block(T.Block.allCases[d.next(3)])); tell = true; default: for x in T.Block.allCases { m.unblock(x, now: now) } }
    case 38: switch d.next(12) { case 0: old = s; let c = m.connect(); s = Server(how, c.link); fly = nil; owe = []; rep(c.replies); tell = true; case 1: w = UInt32(7 + d.next(2)); let c = m.bind(w); b = c.binding; rep(c.replies); tell = true; case 2: for x in voices { rep(m.close(x, words: false, now: now)) }; voices = []; default: rep(m.tick(now)) }; if m.connectedLink == 0 { old = s; let c = m.connect(); s = Server(how, c.link); fly = nil; owe = []; rep(c.replies); tell = true }
    default: if let f = ids.last, m.observe(f, action: acting, now: now) { seen += 1 } } }
  if let x = got.first(where: { $0.value > 1 }) { j.say("\(x.key) 回了 \(x.value) 次") }
  return (j, got, seen) }
func campaign(_ s: String, _ n: Int, _ how: Manner, limits: Bool = true) -> (wrong: Int, commits: Int, first: String) { var wrong = 0, commits = 0, pieces = 0, during = 0, seen = 0, first = ""
  for i in 0..<n { let r = serve(base &* 7_000_003 &+ UInt64(i), 400, how, limits: limits); commits += r.j.commits; pieces += r.j.pieces; during += r.j.during; seen += r.seen; if !r.j.bad.isEmpty { wrong += 1; if first.isEmpty { first = "种子 \(i)：\(r.j.bad)" } } }
  print("     \(s)：\(n) 局，动手 \(commits) 次、发 \(pieces) 下、动手期间送帧 \(during)、看到生效 \(seen)，违规 \(wrong) 局"); return (wrong, commits, first) }
do { let n = max(200, rounds / 4)
  // 量过、信它等结果的时候
  for (s, h) in [("照文档的脾气", Manner()), ("提好几个动作、回一个就接着说", Manner(each: true))] { let r = campaign("信·" + s, n, h); t("假服务（\(s)）：当它知道的，它真知道", r.wrong == 0, "\(r.wrong) 局 \(r.first)"); t("假服务（\(s)）：不是靠一概不动混过去", r.commits > n / 2, "\(r.commits)") }
  for (s, h) in [("打断以后不来“说完”", Manner(closes: false)), ("两次送话并成一轮", Manner(merges: true))] { let r = campaign("信·" + s, n, h); t("假服务（\(s)）：宁可不动，也不做错", r.wrong == 0, "\(r.wrong) 局 \(r.first)") }
  // 默认：没量过就不信。它是哪种脾气都不许错
  for (s, h) in [("照文档的脾气", Manner()), ("提完接着说", Manner(waits: false)), ("几个动作分几条消息来", Manner(split: true)), ("回一个就接着说、又分几条来", Manner(each: true, split: true)), ("打断以后不来“说完”", Manner(closes: false)), ("两次送话并成一轮", Manner(merges: true)), ("提完接着说、不来“说完”、还并轮", Manner(waits: false, closes: false, merges: true))] { let r = campaign("不信·" + s, n, h, limits: false); t("假服务（默认不信，\(s)）：没做错", r.wrong == 0, "\(r.wrong) 局 \(r.first)"); if h.closes, !h.merges { t("假服务（默认不信，\(s)）：也动得了手", r.commits > n / 4, "\(r.commits)") } }
  // 前提不成立会怎样：这几样是规矩管不了的，接真服务以前必须先量。顺便证明裁判抓得到错
  let a = campaign("对照·它自己听见人声就另起一轮", n, Manner(own: true), limits: false), b = campaign("对照·信它等结果，其实它接着说", n, Manner(waits: false), limits: true), c = campaign("对照·信它一条消息说全，其实分几条来", n, Manner(split: true), limits: true); t("前提不成立时会出错，裁判抓得到", a.wrong > 0 && b.wrong > 0 && c.wrong > 0, "\(a.wrong) \(b.wrong) \(c.wrong)") }

// —— 真的几条线程一起来：一条送画面、一条发、一条说话、一条提议并动手 ——
do { let m = T(allow: { _ in true }), j = Judge(); m.trace = j.take; let link = m.connect().link, b = m.bind(7).binding, stop = DispatchTime.now().uptimeNanoseconds + 2_000_000_000; func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e6 }; func on() -> Bool { DispatchTime.now().uptimeNanoseconds < stop }; let g = DispatchGroup(), q = DispatchQueue(label: "t", attributes: .concurrent)
  q.async(group: g) { while on() { m.push(1, binding: b, window: 7, taken: now(), now: now()); usleep(300) } }
  q.async(group: g) { while on() { if let f = m.next(now()) { usleep(500); m.sent(f.id, link: link, ok: true, now: now()) } else { usleep(100) } } }
  q.async(group: g) { var v: UInt64 = 0, d = Dice(s: 5); while on() { v += 1; m.open(v); usleep(UInt32(d.next(400))); _ = m.close(v, words: d.next(4) == 0, now: now()); usleep(UInt32(500 + d.next(3000))) } }
  q.async(group: g) { var d = Dice(s: 9); while on() { usleep(UInt32(4000 + d.next(4000))); let x = T.Block.allCases[d.next(3)]; _ = m.block(x); usleep(UInt32(d.next(800))); m.unblock(x, now: now()) } }
  q.async(group: g) { var i = 0; while on() { i += 1; m.ended(link); m.ended(link); m.asked(link); usleep(1200); m.began(link); let id = "x\(i)"; _ = m.propose(link, id: id, "press", now: now()); for _ in 0..<20 { if case .go(let k) = m.commit(id, m.stamp(), now: now()) { var whole = true; for _ in 0..<4 { if !m.go(k, now: now()) { whole = false; break }; usleep(150) }; _ = m.finish(k, whole: whole, now: now()); break }; usleep(60) } } }
  g.wait(); t("五条线程真并发两秒：违规 0", j.bad.isEmpty, "\(j.bad)"); t("并发里真动过手", j.commits > 50 && j.during > 5, "\(j.commits) \(j.during)"); print("     动手 \(j.commits) 次、发 \(j.pieces) 下、送帧 \(j.frames)、其中动手期间 \(j.during)") }

// —— 拿编的数看看几个时刻差多少（不是真机、不是真服务的速度） ——
do { let k = Kit(); k.see(); k.ask("a"); let r = (k.start("a") ?? 0), t0 = k.now; var fly: (UInt64, Double)?, seen = 0, clock = t0, done = false, lastPiece = 0.0, answer = 0.0
  while clock < t0 + 1500 { clock += 1; k.now = clock; if Int(clock - t0) % 83 == 0 { k.shot() } // 每秒 12 帧
    if let x = fly { if clock - x.1 >= 80 { _ = k.m.sent(x.0, link: k.link, ok: true, now: clock); if !done { seen += 1 }; fly = nil } } else if let f = k.m.next(clock) { fly = (f.id, clock); if lastPiece > 0, clock > lastPiece + 120 { _ = k.m.observe(f.id, action: "a", now: clock) } }
    let e = Int(clock - t0); if !done, e % 30 == 0, e <= 300 { _ = k.m.go(r, now: clock); lastPiece = clock }; if !done, e == 315 { k.out += k.m.finish(r, whole: true, now: clock); done = true; answer = clock } }
  let x = k.rep.marks; t("编的一趟：动手期间也有新帧送到", seen >= 2, "\(seen)"); t("编的一趟：发完、返回、拍到变化、送到模型，四个时刻依次往后", (x.last ?? -1) < (x.returned ?? -1) && (x.returned ?? -1) <= answer && (x.changedTaken ?? -1) > (x.last ?? -1) + 120 && (x.changedSent ?? -1) > (x.changedTaken ?? -1), "\(x)")
  print("     编的数：定下来 0，第一下 \(Int((x.first ?? -1) - x.committed))，最后一下 \(Int((x.last ?? -1) - x.committed))，返回 \(Int((x.returned ?? -1) - x.committed))，拍到变化 \(Int((x.changedTaken ?? -1) - x.committed))，送到模型 \(Int((x.changedSent ?? -1) - x.committed)) 毫秒；动手期间送到 \(seen) 帧") }
print("过 \(n - bad) 没过 \(bad)"); exit(bad == 0 ? 0 : 1)

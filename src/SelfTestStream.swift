// 自检：边收边做。全用假大脑，不花额度、不碰屏幕、不拿全机那把锁
import Foundation

// 照给的碎片一段段说。hold = 停在这儿等放行，用来摆出“前一步已经在做、后面还没说完”的时序
private final class Mouth: Thinker {
  enum Bit { case say(String), again, hold, fail(String) }
  private let l = NSLock(); private var turns: [[Bit]], open = false, gone = false, talking = false; private(set) var asked = 0, crossed = false // crossed：上一问还没说完就又来问
  init(_ t: [[Bit]]) { turns = t }
  convenience init(_ s: [String]) { self.init([s.map { .say($0) }]) }
  func go() { l.withLock { open = true } }
  func abandon() { l.withLock { gone = true } }
  func close() {}
  func ask(_ text: String, image: Data?) async throws -> String { try await ask(text, image: image) { _ in } }
  func ask(_ text: String, image: Data?, piece: @escaping (String?) -> Void) async throws -> String {
    let bits: [Bit] = l.withLock { asked += 1; if talking { crossed = true }; talking = true; return turns.isEmpty ? [] : turns.removeFirst() }; defer { l.withLock { talking = false } }; var all = ""
    for b in bits { if l.withLock({ gone }) { throw CancellationError() }
      switch b { case .say(let s): all += s; piece(s); await Task.yield()
      case .again: all = ""; piece(nil)
      case .hold: while !l.withLock({ open }) { if l.withLock({ gone }) { throw CancellationError() }; try await Task.sleep(nanoseconds: 1_000_000) }; l.withLock { open = false }
      case .fail(let m): throw Fail(m) } }
    return all }
}
private final class Plain: Thinker { let s: String; init(_ x: String) { s = x }; func ask(_ text: String, image: Data?) async throws -> String { s }; func abandon() {}; func close() {} }

extension SelfTest {
  private final class Notes { private let l = NSLock(); private var bad: [String] = [], all: [String] = [], n = 0
    func t(_ s: String, _ ok: Bool) { l.withLock { n += 1; if !ok { bad.append(s) } } }
    func add(_ s: String) { l.withLock { all.append(s) } }
    func take() -> [String] { l.withLock { let x = all; all = []; return x } }
    var count: Int { l.withLock { all.count } }
    var fails: ([String], Int) { l.withLock { (bad, n) } } }
  // 切碎。n = 0 时长短随机，种子固定，每次一样
  private static func chop(_ s: String, _ n: Int, _ seed: UInt32 = 7) -> [String] { var r = seed, o: [String] = [], left = Substring(s)
    while !left.isEmpty { r = r &* 1664525 &+ 1013904223; let k = n > 0 ? n : Int(r >> 8) % 9 + 1; o.append(String(left.prefix(k))); left = left.dropFirst(k) }; return o }
  private static func steps(_ s: String) -> [[String: Any]] { Agent.parse(s)?["steps"] as? [[String: Any]] ?? [] }
  private static func same(_ a: [[String: Any]], _ b: [[String: Any]]) -> Bool { (a as NSArray).isEqual(to: b) }
  private static let cuts: [(Int, UInt32)] = [(1, 0), (3, 0), (0, 7), (0, 99), (0, 12345), (100_000, 0)]

  static func stream(_ t: (String, Bool) -> Void) {
    let good = [
      #"{"steps":[{"do":"press","id":3},{"do":"type","id":9,"text":"他说：\"{好}\" 再\\ 完]}"},{"do":"menu","path":["File","Save…"]}],"expect":"好 }]","done":true,"ok":true,"say":"做完了"}"#,
      "```json\n{\n  \"say\": \"先说 {\\\"steps\\\":[{}]}\",\n  \"done\" : false , \"n\": -1.5e3, \"x\":null,\r\n  \"steps\" : [ { \"do\" : \"wait\" , \"ms\" : 5 } ,\n {\"do\":\"draw\",\"paths\":[[[1,2],[3,4.5]],[[0,0],[9,9]]]} ]\n}\n```",
      #"好的，这就做：{"st\u0065ps":[{"do":"\u0070ress","id":1},{"do":"type","id":2,"text":"👨‍👩‍👧 \ud83d\ude00 é が\n\t\/"}],"done":true}"#,
      #"{"note":{"steps":[{"do":"press","id":99}]},"list":["steps",[{"do":"x"}]],"steps":[{"do":"press","id":1,"steps":[{"do":"no"}]}],"done":false}"#,
      #"{"steps":[],"done":true,"say":"好"}"#, #"{"done":true}"#, #"[{"steps":[{"do":"look"}]}]"#, #"{"steps":[{"do":"press","id":1,},],"done":true,}"#]
    for (i, s) in good.enumerated() { let want = steps(s); for (n, seed) in cuts { var p = Steps(); for c in chop(s, n, seed) { p.feed(c) }; t("stream sample \(i) cut \(n)/\(seed)", !p.broken && same(p.all, want)) } }
    t("samples have steps", good.map { steps($0).count } == [3, 2, 2, 1, 0, 0, 1, 1])
    let a = good[0], first = a.range(of: #""id":3}"#)!; var p = Steps(); p.feed(String(a[..<a.index(before: first.upperBound)])); t("not before the brace", p.all.isEmpty); p.feed("}"); t("right at the brace", p.all.count == 1)
    // 坏的：看不懂的地方往后一步都不交，而且一定对不上账
    let bad: [(String, Int)] = [(#"{"steps":[{"do":"press","id":1},{"do":"pre"#, 1), (#"{"steps":[{"do":"press","id":1}{"do":"press","id":2}]}"#, 1), (#"{"steps":[{"do":"press","id":1},"x",{"do":"press","id":2}],"done":true}"#, 1), (#"{"steps":[{"do":"press","id":1}],"steps":[{"do":"press","id":2}]}"#, 1),
      (#"我先 {做} 这个：{"steps":[{"do":"press","id":1}]}"#, 0), (#"{"steps":{"do":"press","id":1}}"#, 0), (#"{"steps" [{"do":"press","id":1}]}"#, 0), (#"{"steps":[{"do":"press" "id":1}],"done":true}"#, 0), (#"{"steps":[{"do":"press","id":1}],"done":true}{"steps":[{"do":"press","id":2}]}"#, 1), ("做不了。", 0), ("", 0)]

    func l(_ o: [String: Any]) -> Data { (try! JSONSerialization.data(withJSONObject: o)) + Data([10]) }
    func word(_ s: String) -> Data { l(["type": "stream_event", "event": ["type": "content_block_delta", "index": 1, "delta": ["type": "text_delta", "text": s]]]) }
    let start = l(["type": "stream_event", "event": ["type": "message_start"]]), think = l(["type": "stream_event", "event": ["type": "content_block_delta", "delta": ["type": "thinking_delta", "thinking": "{\"steps\":["]]]), noise = l(["type": "system", "subtype": "status"]) + Data("不是 JSON\n".utf8)
    func fin(_ s: String, _ err: Bool = false) -> Data { l(["type": "result", "is_error": err, "result": s]) }
    let o = Notes(), d = DispatchSemaphore(value: 0)
    Task.detached { [good] in
      func until(_ c: () -> Bool) async -> Bool { let e = mono() + 2000; while !c(), mono() < e { try? await Task.sleep(nanoseconds: 1_000_000) }; return c() }
      func said(_ w: Wire, _ q: String, _ n: Notes) -> Task<String, Never> { Task { do { return try await w.ask(Data(q.utf8)) { n.add($0 ?? "重来") } } catch { return "错：" + ((error as? Fail)?.msg ?? "取消") } } }

      // ———— 那根线：两问背靠背、迟到的尾巴、重新开口、断线 ————
      let sent = Notes(), w = Wire(patience: 0.25) { sent.add(String(decoding: $0, as: UTF8.self)) }, x = Notes(), y = Notes()
      let r1 = said(w, "一", x); _ = await until { sent.count == 1 }; let r2 = said(w, "二", y); try? await Task.sleep(nanoseconds: 20_000_000); o.t("second question waits", sent.count == 1)
      w.feed(noise + start + think + word("甲") + word("乙") + fin("甲乙") + start + word("丙") + fin("丙")) // 全挤在一次里到
      let (v1, v2) = (await r1.value, await r2.value); _ = await until { sent.count == 2 } /* 写是另一条队列干的，这里答得比写还快 */; o.t("back to back", v1 == "甲乙" && v2 == "丙" && x.take() == ["甲", "乙"] && y.take() == ["丙"] && sent.take() == ["一", "二"])
      let r3 = said(w, "三", x); _ = await until { sent.count == 1 }; for b in start + word("碎") + start + word("好") + fin("好") { w.feed(Data([b])) }; let v3 = await r3.value; o.t("byte by byte, started over", v3 == "好" && x.take() == ["碎", "重来", "好"])
      _ = sent.take(); let v4 = await said(w, "四", x).value; o.t("no answer", v4 == "错：Claude 60 秒没有回答"); let r5 = said(w, "五", y); try? await Task.sleep(nanoseconds: 20_000_000); o.t("late tail still holds the line", sent.take() == ["四"])
      w.feed(word("旧") + fin("旧")); _ = await until { sent.count == 1 }; w.feed(word("新") + fin("新")); let v5 = await r5.value; o.t("late tail goes to nobody", v5 == "新" && x.take() == [] && y.take() == ["新"])
      let r6 = said(w, "六", x); _ = await until { sent.count == 2 }; w.feed(fin("额度用完了", true)); let v6 = await r6.value; o.t("error answer", v6 == "错：额度用完了")
      // 整段到齐就先交卷；但结束那行没来，下一问还不能发出去。没到齐的、报错的，照旧等结束那行
      func whole(_ s: String) -> Data { l(["type": "assistant", "message": ["content": [["type": "text", "text": s]]]]) }
      _ = (sent.take(), x.take(), y.take()); let ra = said(w, "甲问", x); _ = await until { sent.count == 1 }; w.feed(word("{\"steps\":") + word("[]}") + whole("{\"steps\":[]}")); let va = await ra.value, rb = said(w, "乙问", y); try? await Task.sleep(nanoseconds: 20_000_000)
      o.t("handed in early, line still held", va == "{\"steps\":[]}" && sent.take() == ["甲问"]); w.feed(fin("{\"steps\":[]}")); _ = await until { sent.count == 1 }
      w.feed(word("{\"steps") + whole("{\"steps") + whole("API Error {\"a\":1}") + fin("额度用完了", true)); let vb = await rb.value; o.t("error is still an error", vb == "错：额度用完了" && sent.take() == ["乙问"] && y.take() == ["{\"steps"]); sent.add(""); sent.add("")
      let r7 = said(w, "七", x); _ = await until { sent.count == 3 }; w.cut(CancellationError()); let v7 = await r7.value, v8 = await said(w, "八", x).value; o.t("cut", v7 == "错：取消" && v8 == "错：取消" && sent.count == 3)

      // ———— 一轮 ————
      func id(_ s: [String: Any]) -> String { "\(s["do"] ?? "")\(s["id"] ?? "")" }
      let done = Notes(); func act(_ s: [String: Any]) async throws -> (String, Bool) { done.add(id(s)); return (id(s), false) }
      let abcd = #"{"steps":[{"do":"press","id":1},{"do":"press","id":2},{"do":"press","id":3}],"done":true,"say":"好"}"#, cut = abcd.range(of: #""id":1}"#)!.upperBound, head = String(abcd[..<cut]), rest = String(abcd[cut...]), next = #"{"steps":[{"do":"press","id":7}],"done":true,"say":"下一轮"}"#
      await withTaskGroup(of: Void.self) { all in // 同时跑，省得每次构建多等几秒
        for (n, seed) in cuts {
          for (i, s) in good.enumerated() { all.addTask { let k = Notes(), want = steps(s).map(id), r = try? await Agent().round(Mouth(chop(s, n, seed)), "", nil) { k.add(id($0)); return (id($0), false) }; o.t("round \(i) cut \(n)/\(seed)", k.take() == want && r?.n == want.count && r?.failed == false && r?.raw == s && r?.json != nil && r?.did.count == want.count) } }
          for (i, (s, most)) in bad.enumerated() { all.addTask { let k = Notes(), r = try? await Agent().round(Mouth(chop(s, n, seed)), "", nil) { k.add(id($0)); return (id($0), false) }; o.t("bad \(i) cut \(n)/\(seed)", r != nil && r?.json == nil && r?.n == k.count && k.count <= most) } }
          let other = abcd.replacingOccurrences(of: #""id":3"#, with: #""id":4"#) // 第三遍还是一字不差：一步都不做。开头一样、后面不同：照做
          all.addTask { let k = Notes(), r = try? await Agent().round(Mouth(chop(abcd, n, seed)), "", nil, again: abcd) { k.add(id($0)); return (id($0), false) }; o.t("third time \(n)/\(seed)", k.count == 0 && r?.n == 0 && r?.raw == abcd && r?.json != nil) }
          all.addTask { let k = Notes(), r = try? await Agent().round(Mouth(chop(other, n, seed)), "", nil, again: abcd) { k.add(id($0)); return (id($0), false) }; o.t("not the same after all \(n)/\(seed)", k.take() == ["press1", "press2", "press4"] && r?.n == 3 && r?.failed == false) } } }
      do { let r = try await Agent().round(Plain(abcd), "", nil, act: act); o.t("all at once", r.n == 3 && done.take().count == 3) } catch { o.t("all at once", false) }

      // 第一步必须在后半段还没说之前就开始做：后半段要等第一步放行才说，等整段的写法会卡死在这里
      var m = Mouth([[.say(head), .hold, .say(rest)]]), g = Agent()
      do { let r = try await g.round(m, "", nil) { s in if id(s) == "press1" { m.go() }; return try await act(s) }; o.t("starts before the end", r.n == 3 && !r.failed && r.act != nil && r.first! <= r.act! && r.act! <= r.ms) } catch { o.t("starts before the end", false) }; _ = done.take()

      // 半路出事：没做的不做，但要等这段说完；接着问，拿到的是新的回答
      for (name, want, cutIn) in [("fail", "2 FAILED: 按不到", false), ("words", "2 and later not run: the owner interrupted", true), ("pause", "2 and later not run: the owner paused", true), ("switch", "1 ok", false)] {
        m = Mouth([[.say(head), .hold, .say(rest)], [.say(next)]]); g = Agent(); let a = g, mm = m
        do { let r = try await a.round(mm, "", nil) { s in let k = id(s); done.add(k)
            if k == "press1" { if name == "words" { a.interject("改") }; if name == "pause" { a.pause() }; DispatchQueue.global().asyncAfter(deadline: .now() + 0.03) { mm.go() }; return (k, name == "switch") }
            if name == "fail" { throw Fail("按不到") }; return (k, false) }
          o.t("\(name): stops there", done.take() == (name == "fail" ? ["press1", "press2"] : ["press1"]) && r.failed && r.cutIn == cutIn && r.res.last == want && r.json?["say"] as? String == "好" && r.did == ["press1"])
          if name == "words" { o.t("words are kept", a.leftover() == ["改"]) }; a.resume()
          let r2 = try await a.round(mm, "", nil, act: act); o.t("\(name): next answer is new", done.take() == ["press7"] && r2.json?["say"] as? String == "下一轮" && !mm.crossed)
        } catch { o.t("\(name) \(error)", false) } }
      let one = next.range(of: "],")!.lowerBound; m = Mouth([[.say(String(next[..<one])), .hold, .say(String(next[one...]))]]); g = Agent(); let late = g, lm = m
      do { let r = try await late.round(lm, "", nil) { s in late.interject("再快点"); DispatchQueue.global().asyncAfter(deadline: .now() + 0.03) { lm.go() }; return (id(s), false) }; o.t("words after the last step cut nothing", r.n == 1 && !r.failed && !r.cutIn && r.res == ["1 ok"]) } catch { o.t("words after the last step", false) }

      // 改口不能等满五秒，更不能做紧跟着的旧点击。暂停、喊停也不能算成“等完了”。
      let waiting = #"{"steps":[{"do":"wait","ms":5000},{"do":"press","id":2}],"done":true}"#
      for mode in ["words", "pause", "stop"] {
        let agent = Agent(), brain = Mouth([waiting]), calls = Notes()
        do {
          let result = try await agent.round(brain, "", nil) { step in
            calls.add(id(step))
            if id(step) == "wait" {
              let signal = Task {
                try await Task.sleep(nanoseconds: 35_000_000)
                if mode == "words" { agent.interject("左边"); agent.interject("再小点") }
                else if mode == "pause" { agent.pause() } else { agent.stop() }
              }
              let start = mono()
              defer { o.t("wait promptly interrupted: \(mode)", mono() - start < 500); signal.cancel() }
              try await agent.waitForStep(5000)
            }
            return (id(step), false)
          }
          o.t("wait discarded: \(mode)", mode != "stop" && result.cutIn && result.failed &&
              result.did.isEmpty && result.res.first?.contains("WAIT INTERRUPTED") == true &&
              result.res.last?.contains("2 and later not run") == true)
          o.t("ordered corrections: \(mode)", agent.leftover() == (mode == "words" ? ["左边", "再小点"] : []))
        } catch { o.t("wait cancelled: \(mode)", mode == "stop" && error is CancellationError) }
        o.t("no stale click: \(mode)", calls.take() == ["wait"])
      }
      do {
        let a = Agent(), start = mono()
        try await a.waitForStep(75)
        o.t("normal wait finishes", mono() - start >= 74)
        a.interject("改"); a.stop()
        try await a.waitForStep(0)
        o.t("stop wins", false)
      } catch { o.t("stop wins", error is CancellationError) }

      // 临时识别只挡住旧计划，不把半句话送给模型。用最终结果替换，再恢复。
      do {
        let a = Agent()
        o.t("ignore idle correction", !a.startCorrection("改成"))
        a.arm()
        o.t("ignore unrelated speech", !a.startCorrection("音乐") && !a.startCorrection("嗯"))
        let r = try await a.round(Mouth([abcd]), "", nil) { step in
          done.add(id(step))
          if id(step) == "press1" {
            o.t("pending correction", a.startCorrection("改成…") && !a.startCorrection("改成红色"))
          }
          return (id(step), false)
        }
        o.t("partial never authorizes second step", done.take() == ["press1"] && r.cutIn && a.leftover().isEmpty)
        a.interject("改成蓝色")
        o.t("final replaces partial", a.finishCorrection(confirmed: true) && !a.hearingCorrection && a.leftover() == ["改成蓝色"])
        try await a.waitForStep(0)
        for manual in [true, false] {
          o.t("new correction", a.startCorrection("等一下"))
          if manual { a.pause() }
          _ = a.finishCorrection(confirmed: manual)
          do { try await a.waitForStep(0); o.t("pause remains active", false) }
          catch { o.t("pause preserved after partial", !(error is CancellationError)) }
          a.resume(); try await a.waitForStep(0)
        }
        _ = a.startCorrection("换成"); a.stop()
        o.t("stop clears pending speech", !a.hearingCorrection && !a.finishCorrection(confirmed: true) && a.stopped)
      } catch { o.t("partial correction flow", false) }

      for mode in ["yes", "deny", "invalid", "change", "paused", "partial", "stop"] {
        let a = Agent()
        a.arm()
        a.confirm = { [weak a] _, _, _ in
          switch mode {
          case "change": a?.interject("不要点，改成预览")
          case "partial": _ = a?.startCorrection("改成")
          case "paused": a?.pause(); a?.resume()
          case "stop": a?.stop()
          case "invalid": return -1
          case "deny": return 1
          default: break
          }
          return 0
        }
        do {
          let result = try await a.currentAnswer("test", ["yes","no"], nil)
          o.t("fresh answer only: \(mode)", (mode == "yes" && result == 0) || (mode == "deny" && result == 1))
        } catch let error as Fail {
          o.t("stale answer: \(mode)", (mode == "invalid" && error.code == "refused") ||
            (["change","partial","paused"].contains(mode) && error.code == "owner_busy"))
          if mode == "change" { o.t("preserve new request", a.leftover() == ["不要点，改成预览"]) }
        } catch { o.t("cancel answer: \(mode)", mode == "stop" && error is CancellationError) }
      }

      do {
        let a = Agent(), seen = Notes()
        let r = try await a.round(Mouth([abcd]), "", nil) { step in
          seen.add(id(step)); a.pause(); a.resume()
          return (id(step), false)
        }
        o.t("instant resume retires old steps", r.cutIn && r.failed && seen.take() == ["press1"])
        _ = try await a.round(Mouth([next]), "", nil) { step in seen.add(id(step)); return (id(step), false) }
        o.t("next plan can proceed", seen.take() == ["press7"])
      } catch { o.t("pause-resume boundary", false) }

      for attempt in 0...1 {
        let a = Agent()
        var selected = false
        let decision = Hand.step(open: true, shut: false, taps: attempt, since: 350,
                                 value: "旧值", was: "旧值", want: "目标", popup: true)
        a.interject("别选了")
        do {
          if decision == .press {
            try Hand.pressChoice(check: { try a.checkInput() }) { selected = true }
          }
          o.t("stale dropdown answer was not blocked", false)
        } catch {
          o.t("open dropdown blocks stale pick \(attempt)", !selected && (error as? Fail)?.code == "owner_busy")
        }
      }

      // 喊停：后半段永远不来也要马上停住
      m = Mouth([[.say(head), .hold]]); g = Agent(); let sg = g, sm = m, t0 = mono()
      do { _ = try await sg.round(sm, "", nil) { s in done.add(id(s)); sg.stop(); return (id(s), false) }; o.t("stop", false) } catch { o.t("stop", error is CancellationError && done.take() == ["press1"] && mono() - t0 < 300) }; sm.abandon()
      m = Mouth([[.hold]]); g = Agent(); let tg = g, tm = m; DispatchQueue.global().asyncAfter(deadline: .now() + 0.03) { tg.stop() }
      do { _ = try await tg.round(tm, "", nil, act: act); o.t("stop while thinking", false) } catch { o.t("stop while thinking", error is CancellationError && done.take() == []) }; tm.abandon()

      // 他没同意：当场返回，不等后半段；没说完的那截，下一次问之前先等它说完
      m = Mouth([[.say(head), .hold, .say(rest)], [.say(next)]]); g = Agent(); let rg = g, rm = m
      do { let r = try await rg.round(rm, "", nil) { _ in throw Fail("机主没同意：点「删除」", "refused") }; o.t("refused returns at once", r.end?.code == "refused" && r.n == 1 && r.json == nil)
        let later = Task { try await rg.round(rm, "", nil, act: act) }; try await Task.sleep(nanoseconds: 40_000_000); o.t("next question waits for the tail", rm.asked == 1); rm.go(); let r2 = try await later.value; o.t("then gets its own answer", r2.json?["say"] as? String == "下一轮" && done.take() == ["press7"] && !rm.crossed)
      } catch { o.t("refused \(error)", false) }

      // 同一问里断线重来：还没动手就当没发生；已经做了一步就不再往下做，按失败处理
      do { let r = try await Agent().round(Mouth([[.say(#"{"steps":[{"do":"pr"#), .again, .say(abcd)]]), "", nil, act: act); o.t("started over in time", done.take().count == 3 && r.json != nil) } catch { o.t("started over in time", false) }
      m = Mouth([[.say(head), .hold, .again, .say(abcd)]]); g = Agent(); let am = m
      do { let r = try await g.round(am, "", nil) { s in done.add(id(s)); am.go(); try await Task.sleep(nanoseconds: 30_000_000); return (id(s), false) }; o.t("started over too late", done.take() == ["press1"] && r.n == 1 && r.json == nil) } catch { o.t("started over too late", false) }
      do { _ = try await Agent().round(Mouth([[.say(head), .fail("Claude 会话断了")]]), "", nil, act: act); o.t("lost midway", false) } catch { o.t("lost midway", (error as? Fail)?.msg == "Claude 会话断了" && done.take().count <= 1) }
      d.signal() }
    t("stream tests finish", d.wait(timeout: .now() + 30) == .success); let (f, n) = o.fails; for x in f { t("stream: \(x)", false) }; t("stream ran \(n)", n > 130)
  }
}

#if TESTING
// 把一次给全的假大脑改成一截一截吐字，真窗口测试用：Agent.think = { _, _ in Drip(Script()) }
final class Drip: Thinker { let b: Thinker, size: Int, gap: Double; init(_ b: Thinker, size: Int = 12, gap: Double = 0.02) { self.b = b; self.size = size; self.gap = gap }
  func ask(_ text: String, image: Data?) async throws -> String { try await b.ask(text, image: image) }
  func ask(_ text: String, image: Data?, piece: @escaping (String?) -> Void) async throws -> String { let s = try await b.ask(text, image: image); var left = Substring(s); while !left.isEmpty { piece(String(left.prefix(size))); left = left.dropFirst(size); try await Task.sleep(nanoseconds: UInt64(gap * 1e9)) }; return s }
  func abandon() { b.abandon() }
  func close() { b.close() } }
#endif

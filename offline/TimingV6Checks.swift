import Foundation

// 不调用模型、麦克风、窗口或真实输入。输入是单调毫秒时间点。
func timingV6Checks() throws {
  let clock = LiveTiming()
  let early = clock.begin(at: 100)
  precondition(clock.id(for: 100) == early)
  let events: [(LiveTiming.Stage, Double)] = [
    (.verified, 1830), (.sent, 1800), (.shown, 640), (.confirmed, 1770),
    (.proposed, 550), (.finalized, 600), (.lastVoice, 400),
    (.lastVoice, 390), (.shown, 650), (.confirmed, .nan), (.sent, .infinity)
  ]
  DispatchQueue.concurrentPerform(iterations: events.count) { i in
    clock.mark(early, events[i].0, at: events[i].1)
  }
  precondition(clock.summary().active == 1 && clock.summary().metrics.isEmpty)
  clock.finish(early, .success)
  clock.finish(early, .failure)
  clock.mark(early, .lastVoice, at: 900)
  precondition(clock.id(for: 100) == nil)
  let m = clock.turn(early)!.intervals!
  precondition(m[.speech] == 300 && m[.proposal] == 150 && m[.localFinal] == 200)
  precondition(m[.display] == 40 && m[.toShow] == 240 && m[.userWait] == 1130)
  precondition(m[.dispatch] == 30 && m[.verification] == 30)
  precondition(m[.toSend] == 1400 && m[.toVerify] == 1430)
  precondition(m[.machineToSend] == 270 && m[.machineToVerify] == 300)

  let late = clock.begin(at: 2000), missing = clock.begin(at: 2000)
  precondition(clock.id(for: 2000) == nil)
  clock.finish(missing, .success)
  precondition(clock.id(for: 2000) == late)
  clock.finish(late, .failure)
  let reversed = clock.begin(at: 5000)
  for (stage, time) in events { clock.mark(reversed, stage, at: time) }
  clock.finish(reversed, .success)
  let cut = clock.begin(at: 5100)
  clock.cancelAll()
  clock.finish(cut, .success)
  clock.mark(cut, .sent, at: 6000)
  precondition(clock.turn(cut)?.times[.sent] == nil)
  let s = clock.summary()
  precondition(s.success == 1 && s.failure == 1 && s.incomplete == 2 && s.cancelled == 1 && s.active == 0)
  precondition(s.metrics[.toSend]?.n == 1 && s.metrics[.userWait]?.p95 == 1130)
  precondition(!s.text.contains(early.uuidString) && s.text.contains("用户确认等待"))

  let many = LiveTiming()
  DispatchQueue.concurrentPerform(iterations: 100) { i in
    let start = Double(i * 1000), id = many.begin(at: start)
    let stamps: [Double] = [0, 100, 120, 160, 170, 180 + Double(i+1), 310, 320]
    for (stage, offset) in zip(LiveTiming.Stage.allCases, stamps) {
      many.mark(id, stage, at: start + offset)
    }
    many.finish(id, .success)
    _ = many.summary()
  }
  let summary = many.summary(), waits = summary.metrics[.userWait]!
  precondition(summary.success == 100 && waits.n == 100 && waits.p50 == 60 && waits.p95 == 105)
  precondition(summary.metrics[.machineToVerify]?.p50 == 159 && summary.metrics[.toVerify]?.p95 == 220)
  print("PASS native timing simulation • 100 concurrent turns • out-of-order callbacks, separate confirmation wait, incomplete, cancellation and failure")
}

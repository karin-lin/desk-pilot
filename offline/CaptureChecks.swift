import Foundation

func checkCapture() async throws {
  let stopped = Once(), changed = Once(), complete = Once()
  let v = try await Eye.bounded(until: mono()+500, stopped: { false }, revised: { false }) { 42 }
  precondition(v == 42)
  for mode in ["timeout", "change", "stop"] {
    let t = mono()
    do {
      _ = try await Eye.bounded(until: t + (mode == "timeout" ? 35 : 800),
                                stopped: { mode == "stop" && stopped.done },
                                revised: { mode == "change" && changed.done }) {
        if mode == "change" { _ = changed.first() }
        if mode == "stop" { _ = stopped.first() }
        try await Task.sleep(nanoseconds: 150_000_000)
        _ = complete.first()
        return "stale"
      }
      preconditionFailure("late image accepted")
    } catch let e as Fail {
      precondition((mode == "timeout" && e.code == "no_reply") || (mode == "change" && e.code == "owner_busy"))
    } catch is CancellationError { precondition(mode == "stop") }
    precondition(mono()-t < 150)
  }
  try await Task.sleep(nanoseconds: 170_000_000)
  precondition(complete.done)
  print("PASS capture success, timeout, change, stop and late callbacks")
}

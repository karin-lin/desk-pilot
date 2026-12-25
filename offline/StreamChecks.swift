// 离线注入分片，测到的是分片入队到第一步可取的时间，不含模型或真实操作。
import Foundation

enum StreamChecks {
  private final class Source: Thinker {
    let pipe = AsyncStream.makeStream(of: String?.self)
    func ask(_ text: String, image: Data?) async throws -> String { fatalError("stream expected") }
    func ask(_ text: String, image: Data?, piece: @escaping (String?) -> Void) async throws -> String {
      var all = ""
      for await part in pipe.stream {
        if let part { all += part } else { all = "" }
        piece(part)
      }
      return all
    }
    func close() { pipe.continuation.finish() }
    func abandon() { close() }
  }

  private static func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e6 }
  private static func until(_ r: Reply, _ condition: () -> Bool) async throws {
    let limit = now() + 1000
    while true {
      let v = r.revision
      if condition() { return }
      if r.done { precondition(condition(), "missing stream event"); return }
      precondition(now() < limit, "stream timeout")
      try await r.waitForChange(since: v)
    }
  }

  private static func checkSignal() async throws {
    let signal = ChangeSignal(), previous = signal.revision
    signal.wake()
    let current = signal.revision, start = now()
    try await signal.waitForChange(since: previous, timeoutMS: 1000)
    try await signal.waitForChange(since: current, timeoutMS: 0)
    precondition(current != previous && now() - start < 500, "wake before registration lost")
    let waiting = Task { try await signal.waitForChange(since: current, timeoutMS: 1000) }
    let cancelled = Task { try await signal.waitForChange(since: current, timeoutMS: 1000) }
    try await Task.sleep(nanoseconds: 2_000_000)
    let interrupt = now()
    cancelled.cancel()
    do { try await cancelled.value; fatalError("cancellation ignored") } catch is CancellationError {}
    precondition(signal.revision == current)
    signal.wake()
    try await waiting.value
    precondition(now() - interrupt < 500, "cancel or wake waited for timer")
    let idle = now()
    try await signal.waitForChange(since: signal.revision, timeoutMS: 20)
    precondition(now() - idle >= 18, "custom timeout ignored")
  }

  static func run() async throws {
    try await checkSignal()
    let old = Source(), live = Source()
    let a = Reply(old, "old", nil), b = Reply(live, "live", nil)
    let v = b.revision
    a.wake()
    precondition(a.revision > 0 && b.revision == v)
    b.wake() // 先通知，后等待
    try await b.waitForChange(since: v)
    precondition(b.revision != v && !b.done)
    let quiet = b.revision, start = now()
    try await b.waitForChange(since: quiet)
    precondition(now() - start >= 6 && b.revision == quiet, "idle wait returned too early")
    let gate = AsyncStream.makeStream(of: Void.self)
    let cancelled = Task {
      for await _ in gate.stream {}
      try await b.waitForChange(since: quiet)
    }
    cancelled.cancel()
    gate.continuation.finish()
    do { try await cancelled.value; fatalError("cancel ignored") } catch is CancellationError {}
    old.pipe.continuation.yield(#"{"steps":[{"id":99}]}"#)
    old.close()
    try await until(a) { a.done }
    precondition(b.revision == quiet)
    try await withThrowingTaskGroup(of: Void.self) { group in
      for _ in 0..<8 {
        group.addTask { try await until(b) { b.revision != quiet } }
      }
      try await Task.sleep(nanoseconds: 1_000_000)
      b.wake()
      try await group.waitForAll()
    }
    let fresh = b.revision, began = now()
    try await b.waitForChange(since: fresh)
    precondition(now() - began >= 6 && b.revision == fresh, "stale timer resumed a new wait")
    live.pipe.continuation.yield(#"{"steps":[{"id":1"#)
    try await until(b) { b.first != nil }
    guard case .wait = b.next() else { fatalError("incomplete step") }
    live.pipe.continuation.yield(nil)
    live.pipe.continuation.yield(#"{"steps":[{"id":2}]}"#)
    live.close()
    try await until(b) { b.done }
    try await b.waitForChange(since: b.revision)
    guard case .step(let step) = b.next(), step["id"] as? Int == 2, case .end = b.next(),
          try b.whole().json != nil else { fatalError("stale step after retry") }

    var samples: [Double] = []
    for i in 0..<40 {
      let source = Source(), r = Reply(source, "sample", nil)
      source.pipe.continuation.yield(#"{"steps":[{"id":"#)
      try await until(r) { r.first != nil }
      let producer = Task {
        try await Task.sleep(nanoseconds: 1_000_000)
        let sent = now()
        source.pipe.continuation.yield("\(i)}")
        return sent
      }
      var id: Int?
      try await until(r) {
        if case .step(let step) = r.next() { id = step["id"] as? Int }
        return id != nil
      }
      let seen = now(), sent = try await producer.value
      samples.append(seen - sent)
      precondition(id == i && !r.done)
      source.pipe.continuation.yield("]}")
      source.close()
      try await until(r) { r.done }
      guard case .end = r.next(), try r.whole().json != nil else { fatalError("duplicate or lost step") }
    }
    samples.sort()
    print(String(format: "PASS stream chunk to step (40) p50 %.3f p95 %.3f max %.3f ms", samples[19], samples[37], samples[39]))
  }
}

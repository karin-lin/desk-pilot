import Foundation

// 每个列表各持有一个实例。所有列表更新、改口和最终交付都在主线程串行完成。
// infer 只提名稳定 ID。apply 负责在自己的列表中执行一次并核对实际结果。
@MainActor final class TrackFlow {
  private final class Request {
    let deadline: ContinuousClock.Instant
    let initial: Set<String>
    let apply: (String, Int) -> Bool
    let complete: (String) -> Void
    var remaining: Set<String>
    var rows: [String]
    var worker: Task<Void, Never>?
    var timer: Task<Void, Never>?
    var applying = false

    init(rows: [String], authorized: Set<String>, lifetime: Duration,
         apply: @escaping (String, Int) -> Bool, complete: @escaping (String) -> Void) {
      deadline = ContinuousClock.now.advanced(by: lifetime)
      initial = authorized.intersection(rows)
      remaining = initial
      self.rows = rows
      self.apply = apply
      self.complete = complete
    }

    func retire(_ status: String, interrupt: Bool) {
      timer?.cancel()
      if interrupt { worker?.cancel() }
      complete(status)
    }
  }

  private let lifetime: Duration
  private var current: Request?
  var active: Bool { current != nil }

  init() { lifetime = .seconds(8) }
  #if TESTING
  init(testLifetime: Duration) { lifetime = testLifetime }
  #endif

  private static func unique(_ rows: [String]) -> Bool {
    !rows.isEmpty && Set(rows).count == rows.count && rows.allSatisfy {
      !$0.isEmpty && $0.trimmingCharacters(in: .whitespacesAndNewlines) == $0 &&
        $0.rangeOfCharacter(from: .controlCharacters) == nil
    }
  }

  func run(rows: [String], authorized: Set<String>, infer: @escaping () async throws -> String,
           apply: @escaping (String, Int) -> Bool, complete: @escaping (String) -> Void) {
    let next = Request(rows: rows, authorized: authorized, lifetime: lifetime, apply: apply, complete: complete)
    let old = current
    current = next
    old?.retire("cancelled", interrupt: true)
    // 旧完成回调也可能同步触发取消或第三次指令。
    guard current === next else { return }
    guard Self.unique(rows) else { finish(next, "stale"); return }
    guard !next.initial.isEmpty else { finish(next, "mismatch"); return }

    // 超时不等待模型响应。即便供应端忽略取消，也不能占住新请求或再次回写。
    let deadline = next.deadline
    next.timer = Task { [weak self, weak next] in
      do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
      guard let next else { return }
      self?.finish(next, "stale", interrupt: true)
    }
    next.worker = Task { [weak self, weak next] in
      guard !Task.isCancelled, next != nil else { return }
      guard ContinuousClock.now < deadline else {
        if let next { self?.finish(next, "stale") }
        return
      }
      do {
        let id = try await infer()
        guard let next else { return }
        self?.deliver(next, id)
      } catch {
        guard let next else { return }
        let status = error is CancellationError ? "cancelled" : "failed"
        self?.finish(next, ContinuousClock.now < deadline ? status : "stale")
      }
    }
  }

  func moved(_ rows: [String]) {
    guard let request = current, !request.applying else { return }
    guard ContinuousClock.now < request.deadline, Self.unique(rows) else {
      finish(request, "stale", interrupt: true); return
    }
    // 离开可见范围的候选不能因下一次滚动又出现而复活。
    request.remaining.formIntersection(rows)
    guard !request.remaining.isEmpty else { finish(request, "stale", interrupt: true); return }
    request.rows = rows
  }

  func cancel() {
    if let request = current { finish(request, "cancelled", interrupt: true) }
  }

  private func deliver(_ request: Request, _ id: String) {
    guard current === request, !request.applying else { return }
    guard ContinuousClock.now < request.deadline else { finish(request, "stale"); return }
    guard request.initial.contains(id) else { finish(request, "mismatch"); return }
    guard request.remaining.contains(id), let row = request.rows.firstIndex(of: id) else {
      finish(request, "stale"); return
    }
    // 查行与交付之间没有 await。apply 若同步引起下一条指令，finish 也不会覆盖新状态。
    guard ContinuousClock.now < request.deadline else { finish(request, "stale"); return }
    request.applying = true
    let verified = request.apply(id, row)
    finish(request, verified ? "verified" : "failed")
  }

  private func finish(_ request: Request, _ status: String, interrupt: Bool = false) {
    guard current === request else { return }
    current = nil
    request.retire(status, interrupt: interrupt)
  }
}

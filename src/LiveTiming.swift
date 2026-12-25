import Foundation

// 每个原生连接持有一份。只接受本地 UUID、阶段、结果和单调毫秒数，不保存内容或远端调用 ID。
final class LiveTiming: @unchecked Sendable {
  enum Stage: CaseIterable, Sendable {
    case onset, lastVoice, finalized, proposed, shown, confirmed, sent, verified
  }
  enum Outcome: Sendable { case success, failure, cancelled }
  enum Metric: String, CaseIterable, Sendable {
    case speech = "说话时长", localFinal = "末音到定稿", proposal = "末音到提议"
    case display = "两路就绪到展示", toShow = "末音到展示", userWait = "用户确认等待"
    case dispatch = "确认到发送", verification = "发送到核验"
    case toSend = "末音到发送", toVerify = "末音到核验"
    case machineToSend = "末音到发送（扣除确认等待）", machineToVerify = "末音到核验（扣除确认等待）"
  }
  struct Turn: Sendable {
    let id: UUID
    fileprivate(set) var times: [Stage: Double]
    fileprivate(set) var outcome: Outcome?
    // 两路并行，提议可以先于本地定稿。回调顺序不参与计算，不把缺失的时间当成零。
    var intervals: [Metric: Double]? {
      guard let onset = times[.onset], let end = times[.lastVoice],
            let local = times[.finalized], let model = times[.proposed],
            let show = times[.shown], let yes = times[.confirmed],
            let send = times[.sent], let verify = times[.verified],
            onset <= end, end <= min(local, model), max(local, model) <= show,
            show <= yes, yes <= send, send <= verify else { return nil }
      return [.speech: end-onset, .localFinal: local-end, .proposal: model-end,
              .display: show-max(local,model), .toShow: show-end, .userWait: yes-show,
              .dispatch: send-yes, .verification: verify-send, .toSend: send-end,
              .toVerify: verify-end, .machineToSend: (show-end)+(send-yes),
              .machineToVerify: (show-end)+(verify-yes)]
    }
  }
  struct Stats: Sendable {
    let n: Int, p50: Double, p95: Double
    fileprivate init(_ values: [Double]) {
      let sorted = values.sorted()
      n = sorted.count
      // 最近秩，样本数不足 20 时 p95 取最大值。
      p50 = sorted[(sorted.count-1)/2]
      p95 = sorted[(95*sorted.count-1)/100]
    }
  }
  struct Summary: Sendable {
    // success 表示成功且时间齐全。成功但缺时间或时间倒置的单列为 incomplete。
    fileprivate(set) var success = 0, failure = 0, cancelled = 0, incomplete = 0, active = 0
    fileprivate(set) var metrics: [Metric: Stats] = [:]
    var text: String {
      var rows = ["成功且计时完整 \(success) · 失败 \(failure) · 取消 \(cancelled) · 计时不全 \(incomplete) · 进行中 \(active)"]
      if !metrics.isEmpty {
        rows.append("成功话轮 P50 / P95（毫秒）")
        for metric in Metric.allCases {
          guard let s = metrics[metric] else { continue }
          rows.append(metric.rawValue + String(format: " %.1f / %.1f", s.p50, s.p95))
        }
      }
      return rows.joined(separator: "\n")
    }
  }

  private let lock = NSLock()
  private var entries: [UUID: Turn] = [:]

  @discardableResult func begin(at onset: Double = mono()) -> UUID {
    lock.withLock {
      let id = UUID()
      entries[id] = Turn(id: id, times: onset.isFinite && onset >= 0 ? [.onset: onset] : [:])
      return id
    }
  }

  // 同一时间若有多个候选就不关联，防止串轮。
  func id(for onset: Double) -> UUID? {
    lock.withLock {
      var match: UUID?
      for t in entries.values where t.outcome == nil && t.times[.onset] == onset {
        guard match == nil else { return nil }
        match = t.id
      }
      return match
    }
  }

  func mark(_ id: UUID, _ stage: Stage, at time: Double = mono()) {
    guard stage != .onset, time.isFinite, time >= 0 else { return }
    lock.withLock {
      guard var t = entries[id], t.outcome == nil else { return }
      // 末音取最后一个有声点，其他事件取首次发生的时间。
      let prior = t.times[stage] ?? time
      t.times[stage] = stage == .lastVoice ? max(prior,time) : min(prior,time)
      entries[id] = t
    }
  }

  func finish(_ id: UUID, _ outcome: Outcome) {
    lock.withLock {
      guard entries[id]?.outcome == nil else { return }
      entries[id]?.outcome = outcome
    }
  }

  // 已发送的动作仍需要回读。用户新一句话只取消尚未发出的操作。
  func cancelUnsent() {
    lock.withLock {
      for id in entries.keys where entries[id]?.outcome == nil && entries[id]?.times[.sent] == nil {
        entries[id]?.outcome = .cancelled
      }
    }
  }

  func cancelAll() {
    lock.withLock {
      for id in entries.keys where entries[id]?.outcome == nil { entries[id]?.outcome = .cancelled }
    }
  }

  func turn(_ id: UUID) -> Turn? { lock.withLock { entries[id] } }

  func summary() -> Summary {
    let snapshot = lock.withLock { Array(entries.values) }
    var result = Summary(), samples: [Metric: [Double]] = [:]
    for t in snapshot {
      switch t.outcome {
      case nil: result.active += 1
      case .cancelled: result.cancelled += 1
      case .failure: result.failure += 1
      case .success:
        guard let intervals = t.intervals else { result.incomplete += 1; continue }
        result.success += 1
        for (metric,value) in intervals { samples[metric,default: []].append(value) }
      }
    }
    result.metrics = samples.mapValues(Stats.init)
    return result
  }
}

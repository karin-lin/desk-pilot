import Foundation

// 与屏幕流使用相同的单调毫秒时钟。只保留计时点，绝不存音频。
struct UtteranceTiming: Sendable {
  var onset: Double?, lastVoice: Double?, endpoint: Double?, partial: Double?, final: Double?
  var basis = "callback"
  var sampleClock: Bool { basis != "callback" }
  func metrics(sent: Double, first: Int?, action: Int?, completed: Double) -> [String:Int] {
    guard let lastVoice, let final, final >= lastVoice, sent >= final else { return [:] }
    var result = ["speechToSend": Int(sent-lastVoice), "asr": Int(final-lastVoice),
                  "speechToComplete": Int(completed-lastVoice)]
    if let endpoint { result["endpoint"] = Int(endpoint-lastVoice) }
    if let onset, let partial { result["firstPartial"] = Int(partial-onset) }
    if let first { result["speechToToken"] = Int(sent-lastVoice) + first }
    if let action { result["speechToDispatch"] = Int(sent-lastVoice) + action }
    return result
  }
}
final class UtteranceClock {
  private let lock = NSLock()
  private var state = UtteranceTiming()
  var snapshot: UtteranceTiming { lock.withLock { state } }
  func start(_ t: Double) { lock.withLock { state.onset = t; state.lastVoice = t } }
  func end(_ t: Double, silence: Double, sampleEnd: Double? = nil, remainder: Double = 0, basis:String = "host") {
    lock.withLock { state.endpoint = t
      state.basis = sampleEnd == nil ? "callback" : basis
      state.lastVoice = min(t,(sampleEnd ?? t)-silence-remainder) }
  }
  func text(_ complete: Bool) { lock.withLock {
    if complete { state.final = mono() } else if state.partial == nil { state.partial = mono() }
  } }
}

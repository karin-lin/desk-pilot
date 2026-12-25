#if TESTING
import Foundation

private final class StreamLeaseCheck: @unchecked Sendable {
  private let lock = NSLock()
  private var open = true
  func revoke() { lock.withLock { open = false } }
  func valid() -> Bool { lock.withLock { open } }
}

func agnesStreamChecks() async throws {
  typealias F = AgnesStream.Failure
  typealias Chunk = (Data, UInt64)
  let url = URL(string: "https://apihub.agnes-ai.com/v1/chat/completions")!
  let key = "offline-test-secret", jpeg = Data([255,216,255,217]), ids: Set<String> = ["A17","Q83"]
  func http(_ mime: String = "text/event-stream", _ code: Int = 200) -> HTTPURLResponse {
    HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: ["Content-Type": mime + "; charset=UTF-8"])!
  }
  let json = http("application/json")
  func event(_ content: String?, _ finish: String? = nil) -> String {
    let delta: [String: Any] = content.map { ["content": $0] } ?? ["role": "assistant"]
    let choice: [String: Any] = ["index": 0, "delta": delta, "finish_reason": finish as Any? ?? NSNull()]
    let data = try! JSONSerialization.data(withJSONObject: ["choices": [choice]])
    return "data: " + String(decoding: data, as: UTF8.self) + "\r\n\r\n"
  }
  func plain(_ s: String) -> String {
    #"{"choices":[{"index":0,"message":{"role":"assistant","content":"\#(s)"},"finish_reason":"stop"}]}"#
  }
  func ask(_ chunks: [Chunk], _ response: HTTPURLResponse, _ valid: @escaping () -> Bool = {true}) async throws -> AgnesStream.Answer {
    try await AgnesStream.simulate(jpeg, prompt: "右侧的紫色星形", ids: ids, key: key, valid: valid) { req in
      precondition(req.url == url && req.httpMethod == "POST" && !req.httpShouldHandleCookies)
      precondition(req.value(forHTTPHeaderField: "Authorization") == "Bearer " + key)
      precondition(req.value(forHTTPHeaderField: "Cache-Control") == "no-store")
      let body = req.httpBody!, raw = String(decoding: body, as: UTF8.self)
      precondition(!raw.contains(key) && !ids.contains(where: raw.contains))
      let payload = try JSONSerialization.jsonObject(with: body) as! [String: Any]
      precondition(payload["model"] as? String == "agnes-3.0-flash" && payload["stream"] as? Bool == true)
      precondition(payload["temperature"] as? Int == 0 && payload["max_tokens"] as? Int == 32)
      precondition((payload["chat_template_kwargs"] as? [String: Bool])?["enable_thinking"] == false)
      precondition(payload["tools"] == nil)
      return (response, chunks)
    }
  }
  func reject(_ expected: F, _ operation: () async throws -> AgnesStream.Answer) async {
    do { _ = try await operation(); fatalError("unexpected answer") }
    catch { precondition(error as? F == expected, "unexpected error category") }
  }

  await reject(.disabled) { try await AgnesStream.choose(jpeg, prompt: "test", ids: ids, key: key, valid: {true}) }
  let done = "data: [DONE]\r\n\r\n"
  let stream = ": 测试\r\n\r\n" + event(nil) + event("") + event("A") + event("17") + event("", "stop") + done
  let split = try await ask(stream.utf8.map { (Data([$0]), 0) }, http())
  precondition(split.id == "A17" && split.firstMS <= split.totalMS)
  let measured = try await ask([(Data((event(nil) + event(" \t\n")).utf8), 0),
                                (Data((event("") + event("Q")).utf8), 12_000_000),
                                (Data((event("83", "stop") + done).utf8), 14_000_000)], http())
  precondition(measured.id == "Q83" && measured.firstMS >= 10 && measured.totalMS - measured.firstMS >= 12)
  let fallback = try await ask(plain("NONE").utf8.map { (Data([$0]), 0) }, json)
  precondition(fallback.id == "NONE" && fallback.firstMS == fallback.totalMS)
  let eof = try await ask([(Data((event("A17","stop") + "data: [DONE]").utf8), 0)], http())
  precondition(eof.id == "A17")

  func usage(_ entries: String, extra: String = "") -> String {
    let json = #"{"id":"x","object":"chat.completion.chunk","model":"agnes-3.0-flash","created":0,"choices":[\#(entries)],"usage":{"total_tokens":20}\#(extra)}"#
    return "data: " + json + "\r\n\r\n"
  }
  let empty = #"{"index":0,"delta":{}}"#, null = #"{"index":0,"delta":null}"#
  let stop = event("A17", "stop")
  for tail in [usage(empty), usage(null), usage("")] {
    let r = try await ask((stop + tail + done).utf8.map { (Data([$0]), 0) }, http())
    precondition(r.id == "A17")
  }
  let rejectedTails = [
    usage(#"{"index":0,"delta":{"content":"Q83"}}"#),
    usage(#"{"index":0,"delta":{"content":""}}"#),
    usage(#"{"index":0,"delta":{"tool_calls":[]}}"#),
    usage(#"{"index":0,"delta":{},"tools":[]}"#),
    usage(#"{"index":1,"delta":null}"#), usage(#"{"index":false,"delta":null}"#),
    usage(#"{"delta":null}"#), usage(#"{"index":0}"#), usage(empty + "," + null),
    usage(null, extra: #","tool_calls":[{}]"#), usage("", extra: #","content":"Q83""#),
    usage(empty) + usage(null), #"data: {"choices":[{"index":0,"delta":{}}]}"# + "\n\n"
  ]
  for tail in rejectedTails {
    await reject(.response) { try await ask([(Data((stop + tail + done).utf8), 0)], http()) }
  }

  let cases: [(String, HTTPURLResponse, F)] = [
    (event("A17") + event("Q83","stop") + done, http(), .invalidID),
    (event("A17","stop"), http(), .response),
    (event("A17") + done, http(), .response),
    (event("A17","length") + done, http(), .response),
    (event("A17","stop") + event("Q83") + done, http(), .response),
    ("data: bad\n\n", http(), .response),
    ("data: {\"choices\":[{\"delta\":{\"content\":\"A17\",\"tool_calls\":[{}]},\"finish_reason\":\"stop\"}]}\n\n" + done, http(), .response),
    (plain("a17"), json, .invalidID), (plain("A18"), json, .invalidID),
    (plain("A17."), json, .invalidID), (plain("Ａ17"), json, .invalidID),
    (plain(String(repeating: "x", count: 33)), json, .tooLarge),
    (String(repeating: " ", count: 32_769), json, .tooLarge),
    (plain("A17"), http("text/html"), .response),
    (key, http("application/json", 302), .http(302)), (key, http("application/json", 429), .http(429))
  ]
  for (body,response,expected) in cases {
    await reject(expected) { try await ask([(Data(body.utf8), 0)], response) }
  }
  for prompt in ["", "编号 A17"] {
    await reject(.invalidInput) {
      try await AgnesStream.simulate(jpeg, prompt: prompt, ids: ids, key: key, valid: {true}) { _ in fatalError("prompt sent") }
    }
  }
  await reject(.timeout) {
    try await AgnesStream.simulate(jpeg, prompt: "红色", ids: ids, key: key, valid: {true}) { _ in throw URLError(.timedOut) }
  }
  let lease = StreamLeaseCheck()
  do {
    _ = try await AgnesStream.simulate(jpeg, prompt: "红色", ids: ids, key: key, valid: lease.valid) { _ in
      lease.revoke()
      try await Task.sleep(nanoseconds: 2_000_000_000)
      fatalError("permission revocation ignored")
    }
    fatalError("expired result accepted")
  } catch is CancellationError {}
  let task = Task { try await ask([(Data(stream.utf8), 2_000_000_000)], http()) }
  try await Task.sleep(nanoseconds: 5_000_000)
  task.cancel()
  do { _ = try await task.value; fatalError("cancel ignored") } catch is CancellationError {}
  print("PASS AgnesStream offline SSE + JSON • byte splits, content timing, no answer leakage, invalid IDs, tools, limits, revoke, cancel, HTTP and timeout")
}
#endif

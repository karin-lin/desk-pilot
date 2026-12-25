#if TESTING
import Foundation
import CoreGraphics
import ImageIO

private final class ReviewLease: @unchecked Sendable {
  private let lock = NSLock()
  private var open = true
  func revoke() { lock.withLock { open = false } }
  func valid() -> Bool { lock.withLock { open } }
}

func agnesChecks() async throws {
  let image = CGContext(data: nil, width: 2048, height: 512, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!.makeImage()!
  let key = "offline-only-fake"
  let url = URL(string: "https://apihub.agnes-ai.com/v1/chat/completions")!
  func response(_ status: Int = 200, other: Bool = false, size: Int = -1) -> HTTPURLResponse {
    var headers = ["Content-Type": "application/json; charset=utf-8"]
    if size >= 0 { headers["Content-Length"] = String(size) }
    return HTTPURLResponse(url: other ? url.appendingPathComponent("moved") : url,
                           statusCode: status, httpVersion: nil, headerFields: headers)!
  }
  func answer(_ text: String, tools: Bool = false, stop: Bool = true) throws -> Data {
    var msg: [String: Any] = ["role": "assistant", "content": text]
    if tools { msg["tool_calls"] = [["id": "forbidden"]] }
    return try JSONSerialization.data(withJSONObject: ["choices": [["message": msg, "finish_reason": stop ? "stop" : "length"] as [String: Any]]])
  }
  func rejected(_ work: () async throws -> String) async {
    do { _ = try await work(); fatalError("unexpected review accepted") }
    catch { precondition(!String(describing: error).contains(key)) }
  }
  await rejected { try await AgnesReview.review(image, key: key, valid: {true}) }
  for bad in ["", "bad\r\nheader", String(repeating: "x", count: 1025)] {
    await rejected {
      try await AgnesReview.simulate(image, key: bad, valid: {true}) { _ in fatalError("invalid key sent") }
    }
  }
  let ok = try answer("  列表已展开。检查当前选中项。\n")
  let result = try await AgnesReview.simulate(image, key: key, valid: {true}) { req in
    precondition(req.url == url && req.httpMethod == "POST" && !req.httpShouldHandleCookies)
    precondition(req.value(forHTTPHeaderField: "Authorization") == "Bearer " + key)
    precondition(req.value(forHTTPHeaderField: "Cache-Control") == "no-store")
    let data = req.httpBody!
    precondition(!String(decoding: data, as: UTF8.self).contains(key))
    let payload = try JSONSerialization.jsonObject(with: data) as! [String: Any]
    precondition(payload["model"] as? String == "agnes-3.0-flash" && payload["tools"] == nil)
    precondition(payload["max_tokens"] as? Int == 192 && payload["stream"] as? Bool == false)
    let messages = payload["messages"] as! [[String: Any]]
    precondition(messages.map { $0["role"] as! String } == ["system", "user"])
    let parts = messages[1]["content"] as! [[String: Any]]
    precondition(parts.map { $0["type"] as! String } == ["text", "image_url"])
    let uri = (parts[1]["image_url"] as! [String: String])["url"]!, prefix = "data:image/jpeg;base64,"
    precondition(uri.hasPrefix(prefix))
    let jpeg = Data(base64Encoded: String(uri.dropFirst(prefix.count)))!
    let source = CGImageSourceCreateWithData(jpeg as CFData, nil)!
    let decoded = CGImageSourceCreateImageAtIndex(source, 0, nil)!
    precondition(decoded.width == 1280 && decoded.height == 320 && jpeg.count <= 600_000)
    return (response(), ok)
  }
  precondition(result == "列表已展开。检查当前选中项。")
  let cases: [(HTTPURLResponse, Data)] = [
    (response(302), ok), (response(401), ok), (response(other: true), ok),
    (response(size: 40_000), ok), (response(), ok + Data(repeating: 32, count: 33_000)),
    (response(), try answer("  ")), (response(), try answer(String(repeating: "a", count: 241))),
    (response(), try answer("拒绝", tools: true)), (response(), try answer(key)),
    (response(), try answer("半截", stop: false)), (response(), Data("{}".utf8))
  ]
  for pair in cases {
    await rejected { try await AgnesReview.simulate(image, key: key, valid: {true}) { _ in pair } }
  }
  await rejected {
    try await AgnesReview.simulate(image, key: key, valid: {false}) { _ in fatalError("expired frame sent") }
  }
  for delay in [false, true] {
    let lease = ReviewLease()
    do {
      _ = try await AgnesReview.simulate(image, key: key, valid: lease.valid) { _ in
        lease.revoke()
        if delay { try await Task.sleep(nanoseconds: 2_000_000_000); fatalError("in-flight revocation ignored") }
        return (response(), ok)
      }
      fatalError("stale answer accepted")
    } catch is CancellationError {}
  }
  let cancelled = Task {
    try await AgnesReview.simulate(image, key: key, valid: {true}) { _ in
      try await Task.sleep(nanoseconds: 2_000_000_000)
      return (response(), ok)
    }
  }
  cancelled.cancel()
  do { _ = try await cancelled.value; fatalError("cancel ignored") } catch is CancellationError {}
  print("PASS Agnes single-frame mock • fixed endpoint, JPEG, bounded text, refusal of tools, redirection, expiry and cancellation • no network")
}
#endif

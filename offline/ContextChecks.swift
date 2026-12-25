import Foundation

func checkContext() async throws {
  func frame(_ n: UInt8, _ t: Int) -> PastImage { PastImage(jpeg:Data([n]),ms:t) }
  let past = [frame(3,250),frame(1,0),frame(2,140),frame(4,16000),PastImage(jpeg:Data(),ms:300)]
  let list = ContextTurn.content("question",image:Data([9]),past:past)
  let images = list.compactMap { ($0["source"] as? [String:Any])?["data"] as? String }
  precondition(images == [2,3,9].map { Data([UInt8($0)]).base64EncodedString() })
  precondition(list.count == 7 && (list[4]["text"] as? String)?.contains("CURRENT") == true)
  precondition(ContextTurn.content("q",image:nil,past:past).count == 1)
  let time = UtteranceTiming(onset:500,lastVoice:1000,endpoint:1640,partial:800,final:1680)
  let metrics = time.metrics(sent:1700,first:125,action:230,completed:2000)
  precondition(metrics["speechToDispatch"] == 930 && metrics["speechToToken"] == 825 && metrics["asr"] == 680)
  precondition(UtteranceTiming().metrics(sent:100,first:nil,action:nil,completed:111).isEmpty)
  let sent = AsyncStream.makeStream(of:Data.self)
  let wire = Wire(patience:2) { line in sent.continuation.yield(line) }
  var reader = sent.stream.makeAsyncIterator()
  let first = Task { try await wire.ask(Data([1])) { _ in } }
  let one = await reader.next()
  precondition(one == Data([1]))
  let invalid = Task { try await wire.ask(Data([2]), { _ in }, valid:{ false }, posted:{ fatalError("posted stale image") }) }
  try await Task.sleep(nanoseconds:25_000_000)
  let last = Task { try await wire.ask(Data([3])) { _ in } }
  let response = Data("{\"type\":\"result\",\"result\":\"ok\"}\n".utf8)
  wire.feed(response)
  let three = await reader.next()
  precondition(three == Data([3]))
  wire.feed(response)
  _ = try await first.value; _ = try await last.value
  do { _ = try await invalid.value; fatalError("stale queued context passed") }
  catch is ContextExpired {}
  sent.continuation.finish()
  precondition(Model.endsSight("停") && Model.endsSight("停止看屏") && !Model.endsSight("这是什么颜色"))
  try await Replay.historyChecks()
  print("PASS: AV context order, caps, expiry, silence timing, queued invalidation, next request, live stop")
}

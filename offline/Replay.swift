import Foundation
import CoreVideo
import CoreGraphics

// 专用测试入口。使用项目内的普通话测试文件及程序生成的纯色帧，不打开窗口，永远不执行模型步骤。
private final class FrameReplay: Feed {
  func startCapture() async throws {}
  func stopCapture() async throws {}
  func push(_ rgb: UInt32, to live: Live) {
    var out: CVPixelBuffer?
    guard CVPixelBufferCreate(nil,320,180,kCVPixelFormatType_32BGRA,nil,&out) == kCVReturnSuccess, let buf = out else { fatalError() }
    CVPixelBufferLockBaseAddress(buf, [])
    let base = CVPixelBufferGetBaseAddress(buf)!
    for y in 0..<180 {
      base.advanced(by:y*CVPixelBufferGetBytesPerRow(buf)).assumingMemoryBound(to: UInt32.self).initialize(repeating:0xff000000|rgb,count:320)
    }
    CVPixelBufferUnlockBaseAddress(buf, [])
    live.take(buf, from:self)
  }
}

enum Replay {
  static func historyChecks() async throws {
    let live = Live(), source = FrameReplay()
    let task = Task { try await live.run(source,win:1,size:CGSize(width:320,height:180),pid:2) }
    while !live.running { try await Task.sleep(nanoseconds:1_000_000) }
    let t = mono()
    source.push(0xFF0000,to:live); try await task.value
    try await Task.sleep(nanoseconds:160_000_000)
    source.push(0x0000FF,to:live)
    try await Task.sleep(nanoseconds:160_000_000)
    source.push(0x00FF00,to:live)
    let now = live.latestImage()
    let pair = live.history(from:t,before:mono(),current:now)
    precondition(pair.count == 2 && pair[0].ms < pair[1].ms)
    precondition(live.history(from:t-16000,before:mono(),current:now).isEmpty)
    precondition(live.history(from:t,before:mono(),current:nil).isEmpty)
    live.stop(); source.push(0x0000FF,to:live)
    precondition(live.latestImage() == nil && live.history(from:t,before:mono(),current:now).isEmpty)
  }
  static func recognize(_ path: String, quick: Bool, video: @escaping () -> Void) async throws -> (String, UtteranceTiming) {
    let voice = Voice(), file = try FileSource(URL(fileURLWithPath:path),fast:false)
    let events = AsyncStream.makeStream(of: Result<(String, UtteranceTiming), Error>.self)
    voice.quickEndpoint = quick
    voice.make = { file }
    voice.talking = { if $0 { video() } }
    voice.route.send = { ticket, event in
      switch event {
      case .failure(let msg): events.continuation.yield(.failure(Fail(msg)))
      case .finalText(let s): events.continuation.yield(.success((s,ticket.clock.snapshot)))
      default: break
      }
    }
    defer { events.continuation.finish(); voice.close() }
    return try await within(18_000,"测试识别") {
      await voice.start(lang:"zh-CN",keep:true)
      for await e in events.stream { return try e.get() }
      throw Fail("识别未返回")
    }
  }
  static func run(_ path: String, online: Bool, count: Int) async throws {
    guard !Real.ok else { throw Fail("禁用真实输入后才能测试") }
    Sent.save = { _ in }; Sent.load = { [:] }
    let store = URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("build/simulated/"+UUID().uuidString)
    try FileManager.default.createDirectory(at:store,withIntermediateDirectories:true)
    Place.use(store); Turn.at = store; Trace.out = store
    let choice = CommandLine.arguments.contains("--haiku") ? "haiku" : "sonnet"
    let model = online ? try Brain(model:choice, system:Agent.system) : nil
    defer { model?.close() }
    for i in 0..<count {
      let live = Live(), source = FrameReplay()
      defer { live.stop() }
      let starter = Task { try await live.run(source,win:7,size:CGSize(width:320,height:180),pid:1) }
      while !live.running { try await Task.sleep(nanoseconds:1_000_000) }
      let choices: [(UInt32,String)] = [(0xef2538,"红"),(0x164aff,"蓝"),(0x00ce41,"绿"),(0xffdf00,"黄")]
      let colors = [choices[i%4],choices[(i+1)%4],choices[(i+2)%4]]
      source.push(colors[0].0,to:live); try await starter.value
      let quick = i%2 == 1, t0 = mono()
      let (words,timing) = try await recognize(path,quick:quick) {
        Task {
          try? await Task.sleep(nanoseconds: 850_000_000); source.push(colors[1].0,to:live)
          try? await Task.sleep(nanoseconds: 1200_000_000); source.push(colors[2].0,to:live)
        }
      }
      guard let onset = timing.onset, let last = timing.lastVoice, let final = timing.final, let now = live.latestImage() else { throw Fail("回放不完整") }
      let past = live.history(from:onset,before:mono(),current:now), current = Eye.jpeg(now,0.7)
      print("pass",i+1,"quick",quick,"asr",words,"history",past.map{$0.ms},"lastVoiceToFinalMs",Int(final-last))
      fflush(stdout)
      guard past.count == 2, words.replacingOccurrences(of:" ",with:"").contains("37×12") else { throw Fail("未检测到三种画面或完整语音") }
      guard let model else { continue }
      let msg = "Read-only replay test, no apps and no tools. DO NOT execute anything. Return JSON with steps empty, done true, ok true. In say, list the three frame colors in chronological order in Chinese, then the numeric answer to this recorded arithmetic task. Only answer. Transcript: " + words
      let start = mono()
      let result = try await Agent().round(ContextTurn(model,past,valid:{true}),msg,current) { _ in throw Fail("回放禁止执行动作") }
      let end = mono(), answer = result.json?["say"] as? String ?? ""
      let ok = answer.filter { "红蓝绿黄".contains($0) } == colors.map{$0.1}.joined() && answer.range(of:#"(?<![0-9])444(?![0-9])"#,options:.regularExpression) != nil && result.n == 0 && (result.json?["steps"] as? [Any])?.isEmpty == true && result.json?["done"] as? Bool == true && result.json?["ok"] as? Bool == true
      print("model", choice, "answer",answer.prefix(125),"verified",ok,"wallMs",Int(end-t0),"requestMs",Int(end-start),"firstTokenMs",result.first ?? -1,"lastVoiceToTokenMs",Int(start-last)+(result.first ?? -1),"lastVoiceToAnswerMs",Int(end-last),"onsetToAnswerMs",Int(end-onset))
      fflush(stdout)
      if !ok { throw Fail("模型结果未通过核验") }
    }
  }
}

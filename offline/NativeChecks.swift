import AVFoundation
import Foundation

private final class TestWire: @unchecked Sendable {
  private let lock = NSLock()
  private var events=[String]()
  private var active=true
  private var once=true
  var live:Bool { lock.withLock { active } }
  func end() { lock.withLock { active=false } }
  func mark(_ s:String) { lock.withLock { events.append(s) } }
  func sent(_ data:Data) {
    let j = try! JSONSerialization.jsonObject(with:data) as! [String:Any]
    if let setup=j["setup"] as? [String:Any] { precondition(setup["tools"] == nil);mark("setup");return }
    let input=j["realtimeInput"] as! [String:Any]
    if let a=input["audio"] as? [String:Any] {
      precondition(a["mimeType"] as? String == "audio/pcm;rate=16000")
      precondition(Data(base64Encoded:a["data"] as! String)?.count == 640)
      mark("audio")
    } else {
      let v=input["video"] as! [String:Any]
      precondition(v["mimeType"] as? String == "image/jpeg")
      precondition(Data(base64Encoded:v["data"] as! String)?.starts(with:[255,216]) == true)
      mark("video")
    }
  }
  var log:[String] { lock.withLock { events } }
  func next() async throws -> Data {
    if lock.withLock({ if once { once=false;return true };return false }) {
      try await Task.sleep(nanoseconds:50_000_000)
      return Data("{\"setupComplete\":{}}".utf8)
    }
    while live { try await Task.sleep(nanoseconds:10_000_000) }
    return Data("{\"serverContent\":{\"outputTranscription\":{\"text\":\"stale\"}}}".utf8)
  }
}
private final class MockInput:DeviceSource {
  var changed:()->Void={}
  var running=false
  func permit() async throws {}
  func start(_ sink:@escaping(AVAudioPCMBuffer)->Void) throws {running=true}
  func stop(){running=false}
}
private final class MockASR:Transcriber {
  var got:(String)->Void={_ in}
  func feed(_ s:[Float]) {}
  func settle() async -> (String,[String]) {("",[])}
  func close() async throws -> String {""}
  func cancel() async {}
}
func nativeChecks() async throws {
  var guardMic=NativeMicGuard()
  precondition(guardMic.allowsStart(at:50))
  guardMic.ended(at:2000)
  precondition(!guardMic.allowsStart(at:2000) && !guardMic.allowsStart(at:2999) && guardMic.allowsStart(at:3000))
  print("PASS native stop debounce for button and shortcut")

  let v=Voice(), dev=MockInput(), report=TestWire()
  v.transcriber={_,_ in MockASR()}; v.make={dev}
  v.route.send={_,event in
    if case .failure=event {report.mark("failure")}
    if case .finalText=event {report.mark("final")}
  }
  await v.start(lang:"zh-CN",keep:true)
  precondition(v.state == .listening)
  let ticket=v.route.ticket()
  v.route.receive(ticket,"把标题",busy:false)
  let late=dev.changed
  late(); late()
  v.route.receive(ticket,"把标题改红",busy:false,final:true)
  let stopAt=mono()+1200
  while report.log.isEmpty && mono()<stopAt {try await Task.sleep(nanoseconds:5_000_000)}
  precondition(v.state == .off && report.log==["failure"] && !v.route.current(ticket))
  await v.start(lang:"zh-CN",keep:true); late()
  precondition(v.state == .listening)
  v.route.receive(v.route.ticket(),"重新说",busy:false,final:true)
  precondition(report.log==["failure","final"]);v.close()
  print("PASS audio device change invalidates incomplete command, duplicate notification, delayed result and stale observer")

  let data=NativeAV.pcm([-1,0,1,.nan])
  precondition(Array(data)==[0,128,0,0,255,127,0,0])
  var tr=NativeAV.Transcript()
  func output(_ s:String,_ done:Bool=false)->[String:Any] { ["serverContent":["outputTranscription":["text":s],"turnComplete":done] as [String:Any]] }
  precondition(tr.consume(output("前"))=="前" && tr.consume(output("后",true))=="前后")
  precondition(tr.consume(output("新"))=="新")
  precondition(tr.consume(["serverContent":["interrupted":true]])=="")
  precondition(tr.consume(["toolCall":["name":"press"]])==nil)
  let t=TestWire()
  let image=CGContext(data:nil,width:16,height:16,bitsPerComponent:8,bytesPerRow:64,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
  let lease=SceneFeed.Lease(alive:{t.live},frame:{image})
  let link=NativeLink(lease:lease,key:"offline",emit:{ event in
    switch event { case .ready:t.mark("ready");case .closed:t.mark("closed");case .text:t.mark("unexpected") }
  })!
  link.mock=NativeLink.Mock(sent:t.sent,next:t.next)
  link.start()
  link.feed([0],end:mono())
  let began=mono()
  while !t.log.contains("ready"),mono()-began<1200 { try await Task.sleep(nanoseconds:5_000_000) }
  let ready=await link.waitReady()
  precondition(ready && link.timing.setupMS != nil)
  try await Task.sleep(nanoseconds:45_000_000)
  precondition(!t.log.contains("video") && link.timing.firstVideoMS==nil)
  for _ in 0..<4 { link.feed(Array(repeating:0,count:320),end:mono()) }
  while (t.log.filter{$0=="audio"}.count<4 || !t.log.contains("video")),mono()-began<1800 { try await Task.sleep(nanoseconds:5_000_000) }
  precondition(Array(t.log.prefix(2))==["setup","ready"] && t.log.contains("video") && t.log.filter{$0=="audio"}.count==4)
  precondition(t.log.firstIndex(of:"audio")! < t.log.firstIndex(of:"video")!)
  precondition(link.timing.firstAudioMS != nil && link.timing.firstVideoMS != nil && link.timing.firstTextMS==nil)
  t.end(); link.feed([0],end:mono()); try await Task.sleep(nanoseconds:150_000_000)
  precondition(t.log.last=="closed" && !t.log.contains("unexpected"))
  let revoked=await link.waitReady()
  precondition(!revoked)
  let cancel=TestWire()
  let dormant=NativeLink(lease:SceneFeed.Lease(alive:{cancel.live},frame:{image}),key:"offline",emit:{_ in cancel.mark("unexpected")})!
  dormant.mock=NativeLink.Mock(sent:cancel.sent,next:cancel.next)
  dormant.start()
  let waiter=Task {await dormant.waitReady()}
  try await Task.sleep(nanoseconds:10_000_000)
  dormant.close()
  let woke=await waiter.value
  try await Task.sleep(nanoseconds:75_000_000)
  precondition(!woke && !cancel.log.contains("unexpected") && !cancel.log.contains("video"))
  print("PASS ready barrier, no frame before audio, audio precedes first video, cancellation during setup")
  // 经完整收发循环验证插话。测试不发请求，只有内存中的模拟协议帧。
  let chat=TestWire()
  let scripted=AsyncStream<Data>.makeStream()
  let session=NativeLink(lease:SceneFeed.Lease(alive:{chat.live},frame:{image}),key:"offline") { event in
    switch event {
    case .ready: chat.mark("ready")
    case .closed: chat.mark("closed")
    case .text(let text):chat.mark("text="+text)
    }
  }!
  session.mock=NativeLink.Mock(sent:chat.sent,next:{
    for await data in scripted.stream {return data}
    throw CancellationError()
  })
  session.start()
  scripted.continuation.yield(Data("{\"setupComplete\":{}}".utf8))
  let connected=await session.waitReady()
  precondition(connected)
  session.feed([Float](repeating:0,count:320),end:mono())
  let videoLimit=mono()+1200
  while !chat.log.contains("video") && mono()<videoLimit {try await Task.sleep(nanoseconds:5_000_000)}
  precondition(chat.log.contains("video"))
  for message in [output("上一"),["serverContent":["interrupted":true]],output("新"),output("回答",true)] {
    scripted.continuation.yield(try JSONSerialization.data(withJSONObject:message))
  }
  let textLimit=mono()+1200
  while !chat.log.contains("text=新回答") && mono()<textLimit {try await Task.sleep(nanoseconds:5_000_000)}
  precondition(chat.log.filter{$0.hasPrefix("text=")} == ["text=上一","text=","text=新","text=新回答"])
  let m=session.timing
  precondition(m.setupMS! <= m.firstAudioMS! && m.firstAudioMS! <= m.firstVideoMS! && m.firstVideoMS! <= m.firstTextMS!)
  session.close()
  scripted.continuation.yield(try JSONSerialization.data(withJSONObject:output("迟到")))
  scripted.continuation.finish()
  try await Task.sleep(nanoseconds:30_000_000)
  precondition(!chat.log.contains("text=迟到"))
  print("PASS native two-turn receive loop, interruption clears old answer, late packet suppressed; mock only")
  let ticks = mach_absolute_time()
  let hundred = AVAudioTime.hostTime(forSeconds:0.1)
  let testTime=AVAudioTime(hostTime:ticks-hundred,sampleTime:0,atRate:48000)
  var clock=CaptureClock()
  let mark=clock.take(testTime,frames:2400,rate:48000,now:2000,ticks:ticks)
  precondition(mark?.source == .host && abs(mark!.end-1950)<0.05)
  let counted=clock.take(AVAudioTime(sampleTime:2400,atRate:48000),frames:2400,rate:48000,now:2050,ticks:ticks+hundred/2)
  precondition(counted?.source == .counted && abs(counted!.end-2000)<0.05)
  precondition(CaptureStamp.end(nil,frames:2400,rate:48000,now:2000)==nil)
  precondition(CaptureStamp.end(testTime,frames:4800,rate:0,now:2000)==nil)
  let u=UtteranceClock();u.start(1300);u.end(2220,silence:520,sampleEnd:2200,remainder:60)
  precondition(u.snapshot.lastVoice==1620 && u.snapshot.sampleClock)
  print("PASS native AV mock handshake, PCM, JPEG, cancellation, stale response, 2 turns, host/fallback time")
  for rate in [44100.0,48000.0] {
    let f=AVAudioFormat(standardFormatWithSampleRate:rate,channels:1)!
    let n=Int(rate/10), buf=AVAudioPCMBuffer(pcmFormat:f,frameCapacity:AVAudioFrameCount(n))!
    buf.frameLength=AVAudioFrameCount(n)
    buf.floatChannelData![0].initialize(repeating:0,count:n)
    var peaks=[Double]()
    for split in [false,true] {
      let c=AVAudioConverter(from:f,to:pcm16k)!
      var held=CaptureHeld(),peak=0.0
      for _ in 0..<50 {
        let raw=split ? stream16k(buf,c) : mono16k(buf,c)
        peak=max(peak,held.take(frames:n,rate:rate,out:raw.count)!)
      }
      peaks.append(peak)
    }
    precondition(peaks[1] < 6 && peaks[1] <= peaks[0])
    print("PASS resampling 50x100ms silence, Hz",Int(rate),"max buffered ms old/split",peaks)
  }
}

func checkCarry() {
  for mode in ["carry","early","automatic","other","pause","mute","newer","stop","finished"] {
    let route=VoiceRoute()
    let first=route.ticket(), next=route.ticket()
    var deliveries=0,stops=0
    route.send={ t,e in
      if t === next,case .finalText=e { deliveries+=1 }
      if case .stop=e {stops+=1}
    }
    route.receive(first,"第一句",busy:false,final:true)
    if mode=="early" {route.receive(next,"第二句",busy:false,final:true)}
    route.beginTask(automatic:mode=="automatic",spoken:mode=="other" ? nil : first) {}
    switch mode {
    case "pause":route.markPause()
    case "mute":_ = route.cancelCapture()
    case "newer":_=route.ticket()
    case "finished":_=route.finishTask()
    default:break
    }
    route.receive(next,mode=="stop" ? "停" : "第二句",busy:true,final:true)
    let keep = mode=="carry" || mode=="early"
    precondition(route.claimDraft(next)==keep && !route.claimDraft(next))
    precondition(deliveries == (keep ? 1:0) && stops == (mode=="stop" ? 1:0))
    precondition(!route.mayResume(next))
  }
  for mode in ["stopFinal","stopPreview","cancel","paused","gap","retry"] {
    let r=VoiceRoute()
    if mode=="gap" {r.beginTask {}; _=r.finishTask()}
    let a=r.ticket(), b=r.ticket()
    r.receive(a,"打开计算器",busy:false,final:true)
    if mode=="cancel" { _=r.cancelCapture() }
    else if mode=="paused" { r.markPause() }
    else { r.receive(b,"停",busy:false,final:mode != "stopPreview") }
    var armed=false
    precondition(!r.beginTask(spoken:a){ armed=true } && !armed)
    if mode=="retry" {
      let next=r.ticket()
      r.receive(next,"打开便笺",busy:false,final:true)
      precondition(r.beginTask(spoken:next){ armed=true } && armed)
    }
  }
  print("PASS 6 pre-launch cancellation cases")
  print("PASS 9 speech handoff cases; old tickets only recover an editable draft")
}

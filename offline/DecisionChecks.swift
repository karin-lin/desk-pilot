import AppKit

private final class TraceBox: @unchecked Sendable {
  private let lock=NSLock()
  private var events=[String]()
  var log:[String] {lock.withLock{events}}
  func mark(_ event:String) {lock.withLock {events.append(event)}}
  func wait(_ key:String) async throws {
    let end=mono()+1400
    while !log.contains(key),mono()<end {try await Task.sleep(nanoseconds:5_000_000)}
    precondition(log.contains(key),"missing \(key), saw \(log)")
  }
}
func decisionChecks() async throws {
  func picture()->CGImage {CGContext(data:nil,width:16,height:16,bitsPerComponent:8,bytesPerRow:64,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!}
  let img=picture(),changed=picture()
  func raw(_ id:String,_ dir:String="down")->[String:Any] {["name":"propose_scroll","id":id,"args":["direction":dir]]}
  func call(_ id:String)->PageCall {PageCall(["functionCalls":[raw(id)]])!}
  var nested=raw("1");nested["args"]=["direction":"up","x":"click"]
  var extra=raw("1");extra["script"]="x"
  var wrong=raw("1");wrong["name"]="click"
  for list in [[nested],[extra],[wrong],[raw("")],[raw("1","left")],[raw("1"),raw("2")],[]] {
    precondition(PageCall(["functionCalls":list])==nil)
  }
  let modes=["success","wrong","speech","owner","cancel","expiry","decline","no-command","stale","frame","oldFinal","no-frame","no-speech","unclear","after-accept","after-claim","duplicate"]
  for mode in modes {
    let d=PageDecision()
    if mode != "no-frame" {d.frame(img,at:100)}
    if mode != "no-speech" {d.began(120)}
    if mode=="frame" {d.frame(changed,at:150)}
    let candidate=d.propose(call("first"),now:mode=="stale" ? 2000:200)
    guard let p=candidate else {
      precondition(["no-speech","no-frame","stale","frame"].contains(mode)); continue
    }
    precondition(d.step(p,now:210) == .waiting)
    let words=["wrong":"上一页","no-command":"读一下画面","unclear":"不要翻到下一页"]
    d.final(mode=="oldFinal" ? 119:120,words[mode] ?? "下一页")
    if mode=="oldFinal" {precondition(d.step(p,now:211) == .waiting);continue}
    if words[mode] != nil {precondition(d.step(p,now:211) == .discard);continue}
    precondition(d.step(p,now:220) == .show)
    if mode=="speech" {d.began(260)}
    if mode=="cancel" {d.cancel(["first"])}
    d.answer(p,mode != "decline",owner:{mode != "owner"})
    d.answer(p,true)
    if mode=="after-accept" { d.began(290) }
    let stage=d.step(p,now:mode=="expiry" ? 5700:300)
    if stage == .execute {
      if mode=="after-claim" {d.began(305)}
      if mode=="duplicate" {precondition(d.propose(call("second"),now:310)==nil)}
      precondition(d.valid(p,now:315)==(["success","duplicate"].contains(mode)))
      precondition(d.step(p,now:320) == .discard)
    } else {precondition(["speech","cancel","decline","after-accept","expiry"].contains(mode))}
    _=d.finish(p)
    if mode=="success" {
      d.began(410)
      precondition(d.propose(call("reused"),now:420)==nil)
      d.frame(changed,at:445);d.began(450)
      precondition(d.propose(call("refreshed"),now:460) != nil)
    }
    d.began(500);precondition(d.propose(call("first"),now:501)==nil)
  }
  print("PASS page policy",modes.count,"states, 7 malformed tool requests, no system actions")
  // 走完整 WebSocket 收发循环和工具返回路径，执行器是内存中的数字。
  for mode in ["success","refused","frame","cancel","interrupt","screen-only","read-only"] {
    let trace=TraceBox(), script=AsyncStream<Data>.makeStream()
    var lease=SceneFeed.Lease(alive:{true},frame:{trace.log.contains("changed") ? changed:img})
    lease.perform={ dir,image,issued,check in
      precondition(check() && image===img && dir == .down)
      precondition(issued());trace.mark("effect");trace.mark("changed")
      return "verified"
    }
    let link=NativeLink(lease:lease,key:"offline",actions:mode != "read-only"){ event in
      if case .closed=event {trace.mark("closed")}
    }!
    link.showPage={ [weak link] p in
      precondition(link?.presenting(p)==true); trace.mark("shown")
      if mode=="frame" {trace.mark("changed")}
      if mode=="interrupt" {link?.began(mono())}
      if mode=="cancel" {script.continuation.yield(Data(#"{"toolCallCancellation":{"ids":["xyz"]}}"#.utf8));return}
      link?.answer(p,mode != "refused")
    }
    link.hidePage={ _,_ in trace.mark("hidden") }
    link.mock=NativeLink.Mock(sent:{data in
      let json=try! JSONSerialization.jsonObject(with:data) as! [String:Any]
      if let setup=json["setup"] as? [String:Any] {precondition((setup["tools"]==nil)==(mode=="read-only"))}
      if let r=json["toolResponse"] as? [String:Any],let response=(r["functionResponses"] as? [[String:Any]])?.first {
        precondition(response["id"] as? String == "xyz")
        trace.mark((response["response"] as! [String:String])["status"]!)
      }
    },next:{for await v in script.stream {return v};throw CancellationError()})
    link.start()
    script.continuation.yield(Data(#"{"setupComplete":{}}"#.utf8))
    let ready=await link.waitReady();precondition(ready)
    link.feed([Float](repeating:0,count:320),end:mono())
    let stop=mono()+1200
    while link.timing.firstVideoMS==nil,mono()<stop {try await Task.sleep(nanoseconds:5_000_000)}
    precondition(link.timing.firstVideoMS != nil)
    let time=mono()
    if mode != "screen-only" {link.began(time)}
    script.continuation.yield(try JSONSerialization.data(withJSONObject:["toolCall":["functionCalls":[raw("xyz")]]]))
    try await Task.sleep(nanoseconds:25_000_000)
    precondition(!trace.log.contains("shown"))
    if mode != "screen-only" {link.recognized(time,"请翻一页")}
    let goal=["read-only":"closed","success":"verified","cancel":"hidden","interrupt":"hidden"][mode] ?? "declined"
    try await trace.wait(goal)
    precondition(trace.log.filter{$0=="effect"}.count == (mode=="success" ? 1:0))
    link.close();script.continuation.finish()
  }
  print("PASS 7 native AV tool loop cases: proposal before final, explicit approval, declined, stale frame, cancellation, new speech, screen-only, read-only")
}

// 原始录音驱动声学检测，文字提示由测试注入，二者分开验证。
func endpointChecks() throws {
  let samples=try FileSource.load(URL(fileURLWithPath:"offline/fixtures/arithmetic.aiff")) + [Float](repeating:0,count:19200)
  for mode in ["normal","eligible","changed","open","expired","resume","lab","late"] {
    var ear=Ear(quick:true,shortLab:mode=="lab"), ends=[Int](), gaps=[Int]()
    ear.boundedLab=mode=="lab"
    for i in stride(from:0,to:samples.count-320,by:320) {
      let now=i/16+20
      if now==4020 && ["eligible","changed","open"].contains(mode) {
        ear.hint(mode=="open" ? "把下一页改成" : "下一页",lab:false,at:Double(now))
      }
      if mode=="expired" && now==3080 {ear.hint("下一页",lab:false,at:Double(now))}
      if mode=="late" && now==4140 {ear.hint("下一页",lab:false,at:Double(now))}
      if mode=="changed" && now==4100 {ear.hint("下一页不要动",lab:false,at:Double(now))}
      if mode=="resume" && now==1620 {ear.hint("上一页",lab:false,at:Double(now))}
      for event in ear.take(Array(samples[i..<i+320]),now:Double(now)) {
        if case .end=event {ends.append(now);gaps.append(Int(ear.finalSilenceMS.rounded()))}
      }
    }
    let expected=["eligible":260,"late":340,"lab":460][mode] ?? 640
    precondition(ends.count==1 && gaps==[expected],"endpoint \(mode) \(ends) \(gaps)")
    print("PASS endpoint injected hint",mode,"silenceMs",expected)
  }
}

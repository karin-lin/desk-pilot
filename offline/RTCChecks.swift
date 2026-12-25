import AppKit

private final class RTCLog: @unchecked Sendable {
  private let lock=NSLock()
  private var values=[String]()
  var log:[String]{lock.withLock{values}}
  func add(_ x:String){lock.withLock{values.append(x)}}
  func wait(_ label:String) async throws {
    let limit=mono()+2200
    while !log.contains(label),mono()<limit {try await Task.sleep(nanoseconds:3_000_000)}
    precondition(log.contains(label),"missing "+label+": "+String(describing:log))
  }
}

func rtcChecks() async throws {
  let offer="v=0\r\nm=audio 9\r\nm=video 9\r\nm=application 9"
  let request=try LiveRTC.request(offer:offer,key:"fixture-key",actions:true)
  let body=try JSONSerialization.jsonObject(with:request.httpBody!) as! [String:Any]
  let session=body["session"] as! [String:Any]
  precondition(request.url?.absoluteString=="https://api.openai.com/v1/live/sessions")
  precondition(request.value(forHTTPHeaderField:"Authorization")=="Bearer fixture-key")
  precondition(session["store"] as? Bool==false && session["model"] as? String=="gpt-live-1.2")
  precondition((session["delegation"] as? [String:String])?["type"]=="client")
  precondition(!String(decoding:request.httpBody!,as:UTF8.self).contains("fixture-key"))
  precondition((try? LiveRTC.request(offer:"v=0",key:"x",actions:true)) == nil)
  precondition((try? LiveRTC.answer(try JSONSerialization.data(withJSONObject:body))) == offer)
  precondition((try? LiveRTC.answer(Data(#"{"transport":{"sdp":"v=0 m=audio 9 m=video 0 "}}"#.utf8)))==nil)
  func delegation(_ id:String,_ offset:Double)->[String:Any] {
    ["type":"session.delegation.created","offset_ms":offset,"delegation":["target":"client","type":"delegation","id":id]]
  }
  func input(_ text:String,_ a:Double,_ b:Double)->[String:Any] {
    ["type":"session.input_transcript.delta","delta":text,"start_ms":a,"end_ms":b]
  }
  let turn=LiveDelegation()
  turn.start(1000);turn.began(1800)
  precondition(!turn.heard(input("上一页",50,130),now:1900))
  precondition(turn.request(delegation("old",150),now:1900)==nil)
  _=turn.heard(input("下",810,850),now:1900)
  _=turn.heard(input("一页",850,930),now:1970)
  let valid=turn.request(delegation("now",1000),now:2050)
  precondition(valid?.direction == .down && valid?.onset==1800)
  precondition(turn.request(delegation("now",1000),now:2060)==nil)
  precondition(turn.heard(input("不要",1030,1100),now:2110))
  turn.began(2300)
  _=turn.heard(input("请翻一页",1320,1510),now:2600)
  precondition(turn.request(delegation("vague",1530),now:2600)==nil)
  func picture()->CGImage {
    CGContext(data:nil,width:16,height:16,bitsPerComponent:8,bytesPerRow:64,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
  }
  let first=picture(),second=picture()
  func gemini(_ id:String,_ dir:String)->[String:Any] {
    ["toolCall":["functionCalls":[["name":PageCall.name,"id":id,"args":["direction":dir]]]]]
  }
  let limit=LabVoicePermit()
  limit.began(1,watch:{true});limit.final(1,words:"请翻一页")
  precondition(limit.reserve(1,.up,now:100)==nil)
  for i in 2...5 {
    let t=Double(i*100)
    limit.began(t,watch:{true});limit.final(t,words:"下一页")
    precondition(limit.reserve(t,.up,now:t+10)==nil)
    precondition((limit.reserve(t,.down,now:t+10) != nil)==(i<5))
    precondition(limit.reserve(t,.down,now:t+15)==nil)
  }
  let ordinary=SceneFeed.Lease(alive:{true},frame:{first})
  precondition(NativeLink(lease:ordinary,key:"offline",actions:true,provider:.gpt,labVoice:true,emit:{_ in})==nil)
  var lab=ordinary;lab.isDeskLab=true
  precondition(NativeLink(lease:lab,key:"offline",actions:true,provider:.gemini,labVoice:true,emit:{_ in})==nil)
  precondition(NativeLink(lease:lab,key:"offline",actions:false,provider:.gpt,labVoice:true,emit:{_ in})==nil)
  let cases=["gpt_lab","gpt_lab_owner","gpt_lab_ambiguous","gpt","gpt_readonly","gpt_mismatch","gpt_revised","gpt_quiet","gpt_noise_then_speech","gpt_after_send","gpt_no_change","gemini_revised","gemini_vague","gemini_stale"]
  for mode in cases {
    let gpt=mode.hasPrefix("gpt"),trace=RTCLog(), pipe=AsyncStream.makeStream(of:Data.self)
    func inject(_ obj:[String:Any]) {pipe.continuation.yield(try! JSONSerialization.data(withJSONObject:obj))}
    var lease=SceneFeed.Lease(alive:{true},frame:{trace.log.contains("effect") && mode != "gpt_no_change" ? second:first})
    let isLab=mode.hasPrefix("gpt_lab")
    lease.isDeskLab=isLab
    var afterSend:(()->Void)?
    lease.perform={ dir,img,issue,check in
      precondition(img===first && check() && dir == .up)
      precondition(issue() && !issue());trace.add("effect");afterSend?();return "verified"
    }
    let link=NativeLink(lease:lease,key:"fixture",actions:mode != "gpt_readonly",provider:gpt ? .gpt:.gemini,labVoice:isLab){event in
      if case .closed=event {trace.add("closed")}
      if case .text(let t)=event {trace.add("reply:"+t)}
    }!
    link.mock=NativeLink.Mock(sent:{data in
      let obj=try! JSONSerialization.jsonObject(with:data) as! [String:Any]
      if obj["frame"] != nil || (obj["realtimeInput"] as? [String:Any])?["video"] != nil {
        trace.add(trace.log.contains("effect") ? "after":"frame")
      }
      if let c=obj["content"] as? String,obj["type"] as? String=="session.commentary.append" {
        trace.add(c.hasPrefix("已核实") ? "verified":"declined")
      } else if let tr=obj["toolResponse"] as? [String:Any],let r=(tr["functionResponses"] as? [[String:Any]])?.first {
        trace.add((r["response"] as! [String:String])["status"]!)
      }
    },next:{for await x in pipe.stream {return x};throw CancellationError()})
    if mode=="gpt_lab_owner" {link.ownerCheck={{false}}}
    if mode=="gpt_after_send" {afterSend={ [weak link] in link?.began(mono()) }}
    link.showPage={ [weak link] p in
      precondition(link?.presenting(p)==true)
      trace.add("shown")
      if mode=="gpt_revised" {link?.began(mono())}
      if mode=="gpt_quiet" || mode=="gpt_noise_then_speech" {link?.feed([0.2],end:mono())}
      if mode=="gpt_noise_then_speech" {
        Task { [weak link] in try? await Task.sleep(nanoseconds:45_000_000);link?.began(mono()) }
      }
      link?.answer(p,true)
    }
    let base=mono()
    link.start()
    if gpt {inject(["type":"session.started"])} else {inject(["setupComplete":[:]])}
    let ready=await link.waitReady();precondition(ready)
    link.feed([0],end:mono());try await trace.wait("frame")
    if mode=="gpt_readonly" {
      inject(["type":"session.output_transcript.delta","delta":"old"])
      try await trace.wait("reply:old")
    }
    if !gpt {link.began(mono()-10)}
    let start=mono()
    link.began(start)
    if !gpt {inject(["serverContent":["interrupted":true]])}
    if mode=="gemini_stale" {
      inject(gemini("prior","down"));try await Task.sleep(nanoseconds:10_000_000)
    }
    var reading=UtteranceTiming()
    reading.lastVoice=start+0.1;reading.final=mono()+0.2
    try await Task.sleep(nanoseconds:3_000_000)
    link.recognized(start,(mode=="gemini_vague" || mode=="gpt_lab_ambiguous") ? "请翻一页":"上一页",reading:reading)
    if gpt {
      let offset=mono()-base
      inject(input(mode=="gpt_mismatch" ? "下一页":"上一页",offset,offset+1))
      if mode=="gpt_readonly" {
        inject(["type":"session.output_transcript.delta","delta":"new"])
        try await trace.wait("reply:new");precondition(!trace.log.contains("reply:oldnew"))
      }
      inject(delegation("call",offset+2))
    }else{inject(gemini("call","up"))}
    let success=["gpt_lab","gpt","gpt_quiet","gpt_after_send","gemini_revised","gemini_stale"].contains(mode)
    try await trace.wait(success ? "verified":"declined")
    let log=trace.log
    precondition(log.filter{$0=="effect"}.count == (success || mode=="gpt_no_change" ? 1:0))
    if success {
      precondition(log.firstIndex(of:"after")!<log.firstIndex(of:"verified")!)
      let overview=link.timeline.summary()
      precondition(overview.success==1 && overview.metrics[.userWait]?.n==1,"timing: "+mode+" "+overview.text)
    }
    if mode=="gpt_mismatch" || mode=="gpt_readonly" || mode=="gemini_vague" {precondition(!log.contains("shown"))}
    if mode=="gpt_no_change" {precondition(link.timeline.summary().failure==1)}
    link.close();pipe.continuation.finish()
  }
  print("PASS lab-only separate opt-in, strict words, owner and 3-use limit; no OS input")
  print("PASS GPT-Live session shape, timestamp guard, stale and duplicate delegation")
  print("PASS",cases.count,"mock media/action loops — interrupted, revised, noise, conflicting transcript, read-only, missing frame, next-frame before response")
}

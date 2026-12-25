// 使用仓库里已有的语音夹具做帧级回放，独立注入识别结果，无需音频设备或语音模型。
import Foundation

func voiceV6Checks() throws {
  let clip = try FileSource.load(URL(fileURLWithPath:"offline/fixtures/arithmetic.aiff"))
  let samples = clip + [Float](repeating:0, count:19200)
  for mode in ["clean", "retracted", "switched", "unfinished", "busy", "late", "comma", "partial-frame"] {
    var ear=Ear(quick:true), ends=[Int]()
    for i in stride(from:0, through:samples.count-320, by:320) {
      let now=i/16+20
      if now==4020 && mode != "late" {
        ear.hint(mode=="comma" ? "下一页，" : "下一页",lab:false,at:Double(now),interrupting:mode=="busy")
      }
      if now==4080 && ["retracted","unfinished"].contains(mode) {
        ear.hint("下一页，不对",lab:false,at:Double(now))
      }
      if now==4100 && ["retracted","switched"].contains(mode) {
        ear.hint(mode=="retracted" ? "下一页" : "上一页",lab:false,at:Double(now))
      }
      if now==4140 && mode=="late" {ear.hint("下一页",lab:false,at:Double(now))}
      for e in ear.take(Array(samples[i..<i+320]),now:Double(now),trailingSamples:mode=="partial-frame" ? 21 : 0) {
        if case .end=e {ends.append(Int(ear.finalSilenceMS))}
      }
    }
    let expected=["clean":260,"late":340,"partial-frame":260][mode] ?? 640
    precondition(ends == [expected], "V6 endpoint \(mode) \(ends)")
  }
  // 同一批里先越过 260ms，后续已有夹具中原有的语音。不能先发出一次 end。
  var buffered=Ear(quick:true)
  for i in stride(from:0,to:4140*16,by:320) {
    if i==4000*16 {buffered.hint("下一页",lab:false,at:4020)}
    _=buffered.take(Array(samples[i..<i+320]),now:Double(i)/16+20)
  }
  let batch=Array(samples[4140*16..<4200*16]) + Array(samples[3600*16..<3800*16])
  let events=buffered.take(batch,now:4400)
  precondition(!events.contains { if case .end=$0 { return true }; return false })
  precondition(events.contains { if case .back=$0 { return true }; return false })
  precondition(Words.route("下一页，不对",busy:true,paused:false) == .pause)
  precondition(Words.route("下一页不对",busy:false,paused:false) == .ignore)
  precondition(Words.route("下一页，不对，上一页",busy:true,paused:false) == .say("下一页，不对，上一页"))
  precondition(Words.route("帮我看看哪里不对",busy:true,paused:false) == .say("帮我看看哪里不对"))
  precondition(Words.correction(inCore:"下一页不对改成上一页")?.before == "下一页")
  let route=VoiceRoute()
  #if !VOICE_LAB
  let agent=Agent()
  route.connect(agent,mine:{ _ in false })
  route.beginTask { agent.arm() }
  let before=agent.floor.stamp()!
  #endif
  var final=[String](), stops=0
  route.send={ _,e in
    switch e {
    case .finalText(let text): final.append(text)
    case .stop: stops += 1
    default: break
    }
  }
  let first=route.begin()
  #if !VOICE_LAB
  precondition(!agent.floor.holds(before) && agent.floor.busy)
  #endif
  route.receive(first,"下一页",busy:true)
  route.receive(first,"下一页，不对",busy:true)
  #if !VOICE_LAB
  precondition(agent.hearingCorrection && agent.leftover().isEmpty)
  #endif
  route.receive(first,"下一页",busy:true,final:true)
  precondition(final == [""])
  let next=route.begin()
  route.release(first)
  #if !VOICE_LAB
  precondition(agent.floor.busy && agent.floor.has(next))
  #endif
  route.receive(next,"停",busy:true)
  route.receive(next,"停一下",busy:true,final:true)
  precondition(stops==1 && final==[""])
  #if !VOICE_LAB
  precondition(!agent.floor.busy && !agent.floor.holds(before))
  #endif
  print("PASS V6 endpoint: clean 260 ms, late 340 ms, correction 640 ms, buffered continuation, stale transcript and stop")
}

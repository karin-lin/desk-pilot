import Foundation

// 客户端委托只是请求本机帮助。方向须来自带时间的同轮音频转录，再由本机定稿独立核对。
final class LiveDelegation: @unchecked Sendable {
  struct Request {
    let id:String, onset:Double, direction:PageDirection
    var call:PageCall {
      PageCall(["functionCalls":[["id":id,"name":PageCall.name,"args":["direction":direction.rawValue]]]])!
    }
  }
  private let lock=NSLock()
  private var zero:Double?, onset:Double?, lastEnd = -1.0, first = -1.0, text="", used=Set<String>()
  private var committed=false,invalid=false
  func start(_ t:Double){lock.withLock{zero=t}}
  func began(_ t:Double){lock.withLock{
    onset=t; text=""; lastEnd = -1;first = -1;committed=false;invalid=false
  }}
  private static func ms(_ x:Any?) -> Double? {
    guard let n=x as? NSNumber,CFGetTypeID(n) != CFBooleanGetTypeID(),n.doubleValue.isFinite,n.doubleValue>=0 else{return nil}
    return n.doubleValue
  }
  // 新片段覆盖已经委托的口令时，撤销用户尚未确认的提议。
  func heard(_ e:[String:Any],now:Double)->Bool { lock.withLock {
    guard let zero,let onset else{return false}
    guard let a=Self.ms(e["start_ms"]),let b=Self.ms(e["end_ms"]),b>=a,b+zero<=now+350,
          let part=e["delta"] as? String,text.utf8.count+part.utf8.count<=256 else {invalid=true;return committed}
    if b+zero<onset-180 {return false}
    guard a+zero>=onset-250,a>=lastEnd,!committed else {invalid=true;return committed}
    if first<0 {first=a}
    text+=part; lastEnd=b;return false
  }}
  func request(_ event:[String:Any],now:Double)->Request? {lock.withLock{
    guard let zero,let onset,!committed,!invalid,first>=0,
          let d=event["delegation"] as? [String:Any],d["target"] as? String=="client",
          let id=d["id"] as? String,!id.isEmpty,id.utf8.count<=256,used.count<128,used.insert(id).inserted,
          let offset=Self.ms(event["offset_ms"]),offset>=lastEnd,offset+zero>=onset,
          offset+zero<=now+350,now-(offset+zero)<1600,now>=onset,now-onset<6500 else {return nil}
    let k=Words.core(text)
    let direction:PageDirection
    if EndpointHint.scrollUp.contains(k){direction = .up}
    else if EndpointHint.scrollDown.contains(k){direction = .down}
    else{return nil}
    committed=true
    return Request(id:id,onset:onset,direction:direction)
  }}
}

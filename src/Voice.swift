// 默认本机识别。独立的只读实时问答在分别确认窗口、麦克风和云端发送后才启用。
// 五层各管一件事：收音 AudioSource → 有没有人说话 Ear → 流式识别 Transcriber → 这句话算什么 Words → 串起来和打断 Voice。
import AVFoundation
import Speech

let pcm16k = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
func mono16k(_ b: AVAudioPCMBuffer, _ c: AVAudioConverter, last: Bool = false) -> [Float] {
  guard let o = AVAudioPCMBuffer(pcmFormat: pcm16k, frameCapacity: AVAudioFrameCount(Double(b.frameLength) * 16000 / b.format.sampleRate) + 4096) else { return [] }
  var used = false, e: NSError?
  c.convert(to: o, error: &e) { _, st in if used { st.pointee = last ? .endOfStream : .noDataNow; return nil }; used = true; st.pointee = .haveData; return b }
  return e == nil ? Array(UnsafeBufferPointer(start: o.floatChannelData![0], count: Int(o.frameLength))) : []
}

// 保持转换器的连续状态。长输入拆段，避免一次喂数千帧带来的积压。
func stream16k(_ b: AVAudioPCMBuffer, _ converter: AVAudioConverter) -> [Float] {
  let count=Int(b.frameLength), stride=Int(b.format.streamDescription.pointee.mBytesPerFrame)
  guard count>1024, stride>0, let slice=AVAudioPCMBuffer(pcmFormat:b.format,frameCapacity:1024) else {
    return mono16k(b,converter)
  }
  let src=UnsafeMutableAudioBufferListPointer(b.mutableAudioBufferList)
  var out=[Float](); out.reserveCapacity(Int(Double(count)*16000/b.format.sampleRate)+256)
  for start in Swift.stride(from:0,to:count,by:1024) {
    let n=min(1024,count-start)
    slice.frameLength=AVAudioFrameCount(n)
    let dest=UnsafeMutableAudioBufferListPointer(slice.mutableAudioBufferList)
    guard src.count==dest.count else { return [] }
    for i in src.indices {
      guard let from=src[i].mData,let to=dest[i].mData,
            Int(src[i].mDataByteSize)>=(start+n)*stride,Int(dest[i].mDataByteSize)>=n*stride else { return [] }
      memcpy(to,from.advanced(by:start*stride),n*stride)
    }
    out += mono16k(slice,converter)
  }
  return out
}

// 收音。running 必须是真实的采集状态：界面上写不写“正在听”只认它
protocol AudioSource: AnyObject {
  var running: Bool { get }
  var changed: () -> Void { get set } // 不是我们叫停的变化：设备换了、文件放完了
  func permit() async throws
  func start(_ sink: @escaping (AVAudioPCMBuffer) -> Void) throws
  func stop()
}

// 此类来源的配置变化代表音频中间可能缺失了一段，不能当成正常的文件结束。
protocol DeviceSource: AudioSource {}
final class MicSource: DeviceSource {
  static var hasInput: Bool { AVCaptureDevice.default(for: .audio) != nil }
  static let missing = "未检测到麦克风，请接入带麦耳机或 USB 麦克风。"
  var changed: () -> Void = {}
  private let make: () throws -> (AVAudioEngine, AVAudioNode); private var engine: AVAudioEngine?, node: AVAudioNode?, watch: NSObjectProtocol?
  // 自检会换成离线引擎，验证“停引擎、拆监听”真的生效，又不碰麦克风
  init(_ make: @escaping () throws -> (AVAudioEngine, AVAudioNode) = { let e = AVAudioEngine(); return (e, e.inputNode) }) { self.make = make }
  var running: Bool { l.withLock { engine }?.isRunning ?? false }
  func permit() async throws {
    #if TESTING
    throw Fail("测试版不开真麦克风") // 一开就会弹系统权限框
    #else
    guard Self.hasInput else { throw Fail(Self.missing) }
    guard await AVCaptureDevice.requestAccess(for: .audio) else { throw Fail("还没有“麦克风”权限") }
    #endif
  }
  func start(_ sink: @escaping (AVAudioPCMBuffer) -> Void) throws { try startTimed { b, _ in sink(b) } }
  func startTimed(_ sink: @escaping (AVAudioPCMBuffer, AVAudioTime?) -> Void) throws { try open(sink) }
  private func open(_ sink: @escaping (AVAudioPCMBuffer, AVAudioTime?) -> Void) throws {
    stop(); let (e, n) = try make(), f = n.outputFormat(forBus: 0); guard f.sampleRate > 0, f.channelCount > 0 else { throw Fail("没有找到麦克风") }
    // 输入设备可能还在协商采样率。指定旧的输出格式会触发不可捕获的 ObjC 异常。
    // 让引擎选择当前格式，take() 按实际到达的 buffer.format 转换。
    if n is AVAudioInputNode {
      let hw = n.inputFormat(forBus:0)
      guard hw.sampleRate.isFinite, hw.sampleRate > 0, hw.channelCount > 0 else { throw Fail("当前没有可用的麦克风输入") }
    }
    n.installTap(onBus: 0, bufferSize: 1024, format: n is AVAudioInputNode ? nil : f) { b, when in sink(b,when) }; e.prepare()
    do { try e.start() } catch { n.removeTap(onBus: 0); throw error }
    // 配置变化时不要把两台设备的语音拼成同一条命令。
    let w = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object:e, queue:nil) { [weak self] _ in
      self?.changed()
    }
    l.withLock { engine = e; node = n; watch = w }
  }
  // 引擎整个丢掉：只停不丢的话输入设备可能还占着，系统的录音橙点不灭
  // 说完收尾的和识别出错收尾的可能同时来：先一次取走再拆，后到的那条拿到空的
  private let l = NSLock()
  func stop() { let (w, n, e) = l.withLock { () -> (NSObjectProtocol?, AVAudioNode?, AVAudioEngine?) in defer { watch = nil; node = nil; engine = nil }; return (watch, node, engine) }; if let w { NotificationCenter.default.removeObserver(w) }; n?.removeTap(onBus: 0); e?.stop() }
}

// 音频文件当声音来源。默认像真麦克风那样每 0.1 秒给一块，没东西放就给安静；fast 是一口气放完
final class FileSource: AudioSource {
  var changed: () -> Void = {}, began: (Double) -> Void = { _ in } // 某一段开始被“录到”的时刻
  static var blocks = 0 // 总共给出去多少块：静音以后必须不再涨
  private let lock = NSLock(), fast: Bool; private var pcm: [Float], on = false, mark = false
  init(_ s: [Float] = [], fast: Bool = false) { pcm = s; self.fast = fast }
  convenience init(_ u: URL, fast: Bool) throws { let s = try Self.load(u); self.init(s + [Float](repeating: 0, count: 19200), fast: fast) }
  static func load(_ u: URL) throws -> [Float] {
    let f = try AVAudioFile(forReading: u); guard f.length > 0, let i = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length)), let c = AVAudioConverter(from: f.processingFormat, to: pcm16k) else { throw Fail("音频文件是空的") }
    try f.read(into: i); return mono16k(i, c, last: true) }
  var running: Bool { lock.withLock { on } }
  func permit() async throws {}
  func play(_ u: URL) throws { let s = try Self.load(u); lock.withLock { if on { pcm += s; mark = true } } } // 没在采集时说的话就是没录到，不能攒着
  func start(_ sink: @escaping (AVAudioPCMBuffer) -> Void) throws {
    lock.withLock { on = true }
    Thread.detachNewThread { [self] in var due = mono()
      while true { if !fast { due += 100; usleep(UInt32(max(0, due - mono()) * 1000)) }
        let (s, first): ([Float], Bool) = lock.withLock { guard on, !(fast && pcm.isEmpty) else { return ([], false) }
          let k = Array(pcm.prefix(1600)), f = mark && !k.isEmpty; pcm.removeFirst(k.count); if f { mark = false }; Self.blocks += 1; return (k + [Float](repeating: 0, count: 1600 - k.count), f) }
        guard !s.isEmpty, let b = AVAudioPCMBuffer(pcmFormat: pcm16k, frameCapacity: 1600) else { break }
        if first { began(due - 100) }; b.frameLength = 1600; for i in 0..<1600 { b.floatChannelData![0][i] = s[i] }; sink(b) }
      if lock.withLock({ let x = on; on = false; return x }) { changed() } }
  }
  func stop() { lock.withLock { on = false; pcm = [] } }
}

// 有没有人说话：音量要比背景高一截，而且要有嗓音的周期。白噪声、风扇、敲键盘没有周期，所以不会触发
// 只缩短已稳定的封闭短句。预览永不直接执行，最终识别继续走完整路由。
enum EndpointHint {
  static let scrollUp:Set<String>=["向上滚动","往上滚动","上一页","向上翻一页","往上翻一页","向上滚一页","往上滚一页","scrollup","pageup"]
  static let scrollDown:Set<String>=["向下滚动","往下滚动","下一页","向下翻一页","往下翻一页","向下滚一页","往下滚一页","scrolldown","pagedown"]
  static func eligible(_ text:String,lab:Bool)->Bool {
    let key=Words.core(text)
    if lab {
      return ["变蓝","变蓝色","变成蓝色"].contains(key) ||
        text.replacingOccurrences(of:" ",with:"").range(of:"[0-9]+[×✕x][0-9]{2,}[。？！!?.]?$",options:.regularExpression) != nil
    }
    return scrollUp.contains(key) || scrollDown.contains(key) ||
       ["暂停","暂停一下","等一下","先别","别动","停一下","停止看屏","关闭看屏","画面有什么变化","现在是什么颜色","刚才发生了什么"].contains(key)
  }
}
struct Ear {
  enum Event { case begin([Float]), audio([Float]), pause, back([Float]), end, silent, full } // full：单次说话说得太久，不再听了，这一句没听完
  private let once: Bool, hang: Int, limit = 45.0
  static let most = 4 // 单次说话最多连着听几段（三分钟）。自拟：旁边一直有人声时，麦克风不能一直开着
  private var parts = 1
  private(set) var finalSilenceMS = 0.0
  private(set) var endRemainder = 0
  private var rest: [Float] = [], pre: [[Float]] = [], marks: [(loud: Bool, voiced: Bool)] = [], levels: [Float] = [], floor: Float = 0, x1: Float = 0, y1: Float = 0, old = [Float](repeating: 0, count: 160)
  private(set) var over = false
  private var hint="", readyAt=Double.infinity
  // 这一句出现改口或任务中插话后，旧预览即使回跳也不能再抢先断句。
  private var waitForRest = false
  var boundedLab=false
  private(set) var shortened=false
  mutating func hint(_ text:String,lab:Bool,at now:Double,interrupting:Bool=false) {
    guard talking, !waitForRest else {return}
    let key=Words.core(text)
    let next=EndpointHint.eligible(text,lab:lab) ? key : ""
    let trailing=text.last(where: { !$0.isWhitespace })
    if interrupting || Words.correction(inCore:key) != nil ||
       trailing.map({ "，、,；;：:…".contains($0) }) == true ||
       (!hint.isEmpty && next != hint && !key.isEmpty) {
      waitForRest=true; hint=""; readyAt = .infinity; return
    }
    if next != hint {hint=next; readyAt=next.isEmpty ? .infinity : now+100}
  }
  private var talking = false, paused = false, quiet = 0, spoke = 0.0, waited = 0.0, sinceVoice = 0
  init(once: Bool = false, quick: Bool = false, shortLab: Bool = false) {
    self.once = once
    hang = shortLab ? 26 : (quick ? 32 : 45) // 每帧 20 ms，直接计数避免累加误差
  }

  mutating func take(_ s: [Float], now:Double=mono(), trailingSamples:Int=0) -> [Event] {
    rest += s; var out: [Event] = []
    while !over, rest.count >= 320 {
      let f = Array(rest.prefix(320)); rest.removeFirst(320)
      step(f, &out, now, trailingSamples + rest.count >= 320)
    }
    return out } // 20 毫秒一帧
  mutating func cut() -> [Event] { if over { return [] }; var o: [Event] = []; if talking { finish(&o) } else { over = once; o = [.silent] }; return o }

  private mutating func step(_ f: [Float], _ out: inout [Event], _ now:Double, _ buffered:Bool) {
    // 先滤掉 100Hz 以下：电流声、桌子震动不算
    var h = f, sum: Float = 0; for i in 0..<320 { let y = 0.962 * (y1 + f[i] - x1); x1 = f[i]; y1 = y; h[i] = y; sum += y * y }
    let rms: Float = (sum / 320).squareRoot(); var half = [Float](repeating: 0, count: 160); for i in 0..<160 { half[i] = (h[2 * i] + h[2 * i + 1]) / 2 }
    levels.append(rms); if levels.count > 100 { levels.removeFirst() }
    // 背景音量取最近两秒里偏低的那一档。说话时不更新，免得把人声当背景；刚开始不知道背景，先按安静算
    if !talking { let s = levels.sorted(); floor = levels.count < 25 ? min(s[s.count / 5], 0.01) : s[s.count / 5] }
    let loud = rms > max(0.006, floor * 2.5), voiced = loud && Self.periodic(old + half) > 0.6; old = half
    marks.append((loud, voiced)); if marks.count > 10 { marks.removeFirst() }; sinceVoice = voiced ? 0 : sinceVoice + 1
    if !talking {
      pre.append(f); if pre.count > 25 { pre.removeFirst() }; waited += 0.02 // 留半秒，开头那个字不丢
      if marks.filter({ $0.loud }).count >= 5, marks.filter({ $0.voiced }).count >= 3 { talking = true; paused = false; quiet = 0; spoke = 0; out.append(.begin(pre.flatMap { $0 })); pre = [] }
      else if once, waited > 7 { over = true; out.append(.silent) }
      return }
    spoke += 0.02; out.append(.audio(f)); pre.append(f); if pre.count > 10 { pre.removeFirst() }
    if loud, sinceVoice < 15 { if quiet >= 5 { if !hint.isEmpty { waitForRest=true }; readyAt = .infinity; hint="" }; quiet = 0; if paused { paused = false; out.append(.back(pre.flatMap { $0 })) } } else { quiet += 1 }
    if !paused, quiet >= 13 { paused = true; out.append(.pause) }
    // 同一批后半段可能已有续说。先读完手上的帧，无需等下一次采集。
    let fast = !buffered && !waitForRest &&
      ((quiet >= 13 && now >= readyAt && now-readyAt < 650 && !hint.isEmpty) || (boundedLab && quiet >= 23))
    if fast || quiet >= hang {
      shortened=fast && quiet<hang; finish(&out)
    } else if spoke > limit { if once, parts >= Self.most { over = true; talking = false; out.append(.full); return }; parts += 1; finish(&out, more: true); do { let s = levels.sorted(); floor = s[s.count / 5]; talking = true; paused = false; quiet = 0; spoke = 0; out.append(.begin([])) } } // 说满了只是换一段：紧接着开下一段，中间不空。一直平着不变的声音按新背景算，半秒多就收
  }
  private mutating func finish(_ o: inout [Event], more: Bool = false) { if !more { waitForRest=false } /* 只是换段：这句里改过口，还得等他说完 */; hint=""; readyAt = .infinity; endRemainder = rest.count; finalSilenceMS = Double(quiet * 20); talking = false; pre = []; marks = []; waited = 0; over = once && !more; o.append(.end) }
  // 人的嗓音每秒重复 70–400 次。越接近 1 越像在发声
  private static func periodic(_ x: [Float]) -> Float { var best: Float = 0
    x.withUnsafeBufferPointer { p in for lag in 20...114 { var a: Float = 0, b: Float = 0, c: Float = 0; for i in 0..<(p.count - lag) { a += p[i] * p[i + lag]; b += p[i] * p[i]; c += p[i + lag] * p[i + lag] }; if b > 0, c > 0 { best = max(best, a / (b * c).squareRoot()) } } }
    return best }
}

protocol Transcriber: AnyObject {
  var got: (String) -> Void { get set } // 到现在为止的整句，后面还会变
  func feed(_ s: [Float])
  func settle() async -> (String, [String]) // 先定稿到这里：全文，和它的其他候选
  func close() async throws -> String
  func cancel() async
}

final class Recognizer: Transcriber {
  private var callback: (String) -> Void = { _ in }
  var got: (String) -> Void {
    get { lock.withLock { callback } }
    set { lock.withLock { callback = newValue } }
  }
  private let an: SpeechAnalyzer, inp: AsyncStream<AnalyzerInput>.Continuation, conv: AVAudioConverter, fmt: AVAudioFormat
  private var reader: Task<Void, Error>?, fixed = "", alts: [String] = [], parts = 0, dirty = false; private let lock = NSLock()

  static func make(_ lang: String, _ note: @escaping (String) -> Void) async throws -> Transcriber {
    let l = Locale(identifier: lang), t = SpeechTranscriber(locale: l, preset: .progressiveTranscription)
    _ = try? await AssetInventory.reserve(locale: l) // 不先预留，系统会把已经装好的也报成没装
    if await AssetInventory.status(forModules: [t]) != .installed {
      #if TESTING || VOICE_LAB
      throw Fail("这个语言的识别模型没装，测试版不下载")
      #else
      if let r = try await AssetInventory.assetInstallationRequest(supporting: [t]) { note("（第一次用，正在下载语音模型…）"); try await r.downloadAndInstall(); note("") }
      #endif
    }
    return try await Recognizer(l)
  }
  private init(_ l: Locale) async throws {
    let t = SpeechTranscriber(locale: l, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults, .alternativeTranscriptions], attributeOptions: [])
    guard let f = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [t]), let c = AVAudioConverter(from: pcm16k, to: f) else { throw Fail("这台电脑不支持这个语言的本机识别") }
    let (s, k) = AsyncStream<AnalyzerInput>.makeStream(); fmt = f; conv = c; inp = k
    an = SpeechAnalyzer(modules: [t], options: .init(priority: .userInitiated, modelRetention: .lingering)) // 模型留在内存里，下一句只要 10 毫秒
    try await an.prepareToAnalyze(in: f); try await an.start(inputSequence: s)
    reader = Task { [weak self] in for try await r in t.results { self?.take(r) } }
  }
  private func take(_ r: SpeechTranscriber.Result) {
    let all: String = lock.withLock { let x = fixed + String(r.text.characters); if r.isFinal { fixed = x; parts += 1; alts = parts == 1 ? r.alternatives.map { String($0.characters) } : [] }; return x }
    got(all) }
  func feed(_ s: [Float]) {
    guard !s.isEmpty, let i = AVAudioPCMBuffer(pcmFormat: pcm16k, frameCapacity: AVAudioFrameCount(s.count)), let o = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: AVAudioFrameCount(Double(s.count) * fmt.sampleRate / 16000) + 64) else { return }
    i.frameLength = AVAudioFrameCount(s.count); s.withUnsafeBufferPointer { i.floatChannelData![0].update(from: $0.baseAddress!, count: s.count) }
    var used = false, e: NSError?; conv.convert(to: o, error: &e) { _, st in if used { st.pointee = .noDataNow; return nil }; used = true; st.pointee = .haveData; return i }
    if e == nil, o.frameLength > 0 { dirty = true; inp.yield(AnalyzerInput(buffer: o)) }
  }
  private func pad() { if dirty { feed([Float](repeating: 0, count: 4800)) } } // 尾巴垫一点安静，最后一个字才稳。没有新声音时不能垫：只喂安静它会凭空编出 you 来
  func settle() async -> (String, [String]) {
    if dirty { pad(); dirty = false; try? await an.finalize(through: nil); try? await Task.sleep(nanoseconds: 30_000_000) } // 结果从另一条线送过来，等它到
    return lock.withLock { (fixed, alts) } }
  func close() async throws -> String { pad(); inp.finish(); try await an.finalizeAndFinishThroughEndOfInput(); try await reader?.value; return lock.withLock { fixed }.trimmingCharacters(in: .whitespacesAndNewlines) }
  func cancel() async { inp.finish(); await an.cancelAndFinishNow(); reader?.cancel() }
}

// 这句话算什么。只看文字，不经过模型
enum Words {
  enum Heard: Equatable { case ignore, stop, pause, resume, say(String) }
  static let stops = ["停", "别动", "別動", "stop", "ストップ", "止めて", "とめて"]
  private static let um = Set("嗯啊呃额哦噢喔唔呣唉哎诶欸呀哈嘿哼")
  // 后半排是噪声常被听成的词
  private static let fillers: Set<String> = ["えっと", "えーと", "えー", "あの", "あのー", "うん", "うーん", "ん", "んー", "あ", "え", "まあ", "um", "umm", "uh", "uhm", "hmm", "hm", "mm", "ah", "oh", "er", "erm", "huh",
    "you", "yo", "ou", "yu", "uu", "u", "y", "o"]
  static func core(_ s: String) -> String { String(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init)) }
  static func filler(_ c: String) -> Bool { c.allSatisfy(um.contains) || fillers.contains(c) }

  // settled：这几个字已经定稿。没定稿时只认字面以“停”这类开头的，不猜同音字
  static func isStop(_ s: String, _ alts: [String] = [], settled: Bool) -> Bool {
    var c = core(s); while c.count > 1, um.contains(c.first!) { c.removeFirst() } // “啊，停一下”
    if stops.contains(where: { c.hasPrefix($0) }) || like(c, "^[停听挺亭庭婷厅廷]{3}") { return true } // 连着喊三声的，听成什么字都算，不用等说完
    // 本机识别常把“停一下”听成“听一下”。整句就这几个字才算，“听一下这首歌”不算
    // “快停下”“先停一下”也是整句才算：“先停掉音乐再改标题”是在交代事情
    return settled && (homophone(c) || like(c, "^(你|快|先|赶紧|赶快|马上|立刻)+停(下|一下|下来|止)?[了吧啊]?$") || c.count <= 4 && alts.contains { ["停下", "停一下", "别动", "stop"].contains(core($0)) }) }
  private static func like(_ c: String, _ p: String) -> Bool { c.range(of: p, options: .regularExpression) != nil }
  // “别动合同那几个”：开头像喊停，其实是在交代什么不能碰。照样当场停，可这句话得留给他
  static func limits(_ s: String) -> Bool {
    var c = core(s); while c.count > 1, um.contains(c.first!) { c.removeFirst() }
    guard c.hasPrefix("别动") || c.hasPrefix("別動") else { return false }
    while c.hasPrefix("别动") || c.hasPrefix("別動") { c.removeFirst(2); while let f = c.first, "了吧啊呀".contains(f) { c.removeFirst() } } // 急了会连着喊几声
    return c.count >= 2 && !homophone(c) && !waved(c) } // 剩下的整句都是喊停才算没内容；“别动停车场那几张”有内容
  // 点了停顺嘴说的“算了，不要了”“停，别做了”：整句都是喊停和作罢，没有要留下的内容
  static func waved(_ s: String) -> Bool { like(core(s), "^((你|快|先|赶紧|赶快|马上|立刻)*([停听挺亭庭婷厅廷](下来|一下|下|止)?|别动|別動|stop|ストップ|止めて|とめて)[了吧啊]*)*((你|快|先|都)*(算了|不要了|不用了|别做了|不做了|不弄了|取消)[吧啊了]*)*$") }
  // “停，往回一点，点第二个”：停是当场的事，后半句是新交代。只认得准的才接着办，说不准的放进输入框，绝不猜
  // go：停字断开以后有明白的动作。keep：有内容，可是断不开、像闲话、或者在说什么不能做。none：整句就是喊停和作罢
  enum Rest: Equatable { case none, keep, go(String) }
  private static let mark = "，,、。.！!？?；;：:…~—"
  private static let halt = "^((你|快|先|赶紧|赶快|马上|立刻)*(停止|停(下来|一下|下|住)?|別動|别动|stop(?![a-z])|ストップ|止めて|とめて)[了吧啊呀]*|[停听挺亭庭婷厅廷]{3,})"
  private static let far = "(往|向)(回|上|下|前|后|後|左|右)|(回|退|倒|滚|滾|翻)(回|到)|上一|下一" // 方向和位置，不管停字断没断开都不会弄反
  private static let near = far + "|(点|點|选|選)(一下)?(第|那|这|這)|go back|scroll back|戻|もどっ|もどし|(点|點|选|選)中"
  private static let wide = near + "|后退|撤销|撤回|(上|下|左|右|前|后|後|旁)(面|边|邊)(的|那|这|這|第|一个|一個)|中间(的|那|这|第)|第[一二三四五六七八九十两兩几0-9]+(?!天|次|遍|回)|倒数|最(后|後|上|下|左|右)(一|那|面)" +
    "|(点|點|选|選|滚|滾|翻|搜|填|写|删)(?![错錯过過多少了不完得的太慢快什哪啥吗])|(打开|打開|关掉|关闭|关上|换成|改成|换到|改到|输入|复制|粘贴|拖到|移到|移动|拉到|拉回|放大|缩小)|看(一下|看)?第|(刚才|剛才|刚刚)(那|的那|第)" +
    "|(scroll|go (up|down|to)|click|open|select|pick|choose|type|undo|press|back)\\b|(the )?(first|second|third|last|next|previous)\\b|(少し|ちょっと)?(上|下)に|[一二三四五六七八九十0-9]+(番目|つ目|個目)|クリック|選|開|次の|前の|最後の"
  private static let lead = "^(你|再|就是|就|请|帮我|给我|把|先|然后|那就|那|对|麻烦|please |then |and |just |now |じゃあ|\\s)*"
  private static let later = "再说|再弄|再看|再讲|等会|等下|待会|一会|明天|以后|回头|稍后|等我|先我|我先|我来|我自己|自己来|算了|不弄|不用了|想想|想一想|想一下|考虑|later|never mind|あとで|自分で"
  private static let never = "别|別|不要|不用|不许|不能|不是|don't|do not|しないで|だめ"
  // 最后又反悔的：“点第二个，不对”“往回一点，等一下”“点第二个不要了”。反悔完又说了要做什么的不算
  private static let sorry = "不对|不對|等一下|等等|慢着|先别|先別|不要了?|不用了|取消|算了|不是|不了"
  private static func regrets(_ parts: [String]) -> Bool { has(core(parts.last ?? ""), "^(\(sorry)|wait|no|nevermind|cancel|待って|違う)[了啊吧呀哦]*$|(第[一二三四五六七八九十两兩几0-9]+(个|個|行|条|條|项|項)|一点|一些|一下|[一半]页)(\(sorry))[了啊吧呀哦]*$") }
  // 说的是已经发生的事、在埋怨：“往下滚过头了”“翻到了”“点第二个干嘛”。“点第二个就行了”“把那行删了”不算
  private static func gripes(_ s: String) -> Bool { has(s, "(?<!行|好|可以)了[啊吧呀呢]*$|(干嘛|干吗|干什么)$") && !has(s, "把[^就]+了$") }
  private static func has(_ s: String, _ p: String) -> Bool { s.range(of: p, options: [.regularExpression, .caseInsensitive]) != nil }
  // 整段话里有没有一句明白的动作。带着“等会再说”“我自己来”的都不算
  static func orders(_ s: String) -> Bool { command(s, wide) }
  private static func command(_ s: String, _ known: String) -> Bool {
    let parts = s.split { mark.contains($0) }.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    // “别，点第二个”很可能是“别点第二个”被断开了：单独一个“别”，后面的一概不接
    guard !has(s, later), !parts.contains(where: { has($0, "^(先)?(\(never)|不|no|not)$") || has($0, "^(他|她|人家|老师|字幕|视频|电视|电影).{0,4}(说|讲|问|喊)(的是)?$") /* 转述别人的话 */ }), !regrets(parts) else { return false }
    return parts.contains { core($0).count >= 2 && !has($0, never) && !gripes($0) && has($0, lead + "(" + known + ")") } }
  static func rest(_ s: String) -> Rest {
    let skip = CharacterSet(charactersIn: mark).union(.whitespacesAndNewlines).union(CharacterSet(charactersIn: String(um)))
    func trim(_ x: Substring) -> (Substring, Bool) { // 去掉前面的标点、空格、语气词；真有标点才算断开
      let n = x.unicodeScalars.prefix { skip.contains($0) }; return (x[n.endIndex...], n.contains { mark.unicodeScalars.contains($0) }) }
    var t = trim(s[...]).0, any = false, broke = false, weak = false
    while let r = t.range(of: halt, options: [.regularExpression, .caseInsensitive]), !r.isEmpty {
      weak = has(String(t[r]), "停止|别动|別動"); any = true; (t, broke) = trim(t[r.upperBound...]) } // “停止”“别动”后面常跟着不许做的事
    let c = core(String(t))
    if c.isEmpty || waved(s) || filler(c) || any && waved(String(t)) || homophone(any ? c : core(s)) { return .none } // “别动别动，请一下”：请一下是停一下听岔了
    // “停，别念了”“停止滚动”“stop scrolling”：还是在喊停
    if any, has(c, "^(滚动|滚|翻页|翻|点击|点|操作|执行|动作|任务|做|动|输入|打字|拖动|拖|说话|说|念|读|看)了?$|^(你|快|先|都|就)*(别|不要|不用|先别|不)(再)?(念|说|动|滚|翻|点|按|打|写|输|做|弄|搞|搜|找|看|吵|闹)[了吧啊呀]*$|^(scrolling|clicking|typing|moving|talking|it|now|please|rightnow|that|everything)+$") { return .none }
    guard any, c.count >= 2 else { return .keep }
    let text = String(t).trimmingCharacters(in: .whitespacesAndNewlines)
    // 停字后面没断开：只有紧跟着方向、“点第几个”才算。“停止往下滚”“停车场那几张”都不算
    if !broke { return !weak && has(text, "^(" + near + ")") && !has(text, "^(上一|下一)") && command(text, near) ? .go(text) : .keep }
    return command(text, weak ? near : wide) ? .go(text) : .keep }

  private static func homophone(_ c: String) -> Bool { like(c, "^([停听挺亭庭婷厅廷]{1,4}|[停听挺亭庭婷厅廷请评]一?下|sto[lr]?)[了吧啊]?$") }

  // 改口只说了开头，没有可执行的内容。完整的新要求仍按原话送出。
  private static let correctionOnly: Set<String> = [
    "改成", "换成", "不对", "先别", "等一下", "等等", "改为", "改為", "換成", "不對", "先別",
    "waitasecond", "actually", "ちょっと待って"
  ]
  // 允许识别器把两段连写，例如“下一页不对上一页”。只用于提前拦截，绝不据此执行。
  static func correction(inCore key: String) -> (cue:String, before:String)? {
    var first: (String, String.Index)?
    for cue in correctionOnly {
      guard let start=key.range(of:cue)?.lowerBound else { continue }
      if let first, first.1 <= start { continue }
      first=(cue,start)
      if start==key.startIndex { break }
    }
    guard let (cue,start)=first else { return nil }
    return (cue == "改为" ? "改成" : cue, String(key[..<start]))
  }
  // 只截断单独的改口词或封闭命令后的反悔。“帮我看看哪里不对”仍是完整问题。
  private static func incomplete(_ text:String, _ key:String) -> Bool {
    guard let cue=correctionOnly.first(where: { key.hasSuffix($0) }) else { return false }
    if cue==key || EndpointHint.eligible(String(key.dropLast(cue.count)), lab:false) { return true }
    let tail=text.split(whereSeparator: { "，,。！!？?；;：:…".contains($0) }).last
    return tail.map { core(String($0)) == cue } ?? false
  }
  static func route(_ s: String, busy: Bool, paused: Bool) -> Heard {
    let c = core(s); if filler(c) { return .ignore }
    if busy && isStop(s, settled: true) { return .stop }
    if incomplete(s,c) { return busy ? .pause : .ignore }
    if busy {
      // 单独说“暂停”“继续”才算口令；“暂停播放音乐”是任务内容
      if !paused, ["暂停", "暂停一下", "先暂停", "pause", "一時停止"].contains(c) { return .pause }
      if paused, ["继续", "继续吧", "继续做", "接着做", "resume", "continue", "続けて", "再開"].contains(c) { return .resume }
      return .say(s) }
    // 没任务在跑：单喊“停”没东西可停；只有一个字的多半是误听，不能拿去动电脑
    if homophone(c) || stops.contains(c) || ["停下来", "停止", "暂停", "暂停一下"].contains(c) || c.count < 2 || (c.count < 3 && c.allSatisfy(\.isASCII)) { return .ignore }
    return .say(s) }
}

// 他一开口就先不动手，模型照样往下想。这里只记“哪几句还没处理完”，和任务换代无关，也不算改口。
// 每句从听到人声起，到这句被处理完（插话、暂停、忽略、作废）为止；没听出字也要等识别答复，不按时间放。界面先把话交给任务，再放开，中间没有空当。
final class Floor {
  enum State { case free, held, stuck }
  static var stall = 10_000.0 // 收音和识别都这么久没有动静：算断了。自拟，和改口的超时一样长
  private let lock = NSLock()
  private var open: [(t: AnyObject, last: Double)] = [], taken: UInt64 = 0, lulls: UInt64 = 0
  var calm: UInt64 { lock.withLock { lulls } } // 全放开过几回。没变，就还是同一段没断过的声音
  private func only(_ keep: (AnyObject, Double) -> Bool) { let was = open.isEmpty; open.removeAll { !keep($0.t, $0.last) }; if !was, open.isEmpty { lulls &+= 1 } }
  func take(_ t: AnyObject, now: Double = mono()) { lock.withLock { taken &+= 1; open.append((t, now)) } }
  func alive(_ t: AnyObject, now: Double = mono()) { lock.withLock { if let i = open.firstIndex(where: { $0.t === t }) { open[i].last = now } } } // 还在收音、又出了字
  func free(_ t: AnyObject) { lock.withLock { only { x, _ in x !== t } } } // 只放这一句：旧句迟到的结果放不开新的一句
  func clear() { lock.withLock { only { _, _ in false } } }
  func drop(now: Double = mono()) { lock.withLock { only { _, last in now - last < Self.stall } } } // 只丢断了的那几句，刚开口的新一句照样拦着
  func has(_ t: AnyObject) -> Bool { lock.withLock { open.contains { $0.t === t } } }
  var busy: Bool { lock.withLock { !open.isEmpty } }
  func state(_ now: Double = mono()) -> State { lock.withLock { open.isEmpty ? .free : open.contains { now - $0.last >= Self.stall } ? .stuck : .held } }
  // 动手分两步：先领号，核对完再认号。认号那一刻就是界线：之后才开口的，这一下算已经发出；之前开过口的，哪怕已经说完，也不发。
  // 锁里只看一眼，不等真动作做完，采集线程不会被慢的 App 堵住
  func stamp() -> UInt64? { lock.withLock { open.isEmpty ? taken : nil } }
  func holds(_ n: UInt64) -> Bool { lock.withLock { open.isEmpty && taken == n } }
}

// 每句在采集时领票。任务切换会换代，排队中的识别和界面回调都要验票。
// 回调按顺序短暂持锁，只做同步拦截、异步通知，不等主线程。
final class VoiceRoute {
  // 一口气说满 45 秒会被切成几段，可还是同一句话。这几段共用一个 Breath：前面喊过停、改口超时，后面几段的内容也不算
  // ends：这口气开头时，任务一共了结过、收音一共作废过几回。没变就说明中间顶多是新开了任务，后面几段照样算是给它的话
  fileprivate final class Breath { var dead = false, halted = false /* 因为喊停才作废的 */, more = false /* 后面还有一段 */; let ends: Int; init(_ n: Int = -1) { ends = n } }
  final class Ticket {
    let clock = UtteranceClock()
    fileprivate let epoch: Int, pause: Int, capture: Int
    fileprivate let fresh: Int, breath: Breath, part: Bool // part：续段。fresh：真正领票那一刻的收音代号。续段的 epoch、pause、capture 照这口气开头时的，急停才看 fresh
    fileprivate var number = 0, closed = false, expired = false, taken = false /* 收尾时已经收走了 */, cry = false /* 就是这句喊的停 */
    fileprivate var withdrawn: String?
    fileprivate var turned = false // 后半句交出去过一回了。再回到这里就是没接成，只放进输入框
    fileprivate var gap = false // 开口时任务还在、刚收完尾，或者正念着上一件的结果：这时喊“停…”是说给上一件的，不当新任务。长句的每一段各看各的：前半段已经交代了新的事，后半段的“别动那几个”不是急停
    func same(_ o: Ticket) -> Bool { breath === o.breath } // 是不是同一口气
    fileprivate(set) var goesOn = false; var goneOn: Bool { part } // 长句里的一段：后面还有、前面还有
    fileprivate var split: Bool { part || breath.more }
    fileprivate init(_ epoch: Int, _ pause: Int, _ capture: Int, fresh: Int? = nil, breath: Breath = Breath(), part: Bool = false) { self.epoch = epoch; self.pause = pause; self.capture = capture; self.fresh = fresh ?? capture; self.breath = breath; self.part = part }
  }
  enum Event { case preview(String, Bool), finalText(String), stop, failure(String), again(String, String) /* 喊停那句的后半句、整句 */ }
  private let lock = NSLock()
  private var epoch = 0, pause = 0, capture = 0, pending: Ticket?
  // Agent.run 返回和小窗收尾之间也属于原任务。只暂存尚未送达界面的定稿。
  private var betweenTasks = false, stopInGap = false, gapEnd = Double.infinity
  private var inGap: Bool { betweenTasks && mono() < gapEnd }
  // 小窗收完尾了。再留三秒给反应慢半拍的“停一下”，之后“停车场的照片整理一下”这种就照常当新任务。三秒是自拟的
  func settled() { lock.withLock { if !taskOpen { gapEnd = mono() + 3000 } } }
  private var taskOpen = false, interrupted = false, unread: [(Ticket, String)] = []
  private var block: (String, String) -> Bool = { _, _ in false }
  private var floor: Floor?, cut: (Bool) -> Bool = { _ in false }, own: (String) -> Bool = { _ in false }, speaking: () -> Bool = { false }, ended: () -> Bool = { false } // 没接任务就不记。own：小窗自己念出来的。speaking：正在念。ended：手上这件已经被停了
  #if !VOICE_LAB
  func connect(_ agent: Agent, speaking: @escaping () -> Bool = { false }, mine: @escaping (String) -> Bool) {
    floor = agent.floor; cut = { [weak agent] in agent?.speechLost(heard: $0) ?? false }; own = mine; self.speaking = speaking; ended = { [weak agent] in agent?.stopped ?? false }
    block = { text, cue in
      guard !mine(text) else { return false }
      return agent.startCorrection(cue) || agent.hearingCorrection || !agent.running
    }
  }
  #endif
  var send: (Ticket, Event) -> Void = { _, _ in }
  var left: (String) -> Void = { _ in } // 说完了，可没有任务能收：交给小窗放进输入框、说一声，不执行
  var echoed: (String) -> Void = { _ in } // 停是他喊的，后半句和小窗刚念的一样：可能是回声，也可能他在照着选项答。不执行，让小窗看着办
  private var issued = 0, draftNumber: Int?, lastStop: Int?
  // “停，往回一点”：停当场就停，后半句等这句说完再办。记住喊停的是哪句、那时收音和暂停换到第几代、开过几件任务。中间他又做了什么，就不算数了
  private var crying: (t: Ticket, opened: Int)?, encore: (t: Ticket, capture: Int, pause: Int, opened: Int)?, opened = 0, revoked = 0
  // 小窗把这次急停办完了再叫：急停自己会换收音的代号，从换完以后算起
  func stay() { lock.withLock { if let c = crying { encore = (c.t, capture, pause, c.opened) } } }
  // 喊停的那句还没说完
  var unfinished: Ticket? { lock.withLock { crying.flatMap { floor?.has($0.t) == true ? $0.t : nil } } }
  func hears(_ t: Ticket) -> Bool { floor?.has(t) == true }
  // 连按两次 Esc：不管旧任务收没收完场，到这一刻为止开口的，后半句都不办了
  func revoke() { lock.withLock { encore = nil; revoked = issued } }
  // 后半句还能不能接着办：没再喊停、没点停、没按 Esc、没暂停、没关麦、没开别的任务，也不是说了 45 秒的长句。只认一回
  func claimAgain(_ t: Ticket) -> Bool { lock.withLock {
    guard let e = encore, e.t === t, t.number > revoked, !t.split, floor?.has(t) == true, e.capture == capture, e.pause == pause, e.opened == opened, (lastStop ?? 0) <= t.number else { return false }
    encore = nil; stopInGap = false /* 那声停就是这句喊的，不能反过来拦住它自己的后半句。后面再喊的停照拦 */; return true } }
  // 喊停的那句说完了，后半句怎么办。返回真：交给小窗了，等它接住再放开动手
  private func follow(_ t: Ticket, _ text: String) -> Bool {
    guard !own(text) else { return false }
    switch Words.rest(text) {
    case .none: return false
    case .go(let s) where own(s): echoed(s); return false // 小窗自己正念着的：停照停，后半句不执行
    case .go(let s) where !t.split && !t.turned && floor?.has(t) == true: t.turned = true; send(t, .again(s, text)); return true
    default: left(text); return false } }
  func ticket() -> Ticket { lock.withLock { issue() } }
  private func issue(after a: Ticket? = nil) -> Ticket {
    issued &+= 1; a?.goesOn = true; a?.breath.more = true
    let t = a.map { Ticket($0.epoch, $0.pause, $0.capture, fresh: capture, breath: $0.breath, part: true) } ?? Ticket(epoch,pause,capture,breath: Breath(ends))
    t.number=issued; t.gap = taskOpen || inGap || betweenTasks && speaking(); return t
  }
  private var ends = 0
  // 这句话还算不算数：还是开头那件任务；续段的话，这口气里没有任务了结过、收音没作废过也算
  private func live(_ t: Ticket) -> Bool { t.epoch == epoch || t.split && t.breath.ends == ends }
  // 听到人声的那一刻，在采集线程上直接叫：领票，同时先不动手
  // after：说满 45 秒紧接着开的下一段，前一段是谁。中间没停过，所以任务、暂停、收音都照这口气开头时的算
  func begin(after a: Ticket? = nil) -> Ticket { lock.withLock { let t = issue(after: a); floor?.take(t); return t } }
  // 这句已经处理完。要在插话、暂停、停止都交给任务以后再叫
  func release(_ t: Ticket) { floor?.free(t) }
  func alive(_ t: Ticket) { floor?.alive(t) }
  // 这句断在半路，不会再有定稿：不知道他要说什么，按暂停处理
  func lose(_ t: Ticket) { lock.withLock { if floor?.has(t) == true, cut(false), taskOpen { interrupted = true }; floor?.free(t) } }
  // 还有话没处理完，收音就没了：设备或识别断了，或者他说完马上关了麦。返回真：任务刚做完、小窗还没收尾，要让它别自动开下一件
  private func broken() -> Bool { floor?.busy == true && cut(false) && taskOpen }
  // 说完了，可这句已经不作数：前面喊过停、改口超时、点过停，或者说的时候任务换了一件。里面要是有实在的话、手上又开着任务，就先停下等他，不当没听见
  // 不停的几种：没听出字的、自己念的、就是喊停的那一句、整句就是“继续”的。收音已经整个停掉的也不管，那边自己会停
  private func spill(_ t: Ticket, _ text: String) {
    var handed = false; defer { if !handed { floor?.free(t) } }
    guard floor?.has(t) == true, !Words.filler(Words.core(text)), !own(text), Words.route(text, busy: true, paused: true) != .resume else { return }
    if t.cry, Words.rest(text) != .none { handed = follow(t, text); if !handed, taskOpen, t.epoch != epoch, cut(true) { interrupted = true }; return } // 停下以后他又开了新任务：话还没算进去，新任务也停一次等他
    guard taskOpen else { if !t.breath.halted, !Words.waved(text), case .say = Words.route(text, busy: false, paused: false) { left(text) }; return } // 点停、收尾以后才说完的：没有任务可停，也不能悄悄丢
    if t.closed, !t.expired { guard t.epoch != epoch, case .say = Words.route(text, busy: false, paused: false) else { return } }
    let gone = cut(true); unread.removeAll { $0.0 === t } // 任务还在跑：当场就说过没算进来了，收尾时别又冒出来
    if gone { interrupted = true }
    if t.capture != capture { if gone || ended(), !t.breath.halted, !Words.waved(text), case .say = Words.route(text, busy: false, paused: false) { left(text) } } // 点停以后、小窗收尾以前说完的：和收尾以后一样，放进输入框
    else if gone, !t.breath.halted { unread.append((t, text)) } // 任务已经返回、小窗还没收尾：没有可停的，这句和原话一起退回输入框。改口超时的也退，喊过停的不退
  }
  // 定稿交出去的时候还算数，轮到主线程时已经不算了（正好打字开了工）：和上面一样处理。收尾时已经收走的不算漏
  func missed(_ t: Ticket, _ text: String) { lock.withLock { if !t.taken { spill(t, text) } } }
  private func mayDraft(_ t:Ticket) -> Bool {
    taskOpen && draftNumber == t.number && issued == t.number && !t.expired &&
    t.epoch &+ 1 == epoch && t.capture == capture && t.pause == pause
  }
  // 只交给编辑框。永远不能用旧票继续任务、批准动作或自动执行。
  func claimDraft(_ t:Ticket) -> Bool { lock.withLock {
    guard t.closed,mayDraft(t) else { return false }
    draftNumber=nil;return true
  } }
  func current(_ t: Ticket) -> Bool { lock.withLock { live(t) && !t.expired } }
  func markPause() { lock.withLock { pause &+= 1 } }
  func mayResume(_ t: Ticket) -> Bool {
    lock.withLock { live(t) && t.pause == pause && pending == nil && !t.expired } }
  func acknowledge(_ ticket: Ticket) {
    lock.withLock { unread.removeAll { $0.0 === ticket } }
  }
  @discardableResult func beginTask(automatic: Bool = false, spoken: Ticket? = nil, _ arm: () -> Void) -> Bool {
    lock.withLock {
      // 主线程还没消费第一句，识别线程可能已经听到后面的急停。
      if let t=spoken, !automatic {
        guard !taskOpen, t.closed, !t.expired, t.epoch == epoch, t.capture == capture,
              t.pause == pause, t.number > 0, (lastStop ?? 0) <= t.number else { return false }
      }
      let blocked = automatic && stopInGap
      draftNumber=nil
      if !automatic,!taskOpen,let t=spoken,t.closed,!t.expired,t.number>0,
         t.capture == capture,t.epoch == epoch,t.pause == pause,t.number &+ 1 == issued {
        draftNumber=issued
      }
      betweenTasks = false; stopInGap = false; resetLocked()
      guard !blocked else { return false }
      taskOpen = true; opened &+= 1; arm(); return true
    }
  }
  func finishTask() -> (pending: Bool, finals: [String]) {
    lock.withLock {
      let result = (pending != nil || interrupted, unread.map { $0.1 }); for u in unread { u.0.taken = true }
      taskOpen = false; betweenTasks = true; gapEnd = .infinity; stopInGap = false; ends &+= 1; resetLocked()
      return result
    }
  }
  // 识别失败会先拆掉采集，再通知主线程。保留未确认的暂停，直到小窗或任务收尾接住。
  func cancelCapture() -> Ticket {
    lock.withLock {
      let gap = broken(), held = interrupted || pending != nil || gap; floor?.clear() // 不会再有定稿了
      capture &+= 1; ends &+= 1; resetLocked(); interrupted = held
      return Ticket(epoch, pause, capture)
    }
  }
  func discardSpeech(_ finish: () -> Bool) -> Bool {
    lock.withLock {
      let gap = broken(), held = interrupted || pending != nil || gap
      capture &+= 1; ends &+= 1; resetLocked()
      return finish() || held
    }
  }
  private func resetLocked() { epoch &+= 1; pending = nil; interrupted = false; unread.removeAll() }
  @discardableResult func invalidate(_ reset: () -> Void = {}) -> Ticket {
    lock.withLock { capture &+= 1; ends &+= 1; resetLocked(); reset(); floor?.clear(); return Ticket(epoch, pause, capture) }
  }
  // 两句紧挨着说时，第一句的定稿不能放行第二句刚拦住的动作。
  func resolve(_ t: Ticket, expired: Bool = false, _ finish: () -> Void) {
    lock.withLock { guard pending === t else { return }; pending = nil; if expired { t.closed = true; t.expired = true; t.breath.dead = true }; finish() }
  }
  func receive(_ t: Ticket, _ text: String, busy: Bool, settled: Bool = false,
               alternatives: [String] = [], final: Bool = false) {
    lock.withLock {
      floor?.alive(t)
      let active = busy || taskOpen
      // 连续收音中任务可能先切换。只有急停可以越过任务边界，并用当前任务的票通知小窗。
      let stop = Words.isStop(text, alternatives, settled: settled || final), halt = (active || betweenTasks && (t.gap || inGap)) && stop
      // 喊过停、改口超时、清空过的：内容不要了，可他还在说，等这句真说完才放开。同一口气里后面的几段也一样，只还认急停
      guard !t.closed, t.capture == capture && !t.breath.dead || t.fresh == capture && halt else { if final { spill(t, text) }; return }
      if stop { lastStop = max(lastStop ?? 0,t.number) }
      if halt {
        t.closed = true; t.breath.dead = true; t.breath.halted = true; t.cry = true; draftNumber=nil; defer { if final, !follow(t, text) { floor?.free(t) } }
        if !active { stopInGap = true; encore = (t, capture, pause, opened); return }
        crying = (t, opened)
        let current = live(t) ? t : Ticket(epoch, pause, capture)
        current.closed = true
        send(current, .stop); return
      }
      let key=Words.core(text)
      let change=Words.correction(inCore:key)
      if let change, !change.before.isEmpty { t.withdrawn=change.before }
      // 听到“下一页，不对”之后，若定稿只剩已撤回的“下一页”，当成没听完。
      let delivered = t.withdrawn == key ? "" : text
      guard live(t) else {
        if final {
          let draft = mayDraft(t); if !draft { spill(t, delivered) }
          t.closed=true; if draft { send(t,.finalText(delivered)) }
        }
        return
      }
      let started = active && pending !== t && (change.map { block(text, $0.cue) } ?? false)
      if started { pending = t }
      if final {
        t.closed = true
        if taskOpen { unread.append((t, delivered)) }
        send(t, .finalText(delivered))
      }
      else if !settled || started { send(t, .preview(text, started)) }
    }
  }
  func failed(_ t: Ticket, _ message: String) {
    lock.withLock { guard live(t), !t.closed else { return }; t.closed = true; send(t, .failure(message)) }
  }
}

final class Voice {
  enum State: String { case off = "没开", listening = "正在听", muted = "静音" }
  // 小窗和菜单栏都只看这一个。“正在听”是当场去问声音来源有没有在采集，不另存一份
  var state: State { let (s, m) = lock.withLock { (src, muted) }; return s?.running == true ? .listening : m ? .muted : .off }
  var changed: () -> Void = {}, partial: (String) -> Void = { _ in }, failed: (String) -> Void = { _ in }, ended: () -> Void = {}
  var heard: (String) -> Void = { _ in } // 一句说完了；空的 = 一直没人说话
  var busy: () -> Bool = { false }, stopNow: () -> Void = {} // 任务在跑时听到“停”，在识别线程上直接叫，不排队
  var clean: ([Float]) -> [Float] = { $0 }, talking: (Bool) -> Void = { _ in } // 先减掉自己念出来的声音，再判断有没有人说话；他开口、说完，在采集线程上直接叫
  var make: () throws -> AudioSource = { MicSource() }
  var transcriber: (String, @escaping (String) -> Void) async throws -> Transcriber = Recognizer.make
  let route = VoiceRoute()
  init() {
    route.send = { [weak self] _, event in
      switch event {
      case .preview(let s, _): self?.partial(s)
      case .finalText(let s): self?.heard(s)
      case .stop: self?.stopNow()
      case .failure(let s): self?.failed(s)
      case .again: break // 没接小窗：没有任务可接，不会发到这里
      }
    }
  }
  var quickEndpoint = false
  var adaptiveEndpoint = true
  #if VOICE_LAB
  var shortLab = false
  #else
  private let shortLab = false
  #endif
  // 同步回调只允许有界入队。不得在音频线程上编码、联网或读取窗口。
  var onsetObserver: ((Double)->Void)?
  var pcmObserver: (([Float],Double) -> Void)?
  private var lastSampleEnd: Double?, basis = "callback"
  private var deviceClock = CaptureClock(), held = CaptureHeld()
  private var currentUtterance: VoiceRoute.Ticket?, lastUtterance: VoiceRoute.Ticket? // lastUtterance：刚说满、或者刚说完的上一段
  private typealias Packet = (Ear.Event, VoiceRoute.Ticket?)
  private func packet(_ e: Ear.Event, sampleEnd: Double? = nil, missing: Double = 0) -> Packet {
    switch e {
    case .begin(let head):
      let t = route.begin(after: head.isEmpty ? lastUtterance : nil) // 说满了紧接着开的那一段，前面不带存着的声音
      let onset=mono(); t.clock.start(onset); if !head.isEmpty { onsetObserver?(onset) } // 换段不是重新开口
      currentUtterance = t
      return (e, t)
    case .end:
      let offset = Double(ear.endRemainder)/16 + missing
      currentUtterance?.clock.end(mono(), silence: ear.finalSilenceMS, sampleEnd: sampleEnd, remainder: offset, basis:basis)
      lastUtterance = currentUtterance; currentUtterance = nil
      return (e, nil)
    case .silent: return (e, route.ticket())
    default: return (e, nil)
    }
  }
  private(set) var keep = false // 连续对话：说完一句接着听
  private let lock = NSLock(); private var src: AudioSource?, muted = false, ear = Ear(), conv: AVAudioConverter?, feed: AsyncStream<Packet>.Continuation?, gen = 0, lang = "zh-CN"
  private func live(_ g: Int) -> Bool { lock.withLock { g == gen } }

  func start(lang: String, keep: Bool) async { close(); lock.withLock { self.lang = lang; self.keep = keep }; await open() }
  func unmute() async { if state == .muted { await open() } }
  // 静音：停引擎、拆监听，说到一半的那句作废。那句还没处理完，任务就先暂停
  func mute() { guard state == .listening else { return }; shut(); lock.withLock { muted = true }; changed() }
  func close() { shut(); lock.withLock { muted = false }; changed() }
  func finish() { let g: Int = lock.withLock { for e in ear.cut() { feed?.yield(packet(e,sampleEnd:lastSampleEnd)) }; return gen }; drain(g) } // 人说“说完了”
  // 先停来源再清，这样 state 不会比实际早说“没在听”
  private func shut(_ expected: Int? = nil, error: String? = nil) {
    let (s, stamp): (AudioSource?, VoiceRoute.Ticket?) = lock.withLock {
      if let expected, expected != gen { return (nil, nil) }
      gen += 1; feed?.finish(); feed = nil
      if error != nil { muted = false }
      return (src, route.cancelCapture())
    }
    guard let stamp else { return }
    if let error { route.failed(stamp, error) }
    s?.stop(); lock.withLock { if src === s { src = nil } }
    if error != nil { changed() }
  }
  // 在通知线程立即作废识别票；引擎拆卸移出音频通知栈，避免 Core Audio 重入。
  private func deviceChanged(_ g:Int) {
    let invalidated:(AudioSource,VoiceRoute.Ticket)? = lock.withLock {
      guard g==gen, let s=src, feed != nil else {return nil}
      gen += 1; feed?.finish(); feed=nil; currentUtterance=nil; conv=nil
      return (s,route.cancelCapture())
    }
    guard let (s,ticket)=invalidated else {return}
    DispatchQueue.main.async { [self] in
      guard lock.withLock({src === s}) else {return}
      s.stop()
      lock.withLock { if src === s {src=nil} }
      route.failed(ticket,"音频设备已变化，已停止收音。请重新开麦并重说。")
      changed()
    }
  }
  // 只停采集，已经录到的那句照样认完
  private func drain(_ g: Int) { let s: AudioSource? = lock.withLock { guard g == gen else { return nil }; feed?.finish(); feed = nil; return src }; s?.stop(); lock.withLock { if src === s { src = nil } }; changed() }

  private func open() async {
    let g: Int = lock.withLock { gen += 1; return gen }
    do {
      let r = try await transcriber(lang,partial)
      guard live(g) else { await r.cancel();return }
      let s:AudioSource
      do { s=try make(); try await s.permit() } catch { await r.cancel();throw error }
      let (stream, c) = AsyncStream<Packet>.makeStream()
      let installed = lock.withLock {
        guard g == gen else { return false }
        deviceClock=CaptureClock(); held=CaptureHeld(); basis="callback"; lastSampleEnd = nil; ear = Ear(once: !keep, quick: quickEndpoint && keep,shortLab:shortLab); ear.boundedLab = shortLab && adaptiveEndpoint; currentUtterance = nil; lastUtterance = nil; conv = nil; feed = c; src = s; muted = false; return true
      }
      guard installed else { await r.cancel(); return } // 等权限框的时候人可能已经取消了
      if s is DeviceSource {
        s.changed = { [weak self] in self?.deviceChanged(g) }
      } else {
        s.changed = { [weak self,weak s] in DispatchQueue.main.async {
          guard let self, let s else {return}
          if s.running { self.changed() } else { self.drain(g) }
        } }
      }
      Task.detached { await self.work(r, stream, g) }
      if let mic = s as? MicSource {
        try mic.startTimed { [weak self] b, time in
          self?.take(b,g,time:time,nowMS:mono(),ticks:mach_absolute_time())
        }
      } else { try s.start { [weak self] b in self?.take(b, g) } }
      if !live(g) { s.stop(); return }
      changed()
    } catch { shut(g, error: (error as? Fail)?.msg ?? "语音出错：\(error.localizedDescription)") }
  }
  private func take(_ b: AVAudioPCMBuffer, _ g: Int, time:AVAudioTime?=nil, nowMS:Double=mono(),ticks:UInt64=mach_absolute_time()) {
    var now: Bool?, tooLong = false; let done: Bool = lock.withLock {
      guard g == gen, let feed else { return false }
      if conv?.inputFormat != b.format {
        conv = AVAudioConverter(from:b.format,to:pcm16k); held=CaptureHeld(); deviceClock=CaptureClock()
      }
      guard let conv else { return false }
      if let t = currentUtterance { route.alive(t) }
      let n=Int(b.frameLength), rate=b.format.sampleRate
      let mark=deviceClock.take(time,frames:n,rate:rate,now:nowMS,ticks:ticks)
      let raw = time == nil ? mono16k(b,conv) : stream16k(b,conv)
      let lag=held.take(frames:n,rate:rate,out:raw.count)
      let sampleEnd=mark.flatMap { m in lag.map { m.end-$0 } }
      basis = sampleEnd == nil ? "callback" : (mark?.source == .host ? "host" : "counted")
      lastSampleEnd = sampleEnd
      let pcm = clean(raw)
      if !pcm.isEmpty { pcmObserver?(pcm,sampleEnd ?? nowMS) }
      var fin = false, full = false
      // 一次至多生成一个结束事件。扣除块内还没喂入的帧以及 Ear 的尾数。
      for start in stride(from:0,to:pcm.count,by:320) {
        let limit=min(start+320,pcm.count)
        let tail=Double(pcm.count-limit)/16
        for e in ear.take(Array(pcm[start..<limit]), trailingSamples: pcm.count-limit) {
          feed.yield(packet(e,sampleEnd:sampleEnd.map{$0-tail},missing:sampleEnd == nil ? tail : 0))
          switch e { case .begin: now=true; case .end,.silent: now=false; fin = !keep && ear.over; case .full: now=false; fin=true; full=true; default: break }
        }
      }
      tooLong = full; return fin }
    if let now { talking(now) } // 出了锁再叫
    if tooLong { DispatchQueue.main.async { self.shut(g, error: "一口气说得太久，后面没再听，先停在这里。请分几次说。") } } // 这句一直没算说完，手一直停着；关麦时按没听完处理，任务暂停
    else if done { DispatchQueue.main.async { self.drain(g) } } // 一次性说话：听完马上真的停止采集，不等识别出结果
  }
  private func work(_ first: Transcriber, _ events: AsyncStream<Packet>, _ g: Int) async {
    var r: Transcriber? = first, born = Date(), skip = false
    do {
      var turn: VoiceRoute.Ticket?
      for await (e, stamp) in events { guard live(g) else { break }
        switch e {
        case .begin(let s):
          if r == nil || Date().timeIntervalSince(born) > 60 { await r?.cancel(); r = try await transcriber(lang) { _ in }; born = Date() } // 备好太久的换一个，免得系统已经收走
          guard let stamp else { continue }; turn = stamp
          r!.got = { [weak self] t in self?.check(stamp, t) }; skip = false
          r!.feed([Float](repeating: 0, count: 8000) + s) // 前面垫半秒安静：单独一个“停”太短，不垫会什么都认不出来
        case .audio(let s): if !skip { r?.feed(s) }
        case .pause: if busy(), let r, let turn { let (t, alts) = await r.settle(); skip = true; check(turn, t, alternatives: alts) } // 任务在跑：一停顿就先定稿，“停”不用等整句说完
        case .back(let s): if skip { skip = false; r?.feed(s) }
        case .end: guard let x = r, let ticket = turn else { break }; let t = try await x.close(); r = nil; turn = nil; check(ticket, t, final: true)
          if keep && live(g) { r = try await transcriber(lang) { _ in }; born = Date() }
        case .silent: if let stamp { check(stamp, "", final: true) }
        case .full: break } }
      await r?.cancel(); if live(g) { if let turn { route.lose(turn) }; ended() }
    } catch { shut(g, error: (error as? Fail)?.msg ?? "语音出错：\(error.localizedDescription)"); await r?.cancel() }
  }
  // 关麦已在同一把路由锁下作废旧票，识别线程不用再等收音处理下一块。
  private func check(_ ticket: VoiceRoute.Ticket, _ text: String, alternatives: [String]? = nil, final: Bool = false) {
    if !text.isEmpty { ticket.clock.text(final) }
    let active = busy()
    route.receive(ticket, text, busy: active, settled: alternatives != nil, alternatives: alternatives ?? [], final: final)
    if !final && adaptiveEndpoint {
      lock.withLock {
        guard currentUtterance === ticket, quickEndpoint && keep else {return}
        ear.hint(text, lab:shortLab, at:mono(), interrupting:active)
      }
    }
  }
}

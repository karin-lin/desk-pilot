// 说话：全在本机合成，不联网、不下载音色。
// 先把整句合成进内存再自己放，不用系统的 speak()：停声只是停自己的播放器，说停就停；
// 手里还留着一份“正在放什么”的原样，麦克风里混进来的自己的声音才减得掉。
// 四层：念什么 Phrases → 用哪个音色 Voices → 别把自己当成他 Echo → 串起来和打断 Speak。
import Accelerate
import AVFoundation

extension Store { static var speak: Bool { get { d.object(forKey: "speak") as? Bool ?? true } set { d.set(newValue, forKey: "speak") } } } // 连续对话时用说的回，默认开

enum Phrases {
  enum Kind { case ack, ask, done(Bool) }
  private static func by(_ l: String, _ zh: String, _ ja: String, _ en: String) -> String { l.hasPrefix("ja") ? ja : l.hasPrefix("en") ? en : zh }
  // 要念的那一句。确认只念第一行，在哪个窗口、有什么后果小窗里写着；结尾提醒去点，因为嘴上说“可以”不算数
  static func make(_ k: Kind, _ s: String, _ lang: String) -> String {
    switch k {
    case .ack: return by(lang, "好，我来。", "はい、やります。", "On it.")
    case .ask: let q = clean(s, lang); return (q.isEmpty ? "有一步要你确认" : q.trimmingCharacters(in: CharacterSet(charactersIn: "。，,.？? "))) + "，请在小窗里点一下。" // 问题是程序自己写的，一律中文
    case .done(let ok): let t = clean(s, lang); return !t.isEmpty ? t : ok ? by(lang, "做完了。", "終わりました。", "Done.") : by(lang, "没做成，原因在小窗里。", "できませんでした。小窓を見てください。", "It didn't work. See the panel.") } }

  // 这句话该用哪种语言的音色：看字，不只看设置。程序自己写的提示是中文，交给日语音色会念成乱码
  static func tongue(_ s: String, _ lang: String) -> String {
    let u = s.unicodeScalars; if u.contains(where: { (0x3041...0x30FA).contains($0.value) }) { return "ja-JP" }
    if u.contains(where: { (0x4E00...0x9FFF).contains($0.value) }) { return lang.hasPrefix("ja") && !s.contains(where: { "的吗我你没这还请做".contains($0) }) ? "ja-JP" : "zh-CN" }
    return s.split(separator: " ").count > 1 ? "en-US" : lang }

  private static let secret = "密码|密碼|口令|验证码|驗證碼|校验码|动态码|取件码|密钥|密鑰|私钥|助记词|パスワード|暗証番号|認証コード|確認コード|passcode|password|passwd|\\bpwd\\b|\\bpin\\b|\\botp\\b|\\bcvv\\b|(?:verification|security|login|one-time) code|api ?key|access ?key|\\btoken\\b|\\bsecret\\b"
  private static let stop = "\\s，。、；！？!?;）)」』】”\"'’<>"
  private static let web = "\\s，。、；！？）)」』】”\"<>" // 网址里可以有问号，单独一套结尾
  private static func swap(_ s: String, _ p: String, _ r: String) -> String { s.replacingOccurrences(of: "(?i)" + p, with: r, options: .regularExpression) }
  // 只留耳朵听得懂、旁人听见也没关系的：密码和验证码、网址、路径、长号码都不念，太长的只念开头
  static func clean(_ raw: String, _ lang: String = "zh-CN", max: Double = 40) -> String {
    var s = String(String.UnicodeScalarView(raw.unicodeScalars.compactMap { c in // 全角数字字母先变半角，看不见的字符去掉，免得躲过下面的规则
      if (0xFF10...0xFF19).contains(c.value) || (0xFF21...0xFF3A).contains(c.value) || (0xFF41...0xFF5A).contains(c.value) { return Unicode.Scalar(c.value - 0xFEE0) }
      if c == "\n" || c == "\t" { return c }; return [.format, .control, .privateUse].contains(c.properties.generalCategory) || c.properties.isEmojiPresentation || c.value == 0xFE0F ? nil : c }))
    let l = tongue(s, lang); s = swap(s, "```[\\s\\S]*?(```|$)", "")
    if s.range(of: "(?i)" + secret, options: .regularExpression) != nil {
      // “密码是…”后面整句都不念，值可能是中文、可能带空格；“482913 是你的验证码”这种就把带数字的一串去掉
      s = swap(s, "(\(secret))[^。！？!?\\n]{0,8}?(?:是|为|為|：|:|=|＝|は|\\bis\\b|「|“|\"|\\s(?=[!-~]{3}))[^。！？!?\\n]*", by(l, "$1这部分我不念，看小窗", "$1の部分は読みません。小窓を見てください", "$1: not read out, see the panel"))
      s = swap(s, "(?:\\d[ -]?){3,}|[零〇一二三四五六七八九]{4,}|[!-~]*\\d[!-~]{2,}", "") }
    s = swap(s, "\\b(?:sk|pk|rk|ghp|gho|xox[a-z]|AKIA|AIza|eyJ)[A-Za-z0-9_.\\-]{8,}|\\b(?=[\\w\\-]*\\d)(?=[\\w\\-]*[a-z])[a-z0-9_\\-]{12,}", by(l, "一串代码", "コード", "a code"))
    s = swap(s, "[a-z0-9._%+\\-]+@[a-z0-9\\-]+(?:\\.[a-z0-9\\-]+)+", by(l, "邮箱地址", "メールアドレス", "an email address"))
    s = swap(s, "(?:file://|~|(?<![\\w:/]))/(?:[^/，。、；！？」』”\"'）)\\n]{1,60}/)+[^\(stop)]*|~/[^\(stop)]+|\\b[a-z]:\\\\[^\(stop)]+", by(l, "那个文件", "そのファイル", "the file"))
    s = swap(s, "(?:https?|ftp)://[^\(web)]+|\\bwww\\.[^\(web)]+|\\b(?:[a-z0-9\\-]+\\.)+(?:com|net|org|jp|cn|io|dev|ai|app|co|me|tv|gov|edu|xyz)\\b(?:[/?][^\(web)]*)?", by(l, "那个网页", "そのページ", "the page"))
    s = swap(s, "\\b\\d{10,}\\b|\\b\\d{4}[ -]\\d{4}[ -]\\d{4}(?:[ -]\\d{1,7})?\\b|\\+?\\b\\d{2,4}-\\d{3,4}-\\d{4}\\b", by(l, "一串号码", "番号", "a number"))
    s = swap(s, "(?m)^\\s*(?:[-*+•#>]+|\\d+[.)])\\s+|[*_`#|~^\\\\]+", ""); s = swap(s, "\\s*[>＞→]\\s*", "，")
    s = s.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.first { $0.contains(where: { $0.isLetter || $0.isNumber }) } ?? "" // 只念第一段
    s = swap(s, "\\s{2,}", " "); if s.isEmpty { return "" }
    func long(_ x: Substring) -> Double { x.unicodeScalars.reduce(0) { $0 + ($1.value > 0x2E80 ? 1 : 0.35) } } // 一个汉字大约顶三个字母的时间
    var out = Substring(), rest = s[...]
    while !rest.isEmpty { let end = rest.range(of: "[。！？!?]+|\\.(?=\\s|$)", options: .regularExpression)?.upperBound ?? rest.endIndex, one = rest[..<end]
      if long(out) + long(one) > max { break }; out = s[..<end]; rest = rest[end...] }
    if out.isEmpty { var n = 0.0, last = s.startIndex, at = s.startIndex // 头一句就太长：在逗号处断开
      while at < s.endIndex, n <= max { n += long(s[at...at]); at = s.index(after: at); if "，,、；;：:".contains(s[s.index(before: at)]) { last = s.index(before: at) } }
      out = s[..<(last > s.startIndex ? last : at)]; return out + by(l, "，其余在小窗里。", "。続きは小窓にあります。", "... the rest is in the panel.") }
    return out.trimmingCharacters(in: .whitespaces) }
}

enum Voices {
  struct One { let id: String, lang: String, quality: Int; var toy = false }
  // 同一地区里音质最好的；音质一样就用系统给这个语言定的那个。粤语不能拿来念普通话。一个都没有就返回空，不出声
  static func best(_ lang: String, _ all: [One], usual: String? = nil) -> String? {
    func score(_ v: One) -> Int { (v.lang == lang ? 1000 : 0) + v.quality * 100 + (v.id == usual ? 20 : 0) + (v.id.contains("eloquence") ? 0 : 10) }
    return all.filter { $0.lang.prefix(2) == lang.prefix(2) && $0.lang != "zh-HK" && !$0.toy }.max { score($0) < score($1) }?.id }
  // speechVoices 只列已经装好的，不会去下载
  static func find(_ lang: String) -> AVSpeechSynthesisVoice? {
    let all = AVSpeechSynthesisVoice.speechVoices().map { One(id: $0.identifier, lang: $0.language, quality: $0.quality.rawValue, toy: !$0.voiceTraits.isDisjoint(with: [.isNoveltyVoice, .isPersonalVoice])) }
    return best(lang, all, usual: AVSpeechSynthesisVoice(language: lang)?.identifier).flatMap { AVSpeechSynthesisVoice(identifier: $0) } }
}

// 从麦克风里认出并减掉自己的声音。放的是什么、放到哪都知道，所以：先对时（互相关找出晚了多少），
// 再算喇叭到麦克风这段路怎么改变声音（最小二乘），减掉预测的那份。减完还剩很多，就是有别人在说话，放行；
// 剩得不多就只有自己，换成同样大小的底噪，后面的 Ear 就不会以为有人开口。
final class Echo {
  private static let taps = 1280, search = 16000 // 80 毫秒的回响；最多晚一秒（蓝牙耳机、外接音箱）
  private let lock = NSLock(); private var ref: [Float] = [], n = 0, lag: Int?, held: [Float] = [], from = 0
  private var w = [Float](repeating: 0, count: Echo.taps), past: [Float] = [], bg: Float = 0.002, seed: UInt32 = 7, tail: Float = 0
  private(set) var peak: Float = 0 // 最近一次对时有多像，自检和排查用

  func play(_ s: [Float]) { lock.withLock { ref = s; n = 0; lag = nil; held = []; past = []; tail = 0; vDSP.fill(&w, with: 0) } }
  func cut(_ at: Int) { lock.withLock { if at < ref.count { ref.removeLast(ref.count - Swift.max(0, at)) } } } // 放到这里被停了，后面的没放出来，不能再减
  // 每来一段麦克风的声音过一遍。没在放的时候原样还回去
  func clean(_ x: [Float]) -> [Float] { lock.withLock {
    guard !ref.isEmpty, !x.isEmpty else { return calm(x) }
    n += x.count; if n > ref.count + Self.search + Self.taps || lag.map({ n - x.count > ref.count + $0 + Self.taps }) == true { let h = held; ref = []; held = []; return h + calm(x) }
    if let g = lag { return strip(x, n - x.count - g) }
    // 还没对上时间：安静就放行，有声音先扣下五分之一秒，看清是谁再说
    if held.isEmpty { if level(x) < Swift.max(0.005, bg * 2) { return x }; from = n - x.count }
    held += x; if held.count < 3200 { return [] }
    let h = held; held = []; guard let g = align(h, from) else { return h } // 对不上：不是自己，原样放行
    lag = g; return strip(h, from - g) } }

  private func level(_ x: [Float]) -> Float { x.isEmpty ? 0 : vDSP.rootMeanSquare(x) }
  private func calm(_ x: [Float]) -> [Float] { let l = level(x); if !x.isEmpty { bg = l < bg ? Swift.max(l, 0.0002) : Swift.min(bg * 1.02, 0.02) }; return x }
  private func part(_ at: Int, _ c: Int) -> [Float] { let a = Swift.min(Swift.max(at, 0), ref.count), b = Swift.min(Swift.max(at + c, a), ref.count); return [Float](repeating: 0, count: Swift.min(c, a - at)) + ref[a..<b] + [Float](repeating: 0, count: Swift.max(0, c - Swift.min(c, a - at) - (b - a))) }
  private static func sharp(_ x: [Float]) -> [Float] { guard x.count > 1 else { return x }; return x[..<1] + vDSP.add(multiplication: (x[..<(x.count - 1)], -0.95), x[1...]) } // 压低低频，不然同样音高的两个人也会显得很像

  // 晚了多少：拿扣下的这一段去整句里滑着比，最像的位置就是
  private func align(_ h: [Float], _ at: Int) -> Int? {
    let x = Self.sharp(h), m = x.count, a = Self.sharp(part(at - Self.search, Self.search + m)), k = Self.search + 1; var c = [Float](repeating: 0, count: k)
    vDSP_conv(a, 1, x, 1, &c, 1, vDSP_Length(k), vDSP_Length(m))
    var e = vDSP.sumOfSquares(a[0..<m]), best: Float = 0, w = 0; let ex = vDSP.sumOfSquares(x)
    a.withUnsafeBufferPointer { a in for i in 0..<k { let v = c[i] / (Swift.max(e, 1e-4) * ex + 1e-9).squareRoot(); if v > best { best = v; w = i }; if i + m < a.count { e += a[i + m] * a[i + m] - a[i] * a[i] } } }
    peak = best; return best > 0.4 ? Self.search - w - 48 : nil } // 往前留 3 毫秒，免得把最早到的那一下切掉
  // 减掉自己。每次都拿最近 0.6 秒重新拟合，路径变了（挪了电脑、调了音量）跟得上
  private func strip(_ x: [Float], _ at: Int) -> [Float] {
    past += x; if past.count > 9600 { past.removeFirst(past.count - 9600) }
    let m = x.count, h = past.count, a = part(at + m - h - Self.taps + 1, h + Self.taps - 1), y = fit(a); var o = Array(vDSP.subtract(past, y)[(h - m)...]); let y1 = Array(y[(h - m)...])
    for i in stride(from: 0, to: m, by: 320) { let j = Swift.min(i + 320, m), left = vDSP.sumOfSquares(o[i..<j]), all = vDSP.sumOfSquares(x[i..<j])
      tail = Swift.max(tail * 0.8, vDSP.sumOfSquares(y1[i..<j])) // 自己的声音停下以后屋里还会响一小会儿，这段也算自己的
      if left < 0.2 * all || left < 0.12 * tail { for k in i..<j { seed = seed &* 1664525 &+ 1013904223; o[k] = (Float(seed >> 8) / Float(1 << 23) - 1) * bg * 1.7 } } }
    return o }
  // 最小二乘，用共轭梯度解：从上次的结果接着走几步就够。返回预测的自己的声音
  private func fit(_ a: [Float]) -> [Float] {
    let t = Self.taps, h = past.count, soft = vDSP.sumOfSquares(a) * 0.001 + 1e-6
    func go(_ v: [Float]) -> [Float] { var y = [Float](repeating: 0, count: h); v.withUnsafeBufferPointer { vDSP_conv(a, 1, $0.baseAddress! + t - 1, -1, &y, 1, vDSP_Length(h), vDSP_Length(t)) }; return y }
    func back(_ e: [Float]) -> [Float] { var c = [Float](repeating: 0, count: t); vDSP_conv(a, 1, e, 1, &c, 1, vDSP_Length(t), vDSP_Length(h)); return vDSP.add(multiplication: (w, -soft), c.reversed()) }
    var y = go(w), g = back(vDSP.subtract(past, y)), d = g, gg = vDSP.sumOfSquares(g)
    for _ in 0..<8 where gg > 1e-9 { let q = go(d), k = gg / (vDSP.sumOfSquares(q) + soft * vDSP.sumOfSquares(d) + 1e-12)
      w = vDSP.add(multiplication: (d, k), w); y = vDSP.add(multiplication: (q, k), y); g = back(vDSP.subtract(past, y)); let n = vDSP.sumOfSquares(g); d = vDSP.add(multiplication: (d, n / gg), g); gg = n }
    return y }
}

final class Speak {
  let echo = Echo(); var told: (String) -> Void = { _ in } // 每念一句告诉一声，测试遥控用
  // 自检换成离线引擎，既不出声也能量出停得多快
  var make: () throws -> (AVAudioEngine, AVAudioPlayerNode) = {
    #if TESTING
    throw Fail("测试版不出声")
    #else
    let e = AVAudioEngine(), p = AVAudioPlayerNode(); e.attach(p); return (e, p)
    #endif
  }
  private let synth = AVSpeechSynthesizer(), lock = NSLock(); private var gen = 0, on: (AVAudioEngine, AVAudioPlayerNode)?, human = false, later: (String, Double)?, last = "", until = 0.0, known: [String: AVSpeechSynthesisVoice] = [:]
  var playing: Bool { lock.withLock { on != nil } }

  // 头一次合成要将近一秒，开始对话时先空跑一次，第一句才跟得上
  private func voice(_ l: String) -> AVSpeechSynthesisVoice? { if known[l] == nil { known[l] = Voices.find(l) }; return known[l] } // 查一次要 80 毫秒，记住；每次开始对话重查，新装的音色才用得上
  func warm(_ lang: String) { onMain { self.known = [:]; if let v = self.voice(lang) { self.render(Phrases.make(.ack, "", lang), v) { _ in } } } }
  func say(_ k: Phrases.Kind, _ s: String = "", lang: String = Store.lang) { speak(Phrases.make(k, s, lang), lang) }
  private func speak(_ t: String, _ lang: String) {
    cut(); let g: Int? = lock.withLock { if human { later = (t, mono()); return nil }; return gen } // 他正说着就别插嘴，等他说完
    guard let g, !t.isEmpty else { return }
    onMain { guard let v = self.voice(Phrases.tongue(t, lang)) else { return }; self.render(t, v) { self.play($0, t, g) } } }

  // 他开口、说完。在采集线程上直接叫，不排队
  func human(_ now: Bool) {
    if now { cut() }; lock.withLock { human = now }; guard !now else { return }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { let t: String? = self.lock.withLock { guard !self.human, let (t, at) = self.later else { return nil }; self.later = nil; return mono() - at < 8000 ? t : nil }; if let t { self.speak(t, Store.lang) } } }
  // 停、静音、收起、锁屏、睡眠：立刻没声，等着要念的也不念了
  func hush() { cut(); lock.withLock { human = false } }
  private func cut() {
    let x: (AVAudioEngine, AVAudioPlayerNode)? = lock.withLock { gen += 1; later = nil; until = Swift.min(until, mono()); let o = on; on = nil; return o }; guard let (e, p) = x else { return }
    let at = p.lastRenderTime.flatMap { $0.isSampleTimeValid ? p.playerTime(forNodeTime: $0) : nil } /* 刚叫它放、还没真的放时时间是无效的，拿去换算会让程序崩掉 */.map { Double($0.sampleTime) / $0.sampleRate } ?? 0
    p.stop(); echo.cut(Int(at * 16000)); DispatchQueue.global().async { e.stop() } } // 关设备慢，放到后面

  // 认出来的这句是不是自己刚念的。减声没减干净时的第二道。只有几个字时必须是开头，免得他重复一个词也被当成回声
  func mine(_ t: String) -> Bool {
    let (l, u) = lock.withLock { (Words.core(last), until) }, c = Words.core(t); guard !c.isEmpty, !l.isEmpty, mono() < u + 4000, !Words.isStop(t, settled: true) else { return false } // 喊停永远不算回声：宁可多停一次
    if l.hasPrefix(c) || (c.count >= 4 && l.contains(c)) { return true }; guard c.count >= 6 else { return false }
    let a = Array(c), have = Set(zip(l, l.dropFirst()).map { "\($0)\($1)" }), hit = zip(a, a.dropFirst()).filter { have.contains("\($0)\($1)") }.count; return Double(hit) > 0.7 * Double(a.count - 1) }

  // 合成进内存。收尾的空块会来两次，只认第一次
  func render(_ t: String, _ v: AVSpeechSynthesisVoice, _ done: @escaping (AVAudioPCMBuffer) -> Void) {
    let u = AVSpeechUtterance(string: t); u.voice = v; u.prefersAssistiveTechnologySettings = false; var all: [Float] = [], over = false
    synth.write(u) { b in guard !over, let b = b as? AVAudioPCMBuffer else { return }
      if b.frameLength > 0 { if let c = b.floatChannelData { all += UnsafeBufferPointer(start: c[0], count: Int(b.frameLength)) }; return }
      over = true; guard !all.isEmpty, let f = AVAudioFormat(standardFormatWithSampleRate: b.format.sampleRate, channels: 1), let o = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(all.count)) else { return }
      o.frameLength = o.frameCapacity; o.floatChannelData![0].update(from: all, count: all.count); done(o) } }
  private func play(_ b: AVAudioPCMBuffer, _ t: String, _ g: Int) {
    guard lock.withLock({ g == gen }) else { return }; told(t)
    guard let c = AVAudioConverter(from: b.format, to: pcm16k), let (e, p) = try? make() else { return }
    let s = mono16k(b, c, last: true); e.connect(p, to: e.mainMixerNode, format: b.format); do { try e.start() } catch { return }
    p.scheduleBuffer(b, completionHandler: nil); DispatchQueue.main.asyncAfter(deadline: .now() + Double(s.count) / 16000 + 1) { [weak self] in self?.done(g) } // 按时长收尾，不等播放器回话：换耳机时引擎会自己停，那个回话就不来了
    let go: Bool = lock.withLock { guard g == gen, !human else { return false }; on = (e, p); last = t; until = mono() + Double(s.count) / 16; echo.play(s); p.play(); return true }
    if !go { e.stop() } }
  private func done(_ g: Int) { let e: AVAudioEngine? = lock.withLock { guard g == gen else { return nil }; let o = on?.0; on = nil; return o }; e?.stop() }
}

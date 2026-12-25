// 自检：说话。不出声、不开麦克风：合成写进内存，播放走离线引擎，房间的回声是算出来的，所以只算模拟。
import Accelerate
import AVFoundation

extension SelfTest {
  private static func spin(_ s: Double = 6, _ c: () -> Bool) -> Bool { let e = Date().addingTimeInterval(s); while !c(), Date() < e { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.005)) }; return c() }

  static func speak(_ t: (String, Bool) -> Void) {
    // 念什么
    for (a, b) in [("算好了，结果是 1,024。", "算好了，结果是 1,024。"), ("已打开 https://example.com/a?b=1，标题是周报。", "已打开 那个网页，标题是周报。"), ("去 docs.example.com/x 看", "去 那个网页 看"), ("存到了 /Users/someone/My Files/a.txt。", "存到了 那个文件。"), ("存到 ~/Desktop/a.txt 了", "存到 那个文件 了"),
      ("你的验证码是 482913。已经复制。", "你的验证码这部分我不念，看小窗。已经复制。"), ("验证码是四八二九一三", "验证码这部分我不念，看小窗"), ("密码：香蕉苹果", "密码这部分我不念，看小窗"), ("４８２９１３ 是你的验证码", "是你的验证码"), ("密码框我不碰", "密码框我不碰"),
      ("钥匙 sk-abcdEFGH12345678 已填", "钥匙 一串代码 已填"), ("打 090-1234-5678 就行", "打 一串号码 就行"), ("卡号 4111 1111 1111 1111", "卡号 一串号码"), ("发给 a.b@example.com 了", "发给 邮箱地址 了"), ("日期是 2026-12-22 11:43", "日期是 2026-12-22 11:43"),
      ("**好了**：\n- 第一条\n- 第二条", "好了："), ("```json\n{}\n```", ""), ("🎉做完了", "做完了"), ("菜单 文件 > 导出", "菜单 文件，导出")] { let r = Phrases.clean(a); t("clean \(a) got \(r)", r == b) }
    for (a, no) in [("Your verification code is 482913.", "482913"), ("The password is hunter2 for now.", "hunter2"), ("password hunter2", "hunter2"), ("認証コードは 482913 です。", "482913"), ("パスワード：さくら", "さくら"), ("PIN: 0420", "0420"), ("密\u{200B}码是 abc", "abc"), ("4 8 2 9 1 3 是验证码", "4 8"), ("token = zzzz", "zzzz"), ("トークンは eyJhbGciOiJIUzI1NiJ9.abc です", "eyJ")] { let r = Phrases.clean(a, Phrases.tongue(a, "zh-CN")); t("secret \(a) got \(r)", !r.contains(no) && !r.isEmpty) }
    let long = String(repeating: "这是很长的一段说明，", count: 30), cut = Phrases.clean(long); t("long text is cut", cut.count < 60 && cut.hasSuffix("其余在小窗里。")); t("only whole sentences", Phrases.clean("第一句。" + String(repeating: "很长", count: 40) + "。") == "第一句。")
    let q = Phrases.make(.ask, "要点「发送」\n在：邮件\n窗口：机密\n这一步可能收不回来。", "ja-JP"); t("question: first line only", q == "要点「发送」，请在小窗里点一下。" && Phrases.tongue(q, "ja-JP") == "zh-CN")
    t("result never silent", ["zh-CN", "ja-JP", "en-US"].allSatisfy { l in [true, false].allSatisfy { !Phrases.make(.done($0), "```x```", l).isEmpty } } && Phrases.make(.ack, "", "zh-CN").count < 8)
    for (s, l, w) in [("終わりました。", "zh-CN", "ja-JP"), ("做完了。", "ja-JP", "zh-CN"), ("完了", "ja-JP", "ja-JP"), ("It is done.", "zh-CN", "en-US"), ("OK", "zh-CN", "zh-CN")] { t("tongue \(s)", Phrases.tongue(s, l) == w) }
    // 用谁的声音
    let v = [Voices.One(id: "com.apple.voice.compact.zh-CN.T", lang: "zh-CN", quality: 1), .init(id: "com.apple.eloquence.zh-CN.E", lang: "zh-CN", quality: 1), .init(id: "tw", lang: "zh-TW", quality: 3), .init(id: "hk", lang: "zh-HK", quality: 3), .init(id: "bells", lang: "en-US", quality: 3, toy: true)]
    t("default voice", Voices.best("zh-CN", v) == "com.apple.voice.compact.zh-CN.T"); t("enhanced beats default", Voices.best("zh-CN", v + [.init(id: "e", lang: "zh-CN", quality: 2)]) == "e"); t("premium beats enhanced", Voices.best("zh-CN", v + [.init(id: "e", lang: "zh-CN", quality: 2), .init(id: "p", lang: "zh-CN", quality: 3)]) == "p")
    t("same language, other region", Voices.best("zh-CN", [v[2], v[3]]) == "tw"); t("no Cantonese, no toys, no voice", Voices.best("zh-CN", [v[3]]) == nil && Voices.best("en-US", v) == nil && Voices.best("ja-JP", v) == nil)

    // 从合成到播放到停，全走真代码，只有喇叭和麦克风是假的
    guard Voices.find("zh-CN") != nil else { skip("后半段，从合成到播放到停（没有中文音色）"); return }
    let s = Speak(); var e: AVAudioEngine?, said: [String] = []; s.told = { said.append($0) }
    s.make = { let x = AVAudioEngine(), p = AVAudioPlayerNode(); try x.enableManualRenderingMode(.offline, format: pcm16k, maximumFrameCount: 4096); x.attach(p); e = x; return (x, p) }
    func pull(_ n: Int = 320) -> [Float] { guard s.playing, let x = e, let o = AVAudioPCMBuffer(pcmFormat: x.manualRenderingFormat, frameCapacity: 4096), (try? x.renderOffline(AVAudioFrameCount(n), to: o)) == .success else { return [Float](repeating: 0, count: n) }; return Array(UnsafeBufferPointer(start: o.floatChannelData![0], count: n)) }
    var rnd: UInt32 = 5; func hiss(_ a: Float) -> Float { rnd = rnd &* 1664525 &+ 1013904223; return (Float(rnd >> 8) / Float(1 << 23) - 1) * a }
    let hall: [Float] = (0..<3200).map { $0 == 0 ? 1 : hiss(0.05) * exp(-Float($0) / 700) } // 直达声加 0.3 秒的混响
    // 他：另一个音色说的话，从第一个听得见的字算起，音量和回声差不多
    var him: [Float] = []; if let v = Voices.find("zh-TW") ?? Voices.find("zh-CN") { s.render("不对，改成红色的那个", v) { b in him = mono16k(b, AVAudioConverter(from: b.format, to: pcm16k)!, last: true) }; _ = spin { !him.isEmpty } }
    let k = 0.035 / Swift.max(vDSP.rootMeanSquare(him), 1e-6); him = vDSP.multiply(k, him); him.removeFirst(him.firstIndex { abs($0) > 0.02 } ?? 0)
    // 放一句，0.15 秒后从麦克风听回来。at：他在第几毫秒开口。返回（认出有人开口，喇叭没声，都是毫秒）
    func scene(_ text: String, at: Int?, clean: Bool = true) -> (Int?, Int?) {
      s.hush(); said = []; s.say(.done(true), text, lang: "zh-CN"); guard spin(6, { s.playing }) else { t("speaks \(at ?? 0) \(clean) \(text)", false); return (nil, nil) }
      var out = [Float](repeating: 0, count: hall.count + 2400), ear = Ear(), hit: Int?, quiet: Int?; _ = ear.take((0..<16000).map { _ in hiss(0.002) })
      for k in 0..<60 { var o: [Float] = []; for _ in 0..<5 { o += pull() }; if hit != nil, quiet == nil, vDSP.rootMeanSquare(o) < 1e-5 { quiet = k * 100 }; let b = out.count; out += o; var mic = [Float](repeating: 0, count: 1600)
        hall.withUnsafeBufferPointer { h in vDSP_conv(Array(out[(b - 2400 - hall.count + 1)..<(b - 2400 + 1600)]), 1, h.baseAddress! + hall.count - 1, -1, &mic, 1, 1600, vDSP_Length(hall.count)) }
        for i in 0..<1600 { mic[i] = tanh(mic[i] * 0.4) + hiss(0.002); if let at { let j = k * 1600 + i - at * 16; if him.indices.contains(j) { mic[i] += him[j] } } }
        for x in ear.take(clean ? s.echo.clean(mic) : mic) { if case .begin = x, hit == nil { hit = (k + 1) * 100; s.human(true) } }; if hit != nil, quiet != nil { break } }
      return (hit, quiet) }
    let line = "算好了，一共是一千零二十四块，比上个月多了三百。"
    t("without cancelling it would interrupt itself", scene(line, at: nil, clean: false).0 != nil); let own = scene(line, at: nil); t("does not interrupt itself \(own)", own.0 == nil && said == [line])
    let r = scene(line, at: 1500); t("he speaks, it stops \(r)", (r.0 ?? 0) > 1500 && (r.0 ?? 9999) <= 1800 && r.1 == r.0)
    t("no talking over him", { s.say(.ack, lang: "zh-CN"); return !spin(0.3) { s.playing } }()); s.human(false); t("waits for him to finish", spin(3) { s.playing } && said.last == "好，我来。")
    let m = mono(); s.hush(); t("hush is instant", mono() - m < 50 && !s.playing && vDSP.rootMeanSquare(pull(1600)) == 0)
    s.say(.ack, lang: "zh-CN"); t("lets go of the speaker when done", spin { s.playing } && spin(4) { !s.playing })
    s.say(.done(true), line, lang: "zh-CN"); s.hush(); t("hush also cancels what is about to be said", !spin(0.4) { s.playing })
    s.say(.done(true), line, lang: "zh-CN"); _ = spin { s.playing }
    t("own words", s.mine("算好了") && s.mine("一千零二十四块") && s.mine("算好了一共是一千零二十是块比上个月多了三百")); t("his words", !s.mine("改成红色的那个") && !s.mine("三百") && !s.mine("停") && !s.mine("")); s.hush()
  }
}

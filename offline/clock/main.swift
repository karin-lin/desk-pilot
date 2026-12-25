// 全用编出来的时间戳，不开任何设备
import AVFoundation
var bad = 0, n = 0
func t(_ s: String, _ ok: Bool, _ more: String = "") { n += 1; if !ok { bad += 1 }; print((ok ? "过   " : "没过 ") + s + (more.isEmpty ? "" : "：" + more)) }
func near(_ a: Double?, _ b: Double, _ e: Double = 0.01) -> Bool { a.map { abs($0 - b) <= e } ?? false }
func raw() -> Double { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1e6 }
func tk(_ ms: Double) -> UInt64 { UInt64((ms / CaptureStamp.tick).rounded()) }
let T: UInt64 = tk(9_000_000), N = 77_000_000.0 // 假的现在：两只钟读数差很多，像睡过很久的电脑
func host(_ agoMS: Double) -> AVAudioTime { AVAudioTime(hostTime: T - tk(agoMS)) }
func end(_ a: AVAudioTime?, _ f: Int = 4800, _ r: Double = 48000, now: Double = N) -> Double? { CaptureStamp.end(a, frames: f, rate: r, now: now, ticks: T) }

t("起点 130 毫秒前、一块 100 毫秒：末端是 30 毫秒前", near(end(host(130)), N - 30))
for (f, r) in [(800, 8000.0), (1600, 16000), (2400, 24000), (4410, 44100), (4800, 48000), (9600, 96000)] { t("\(Int(r)) Hz", near(end(host(140), f, r), N - 40)) }
t("没有时间戳", end(nil) == nil)
t("只有样本号", end(AVAudioTime(sampleTime: 480_000, atRate: 48000)) == nil)
t("hostTime 是 0", end(AVAudioTime(hostTime: 0)) == nil)
t("帧数 0、负数", end(host(130), 0) == nil && end(host(130), -5) == nil)
t("采样率 0、负、非数、无穷、离谱", [0, -48000, .nan, .infinity, 10, 2e6].allSatisfy { end(host(130), 4800, $0) == nil })
t("现在是非数", end(host(130), now: .nan) == nil)
t("一块长得离谱", end(host(3000), 96_000) == nil)
t("末端在将来 1 毫秒：算抖动，收到现在", near(end(host(99)), N, 1e-9))
t("末端在将来 50 毫秒：不信", end(host(50)) == nil)
t("时间戳其实是回调时刻：不信", end(host(0)) == nil)
t("6 秒前的：不信", end(host(6100)) == nil)
t("4 秒前的：卡住过，仍然信", near(end(host(4100)), N - 4000))
t("计数绕回去", near(CaptureStamp.end(AVAudioTime(hostTime: UInt64.max - tk(100)), frames: 4800, rate: 48000, now: N, ticks: tk(30)), N - 30))
t("块里靠前的样本", near(CaptureStamp.inside(N, after: 800, rate: 16000), N - 50) && CaptureStamp.inside(N, after: -1, rate: 16000) == nil && CaptureStamp.inside(N, after: 1, rate: 0) == nil)
do { let h = mach_absolute_time() - tk(250), e = CaptureStamp.end(AVAudioTime(hostTime: h), frames: 4800, rate: 48000, now: raw()), now = raw()
  t("真的两只钟，默认参数", near(e, now - 150, 1), String(format: "差 %.4f 毫秒", (e ?? 0) - (now - 150)))
  print(String(format: "     直接拿 hostTime 换算成毫秒去和 mono() 比，这台机器会差 %.1f 小时", (now - AVAudioTime.seconds(forHostTime: h) * 1000) / 3.6e6)) }

// 连续录音
struct Rng: RandomNumberGenerator { var s: UInt64; mutating func next() -> UInt64 { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return s } }
func stamp(_ k: Int, host h: Bool = true, sample s: Bool = true, r: Double = 48000, slip: Double = 0) -> AVAudioTime {
  let H = T + tk(Double(k) * 100 + slip), S = AVAudioFramePosition(k * 4800)
  return h && s ? AVAudioTime(hostTime: H, sampleTime: S, atRate: r) : h ? AVAudioTime(hostTime: H) : AVAudioTime(sampleTime: S, atRate: r) }
func truth(_ k: Int) -> Double { N + Double(k + 1) * 100 }
func go(_ c: inout CaptureClock, _ k: Int, _ a: AVAudioTime?, late: Double = 12, sleep: Double = 0, r: Double = 48000) -> CaptureClock.Mark? {
  let up = Double(k + 1) * 100 + late; return c.take(a, frames: 4800, rate: r, now: N + up + sleep, ticks: T + tk(up)) }
do { var c = CaptureClock(), g = Rng(s: 20261224), worst = 0.0, cb: [Double] = [], ok = true
  for k in 0..<600 { let late = Double.random(in: 3...85, using: &g); guard let m = go(&c, k, stamp(k), late: late), m.source == .host else { ok = false; break }; worst = max(worst, abs(m.end - truth(k))); cb.append(late) }
  t("600 块、交付晚 3 到 85 毫秒", ok && worst < 0.01, String(format: "最多差 %.5f 毫秒；用回调时刻会平均晚 %.0f、最多晚 %.0f 毫秒", worst, cb.reduce(0, +) / Double(max(1, cb.count)), cb.max() ?? 0)) }
do { var c = CaptureClock(); _ = go(&c, 0, stamp(0)); let a = go(&c, 1, stamp(1, host: false)), b = go(&c, 5, stamp(5, host: false)), d = go(&c, 6, stamp(6))
  t("缺 hostTime：按样本号往后数，标成 counted", near(a?.end, truth(1)) && a?.source == .counted)
  t("中间丢了三块也数得对", near(b?.end, truth(5)) && b?.source == .counted)
  t("hostTime 回来了就用回来的", near(d?.end, truth(6)) && d?.source == .host) }
do { var c = CaptureClock(); t("一上来就没有 hostTime：不知道", go(&c, 0, stamp(0, host: false)) == nil); _ = go(&c, 1, stamp(1))
  t("两样都没有：不知道，不猜", go(&c, 2, nil) == nil)
  t("样本号的采样率对不上：不数", go(&c, 3, stamp(3, host: false, r: 44100)) == nil)
  t("离上一块可信的太远：不数", go(&c, 60, stamp(60, host: false)) == nil) }
do { var c = CaptureClock(); _ = go(&c, 0, stamp(0)); let far = AVAudioTime(hostTime: T + tk(90_000), sampleTime: 4800, atRate: 48000), m = go(&c, 1, far)
  t("hostTime 离谱但样本号接得上：按样本号", near(m?.end, truth(1)) && m?.source == .counted) }
do { var c = CaptureClock(); _ = go(&c, 0, stamp(0)); let z = 3_600_000.0, a = go(&c, 1, stamp(1), sleep: z), b = go(&c, 2, stamp(2), sleep: z)
  t("睡了一小时：醒来第一块不知道，第二块恢复", a == nil && near(b?.end, truth(2) + z)) }
do { var c = CaptureClock(); for k in 0..<5 { _ = go(&c, k, stamp(k)) }; let a = go(&c, 5, stamp(5, slip: -200)), b = go(&c, 6, stamp(6))
  t("时刻倒退：这一块不知道，下一块恢复", a == nil && near(b?.end, truth(6))) }
do { var c = CaptureClock(); let a = go(&c, 0, stamp(0, sample: false)), b = go(&c, 1, stamp(1, host: false))
  t("上一块没有样本号：没法往后数", near(a?.end, truth(0)) && b == nil) }
do { var c = CaptureClock(), ok = true; for k in 0..<50 { let late = 12.0, m = go(&c, k, k % 3 == 0 ? nil : stamp(k), late: late); if let m, abs(m.end - (truth(k) + late)) < 0.001 { ok = false } }
  t("任何时候都不把回调时刻当答案", ok) }
do { var h = CaptureHeld(); let a = h.take(frames: 4800, rate: 48000, out: 1360), b = h.take(frames: 4800, rate: 48000, out: 1840), c = h.take(frames: 4410, rate: 44100, out: 1470)
  t("压住多少：100 毫秒进、85 毫秒出是 15，补齐了是 0，换采样率不认", near(a, 15) && near(b, 0) && c == nil) }
print("\(n) 项，没过 \(bad) 项")

exit(bad == 0 ? 0 : 1)

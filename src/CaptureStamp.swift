// 音频样本时钟：算出一块录音的最后一个样本是什么时候录到的，用 mono() 的毫秒表示。
// 纯计算：不开设备、不存声音、不加锁。
//
// 两只钟不能直接相减：hostTime 是 mach_absolute_time，电脑睡着时停走；mono() 是 CLOCK_MONOTONIC_RAW，睡着时照走。
// 所以只用 hostTime 算“离现在过了多久”，再从 mono() 的现在往回减。
//
// 拿不准就返回 nil，意思是“不知道”。调用方要么不记这一项，要么另外标成估算，不能把回调时刻填进来当硬件时间。
import AVFoundation

enum CaptureStamp {
  static let slack = 2.0        // 末端算出来最多比现在晚几毫秒，算抖动。再晚就是起点或帧数不对
  static let stale = 5_000.0    // 末端比现在早过这么多毫秒就不信
  static let longest = 1_000.0  // 一块最长多少毫秒。系统头文件写的是 100 到 400

  // time：installTap 给的第二个参数，说的是这一块第一个样本的时刻。
  // now 和 ticks 必须是同一刻取的。当场写 now: mono() 就不用管 ticks；要先存下来（比如等锁之前），就两个一起存、一起传
  static func end(_ time: AVAudioTime?, frames: Int, rate: Double, now: Double, ticks: UInt64 = mach_absolute_time()) -> Double? {
    guard let time, time.isHostTimeValid, time.hostTime != 0, now.isFinite, let long = length(frames, rate) else { return nil }
    let age = since(time.hostTime, ticks) - long // 最后一个样本离现在过了多久
    guard age >= -slack, age <= stale else { return nil }
    return now - max(0, age)
  }

  // 这一块里靠前的某个样本是什么时候的：它后面还剩 after 个样本。重采样以后数的，rate 就写 16000
  static func inside(_ end: Double, after: Int, rate: Double) -> Double? {
    guard end.isFinite, after >= 0, rate.isFinite, rate > 0 else { return nil }
    return end - Double(after) / rate * 1000
  }

  static func length(_ frames: Int, _ rate: Double) -> Double? {
    guard frames > 0, rate.isFinite, (1_000...1_000_000).contains(rate) else { return nil }
    let ms = Double(frames) / rate * 1000
    return ms <= longest ? ms : nil
  }

  // 先用整数相减再换算，开机再久也不丢精度
  static func since(_ from: UInt64, _ to: UInt64) -> Double { Double(Int64(bitPattern: to &- from)) * tick }
  static let tick: Double = { var t = mach_timebase_info_data_t(); mach_timebase_info(&t); return Double(t.numer) / Double(t.denom) / 1e6 }() // 一跳多少毫秒。取不到会变成非数，上面全部返回 nil
}

// 连续录音时用这个，比 CaptureStamp 多管两件事：
// 1. 这一块没有可信的 hostTime，但样本号还接得上，就从上一块可信的往后数，标成 .counted；
// 2. 电脑睡过一觉、时刻倒退，这一块就算不知道，下一块重新开始。
// 每次开采集（每个 AVAudioEngine）新建一个。自己不加锁，放在调用方已有的锁里用。
struct CaptureClock {
  enum Source: Equatable { case host, counted }
  struct Mark: Equatable { let end: Double, source: Source }
  static let reach = 5_000.0 // 离上一块可信的多远以内还敢往后数。两只晶振差万分之一，5 秒也只差 0.5 毫秒
  static let overlap = 5.0   // 这一块的开头最多压住上一块的结尾几毫秒，再多就是时刻倒退
  static let nap = 500.0     // 两只钟的差忽然变大这么多毫秒，就是睡过

  private var base: (end: Double, sample: Double, rate: Double)?
  private var last: Double?, gap: Double?

  mutating func take(_ time: AVAudioTime?, frames: Int, rate: Double, now: Double, ticks: UInt64 = mach_absolute_time()) -> Mark? {
    guard now.isFinite, let long = CaptureStamp.length(frames, rate) else { return nil }
    let g = now - Double(ticks) * CaptureStamp.tick, slept = gap.map { g - $0 > Self.nap } ?? false; gap = g
    if slept { base = nil; last = nil; return nil } // 说不清是睡前录的还是醒来录的

    let sample: Double? = time.flatMap { $0.isSampleTimeValid && $0.sampleRate == rate ? Double($0.sampleTime) + Double(frames) : nil } // 这一块结尾的样本号
    var mark = CaptureStamp.end(time, frames: frames, rate: rate, now: now, ticks: ticks).map { Mark(end: $0, source: .host) }
    if mark == nil, let b = base, let sample, b.rate == rate {
      let far = (sample - b.sample) / rate * 1000, end = b.end + far
      if far > 0, far <= Self.reach, end <= now + CaptureStamp.slack, now - end <= CaptureStamp.stale { mark = Mark(end: min(end, now), source: .counted) }
    }
    guard let mark else { return nil }
    if let last, mark.end - long < last - Self.overlap { base = nil; self.last = nil; return nil }
    last = mark.end
    if mark.source == .host { base = sample.map { (mark.end, $0, rate) } }
    return mark
  }
}

// 重采样器会压住一部分样本：48000 赫兹、每块 4800 帧喂进去，实测最多压住 74 毫秒才吐出来。
// 不扣掉它，“吐出来的最后一个样本”的时刻就会算晚。每次新建 AVAudioConverter 就新建一个
// out 要填重采样器吐出来的个数，不是减完回声以后的：回声那一步扣住的会连着后面的一起放出来，从块末往回数照样对
struct CaptureHeld {
  private var fed = 0, rate = 0.0, got = 0
  // 喂进去 frames 帧、吐出来 out 个，返回现在还压着多少毫秒。中途换了采样率返回 nil
  mutating func take(frames: Int, rate r: Double, out: Int, to: Double = 16000) -> Double? {
    guard frames > 0, out >= 0, r.isFinite, r > 0, to > 0, fed == 0 || r == rate else { return nil }
    rate = r; fed += frames; got += out
    return max(0, Double(fed) / r * 1000 - Double(got) / to * 1000)
  }
}

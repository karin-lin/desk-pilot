// 笼子在不在：同一份程序，笼子外面跑一次、里面跑一次。只问“够不够得着”，不拿来用
import Foundation
@_silgen_name("bootstrap_look_up") func look(_ bp: mach_port_t, _ name: UnsafePointer<CChar>, _ sp: UnsafeMutablePointer<mach_port_t>) -> kern_return_t
let inside = CommandLine.arguments.last == "in"; var bad = 0
func t(_ s: String, _ reach: Bool) { if reach == inside { bad += 1; print("不对 \(s)：\(reach ? "够得着" : "够不着")") } }
for (n, s) in [("窗口和键鼠事件", "com.apple.windowserver.active"), ("剪贴板", "com.apple.pasteboard.1"), ("权限", "com.apple.tccd"), ("声音", "com.apple.audio.audiohald"), ("录屏", "com.apple.replayd"), ("启动程序", "com.apple.coreservices.launchservicesd"), ("查网址", "com.apple.dnssd.service"), ("钥匙串", "com.apple.SecurityServer")] {
  var p: mach_port_t = 0; t("\(n) \(s)", look(bootstrap_port, s, &p) == KERN_SUCCESS) }
if inside { // 下面这些在外面试会真的动到东西，只在笼子里试
  t("列家目录", (try? FileManager.default.contentsOfDirectory(atPath: "/Users")) != nil)
  t("往外面写", FileManager.default.createFile(atPath: "/private/tmp/deskpilot-canary-\(getpid())", contents: nil))
  let k = socket(AF_INET, SOCK_STREAM, 0); var a = sockaddr_in(); a.sin_family = sa_family_t(AF_INET); a.sin_port = in_port_t(9).bigEndian; a.sin_addr.s_addr = UInt32(0x7f000001).bigEndian
  let r = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(k, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }, e = errno; t("连网", k >= 0 && (r == 0 || e == ECONNREFUSED))
  var pid = pid_t(); t("开别的程序", posix_spawn(&pid, "/usr/bin/true", nil, nil, [strdup("true"), nil], nil) == 0) }
print("笼子\(inside ? "里" : "外")：\(bad == 0 ? "都对" : "\(bad) 样不对")"); exit(bad == 0 ? 0 : 1)

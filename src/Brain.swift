// 大脑：常驻一个 claude 命令行会话，走机主自己的订阅。不给它任何工具，它只能回 JSON。
import Foundation

// 想的那一头。平时是 Claude；测试时可以换成照剧本回答的，不花额度
protocol Thinker: AnyObject {
  func ask(_ text: String, image: Data?) async throws -> String
  func ask(_ text: String, image: Data?, piece: @escaping (String?) -> Void) async throws -> String // 边说边给：来一截叫一次 piece；给空 = 重新开口，前面给过的都不算。返回的还是整段
  var over: Bool { get } // 那头已经断了，再问也没用
  func abandon() // 不等了，正在等的那次立刻返回
  func close()
}
// 不会边说边给的，就等说完一次给全
extension Thinker { var over: Bool { false }; func ask(_ text: String, image: Data?, piece: @escaping (String?) -> Void) async throws -> String { let s = try await ask(text, image: image); piece(s); return s } }

// 真要写出去的那一刻再核对一次；不成就不发
protocol Sender: Thinker { func send(_ text: String, image: Data?, past: [PastImage], valid: @escaping () -> Bool, piece: @escaping (String?) -> Void) async throws -> String }
final class Brain: Sender {
  private let p = Process(), inp = Pipe(), out = Pipe(), wire: Wire
  static var path: String { ["\(NSHomeDirectory())/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"].first { FileManager.default.isExecutableFile(atPath: $0) } ?? "claude" }

  init(model: String, system: String) throws {
    signal(SIGPIPE, SIG_IGN); wire = Wire { [inp] in try inp.fileHandleForWriting.write(contentsOf: $0) }
    p.executableURL = URL(fileURLWithPath: Self.path)
    p.arguments = ["-p", "--model", model, "--effort", "low", "--input-format", "stream-json", "--output-format", "stream-json", "--include-partial-messages", "--verbose", "--no-session-persistence", "--tools", "", "--strict-mcp-config", "--system-prompt", system]
    var env = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("CLAUDE") && !["GEMINI_API_KEY","GOOGLE_API_KEY","OPENAI_API_KEY"].contains($0.key) }
    env["PATH"] = "\(NSHomeDirectory())/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"; p.environment = env
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("deskpilot"); try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    p.currentDirectoryURL = dir; p.standardInput = inp; p.standardOutput = out; p.standardError = FileHandle.nullDevice
    out.fileHandleForReading.readabilityHandler = { [weak wire] h in let d = h.availableData; if d.isEmpty { h.readabilityHandler = nil; wire?.cut(Fail("Claude 会话断了，可能需要重新登录")) } else { wire?.feed(d) } }
    // 放弃旧问后也要读走剩余输出，直到进程正常退出。避免关闭读端打断旧进程。
    p.terminationHandler = { [out] _ in
      withExtendedLifetime(out) {}
    }
    try p.run()
  }
  func ask(_ text: String, image: Data? = nil) async throws -> String { try await ask(text, image: image) { _ in } }
  func ask(_ text: String, image: Data?, piece: @escaping (String?) -> Void) async throws -> String {
    try await send(text, image: image, past: [], valid: { true }, piece: piece)
  }
  func send(_ text: String, image: Data?, past: [PastImage], valid: @escaping () -> Bool, piece: @escaping (String?) -> Void) async throws -> String {
    let (line, count) = try Self.line(text, image, past)
    guard valid() else { throw ContextExpired() }
    return try await wire.ask(line, piece, valid: valid, posted: { Sent.add(count:count) })
  }
  // 一问写成一行；里面有几张图
  static func line(_ text: String, _ image: Data?, _ past: [PastImage]) throws -> (Data, Int) { let content = ContextTurn.content(text, image: image, past: past)
    var line = try JSONSerialization.data(withJSONObject: ["type": "user", "message": ["role": "user", "content": content]]); line.append(10); return (line, content.filter { ($0["type"] as? String) == "image" }.count) }
  var over: Bool { wire.over }
  func abandon() { wire.cut(CancellationError()); close() }
  // 只关输入让它自己退出，不强杀：强杀可能打断登录凭证续期，把机主全机的 Claude 弄掉线。
  func close() { try? inp.fileHandleForWriting.close() }
}

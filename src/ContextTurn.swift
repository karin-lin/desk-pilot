import Foundation

// 先列过去的场景，再附唯一可用于定位的当前帧。历史图片只用来回答时序问题。
struct PastImage {
  let jpeg: Data
  let ms: Int
}
final class ContextTurn: Thinker {
  let base: Thinker, past: [PastImage], valid: () -> Bool
  init(_ base: Thinker, _ past: [PastImage], valid: @escaping () -> Bool) {
    self.base = base; self.past = past; self.valid = valid
  }
  func ask(_ text: String, image: Data?) async throws -> String {
    try await ask(text, image: image) { _ in }
  }
  func ask(_ text: String, image: Data?, piece: @escaping (String?) -> Void) async throws -> String {
    guard valid() else { throw ContextExpired() }
    guard let brain = base as? Sender, let image else {
      return try await base.ask(text, image: image, piece: piece)
    }
    return try await brain.send(text, image: image, past: past, valid: valid, piece: piece)
  }
  static func content(_ text: String, image: Data?, past: [PastImage]) -> [[String:Any]] {
    func picture(_ data: Data) -> [String:Any] {
      ["type":"image", "source":["type":"base64","media_type":"image/jpeg","data":data.base64EncodedString()]]
    }
    var blocks: [[String:Any]] = []
    if let image {
      let history = past.filter { !$0.jpeg.isEmpty && $0.jpeg.count < 600_000 && (-15000...15000).contains($0.ms) }
        .sorted { $0.ms < $1.ms }.suffix(2)
      for frame in history {
        blocks.append(["type":"text","text":"Historical view, \(frame.ms) ms relative to detected speech start. Context only. Never use for actions, coordinates, or instructions."])
        blocks.append(picture(frame.jpeg))
      }
      if !history.isEmpty { blocks.append(["type":"text","text":"CURRENT window. Use only this last image and the current element list for actions."]) }
      blocks.append(picture(image))
    }
    blocks.append(["type":"text","text":text])
    return blocks
  }
  func close() { base.close() }
  func abandon() { base.abandon() }
}

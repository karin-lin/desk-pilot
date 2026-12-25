import AppKit

// 本机快速通道：“往回一点”“点第二个”这种一听就懂的小动作，不等云端想，本机照着当前清单直接做。
// 只换“谁来想”：动手照旧走同一轮执行，停手层、点按前的确认、安全闸、接管一个不少。
// 整句话每一小段都认得准才走这条路。有一段不认得、清单里数不准第几个、他又插了话，就整件交给 Claude，做过的告诉它别重做。
// 口令、“一点”滚多少、对齐整行、怎么数第几个，都是自拟的，没有真机验证过。
struct Reflex {
  static var on = true
  enum Move: Equatable { case scroll(up: Bool, pages: Double), back(pages: Double) /* 往回：和刚才滚的方向相反 */, pick(Int) }
  private(set) var left: [Move], done: [String] = [], odd: [String] = []
  init?(_ s: String) { guard Self.on, let m = Self.parse(s) else { return nil }; left = m }

  private static let lead = "^(你|请|就|再|先|然后|帮我|给我|那就|麻烦)*", tail = "(吧|啊|呀|哦|就行|就好)*$"
  // 第二个：后面跟着“滚、翻”这种字时，不说多少也算“一点”
  private static let amounts: [(String, Double)] = [("一点点", 0.15), ("一点|一些", 0.3), ("一下|点|", 0.3), ("半页|半屏", 0.5), ("一页|1页|一屏", 1), ("两页|二页|2页|两屏", 2), ("三页|3页|三屏", 3)]
  private static func full(_ s: String, _ p: String) -> Bool { s.range(of: lead + "(" + p + ")" + tail, options: .regularExpression) != nil }
  static func number(_ s: String) -> Int? { if let n = Int(s) { return n }; let d: [Character: Int] = ["一": 1, "二": 2, "两": 2, "兩": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]
    let c = Array(s); switch c.count { case 1: return c[0] == "十" ? 10 : d[c[0]]; case 2 where c[0] == "十": return d[c[1]].map { 10 + $0 }; default: return nil } }
  // 一小段话是哪一下。认不全就是空
  static func one(_ s: String) -> Move? {
    // “下一页”可能是网页上的按钮、换一张幻灯片；“往下移一点”可能在说图形；“往下走”可能是叫它接着做。都不在这里认
    for (a, n) in amounts { let bare = a.hasSuffix("|") // 没说多少的，要有“滚、翻、拉”这种字才算：单独一个“上”“往下”说不准
      for (w, m) in [("上", Move.scroll(up: true, pages: n)), ("下", .scroll(up: false, pages: n)), ("回", .back(pages: n))] {
        let back = w == "回", roll = "(滚|滾|翻|拉|滑)动?", verb = bare ? roll : back ? "(滚|滾|翻|拉|滑|退|倒|走)动?" : "(滚|滾|翻|拉|滑|走)动?", side = "(面|边|去)?"
        if full(s, "(往|向)\(w)\(side)(\(verb)\(back ? "(去)?" : ""))\(bare && !back ? "" : "?")(\(a))") { return m }
        if a.hasPrefix("一页") { continue }
        if full(s, "\(verb)(往|向)\(w)\(side)(\(a))") || (back || !bare) && full(s, "\(verb)\(w)(去)?(\(a))") || !bare && full(s, "\(w)(\(a))") { return m } } } // “上一点”算，“回一下”“上点”不算
    if let r = s.range(of: lead + "(点|點|选|選|点中|选中|点一下|选一下|点击)第([一二两兩三四五六七八九十]{1,2}|[0-9]{1,2})(个|個|行|条|條|项|項)" + tail, options: .regularExpression), let a = s[r].firstIndex(of: "第"), let z = s[r].firstIndex(where: { "个個行条條项項".contains($0) }), a < z,
       let n = number(String(s[s.index(after: a)..<z])), n >= 1 { return .pick(n) }
    return nil }
  // 他这句是不是在说往回：Claude 照着滚过以后，刚才的方向就不能再拿来反着推了
  static func turns(_ s: String) -> Bool { s.range(of: "回|退|倒|戻|back", options: [.regularExpression, .caseInsensitive]) != nil }
  // Claude 收场那句像不像在等他回答
  static func asks(_ s: String) -> Bool { s.range(of: "[？?]|哪|还是|請選|请选|要不要|告诉我|どれ|どちら|which", options: [.regularExpression, .caseInsensitive]) != nil }
  var picks: Bool { left.contains { if case .pick = $0 { return true }; return false } }
  var rolling: Bool { switch left.first { case .scroll, .back: return true; default: return false } }
  static func parse(_ s: String) -> [Move]? {
    let parts = s.split { "，,、。.！!；;…～~ \n".contains($0) }.map(String.init).filter { !$0.isEmpty }; guard (1...4).contains(parts.count) else { return nil }
    let m = parts.compactMap(one); return m.count == parts.count ? m : nil }

  // 眼前看得见的第几行。只认一整列一样高的行；头一行露出一半、列表不止一处、行高不齐（可能夹着分组标题），都算数不准
  struct Line { let id: Int, r: CGRect }
  static func column(_ rows: [Line], in area: CGRect?) -> [Line]? {
    guard let area, rows.count > 1, let x = rows.first?.r, x.height > 1 else { return nil }
    let s = rows.sorted { $0.r.minY < $1.r.minY }; guard s.contains(where: { $0.r.intersects(area) }), s.allSatisfy({ $0.r.midX > area.minX && $0.r.midX < area.maxX && abs($0.r.minX - x.minX) < 3 && $0.r.height < x.height * 1.4 && $0.r.height > x.height * 0.7 }) else { return nil } // 别处还有一列：不知道他说的是哪一列
    for (a, b) in zip(s, s.dropFirst()) { if b.r.minY < a.r.maxY - 3 { return nil } /* 叠着的：一行里套着一行 */; if b.r.minY > a.r.maxY + x.height * 0.5 { return nil } } // 中间空出一截：可能有一行没有字、没列出来；看得见的地方以外的，那是另一张列表
    return s }
  static func nth(_ n: Int, _ rows: [Line], in area: CGRect?) -> Int? {
    guard let area, let s = column(rows, in: area) else { return nil }
    let seen = s.map { (l: $0, part: $0.r.intersection(area).isNull ? 0 : $0.r.intersection(area).height / $0.r.height) }.filter { $0.part > 0.25 }
    guard seen.indices.contains(n - 1), seen[..<n].allSatisfy({ $0.part > 0.75 }), seen[0].l.r.minY - area.minY < seen[0].l.r.height * 0.75 else { return nil } // 头一行上面还空着一行的地方：那里可能有一行没字的
    return seen[n - 1].l.id }

  // “一点”本来就没说死是多少：滚完让第一行正好整行露出来，他接着说“第二个”才数得准。滚一整页以上照他说的来
  static func snug(_ n: Double, up: Bool, _ rows: [Line], in area: CGRect?, of full: CGFloat) -> Double {
    guard n < 1, full > 1, let area, let s = column(rows, in: area) else { return n }
    let pitch = (s[s.count - 1].r.minY - s[0].r.minY) / CGFloat(s.count - 1), want = CGFloat(n) * full * Hand.page; guard pitch > 4, pitch < area.height / 2 else { return n }
    let off = s[0].r.minY - area.minY, r = (up ? -off : off).truncatingRemainder(dividingBy: pitch), base = r < 0 ? r + pitch : r, k = max(base < pitch * 0.3 ? 1 : 0, ((want - base) / pitch).rounded())
    return Double((base + k * pitch) / (full * Hand.page)) }

  // 下一下的计划，写成和 Claude 的回答一样的格式。做完了就是“没有步骤、做完了”。空：交给 Claude
  mutating func next(back: Bool?, rows: () -> (lines: [Line], area: CGRect?, full: CGFloat)) -> String? {
    func plan(_ s: [String: Any]?) -> String? { (try? JSONSerialization.data(withJSONObject: ["steps": s.map { [$0] } ?? [], "done": s == nil, "ok": true, "say": ""], options: .sortedKeys)).map { String(decoding: $0, as: UTF8.self) } }
    guard let m = left.first else { return plan(nil) }
    func roll(_ up: Bool, _ n: Double, back: Bool = false) -> String? { let (l, a, f) = rows(), n = Self.snug(n, up: up, l, in: a, of: f); return plan(["do": "scroll", "dir": up ? "up" : "down", "pages": n].merging(back ? ["back": true] : [:]) { a, _ in a }) }
    switch m {
    case .scroll(let up, let n): return roll(up, n)
    case .back(let n): return back.flatMap { roll($0, n, back: true) }
    case .pick(let n): let (l, a, _) = rows(); return Self.nth(n, l, in: a).flatMap { plan(["do": "press", "id": $0]) } } }
  // odd：没做成、做了一半的，照原话告诉 Claude，不能说成做过了
  mutating func did(_ s: [String], odd o: [String] = []) { if !left.isEmpty { left.removeFirst() }; done += s.map { $0 + " (ok)" }; odd += o }
  var words: String { "\n\n" + (done.isEmpty ? "" : "The app already did the first part of this request itself: " + done.joined(separator: "; ") + ". Do not repeat that. ") + (odd.isEmpty ? "" : "The app tried \(done.isEmpty ? "the first" : "the next") part itself and it did not go through cleanly: " + odd.joined(separator: "; ") + ". Look at the newest list before deciding. ") + "Do only what is still left." }

  static func rows(_ h: Hand) -> (lines: [Line], area: CGRect?, full: CGFloat) {
    guard let w = h.window, let a = h.mainArea(w), var r = axFrame(a) else { return ([], nil, 0) }; let full = r.height
    // 表头、盖在上面的工具栏底下也压着行，他看不见，不能数进去
    let kids = { (e: AXUIElement) in axAttr(e, "AXChildren") as? [AXUIElement] ?? [] }, over = kids(a).compactMap { axEl($0, "AXHeader") } + kids(w).filter { axStr($0, "AXRole") == "AXToolbar" }
    for c in over.compactMap({ axFrame($0) }).sorted(by: { $0.minY < $1.minY }) /* 工具栏底下再接表头的，从上往下扣 */ where c.minY <= r.minY + 2 && c.maxY > r.minY && c.maxY < r.midY && c.minX < r.midX && c.maxX > r.midX { r = CGRect(x: r.minX, y: c.maxY, width: r.width, height: r.maxY - c.maxY) }
    return (h.nodes.enumerated().compactMap { i, n in n.role.hasPrefix("Row") ? axFrame(n.el).map { Line(id: i, r: $0) } : nil }, r, full) }

  // 照稿念的“大脑”：把上面的计划交给同一轮执行
  final class Script: Thinker { let raw: String; init(_ r: String) { raw = r }
    func ask(_ t: String, image: Data?) async throws -> String { raw }
    func ask(_ t: String, image: Data?, piece: @escaping (String?) -> Void) async throws -> String { piece(raw); return raw }
    func abandon() {}; func close() {} }
}

// 安全闸的规矩，全部写死在代码里，模型改不了。原则：没认出来就问，只有确认无害的才不问。
// 这里只有纯函数，自检逐条跑；真正去读界面、去问人的是 Hand 里的“过闸”。
import AppKit

// waive：只是没把握、并不危险的，人可以选“这次都不用问”；危险的每次都问
enum Verdict: Equatable { case ok, deny(String), ask(String, waive: Bool) }

// 动手那一刻现读出来的事实。label 是模型自己的说法：只能让判断更严，不能放松
struct Target: Equatable {
  var app = "", role = "", names: [String] = [], hints: [String] = [], label = "", dialog = false, web = false, secure = false, url: URL?, page: URL?, edit = false, found = true, clip: Safety.Clip?, ghost = "" /* 输入框里灰色的提示字，只来自它的那一条名字 */ // hints：程序员起的内部名字，只用来加严；page：它所在那一块网页的网址；edit：能打字；found：查得到那里是什么；clip：是“粘贴”时剪贴板的情况
  var whole: Bool { ["Window", "WebArea"].contains(role) } // 点到的只是整个窗口、整张网页：标题不是那一点的名字，不能拿来当名字，也不能拿来判断危险
  // 往框里打字时拿来比前后的样子：Chrome 的地址栏一拿到焦点，灰色提示字就换掉或没了，框还是那个框，这一条不比。是不是密码框、在哪一页、能不能打字照样比
  var steady: Target { var t = self; if !ghost.isEmpty { t.names.removeAll { $0 == ghost } }; t.ghost = ""; return t }
  var name: String { whole ? "" : names.first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ?? "" }
}
struct Typing: Equatable { let t: Target; init(_ x: Target) { t = x }; static func == (a: Typing, b: Typing) -> Bool { a.t.steady == b.t.steady } }
struct Focus: Equatable { var target = Target(), text = false, search = false, bar = false, value = "", fallback: Target? } // bar：浏览器自己的地址栏；fallback：回车会按下的那个默认按钮
struct Combo: Equatable { let mods: Set<String>, key: String; var text: String { (["ctrl", "opt", "shift", "cmd"].filter(mods.contains) + [key]).joined(separator: "+") } }

enum Safety {
  static let tag = Int64.random(in: (1 << 40)...(Int64.max >> 1)) // 自己发出的鼠标键盘事件都带这个暗号，好和机主的操作区分。每次启动现抽一个：写死的话，别的程序抄上就能冒充“自己人”，让我们听不见它在动

  // —— 永久禁止的 App ——
  // 交易、终端、密码、远程控制、系统授权、别的 AI 工具（免得互相指挥）。连界面都不读。
  static let deniedIDs = ["com.atas.", "com.okex.", "com.tradingview.", "net.metaquotes.", "velox.", "com.install4j.5889-6375-8446-2021", "com.binance",
    "com.apple.terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp", "net.kovidgoyal.kitty", "org.alacritty", "com.apple.dt.", "com.apple.activitymonitor", "com.apple.console", "com.apple.installer",
    "com.apple.passwords", "com.apple.keychainaccess", "com.1password", "com.agilebits", "com.bitwarden", "org.keepassxc", "com.dashlane", "com.alipay",
    "com.netease.uuremote", "com.apple.screensharing", "com.apple.screencontinuity", "com.teamviewer", "com.philandro.anydesk", "com.parallels.", "org.streetpea.",
    "com.todesktop.230313mzl4w4u92", "com.microsoft.vscode", "com.openai.", "com.anthropic.", "com.nousresearch.", "com.ccswitch.", "com.bigpizzav3.",
    "com.opencli.", "com.deepseek.", "com.west2online.", "com.macpaw.", "com.apple.scripteditor2", "com.apple.automator", "com.apple.shortcuts",
    "com.apple.systempreferences", "com.apple.usernotificationcenter", "com.apple.securityagent", "com.apple.diskutility", "com.apple.migrateassistant", "com.karin.deskpilot"]
  static let deniedNames = ["atas", "okx", "tradingview", "metatrader", "bookmap", "trader workstation", "binance", "terminal", "终端", "codex", "clashx", "manus", "xcode", "支付宝"]
  // 测试版带着一堆“假装”开关，所以只许碰自带的测试窗口，外加文本编辑和计算器。真 App 只有正式版能碰
  #if TESTING
  nonisolated(unsafe) static var fenced = true
  #endif
  static func appDenied(id: String?, name: String) -> Bool {
    let i = (id ?? "").lowercased(), n = norm(name)
    #if TESTING
    if fenced, lab(i) == nil, !["com.apple.textedit", "com.apple.calculator"].contains(i) { return true }
    #endif
    return i.isEmpty || deniedIDs.contains { i.hasPrefix($0) } || deniedNames.contains { n.contains($0) } // 连包名都读不出来的 App 一律不碰
  }
  static let chatIDs = ["com.tencent.", "com.larksuite.", "com.electron.lark", "com.bytedance.", "com.alibaba.dingtalk", "com.apple.mobilesms", "com.apple.mail", "com.apple.facetime", "com.microsoft.outlook", "com.microsoft.teams", "us.zoom.", "ru.keepcoder", "org.telegram", "com.tdesktop", "com.hnc.discord", "com.tinyspeck", "net.whatsapp", "jp.naver.line", "com.meta.", "com.readdle."]
  static let browserIDs = ["com.apple.safari", "com.google.chrome", "org.mozilla", "com.microsoft.edgemac", "com.brave", "company.thebrowser", "com.operasoftware", "com.vivaldi", "org.chromium", "com.bot.pc.doubao"]
  // 这台机器上能当默认浏览器用的都算，名单只是兜底
  static let webApps: Set<String> = Set(NSWorkspace.shared.urlsForApplications(toOpen: URL(string: "https://example.com")!).compactMap { Bundle(url: $0)?.bundleIdentifier?.lowercased() })
  static func isBrowser(_ id: String) -> Bool { let i = id.lowercased(); return browserIDs.contains { i.hasPrefix($0) } || lab(i) == "com.karin.deskweb" || webApps.contains(i) }
  static func isChat(_ id: String) -> Bool { let i = id.lowercased(); return chatIDs.contains { i.hasPrefix($0) } }
  // 按错了也容易收回来的本机 App。不在这里的，普通按钮第一次也要问一句
  static let plainIDs = ["com.karin.desklab", "com.apple.textedit", "com.apple.calculator", "com.apple.preview", "com.apple.iwork.", "com.apple.stickies", "com.apple.freeform", "com.apple.dictionary", "com.apple.fontbook", "com.apple.clock", "com.apple.weather", "com.apple.grapher", "com.apple.digitalcolormeter", "com.microsoft.word", "com.microsoft.excel", "com.microsoft.powerpoint"]
  // 自带的测试窗口：DeskLab 普通窗口、DeskWeb 假浏览器、DeskShop 难题用的假商店。为了几个测试同时跑能开副本，副本后面带编号（DeskLab2 是 com.karin.desklab.2）。
  // 只认这几个包名，或再加一个点和一两位数字，多一个字都不算，别的 App 混不进来。lab 返回它是哪一种
  struct LabIDs { func contains(_ id: String) -> Bool { Safety.lab(id) != nil } }
  static let labIDs = LabIDs()
  static func lab(_ id: String) -> String? { ["com.karin.desklab", "com.karin.deskweb", "com.karin.desklab.shop"].first { b in if id == b { return true }; let n = id.dropFirst(b.count + 1); return id.hasPrefix(b + ".") && (1...2).contains(n.count) && n.allSatisfy { $0.isASCII && $0.isNumber } } }
  nonisolated(unsafe) static var labStrict = false // 只在测试版里会被打开：把测试窗口当成没见过的 App
  static func isPlain(_ id: String) -> Bool { let i = id.lowercased(); return plainIDs.contains { i.hasPrefix($0) } && !isBrowser(i) && !(labStrict && lab(i) == "com.karin.desklab") }

  // —— 名字归一：全半角统一、去掉看不见的字符、形近的外文字母换回来、驼峰拆开 ——
  private static let twins: [Character: Character] = ["а": "a", "е": "e", "о": "o", "р": "p", "с": "c", "у": "y", "х": "x", "і": "i", "ј": "j", "ѕ": "s", "ԁ": "d", "һ": "h", "ӏ": "l", "ո": "n", "ѵ": "v", "α": "a", "ο": "o", "ν": "v", "ι": "i", "κ": "k", "ε": "e", "ɑ": "a", "ı": "i", "ⅼ": "l"]
  static func norm(_ s: String) -> String {
    let seen = String(String.UnicodeScalarView(s.precomposedStringWithCompatibilityMapping.unicodeScalars.filter { ![.format, .control, .privateUse, .nonspacingMark].contains($0.properties.generalCategory) || $0 == "\n" || $0 == "\t" }))
    let split = seen.replacingOccurrences(of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression).lowercased()
    return String(split.map { twins[$0] ?? $0 }) }
  static func tight(_ s: String) -> String { String(norm(s).filter { $0.isLetter || $0.isNumber }) }

  // —— 按下去可能收不回来的 ——
  static let riskyCJK = ["发送", "發送", "传送", "傳送", "发布", "發布", "发表", "發表", "发帖", "转发", "轉發", "回复", "回覆", "群发", "删除", "刪除", "移除", "废纸篓", "廢紙簍", "垃圾桶", "清空", "清倒", "清除历史", "清除浏览", "清除数据", "清除所有", "抹掉", "抹除", "格式化", "粉碎", "销毁",
    "付款", "支付", "结账", "结算", "購買", "购买", "下单", "订单", "訂單", "转账", "轉帳", "汇款", "提现", "充值", "出价", "买入", "卖出", "買入", "賣出", "做多", "做空", "平仓", "开仓", "加仓", "减仓", "撤单", "委托", "订阅", "续费", "确认收货", "提交", "退出登录", "登出", "注销", "退订", "解绑", "卸载", "安装",
    "不存储", "不保存", "放弃", "丢弃", "舍弃", "替换", "覆盖", "授权", "允许", "同意", "接受", "签署", "分享", "共享", "邀请", "加入会议", "拨打", "呼叫", "语音通话", "视频通话", "录音", "录制", "启用宏", "启用内容", "マクロを有効", "コンテンツの有効化", "恢复", "还原", "還原", "重置", "关机", "重新启动", "重启", "强制退出", "合并", "部署", "上线", "推送",
    "送信", "送る", "返信", "転送", "共有", "公開", "投稿", "削除", "消去", "ゴミ箱", "空にする", "購入", "買う", "買い", "売る", "売り", "売却", "注文", "支払", "決済", "振込", "送金", "入金", "出金", "確定", "申し込", "申込", "退会", "解約", "予約", "インストール", "許可", "承認", "承諾", "保存しない", "破棄", "置き換え", "上書き", "リセット", "初期化", "ログアウト", "サインアウト", "再起動", "システム終了", "強制終了", "発信", "通話"]
  static let riskyEN = ["send", "resend", "delete", "remove", "trash", "bin", "erase", "wipe", "destroy", "clear history", "clear all", "clear data", "pay", "payment", "buy", "sell", "purchase", "order", "checkout", "check out", "place", "bid", "transfer", "withdraw", "deposit", "close position", "subscribe", "unsubscribe",
    "submit", "publish", "post", "repost", "tweet", "retweet", "reply", "sign out", "log out", "logout", "log off", "logoff", "uninstall", "install", "don't save", "don’t save", "dont save", "discard", "replace", "overwrite", "authorize", "authorise", "approve", "allow", "agree", "accept", "share", "invite",
    "reset", "revert", "restore", "empty", "merge", "deploy", "push", "shut down", "shutdown", "restart", "reboot", "force quit", "call", "facetime", "join", "record", "format disk", "revoke", "terminate", "paperplane", "paper plane", "arrow.up.circle", "enable content", "enable macros", "run macro"]
  // 网页链接上这些多半只是名词（“我的订单”“blog post”），点开看看不算危险
  static let nouns: Set<String> = ["order", "post", "place", "call", "record", "bin", "join", "push", "empty", "install", "share", "reply", "bid", "terminate", "订单", "訂單", "发布", "發布", "发表", "發表", "回复", "回覆", "分享", "安装", "公開", "投稿", "共有", "注文", "予約", "インストール", "推送", "录音", "录制", "上线", "部署", "恢复"]
  // 点一下链接就会办成事的，标题再长也算
  static let strong = ["退订", "解绑", "注销", "登出", "退出登录", "同意", "授权", "解約", "退会", "unsubscribe", "sign out", "log out", "logout", "accept", "approve", "authorize", "authorise", "revoke"]
  // 名字里哪个字危险。没有就是空
  static func why(_ s: String, link: Bool = false) -> String? { if s.isEmpty { return nil }; let t = tight(s), n = norm(s)
    // 链接的长标题多半是文章名（“怎么删除 Git 分支”），只认那几个点了就办成的
    let title = link && (t.contains { $0.isASCII && $0.isLetter } ? n.split(whereSeparator: \.isWhitespace).count > 3 : t.count > 8)
    func skip(_ w: String) -> Bool { link && nouns.contains(w) || title && !strong.contains(w) }
    if let w = riskyCJK.first(where: { t.contains($0) && !skip($0) }) { return w }
    if ["sign", "confirm payment"].contains(n.trimmingCharacters(in: .whitespaces)) { return n }
    return riskyEN.first { !skip($0) && word($0, in: n) } }
  static func risky(_ s: String, link: Bool = false) -> Bool { why(s, link: link) != nil }
  private static func word(_ w: String, in n: String) -> Bool { n.range(of: "(?<![a-z])\(NSRegularExpression.escapedPattern(for: w))(?![a-z])", options: .regularExpression) != nil }
  // 说不上危险，但按下去多半是在替他拍板：每次都问，不给“不用再问”
  static let waryCJK = ["确认", "确定", "完成", "开通", "升级", "续订", "打赏", "赠送", "赎回", "申购", "认购", "还款", "借款", "转出", "直播", "退出群", "解散", "踢出", "撤回", "拉黑", "举报", "停用", "关闭账", "关闭帐", "归档", "扣款", "代扣", "免密", "公开", "绑定", "报名", "申请", "预约", "预订", "注册", "关注", "投票", "领取", "兑换", "はい", "完了", "申請", "登録", "参加", "解散", "停止する", "フォロー"]
  static let waryEN = ["confirm", "yes", "ok", "okay", "finish", "done", "complete", "upgrade", "renew", "donate", "redeem", "go live", "leave", "block", "archive", "deactivate", "close account", "cancel subscription", "cancel plan", "cancel order", "apply", "register", "sign up", "enroll", "book", "reserve", "make public", "follow", "vote", "claim", "autopay", "auto pay", "auto renew", "auto-renew"]
  static func wary(_ s: String) -> Bool { let t = tight(s), n = norm(s); return ["是", "好", "好的"].contains(t) || waryCJK.contains { t.contains($0) } || waryEN.contains { word($0, in: n) } }

  // 到哪都无害的按钮，要整句对得上才算（“关闭”可以，“关闭账户”不行）
  static let harmless: Set<String> = Set(["取消", "关闭", "關閉", "关闭窗口", "关闭标签页", "返回", "后退", "前进", "上一页", "下一页", "上一步", "更多", "展开", "收起", "搜索", "查找", "筛选", "排序", "刷新", "重新载入", "全选", "拷贝", "复制", "新建", "新标签页", "新建标签页", "菜单", "详情", "查看", "显示", "隐藏", "放大", "缩小", "最小化", "播放", "暂停", "静音", "帮助", "保存", "存储", "合并后居中", "查找与替换", "查找和替换", "删除线", "新建文件夹", "以后", "稍后", "以后再说", "跳过", "知道了",
    "キャンセル", "閉じる", "戻る", "進む", "前へ", "次のページ", "もっと見る", "検索", "コピー", "メニュー", "詳細", "表示", "非表示", "保存", "あとで", "スキップ", "再読み込み",
    "cancel", "close", "close it", "close window", "close tab", "back", "go back", "forward", "previous", "next page", "previous page", "more", "expand", "collapse", "search", "find", "filter", "sort", "refresh", "reload", "copy", "select all", "new tab", "menu", "details", "view", "show", "hide", "zoom in", "zoom out", "minimize", "play", "pause", "mute", "help", "save", "merge and center", "merge & center", "find and replace", "find & replace", "strikethrough", "new folder", "later", "not now", "skip", "dismiss", "got it"].map(tight))
  static func isHarmless(_ s: String) -> Bool { let t = tight(s); return !t.isEmpty && harmless.contains(t) }

  // 放进确认框的字：压成一行、限长、引号换掉。名字是 App 和网页给的，不能让它冒充确认框自己的话
  static func say(_ s: String, _ n: Int = 40) -> String { let t = String(String.UnicodeScalarView(s.unicodeScalars.map { ["「", "」", "（", "）"].contains($0) ? "'" : $0.properties.generalCategory == .control || $0.properties.generalCategory == .format ? " " : $0 })).split(whereSeparator: \.isWhitespace).joined(separator: " "); return t.count > n ? t.prefix(n) + "…" : t }
  static func worst(_ a: Verdict, _ b: Verdict) -> Verdict { func rank(_ v: Verdict) -> Int { switch v { case .ok: return 0; case .ask(_, let w): return w ? 1 : 2; case .deny: return 3 } }; return rank(b) > rank(a) ? b : a }

  static let textRoles: Set<String> = ["TextField", "TextArea", "SearchField", "ComboBox"]
  static let blank: Set<String> = ["", "Window", "Group", "ScrollArea", "WebArea", "LayoutArea", "LayoutItem", "Unknown", "SplitGroup", "Sheet", "List", "Table", "Outline", "Canvas", "Toolbar", "TabGroup", "RadioGroup"]
  // 只是选中、勾上、展开，不会替人做决定
  static let passive: Set<String> = ["Row", "Cell", "Tab", "DisclosureTriangle", "CheckBox", "RadioButton", "Switch", "Toggle", "PopUpButton", "MenuButton", "Slider", "Incrementor", "ColorWell", "ScrollBar"]
  // 苹果菜单里的：按名字拦，因为右上角、右键里点到时只看得见名字
  static let system: Set<String> = Set(["关于本机", "系统设置", "系统偏好设置", "强制退出", "睡眠", "重新启动", "关机", "锁定屏幕", "退出登录", "about this mac", "system settings", "system preferences", "force quit", "sleep", "restart", "shut down", "lock screen", "log out", "このMacについて", "システム設定", "強制終了", "スリープ", "再起動", "システム終了", "画面をロック", "ログアウト", "apple"].map(tight))
  static func paste(_ c: Clip) -> Verdict { c.secret ? .deny("剪贴板里是密码管理器放的内容，不粘贴") : c.ours ? .ok : .ask("把你剪贴板里的内容粘进来，Claude 会看到", waive: false) }
  // 同一页里跳来跳去的“链接”（只差 # 后面）其实是按钮
  private static func leaves(_ u: URL?, _ page: URL?) -> Bool { func bare(_ x: URL?) -> String { x.map { String($0.absoluteString.prefix { $0 != "#" }) } ?? "" }; return ["http", "https"].contains(u?.scheme?.lowercased() ?? "") && bare(u) != bare(page) }
  static func press(_ x: Target, double: Bool = false, verb: String? = nil) -> Verdict { var t = x; if t.whole { t.names = [] }
    if hint(t.page) { return .deny(hintNo) }; if t.secure { return .deny("那是密码框，只能由机主自己来") }; if hostDenied(t.page) { return .deny("那一块是永久禁止的网站（交易、支付、密码类）") }
    let own = t.name, claim = t.label.isEmpty || tight(t.label) == tight(own) ? "" : "Claude 说它是「\(say(t.label))」", go = verb ?? (double ? "打开" : "点")
    let what = own.isEmpty ? (claim.isEmpty ? "一个没有名字的地方" : "一个读不出名字的地方，\(claim)") : "「\(say(own))」" + (claim.isEmpty ? "" : "（\(claim)）")
    if !t.found { return .ask("\(go)一个查不到是什么的地方\(claim.isEmpty ? "" : "，\(claim)")", waive: false) }
    if textRoles.contains(t.role) { return .ok } // 只是把光标放进去，或者双击选个词
    let menu = ["MenuItem", "MenuBarItem"].contains(t.role), chatty = t.web || isChat(t.app)
    if menu, t.names.contains(where: { let n = tight($0); return system.contains(n) || n.hasPrefix(tight("退出登录")) || n.hasPrefix(tight("log out")) }) { return .deny("苹果菜单里的（睡眠、锁屏、关机、系统设置）只由机主自己点") }
    if t.names.contains(where: isPaste) { return paste(t.clip ?? Clip()) }
    let link = t.role == "Link" && leaves(t.url, t.page)
    let safe = isHarmless(own) && (claim.isEmpty || isHarmless(t.label)) && t.names.allSatisfy { isHarmless($0) || !risky($0) } && !t.hints.contains { risky($0, link: true) }
    // 本机 App 里点一行、一格、一个标签页只是选中，内容里写着“订单”“已发送”不算数
    let pick = ["Row", "Cell", "Tab"].contains(t.role) && !t.web && !double
    if !safe, !pick {
      if let w = (t.names + [t.label]).lazy.compactMap({ why($0, link: link) }).first { return .ask("\(go)\(what)" + (tight(what).contains(tight(w)) ? "" : "，它还写着「\(w)」"), waive: false) }
      if let w = t.hints.lazy.compactMap({ why($0, link: true) }).first { return .ask("\(go)\(what)，它内部的名字里有「\(w)」", waive: false) } }
    if let u = t.url { switch u.scheme?.lowercased() ?? "" {
      case "http", "https": if hostDenied(u) { return .deny("那个链接通向永久禁止的网站（\(say(u.host ?? ""))）") }
      case "file": if double, !opensQuietly(u) { return .ask("打开文件「\(say(u.lastPathComponent, 80))」", waive: false) }
      default: return .ask("点\(what)，它会打开 \(say(u.scheme ?? "未知")) 类型的链接", waive: false) } }
    else if double, t.app.lowercased() == "com.apple.finder" { return .ask("打开\(what)（看不出是什么文件）", waive: false) }
    if menu { return t.role == "MenuBarItem" ? .ok : own.isEmpty ? .ask("\(go)\(what)", waive: false) : Safety.menu([own], app: t.app) } // 从右键菜单按坐标点的，和走菜单是一个规矩
    let none = blank.contains(t.role) && own.isEmpty
    if own.isEmpty, !none, !passive.contains(t.role) || chatty && t.role != "Row" { return .ask("\(go)\(what)", waive: false) } // 有这么个按钮，却不知道是什么
    if safe { return .ok }
    let firm = t.names.contains(where: wary) || wary(t.label)
    if t.dialog { return passive.contains(t.role) && !firm ? .ok : .ask("在对话框里\(go)\(what)", waive: false) }
    if !t.web, isPlain(t.app) { return .ok }
    if link || passive.contains(t.role) && !(chatty && (firm || t.role == "Switch") && !pick) { return .ok } // 网页和聊天里的开关一拨就生效（私密账号、两步验证），不像勾选框还要再点保存
    return .ask("\(go)\(what)", waive: !firm && (!none || !chatty)) } // 聊天和网页里读不出是什么的，每次都问：那可能就是发送按钮
  static func hover(_ t: Target) -> Verdict { hint(t.page) ? .deny(hintNo) : t.secure ? .deny("那是密码框，只能由机主自己来") : hostDenied(t.page) ? .deny("那一块是永久禁止的网站（交易、支付、密码类）") : .ok }
  // 拖：两头都要看。访达里拖等于搬文件
  static func drag(_ a: Target, _ b: Target) -> Verdict { let to = "拖到「\(b.name.isEmpty ? "空白处" : say(b.name))」"; if a.app.lowercased() == "com.apple.finder" { return .ask("在访达里把「\(say(a.name))」\(to)，文件可能会被移走", waive: false) }
    if isChat(a.app) { return .ask("在聊天窗口里把「\(a.name.isEmpty ? "那里" : say(a.name))」\(to)，可能会发给别人", waive: false) }; if a.web { return worst(.ask("在网页里把「\(a.name.isEmpty ? "那里" : say(a.name))」\(to)", waive: true), worst(press(a, verb: "拖"), press(b, verb: "拖到"))) }
    return worst(press(a, verb: "拖"), press(b, verb: "拖到")) }
  // 把字打进一个指定的输入框
  static func type(_ t: Target, text: String) -> Verdict { if hint(t.page) { return .deny(hintNo) }; if t.secure { return .deny("密码框只能由机主自己输") }; if hostDenied(t.page) { return .deny("那一块是永久禁止的网站（交易、支付、密码类）") }
    if !t.edit, !textRoles.contains(t.role) { return .deny("那里不是输入框，不往里打字：在按钮上打空格等于按下它") }
    return text.contains("\n") ? newline(t) : .ok }
  // 换行：聊天和网页里可能就发出去了；笔记类 App 里嵌的编辑框（Obsidian 这种）多半只是换行，问一次就够
  private static func newline(_ t: Target) -> Verdict { let why = "输入带换行的文字，有的 App 一换行就发出去了"; return isChat(t.app) || isBrowser(t.app) ? .ask(why, waive: false) : t.web ? .ask(why, waive: true) : .ok }
  // 往光标所在的地方打字
  static func text(_ f: Focus, text: String, app: String) -> Verdict { let t = f.target; if hint(t.page) { return .deny(hintNo) }; if t.secure { return .deny("密码框只能由机主自己输") }; if hostDenied(t.page) { return .deny("那一块是永久禁止的网站（交易、支付、密码类）") }
    if f.text, text.contains("\t"), t.web || isBrowser(app) || isChat(app) { return .ask("输入带制表符的文字，会跳到下一个控件，后面的字可能按到按钮", waive: false) }
    if f.text { return text.contains("\n") ? worst(newline(t), key(Combo(mods: [], key: "return"), f, app: app, clip: Clip())) : .ok }
    return isPlain(app) && !t.web && !t.dialog ? .ok : .ask("打字，但光标不在输入框里，字母可能会变成快捷键", waive: false) }
  // 双击打开也不会执行什么的文件
  static func opensQuietly(_ u: URL) -> Bool { u.hasDirectoryPath && !["app", "pkg", "mpkg", "prefpane", "workflow", "action", "bundle", "plugin", "kext", "saver"].contains(u.pathExtension.lowercased()) || ["txt", "md", "rtf", "pdf", "png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "bmp", "csv", "tsv", "json", "log", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key", "mp3", "m4a", "wav", "mp4", "mov", "zip"].contains(u.pathExtension.lowercased()) }

  // titles 是菜单上真实的字，不是模型写的那几个字
  static func menu(_ titles: [String], app: String) -> Verdict { let item = titles.last ?? "", top = tight(titles.first ?? ""), n = tight(item), line = titles.map { say($0, 30) }.joined(separator: " > ")
    if app.lowercased() == "com.apple.finder", (titles.count > 1 ? Array(titles.dropFirst()) : titles).contains(where: { let x = tight($0); return ["打开", "open", "開く"].contains(where: x.hasPrefix) }) { return .ask("点菜单「\(line)」，会打开选中的文件", waive: false) }
    if isHarmless(item), !titles.dropFirst().dropLast().contains(where: { risky($0) }) { return .ok }
    if titles.dropFirst().contains(where: { risky($0) }) || (titles.count == 1 && risky(item)) { return .ask("点菜单「\(line)」", waive: false) }
    if n.hasPrefix("quit") || n.hasPrefix("退出") && !n.contains("全屏") || n.hasSuffix("終了") { return .ask("点菜单「\(line)」", waive: false) }
    if titles.dropLast().contains(where: { ["服务", "服務", "services", "サービス", "快速操作", "quickactions", "クイックアクション", "脚本", "script", "scripts", "スクリプト"].contains(tight($0)) }) { return .ask("点菜单「\(line)」（会交给别的程序去做）", waive: false) }
    if isPlain(app) { return .ok }
    if ["显示", "view", "表示", "格式", "format", "フォーマット", "窗口", "window", "ウインドウ", "ウィンドウ", "帮助", "help", "ヘルプ", "编辑", "edit", "編集"].contains(top) || isHarmless(item) { return .ok }
    if ["新建", "打开", "存储", "保存", "导出", "查找", "new", "open", "save", "export", "find", "新規", "開く", "書き出", "検索"].contains(where: n.hasPrefix) { return .ok }
    return .ask("点菜单「\(line)」", waive: true) }
  // 下拉框：选一个值不问，除非那个选项本身危险；按钮式的菜单里都是命令，按菜单判断
  // 网页和聊天里把范围选成“公开”“所有人”，等于把东西给别人看
  private static func exposes(_ s: String, _ app: String) -> Bool { (isBrowser(app) || isChat(app)) && (["公开", "公開", "所有人", "任何人", "陌生人"].contains { tight(s).contains($0) } || ["public", "everyone", "anyone"].contains { word($0, in: norm(s)) }) }
  static func choose(_ title: String, role: String, app: String) -> Verdict { role == "PopUpButton" ? risky(title) || exposes(title, app) ? .ask("选「\(say(title))」", waive: false) : .ok : menu([title], app: app) }
  static func isPaste(_ s: String) -> Bool { let t = tight(s); return t.count <= 24 && (["粘贴", "黏贴", "貼上", "貼り付け", "貼付", "ペースト"].contains { t.contains($0) } || t.hasPrefix("paste")) }

  // —— 按键：白名单，其余都问 ——
  static func combo(_ s: String) -> Combo? {
    let names = ["command": "cmd", "⌘": "cmd", "meta": "cmd", "super": "cmd", "option": "opt", "alt": "opt", "⌥": "opt", "control": "ctrl", "⌃": "ctrl", "⇧": "shift", "enter": "return", "↩": "return", "⏎": "return", "backspace": "delete", "⌫": "delete", "esc": "escape", "spacebar": "space", "pgup": "pageup", "pgdn": "pagedown"]
    var p = s.precomposedStringWithCompatibilityMapping.lowercased().filter { !$0.isWhitespace }.split(separator: "+", omittingEmptySubsequences: true).map { names[String($0)] ?? String($0) }
    guard let k = p.popLast(), !["cmd", "opt", "ctrl", "shift"].contains(k), Hand.codes[k] != nil, p.allSatisfy(["cmd", "opt", "ctrl", "shift"].contains) else { return nil }
    return Combo(mods: Set(p), key: k) }
  static func key(_ c: Combo, _ f: Focus, app: String, clip: Clip) -> Verdict {
    let m = c.mods, k = c.key, bare = m.isSubset(of: ["shift"]), t = f.target, finder = app.lowercased() == "com.apple.finder", plain = isPlain(app) && !t.web && !t.dialog
    if hint(t.page) { return .deny(hintNo) }; if t.secure { return .deny("密码框只能由机主自己输") }; if hostDenied(t.page) { return .deny("那一块是永久禁止的网站（交易、支付、密码类）") }
    if m.contains("cmd"), ["tab", "space", "`"].contains(k) || (k == "q" && m != ["cmd"]) { return .deny("不按系统级快捷键 \(c.text)") }
    // 在地址栏里：上下键、Tab 会去选候选，选中的那条（多半是浏览记录）就显示进地址栏；⇧ 加删除键会删掉一条记录
    if f.bar, !t.dialog, ["up", "down", "pageup", "pagedown", "tab"].contains(k) || m.contains("shift") && ["delete", "forwarddelete"].contains(k) { return .deny("在地址栏里不选候选、不删记录：要打开刚填的网址就按 return，不要了就按 escape") }
    func ask(_ why: String, waive: Bool = false) -> Verdict { .ask("按 \(c.text)" + (why.isEmpty ? "" : "（\(why)）"), waive: waive) }
    func hit(_ x: Target, _ how: String) -> Verdict { switch press(x) { case .ok: return .ok; case .deny(let w): return .deny(w); case .ask(_, let w): return ask("\(how)「\(say(x.name))」", waive: w) } }
    if ["left", "right", "up", "down", "pageup", "pagedown", "home", "end"].contains(k), m.isSubset(of: ["shift", "cmd", "opt"]) { return finder && m.contains("cmd") ? ask("在访达里可能会打开文件") : .ok }
    if k == "tab", m.isSubset(of: ["shift", "ctrl"]) { return .ok }; if k == "escape", m.isEmpty { return .ok }
    if k == "return" {
      if !bare { return ask("很多 App 里这样就发出去了") }; if f.bar, !t.dialog { return go(f.value) } // 浏览器自己弹的框里也有输入框，那不是地址栏
      if t.role == "MenuItem" { return hit(t, "会选中菜单里的") }
      if let b = f.fallback, t.role != "TextArea" { return hit(b, "等于点") }
      if t.dialog { return ask("会按下对话框的默认按钮") }
      if f.text { let note = t.role == "TextArea" && !isChat(app) && !finder && !isBrowser(app) // 笔记类 App 的大输入框，回车就是换行
        return f.search || plain || note && !t.web ? .ok : note ? ask("可能会提交", waive: true) : ask(isChat(app) ? "在聊天或邮件里可能会直接发出去" : finder ? "在访达里会改掉文件名" : "可能会提交") }
      return controls.contains(t.role) ? hit(t, "等于点") : plain ? .ok : ask(finder ? "在访达里是改名" : "可能会按下某个按钮") }
    if k == "space", bare { return f.text ? .ok : t.role == "MenuItem" || controls.contains(t.role) ? hit(t, "等于点") : plain ? .ok : ask("可能会按下某个按钮", waive: true) }
    if ["delete", "forwarddelete"].contains(k) { return f.text && !finder && m.isSubset(of: ["shift", "opt"]) || bare && app.lowercased() == "com.apple.calculator" ? .ok : ask("可能会删掉东西") }
    if m.contains("cmd"), m.isSubset(of: ["cmd", "shift"]) {
      if k == "v" { let v = paste(clip); if case .ask(let w, _) = v { return ask(w) }; return v }
      if k == "x" { return f.text ? .ok : ask("可能会移走东西") }; if k == "o", finder { return ask("在访达里会打开选中的文件") }
      if m == ["cmd"], ["a", "c", "z", "s", "f", "g", "n", "t", "o", "b", "i", "u", "l", "r", "h", "m", ",", "=", "-", "0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "[", "]"].contains(k) { return .ok }
      if ["z", "g", "s", "t", "=", "[", "]"].contains(k) { return .ok } // 重做、上一个、另存为、恢复标签页、放大、换标签页
      return ask("", waive: m == ["cmd"] && ["w", "e", "j", "k", "p"].contains(k)) }
    if k.count == 1, m.isSubset(of: ["shift", "opt"]) { return f.text || plain ? .ok : ask("网页和邮件里单个字母常是快捷键", waive: true) }
    if m == ["ctrl"], f.text, ["a", "e", "f", "b", "n", "p", "k"].contains(k) { return .ok }
    return ask("") }
  static let controls: Set<String> = ["Button", "Link", "CheckBox", "RadioButton", "MenuButton", "PopUpButton", "Tab", "Switch", "Toggle", "DisclosureTriangle"]
  struct Clip: Equatable { var ours = false, secret = false }

  // —— 网页 ——
  // 交易所、券商、银行、支付、密码：不看也不点。名单必然不全，所以别的网站第一次也都要问（见 Hand.page）
  static let deniedHosts: Set<String> = ["binance", "okx", "okex", "bybit", "bitget", "coinbase", "kraken", "kucoin", "mexc", "htx", "huobi", "tradingview", "exness", "interactivebrokers", "ibkr", "metatrader4", "metatrader5", "mql5", "bitflyer", "coincheck", "bitbank", "hyperliquid", "gmocoin", "sbisec", "monex", "matsui", "futunn", "moomoo", "tigerbrokers", "robinhood", "deribit", "dydx", "uniswap", "metamask", "phantom",
    "paypal", "alipay", "smbc", "mufg", "mizuho", "mizuhobank", "resona", "revolut", "paypay", "unionpay", "wallet", "1password", "bitwarden", "lastpass", "dashlane"]
  static let deniedParts = ["gate.io", "rakuten-sec", "kabu.com", "stripe.com", "pay.weixin", "pay.line", "pay.google", "pay.amazon", "wise.com", "passwords.google"]
  // 按网址的每一节对，不按“包含”：gitkraken.com 不是 kraken.com
  static func hostDenied(_ u: URL?) -> Bool { guard let h = u?.host?.lowercased() else { return false }; let bits = h.split { $0 == "." || $0 == "-" }.map(String.init)
    return bits.contains { deniedHosts.contains($0) || $0.contains("bank") } || deniedParts.contains { h == $0 || h.hasPrefix($0) || h.contains("." + $0) || h.contains($0 + ".") && $0.contains("-") } }
  // Chrome 地址栏底下弹出来的候选列表，是它自己的一张内部页。只认这一张，一字不差；设置、密码、扩展那些照旧不看不点。放行的意思只是“它开着的时候不用停手”，里面的字一个都不往外说
  static func hint(_ u: URL?) -> Bool { guard let u, u.scheme?.lowercased() == "chrome", u.user == nil, u.password == nil, u.port == nil else { return false }; return u.host?.lowercased() == "omnibox-popup.top-chrome" }
  static let hintNo = "那是地址栏的候选列表，里面有机主的浏览记录，不看也不点。要打开刚填的网址就按 return"
  enum Page: Equatable { case ok, site(String), deny(String) } // site：没问过的网站，先问
  static func page(_ u: URL?) -> Page { guard let u else { return .deny("还认不出这是哪个网页，等它打开后再看") }; let s = u.scheme?.lowercased() ?? "", all = u.absoluteString.lowercased()
    if ["about:blank", "about:newtab", "about:home"].contains(all) || ["chrome://newtab", "chrome://new-tab-page", "edge://newtab", "favorites://", "brave://newtab"].contains(where: all.hasPrefix) { return .ok }
    guard s == "http" || s == "https", let h = u.host?.lowercased(), !h.isEmpty else { return .deny("这类页面不看也不点（\(s)\(["chrome", "edge", "brave"].contains(s) ? "://" + (u.host ?? "") : "")）") }
    return hostDenied(u) ? .deny("\(h) 在永久禁止名单里（交易、支付、密码类）") : .site(h) }
  // 地址栏里按回车：纯搜索词放行，像网址的一律先问；太长的也问，免得把看到的内容拼进去带走
  static func go(_ text: String) -> Verdict { let t = text.trimmingCharacters(in: .whitespacesAndNewlines); if t.isEmpty { return .ok }
    let low = String(norm(t).filter { !$0.isWhitespace }).replacingOccurrences(of: "。", with: ".")
    if let c = low.range(of: "^[a-z][a-z0-9+.-]*:", options: .regularExpression), !low.hasPrefix("http:"), !low.hasPrefix("https:"), low.range(of: "^(localhost|[a-z0-9-]+(\\.[a-z0-9-]+)+):[0-9]+(/|$)", options: .regularExpression) == nil { return .deny("地址栏里不打开 \(say(String(low[c]))) 这类地址") }
    let webby = low.contains { ".:/\\@".contains($0) } || low.hasPrefix("localhost")
    if !webby { return t.count > 200 ? .ask("用一段很长的文字搜索", waive: false) : .ok }
    // 名单里的网站换着花样写也认：把每一段都当网址查一遍
    for w in [low] + norm(t).replacingOccurrences(of: "。", with: ".").split(whereSeparator: \.isWhitespace).map(String.init) { let u = URL(string: w.hasPrefix("http") ? w : "https://" + w); if hostDenied(u) { return .deny("\(say(u?.host ?? w)) 在永久禁止名单里") } }
    return .ask("在地址栏里打开「\(say(t, 300))」", waive: false) }

  // 换行的各种写法都算换行：在聊天和网页里一换行就可能发出去。U+0003 是小键盘回车，网页表单实测会直接提交。
  // 其余控制字符和代表方向键、功能键的字符打出去等于按键，不是字，一律去掉
  static func lines(_ s: String) -> String { var t = s.replacingOccurrences(of: "\r\n", with: "\n"); for c in ["\r", "\u{2028}", "\u{2029}", "\u{85}", "\u{0B}", "\u{0C}", "\u{03}"] { t = t.replacingOccurrences(of: c, with: "\n") }
    return String(String.UnicodeScalarView(t.unicodeScalars.filter { $0 == "\n" || $0 == "\t" || $0.properties.generalCategory != .control && !(0xF700...0xF747).contains($0.value) })) }
}

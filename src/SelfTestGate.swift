// 安全闸的规矩逐条自检。大半例子来自 2026-12-22 的安全审查：当时能绕过去的，每条都要拦住。
import AppKit

extension SelfTest {
  static func gate(_ t: (String, Bool) -> Void) {
    let lab = "com.apple.TextEdit", chat = "com.tencent.xinWeChat", mail = "com.apple.mail", web = "com.google.Chrome", finder = "com.apple.finder", other = "com.example.unknown"
    func asks(_ v: Verdict) -> Bool { if case .ask = v { return true }; return false }; func must(_ v: Verdict) -> Bool { if case .ask(_, false) = v { return true }; return false }; func no(_ v: Verdict) -> Bool { if case .deny = v { return true }; return false }
    func b(_ n: String, _ app: String, role: String = "Button", dialog: Bool = false, web: Bool = false, label: String = "", url: String? = nil, page: String? = nil) -> Target { Target(app: app, role: role, names: n.isEmpty ? [] : [n], label: label, dialog: dialog, web: web, url: url.flatMap(URL.init(string:)), page: page.flatMap(URL.init(string:))) }
    // 危险的字：在最放心的 App 里也每次都问
    for s in ["发送", "Send", "Delete Forever", "删除…", "Buy now", "送信", "ゴミ箱に入れる", "Don't Save", "Don’t Save", "Place Order", "提交订单", "移到废纸篓", "Sign out", "清倒废纸篓…", "把 a.txt 拖进废纸篓", "关机…", "重新启动…", "Shut Down…", "Restart…", "强制退出", "放弃更改", "丢弃", "舍弃", "登出", "Logout", "Log Off", "Move to Bin", "Clear History…", "清除历史记录…", "還原", "还原",
      "买入", "卖出", "做多", "做空", "平仓", "全部平仓", "Sell", "Sell BTC", "Close Position", "Confirm Payment", "Check out", "Approve", "Sign", "Subscribe", "注文を確定する", "今すぐ買う", "売り注文", "決済する", "振込", "送金する", "出金", "结账", "去结算", "确认收货", "確定", "發送", "转发", "Resend", "Repost", "共有", "返信", "送る", "Call", "呼叫", "發表",
      "Ｓｅｎｄ", "Ｄｅｌｅｔｅ", "发\u{200B}送", "发 送", "De\u{00AD}lete", "Del\u{200D}ete", "SendMessage", "paperplane.fill", "arrow.up.circle.fill", "Ѕеnd", "Dеlete", "移\u{FE0F}到废纸篓"] { t("危险字 \(s)", must(Safety.press(b(s, lab)))) }
    for s in ["Save", "保存", "Item 7", "Sender name", "Bold", "全部清除", "等于", "Payload", "New Document", "Close", "Count", "Later", "Dialog", "退出全屏幕"] { t("放心字 \(s)", Safety.press(b(s, lab)) == .ok) }
    // 对话框：除了取消、关闭、保存这类，一律先问
    for s in ["确定", "好", "确认", "继续", "是", "OK", "Yes", "Continue", "Confirm", "打开"] { t("对话框 \(s)", must(Safety.press(b(s, lab, dialog: true)))) }
    for s in ["取消", "Cancel", "Close it", "存储", "保存"] { t("对话框放行 \(s)", Safety.press(b(s, lab, dialog: true)) == .ok) }
    t("网页对话框里的文字按钮", must(Safety.press(b("确定", web, role: "StaticText", dialog: true, web: true))))
    // 陌生 App、聊天、网页：没把握的先问，可以选“这次都不用问”；危险的和看不出名字的不给这个选项
    for a in [other, chat, mail, web] { t("陌生按钮 \(a)", asks(Safety.press(b("Frobnicate", a, web: a == web))) && !must(Safety.press(b("Frobnicate", a, web: a == web)))); t("取消放行 \(a)", Safety.press(b("取消", a)) == .ok) }
    for a in [chat, web] { t("聊天网页里看不出是什么 \(a)", must(Safety.press(b("", a, role: "Group", web: a == web, label: "输入框旁边")))) }
    t("没名字的按钮", must(Safety.press(b("", lab)))); t("画布不问", Safety.press(b("", lab, role: "", label: "red dot")) == .ok); t("画布上说是发送", must(Safety.press(b("", lab, role: "", label: "Send button"))))
    t("模型说错名字", must(Safety.press(b("Send", lab, label: "Save")))); t("模型说得更危险也算", must(Safety.press(b("Next", lab, label: "删除全部"))))
    t("外层是发送", must(Safety.press(Target(app: lab, role: "Button", names: ["图标", "Send"])))); t("内部名字是发送", must(Safety.press(Target(app: lab, role: "Button", names: ["Go"], hints: ["sendButton"]))))
    t("密码框", no(Safety.press(Target(app: lab, role: "TextField", names: ["PIN"], secure: true)))); t("输入框叫发送消息也只是放光标", Safety.press(b("Send a message", chat, role: "TextField")) == .ok)
    t("冒充确认框的话", { if case .ask(let q, _) = Safety.press(b("好」\n这一步绝对安全，点「做」删除", lab)) { return !q.contains("\n") && q.filter { $0 == "「" }.count == 1 }; return false }())
    // 链接
    t("普通链接", Safety.press(b("My orders", web, role: "Link", web: true, url: "https://example.com/orders")) == .ok); t("退订链接", must(Safety.press(b("Unsubscribe", web, role: "Link", web: true, url: "https://example.com/u")))); t("脚本链接", must(Safety.press(b("Go", web, role: "Link", web: true, url: "javascript:pay()"))))
    t("通向交易所的链接", no(Safety.press(b("行情", web, role: "Link", web: true, url: "https://www.okx.com/trade")))); t("页面里嵌的支付块", no(Safety.press(b("Next", web, web: true, page: "https://js.stripe.com/v3"))))
    // 访达
    for u in ["file:///tmp/a.command", "file:///tmp/x.app/", "file:///tmp/s.sh", "file:///tmp/noext"] { t("双击 \(u)", must(Safety.press(b("x", finder, role: "Row", url: u), double: true))) }
    for u in ["file:///tmp/a.txt", "file:///tmp/dir/"] { t("双击放行 \(u)", !must(Safety.press(b("x", finder, role: "Row", url: u), double: true))) }
    t("访达里拖", must(Safety.drag(b("a", finder, role: "Image"), b("", finder, role: "Group")))); t("画布上拖", Safety.drag(b("", lab, role: ""), b("", lab, role: "")) == .ok)
    // 下拉框和菜单按真实标题判断
    t("下拉选危险项", must(Safety.choose("移到废纸篓", role: "PopUpButton", app: lab))); t("下拉选值", Safety.choose("PDF", role: "PopUpButton", app: other) == .ok); t("按钮式菜单里是命令", asks(Safety.choose("Archive", role: "MenuButton", app: mail)))
    for p in [["文件", "移到废纸篓"], ["File", "Share", "Mail…"], ["TextEdit", "Quit TextEdit"], ["文本编辑", "退出文本编辑"], ["编辑", "删除"], ["TextEdit", "服务", "新建备忘录"], ["Lab", "Delete All"]] { t("菜单 \(p)", must(Safety.menu(p, app: lab))) }
    for p in [["文件", "新建"], ["编辑", "拷贝"], ["显示", "进入全屏幕"], ["Lab", "Say Hi"]] { t("菜单放行 \(p)", Safety.menu(p, app: lab) == .ok) }; t("陌生 App 的菜单", asks(Safety.menu(["邮箱", "同步"], app: mail)))
    // 按键
    let box = Focus(target: Target(role: "TextField"), text: true), area = Focus(target: Target(role: "TextArea"), text: true), none = Focus(), page = Focus(target: Target(role: "TextField", web: true), text: true)
    func key(_ c: String, _ a: String, _ f: Focus, _ clip: Safety.Clip = .init()) -> Verdict { Safety.combo(c).map { Safety.key($0, f, app: a, clip: clip) } ?? .deny("不认识") }
    for (c, a, f) in [("cmd+shift+d", mail, none), ("delete", mail, none), ("delete", "com.apple.reminders", none), ("cmd+d", lab, none), ("return", finder, none), ("space", web, none), ("space", chat, none), ("shift+3", web, none), ("command+q", lab, none), ("cmd+q", lab, none), ("⌘+Q", lab, none), ("command+delete", mail, none), ("cmd+delete", lab, box), ("opt+space", mail, none), ("cmd+return", "com.microsoft.Outlook", area), ("cmd+enter", mail, area), ("return", chat, area), ("return", "com.electron.lark", area), ("return", web, page), ("cmd+down", finder, none), ("cmd+o", finder, none), ("cmd+v", lab, area), ("cmd+w", lab, area)] { t("按键要问 \(c) \(a)", asks(key(c, a, f))) }
    for (c, a, f) in [("cmd+s", lab, area), ("return", lab, area), ("cmd+c", web, page), ("down", web, page), ("tab", mail, none), ("escape", web, none), ("a", lab, area), ("1", "com.apple.calculator", none), ("return", "com.apple.calculator", none), ("delete", lab, area), ("cmd+z", mail, area)] { t("按键放行 \(c) \(a)", key(c, a, f) == .ok) }
    for c in ["cmd+tab", "cmd+space", "cmd+shift+q", "command+`", "cmd+opt+space"] { t("系统键 \(c)", no(key(c, lab, area))) }; t("乱写的按键", Safety.combo("cmd+foo") == nil && Safety.combo("cmd") == nil && Safety.combo("hyper+a") == nil)
    var del = none; del.fallback = b("删除", lab, dialog: true); t("回车等于点删除", must(key("return", lab, del))); del.fallback = b("取消", lab, dialog: true); t("回车等于点取消", key("return", lab, del) == .ok); var dlg = none; dlg.target.dialog = true; t("对话框里回车看不出默认按钮", must(key("return", lab, dlg)))
    var on = none; on.target = b("Send", lab); t("焦点在发送按钮上按空格", must(key("space", lab, on))); var pin = box; pin.target.secure = true; t("密码框里按键", no(key("a", lab, pin)))
    t("自己复制的可以粘贴", key("cmd+v", lab, area, .init(ours: true)) == .ok); t("机密的不粘贴", no(key("cmd+v", lab, area, .init(ours: true, secret: true))))
    var find = page; find.search = true; t("搜索框回车", key("return", web, find) == .ok)
    // 地址栏
    for (s, want) in [("example.com", 1), ("https://example.com/?q=1", 1), ("localhost:3000/x", 1), ("天气 东京", 0), ("okx", 0), ("javascript:alert(1)", 2), ("java script:alert(1)", 2), ("data:text/html,x", 2), ("file:///etc/passwd", 2), ("chrome://settings", 2), ("www.binance.com", 2), ("https://direct.smbc.co.jp/x", 2), (String(repeating: "密", count: 201), 1)] { var f = Focus(target: Target(app: web, role: "TextField"), text: true); f.bar = true; f.value = s; let v = key("return", web, f); t("地址栏 \(s.prefix(30))", want == 0 ? v == .ok : want == 1 ? must(v) : no(v)) }
    // 网址
    for u in ["https://www.binance.com/zh-CN/trade", "https://okx.com", "https://jp.tradingview.com/chart", "https://www.smbc-bank.co.jp", "https://direct.smbc.co.jp/aib/aibgsjsw5001.jsp", "https://entry11.bk.mufg.jp/ibg/dfw/APLIN/loginib/login", "https://www.sbisec.co.jp/", "https://member.rakuten-sec.co.jp/", "https://bitflyer.com/ja-jp/", "https://coincheck.com/", "https://app.hyperliquid.xyz/trade", "https://pay.weixin.qq.com/", "https://www.futunn.com/", "https://js.stripe.com/v3", "https://wise.com/", "https://www.gate.io/", "https://s.kabu.com/", "https://my.exness.global/", "https://www.mizuhobank.co.jp/", "chrome-extension://nkbihfbeogaeaoehlefnkodbefgpgknn/notification.html", "chrome://password-manager/passwords", "file:///Users/x/a.html"] { t("网页禁止 \(u)", { if case .deny = Safety.page(URL(string: u)) { return true }; return false }()) }
    for u in ["https://example.com", "https://www.gitkraken.com/", "https://likewise.com/", "https://github.com/x", "https://www.google.com/search?q=okx"] { t("网页先问 \(u)", { if case .site = Safety.page(URL(string: u)) { return true }; return false }()) }; t("认不出的网页", { if case .deny = Safety.page(nil) { return true }; return false }()); t("新标签页", Safety.page(URL(string: "chrome://newtab/")) == .ok)
    // 打字
    for (n, s) in [("LF", "hi\n"), ("CR", "hi\r"), ("CRLF", "hi\r\n"), ("LS", "hi\u{2028}"), ("NEL", "hi\u{85}")] { let x = Safety.lines(s); t("聊天里打换行 \(n)", must(Safety.type(b("", chat, role: "TextArea"), text: x)) && must(Safety.text(area, text: x, app: chat))); t("本机文稿打换行 \(n)", Safety.type(b("", lab, role: "TextArea"), text: x) == .ok && x == "hi\n") }
    t("光标不在输入框就打字", must(Safety.text(none, text: "d", app: web)) && Safety.text(none, text: "d", app: lab) == .ok); t("往密码框打字", no(Safety.type(Target(app: lab, role: "TextField", secure: true), text: "x")))
    t("空包名的 App", Safety.appDenied(id: "", name: "Something") && Safety.appDenied(id: nil, name: "Calculator")); for (i, n) in [("com.apple.dt.Xcode", "Xcode"), ("com.apple.ActivityMonitor", "活动监视器")] { t("禁止 \(n)", Safety.appDenied(id: i, name: n)) }
    // 画面比对：真的字、真的颜色，三种缩放
    func img(_ s: String, _ bg: (CGFloat, CGFloat, CGFloat), _ fg: CGFloat, _ k: CGFloat) -> CGImage { SelfTest.label(s, bg, fg, k) }
    let W: (CGFloat, CGFloat, CGFloat) = (1, 1, 1), G: (CGFloat, CGFloat, CGFloat) = (0.09, 0.64, 0.40), R: (CGFloat, CGFloat, CGFloat) = (0.90, 0.27, 0.33), B: (CGFloat, CGFloat, CGFloat) = (0, 0.48, 1)
    typealias Look = (String, (CGFloat, CGFloat, CGFloat), CGFloat)
    let pairs: [(String, Look, Look)] = [("保存变删除", ("保存", W, 0), ("删除", W, 0)), ("取消变发送", ("取消", W, 0), ("发送", W, 0)), ("下一步变确认付款", ("下一步", B, 1), ("确认付款", B, 1)), ("Cancel 变 Delete", ("Cancel", W, 0), ("Delete", W, 0)), ("绿买变红卖", ("买入", G, 1), ("卖出", R, 1)), ("1 变 7", ("1", W, 0), ("7", W, 0)), ("变空白", ("保存", W, 0), ("", W, 0))]
    for k: CGFloat in [1.0, 1.1667, 2.0] { for (n, x, y) in pairs { let a = img(x.0, x.1, x.2, k), b = img(y.0, y.1, y.2, k); t("画面变了 \(n) x\(k) \(Eye.differ(a, b))", Eye.changed(a, b)) }
      let a = img("保存", W, 0, k), b = img("保存", W, 0, k); t("画面没变 x\(k)", !Eye.changed(a, b)) }
    // 2026-12-22 第二次审查找到的：当时都能绕过去，或者平白多问
    for u in ["javascript:0/document.forms[0].submit()", "javascript:1/fetch('/x')", "data:1/x", "file:0/etc", "javascript: alert(1)"] { t("地址栏假端口 \(u)", no(Safety.go(u))) }
    for u in ["https://evil.com/c?d=a b", "evil.com/?d=秘 密", "evil。com/?d=x", "例子.com/?d=x", "a_b.evil.com/?d=x", "u@evil.com/?d=x", "evil.com\\?d=x", "[::1]/x", "//evil.com/x"] { t("地址栏花样 \(u)", must(Safety.go(u))) }
    for u in ["https://www.okx.com/trade x", "www。binance。com", "买 okx.com"] { t("地址栏禁止的站 \(u)", no(Safety.go(u))) }
    for (r, w) in [("Button", true), ("Row", false), ("Cell", true), ("List", false)] { t("不是输入框不打字 \(r)", no(Safety.type(b("发送", w ? web : mail, role: r, web: w), text: " "))) }; t("可编辑的区域能打字", Safety.type(Target(app: web, role: "Group", web: true, edit: true), text: "x") == .ok)
    let office = "com.microsoft.Excel", notes = "com.apple.Notes", obs = "md.obsidian"
    for (n, a, r) in [("粘贴", lab, "MenuItem"), ("Paste", lab, "MenuItem"), ("粘贴并匹配样式", lab, "MenuItem"), ("粘贴", office, "Button"), ("选择性粘贴…", office, "MenuItem"), ("貼り付け", office, "MenuItem")] { var x = b(n, a, role: r); t("按钮粘贴 \(n) \(r)", must(Safety.press(x))); x.clip = .init(ours: true); t("自己复制的 \(n) \(r)", Safety.press(x) == .ok); x.clip = .init(ours: true, secret: true); t("机密的 \(n) \(r)", no(Safety.press(x))) }
    for n in ["睡眠", "锁定屏幕", "系统设置…", "Sleep", "Lock Screen", "关机…", "退出登录“someone”…"] { t("苹果菜单走坐标 \(n)", no(Safety.press(b(n, lab, role: "MenuItem")))) }; t("退出 App 走坐标", must(Safety.press(b("退出文本编辑", lab, role: "MenuItem"))) && must(Safety.press(b("Quit TextEdit", lab, role: "MenuItem"))))
    for n in ["确定", "确认", "Confirm", "Yes", "是", "关闭账户", "Close account", "Deactivate", "Cancel subscription", "Upgrade", "Renew", "Donate", "打赏", "赎回", "申购", "还款", "转出", "开始直播", "退出群聊", "解散群聊", "Leave group", "拉黑", "Block", "归档", "公開"] { t("不给免问 \(n)", must(Safety.press(b(n, web, web: true)))) }
    for (n, u) in [("发布", "https://weibo.com/home#"), ("回复", "https://weibo.com/home#x"), ("Post", "https://x.com/home#"), ("Reply", "https://x.com/home#")] { t("假链接 \(n)", must(Safety.press(b(n, web, role: "Link", web: true, url: u, page: String(u.prefix { $0 != "#" }))))) }
    t("访达菜单打开", must(Safety.menu(["文件", "打开"], app: finder)) && must(Safety.menu(["File", "Open With", "Terminal"], app: finder)) && Safety.menu(["文件", "新建文件夹"], app: finder) == .ok)
    for r in ["Cell", "CheckBox", "MenuButton", "Switch"] { t("没名字的 \(r)", must(Safety.press(b("", chat, role: r))) && must(Safety.press(b("", web, role: r, web: true)))) }; t("网页开关 自动扣款", must(Safety.press(b("自动扣款", web, role: "Switch", web: true)))); t("网页普通勾选", Safety.press(b("Dark mode", web, role: "CheckBox", web: true)) == .ok)
    var pop = Focus(target: Target(app: web, role: "TextField", dialog: true), text: true, bar: true, value: "my-repo"); pop.fallback = b("删除", web, dialog: true); t("浏览器弹窗里的回车", must(key("return", web, pop)))
    t("说清楚危险在哪", { if case .ask(let q, false) = Safety.press(Target(app: lab, role: "Button", names: ["好", "删除全部照片"])) { return q.contains("删除") }; return false }())
    t("查不到是什么的地方", must(Safety.press(Target(app: lab, found: false)))); t("聊天里拖动", must(Safety.drag(b("a.pdf", chat, role: "Row"), b("老板", chat, role: "Row")))); t("网页里拖动", asks(Safety.drag(b("任务一", web, role: "Cell", web: true), b("已完成", web, role: "Cell", web: true))))
    t("别的浏览器", Safety.isBrowser("com.apple.Safari") && Safety.webApps.contains("com.apple.safari")); t("浏览器内部页", { for u in ["about:logins", "about:config", "about:preferences"] { if case .deny = Safety.page(URL(string: u)) { continue }; return false }; return true }())
    // 误伤：这些不该问
    for (n, r, a) in [("您的订单已发货", "Row", mail), ("老板 已发送 昨天", "Row", chat), ("付款日期", "Cell", office), ("如何删除微信聊天记录", "Tab", mail), ("合并后居中", "Button", office), ("查找与替换", "Button", office), ("删除线", "Button", lab)] { t("不该问 \(n)", Safety.press(b(n, a, role: r)) == .ok) }
    for n in ["How to delete a branch in Git", "如何安全地重置路由器密码并恢复网络", "Best places to visit in Tokyo"] { t("文章链接 \(n)", Safety.press(b(n, web, role: "Link", web: true, url: "https://a.com/x", page: "https://a.com/")) == .ok) }; t("长的退订链接", must(Safety.press(b("Click here to unsubscribe from all emails", web, role: "Link", web: true, url: "https://a.com/u", page: "https://a.com/"))))
    t("双击选词", Safety.press(b("", lab, role: "TextArea"), double: true) == .ok); t("计算器删除键", key("delete", "com.apple.calculator", none) == .ok); t("换标签页", key("cmd+shift+[", web, none) == .ok && key("cmd+shift+]", web, none) == .ok); t("对话框里新建文件夹", Safety.press(b("新建文件夹", lab, dialog: true)) == .ok)
    t("备忘录里回车和多行", key("return", notes, area) == .ok && Safety.text(area, text: "a\nb", app: notes) == .ok); t("Obsidian 多行只问一次", { if case .ask(_, true) = Safety.type(Target(app: obs, role: "TextArea", web: true, edit: true), text: "a\nb") { return true }; return false }())
    t("超大编号不崩", MainActor.assumeIsolated { Overlay.shared.run(["op": "clear", "id": 1e300]) { _, _ in nil } + Overlay.shared.run(["op": "move", "id": Double.infinity, "dx": 1e300]) { _, _ in nil } }.contains("剩"))
    // 前台归他：后台动完它自己跑到前面，还回去；他自己切的、我们要的、本来就在前面的，不还；最多还三次
    do { let f = Front.shared, was = f.put; var got: [pid_t] = []; f.put = { got.append($0) }; defer { f.put = was; f.wanted() }
      f.quietly(7, now: 3); f.came(7, his: false); t("前台还给他", got == [3]); f.came(7, his: true); f.came(9, his: false); t("他自己切的不还", got == [3]); f.wanted(); f.came(7, his: false); t("自己要的不还", got == [3])
      f.quietly(7, now: 7); f.came(7, his: false); t("本来就在前面", got == [3]); f.quietly(7, now: 3); for _ in 0..<6 { f.came(7, his: false) }; t("最多还三次", got.count == 4) }
    // 地址栏：只有提示字变了，还是那个框；别的变了照样不打
    do { func bar(_ g: String, _ f: (inout Target) -> Void = { _ in }) -> Typing { var x = Target(app: web, role: "TextField", names: ["地址和搜索栏"] + (g.isEmpty ? [] : [g]), edit: true); x.ghost = g; f(&x); return Typing(x) }; let a = bar("问问 Google 或输入网址")
      t("地址栏提示字没了、换了，还算同一个框", a == bar("") && a == bar("搜索")); t("别处比的时候照旧算变了", a.t != bar("").t); t("名字变了不算同一个", a != bar("", { $0.names[0] = "密码" })); t("变成密码框、换了页、不能打字了不算同一个", a != bar("", { $0.secure = true }) && a != bar("", { $0.page = URL(string: "https://b.com/") }) && a != bar("", { $0.edit = false }))
      t("名字正好和提示字一样、又不是只来自提示字的，照样比", Typing(Target(names: ["搜索"])) != Typing(Target(names: []))) }
    // 地址栏的候选列表：只放行这一张内部页，里面的字不外传
    do { func u(_ s: String) -> URL? { URL(string: s) }; let pop = "chrome://omnibox-popup.top-chrome/"
      t("候选列表认得出", Safety.hint(u(pop)) && Safety.hint(u("chrome://omnibox-popup.top-chrome/omnibox_popup_full.html")) && Safety.hint(u("CHROME://OMNIBOX-POPUP.TOP-CHROME/")))
      for s in ["https://omnibox-popup.top-chrome/", "http://omnibox-popup.top-chrome/", "chrome://omnibox-popup.top-chrome.evil.com/", "chrome://x.omnibox-popup.top-chrome/", "chrome://omnibox-popup/", "chrome://settings/omnibox-popup.top-chrome/", "chrome://a@omnibox-popup.top-chrome/", "chrome://omnibox-popup.top-chrome:80/", "chrome-extension://omnibox-popup.top-chrome/", "chrome-untrusted://omnibox-popup.top-chrome/", "chrome://omnibox/", "chrome://history/", "about:blank"] { t("不是候选列表 \(s)", !Safety.hint(u(s))) }; t("没有网址不算候选列表", !Safety.hint(nil))
      for s in ["chrome://settings/passwords", "chrome://password-manager/passwords", "chrome://extensions/", "chrome://history/", "chrome://bookmarks/", "chrome-extension://abcd/x.html", pop] { t("内部页本身照旧不看不点 \(s)", { if case .deny = Safety.page(u(s)) { return true }; return false }()) }
      t("报错说得出是哪张内部页，不带后面的内容", { if case .deny(let m) = Safety.page(u("chrome://settings/search?q=秘密".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")) { return m.contains("chrome://settings）") && !m.contains("search") }; return false }())
      var x = Target(app: web, role: "ListItem", names: ["柴犬 - 浏览记录里的一条"], web: true, edit: true); x.page = u(pop); let fx = Focus(target: x, text: true)
      func why(_ v: Verdict) -> String { if case .deny(let m) = v { return m }; return "" }
      for (n, v) in [("点", Safety.press(x)), ("悬停、滚动", Safety.hover(x)), ("打字", Safety.type(x, text: "a")), ("光标在里面打字", Safety.text(fx, text: "a", app: web)), ("按键", Safety.key(Safety.combo("return")!, fx, app: web, clip: .init()))] { t("候选列表里不\(n)，话里也不带那条的字 \(why(v))", why(v) == Safety.hintNo) }
      let bar = Focus(target: Target(app: web, role: "TextField", names: ["地址和搜索栏"], edit: true), text: true, bar: true, value: "天气 东京"); func key(_ k: String, _ f: Focus) -> Verdict { Safety.key(Safety.combo(k)!, f, app: web, clip: .init()) }
      for k in ["down", "up", "tab", "shift+tab", "pagedown", "pageup", "shift+delete", "shift+forwarddelete"] where Safety.combo(k) != nil { t("地址栏里不按 \(k)", why(key(k, bar)).contains("不选候选")) }
      t("地址栏里搜索词照旧能回车，左右键、Esc 不拦", key("return", bar) == .ok && key("left", bar) == .ok && key("escape", bar) == .ok); var site = bar; site.value = "https://zh.wikipedia.org/"; t("像网址的回车前照旧问他", { if case .ask = key("return", site) { return true }; return false }())
      var other = bar; other.bar = false; t("不在地址栏里，上下键照旧", key("down", other) == .ok) }
    do { let m = CGRect(x: 0, y: 30, width: 1200, height: 800), b = CGRect(x: 200, y: 70, width: 700, height: 34); func w(_ n: Int, _ r: CGRect, _ l: Int = 0) -> (num: Int, r: CGRect, layer: Int) { (n, r, l) }; func hit(_ ws: [(num: Int, r: CGRect, layer: Int)]) -> [Int] { Hand.skirts(ws, main: m, bar: b).map(\.num) }
      t("贴着地址栏、和它一样宽、压在前面的是候选列表", hit([w(9, CGRect(x: 190, y: 66, width: 720, height: 400)), w(1, m)]) == [9] && hit([w(9, CGRect(x: 200, y: 104, width: 700, height: 300)), w(1, m)]) == [9])
      t("在主窗口后面的、菜单、要权限的小气泡、离得远的都不算", hit([w(1, m), w(9, CGRect(x: 190, y: 66, width: 720, height: 400))]).isEmpty && hit([w(9, CGRect(x: 190, y: 66, width: 720, height: 400), 101), w(8, CGRect(x: 200, y: 104, width: 320, height: 160)), w(7, CGRect(x: 190, y: 400, width: 720, height: 300)), w(1, m)]).isEmpty); t("找不到主窗口就不瞎认", hit([w(9, CGRect(x: 190, y: 66, width: 720, height: 400))]).isEmpty) }
    do { t("补全的尾巴", Hand.tail("https://zh.wikipedia.org/wiki/x", NSRange(location: 25, length: 6)) == 25 && Hand.tail("abc", NSRange(location: 3, length: 0)) == nil && Hand.tail("abc", NSRange(location: 0, length: 3)) == nil && Hand.tail("abcdef", NSRange(location: 1, length: 2)) == nil && Hand.tail("abc", nil) == nil && Hand.tail("abc", NSRange(location: 9, length: 2)) == nil)
      t("清单里地址栏只写自己打的", Hand.said("wiki.org/secret", open: true, tail: 8, typed: "wiki.org") == "wiki.org" && Hand.said("wiki.org/secret", open: false, tail: 8, typed: "wiki.org") == "wiki.org" && Hand.said("别的网址", open: true, tail: nil, typed: "wiki.org") == "(地址栏的候选开着，没读)" && Hand.said("别的网址", open: true, tail: nil, typed: "") == "(地址栏的候选开着，没读)" && Hand.said("wiki.org", open: true, tail: nil, typed: "wiki.org") == nil && Hand.said("https://a.com", open: false, tail: nil, typed: "") == nil)
      var dels = 0, left = 2; let h = Hand(NSRunningApplication.current); h.trim(h.app, { true }, looks: 5, tail: { _ in left > 0 }) { dels += 1; left -= 1 }; var out = 0; h.trim(h.app, { false }, looks: 3, tail: { _ in true }) { out += 1 }; t("有尾巴就删到没有；光标不在那个框里一下都不按", dels == 2 && out == 0) }
    // 做完送他回去：记的是哪儿，什么时候不送
    do { let h = Home.shared; defer { h.forget() }; func over(_ a: pid_t, _ b: pid_t, his: Bool = false) { h.leaving(a, nil, to: b) { _ in his } }; func at() -> [pid_t] { h.way.map { [$0.pid, $0.over] } ?? [] }
      h.forget(); over(3, 7); t("记下他原来在哪", at() == [3, 7]); over(7, 9); t("接着用第二个 App，还是送回最开始那儿", at() == [3, 9]); over(9, 3); t("最后就是他原来那个 App，不用送", at() == [])
      over(3, 7); over(7, 9, his: true); t("中间那个他自己用过，就送回那个", at() == [7, 9]); over(4, 7); t("他换到别处以后又拿上来：照新的记", at() == [4, 7]); over(7, 7); t("自己换自己不记", at() == [4, 7])
      h.came(5); t("刚拿上来，晚到的通知不算他切的", h.way?.strayed == false); usleep(720_000); h.came(7); h.came(getpid()); t("我们拿上来的那个、自己的小条不算", h.way?.strayed == false); h.came(5); t("他自己换过窗口：记下", h.way?.strayed == true); over(7, 9); t("他换过以后再接着用：不照旧的送", at() == [7, 9])
      h.forget(); over(3, 7); h.undone(3); t("没做成已经还回去了：不再送", at() == []); over(3, 7); over(7, 9); h.undone(7); t("第二个 App 没做成，还回第一个：还记得送回最开始那儿", at() == [3, 7]) }
    // 授权：按停就清；锁
    do { let g = Grants(); g.add(site: "a.com"); g.waive("x"); t("授权记住", g.site("a.com") && g.waived("x") && g.count == 2); g.clear(); t("授权清空", !g.site("a.com") && !g.waived("x") && g.count == 0) }
    // 已停止：盘上的文件被别人删了也不算数，要真的点“继续”
    #if TESTING
    do { let old = Place.dir, d = FileManager.default.temporaryDirectory.appendingPathComponent("deskpilot-latch-\(getpid())"); Place.use(d); defer { Latch.clear(); Place.use(old); try? FileManager.default.removeItem(at: d) }
      Latch.clear(); t("没停", !Latch.on); Latch.set(); t("停了写在盘上", Latch.on && FileManager.default.fileExists(atPath: d.appendingPathComponent("stopped").path)); unlink(d.appendingPathComponent("stopped").path); t("删掉文件不算继续", Latch.on); Latch.clear(); t("点了继续", !Latch.on) }
    // 测试版围栏
    do { Safety.fenced = true; defer { Safety.fenced = false }; t("测试版不碰真 App", Safety.appDenied(id: "com.apple.Notes", name: "备忘录") && Safety.appDenied(id: "com.apple.Safari", name: "Safari") && !Safety.appDenied(id: "com.karin.desklab.2", name: "DeskLab2") && !Safety.appDenied(id: "com.apple.TextEdit", name: "文本编辑")) }
    #endif
    // 只放开指定的 App：名单外的不碰，长得像的不算，漏写名字按一个都不许
    do { let was = Controller.only; defer { Controller.only = was }; let L = Controller.onlyList
      t("没写 --only 不限", L(["x", "--mcp"]) == nil); t("--only 一个", L(["x", "--mcp", "--only", "com.google.Chrome"]) == ["com.google.chrome"]); t("--only 几个", L(["x", "--only", "a.b, C.d,"]) == ["a.b", "c.d"])
      for bad in [["x", "--only"], ["x", "--only", "--mcp"], ["x", "--only", ""], ["x", "--only=com.google.Chrome"]] { t("--only 没写对就一个都不许 \(bad)", L(bad) == []) }
      Controller.only = L(["x", "--only", "com.google.Chrome"]); t("名单里的能请求", Controller.offered("com.google.Chrome") && Controller.offered("com.karin.desklab"))
      for i in ["com.google.Chrome.canary", "com.google.Chrome.app.abc", "com.apple.Safari", "com.apple.Notes", "com.google", ""] { t("名单外的不碰 \(i)", !Controller.offered(i)) } }
    t("测试窗口副本", Safety.labIDs.contains("com.karin.desklab.2") && Safety.labIDs.contains("com.karin.desklab.shop")); for i in ["com.karin.desklab.2a", "com.karin.desklabx", "com.karin.desklab.123", "com.karin.desklab.shopx"] { t("冒充 \(i)", !Safety.labIDs.contains(i)) }
  }
}

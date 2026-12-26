# DeskPilot

一个能随时打断的 Mac 桌面代理。你打字或说一句话，它读 App 的界面、滚动、点击、打字，做完再看一眼核对。

它主要解决的是**停得住、改得了口**。它正在往下滚列表，你说“停，往回一点，点第二个”，它当场停下，丢掉旧计划，照新的做。

用 Swift 写的，没有第三方库。

[English](README.md) / 简体中文

> **测试版。** 逻辑有大量模拟测试，但 2.0.2 还没用真麦克风、真鼠标和真 App 试过。它会操作你的电脑，先看[用之前要知道的](#用之前要知道的)。

## 两种用法

- **小窗**：按 `⇧⌥空格` 打开，再按一次说话。想步骤的是 Claude，走你自己登录好的 [Claude Code](https://docs.claude.com/zh-CN/docs/claude-code) 命令行。“往回一点”“点第二个”这类短口令在本机直接做，不问 Claude。
- **MCP 服务**：让 Claude Code 看到并操作你批准的 App。

## 打断它的时候会怎样

1. 一听到你开口，它就不再发新动作，这时还不知道你要说什么。
2. 你说的是“停”，旧任务就结束；说的是别的，就按新话改计划。
3. “往回一点”“点第二个”按现在看得见的行来算，不按刚才的。
4. 听不准你的意思时，话放进输入框，什么都不做。

它在用真鼠标时你一碰鼠标，它就让开。它只松开自己按下的键。

模拟里，从这句话识别完到点中约 0.16 秒。这不包括判断你说完、转成文字和等真 App 反应的时间。

## 它在屏幕的哪里干活

- 你要看的（“打开……”“给我看看……”），它把那个 App 放到最前面，做完留在那儿。
- 你只要一个答案的（“……等于多少”“查一下……”），它在你的窗口后面做。中途必须把 App 拿到前面才能打字的，做完送你回原来那扇窗。
- Chrome 地址栏弹出的候选列表里有你的浏览记录，截图里会涂成灰的，也不读里面的字。

## 用之前要知道的

- 它需要**辅助功能**权限来读界面和点击，需要**屏幕录制**权限给正在操作的窗口拍图。系统给的范围是所有 App，下面这些限制只靠 DeskPilot 自己的代码。
- 你批准过的窗口，里面的文字和截图会**发给 Claude**。
- 说的话在本机转成文字。第一次用可能会下载苹果的语音模型。
- 每个 App、每个新网站第一次用都会问你；发送、删除、付款、提交这类按钮也会问。
- 它不碰交易软件、银行和支付网站、密码管理器、终端、系统设置和密码框。这份名单靠名字和网址认，认不全。
- 这些检查防的是误操作，防不了恶意程序。
- 要停就点**停**，或者连按两次 `Esc`。

另有几个可选模式，会把你的声音和批准的窗口画面发给 OpenAI 或 Google，或把窗口图片发给 Agnes。你不提供对应的 API key、不在小窗里确认，它们就一直关着。

## 编译

需要 macOS 26、Apple 芯片的 Mac，和带 Swift 6 的 Xcode。

```bash
git clone https://github.com/karin-lin/desk-pilot.git
cd desk-pilot
bash build.sh          # 生成 build/DeskPilot.app 并签名，不启动
open -n build/DeskPilot.app
```

有 Apple Development 证书就用证书签；没有就用临时签名，每次重编后系统会重新要权限。

没有做过苹果公证，所以不提供编好的下载。

## 接进 Claude Code

先只放开一个 App：

```bash
claude mcp add deskpilot -- "$PWD/build/DeskPilot.app/Contents/MacOS/DeskPilot" --mcp --only com.google.Chrome
```

`--only` 后面写包名，几个就用逗号隔开，别的一律拒绝。不写的话，禁止名单以外的 App 它都能请求，不建议这样用。

权限算在启动它的程序头上，比如你的终端或编辑器。工具和错误码见 [docs/mcp-interface.zh-CN.md](docs/mcp-interface.zh-CN.md)。

## 安全地试一下打断

`testapp/` 能编出一个单独的 App，里面是一张假列表。任务循环是同一份代码，但所有动作只改这张列表。它动不了你的鼠标，不录屏，不联网，麦克风要你点了才开。

```bash
bash testapp/build.sh
open -n "testapp/build/DeskPilot 测试.app"
```

点“开始往下滚”，再点“当作说了”。

## 测试

```bash
bash offline/freeze/run.sh          # 几分钟
bash offline/freeze/run.sh full     # 在每一步都打断一次，M4 上约 13 分钟
python3 -I offline/freeze/mutate.py # 故意改坏代码，看测试抓不抓得到
bash offline/freeze/soak.sh         # 长跑：同一个小窗连做很多件事，随机打断
python3 -I offline/mcp_soak.py build/DeskPilot.app/Contents/MacOS/DeskPilot  # 接口压力，只发不动作的消息
```

测试在 macOS 沙盒里跑，窗口、事件和声音都是假的，碰不到真鼠标、屏幕、麦克风和网络。

测试说明不了的：

- 2.0.2 没有用真麦克风和真 App 验证过。更早的 1.4 在专用测试窗口里跑过 48 项真鼠标测试，过了 47 项，剩下那项停手了，没有误点。
- 开着连续看屏时，做事中途画面一变，会把当时那张发给 Claude 再核对一次，默认开着，每次约慢一两秒、多用额度。不想要就在菜单里关掉「看屏时边做边核对」。没开看屏、关了核对，或者在浏览器里，如果只有画面变了、界面文字没变，可能发现不了。

## 代码在哪

| 路径 | 做什么 |
|---|---|
| `src/Panel.swift` | 小窗、菜单栏、快捷键 |
| `src/Agent.swift`、`Brain.swift` | 任务循环、Claude 会话 |
| `src/Voice.swift` | 语音、断句、现在该谁说话 |
| `src/Reflex.swift` | 本机直接做的短口令 |
| `src/Hand.swift`、`Input.swift` | 读界面；唯一发键鼠的地方 |
| `src/Gate.swift`、`Safety.swift` | 确认和规则 |
| `src/MCP.swift`、`Controller.swift` | MCP 服务 |
| `offline/`、`testapp/` | 测试和测试 App |

## 许可证

[MIT](LICENSE)

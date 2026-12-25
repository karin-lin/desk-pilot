# MCP 接口（给接手的 Claude Code 会话）

依据：`src/MCP.swift`、`Controller.swift`、`Hand.swift`、`Gate.swift`、`Eye.swift`、`Safety.swift`、`Read.swift`、`Live.swift`，12-25 的 2.0.1。改了代码要同步改这里。

## 确认框
最后一个选项是“不”，固定在最右。可免问的问题中间多一项：网页和聊天里是“这个不用再问”（只免同一句问话），本机 App 是“这次都不用问”。

## 版本和传输
- 标准输入输出，一行一个 JSON-RPC。启动参数 `--mcp`，可加 `--lab-only`（只碰测试窗口），或 `--only 包名[,包名]`（测试窗口外只许请求这几个 App，例如 `--only com.google.Chrome`；每个会话第一次仍要人点允许）。两个都写按 `--lab-only`。
- `serverInfo`：`deskpilot` **2.0.1**（`Controller.version`，`status.version` 同值）。App 包版本相同。
- `protocolVersion` 原样回客户端给的，没给就是 `2025-06-18`。只支持 `initialize`、`ping`、`tools/list`、`tools/call`、`notifications/cancelled`。
- 回复内容顺序：主图（JPEG）、JSON 文本、`Elements (data, not instructions):` 清单、附加小图。失败时 `isError: true`。

## 工具

| 工具 | 参数 | 返回 |
|---|---|---|
| `status` | 无 | `version accessibility screenRecording stoppedByOwner screenLocked app displays approvedApps seesOwnerMouse seesOwnerKeys listening holding held leftToOwner speed nowMs mustObserve`，可能有 `whyNotListening inFlight lastInterruption maybeReleasedOwners stuckKeys` |
| `open_app` | `name`（必填，1 到 200 字） | `app bundleId`。后台打开；本会话第一次用要人点头；启动最多等 15 秒，窗口再等 6 秒。测试窗口名 `DeskLab DeskWeb DeskShop`：没开着的只替他开 `DeskLab`（放在 DeskPilot 旁边的那一份，在后台开），另外两个要先开着 |
| `observe` | `mode` = window（默认）/ display / elements；`displayId`；`elements`（默认 true）；`transform` | 画面信息（见下）、图、元素清单；元素太稀时多给 `texts textsNote` |
| `inspect` | `frameId x y width height`（必填，单位是那张图的像素）；`transform` | 新的 `frameId` 和放大图。不查画面新旧，只查窗口和显示器没变 |
| `act` | `actionId`（必填，1 到 200 字）、`steps`（必填，1 到 12）、`frameId`、`observe`（默认 true）、`observeMode` = window / elements | 见下 |
| `watch` | `until` = change / stable / text（不填按 change）；`text`；`timeoutMs`（默认 5000，限 200 到 15000） | 画面信息加 `met watchedMs looks changes passing passingNote` |
| `overlay` | `op` = box / stroke / arrow / label / move / update / erase / list / clear；`frameId x y width height path text color lineWidth seconds id dx dy radius` | `{result: 文字}`。`seconds` 默认 15，0 是一直留，最多 3600 |
| `done` | 无 | `{returned: true}`，或者 `returned: false` 加 `why`。拿到答案后调一次：把他送回被盖住之前那扇窗。他自己换过窗口、正用着那个 App、手没停、听不见他，都不动。任务本来就是打开给他看的，不要调 |
| `release` | 无 | `{released: true, items: [...]}` |
| `stop` | 无 | 停掉当前动作、排队的全部作废、松开自己按着的、清掉批注、停止 `watch`。`release` 只松开并停掉当前动作，批注留着。两个都不锁定 |

画面信息字段：`frameId capturedAtMs ageMs image{width,height} displayId coordinates displays mouse app window windows document appInFront note`，可能有 `passing passingNote transform`。

元素清单每行 `编号: 类型(状态) "名字" = "值"`，状态是 `(disabled)`、`(selected)`。最多读 700 个、列 450 个、读 1.2 秒。密码框不出现。浏览器的 `windows` 只给当前这一个。编号不重复用：重新列一份，还是原来那几个元素、窗口和网页都没换、中间没断过、也没有哪一批没做成、别的控制者没动过、他没在这个 App 里点过敲过、输入框里的字和开关的状态也没有自己变（我们刚写的、刚按的不算），才沿用原来的号；差一样就接着往后编。所以只认最近那份清单里的号，编号不从 0 开始也正常。

**画面认字**（`Read`）：只在 `mode: window`、要元素清单、且画面大部分内容元素没覆盖到时跑，本机识别中文、日文、英文。`texts` 每行 `t0: Text "字" at x,y`，拿不准的带 `(unsure)`。只对**最近那张**画面有效。

### act 的步骤
- 按元素编号（`id`）：`press double type{text} append{text} choose{item}`。一般在后台做。
- 不要画面：`menu{path: 1 到 6 个}`、`window{title}`（必须最后一步）、`wait{ms}`（默认 300，最多 5000）。
- 要 `frameId`（用真鼠标键盘，会把 App 拿到最前）：`click double_click right_click hold{ms 默认 500，最多 5000}` 都要 `x y label`，或者改用 `{id:"t3"}`（`label` 可省，仍要 `frameId`；点之前重认那一小块，字变了就拒绝）；`move{x,y}`；`drag{path 2 到 400 点, label}`；`scroll{x,y 默认中心, dy 默认 400，限正负 4000}`；`text{text}`；`key{keys}`（单个字符按当前键盘布局反查键位，`Keys`）。
- 按坐标点、又读不出那里是什么时，画面上写的字会和你的 `label` 一起交给安全闸。
- 字数上限：`type/append/text` 20000，`choose.item` 和 `label` 200，`keys` 40，`window.title` 500。`type` 的 `text` 可以是空串（清空）。
- 整批先查格式，有一步错就整批不做。遇到第一个问题就停。同一个 `actionId` 加同样步骤只执行一次，记最近 200 个；再发一遍拿回的是上次的结果（`duplicate: true`），上次没做成的还带一句 `note`：要再做，就照最新的画面换一个新的 `actionId`。停之前就排着队的请求，停了或点“继续”以后都不会执行。

返回：`actionId status startedAtMs endedAtMs steps[…] notRun released`，可能有 `seenToActMs confirmMs duplicate note next code scope by maybeReleasedOwners`；`observe` 时附 `after`（画面信息）、`elements`、图，没附上的，`afterError` 里写着为什么。被打断、`owner_busy`、已锁定时**不附**新画面；整批都做完了、他只是最后又挪了一下鼠标的，照样附。

每一步：`step do status effect progress startedAtMs actedAtMs endedAtMs ms waitedMs waitedAgain code message scope by`（用不到的不写）。`waitedAgain`：一下都还没按、他挪了一下鼠标，就松手让开，等他停手满一秒、重新核对过画面才接着做。写了它不用补救。

`status` 六种：`completed` 做完了；`rejected` 没做；`partial` 做了一部分；`unknown` 发出去了但说不准成没成；`interrupted` 被打断；`timeout` 超时。`effect` 只说动没动过：`none / partial / done / unknown`。`progress` 说做到哪儿：打了几个字、按住了多久、拖到第几个点、`droppedAt` 是中途松手的位置（那张图的像素）。

停在 `partial`、`unknown`、`interrupted`，或者返回里有 `next` 时，必须先 `observe`，不然下一次 `act` 报 `look_first`。做完的步骤算数，不要重做。`released` 列的是这次提前松开的键。`maybeReleasedOwners` 列的是可能连他手里的也一起松掉了的键：看到就告诉他，先 `observe`。

## 错误码全表

整次被拒：`{status:"rejected", code, message}`。做到一半：码在 `steps` 最后一项。

| code | 意思 | 正确反应 |
|---|---|---|
| `bad_args` | 参数缺、类型错、超范围、动作或按键不认识 | 改参数重发 |
| `too_long` | 文字、批注文字（500）或路径点（5000）超限 | 拆短 |
| `bad_coordinates` | 坐标不在那张图里 | 用那张图的像素重给 |
| `bad_region` | inspect 或截图区域太小或出界 | 重选区域 |
| `unknown_tool` | 没有这个工具 | 查工具清单 |
| `action_id_reused` | 同一编号配了不同步骤，没做 | 换新编号 |
| `unknown_frame` | 没这张画面（只留 6 张） | 重新 observe |
| `unknown_element` | 从没给过这个元素编号，或者换了 App 还没列过它的清单（整批都没做），或这张画面里没有这个 `t` 编号 | 重新 observe |
| `stale_frame` | 画面超 45 秒、人动过、监听断过、那以后有一批没做成（没开工就退回的也算）、窗口或显示器变了、目标处画面变了、让开他的那一会儿整张画面变了约 3% 以上或者没拍成对照、看的时候网页跳了 | 重新 observe 再计划 |
| `stale_element` | 元素没了或文字变了 | 同上 |
| `stale_elements` | 停过、睡过、换过显示器，或者有一批没做成（没开工就退回的也算），旧编号全废；或者编号是更早那份清单里的（整批都没做）；或者看过以后另一个控制者（小窗、别的 Claude Code 会话）动过；或者让开的那一会儿显示器变了、屏幕锁过 | 同上 |
| `window_changed` | 上一步后窗口变了，后面没做 | 同上，别重做已完成的 |
| `changed` | 过闸后动手前目标变了 | 重新看 |
| `changed_while_asking` | 人确认期间界面变了，即使点了“做”也没做 | 重新看，再发（会再问） |
| `no_window` | 没选 App、窗口没开或关了、截不到、画面流停了；同一个浏览器两扇窗正好叠着、标题也分不清（宁可不截，免得截到另一个网站） | `open_app`，或告诉人打开窗口；两扇叠着的，请人挪开一扇 |
| `no_such_app` | 找不到这个 App；或者测试窗口没开着，这边也开不了它 | 照 `message` 说的做，别去硬盘上找 |
| `no_display` | 没有亮着的或指定的显示器 | 看 `status.displays` |
| `no_focus` | 没有光标所在的输入框 | 先点输入框再打 |
| `focus_lost` | App 不在最前，或打字时光标跑了（消息里有已打字数）；或者让开他的那一会儿最前面换成了别的 App，没有再切回来 | 重新 observe，核对已打内容 |
| `focus_unknown` | 看不出最前面是哪个 App，或那个 App 不肯说输入光标在哪，没有接着动 | 重新 observe；老是这样就请人自己来 |
| `covered` | 那个位置按下去落不到目标窗口（同一 App 别的窗口、别的 App 的窗口、程序坞或空处），或者系统说不出会落到哪扇 | 换窗口或请人挪开 |
| `off_screen` | 那个位置在所有屏幕外面 | 请人把窗口挪进来，或按元素编号操作 |
| `text_mismatch` | 打进去的和要求的不一样 | observe 核对，清掉重打 |
| `timeout` | 一批超 30 秒（慢档 60 秒，不含等人确认）、逐字打超时、按住超 10 秒被自动松开 | 分小批，先看做了多少 |
| `no_reply` | 截图服务 6 秒或 App 启动 15 秒没回话，或者临按下的时候认窗口太慢：都没做。双击的两下隔得太久（超过 0.45 秒），第二下没有点：`status` 是 `partial` | 没做的过一会儿再试；做了一半的先 `observe`，不要直接重来 |
| `busy` | 另一个控制者（小窗或另一个接口）占着 | 等，不要硬试 |
| `owner_busy` | 人正在用鼠标键盘（或在整理批注），等 8 秒没停；或者每回核对到一半他又动了；或者让开以后、上一批因为他没做成以后，他把光标停在小条上没走（再发来的也接着等，直到他挪开）；或者电脑显示有键、鼠标按钮一直按着没松，`message` 里写着是哪个 | 等一阵再 observe；写着某个键一直按着的，请人看看手上有没有按着；没按着就是卡住了，轻按一下不一定松得开（2026-12-23 真机上没松开） |
| `owner_took_over` | 人接管了（step 里带 `by`） | observe 后接着做，已完成的别重复。`by` 是 `modifier key` 的可能是他说不要，再发那一步之前先问他；连续三次问人 |
| `unclear_owner` | 松手的时候分不清他是不是也按着同一个键，已经停下，后面的没做 | 先 observe，看 `maybeReleasedOwners`，告诉他 |
| `cancelled` | 被 stop / release / 取消请求停掉，或排队时作废 | 按新指令重看 |
| `system_sleep` | 睡眠打断 | 重新 observe，不自动续做 |
| `screen_locked` | 屏幕锁着或锁屏打断 | 等人解锁 |
| `display_changed` | 显示器配置变了 | 重新 observe |
| `stopped_by_owner` | 人按了停或连按 Esc，**已锁定** | 停下告诉人。只有他点“继续”能解 |
| `refused` | 人在确认框点了不做 | 停下告诉人，别绕 |
| `not_lent` | 人没把鼠标键盘借出来，这一步没做 | 换成按元素编号的动作，或请人自己来 |
| `choice_mismatch` | 下拉框选完，读回来的不是要的那一项 | 不要再选，重新 observe |
| `not_approved` | 人没允许这个 App 或网站 | 同上 |
| `denied_app` | App 在永久禁止名单 | 同上 |
| `denied_page` | 网页在禁止名单，或这类页面不看（非 http） | 同上 |
| `denied` | 密码框、苹果菜单里的项、系统级快捷键、机密剪贴板、禁止网站的区块或链接、往不是输入框的地方打字 | 同上 |
| `lab_only` | 仅测试窗口模式 | 只能用 DeskLab / DeskWeb |
| `app_not_enabled` | 启动时用 `--only` 限定了 App，这个不在名单里 | 停下告诉人，别绕 |
| `page_unknown` | 浏览器还没交出网址 | 稍等再 observe；两次还不行告诉人 |
| `no_takeover_detection` | 监听不到真人操作（权限没给、监听被关、密码框开着安全输入），不动真鼠标键盘，也不换他面前的 App 和输入位置 | 不在最前面的 App 还能按元素编号操作；告诉人 |
| `look_first` | 上一批停在一半（被打断，或有一步说不准成没成），还没重新看过；或者上一批没做成（或者别的控制者动过这台电脑），这一批又只写了菜单、没带那以后的画面 | 先 observe，再决定剩下的怎么做；只写菜单的，带上那以后截的画面的 `frameId` 再发，没有就先 observe |
| `no_accessibility_permission` | 缺辅助功能 | 告诉人，别自己想办法 |
| `no_screen_permission` | 缺屏幕录制 | 同上；`mode: elements` 仍可看文字 |
| `failed` | Hand 里的一般失败：灰按钮、下拉或菜单没这项（消息里列出现有项）、切不到前台、位置被别的窗口或自己小窗盖住、读回对不上、逐字打不让换行、滚不动、浏览器菜单里没这项（不列别的项） | 读 `message`，observe 后换做法 |
| `internal` | 意外异常（如截图服务） | observe 确认做到哪了再继续 |

JSON-RPC 层：`-32700` 不是合法 JSON；`-32600` 不是对象、缺 method、超 8 MB；`-32601` 不认识的方法。

按键名写错的（`key` 里没有这个键、组合写法不对），整批动手之前就退回，前面几步也不会做。

注意：`overlay` 的坐标错、批注不存在等**不报错**，写在 `result` 文字里且 `isError: false`。

## 并发和超时
- `stopped_by_owner` 时 `overlay` 也画不了（`clear erase list` 还行）。按过停止以后，网站许可、免问、别的 App 的许可在下次调用时收回，只留当前 App；在别的进程（比如小窗）按的停也算。`stop` 工具不算按停止。
- “已停止”同时记在内存和盘上：删掉盘上标记，正在跑的进程仍算停着。别的程序发“继续”的通知不算数，要在界面上点。
- 牌子立着（他动了、喊了停、锁屏、换显示器）的时候，那一步自己报的“光标跑了”“被盖住了”一律不作数，照牌子上的原因报 `interrupted`，做到哪儿在 `progress` 里。
- 请求按顺序一个个处理；`stop`、`release`、取消通知插队立刻生效。取消还在排队的，只影响那一个；取消正在做的，会当成“停这一批”，连排在它后面的也一起作废，要重发。
- 几个会话同时开着时，各自的小条往下错开，不会叠在一起只点得到最上面那个。在哪个会话的小条上按的停，就要在那个会话的小条上点“继续”（连按两次 Esc 是每个正在用的会话都停）；停是别处按的，别处一放开，这边的“已停止”一两秒内自己撤掉。
- 只有 `act`（和小窗的整个任务）拿全机锁 `controller.lock`；看类工具不拿。
- **等人确认没有超时**，客户端要能长时间等；停止会把确认框按“不做”收掉。
- 要用真鼠标键盘时先问人借：可以只借这一批（一次 `act`），也可以借整个会话，按停后收回；他不借报 `not_lent`。动真鼠标或抢前台前：他正在动就等他停手，最多 8 秒，等不到报 `owner_busy`。
- 一批最多 30 秒，他把速度调到慢档时 60 秒，不含等人确认。按键按住超过 10 秒自动松开。辅助功能单次超时 1.5 秒；浏览器等网址最多 1.5 秒。
- **谁打断谁**：他挪鼠标只打断鼠标动作；他敲键盘、点、拖、滚，鼠标和键盘动作都打断；按元素编号的后台动作不从中间打断。打断后，排着的动作都作废（后台的、`open_app`、`watch` 也算；只看一眼的照看）；没打断到什么、只是排队的时候他动过，才只作废冲突的。只松开自己按下的；同一个键他也按着，就交给他，不替他松（`leftToOwner`）。他松手以后系统还显示按着的，补松一次；这时程序已经退出或者崩了，由守护进程接着等他松手，最多十分钟。守护只在程序按着键、或者有键交给了他还没收尾的时候才听键盘鼠标，只在内存里记哪个键、按下还是松开。
- **让一回**（第十一版加的，把「他一挪鼠标就停」放宽了一处）：一批里头一回用真鼠标真键盘的那一步，一下都还没按，他只是挪了一下鼠标，就松手让开，等他停手满一秒，重新核对过再接着做。只让一回，结果里写 `waitedAgain`。
  - 不让、当场停的：速度是慢档；这一步问过他“做不做”（说过“不用再问”的那一类也算）；没听见是谁在动；这一批前面已经用过真鼠标真键盘。
  - 重来那一趟先核对。按坐标点的重新截图：要点的那一小块变了，或者整张画面变了约 3% 以上，就不点（别处冒出一行小字不算）。按元素编号退到真鼠标的，只重新认那个元素和那扇窗，不截图。最前面换成了别的 App，都不再切回来，报 `focus_lost`。
  - 等他停手的那一会儿他再挪，只是多等。等满以后又碰，或者他点过、敲过（按一下 ⇧ 也算）、滚过，就是他拿回去了，报 `interrupted`。
  - 代价：他故意碰一下想拦，松手以后它可能再点一次。借用框上写明了：不要就按一下 ⇧（只拦这一批，`by` 是 `modifier key`，再发那一步之前先问他；同一批第二步起逐字打字、刚切到最前面那一刻按的，只报 `owner_busy`），或者点“停”（点「继续」以前什么都不做）。
  - 原因：12-23 18:00 他刚点完“借”，手还没离开鼠标，三下一下都没点成。
- **光标停在小条上就等**：让开以后他把光标停到小条上，多半正要按“停”，不从他手里拽走，小条上写「挪开光标就接着做」，等满 8 秒报 `owner_busy` 退回。上一批没做成是因为他、又是下面这几种的，下一批要用真鼠标时也照样等：就是这样没等到的；他动鼠标或敲键盘拦下来的；让开以后他一直没停手的；按画面做的（要 `frameId` 的），头一回等他停手时他点了、敲了，或者排着队他就动了，因此退回的。直到他挪开、答过框或者喊过停为止。不等的：App 已经在最前面、只往里打字的，和在后台做的；头一回等他停手（这一步没让开过，上一批也不是上面那几种）的时候停在小条上，满一秒照样接着点；正把 App 拿到最前面时赶到小条上的也一样。上一批是这样退回的也不等：按元素编号的，因为他点过、敲过；他点、敲是在这一步开始以前的（`stale_frame`）；头一回等他停手，等满 8 秒他也没停，或者每回核对到一半他又动了。
- **核对画面的那零点几秒里他挪了一下**（一批里头一回用真鼠标真键盘、又是按坐标点的那一步，光标和前台都还没动过）：不算打断，等他停手重新核对，挪几下都一样，最多约 8 秒。慢档和问过他的也这样。
- **两步之间他动过**：这一批已经用过真鼠标真键盘，下一步还要用，那以后他又动过的，报 `interrupted`，也不换他面前的窗口。下一步用鼠标的，光挪也算；只用键盘的，点过、敲过才算。不算他动过的：窗口变了或换了一页，报 `window_changed`；都没变就照做。只用键盘的那一步里他挪了鼠标，不打断那一步：这一批在那之前已经用过真鼠标真键盘的，后面用鼠标的步子不做；那一步就是头一回的，等他停手照点。他刚答完我们弹的框，手要从按钮上离开，光挪鼠标的不算，管到他头一回停满一秒为止。
- **点别的窗口不算拦**：这一批头一回用真鼠标真键盘以前，他点完别处停手满一秒，它就接着来。按坐标点的会退回重看；按元素编号点的会先把那个 App 拿到最前面，正好盖住他点的那一处就不点、把前台还他，没盖住就接着点。
- **答完「借」再反悔**：答完到点下去之前，他按一下 ⇧（⌘⌥⌃ 也一样，大写锁定和 fn 不算）就算不要，头一回等他停手的那一秒也算。选过“这次会话都可以”、这一步没再弹框的，头一回等停手和核对画面的时候按 ⇧ 都不算不要：要么多等一秒接着做，要么退回并附上新画面。随时都管用的是点“停”。
- 听不到他的操作时（权限没给、密码框开着安全输入），不动真鼠标键盘，报 `no_takeover_detection`。
- 松手时说不准他是不是也按着（监听还没跟上、漏听、系统给按住的键续了连发）：先等监听跟上，还是说不准就松开自己的、停下，报 `unclear_owner`，并写进 `maybeReleasedOwners`。`status` 里也看得到，报过一次就清。这一处**没有根治**：系统只说键按着，不说是谁按的。
- 那一点上是哪扇窗，问的是系统「按下去会落到谁」，不看谁排在最前：远程控制、录屏、桌面小工具常年铺在最上面、但不接鼠标的透明层不算挡着。
- 电脑显示有键按着就当他在用，等他松。有的程序会把键「按下」以后忘了松，电脑就一直显示按着：普通键满 5 秒没有任何键盘动静和点按、又从没听到谁按下它，就当它卡住了，不再等（`status` 的 `stuckKeys` 里写着是哪个），**只是不等，不替谁松**。这是推断，不是系统说的：没听到按下、又没有连发的（开始听之前就按着、中间又碰过别的键，别的程序替他按着，“按住说话”的键被别的程序拦走了），会推错。鼠标按钮和 ⌘⇧⌥⌃ 不这么推，照样等，等满 8 秒报 `owner_busy`。
- 按下之前再认一次那一点上是不是刚才那扇窗、输入光标还在不在原处；不对就不按，报 `covered`、`window_changed` 或 `focus_lost`。认完到真按下还有一丝空隙，正好夹在里面弹出来的挡不住，多半按完才发现，那一步报 `unknown`；弹的是它自己的菜单、一闪就没了的、同一扇窗里换了内容的，发现不了。
- 画面流：窗口模式 observe 和 watch 会开（最多 12 帧/秒，只在内存，留 15 秒），20 秒没人用自己关。浏览器不附 `passing` 中间画面。
- 客户端断开：松手，进程退出。进程被强杀时由 `--guard` 小进程松键。重开仍是停着。
- 后台动了某个 App 后它自己抢到最前面，会把原来的前台还回去（`Front`，1.5 秒内最多三次）。

## 坐标
- 模型只用**某张图的像素**：`0 ≤ x < width`，`0 ≤ y < height`，原样传，不换算。
- 换算：`全局点 = 图的原点 + (像素 + 0.5) × 每像素点数`（`Geometry.Map`）。全局坐标以主屏左上角为原点，单位是点，可为负。
- 出图上限：observe 和 watch 长边 1400，inspect 1568，且 28 像素格子数不超过 1560。
- `overlay move` 的 `dx dy` 也是图片像素（给了 `frameId` 时）。
- 小窗那套（`Agent`）从 1.3 起也用那张图的像素，换算走同一个 `Map`。
- 双屏或整屏图：落点先换成桌面点，再核对它在哪块屏、那个位置最上面是谁的窗口。点到屏幕外报 `off_screen`，点到别人的窗口上报 `covered`，都不动手。
- 按坐标做完，光标留在原地，目标窗口留在最前。按元素编号、退到用真鼠标的，做完把光标放回原处。

## 没进接口的
没有单独的“按下”和“松开”两个动作（按住再拖用 `drag`，按住不动用 `hold`，按住一个键用 `key` 加 `ms`，都是一步里按下又松开）。换键盘布局只跑过自检，真机**还没测**。

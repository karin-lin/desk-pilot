#!/bin/bash
# 开口即冻结动手：离线回归，一条命令从头跑到尾。全是假窗口、假事件、合成声音，都在笼子里跑，不碰真键鼠、屏幕、麦克风、网络
#   bash offline/freeze/run.sh          日常：约五分钟
#   bash offline/freeze/run.sh full     加上全部接缝 × 全部叠法，约十三分钟
#   SRC=别的源码目录 OUT=放结果的目录 bash offline/freeze/run.sh    测另一份源码
# 退出 0 才算过。任何一项超时、中途崩、没跑够数都算没过
set -u; H=$(cd "$(dirname "$0")" && pwd -P); V=$(cd "$H/../.." && pwd -P); SRC=$(cd "${SRC:-$V/src}" && pwd -P); OUT=${OUT:-$V/build/freeze}; rm -rf "$OUT/log" "$OUT/panel/run" "$OUT/world/run" "$OUT/live/run"; mkdir -p "$OUT"/{canary,logic,world,panel,live,log,mc}; OUT=$(cd "$OUT" && pwd -P); L=$OUT/log; bad=0
EYE=novision; MORE=(); [ -f "$SRC/Recheck.swift" ] && { EYE=vision; MORE=("$SRC/Recheck.swift"); } # 有没有“动作之间拿新画面再问一句”
NEXT=(); [ -f "$SRC/Reflex.swift" ] && NEXT=("$H"/{follow,page,target,soak,steady}.swift) || NEXT=("$H/nofollow.swift") # 有没有“停，往回一点，点第二个”和翻页
F=(-swift-version 5 -target arm64-apple-macos26.0 -module-cache-path "$OUT/mc"); mark() { cat "$SRC"/*.swift | shasum -a 256 | cut -c1-16; }; before=$(mark); echo "源码 $SRC 指纹 $before  $(date '+%F %T')"
no() { echo "✗ $1"; bad=$((bad+1)); }
# 一、编译。正式、测试、语音实验三种都要能编；测试程序各编各的
rm -f "$OUT"/*/t; 
(swiftc -typecheck "${F[@]}" "$SRC"/*.swift > "$L/正式版.log" 2>&1; echo $? > "$L/正式版.rc") &
(swiftc -typecheck "${F[@]}" -D TESTING "$SRC"/*.swift > "$L/测试版.log" 2>&1; echo $? > "$L/测试版.rc") &
(if [ -f "$V/lab/main.swift" ]; then swiftc -typecheck "${F[@]}" -D VOICE_LAB "$SRC"/{Voice,Utterance,CaptureStamp}.swift "$V/lab/main.swift" > "$L/语音实验版.log" 2>&1; echo $? > "$L/语音实验版.rc"; else echo 0 > "$L/语音实验版.rc"; fi) &
swiftc "${F[@]}" "$H/canary.swift" -o "$OUT/canary/t" > "$L/canary.log" 2>&1 &
(python3 -I "$H/slice.py" "$SRC" "$OUT/logic/agent.swift" && swiftc "${F[@]}" -D WATCH_TEST -Onone -parse-as-library "$SRC"/{Voice,Utterance,CaptureStamp,Stream,Live}.swift ${MORE[@]+"${MORE[@]}"} "$OUT/logic/agent.swift" "$H/stub.swift" "$H/logic.swift" -o "$OUT/logic/t") > "$L/logic.log" 2>&1 &
(rm -rf "$OUT/world/src"; python3 -I "$H/copy.py" "$SRC" "$OUT/world/src" && swiftc "${F[@]}" -D TESTING -Onone -wmo -parse-as-library "$OUT"/world/src/*.swift "$H"/{fake,world,extra}.swift -o "$OUT/world/t") > "$L/world.log" 2>&1 &
(rm -rf "$OUT/panel/src"; python3 -I "$H/prep.py" "$SRC" "$OUT/panel/src" && swiftc "${F[@]}" -D TESTING -Onone -wmo -parse-as-library "$OUT"/panel/src/*.swift "$H"/{panel,sweep,$EYE}.swift "${NEXT[@]}" -o "$OUT/panel/t") > "$L/panel.log" 2>&1 &
swiftc "${F[@]}" -Onone -D LIVE_TURN_TEST "$H"/../live-turn/{LiveTurn,main}.swift -o "$OUT/live/t" > "$L/live.log" 2>&1 & wait
for x in 正式版 测试版 语音实验版; do [ "$(cat "$L/$x.rc")" = 0 ] && echo "过 编译 $x" || { no "编译 $x"; grep -m 3 "error:" "$L/$x.log"; }; done
for x in canary logic world panel live; do [ -x "$OUT/$x/t" ] || { no "$x 测试程序没编出来"; grep -m 3 "error" "$L/$x.log"; }; done; [ $bad = 0 ] || exit 1
# 二、先证明笼子在：同一份程序，外面够得着，里面够不着
"$OUT/canary/t" out > "$L/笼子外.txt" 2>&1 || no "笼子外面的对照不对：$(head -3 "$L/笼子外.txt")"
bash "$H/cage.sh" "$OUT/canary/t" canary in > "$L/笼子里.txt" 2>&1 || { no "笼子没起作用，后面一项都不跑"; cat "$L/笼子里.txt"; exit 1; }
echo "过 笼子：里外对照"
go() { local p=$1 n=$2; shift 2; ( bash "$H/cage.sh" "$OUT/$p/t" "$n" "$@" > "$L/$n.txt" 2>&1; echo $? > "$L/$n.rc" ) & }
sum() { local n=$1 want=$2 f rc ok=1; shift 2; for f in "$@"; do rc=$(cat "$L/$f.rc" 2>/dev/null || echo 没跑); [ "$rc" = 0 ] || { ok=0; no "${n}：$f 退出 $rc"; grep "✗\|没过：\|Fatal" "$L/$f.txt" | head -5 | LC_ALL=C cut -c1-400; }; done
 local got; got=$(for f in "$@"; do cat "$L/$f.txt"; done | grep -oE "过 [0-9]+ 没过" | awk '{s+=$2} END {print s+0}'); [ "$want" = 0 ] || [ "$got" -ge "$want" ] || { ok=0; no "${n}：只跑了 $got 条，应当至少 $want 条"; }; [ $ok = 1 ] && echo "过 $n${want:+ $got 条}"; }
# 三、小窗接线（真 Panel、真任务队列）分八份；逻辑、长句、单项、状态机同时跑
for i in 0 1 2 3 4 5 6 7; do go panel "接线$i" "$OUT/panel/run/接线$i/run" panel $i 8; [ $EYE = novision ] || go panel "画面$i" "$OUT/panel/run/画面$i/run" vision $i 8; done; wait
sum "小窗接线：四种拦法、改口、任务队列、旧票、双击、接管、45 秒长句、收尾" 132 接线{0..7}; grep -h "漏 \[[^]]" "$L"/接线*.txt && no "有真调用漏出来"
[ $EYE = novision ] || { sum "连续画面到决策入口（假模型）" 85 画面{0..7}; }
[ -f "$SRC/Reflex.swift" ] && { for i in 0 1 2 3 4 5 6 7; do go panel "后半句$i" "$OUT/panel/run/后半句$i/run" follow $i 8; go panel "翻页$i" "$OUT/panel/run/翻页$i/run" page $i 8; go panel "目标$i" "$OUT/panel/run/目标$i/run" target $i 8; done; wait; for i in 0 1 2 3 4 5; do go panel "稳$i" "$OUT/panel/run/稳$i/run" steady $i 6; done; wait; sum "开着好几天会遇到的：会话断了、攒满、管道堵住、存档换人、收场那几秒" 61 稳{0..5}; sum "停，往回一点，点第二个（全交给 Claude、本机快速通道各一遍）" 280 后半句{0..7}
  sum "原生音视频的翻页：每个空隙打断一次" 9 翻页{0..7}; sum "目标从 A 挪到 B、A 留作诱饵" 5 目标{0..7}; }
[ -f "$SRC/NativeDecision.swift" ] && [ -f "$V/offline/DecisionChecks.swift" ] && { bash "$H/v7checks.sh" "$SRC" "$OUT/v7" "$OUT/mc" 2>/dev/null || bad=$((bad+1)); }
go logic 逻辑 700; go logic 长句 0; go world 单项 "$OUT/world/run/单项/run" extra all; go live 状态机 8000 1; go live 状态机2 8000 2; wait
sum "停手逻辑" 76 逻辑; sum "长句断句" 4 长句; sum "单项" 97 单项; sum "连续画面加动作提议的状态机（没接进 App）" 200 状态机 状态机2
# 四、四个种子并发；20 种动作 × 4 种收尾，每个接缝各开口一次
for s in 61 62 63 64; do go world "并发$s" "$OUT/world/run/并发$s/run" storm 400 $s; done; wait; sum "并发 1600 局" 0 并发{61..64}
C="拖动 逐字打 双击 真鼠标点 滚轮 选单 写字 按图点 按钮 按钮后台 菜单 快捷键 滚动条 换窗口 写了没动静 按图点要问 点做 开网页 拖动被盖 拖动路过"
for c in $C; do for e in noise words stop lost; do echo "$c $e"; done; done | xargs -P "${JOBS:-16}" -L 1 bash -c 'n="格-$0-$1"; bash "'"$H"'/cage.sh" "'"$OUT"'/world/t" "$n" "'"$OUT"'/world/run/$n/run" each "$0" "$1" 0 1 > "'"$L"'/$n.txt" 2>&1; echo $? > "'"$L"'/$n.rc"'
cells=$(ls "$L" | grep -c '^格-.*rc$'); wrong=$(cat "$L"/格-*.rc | grep -vc '^0$'); miss=$(cat "$L"/格-*.txt | grep -oE "没触发 [0-9]+" | awk '{s+=$2} END {print s+0}'); hits=$(cat "$L"/格-*.txt | grep -oE "[0-9]+ 处开口" | awk '{s+=$1} END {print s+0}')
[ "$cells" = 80 ] && [ "$wrong" = 0 ] && [ "$miss" = 0 ] && [ "$hits" -ge 9000 ] && echo "过 每个接缝开口一次：80 格 $hits 处" || { no "每个接缝开口一次：$cells 格，没过 $wrong 格，没触发 ${miss}，共 $hits 处"; cat "$L"/格-*.txt | grep "✗" | head -5 | LC_ALL=C cut -c1-400; }
# 五、开口、暂停、接管、喊停两两叠着，插在每个接缝里。日常隔 31 个抽一个，full 全跑
if [ "${1:-}" = full ]; then by=1; parts="0 1 2 3 4 5 6 7 8 9 10 11"; step=12; else by=31; parts=0; step=31; fi
for c in $C; do for p in $parts; do echo "$c $p"; done; done | xargs -P "${JOBS:-16}" -L 1 bash -c 'n="叠-$0-$1"; bash "'"$H"'/cage.sh" "'"$OUT"'/panel/t" "$n" "'"$OUT"'/panel/run/$n/run" mix "$0" "$1" '$step' > "'"$L"'/$n.txt" 2>&1; echo $? > "'"$L"'/$n.rc"'
wrong=$(cat "$L"/叠-*.rc | grep -vc '^0$'); runs=$(cat "$L"/叠-*.txt | grep -oE "跑了 [0-9]+ 局" | awk '{s+=$2} END {print s+0}'); [ "$wrong" = 0 ] && [ "$runs" -ge $((by == 1 ? 30000 : 1000)) ] && echo "过 四种拦法两两叠着：$runs 局" || { no "四种拦法两两叠着：$runs 局，没过 $wrong 份"; cat "$L"/叠-*.txt | grep "✗" | head -5 | LC_ALL=C cut -c1-500; }
after=$(mark); [ "$before" = "$after" ] || no "跑的中途源码变了：$before → $after"
[ $bad = 0 ] && echo "全过  指纹 $after  $(date '+%F %T')" || echo "没过 $bad 项"; exit $((bad > 0))

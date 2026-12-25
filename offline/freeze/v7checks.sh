#!/bin/bash
# v7 自带的离线检查（声音时钟、画面比对、录屏收帧、改口、实时音视频许可、连续选中），关进笼子跑。它原来的 verify.sh 不在笼子里，不要直接跑
#   没跑 --mock-clicks 那份：它要真的窗口服务，笼子里起不来，算没验证
#   v7checks.sh 源码目录 放结果的目录 编译缓存目录
set -u; H=$(cd "$(dirname "$0")" && pwd -P); V=$(cd "$H/../.." && pwd -P); SRC=$1; O=$2; F=(-swift-version 5 -target arm64-apple-macos26.0 -module-cache-path "$3"); bad=0
rm -rf "$O"; mkdir -p "$O"/{stream,perc,watch,clock}; O=$(cd "$O" && pwd -P); files=(); for f in "$SRC"/*.swift; do [ "$(basename "$f")" = main.swift ] || files+=("$f"); done
swiftc "${F[@]}" -D TESTING -Onone "${files[@]}" "$V"/offline/*.swift -o "$O/stream/t" > "$O/stream.log" 2>&1 &
swiftc "${F[@]}" -D PERCEPTION_TEST "$SRC/Perception.swift" "$V/offline/PerceptionTests.swift" -o "$O/perc/t" > "$O/perc.log" 2>&1 &
swiftc "${F[@]}" -D WATCH_TEST "$SRC"/{Stream,Live}.swift "$V/offline/WatchTests.swift" -o "$O/watch/t" > "$O/watch.log" 2>&1 &
swiftc "${F[@]}" "$SRC/CaptureStamp.swift" "$V/offline/clock/main.swift" -o "$O/clock/t" > "$O/clock.log" 2>&1 & wait
for x in stream perc watch clock; do [ -x "$O/$x/t" ] || { echo "✗ v7 检查 $x 没编出来"; grep -m 3 "error:" "$O/$x.log"; bad=1; }; done; [ $bad = 0 ] || exit 1
one() { local x=$1 n=$2 r="$O/$1/run/$2/run"; shift 2; mkdir -p "$r/build/simulated" "$r/offline"; cp -R "$V/offline/fixtures" "$r/offline/"; ( bash "$H/cage.sh" "$O/$x/t" "$n" "$@" > "$O/$n.txt" 2>&1; echo $? > "$O/$n.rc" ) & }
for i in 1 2 3; do one stream s$i --state-dir "$O/stream/run/s$i/run/build/simulated"; done; one perc perc; one watch watch; one clock clock; wait
for n in s1 s2 s3 perc watch clock; do [ "$(cat "$O/$n.rc" 2>/dev/null)" = 0 ] || { bad=1; echo "✗ v7 检查 $n 退出 $(cat "$O/$n.rc" 2>/dev/null)：$(tail -3 "$O/$n.txt" | tr '\n' ' ' | LC_ALL=C cut -c1-400)"; }; done
[ $bad = 0 ] && echo "过 v7 自带检查 6 份"; exit $bad

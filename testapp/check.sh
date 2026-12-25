#!/bin/bash
# 无界面自检：四组一起在笼子里跑，约半分钟。不开窗口、不碰麦克风。先 bash build.sh
T=$(cd "$(dirname "$0")" && pwd -P); C="$T/../offline/freeze/cage.sh"; X="$T/build/check"; bad=0; [ -x "$X/t" ] || { echo 先编; exit 1; }
for m in main stop other long; do (bash "$C" "$X/t" $m "$X/run/$m/run" $m > "$X/$m.txt" 2>&1; echo $? > "$X/$m.rc") & done; wait
for m in main stop other long; do echo "== $m 退出 $(cat "$X/$m.rc")"; LC_ALL=en_US.UTF-8 cut -c1-${WIDE:-1500} "$X/$m.txt"; [ "$(cat "$X/$m.rc")" = 0 ] || bad=1; done; exit $bad

#!/bin/bash
# 长跑：同一个小窗不重开，连做很多件事，随机打断。关在沙盒里，假界面、假模型、假识别。
# 用法：bash offline/freeze/soak.sh [每份几件] [几份] [起始种子]
set -u; H=$(cd "$(dirname "$0")" && pwd -P); SRC=${SRC:-$H/../../src}; OUT=${OUT:-$(mktemp -d)}; mkdir -p "$OUT"; OUT=$(cd "$OUT" && pwd -P); N=${1:-300}; K=${2:-4}; S=${3:-1}; rm -rf "${OUT:?}/src"
python3 -I "$H/prep.py" "$SRC" "$OUT/src" || exit 1
swiftc -swift-version 5 -target arm64-apple-macos26.0 -module-cache-path "$OUT/mc" -D TESTING ${SAN:-} -Onone -wmo -parse-as-library "$OUT"/src/*.swift "$H"/{panel,sweep,vision,follow,page,target,soak,steady}.swift -o "$OUT/t" > "$OUT/编译.log" 2>&1 || { grep -m 5 'error:' "$OUT/编译.log"; exit 1; }
for i in $(seq 1 "$K"); do n=$((S + i - 1)); (bash "$H/cage.sh" "$OUT/t" "长跑$n" "$OUT/run/长跑$n/run" soak "$N" "$n" > "$OUT/长跑$n.txt" 2>&1; echo $? > "$OUT/长跑$n.rc") & done; wait
bad=0; for i in $(seq 1 "$K"); do n=$((S + i - 1)); [ "$(cat "$OUT/长跑$n.rc")" = 0 ] || bad=1; echo "种子 $n 退出 $(cat "$OUT/长跑$n.rc")：$(tail -3 "$OUT/长跑$n.txt" | tr '\n' ' ' | cut -c1-600)"; done; echo "记录在 $OUT"; exit $bad

#!/bin/bash
# 产品自带的安全自检，关在沙盒里跑：碰不到真键鼠、屏幕、剪贴板、麦克风和网络。用法：bash offline/freeze/selftest.sh [测试版 App 路径] [组名…]
# 先编测试版：OUT=build/test TESTING=1 bash build.sh。沙盒里起不了带正式签名的程序，所以抄一份、换成临时签名再跑
# 有几条要问系统服务（窗口服务、辅助功能、用户目录），在沙盒里一定问不到，会记成没过：gate 1、race 2、rules 1、read 8。它们算没验证，不算坏
set -u; H=$(cd "$(dirname "$0")" && pwd -P); A=${1:-$H/../../build/test/DeskPilot.app}; [ $# -gt 0 ] && shift
T=$(mktemp -d); cp "$A/Contents/MacOS/DeskPilot" "$T/dp" || exit 2; codesign --remove-signature "$T/dp" 2>/dev/null; codesign -f -s - "$T/dp" 2>/dev/null
[ $# -gt 0 ] || set -- rules gate control read stream welcome pointer owner takeover race reach window
for g in "$@"; do bash "$H/cage.sh" "$T/dp" "$g" --selftest "$g" > "$T/$g.txt" 2>&1; echo "$g 退出 $?：$(grep -c '^ok' "$T/$g.txt") 过；$(tail -1 "$T/$g.txt")"; grep -o 'FAIL	.*' "$T/$g.txt" | cut -c1-200; done; echo "记录在 $T"

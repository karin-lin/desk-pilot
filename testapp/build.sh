#!/bin/bash
# 编测试 App：只编、只签、只做静态核对，绝不启动。用法：bash build.sh [放结果的目录，默认 build]
set -u; T=$(cd "$(dirname "$0")" && pwd -P); V=$(cd "$T/.." && pwd -P); O=${1:-$T/build}; mkdir -p "$O"; O=$(cd "$O" && pwd -P); N="DeskPilot 测试"; A="$O/$N.app"; unset LC_ALL
FP=$(cat "$V"/src/*.swift | shasum -a 256 | cut -c1-16); F=(-swift-version 5 -target arm64-apple-macos26.0 -module-cache-path "$O/mc" -D TESTING -Onone -wmo -parse-as-library)
rm -rf "$O/src" "$A" "$O/check"; mkdir -p "$O/check" "$A/Contents/MacOS"; python3 -I "$T/prep.py" "$V/src" "$O/src" || exit 1
swiftc "${F[@]}" "$O"/src/*.swift "$T/App.swift" -o "$A/Contents/MacOS/DeskPilotV8Lab" > "$O/app.log" 2>&1 & p1=$!
swiftc "${F[@]}" -D CHECK "$O"/src/*.swift "$T"/{App,Check}.swift -o "$O/check/t" > "$O/check.log" 2>&1 & p2=$!
wait $p1; r1=$?; wait $p2; r2=$?; echo "源码指纹 $FP"; echo "编译：App 退出 ${r1}，无界面自检 退出 $r2"
[ $r1 = 0 ] && [ $r2 = 0 ] || { grep -hE "^/.*error:" "$O/app.log" "$O/check.log" | sort -u | head -20 | LC_ALL=en_US.UTF-8 cut -c1-300; exit 1; }
cp "$T/Info.plist" "$A/Contents/Info.plist"; plutil -replace 源码指纹 -string "$FP" "$A/Contents/Info.plist"; plutil -lint "$A/Contents/Info.plist" > /dev/null || exit 1
codesign --force --sign - --entitlements "$T/权限.entitlements" "$A" 2> "$O/sign.log"; echo "签名：退出 $?（本机临时签名，没用证书）"; codesign --verify --strict "$A"; echo "签名核对：退出 $?"
B="$A/Contents/MacOS/DeskPilotV8Lab"; bad=0
E=$(codesign -d --entitlements - --xml "$A" 2>/dev/null | plutil -convert json -o - -); echo "系统给它的权限：$E"
[ "$(echo "$E" | python3 -I -c 'import json,sys; print(sorted(json.load(sys.stdin).items()))')" = "[('com.apple.security.app-sandbox', True), ('com.apple.security.device.audio-input', True)]" ] || { echo "✗ 权限不是只有沙盒加麦克风"; bad=1; }
nm -u "$B" | sort -u > "$O/导入.txt"
for s in CGEventPost CGEventPostToPid CGEventTapCreate CGWarpMouseCursorPosition CGAssociateMouseAndMouseCursorPosition AXUIElementPerformAction AXUIElementSetAttributeValue AXUIElementCopyAttributeValue AXUIElementCopyElementAtPosition AXIsProcessTrusted AXIsProcessTrustedWithOptions CGRequestScreenCaptureAccess CGRequestListenEventAccess CGWindowListCreateImage CGDisplayCreateImage IOHIDRequestAccess; do grep -q "^ *_$s\$" "$O/导入.txt" && { echo "✗ 还连着 $s"; bad=1; }; done
echo "导入表：$([ $bad = 0 ] && echo 没有发键鼠、读写别的窗口、弹授权框这几类系统函数 || echo 有不该有的)"; echo "仍在导入表里、靠别的办法挡住的：$(grep -oE 'OBJC_CLASS_\$_(NSURLSession|NSTask|SCStream|SCShareableContent|AVAudioEngine|AVCaptureDevice|WKWebView)$' "$O/导入.txt" | sed 's/.*_\$_//' | tr '\n' ' ')"
[ $bad = 0 ] && echo "App：$A"; exit $bad

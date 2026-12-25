#!/bin/bash
# 构建 build/DeskPilot.app 并签名，不启动。加 install 参数则装进 /Applications。自检另外跑：bash offline/freeze/selftest.sh（关在沙盒里）
set -euo pipefail; cd "$(dirname "$0")"; A=${OUT:-build}/DeskPilot.app; rm -rf "$A"; mkdir -p "$A/Contents/MacOS" "$A/Contents/Resources"
cat > "$A/Contents/Info.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.karin.deskpilot</string><key>CFBundleName</key><string>DeskPilot</string><key>CFBundleExecutable</key><string>DeskPilot</string>
<key>CFBundlePackageType</key><string>APPL</string><key>CFBundleShortVersionString</key><string>2.0.1</string><key>CFBundleVersion</key><string>21</string><key>LSMinimumSystemVersion</key><string>26.0</string><key>LSUIElement</key><true/>
<key>CFBundleDevelopmentRegion</key><string>zh-Hans</string><key>CFBundleLocalizations</key><array><string>zh-Hans</string><string>ja</string><string>en</string></array>
<key>NSMicrophoneUsageDescription</key><string>普通语音在本机识别。开启原生模式并单独确认后，原声和授权窗口画面会发给所选的 OpenAI 或 Google。翻页模式还会发送动作状态。</string><key>NSSpeechRecognitionUsageDescription</key><string>把你说的话在本机转成文字。</string>
</dict></plist>
P
if [ -n "${TESTING:-}" ]; then plutil -replace CFBundleIdentifier -string com.karin.deskpilot.test "$A/Contents/Info.plist"; fi # 测试版换个包名，权限和正式版各归各
swiftc ${TESTING:+-D TESTING} $([ -n "${FAST:-}" ] && echo -Onone || echo -O) -swift-version 5 -target arm64-apple-macos26.0 src/*.swift -o "$A/Contents/MacOS/DeskPilot"
# 有开发者证书就用它，系统权限跟着证书走，重编不用重新授权；没有就临时签名，每次重编都要重新授权
ids=$(security find-identity -v -p codesigning || true); case "$ids" in *"Apple Development"*) mine="Apple Development";; *) mine=-;; esac; SIGN_ID=${SIGN_ID:-$mine}
codesign --force --sign "$SIGN_ID" "$A"; codesign --verify --strict "$A"; echo "编好了：$A"
if [ "${1:-}" = install ]; then rm -rf /Applications/DeskPilot.app; cp -R "$A" /Applications/; echo "installed"; fi

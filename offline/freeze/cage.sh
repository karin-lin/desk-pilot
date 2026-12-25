#!/bin/bash
# cage.sh 程序 运行名 参数… ：在笼子里起一个测试程序。不带环境变量，只能写自己那一格目录；窗口、键鼠、剪贴板、声音、录屏、网络、别的程序一样都够不着（canary.swift 里外各试一次）
H=$(cd "$(dirname "$0")" && pwd -P); X=$(cd "$(dirname "$1")" && pwd -P); E="$X/$(basename "$1")"; D="$X/run/$2"; shift 2; mkdir -p "$D/run" "$D/book" "$D/data"; cd "$D/run" || exit 9
exec env -i HOME="$D/run" TMPDIR="$D/run" CFFIXED_USER_HOME="$D/run" sandbox-exec -D ME="$HOME" -D APP="$E" -D APPDIR="$X" -D RUN="$D/run" -D BOOK="$D/book" -D FENCE="$X/none" -D DATA="$D/data" -f "$H/cage.sb" "$E" "$@"

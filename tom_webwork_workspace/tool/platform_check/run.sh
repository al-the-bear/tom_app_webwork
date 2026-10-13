#!/bin/bash
# The Workspace browser's platform-specific parts, run on Linux and Windows
# from this machine — no other host involved (D36 §2.2, §3.4):
#
#   linux    Flutter in a Linux container: the package suite, the kernel
#            check, and the desktop app itself under Xvfb — the GTK folder
#            picker answered with xdotool, a delete to the trash, a file
#            written outside the app reaching the tree, every preset.
#   windows  The kernel check on the Windows Dart VM under Wine: atomic
#            writes, the Recycle Bin call, and whether the watch reports.
#
#   tool/platform_check/run.sh            # both
#   tool/platform_check/run.sh linux      # one
#
# Started by hand, like every check in this repository. Needs Docker and the
# Flutter this checkout builds with, whose Dart compiles the kernel file both
# halves run (a kernel file runs only on the Dart version that wrote it). The
# Windows image is amd64 and slow under emulation on an arm64 host.
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
PKG="$(cd "$HERE/../.." && pwd)"
ROOT="$(cd "$PKG/../.." && pwd)"
OUT="$PKG/testlog/platform_check"
mkdir -p "$OUT"

DART_VERSION="$(dart --version 2>&1 | sed -n 's/^Dart SDK version: \([^ ]*\).*/\1/p')"
FLUTTER_VERSION="$(flutter --version 2>/dev/null | sed -n 's/^Flutter \([^ ]*\).*/\1/p')"
echo "Dart $DART_VERSION, Flutter $FLUTTER_VERSION"
(cd "$PKG" && dart compile kernel tool/platform_check/check.dart -o "$OUT/check.dill" >/dev/null)
python3 "$HERE/closure.py" "$ROOT" \
  "$ROOT/app_webwork/tom_webwork_workspace" "$ROOT/app_webwork/tom_webwork_app" \
  > "$OUT/closure.txt"

for half in ${@:-linux windows}; do
  case "$half" in
    linux)
      docker build -q --build-arg FLUTTER_VERSION="$FLUTTER_VERSION" \
        -t webwork-platform-linux "$HERE/linux" >/dev/null
      echo "== linux"
      docker run --rm -v "$ROOT":/src:ro -v "$OUT":/check:ro \
        -v "$HERE/linux":/platform:ro webwork-platform-linux \
        sh /platform/check.sh 2>&1 | tee "$OUT/linux.log"
      ;;
    windows)
      docker build -q --platform linux/amd64 --build-arg DART_VERSION="$DART_VERSION" \
        -t webwork-platform-windows "$HERE/windows" >/dev/null
      echo "== windows (Wine)"
      docker run --rm --platform linux/amd64 -v "$OUT":/check:ro \
        -v "$HERE/windows":/platform:ro webwork-platform-windows \
        sh /platform/check.sh 2>&1 | tee "$OUT/windows.log"
      ;;
    *) echo "unknown half: $half" >&2; exit 2 ;;
  esac
done

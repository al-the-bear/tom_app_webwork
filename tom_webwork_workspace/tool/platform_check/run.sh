#!/bin/bash
# The Workspace browser on Linux, run from this machine — no other host
# involved (D36 §2.2, §3.4): Flutter in a Linux container runs the package
# suite and the desktop app itself under Xvfb — the GTK folder picker answered
# with xdotool, a delete to the trash, a file written outside the app reaching
# the tree, every preset.
#
#   tool/platform_check/run.sh
#
# The file system underneath — atomic writes, the watch, the trash and the
# Windows Recycle Bin — is checked on Linux and Windows by tom_forge_core's
# own `tool/platform_check/run.sh`.
#
# Started by hand, like every check in this repository. Needs Docker and the
# Flutter this checkout builds with.
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
PKG="$(cd "$HERE/../.." && pwd)"
ROOT="$(cd "$PKG/../.." && pwd)"
OUT="$PKG/testlog/platform_check"
mkdir -p "$OUT"

FLUTTER_VERSION="$(flutter --version 2>/dev/null | sed -n 's/^Flutter \([^ ]*\).*/\1/p')"
echo "Flutter $FLUTTER_VERSION"
python3 "$HERE/closure.py" "$ROOT" \
  "$ROOT/app_webwork/tom_webwork_workspace" "$ROOT/app_webwork/tom_webwork_app" \
  > "$OUT/closure.txt"

docker build -q --build-arg FLUTTER_VERSION="$FLUTTER_VERSION" \
  -t webwork-platform-linux "$HERE/linux" >/dev/null
echo "== linux"
docker run --rm -v "$ROOT":/src:ro -v "$OUT":/check:ro \
  -v "$HERE/linux":/platform:ro webwork-platform-linux \
  sh /platform/check.sh 2>&1 | tee "$OUT/linux.log"

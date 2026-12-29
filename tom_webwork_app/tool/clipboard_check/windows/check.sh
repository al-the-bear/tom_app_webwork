#!/bin/sh
# Inside the container: cross-compiles the runner's clipboard code, runs it
# under Wine, reads both formats back through the Win32 API, and then reads
# the HTML through X — where Wine's own CF_HTML reader has applied the
# descriptor's offsets.
set -e
R=/app/windows/runner
CXX=x86_64-w64-mingw32-g++
$CXX -std=c++17 -Wall -Wextra -Werror -static -o /tmp/harness.exe -I$R \
  /platform/harness.cpp $R/webwork_clipboard_win32.cpp
echo "compiled webwork_clipboard_win32.cpp"
Xvfb :99 -screen 0 800x600x24 >/dev/null 2>&1 &
export DISPLAY=:99 WINEDEBUG=-all WINEPREFIX=/tmp/wine
sleep 1
wineboot -i >/dev/null 2>&1 || true
cd /tmp
wine /tmp/harness.exe /platform/doc.cfhtml /platform/doc.txt got.cfhtml got.txt 8 \
  > out 2>err &
HARNESS=$!
sleep 5
cat out
cmp /platform/doc.cfhtml got.cfhtml && echo "HTML Format: identical"
cmp /platform/doc.txt got.txt && echo "CF_UNICODETEXT: identical"
xclip -selection clipboard -o -t text/html > x.html 2>/dev/null || true
echo "the fragment, as read by Wine's CF_HTML reader:"
cat x.html; echo
wait $HARNESS || true

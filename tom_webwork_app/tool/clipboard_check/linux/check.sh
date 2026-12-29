#!/bin/sh
# Inside the container: builds the runner's clipboard code, places both
# flavors on a real X server, and reads them back with another program.
set -e
R=/app/linux/runner
g++ -std=c++17 -Wall -Wextra -Werror -o /tmp/harness -I$R \
  /platform/harness.cc $R/webwork_clipboard_gtk.cc \
  $(pkg-config --cflags --libs gtk+-3.0)
Xvfb :99 -screen 0 800x600x24 >/dev/null 2>&1 &
export DISPLAY=:99
sleep 1
/tmp/harness /platform/doc.html /platform/doc.txt > /tmp/out 2>/tmp/err &
HARNESS=$!
sleep 2
cat /tmp/out
echo "targets: $(xclip -selection clipboard -o -t TARGETS | sort | tr '\n' ' ')"
xclip -selection clipboard -o -t text/html > /tmp/got.html
xclip -selection clipboard -o -t UTF8_STRING > /tmp/got.txt
cmp /platform/doc.html /tmp/got.html && echo "text/html: identical"
cmp /platform/doc.txt /tmp/got.txt && echo "UTF8_STRING: identical"
printf 'other' | xclip -selection clipboard -i
sleep 1
echo "after another program copied: $(xclip -selection clipboard -o)"
kill $HARNESS 2>/dev/null || true
echo "warnings from GTK: $(wc -l < /tmp/err)"

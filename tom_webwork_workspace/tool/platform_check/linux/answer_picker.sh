#!/bin/sh
# Answers the GTK folder picker with the folder given as $1: waits for the
# dialog ("Choose Directory" under file_selector_linux), opens its location
# entry, types the path, and accepts. Started by the integration test just
# before it presses "Add folder"; what it does is written to stderr, which the
# test prints.
folder="$1"
dialog=""
for i in $(seq 1 120); do
  for w in $(xdotool search --onlyvisible --name "." 2>/dev/null); do
    name=$(xdotool getwindowname "$w" 2>/dev/null || true)
    case "$name" in
      *[Dd]irectory*|*[Ff]older*) dialog="$w"; title="$name";;
    esac
  done
  [ -n "$dialog" ] && break
  sleep 0.5
done
if [ -z "$dialog" ]; then
  echo "no picker dialog appeared; visible windows:" >&2
  for w in $(xdotool search --onlyvisible --name "" 2>/dev/null); do
    echo "  $w [$(xdotool getwindowname "$w" 2>/dev/null)]" >&2
  done
  exit 1
fi
echo "picker window: $title ($dialog)" >&2
sleep 1
# Keys go through XTEST to the focused window: GTK ignores the synthetic
# events `xdotool key --window` would send. There is no window manager under
# Xvfb, so focus is set on the dialog directly.
xdotool windowfocus --sync "$dialog" 2>/dev/null || xdotool windowfocus "$dialog"
sleep 0.5
# The dialog opens on Recent, where a typed location is a search rather than
# a place: Alt+Home goes to the home folder first. Then the location entry
# and the folder's path with no trailing slash: GTK completes a folder name
# with a selected "/", which Delete removes — with the slash, Return would
# enter the folder and choose whatever is selected inside it.
xdotool key alt+Home
sleep 1
xdotool key ctrl+l
sleep 0.5
xdotool key ctrl+a
xdotool type --delay 20 "$folder"
sleep 1
xdotool key Delete
sleep 0.3
xdotool key Return
for i in $(seq 1 20); do
  xdotool getwindowname "$dialog" >/dev/null 2>&1 || { echo "picker closed" >&2; exit 0; }
  sleep 0.5
done
echo "picker still open after Return; pressing Return again" >&2
xdotool windowfocus "$dialog" 2>/dev/null || true
xdotool key Return
sleep 1
xdotool getwindowname "$dialog" >/dev/null 2>&1 && { echo "picker still open" >&2; exit 1; }
echo "picker closed" >&2

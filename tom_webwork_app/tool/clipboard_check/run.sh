#!/bin/bash
# Exercises the runners' clipboard code off the machines it ships on.
#
# The Linux half runs against a real X server. The Windows half is
# cross-compiled and run under Wine, which is Wine's implementation of the
# clipboard and not Windows'. Neither writes to the clipboard of the machine
# this is run on: both happen inside a container.
#
#   tool/clipboard_check/run.sh            # both
#   tool/clipboard_check/run.sh linux      # one
#
# Needs Docker. The Windows image is amd64 and is slow under emulation.
set -e
cd "$(dirname "$0")"
APP="$(cd ../.. && pwd)"
for half in ${@:-linux windows}; do
  platform=""
  [ "$half" = windows ] && platform="--platform linux/amd64"
  docker build -q $platform -t "webwork-clipboard-$half" "$half" >/dev/null
  echo "== $half"
  docker run --rm $platform -v "$APP":/app:ro -v "$PWD/$half":/check:ro \
    "webwork-clipboard-$half" sh /check/check.sh
done

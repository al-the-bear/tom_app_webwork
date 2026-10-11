#!/usr/bin/env bash
# Runs the UI flow tests (test/ui_flows/) and writes a screenshot of every
# step to testlog/ui_flows/. Started by hand, never scheduled.
#   tool/run_ui_flows.sh                 # all flows
#   tool/run_ui_flows.sh WONETESTA6-3    # one flow, by its id
set -euo pipefail
cd "$(dirname "$0")/.."
args=(test --tags ui-flow test/ui_flows)
if [ $# -gt 0 ]; then args+=(--plain-name "$1"); fi
flutter "${args[@]}"
echo "Screenshots: $PWD/testlog/ui_flows"

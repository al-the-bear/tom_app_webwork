#!/bin/sh
# Inside the container. /src is the workspace container root (read-only);
# the packages are copied out of it so this run's build state never reaches
# the host's checkout.
set -e
mkdir -p /work
cd /src
# Only the packages the two targets reach (closure.py, run on the host).
tar -cf - --exclude=build --exclude=.dart_tool --exclude=testlog \
  --exclude='ephemeral' --exclude=node_modules --exclude=.git \
  $(cat /check/closure.txt) | tar -xf - -C /work
cd /work/app_webwork

echo "== kernel check (tool/platform_check/check.dart)"
dart /check/check.dill /tmp/kernel-check
echo "trash after the kernel check:"
find "$HOME/.local/share/Trash" -maxdepth 2 | sort

echo "== tom_webwork_workspace: flutter test"
(cd tom_webwork_workspace && flutter pub get >/dev/null && flutter test --reporter compact 2>&1 | tail -15)

echo "== tom_webwork_app on Linux: the integration test under Xvfb"
cd tom_webwork_app
flutter pub get >/dev/null
export DISPLAY=:99
Xvfb :99 -screen 0 1600x1000x24 >/dev/null 2>&1 &
sleep 1
dbus-run-session -- flutter test \
  integration_test/wonetestb15_workspace_platform_test.dart -d linux \
  --dart-define=WEBWORK_PICKER_ANSWER=/platform/answer_picker.sh 2>&1 | tail -25
echo "trash after the app run:"
find "$HOME/.local/share/Trash/files" -maxdepth 1 | sort

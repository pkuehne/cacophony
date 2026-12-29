#!/usr/bin/env bash
# Temporary: does Android let the published 1.1.0 use the local network?
set -uo pipefail
app=io.github.pkuehne.cacophony
perm=android.permission.ACCESS_LOCAL_NETWORK
curl -sSfL -o /tmp/a.apk https://github.com/pkuehne/cacophony/releases/download/v1.1.0/cacophony.apk
adb root; sleep 3; adb wait-for-device
adb shell getprop ro.build.version.sdk_full; adb shell getprop ro.build.version.sdk
adb install /tmp/a.apk
uid=$(adb shell pm list packages -U $app | sed 's/.*uid://' | tr -d '\r'); echo "uid $uid"
adb shell ip -4 addr | grep -E "^[0-9]|inet"
mkdir -p /tmp/w && echo hello > /tmp/w/index.html
python3 -m http.server 18099 -d /tmp/w > /dev/null 2>&1 & server=$!
node() { adb shell uiautomator dump /sdcard/u.xml > /dev/null 2>&1; adb shell cat /sdcard/u.xml | tr '>' '\n' | grep -m1 -E "(text|content-desc)=\"$1" | sed -E 's/.*bounds="\[([0-9]+),([0-9]+)\]\[([0-9]+),([0-9]+)\]".*/\1 \2 \3 \4/'; }
tap() { local b; for _ in $(seq 15); do b=$(node "$1"); [ -n "$b" ] && break; sleep 1; done; read -r a b c d <<< "$b"; adb shell input tap $(((a+c)/2)) $(((b+d)/2)); }
report() {
  echo "=== $1"
  adb shell dumpsys package $app | grep -E "LOCAL_NETWORK|NEARBY"
  echo "-- app's user to the host machine over the LAN:"
  adb shell "su $uid sh -c 'printf \"GET / HTTP/1.0\r\n\r\n\" | timeout 8 nc -w 6 10.0.2.2 18099; echo exit \$?'" 2>&1 | tail -3
  adb shell ss -ltn | grep 8787
  echo "-- host machine to the app:"
  curl -sS -m 8 -o /dev/null -w "HTTP %{http_code}\n" http://127.0.0.1:18080/ 2>&1
}
adb emu redir add tcp:18080:8787
adb shell monkey -p $app -c android.intent.category.LAUNCHER 1 > /dev/null 2>&1
tap "Create a room"; sleep 1; tap "Open the room"; sleep 5
report "as installed"
adb shell pm grant $app $perm; echo "grant exit $?"; sleep 3
report "after allowing it"
adb shell svc wifi disable; sleep 12; adb shell ip -4 addr | grep -E "^[0-9]|inet"
report "allowed, Wi-Fi off"
adb shell pm revoke $app $perm; sleep 3
adb shell monkey -p $app -c android.intent.category.LAUNCHER 1 > /dev/null 2>&1
tap "Create a room"; sleep 1; tap "Open the room"; sleep 5
report "revoked, Wi-Fi off"
kill $server
exit 0

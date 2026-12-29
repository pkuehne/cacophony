#!/usr/bin/env bash
# Runs inside an Android 17 emulator. Connects to the exact APK we publish from
# outside the phone, as a guest does. Connections made on the phone itself skip
# Android's local network rules, so no other test can notice when those block us.
set -uo pipefail
mkdir -p shots
app=io.github.pkuehne.cacophony
address=10.0.2.15 # Where the emulator delivers forwarded connections.
round=lan
. "$(dirname "$0")/screen.sh"
on_screen() {
  adb shell uiautomator dump /sdcard/ui.xml > /dev/null 2>&1
  adb shell cat /sdcard/ui.xml | tr '>' '\n' | grep -oE '(text|content-desc)="[^"]+"' | cut -c1-160 | sed "s/^/  $1: /"
}
fail() {
  echo "::error::$1"
  adb exec-out screencap -p > shots/lan-failed.png
  adb logcat -d > shots/lan-logcat.txt
  on_screen "on screen"
  adb shell dumpsys window | grep -E "mCurrentFocus|mFocusedApp"
  adb shell dumpsys package $app | grep "LOCAL_NETWORK: "
  echo "process $(adb shell pidof $app)"
  grep -E "flutter|FATAL|am_kill|GrantPermissions|PermissionController|InputDispatcher|InputReader|[Oo]bscur|[Uu]ntrusted|Dropping" shots/lan-logcat.txt | cut -c1-260 | tail -40
  exit 1
}

adb shell settings put global window_animation_scale 0
adb shell settings put global hide_error_dialogs 1
adb install apk/cacophony.apk || exit 1
# The forwarded connections arrive on the wired interface, which Android uses
# only when there is no Wi-Fi.
adb shell svc wifi disable
for _ in $(seq 30); do adb shell ip -4 addr | grep -q "$address/" && break; sleep 1; done
adb emu redir add tcp:18080:8787 || exit 1

guest() { curl -s -m 8 -o /dev/null -w '%{http_code}' -H "Host: $address:8787" http://127.0.0.1:18080/; }
expect_guest() {
  local got
  got=$(guest)
  echo "Guest, $2: $got"
  [ "$got" = "$1" ] || fail "$2: a guest got $got, not $1 (000 means no answer)"
}
asking() { adb shell dumpsys window | grep mCurrentFocus | grep -q GrantPermissionsActivity; }
# Answers Android's question, which sometimes ignores a tap from a script.
answer() {
  local try at
  for try in 1 2 3 4; do
    at=$(find_node "$1") || fail "Android's question has no \"$1\""
    # shellcheck disable=SC2086
    adb shell input tap $at
    for _ in 1 2 3 4; do
      sleep 1
      asking || { echo "Answered \"$1\" at $at, tap $try"; return 0; }
    done
    echo "Still asking after tap $try at $at"
  done
  fail "Android ignored every \"$1\""
}
open_room() {
  adb shell monkey -p $app -c android.intent.category.LAUNCHER 1 > /dev/null 2>&1
  tap "Create a room" && sleep 1 && tap "Open the room" || fail "The room did not open"
}

open_room
find_node "Allow" > /dev/null || fail "Android did not ask for permission"
adb exec-out screencap -p > shots/lan-asked.png
on_screen "asked"
adb shell ss -ltn | grep -q "$address:8787" || fail "The app is not listening on $address"
# Proves that this test can tell the difference.
expect_guest 000 "before anyone answers"
answer "Don.*t allow"
find_node ".*People can.*t join yet.*" > /dev/null || fail "Refusing was not explained"
adb exec-out screencap -p > shots/lan-refused.png
expect_guest 000 "after refusing"

tap "Allow" || fail "No way to think again"
sleep 2
find_node "Don.*t allow" > /dev/null || fail "Android did not ask again"
on_screen "asked again"
answer "Allow"
find_node ".*Scan to join" > /dev/null || fail "Allowing did not bring up the code"
adb exec-out screencap -p > shots/lan-allowed.png
expect_guest 200 "after allowing"

adb shell am force-stop $app
open_room
find_node ".*Scan to join" > /dev/null || fail "Asked again although it was allowed"
expect_guest 200 "in the next room"
adb logcat -d | grep -E "InputDispatcher|[Oo]bscur|[Uu]ntrusted|Dropping" | cut -c1-220 | tail -15
echo "Guests can reach the published app on Android 17"

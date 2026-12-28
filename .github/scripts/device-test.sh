#!/usr/bin/env bash
# Runs inside the emulator action. Tests the debug build, then checks that the
# exact APK we publish starts and opens a room. Leaves screenshots in shots/.
set -uo pipefail
mkdir -p shots
adb shell settings put global window_animation_scale 0
adb shell settings put system screen_off_timeout 1800000

( i=0; while true; do adb exec-out screencap -p > "shots/test-$(printf %03d $i).png"; i=$((i+1)); sleep 1.5; done ) &
camera=$!
( cd host_app && flutter test integration_test --timeout 8m )
result=$?
kill $camera

adb logcat -c
adb uninstall io.github.pkuehne.cacophony > /dev/null 2>&1
adb install apk/cacophony.apk || exit 1
adb shell monkey -p io.github.pkuehne.cacophony -c android.intent.category.LAUNCHER 1 > /dev/null
sleep 8
# Taps the centre of the first node whose description or text matches $1.
tap() {
  adb shell uiautomator dump /sdcard/ui.xml > /dev/null
  local b
  b=$(adb shell cat /sdcard/ui.xml | tr '>' '\n' | grep -m1 -E "(text|content-desc)=\"$1" | sed -E 's/.*bounds="\[([0-9]+),([0-9]+)\]\[([0-9]+),([0-9]+)\]".*/\1 \2 \3 \4/')
  if [ -z "$b" ]; then echo "Release build: no \"$1\" on screen"; adb exec-out screencap -p > shots/release-missing.png; return 1; fi
  read -r x1 y1 x2 y2 <<< "$b"
  adb shell input tap $(((x1 + x2) / 2)) $(((y1 + y2) / 2))
  sleep 3
}
adb exec-out screencap -p > shots/release-home.png
tap "Create a room" && tap "Open the room" || result=1
adb exec-out screencap -p > shots/release-room.png
adb shell input swipe 500 1500 500 400; sleep 1
adb exec-out screencap -p > shots/release-activities.png
if tap ".*Group Vote"; then sleep 5; adb exec-out screencap -p > shots/release-vote.png; else result=1; fi
adb logcat -d > shots/release-logcat.txt
if ! adb shell pidof io.github.pkuehne.cacophony > /dev/null; then echo "Release build is not running"; result=1; fi
exit $result

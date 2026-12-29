#!/usr/bin/env bash
# Runs inside the emulator action. Tests the debug build, then checks that the
# exact APK we publish starts and opens a room. Leaves screenshots in shots/.
set -uo pipefail
mkdir -p shots
adb shell settings put global window_animation_scale 0
adb shell settings put system screen_off_timeout 1800000
# Android otherwise covers the screen with a dialog when any app stops
# responding, including the emulator's own launcher. With this set, it closes
# that app instead, so if ours stops responding its screen goes missing and the
# checks below still fail.
adb shell settings put global hide_error_dialogs 1
adb shell am broadcast -a android.intent.action.CLOSE_SYSTEM_DIALOGS > /dev/null 2>&1

( i=0; while true; do adb exec-out screencap -p > "shots/test-$(printf %03d $i).png"; i=$((i+1)); sleep 1.5; done ) &
camera=$!
adb logcat -c
adb logcat -b all -v time > shots/test-logcat.txt &
logger=$!
# --timeout only counts once the test is running, so a lost connection to the
# app needs a limit of its own.
( cd host_app && timeout --kill-after=20 360 flutter test integration_test --timeout 5m --verbose ) > shots/test-output.txt 2>&1
result=$?
kill $camera $logger
grep -E "tests? passed|tests? failed|No tests were found|❌|✅|Hosting on" shots/test-output.txt
if [ $result -ne 0 ]; then
  echo "::error::Device test exited with $result (124 means it hit the time limit)"
  echo "== App and system events"
  grep -E "ANR in|am_anr|am_crash|am_kill|am_proc_died|am_proc_start|FATAL|Fatal signal|lowmemorykiller|has died|OutOfMemory|E/flutter|I/flutter" shots/test-logcat.txt |
    grep -E "cacophony|webview|nexuslauncher|system_server|flutter|FATAL|Fatal|lowmemory" | tail -80
  echo "== Screens rebuilt, configuration changes and Play services"
  grep -E "wm_relaunch|wm_create_activity|wm_destroy_activity|wm_on_create|wm_on_destroy|configuration_changed|Config changes|FontsProvider|FontsContract|fonts\.provider|gms\.persistent.*(died|kill|start|exit)|(died|kill|exit|start).*gms\.persistent|force.?stop|PACKAGE_REPLACED|Killing " shots/test-logcat.txt |
    cut -c1-420 | tail -90
  echo "== End of the test tool's output"
  grep -vE "^ *$|Unzipping|Downloading" shots/test-output.txt | cut -c1-300 | tail -100
fi

adb logcat -c
adb uninstall io.github.pkuehne.cacophony > /dev/null 2>&1
adb install apk/cacophony.apk || exit 1
app=io.github.pkuehne.cacophony

# Prints the centre of the first node whose text or description matches $1.
# Flutter describes its screen only once an inspector has connected, and that
# takes a moment, so a single early look can find nothing. Hence the deadline.
find_node() {
  local deadline=$((SECONDS + 30)) b
  while [ $SECONDS -lt $deadline ]; do
    adb shell rm -f /sdcard/ui.xml
    adb shell uiautomator dump /sdcard/ui.xml > /dev/null 2>&1
    b=$(adb shell cat /sdcard/ui.xml 2>/dev/null | tr '>' '\n' | grep -m1 -E "(text|content-desc)=\"$1" |
      sed -E 's/.*bounds="\[([0-9]+),([0-9]+)\]\[([0-9]+),([0-9]+)\]".*/\1 \2 \3 \4/')
    if [ -n "$b" ]; then
      read -r x1 y1 x2 y2 <<< "$b"
      echo $(((x1 + x2) / 2)) $(((y1 + y2) / 2))
      return 0
    fi
    sleep 1
  done
  return 1
}

explain() {
  echo "::error::Release build, launch $round: no \"$1\" within 30 seconds"
  adb exec-out screencap -p > "shots/release-$round-missing.png"
  echo "On screen:"
  adb shell cat /sdcard/ui.xml 2>&1 | tr '>' '\n' | grep -oE '(package|text|content-desc)="[^"]+"' | sort | uniq -c | head -40
  echo "Focus:"; adb shell dumpsys window | grep -E "mCurrentFocus|mFocusedApp"
  echo "Problems logged:"; adb logcat -d | grep -E "FATAL|ANR in|AndroidRuntime|E/flutter|E flutter" | tail -30
}

tap() {
  local at
  at=$(find_node "$1") || { explain "$1"; return 1; }
  # shellcheck disable=SC2086
  adb shell input tap $at
}

# Android closes every app holding on to a provider when that provider's own
# process dies, so it matters whether ours is on this list.
fonts() {
  echo "Font service, $1:" "$(adb shell dumpsys activity providers 2>/dev/null | grep -A40 "FontsProvider" | grep -E -- "-> [0-9]+:$app" | tr -s ' ' | sort -u | tr '\n' ';')"
}

release_round() {
  adb shell am force-stop $app
  local started=$SECONDS
  adb shell monkey -p $app -c android.intent.category.LAUNCHER 1 > /dev/null 2>&1
  find_node "Create a room" > /dev/null || { explain "Create a room"; return 1; }
  echo "Release build, launch $round: home screen found after $((SECONDS - started))s"
  adb exec-out screencap -p > "shots/release-$round-home.png"
  fonts home
  tap "Create a room" && sleep 1 && tap "Open the room" || return 1
  find_node ".*Scan to join" > /dev/null || { explain "Scan to join"; return 1; }
  adb exec-out screencap -p > "shots/release-$round-room.png"
  fonts room
  adb shell input swipe 500 1500 500 400; sleep 1
  tap ".*Group Vote" || return 1
  # Appears only after the module's own JavaScript has run in the WebView.
  find_node ".*Write a question" > /dev/null || { explain "Write a question"; return 1; }
  adb exec-out screencap -p > "shots/release-$round-vote.png"
  adb shell pidof $app > /dev/null || { explain "running app"; return 1; }
  echo "Release build, launch $round: opened a room and Group Vote"
}

for round in 1 2 3; do
  release_round || { result=1; break; }
done

# Runs $2 with Group Vote open, then checks that the same process still shows it.
# $3 must appear in the event log, or the disturbance did not happen.
survives() {
  local before after
  round="after $1"
  before=$(adb shell pidof $app)
  fonts "before $1"
  adb logcat -b all -c
  eval "$2"
  sleep 8
  adb logcat -b all -d > "shots/release-$1.txt"
  if ! grep -qE "$3" "shots/release-$1.txt"; then echo "::error::$1 did not happen, so nothing was tested"; return 1; fi
  after=$(adb shell pidof $app)
  if [ -z "$before" ] || [ "$before" != "$after" ]; then
    echo "::error::The app did not survive: $1 (process $before, then ${after:-none})"
    grep -E "am_kill|am_crash|FATAL|has died" "shots/release-$1.txt" | tail -15
    return 1
  fi
  find_node ".*Write a question" > /dev/null || { explain "Write a question"; return 1; }
  # A frozen picture is not enough: the page must still react.
  tap "Back to lobby" || return 1
  sleep 1; adb shell input swipe 500 1500 500 400; sleep 1
  tap ".*Group Vote" || return 1
  find_node ".*Write a question" > /dev/null || { explain "Write a question"; return 1; }
  echo "Release build: the room survived $1"
}
if [ $result -eq 0 ] || [ "$round" = 3 ]; then
  survives "a rebuilt screen" "adb shell settings put secure font_weight_adjustment 300" "wm_relaunch.*$app" || result=1
  adb shell settings put secure font_weight_adjustment 0; sleep 5
  adb shell pidof $app > /dev/null || { round=reopen; release_round; }
  survives "a Play services restart" "adb shell 'su 0 kill -9 \$(pidof com.google.android.gms.persistent)'" "am_proc_died.*gms.persistent" || result=1
fi
adb logcat -d > shots/release-logcat.txt
exit $result

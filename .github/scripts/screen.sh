# Finds and taps things on the emulator's screen. Sourced by the device tests, which
# set $app to the app's id and $round to a name for messages and screenshots.
# shellcheck shell=bash disable=SC2154

# Prints the centre of the first node whose text or description starts with $1.
# End $1 with a double quote to match the whole of it.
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

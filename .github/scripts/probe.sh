#!/usr/bin/env bash
# Temporary: what does Android 17's question look like, first and second time?
set -uo pipefail
app=io.github.pkuehne.cacophony; perm=android.permission.ACCESS_LOCAL_NETWORK; round=probe; mkdir -p shots
. "$(dirname "$0")/screen.sh"
nodes() { echo "== $1"; adb shell uiautomator dump /sdcard/ui.xml > /dev/null 2>&1; adb shell cat /sdcard/ui.xml | tr '>' '\n' | grep -E 'text="[^"]+"|clickable="true"' | sed -E 's/.* text="([^"]*)".*resource-id="([^"]*)" class="([^"]*)".*clickable="([^"]*)" enabled="([^"]*)".*bounds="([^"]*)".*/  \1 | \2 | \3 | click \4 | \6/' | cut -c1-220; }
shot() { adb exec-out screencap -p > /tmp/s.png; python3 -c "
from PIL import Image;import io,base64
i=Image.open('/tmp/s.png').convert('RGB');i.thumbnail((324,720));b=io.BytesIO();i.save(b,'JPEG',quality=45);s=base64.b64encode(b.getvalue()).decode()
for k in range(0,len(s),200):print('IMG $1 '+s[k:k+200])"; }
state() { echo "state: $(adb shell dumpsys package $app | grep 'LOCAL_NETWORK: ' | tr -s ' ') focus $(adb shell dumpsys window | grep -m1 mCurrentFocus)"; }
adb shell settings put global window_animation_scale 0
adb install apk/cacophony.apk
open_room() { adb shell monkey -p $app -c android.intent.category.LAUNCHER 1 > /dev/null 2>&1; tap "Create a room" && sleep 1 && tap "Open the room"; sleep 4; }
open_room; nodes first; shot first
tap "Don.*t allow"; sleep 3; state; nodes refused; shot refused
tap "Allow"; sleep 4; nodes second; shot second
at=$(find_node "Allow"); echo "tapping $at"
adb logcat -c
adb shell input tap $at; sleep 3; state; nodes afterTap; shot afterTap
adb logcat -d | grep -iE "permissioncontroller|GrantPerm|InputDisp|obscured" | cut -c1-250 | tail -25
adb shell am force-stop $app; adb shell pm revoke $app $perm; adb shell pm clear-permission-flags $app $perm user-set user-fixed
open_room; nodes freshAgain; at=$(find_node "Allow"); echo "tapping $at"; adb shell input tap $at; sleep 3; state
exit 0

P=com.ariuan.snake.demo
adb install -r android/app/build/outputs/apk/demo/debug/*.apk
adb shell pm grant $P android.permission.POST_NOTIFICATIONS
adb shell settings put global hide_error_dialogs 1
sudo apt-get install -y -q imagemagick >/dev/null 2>&1
sleep 15
open() { adb shell am force-stop $P; adb shell am start -W -n $P/com.ariuan.snake.MainActivity "$@" >/dev/null; sleep 7; }
pic() { adb exec-out screencap -p > /tmp/$1.png; convert /tmp/$1.png -resize 38% -quality 60 /tmp/$1.jpg; echo "BEGIN-PICTURE $1"; base64 -w 200 /tmp/$1.jpg; echo "END-PICTURE $1"; }
tap() { adb shell uiautomator dump /sdcard/u.xml >/dev/null; adb shell cat /sdcard/u.xml | python3 -c "
import re,sys
x=sys.stdin.read()
m=[n for n in re.findall(r'<node [^>]*>',x) if sys.argv[1] in n]
print(len(m),file=sys.stderr)
if m:
  a=[int(v) for v in re.findall(r'\d+',re.search(r'bounds=\"([^\"]*)\"',m[-1])[1])]
  print((a[0]+a[2])//2,(a[1]+a[3])//2)
" "$1" > /tmp/at; [ -s /tmp/at ] && adb shell input tap $(cat /tmp/at); sleep 3; }
down() { adb shell input swipe 500 1700 500 500 400; sleep 1; }
open --es page policies --ez on true --ei policy 4 --es tab rules
pic p4-a; down; pic p4-b; down; pic p4-c; down; pic p4-d
open --es page policies --ez on true --ei policy 4 --es tab rules
for i in 1 2 3 4; do tap "Shop Without Ads"; adb shell uiautomator dump /sdcard/u.xml >/dev/null; adb shell cat /sdcard/u.xml | grep -q "Not Yet" && break; down; done
pic ask
tap "Not Yet"; adb shell input swipe 500 600 500 1900 300; adb shell input swipe 500 600 500 1900 300; sleep 1; pic notyet
open --es page policies --ez on true --ei policy 2 --es tab rules
down; pic p2; tap "version 2.1"; pic p2-made
adb logcat -b crash -d | head -40

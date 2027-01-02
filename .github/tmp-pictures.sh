P=com.ariuan.snake.demo
adb install -r android/app/build/outputs/apk/demo/debug/*.apk
adb shell pm grant $P android.permission.POST_NOTIFICATIONS
adb shell settings put global hide_error_dialogs 1
sudo apt-get install -y -q imagemagick >/dev/null 2>&1
sleep 15
open() { adb shell am force-stop $P; adb shell am start -W -n $P/com.ariuan.snake.MainActivity "$@" >/dev/null; sleep 7; }
pic() { adb exec-out screencap -p > /tmp/$1.png; convert /tmp/$1.png -resize 36% -quality 60 /tmp/$1.jpg; echo "BEGIN-PICTURE $1"; base64 -w 200 /tmp/$1.jpg; echo "END-PICTURE $1"; }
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
flip() { tap "$1"; adb shell input tap 945 $(cut -d' ' -f2 /tmp/at); sleep 2; }
open --es page policies --ez on true --ei policy 4 --es tab rules
down; down; down; down; flip "Shop Without Ads"; pic ask
tap "Not Yet"; for i in 1 2; do adb shell input swipe 500 700 500 1500 500; done; sleep 1; pic notyet
down; down; down; pic more; down; pic more2
open --es page policies --ez on true --ei policy 2 --es tab rules
down; down; pic p2; tap "ersion 2.1"; sleep 2; pic p2-made; tap "Use"; pic p2-used; down; pic p2-used2; down; down; pic p2-used3
adb logcat -b crash -d | head -40

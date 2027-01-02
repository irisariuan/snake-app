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
down() { adb shell input swipe 500 1500 500 900 500; sleep 1; }
seek() { for i in 1 2 3 4 5 6 7 8 9 10 11 12; do tap0 "$1"; [ -s /tmp/at ] && break; down; done; echo "seek $1: $(cat /tmp/at)"; }
tap0() { adb shell uiautomator dump /sdcard/u.xml >/dev/null; adb shell cat /sdcard/u.xml | python3 -c "
import re,sys
for n in re.findall(r'<node [^>]*>',sys.stdin.read()):
  if 'text=\"'+sys.argv[1] in n:
    a=[int(v) for v in re.findall(r'\d+',re.search(r'bounds=\"([^\"]*)\"',n)[1])]
    if a[3]<2200 and a[3]-a[1]>20: print((a[0]+a[2])//2,(a[1]+a[3])//2); break
" "$1" > /tmp/at; }
hit() { adb shell input tap $(cat /tmp/at); sleep 4; }
open --es page policies --ez on true --ei policy 4 --es tab rules
seek "Shop Without"; adb shell input tap 960 $(cut -d' ' -f2 /tmp/at); sleep 3; pic ask
tap0 "Not Yet"; hit; for i in 1 2; do adb shell input swipe 500 700 500 1500 500; done; sleep 1; pic notyet
open --es page policies --ez on true --ei policy 2 --es tab rules
seek "Version 2.1"; hit; pic p2-made; down; pic p2-made2; tap0 "Use"; hit; pic p2-used; down; pic p2-used2
adb logcat -b crash -d | head -40

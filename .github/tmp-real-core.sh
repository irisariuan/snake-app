P=com.ariuan.snake
adb install -r android/app/build/outputs/apk/full/debug/*.apk
adb shell pm grant $P android.permission.POST_NOTIFICATIONS
adb shell settings put global hide_error_dialogs 1
adb shell settings put secure show_ime_with_hard_keyboard 0
sleep 12
adb shell run-as $P mkdir -p files/core
adb push .github/tmp-seed.json /data/local/tmp/seed.json; adb shell chmod 644 /data/local/tmp/seed.json
adb shell "cat /data/local/tmp/seed.json | run-as $P sh -c 'cat > files/core/client.json'"
open() { adb shell am force-stop $P; adb shell am start -W -n $P/$P.MainActivity --es page policies --ei policy $1 --es tab rules >/dev/null; sleep 7; }
pic() { adb exec-out screencap -p > /tmp/$1.png; convert /tmp/$1.png -resize 36% -quality 60 /tmp/$1.jpg; echo "BEGIN-PICTURE $1"; base64 -w 200 /tmp/$1.jpg; echo "END-PICTURE $1"; }
saved() { echo "SAVED $1"; adb shell run-as $P cat files/core/client.json | python3 -c "
import json,sys
c=json.load(sys.stdin)
for p in c['policies']: print('  ',p['name'],json.dumps({k:v for k,v in p.items() if k in ('domains','mitm','lists','mitm_held','mitm_agreed')}))"; }
down() { adb shell input swipe 500 1500 500 900 500; sleep 1; }
find_() { adb shell uiautomator dump /sdcard/u.xml >/dev/null; adb shell cat /sdcard/u.xml | python3 -c "
import re,sys
for n in re.findall(r'<node [^>]*>',sys.stdin.read()):
  if 'text=\"'+sys.argv[1] in n:
    a=[int(v) for v in re.findall(r'\d+',re.search(r'bounds=\"([^\"]*)\"',n)[1])]
    if a[3]<2250 and a[3]-a[1]>20: print((a[0]+a[2])//2,(a[1]+a[3])//2); break
" "$1" > /tmp/at; }
seek() { for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14; do find_ "$1"; [ -s /tmp/at ] && break; down; done; echo "seek $1: $(cat /tmp/at)"; }
hit() { adb shell input tap $(cat /tmp/at); sleep 4; }
# a line more at the end of the rules
line() { seek "@rules 2.1"; hit; adb shell input keycombination 113 123; sleep 1; adb shell input keyevent 66; adb shell input text "$1"; sleep 3; adb shell input keyevent 111; sleep 1; }
save() { find_ "Save"; hit; }
saved seed
# 1 and 2: a policy in version 2
open 1; seek "@rules 2.1"; pic two; line "more.example"; pic two-more; save; pic two-saved; saved "version 2 to 2.1"
open 1; seek "@rules 2.1"; pic two-again
# a policy in version 1
open 4; seek "Version 2.1"; hit; pic one-made; find_ "Use"; hit; save; pic one-saved; saved "version 1 to 2.1"
# 3: a list with MITM rules
open 2; seek "Shop Without"; adb shell input tap 960 $(cut -d' ' -f2 /tmp/at); sleep 3; pic ask; find_ "Not Yet"; hit; save; saved "not yet"
open 2; seek "Use these rules here"; pic waits; hit; save; saved "yes"
open 2; seek "@rules 2.1"; pic yes
# 4: rules that contradict each other
open 3; line 'a.example\ -\>\ redirect\(c.example\)'; pic clash; save; pic clash-save; saved "clash"
adb logcat -b crash -d | head -60

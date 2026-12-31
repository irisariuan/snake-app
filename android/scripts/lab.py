import glob, os, re, subprocess, time
P = "com.ariuan.snake.demo"
os.makedirs("out", exist_ok=True)
def adb(*a): return subprocess.run(["adb", *a], capture_output=True).stdout
def sh(c): return adb("shell", c).decode(errors="replace")
def nodes():
    for _ in range(4):
        sh("uiautomator dump /sdcard/u.xml")
        x = sh("cat /sdcard/u.xml")
        if "<node" in x: return re.findall(r'<node [^>]*?text="([^"]*)"[^>]*?content-desc="([^"]*)"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', x)
        time.sleep(2)
    return []
def tap(text, scroll=6):
    for _ in range(scroll):
        for t, d, a, b, c, e in nodes():
            if text in (t, d):
                sh(f"input tap {(int(a)+int(c))//2} {(int(b)+int(e))//2}"); time.sleep(2); return True
        sh("input swipe 540 1700 540 900 400"); time.sleep(1)
    print("NOT FOUND", text, [n[0] for n in nodes()]); return False
def shot(n):
    time.sleep(1); open(f"out/{n}.png", "wb").write(adb("exec-out", "screencap", "-p"))
    print("shot", n, "alive", bool(sh(f"pidof {P}").strip()))
def start(extra):
    sh(f"am force-stop {P}"); sh(f"am start -W -n {P}/com.ariuan.snake.MainActivity --es page policies --ez on true {extra}"); time.sleep(8)
adb("install", "-r", glob.glob("android/app/build/outputs/apk/demo/debug/*.apk")[0])
sh(f"pm grant {P} android.permission.POST_NOTIFICATIONS"); sh("settings put global hide_error_dialogs 1"); sh("cmd uimode night no"); time.sleep(20)
def see(text, at=500):
    for _ in range(9):
        for t, d, a, b, c, e in nodes():
            if text in (t, d):
                y = int(b)
                if y > at + 100: sh(f"input swipe 540 {y} 540 {at} 1500"); time.sleep(1)
                return
        sh("input swipe 540 1700 540 1000 500"); time.sleep(1)
    print("NOT FOUND", text)
start("--ei policy 2 --es tab rules"); see("Rule language"); tap("Version 2 (Hiss)"); shot("1-convert"); see("New rules in the MITM tab", 700); shot("2-convert-tab"); tap("Use")
tap("MITM"); see("Sites to intercept", 300); shot("3-tab"); see("Add a fake response", 1300); shot("4-tab-below")
see("How to write commands", 900); tap("How to write commands"); shot("5-help")
start("--ei policy 1 --es tab rules"); see("Rule language"); shot("6-lists-block")
start("--ei policy 2 --es tab rules"); see("Rule language"); tap("Version 2 (Hiss)"); tap("Use"); tap("Save"); shot("7-saved")
print(adb("logcat", "-b", "crash", "-d").decode(errors="replace")[-3000:])

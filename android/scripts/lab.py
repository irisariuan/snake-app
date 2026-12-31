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
start(""); shot("1-policies")
start("--ei policy 2 --es tab rules"); shot("2-version-1")
tap("Version 2 (Hiss)"); shot("3-preview")
sh("input swipe 540 1800 540 700 400"); shot("3b-preview")
tap("Use"); shot("4-used"); sh("input swipe 540 1800 540 900 400"); shot("4b-used")
start("--ei policy 4 --es tab rules"); shot("5-hiss"); sh("input swipe 540 1800 540 900 400"); shot("5b-hiss")
start("--ei policy 4 --es tab mitm"); shot("6-mitm")
start("--ei policy 1 --es tab rules"); shot("7-blocked")
sh("cmd uimode night yes"); start("--ei policy 4 --es tab rules"); shot("8-dark")
print(adb("logcat", "-b", "crash", "-d").decode(errors="replace")[-3000:])

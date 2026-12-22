"""Installs and starts grandMA3 onPC on the runner, gets rig/boot.lua going inside it, then runs every
rig/probes/*.lua and rig/outside/*.py|*.ps1 in file-name order. Results land in C:/rig/out."""
import glob
import json
import os
import re
import shutil
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE + "/lib")
import rigctl  # noqa: E402
import win  # noqa: E402
from rigctl import RIG, log, out  # noqa: E402

T0 = time.time()
DEADLINE = T0 + 39 * 60
BIN = r"C:\Program Files\MALightingTechnology\gma3_2.5.1\bin"
APP = "app_gma3.exe"
summary = {"stages": [], "steps": {}}
shots = 0


def stage(name, **kw):
    summary["stages"].append(dict(t=round(time.time() - T0, 1), name=name, **kw))
    log("==", name, json.dumps(kw, default=str)[:3000])
    json.dump(summary, open(out("summary.json"), "w"), indent=1, default=str)


def shot(label):
    global shots
    shots += 1
    im = win.grab()
    im.convert("RGB").save(out(f"shots/{shots:03d}-{label}.jpg"), quality=82)
    return im


def ps(cmd):
    r = subprocess.run(["powershell", "-NoProfile", "-Command", cmd], capture_output=True, text=True, errors="replace")
    return (r.stdout + r.stderr).strip()


def procs():
    t = subprocess.run(["tasklist", "/fo", "csv", "/nh"], capture_output=True, text=True, errors="replace").stdout
    p = {}
    for l in t.splitlines():
        c = l.strip('"').split('","')
        if len(c) > 1 and re.match(r"app_|gma3|MA", c[0]):
            p[int(c[1])] = c[0]
    return p


def ma_windows():
    p = procs()
    return [dict(w, exe=p[w["pid"]]) for w in win.windows() if w["pid"] in p]


def find(words, pat):
    for t, x, y in words:
        if re.search(pat, t, re.I):
            return x, y
    return None


def install():
    exe = glob.glob(RIG + "/dl/x/**/grandMA3_onPC*.exe", recursive=True)[0]
    t = time.time()
    r = subprocess.Popen([exe, "/S"])
    while r.poll() is None and time.time() - t < 600:
        time.sleep(1)
        if int(time.time() - t) % 30 == 29:
            log("installing", [(w["title"], w["cls"]) for w in win.windows() if w["title"]])
            shot("installing")
            no = find(win.ocr(win.grab()), r"^don.?t install this driver")
            if no:  # the USB wing driver: nothing here needs it
                win.click(*no)
    for _ in range(60):  # the silent installer can return before it is finished
        if os.path.exists(BIN + "\\app_system.exe") and os.path.exists(BIN + "\\" + APP):
            break
        time.sleep(2)
    stage("installed", code=r.returncode, secs=round(time.time() - t), bin=os.path.isdir(BIN))
    shutil.rmtree(RIG + "/dl", ignore_errors=True)
    for f in glob.glob(BIN + "/*.exe"):
        subprocess.run(["netsh", "advfirewall", "firewall", "add", "rule", "name=rig", "dir=in", "action=allow", "program=" + f],
                       capture_output=True)


def start():
    subprocess.Popen([BIN + "\\app_system.exe", "HOSTTYPE=onPC"], cwd=BIN, creationflags=subprocess.CREATE_NEW_CONSOLE,
                     env=dict(os.environ, LP_NUM_THREADS="2"))  # lavapipe's own drawing threads
    stage("started")


def main_window():
    for w in ma_windows():
        l, t, r, b = w["rect"]
        if w["exe"] == APP and w["cls"] != "ConsoleWindowClass" and r - l > 700:
            return w
    return None


def share_cpu():
    """onPC draws on the processor here and would take all of it: it gets three of the four, this script the last."""
    for pid, exe in procs().items():
        if pid not in shared:
            shared.add(pid)
            stage("processors", exe=exe, **win.schedule(pid, 0b0111, 0x20))


shared = set()


def wait_ready(limit=1000):
    """Answers onPC's start-up notices and waits for the main window with its command line."""
    end, last, placed, seen, agreed, full = time.time() + limit, None, 0, 0, 0, 0
    while time.time() < end:
        time.sleep(2)
        ws = ma_windows()
        state = str([(w["exe"], w["title"], w["cls"], w["rect"]) for w in ws])
        if state != last:
            last = state
            shot("start")
            log(sorted(set(procs().values())), state)
        if not procs():
            stage("onPC has closed itself")
            return False
        dialogs = [w for w in ws if w["cls"] == "#32770"]
        for w in dialogs:
            said = win.dialog_text(w["hwnd"])
            stage("onPC says", title=w["title"], text=said)
            t = " ".join(said)
            if "Do you really want to start" in t:
                win.press(w["hwnd"], "Yes")
            elif "at least 4 CPU cores" in t:
                # Advice about smooth playback; it counts real cores and the runner has 4 threads on 2.
                share_cpu()  # first, or onPC leaves this script no processor to press with
                win.press(w["hwnd"], "OK")
            else:
                return False  # anything else is a refusal: report it, don't work around it
            time.sleep(1)
        w = main_window()
        if dialogs or not w:
            continue
        share_cpu()
        if placed != w["hwnd"]:
            placed = w["hwnd"]
            stage("window", **w)
            win.place(w["hwnd"], -8, 0, 1936, 1040)
            log(load())
            time.sleep(1)
            continue
        im = win.grab()
        top = win.ocr(im.crop((0, 0, 1920, 170)))
        log("   top:", " | ".join(t for t, _, _ in top)[:400])
        if find(top, r"DO ?NOT ?agree"):  # the licence agreement, then the software agreement with the release notes
            # The owner of the repo has accepted this agreement and asked for it to be accepted here for them.
            yes = find(top, r"^\W*[Il1|] ?agree\W*$")
            agreed += 1
            light = win.brightness(im, *yes) if yes else 0
            stage("licence agreement", tries=agreed, agree_at=yes, label_brightness=light)
            if agreed > 40:
                return False
            if yes and light > 170:
                win.click(*yes)
                stage("pressed I agree")
            elif agreed % 3 == 2:
                win.drag(1902, 163, 1902, 1035)  # the scroll bar's handle
            else:
                # The button stays grey until the text has been scrolled to its end.
                if agreed == 1:
                    win.front(w["hwnd"])
                win.wheel(800, 500, -120)
            time.sleep(3)
            shot("licence")
            continue
        seen += 1
        words = win.ocr(im) if seen % 3 == 1 else []
        if words:
            log("   all:", " | ".join(t for t, _, _ in words)[:2500])
            shot("main")
        low = win.ocr(im.crop((0, 760, 1920, 860)))
        at = find(low, CMDLINE)
        log("   bottom:", at, " | ".join(t for t, _, _ in low)[:400])
        if at:
            at = (at[0], at[1] + 760)
        if at or seen > 6:
            stage("main window", window=main_window(), cmdline=at)
            log(load())
            return True
    return False


CMDLINE = r"\[Fixture\]|Admin.*>|Fixture ?[>\]]"


def boot(tries=4):
    """Types the one line that loads boot.lua. Keyboard shortcuts may be on, so every other try presses F10 first."""
    f = RIG + "/state/boot.txt"
    for n in range(tries):
        if os.path.exists(f):
            os.remove(f)
        w = main_window()
        if not w:
            return False
        win.front(w["hwnd"])
        time.sleep(0.5)
        if n:
            win.key("ESC")
            win.key("ESC")
            win.key("F10")
            time.sleep(0.5)
        at = find(win.ocr(win.grab()), CMDLINE)
        if at:
            win.click(at[0] + 250, at[1])
            time.sleep(0.5)
        shot(f"boot{n}-before")
        win.text("Lua \"dofile('C:/rig/boot.lua')\"")
        time.sleep(0.6)
        shot(f"boot{n}-typed")
        win.key("ENTER")
        for _ in range(60):
            time.sleep(0.25)
            if os.path.exists(f):
                stage("boot.lua runs", attempt=n, says=open(f).read())
                return True
        shot(f"boot{n}-after")
    return False


def load():
    return ps("Get-Process app_*,python*,MsMpEng -ErrorAction SilentlyContinue | Format-Table Name,CPU,PriorityClass,@{n='MB';e={[int]($_.WS/1MB)}} -AutoSize")


def alive():
    return APP in procs().values()


def beat_age():
    try:
        return time.time() - int(open(RIG + "/state/beat.txt").read())
    except (OSError, ValueError):
        return 1e9


def up():
    start()
    return wait_ready() and boot()


def restart(why):
    stage("restart", why=why)
    shot("hung")
    for n in ("app_gma3.exe", "app_system.exe", "app_systemcheck.exe", "app_terminal.exe"):
        subprocess.run(["taskkill", "/f", "/im", n], capture_output=True)
    time.sleep(5)
    return up()


def what_happened(name):
    """What Windows and onPC say about a stop: the event log's entry, the windows, the end of onPC's own text log."""
    stage("stopped", during=name, procs=procs(), windows=ma_windows())
    log(ps("Get-WinEvent -FilterHashtable @{LogName='Application'; StartTime=(Get-Date).AddMinutes(-4)} -ErrorAction SilentlyContinue | "
           "Where-Object { $_.Message -match 'gma3|app_' } | Select-Object -First 4 | ForEach-Object { \"$($_.TimeCreated) $($_.ProviderName) $($_.Id)`n$($_.Message)\" }")[:3500])
    base = "C:/ProgramData/MALightingTechnology"
    new = [f for f in glob.glob(base + "/**/*", recursive=True) if os.path.isfile(f) and time.time() - os.path.getmtime(f) < 120]
    log("   files of the last 2 minutes:", [(f[len(base):], os.path.getsize(f)) for f in sorted(new, key=os.path.getmtime)][-25:])
    for f in new:
        if f.lower().endswith((".log", ".txt")) and "crash" not in f.lower():
            try:
                log("   end of", f[len(base):], open(f, encoding="utf-8", errors="replace").read()[-1200:])
            except OSError as e:
                log("   ", f, e)


def step(path):
    name = os.path.splitext(os.path.basename(path))[0]
    head = open(path, encoding="utf-8").read(400)
    m = re.search(r"timeout[ =:]+(\d+)", head)
    limit = int(m.group(1)) if m else 60
    limit = max(5, min(limit, DEADLINE - time.time()))
    t = time.time()
    res = {}
    if path.endswith(".lua"):
        try:
            txt = rigctl.submit(name, open(path, encoding="utf-8").read(), limit)
            res["result"] = "ok"
            log(f"--- {name}\n" + txt[:6000])
        except rigctl.Hung:
            res["result"] = "never finished"
            p = out(f"probes/{name}.txt")
            log(f"--- {name} NEVER FINISHED\n" + (open(p, errors="replace").read()[-3000:] if os.path.exists(p) else ""))
    else:
        cmd = [sys.executable, "-u", path] if path.endswith(".py") else ["pwsh", "-NoProfile", "-File", path]
        env = dict(os.environ, RIG_OUT=RIG + "/out", PYTHONPATH=HERE + "/lib", PYTHONUTF8="1")
        with open(out(f"outside/{name}.txt"), "w", encoding="utf-8") as f:
            try:
                r = subprocess.run(cmd, stdout=f, stderr=subprocess.STDOUT, timeout=limit, env=env)
                res["result"] = "ok" if r.returncode == 0 else f"exit {r.returncode}"
            except subprocess.TimeoutExpired:
                res["result"] = "timeout"
        log(f"--- {name} {res['result']}\n" + open(out(f"outside/{name}.txt"), encoding="utf-8", errors="replace").read()[:8000])
    res["secs"] = round(time.time() - t, 1)
    time.sleep(0.5)
    res["app"] = alive()
    res["beat"] = round(beat_age(), 1)
    summary["steps"][name] = res
    shot(name)
    if not res["app"] or res["beat"] > 5:
        what_happened(name)
    return res


def main():
    # onPC draws on the processor here and takes all of it; this script has to stay quick.
    win.schedule(os.getpid(), 0b1000, 0x80)
    os.makedirs(RIG + "/state", exist_ok=True)
    shutil.copy(HERE + "/boot.lua", RIG + "/boot.lua")
    if os.path.isdir(HERE + "/files"):
        shutil.copytree(HERE + "/files", RIG + "/files", dirs_exist_ok=True)
    stage("screen", **win.set_resolution(1920, 1080))
    log(ps("Get-CimInstance Win32_VideoController | Format-List Name,DriverVersion,CurrentHorizontalResolution; "
           "(Get-CimInstance Win32_OperatingSystem).Caption; Get-CimInstance Win32_Processor | Format-List Name,NumberOfCores,NumberOfLogicalProcessors; (Get-Process -Id $PID).SessionId; query session"))
    shot("desktop")
    install()
    log(load())
    os.makedirs(out("probes/x")[:-2], exist_ok=True)
    if not up():
        shot("failed")
        stage("not up", procs=procs(), windows=ma_windows())
        log(ps("Get-WinEvent -FilterHashtable @{LogName='Application';Level=1,2;StartTime=(Get-Date).AddMinutes(-20);ProviderName='Application Error','Windows Error Reporting','Application Hang'} -MaxEvents 8 "
               "-ErrorAction SilentlyContinue | Format-List TimeCreated,ProviderName,Message"))
        return 1
    log(load())
    files = sorted(glob.glob(HERE + "/probes/*.lua") + glob.glob(HERE + "/outside/*.py") + glob.glob(HERE + "/outside/*.ps1"),
                   key=os.path.basename)
    restarts = 0
    skip = open(HERE + "/skip.txt").read().split() if os.path.exists(HERE + "/skip.txt") else []  # answered already
    files = [p for p in files if os.path.splitext(os.path.basename(p))[0] not in skip]
    for p in files:
        if time.time() > DEADLINE - 20:
            stage("out of time", skipped=os.path.basename(p))
            break
        r = step(p)
        if (not r["app"] or r["beat"] > 5) and restarts < 3:
            restarts += 1
            if r["app"] and main_window() and beat_age() > 5 and boot(2):
                continue  # only our Lua had stopped (a new show can do that)
            if time.time() > DEADLINE - 420:
                stage("no time for another start")
                break
            if not restart(f"after {os.path.basename(p)}: {r}"):
                stage("did not come back")
                return 1
    shot("end")
    stage("finished", steps=summary["steps"])
    return 0


sys.exit(main())

"""Installs and starts grandMA3 onPC on the runner, gets rig/boot.lua going inside it, then runs every
rig/probes/*.lua and rig/outside/*.py|*.ps1 in file-name order. Results land in C:/rig/out."""
import ctypes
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
DEADLINE = T0 + 38 * 60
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
    subprocess.Popen([BIN + "\\app_system.exe", "HOSTTYPE=onPC"], cwd=BIN, creationflags=subprocess.CREATE_NEW_CONSOLE)
    stage("started")


def main_window():
    for w in ma_windows():
        l, t, r, b = w["rect"]
        if w["exe"] == APP and w["cls"] != "ConsoleWindowClass" and r - l > 700:
            return w
    return None


def wait_ready(limit=900):
    """Answers the system-requirements question and waits for the main window with its command line."""
    end, last, seen, told = time.time() + limit, None, 0, set()
    agreed = placed = 0
    while time.time() < end:
        time.sleep(4)
        im = win.grab()
        words = win.ocr(im)
        txt = " | ".join(t for t, _, _ in words)
        state = [(w["exe"], w["title"], w["cls"], w["rect"]) for w in ma_windows()]
        if (txt[:400], str(state)) != last:
            last = (txt[:400], str(state))
            shot("start")
            log(sorted(set(procs().values())), state)
            log("   ocr:", txt[:1500])
        for w in ma_windows():
            if w["cls"] == "#32770" and w["hwnd"] not in told:
                told.add(w["hwnd"])
                stage("onPC says", title=w["title"], text=win.dialog_text(w["hwnd"]))
        if re.search(r"at least 4 CPU cores", txt) and find(words, r"^ok$"):
            # Advice about smooth playback (it counts real cores; the runner has 4 threads): read it, press OK.
            win.click(*find(words, r"^ok$"))
            stage("answered the CPU cores notice")
            time.sleep(3)
            shot("after-cores")
            log("   still running:", sorted(set(procs().values())))
            continue
        if not procs():
            stage("onPC has closed itself")
            return False
        fatal = [w for w in ma_windows() if re.search(r"initialization error", w["title"], re.I)]
        if fatal:
            stage("onPC refuses to start", title=fatal[0]["title"])
            return False
        if re.search(r"requirement", txt, re.I) and find(words, r"^yes$"):
            tick = find(words, r"show.*(this )?message|again")
            if tick:
                win.click(tick[0], tick[1])
                time.sleep(0.5)
                shot("ticked")
            win.click(*find(words, r"^yes$"))
            stage("answered system requirement warning")
            continue
        w = main_window()
        if w and placed != w["hwnd"]:
            placed = w["hwnd"]
            stage("window", **w)
            log("   moved:", win.place(w["hwnd"], 0, 0, 1600, 900), main_window())
            continue
        if w and re.search(r"End ?User ?License ?Agreement", txt, re.I) and find(words, r"DO ?NOT ?agree"):
            # The owner of the repo has accepted this agreement and asked for it to be accepted here for them.
            yes = find(words, r"^\W*I ?agree\W*$")
            if yes:
                win.click(*yes)
                stage("licence agreement: I agree", at=yes)
            else:
                win.wheel(800, 500, -60)
            agreed += 1
            time.sleep(2)
            shot("licence")
            continue
        if w:
            seen += 1
            if find(words, r"\[Fixture\]|Admin.*>") or seen > 12:
                stage("main window", window=main_window(), cmdline=find(words, r"\[Fixture\]|Admin.*>"))
                return True
        else:
            seen = 0
    return False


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
        at = find(win.ocr(win.grab()), r"\[Fixture\]|Admin.*>")
        if at:
            win.click(at[0] + 250, at[1])
            time.sleep(0.5)
        shot(f"boot{n}-before")
        win.text("Lua \"dofile('C:/rig/boot.lua')\"")
        time.sleep(0.6)
        shot(f"boot{n}-typed")
        win.key("ENTER")
        for _ in range(20):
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
    return res


def main():
    # onPC draws on the processor here and takes all of it; this script has to stay quick.
    ctypes.windll.kernel32.SetPriorityClass(ctypes.windll.kernel32.GetCurrentProcess(), 0x80)
    os.makedirs(RIG + "/state", exist_ok=True)
    shutil.copy(HERE + "/boot.lua", RIG + "/boot.lua")
    if os.path.isdir(HERE + "/files"):
        shutil.copytree(HERE + "/files", RIG + "/files", dirs_exist_ok=True)
    stage("screen", **win.set_resolution(1920, 1080))
    log(ps("Get-CimInstance Win32_VideoController | Format-List Name,DriverVersion,CurrentHorizontalResolution; "
           "(Get-CimInstance Win32_OperatingSystem).Caption; Get-CimInstance Win32_Processor | Format-List Name,NumberOfCores,NumberOfLogicalProcessors; (Get-Process -Id $PID).SessionId; query session"))
    shot("desktop")
    install()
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
    for p in files:
        if time.time() > DEADLINE - 20:
            stage("out of time", skipped=os.path.basename(p))
            break
        r = step(p)
        if (not r["app"] or r["beat"] > 5) and restarts < 3:
            restarts += 1
            if not restart(f"after {os.path.basename(p)}: {r}"):
                stage("did not come back")
                return 1
    shot("end")
    stage("finished", steps=summary["steps"])
    return 0


sys.exit(main())

"""For rig/run.py and rig/outside/*.py: run Lua inside MA3 through the inbox in boot.lua.

    from rigctl import lua, out, log
    print(lua("return Version()"))
"""
import json
import os
import time

RIG = "C:/rig"
OUT = RIG + "/out"
_n = 0


def out(name):
    """Path of a results file; everything under it is uploaded, so our own text and pictures only."""
    p = f"{OUT}/{name}"
    os.makedirs(os.path.dirname(p), exist_ok=True)
    return p


def log(*a):
    print(time.strftime("%H:%M:%S"), *a, flush=True)


class Hung(Exception):
    pass


def submit(name, code, timeout=60, args=None):
    """Runs a chunk as a probe called `name`; returns the text it logged. Raises Hung when it never ends."""
    res = out(f"probes/{name}.txt")
    done = f"{RIG}/state/{name}.done"
    for p in (res, done):
        if os.path.exists(p):
            os.remove(p)
    with open(f"{RIG}/state/{name}.lua", "w", encoding="utf-8", newline="\n") as f:
        f.write(code)
    tmp = f"{RIG}/state/job.tmp"
    with open(tmp, "w") as f:
        f.write(name)
    os.replace(tmp, f"{RIG}/state/job.txt")
    end = time.time() + timeout
    while time.time() < end:
        if os.path.exists(done):
            time.sleep(0.03)
            try:
                return open(res, encoding="utf-8", errors="replace").read()
            except FileNotFoundError:
                return ""
        time.sleep(0.03)
    raise Hung(name)


def lua(code, timeout=30):
    """Runs code, returns its return value (JSON-decoded, strings for handles)."""
    global _n
    _n += 1
    name = f"_x{os.getpid()}_{_n}"
    try:
        t = submit(name, "local function f(P)\n" + code + "\nend\nP.raw(P.js(f(P)))", timeout)
    finally:
        try:
            os.remove(out(f"probes/{name}.txt"))
        except OSError:
            pass
    line = t.strip().splitlines()
    for l in reversed(line):
        if l.startswith("="):
            return json.loads(l[1:])
    raise RuntimeError(t)


def shot(label):
    import win
    win.grab().convert("RGB").save(out(f"shots/x-{label}.jpg"), quality=82)

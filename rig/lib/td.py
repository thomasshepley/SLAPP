"""Talks to our own console code (files/td) the way the app does: boot.lua over OSC, then TD1 datagrams."""
import json
import re
import socket
import struct
import time

TD_DIR = "C:/rig/files/td/"


def pad(b):
    return b + b"\0" * (4 - len(b) % 4)


def osc(addr, text, port=8000):
    b = text if isinstance(text, bytes) else text.encode()
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.sendto(pad(addr.encode()) + pad(b",s") + pad(b), ("127.0.0.1", port))
    s.close()


def loader(port, token, size=800):
    """The commands that start it, as the app sends them: boot.lua in pieces, then run."""
    out = []
    for l in open(TD_DIR + "boot.lua", encoding="utf-8").read().split("\n"):
        l = l.strip()
        if l and not l.startswith("--"):
            out.append(l)
    boot = " ".join(out)
    ps = [boot[i:i + size] for i in range(0, len(boot), size)]
    c = [f"TDB=TDB or {{}} TDB[{n}]=[==[{p}]==]" for n, p in enumerate(ps, 1)]
    return c + [f"local t=TDB TDB=nil if t and #t=={len(ps)} then load(table.concat(t))({port},'{token}') end"]


def start(port, token):
    for c in loader(port, token):
        osc("/cmd", f'Lua "{c}"')
        time.sleep(0.03)


class TD:
    def __init__(self, token="rig1", port=8800):
        self.token, self.port, self.q = token, port, int(time.time()) % 100000 * 1000
        self.s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.s.settimeout(0.02)
        self.half, self.done, self.push = {}, {}, []  # push: (time, kind, text)

    def pump(self, secs=0.0):
        end = time.time() + secs
        while True:
            try:
                d = self.s.recv(65535).decode("utf-8", "replace")
                m = re.match(r"TD1 (\w+) (\d+) (\d+) (\w+) (.*)$", d, re.S)
                if m:
                    q, i, n, k, t = m[1], int(m[2]), int(m[3]), m[4], m[5]
                    h = self.half.setdefault(q, {})
                    h[i] = t
                    if len(h) == n:
                        self.half.pop(q)
                        full = "".join(h[j] for j in range(1, n + 1))
                        if q.startswith("p"):
                            self.push.append((time.time(), k, full))
                        else:
                            self.done[int(q)] = (k, full)
            except OSError:
                pass
            if time.time() >= end:
                return

    def send(self, op, body="", timeout=6, again=0.5):
        """(kind, text), or None when nothing answered. Repeats the same message like the app does over Wi-Fi."""
        self.q += 1
        q, end, last = self.q, time.time() + timeout, 0
        while time.time() < end:
            if time.time() - last > again:
                last = time.time()
                b = body if isinstance(body, bytes) else str(body).encode()
                self.s.sendto(f"TD1 {self.token} {q} {op} ".encode() + b, ("127.0.0.1", self.port))
            self.pump()
            if q in self.done:
                return self.done.pop(q)
        return None

    def run(self, code, timeout=10):
        """Runs Lua inside the Timer (code gets D as ...), returns (kind, text)."""
        b = code.encode()
        parts = [b[i:i + 1100] for i in range(0, len(b), 1100)]
        for i, p in enumerate(parts, 1):
            r = self.send("put", f"{i} {len(parts)} ".encode() + p)
            if not r or r[0] != "ok":
                return r
        return self.send("run", str(len(parts)), timeout)

    def js(self, code, timeout=10):
        """Runs Lua whose return value comes back as JSON (needs core.lua loaded)."""
        r = self.run("local D = ... local function f() " + code + "\nend return RIG.js(f())", timeout)
        if r and r[0] == "ok":
            try:
                return json.loads(r[1])
            except ValueError:
                return r[1]
        return r

    def want(self, kinds, secs):
        """The newest push of each kind after watching for `secs`."""
        self.push.clear()
        self.send("want", kinds)
        end = time.time() + secs
        while time.time() < end:
            self.pump(0.2)
        out = {}
        for _, k, t in self.push:
            out[k] = t
        return out


def connect(token="rig1"):
    """A TD with core.lua loaded, started again when the last script's went quiet."""
    from rigctl import lua
    port = lua("return TD and TD.live and TD.port or 0")
    td = TD(token, port or 8800)
    if not port or not td.send("hi", timeout=2):
        start(8800, token)
        time.sleep(1.5)
        port = lua("return TD and TD.live and TD.port or 0")
        if not port:
            print("(OSC did not load it; loading it through the rig)")
            for c in loader(8800, token):
                lua(c + " return 1")
            port = lua("return TD.port")
        td.port = port
        if not td.send("hi", timeout=4):
            print("THE LINK DOES NOT ANSWER; socket:", lua("return TD and TD.u and {TD.u:getsockname()} or 'no TD'"))
            raise SystemExit(3)
    if not lua("return TD.ops ~= nil"):
        print("core ->", td.run(open(TD_DIR + "core.lua", encoding="utf-8").read()))
    return td

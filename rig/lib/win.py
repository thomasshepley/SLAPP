"""Screen, keyboard and mouse on the runner's own desktop (ctypes + Pillow)."""
import ctypes as C
import ctypes.wintypes as W
import time

u = C.WinDLL("user32", use_last_error=True)
k = C.WinDLL("kernel32", use_last_error=True)
try:
    C.WinDLL("shcore").SetProcessDpiAwareness(2)
except Exception:
    pass


class KI(C.Structure):
    _fields_ = [("wVk", W.WORD), ("wScan", W.WORD), ("dwFlags", W.DWORD), ("time", W.DWORD), ("extra", C.c_size_t)]


class MI(C.Structure):
    _fields_ = [("dx", W.LONG), ("dy", W.LONG), ("data", W.DWORD), ("dwFlags", W.DWORD), ("time", W.DWORD), ("extra", C.c_size_t)]


class _U(C.Union):
    _fields_ = [("ki", KI), ("mi", MI)]


class INPUT(C.Structure):
    _fields_ = [("type", W.DWORD), ("u", _U)]


u.SendInput.argtypes = [W.UINT, C.POINTER(INPUT), C.c_int]
u.VkKeyScanW.argtypes = [W.WCHAR]
u.VkKeyScanW.restype = C.c_short

VK = dict(ENTER=0x0D, ESC=0x1B, F10=0x79, F9=0x78, SHIFT=0x10, CTRL=0x11, ALT=0x12, TAB=9, SPACE=0x20, BACK=8, F4=0x73)


def _key(vk, up):
    i = INPUT(type=1)
    i.u.ki = KI(vk, u.MapVirtualKeyW(vk, 0), 2 if up else 0, 0, 0)
    u.SendInput(1, C.byref(i), C.sizeof(i))


def key(name, mods=()):
    vk = VK.get(name) or (u.VkKeyScanW(name) & 0xFF)
    for m in mods:
        _key(VK[m], False)
    _key(vk, False)
    time.sleep(0.03)
    _key(vk, True)
    for m in mods:
        _key(VK[m], True)
    time.sleep(0.03)


def text(s, delay=0.012):
    for ch in s:
        v = u.VkKeyScanW(ch)
        key(ch, ("SHIFT",) if (v >> 8) & 1 else ())
        time.sleep(delay)


def click(x, y):
    u.SetCursorPos(int(x), int(y))
    time.sleep(0.12)
    for f in (2, 4):
        i = INPUT(type=0)
        i.u.mi = MI(0, 0, 0, f, 0, 0)
        u.SendInput(1, C.byref(i), C.sizeof(i))
        time.sleep(0.1)


def wheel(x, y, n):
    u.SetCursorPos(int(x), int(y))
    for _ in range(abs(n)):
        i = INPUT(type=0)
        i.u.mi = MI(0, 0, (120 if n > 0 else -120) & 0xFFFFFFFF, 0x800, 0, 0)
        u.SendInput(1, C.byref(i), C.sizeof(i))
        time.sleep(0.03)


def drag(x1, y1, x2, y2, steps=30):
    u.SetCursorPos(int(x1), int(y1))
    time.sleep(0.4)
    i = INPUT(type=0)
    i.u.mi = MI(0, 0, 0, 2, 0, 0)
    u.SendInput(1, C.byref(i), C.sizeof(i))
    time.sleep(0.4)
    for n in range(1, steps + 1):
        u.SetCursorPos(int(x1 + (x2 - x1) * n / steps), int(y1 + (y2 - y1) * n / steps))
        time.sleep(0.05)
    time.sleep(0.6)
    i.u.mi = MI(0, 0, 0, 4, 0, 0)
    u.SendInput(1, C.byref(i), C.sizeof(i))


def brightness(im, x, y, w=36, h=14):
    """The brightest pixel around a point: tells a live button's label from a greyed one."""
    return im.crop((int(x - w), int(y - h), int(x + w), int(y + h))).convert("L").getextrema()[1]


def place(hwnd, x, y, w, h):
    return bool(u.SetWindowPos(W.HWND(hwnd), None, x, y, w, h, 4))


def windows():
    """Visible top-level windows: hwnd, pid, title, class, rect."""
    out = []

    def cb(h, _):
        if u.IsWindowVisible(h):
            t = C.create_unicode_buffer(256)
            c = C.create_unicode_buffer(256)
            u.GetWindowTextW(h, t, 256)
            u.GetClassNameW(h, c, 256)
            r = W.RECT()
            u.GetWindowRect(h, C.byref(r))
            pid = W.DWORD()
            u.GetWindowThreadProcessId(h, C.byref(pid))
            out.append(dict(hwnd=h, pid=pid.value, title=t.value, cls=c.value, rect=(r.left, r.top, r.right, r.bottom)))
        return True

    u.EnumWindows(C.WINFUNCTYPE(W.BOOL, W.HWND, W.LPARAM)(cb), 0)
    return out


def dialog_text(hwnd):
    """The texts of a standard dialog's controls (messages and buttons)."""
    out = []

    def cb(h, _):
        t = C.create_unicode_buffer(4096)
        u.SendMessageTimeoutW(h, 0x0D, 4096, t, 2, 1000, None)
        if t.value.strip():
            out.append(t.value)
        return True

    u.EnumChildWindows(W.HWND(hwnd), C.WINFUNCTYPE(W.BOOL, W.HWND, W.LPARAM)(cb), 0)
    return out


def press(hwnd, label):
    """Clicks a standard dialog's button by its text."""
    hit = []

    def cb(h, _):
        t = C.create_unicode_buffer(256)
        u.GetWindowTextW(h, t, 256)
        if t.value.replace("&", "").lower() == label.lower():
            r = W.RECT()
            u.GetWindowRect(h, C.byref(r))
            hit.append(((r.left + r.right) // 2, (r.top + r.bottom) // 2))
        return True

    u.EnumChildWindows(W.HWND(hwnd), C.WINFUNCTYPE(W.BOOL, W.HWND, W.LPARAM)(cb), 0)
    if hit:
        front(hwnd)
        click(*hit[0])
    return bool(hit)


def schedule(pid, mask=None, priority=None):
    """Which processors a process may use, and its priority class."""
    k.OpenProcess.restype = W.HANDLE
    h = W.HANDLE(k.OpenProcess(0x1200, False, pid))
    k.GetPriorityClass.argtypes = [W.HANDLE]
    was = k.GetPriorityClass(h)
    ok = []
    if mask:
        ok.append(k.SetProcessAffinityMask(h, C.c_size_t(mask)))
    if priority:
        ok.append(k.SetPriorityClass(h, priority))
    k.CloseHandle(h)
    return dict(pid=pid, priority_was=hex(was), ok=ok)


def front(hwnd):
    # The foreground lock only lifts for a process that just got input: tap ALT first.
    _key(0x12, False)
    _key(0x12, True)
    u.ShowWindow(hwnd, 5)
    return bool(u.SetForegroundWindow(hwnd))


class DEVMODE(C.Structure):
    _fields_ = [("name", W.WCHAR * 32), ("v", W.WORD), ("dv", W.WORD), ("size", W.WORD), ("ex", W.WORD), ("fields", W.DWORD),
                ("pos", W.LONG * 2), ("orient", W.DWORD), ("fixed", W.DWORD), ("color", C.c_short), ("duplex", C.c_short),
                ("yres", C.c_short), ("tt", C.c_short), ("collate", C.c_short), ("form", W.WCHAR * 32), ("logpix", W.WORD),
                ("bpp", W.DWORD), ("w", W.DWORD), ("h", W.DWORD), ("flags", W.DWORD), ("freq", W.DWORD), ("rest", W.DWORD * 8)]


def set_resolution(w, h):
    modes, i = set(), 0
    d = DEVMODE()
    d.size = C.sizeof(DEVMODE)
    while u.EnumDisplaySettingsW(None, i, C.byref(d)):
        modes.add((d.w, d.h))
        i += 1
    u.EnumDisplaySettingsW(None, -1, C.byref(d))
    before = (d.w, d.h)
    r = None
    if (w, h) in modes and before != (w, h):
        d.w, d.h, d.fields = w, h, 0x80000 | 0x100000
        r = u.ChangeDisplaySettingsW(C.byref(d), 0)
    return dict(before=before, wanted=(w, h), result=r, modes=sorted(modes), now=(u.GetSystemMetrics(0), u.GetSystemMetrics(1)))


def grab(path=None):
    from PIL import ImageGrab
    im = ImageGrab.grab()
    if path:
        im.save(path)
    return im


_ocr = None


def ocr(im):
    """[(text, cx, cy)] for everything readable in the picture."""
    global _ocr
    import numpy as np
    if _ocr is None:
        from rapidocr_onnxruntime import RapidOCR
        _ocr = RapidOCR(intra_op_num_threads=1, inter_op_num_threads=1)  # more only spin on a busy machine
    res, _ = _ocr(np.array(im.convert("RGB"))[:, :, ::-1])
    return [(t, sum(p[0] for p in b) / 4, sum(p[1] for p in b) / 4) for b, t, _s in (res or [])]

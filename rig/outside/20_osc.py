# timeout 240
"""OSC /cmd: is Lua accepted, with and without a prefix, how long, which characters survive, is state kept."""
import socket
import struct
import time

from rigctl import log, lua

LUA_CFG = """
local b = ShowData().OSCBase
local c
for _, x in ipairs(b:Children()) do if x.name == 'Rig' then c = x end end
if not c then c = b:Append() c:Set('Name', 'Rig') end
for k, v in pairs{Mode='UDP', Port=8000, Prefix='%s', Receive='Yes', ReceiveCommand='Yes', Send='No', SendCommand='No'} do c:Set(k, v) end
b:Set('EnableInput', 'No') b:Set('EnableInput', 'Yes')
return {base = P.props(b), line = P.props(c)}
"""
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)


def pad(b):
    return b + b"\0" * (4 - len(b) % 4)


def osc(addr, text, tag=b",s"):
    s.sendto(pad(addr.encode()) + pad(tag) + pad(text if isinstance(text, bytes) else text.encode()), ("127.0.0.1", 8000))


def wait(expr, want, secs=1.5):
    end = time.time() + secs
    v = None
    while time.time() < end:
        v = lua("return " + expr)
        if v == want:
            break
        time.sleep(0.05)
    return v


print("configured:", lua(LUA_CFG % ""))
time.sleep(1.5)
lua("TD = nil")
for n in (1, 2, 3):
    osc("/cmd", 'Lua "TD = TD or {}; TD.a = (TD.a or 0) + 1"')
    print(f"no prefix, call {n}: TD.a =", wait("TD and TD.a", n))
print("same Lua state as dofile/boot.lua:", lua("RIG_seen = nil") or osc("/cmd", 'Lua "RIG_seen = RIG ~= nil"') or wait("RIG_seen", True))
osc("/cmd", "SetUserVariable \"rigvar\" \"hello\"")
print("plain command:", wait("GetVar(UserVars(), 'rigvar')", "hello"))

print("\nlength of the whole command string -> did it run?")
for size in (1000, 2000, 2020, 2036, 2040, 2044, 2048, 2052, 2100, 2500, 3000, 4000, 16000):
    head, tail = 'Lua "TD.n = #[[', ']]"'
    x = size - len(head) - len(tail)
    lua("TD.n = -1")
    try:
        osc("/cmd", head + "x" * x + tail)
    except OSError as e:
        print(size, "socket error", e)
        continue
    got = wait("TD.n", x, 3)
    print(size, "OK" if got == x else f"NOT: TD.n={got}, wanted {x}")

print("\ncharacters inside Lua \"...\"")
BS = "\\"
CASES = {
    "single quotes": ("TD.s = 'abc'", "abc"),
    "apostrophe in [[ ]]": ("TD.s = [[it's]]", "it's"),
    "percent": ("TD.s = ('%d%%'):format(5)", "5%"),
    "backslash escape \\n in quotes": (f"TD.s = 'a{BS}nb'", "a\nb"),
    "double backslash": (f"TD.s = 'a{BS}{BS}b'", "a\\b"),
    "\\34 for a double quote": (f"TD.s = 'a{BS}34b'", 'a"b'),
    "escaped double quote \\\"": (f"TD.s = 'a{BS}\"b'", 'a"b'),
    "doubled double quote": ("TD.s = 'a\"\"b'", 'a""b'),
    "bare double quote": ("TD.s = 'a\"b'", 'a"b'),
    "semicolon": ("local a = 1; TD.s = tostring(a + 1);", "2"),
    "semicolon in string": ("TD.s = 'a;b'", "a;b"),
    "newline LF": ("local a = 5\nTD.s = tostring(a)", "5"),
    "newline CRLF": ("local a = 6\r\nTD.s = tostring(a)", "6"),
    "tab": ("TD.s =\t'a\tb'", "a\tb"),
    "comment then newline": ("-- hi\nTD.s = 'c'", "c"),
    "slash word": ("TD.s = 'a /NoConfirm b'", "a /NoConfirm b"),
    "dollar": ("TD.s = '$rigvar $x'", "$rigvar $x"),
    "at and hash": ("TD.s = '@#&*!?'", "@#&*!?"),
    "comma equals": ("TD.s = 'a,b=c'", "a,b=c"),
    "two spaces": ("TD.s = 'a  b'", "a  b"),
    "utf-8": ("TD.s = 'é€'", "é€"),
    "brackets": ("TD.t = {1,2}; TD.s = '<' .. TD.t[2] .. '>'", "<2>"),
    "long string with newlines": ("TD.s = [[a\nb]]", "a\nb"),
}
for name, (code, want) in CASES.items():
    lua("TD.s = nil")
    osc("/cmd", f'Lua "{code}"')
    got = wait("TD.s", want, 0.8)
    if isinstance(got, str) and got != want:
        try:
            got = got.encode("latin1").decode("utf-8")
        except UnicodeError:
            pass
    print("OK " if got == want else "BAD", name, "->", repr(got))

print("\nerrors do not stop the next command:")
osc("/cmd", 'Lua "error([[boom]])"')
osc("/cmd", 'Lua "TD.s = [[after error]]"')
print(wait("TD.s", "after error"))
osc("/cmd", 'Lua "this is not lua"')
osc("/cmd", 'Lua "TD.s = [[after syntax error]]"')
print(wait("TD.s", "after syntax error"))

print("\nburst: 300 commands back to back")
lua("TD.b = {}")
t = time.time()
for n in range(300):
    osc("/cmd", f'Lua "TD.b[#TD.b + 1] = {n}"')
got = wait("#TD.b", 300, 10)
print("arrived", got, "of 300 after", round(time.time() - t, 2), "s; in order:",
      lua("for i = 2, #TD.b do if TD.b[i] < TD.b[i-1] then return false end end return true"))

print("\nReceive No, ReceiveCommand Yes:")
lua("for _, x in ipairs(ShowData().OSCBase:Children()) do if x.name == 'Rig' then x:Set('Receive', 'No') end end")
osc("/cmd", 'Lua "TD.s = [[no receive]]"')
print(wait("TD.s", "no receive"))

print("\nprefix 'td':", lua(LUA_CFG % "td")["line"].get("PREFIX"))
time.sleep(1.5)
lua("TD.s = nil")
osc("/cmd", 'Lua "TD.s = [[bare]]"')
print("/cmd ->", wait("TD.s", "bare", 1))
osc("/td/cmd", 'Lua "TD.s = [[prefixed]]"')
print("/td/cmd ->", wait("TD.s", "prefixed", 1))
lua(LUA_CFG % "")
time.sleep(1.5)
osc("/cmd", 'Lua "TD.s = [[back]]"')
print("prefix removed again ->", wait("TD.s", "back"))
print("history:", lua("return CmdObj().lastcommand"))

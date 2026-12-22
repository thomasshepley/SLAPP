# timeout 90
"""LuaSocket inside MA3: reply straight to ip:port, bind and read without blocking, on a Timer."""
import socket
import statistics
import time

from rigctl import lua

s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.bind(("127.0.0.1", 0))
s.settimeout(3)
port = s.getsockname()[1]
print("sendto:", lua(f"local u = require('socket').udp() local a, b = u:sendto('hello from ma3', '127.0.0.1', {port}) u:close() return {{a, b}}"))
print("received:", s.recvfrom(65535))
for n in (1400, 8000, 32000, 65000):
    r = lua(f"local u = require('socket').udp() local a, b = u:sendto(('x'):rep({n}), '127.0.0.1', {port}) u:close() return {{tostring(a), tostring(b)}}")
    try:
        got = len(s.recvfrom(70000)[0])
    except OSError as e:
        got = str(e)
    print("datagram", n, r, "received", got)
print("what each kind of bind gives, and whether an IPv4 datagram gets in:")
for n, (make, addr) in enumerate((("udp", "*"), ("udp", "0.0.0.0"), ("udp4", "*"), ("udp4", "0.0.0.0"), ("udp6", "*"))):
    p = 9130 + n
    print("  ", make, addr, lua(f"local u = require('socket').{make}() u:settimeout(0) local a, b = u:setsockname('{addr}', {p}) RIGU = u return {{tostring(a), tostring(b), u:getsockname()}}"), end=" ")
    x = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    x.sendto(b"ping", ("127.0.0.1", p))
    time.sleep(0.1)
    print("->", lua("local d, ip = RIGU:receivefrom() RIGU:close() return {tostring(d), tostring(ip)}"))
print("bind + Timer:", lua("""
local u = require('socket').udp4()
local a = {u:setsockname('*', 9123)}
u:settimeout(0)
local e = {u:receivefrom()}
RIGU = u
RIGstop = false
Timer(function()
  if RIGstop then return end
  for _ = 1, 200 do
    local d, ip, p = u:receivefrom()
    if not d then break end
    u:sendto('re:' .. d, ip, p)
  end
end, 0.01, 100000)
return {bind = a, empty_read = e, name = {u:getsockname()}}
"""))
rtt = []
for n in range(200):
    t = time.perf_counter()
    s.sendto(b"%d" % n, ("127.0.0.1", 9123))
    d, _ = s.recvfrom(100)
    assert d == b"re:%d" % n, d
    rtt.append((time.perf_counter() - t) * 1000)
rtt.sort()
print(f"echo round trip over a 10 ms Timer: median {statistics.median(rtt):.1f} ms, 95% {rtt[190]:.1f}, max {rtt[-1]:.1f}")
print(lua("RIGstop = true RIGU:close() return 'closed'"))
print("tcp server:", lua("""
local srv, e = require('socket').bind('0.0.0.0', 9124)
if not srv then return e end
srv:settimeout(0)
RIGT = srv
Timer(function() local c = srv:accept() if c then c:settimeout(1) c:send('hi\\n') c:close() end end, 0.05, 100)
return {srv:getsockname()}
"""))
c = socket.create_connection(("127.0.0.1", 9124), 3)
print("tcp client got", c.recv(100))
print("json:", lua("""local ok, j = pcall(require, 'json') if not ok then return tostring(j) end
return {enc = j.encode({a = 1, b = {1, 2, 'x'}, e = {}}), dec = j.decode('{"k":[1,2,{"z":null}]}')}"""))

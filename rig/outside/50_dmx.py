# timeout 90
"""sACN and Art-Net lines from Lua, kept on loopback, and whether onPC sends anything without MA hardware."""
import socket
import struct
import time

from rigctl import lua

print("before:", lua("""
local d = Root().DeviceConfigurations.DMXProtocols
return {kids = P.kids(d), artnet = P.props(d.ArtNet), sacn = P.props(d.sACN), artnet_kids = P.kids(d.ArtNet), sacn_kids = P.kids(d.sACN)}
"""))
print("collections:", lua("""
local d = Root().DeviceConfigurations.DMXProtocols
local t = {}
for _, n in ipairs{'ArtNet', 'sACN'} do for i, c in ipairs(d[n]:Children()) do t[#t + 1] = {n, i, c.name, c:GetClass(), P.kids(c)} end end
return t
"""))
print("new lines:", lua("""
local d = Root().DeviceConfigurations.DMXProtocols
local out = {}
for _, n in ipairs{'ArtNet', 'sACN'} do
  local col
  for _, c in ipairs(d[n]:Children()) do if c:GetClass():lower():find('data') then col = c end end
  if not col then out[n] = 'no data collection' else
    local before = #col:Children()
    local l = col:Append()
    local want = n == 'sACN' and {LocalUniverse = 1, Amount = 2, sACNUniverse = 11, Mode = 'Output Multicast', Priority = 120, Enabled = 'Yes'}
      or {LocalUniverse = 1, Amount = 2, ['Art-NetAbsolute'] = 11, Mode = 'Broadcast', Enabled = 'Yes'}
    for k, v in pairs(want) do l:Set(k, v) end
    out[n] = {before = before, after = #col:Children(), class = l:GetClass(), props = P.props(l)}
  end
end
return out
"""))
print("universes:", lua("""
local u = ShowData().LivePatch.DmxUniverses
local t = {count = #u:Children(), one = P.props(u[1])}
u[1]:Set('Request', 'On') u[2]:Set('Request', 'On')
t.request = tostring(u[1]:Get('Request', 1))
u[1]:Set('Name', 'Rig uni')
t.name = u[1].name
return t
"""))
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM, socket.IPPROTO_UDP)
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("", 5568))
for u in range(1, 14):
    for i in ("127.0.0.1", "0.0.0.0"):
        try:
            s.setsockopt(socket.IPPROTO_IP, socket.IP_ADD_MEMBERSHIP, struct.pack("4s4s", socket.inet_aton(f"239.255.0.{u}"), socket.inet_aton(i)))
        except OSError:
            pass
a = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
a.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
a.bind(("", 6454))
print("on:", lua("""
local d = Root().DeviceConfigurations.DMXProtocols
for _, n in ipairs{'ArtNet', 'sACN'} do d[n]:Set('PreferredIP', '127.0.0.0/8') d[n]:Set('Out', 'Yes') end
Cmd('Fixture 1 Thru 5 At 100')
return {artnet = P.props(d.ArtNet), sacn = P.props(d.sACN)}
"""))
time.sleep(1)
print("dmx 1.201 and granted:", lua("local g = {} for i = 1, 10 do g[i] = tostring((ShowData().LivePatch.DmxUniverses[i]:Get('Granted', 1))) end return {v = tostring((GetDMXValue(201, 1))), granted = g}"))
for name, x in (("sACN", s), ("Art-Net", a)):
    x.settimeout(0.5)
    got, end = {}, time.time() + 4
    while time.time() < end:
        try:
            d, f = x.recvfrom(2000)
        except OSError:
            continue
        k = (f[0], struct.unpack(">H", d[113:115])[0], d[108], d[126 + 200]) if name == "sACN" and len(d) > 130 else (f[0], struct.unpack("<H", d[8:10])[0], len(d))
        got[k] = got.get(k, 0) + 1
    print(name, "packets in 4 s (source, universe, priority, slot 201 | source, opcode, length):", got or "none")
print("off:", lua("""
local d = Root().DeviceConfigurations.DMXProtocols
for _, n in ipairs{'ArtNet', 'sACN'} do d[n]:Set('Out', 'No') end
ShowData().LivePatch.DmxUniverses[1]:Set('Request', 'Auto')
Cmd('ClearAll')
return 'ok'"""))

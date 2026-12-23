# timeout 200
"""Which station is ours, and whether a DMX socket's universe can be set and read back from Lua."""
import json

from fresh import fresh
from rigctl import lua, Hung

fresh()


def say(label, code, timeout=30):
    try:
        r = lua(code, timeout)
    except Hung:
        r = "HUNG"
    except Exception as e:  # noqa: BLE001
        r = f"FAILED {e!r}"
    print(f"## {label}\n{json.dumps(r, indent=1) if not isinstance(r, str) else r}\n", flush=True)
    return r


FIND = """
local function kids(h) local ok, t = pcall(function() return h:Children() end) return ok and t or {} end
local function shown(h, k) local ok, v = pcall(function() return (h:Get(k, Enums.Roles.Display)) end) return ok and v ~= nil and tostring(v) or nil end
local mine = {}
for _, kind in ipairs(kids(Root().MAnetSocket.HostTypes)) do for _, s in ipairs(kids(kind)) do
  if shown(s, 'Location') == 'Local' then mine[#mine + 1] = { name = tostring(s.name), ip = shown(s, 'IP'), kind = tostring(kind.name) } end end end
local cfgs = {}
for _, kind in ipairs(kids(Root().DeviceConfigurations.OutputStations)) do for _, s in ipairs(kids(kind)) do
  for _, c in ipairs(kids(s)) do cfgs[#cfgs + 1] = { c, station = tostring(s.name), ip = shown(s, 'IP'), kind = tostring(kind.name) } end end end
"""

say("own station and configurations", FIND + """
local out = { mine = mine, cfgs = {} }
for i, c in ipairs(cfgs) do out.cfgs[i] = { station = c.station, ip = c.ip, kind = c.kind, type = shown(c[1], 'Type'), count = shown(c[1], 'XLRPortCount'),
  a = shown(c[1], 'XLRA'), b = shown(c[1], 'XLRB'), c = shown(c[1], 'XLRC'), d = shown(c[1], 'XLRD'), modeA = shown(c[1], 'ModeA'), modeC = shown(c[1], 'ModeC') } end
return out""")
say("functions", "return { DeviceConfiguration = tostring(DeviceConfiguration()), sub = tostring(HostSubType()), type = tostring(HostType()), os = tostring(HostOS()) }")
say("set socket A to 5, B to nothing, D to 9, and back", FIND + """
local c = cfgs[1][1] local out = {}
local function read(label) out[#out + 1] = label .. ': A=' .. tostring(shown(c, 'XLRA')) .. ' B=' .. tostring(shown(c, 'XLRB')) .. ' C=' .. tostring(shown(c, 'XLRC')) .. ' D=' .. tostring(shown(c, 'XLRD')) .. ' raw A=' .. tostring(c.XLRA) .. ' type ' .. type(c.XLRA) end
read('start')
out[#out + 1] = 'set A 5: ' .. tostring(pcall(function() c:Set('XLRA', '5') end)) read('after')
out[#out + 1] = 'set B empty: ' .. tostring(pcall(function() c:Set('XLRB', '') end)) read('after')
out[#out + 1] = 'set B 0: ' .. tostring(pcall(function() c:Set('XLRB', '0') end)) read('after')
out[#out + 1] = 'set D 9 (past the count): ' .. tostring(pcall(function() c:Set('XLRD', '9') end)) read('after')
out[#out + 1] = 'set C 7 (an input): ' .. tostring(pcall(function() c:Set('XLRC', '7') end)) read('after')
out[#out + 1] = 'set A 2000: ' .. tostring(pcall(function() c:Set('XLRA', '2000') end)) read('after')
c:Set('XLRA', '1') c:Set('XLRB', '2') c:Set('XLRC', '3') pcall(function() c:Set('XLRD', '') end) read('put back')
return out""")
say("universes there are", "local u = ShowData().LivePatch.DmxUniverses:Children() return { count = #u, seventeen = u[17] and tostring(u[17].name), last = tostring(u[#u].name) }")
say("name universe 17 and back", """local u = ShowData().LivePatch.DmxUniverses:Children()[17] local was = u.name
u:Set('Name', 'Wireless CRMX') local now = tostring(u.name) u:Set('Name', was) return { was = tostring(was), now = now, back = tostring(u.name) }""")
say("group master by command", """Cmd('ClearAll') Cmd('Fixture 1 Thru 4') Cmd('Store Group 951 /Overwrite') Cmd('ClearAll') Cmd('Assign Group 951 At Page 1.215')
local x, g, out = ObjectList('Page 1.215')[1], ObjectList('Group 951')[1], {}
local function read(label) out[#out + 1] = label .. ': executor ' .. tostring(x:GetFader({})) .. ' / ' .. tostring(x:GetFader({ token = 'FaderMaster' })) .. ', group ' .. tostring(g:GetFader({ token = 'FaderMaster' })) end
read('start')
for _, c in ipairs({ 'FaderMaster Page 1.215 At 40', 'Master Page 1.215 At 30', 'FaderMaster Group 951 At 60', 'Page 1.215 At 20' }) do
  out[#out + 1] = c .. ' -> ' .. tostring(pcall(Cmd, c)) read('after') end
out[#out + 1] = 'SetFader faderDisabled false: ' .. tostring(pcall(function() x:SetFader({ value = 45.0, token = 'FaderMaster', faderDisabled = false }) end)) read('after')
Cmd('FaderMaster Page 1.215 At 100') read('end')
Cmd('Delete Page 1.215 /NoConfirm') Cmd('Delete Group 951 /NoConfirm') Cmd('ClearAll')
return out""")

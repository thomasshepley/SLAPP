# timeout 240
"""Where onPC keeps its DMX socket settings, what a universe and a group master look like from Lua."""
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


KIDS = "local t = {} for i, c in ipairs(%s:Children() or {}) do t[i] = tostring(c:Get('No') or i) .. ' ' .. tostring(c.name) .. ' (' .. tostring(c:GetClass()) .. ')' end return t"
SEARCH = """
RIGHITS = {}
local hits, seen, queue, head = {}, 0, { { %s, '%s', 0 } }, 1
while head <= #queue and seen < 4000 do
  local o, path, d = queue[head][1], queue[head][2], queue[head][3] head = head + 1
  local ok, kids = pcall(function() return o:Children() end)
  if ok and kids then
    for i, k in ipairs(kids) do
      if i > 30 then break end
      seen = seen + 1
      local nm, cl = tostring(k.name), tostring(k:GetClass())
      local p = path .. '/' .. nm .. '[' .. cl .. ']'
      local low = (nm .. ' ' .. cl):lower()
      if low:find('xlr') or low:find('output') or low:find('dmxport') or low:find('port') or low:find('station') then
        hits[#hits + 1] = p RIGHITS[#RIGHITS + 1] = k
      end
      if d < 5 then queue[#queue + 1] = { k, p, d + 1 } end
    end
  end
end
return { seen = seen, hits = hits }"""

roots = say("Root kids", KIDS % "Root()")
say("DeviceConfigurations kids", KIDS % "Root().DeviceConfigurations")
say("ShowData.Output kids", KIDS % "ShowData().Output")
say("ShowData.DMXRoot kids", KIDS % "ShowData().DMXRoot")
say("ShowData.Masters kids", KIDS % "ShowData().Masters")
for name in ("DeviceConfigurations", "StationSettings", "MANetSocket", "HardwareStatus", "ManetSocket"):
    r = say(f"search Root().{name}", SEARCH % (f"Root().{name}", name), 60)
    if isinstance(r, dict) and r.get("hits"):
        n = min(len(r["hits"]), 14)
        for i in range(1, n + 1):
            say(f"props of {r['hits'][i - 1]}", f"return P.props(RIGHITS[{i}], 80)")
            say(f"kids of {r['hits'][i - 1]}", KIDS % f"RIGHITS[{i}]")
for name in ("Output", "DMXRoot"):
    r = say(f"search ShowData().{name}", SEARCH % (f"ShowData().{name}", name), 60)
    if isinstance(r, dict) and r.get("hits"):
        for i in range(1, min(len(r["hits"]), 8) + 1):
            say(f"props of {r['hits'][i - 1]}", f"return P.props(RIGHITS[{i}], 80)")

say("universe 1 props", "return P.props(ShowData().LivePatch.DmxUniverses:Children()[1], 80)")
say("universe 7 props", "return P.props(ShowData().LivePatch.DmxUniverses:Children()[7], 80)")
say("sACN node props", "return P.props(Root().DeviceConfigurations.DMXProtocols.sACN, 80)")
say("sACN node kids", KIDS % "Root().DeviceConfigurations.DMXProtocols.sACN")
say("sACN lines", "local t = {} for i, e in ipairs(Root().DeviceConfigurations.DMXProtocols.sACN.sACNDataCollect:Children()) do t[i] = P.props(e, 60) end return t")

# Masters and groups.
say("Masters tree", """local t = {} for _, s in ipairs(ShowData().Masters:Children()) do
  local row = { section = tostring(s.name) .. ' (' .. s:GetClass() .. ')', kids = {} }
  for i, m in ipairs(s:Children()) do if i <= 20 then row.kids[i] = tostring(m:Get('No') or i) .. ' ' .. tostring(m.name) .. ' (' .. m:GetClass() .. ')' end end
  t[#t + 1] = row end return t""")
say("first master props", "local s = ShowData().Masters:Children()[2] return P.props(s:Children()[1], 80)")
say("groups there are", KIDS % "ShowData().DataPools.Default.Groups")
say("make a group", "Cmd('ClearAll') Cmd('Fixture 1 Thru 4') Cmd('Store Group 951 /Overwrite') Cmd('ClearAll') local g = ObjectList('Group 951')[1] return g and P.props(g, 120) or 'no group 951'")
say("group handle functions", """local g = ObjectList('Group 951')[1] local out = {}
for _, tok in ipairs({ 'FaderMaster', 'Master', 'FaderX', 'FaderTemp' }) do
  local ok, v = pcall(function() return g:GetFader({ token = tok }) end) out[tok] = ok and tostring(v) or ('ERROR ' .. tostring(v)) end
return out""")
say("pages there are", KIDS % "ShowData().DataPools.Default.Pages")
say("assign group to executor", "Cmd('Assign Group 951 At Page 1.215') local x = ObjectList('Page 1.215')[1] return x and P.props(x, 120) or 'nothing on Page 1.215'")
say("executor fader read and set", """local x = ObjectList('Page 1.215')[1] local g = ObjectList('Group 951')[1] local out = {}
local function read(label) local a, b = pcall(function() return x:GetFader({ token = 'FaderMaster' }) end) local c, d = pcall(function() return g:GetFader({ token = 'FaderMaster' }) end)
  out[label] = { executor = tostring(b), group = tostring(d), groupMasterProp = tostring((g:Get('Master', Enums.Roles.Display))) } end
read('start')
pcall(function() x:SetFader({ token = 'FaderMaster', value = 40 }) end) read('executor set to 40')
pcall(function() g:SetFader({ token = 'FaderMaster', value = 70 }) end) read('group set to 70')
Cmd('Master 951 At 100') read('after Master 951 At 100')
Cmd('Group 951 At 55') read('after Group 951 At 55')
Cmd('ClearAll')
return out""")
say("executor props after", "local x = ObjectList('Page 1.215')[1] return x and P.props(x, 120)")
say("masters after", """local t = {} for _, s in ipairs(ShowData().Masters:Children()) do for i, m in ipairs(s:Children()) do
  if i <= 60 then local n = tostring(m.name) if n:find('951') or n:lower():find('group') then t[#t + 1] = s.name .. '/' .. n .. ' ' .. P.js(P.props(m, 40)) end end end end return t""")
say("tidy", "Cmd('Delete Page 1.215 /NoConfirm') Cmd('Delete Group 951 /NoConfirm') return 'done'")

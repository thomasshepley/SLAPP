# timeout 300
"""Does a group master do anything before the group has a master mode, which mode a new one gets, and how two masters on the same lights add up."""
import json
import time

from fresh import fresh
from rigctl import lua, Hung

fresh()

HEAD = """
local function shown(h, k) local ok, v = pcall(function() return (h:Get(k, Enums.Roles.Display)) end) return ok and v ~= nil and tostring(v) or nil end
local function grp(n) return ObjectList('Group ' .. n)[1] end
local function level(n) local g = grp(n) if not g then return 'no group' end local ok, v = pcall(function() return g:GetFader({ token = 'FaderMaster' }) end) return ok and v or 'error' end
local function mode(n) local g = grp(n) return g and shown(g, 'Mode') or 'no group' end
local function dmx() local seen, n, first = {}, 0, {}
  for u = 1, 6 do for a = 1, 512 do local ok, v = pcall(GetDMXValue, a, u, false)
    if ok and v and v > 0 then n = n + 1 seen[tostring(v)] = (seen[tostring(v)] or 0) + 1 if #first < 6 then first[#first + 1] = u .. '.' .. a .. '=' .. v end end end end
  return { lit = n, values = seen, first = first } end
"""


def say(label, code, wait=0.0, timeout=30):
    if wait:
        time.sleep(wait)
    try:
        r = lua(HEAD + code, timeout)
    except Hung:
        r = "HUNG"
    except Exception as e:  # noqa: BLE001
        r = f"FAILED {e!r}"
    print(f"## {label}\n{json.dumps(r, indent=1) if not isinstance(r, str) else r}\n", flush=True)
    return r


say("the lights there are", """Cmd('ClearAll') Cmd('Fixture Thru') local ids, i = {}, SelectionFirst()
while i do local f = GetSubfixture(i) ids[#ids + 1] = tostring(f and f.fid) i = SelectionNext(i) end Cmd('ClearAll')
return { count = #ids, first = table.concat(ids, ' ', 1, math.min(#ids, 12)) }""")
say("two groups: 951 all of them, 952 the first half", """Cmd('ClearAll') Cmd('Fixture Thru') local ids, i = {}, SelectionFirst()
while i do ids[#ids + 1] = i i = SelectionNext(i) end
Cmd('Store Group 951 /Overwrite') Cmd('ClearAll')
local half = {} for k = 1, math.max(1, #ids // 2) do local f = GetSubfixture(ids[k]) half[#half + 1] = tostring(f.fid) end
Cmd('Fixture ' .. table.concat(half, ' + ')) Cmd('Store Group 952 /Overwrite') Cmd('ClearAll')
return { all = #ids, half = #half, mode951 = mode(951), mode952 = mode(952), level951 = level(951) }""")
say("after putting 951 on a fader", """Cmd('Assign Group 951 At Page 1.215') local x = ObjectList('Page 1.215')[1]
return { mode951 = mode(951), fader = x and shown(x, 'Fader'), key = x and shown(x, 'KeyPress'), level = level(951) }""")
say("everything at full", "Cmd('Fixture Thru At 100') return 'sent'")
say("what comes out at full", "return dmx()", wait=1.5)
say("mode as it came: master 951 to 50", "Cmd('FaderMaster Group 951 At 50') return { mode = mode(951), level = level(951) }")
say("what comes out", "return dmx()", wait=1.5)
say("back to 100", "Cmd('FaderMaster Group 951 At 100') return level(951)")

for m in ("Negative", "Scaling", "Positive"):
    say(f"set mode {m} from Lua", f"""local g = grp(951) local ok, e = pcall(function() g:Set('Mode', '{m}') end)
return {{ ok = ok, err = e and tostring(e), mode = mode(951), level = level(951) }}""")
    say(f"{m}: master to 50", "Cmd('FaderMaster Group 951 At 50') return { level = level(951) }")
    say(f"{m}: what comes out at 50", "return dmx()", wait=1.5)
    say(f"{m}: lights at 50 under the master at 50", "Cmd('Fixture Thru At 50') return 'sent'")
    say(f"{m}: what comes out", "return dmx()", wait=1.5)
    say(f"{m}: second master 952 in the same mode at 80, lights back at full", f"""Cmd('Fixture Thru At 100') local g = grp(952) g:Set('Mode', '{m}')
Cmd('FaderMaster Group 952 At 80') return {{ mode952 = mode(952), level952 = level(952), level951 = level(951) }}""")
    say(f"{m}: what comes out with 951 at 50 and 952 at 80", "return dmx()", wait=1.5)
    say(f"{m}: every master back to full in one line", "Cmd('FaderMaster Group Thru At 100') return { level951 = level(951), level952 = level(952) }")
    say(f"{m}: what comes out", "return dmx()", wait=1.5)

say("mode by command line", """Cmd('Set Group 951 Property "Mode" "Scaling"') return mode(951)""")
say("the fader on the executor follows the group", """local x = ObjectList('Page 1.215')[1] Cmd('FaderMaster Group 951 At 30')
local a = x:GetFader({ token = 'FaderMaster' }) x:SetFader({ value = 70.0, token = 'FaderMaster' })
return { executor_after_command = a, group_after_setfader = level(951), executor = x:GetFader({ token = 'FaderMaster' }) }""")
say("a mode set to None again lets go", """local g = grp(951) Cmd('FaderMaster Group 951 At 20') g:Set('Mode', 'None') return { mode = mode(951), level = level(951) }""")
say("what comes out with mode None and the level left at 20", "return dmx()", wait=1.5)
say("a group that was never on a fader: mode set, level moved", """local g = grp(952) g:Set('Mode', 'Scaling') Cmd('FaderMaster Group 952 At 40') return { mode = mode(952), level = level(952) }""")
say("what comes out", "return dmx()", wait=1.5)
say("tidy up", """Cmd('FaderMaster Group Thru At 100') Cmd('Delete Page 1.215 /NoConfirm') Cmd('Delete Group 951 Thru 952 /NoConfirm') Cmd('ClearAll')
return { left951 = grp(951) ~= nil, left952 = grp(952) ~= nil }""")

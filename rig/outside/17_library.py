# timeout 300
"""How the fixture library names its files, and which modes the Astera Titan Tube ones have. Names and numbers only."""
import json
import time

from fresh import fresh, answer, STATE
from rigctl import lua, shot

fresh()
r = lua("""
local out = {}
for _, k in ipairs{'GrandMA3Library', 'GrandMA2Library'} do
  local all = DirList(GetPath(Enums.PathType[k]))
  local t = {count = #all, astera = {}, skypanel = {}, titan = {}, robin = {}}
  for _, f in ipairs(all) do
    local n = tostring(f.name) local l = n:lower() local maker = l:match('^([^@]*)@') or l
    if maker:find('astera') then t.astera[#t.astera + 1] = n if l:find('titan') then t.titan[#t.titan + 1] = n end end
    if maker:find('arri') and l:find('sky') then t.skypanel[#t.skypanel + 1] = n end
    if maker:find('robe') and l:find('pointe') then t.robin[#t.robin + 1] = n end
  end
  out[k] = t
end
return out""")
for lib, t in r.items():
    print("=====", lib, t["count"], "files")
    for k, title in (("astera", "maker has astera"), ("skypanel", "arri, sky"), ("robin", "robe, pointe")):
        l = t.get(k) or []
        print(f"-- {title}: {len(l)}")
        for n in l:
            print("  ", n)
print("===== modes")
print("into the patch:", lua("return {Cmd('ChangeDestination Root'), Cmd('ChangeDestination \"ShowData\".\"Patch\"'), Cmd('ChangeDestination \"FixtureTypes\"')}"))
MODES = """
local ts = Patch().FixtureTypes:Children()
local before = #ts
local r = Cmd('Import ' .. (before + 1) .. ' /File "%s" /Path "' .. GetPath(Enums.PathType.%s):gsub('\\\\', '/') .. '"')
ts = Patch().FixtureTypes:Children()
if #ts == before then return {r, 'nothing came in'} end
local f = ts[#ts]
local m = {}
for i, x in ipairs(f.DMXModes:Children()) do m[i] = {x.name, tostring((x:Get('TotalFootprint'))), tostring((x:Get('DMXFootprint', 1)))} end
return {r, f.name, tostring((f:Get('Manufacturer', 1))), m}"""
for lib, t in r.items():
    for n in (t.get("titan") or [])[:25] + ([x for x in t.get("robin") or [] if "mega" in x.lower()][:3]) + ([x for x in t.get("skypanel") or [] if "s60" in x.lower()][:4]):
        try:
            v = lua(MODES % (n.replace("'", "\\'"), lib), 30)
        except Exception as e:
            v = repr(e)[:300]
        print("##", lib, n)
        if isinstance(v, list) and len(v) > 3:
            print("  ", v[0], "| type:", v[1], "| maker:", v[2])
            for m in v[3]:
                print("     ", json.dumps(m))
        else:
            print("  ", v)
        time.sleep(0.2)
print("out:", lua("return Cmd('ChangeDestination Root')"))
time.sleep(1)
print(json.dumps(lua(STATE)))
answer(["Cancel", "Ok", "OK"], 5)

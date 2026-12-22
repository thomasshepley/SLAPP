# timeout 120
"""Whether anything shows on the output while a preset is made in Preview."""
import json
import re
import time

import win
from fresh import fresh, answer
from rigctl import lua, shot

td = fresh()
OUT = """local function safe(f, ...) local r = table.pack(pcall(f, ...)) local t = {} for i = 1, r.n do t[i] = type(r[i]) == 'table' and #r[i] or tostring(r[i]) end return t end
local u = GetDMXUniverse and GetDMXUniverse(1)
return {value = safe(GetDMXValue, 201, 1), percent = safe(GetDMXValue, 201, 1, true), universe = type(u) == 'table' and {size = #u, at201 = tostring(u[201])} or tostring(u)}"""
win.click(300, 250)
time.sleep(1.5)
at = [(x, y) for t, x, y in win.ocr(win.grab()) if re.search("^DMX ?Sheet$", t.strip())]
print("DMX sheet:", at)
if at:
    win.click(*at[0])
    time.sleep(2)
print("nothing on ->", json.dumps(lua(OUT)))
for c in ("Fixture 1 At 80", "ClearAll", "Preview On", "Fixture 1 At 50",
          'Store Preset 1.900 /Programmer /Active /Universal /Embed "No" /MAtricks "No" /KeepActivation "No" /NoConfirmation', "ClearAll", "Preview Off"):
    r = lua(f"return Cmd({json.dumps(c)})")
    time.sleep(0.7)
    print(c, "->", r, json.dumps(lua(OUT)))
    if "At" in c or "Store" in c:
        shot("preview-" + re.sub(r"\W+", "-", c)[:24])
print("live output before Preview was 80 by hand, so a sheet that can show output shows it in the first picture")
answer(["Cancel", "Ok", "OK"], 4)

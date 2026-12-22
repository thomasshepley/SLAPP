# timeout 200
"""Our console code running for three minutes with everything wanted: does the re-arm hold, how often are gaps long."""
import time

from rigctl import lua
from td import connect

td = connect()
td.send("want", "st en ex cu ms jb")
print(td.run("""local D = ...
local g = D.so.gettime
RIGbeat = {n = 0, t0 = g(), last = g(), max = 0, a100 = 0, a300 = 0, work = 0, wmax = 0}
local b, S = D.beat, RIGbeat
D.beat = function(now)
  local d = now - S.last S.last = now S.n = S.n + 1
  if d > S.max then S.max = d S.at = now - S.t0 end
  if d > 0.1 then S.a100 = S.a100 + 1 end
  if d > 0.3 then S.a300 = S.a300 + 1 end
  local a = g() b(now) a = g() - a S.work = S.work + a if a > S.wmax then S.wmax = a end
end
RIGf = {n = 0, max = 0, last = g(), on = true, t0 = g()}
local function f() local n = g() local F = RIGf F.n = F.n + 1 if n - F.last > F.max then F.max = n - F.last end F.last = n if F.on then Timer(f, 0, 1) end end
f()"""))
t, lost = time.time(), 0
last = 0
while time.time() - t < 170:
    r = td.send("hi", timeout=2)
    lost += not r
    td.pump(2)
    if time.time() - t - last > 30:
        last = time.time() - t
        print(round(last), "s", len(td.push), "pushes;", td.js("local S, F = RIGbeat, RIGf return {ticks_per_s = S.n / (S.last - S.t0), longest = S.max, at = S.at, over100 = S.a100, over300 = S.a300, work_ms = S.work / S.n * 1000, work_max_ms = S.wmax * 1000, frames_per_s = F.n / (F.last - F.t0), longest_frame = F.max}"))
print("unanswered hi:", lost)
td.s.close()
time.sleep(15)
print("15 s after the app went quiet:", lua("RIGf.on = false return {live = TD.live}"))

# timeout 60
"""The shipped D.start (our own coroutine, resumed by the tick): (b) a job that calls Cmd after a wait."""
import time

from rigctl import lua
from td import TD_DIR, connect

td = connect()
print("core.lua again, for the shipped D.start ->", td.run(open(TD_DIR + "core.lua", encoding="utf-8").read()))
CODE = """local D = ... D.job = nil
D.start('rig', function(wait, note, log) for i = 1, 10 do wait(0.2) note(i, 10, 'waited') if i > 1 then log(tostring((Cmd('Fixture 1')))) end end return 'fine' end) return 'started'"""
print("run ->", td.run(CODE))
for _ in range(12):
    time.sleep(0.5)
    j = td.js("local j = D.job return {done = j.done, finished = j.finished, failed = j.failed, result = j.result, log = j.log}", 3)
    print("  ", j)
    if not isinstance(j, dict) or j.get('finished') or j.get('failed'):
        break
print("hi ->", td.send("hi"))

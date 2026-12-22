# timeout 40
"""Turns OSC input on (port 8000) from Lua; the line stays for the other scripts."""
import subprocess
import time

from rigctl import lua

print(lua("""
local b = ShowData().OSCBase
local before = {base = P.props(b), kids = P.kids(b)}
local c = b:Append()
c:Set('Name', 'Rig')
for k, v in pairs{Mode='UDP', Port=8000, Prefix='', Receive='Yes', ReceiveCommand='Yes', Send='No', SendCommand='No'} do c:Set(k, v) end
b:Set('EnableInput', 'No') b:Set('EnableInput', 'Yes')
return {before = before, base = P.props(b), line = P.props(c)}
"""))
time.sleep(2)
print(subprocess.run("netstat -ano -p udp | findstr :8000", shell=True, capture_output=True, text=True).stdout)

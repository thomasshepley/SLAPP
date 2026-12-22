# timeout 200
"""MA3's web remote: switched on from Lua, then used from a browser on the same machine."""
import os
import subprocess
import time

from rigctl import lua

print("before:", lua("return {web = P.props(Root().WebServer), kids = P.kids(Root().WebServer)}"))
print("users:", lua("local t = {} for i, u in ipairs(ShowData().Users:Children()) do t[i] = P.props(u) end return t"))
print("on:", lua("""
local w = Root().WebServer
local r = {}
for _, k in ipairs{'Enabled', 'WebRemote', 'WebRemoteEnabled', 'EnableWebRemote', 'Active', 'Enable'} do
  local was = (w:Get(k, 1))
  if was ~= nil then pcall(function() w:Set(k, 'Yes') end) r[k] = {tostring(was), tostring((w:Get(k, 1)))} end
end
return r"""))
time.sleep(2)
print(subprocess.run("netstat -ano -p tcp | findstr :8080", shell=True, capture_output=True, text=True).stdout or "nothing listens on 8080")
SEL = "return {CmdObj().cmdtext, SelectionCount(), CmdObj().lastcommand}"
for f in ("ready", "typed", "entered"):
    if os.path.exists(f"C:/rig/state/web_{f}"):
        os.remove(f"C:/rig/state/web_{f}")
p = subprocess.Popen(["node", "web.js"], cwd="C:/rig/node", shell=True)
for f in ("ready", "typed", "entered"):
    end = time.time() + 70
    while time.time() < end and not os.path.exists(f"C:/rig/state/web_{f}") and p.poll() is None:
        time.sleep(0.1)
    if f == "ready":
        print("while connected:", lua("local t = {} for i, c in ipairs(Root().WebServer:Children()) do t[i] = {c.name, c:GetClass(), P.props(c)} end return t"))
    print("on the console, web", f, lua(SEL))
p.wait(120)
print("programmers/profiles after:", lua("local t = {} for i, u in ipairs(ShowData().UserProfiles:Children()) do t[i] = u.name end return t"))

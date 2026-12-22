-- A stand-in for D.start, to test: the job waits with a plain coroutine.yield, in a place where the console allows it.
-- RIGWAY 1: a Timer of its own. 2: a Lua command. 3: a temporary plugin.
local D = ...
D.start = function(name, fn)
  if D.job and D.job.co then error(D.job.name .. ' is still running.', 0) end
  -- work() leaves it alone: its time never comes.
  local job = { name = name, at = math.huge, done = 0, of = 0, text = '', log = {}, co = true }
  local function keep(s) local f = io.open('C:/rig/state/build.txt', 'a') f:write(s .. '\n') f:close() end
  local function wait(s) coroutine.yield(s or 0) if job.stop then error('Stopped.', 0) end end
  local function note(done, of, t)
    job.done, job.of, job.text = done or job.done, of or job.of, t or job.text
    keep(tostring(done) .. '/' .. tostring(of) .. ' ' .. tostring(t))
  end
  local function log(t) job.log[#job.log + 1] = tostring(t) keep('log: ' .. tostring(t)) end
  D.job = job
  D.jobRun = function()
    local ok, v = pcall(fn, wait, note, log)
    job.co = nil
    if ok then job.finished, job.result = true, v else job.failed = tostring(v) end
    keep('END ' .. tostring(ok) .. ' ' .. tostring(v))
  end
  RIGGO('TD.jobRun()')
end
-- Runs a piece of Lua the way under test.
function RIGGO(code)
  if RIGWAY == 1 then
    Timer(function() load(code)() end, 0, 1)
  elseif RIGWAY == 2 then
    CmdIndirect('Lua "' .. code .. '"')
  else
    local dir = GetPath(Enums.PathType.Library):gsub('\\', '/') .. '/datapools/plugins/'
    local f = io.open(dir .. 'td_job.lua', 'w') f:write('return function() ' .. code .. ' end') f:close()
    f = io.open(dir .. 'td_job.xml', 'w')
    f:write('<?xml version="1.0" encoding="UTF-8"?>\n<GMA3 DataVersion="2.0.0.0">\n<Plugin Name="TitanDeck job" Author="TitanDeck" Version="1.0.0.0">\n<ComponentLua Name="Job" FileName="td_job.lua" />\n</Plugin>\n</GMA3>\n')
    f:close()
    RIGIMP = tostring(Cmd('Import Plugin Library "td_job.xml" At Plugin 9001 /NoConfirmation'))
    CmdIndirect('Plugin 9001')
  end
end
return 'replaced'

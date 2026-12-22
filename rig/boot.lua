-- Loaded once from MA3's command line: Lua "dofile('C:/rig/boot.lua')".
-- From then on it polls C:/rig/state/job.txt and runs C:/rig/state/<job>.lua, so nothing else has to be typed.
RIG = RIG or {}
local R = RIG
R.gen = (R.gen or 0) + 1
local gen = R.gen
local DIR = 'C:/rig/'

local function write(path, s, mode)
  local f = io.open(path, mode or 'wb')
  if f then f:write(s) f:close() end
end

local esc = { ['"'] = '\\"', ['\\'] = '\\\\', ['\n'] = '\\n', ['\r'] = '\\r', ['\t'] = '\\t' }
local function str(s)
  return '"' .. s:gsub('[%c"\\\127-\255]', function(c) return esc[c] or string.format('\\u%04x', c:byte()) end) .. '"'
end

local function js(v, d)
  d = d or 0
  local t = type(v)
  if t == 'nil' then return 'null' end
  if t == 'boolean' then return tostring(v) end
  if t == 'number' then
    if v ~= v or v == math.huge or v == -math.huge then return str(tostring(v)) end
    if math.type(v) == 'integer' then return tostring(v) end
    return string.format('%.10g', v)
  end
  if t == 'string' then return str(v) end
  if t ~= 'table' then
    if t == 'userdata' then
      local ok, a = pcall(function() return v:ToAddr() end)
      return str('<' .. (ok and tostring(a) or tostring(v)) .. '>')
    end
    return str('<' .. tostring(v) .. '>')
  end
  if d > 6 then return '"..."' end
  local n = #v
  local parts, count = {}, 0
  for _ in pairs(v) do count = count + 1 end
  if n > 0 and n == count then
    for i = 1, n do parts[i] = js(v[i], d + 1) end
    return '[' .. table.concat(parts, ',') .. ']'
  end
  for k, x in pairs(v) do parts[#parts + 1] = str(tostring(k)) .. ':' .. js(x, d + 1) end
  table.sort(parts)
  return '{' .. table.concat(parts, ',') .. '}'
end
R.js = js

function R.run(name)
  local res = DIR .. 'out/probes/' .. name .. '.txt'
  local P = { pending = 0, name = name, js = js, t0 = Time and Time() or os.clock() }
  -- One open/close per line: a call that never returns loses nothing written before it.
  function P.raw(s) write(res, '=' .. s .. '\n', 'ab') end
  function P.log(...)
    local a = table.pack(...)
    for i = 1, a.n do a[i] = type(a[i]) == 'string' and a[i] or js(a[i]) end
    write(res, table.concat(a, ' ') .. '\n', 'ab')
  end
  -- P.try('label', fn, ...): logs what it returned, or the error, and carries on.
  function P.try(label, fn, ...)
    write(res, label .. ' -> ', 'ab')
    local r = table.pack(pcall(fn, ...))
    local s = {}
    for i = 2, r.n do s[#s + 1] = js(r[i]) end
    write(res, (r[1] and '' or 'ERROR ') .. (r.n < 2 and '(nothing)' or table.concat(s, ', ')) .. '\n', 'ab')
    return table.unpack(r, 2, r.n)
  end
  -- P.props(obj[, max]): every property, in its display form.
  function P.props(o, max)
    local t = {}
    for i = 0, math.min(o:PropertyCount(), max or 400) - 1 do
      local n = o:PropertyName(i)
      if n then
        local ok, v = pcall(function() return (o:Get(n, Enums.Roles.Display)) end)
        t[n] = ok and (v == nil and '' or tostring(v)) or 'ERROR'
      end
    end
    return t
  end
  function P.kids(o)
    local t = {}
    for i, c in ipairs(o:Children() or {}) do t[i] = tostring(c:Get('No') or i) .. ' ' .. tostring(c.name) .. ' (' .. tostring(c:GetClass()) .. ')' end
    return t
  end
  local function fin()
    if P.pending == 0 and P.returned and not P.over then
      P.over = true
      write(DIR .. 'state/' .. name .. '.done', 'ok')
    end
  end
  -- P.after(seconds, fn): later, on MA3's own timer; the probe ends when nothing is pending.
  function P.after(s, fn)
    P.pending = P.pending + 1
    Timer(function()
      local ok, e = pcall(fn)
      if not ok then P.log('ERROR ' .. tostring(e)) end
      P.pending = P.pending - 1
      fin()
    end, s, 1)
  end
  local f, e = loadfile(DIR .. 'state/' .. name .. '.lua', 't', setmetatable({ P = P }, { __index = _G, __newindex = _G }))
  if not f then P.log('SYNTAX ' .. tostring(e)) else
    local ok, err = pcall(f)
    if not ok then P.log('ERROR ' .. tostring(err)) end
  end
  P.returned = true
  fin()
end

local last = 0
local function poll()
  if R.gen ~= gen then return end
  local now = os.time()
  if now ~= last then last = now write(DIR .. 'state/beat.txt', tostring(now)) end
  local f = io.open(DIR .. 'state/job.txt', 'rb')
  if f then
    local name = f:read('a')
    f:close()
    os.remove(DIR .. 'state/job.txt')
    if name and name ~= '' then R.run((name:gsub('%s', ''))) end
  end
end

write(DIR .. 'state/boot.txt', tostring(_VERSION) .. ' gen ' .. gen)
Timer(poll, 0.05, 100000000)

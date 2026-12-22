-- A stand-in for the parts of grandMA3's Lua that TitanDeck uses, so the
-- console code (Resources/MA3) can be tested without a console. It behaves as
-- the real one is documented and as others measured it on onPC 2.5.1, quirks
-- included. It proves the logic, not the console: that's what onPC is for.
local M = { ran = {}, keys = {}, printed = {}, timers = {}, now = 0 }

local mt = {}
mt.__index = function(t, k)
  if mt[k] then return mt[k] end
  local p = rawget(t, '_p')
  if p[k] ~= nil then return p[k] end
  for n, v in pairs(p) do if type(n) == 'string' and n:lower() == tostring(k):lower() then return v end end
  for _, c in ipairs(rawget(t, '_c')) do if c._p.name == k then return c end end
end
mt.__newindex = function(t, k, v) rawget(t, '_p')[k] = v end
function mt:Children() return self._c end
function mt:Count() return #self._c end
function mt:Ptr(i) return self._c[i] end
function mt:GetClass() return self._p.class or 'Object' end
function mt:Get(k, role)
  if role and self._d and self._d[k] ~= nil then return self._d[k] end
  local v = self[k]
  if v == nil then return end     -- no value at all, as the console does
  if role then return tostring(v) end
  return v
end
function mt:Set(k, v)
  if k == 'Code' and not M.codes[v] then return end
  for n in pairs(self._p) do if n:lower() == k:lower() then k = n end end
  self._p[k] = v
end
function mt:GetFader(a) return (self._p.faders or {})[a.token] end
function mt:GetFaderText(a) local v = (self._p.faders or {})[a.token] return v and (v .. '%') end
function mt:HasActivePlayback() return self._p.running == true end
function mt:IsRunningPlayback() return self._p.running == true end
function mt:CurrentChild() return self._p.current end
function M.obj(class, p, children, display)
  p = p or {}
  p.class = class
  return setmetatable({ _p = p, _c = children or {}, _d = display }, mt)
end
local obj = M.obj

M.codes = {}
for c in ('STORE PLEASE CLEAR ESC UNDO GROUP PRESET THRU NUM1 NUM2 NUM4 DOT MOVE MA1'):gmatch('%S+') do M.codes[c] = true end
M.codes.OOPS = true

function M.show()
  local seq = obj('Sequence', { name = 'Main "Act"', no = 1, running = true }, {
    obj('Cue', { name = 'CueZero', no = 0, index = 1 }), obj('Cue', { name = 'Walk in', no = 1000, index = 2 }),
    obj('Cue', { name = 'Verse', no = 1500, index = 3 }), obj('Cue', { name = 'Chorus', no = 2000, index = 4 }) })
  seq._p.current = seq._c[3]
  seq._p.Appearance = obj('Appearance', {}, {}, { BackRGBA = '1.0000,0.5000,0.0000,1.0000' })
  M.seq = seq
  M.execs = { obj('Exec', { no = 101, Object = seq, Width = 1, faders = { FaderMaster = 80 } }, {}, { KeyPress = 'Go+', Fader = 'Master' }),
    obj('Exec', { no = 102 }) }
  M.page = obj('Page', { name = 'Songs', no = 1 }, M.execs)
  M.groups = obj('Groups', { name = 'Groups' }, { obj('Group', { name = 'Spots', no = 1 }), obj('Group', { name = 'Wash', no = 5 }) })
  M.quickeys = obj('Quickeys', { name = 'Quickeys' }, {})
  M.pages = obj('Pages', { name = 'Pages' }, { M.page })
  M.pool = obj('DataPool', { Groups = M.groups, Quickeys = M.quickeys, Sequences = obj('Sequences', {}, { seq }),
    PresetPools = obj('PresetPools', {}, { obj('Presets', { name = 'Dimmer' }, {}) }) })
  local selector = obj('Selector', { name = 'EncoderBankSelector', SelectedItemValueI64 = '1' })
  local options = obj('Options', { name = 'Options' }, { obj('PageSelector', { name = 'PageSelector', SelectedItemValueI64 = '0' }) })
  local place = obj('Place', { name = 'EncoderPlace1' }, { obj('UILayoutGrid', {}, { obj('BandFader', { Text = 'P' }) }) })
  M.preset = obj('PresetBar', { Context = 'Default' }, { options, obj('Area', { name = 'EncodersArea' }, { place }) })
  M.display = obj('Display', {}, { obj('C', { name = 'EncoderBarContainer' }, { obj('G', { name = 'EncoderBarGrid' }, {
    obj('B', { name = 'EncoderBarBase' }, { obj('C', { name = 'EncoderBarContainer' }, { selector }) }),
    obj('E', { name = 'EncoderBar' }, { M.preset }) }) }) })
  local bank = function(name, a) return obj('Bank', { name = name }, { obj('Page', {}, a) }) end
  local enc = function(n) return obj('Encoder', {}, {}, { InnerObject = "Attribute 1 '" .. n .. "'" }) end
  M.profile = obj('Profile', { name = 'Default', EncoderBarPool = obj('Pool', {}, { obj('Bar', {}, { bank('Dimmer', { enc 'Dimmer' }), bank('Position', { enc 'Pan', enc 'Tilt' }) }) }),
    Environments = obj('Envs', {}, {}, { ActiveEnvironment = 'Programmer' }) })
  local att = function(n, r) return obj('Attribute', { name = n }, {}, { Color = '0.5,0.5,1,1', NaturalReadout = r }) end
  local grand = function(n, on) return obj('Master', { name = n, FaderEnabled = on }) end
  M.data = obj('ShowData', { Masters = obj('M', {}, { obj('Grand', { name = 'Grand' }, { grand('Blind', false), grand('Highlight', true), grand('Solo', 0) }) }),
    LivePatch = obj('Patch', {}, { obj('AD', { name = 'AttributeDefinitions' }, { obj('As', { name = 'Attributes' }, { att('Dimmer', 'Percent'), att('Pan', 'Physical'), att('Tilt', 'Physical') }) }) }) })
  M.root = obj('Root', { MASTATE = false, MANetSocket = obj('Net', { ShowFile = 'Tour 26' }) })
  M.line = obj('CmdObj', { cmdtext = '', lastcommand = 'OK: Fixture 1' })
end
M.show()

local pools = { Quickey = function() return M.quickeys end, Page = function() return M.pages end }
function ObjectList(s)
  local kind, n = s:match('^(%a+) ([%d.]+)$')
  if kind == 'Master' then return { obj('Master', { faders = { FaderMaster = 100 } }) } end
  for _, o in ipairs(pools[kind] and pools[kind]()._c or {}) do if tostring(o.no) == n then return { o } end end
  return {}
end
function Cmd(s)
  M.context()
  M.ran[#M.ran + 1] = s
  local n = s:match('^Store Quickey (%d+)')
  if n then table.insert(M.quickeys._c, obj('Quickey', { no = tonumber(n), name = '', Note = '', Code = '' })) end
  n = s:match('^Press Quickey (%d+)')
  if n then
    M.keys[#M.keys + 1] = ObjectList('Quickey ' .. n)[1].Code
    -- Storing onto something asks what to do, and Cmd waits for the answer.
    if M.exists and M.keys[#M.keys] == 'PLEASE' then
      M.modal = obj('Overlay', { Text = '' }, { obj('TitleButton', { Text = "Store to Group 1\n'Auras'" }),
        obj('Button', { Text = 'Load\nDefaults' }), obj('UIObject', { Text = 'Please choose store mode.' }), obj('SwipeButton', { Text = 'Grid Merge Mode' }),
        obj('Button', { Text = 'Merge', AbsRect = { x = 100, y = 200, w = 80, h = 40 } }), obj('Button', { Text = 'Cancel', AbsRect = { x = 200, y = 200, w = 80, h = 40 } }) })
      while M.modal do coroutine.yield(0.03) end
    end
  end
  n = s:match('^Store Page (%d+)')
  if n then table.insert(M.pages._c, obj('Page', { no = tonumber(n), name = '', Note = '' })) end
  -- A Quickey on an executor is down for as long as the executor is.
  local q, e = s:match('^Assign Quickey (%d+) At Page ([%d.]+)$')
  if q then M.on = M.on or {} M.on[e] = ObjectList('Quickey ' .. q)[1] end
  local what, at = s:match('^(%a+) Page ([%d.]+)$')
  if at and M.on and M.on[at] and M.on[at].Code == 'MA1' then M.root._p.MASTATE = what == 'Press' end
  return 'OK'
end
CmdIndirect = Cmd
function Keyboard(d, kind, key)
  if kind == 'char' then M.line.cmdtext = M.line.cmdtext .. key return end
  M.ran[#M.ran + 1] = 'Keyboard ' .. kind .. ' ' .. key
end
function Printf(s) M.printed[#M.printed + 1] = s end
function Root() return M.root end
function ShowData() return M.data end
function DataPool() return M.pool end
function CurrentProfile() return M.profile end
function CurrentUser() return obj('User', { name = 'Admin' }) end
function CurrentExecPage() return M.page end
function SelectedSequence() return M.seq end
function SelectionCount() return M.selection or 3 end
function SelectionFirst() if (M.selection or 3) > 0 then return 7, 0, 0, 0 end end
function GetAttributeIndex(n) return ({ Dimmer = 0, Pan = 1, Tilt = 2 })[n] end
function GetUIChannelIndex(f, a) return a ~= 2 and a or nil end
function GetProgPhaser(ui) if ui == 1 then return { { absolute = 52.2 } } end return {} end
function GetUIChannel() return obj('UI', { logical_channel = obj('L', {}, { obj('F', { PhysicalFrom = -225, PhysicalTo = 225 }) }) }) end
function GetDisplayByIndex(i) return i == 1 and M.display or nil end
function CmdObj() return M.line end
function mt:GetDisplayIndex() return 1 end
-- A click lands on whichever of the question's buttons is there.
function Mouse(_, what, x, y)
  if what == 'move' then M.mouse = { x, y } end
  if what ~= 'press' or not M.modal then return end
  for _, b in ipairs(M.modal._c) do
    local r = b._p.AbsRect
    if r and M.mouse[1] >= r.x and M.mouse[1] < r.x + r.w and M.mouse[2] >= r.y and M.mouse[2] < r.y + r.h then M.answered, M.modal = b._p.Text, nil return end
  end
end
function GetTopModal() return M.modal end
function HostSubType() return 'onPC' end
function Version() return '2.5.1.1' end
function NeedShowSave() return true end
Enums = { Roles = { Display = 1 } }

-- Timers run when told to, on a pretend clock. As on the real thing, a timer's
-- function may pause with coroutine.yield(seconds).
local ours = setmetatable({}, { __mode = 'k' })
-- A command from a coroutine the console didn't make crashes onPC.
function M.context()
  local co, main = coroutine.running()
  if not main and not ours[co] then error('onPC has crashed: a command from a coroutine of our own', 0) end
end
local function resume(co, t)
  local ok, pause = coroutine.resume(co)
  if not ok then error(pause, 0) end
  -- A timer whose function is waiting doesn't go off again meanwhile.
  if t then t.waiting = coroutine.status(co) ~= 'dead' end
  if coroutine.status(co) ~= 'dead' then
    M.timers[#M.timers + 1] = { f = function() resume(co, t) end, every = 0, left = 1, at = M.now + math.max(tonumber(pause) or 0, 0.03), resumes = true }
  end
end
function Timer(f, every, times, done) M.timers[#M.timers + 1] = { f = f, every = every, left = times, at = M.now + every, done = done } end
function M.step(seconds)
  local stop = M.now + seconds
  while true do
    local nextUp
    for _, t in ipairs(M.timers) do if not nextUp or t.at < nextUp.at then nextUp = t end end
    if not nextUp or nextUp.at > stop then break end
    M.now = nextUp.at
    if nextUp.resumes then nextUp.f()
    elseif not nextUp.waiting then
      local co = coroutine.create(nextUp.f)
      ours[co] = true
      resume(co, nextUp)
    end
    nextUp.left = nextUp.left - 1
    nextUp.at = nextUp.at + nextUp.every
    if nextUp.left <= 0 then
      for i, t in ipairs(M.timers) do if t == nextUp then table.remove(M.timers, i) break end end
      if nextUp.done then nextUp.done() end
    end
  end
  M.now = stop
end

-- A pretend network: packets in, packets out.
M.inbox, M.outbox, M.taken = {}, {}, {}
package.preload.socket = function()
  -- As on onPC under Windows: a plain udp() is IPv6 and hears nothing from an iPad.
  local function udp(deaf)
    local u = {}
    function u:settimeout() end
    function u:setsockname(_, p) if M.taken[p] then return nil, 'address already in use' end M.taken[p] = true u.p = p return 1 end
    function u:receivefrom() if deaf then return nil, 'timeout' end local m = table.remove(M.inbox, 1) if m then return m[1], m[2], m[3] end return nil, 'timeout' end
    function u:sendto(s, ip, p) M.outbox[#M.outbox + 1] = { s, ip, p } return #s end
    function u:close() M.taken[u.p] = nil end
    return u
  end
  return { gettime = function() return M.now end, udp = function() return udp(true) end, udp4 = function() return udp() end }
end
return M

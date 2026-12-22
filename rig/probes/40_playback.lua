-- timeout 120. Keyboard(), direct Quickeys, command line readback, executor and encoder reads. Uses fixtures 1-5 and 101-103.
local D = Enums.Roles.Display
local steps, i = {}, 0
local function step(name, fn, wait) steps[#steps + 1] = { name, fn, wait or 0.25 } end
local function nxt()
  i = i + 1
  local s = steps[i]
  if s then P.try(s[1], s[2]) P.after(s[3], nxt) end
end
local function line() return CmdObj().cmdtext, SelectionCount() end
local function tap(k, ...) Keyboard(1, 'press', k, ...) Keyboard(1, 'release', k, ...) end
step('ClearAll', function() return Cmd('ClearAll') end)
step('sequence 1', function() return Cmd('Fixture 1 Thru 5 At 50'), Cmd('Store Sequence 1 "Dims" /NoConfirmation'), Cmd('ClearAll'), Cmd('Assign Sequence 1 At Page 1.201') end)
step('appearance props', function()
  local r = Cmd('Store Appearance 1 "Red" /NoConfirmation')
  local a = ShowData().Appearances[1]
  a:Set('BackR', 255) a:Set('BackG', 32) a:Set('BackB', 0) a:Set('BackAlpha', 255)
  return r, Cmd('Assign Appearance 1 At Sequence 1'), P.props(a)
end)
step('exec page', function() local p = CurrentExecPage() return p, p.name, p.No end)
step('an executor, every property', function() local r = {} for i, v in ipairs{GetExecutor(201)} do r[i] = tostring(v) end for _, e in ipairs(CurrentExecPage():Children()) do if e.No == 201 then return r, P.props(e) end end return r end)
step('executors', function()
  local t = {}
  for _, e in ipairs(CurrentExecPage():Children()) do
    local o = e.Object
    if o then
      local ap = o.Appearance
      t[#t + 1] = { no = e.No, name = o.name, class = o:GetClass(), key = e:Get('KeyPress', D), fader = e:Get('Fader', D),
        exec_level = e:GetFader{ token = 'FaderMaster' }, level = o:GetFader{ token = 'FaderMaster' }, text = o:GetFaderText{ token = 'FaderMaster' },
        active = o:HasActivePlayback(), appearance = ap and { ap.name, ap:Get('BackRGBA', D), ap:Get('Color', D) } or 'none' }
    end
  end
  return t
end)
step('fader to 33', function() return Cmd('FaderMaster Page 1.201 At 33'), DataPool().Sequences[1]:GetFader{ token = 'FaderMaster' } end)
step('SetFader 66', function() local s = DataPool().Sequences[1] s:SetFader{ value = 66, token = 'FaderMaster' } return s:GetFader{ token = 'FaderMaster' } end)
step('Go+', function() return Cmd('Go+ Sequence 1'), DataPool().Sequences[1]:HasActivePlayback(), DataPool().Sequences[1]:IsRunningPlayback() end)
step('  a frame later', function() local s = DataPool().Sequences[1] return s:HasActivePlayback(), s:IsRunningPlayback(), s:CurrentChild(), s:Get('CurrentCue', D) end)
step('Off', function() return Cmd('Off Sequence 1') end)

step('shortcuts property names', function() local t = {} for k, v in pairs(P.props(CurrentProfile())) do if k:find('SHORT') or k:find('KEYB') then t[k] = v end end return t, P.kids(CurrentProfile()) end)
step("Keyboard '5'", function() tap('5') return line() end)
step('  a frame later', line)
step("Keyboard Enter", function() tap('Enter') return line() end)
step('  a frame later', line)
step('chars "Fixture 1 Thru 3"', function() for c in ('Fixture 1 Thru 3'):gmatch('.') do Keyboard(1, 'char', c) end return line() end)
step('  a frame later', line)
step('  Escape', function() tap('Escape') return line() end)
step('  a frame later', line)
step('ClearAll', function() return Cmd('ClearAll') end)

step('LeftShift down', function() Keyboard(1, 'press', 'LeftShift') return Root().MASTATE, Root():Get('MASTATE', D) end)
step('  a frame later', function() return Root().MASTATE, Root():Get('MASTATE', D) end)
step('  1 s later', function() return Root().MASTATE end, 1)
step('LeftShift up', function() Keyboard(1, 'release', 'LeftShift') return Root().MASTATE end)
step('  a frame later', function() return Root().MASTATE end)

local codes = { 'NUM1', 'THRU', 'NUM5', 'PLEASE', 'CLEAR', 'STORE', 'MA1', 'FIXTURE' }
step('Quickeys', function()
  local r = {}
  for n, c in ipairs(codes) do
    r[n] = Cmd('Store Quickey ' .. 900 + n .. ' /NoConfirmation')
    local q = ObjectList('Quickey ' .. 900 + n)[1]
    q:Set('Code', c) q:Set('Name', 'rig ' .. c)
    r[n] = r[n] .. ' ' .. tostring(q:Get('Code', D))
  end
  return r
end)
step('Fixture 1 Thru 5 Please in one chunk', function()
  local t = {}
  for _, n in ipairs{ 908, 901, 902, 903, 904 } do Cmd('Press Quickey ' .. n) t[#t + 1] = CmdObj().cmdtext end
  return t, SelectionCount()
end)
step('  a frame later', line)
step('CLEAR', function() return Cmd('Press Quickey 905'), line() end)
step('hold MA1 on an executor', function() return Cmd('Assign Quickey 907 At Page 1.290'), Cmd('Press Page 1.290'), Root().MASTATE end)
step('  still held?', function() return Root().MASTATE end)
step('  STORE while held', function() return Cmd('Press Quickey 906'), line() end)
step('  release', function() return Cmd('Unpress Page 1.290'), Root().MASTATE end)
step('  Escape twice', function() tap('Escape') tap('Escape') return line() end)
step('  a frame later', line)

step('encoder bar pool', function()
  local t = {}
  for _, b in ipairs(CurrentProfile().EncoderBarPool[1]:Children()) do
    local pages = {}
    for n, p in ipairs(b:Children()) do
      local e = {}
      for k, x in ipairs(p:Children()) do e[k] = { x:Get('InnerObject', D), x:Get('OuterObject', D) } end
      pages[n] = { p.name, e }
    end
    t[#t + 1] = { b.name, pages }
  end
  return t
end)
step('select', function() return Cmd('Fixture 111 Thru 113'), SelectionCount(), SelectionFirst() end)
step('encoder bar on screen 1', function() local g = GetDisplayByIndex(1).EncoderBarContainer.EncoderBarGrid return P.kids(g), P.kids(g.EncoderBar), P.kids(g.EncoderBarBase) end)
step('programmer', function()
  Cmd('Attribute "Pan" At 25') Cmd('Attribute "Dimmer" At 40')
  local t = {}
  for _, c in ipairs(GetUIChannels(SelectionFirst()) or {}) do
    local v = GetProgPhaser(c, false)
    t[#t + 1] = { c, v and v[1] }
  end
  return t
end)
step('ClearAll', function() return Cmd('ClearAll'), SelectionCount() end)
nxt()

-- More of a pretend grandMA3 on top of mock.lua, for the Showfile Starter:
-- the patch and its working copy, the programmer, Preview, the pools, saving
-- and its question, the fixture libraries and the DMX protocols. Built from
-- the manual and from what others measured on onPC 2.5.1. A command it
-- doesn't know is refused, so a slip in the starter's grammar fails a test.
local M = require 'mock'
local obj = M.obj
local mt = getmetatable(obj('x'))
local X = {}

local addrs, nextAddr = setmetatable({}, { __mode = 'k' }), 0
function mt:Addr()
  if not addrs[self] then nextAddr = nextAddr + 1 addrs[self] = '0x' .. nextAddr end
  return addrs[self]
end
function mt:UIChildren() return self._c end
function mt:IsVisible() return self._p.hidden ~= true end
function mt:GetDisplayIndex() return 1 end
function mt:Append() return self._p.append(self) end
-- Properties the console quietly ignores, by name, and hooks on setting.
X.ignores = {}
local plainSet = mt.Set
function mt:Set(k, v)
  if X.ignores[k] then return end
  -- A console that hasn't got a master mode leaves the group as it was.
  if k == 'Mode' and X.noModes and X.noModes[v] then return end
  if self._p.onSet and self._p.onSet[k] then return self._p.onSet[k](self, v) end
  plainSet(self, k, type(v) == 'number' and tostring(v) or v)
end

local function kid(o, n) for _, c in ipairs(o._c) do if c._p.name == n then return c end end end
local function byNo(o, n) for _, c in ipairs(o._c) do if tonumber(c._p.no) == tonumber(n) then return c end end end

------------------------------------------------------------------ fixture types

function X.mode(name, no, channels, attributes, breaks)
  local chans = {}
  for _, a in ipairs(attributes) do
    chans[#chans + 1] = obj('DMXChannel', { name = 'Main_' .. a[1] }, { obj('LogicalChannel', { name = a[1] }, {
      obj('ChannelFunction', { name = a[1] .. ' 1', PhysicalFrom = a[2] or 0, PhysicalTo = a[3] or 1 }, {}, { Attribute = a[1] }) }) })
  end
  return obj('DMXMode', { name = name, no = no, TotalFootprint = channels }, { obj('DMXChannels', { name = 'DMXChannels' }, chans) },
    { DMXFootprint = breaks or ('0,' .. (channels - 1) .. ',-1,-1') })
end
function X.type(maker, name, modes)
  return obj('FixtureType', { name = name, Manufacturer = maker }, { obj('DMXModes', { name = 'DMXModes' }, modes) })
end
local spot = { { 'Dimmer' }, { 'Pan', -270, 270 }, { 'Tilt', -135, 135 }, { 'Zoom', 5, 50 }, { 'ColorRGB_C' }, { 'ColorRGB_M' }, { 'ColorRGB_Y' }, { 'Frost1' } }
local wash = { { 'Dimmer' }, { 'Pan', -270, 270 }, { 'Tilt', -135, 135 }, { 'ColorRGB_R' }, { 'ColorRGB_G' }, { 'ColorRGB_B' }, { 'Zoom', 10, 60 } }
local panel = { { 'Dimmer' }, { 'ColorRGB_R' }, { 'ColorRGB_G' }, { 'ColorRGB_B' }, { 'CTC', 2800, 10000 } }
X.make = {
  MegaPointe = function() return X.type('Robe Lighting', 'MegaPointe', { X.mode('Mode 1 - Standard 16-bit', 1, 39, spot), X.mode('Mode 2 - Reduced 8-bit', 2, 34, spot) }) end,
  Aura = function() return X.type('Martin', 'MAC Aura XB', { X.mode('Standard', 1, 14, wash), X.mode('Extended', 2, 25, wash) }) end,
  SkyPanel = function() return X.type('ARRI', 'SkyPanel S60-C', { X.mode('CCT & RGBW 8 bit', 1, 12, panel), X.mode('CCT 8 bit', 2, 7, { { 'Dimmer' }, { 'CTC', 2800, 10000 } }) }) end,
  Dimmer = function() return X.type('Generic', 'Dimmer', { X.mode('Mode 0', 1, 1, { { 'Dimmer' } }) }) end,
  -- As in the console's own library: one fixture's modes over several files.
  Tube = function() return X.type('Astera LED Technology', 'Titan Tube', { X.mode('89: D CCT GM CRO RGB - 1 Pixel - Strobe Off', 1, 7, panel), X.mode('91: D16 CCT GM C RGB - 1 Pixel - Strobe Off', 2, 8, panel),
    X.mode('94: D CCT GM CRO RGB S - 1 Pixel - Strobe On', 3, 8, panel), X.mode('96: D16 CCT GM H SAT S - 1 Pixel - Strobe On', 4, 8, panel) }) end,
  Tube49 = function() return X.type('Astera LED Technology', 'Titan Tube ', { X.mode('49: RGBRGBS - 16 Pixels - Strobe Single', 1, 63, panel) }) end,
  Tube5 = function() return X.type('Astera LED Technology', 'Titan Tube 5', { X.mode('50: RGB RGB  S - 16 Pixels - Strobe Single', 1, 49, panel) }) end,
  Split = function() return X.type('Generic', 'Split', { X.mode('Two', 1, 20, wash, '0,9,0,9') }) end,
}

local function fixture(id, name, mode, ft, at)
  return obj('Fixture', { FID = id, name = name, ModeDirect = mode, FixtureType = ft, Patch = at or '', Break1 = at or '',
    onSet = { Patch = function(s, v) s._p.Patch, s._p.Break1 = v, v end } })
end

local function clone(o)
  local p = {}
  for k, v in pairs(o._p) do p[k] = v end
  local c = {}
  for i, x in ipairs(o._c) do c[i] = clone(x) end
  return obj(p.class, p, c, o._d)
end

------------------------------------------------------------------ the show

function X.reset(o)
  o = o or {}
  M.show()
  M.ran, X.queue, X.clock, X.fail, X.ignores = {}, {}, 0, {}, {}
  X.env, X.sel, X.prog, X.step, X.trick = 'Programmer', {}, {}, 1, {}
  X.normal = { sel = { 'the operator\'s own selection' }, prog = { mine = true } }
  X.modal, X.shows, X.saves, X.unsaved = nil, { 'template.show', 'old tour.show' }, {}, true
  X.output, X.stage = {}, o.stage or 'Stage 1'
  X.noModes = o.noModes
  local types = obj('FixtureTypes', { name = 'FixtureTypes' }, {})
  for i, n in ipairs(o.types or { 'Dimmer', 'MegaPointe' }) do local t = X.make[n]() t._p.no = i types._c[i] = t end
  local fixtures = obj('Fixtures', { name = 'Fixtures' }, {})
  -- What a Show Start show has: numbered groupers 1-8 with nothing patched.
  local dim = types._c[1]
  fixtures._c[1] = fixture(1, 'Grouper', kid(dim, 'DMXModes')._c[1], dim)
  for _, f in ipairs(o.fixtures or {}) do
    local t = types._c[f.type or 1]
    fixtures._c[#fixtures._c + 1] = fixture(f.id, f.name or 'Old', kid(t, 'DMXModes')._c[f.mode or 1], t, f.at)
  end
  local unis = {}
  for i = 1, 32 do unis[i] = obj('DmxUniverse', { no = i, name = (o.universeNames or {})[i] or ('DmxUniverse ' .. i), Granted = 'Yes' }) end
  M.data._c = {
    obj('Patch', { name = 'LivePatch' }, { obj('Stages', { name = 'Stages' }, { obj('Stage', { name = X.stage, no = 1 }, { fixtures }) }), types, obj('U', { name = 'DmxUniverses' }, unis) }),
    obj('Patch', { name = 'Patch' }, {}),
    obj('Appearances', { name = 'Appearances' }, {}),
    obj('MediaPools', { name = 'MediaPools' }, { obj('Images', { name = 'Images' }, {}) }),
  }
  M.data._p.LivePatch = nil
  local function pool(n, kids) return obj(n, { name = n }, kids or {}) end
  local presets = {}
  for i, n in ipairs({ 'Dimmer', 'Position', 'Gobo', 'Color', 'Beam', 'Focus', 'Control', 'Shapers', 'Video' }) do presets[i] = obj('Presets', { name = n, no = i }, {}) end
  local all = obj('PresetPools', { name = 'PresetPools' }, presets)
  all._p.ptr = function(i) if i <= 9 then return presets[i] end if i >= 21 and i <= 25 then return X.allPool[i] end end
  X.allPool = {}
  for i = 21, 25 do X.allPool[i] = obj('Presets', { name = 'All ' .. (i - 20), no = i }, {}) end
  M.pool = obj('DataPool', { name = 'Default' }, { pool('Groups', { obj('Group', { no = 1, name = 'All' }), obj('Group', { no = 14, name = 'Old Spots' }) }), pool('MAtricks'), pool('Macros'), pool('Sequences', { obj('Sequence', { no = 1, name = 'Default' }) }),
    pool('Layouts', { obj('Layout', { no = 1, name = 'Default' }) }), pool('Pages', { obj('Page', { no = 1, name = 'Page 1' }) }), all, obj('GeneratorTypes', { name = 'GeneratorTypes' }, { pool('Bitmaps') }) })
  presets[4]._c[1] = obj('Preset', { no = 1, name = 'Red' })
  M.profile = obj('Profile', { StorePreferences = obj('SP', { StoreLook = o.look and 'Yes' or 'No' }) })
  local function entry(class, uni)
    return function(self)
      local e = obj(class, { Enabled = 'No', LocalUniverse = '1', Amount = '1', [uni] = '1', Mode = '' })
      self._c[#self._c + 1] = e
      return e
    end
  end
  -- The console's own DMX sockets, as onPC 2.5.1.1 has them: a station under
  -- Output Configuration with XLRA, XLRB... (the universe) and ModeA... A
  -- socket always carries a universe: none isn't taken, 0 becomes 1, and one
  -- it hasn't got takes nothing. The network calls our own station Local.
  -- o.sockets is what each carries ('in' for an input, on universe 3);
  -- o.stations = false hides them.
  local carried = o.sockets or { 1, 2, 3, 4, 5, 6 }
  local cfg = { name = 'OutputConfiguration 1', XLRPortCount = tostring(#carried), Type = 'grandMA3 light' }
  cfg.onSet = {}
  for i = 1, 8 do
    local letter = string.char(64 + i)
    local c = carried[i]
    cfg['XLR' .. letter] = c == 'in' and '3' or c and tostring(c) or ''
    cfg['Mode' .. letter] = i > #carried and '' or (c == 'in' and 'In' or (o.rdm or {})[letter] and 'RDM' or 'Out')
    cfg.onSet['XLR' .. letter] = function(self, v)
      v = tonumber(v)
      if i > #carried or not v or (o.stuck or {})[letter] then return end
      self._p['XLR' .. letter] = tostring(math.floor(math.max(1, math.min(1024, v))))
    end
  end
  local station = obj('OutputStation', { name = 'desk', IP = '192.168.1.10' }, { obj('OutputConfiguration', cfg) })
  local stations = obj('OutputStations', { name = 'OutputStations' }, {
    obj('OutputStationCollect', { name = 'Console' }, o.stations == false and {} or { station }), obj('OutputStationCollect', { name = 'onPC' }, {}) })
  -- o.twins: other stations under our name, listed before ours, as an onPC has.
  if o.twins and o.stations ~= false then
    local ours = stations._c[1]._c
    for i = 1, o.twins do
      table.insert(ours, 1, obj('OutputStation', { name = 'desk', IP = '10.0.0.' .. i }, { obj('OutputConfiguration', { name = 'OutputConfiguration 1', XLRPortCount = '2', XLRA = '90', XLRB = '91', ModeA = 'Out', ModeB = 'Out' }) }))
    end
  end
  local net = obj('Net', { ShowFile = 'Template' }, { obj('HostTypes', { name = 'HostTypes' }, {
    obj('NetworkStations', { name = 'Console' }, { obj('NetworkStation', { name = 'desk', IP = '192.168.1.10', Location = 'Local' }),
      obj('NetworkStation', { name = 'other', IP = '192.168.1.11', Location = 'Remote' }) }) }) })
  M.root = obj('Root', { MANetSocket = net }, { obj('DC', { name = 'DeviceConfigurations' }, { stations, obj('DP', { name = 'DMXProtocols' }, {
    obj('ArtNet', { name = 'ArtNet', Out = 'No' }, { obj('C', { name = 'ArtNetDataCollect', append = entry('ArtNetData', 'Art-NetAbsolute') }) }),
    obj('sACN', { name = 'sACN', Out = 'No' }, { obj('C', { name = 'sACNDataCollect', append = entry('sACNData', 'sACNUniverse') }) }) }) }) })
  X.dest = nil
  M.line = obj('CmdObj', { name = 'line' })
  M.line._p.onGet = true
  -- Library files: folder -> names.
  if X.dir then os.execute('rm -rf ' .. X.dir) end
  X.dir = os.tmpname()
  os.remove(X.dir)
  os.execute('mkdir -p ' .. X.dir .. '/fixturetypes ' .. X.dir .. '/media/images')
  X.library = o.library or {
    ma3 = { 'martin@mac_aura_xb.xml', 'robe@megapointe.xml' },
    ma2 = { 'arri@skypanel s60-c.pxml' },
    user = {},
  }
  X.typeOf = { ['martin@mac_aura_xb.xml'] = 'Aura', ['robe@megapointe.xml'] = 'MegaPointe', ['arri@skypanel s60-c.pxml'] = 'SkyPanel', ['generic@split.gdtf'] = 'Split',
    ['astera led technology@titan tube.pxml'] = 'Tube', ['astera led technology@titan tube .pxml'] = 'Tube49', ['astera led technology@titan tube 5.pxml'] = 'Tube5' }
end
local ptr = mt.Ptr
function mt:Ptr(i) if self._p.ptr then return self._p.ptr(i) end return ptr(self, i) end
local get = mt.Get
function mt:Get(k, role)
  if self._p.name == 'line' and k == 'Destination' then
    if role then
      if not X.dest then return 'Root' end
      if X.dest._p.name == 'Fixtures' then return X.stage == 'Stage 1' and 'Stage 1.Fixtures' or "Stage 1 '" .. X.stage .. "'.Fixtures" end
      return X.dest._p.name
    end
    return X.dest or M.root
  end
  return get(self, k, role)
end

local function live() return kid(M.data, 'LivePatch') end
local function copy() return kid(M.data, 'Patch') end
function X.fixtures() return kid(kid(live(), 'Stages')._c[1], 'Fixtures')._c end
function X.fixture(id) for _, f in ipairs(X.fixtures()) do if f._p.FID == id then return f end end end
function X.pool(n)
  local p = tonumber((n:match('^Preset (%d+)')))
  if p then return kid(M.pool, 'PresetPools'):Ptr(p)._c end
  if n == 'Appearances' then return kid(M.data, n)._c end
  if n == 'Images' then return kid(kid(M.data, 'MediaPools'), n)._c end
  if n == 'Bitmaps' then return kid(kid(M.pool, 'GeneratorTypes'), n)._c end
  return kid(M.pool, n)._c
end
function X.named(n, name) for _, o in ipairs(X.pool(n)) do if o._p.Name == name or o._p.name == name then return o end end end

------------------------------------------------------------------ globals

Enums = { Roles = { Display = 1 }, PathType = { UserFixtures = 'user', GrandMA3Library = 'ma3', GrandMA2Library = 'ma2', Showfiles = 'shows' } }
function GetPath(p) if p == 'user' then return X.dir .. '/fixturetypes' end return p and '/ma/' .. p end
function DirList(path, mask)
  local ext, out = mask:match('^%*(%..*)$'), {}
  local names = path == '/ma/shows' and X.shows or X.library[path:match('/(%w+)$') == 'fixturetypes' and 'user' or path:match('/(%w+)$')] or {}
  for i, n in ipairs(names) do if n:sub(-#ext) == ext then out[#out + 1] = { name = n, size = 1, time = i } end end
  return out
end
function Patch() if #copy()._c > 0 then return copy() end return live() end
function GetTopModal() return X.modal end
function CurrentEnvironment() return obj('Env', { name = X.env }) end
function NeedShowSave() return X.unsaved end
local function abs(t) local u, a = t:match('^(%d+)%.(%d+)$') return u and (u - 1) * 512 + a - 1 end
local function spans(p)
  local out = {}
  for _, f in ipairs(kid(kid(p, 'Stages')._c[1], 'Fixtures')._c) do
    local at = abs(f._p.Patch or '')
    if at then out[#out + 1] = { at, at + f._p.ModeDirect._p.TotalFootprint - 1 } end
  end
  return out
end
function CheckFIDCollision(id, n)
  for _, f in ipairs(kid(kid(Patch(), 'Stages')._c[1], 'Fixtures')._c) do if f._p.FID >= id and f._p.FID < id + (n or 1) then return false end end
  return true
end
function CheckDMXCollision(mode, at, n)
  local first = abs(at)
  local last = first + mode._p.TotalFootprint * (n or 1) - 1
  for _, s in ipairs(spans(Patch())) do if first <= s[2] and s[1] <= last then return false end end
  return true
end
function AddFixtures(t)
  assert(#copy()._c > 0, 'the patch is not open')
  local here = kid(kid(copy(), 'Stages')._c[1], 'Fixtures')
  assert(X.dest == here, 'the command line is not at the fixtures')
  assert(t.amount == 1, 'more than one at once crashes onPC with cells')
  if X.refuseFixture == tonumber(t.fid) then return nil end
  local ft
  for _, x in ipairs(kid(copy(), 'FixtureTypes')._c) do for _, m in ipairs(kid(x, 'DMXModes')._c) do if m == t.mode then ft = x end end end
  assert(ft, 'the mode is not from the open patch')
  here._c[#here._c + 1] = fixture(tonumber(t.fid), t.name, t.mode, ft, t.patch and t.patch[1])
  X.unsaved = true
  return true
end
function Mouse(_, what, x, y)
  if what == 'move' then X.mouse = { x, y } end
  if what == 'release' and X.modal then
    for _, b in ipairs(X.modal._c) do
      local r = b._p.AbsRect
      if r and X.mouse[1] >= r.x and X.mouse[1] <= r.x + r.w and X.mouse[2] >= r.y and X.mouse[2] <= r.y + r.h then
        local press = b._p.press
        X.modal = nil
        if press then press() end
        return
      end
    end
  end
end
function GetPresetData(p) return p._p.data end

------------------------------------------------------------------ the command line

local families = { [1] = { 'Dimmer' }, [2] = { 'Pan', 'Tilt' }, [4] = { 'Color', 'CT' }, [5] = { 'Frost' }, [6] = { 'Zoom' } }
local function allowed(pool, a)
  if pool >= 21 then return true end
  for _, f in ipairs(families[pool] or {}) do if a:sub(1, #f) == f then return true end end
end
local names = { Group = 'Groups', MAtricks = 'MAtricks', Macro = 'Macros', Sequence = 'Sequences', Layout = 'Layouts', Page = 'Pages', Appearance = 'Appearances', Bitmap = 'Bitmaps', Image = 'Images' }
local function add(kind, n, class, p, kids)
  local pool = X.pool(names[kind] or kind)
  for _, o in ipairs(pool) do assert(tonumber(o._p.no) ~= tonumber(n), kind .. ' ' .. n .. ' would be overwritten') end
  p = p or {}
  p.no, p.name = tonumber(n), p.name or kind .. ' ' .. n
  p.onSet = p.onSet or {}
  p.onSet.Name = function(s, v)
    for _, o in ipairs(pool) do if o ~= s and o._p.name == v then v = v .. '#2' end end
    s._p.name = v
  end
  local o = obj(class or kind, p, kids)
  pool[#pool + 1] = o
  X.unsaved = true
  return o
end
local function object(ref)
  if ref:match('^Page .*Thru') then error('onPC hangs on that') end
  local s, c, part = ref:match('^Sequence (%d+) Cue (%d+) ?P?a?r?t? ?(%d*)$')
  if s then
    local seq = byNo({ _c = X.pool('Sequences') }, s)
    local cue = seq and byNo(seq, tonumber(c) * 1000)
    if cue and part ~= '' then return cue._c[1] end
    return cue
  end
  local p, e = ref:match('^Page (%d+)%.(%d+)$')
  if p then local page = byNo({ _c = X.pool('Pages') }, p) return page and byNo(page, e) end
  local pp, pn = ref:match('^Preset (%d+)%.(%d+)$')
  if pp then return byNo({ _c = X.pool('Preset ' .. pp) }, pn) end
  local id = ref:match('^Fixture (%d+)$')
  if id then return X.fixture(tonumber(id)) end
  local k, n = ref:match('^(%a+) (%d+)$')
  if k and names[k] then return byNo({ _c = X.pool(names[k]) }, n) end
end
function ObjectList(ref) local o = object(ref) return { o } end

local function cue(seq, n)
  local part = obj('Part', { no = 0, name = '' }, {})
  seq._c[#seq._c + 1] = obj('Cue', { no = n * 1000, name = 'Cue ' .. n }, { part })
end
local function value(a, how, v)
  for i, s in ipairs(X.sel) do
    local f = X.fixture(s.id)
    local can
    for _, c in ipairs(kid(f._p.ModeDirect, 'DMXChannels')._c) do if c._c[1]._p.name == a then can = true end end
    if can then
      local from, to = v:match('^(-?[%d.]+) Thru (-?[%d.]+)$')
      local x = from and from + (to - from) * (i - 1) / math.max(1, #X.sel - 1) or tonumber(v)
      assert(x, 'not a value: ' .. v)
      X.prog[s.id] = X.prog[s.id] or {}
      local at = X.prog[s.id][a] or {}
      X.prog[s.id][a] = at
      at[X.step] = at[X.step] or {}
      at[X.step][how:find('Relative') and 'relative' or 'absolute'] = x
    end
  end
end
local function layer(k, v)
  for i, s in ipairs(X.sel) do
    for _, at in pairs(X.prog[s.id] or {}) do
      if k == 'phase' then
        local a, b = v:match('^(%d+) Thru (%d+)$')
        at.phase = a + (b - a) * (i - 1) / (a == '0' and b == '360' and #X.sel or math.max(1, #X.sel - 1))
        at.trick = next(X.trick) and next(X.trick) .. X.trick[next(X.trick)] or nil
      elseif k == 'speed' or k == 'measure' then at[k] = tonumber(v)
      elseif #at > 1 then at[X.step][k] = tonumber(v) end   -- ignored while there's one step
    end
  end
end

local grammar = {
  { '^Preview On$', function() X.env, X.sel, X.prog, X.step = 'Preview', {}, {}, 1 end },
  { '^Preview Off$', function() X.env = 'Programmer' end },
  { '^ClearAll$', function() X.sel, X.prog, X.step = {}, {}, 1 if X.env ~= 'Preview' then X.normal.prog = {} end end },
  { '^ClearSelection$', function() X.sel = {} end },
  { '^Reset Selection MAtricks$', function() X.trick = {} end },
  { '^Set Selection MAtricks "(X%a+)" (%d+)$', function(k, v) X.trick[k] = v end },
  { '^Grid (%d+)/0/0$', function(x) X.grid = tonumber(x) end },
  { '^Fixture (%d+)$', function(id) if not X.fixture(tonumber(id)) then return 'Object not found' end X.sel[#X.sel + 1] = { id = tonumber(id), x = X.grid } end },
  { '^Group (%d+)$', function(n)
    local g = object('Group ' .. n)
    if not g then return 'Object not found' end
    assert(X.grid == 0, 'a group is laid down from the grid cursor')
    for _, d in ipairs(g._p.SelectionData) do X.sel[#X.sel + 1] = { id = d.id, x = d.grid.x } end
  end },
  { '^Attribute "([%w_]+)" At (%a+ ?P?h?y?s?i?c?a?l?) (%-?%d.*)$', function(a, how, v) value(a, how, v) end },
  { '^Step (%d+)$', function(n) X.step = tonumber(n) end },
  { '^At Width (%d+)$', function(v) if tonumber(v) > 3200 then return 'Illegal value' end layer('width', v) end },
  { '^At Transition (%d+)$', function(v) layer('trans', v) end },
  { '^At Acceleration (%-?%d+)$', function(v) layer('accel', v) end },
  { '^At Deceleration (%-?%d+)$', function(v) layer('decel', v) end },
  { '^At Speed (%d+)$', function(v) layer('speed', v) end },
  { '^At Measure (%d+)$', function(v) layer('measure', v) end },
  { '^At Phase (%d+ Thru %d+)$', function(v) layer('phase', v) end },
  { '^Store Group (%d+) /NoConfirmation$', function(n)
    local d = {}
    for i, s in ipairs(X.sel) do d[i] = { id = s.id, sf_index = i, grid = { x = s.x, y = 0, z = 0 } } end
    add('Group', n, 'Group', { SelectionData = d })
  end },
  { '^Store Preset (%d+)%.(%d+) (.*) /NoConfirmation$', function(p, n, how)
    assert(how:find('/Programmer /Active /', 1, true) and not how:find('/Look', 1, true))
    assert(X.env == 'Preview', 'stored from the operator\'s own programmer')
    local mode = how:match('/(%a+) /Embed')
    local by = {}
    for id, vals in pairs(X.prog) do
      for a, v in pairs(vals) do
        if allowed(tonumber(p), a) then
          assert(mode ~= 'Universal' or (#v == 1 and v[1].absolute), 'Universal can\'t hold that')
          local key = mode == 'Universal' and 'Generic 1' or tostring(id)
          by[key] = by[key] or {}
          by[key][a] = v
        end
      end
    end
    add('Preset ' .. p, n, 'Preset', { data = { by_fixtures = by }, mode = mode })
  end },
  { '^Store Sequence (%d+) Cue (%d+) /NoConfirmation$', function(s, c)
    local seq = object('Sequence ' .. s) or add('Sequence', s, 'Sequence', { SpeedMaster = '' }, { obj('Cue', { name = 'OffCue' }), obj('Cue', { name = 'CueZero', no = 0 }) })
    cue(seq, tonumber(c))
  end },
  { '^Store Macro (%d+)%.(%d+) /NoConfirmation$', function(m, l)
    local o = object('Macro ' .. m)
    assert(o and #o._c == l - 1)
    o._c[#o._c + 1] = obj('MacroLine', { no = tonumber(l), Command = '' })
  end },
  { '^Store Bitmap (%d+) /NoConfirmation$', function(n)
    add('Bitmap', n, 'Bitmap', {}, { obj('BitmapConfigs', { name = 'BitmapConfigs' }, { obj('BitmapConfig', { Width = 64 }) }), obj('BitmapChannels', { name = 'BitmapChannels' }, {}) })
  end },
  { '^Store (%a+) (%d+) /NoConfirmation$', function(k, n)
    assert(({ MAtricks = 1, Macro = 1, Layout = 1, Page = 1, Appearance = 1 })[k], 'Store ' .. k)
    local p = {}
    if k == 'MAtricks' then for a, v in pairs(X.trick) do p[a] = v end end
    if k == 'Appearance' then p = { BackR = '0', BackG = '0', BackB = '0', BackAlpha = '0' } end
    add(k, n, k, p)
  end },
  { '^Import Image 3%.(%d+) /File "([%w_.]+)"$', function(n, file)
    local f = io.open(X.dir .. '/media/images/' .. file, 'rb')
    if not f then return 'Object not found' end
    local s = f:read('a')
    f:close()
    if s:sub(1, 8) ~= '\137PNG\r\n\26\n' then return 'Failed' end
    add('Image', n, 'UserImage', { name = '[' .. file:gsub('%.', '_') .. ']', FileSize = #s })
  end },
  { '^Assign Appearance (%d+) At (.+)$', function(n, ref)
    local a, o = object('Appearance ' .. n), object(ref)
    if not a or not o then return 'Object not found' end
    o._p.Appearance = a
  end },
  { '^Assign (.+) At Sequence (%d+) Cue (%d+) Part 0%.(%d+)$', function(ref, s, c, l)
    local part, o = object('Sequence ' .. s .. ' Cue ' .. c .. ' Part 0'), object(ref)
    if not part or not o then return 'Illegal object' end
    l = tonumber(l)
    assert(l <= #part._c + 1)
    part._c[l] = part._c[l] or obj('StandardRecipe', {})
    part._c[l]._p[ref:match('^Group') and 'Selection' or 'Values'] = o
  end },
  { '^Assign (.+) At Layout (%d+)$', function(ref, n)
    local l, o = object('Layout ' .. n), object(ref)
    if not l or not o then return 'Illegal object' end
    l._c[#l._c + 1] = obj('LayoutElement', { Object = o, PosX = '0', PosY = '0', Width = '100', Height = '100', Action = '' })
  end },
  { '^Assign (.+) At Page (%d+)%.(%d+)$', function(ref, p, e)
    local page, o = object('Page ' .. p), object(ref)
    e = tonumber(e)
    if not page or not o or not (e % 100 >= 1 and e % 100 <= 90) then return 'Illegal object' end
    assert(not byNo(page, e), 'an executor would be replaced')
    -- What onPC gives each: a group's key selects it, and nothing has a fader yet.
    page._c[#page._c + 1] = obj('Executor', { no = e, Object = o, KeyPress = ref:find('^Group') and 'SelectFixtures' or 'Go+', Fader = '' })
    -- A group with no master mode is given the show's preference: Positive.
    if ref:find('^Group') and (o._p.Mode or 'None') == 'None' then o._p.Mode = 'Positive' end
  end },
  { '^ChangeDestination "ShowData"%."Patch"$', function()
    if #copy()._c > 0 then return end
    copy()._c = clone(live())._c
    X.dest = copy()
  end },
  { '^ChangeDestination "FixtureTypes"$', function() if X.dest ~= copy() then return 'Failed' end X.dest = kid(copy(), 'FixtureTypes') end },
  { '^ChangeDestination "Stages"%."([^"]+)"%."Fixtures"$', function(s) if X.dest ~= copy() or s ~= X.stage then return 'Failed' end X.dest = kid(kid(copy(), 'Stages')._c[1], 'Fixtures') end },
  { '^ChangeDestination Root$', function()
    if X.stuck then return 'Failed' end
    if #copy()._c > 0 then live()._c = copy()._c copy()._c = {} end
    X.dest = nil
  end },
  { '^Import (%d+) /File "([^"]+)" /Path "([^"]+)"$', function(n, file, path)
    assert(X.dest == kid(copy(), 'FixtureTypes'), 'not at the fixture types')
    if X.brokenFile == file then return 'Failed' end
    local kind = path:match('/(%w+)$') == 'fixturetypes' and 'user' or path:match('/(%w+)$')
    for _, f in ipairs(X.library[kind] or {}) do
      if f == file then
        local t = X.make[X.typeOf[file]]()
        t._p.no = tonumber(n)
        X.dest._c[#X.dest._c + 1] = t
        return
      end
    end
    return 'Failed'
  end },
  { '^SaveShow$', function() X.unsaved = false X.saves[#X.saves + 1] = M.root._p.MANetSocket._p.ShowFile end },
  { '^SaveShow "([^"]+)"$', function(n)
    local rect = { x = 100, y = 200, w = 80, h = 40 }
    X.modal = obj('MessageBox', { name = 'MessageBox' }, {
      obj('Label', { name = 'Title', Text = X.oddQuestion or 'Change show file name?' }),
      obj('Label', { name = 'Text', Text = X.oddQuestion or "Do you intend to change the\n show file name to '" .. n .. "'?" }),
      obj('Button', { Text = 'Cancel', AbsRect = { x = 200, y = 200, w = 80, h = 40 } }),
      obj('Button', { Text = 'OK', AbsRect = rect, press = function() M.root._p.MANetSocket._p.ShowFile = n X.unsaved = false X.saves[#X.saves + 1] = n end }) })
  end },
}

X.fail = {}
function Cmd(s)
  assert(#s < 4000, 'too long for the command line')
  M.ran[#M.ran + 1] = s
  for p, answer in pairs(X.fail) do if s:match(p) then return answer end end
  assert(not X.modal, 'a command while a question is on screen: ' .. s)
  for _, g in ipairs(grammar) do
    local a, b, c, d = s:match(g[1])
    if a then return g[2](a, b, c, d) or 'OK' end
  end
  error('no such command: ' .. s)
end
function CmdIndirect(s) X.queue[#X.queue + 1] = s end
-- A frame of the console: what was put off now runs.
function X.frame(seconds)
  X.clock = X.clock + math.max(seconds or 0, 0.03)
  local q = X.queue
  X.queue = {}
  for _, s in ipairs(q) do Cmd(s) end
  if X.each then X.each() end
end

return X

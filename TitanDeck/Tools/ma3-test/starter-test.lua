-- lua5.4 starter-test.lua, from this folder. Tests the Showfile Starter
-- (Resources/MA3/starter.lua) against starter-mock.lua.
package.path = './?.lua;' .. package.path
local M, X = require 'mock', require 'starter-mock'
local passed, failed = 0, 0
local function check(name, ok, got)
  if ok then passed = passed + 1 else failed = failed + 1 print('FAIL ' .. name .. (got ~= nil and (': ' .. tostring(got)) or '')) end
end
local f = assert(io.open('../../Resources/MA3/starter.lua'))
local source = f:read('a')
f:close()
local build = assert(load(source, '=starter'))()

local function units(first, count, u, a, size, o)
  local out = {}
  for i = 0, count - 1 do
    out[#out + 1] = { id = first + i, at = a and ('%d.%03d'):format(u, a + i * size) or nil, x = (i - (count - 1) / 2) * 1.5, y = o and o.y or 0, z = 5, name = (o and o.name or 'Light') .. ' ' .. (i + 1) }
  end
  return out
end
local function recipe(o)
  local r = {
    name = 'Summer Tour',
    types = {
      { maker = 'Robe', model = 'MegaPointe', mode = 'Mode 1 - Standard 16-bit', channels = 39 },
      { maker = 'Martin', model = 'MAC Aura XB', mode = 'EXT (Extended)', channels = 25 },
      { maker = 'ARRI', model = 'SkyPanel S60-C', mode = 'CCT & RGBW 8 bit', channels = 12 },
    },
    rows = {
      { type = 1, label = 'Spots', units = units(101, 12, 1, 1, 39, { y = 4, name = 'Spot' }) },
      { type = 2, label = 'Wash', units = units(201, 8, 2, 1, 25, { name = 'Wash' }) },
      { type = 3, label = 'Panels', units = units(301, 4, 5, 101, 12, { name = 'Panel' }) },
    },
    universes = { { n = 1, name = 'Truss', link = 'copper', out = 'sacn', to = 1 }, { n = 2, name = '', link = 'copper', out = 'sacn', to = 2 },
      { n = 5, name = 'Floor', link = 'wireless', out = 'artnet', to = 4, box = 'CRMX TX 1' } },
    build = { patch = true, places = true, groups = true, presets = true, phasers = true, bitmaps = true, matricks = true, layout = true, macros = true, pages = true, sequences = true, output = true },
    output = { live = false },
  }
  for k, v in pairs(o or {}) do r[k] = v end
  return r
end

-- Runs it the way the console does: a slice at a time.
local logs, notes, slices
local stoppedAt
local function go(r, stopAfter)
  logs, notes, slices = {}, {}, 0
  stoppedAt = nil
  local stop = false
  local co = coroutine.create(function()
    return build(r, function(s) coroutine.yield(s) end, function(d, of, t) notes[#notes + 1] = { d, of, t } end, function(t) logs[#logs + 1] = t end, function() return stop end)
  end)
  while true do
    local ok, v = coroutine.resume(co)
    if not ok then return false, v end
    if coroutine.status(co) == 'dead' then return true, v end
    slices = slices + 1
    if stopAfter and slices >= stopAfter and not stop then stop = true stoppedAt = #logs end
    assert(X.clock < 4000, 'never finishes')
    X.frame(v)
  end
end
local function said(kind, words)
  for _, l in ipairs(logs) do if l:sub(1, #kind) == kind and l:find(words, 1, true) then return l end end
end
local function problems()
  local out = {}
  for _, l in ipairs(logs) do if l:match('^Problem') then out[#out + 1] = l end end
  return table.concat(out, ' | '), #out
end
local function ran(p) for i, s in ipairs(M.ran) do if s:match(p) then return i, s end end end

------------------------------------------------------------------ the whole thing

X.reset()
local groupsBefore = #X.pool('Groups')
local ok, v = go(recipe())
check('finishes', ok, v)
check('no problems', select(2, problems()) == 0, (problems()))
check('says all done', v == 'All done.', v)
check('saved under the new name before anything else', M.ran[1] == 'SaveShow "Summer Tour"', M.ran[1])
check('saved again at the end', X.saves[1] == 'Summer Tour' and X.saves[#X.saves] == 'Summer Tour' and #X.saves == 2 and not X.unsaved)
check('the template is never saved over', not ran('^SaveShow "Template"'))
check('patch closed', Patch() == ShowData().LivePatch and X.dest == nil)
check('out of Preview', X.env == 'Programmer')
check('the operator\'s programmer is left alone', X.normal.prog.mine == true)
check('24 fixtures and the grouper', #X.fixtures() == 25, #X.fixtures())
check('addresses', X.fixture(112).Patch == '1.430' and X.fixture(208).Patch == '2.176' and X.fixture(304).Patch == '5.137', X.fixture(112).Patch)
check('the type in the show is used, others imported', #ShowData().LivePatch.FixtureTypes:Children() == 4 and not ran('megapointe'))
check('a grandMA3 type and a grandMA2 one', ran('^Import 3 /File "martin@mac_aura_xb.xml" /Path "/ma/ma3"$') and ran('^Import 4 /File "arri@skypanel s60%-c.pxml" /Path "/ma/ma2"$'))
check('mode by size when the name differs', X.fixture(201).ModeDirect.name == 'Extended')
check('places on stage', math.abs(X.fixture(101).PosX + 8.25) < 0.01 and X.fixture(101).PosY == 4 and X.fixture(101).PosZ == 5, X.fixture(101).PosX)
check('fixture names', X.fixture(101).name == 'Spot 1')

local function group(n) return X.named('Groups', n) end
local function members(n) local g = group(n) if not g then return 'none' end local t = {} for _, d in ipairs(g.SelectionData) do t[#t + 1] = d.id end return table.concat(t, ' ') end
check('groups: all, by kind', #group('All 2').SelectionData == 24 and members('Panels') == '301 302 303 304', members('Panels'))
check('groups: odd and even', members('Panels Odd') == '301 303' and members('Panels Even') == '302 304')
check('groups: halves and thirds', members('Panels Left') == '301 302' and members('Panels Right') == '303 304' and members('Panels 1 of 3') == '301 304')
check('groups: wired and wireless', members('Wireless') == '301 302 303 304' and #group('Wired').SelectionData == 20 and group('Copper') == nil)
check('groups: per universe', members('Uni 5 Wireless') == '301 302 303 304' and #group('Uni 1').SelectionData == 12)
check('groups start clear of the template\'s', group('All 2').no == 21, group('All 2').no)
check('the template\'s groups are untouched', group('Old Spots').no == 14 and group('All').no == 1 and groupsBefore == 2)
check('groups run left to right on the grid', group('Wash').SelectionData[3].grid.x == 2)

check('matricks', X.named('MAtricks', 'Mirror Pairs').XWings == '2' and X.named('MAtricks', 'Mirror Pairs').XBlock == '2')
check('dimmer presets are universal', X.named('Preset 1', 'Full').mode == 'Universal')
local red = X.named('Preset 4', 'Red 2')
check('a second Red doesn\'t clash with the template\'s', red ~= nil and red.no > 10)
check('red is red on RGB and CMY lights', red.data.by_fixtures['201'].ColorRGB_R[1].absolute == 100 and red.data.by_fixtures['201'].ColorRGB_G[1].absolute == 0
  and red.data.by_fixtures['101'].ColorRGB_C[1].absolute == 0 and red.data.by_fixtures['101'].ColorRGB_M[1].absolute == 100)
check('colour presets carry their colour', red.Appearance and red.Appearance.BackR == '255' and red.Appearance.BackG == '0')
local k32 = X.named('Preset 4', '3200K')
check('colour temperature only for lights that have it', k32 and k32.data.by_fixtures['301'].CTC[1].absolute == 3200 and k32.data.by_fixtures['101'] == nil)
check('2700K is outside the range, so there is none', X.named('Preset 4', '2700K') == nil)
local fan = X.named('Preset 2', 'Fan Out').data.by_fixtures
check('the fan spreads each kind of light', fan['101'].Pan[1].absolute == -40 and fan['112'].Pan[1].absolute == 40 and fan['201'].Pan[1].absolute == -40 and fan['301'] == nil)
check('zoom in each light\'s own degrees', X.named('Preset 6', 'Zoom Narrow').data.by_fixtures['101'].Zoom[1].absolute == 5 and X.named('Preset 6', 'Zoom Narrow').data.by_fixtures['201'].Zoom[1].absolute == 10)

local wave = X.named('Preset 21', 'Dim Wave').data.by_fixtures
check('a wave: two sine steps spread over the kind', #wave['101'].Dimmer == 2 and wave['101'].Dimmer[1].accel == -100 and wave['102'].Dimmer.phase == 30 and wave['302'].Dimmer.phase == 90, wave['102'].Dimmer.phase)
local chase = X.named('Preset 21', 'Dim Chase').data.by_fixtures
check('a chase: one light in turn', chase['201'].Dimmer[1].width == 100 and chase['201'].Dimmer[2].width == 700 and chase['201'].Dimmer.measure == 8)
local rainbow = X.named('Preset 21', 'Col Rainbow').data.by_fixtures
check('a rainbow on CMY is turned over', #rainbow['101'].ColorRGB_C == 6 and rainbow['101'].ColorRGB_C[1].absolute == 0 and rainbow['101'].ColorRGB_M[1].absolute == 100)
check('a circle moves around where the light is', X.named('Preset 21', 'Pos Circle').data.by_fixtures['101'].Pan[1].relative == 20)
check('odd and even effect', X.named('Preset 21', 'Dim Odd Even').data.by_fixtures['102'].Dimmer.trick == 'XGroup2')

check('bitmaps with their pictures', #X.pool('Bitmaps') == 16 and X.named('Bitmaps', 'Fire'):Children()[1]:Children()[1].Content == X.named('Images', 'TitanDeck Fire'))
local main = X.named('Sequences', 'Main')
check('main sequence', main and #main:Children() == 6 and main:Children()[4]:Children()[1].name == 'Everything White', main and main:Children()[4]:Children()[1].name)
check('its cues are recipes', #main:Children()[4]:Children()[1]:Children() == 6)
local fx = X.named('Sequences', 'FX Pos Circle')
check('effect sequences', fx and #fx:Children()[3]:Children()[1]:Children() == 2 and fx.SpeedMaster == 'Speed2')
local pick = X.named('Macros', 'Wash Blue')
check('colour picker', pick and pick:Children()[1].Command == 'Group ' .. group('Wash').no and pick:Children()[2].Command:match('^At Preset 4%.%d+$') and pick.Appearance.BackB == '255')
check('all effects off', X.named('Macros', 'All FX Off'):Children()[1].Command:match('^Off Sequence %d+ Thru %d+$'))
local rig = X.named('Layouts', 'Rig')
check('rig layout', #rig:Children() == 24 and rig:Children()[1].PosX == '-825' and rig:Children()[1].PosY == '400', rig:Children()[1].PosX)
check('busking layout', #X.named('Layouts', 'Busking'):Children() > 60)
local pg = X.named('Pages', 'Starter')
local function exec(e) for _, x in ipairs(pg:Children()) do if x.no == e then return x end end end
check('executors', exec(201).Object == main and exec(202).Object == group('All 2') and exec(203).Object == group('Spots') and exec(101).KeyPress == 'Toggle')
check('effects past the fifteenth go above the faders', exec(301) ~= nil and exec(116) == nil)
local protocols = M.root.DeviceConfigurations.DMXProtocols
local sacn = protocols.sACN.sACNDataCollect:Children()
check('sACN in one line for universes that run on', #sacn == 1 and sacn[1].Amount == '2' and sacn[1].Enabled == 'No' and protocols.sACN.Out == 'No')
check('Art-Net to its own number', protocols.ArtNet.ArtNetDataCollect:Children()[1]['Art-NetAbsolute'] == '4')
check('says nothing is being sent', said('Note', 'nothing is being sent over the network yet'))
check('wireless universe named', ShowData().LivePatch.DmxUniverses:Children()[5].Name == 'Floor Wireless' and ShowData().LivePatch.DmxUniverses:Children()[2].name == 'DmxUniverse 2')
check('the console is given time', slices > 60, slices)
local last = 0
for _, n in ipairs(notes) do if n[1] then assert(n[1] >= last - 0.001, 'progress goes backwards at ' .. tostring(n[3])) last = n[1] end end
check('progress ends full', notes[#notes][1] == notes[#notes][2])
do -- the pictures are real PNGs
  local p = io.popen('python3 -I -c "import sys,zlib,struct,glob\nfor f in glob.glob(sys.argv[1]+\'/*.png\'):\n d=open(f,\'rb\').read();i=8;b=b\'\'\n while i<len(d):\n  n,=struct.unpack(\'>I\',d[i:i+4]);k=d[i+4:i+8];x=d[i+8:i+8+n];assert zlib.crc32(k+x)==struct.unpack(\'>I\',d[i+8+n:i+12+n])[0]\n  b+=x if k==b\'IDAT\' else b\'\';i+=12+n\n assert len(zlib.decompress(b))==48*(48*3+1)\nprint(\'good\')" ' .. X.dir .. '/media/images 2>&1')
  local said1 = p:read('a')
  p:close()
  check('pictures are sound', said1:match('good'), said1)
end

------------------------------------------------------------------ run again on its own result

local fixturesThen = #X.fixtures()
M.root.MANetSocket.ShowFile = 'Summer Tour'
local ranThen = #M.ran
ok, v = go(recipe({ name = 'Second' }))
check('the same rig twice is refused', not ok and v:find('already uses fixture IDs 101, 102', 1, true) and v:find('Nothing was changed', 1, true), v)
check('and nothing is touched', #M.ran == ranThen and #X.fixtures() == fixturesThen)
ok, v = go(recipe({ name = 'Second', build = { groups = true, bitmaps = true } }))
check('the library again without patching', ok and select(2, problems()) == 0, v .. ' ' .. problems())
check('new numbers and names', X.named('Groups', 'Spots 2') and X.named('Groups', 'Spots').no ~= X.named('Groups', 'Spots 2').no and #X.pool('Images') == 32)

------------------------------------------------------------------ things that stop it before anything changes

local function refused(what, setup, r, words)
  X.reset(type(setup) == 'table' and setup or nil)
  if type(setup) == 'function' then setup() end
  local before = #X.fixtures()
  local ok1, v1 = go(r)
  check(what, not ok1 and tostring(v1):find(words, 1, true) ~= nil, v1)
  check(what .. ' - untouched', #M.ran == 0 and #X.saves == 0 and #X.fixtures() == before)
end
refused('an address in use', { fixtures = { { id = 50, at = '1.020', type = 2 } } }, recipe(), 'already has something patched at 1.001 (fixture 50)')
refused('one of its own on another', nil, recipe({ rows = { { type = 1, label = 'A', units = units(101, 3, 1, 1, 10) } } }), 'lands on 101')
refused('past the end of a universe', nil, recipe({ rows = { { type = 1, label = 'A', units = { { id = 101, at = '1.500' } } } } }), 'past the end of the universe')
refused('the same ID twice', nil, recipe({ rows = { { type = 1, label = 'A', units = { { id = 101, at = '1.001' }, { id = 101, at = '1.101' } } } } }), 'used twice')
refused('a type nobody has', { library = { user = {}, ma2 = {}, ma3 = { 'martin@mac_aura.xml' } } }, recipe(), 'closest: martin@mac_aura.xml')
refused('the open show\'s own name', nil, recipe({ name = 'template' }), 'the same name as the one')
refused('a show name in use', nil, recipe({ name = 'Old Tour' }), 'already a show called Old Tour')
refused('a mode it hasn\'t got', nil, recipe({ types = { { maker = 'Robe', model = 'MegaPointe', mode = 'Mode 9', channels = 50 } }, rows = { { type = 1, label = 'A', units = { { id = 101, at = '1.001' } } } } }), 'It has: Mode 1 - Standard 16-bit (39)')
refused('a question on the screen', function() X.modal = M.obj('MessageBox', {}) end, recipe(), 'question open on the console')
refused('the patch left open', function() Cmd('ChangeDestination "ShowData"."Patch"') M.ran = {} end, recipe(), 'Patch menu is open')

------------------------------------------------------------------ saving

X.reset()
X.oddQuestion = 'Are you sure you want to delete everything?'
X.each = function() if X.modal and X.clock > 5 then X.modal = nil end end
ok, v = go(recipe())
check('never answers a question it doesn\'t know', not ok and v:find('was not saved as Summer Tour', 1, true) and #X.saves == 0 and #X.fixtures() == 1, v)
check('and asks for help with it', said('Note', 'Answer it on its screen'))
X.oddQuestion, X.each = nil, nil
X.reset()
ok, v = go(recipe({ name = '' }))
check('no new name: saves the show it is', ok and X.saves[1] == 'Template' and #X.saves == 2, v)

------------------------------------------------------------------ one thing failing leaves the rest

X.reset()
X.refuseFixture = 205
ok, v = go(recipe())
X.refuseFixture = nil
check('a refused fixture: the patch is still closed', Patch() == ShowData().LivePatch and X.env == 'Programmer')
check('and the fixtures that went in are used', ok and said('Problem', 'refused fixture 205') and #X.named('Groups', 'Wash').SelectionData == 4, v)

X.reset()
X.brokenFile = 'arri@skypanel s60-c.pxml'
ok, v = go(recipe())
X.brokenFile = nil
check('a type that won\'t import leaves the others', ok and said('Problem', 'ARRI SkyPanel S60-C wouldn\'t import') and said('Problem', 'Panels (4 fixtures) not patched') and X.fixture(208) and not X.fixture(301), v .. ' ' .. problems())
check('the summary owns up', v:find('problem', 1, true), v)

X.reset({ library = { ma3 = { 'martin@mac_aura_xb.xml' }, ma2 = {}, user = {} } })
ok, v = go(recipe({ missing = 'skip' }))
check('missing types left out when asked', ok and said('Problem', 'ARRI SkyPanel S60-C isn\'t in this show') and #X.fixtures() == 21, v)

-- the Titan Tube, whose modes are spread over files with nearly the same name
local function tubes(mode, channels, files)
  X.reset({ library = { user = {}, ma3 = {}, ma2 = files or { 'astera led technology@titan tube .pxml', 'astera led technology@titan tube 5.pxml', 'astera led technology@titan tube.pxml' } } })
  return go(recipe({ types = { { maker = 'Astera', model = 'Titan Tube', mode = mode, channels = channels } },
    rows = { { type = 1, label = 'Tubes', units = units(101, 2, 1, 1, channels) } } }))
end
local function tubeMode() local f = X.fixture(101) return f and f.ModeDirect.name end
ok, v = tubes('Mode 94 D CCT GM CRO RGB S', 8)
check('the right file first time', ok and tubeMode() == '94: D CCT GM CRO RGB S - 1 Pixel - Strobe On' and not ran('titan tube .pxml') and select(2, problems()) == 0, v .. ' ' .. problems())
ok, v = tubes('Mode 49 RGB S', 63)
check('a mode in the file with nearly the same name', ok and tubeMode() == '49: RGBRGBS - 16 Pixels - Strobe Single' and select(2, problems()) == 0, v .. ' ' .. problems())
ok, v = tubes('Mode 50 RGB S', 49)
check('a mode in a numbered file', ok and tubeMode() == '50: RGB RGB  S - 16 Pixels - Strobe Single' and select(2, problems()) == 0, v .. ' ' .. problems())
ok, v = tubes('Mode 95 D CCT', 7)
check('another mode of that size is used, and said', ok and tubeMode() == '89: D CCT GM CRO RGB - 1 Pixel - Strobe Off' and said('Problem', 'has no mode "Mode 95'), v .. ' ' .. problems())
ok, v = tubes('Mode 50 RGB S', 49, { 'astera led technology@titan tube 5.pxml' })
check('a numbered one alone may be another fixture', not ok or not X.fixture(101), v)

X.reset({ library = { user = { 'generic@split.gdtf' }, ma2 = {}, ma3 = {} } })
ok, v = go(recipe({ types = { { maker = 'Generic', model = 'Split', mode = 'Two', channels = 20 }, { maker = 'Robe', model = 'MegaPointe', mode = 'Mode 1', channels = 39 } },
  rows = { { type = 1, label = 'Split', units = units(101, 2, 1, 1, 20) }, { type = 2, label = 'Spots', units = units(201, 2, 2, 1, 39) } } }))
check('a mode with two addresses is left for the operator', ok and said('Problem', 'patched by hand') and X.fixture(201) and not X.fixture(101), v)

X.reset()
X.fail['^Store Bitmap'] = 'Object locked'
ok, v = go(recipe())
check('bitmaps failing', ok and said('Problem', 'Object locked') and X.named('Layouts', 'Busking') and X.env == 'Programmer', v)
X.reset({ look = true })
ok, v = go(recipe())
check('Store Look on: no presets, but the rest', ok and said('Problem', 'Store Look is on') and #X.pool('Preset 1') == 0 and #X.pool('Groups') > 10, v)
X.reset()
X.ignores['Content'] = true
ok, v = go(recipe())
check('a bitmap that ignores its picture is noticed', ok and said('Problem', 'didn\'t take the picture'), v)

X.reset()
ok, v = go(recipe(), 40)
check('Stop leaves the patch closed, Preview off and the show saved', not ok and v == 'Stopped.' and Patch() == ShowData().LivePatch and X.env == 'Programmer' and X.saves[#X.saves] == 'Summer Tour' and #X.saves == 2, tostring(v) .. ' ' .. #X.saves)

------------------------------------------------------------------ small rigs, live output

X.reset()
ok, v = go(recipe({ rows = { { type = 1, label = 'Spot', units = units(101, 1, 1, 1, 39) } }, types = { { maker = 'Robe', model = 'MegaPointe', mode = 'Mode 1', channels = 39 } },
  universes = { { n = 1, link = 'copper', out = 'sacn', to = 1 } }, output = { live = true } }))
check('one light', ok and select(2, problems()) == 0, v .. ' ' .. problems())
check('no odd and even of one', X.named('Groups', 'Spot') and not X.named('Groups', 'Spot Odd'))
protocols = M.root.DeviceConfigurations.DMXProtocols
check('output on when asked', protocols.sACN.Out == 'Yes' and protocols.sACN.sACNDataCollect:Children()[1].Enabled == 'Yes' and protocols.ArtNet.Out == 'No')
X.reset()
local e = M.root.DeviceConfigurations.DMXProtocols.sACN.sACNDataCollect:Append()
e:Set('LocalUniverse', '1') e:Set('Amount', '8') e:Set('sACNUniverse', '11') e:Set('Enabled', 'Yes')
ok, v = go(recipe({ build = { patch = true, output = true } }))
check('output the template already has is left alone', ok and said('Problem', 'universe 1-8 already goes out as sACN 11-18') and #M.root.DeviceConfigurations.DMXProtocols.sACN.sACNDataCollect:Children() == 1, v)
X.reset({ stage = 'Main Floor' })
ok, v = go(recipe({ build = { patch = true } }))
check('a stage with its own name', ok and X.fixture(304) ~= nil, v)
X.reset({ fixtures = { { id = 101, at = '1.001', type = 2 }, { id = 102, at = '1.040', type = 2 } } })
ok, v = go(recipe({ build = { groups = true, presets = { dimmer = true } } }))
check('works with what the template has patched', ok and members('Spots') == '101 102' and said('Problem', 'patching is switched off'), v .. ' ' .. problems())

------------------------------------------------------------------ TV & Film

-- Universes 1-6 on the console's own sockets and sACN, 7-10 on sACN, and
-- 11-17 wireless: all 17 are sent, lights on them or not.
local function tv(o)
  local unis = {}
  for n = 1, 17 do
    unis[n] = { n = n, name = '', link = n >= 11 and 'wireless' or 'copper', out = 'sacn', to = n,
      band = n <= 6 and 'Wired DMX + sACN' or n <= 10 and 'Wired sACN' or 'Wireless CRMX', socket = n <= 6 or nil, box = n >= 11 and 'CRMX transmitter' or nil }
  end
  local r = recipe({ name = 'TV Film', universes = unis, rows = {
    { type = 3, label = 'Panels', units = units(101, 6, 1, 1, 12, { name = 'Panel' }) },
    { type = 1, label = 'Spots', units = units(201, 4, 7, 1, 39, { name = 'Spot' }) },
    { type = 2, label = 'Wash', units = units(301, 4, 8, 1, 25, { name = 'Wash' }) },
    { type = 3, label = 'Tubes', units = units(401, 8, 11, 1, 12, { name = 'Tube' }) } } })
  r.build.masters = true
  for k, x in pairs(o or {}) do r[k] = x end
  return r
end
local function sacnLines() return M.root.DeviceConfigurations.DMXProtocols.sACN.sACNDataCollect:Children() end
local function socket(letter) return M.root.DeviceConfigurations.OutputStations:Children()[1]:Children()[1]:Children()[1]['XLR' .. letter] end
local function uniName(n) return ShowData().LivePatch.DmxUniverses:Children()[n].Name or ShowData().LivePatch.DmxUniverses:Children()[n].name end

-- A grandMA3 light: six sockets, on universes 1-6 as it comes.
X.reset()
ok, v = go(tv())
check('tv: finishes', ok and tostring(v):find('All done', 1, true) and select(2, problems()) == 0, tostring(v) .. ' ' .. problems())
local lines = sacnLines()
check('tv: one sACN line for each band', #lines == 3 and lines[1].LocalUniverse == '1' and lines[1].Amount == '6' and lines[2].LocalUniverse == '7' and lines[2].Amount == '4'
  and lines[3].LocalUniverse == '11' and lines[3].Amount == '7' and lines[3].sACNUniverse == '11', #lines)
check('tv: universes with no lights are set up too', said('Done', 'sACN 11-17 from universe 11-17 (Wireless CRMX)'))
check('tv: universes named after their band', uniName(1) == 'Wired DMX + sACN' and uniName(6) == 'Wired DMX + sACN' and uniName(7) == 'Wired sACN' and uniName(17) == 'Wireless CRMX' and uniName(18) == 'DmxUniverse 18', uniName(7))
check('tv: sockets that carry them already are left', socket('A') == '1' and socket('F') == '6' and said('Skipped', 'had universe 1 on A, 2 on B') and not said('Problem', 'socket'))
check('tv: groups by how they\'re reached', #group('Wired').SelectionData == 14 and #group('Wireless').SelectionData == 8)
check('tv: a band that isn\'t all of the wired gets its own group', members('Wired DMX + sACN') == '101 102 103 104 105 106' and #group('Wired sACN').SelectionData == 8, members('Wired DMX + sACN'))
check('tv: a band that is all of the wireless doesn\'t', group('Wireless CRMX') == nil)
pg = X.named('Pages', 'Starter')
local function at(e) local x = exec(e) return x and x.Object end
check('tv: a master for each main group', at(201) == X.named('Sequences', 'Main') and at(202) == group('All 2') and at(203) == group('Panels') and at(204) == group('Spots')
  and at(205) == group('Wash') and at(206) == group('Tubes') and at(207) == group('Wired') and at(208) == group('Wireless') and at(209) == nil)
check('tv: masters are faders that select', exec(207).Fader == 'Master' and exec(207).KeyPress == 'SelectFixtures' and exec(201).KeyPress == 'Go+')
check('tv: says which masters', said('Done', 'a master for All, Panels, Spots, Wash, Tubes, Wired, Wireless'))
check('tv: no group for a band or a universe on the faders', at(209) == nil and at(210) == nil)
-- An executor gives a new group the show's own master mode (Positive, where
-- the highest wins), so each master is told its mode.
check('tv: masters are in Scaling mode', group('All 2').Mode == 'Scaling' and group('Panels').Mode == 'Scaling' and group('Wired').Mode == 'Scaling' and group('Wireless').Mode == 'Scaling', group('All 2').Mode)
check('tv: groups with no fader are left with no master mode', group('Panels Odd').Mode == nil and group('Wired sACN').Mode == nil, group('Panels Odd').Mode)
check('tv: says how the masters add up', said('Done', '(Scaling: a light under two of them takes both)') and not said('Problem', 'master mode'))
check('tv: a macro puts every master back up', X.named('Macros', 'Masters at Full') ~= nil and X.named('Macros', 'Masters at Full'):Children()[1].Command == 'FaderMaster Group Thru At 100')
X.reset({ noModes = { Scaling = true } })
ok, v = go(tv())
check('tv: a console with no Scaling gets Negative masters', ok and group('Wired').Mode == 'Negative' and said('Done', '(Negative: the lowest one over a light wins)') and not said('Problem', 'master mode'), group('Wired').Mode)
X.reset({ noModes = { Scaling = true, Negative = true } })
ok, v = go(tv())
check('tv: masters that take no mode are a problem said out loud', ok and group('Wired').Mode == 'Positive' and said('Problem', 'wouldn\'t take a master mode') and said('Problem', 'All, Panels, Spots, Wash, Tubes, Wired, Wireless'), tostring(v))
X.reset()
ok, v = go(tv())
pg = X.named('Pages', 'Starter')

-- Sockets: one whose universe has nothing on it is used, one with lights on
-- it and an input never. Universe 40 has a light of the template's on it.
X.reset({ sockets = { 1, 2, 30, 40, 'in', 31 }, fixtures = { { id = 901, at = '40.001', type = 2 } } })
ok, v = go(tv())
check('tv: sockets with nothing on them take the next universes', ok and socket('A') == '1' and socket('B') == '2' and socket('C') == '3' and socket('F') == '4', socket('C') .. ' ' .. socket('F'))
check('tv: a socket with lights on its universe is never taken, nor an input', socket('D') == '40' and socket('E') == '3')
check('tv: says which universes have no socket', said('Note', 'no DMX socket here for universe 5, 6') and said('Note', 'D (universe 40) carries a universe with lights on'), said('Note', 'no DMX socket'))
check('tv: says which it set, and what was there', said('Done', 'DMX sockets: universe 3 on C (it had 30, with nothing on it), 4 on F (it had 31'), said('Done', 'DMX sockets'))
-- The rig's own lights count: universe 7 has Spots on it, and isn't wanted on a socket.
-- An onPC can list a dozen stations under its own name: ours is the one with
-- our address. And a socket set to RDM sends its universe like any other.
X.reset({ twins = 3, sockets = { 21, 22, 3, 4, 5, 6 }, rdm = { B = true, C = true } })
ok, v = go(tv())
local twin = M.root.DeviceConfigurations.OutputStations:Children()[1]:Children()[1]:Children()[1]
local own = M.root.DeviceConfigurations.OutputStations:Children()[1]:Children()[4]:Children()[1]
check('tv: our own station is found by its address among others of the same name', ok and twin.XLRA == '90' and twin.XLRB == '91' and own.XLRA == '1' and own.XLRB == '2', tostring(own.XLRA) .. ' ' .. tostring(twin.XLRA))
check('tv: an RDM socket counts as one that sends', said('Done', 'universe 1 on A') and said('Done', '2 on B') and said('Skipped', '3 on C') and not said('Note', 'no DMX socket here'))
-- A fixture whose size the console won't give still has an address, so its
-- universe is in use and its socket stays.
X.reset({ sockets = { 1, 2, 30, 40, 5, 6 }, fixtures = { { id = 901, at = '40.001', type = 2 } } })
X.fixture(901)._p.ModeDirect = X.mode('Odd', 9, nil, {}, '')
ok, v = go(tv())
check('tv: a socket stays with a light whose size can\'t be read', ok and socket('C') == '3' and socket('D') == '40' and said('Note', 'D (universe 40) carries a universe with lights on'), socket('D'))
-- Stop while the output step is reading the patch: nothing after it is changed.
do
  local real, t = os.clock, 0
  os.clock = function() t = t + 0.01 return t end
  local many, late, tried = {}, nil, 0
  for i = 1, 40 do many[i] = { id = 900 + i, at = ('%d.%03d'):format(100 + i, 1), type = 2 } end
  for stopAfter = 1, 400 do
    X.reset({ sockets = { 21, 22, 23, 24, 25, 26 }, fixtures = many })
    local bare = tv({ rows = {}, types = {} })
    bare.output = { live = true }
    go(bare, stopAfter)
    if stoppedAt == nil then break end
    tried = tried + 1
    for i = stoppedAt + 1, #logs do
      if logs[i]:match('^Done: The console') or logs[i]:match('^Done: sACN') then late = late or (stopAfter .. ': ' .. logs[i]) end
    end
  end
  os.clock = real
  check('tv: nothing is changed after Stop, wherever it lands', tried > 20 and late == nil, tostring(late) .. ' after ' .. tried .. ' tries')
end
X.reset()
ok, v = go(tv({ build = (function() local b = tv().build b.groups = { types = false, all = false, oddEven = true, halves = true, thirds = true, universes = true } return b end)() }))
check('tv: Wired and Wireless masters alone still get Masters at Full', ok and group('Wired').Mode == 'Scaling' and X.named('Macros', 'Masters at Full') ~= nil, tostring(v))
-- The template's own line, on and going out: the build mustn't say nothing is.
X.reset()
do
  local own = M.root.DeviceConfigurations.DMXProtocols.sACN
  local l = own.sACNDataCollect:Append()
  l:Set('LocalUniverse', '1') l:Set('Amount', '17') l:Set('sACNUniverse', '1') l:Set('Enabled', 'Yes')
  own:Set('Out', 'Yes')
  ok, v = go(tv({ rows = {}, types = {} }))
  check('tv: a line the show already sends on is said to be sending', ok and said('Note', 'already had are still sending') and not said('Note', 'nothing is being sent') and #own.sACNDataCollect:Children() == 1 and own.Out == 'Yes', tostring(v))
  -- The same line with the protocol off: nothing is going out.
  X.reset()
  own = M.root.DeviceConfigurations.DMXProtocols.sACN
  l = own.sACNDataCollect:Append()
  l:Set('LocalUniverse', '1') l:Set('Amount', '17') l:Set('sACNUniverse', '1') l:Set('Enabled', 'Yes')
  ok, v = go(tv({ rows = {}, types = {} }))
  check('tv: with the protocol off it says nothing is sent', ok and said('Note', 'nothing is being sent over the network yet') and not said('Note', 'still sending'), tostring(v))
end
X.reset({ sockets = { 7, 8, 1 } })
ok, v = go(tv())
check('tv: a socket on one of the rig\'s own universes is kept', ok and socket('A') == '7' and socket('B') == '8' and socket('C') == '1' and said('Note', 'no DMX socket here for universe 2, 3, 4, 5, 6'), socket('A') .. socket('B') .. socket('C'))
X.reset({ stations = false })
ok, v = go(tv())
check('tv: a console that hides its sockets', ok and said('Note', 'wouldn\'t show its own DMX sockets') and #sacnLines() == 3, v)
X.reset({ sockets = { 21, 22, 23, 24, 25, 26 }, stuck = { B = true } })
ok, v = go(tv())
check('tv: a socket that won\'t take it is a problem, not a stop', ok and socket('A') == '1' and socket('B') == '22' and said('Problem', 'DMX socket B wouldn\'t take universe 2') and #sacnLines() == 3, v)

-- No lights yet: the universes alone.
X.reset({ sockets = { 21, 22, 23, 24, 25, 26 } })
ok, v = go(tv({ rows = {}, types = {} }))
check('tv: universes with no lights at all', ok and select(2, problems()) == 0 and #sacnLines() == 3 and socket('F') == '6' and uniName(12) == 'Wireless CRMX', tostring(v) .. ' ' .. problems())
check('tv: says only the universes were done', said('Note', 'only the universes are set up') and #X.pool('Groups') == 2 and X.named('Pages', 'Starter') == nil)
check('tv: still saved under its own name', X.saves[1] == 'TV Film' and X.saves[#X.saves] == 'TV Film' and X.env == 'Programmer')
local last1 = 0
for _, n in ipairs(notes) do check('tv: progress never goes back', n[1] >= last1 and n[1] <= n[2]) last1 = n[1] end
X.reset()
ok, v = go(tv({ rows = {}, types = {}, build = { patch = true, groups = true } }))
check('tv: no lights and no output is nothing to do', not ok and tostring(v):find('nothing to do', 1, true), v)

-- A template's own universe names stay, and a line in one band's way stops only that band.
X.reset({ universeNames = { [7] = 'Dimmers' } })
local line = M.root.DeviceConfigurations.DMXProtocols.sACN.sACNDataCollect:Append()
line:Set('LocalUniverse', '8') line:Set('Amount', '1') line:Set('sACNUniverse', '99') line:Set('Enabled', 'Yes')
ok, v = go(tv())
check('tv: a name the template gave is kept', ok and uniName(7) == 'Dimmers' and uniName(8) == 'Wired sACN', uniName(7))
check('tv: a clash stops one band only', said('Problem', 'universe 8 already goes out as sACN 99') and #sacnLines() == 3 and said('Done', 'sACN 1-6 from universe 1-6') and said('Done', 'sACN 11-17'), problems())

-- Masters: off, and more of them than one page has faders.
X.reset()
local r = tv()
r.build.masters = false
ok, v = go(r)
pg = X.named('Pages', 'Starter')
check('tv: masters switched off', ok and exec(201) ~= nil and exec(202) == nil and exec(101) ~= nil and group('Wired').Mode == nil and X.named('Macros', 'Masters at Full') == nil, v)
X.reset()
r = tv()
r.rows = {}
for i = 1, 16 do r.rows[i] = { type = 3, label = 'Kind ' .. i, units = units(100 * i + 1, 2, i <= 8 and 1 or 11, 1 + (i - 1) % 8 * 24, 12) } end
ok, v = go(r)
pg = X.named('Pages', 'Starter')
local pg2 = X.named('Pages', 'Starter 2')
check('tv: masters run on to a second page', ok and exec(215) ~= nil and exec(215).Object == group('Kind 13') and pg2 ~= nil, tostring(v) .. ' ' .. problems())
local second = {}
for _, x in ipairs(pg2 and pg2:Children() or {}) do second[x.no] = x.Object end
check('tv: the rest are on it from 201', second[201] == group('Kind 14') and second[204] == group('Wired') and second[205] == group('Wireless') and second[206] == nil)
check('tv: says both pages', said('Done', 'on pages ' .. pg.no .. ' and ' .. pg2.no))

-- Built again on what the first build made: the pages still get names of
-- their own, and the pages named are the ones used.
Cmd('Store Page 5 /NoConfirmation')
local before = #X.pool('Pages')
r = tv({ name = 'TV Film again' })
r.rows = {}
for i = 1, 16 do r.rows[i] = { type = 3, label = 'More ' .. i, units = units(5000 + 100 * i + 1, 2, i <= 8 and 2 or 12, 1 + (i - 1) % 8 * 24, 12) } end
ok, v = go(r)
local pg3, pg4 = X.named('Pages', 'Starter 3'), X.named('Pages', 'Starter 4')
check('tv: a second build names its pages on from the first', ok and pg3 ~= nil and pg4 ~= nil and X.named('Pages', 'Starter 2 2') == nil and #X.pool('Pages') == before + 2, tostring(v))
check('tv: and says the pages it used, not the ones between', pg3 ~= nil and pg4 ~= nil and pg3.no == 4 and pg4.no == 6 and said('Done', 'on pages 4 and 6:'), pg3 and pg3.no)

-- Bands by their whole name: two that start the same stay two.
local function banded(names, links)
  local unis = {}
  for n, name in pairs(names) do unis[#unis + 1] = { n = n, name = '', link = (links or {})[n] or (name:lower():find('wireless', 1, true) and 'wireless' or 'copper'), out = 'sacn', to = n, band = name } end
  table.sort(unis, function(a, b) return a.n < b.n end)
  local rows = {}
  for i, u in ipairs(unis) do rows[i] = { type = 3, label = 'Kind ' .. i, units = units(100 * i + 1, 4, u.n, 1, 12) } end
  local made = recipe({ name = 'Bands', universes = unis, rows = rows })
  made.build.masters = true
  return made
end
X.reset()
ok, v = go(banded({ [1] = 'Wired', [11] = 'Wireless CRMX transmitters left', [12] = 'Wireless CRMX transmitters right', [13] = 'Wireless floor' }))
check('bands: long names that start the same get a group each', ok and members('Wireless CRMX transmitte') == '201 202 203 204' and members('Wireless CRMX transmitte 2') == '301 302 303 304'
  and members('Wireless floor') == '401 402 403 404' and #group('Wireless').SelectionData == 12, members('Wireless CRMX transmitte'))
check('bands: one that is all of the wired is the Wired group', #group('Wired').SelectionData == 4 and group('Wired 2') == nil)
X.reset()
ok, v = go(banded({ [1] = 'Wired', [7] = 'Wired sACN' }))
check('bands: a band called Wired that is part of the wired gets its group', ok and members('Wired') == '101 102 103 104' and members('Wired sACN') == '201 202 203 204', members('Wired'))
X.reset()
ok, v = go(banded({ [1] = 'Wired', [11] = 'Wireless', [18] = 'Wireless B' }))
check('bands: one called Wireless that is part of the wireless is told apart', ok and #group('Wireless').SelectionData == 8 and members('Wireless 2') == '201 202 203 204' and members('Wireless B') == '301 302 303 304', members('Wireless 2'))
-- One universe of a wired band switched to wireless: it's still its band's.
X.reset()
ok, v = go(banded({ [1] = 'Wired DMX + sACN', [7] = 'Wired sACN', [8] = 'Wired sACN' }, { [8] = 'wireless' }))
check('bands: as many lights as the wired have is not the same lights', ok and #group('Wired').SelectionData == 8 and members('Wired sACN') == '201 202 203 204 301 302 303 304'
  and members('Wired DMX + sACN') == '101 102 103 104', members('Wired sACN'))

------------------------------------------------------------------ the two ways it runs

local function read(n) local h = assert(io.open('../../Resources/MA3/' .. n)) local t = h:read('a') h:close() return t end
local function lua(v)
  if type(v) ~= 'table' then return type(v) == 'string' and ('%q'):format(v) or tostring(v) end
  local out = {}
  for k, x in pairs(v) do out[#out + 1] = '[' .. lua(k) .. ']=' .. lua(x) end
  return '{' .. table.concat(out, ',') .. '}'
end
local function filled(n, r)
  return (read(n):gsub('@(%u+)@', { STARTER = source, RECIPE = lua(r), SUMMARY = lua('12 Spots') }))
end
do -- over the live link, on the real core.lua
  X.reset()
  local D = { c = {}, op = function() end, say = function() end, drop = function() end }
  assert(load(read('core.lua')))(D)
  local clock = 0
  local function run1(times)
    for _ = 1, times do
      if not D.job.co then return end
      clock = clock + 0.03
      D.beat(clock)
      M.step(0.03)
      X.frame(0.03)
    end
  end
  check('live: starts', assert(load(filled('starter-live.lua', recipe())))(D) == 'started')
  check('live: one at a time', not pcall(load(filled('starter-live.lua', recipe())), D))
  run1(200000)
  check('live: finishes', D.job.finished and D.job.result == 'All done.' and D.job.done == D.job.of, D.job.failed)
  check('live: whole numbers for the app', math.type(D.job.done) == 'integer' and math.type(D.job.of) == 'integer')
  X.reset()
  assert(load(filled('starter-live.lua', recipe())))(D)
  run1(60)
  D.ops.stop()
  run1(2000)
  check('live: Stop tidies up first', D.job.failed == 'Stopped.' and Patch() == ShowData().LivePatch and X.env == 'Programmer', D.job.failed)
  D.start('Another', function(wait) wait(1) wait(1) end)
  D.ops.stop()
  M.step(3)
  check('live: other jobs still stop', D.job.failed == 'Stopped.')
end
do -- as a plugin
  X.reset()
  local boxes, reply = {}, 1
  function MessageBox(t) boxes[#boxes + 1] = t return { success = true, result = reply } end
  local main = assert(load(filled('starter-plugin.lua', recipe())))('TitanDeck', 'Starter', {}, {})
  local function plugin()
    local co = coroutine.create(main)
    while coroutine.status(co) ~= 'dead' do
      local fine, v1 = coroutine.resume(co)
      assert(fine, v1)
      X.frame(v1)
    end
  end
  reply = 0
  plugin()
  check('plugin: Cancel does nothing', #boxes == 1 and #M.ran == 0)
  reply = 1
  plugin()
  check('plugin: asks, then builds', #boxes == 3 and boxes[2].message:find('Summer Tour', 1, true) and boxes[3].message:find('All done.', 1, true) and X.fixture(304) ~= nil, boxes[3] and boxes[3].message)
  plugin()
  check('plugin: a second run says why not', boxes[5].title:find('stopped') and boxes[5].message:find('same name', 1, true), boxes[5].message)
end

-- What the app itself writes: run the Swift tests with STARTER_OUT=folder,
-- then this with the same.
local out = os.getenv('STARTER_OUT')
if out then
  for file in assert(io.popen('ls ' .. out .. '/*-live.lua')):lines() do
    X.reset()
    local D = { c = {}, op = function() end, say = function() end, drop = function() end }
    assert(load(read('core.lua')))(D)
    local h = assert(io.open(file))
    assert(load(h:read('a')))(D)
    h:close()
    -- The job runs in a timer of the console's own, a slice at a time.
    local turns = 0
    while D.job.co and turns < 200000 do turns = turns + 1 M.step(0.03) X.frame(0.03) end
    print(file:match('[^/]+$'), D.job.co and 'NEVER FINISHED' or D.job.result or 'stopped: ' .. tostring(D.job.failed))
    if os.getenv('SHOW') then print('  ' .. table.concat(D.job.log, '\n  ')) end
  end
end

if os.getenv('SHOW') then X.reset() go(recipe()) print(table.concat(logs, '\n')) end
os.execute('rm -rf ' .. X.dir)
print(passed .. ' passed, ' .. failed .. ' failed')
os.exit(failed == 0)

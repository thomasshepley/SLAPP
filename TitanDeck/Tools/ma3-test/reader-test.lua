-- lua5.4 reader-test.lua, from this folder. Tests the Show Reader
-- (Resources/MA3/reader.lua) against starter-mock.lua: the Showfile Starter
-- builds a show on the pretend console, then the reader says what's in it.
package.path = './?.lua;' .. package.path
local M, X = require 'mock', require 'starter-mock'
local passed, failed = 0, 0
local function check(name, ok, got)
  if ok then passed = passed + 1 else failed = failed + 1 print('FAIL ' .. name .. (got ~= nil and (': ' .. tostring(got)) or '')) end
end
local function source(file)
  local f = assert(io.open('../../Resources/MA3/' .. file))
  local s = f:read('a')
  f:close()
  return s
end
local build = assert(load(source('starter.lua'), '=starter'))()
local read = assert(load(source('reader.lua'), '=reader'))()

local function units(first, count, u, a, size, label)
  local out = {}
  for i = 0, count - 1 do
    out[#out + 1] = { id = first + i, at = ('%d.%03d'):format(u, a + i * size), x = i * 1.5, y = 0, z = 5, name = label .. ' ' .. (i + 1) }
  end
  return out
end
local recipe = {
  name = 'Studio',
  types = {
    { maker = 'Robe', model = 'MegaPointe', mode = 'Mode 1 - Standard 16-bit', channels = 39 },
    { maker = 'ARRI', model = 'SkyPanel S60-C', mode = 'CCT & RGBW 8 bit', channels = 12 },
  },
  rows = {
    { type = 1, label = 'Spots', units = units(101, 6, 1, 1, 39, 'Spot') },
    { type = 2, label = 'Panels', units = units(301, 4, 11, 101, 12, 'Panel') },
  },
  bands = { { name = 'Wired', first = 1, last = 6 }, { name = 'Wireless', first = 11, last = 12 } },
  universes = {},
  build = { patch = true, places = true, groups = { types = true, all = true, universes = true }, presets = { dimmer = true, colour = true }, macros = true, pages = true, masters = true,
    sequences = true, layout = true, matricks = true, output = true },
  output = { live = false },
}
for n = 1, 6 do recipe.universes[#recipe.universes + 1] = { n = n, name = 'Wired', band = 'Wired', link = 'copper', out = 'sacn', to = n, socket = true } end
for n = 11, 12 do recipe.universes[#recipe.universes + 1] = { n = n, name = 'Wireless', band = 'Wireless', link = 'wireless', out = 'sacn', to = n, box = 'CRMX' } end

local function run(fn, ...)
  local co = coroutine.create(fn)
  local args = table.pack(...)
  while true do
    local ok, v = coroutine.resume(co, table.unpack(args, 1, args.n))
    args = { n = 0 }
    if not ok then return false, v end
    if coroutine.status(co) == 'dead' then return true, v end
    assert(X.clock < 4000, 'never finishes')
    X.frame(v)
  end
end

X.reset()
local logs = {}
local ok, v = run(function()
  return build(recipe, function(s) coroutine.yield(s) end, function() end, function(t) logs[#logs + 1] = t end, function() return false end)
end)
check('the show to read was built', ok, tostring(v))

-- An Art-Net line of the show's own, to be read with the rest.
do
  local line = M.root.DeviceConfigurations.DMXProtocols.ArtNet.ArtNetDataCollect:Append()
  line:Set('LocalUniverse', '20') line:Set('Amount', '2') line:Set('Art-NetAbsolute', '5') line:Set('Enabled', 'Yes')
end

-- What the mock doesn't count: Used is the fixtures on a universe, of a type
-- and in a mode, as the real console has it. A long name with letters of more
-- than one byte, a long macro and a long sequence, for the cuts.
local long = ('\195\169'):rep(60)
do
  local live = ShowData().LivePatch
  local onUniverse, ofType, inMode = {}, {}, {}
  for _, f in ipairs(live.Stages:Children()[1].Fixtures:Children()) do
    local u = tonumber(tostring(f._p.Patch):match('^(%d+)%.'))
    if u then onUniverse[u] = (onUniverse[u] or 0) + 1 end
    ofType[f._p.FixtureType] = (ofType[f._p.FixtureType] or 0) + 1
    inMode[f._p.ModeDirect] = (inMode[f._p.ModeDirect] or 0) + 1
  end
  for i, u in ipairs(live.DmxUniverses:Children()) do u._p.Used = onUniverse[i] or 0 end
  for _, t in ipairs(live.FixtureTypes:Children()) do
    t._p.Used = ofType[t] or 0
    for _, m in ipairs(t.DMXModes:Children()) do m._p.Used = inMode[m] or 0 end
  end
  local groups = DataPool().Groups:Children()
  groups[#groups]._p.name = 'x' .. long
  local lines = {}
  for i = 1, 70 do lines[i] = M.obj('MacroLine', { name = 'Line ' .. i, Command = i == 1 and ('Lua "' .. ('a'):rep(999) .. long .. '"') or ('Go+ Sequence ' .. i) }) end
  local macros = DataPool().Macros
  macros._c[#macros._c + 1] = M.obj('Macro', { name = 'Long one', no = 900 }, lines)
  local cues = {}
  for i = 1, 300 do cues[i] = M.obj('Cue', { name = 'Scene ' .. i, No = tostring(i) }) end
  local sequences = DataPool().Sequences
  sequences._c[#sequences._c + 1] = M.obj('Sequence', { name = 'Act One', no = 901 }, cues)
end

-- Reading must not run a command, press anything or change a thing.
local commands, queued = 0, #X.queue
local realCmd, realIndirect = Cmd, CmdIndirect
Cmd = function(s) commands = commands + 1 return realCmd(s) end
CmdIndirect = function(s) commands = commands + 1 return realIndirect(s) end
local sets = 0
local mt = getmetatable(M.obj('x'))
local realSet = mt.Set
mt.Set = function(self, k, val) sets = sets + 1 return realSet(self, k, val) end
local notes, pauses = {}, 0
local found, write
ok, found = run(function()
  local t, w = read(function() pauses = pauses + 1 coroutine.yield(0) end, function(d, of, t) notes[#notes + 1] = { d, of, t } end)
  write = w
  return t
end)
Cmd, CmdIndirect, mt.Set = realCmd, realIndirect, realSet
check('reads without failing', ok and type(found) == 'table', tostring(found))
found = type(found) == 'table' and found or {}
check('runs no command', commands == 0 and #X.queue == queued, commands)
check('sets nothing', sets == 0, sets)
check('says how far it is, to the end', #notes > 0 and notes[#notes][1] == notes[#notes][2], #notes)
check('lets the console breathe', pauses >= #notes, pauses)

local function by(list, key, value) for _, x in ipairs(list or {}) do if x[key] == value then return x end end end
check('says which show', found.console and found.console.show == 'Studio', found.console and found.console.show)
check('the template\'s fixture and the ten new ones', #(found.fixtures or {}) == 11, #(found.fixtures or {}))
local spot = by(found.fixtures, 'id', 101)
check('a fixture has its name, type and address', spot and spot.name == 'Spot 1' and tostring(spot.patch) == '1.001' and spot.type ~= nil, spot and tostring(spot.patch) .. ' ' .. tostring(spot.type))
check('the types are listed', found.types and by(found.types.list, 'name', 'MegaPointe') ~= nil, found.types and found.types.count)
local uni = by(found.universes, 'n', 11)
check('a named universe', uni and uni.name == 'Wireless', uni and uni.name)
check('an untouched universe is left out', by(found.universes, 'n', 40) == nil)
-- The template has an All of its own, so the Starter's is All 2.
local all = by(found.groups and found.groups.list, 'name', 'All 2')
check('the All group, its lights and its master mode', all and all.lights == 10 and all.mode == 'Scaling', all and tostring(all.lights) .. ' ' .. tostring(all.mode))
check('the Wireless group', by(found.groups.list, 'name', 'Wireless') ~= nil)
check('presets by pool', #(found.presets or {}) >= 2 and by(found.presets[1].list, 'name', 'Full') ~= nil, #(found.presets or {}))
local full = by(found.macros and found.macros.list, 'name', 'Masters at Full')
check('a macro and its lines', full and full.lines[1] == 'FaderMaster Group Thru At 100', full and full.lines[1])
local main = by(found.sequences and found.sequences.list, 'name', 'Main')
check('a sequence and its cue names', main and main.cues > 0 and #main.list > 0, main and main.cues)
local page = by(found.pages and found.pages.list, 'name', 'Starter')
local master = page and by(page.executors, 'holds', 'All 2')
check('the masters on their page', master and master.kind == 'Group' and master.key == 'SelectFixtures' and master.no == 202, master and master.kind)
check('the sACN lines', #(found.output and found.output.lines or {}) >= 2 and found.output.lines[1].kind == 'sACN', found.output and #found.output.lines)
local art = by(found.output and found.output.lines, 'kind', 'Art-Net')
check('an Art-Net line and where it goes', art and art.from == 20 and art.amount == 2 and tostring(art.to) == '5' and art.on == true and found.output.artnetOn == false, art and tostring(art.to))
check('sACN is not sending', found.output and found.output.sacnOn == false, found.output and tostring(found.output.sacnOn))
local station = found.output and found.output.stations[1]
check('the console\'s DMX sockets', station and #station.sockets >= 2 and station.sockets[1].socket == 'A' and station.sockets[1].universe == 1, station and #station.sockets)
check('a layout', found.layouts and found.layouts.count >= 1)
check('which data pool it read', found.pool == DataPool()._p.name and found.pool ~= nil, tostring(found.pool))
local wired = by(found.universes, 'n', 1)
check('how many fixtures are on a universe', wired and wired.used == 6 and uni.used == 4, wired and wired.used)
local mega = by(found.types and found.types.list, 'name', 'MegaPointe')
check('a type with the mode in use', mega and mega.used == 6 and #mega.modes == 1 and mega.modes[1].used == 6 and mega.modes[1].channels == 39, mega and mega.used)
-- Cut on a whole letter: 80 bytes would end half way through one.
local cutName
for _, g in ipairs(found.groups.list) do if tostring(g.name):sub(1, 1) == 'x' and #g.name > 60 then cutName = g.name end end
check('a long name is cut on a letter', cutName and #cutName == 79 and utf8.len(cutName) == 40, cutName and #cutName)
local longOne = by(found.macros.list, 'name', 'Long one')
check('a long macro says how many lines it has', longOne and longOne.count == 70 and #longOne.lines == 60, longOne and longOne.count)
check('a line that was cut says so, on a letter', longOne and longOne.lines[1]:sub(-4) == ' ...' and utf8.len(longOne.lines[1]) ~= nil and #longOne.lines[1] <= 1004, longOne and #longOne.lines[1])
local act = by(found.sequences.list, 'name', 'Act One')
check('a long sequence says how many cues it has', act and act.cues == 300 and #act.list == 150, act and act.cues)
local pageCount = page and page.count
check('a page says how many executors it has', pageCount and pageCount >= #page.executors, tostring(pageCount))

-- The text, written a bit at a time, is what the link's own writer gives.
local coreD = { c = {}, op = function() end, say = function() end, drop = function() end }
assert(load(source('core.lua'), '=core'))(coreD)
local before, written = pauses, nil
local okWrite, whyWrite = run(function() written = write(coreD.json) end)
check('written in steps, the same text as in one go', okWrite and written == coreD.json(found), tostring(whyWrite))
check('the text is whole letters', utf8.len(written or '\255') ~= nil)
-- A clock that has stopped must not stop the pauses.
do
  local realClock, stuck = os.clock, 0
  os.clock = function() return -0.001 end
  local okStuck = run(function() return read(function() stuck = stuck + 1 coroutine.yield(0) end) end)
  os.clock = realClock
  check('a stopped clock still pauses', okStuck and stuck > 9, stuck)
end

-- A console that gives nothing still gets an answer, not an error.
local keep = { DataPool = DataPool, ShowData = ShowData, Root = Root }
DataPool, ShowData, Root = function() error('no') end, function() error('no') end, function() error('no') end
local okEmpty, empty = run(function() return read() end)
DataPool, ShowData, Root = keep.DataPool, keep.ShowData, keep.Root
check('an unreadable console gives an empty answer', okEmpty and type(empty) == 'table' and #empty.fixtures == 0 and empty.groups.count == 0, tostring(empty))

-- Stop: the pause is where the link's wait() raises, and it gets out.
local okStop, why = run(function() return read(function() error('Stopped.', 0) end) end)
check('Stop gets out at the first pause', not okStop and why == 'Stopped.', tostring(why))

-- The live wrapper, on the real core.lua: a job that keeps the text for the
-- app that asked, and puts back the job that was there.
do
  local late = 0
  local D = { c = {}, op = function() end, say = function() end, drop = function() end, so = { gettime = function() return M.now + late end } }
  assert(load(source('core.lua'), '=core'))(D)
  local function live(id) return (source('reader-live.lua'):gsub('@READER@', function() return source('reader.lua') end):gsub('@ID@', id)) end
  -- looks: the app asking how it's going, which says someone is still waiting.
  local function turn(times, unwatched)
    for _ = 1, times do
      if not (D.job and D.job.co) then return end
      if not unwatched then D.shownAt = D.so.gettime() end
      M.step(0.03) X.frame(0.03)
    end
  end
  -- A build that finished, with its log.
  D.start('Showfile Starter', function(_, _, log) log('Problem: one') return 'All done.' end)
  M.step(0.1)
  local built = D.job
  check('a build to keep', built.finished and #built.log == 1)
  D.shown = 'old'
  check('the live one answers at once', assert(load(live('aaa'), '=reader-live'))(D) == 'started' and D.shown == nil and D.shownFor == 'aaa')
  check('it is the job while it reads', D.job.name == 'Show Reader' and D.job.co)
  check('one at a time', not pcall(assert(load(live('bbb'), '=reader-live')), D) and D.shownFor == 'aaa')
  -- What the app sends when its reading ends, as ShowReader.done writes it.
  local function done(id)
    if D.shownFor ~= id then return '' end
    local j = D.job
    if j and j.name == 'Show Reader' and j.co then j.stop = true end
    D.shown, D.shownFailed, D.shownFor = nil, nil, nil
    return ''
  end
  done('bbb')
  check('the one refused ends nothing', D.shownFor == 'aaa' and D.job.name == 'Show Reader' and not D.job.stop)
  turn(200000)
  check('the job keeps what it read as text', type(D.shown) == 'string' and D.shown:sub(1, 1) == '{' and D.shown:find('"made":"TitanDeck Show Reader 1"', 1, true), tostring(D.shownFailed))
  check('the build is back, with its log', D.job == built and #D.job.log == 1 and D.job.result == 'All done.')
  -- Stopped and forgotten by the app that asked: nothing is kept.
  assert(load(live('ccc'), '=reader-live'))(D)
  turn(2)
  local reader = D.job
  done('ccc')
  check('ending it stops it', reader.stop == true and D.shownFor == nil)
  turn(200000)
  check('a stopped read keeps nothing', D.shown == nil and D.shownFailed == nil and reader.failed == nil and D.job == built, tostring(D.shown and #D.shown))
  -- Stopped by someone else (the console's own Stop): the app is told why.
  assert(load(live('ddd'), '=reader-live'))(D)
  turn(2)
  D.ops.stop()
  turn(200000)
  check('a read stopped from elsewhere says so', D.shown == nil and D.shownFailed == 'Stopped.' and D.job == built, tostring(D.shownFailed))
  -- The app went away (asleep, closed, off the network): nobody will end
  -- it, so it ends itself, keeps nothing and the build's job is back.
  assert(load(live('fff'), '=reader-live'))(D)
  turn(2)
  local left = D.job
  late = 9
  turn(200000, true)
  check('a read nobody is waiting for ends itself', left.name == 'Show Reader' and not left.co and D.shown == nil and D.shownFor == nil and D.job == built, tostring(D.shownFor))
  late = 0
  assert(load(live('ggg'), '=reader-live'))(D)
  turn(200000)
  check('and the next one reads', type(D.shown) == 'string' and D.shownFor == 'ggg')
  check('an older console is told to reconnect', not pcall(assert(load(live('eee'), '=reader-live')), {}))
end

print(passed .. ' passed, ' .. failed .. ' failed')
os.exit(failed == 0 and 0 or 1)

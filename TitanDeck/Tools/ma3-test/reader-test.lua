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
local found
ok, found = run(function()
  return read(function() pauses = pauses + 1 coroutine.yield(0) end, function(d, of, t) notes[#notes + 1] = { d, of, t } end)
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

-- A console that gives nothing still gets an answer, not an error.
local keep = { DataPool = DataPool, ShowData = ShowData, Root = Root }
DataPool, ShowData, Root = function() error('no') end, function() error('no') end, function() error('no') end
local okEmpty, empty = run(function() return read() end)
DataPool, ShowData, Root = keep.DataPool, keep.ShowData, keep.Root
check('an unreadable console gives an empty answer', okEmpty and type(empty) == 'table' and #empty.fixtures == 0 and empty.groups.count == 0, tostring(empty))

-- Stop: the pause is where the link's wait() raises, and it gets out.
local okStop, why = run(function() return read(function() error('Stopped.', 0) end) end)
check('Stop gets out at the first pause', not okStop and why == 'Stopped.', tostring(why))

-- The live wrapper: starts a job, keeps the text, answers at once.
local started, job
local D = { start = function(name, fn) started = name job = fn end, json = function(t) return 'json of ' .. tostring(t.objects) end, shown = 'old' }
local live = source('reader-live.lua'):gsub('@READER@', function() return source('reader.lua') end)
local answer = assert(load(live, '=reader-live'))(D)
check('the live one answers at once and forgets the last read', answer == 'started' and started == 'Show Reader' and D.shown == nil, tostring(answer))
local okJob, result = run(function() return job(function() coroutine.yield(0) end, function() end) end)
check('the job keeps what it read as text', okJob and tostring(D.shown):match('^json of %d+$') and tostring(result):match('^Read %d+ things%.$'), tostring(result))
check('an older console is told to reconnect', not pcall(assert(load(live, '=reader-live')), {}))

print(passed .. ' passed, ' .. failed .. ' failed')
os.exit(failed == 0 and 0 or 1)

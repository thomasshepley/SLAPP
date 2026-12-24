-- TitanDeck's MA3 Showfile Starter: takes the show that's open on the console
-- (your own template) and adds the fixtures, groups, presets, effects and the
-- rest that a recipe asks for, under a new show name. The app writes the
-- recipe (StarterLua.swift). It runs either as a long job over the live link
-- (D.start in core.lua) or as an ordinary plugin from a USB stick.
--
-- It never overwrites: everything goes in free pool numbers, and fixture IDs
-- and DMX addresses are checked before anything is touched. Every part reads
-- back what it made. One part failing is written in the log and the rest
-- carry on. All programming is done in Preview, so nothing reaches the rig
-- and what's in the programmer is left alone.
--
-- Returns build(recipe, wait, note, log, stopped):
--   wait(seconds) gives the console time, note(done, of, text) says how far,
--   log(text) adds a line, stopped() is true when someone pressed Stop.
-- No whole-line block strings in here: the app strips lines starting with --.

local function build(R, wait, note, log, stopped)

local B = R.build or {}
local S = { made = 0, skipped = 0, problems = 0, n = {} }
local function done(t) S.made = S.made + 1 log('Done: ' .. t) end
local function skip(t) S.skipped = S.skipped + 1 log('Skipped: ' .. t) end
local function bad(t) S.problems = S.problems + 1 log('Problem: ' .. t) end
local function halt(t) error(t, 0) end

------------------------------------------------------------------ helpers

local function try(f, ...)
  local ok, v = pcall(f, ...)
  if ok then return v end
end
local function field(h, k)
  if h == nil then return nil end
  return try(function() return h[k] end)
end
-- A property as the console's own editors show it. Get can return no value at
-- all, hence the brackets.
local function shown(h, k)
  if h == nil then return nil end
  local v = try(function() return (h:Get(k, Enums.Roles.Display)) end)
  if v == nil then v = field(h, k) end
  if v ~= nil then return tostring(v) end
end
local function children(h)
  if h == nil then return {} end
  return try(function() return h:Children() end) or {}
end
local function class(h)
  local c = h ~= nil and try(function() return h:GetClass() end)
  return c and tostring(c) or ''
end
local function number(h) return tonumber(field(h, 'no')) or tonumber(field(h, 'No')) end
local function name(h) return tostring(field(h, 'name') or '') end
local function addr(h) return h ~= nil and try(function() return h:Addr() end) or nil end
local function same(a, b) return a ~= nil and b ~= nil and (a == b or (addr(a) ~= nil and addr(a) == addr(b))) end
local function find(s) return (try(ObjectList, s) or {})[1] end
local function put(h, k, v) return pcall(function() h:Set(k, v) end) end
local function numeric(h, k) return tonumber((shown(h, k) or ''):match('^%s*(%-?[%d.]+)')) end

-- The console draws its screens on the same thread, so no slice of work is
-- allowed to go on for long.
local sliceStart = os.clock()
local function rest(s)
  if stopped and stopped() then halt('Stopped.') end
  wait(s or 0)
  if stopped and stopped() then halt('Stopped.') end
  sliceStart = os.clock()
end
local function tick() if os.clock() - sliceStart > 0.006 then rest(0) end end
local function untilTrue(f, seconds)
  local left = seconds
  while true do
    local v = f()
    if v then return v end
    if left <= 0 then return nil end
    rest(0.1)
    left = left - 0.1
  end
end

local function run(c)
  tick()
  local r = Cmd(c)
  if r ~= nil and r ~= 'OK' and r ~= 'Ok' then halt('the console answered "' .. tostring(r) .. '" to: ' .. c) end
end

-- The console strips these from names, so they never go in.
local function clean(s, most)
  s = tostring(s or ''):gsub('[%c\\"$&*?,.;^{}|~]', ' '):gsub('%s+', ' '):gsub('^ ', ''):gsub(' $', '')
  return s:sub(1, most or 60)
end
local function loose(s) return (tostring(s or ''):lower():gsub('[^%w]', '')) end

local function plural(n, one, many) return n .. ' ' .. (n == 1 and one or many or (one .. 's')) end
local function list(t, most)
  most = most or 8
  if #t <= most then return table.concat(t, ', ') end
  return table.concat(t, ', ', 1, most) .. ' and ' .. (#t - most) .. ' more'
end
local function spanText(first, last) return first == last and tostring(first) or (first .. '-' .. last) end

------------------------------------------------------------------ pools

local pools = {
  Group = function(p) return p.Groups end,
  MAtricks = function(p) return p.MAtricks end,
  Macro = function(p) return p.Macros end,
  Sequence = function(p) return p.Sequences end,
  Layout = function(p) return p.Layouts end,
  Page = function(p) return p.Pages end,
  Appearance = function() return ShowData().Appearances end,
  Bitmap = function(p) return p.GeneratorTypes.Bitmaps end,
  Image = function() return ShowData().MediaPools.Images end,
}
local function pool(kind)
  local n = kind:match('^Preset (%d+)$')
  local p
  if n then
    local all = field(DataPool(), 'PresetPools')
    p = all ~= nil and (try(function() return (all:Ptr(tonumber(n))) end) or children(all)[tonumber(n)]) or nil
  elseif pools[kind] then p = try(pools[kind], DataPool()) end
  if p == nil then halt('this console has no ' .. kind .. ' pool') end
  return p
end
local function inPool(kind, n)
  for _, o in ipairs(children(pool(kind))) do if number(o) == n then return o end end
end

-- What's taken in each pool, read once and kept up to date as things go in.
local books = {}
local function book(kind)
  local b = books[kind]
  if not b then
    b = { used = {}, names = {} }
    for _, o in ipairs(children(pool(kind))) do
      local n = number(o)
      if n then b.used[n] = true end
      b.names[name(o):lower()] = true
      tick()
    end
    books[kind] = b
  end
  return b
end
-- The first run of `count` free numbers, starting on a tidy 1, 11, 21...
-- unless every number will do.
local function space(kind, count, from, any)
  local tidy = any and 1 or 10
  local b = book(kind)
  local n = from or 1
  while n + count - 1 <= 9999 do
    local clash
    for i = n + count - 1, n, -1 do if b.used[i] then clash = i break end end
    if not clash then return n end
    n = n + tidy * math.max(1, math.ceil((clash + 1 - n) / tidy))
  end
  halt('there is no room for ' .. count .. ' more in the ' .. kind .. ' pool')
end
local prefix = clean(R.prefix or '', 12)
local function title(kind, s)
  local b = book(kind)
  local base = clean((prefix ~= '' and prefix .. ' ' or '') .. s, 40)
  local t, i = base, 2
  while b.names[t:lower()] do t = base .. ' ' .. i i = i + 1 end
  return t
end
-- Records a new object once it's been seen in the pool, and names it.
local function keep(kind, n, s)
  local o = inPool(kind, n)
  if o == nil then halt(kind .. ' ' .. n .. ' was not made') end
  local b = book(kind)
  b.used[n] = true
  if s then
    local t = title(kind, s)
    put(o, 'Name', t)
    b.names[t:lower()] = true
  end
  return o
end
local function taken(kind, n)
  if inPool(kind, n) ~= nil then halt(kind .. ' ' .. n .. ' was filled by someone else meanwhile, so it was left alone') end
end
local function store(kind, n, s, how)
  taken(kind, n)
  run('Store ' .. kind .. ' ' .. n .. (how or '') .. ' /NoConfirmation')
  return keep(kind, n, s)
end

------------------------------------------------------------------ parts of the job

-- Told in hundredths of a part, in whole numbers, and never backwards.
local parts, partNo, far = 0, 0, 0
local function progress(at, text)
  far = math.max(far, math.floor(at * 100))
  note(far, parts * 100, text)
end
local function part(what, fn)
  progress(partNo, what)
  rest(0)
  local ok, v = pcall(fn)
  partNo = partNo + 1
  if not ok then
    if v == 'Stopped.' then error(v, 0) end
    bad(what .. ': ' .. tostring(v))
  end
  return ok
end
local function within(done0, of, text)
  if of > 0 then progress(partNo + done0 / of, text) end
end

------------------------------------------------------------------ the console's patch

local function live() return ShowData().LivePatch end
local function destination()
  return try(function() return tostring((CmdObj():Get('Destination', Enums.Roles.Display))) end)
end
local function copyOpen()
  return try(function()
    local sd = ShowData()
    return Patch():Addr() == sd.Patch:Addr() and sd.Patch:Count() > 0
  end) == true
end
local function modal() return try(function() return (GetTopModal()) end) end

local function absolute(text)
  local u, a = tostring(text or ''):match('^%s*(%d+)%.(%d+)%s*$')
  u, a = tonumber(u), tonumber(a)
  if u and a and u >= 1 and u <= 1024 and a >= 1 and a <= 512 then return (u - 1) * 512 + a - 1 end
end
local function address(n) return ('%d.%03d'):format(n // 512 + 1, n % 512 + 1) end

-- A mode's channels, and how many separate DMX addresses (breaks) it takes.
local function footprint(mode)
  local breaks, total = {}, tonumber(tostring(try(function() return (mode:Get('TotalFootprint')) end)))
  local text, nums = shown(mode, 'DMXFootprint') or '', {}
  for n in text:gmatch('%-?%d+') do nums[#nums + 1] = tonumber(n) end
  for b = 1, #nums // 2 do
    local first, last = nums[2 * b - 1], nums[2 * b]
    if first >= 0 and last >= first then breaks[b] = last - first + 1 end
  end
  if next(breaks) == nil and total and total > 0 then breaks[1] = total end
  local count = 0
  for _ in pairs(breaks) do count = count + 1 end
  return total or breaks[1] or 0, count, breaks
end

-- Every fixture in the patch with a number, and every address in use.
local function readPatch(p)
  local ids, spans, unknown, starts = {}, {}, {}, {}
  local function walk(holder)
    for _, f in ipairs(children(holder)) do
      if class(f) == 'Fixture' then
        local id = tonumber(field(f, 'FID'))
        if id then ids[id] = f end
        local breaks
        for b = 1, 8 do
          local text = shown(f, 'Break' .. b) or ''
          if b == 1 and text == '' then text = shown(f, 'Patch') or '' end
          local at = absolute(text)
          if at then
            -- Kept whether or not its size can be read: its universe is in use.
            starts[#starts + 1] = at
            if not breaks then local _, _, x = footprint(field(f, 'ModeDirect')) breaks = x end
            if breaks[b] then spans[#spans + 1] = { first = at, last = at + breaks[b] - 1, id = id or name(f) }
            else unknown[#unknown + 1] = tostring(id or name(f)) end
          end
        end
        tick()
        walk(f)
      end
    end
  end
  for _, s in ipairs(children(field(p, 'Stages'))) do walk(field(s, 'Fixtures')) end
  return { ids = ids, spans = spans, unknown = unknown, starts = starts }
end

local function clashAt(spans, first, last)
  for _, s in ipairs(spans) do if first <= s.last and s.first <= last then return s end end
end

------------------------------------------------------------------ finding fixture types

-- The maker's own number for a mode: 'Mode 94 D CCT', '94: D CCT'.
local function modeNumber(text)
  text = tostring(text or ''):lower()
  return tonumber(text:match('^%s*mode%s*(%d+)') or text:match('^%s*(%d+)%s*:') or text:match('^%s*(%d+)%s*%-') or text:match('^%s*(%d+)%s*$'))
end
-- The best mode: the name first, then one of the right size, by number and
-- then by what the names share. Last comes what's doubtful about it, if it's
-- the right size but has another number.
local function pickMode(ft, want, channels)
  local all, sized = children(field(ft, 'DMXModes')), {}
  local w, no = loose(want), modeNumber(want)
  for _, m in ipairs(all) do if w ~= '' and loose(name(m)) == w then return m end end
  for _, m in ipairs(all) do if footprint(m) == channels then sized[#sized + 1] = m end end
  if no then
    local same = {}
    for _, m in ipairs(sized) do if modeNumber(name(m)) == no then same[#same + 1] = m end end
    if #same > 0 then sized = same end
  end
  if #sized > 0 then
    local best, score = sized[1], -1
    for _, m in ipairs(sized) do
      local s, n = 0, name(m):lower()
      for word in tostring(want):lower():gmatch('%w+') do if n:find(word, 1, true) then s = s + #word end end
      if s > score then best, score = m, s end
    end
    local got = modeNumber(name(best))
    if no and got and got ~= no then
      return best, nil, 'has no mode "' .. tostring(want) .. '", so its mode "' .. name(best) .. '" was used, which is also ' .. channels .. ' channels. Check that\'s what the fixtures are set to'
    end
    return best
  end
  local names = {}
  for _, m in ipairs(all) do names[#names + 1] = name(m) .. ' (' .. (footprint(m)) .. ')' end
  return nil, 'has no mode "' .. tostring(want) .. '" and none with ' .. channels .. ' channels. It has: ' .. (names[1] and list(names, 10) or 'none')
end

local function typeNames(t)
  local out = {}
  for _, n in ipairs(t.names or {}) do out[loose(n)] = true end
  out[loose(t.model)] = true
  out[loose((t.maker or '') .. (t.model or ''))] = true
  out[''] = nil
  return out
end
local function inShow(t)
  local want, maker, second = typeNames(t), loose(t.maker), nil
  for _, ft in ipairs(children(field(live(), 'FixtureTypes'))) do
    local n, m = loose(name(ft)), loose(shown(ft, 'Manufacturer'))
    if want[n] or want[m .. n] then
      if maker == '' or m == '' or m == maker or m:find(maker, 1, true) or maker:find(m, 1, true) then return ft end
      second = second or ft
    end
    tick()
  end
  -- Same model, a maker spelt another way.
  return second
end

-- The console's fixture libraries, listed once: maker@model[@revision].ext.
local shelves = {
  { kind = 'user', path = 'UserFixtures', masks = { '*.gdtf', '*.xml' }, said = 'your imported fixtures' },
  { kind = 'ma3', path = 'GrandMA3Library', masks = { '*.xml' }, said = 'the grandMA3 library' },
  { kind = 'ma2', path = 'GrandMA2Library', masks = { '*.pxml', '*.xml' }, said = 'the grandMA2 library' },
}
local function shelf(s)
  if s.files then return s.files end
  s.files = {}
  s.folder = try(function() return GetPath(Enums.PathType[s.path]) end)
  if s.folder and s.folder ~= '' then
    for _, mask in ipairs(s.masks) do
      for _, f in ipairs(try(DirList, s.folder, mask) or {}) do
        local file = tostring(field(f, 'name') or '')
        local maker, model = file:match('^([^@]+)@([^@]+)')
        if maker then
          model = model:gsub('%.%w+$', '')
          s.files[#s.files + 1] = { file = file, maker = loose(maker), model = loose(model), time = tonumber(field(f, 'time')) or 0 }
        elseif file ~= '' then
          s.files[#s.files + 1] = { file = file, maker = '', model = loose((file:gsub('%.%w+$', ''))), time = tonumber(field(f, 'time')) or 0 }
        end
        tick()
      end
    end
  end
  return s.files
end
-- Every file it could be, the likeliest first. The grandMA2 library splits one
-- fixture's modes over several: 'titan tube', 'titan tube ' and 'titan tube 5'.
local function inLibrary(t)
  local want, maker = typeNames(t), loose(t.maker)
  if t.file and t.file ~= '' then
    for _, s in ipairs(shelves) do
      for _, f in ipairs(shelf(s)) do if f.file:lower() == t.file:lower() then return { { shelf = s, file = f.file } } end end
    end
  end
  local out, more = {}, {}
  local function spelt(f) return (f.file:lower():match('^[^@]+@([^@]+)') or f.file:lower()):gsub('%.%w+$', '') == tostring(t.model or ''):lower() end
  for _, s in ipairs(shelves) do
    if not t.from or t.from == 'any' or t.from == s.kind then
      local here = {}
      for _, f in ipairs(shelf(s)) do
        local right = f.maker == maker or f.maker == '' or maker == '' or f.maker:find(maker, 1, true) or maker:find(f.maker, 1, true)
        if right and (want[f.model] or want[f.maker .. f.model]) then here[#here + 1] = f
        elseif right and f.maker ~= '' and maker ~= '' and f.model:match('%d$') and want[f.model:sub(1, -2)] then
          more[#more + 1] = { shelf = s, file = f.file, part = true }
        end
        tick()
      end
      table.sort(here, function(a, b)
        local x, y = spelt(a), spelt(b)
        if x ~= y then return x end
        if a.time ~= b.time then return a.time > b.time end
        return a.file < b.file
      end)
      for _, f in ipairs(here) do out[#out + 1] = { shelf = s, file = f.file } end
    end
  end
  -- The numbered ones may be another fixture altogether, so they only count
  -- next to one that isn't, and when the mode has the right number.
  if out[1] and modeNumber(t.mode) then for _, f in ipairs(more) do out[#out + 1] = f end end
  return out
end
-- Something close, to put in the message when a type can't be found.
local function near(t)
  local out, model = {}, loose(t.model)
  for _, s in ipairs(shelves) do
    for _, f in ipairs(shelf(s)) do
      if #out < 4 and #model >= 3 and (f.model:find(model, 1, true) or (#f.model >= 4 and model:find(f.model, 1, true))) then out[#out + 1] = f.file end
    end
  end
  return out
end

------------------------------------------------------------------ 1. checks: nothing is changed

local rows, types = R.rows or {}, R.types or {}
for i, t in ipairs(types) do t.title = clean(((t.maker or '') .. ' ' .. (t.model or '')), 60) t.no = i end
for _, r in ipairs(rows) do r.t = types[r.type] r.label = clean(r.label ~= '' and r.label or (r.t and r.t.model) or 'Fixtures', 24) r.ok = true end

local home = tostring(try(function() return Root().MANetSocket:Get('ShowFile') end) or '')
local newName = R.name and clean(R.name, 31) or ''

local function checks()
  if copyOpen() then halt('The Patch menu is open on the console. Close it first, then try again.') end
  local at = destination()
  if at and at ~= 'Root' then halt('The console\'s command line is inside ' .. at .. '. Type ChangeDestination Root on it, then try again.') end
  if modal() ~= nil then halt('There is a question open on the console\'s screen. Answer it, then try again.') end
  if newName ~= '' then
    if newName:lower() == home:lower() then halt('The new show has the same name as the one that\'s open (' .. home .. '). Give it a new name, so your template stays as it is.') end
    for _, f in ipairs(try(function() return DirList(GetPath(Enums.PathType.Showfiles), '*.show') end) or {}) do
      if tostring(field(f, 'name') or ''):lower():gsub('%.show$', '') == newName:lower() then
        halt('There is already a show called ' .. newName .. ' on the console. Choose another name.')
      end
    end
  end

  -- The rig against itself.
  local seen, own, wrong = {}, {}, {}
  for _, r in ipairs(rows) do
    if not r.t then halt('The list has a row with no fixture type.') end
    for _, u in ipairs(r.units or {}) do
      if seen[u.id] then wrong[#wrong + 1] = 'fixture ID ' .. u.id .. ' is used twice' end
      seen[u.id] = true
      if u.at then
        local first = absolute(u.at)
        if not first then wrong[#wrong + 1] = u.id .. ' has no such address as ' .. tostring(u.at)
        else
          local last = first + (r.t.channels or 1) - 1
          if first // 512 ~= last // 512 then wrong[#wrong + 1] = u.id .. ' at ' .. u.at .. ' runs past the end of the universe' end
          local c = clashAt(own, first, last)
          if c then wrong[#wrong + 1] = u.id .. ' at ' .. u.at .. ' lands on ' .. c.id end
          own[#own + 1] = { first = first, last = last, id = u.id }
        end
      end
      tick()
    end
  end
  if #wrong > 0 then halt('The list doesn\'t work yet: ' .. list(wrong, 5) .. '. Nothing was changed.') end

  -- The rig against the show.
  local now = readPatch(live())
  S.before = now
  if B.patch then
    local ids, spots = {}, {}
    for _, r in ipairs(rows) do
      for _, u in ipairs(r.units or {}) do
        if now.ids[u.id] then ids[#ids + 1] = tostring(u.id) end
        if u.at then
          local first = absolute(u.at)
          local c = clashAt(now.spans, first, first + (r.t.channels or 1) - 1)
          if c then spots[#spots + 1] = u.at .. ' (fixture ' .. tostring(c.id) .. ')' end
        end
      end
      tick()
    end
    if #ids > 0 then halt('This show already uses fixture ' .. (#ids == 1 and 'ID ' or 'IDs ') .. list(ids) .. '. Start your fixtures at other numbers. Nothing was changed.') end
    if #spots > 0 then halt('This show already has something patched at ' .. list(spots, 5) .. '. Move your fixtures to free addresses. Nothing was changed.') end
    if #now.unknown > 0 then log('Note: the console wouldn\'t say which channels ' .. list(now.unknown, 5) .. ' use, so those couldn\'t be checked for clashes.') end

    -- The types, before anything is touched.
    local missing = {}
    for _, t in ipairs(types) do
      local ft = inShow(t)
      if ft ~= nil then
        local m, why = pickMode(ft, t.mode, t.channels)
        if m == nil then missing[#missing + 1] = t.title .. ' ' .. why
        else
          t.ft, t.found = ft, 'already in this show'
          log('Note: ' .. t.title .. ' is already in this show, using its mode "' .. name(m) .. '".')
        end
      else
        local files = inLibrary(t)
        if files[1] then t.files, t.found = files, files[1].shelf.said
        else
          local like = near(t)
          missing[#missing + 1] = t.title .. ' isn\'t in this show or the console\'s libraries' .. (#like > 0 and ' (closest: ' .. list(like) .. ')' or '')
        end
      end
      tick()
    end
    if #missing > 0 then
      if R.missing == 'skip' and #missing < #types then
        for _, m in ipairs(missing) do bad(m .. '. Its fixtures were left out.') end
        for _, r in ipairs(rows) do if not r.t.found then r.ok = false end end
      else
        halt('Can\'t start: ' .. list(missing, 5) .. '. Import the GDTF from gdtf-share.com on the console (Menu, Patch, Insert New Fixture), or change the type in the app. Nothing was changed.')
      end
    end
  else
    -- Already patched: work with the fixtures the template has.
    local gone = {}
    for _, r in ipairs(rows) do
      local there = {}
      for _, u in ipairs(r.units or {}) do
        if now.ids[u.id] then there[#there + 1] = u else gone[#gone + 1] = tostring(u.id) end
      end
      r.units = there
      r.ok = #there > 0
    end
    if #gone > 0 then bad('Fixtures ' .. list(gone) .. ' aren\'t in this show, and patching is switched off, so they were left out.') end
  end

  local preview = shown(field(CurrentProfile(), 'Environments'), 'ActiveEnvironment') or ''
  if preview:lower():find('preview', 1, true) then halt('The console is in Preview. Turn Preview off, then try again.') end
end

------------------------------------------------------------------ saving

-- Saving under a new name asks a question on the console's screen, and that
-- is the only one this ever answers: it has to be about our name, word for
-- word. Anything else is left for the person at the console.
local function dialogParts(m)
  local texts, ok = {}, nil
  local function walk(h, depth)
    if depth > 9 then return end
    for _, c in ipairs(try(function() return h:UIChildren() end) or {}) do
      local t = field(c, 'Text')
      if t ~= nil and t ~= '' then
        if class(c) == 'Button' then
          if tostring(t):upper() == 'OK' and try(function() return c:IsVisible() end) ~= false then ok = c end
        else texts[#texts + 1] = tostring(t) end
      end
      walk(c, depth + 1)
    end
  end
  walk(m, 0)
  return (table.concat(texts, ' '):gsub('%s+', ' ')), ok
end
local function answer(m)
  local text, ok = dialogParts(m)
  if not ok or not text:find('to \'' .. newName .. '\'', 1, true) or text:lower():find('overwrite', 1, true) then return false end
  local r = try(function() return (ok:Get('AbsRect')) end)
  local d = try(function() return m:GetDisplayIndex() end)
  if not r or not d then return false end
  local x, y = math.floor(r.x + r.w / 2), math.floor(r.y + r.h / 2)
  return pcall(function()
    Mouse(d, 'move', x, y)
    local fine = pcall(Mouse, d, 'press', 'Left')
    Mouse(d, 'release', 'Left')
    if not fine then error('no press', 0) end
  end)
end
local function showName() return tostring(try(function() return Root().MANetSocket:Get('ShowFile') end) or '') end

local function saveAs()
  CmdIndirect('SaveShow "' .. newName .. '"')
  local pressed, asked, left = false, false, 60
  while left > 0 do
    rest(0.2)
    left = left - 0.2
    if showName():lower() == newName:lower() and modal() == nil then
      S.saved = true
      done('Saved as ' .. newName .. '. ' .. (home ~= '' and home or 'Your template') .. ' stays as it was.')
      return
    end
    local m = modal()
    if m ~= nil and not pressed then
      pressed = answer(m)
      if not pressed and not asked then
        asked = true
        note(nil, nil, 'Answer the question on the console\'s screen')
        log('Note: the console is asking about the new show name. Answer it on its screen.')
      end
    end
  end
  halt('The show was not saved as ' .. newName .. ', so nothing was added to it. Save it under a new name on the console yourself, then run this again with the name left empty.')
end
local function save()
  CmdIndirect('SaveShow')
  -- Give it a moment to start: straight after the command it hasn't.
  rest(0.5)
  local ok = untilTrue(function() return modal() == nil and try(NeedShowSave) ~= true end, 20)
  if not ok then halt('the console still says there are unsaved changes. Save the show on the console.') end
end

------------------------------------------------------------------ 2. fixture types and patch

local function leavePatch()
  if not copyOpen() and destination() == 'Root' then return true end
  CmdIndirect('ChangeDestination Root')
  local ok
  -- No Stop in here: the patch is never left open.
  for _ = 1, 100 do
    wait(0.1)
    if not copyOpen() and destination() == 'Root' then ok = true break end
  end
  if not ok then bad('The console\'s patch is still open. Type ChangeDestination Root on its command line to finish it.') end
  return ok
end
local function enterPatch(where, there)
  CmdIndirect('ChangeDestination "ShowData"."Patch"')
  CmdIndirect('ChangeDestination ' .. where)
  if not untilTrue(function() return copyOpen() and there() end, 8) then
    halt('the console didn\'t open its patch (it\'s at ' .. tostring(destination()) .. ')')
  end
end
-- Whatever happens inside, the patch is closed after.
local function inPatch(where, there, fn)
  local ok, v = pcall(function() enterPatch(where, there) return fn(ShowData().Patch) end)
  leavePatch()
  if not ok then error(v, 0) end
  return v
end

local function importTypes()
  local need = {}
  for _, t in ipairs(types) do if t.files then need[#need + 1] = t end end
  if #need == 0 then return end
  inPatch('"FixtureTypes"', function()
    local d = try(function() return (CmdObj():Get('Destination')) end)
    return same(d, field(ShowData().Patch, 'FixtureTypes')) or destination() == 'FixtureTypes'
  end, function(p)
    for i, t in ipairs(need) do
      within(i - 1, #need, 'Importing ' .. t.title)
      local right, tried
      for n, f in ipairs(t.files) do
        if n > 8 then break end
        local top, had = 0, {}
        for _, ft in ipairs(children(p.FixtureTypes)) do
          top = math.max(top, number(ft) or 0)
          had[number(ft) or 0] = true
        end
        CmdIndirect(('Import %d /File "%s" /Path "%s"'):format(top + 1, f.file, f.shelf.folder))
        local new = untilTrue(function()
          for _, ft in ipairs(children(p.FixtureTypes)) do if not had[number(ft) or 0] then return ft end end
        end, 20)
        if new then
          untilTrue(function() return children(field(new, 'DMXModes'))[1] ~= nil end, 3)
          local m, _, doubt = pickMode(new, t.mode, t.channels)
          right = m ~= nil and not doubt and (not f.part or modeNumber(name(m)) == modeNumber(t.mode))
          -- The first of the right size is kept in case nothing's better.
          if right or (not f.part and (not t.imported or (m ~= nil and not t.close))) then
            t.imported, t.file, t.found, t.close = number(new), f.file, f.shelf.said, m ~= nil
          end
          if right then break end
        else tried = tried or f.file end
      end
      if not t.imported then bad(t.title .. ' wouldn\'t import from ' .. tostring(tried or t.files[1].file) .. '.') end
    end
  end)
  for _, t in ipairs(need) do
    if t.imported then
      for _, ft in ipairs(children(field(live(), 'FixtureTypes'))) do if number(ft) == t.imported then t.ft = ft end end
      if t.ft then done('Fixture type ' .. t.title .. ' from ' .. t.found .. ' (' .. t.file .. ').') end
    end
  end
end

-- Settles each type's mode, and drops the rows that can't be patched, before
-- the first fixture goes in.
local function settleModes(p)
  for _, t in ipairs(types) do
    local ft
    for _, x in ipairs(children(field(p, 'FixtureTypes'))) do if t.ft and number(x) == number(t.ft) then ft = x end end
    if ft == nil then t.why = 'isn\'t in the show'
    else
      local m, why, doubt = pickMode(ft, t.mode, t.channels)
      if m == nil then t.why = why
      else
        if doubt then bad(t.title .. ' ' .. doubt .. '.') end
        local size, breaks = footprint(m)
        if breaks > 1 then t.why = 'has a mode with ' .. breaks .. ' separate DMX addresses, which has to be patched by hand'
        else t.mode3, t.size = m, size end
      end
    end
  end
end

local function patchRig()
  local stage = children(field(live(), 'Stages'))[1]
  if stage == nil then halt('this show has no stage to patch into') end
  local stageName = name(stage)
  if stageName:find('"') then halt('the first stage has a " in its name, so it can\'t be reached. Rename it') end
  local total, count = 0, 0
  for _, r in ipairs(rows) do if r.ok then total = total + #r.units end end
  local added = {}
  inPatch('"Stages"."' .. stageName .. '"."Fixtures"', function()
    local d = try(function() return (CmdObj():Get('Destination')) end)
    local f = field(children(field(ShowData().Patch, 'Stages'))[1], 'Fixtures')
    if addr(d) and addr(f) then return addr(d) == addr(f) end
    return (destination() or ''):find('Fixtures', 1, true) ~= nil
  end, function(p)
    settleModes(p)
    local now = readPatch(p)
    for _, r in ipairs(rows) do
      if r.ok then
        local t = r.t
        local why, mine = t.why, {}
        -- The console's own size for the mode, which may not be the app's.
        if not why then
          for _, u in ipairs(r.units) do
            local first = u.at and absolute(u.at)
            if now.ids[u.id] or try(CheckFIDCollision, u.id, 1) == false then why = 'fixture ID ' .. u.id .. ' is taken' break end
            if first then
              local last = first + t.size - 1
              local c = clashAt(now.spans, first, last)
              if first // 512 ~= last // 512 then why = u.at .. ' is too near the end of the universe: this console\'s mode has ' .. t.size .. ' channels, the app planned ' .. t.channels break end
              if c then why = u.at .. ' lands on fixture ' .. tostring(c.id) .. (t.size ~= t.channels and ': this console\'s mode has ' .. t.size .. ' channels, the app planned ' .. t.channels or '') break end
              if try(CheckDMXCollision, t.mode3, u.at, 1) == false then why = u.at .. ' is taken' break end
              mine[#mine + 1] = { first = first, last = last, id = u.id }
            end
            tick()
          end
        end
        if why then
          r.ok = false
          bad(r.label .. ' (' .. plural(#r.units, 'fixture') .. ') not patched. ' .. t.title .. ': ' .. why .. '.')
        else
          for _, x in ipairs(mine) do now.spans[#now.spans + 1] = x end
          for i, u in ipairs(r.units) do
            now.ids[u.id] = true
            count = count + 1
            within(count, total, 'Patching ' .. r.label .. ' ' .. i .. ' of ' .. #r.units)
            -- One at a time: the console only addresses the first of a batch.
            local spec = { mode = t.mode3, amount = 1, fid = tostring(u.id), name = clean(u.name or (r.label .. ' ' .. i), 40) }
            if u.at then spec.patch = { u.at } end
            local fine, answer1 = pcall(AddFixtures, spec)
            if not fine or answer1 ~= true then halt('the console refused fixture ' .. u.id .. ' (' .. tostring(answer1) .. ')') end
            added[#added + 1] = u.id
            rest(0)
          end
        end
      end
    end
    -- Straight after, on the same patch: addresses and places on stage.
    local after = readPatch(p)
    for _, r in ipairs(rows) do
      for _, u in ipairs(r.ok and r.units or {}) do
        local f = after.ids[u.id]
        if f ~= nil then
          if u.at and absolute(shown(f, 'Patch')) ~= absolute(u.at) then put(f, 'Patch', u.at) end
          if B.places and u.x then
            for k, v in pairs({ PosX = u.x, PosY = u.y or 0, PosZ = u.z or 0 }) do pcall(function() f[k] = v + 0.0 end) end
          end
        end
        tick()
      end
    end
  end)

  -- Now what the show really has.
  rest(0.3)
  local now = readPatch(live())
  for _, r in ipairs(rows) do
    if r.ok then
      local there, off, lost = {}, {}, {}
      for _, u in ipairs(r.units) do
        local f = now.ids[u.id]
        if f == nil then lost[#lost + 1] = tostring(u.id)
        else
          there[#there + 1] = u
          if u.at and absolute(shown(f, 'Patch')) ~= absolute(u.at) then off[#off + 1] = u.id .. ' (at ' .. tostring(shown(f, 'Patch')) .. ', wanted ' .. u.at .. ')' end
        end
      end
      r.units = there
      r.ok = #there > 0
      if #there > 0 then
        done(plural(#there, 'x ', 'x ') .. r.t.title .. ' as ' .. r.label .. ', IDs ' .. spanText(there[1].id, there[#there].id) .. (there[1].at and ', from ' .. there[1].at or '') .. ', mode "' .. name(r.t.mode3) .. '".')
      end
      if #lost > 0 then bad('Fixtures ' .. list(lost) .. ' aren\'t in the patch after all.') end
      if #off > 0 then bad('Wrong address: ' .. list(off, 5) .. '.') end
    end
  end
end

------------------------------------------------------------------ what the fixtures can do

-- Reads each type's attributes from its mode, with their ranges.
local function abilities()
  local now = readPatch(live())
  S.now = now
  for _, r in ipairs(rows) do
    r.can = {}
    local f = r.ok and r.units[1] and now.ids[r.units[1].id]
    local mode = f and field(f, 'ModeDirect')
    if mode ~= nil then
      for _, c in ipairs(children(field(mode, 'DMXChannels'))) do
        for _, logical in ipairs(children(c)) do
          for _, fn in ipairs(children(logical)) do
            local a = shown(fn, 'Attribute')
            a = a and (a:match("'(.*)'$") or a)
            if a and a ~= '' and not r.can[a] then
              r.can[a] = { from = tonumber(field(fn, 'PhysicalFrom')), to = tonumber(field(fn, 'PhysicalTo')) }
            end
          end
        end
        tick()
      end
    end
  end
end

------------------------------------------------------------------ selecting

-- The rows with the same name count as one kind of light.
local kinds = {}
local function gather()
  local by = {}
  for _, r in ipairs(rows) do
    if r.ok then
      local k = by[r.label]
      if not k then k = { label = r.label, units = {}, rows = {} } by[r.label] = k kinds[#kinds + 1] = k end
      k.rows[#k.rows + 1] = r
      for _, u in ipairs(r.units) do u.row = r k.units[#k.units + 1] = u end
    end
  end
  for _, k in ipairs(kinds) do
    k.can = {}
    for _, r in ipairs(k.rows) do for a, v in pairs(r.can or {}) do k.can[a] = k.can[a] or v end end
  end
end
local function everyone()
  local out = {}
  for _, k in ipairs(kinds) do for _, u in ipairs(k.units) do out[#out + 1] = u end end
  return out
end

-- Selects fixtures in a line, one per grid square, so effects run along them.
local function select(units)
  run('ClearSelection')
  for i, u in ipairs(units) do
    run('Grid ' .. (i - 1) .. '/0/0')
    run('Fixture ' .. u.id)
  end
end
-- Kinds of light by their groups where there are some: far fewer commands.
local function choose(ks)
  run('ClearSelection')
  for _, k in ipairs(ks) do
    if k.group then
      run('Grid 0/0/0')
      run('Group ' .. k.group)
    else
      for i, u in ipairs(k.units) do
        run('Grid ' .. (i - 1) .. '/0/0')
        run('Fixture ' .. u.id)
      end
    end
  end
end
local function unselect()
  run('ClearSelection')
  run('Grid 0/0/0')
end

------------------------------------------------------------------ Preview

local function environment()
  local e = try(function() return (CurrentEnvironment()) end)
  if e ~= nil then return name(e) end
  return shown(field(CurrentProfile(), 'Environments'), 'ActiveEnvironment') or ''
end
local function inPreview() return environment():lower():find('preview', 1, true) ~= nil end
local function wipe()
  if not inPreview() then halt('the console left Preview, so nothing more was programmed') end
  run('ClearAll')
end

------------------------------------------------------------------ 3. colours (appearances)

local colours = {
  { 'White', 100, 100, 100 }, { 'Warm', 100, 72, 40 }, { 'Straw', 100, 85, 55 }, { 'Amber', 100, 50, 0 },
  { 'Orange', 100, 28, 0 }, { 'Red', 100, 0, 0 }, { 'Pink', 100, 25, 55 }, { 'Magenta', 100, 0, 100 },
  { 'Purple', 55, 0, 100 }, { 'Congo', 25, 0, 100 }, { 'Blue', 0, 0, 100 }, { 'Sky', 0, 45, 100 },
  { 'Cyan', 0, 100, 100 }, { 'Mint', 0, 100, 50 }, { 'Green', 0, 100, 0 }, { 'Lime', 60, 100, 0 }, { 'Yellow', 100, 90, 0 },
}
local function appearances()
  local n = space('Appearance', #colours)
  local wrong = 0
  for i, c in ipairs(colours) do
    local o = store('Appearance', n + i - 1, c[1])
    for j, k in ipairs({ 'BackR', 'BackG', 'BackB' }) do put(o, k, tostring(math.floor(c[j + 1] * 2.55 + 0.5))) end
    put(o, 'BackAlpha', '255')
    if math.abs((numeric(o, 'BackR') or -99) - c[2] * 2.55) > 3 and not shown(o, 'BackRGBA') then wrong = wrong + 1 end
    c.appearance = n + i - 1
  end
  S.appearances = true
  if wrong > 0 then bad(plural(wrong, 'colour tile') .. ' didn\'t take the colour.')
  else done(plural(#colours, 'colour tile') .. ' (Appearances ' .. n .. '-' .. (n + #colours - 1) .. ').') end
end
-- Only looks, so a refusal isn't worth stopping for.
local function paint(ref, c)
  if S.appearances and c and c.appearance then pcall(run, 'Assign Appearance ' .. c.appearance .. ' At ' .. ref) end
end

------------------------------------------------------------------ 4. groups

local function groupCount(g)
  local data = try(function() return (g:Get('SelectionData')) end)
  if type(data) == 'table' then return #data end
end
local function groups()
  local G = B.groups
  if G == true then G = { types = true, all = true, oddEven = true, halves = true, thirds = true, universes = true } end
  local sets = {}
  local function add(row, col, label, units, owner, key)
    if #units > 0 then sets[#sets + 1] = { row = row, col = col, label = label, units = units, owner = owner, key = key } end
  end
  local function pick(units, f)
    local out = {}
    for i, u in ipairs(units) do if f(i, #units) then out[#out + 1] = u end end
    return out
  end
  local function family(row, label, units, owner)
    add(row, 1, label, units, owner, 'group')
    if #units > 1 then
      if G.oddEven then
        add(row, 2, label .. ' Odd', pick(units, function(i) return i % 2 == 1 end), owner, 'odd')
        add(row, 3, label .. ' Even', pick(units, function(i) return i % 2 == 0 end), owner, 'even')
      end
      if G.halves then
        add(row, 4, label .. ' Left', pick(units, function(i, n) return i <= math.ceil(n / 2) end), owner, 'left')
        add(row, 5, label .. ' Right', pick(units, function(i, n) return i > math.ceil(n / 2) end), owner, 'right')
      end
    end
    if #units > 2 and G.thirds then
      for t = 1, 3 do add(row, 5 + t, label .. ' ' .. t .. ' of 3', pick(units, function(i) return (i - 1) % 3 == t - 1 end), owner, 'third' .. t) end
    end
  end
  local all, row = everyone(), 0
  local rig = { label = 'All', units = all, can = {} }
  S.rig = rig
  if G.all and #kinds > 1 then family(row, 'All', all, rig) row = row + 1 end
  if G.types then for _, k in ipairs(kinds) do family(row, k.label, k.units, k) row = row + 1 end end
  if G.universes then
    local by, order, radio, wired = {}, {}, {}, {}
    local link, bands, bandOrder = {}, {}, {}
    for _, u in ipairs(R.universes or {}) do link[u.n] = u end
    for _, u in ipairs(all) do
      local n = u.at and tonumber(u.at:match('^(%d+)'))
      local l = n and link[n]
      if l and l.link == 'wireless' then radio[#radio + 1] = u else wired[#wired + 1] = u end
      if n then
        if not by[n] then by[n] = {} order[#order + 1] = n end
        table.insert(by[n], u)
        -- By its whole name: two long names can start the same way.
        local b = l and l.band and tostring(l.band) or ''
        if b ~= '' and clean(b, 24) ~= '' then
          if not bands[b] then bands[b] = { label = clean(b, 24), units = {}, first = n } bandOrder[#bandOrder + 1] = b end
          bands[b].first = math.min(bands[b].first, n)
          table.insert(bands[b].units, u)
        end
      end
    end
    table.sort(order)
    table.sort(bandOrder, function(a, b) return bands[a].first < bands[b].first end)
    -- By how they're reached: wired and wireless when there are both, then
    -- each band that isn't simply one of those two again.
    local reach = {}
    S.links = {}
    if #radio > 0 and #wired > 0 then
      reach[#reach + 1] = { 'Wired', wired, S.links, 'wired' }
      reach[#reach + 1] = { 'Wireless', radio, S.links, 'wireless' }
    end
    -- The same lights, whatever order they come in.
    local function same(a, b)
      if #a ~= #b then return false end
      local has = {}
      for _, u in ipairs(b) do has[u] = true end
      for _, u in ipairs(a) do if not has[u] then return false end end
      return true
    end
    for _, b in ipairs(bandOrder) do
      local band = bands[b]
      local again = same(band.units, all) or (#reach > 0 and (same(band.units, wired) or same(band.units, radio)))
      if not again then reach[#reach + 1] = { band.label, band.units, band, 'group' } end
    end
    for i, x in ipairs(reach) do add(row + (i - 1) // 10, (i - 1) % 10 + 1, x[1], x[2], x[3], x[4]) end
    if #reach > 0 then row = row + (#reach - 1) // 10 + 1 end
    if #order > 1 then
      for i, n in ipairs(order) do add(row + (i - 1) // 10, (i - 1) % 10 + 1, 'Uni ' .. n .. (link[n] and link[n].link == 'wireless' and ' Wireless' or ''), by[n], nil, 'uni') end
      row = row + (#order - 1) // 10 + 1
    end
  end
  if #sets == 0 then skip('Groups: nothing to put in them.') return end
  local n = space('Group', row * 10)
  local first, last, wrong = nil, nil, {}
  for i, s in ipairs(sets) do
    within(i, #sets, 'Making groups')
    local at = n + s.row * 10 + s.col - 1
    select(s.units)
    local g = store('Group', at, s.label)
    put(g, 'PreserveGridPositions', 'Yes')
    local got = groupCount(g)
    if got and got ~= #s.units then wrong[#wrong + 1] = s.label .. ' (' .. got .. ' of ' .. #s.units .. ')' end
    if s.owner then s.owner[s.key] = at end
    first, last = first or at, at
  end
  unselect()
  S.n.group = first
  if #wrong > 0 then bad('Groups with the wrong number of fixtures: ' .. list(wrong, 5) .. '.') end
  done(plural(#sets, 'group') .. ' (Groups ' .. first .. '-' .. last .. ').')
end

------------------------------------------------------------------ 5. MAtricks

local tricks = {
  { 'Odd Even', XGroup = 2 }, { 'Threes', XGroup = 3 }, { 'Fours', XGroup = 4 },
  { 'Pairs', XBlock = 2 }, { 'Blocks of 3', XBlock = 3 }, { 'Mirror', XWings = 2 },
  { 'Mirror Pairs', XWings = 2, XBlock = 2 }, { 'Four Wings', XWings = 4 }, { 'Shuffle', XShuffle = 1 },
  { 'Delay Left to Right', DelayFromX = 0, DelayToX = 2 }, { 'Delay Right to Left', DelayFromX = 2, DelayToX = 0 },
  { 'Delay Centre Out', XWings = 2, DelayFromX = 2, DelayToX = 0 }, { 'Delay Outside In', XWings = 2, DelayFromX = 0, DelayToX = 2 },
  { 'Phase 0 to 360', PhaseFromX = 0, PhaseToX = 360 }, { 'Phase Mirror', XWings = 2, PhaseFromX = 0, PhaseToX = 180 },
}
local function matricks()
  local n = space('MAtricks', #tricks)
  local wrong = {}
  run('ClearSelection')
  run('Reset Selection MAtricks')
  for i, t in ipairs(tricks) do
    local o = store('MAtricks', n + i - 1, t[1])
    for k, v in pairs(t) do
      if type(k) == 'string' then
        put(o, k, tostring(v))
        if numeric(o, k) ~= v then wrong[#wrong + 1] = t[1] .. ' (' .. k .. ')' end
      end
    end
  end
  if #wrong > 0 then bad('MAtricks settings the console didn\'t take: ' .. list(wrong, 5) .. '.') end
  done(plural(#tricks, 'MAtricks', 'MAtricks') .. ' (' .. n .. '-' .. (n + #tricks - 1) .. ').')
end

------------------------------------------------------------------ 6. presets

local function lookOff()
  local v = (shown(field(CurrentProfile(), 'StorePreferences'), 'StoreLook') or ''):lower()
  if v == 'yes' or v == 'on' or v == 'true' or v == '1' then
    halt('Store Look is on in the console\'s store settings, which would put everything into every preset. Turn it off, then run this part again')
  end
end

-- How many fixtures a preset holds values for, and the most steps in one.
local function inside(p)
  local data = try(GetPresetData, p, false, true)
  if type(data) ~= 'table' then return 0, 0 end
  local by, count, steps = data.by_fixtures, 0, 0
  if type(by) ~= 'table' then by = data end
  for _, f in pairs(by) do
    if type(f) == 'table' then
      count = count + 1
      if #f > 0 then steps = math.max(steps, #f) end
      for _, a in pairs(f) do if type(a) == 'table' and #a > 0 then steps = math.max(steps, #a) end end
    end
  end
  return count, steps
end
local function storePreset(poolNo, n, label, mode, steps)
  local kind = 'Preset ' .. poolNo
  taken(kind, n)
  run('Store Preset ' .. poolNo .. '.' .. n .. ' /Programmer /Active /' .. mode .. ' /Embed "No" /MAtricks "No" /KeepActivation "No" /NoConfirmation')
  local o = keep(kind, n, label)
  local count, got = inside(o)
  if count == 0 then return o, 'is empty' end
  if steps and got < steps then return o, 'has ' .. plural(got, 'step') .. ' where it should have ' .. steps end
  return o
end
local function has(k, ...)
  for _, a in ipairs({ ... }) do if k.can[a] then return a end end
end
local function withAttribute(...)
  local out = {}
  for _, k in ipairs(kinds) do if has(k, ...) then out[#out + 1] = k end end
  return out
end
local function at(a, v, how) run(('Attribute "%s" At Absolute %s%s'):format(a, how and how .. ' ' or '', v)) end
local function num(v) return (('%.2f'):format(v):gsub('%.?0+$', '')) end

-- A colour as the fixture mixes it: red, green, blue or cyan, magenta, yellow.
local mixers = {
  { 'ColorRGB_R', 'ColorRGB_G', 'ColorRGB_B' },
  { 'ColorRGB_C', 'ColorRGB_M', 'ColorRGB_Y', minus = true },
  { 'ColorSub_C', 'ColorSub_M', 'ColorSub_Y', minus = true },
}
local function mixer(k)
  for _, m in ipairs(mixers) do if k.can[m[1]] and k.can[m[2]] and k.can[m[3]] then return m end end
end
local function mixing()
  local out, plain = {}, true
  for _, k in ipairs(kinds) do
    local m = mixer(k)
    if m then out[#out + 1] = k if m.minus then plain = false end end
  end
  return out, plain
end
local function mix(k, c)
  local m = mixer(k)
  for i = 1, 3 do at(m[i], num(m.minus and 100 - c[i + 1] or c[i + 1])) end
end

-- One preset pool's worth: a list of { name, fn that sets the values }.
local function presetRun(poolNo, what, items, mode)
  if #items == 0 then return end
  lookOff()
  local n = space('Preset ' .. poolNo, #items)
  local empty = {}
  for i, x in ipairs(items) do
    within(i, #items, 'Making ' .. what)
    wipe()
    x.set()
    local _, why = storePreset(poolNo, n + i - 1, x.name, x.mode or mode)
    if why and (x.mode or mode) == 'Universal' then why = why .. ' (Universal)' end
    if why then empty[#empty + 1] = x.name .. ' ' .. why end
    x.no = n + i - 1
    if x.colour then paint('Preset ' .. poolNo .. '.' .. x.no, x.colour) end
  end
  wipe()
  if #empty > 0 then bad(what .. ': ' .. list(empty, 5) .. '.') end
  done(plural(#items, (what:gsub('s$', ''))) .. ' (Preset ' .. poolNo .. '.' .. n .. '-' .. (n + #items - 1) .. ').')
end

local function dimmerPresets()
  local ks = withAttribute('Dimmer')
  if #ks == 0 then skip('Dimmer presets: none of these fixtures has a dimmer the console can see.') return end
  local items = {}
  for _, v in ipairs({ { 'Full', 100 }, { '75 percent', 75 }, { '50 percent', 50 }, { '25 percent', 25 }, { '10 percent', 10 }, { 'Out', 0 } }) do
    items[#items + 1] = { name = v[1], set = function() choose(ks) at('Dimmer', v[2]) end }
  end
  presetRun(1, 'dimmer presets', items, 'Universal')
  S.full = items[1].no
end

local function colourPresets()
  local ks, plain = mixing()
  local items = {}
  if #ks > 0 then
    for _, c in ipairs(colours) do
      items[#items + 1] = { name = c[1], colour = c, set = function() for _, k in ipairs(ks) do choose({ k }) mix(k, c) end end }
    end
  end
  -- Whites by colour temperature, for lights with a CCT channel in kelvin.
  local warm = {}
  for _, k in ipairs(kinds) do
    for _, a in ipairs({ 'CTC', 'CTO', 'CTB' }) do
      local r = k.can[a]
      if r and r.from and r.to and math.min(r.from, r.to) >= 1000 then warm[#warm + 1] = { k = k, a = a, low = math.min(r.from, r.to), high = math.max(r.from, r.to) } break end
    end
  end
  local mixed = #items
  for _, t in ipairs({ 2700, 3200, 4300, 5600, 6500 }) do
    local fits = {}
    for _, w in ipairs(warm) do if t >= w.low and t <= w.high then fits[#fits + 1] = w end end
    if #fits > 0 then
      items[#items + 1] = { name = t .. 'K', mode = 'Global', set = function()
        for _, w in ipairs(fits) do choose({ w.k }) at(w.a, t, 'Physical') end
      end }
    end
  end
  if #items == 0 then skip('Colour presets: none of these fixtures mixes colour.') return end
  presetRun(4, 'colour presets', items, plain and 'Universal' or 'Global')
  for i = 1, mixed do if items[i].no then colours[i].preset = items[i].no end end
end

local function positionPresets()
  local ks = {}
  for _, k in ipairs(kinds) do if k.can.Pan and k.can.Tilt then ks[#ks + 1] = k end end
  if #ks == 0 then skip('Position presets: nothing here moves.') return end
  local function pose(pan, tilt)
    return function()
      for _, k in ipairs(ks) do
        choose({ k })
        at('Pan', #k.units > 1 and pan or (tostring(pan):match('Thru') and '0' or pan), 'Physical')
        at('Tilt', #k.units > 1 and tilt or (tostring(tilt):match('Thru') and '0' or tilt), 'Physical')
      end
    end
  end
  local items = {
    { name = 'Straight Down', set = pose('0', '0') },
    { name = 'Tilt Forward', set = pose('0', '45') },
    { name = 'Tilt Back', set = pose('0', '-45') },
    { name = 'Far Forward', set = pose('0', '75') },
    { name = 'Fan Out', set = pose('-40 Thru 40', '45') },
    { name = 'Fan Crossed', set = pose('40 Thru -40', '45') },
    { name = 'Wide Fan', set = pose('-90 Thru 90', '45') },
    { name = 'Side to Side', set = pose('90', '-45 Thru 45') },
  }
  -- Kept per fixture, so each light can be aimed and the preset updated.
  presetRun(2, 'position presets', items, 'Selective')
  log('Note: the position presets are starting points. Which way a light tilts depends on how it hangs, so aim them and update.')
end

local function beamPresets()
  local zoom, frost = {}, withAttribute('Frost1')
  for _, k in ipairs(kinds) do
    local r = k.can.Zoom
    if r and r.from and r.to and r.from ~= r.to then zoom[#zoom + 1] = { k = k, low = math.min(r.from, r.to), high = math.max(r.from, r.to) } end
  end
  if #zoom == 0 and #frost == 0 then skip('Beam presets: no zoom or frost on these fixtures.') return end
  local items = {}
  for _, z in ipairs({ { 'Zoom Narrow', 0 }, { 'Zoom Middle', 0.5 }, { 'Zoom Wide', 1 } }) do
    if #zoom > 0 then
      items[#items + 1] = { name = z[1], set = function()
        for _, x in ipairs(zoom) do choose({ x.k }) at('Zoom', num(x.low + (x.high - x.low) * z[2]), 'Physical') end
      end }
    end
  end
  presetRun(6, 'zoom presets', items, 'Global')
  items = {}
  if #frost > 0 then
    for _, f in ipairs({ { 'Frost Off', 0 }, { 'Frost Half', 50 }, { 'Frost Full', 100 } }) do
      items[#items + 1] = { name = f[1], set = function() choose(frost) at('Frost1', f[2]) end }
    end
  end
  presetRun(5, 'frost presets', items, 'Global')
end

------------------------------------------------------------------ 7. effects (phasers)

-- Steps as { attribute = value }, each step's timing, then the spread.
-- widths add up to 100 x the beats one cycle lasts.
local SINE = { trans = 100, accel = -100, decel = -100 }
local SNAP = { trans = 0 }
local function phasers()
  local fx = {}
  local function dim(label, steps, o) o.name, o.need, o.steps, o.on = label, 'dimmer', steps, 'Speed1' fx[#fx + 1] = o end
  dim('Dim Pulse', { { 100 }, { 0 } }, { shape = SINE, bpm = 60 })
  dim('Dim Wave', { { 100 }, { 0 } }, { shape = SINE, bpm = 60, phase = '0 Thru 360' })
  dim('Dim Wave Back', { { 100 }, { 0 } }, { shape = SINE, bpm = 60, phase = '360 Thru 0' })
  dim('Dim Centre Out', { { 100 }, { 0 } }, { shape = SINE, bpm = 60, phase = '180 Thru 0', wings = 2 })
  dim('Dim Odd Even', { { 100 }, { 0 } }, { shape = SNAP, bpm = 120, phase = '0 Thru 180', group = 2 })
  dim('Dim Chase', { { 100, 'one' }, { 0, 'others' } }, { shape = SNAP, bpm = 240, phase = 'spread', beats = 'each' })
  dim('Dim Comet', { { 100, 'tail' }, { 0, 'rest' } }, { shape = { trans = 100 }, bpm = 240, phase = 'spread', beats = 'each' })
  dim('Dim Thirds', { { 100, 100 }, { 0, 200 } }, { shape = SNAP, bpm = 120, phase = '0 Thru 240', group = 3, measure = 3 })
  dim('Dim Sparkle', { { 100, 100 }, { 0, 300 } }, { shape = SNAP, bpm = 240, phase = 'spread', measure = 4, shuffle = 1 })
  dim('Dim Strobe', { { 100, 50 }, { 0, 50 } }, { shape = SNAP, bpm = 480 })
  local function move(label, steps, o) o.name, o.need, o.steps, o.on, o.relative = label, 'position', steps, 'Speed2', true fx[#fx + 1] = o end
  local ring = { { 20, 0 }, { 0, 20 }, { -20, 0 }, { 0, -20 } }
  move('Pos Circle', ring, { shape = SINE, bpm = 20 })
  move('Pos Circle Wave', ring, { shape = SINE, bpm = 20, phase = '0 Thru 360' })
  move('Pos Pan Wave', { { 25, 0 }, { -25, 0 } }, { shape = SINE, bpm = 20, phase = '0 Thru 360' })
  move('Pos Tilt Wave', { { 0, 20 }, { 0, -20 } }, { shape = SINE, bpm = 20, phase = '0 Thru 360' })
  local eight = {}
  for i = 0, 7 do
    local a = i * math.pi / 4
    eight[#eight + 1] = { 25 * math.sin(a), 12 * math.sin(2 * a) }
  end
  move('Pos Figure 8', eight, { shape = {}, bpm = 15 })
  local function tint(label, list1, o) o.name, o.need, o.steps, o.on = label, 'colour', list1, 'Speed3' fx[#fx + 1] = o end
  tint('Col Rainbow', { { 100, 0, 0 }, { 100, 100, 0 }, { 0, 100, 0 }, { 0, 100, 100 }, { 0, 0, 100 }, { 100, 0, 100 } }, { shape = {}, bpm = 15, phase = '0 Thru 360' })
  tint('Col Red Blue', { { 100, 0, 0 }, { 0, 0, 100 } }, { shape = SNAP, bpm = 60, phase = '0 Thru 180', group = 2 })
  tint('Col Amber Congo', { { 100, 50, 0 }, { 25, 0, 100 } }, { shape = SINE, bpm = 30, phase = '0 Thru 360' })
  tint('Col Cyan Magenta', { { 0, 100, 100 }, { 100, 0, 100 } }, { shape = SINE, bpm = 30, phase = '0 Thru 360' })

  local who = { dimmer = withAttribute('Dimmer'), colour = (mixing()), position = {} }
  for _, k in ipairs(kinds) do if k.can.Pan and k.can.Tilt then table.insert(who.position, k) end end

  -- One kind of light at a time, so the wave runs across each kind.
  local function make(x, k)
    local n = #k.units
    local names, m = { 'Dimmer' }, nil
    if x.need == 'position' then names = { 'Pan', 'Tilt' }
    elseif x.need == 'colour' then m = mixer(k) names = { m[1], m[2], m[3] } end
    choose({ k })
    local widths, measure = {}, x.measure
    for i, s in ipairs(x.steps) do
      run('Step ' .. i)
      for j, a in ipairs(names) do
        local v = s[j]
        if m and m.minus then v = 100 - v end
        if x.relative then run(('Attribute "%s" At Relative Physical %s'):format(a, num(v))) else at(a, num(v)) end
      end
      if x.need == 'dimmer' then widths[i] = s[2] end
    end
    if x.beats == 'each' then
      local beats = math.max(2, math.min(n, 32))
      local tail = math.min(3, math.max(1, beats - 1))
      for i, w in ipairs(widths) do
        widths[i] = ({ one = 100, others = 100 * (beats - 1), tail = 100 * tail, rest = 100 * (beats - tail) })[w]
      end
      measure = beats
    end
    -- Step timing only takes once every step exists.
    for i in ipairs(x.steps) do
      run('Step ' .. i)
      if type(widths[i]) == 'number' then run('At Width ' .. widths[i]) end
      if x.shape.trans then run('At Transition ' .. x.shape.trans) end
      if x.shape.accel then run('At Acceleration ' .. x.shape.accel) run('At Deceleration ' .. x.shape.decel) end
    end
    run('At Speed ' .. x.bpm)
    if measure then run('At Measure ' .. measure) end
    if x.phase and n > 1 then
      if x.group then run('Set Selection MAtricks "XGroup" ' .. x.group) end
      if x.wings then run('Set Selection MAtricks "XWings" ' .. x.wings) end
      if x.shuffle then run('Set Selection MAtricks "XShuffle" ' .. x.shuffle) end
      run('At Phase ' .. (x.phase == 'spread' and '0 Thru 360' or x.phase))
      if x.group or x.wings or x.shuffle then run('Reset Selection MAtricks') end
    end
    run('Step 1')
  end

  lookOff()
  local able, without = {}, {}
  for _, x in ipairs(fx) do
    if #who[x.need] > 0 then able[#able + 1] = x else without[x.need] = true end
  end
  for need in pairs(without) do skip('The ' .. need .. ' effects: nothing here has ' .. need .. '.') end
  if #able == 0 then return end
  local n = space('Preset 21', #able)
  local wrong = {}
  for i, x in ipairs(able) do
    within(i, #able, 'Making effect ' .. x.name)
    wipe()
    for _, k in ipairs(who[x.need]) do make(x, k) end
    local _, why = storePreset(21, n + i - 1, x.name, 'Selective', #x.steps)
    x.no = n + i - 1
    if why then wrong[#wrong + 1] = x.name .. ' ' .. why x.no = nil end
    rest(0)
  end
  wipe()
  S.fx = {}
  for _, x in ipairs(able) do if x.no then S.fx[#S.fx + 1] = x end end
  if #wrong > 0 then bad('Effects that didn\'t come out right: ' .. list(wrong, 5) .. '.') end
  if #S.fx > 0 then done(plural(#S.fx, 'effect') .. ' (Preset 21.' .. n .. '-' .. (n + #able - 1) .. ').') end
end

------------------------------------------------------------------ 8. bitmaps

-- The pictures are drawn here, so none are borrowed: each is a rule for the
-- colour (0-1) at a point, x and y also 0-1.
local function hue(h)
  h = (h % 1) * 6
  local x = 1 - math.abs(h % 2 - 1)
  local t = ({ [0] = { 1, x, 0 }, { x, 1, 0 }, { 0, 1, x }, { 0, x, 1 }, { x, 0, 1 }, { 1, 0, x } })[math.floor(h)]
  return t[1], t[2], t[3]
end
local function grey(v) v = math.max(0, math.min(1, v)) return v, v, v end
local tau = 2 * math.pi
local pictures = {
  { 'Ramp Across', 'ramp_across', function(x) return grey(x) end },
  { 'Ramp Up', 'ramp_up', function(_, y) return grey(1 - y) end },
  { 'Centre Glow', 'centre_glow', function(x, y) return grey(1 - 2 * math.sqrt((x - 0.5) ^ 2 + (y - 0.5) ^ 2)) end },
  { 'Ring', 'ring', function(x, y) return grey(1 - math.abs(math.sqrt((x - 0.5) ^ 2 + (y - 0.5) ^ 2) - 0.32) * 9) end },
  { 'Rings', 'rings', function(x, y) return grey(0.5 + 0.5 * math.cos(math.sqrt((x - 0.5) ^ 2 + (y - 0.5) ^ 2) * tau * 4)) end },
  { 'Bars', 'bars', function(x) return grey(x * 4 % 1 < 0.5 and 1 or 0) end },
  { 'Soft Bars', 'soft_bars', function(x) return grey(0.5 + 0.5 * math.sin(x * tau * 3)) end },
  { 'Lines', 'lines', function(_, y) return grey(y * 4 % 1 < 0.5 and 1 or 0) end },
  { 'Diagonal', 'diagonal', function(x, y) return grey((x + y) * 3 % 1 < 0.5 and 1 or 0) end },
  { 'Checks', 'checks', function(x, y) return grey((math.floor(x * 8) + math.floor(y * 8)) % 2) end },
  { 'Chevrons', 'chevrons', function(x, y) return grey((y + math.abs(x - 0.5)) * 4 % 1 < 0.5 and 1 or 0) end },
  { 'Rainbow Across', 'rainbow_across', function(x) return hue(x) end },
  { 'Rainbow Wheel', 'rainbow_wheel', function(x, y) return hue(math.atan(y - 0.5, x - 0.5) / tau) end },
  { 'Sunset', 'sunset', function(_, y) return 1 - 0.3 * (1 - y), 0.15 + 0.5 * y, 0.5 * (1 - y) end },
  { 'Ocean', 'ocean', function(x, y) local w = 0.5 + 0.5 * math.sin(x * tau * 2 + math.sin(y * tau) * 2) return 0, 0.25 + 0.6 * w, 0.6 + 0.4 * w end },
  { 'Fire', 'fire', function(x, y)
    local f = y * 1.3 - 0.25 + 0.18 * math.sin(x * tau * 3 + y * 4) + 0.12 * math.sin(x * tau * 7 - y * 9)
    f = math.max(0, math.min(1, f))
    return math.min(1, f * 1.8), math.max(0, f * 1.4 - 0.45), math.max(0, f * 2 - 1.6)
  end },
}
local SIZE = 48
local crcOf
local function crc(s)
  if not crcOf then
    crcOf = {}
    for i = 0, 255 do
      local c = i
      for _ = 1, 8 do c = c & 1 == 1 and 0xEDB88320 ~ (c >> 1) or c >> 1 end
      crcOf[i] = c
    end
  end
  local c = 0xFFFFFFFF
  for i = 1, #s do c = crcOf[(c ~ s:byte(i)) & 255] ~ (c >> 8) end
  return c ~ 0xFFFFFFFF
end
local function png(rule)
  local lines = {}
  for y = 0, SIZE - 1 do
    local px = { '\0' }
    for x = 0, SIZE - 1 do
      local r, g, b = rule((x + 0.5) / SIZE, (y + 0.5) / SIZE)
      px[#px + 1] = string.char(math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5), math.floor(b * 255 + 0.5))
    end
    lines[#lines + 1] = table.concat(px)
    tick()
  end
  local raw = table.concat(lines)
  local a, b = 1, 0
  for i = 1, #raw do a = (a + raw:byte(i)) % 65521 b = (b + a) % 65521 end
  tick()
  -- Stored, not squeezed: at this size one block holds it.
  local data = '\120\1\1' .. string.pack('<I2I2', #raw, #raw ~ 0xFFFF) .. raw .. string.pack('>I4', b << 16 | a)
  local function chunk(kind, body) return string.pack('>I4', #body) .. kind .. body .. string.pack('>I4', crc(kind .. body)) end
  return '\137PNG\r\n\26\n' .. chunk('IHDR', string.pack('>I4I4BBBBB', SIZE, SIZE, 8, 2, 0, 0, 0)) .. chunk('IDAT', data) .. chunk('IEND', '')
end

local function imageFolder()
  local lib = try(function() return GetPath(Enums.PathType.UserFixtures) end)
  if not lib then return nil end
  local base, sep = tostring(lib):match('^(.*)([/\\])[^/\\]+[/\\]?$')
  return base and base .. sep .. 'media' .. sep .. 'images' .. sep or nil
end
local function bitmaps()
  local folder = imageFolder()
  if not folder then halt('the console wouldn\'t say where its pictures go') end
  local image, map = space('Image', #pictures), space('Bitmap', #pictures)
  local wrong, made = {}, 0
  for i, p in ipairs(pictures) do
    within(i, #pictures, 'Drawing ' .. p[1])
    local fine, why = pcall(function()
      local file, bytes = 'titandeck_' .. p[2] .. '.png', png(p[3])
      -- Ours from an earlier run is used again; anyone else's is left alone.
      local f, there = io.open(folder .. file, 'rb'), nil
      if f then there = f:read('a') f:close() end
      if there and there ~= bytes then halt('there is another picture called ' .. file) end
      if not there then
        f = io.open(folder .. file, 'wb')
        if not f then halt('the console wouldn\'t let the picture be saved in ' .. folder) end
        f:write(bytes)
        f:close()
      end
      rest(0)
      taken('Image', image + i - 1)
      run('Import Image 3.' .. (image + i - 1) .. ' /File "' .. file .. '"')
      local picture = untilTrue(function() return inPool('Image', image + i - 1) end, 3)
      if not picture then halt('the picture did not import') end
      book('Image').used[image + i - 1] = true
      put(picture, 'Name', 'TitanDeck ' .. p[1])
      local o = store('Bitmap', map + i - 1, p[1])
      local config = children(field(o, 'BitmapConfigs'))[1]
      if config == nil then halt('the bitmap has nowhere to put a picture') end
      put(config, 'Content', picture)
      local got = try(function() return (config:Get('Content')) end)
      if not (same(got, picture) or name(got) == name(picture)) then halt('the bitmap didn\'t take the picture') end
      made = made + 1
    end)
    if not fine then
      if why == 'Stopped.' then error(why, 0) end
      wrong[#wrong + 1] = p[1] .. ': ' .. tostring(why)
      -- The first one failing means they all will.
      if made == 0 then halt(tostring(why)) end
    end
  end
  if #wrong > 0 then bad('Bitmaps: ' .. list(wrong, 3) .. '.') end
  done(plural(made, 'bitmap') .. ' (Bitmaps ' .. map .. '-' .. (map + #pictures - 1) .. ', Images 3.' .. image .. '-' .. (image + #pictures - 1) .. '). Select a group, then tap a bitmap to lay it over the group\'s grid.')
end

------------------------------------------------------------------ 9. sequences

local function recipeLine(seq, cue, line, group, preset)
  local where = ' At Sequence ' .. seq .. ' Cue ' .. cue .. ' Part 0.' .. line
  run('Assign Group ' .. group .. where)
  run('Assign Preset ' .. preset .. where)
end
-- The recipe lines in a cue's first part, as the console holds them.
local function linesIn(seq, cue)
  local p = find('Sequence ' .. seq .. ' Cue ' .. cue .. ' Part 0')
  local n = 0
  for _, l in ipairs(children(p)) do
    if class(l):find('Recipe', 1, true) and field(l, 'Selection') ~= nil and field(l, 'Values') ~= nil then n = n + 1 end
  end
  return n
end
local function cueName(seq, cue, s)
  local c = find('Sequence ' .. seq .. ' Cue ' .. cue .. ' Part 0') or find('Sequence ' .. seq .. ' Cue ' .. cue)
  if c ~= nil then put(c, 'Name', clean(s, 40)) end
end

local function sequences()
  local rig = S.rig
  local groupsThere = false
  for _, k in ipairs(kinds) do if k.group then groupsThere = true end end
  if not groupsThere then skip('Sequences: they are built from the groups, which weren\'t made.') return end
  wipe()
  local wrong = {}
  if S.full then
    -- A main list to start from: dark, a state in white, a state in colour.
    local s = space('Sequence', 1)
    store('Sequence', s, 'Main', ' Cue 1')
    for c = 2, 4 do run('Store Sequence ' .. s .. ' Cue ' .. c .. ' /NoConfirmation') end
    local cues = { { 'Dark' }, { 'Everything White', 1 }, { 'Warm', 2 }, { 'Blue', 11 } }
    for c, x in ipairs(cues) do
      cueName(s, c, x[1])
      local line = 0
      for _, k in ipairs(kinds) do
        if k.group and has(k, 'Dimmer') then
          line = line + 1
          recipeLine(s, c, line, k.group, '1.' .. (c == 1 and S.full + 5 or S.full))
        end
        if k.group and x[2] and mixer(k) and colours[x[2]].preset then
          line = line + 1
          recipeLine(s, c, line, k.group, '4.' .. colours[x[2]].preset)
        end
      end
      if linesIn(s, c) ~= line then wrong[#wrong + 1] = 'Main cue ' .. c end
      local cue = find('Sequence ' .. s .. ' Cue ' .. c .. ' Part 0')
      if cue ~= nil then put(cue, 'CueInFade', '2') end
    end
    rest(0)
    S.main = s
    done('Main sequence with 4 cues (Sequence ' .. s .. ').')
  end
  -- One sequence per effect, so each can sit on an executor.
  if S.fx and #S.fx > 0 then
    local s = space('Sequence', #S.fx, S.main and S.main + 10 - (S.main - 1) % 10 or 1)
    for i, x in ipairs(S.fx) do
      within(i, #S.fx, 'Making effect sequences')
      local n = s + i - 1
      store('Sequence', n, 'FX ' .. x.name, ' Cue 1')
      local line = 0
      for _, k in ipairs(kinds) do
        local fits = x.need == 'dimmer' and has(k, 'Dimmer') or x.need == 'colour' and mixer(k) or x.need == 'position' and k.can.Pan and k.can.Tilt
        if k.group and fits then line = line + 1 recipeLine(n, 1, line, k.group, '21.' .. x.no) end
      end
      if linesIn(n, 1) ~= line then wrong[#wrong + 1] = 'FX ' .. x.name end
      x.sequence = n
      -- Each family follows its own speed master.
      local o = inPool('Sequence', n)
      put(o, 'SpeedMaster', x.on)
      rest(0)
    end
    done(plural(#S.fx, 'effect sequence') .. ' (Sequences ' .. s .. '-' .. (s + #S.fx - 1) .. '). Dimmer effects follow Speed 1, position Speed 2, colour Speed 3.')
  end
  if #wrong > 0 then bad('Sequences missing some of their content: ' .. list(wrong, 5) .. '.') end
end

------------------------------------------------------------------ 10. macros

local function macro(n, label, commands)
  local o = store('Macro', n, label)
  local wrong
  for i, c in ipairs(commands) do
    run('Store Macro ' .. n .. '.' .. i .. ' /NoConfirmation')
    local l = children(o)[i]
    if l == nil then halt('Macro ' .. n .. ' has no line ' .. i) end
    put(l, 'Command', c)
    -- The console writes some commands its own way, so only an empty or a
    -- different one counts as wrong.
    if (loose(shown(l, 'Command')):sub(1, 4)) ~= loose(c):sub(1, 4) then wrong = true end
  end
  return not wrong
end
local function macros()
  local wrong, made, first, last = {}, 0, nil, nil
  local function one(n, label, commands, c)
    if not macro(n, label, commands) then wrong[#wrong + 1] = label end
    if c then paint('Macro ' .. n, c) end
    made, first, last = made + 1, first or n, n
    tick()
  end
  local tools = {}
  local all = S.rig and S.rig.group or (#kinds == 1 and kinds[1].group) or nil
  if all and S.full then
    tools[#tools + 1] = { 'Rig at Full', { 'Group ' .. all, 'At Preset 1.' .. S.full } }
    tools[#tools + 1] = { 'Rig Check', { 'ClearAll', 'Group ' .. all, 'At Preset 1.' .. S.full, 'Highlight On', 'Next' } }
    tools[#tools + 1] = { 'Rig Check End', { 'Highlight Off', 'ClearAll' } }
  end
  if S.fx and #S.fx > 0 and S.fx[1].sequence then
    tools[#tools + 1] = { 'All FX Off', { 'Off Sequence ' .. S.fx[1].sequence .. ' Thru ' .. S.fx[#S.fx].sequence } }
  end
  -- For a rig that stays dark: a master left down keeps holding its lights
  -- back, on whatever page it is. This puts every group master back up.
  local mastered = all or (S.links or {}).wired or (S.links or {}).wireless
  for _, k in ipairs(kinds) do mastered = mastered or k.group end
  if B.pages and B.masters ~= false and mastered then
    tools[#tools + 1] = { 'Masters at Full', { 'FaderMaster Group Thru At 100' } }
  end
  if #tools > 0 then
    local n = space('Macro', #tools)
    for i, t in ipairs(tools) do one(n + i - 1, t[1], t[2]) end
  end
  -- A colour picker: a row of colours for each kind of light, into the
  -- programmer. Tapping one selects those lights and gives them the colour.
  S.picker = {}
  local ks = {}
  for _, k in ipairs((mixing())) do if k.group and #ks < 10 then ks[#ks + 1] = k end end
  local shades = {}
  for _, c in ipairs(colours) do if c.preset then shades[#shades + 1] = c end end
  if #ks > 0 and #shades > 0 then
    local wide = math.ceil(#shades / 10) * 10
    local n = space('Macro', #ks * wide)
    for i, k in ipairs(ks) do
      within(i, #ks, 'Making the colour picker')
      local row = { kind = k, macros = {} }
      for j, c in ipairs(shades) do
        local at1 = n + (i - 1) * wide + j - 1
        one(at1, k.label .. ' ' .. c[1], { 'Group ' .. k.group, 'At Preset 4.' .. c.preset }, c)
        row.macros[#row.macros + 1] = { no = at1, colour = c }
      end
      S.picker[#S.picker + 1] = row
      rest(0)
    end
  end
  if made == 0 then skip('Macros: they need the groups and presets, which weren\'t made.') return end
  if #wrong > 0 then bad('Macros the console changed or cut: ' .. list(wrong, 5) .. '.') end
  done(plural(made, 'macro') .. ' (Macros ' .. first .. '-' .. last .. ')' .. (#S.picker > 0 and ', with a colour picker for each kind of light.' or '.'))
end

------------------------------------------------------------------ 11. layouts

local function element(layout, ref, x, y, w, h)
  local o = inPool('Layout', layout)
  local before = #children(o)
  run('Assign ' .. ref .. ' At Layout ' .. layout)
  local all = children(o)
  if #all <= before then return nil end
  local e = all[#all]
  put(e, 'PosX', tostring(math.floor(x)))
  put(e, 'PosY', tostring(math.floor(y)))
  put(e, 'Width', tostring(w))
  put(e, 'Height', tostring(h))
  return e, numeric(e, 'PosX') == math.floor(x) and numeric(e, 'PosY') == math.floor(y)
end
local function layouts()
  local units = everyone()
  local wrong, made = 0, 0
  local function place(...)
    local e, right = element(...)
    if not e or not right then wrong = wrong + 1 else made = made + 1 end
    return e
  end
  -- The rig from above, upstage at the top, as planned in the app.
  local n = space('Layout', 2, 1, true)
  store('Layout', n, 'Rig')
  run('ClearSelection')
  local scale = 100
  local placed = units[1] and units[1].x ~= nil
  for i, u in ipairs(units) do
    within(i, #units * 2, 'Drawing the rig layout')
    local x, y = (u.x or 0) * scale, (u.y or 0) * scale
    if not placed then x, y = ((i - 1) % 12) * 60, -((i - 1) // 12) * 60 end
    place(n, 'Fixture ' .. u.id, x, y, 50, 50)
  end
  S.n.layout = n
  done('Rig layout with ' .. plural(#units, 'fixture') .. ' (Layout ' .. n .. ').')
  -- A page to busk from: groups down the side, colours across, effects below.
  local y, any = 0, false
  local row, W, H = 0, 110, 70
  store('Layout', n + 1, 'Busking')
  local function button(ref, col)
    any = true
    return place(n + 1, ref, col * (W + 10), -row * (H + 10), W, H)
  end
  local rowOf = {}
  for _, p in ipairs(S.picker or {}) do rowOf[p.kind] = p end
  local list1 = {}
  if S.rig and S.rig.group then list1[1] = S.rig end
  for _, k in ipairs(kinds) do list1[#list1 + 1] = k end
  for _, k in ipairs(list1) do
    if k.group then
      button('Group ' .. k.group, 0)
      local col = 1
      for _, m in ipairs(rowOf[k] and rowOf[k].macros or {}) do button('Macro ' .. m.no, col) col = col + 1 end
      row = row + 1
      rest(0)
    end
  end
  row = row + 1
  local col, last = 0, nil
  for _, x in ipairs(S.fx or {}) do
    if x.sequence then
      if last and last ~= x.need or col > 11 then row, col = row + 1, 0 end
      last = x.need
      local e = button('Sequence ' .. x.sequence, col)
      if e then put(e, 'Action', 'Toggle') end
      col = col + 1
    end
  end
  if any then done('Busking layout with groups, colours and effects (Layout ' .. (n + 1) .. ').')
  else skip('Busking layout: nothing to put on it. Layout ' .. (n + 1) .. ' is empty.') end
  if wrong > 0 then bad(plural(wrong, 'layout tile') .. ' didn\'t go where asked.') end
end

------------------------------------------------------------------ 12. executor page

local function page()
  local pages = {}
  local function another()
    local n = space('Page', 1, 1, true)
    -- Each is named Starter, and a name that's taken gets the next number.
    store('Page', n, 'Starter')
    pages[#pages + 1] = n
    return n
  end
  local n = another()
  local wrong, put1 = {}, 0
  local function on(p, e, ref, key, fader)
    run('Assign ' .. ref .. ' At Page ' .. p .. '.' .. e)
    -- One executor at a time: asking for a range of them hangs onPC.
    local x = find('Page ' .. p .. '.' .. e)
    if x == nil or field(x, 'Object') == nil then wrong[#wrong + 1] = p .. '.' .. e return false end
    if key then put(x, 'KeyPress', key) end
    if fader then put(x, 'Fader', fader) end
    put1 = put1 + 1
    return true
  end
  local e = 201
  if S.main then on(n, e, 'Sequence ' .. S.main, 'Go+', 'Master') e = e + 1 end
  -- A master for each main group: all of them, each kind of light, and the
  -- wired and the wireless. Its key selects the group.
  local masters, said = {}, {}
  if B.masters ~= false then
    if S.rig and S.rig.group then masters[1] = { S.rig.group, 'All' } end
    for _, k in ipairs(kinds) do if k.group then masters[#masters + 1] = { k.group, k.label } end end
    local L = S.links or {}
    if L.wired then masters[#masters + 1] = { L.wired, 'Wired' } end
    if L.wireless then masters[#masters + 1] = { L.wireless, 'Wireless' } end
  end
  -- A master only holds its lights back once the group has a master mode,
  -- and an executor gives a new group whatever the show prefers: Positive on
  -- onPC 2.5.1.1, where the highest master wins, so with All at full no other
  -- master would do a thing. Scaling lets a light under two masters take
  -- both. Negative (the lowest wins) is for a console with no Scaling.
  local function mastering(group)
    local g = inPool('Group', group)
    for _, mode in ipairs({ 'Scaling', 'Negative' }) do
      put(g, 'Mode', mode)
      if shown(g, 'Mode') == mode then return mode end
    end
  end
  local p, modes, dead = n, {}, {}
  for _, m in ipairs(masters) do
    if e > 215 then p = another() e = 201 end
    if on(p, e, 'Group ' .. m[1], 'SelectFixtures', 'Master') then
      said[#said + 1] = m[2]
      local mode = mastering(m[1])
      if mode then modes[mode] = true else dead[#dead + 1] = m[2] end
    end
    e = e + 1
  end
  if #dead > 0 then bad('Masters that wouldn\'t take a master mode, so their faders do nothing yet: ' .. list(dead) .. '. Set Mode to Scaling or Negative in each group\'s settings.') end
  local at1 = 101
  for _, x in ipairs(S.fx or {}) do
    if x.sequence and at1 <= 115 then on(n, at1, 'Sequence ' .. x.sequence, 'Toggle') at1 = at1 + 1
    elseif x.sequence and at1 <= 115 + 15 then on(n, at1 + 185, 'Sequence ' .. x.sequence, 'Toggle') at1 = at1 + 1 end
  end
  local where = (#pages > 1 and 'pages ' or 'page ') .. (#pages == 2 and pages[1] .. ' and ' .. pages[2] or list(pages))
  if put1 == 0 then skip('Executors: there were no sequences or groups to put on ' .. where .. '.') return end
  if #wrong > 0 then bad('Executors that stayed empty: ' .. list(wrong) .. '.') end
  local told = {}
  if S.main then told[#told + 1] = 'the main sequence on 201' end
  if #said > 0 then
    told[#told + 1] = 'a master for ' .. list(said, 12) .. ' on the faders from ' .. (S.main and 202 or 201)
      .. (modes.Scaling and ' (Scaling: a light under two of them takes both)' or modes.Negative and ' (Negative: the lowest one over a light wins)' or '')
  end
  if at1 > 101 then told[#told + 1] = 'effects on the keys from 101' end
  done(plural(put1, 'executor') .. ' on ' .. where .. (#told > 0 and ': ' .. table.concat(told, ', ') or '') .. '.')
end

------------------------------------------------------------------ 13. DMX output

local protocols = {
  sacn = { node = 'sACN', list = 'sACNDataCollect', uni = 'sACNUniverse', mode = 'Output Multicast', said = 'sACN' },
  artnet = { node = 'ArtNet', list = 'ArtNetDataCollect', uni = 'Art-NetAbsolute', mode = 'Auto', said = 'Art-Net' },
}
local function yes(h, k) local v = (shown(h, k) or ''):lower() return v == 'yes' or v == 'on' or v == 'true' or v == '1' end

-- The DMX sockets on the back of this console, in order: A, B, C... with the
-- universe each one carries. Only the ones that send. A station has them
-- under Output Configuration, and ours is the one the network calls Local.
local function sockets()
  local mine = {}
  for _, kind in ipairs(children(field(field(Root(), 'MANetSocket'), 'HostTypes'))) do
    for _, s in ipairs(children(kind)) do if shown(s, 'Location') == 'Local' then mine[#mine + 1] = s end end
  end
  local stations = {}
  for _, kind in ipairs(children(field(field(Root(), 'DeviceConfigurations'), 'OutputStations'))) do
    for _, s in ipairs(children(kind)) do stations[#stations + 1] = s end
  end
  -- By address first. A name only counts when one station has it: an onPC
  -- can list a dozen under its computer's name.
  local own, named = nil, {}
  for _, s in ipairs(stations) do
    for _, m in ipairs(mine) do
      local ip = shown(s, 'IP')
      if ip and ip ~= '' and ip == shown(m, 'IP') then own = own or s end
      if name(s) ~= '' and name(s) == name(m) then named[#named + 1] = s end
    end
  end
  if own == nil and #named == 1 then own = named[1] end
  if own == nil and #stations == 1 then own = stations[1] end
  if own == nil then return nil end
  local out = {}
  for _, c in ipairs(children(own)) do
    local count = numeric(c, 'XLRPortCount') or 0
    for i = 1, math.min(count, 8) do
      local letter = string.char(64 + i)
      local mode = (shown(c, 'Mode' .. letter) or ''):lower()
      -- A socket set to RDM sends its universe as well.
      if mode == '' or mode == 'out' or mode == 'rdm' then out[#out + 1] = { cfg = c, key = 'XLR' .. letter, letter = letter, uni = numeric(c, 'XLR' .. letter) } end
    end
  end
  return out
end

-- Universes that also come out of the console's own sockets. A socket always
-- carries some universe (onPC 2.5.1.1 won't take none), so a free one is one
-- whose universe has no lights on it and isn't wanted here. One that already
-- carries a wanted universe is left, the rest take the free ones in order,
-- and a socket whose universe has lights on it is never taken.
local function onSockets(want)
  if #want == 0 then return end
  local all = sockets()
  if all == nil or #all == 0 then
    log('Note: the console ' .. (all == nil and 'wouldn\'t show its own DMX sockets' or 'has no DMX sockets that send') .. ', so universe ' .. list(want, 12) .. ' ' .. (#want == 1 and 'is' or 'are') .. ' left for you: Menu, Output Configuration.')
    return
  end
  local lit, wanted = {}, {}
  local okPatch, now = pcall(readPatch, live())
  -- Without the patch there's no telling which sockets are in use.
  if not okPatch and now == 'Stopped.' then error(now, 0) end
  local known = okPatch or S.before ~= nil
  for _, at in ipairs(okPatch and now.starts or (S.before or {}).starts or {}) do lit[at // 512 + 1] = true end
  for _, r in ipairs(rows) do
    for _, u in ipairs(r.ok and r.units or {}) do
      local first = u.at and absolute(u.at)
      if first then lit[first // 512 + 1] = true end
    end
  end
  for _, n in ipairs(want) do wanted[n] = true end
  local carries, free = {}, {}
  for _, s in ipairs(all) do
    if s.uni and wanted[s.uni] and not carries[s.uni] then carries[s.uni] = s
    elseif known and not (s.uni and s.uni > 0 and lit[s.uni]) then free[#free + 1] = s end
  end
  local there, set, left = {}, {}, {}
  for _, n in ipairs(want) do
    if carries[n] then there[#there + 1] = n .. ' on ' .. carries[n].letter
    elseif #free > 0 then
      local s = table.remove(free, 1)
      local was = s.uni
      put(s.cfg, s.key, n)
      if numeric(s.cfg, s.key) == n then
        set[#set + 1] = n .. ' on ' .. s.letter .. (was and was > 0 and ' (it had ' .. was .. ', with nothing on it)' or '')
        s.uni = n
      else bad('DMX socket ' .. s.letter .. ' wouldn\'t take universe ' .. n .. ' (it reads ' .. tostring(shown(s.cfg, s.key)) .. '). Set it in Menu, Output Configuration.') end
    else left[#left + 1] = tostring(n) end
  end
  if #set > 0 then done('The console\'s DMX sockets: universe ' .. list(set, 8) .. '.') end
  if #there > 0 then skip('The console\'s DMX sockets had universe ' .. list(there, 8) .. ' already.') end
  if #left > 0 and not known then
    log('Note: the console wouldn\'t show its patch, so no DMX socket was changed and universe ' .. list(left, 12) .. ' ' .. (#left == 1 and 'has' or 'have') .. ' none. Set them in Menu, Output Configuration.')
  elseif #left > 0 then
    local busy = {}
    for _, s in ipairs(all) do
      if s.uni and not wanted[s.uni] then busy[#busy + 1] = s.letter .. ' (universe ' .. s.uni .. ')' end
    end
    log('Note: no DMX socket here for universe ' .. list(left, 12) .. '. This console has ' .. plural(#all, 'socket') .. ' that send'
      .. (#busy > 0 and ', and ' .. list(busy) .. ' ' .. (#busy == 1 and 'carries' or 'carry') .. ' a universe with lights on. Change that in Menu, Output Configuration if you want it' or '')
      .. '. ' .. (#left == 1 and 'It still goes' or 'They still go') .. ' out on the network if set to.')
  end
end

local function output()
  local O = R.output or {}
  local root = field(field(Root(), 'DeviceConfigurations'), 'DMXProtocols')
  local runs, wired, radio, named = {}, {}, {}, 0
  local names = children(field(live(), 'DmxUniverses'))
  table.sort(R.universes or {}, function(a, b) return a.n < b.n end)
  for _, u in ipairs(R.universes or {}) do
    -- A name given in the app always goes in. A band's name only takes the
    -- place of the console's own "DmxUniverse 7", never of one the template has.
    local band = clean(u.band or '', 40)
    local label = clean(u.name or '', 40)
    local h = names[u.n]
    if h ~= nil then
      local now = name(h):lower():gsub('%s', '')
      local plain = now == '' or now == 'dmxuniverse' .. u.n or now == 'universe' .. u.n
      if label ~= '' then label = clean(label .. (u.link == 'wireless' and band == '' and ' Wireless' or ''), 40)
      elseif band ~= '' then label = plain and band or ''
      elseif u.link == 'wireless' then label = plain and 'Wireless' or '' end
      if label ~= '' and name(h) ~= label then put(h, 'Name', label) named = named + 1 end
    end
    if u.link == 'wireless' then radio[#radio + 1] = u.n .. (u.box and u.box ~= '' and band == '' and ' (' .. clean(u.box, 30) .. ')' or '') end
    if u.socket or u.out == 'port' then wired[#wired + 1] = u.n end
    if protocols[u.out] then
      -- One line for universes that run on, and a new one for each band, so
      -- a line the template has in one band's way stops only that band.
      local r = runs[#runs]
      if r and r.out == u.out and r.band == band and r.from + r.count == u.n and r.to + r.count == u.to then r.count = r.count + 1
      else runs[#runs + 1] = { out = u.out, band = band, from = u.n, to = u.to, count = 1 } end
    end
  end
  if named > 0 then done(plural(named, 'universe') .. ' named.') end
  if #radio > 0 then log('Note: universes for the wireless transmitters: ' .. list(radio, 20) .. '.') end
  local okSockets, whySockets = pcall(onSockets, wired)
  if not okSockets then
    if whySockets == 'Stopped.' then error(whySockets, 0) end
    bad('The console\'s DMX sockets: ' .. tostring(whySockets) .. '.')
  end
  local used, sending = {}, false
  for _, r in ipairs(runs) do
    local P = protocols[r.out]
    local ok, why = pcall(function()
      local node = field(root, P.node)
      local all = field(node, P.list)
      if all == nil then halt('the console wouldn\'t show its ' .. P.said .. ' settings') end
      for _, e in ipairs(children(all)) do
        local from, count, to = numeric(e, 'LocalUniverse'), numeric(e, 'Amount'), numeric(e, P.uni)
        if from and count and to then
          local covers = from <= r.from and from + count >= r.from + r.count and to - from == r.to - r.from
          if covers and (yes(e, 'Enabled') or not O.live) then r.there = e
          elseif not yes(e, 'Enabled') then -- a line that's off is in nobody's way
          elseif from < r.from + r.count and r.from < from + count then halt('universe ' .. spanText(from, from + count - 1) .. ' already goes out as ' .. P.said .. ' ' .. spanText(to, to + count - 1) .. ', so that was left as it is')
          elseif to < r.to + r.count and r.to < to + count then halt(P.said .. ' ' .. spanText(to, to + count - 1) .. ' is already used by universe ' .. spanText(from, from + count - 1)) end
        end
      end
      local what = r.band ~= '' and ' (' .. r.band .. ')' or ''
      if r.there then
        skip(P.said .. ' for universe ' .. spanText(r.from, r.from + r.count - 1) .. what .. ' was set up already.')
        used[r.out] = true
        -- The show's own line, on, with the protocol on: it's going out now.
        if yes(r.there, 'Enabled') and yes(node, 'Out') then sending = true end
        return
      end
      local e = all:Append()
      if e == nil then halt('the console wouldn\'t add a line to its ' .. P.said .. ' settings') end
      put(e, 'Enabled', 'No')
      for _, x in ipairs({ { 'LocalUniverse', r.from }, { 'Amount', r.count }, { P.uni, r.to } }) do
        put(e, x[1], tostring(x[2]))
        if numeric(e, x[1]) ~= x[2] then halt(x[1] .. ' reads ' .. tostring(shown(e, x[1])) .. ', not ' .. x[2] .. '. That line is switched off') end
      end
      put(e, 'Mode', P.mode)
      if O.live then put(e, 'Enabled', 'Yes') end
      used[r.out] = true
      done(P.said .. ' ' .. spanText(r.to, r.to + r.count - 1) .. ' from universe ' .. spanText(r.from, r.from + r.count - 1) .. what .. (O.live and '.' or ', switched off for now.'))
    end)
    if not ok then
      if why == 'Stopped.' then error(why, 0) end
      bad('DMX output, universe ' .. spanText(r.from, r.from + r.count - 1) .. ': ' .. tostring(why) .. '.')
    end
  end
  for _, k in ipairs({ 'sacn', 'artnet' }) do
    if used[k] and O.live then
      local node = field(root, protocols[k].node)
      put(node, 'Out', 'Yes')
      if yes(node, 'Out') then done(protocols[k].said .. ' output is on.') else bad(protocols[k].said .. ' output didn\'t switch on. Do it in Menu, DMX Protocols.') end
    end
  end
  if next(used) and not O.live then
    if sending then log('Note: the network lines this show already had are still sending. Any new ones are switched off: enable them in Menu, DMX Protocols.')
    else log('Note: nothing is being sent over the network yet. When you\'re on the show network, enable the lines and Output in Menu, DMX Protocols.') end
  end
  -- A plain Load Show brings the show and leaves the console's outputs as they are.
  if next(used) or #wired > 0 then log('Note: on another console, tick Output Stations and DMX Protocols when you load this show, or its DMX sockets and network lines stay as that console has them.') end
  -- A console only sends the universes its hardware has parameters for.
  rest(0.3)
  local refused = {}
  for _, u in ipairs(R.universes or {}) do
    local g = names[u.n] ~= nil and shown(names[u.n], 'Granted')
    if g == 'No' or g == 'false' then refused[#refused + 1] = tostring(u.n) end
  end
  if #refused > 0 then log('Note: the console says it has no parameters to send universe ' .. list(refused, 24) .. '. onPC needs MA hardware connected for that.') end
end

------------------------------------------------------------------ the whole job

local steps = {}
local function step(on, what, fn) if on then steps[#steps + 1] = { what, fn } end end
step(B.appearances ~= false and (B.presets or B.macros), 'Making colour tiles', appearances)
step(B.groups, 'Making groups', groups)
step(B.matricks, 'Making MAtricks', matricks)
local P = B.presets == true and { dimmer = true, colour = true, position = true, beam = true } or B.presets or {}
step(P.dimmer, 'Making dimmer presets', dimmerPresets)
step(P.colour, 'Making colour presets', colourPresets)
step(P.position, 'Making position presets', positionPresets)
step(P.beam, 'Making beam presets', beamPresets)
step(B.phasers, 'Making effects', phasers)
step(B.bitmaps, 'Making bitmaps', bitmaps)
step(B.sequences, 'Making sequences', sequences)
step(B.macros, 'Making macros', macros)
step(B.layout, 'Drawing layouts', layouts)
step(B.pages, 'Filling an executor page', page)
-- No lights yet: only the universes are set up, and that's a job too.
local bare = #rows == 0
if bare then steps = {} end
-- Checking, saving, reading what they can do and saving again always happen.
parts = 4 + (B.patch and not bare and 2 or 0) + #steps + (B.output and 1 or 0)

-- 1. Checks. Any problem here stops the job with the show untouched.
progress(0, 'Checking')
rest(0)
checks()

-- 2. Save under the new name, so the template itself is never changed.
partNo = 1
progress(1, 'Saving')
if newName ~= '' then saveAs() elseif home ~= '' then
  local ok = pcall(save)
  if ok then done('Saved ' .. home .. ' as it was, before adding anything.') else log('Note: the console didn\'t confirm a save before starting.') end
end

partNo = 2
local ok, why = pcall(function()
  if bare then
    if not B.output then halt('There are no fixtures in the list, and setting up DMX output is switched off, so there was nothing to do.') end
    log('Note: no fixtures in the list yet, so only the universes are set up.')
    part('Setting up DMX output', output)
    return
  end
  if B.patch then
    part('Importing fixture types', importTypes)
    if not part('Patching', patchRig) then
      leavePatch()
      -- Whatever did go in is still worth the rest.
      local now = readPatch(live())
      for _, r in ipairs(rows) do
        local there = {}
        for _, u in ipairs(r.units) do if now.ids[u.id] then there[#there + 1] = u end end
        r.units, r.ok = there, #there > 0
      end
    end
    local any = false
    for _, r in ipairs(rows) do any = any or r.ok end
    if not any then halt('None of the fixtures could be patched, so nothing else was made. The log says why.') end
  end
  part('Reading what the fixtures can do', abilities)
  gather()
  if #kinds == 0 and #steps > 0 then halt('There are no fixtures to work with.') end

  if #steps > 0 then
    run('Preview On')
    if not untilTrue(inPreview, 3) then halt('The console wouldn\'t go into Preview, so nothing was programmed. The patch is done.') end
    local fine, e = pcall(function()
      wipe()
      for _, s in ipairs(steps) do part(s[1], s[2]) end
    end)
    -- Out of Preview whatever happened, leaving it empty.
    if inPreview() then pcall(Cmd, 'ClearAll') pcall(Cmd, 'Grid 0/0/0') end
    pcall(Cmd, 'Preview Off')
    for _ = 1, 20 do if not inPreview() then break end wait(0.1) end
    if inPreview() then bad('The console is still in Preview. Turn Preview off on it.') end
    if not fine then error(e, 0) end
  end
  if B.output then part('Setting up DMX output', output) end
end)

-- Last, keep what was made, even if something above went wrong or someone
-- pressed Stop.
stopped = nil
progress(parts - 1, 'Saving')
local kept = pcall(function()
  wait(0.3)
  if home ~= '' or newName ~= '' then save() else halt('no name') end
end)
if kept then done('Saved ' .. showName() .. '.') else bad('The show isn\'t saved yet. Save it on the console.') end
if not ok then error(why, 0) end
progress(parts, 'Finished')

local out = 'Made ' .. plural(S.made, 'thing')
if S.problems > 0 then out = out .. ', with ' .. plural(S.problems, 'problem') .. ' to look at' else out = 'All done' end
if S.skipped > 0 then out = out .. ', ' .. S.skipped .. ' skipped' end
return out .. '.'
end

return build

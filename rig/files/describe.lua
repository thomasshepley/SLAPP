-- TitanDeck: what is in the show that's open, as one table. It only reads:
-- no commands, nothing selected, nothing stored, nothing exported.
return function(pause)
  pause = pause or function() end
  local function try(f, ...) local ok, v = pcall(f, ...) if ok then return v end end
  local function kids(h) return h ~= nil and try(function() return h:Children() end) or {} end
  local function field(h, k) if h == nil then return nil end return try(function() return h[k] end) end
  local function shown(h, k)
    if h == nil then return nil end
    local v = try(function() return (h:Get(k, Enums.Roles.Display)) end)
    if v == nil then v = field(h, k) end
    if v ~= nil and v ~= '' then return tostring(v):sub(1, 160) end
  end
  local function name(h) local n = field(h, 'name') return n ~= nil and tostring(n):sub(1, 80) or nil end
  local function no(h) return tonumber(field(h, 'no')) end
  local function class(h) return try(function() return h:GetClass() end) end
  local seen = 0
  local function tick() seen = seen + 1 if seen % 200 == 0 then pause() end end
  -- Up to so many of a pool, and how many there were.
  local function each(h, most, f)
    local all, out = kids(h), {}
    for i, c in ipairs(all) do
      if i > most then break end
      out[#out + 1] = f(c)
      tick()
    end
    return { count = #all, list = out }
  end
  local pool = try(DataPool)
  local live = field(try(ShowData), 'LivePatch')
  local D = { made = 'TitanDeck describe 1' }
  D.console = { version = try(Version), host = try(HostType), sub = try(HostSubType),
    show = shown(field(try(Root), 'MANetSocket'), 'ShowFile') }

  -- The patch: types with the modes in use, and every fixture.
  D.types = each(field(live, 'FixtureTypes'), 300, function(t)
    local modes = {}
    for _, m in ipairs(kids(field(t, 'DMXModes'))) do modes[#modes + 1] = name(m) end
    return { name = name(t), maker = shown(t, 'Manufacturer'), modes = modes }
  end)
  local fixtures, more = {}, 0
  local function walk(holder, depth)
    for _, f in ipairs(kids(holder)) do
      if class(f) == 'Fixture' then
        if #fixtures < 3000 then
          fixtures[#fixtures + 1] = { id = shown(f, 'FID'), cid = shown(f, 'CID'), kind = shown(f, 'IDType'), name = name(f), type = shown(f, 'FixtureType'),
            mode = shown(f, 'Mode'), patch = shown(f, 'Patch'), depth = depth > 0 and depth or nil }
        else more = more + 1 end
        tick()
        walk(f, depth + 1)
      end
    end
  end
  local stages = {}
  for _, s in ipairs(kids(field(live, 'Stages'))) do stages[#stages + 1] = name(s) walk(field(s, 'Fixtures'), 0) end
  D.stages, D.fixtures, D.fixturesLeftOut = stages, fixtures, more > 0 and more or nil

  -- Universes with a name of their own.
  local unis = {}
  for i, u in ipairs(kids(field(live, 'DmxUniverses'))) do
    local n = name(u) or ''
    local plain = n:lower():gsub('%s', '')
    if plain ~= '' and plain ~= 'dmxuniverse' .. i and plain ~= 'universe' .. i and #unis < 200 then unis[#unis + 1] = { n = i, name = n } end
  end
  D.universes = unis

  -- How it leaves the console.
  local out = { stations = {}, lines = {} }
  local dc = field(try(Root), 'DeviceConfigurations')
  for _, kind in ipairs(kids(field(dc, 'OutputStations'))) do
    for _, s in ipairs(kids(kind)) do
      for _, c in ipairs(kids(s)) do
        local sockets = {}
        for i = 1, math.min(tonumber(shown(c, 'XLRPortCount')) or 0, 8) do
          local l = string.char(64 + i)
          sockets[#sockets + 1] = l .. ' ' .. tostring(shown(c, 'Mode' .. l)) .. ' ' .. tostring(shown(c, 'XLR' .. l))
        end
        if #out.stations < 40 then out.stations[#out.stations + 1] = { kind = name(kind), name = name(s), ip = shown(s, 'IP'), type = shown(c, 'Type'), sockets = sockets } end
      end
    end
  end
  for _, p in ipairs({ { 'sACN', 'sACNDataCollect', 'sACNUniverse' }, { 'Art-Net', 'ArtNetDataCollect', 'ArtNetUniverse' } }) do
    local node = field(field(dc, 'DMXProtocols'), p[1]) or kids(field(dc, 'DMXProtocols'))[p[1] == 'sACN' and 2 or 1]
    out[p[1] .. ' on'] = shown(node, 'Out')
    for _, l in ipairs(kids(field(node, p[2]))) do
      if #out.lines < 200 then
        out.lines[#out.lines + 1] = { kind = p[1], name = name(l), from = shown(l, 'LocalUniverse'), amount = shown(l, 'Amount'), to = shown(l, p[3]), mode = shown(l, 'Mode'), on = shown(l, 'Enabled') }
      end
    end
  end
  D.output = out

  -- The pools.
  D.groups = each(field(pool, 'Groups'), 2000, function(g)
    local data = field(g, 'SelectionData')
    return { no = no(g), name = name(g), lights = data and #data or nil, mode = shown(g, 'Mode'), master = try(function() return g:GetFader({ token = 'FaderMaster' }) end) }
  end)
  local presets = {}
  for _, p in ipairs(kids(field(pool, 'PresetPools'))) do
    local list = each(p, 1000, function(x) return { no = no(x), name = name(x) } end)
    if list.count > 0 then presets[#presets + 1] = { pool = no(p), name = name(p), count = list.count, list = list.list } end
  end
  D.presets = presets
  D.sequences = each(field(pool, 'Sequences'), 500, function(s)
    local cues = each(s, 200, function(c) return { no = shown(c, 'No') or no(c), name = name(c) } end)
    return { no = no(s), name = name(s), cues = cues.count, list = cues.list }
  end)
  D.macros = each(field(pool, 'Macros'), 1000, function(m)
    local lines = {}
    for i, l in ipairs(kids(m)) do if i <= 40 then lines[#lines + 1] = shown(l, 'Command') or '' end end
    return { no = no(m), name = name(m), lines = lines }
  end)
  D.pages = each(field(pool, 'Pages'), 200, function(p)
    local execs = each(p, 400, function(x)
      local o = field(x, 'Object')
      return { no = no(x), holds = o ~= nil and name(o) or nil, class = o ~= nil and class(o) or nil, fader = shown(x, 'Fader'), key = shown(x, 'KeyPress') }
    end)
    return { no = no(p), name = name(p), executors = execs.list }
  end)
  D.layouts = each(field(pool, 'Layouts'), 300, function(l) return { no = no(l), name = name(l), elements = #kids(l) } end)
  local function names(h, most) return each(h, most or 500, function(x) return { no = no(x), name = name(x) } end) end
  D.matricks = names(field(pool, 'MAtricks'))
  D.worlds = names(field(pool, 'Worlds'))
  D.filters = names(field(pool, 'Filters'))
  D.timecodes = names(field(pool, 'Timecodes'))
  D.timers = names(field(pool, 'Timers'))
  D.plugins = names(field(pool, 'Plugins'))
  D.views = names(field(pool, 'Views'))
  D.appearances = names(field(try(ShowData), 'Appearances'), 1000)
  D.objects = seen
  return D
end

-- TitanDeck Show Reader: what is in the show that's open, as one table, for
-- the app to show and share. It only reads. No command is run, nothing is
-- selected, stored, exported or changed, and no values are read out of
-- presets or cues: names, numbers and how things are set up.
-- pause() lets the console breathe; note(done, of, text) says how far it is.
return function(pause, note)
  pause = pause or function() end
  note = note or function() end
  local function try(f, ...) local ok, v = pcall(f, ...) if ok then return v end end
  local function kids(h) return h ~= nil and try(function() return h:Children() end) or {} end
  local function field(h, k) if h == nil then return nil end return try(function() return h[k] end) end
  local function shown(h, k, most)
    if h == nil then return nil end
    local v = try(function() return (h:Get(k, Enums.Roles.Display)) end)
    if v == nil then v = field(h, k) end
    if v == nil then return nil end
    v = tostring(v):gsub('^%s+', ''):gsub('%s+$', '')
    if v ~= '' then return v:sub(1, most or 120) end
  end
  local function name(h) local n = field(h, 'name') return n ~= nil and tostring(n):sub(1, 80) or nil end
  local function no(h) return tonumber(field(h, 'no')) or tonumber(field(h, 'No')) end
  local function class(h) return try(function() return h:GetClass() end) end
  local function on(h, k) local v = shown(h, k) if v == 'Yes' then return true elseif v == 'No' then return false end return v end
  local seen, last = 0, os.clock()
  local function tick()
    seen = seen + 1
    if seen % 25 == 0 and os.clock() - last > 0.02 then pause() last = os.clock() end
  end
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
  local function names(h, most) return each(h, most or 500, function(x) return { no = no(x), name = name(x) } end) end
  local STEPS, step = 9, 0
  local function say(text) step = step + 1 note(step, STEPS, text) pause() end

  local pool = try(DataPool)
  local data = try(ShowData)
  local root = try(Root)
  local live = field(data, 'LivePatch')
  local D = { made = 'TitanDeck Show Reader 1' }
  D.console = { version = try(Version), host = try(HostType), sub = try(HostSubType),
    show = shown(field(root, 'MANetSocket'), 'ShowFile') }

  say('Reading the patch')
  -- The fixture types, with the modes that are used.
  D.types = each(field(live, 'FixtureTypes'), 400, function(t)
    local modes = {}
    for _, m in ipairs(kids(field(t, 'DMXModes'))) do
      local used = tonumber(shown(m, 'Used')) or 0
      if used > 0 and #modes < 12 then modes[#modes + 1] = { name = name(m), used = used, channels = tonumber(shown(m, 'TotalFootprint')) } end
    end
    return { name = name(t), maker = shown(t, 'Manufacturer'), short = shown(t, 'ShortName'), used = tonumber(shown(t, 'Used')), modes = modes }
  end)
  local fixtures, more = {}, 0
  local function walk(holder, depth)
    for _, f in ipairs(kids(holder)) do
      if class(f) == 'Fixture' then
        if #fixtures < 4000 then
          fixtures[#fixtures + 1] = { id = tonumber(shown(f, 'FID')), cid = tonumber(shown(f, 'CID')), kind = shown(f, 'IDType'), name = name(f),
            type = shown(f, 'FixtureType'), mode = shown(f, 'Mode'), patch = shown(f, 'Patch'), inside = depth > 0 and depth or nil }
        else more = more + 1 end
        tick()
        if depth < 6 then walk(f, depth + 1) end
      end
    end
  end
  local stages = {}
  for _, s in ipairs(kids(field(live, 'Stages'))) do stages[#stages + 1] = name(s) walk(field(s, 'Fixtures'), 0) end
  D.stages, D.fixtures, D.fixturesLeftOut = stages, fixtures, more > 0 and more or nil

  say('Reading the universes and outputs')
  -- Universes with a name of their own, or something on them.
  local unis = {}
  for i, u in ipairs(kids(field(live, 'DmxUniverses'))) do
    local n = name(u) or ''
    local plain = n:lower():gsub('%s', '')
    local used = tonumber(shown(u, 'Used')) or 0
    local own = plain ~= '' and plain ~= 'dmxuniverse' .. i and plain ~= 'universe' .. i
    if (own or used > 0) and #unis < 1024 then unis[#unis + 1] = { n = i, name = own and n or nil, used = used > 0 and used or nil } end
    if i % 64 == 0 then tick() end
  end
  D.universes = unis
  -- How it leaves the console.
  local out = { stations = {}, lines = {} }
  local dc = field(root, 'DeviceConfigurations')
  for _, kind in ipairs(kids(field(dc, 'OutputStations'))) do
    for _, s in ipairs(kids(kind)) do
      for _, c in ipairs(kids(s)) do
        local sockets = {}
        for i = 1, math.min(tonumber(shown(c, 'XLRPortCount')) or 0, 8) do
          local l = string.char(64 + i)
          sockets[#sockets + 1] = { socket = l, mode = shown(c, 'Mode' .. l), universe = tonumber(shown(c, 'XLR' .. l)) }
        end
        if #out.stations < 40 then out.stations[#out.stations + 1] = { kind = name(kind), name = name(s), ip = shown(s, 'IP'), type = shown(c, 'Type'), sockets = sockets } end
      end
    end
  end
  for _, p in ipairs({ { 'sACN', 'sACNDataCollect', 'sACNUniverse' }, { 'Art-Net', 'ArtNetDataCollect', 'ArtNetUniverse' } }) do
    local node = field(field(dc, 'DMXProtocols'), p[1])
    if p[1] == 'Art-Net' then node = node or field(field(dc, 'DMXProtocols'), 'ArtNet') or field(field(dc, 'DMXProtocols'), 'Art-Net') end
    if node ~= nil then out[p[1] == 'sACN' and 'sacnOn' or 'artnetOn'] = on(node, 'Out') end
    for _, l in ipairs(kids(field(node, p[2]))) do
      if #out.lines < 300 then
        out.lines[#out.lines + 1] = { kind = p[1], name = name(l), from = tonumber(shown(l, 'LocalUniverse')), amount = tonumber(shown(l, 'Amount')),
          to = shown(l, p[3]), mode = shown(l, 'Mode'), on = on(l, 'Enabled'), priority = tonumber(shown(l, 'Priority')) }
      end
    end
  end
  D.output = out

  say('Reading the groups')
  D.groups = each(field(pool, 'Groups'), 2000, function(g)
    local picked = field(g, 'SelectionData')
    return { no = no(g), name = name(g), lights = picked and #picked or nil, mode = shown(g, 'Mode'),
      master = try(function() return g:GetFader({ token = 'FaderMaster' }) end) }
  end)

  say('Reading the presets')
  local presets = {}
  for _, p in ipairs(kids(field(pool, 'PresetPools'))) do
    local list = each(p, 1500, function(x) return { no = no(x), name = name(x), mode = shown(x, 'PresetMode') } end)
    if list.count > 0 then presets[#presets + 1] = { pool = no(p), name = name(p), count = list.count, list = list.list } end
  end
  D.presets = presets

  say('Reading the sequences')
  D.sequences = each(field(pool, 'Sequences'), 600, function(s)
    local cues = each(s, 150, function(c) return { no = shown(c, 'No') or no(c), name = name(c), trig = shown(c, 'TrigType') } end)
    return { no = no(s), name = name(s), cues = cues.count, list = cues.list, priority = shown(s, 'Priority'), tracking = on(s, 'Tracking') }
  end)

  say('Reading the macros')
  D.macros = each(field(pool, 'Macros'), 1000, function(m)
    local lines = {}
    for i, l in ipairs(kids(m)) do if i <= 40 then lines[#lines + 1] = shown(l, 'Command', 200) or '' end end
    return { no = no(m), name = name(m), lines = lines }
  end)

  say('Reading the pages')
  D.pages = each(field(pool, 'Pages'), 200, function(p)
    local execs = each(p, 400, function(x)
      local o = field(x, 'Object')
      return { no = no(x), holds = o ~= nil and name(o) or nil, kind = o ~= nil and class(o) or nil, fader = shown(x, 'Fader'), key = shown(x, 'KeyPress'),
        width = tonumber(shown(x, 'Width')), height = tonumber(shown(x, 'Height')) }
    end)
    return { no = no(p), name = name(p), executors = execs.list }
  end)

  say('Reading the layouts')
  D.layouts = each(field(pool, 'Layouts'), 300, function(l)
    local all = kids(l)
    local elements = {}
    for i, e in ipairs(all) do
      if i > 200 then break end
      elements[#elements + 1] = { kind = shown(e, 'AssignType'), holds = shown(e, 'Object'), x = tonumber(shown(e, 'PosX')), y = tonumber(shown(e, 'PosY')),
        w = tonumber(shown(e, 'Width')), h = tonumber(shown(e, 'Height')), does = shown(e, 'Action') }
      tick()
    end
    return { no = no(l), name = name(l), count = #all, elements = elements }
  end)

  say('Reading the rest')
  D.matricks = names(field(pool, 'MAtricks'))
  D.worlds = names(field(pool, 'Worlds'))
  D.filters = names(field(pool, 'Filters'))
  D.timecodes = names(field(pool, 'Timecodes'))
  D.timers = names(field(pool, 'Timers'))
  D.plugins = names(field(pool, 'Plugins'))
  D.quickeys = names(field(pool, 'Quickeys'))
  D.configurations = names(field(pool, 'Configurations'))
  D.appearances = names(field(data, 'Appearances'), 1000)
  D.tags = names(field(data, 'Tags'))
  D.scribbles = names(field(data, 'Scribbles'))
  D.dataPools = names(field(data, 'DataPools'), 50)
  D.userProfiles = names(field(data, 'UserProfiles'), 50)
  D.objects = seen
  return D
end

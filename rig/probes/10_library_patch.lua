-- timeout 150. Fixture library: folders, counts, one import, three fixtures one at a time, commit, read back.
local T = Enums.PathType
for _, k in ipairs{'GrandMA3Library', 'GrandMA2Library', 'UserFixtures', 'WorldServerLibrary', 'UserGdtfResources'} do
  local t0 = os.clock()
  local ok, l = pcall(function() return DirList(GetPath(T[k])) end)
  local ext = {}
  for _, f in ipairs(ok and l or {}) do local e = tostring(f.name):match('%.([^.]+)$') or '?' ext[e] = (ext[e] or 0) + 1 end
  P.log('library', k, GetPath(T[k]), 'files', ok and l and #l or 'none', ext, string.format('%.0f ms', (os.clock() - t0) * 1000))
end
P.try('grandMA2 names like "mac aura"', function()
  local t = {}
  for _, f in ipairs(DirList(GetPath(T.GrandMA2Library), '*mac aura*')) do t[#t + 1] = f.name end
  return t
end)
P.try('types before', function() return P.kids(ShowData().LivePatch.FixtureTypes) end)
P.try('stage before', function() return P.kids(ShowData().LivePatch.Stages[1].Fixtures) end)
P.log('modal before', GetTopModal and GetTopModal() or 'nil')

local steps, i = {}, 0
local function step(name, fn) steps[#steps + 1] = { name, fn } end
local function nxt()
  i = i + 1
  local s = steps[i]
  if not s then return end
  P.try(s[1], s[2])
  P.after(0.4, nxt)
end
local function import(file, lib)
  step('import ' .. file, function()
    local n = #Patch().FixtureTypes:Children() + 1
    return Cmd('Import ' .. n .. ' /File "' .. file .. '" /Path "' .. GetPath(T[lib]):gsub('\\', '/') .. '"')
  end)
end
local function dest() local d = CmdObj().Destination return d and d:ToAddr() end
step('cd Root', function() return Cmd('ChangeDestination Root'), dest() end)
step('cd Patch', function() return Cmd('ChangeDestination "ShowData"."Patch"'), dest() end)
step('cd FixtureTypes', function() return Cmd('ChangeDestination "FixtureTypes"'), dest() end)
import('generic@dimmer.pxml', 'GrandMA2Library')
import('martin@mac aura.pxml', 'GrandMA2Library')
step('types in the copy', function()
  local t = {}
  for n, f in ipairs(Patch().FixtureTypes:Children()) do t[n] = { f.name, f.Manufacturer, P.kids(f.DMXModes) } end
  return t
end)
step('cd Root', function() return Cmd('ChangeDestination Root'), dest() end)
step('cd Patch', function() return Cmd('ChangeDestination "ShowData"."Patch"'), dest() end)
step('cd Stages', function() return Cmd('ChangeDestination "Stages"'), dest() end)
step('cd Stage 1', function() return Cmd('ChangeDestination 1'), dest() end)
step('cd Fixtures', function() return Cmd('ChangeDestination "Fixtures"'), dest() end)
local function add(type_, fid, patch, name)
  step('add ' .. name, function()
    local ft
    for _, f in ipairs(Patch().FixtureTypes:Children()) do if f.name:lower() == type_ then ft = f end end
    if not ft then return 'no type ' .. type_ end
    local m = ft.DMXModes[1]
    return AddFixtures{ mode = m, amount = 1, fid = tostring(fid), name = name, patch = { patch } }, m.name
  end)
end
for n = 1, 5 do add('dimmer', n, '1.' .. string.format('%03d', 200 + n), 'Dim ' .. n) end
for n = 1, 3 do add('mac aura', 110 + n, '2.' .. string.format('%03d', 1 + (n - 1) * 20), 'Aura ' .. n) end
step('commit: cd Root', function() return Cmd('ChangeDestination Root'), dest() end)
step('wait', function() end)
step('read back', function()
  local t = {}
  for _, f in ipairs(ShowData().LivePatch.Stages[1].Fixtures:Children()) do
    t[#t + 1] = { f.name, f:Get('FID', 1), f:Get('Patch', 1), f:Get('FixtureType', 1), f:Get('Mode', 1) }
  end
  return t
end)
step('select them', function() local r = Cmd('Fixture 1 Thru 5') return r, SelectionCount() end)
step('clear', function() return Cmd('ClearAll'), SelectionCount(), tostring(GetTopModal and GetTopModal()) end)
nxt()

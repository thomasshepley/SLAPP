-- TitanDeck's console library for grandMA3 (sent by the app over boot.lua's
-- port, never installed in the show). It runs inside a Timer on the thread
-- that draws the console's screens, so: nothing here waits, every pass does a
-- small bounded amount of work, and every read of the console is guarded.
-- It never leaves a key held: a device that goes quiet for 12 seconds has its
-- held executors and MA key let go, and with no devices left it stops.
local D = ...
-- The app writes a fingerprint of this file here, so a console running an
-- older one gets this one.
local VERSION = 1
D.v = VERSION

------------------------------------------------------------------ helpers

local function try(f, ...)
  local ok, v = pcall(f, ...)
  if ok then return v end
end

local function field(h, k)
  if h == nil then return nil end
  return try(function() return h[k] end)
end

-- A property as the console's own editors show it. The brackets matter: Get
-- can return no value at all, which isn't the same as nil to Lua.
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

local function child(h, i)
  if h == nil then return nil end
  return try(function() return (h:Ptr(i)) end)
end

local function class(h)
  local c = h ~= nil and try(function() return h:GetClass() end)
  return c and tostring(c) or ''
end

local function number(h)
  return tonumber(field(h, 'no')) or tonumber(field(h, 'No'))
end

-- JSON, written here so that nothing depends on a library being present.
local escapes = { ['"'] = '\\"', ['\\'] = '\\\\', ['\n'] = '\\n', ['\r'] = '\\r', ['\t'] = '\\t' }
local function text(s)
  return '"' .. tostring(s):gsub('[%c"\\]', function(c) return escapes[c] or string.format('\\u%04x', c:byte()) end) .. '"'
end
local function json(v)
  local t = type(v)
  if t == 'number' then
    if v ~= v or v == math.huge or v == -math.huge then return 'null' end
    if v == math.floor(v) and math.abs(v) < 1e15 then return string.format('%d', v) end
    return string.format('%.4g', v)
  elseif t == 'boolean' then return tostring(v)
  elseif t == 'table' then
    local out = {}
    if v[1] ~= nil or next(v) == nil then
      for i = 1, #v do out[i] = json(v[i]) end
      return '[' .. table.concat(out, ',') .. ']'
    end
    local keys = {}
    for k in pairs(v) do keys[#keys + 1] = tostring(k) end
    table.sort(keys)
    for i, k in ipairs(keys) do out[i] = text(k) .. ':' .. json(v[k]) end
    return '{' .. table.concat(out, ',') .. '}'
  elseif v == nil then return 'null' end
  return text(v)
end
D.json = json
D.lib = { try = try, field = field, shown = shown, children = children, child = child, class = class, number = number }

-- '1.0000,0.5000,0.0000,1.0000' or 'FF7F00FF' to 'FF7F00'.
local function hex(s)
  if s == nil then return nil end
  s = tostring(s)
  local h = s:match('^#?(%x%x%x%x%x%x)%x?%x?$')
  if h then return h:upper() end
  local c = {}
  for n in s:gmatch('[-%d.]+') do c[#c + 1] = tonumber(n) end
  if #c < 3 then return nil end
  for i = 1, 3 do c[i] = math.floor(math.min(math.max(c[i], 0), 1) * 255 + 0.5) end
  return string.format('%02X%02X%02X', c[1], c[2], c[3])
end

local function colour(h)
  local a = field(h, 'Appearance')
  if type(a) == 'string' then a = nil end
  if a == nil then return nil end
  return hex(shown(a, 'BackRGBA')) or hex(field(a, 'BackRGBA'))
end

local function onOff(v)
  if v == nil then return nil end
  v = tostring(v):lower()
  if v == 'true' or v == 'yes' or v == 'on' or v == '1' then return true end
  if v == 'false' or v == 'no' or v == 'off' or v == '0' then return false end
end

------------------------------------------------------------------ reading

local function grand(name)
  return onOff(shown(field(field(field(ShowData(), 'Masters'), 'Grand'), name), 'FaderEnabled'))
end

local function running(o)
  if o == nil then return nil end
  local ok, v = pcall(function() return o:IsRunningPlayback() end)
  if not ok then ok, v = pcall(function() return o:HasActivePlayback() end) end
  if ok then return v == true end
end

local function level(h, token)
  local v = try(function() return h:GetFader({ token = token }) end)
  if type(v) == 'number' then return math.floor(v * 10 + 0.5) / 10 end
end

-- What's open over everything on the console's screen, if it's a question:
-- its words, and its buttons as { text, button }. Something to type into (an
-- encoder's calculator, a name) and the Add Window dialog aren't: keys go to
-- those, as on the console.
local typing = { NumericInput = true, TextInput = true }
local function question()
  local m = try(function() return (GetTopModal()) end)
  if m == nil or typing[class(m)] or field(m, 'name') == 'AddWindowDialog' then return nil end
  local words, buttons = {}, {}
  local function walk(o, depth)
    for _, c in ipairs(try(function() return o:UIChildren() end) or children(o)) do
      local kind = class(c)
      local t = tostring(field(c, 'Text') or ''):gsub('%s+', ' '):match('^ ?(.-) ?$')
      if t ~= '' and try(function() return c:IsVisible() end) ~= false then
        if kind == 'Button' then
          if not t:find('Defaults$') then buttons[#buttons + 1] = { text = t, button = c } end
        elseif kind == 'TitleButton' or not kind:find('Button$') then words[#words + 1] = t end
      end
      if depth > 0 then walk(c, depth - 1) end
    end
  end
  try(walk, m, 8)
  return words[1] and table.concat(words, ': ', 1, math.min(#words, 3)) or 'A question', buttons, m
end

local function status()
  local line = CmdObj()
  local ask, buttons = question()
  local answers
  if ask then
    answers = {}
    for i, b in ipairs(buttons) do answers[i] = b.text end
  end
  local out = {
    show = try(function() return tostring((Root().MANetSocket:Get('ShowFile'))) end),
    user = field(CurrentUser(), 'name'),
    profile = field(CurrentProfile(), 'name'),
    station = field(try(HostSubType), 'name') or tostring(try(HostSubType) or ''),
    version = tostring(try(Version) or ''),
    line = tostring(field(line, 'cmdtext') or ''),
    last = tostring(field(line, 'lastcommand') or ''),
    selected = tonumber(try(SelectionCount)) or 0,
    page = number(try(CurrentExecPage)) or 1,
    pageName = field(try(CurrentExecPage), 'name'),
    blind = grand('Blind'), highlight = grand('Highlight'), solo = grand('Solo'),
    ma = onOff(shown(Root(), 'MASTATE')),
    unsaved = try(NeedShowSave) and true or nil,
    keys = D.keyNote,
    ask = ask, answers = answers,
  }
  local preview = shown(field(CurrentProfile(), 'Environments'), 'ActiveEnvironment')
  out.preview = preview ~= nil and preview:lower():find('preview', 1, true) ~= nil or false
  return out
end

-- The encoder bar of display 1: which bank and page, and the attribute on
-- each encoder. Anything but plain attribute editing (the Color Picker, an
-- editor) is said to be so, never guessed at.
local function encoders()
  local grid = field(field(try(GetDisplayByIndex, 1), 'EncoderBarContainer'), 'EncoderBarGrid')
  if grid == nil then return { why = 'This console has no encoder bar on screen 1.' } end
  local selector = field(field(field(grid, 'EncoderBarBase'), 'EncoderBarContainer'), 'EncoderBankSelector')
  local bar, preset = field(grid, 'EncoderBar'), nil
  for i = 1, 8 do
    local c = child(bar, i)
    if c == nil then break end
    if class(c) == 'PresetBar' then preset = c end
  end
  if selector == nil or preset == nil then return { why = 'The encoders on screen 1 are doing something else right now.' } end
  local bankIndex = (tonumber(field(selector, 'SelectedItemValueI64')) or 0) + 1
  local pageIndex = (tonumber(field(field(field(preset, 'Options'), 'PageSelector'), 'SelectedItemValueI64')) or 0) + 1
  local pool = child(field(CurrentProfile(), 'EncoderBarPool'), 1)
  local banks = {}
  for i, b in ipairs(children(pool)) do banks[i] = { n = i, name = tostring(field(b, 'name') or i), pages = #children(b) } end
  local out = { banks = banks, bank = bankIndex, page = pageIndex, slots = {} }
  local context = field(preset, 'Context')
  if context ~= nil and tostring(context) ~= 'Default' then out.why = 'The encoders are on ' .. tostring(context) .. '.' end

  local definitions = field(ShowData(), 'LivePatch')
  definitions = field(field(definitions, 'AttributeDefinitions'), 'Attributes')
  local area = field(preset, 'EncodersArea')
  local first = try(SelectionFirst)
  for i, e in ipairs(children(child(child(pool, bankIndex), pageIndex))) do
    if i > 5 then break end
    local ref = shown(e, 'InnerObject') or ''
    local name = ref:match("^Attribute%s+%d+%s+'(.*)'$")
    local slot = { n = i }
    if name then
      slot.attribute = name
      local a = field(definitions, name)
      slot.colour = hex(shown(a, 'Color'))
      slot.readout = shown(a, 'NaturalReadout')
      slot.label = name
      local place = field(area, 'EncoderPlace' .. i)
      for j = 1, 4 do
        local g = child(place, j)
        if g == nil then break end
        if class(g) == 'UILayoutGrid' then
          for k = 1, 8 do
            local c = child(g, k)
            if c == nil then break end
            if class(c) == 'BandFader' then slot.label = tostring(field(c, 'Text') or name) end
          end
          break
        end
      end
      if first ~= nil then
        local index = try(GetAttributeIndex, name)
        local ui = index and try(GetUIChannelIndex, first, index)
        if ui and ui >= 0 then
          slot.there = true
          local p = try(GetProgPhaser, ui, false)
          if type(p) == 'table' and type(p[1]) == 'table' then
            slot.value = tonumber(p[1].absolute)
            if #p > 1 then slot.steps = #p end
          end
          local logical = field(try(GetUIChannel, ui), 'logical_channel')
          local f = child(logical, 1)
          slot.from, slot.to = tonumber(field(f, 'PhysicalFrom')), tonumber(field(f, 'PhysicalTo'))
        end
      end
    end
    out.slots[i] = slot
  end
  return out
end

-- Names and colours change rarely and cost the most to read, so they're kept
-- for a second and a half; what's running and the levels are read every time.
local executorCache = { at = 0, page = nil, items = {} }
local function executors(now)
  local page = try(CurrentExecPage)
  local n = number(page) or 1
  if executorCache.page ~= n or now - executorCache.at > 1.5 then
    local items = {}
    for _, e in ipairs(children(page)) do
      if #items >= 90 then break end
      local o = field(e, 'Object')
      if type(o) == 'string' then o = nil end
      local no = number(e)
      if no and o ~= nil then
        items[#items + 1] = {
          h = e, o = o,
          n = no, name = tostring(field(o, 'name') or ''), class = class(o), object = number(o),
          key = shown(e, 'KeyPress'), fader = shown(e, 'Fader'), colour = colour(o),
          width = tonumber(field(e, 'Width')),
        }
      end
    end
    executorCache = { at = now, page = n, items = items }
  end
  local out = { page = n, items = {} }
  for i, x in ipairs(executorCache.items) do
    out.items[i] = {
      n = x.n, name = x.name, class = x.class, object = x.object, key = x.key, fader = x.fader,
      colour = x.colour, width = x.width, on = running(x.o),
      level = level(x.h, x.fader and ('Fader' .. x.fader:gsub('%s', '')) or 'FaderMaster'),
    }
  end
  return out
end

local function cues()
  local s = try(SelectedSequence)
  if s == nil then return { items = {} } end
  local now = try(function() return s:CurrentChild() end)
  local out = { sequence = number(s), name = field(s, 'name'), on = running(s), items = {} }
  local at = now ~= nil and tonumber(field(now, 'index')) or 0
  local all = children(s)
  for i, c in ipairs(all) do
    if i >= at - 3 and #out.items < 12 then
      -- Cue numbers are held as thousandths: 1500 is cue 1.5.
      local n = number(c)
      out.items[#out.items + 1] = {
        n = n and n / 1000, name = tostring(field(c, 'name') or ''), index = i,
        now = now ~= nil and tonumber(field(c, 'index')) == at or nil,
      }
    end
  end
  out.count = #all
  return out
end

local function masters()
  local out = {}
  for _, m in ipairs({ { 'grand', '2.1', 'Master' }, { 'speed1', '3.1', 'Speed1' }, { 'rate', '4.1', 'Rate1' } }) do
    local h = try(function() return (ObjectList('Master ' .. m[2])[1]) end)
    if h ~= nil then out[m[1]] = { level = level(h, 'FaderMaster') or level(h, 'FaderSpeed'), text = try(function() return h:GetFaderText({ token = 'FaderMaster' }) end) } end
  end
  return out
end

------------------------------------------------------------------ pools

local pools = {
  Group = function(p) return p.Groups end, Sequence = function(p) return p.Sequences end,
  Macro = function(p) return p.Macros end, MAtricks = function(p) return p.MAtricks end,
  World = function(p) return p.Worlds end, Filter = function(p) return p.Filters end,
  Plugin = function(p) return p.Plugins end, Layout = function(p) return p.Layouts end,
  Page = function(p) return p.Pages end, Timecode = function(p) return p.Timecodes end,
  Quickey = function(p) return p.Quickeys end,
}
local function pool(kind)
  local p, preset = nil, kind:match('^Preset (%d+)$')
  if preset then p = child(field(DataPool(), 'PresetPools'), tonumber(preset))
  elseif kind == 'View' then p = field(CurrentProfile(), 'ViewPool') or field(ShowData(), 'Views')
  elseif pools[kind] then p = try(pools[kind], DataPool()) end
  if p == nil then error('This console has no ' .. kind .. ' pool.', 0) end
  local out = { kind = kind, name = tostring(field(p, 'name') or kind), items = {} }
  for i, o in ipairs(children(p)) do
    if i > 400 then out.more = true break end
    local n = number(o)
    if n then out.items[#out.items + 1] = { n = n, name = tostring(field(o, 'name') or ''), colour = colour(o) } end
  end
  return out
end

------------------------------------------------------------------ keys

-- grandMA3 has an object that is a hard key: the Quickey, with a code. One is
-- kept for TitanDeck ("TitanDeck key", note TitanDeck, the first free number
-- from 9001) and set to whichever key is wanted, so a key pressed on the iPad
-- does what the console's own key does: Store, then a tap on a pool, stores.
-- Pressing a Quickey directly is always one whole press and let-go.
local MARK = 'TitanDeck'
local function object(ref) return try(function() return (ObjectList(ref)[1]) end) end
-- The object of this kind that TitanDeck made, found by its note, or a new one
-- on the first free number from 9001. Anything else's is left alone.
local function own(kind, note, name)
  D.own = D.own or {}
  local id = kind .. ' ' .. note
  local function mine(o) return o ~= nil and tostring(field(o, 'Note') or shown(o, 'Note') or '') == note end
  if D.own[id] then
    local o = object(kind .. ' ' .. D.own[id])
    if mine(o) then return o, D.own[id] end
    D.own[id] = nil
  end
  local free
  for n = 9001, 9020 do
    local o = object(kind .. ' ' .. n)
    if mine(o) then D.own[id] = n return o, n, true end
    if o == nil and not free then free = n end
  end
  if not free then error('No free ' .. kind .. ' from 9001 to 9020 for TitanDeck to use.', 0) end
  Cmd('Store ' .. kind .. ' ' .. free .. ' /NoConfirmation')
  local o = object(kind .. ' ' .. free)
  if o == nil then error('The console would not make the ' .. kind .. ' TitanDeck presses keys with.', 0) end
  o:Set('Name', name)
  o:Set('Note', note)
  if not mine(o) then error(kind .. ' ' .. free .. ' did not take TitanDeck\'s mark.', 0) end
  D.own[id] = free
  return o, free
end
local function quickey() return own('Quickey', MARK, 'TitanDeck key') end

local function key(code)
  if not code:match('^[%u%d_]+$') then error('Not a key: ' .. code, 0) end
  local q, n = quickey()
  q:Set('Code', code)
  local now = shown(q, 'Code')
  if now ~= code and not (code == 'OOPS' and now == 'UNDO') then error('This console has no ' .. code .. ' key.', 0) end
  Cmd('Press Quickey ' .. n)
end

------------------------------------------------------------------ what the app asks for

local function where(b)
  local p, e, rest = b:match('^(%d+)%.(%d+) ?(.*)$')
  if not p then error('Not an executor: ' .. b, 0) end
  return p .. '.' .. e, rest
end

local ops = {}

-- Some presses open a question on the console's screen, and Cmd doesn't come
-- back until it's answered. Run this way it can't hold anything up.
local function run(line)
  if D.stuck or question() then CmdIndirect(line) else Cmd(line) end
end
local function busy()
  local q = question() or 'a question'
  return 'The console is asking something: ' .. q .. (q:find('[.?!]$') and '' or '.') .. ' Answer it first.'
end

-- One of the question's own buttons, pressed for the app: MA's web remote
-- doesn't show these. 'question<newline>button', so an answer never lands on
-- another question that has taken its place.
function ops.answer(_, b)
  local asked, choice = b:match('^(.*)\n(.*)$')
  local now, buttons, m = question()
  if not now or now ~= asked then error('The console isn\'t asking that any more.', 0) end
  for _, x in ipairs(buttons) do
    if x.text == choice then
      local r, d = try(function() return (x.button:Get('AbsRect')) end), try(function() return m:GetDisplayIndex() end)
      if not r or not d then break end
      Mouse(d, 'move', math.floor(r.x + r.w / 2), math.floor(r.y + r.h / 2))
      local ok = pcall(Mouse, d, 'press', 'Left')
      Mouse(d, 'release', 'Left')
      if not ok then break end
      return ''
    end
  end
  error('That button couldn\'t be pressed from here. Answer it on the console\'s screen.', 0)
end

-- A whole command line, run on a later frame, so one that opens a question on
-- the console's screen doesn't hold this up.
function ops.cmd(_, b) CmdIndirect(b) return '' end

function ops.key(_, b) key(b) return '' end

-- A tap on a pool object: 'Group 3|<what to run if no command is waiting>'.
-- With a command waiting (Store, Fixture 1 At) the object is keyed in after
-- it and entered, as on the console. The line is read here, not on the iPad,
-- where it could be a moment old.
local words = { Group = 'GROUP', Preset = 'PRESET', Sequence = 'SEQUENCE', Macro = 'MACRO', View = 'VIEW' }
function ops.tap(_, b)
  local kind, n, idle = b:match('^(%a+) ([%d.]+)|(.*)$')
  if not kind then error('Not a pool object: ' .. b, 0) end
  local line = tostring(field(CmdObj(), 'cmdtext') or '')
  if not line:find('%S') then CmdIndirect(idle) return '' end
  if words[kind] then
    key(words[kind])
    for c in n:gmatch('.') do key(c == '.' and 'DOT' or 'NUM' .. c) end
  else
    -- No key for it (MAtricks): typed instead. Running the whole line as a
    -- command would leave what was waiting still waiting.
    for c in (kind .. ' ' .. n):gmatch('.') do Keyboard(1, 'char', c) end
    local now = tostring(field(CmdObj(), 'cmdtext') or '')
    if not now:find(kind .. ' ' .. n, 1, true) then error('The console did not take \'' .. kind .. ' ' .. n .. '\' on its command line.', 0) end
  end
  key('PLEASE')
  return ''
end

-- The MA key is the only one that has to stay down for others to mean
-- something else. A Quickey pressed directly can't stay down, and a Shift sent
-- to onPC has worked on one try and not on another (it may depend on its
-- keyboard shortcuts being on), but a Quickey on an executor stays down for as
-- long as the executor does. So TitanDeck has a page of its own for it.
local function maDown() return try(function() return Root().MASTATE end) == true end
local function maExecutor()
  local q, n = own('Quickey', MARK .. ' MA', 'TitanDeck MA')
  if shown(q, 'Code') ~= 'MA1' then q:Set('Code', 'MA1') end
  local _, p = own('Page', MARK, 'TitanDeck')
  local ref = p .. '.101'
  if D.maOn ~= ref .. ' ' .. n then
    Cmd('Assign Quickey ' .. n .. ' At Page ' .. ref)
    D.maOn = ref .. ' ' .. n
  end
  return ref
end
function ops.ma(c, b)
  if b ~= '1' then
    c.ma = nil
    -- Another device may still have it down.
    for _, o in pairs(D.c) do if o.ma then return '' end end
    if D.maRef then run('Unpress Page ' .. D.maRef) end
    return ''
  end
  if D.stuck or question() then error(busy(), 0) end
  D.maRef = maExecutor()
  c.ma = true
  Cmd('Press Page ' .. D.maRef)
  if not maDown() then
    c.ma = nil
    Cmd('Unpress Page ' .. D.maRef)
    error('The console did not take the MA key.', 0)
  end
  return ''
end

function ops.press(c, b)
  local e = where(b)
  c.held = c.held or {}
  c.held[e] = true
  run('Press Page ' .. e)
  return ''
end

function ops.unpress(c, b)
  local e = where(b)
  if c.held then c.held[e] = nil end
  run('Unpress Page ' .. e)
  return ''
end

function ops.fader(_, b)
  local e, rest = where(b)
  local token, v = rest:match('^(%a*) ?([%d.]+)$')
  v = tonumber(v)
  if not v then error('Not a level: ' .. rest, 0) end
  if token == '' then token = 'Master' end
  run(string.format('Fader%s Page %s At %.1f', token, e, math.min(math.max(v, 0), 100)))
  return ''
end

function ops.bank(_, b)
  if not b:match('^%d+%.?%d*$') then error('Not an encoder bank: ' .. b, 0) end
  run('Select EncoderBank ' .. b)
  return ''
end

-- An encoder turned by so many clicks. One click is 1% for an attribute shown
-- in percent, or a 120th of its range for one shown in degrees, as on the
-- console's own encoders at Coarse; fine is a tenth of that.
function ops.turn(_, b)
  local name, clicks, fine = b:match('^(%S+) (-?[%d.]+) ?(%a*)$')
  clicks = tonumber(clicks)
  if not clicks then error('Not an encoder turn: ' .. b, 0) end
  local step = 1
  for _, s in ipairs((D.last and D.last.en or {}).slots or {}) do
    if s.attribute == name and s.readout == 'Physical' and s.from and s.to and s.from ~= s.to then
      step = math.abs(s.to - s.from) / 120
    end
  end
  if fine == 'fine' then step = step / 10 end
  local d = clicks * step
  if d == 0 then return '' end
  run(string.format('Attribute "%s" At %s %.4f', name, d < 0 and '-' or '+', math.abs(d)))
  return ''
end

function ops.pool(_, b) return json(pool(b)) end

-- Which parts this device is looking at, so nothing else is read for it.
function ops.want(c, b)
  c.want = {}
  for w in b:gmatch('%a+') do c.want[w] = true end
  c.sent = {}
  return ''
end

function ops.bye(c)
  for t, x in pairs(D.c) do if x == c then D.drop(t) end end
  return ''
end

------------------------------------------------------------------ long jobs

-- For work that takes a while (the Showfile Starter): fn runs in a timer of
-- its own, which the console lets pause. In it, wait(seconds) lets the console
-- breathe and note(done, of, text) tells the app how far it is. One at a time.
-- Never in a coroutine made here: after a pause in one of those, a command
-- crashes onPC (2.5.1.1).
function D.start(name, fn)
  if D.job and D.job.co then error(D.job.name .. ' is still running.', 0) end
  local job = { name = name, co = true, done = 0, of = 0, text = '', log = {} }
  local function wait(s)
    coroutine.yield(s or 0)
    if job.stop then error('Stopped.', 0) end
  end
  local function note(done, of, t)
    job.done, job.of, job.text = done or job.done, of or job.of, t or job.text
  end
  local function log(t) job.log[#job.log + 1] = tostring(t) end
  D.job = job
  Timer(function()
    local ok, v = pcall(fn, wait, note, log)
    job.co = nil
    if ok then job.finished, job.result = true, v else job.failed = tostring(v) end
  end, 0, 1)
end
function ops.stop()
  local job = D.job
  -- A job that has something to tidy up is asked, not dropped.
  if job and job.ask then job.ask() elseif job then job.stop = true end
  return ''
end

local function jobState()
  local job = D.job
  if not job then return {} end
  return { name = job.name, done = job.done, of = job.of, text = job.text, running = job.co ~= nil,
    finished = job.finished, failed = job.failed, result = job.result, log = job.log }
end

------------------------------------------------------------------ taking turns

-- Keys and taps run one after another in a timer of their own, because one of
-- them may open a question and be stuck until it's answered, and the link has
-- to carry on. Everything else that acts on the console runs at once, unless
-- there are keys to wait for: Store and then an executor has to stay in order.
local typed = { key = true, tap = true }
local inOrder = { key = true, tap = true, cmd = true, ma = true, press = true, unpress = true, fader = true, bank = true, turn = true }
D.queue = D.queue or {}

local function answer(j, ok, v)
  if j.answered then return end
  j.answered = true
  local r = { ok and 'ok' or 'no', tostring(v == nil and '' or v) }
  j.c.re[j.q] = r
  D.say(j.c, j.q, r[1], r[2])
end

local function presser()
  while D.queue[1] do
    local j = D.queue[1]
    j.at = D.so.gettime()
    if typed[j.o] and j.at - j.asked > 1 then answer(j, false, 'Too late, so it was not pressed.')
    else answer(j, pcall(ops[j.o], j.c, j.b)) end
    table.remove(D.queue, 1)
    D.stuck = nil
  end
  D.pressing = nil
end

-- A press that's stuck behind a question did get there. What's queued after it
-- mustn't fire when the question is answered, but a release still has to.
local function unstick(now)
  local j = D.queue[1]
  if not j or not j.at or now - j.at < 0.2 then return end
  if now - j.at < 1 and not question() then return end
  D.stuck = true
  answer(j, true)
  while D.queue[2] do
    local n = table.remove(D.queue, 2)
    if typed[n.o] then answer(n, false, busy()) else answer(n, pcall(ops[n.o], n.c, n.b)) end
  end
end

function ops.refuse(_, b) error(b, 0) end
D.rxNow = D.rxNow or D.rx
function D.rx(c, q, o, b)
  local r = c.re[q]
  -- Asked again before its turn came.
  if r and r.waiting then return end
  if r or not inOrder[o] then return D.rxNow(c, q, o, b) end
  if typed[o] then
    if D.stuck or question() then return D.rxNow(c, q, 'refuse', busy()) end
  elseif D.stuck or not D.queue[1] then return D.rxNow(c, q, o, b) end
  c.re[q] = { waiting = true }
  c.order[#c.order + 1] = q
  D.queue[#D.queue + 1] = { c = c, q = q, o = o, b = b, asked = D.so.gettime() }
  if not D.pressing then
    D.pressing = true
    Timer(presser, 0, 1)
  end
end

-- Lua sent in parts is kept for each device: boot.lua keeps one lot for
-- everyone, so two devices sending at once would run each other's. Its own
-- is only used until this file is up. Every part is sent before the run, so
-- parts left over from a lot that was given up on are all written over.
function ops.put(c, b)
  local i, n, s = b:match('^(%d+) (%d+) (.*)')
  if not i then error('put what?', 0) end
  -- Afresh when it's a different length from the last lot, not when part 1
  -- comes: on a bad Wi-Fi part 1 can be the last to arrive.
  if c.of ~= n or not c.parts then c.parts, c.of = {}, n end
  c.parts[tonumber(i)] = s
  return i
end
function ops.run(c, b)
  local n, parts = tonumber(b) or 0, c.parts or {}
  for i = 1, n do if not parts[i] then error('part ' .. i .. ' missing', 0) end end
  local s = table.concat(parts, '', 1, n)
  c.parts = nil
  local f, e = load(s, '=TitanDeck')
  if not f then error(e, 0) end
  return f(D)
end

local boot = D.op
D.boot = D.boot or boot
D.ops = ops
function D.op(c, o, b)
  if ops[o] then return ops[o](c, b) end
  return D.boot(c, o, b)
end

function D.gone(c)
  for e in pairs(c.held or {}) do pcall(run, 'Unpress Page ' .. e) end
  if c.ma then pcall(ops.ma, c, '0') end
  c.held, c.ma = nil, nil
end

------------------------------------------------------------------ telling the app

-- Each part has its own pace. A part is sent when it has changed, and again
-- every 2 seconds in case the last one got lost on the Wi-Fi.
local parts = {
  { k = 'st', every = 0.12, read = status },
  { k = 'en', every = 0.25, read = encoders },
  { k = 'ex', every = 0.2, read = executors },
  { k = 'cu', every = 0.35, read = cues },
  { k = 'ms', every = 0.5, read = masters },
  { k = 'jb', every = 0.2, read = jobState },
}
D.last = D.last or {}

function D.beat(now)
  unstick(now)
  -- The part most overdue, one per pass (33 passes a second), so a pass
  -- stays short however much is being watched.
  local due, late
  for _, p in ipairs(parts) do
    local wanted = false
    for _, c in pairs(D.c) do if c.want and c.want[p.k] then wanted = true end end
    if wanted then
      local over = (now - (p.at or 0)) / p.every
      if over >= 1 and (not late or over > late) then due, late = p, over end
    end
  end
  if not due then return end
  due.at = now
  local ok, v = pcall(due.read, now)
  if not ok then v = { why = tostring(v) } end
  D.last[due.k] = v
  local s = json(v)
  for _, c in pairs(D.c) do
    if c.want and c.want[due.k] then
      c.sent = c.sent or {}
      local was = c.sent[due.k]
      if not was or was.s ~= s or now - was.at > 2 then
        c.sent[due.k] = { s = s, at = now }
        c.push = (c.push or 0) + 1
        D.say(c, 'p' .. c.push, due.k, s)
      end
    end
  end
end

return VERSION

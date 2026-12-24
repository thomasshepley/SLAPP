-- lua5.4 run.lua, from this folder. Tests the console code against mock.lua.
package.path = './?.lua;' .. package.path
local M = require 'mock'
local passed, failed = 0, 0
local function check(name, ok, got)
  if ok then passed = passed + 1 else failed = failed + 1 print('FAIL ' .. name .. (got ~= nil and (': ' .. tostring(got)) or '')) end
end
local function read(p) local f = assert(io.open('../../Resources/MA3/' .. p)) local s = f:read('a') f:close() return s end

-- The loader exactly as MA3Wire.swift sends it: pieces, then run.
local function start(port, token)
  local out = {}
  for line in read('boot.lua'):gmatch('[^\n]+') do
    local l = line:gsub('^%s+', '')
    if l ~= '' and l:sub(1, 2) ~= '--' then out[#out + 1] = l end
  end
  local boot, n = table.concat(out, ' '), 0
  check('loader is safe inside a command', not boot:find('["$]') and not boot:find(']==]', 1, true))
  TDB = {}
  for i = 1, #boot, 800 do n = n + 1 assert(load('TDB=TDB or {} TDB[' .. n .. ']=[==[' .. boot:sub(i, i + 799) .. ']==]'))() end
  assert(load(("local t=TDB TDB=nil if t and #t==%d then load(table.concat(t))(%d,'%s') end"):format(n, port, token)))()
  check('nothing left behind', TDB == nil)
end
start(8800, 'abc123')
check('loader opens a port', TD and TD.live and TD.port == 8800)
local old = TD
start(8800, 'def456')
check('a second device shares it', TD == old and TD.c.def456 and TD.c.abc123)

local q = 0
local function send(op, body, token, id)
  q = q + 1
  M.inbox[#M.inbox + 1] = { ('TD1 %s %s %s %s'):format(token or 'abc123', id or q, op, body or ''), '10.0.0.9', 5000 }
  M.outbox = {}
  M.step(0.07)
  local parts, kind, count = {}, nil, nil
  for _, m in ipairs(M.outbox) do
    local mq, i, n, k, s = m[1]:match('^TD1 (%w+) (%d+) (%d+) (%w+) (.*)$')
    if mq == tostring(id or q) then parts[tonumber(i)] = s kind = k count = tonumber(n) end
  end
  if not kind then return nil end
  assert(#parts == count, 'a part is missing')
  return kind, table.concat(parts)
end
local k, v = send('hi')
check('hi', k == 'ok' and v == '0 8800', v)
check('a stranger gets no answer', send('hi', '', 'nope') == nil)
check('replies go back to the sender', (function() send('hi') return M.outbox[1][2] == '10.0.0.9' and M.outbox[1][3] == 5000 end)())

-- The first part can be the last to arrive (lost on the Wi-Fi, sent again):
-- the ones that came before it are kept. Through the loader's own put.
send('put', '2 3 "kept"')
send('put', '3 3  .. "!"')
send('put', '1 3 return ')
k, v = send('run', '3')
check('the loader keeps parts that came before the first', k == 'ok' and v == 'kept!', v)
send('put', '1 2 return "sh')
send('put', '2 2 orter"')
k, v = send('run', '2')
check('and starts afresh for a different length', k == 'ok' and v == 'shorter', v)

-- core.lua in parts, as the app sends it, the last two out of order.
local core, parts = read('core.lua'), {}
for i = 1, #core, 1100 do parts[#parts + 1] = core:sub(i, i + 1099) end
for i = 1, #parts - 2 do k, v = send('put', i .. ' ' .. #parts .. ' ' .. parts[i]) end
check('put', k == 'ok')
k, v = send('run', #parts)
check('run says which part is missing', k == 'no' and v:find('part ' .. (#parts - 1)), v)
for i = 1, #parts do send('put', i .. ' ' .. #parts .. ' ' .. parts[i]) end
k, v = send('run', #parts)
check('run', k == 'ok' and v == '1', v)
k, v = send('hi')
check('hi says the version', v == '1 8800', v)

-- two devices sending Lua at once: each runs its own
send('put', '1 2 return ', 'abc123')
send('put', '1 1 return "second"', 'def456')
send('put', '2 2 "first"', 'abc123')
k, v = send('run', '2', 'abc123')
check('a device runs its own parts', k == 'ok' and v == 'first', v)
k, v = send('run', '1', 'def456')
check('and so does the other', k == 'ok' and v == 'second', v)
k, v = send('run', '1', 'abc123')
check('parts are used once', k == 'no' and v:find('part 1 missing'), v)
send('put', '2 3 "kept"', 'abc123')
send('put', '3 3  .. "!"', 'abc123')
send('put', '1 3 return ', 'abc123')
k, v = send('run', '3', 'abc123')
check('parts that came before the first are kept', k == 'ok' and v == 'kept!', v)
send('put', '1 3 return ', 'abc123')
send('put', '1 2 return "sh', 'abc123')
send('put', '2 2 orter"', 'abc123')
k, v = send('run', '2', 'abc123')
check('a lot given up on is not mixed into the next', k == 'ok' and v == 'shorter', v)

-- the same message twice (Wi-Fi lost the reply) runs once
M.ran = {}
send('cmd', 'Go+ Sequence 1', nil, 7001)
k = send('cmd', 'Go+ Sequence 1', nil, 7001)
check('a repeat runs once and is answered again', k == 'ok' and #M.ran == 1, #M.ran)

-- keys
M.ran, M.keys = {}, {}
k, v = send('key', 'STORE')
check('key', k == 'ok' and M.keys[1] == 'STORE' and M.ran[1] == 'Store Quickey 9001 /NoConfirmation', v)
send('key', 'PLEASE') send('key', 'OOPS')
check('one Quickey does every key', #M.quickeys._c == 1 and M.keys[2] == 'PLEASE' and M.keys[3] == 'OOPS')
k, v = send('key', 'NOPE')
check('a key the console lacks is said to be', k == 'no' and #M.keys == 3, v)
k, v = send('key', 'x y')
check('nonsense is refused', k == 'no')
M.quickeys._c = { M.obj('Quickey', { no = 9001, name = 'Theirs', Note = 'mine' }) }
TD.own = nil
send('key', 'STORE')
check("someone else's Quickey is left alone", M.quickeys._c[1].name == 'Theirs' and M.quickeys._c[2].no == 9002)

-- a tap on a pool: used, or keyed in after the command that's waiting
M.ran, M.keys = {}, {}
send('tap', 'Preset 4.12|At Preset 4.12')
check('a tap with nothing waiting', #M.keys == 0 and M.ran[1] == 'At Preset 4.12', M.ran[1])
M.line.cmdtext = 'Store '
send('tap', 'Preset 4.12|At Preset 4.12')
check('a tap finishes the command', table.concat(M.keys, ' ') == 'PRESET NUM4 DOT NUM1 NUM2 PLEASE', table.concat(M.keys, ' '))
M.keys = {}
M.line.cmdtext = 'Store '
k, v = send('tap', 'MAtricks 3|MAtricks 3')
check('one without a key is typed', k == 'ok' and M.line.cmdtext == 'Store MAtricks 3' and table.concat(M.keys, ' ') == 'PLEASE', v)
M.line.cmdtext = ''

-- storing onto something opens a question; the link carries on meanwhile
M.keys, M.ran = {}, {}
send('press', '1.201')
M.exists = true
send('key', 'STORE')
M.line.cmdtext = 'Store '
q = q + 1
M.inbox = { { 'TD1 abc123 ' .. q .. ' tap Group 1|Group 1', '10.0.0.9', 5000 }, { 'TD1 abc123 ' .. (q + 1) .. ' key CLEAR', '10.0.0.9', 5000 } }
q = q + 1
M.outbox = {}
M.step(0.5)
local said = {}
for _, m in ipairs(M.outbox) do local id, w, s = m[1]:match('^TD1 (%d+) 1 1 (%w+) (.*)$') if id then said[tonumber(id)] = w .. ' ' .. s end end
check('the store got there and the console asks', M.modal ~= nil and said[q - 1] == 'ok ', said[q - 1])
check('a key queued behind the question is refused', (said[q] or ''):find("^no The console is asking something: Store to Group 1 'Auras': Please choose store mode%. Answer it first%.$"), said[q])
k, v = send('hi')
check('the link still answers', k == 'ok')
k, v = send('key', 'CLEAR')
check('new keys are refused too', k == 'no' and v:find('Answer it', 1, true), v)
k = send('unpress', '1.201')
check('letting go still works', k == 'ok' and M.ran[#M.ran] == 'Unpress Page 1.201', M.ran[#M.ran])
check('MA is refused', send('ma', '1') == 'no' and send('ma', '0') == 'ok')
M.outbox = {}
send('want', 'st') M.step(0.5)
local asks = false
for _, m in ipairs(M.outbox) do if m[1]:find([["answers":["Merge","Cancel"],"ask":"Store to Group 1 'Auras': Please choose store mode."]], 1, true) then asks = true end end
check('the app is told what it asks', asks)
send('want', '')
local before = #M.keys
k, v = send('answer', "Another question\nMerge")
check('an answer to another question is refused', k == 'no' and M.modal ~= nil, v)
k, v = send('answer', "Store to Group 1 'Auras': Please choose store mode.\nMerge")
check('the app can press its button', k == 'ok' and M.answered == 'Merge' and M.modal == nil, v)
check('and only once', send('answer', "Store to Group 1 'Auras': Please choose store mode.\nMerge") == 'no')
M.exists = nil
M.line.cmdtext = ''
M.step(0.2)
check('nothing stale fires once it is answered', #M.keys == before, #M.keys - before)
check('and keys work again', send('key', 'CLEAR') == 'ok' and M.keys[#M.keys] == 'CLEAR')
M.modal = M.obj('NumericInput', { name = 'NumericInput 3' }, { M.obj('TitleButton', { Text = '[Absolute] Edit' }) })
check('the calculator is no question', send('key', 'NUM1') == 'ok' and M.keys[#M.keys] == 'NUM1')
M.modal = M.obj('TextInput', { name = 'TextInput 3' }, { M.obj('TitleButton', { Text = 'Label Group 1' }), M.obj('Button', { Text = 'Name' }) })
check('nor is a name to type', send('key', 'ESC') == 'ok' and M.keys[#M.keys] == 'ESC')
M.modal = nil

-- the MA key stays down, on a page of TitanDeck's own
M.ran, M.keys = {}, {}
k, v = send('ma', '1')
check('MA goes down', k == 'ok' and M.root.MASTATE == true and #M.pages._c == 2 and M.pages._c[2].no == 9001, v)
send('key', 'STORE')
check('and stays down for the next key', M.root.MASTATE == true and M.keys[#M.keys] == 'STORE')
send('ma', '0')
check('and comes up', M.root.MASTATE == false)
send('ma', '1') send('ma', '0')
check('its page and key are made once', #M.pages._c == 2 and #M.quickeys._c == 3, #M.quickeys._c)

-- executors, faders, encoders
M.ran = {}
send('press', '1.101') send('unpress', '1.101') send('fader', '1.101 55.5') send('fader', '1.101 Temp 140') send('bank', '2.1')
check('executor commands', table.concat(M.ran, '|') ==
  'Press Page 1.101|Unpress Page 1.101|FaderMaster Page 1.101 At 55.5|FaderTemp Page 1.101 At 100.0|Select EncoderBank 2.1', table.concat(M.ran, '|'))

-- what it tells the app
local seen
local function watch(want, seconds)
  send('want', want)
  M.step(seconds)
  seen = {}
  local open = {}
  for _, m in ipairs(M.outbox) do
    local id, i, n, kind, s = m[1]:match('^TD1 (p%d+) (%d+) (%d+) (%w+) (.*)$')
    if id then
      open[id] = (open[id] or '') .. s
      if i == n then seen[kind] = seen[kind] or {} table.insert(seen[kind], open[id]) end
    end
  end
end
watch('st en ex cu ms', 1)
check('status', seen.st and seen.st[1]:find('"show":"Tour 26"', 1, true) and seen.st[1]:find('"highlight":true', 1, true)
  and seen.st[1]:find('"blind":false', 1, true) and seen.st[1]:find('"solo":false', 1, true) and seen.st[1]:find('"version":"2.5.1.1"', 1, true), seen.st and seen.st[1])
check('encoders', seen.en and seen.en[1]:find('"attribute":"Pan"', 1, true) and seen.en[1]:find('"value":52.2', 1, true)
  and seen.en[1]:find('"label":"P"', 1, true) and seen.en[1]:find('"bank":2', 1, true), seen.en and seen.en[1])
check('executors', seen.ex and seen.ex[1]:find('"colour":"FF8000"', 1, true) and seen.ex[1]:find('"level":80', 1, true)
  and seen.ex[1]:find('"on":true', 1, true) and seen.ex[1]:find('\\"Act\\"', 1, true) and not seen.ex[1]:find('"n":102', 1, true), seen.ex and seen.ex[1])
check('cues', seen.cu and seen.cu[1]:find('"n":1.5', 1, true) and seen.cu[1]:find('"now":true', 1, true), seen.cu and seen.cu[1])
check('masters', seen.ms and seen.ms[1]:find('"grand"', 1, true), seen.ms and seen.ms[1])
check('unchanged is sent once', #seen.st == 1, #seen.st)
M.ran = {}
send('turn', 'Pan 2') send('turn', 'Pan -1 fine') send('turn', 'Dimmer 3')
check('encoder clicks', table.concat(M.ran, '|') == 'Attribute "Pan" At + 7.5000|Attribute "Pan" At - 0.3750|Attribute "Dimmer" At + 3.0000', table.concat(M.ran, '|'))
M.line.cmdtext = 'Store Group '
M.outbox = {} M.step(0.3)
local got = false
for _, m in ipairs(M.outbox) do if m[1]:find('"line":"Store Group "', 1, true) then got = true end end
check('a change is sent at once', got)
M.preset._p.class = 'ColorEditBar'
watch('en', 0.6)
check('another encoder page is said to be', seen.en and seen.en[1]:find('"why"', 1, true), seen.en and seen.en[1])
M.preset._p.class = 'PresetBar'
k, v = send('pool', 'Group')
check('pool', k == 'ok' and v:find('"name":"Wash"', 1, true), v)
k, v = send('pool', 'Nonsense')
check('no such pool', k == 'no')

-- long jobs, a slice at a time
TD.start('Test', function(wait, note, log) for i = 1, 3 do note(i, 3, 'step ' .. i) log(i) wait(0.2) end return 'built' end)
check('one job at a time', not pcall(TD.start, 'Other', function() end))
watch('jb', 1.2)
check('job progress', seen.jb and #seen.jb >= 3 and seen.jb[#seen.jb]:find('"finished":true', 1, true) and seen.jb[#seen.jb]:find('"result":"built"', 1, true), seen.jb and seen.jb[#seen.jb])
TD.start('Bad', function() error('no such fixture', 0) end)
M.step(0.1)
check('a job that fails says why', TD.job.failed == 'no such fixture', TD.job.failed)

-- letting go
M.ran = {}
send('press', '1.101') send('ma', '1')
check('MA is down before it goes quiet', M.root.MASTATE == true)
M.step(13)
local all = table.concat(M.ran, '|')
check('a device that goes quiet lets go', all:find('Unpress Page 1.101', 1, true) and M.root.MASTATE == false, all)
check('with nobody left it stops', TD.live == false and not M.taken[8800])
M.step(30)
check('and no timer is left running', #M.timers == 0, #M.timers)
M.taken[8800] = true
start(8800, 'abc123')
check('it starts again, on the next free port', TD.live and TD.port == 8801 and TD.v == 0)
-- loading a show can end the timers but leave the rest: start afresh
M.timers = {}
M.now = M.now + 10
local dead = TD
M.taken[8800] = nil
start(8800, 'abc123')
check('a dead one is replaced', TD ~= dead and TD.port == 8800 and not M.taken[8801])
-- the iPad goes to sleep half way through a long job
local function fresh()
  M.taken[TD.port] = nil
  start(8800, 'abc123')
  for i = 1, #parts do send('put', i .. ' ' .. #parts .. ' ' .. parts[i]) end
  return send('run', #parts)
end
if TD.live then TD.close() end
check('core again', fresh() == 'ok' and TD.start ~= nil)
local ended
TD.start('Long', function(wait) for _ = 1, 20 do wait(1) end ended = true return 'built' end)
M.step(15)
check('a long job outlives its device', TD.live and not ended)
M.step(10)
check('and then it stops', ended and TD.live == false)
fresh()
local asked
TD.start('Tidy', function(wait) while not asked do wait(0.1) end return 'tidied' end)
TD.job.ask = function() asked = true end
send('stop', '')
M.step(0.5)
check('a job that tidies up is asked to stop', TD.job.finished and TD.job.result == 'tidied', TD.job.failed)
print(passed .. ' passed, ' .. failed .. ' failed')
os.exit(failed == 0)

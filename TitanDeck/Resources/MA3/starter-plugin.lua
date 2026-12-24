-- TitanDeck Showfile Starter. Made by the TitanDeck app for one rig: run it
-- in the show you want to start from. It asks before doing anything, checks
-- everything first, saves the show under its new name, then adds to that.
-- What it did is listed at the end and in the Command Line History.
local build = (function()
@STARTER@
end)()
local recipe = @RECIPE@
local summary = @SUMMARY@

return function()
  local from = Root().MANetSocket:Get('ShowFile')
  local to = recipe.name and recipe.name ~= '' and ('A new show called ' .. recipe.name .. ' is saved first, so ' .. tostring(from) .. ' stays as it is.')
    or ('It goes into this show, ' .. tostring(from) .. '.')
  local go = MessageBox({ title = 'TitanDeck Showfile Starter', message = summary .. '\n\n' .. to .. '\n\nNothing in your show is overwritten. A DMX socket on the console whose universe has no lights on it may be given one of these universes.',
    commands = { { value = 1, name = 'Build' }, { value = 0, name = 'Cancel' } } })
  if not go or not go.success or go.result ~= 1 then return end
  -- The question has to be off the screen before the starter looks for one.
  coroutine.yield(0.5)
  local lines, last = {}, nil
  local function log(t) lines[#lines + 1] = t Printf('TitanDeck: ' .. t) end
  local function note(_, _, t)
    if t and t ~= last then last = t if not t:match('%d of %d') then Printf('TitanDeck: ' .. t) end end
  end
  local ok, v = pcall(build, recipe, function(s) coroutine.yield(s or 0) end, note, log)
  local problems = {}
  for _, l in ipairs(lines) do if l:match('^Problem') and #problems < 8 then problems[#problems + 1] = l end end
  Printf('TitanDeck: ' .. tostring(v))
  MessageBox({ title = ok and 'Showfile Starter finished' or 'Showfile Starter stopped',
    message = tostring(v) .. (#problems > 0 and '\n\n' .. table.concat(problems, '\n') or '') .. '\n\nThe whole list is in the Command Line History.',
    commands = { { value = 1, name = 'Ok' } } })
end

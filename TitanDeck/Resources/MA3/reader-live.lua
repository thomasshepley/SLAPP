-- The Show Reader as a long job over the live link. The app fills in READER
-- (reader.lua) and ID (a name for this one reading), and sends the lot
-- through `run`. What it read is kept as text on the console's side of the
-- link until the app that asked has fetched it in pieces. Each reading has
-- its own name, so one app never gets, stops or forgets another's.
local D = ...
if not D.start then error('This console is running an older TitanDeck. Disconnect and connect again.', 0) end
if D.job and D.job.co then error(D.job.name .. ' is still running.', 0) end
local read = (function()
@READER@
end)()
local id = '@ID@'
-- The job that was there (a Showfile Starter build, with its log) goes back
-- when this one ends: its page still wants to show it.
local was = D.job
D.shown, D.shownFailed, D.shownFor = nil, nil, id
D.start('Show Reader', function(wait, note)
  local text
  local ok, why = pcall(function()
    local found, write = read(function() wait(0) end, note)
    text = write(D.json)
    return found.objects
  end)
  D.job = was
  -- Stopped and forgotten by the app meanwhile: nothing is kept.
  if D.shownFor ~= id then return 'Stopped.' end
  if not ok then D.shownFailed = tostring(why) error(why, 0) end
  D.shown = text
  return 'Read ' .. tostring(why) .. ' things.'
end)
return 'started'

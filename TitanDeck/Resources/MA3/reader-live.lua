-- The Show Reader as a long job over the live link. The app fills in READER
-- (reader.lua) and sends the lot through `run`. What it read is kept as text
-- on the console's side of the link until the app has fetched it in pieces.
local D = ...
if not D.start then error('This console is running an older TitanDeck. Disconnect and connect again.', 0) end
local read = (function()
@READER@
end)()
D.shown = nil
D.start('Show Reader', function(wait, note)
  local found = read(function() wait(0) end, note)
  D.shown = D.json(found)
  return 'Read ' .. tostring(found.objects) .. ' things.'
end)
return 'started'

-- The Showfile Starter as a long job over the live link. The app fills in
-- STARTER (starter.lua) and RECIPE, and sends the lot through `run`.
local D = ...
if not D.start then error('This console is running an older TitanDeck. Disconnect and connect again.', 0) end
local build = (function()
@STARTER@
end)()
local recipe = @RECIPE@
local asked = false
D.start('Showfile Starter', function(wait, note, log)
  return build(recipe, wait, note, log, function() return asked end)
end)
-- Stop asks: the job has to close the patch and leave Preview first.
D.job.ask = function() asked = true end
return 'started'

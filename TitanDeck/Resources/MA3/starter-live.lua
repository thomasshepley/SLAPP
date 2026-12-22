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
D.job.ask = function() asked = true end
-- Stop has to let the job close the patch and leave Preview, so it's asked to
-- stop rather than dropped.
if D.askable ~= D.ops then
  local drop = D.ops.stop
  D.askable = D.ops
  D.ops.stop = function(...)
    if D.job and D.job.co and D.job.ask then D.job.ask() return '' end
    return drop(...)
  end
end
return 'started'

-- timeout 90. Timer(): rate, drift, cleanup, whether it survives the chunk, what 0 iterations means.
local now = require('socket').gettime
local ivs = { 0, 0.001, 0.01, 0.02, 0.033, 0.05, 0.1, 0.25, 1 }
local function test(i)
  local iv = ivs[i]
  if not iv then return end
  local t0, n, last, max, stop = now(), 0, now(), 0, false
  local count = iv > 0 and math.min(3000, math.floor(4 / iv)) or 3000
  Timer(function()
    if stop then return end
    local t = now()
    max = math.max(max, t - last)
    last = t
    n = n + 1
  end, iv, count)
  P.after(4.5, function()
    stop = true
    P.log(string.format('interval %.3f x %d: %d calls in %.3f s, mean %.1f ms, longest gap %.1f ms, drift %+.0f ms',
      iv, count, n, last - t0, n > 0 and (last - t0) / n * 1000 or 0, max * 1000, (last - t0 - n * iv) * 1000))
    test(i + 1)
  end)
end
test(1)
local z = 0
Timer(function() z = z + 1 end, 0.1, 0)
P.after(2, function() P.log('0 iterations: called', z, 'times in 2 s') end)
local log = {}
Timer(function() log[#log + 1] = 'tick' end, 0.2, 2, function() log[#log + 1] = 'cleanup' end)
P.after(2, function() P.log('cleanup order', log) end)
P.try('Timer returns', function() return Timer(function() end, 0.1, 1) end)

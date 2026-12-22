-- Property names of the objects the console code configures.
P.try('WebServer', function() return P.props(Root().WebServer) end)
P.try('WebServer kids', function() return P.kids(Root().WebServer) end)
P.try('OSCBase', function() return P.props(ShowData().OSCBase) end)
P.try('OSCBase kids', function() return P.kids(ShowData().OSCBase) end)
P.try('ShowData', function() return P.kids(ShowData()) end)
P.try('Users', function() local t = {} for i, u in ipairs(ShowData().Users:Children()) do t[i] = P.props(u) end return t end)
P.try('StationSettings', function() return P.props(Root().StationSettings) end)
P.try('StationSettings kids', function() return P.kids(Root().StationSettings) end)
P.try('DMXProtocols', function() return P.kids(Root().DeviceConfigurations.DMXProtocols) end)
local api = {}
for k, v in pairs(_G) do if type(v) == 'function' then api[#api + 1] = k end end
table.sort(api)
P.log('globals', api)
P.try('shortcuts on', function() return P.props(CurrentProfile()).KEYBOARDSHORTCUTSACTIVE end)

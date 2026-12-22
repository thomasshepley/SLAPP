-- What this onPC is, which Lua libraries it has, and where its folders are.
P.log('version', Version(), _VERSION, 'yieldable', coroutine.isyieldable())
for _, m in ipairs{'socket', 'socket.core', 'json', 'lfs', 'ssl', 'mime', 'zlib', 'http', 'socket.http'} do
  local ok, r = pcall(require, m)
  P.log('require', m, ok, ok and (type(r) == 'table' and (r._VERSION or 'table') or type(r)) or tostring(r):sub(1, 80))
end
local b = Root().maNetSocket
P.try('maNet', function() return P.props(b) end)
local n = {}
for k in pairs(Enums.PathType) do n[#n + 1] = tostring(k) end
table.sort(n)
for _, k in ipairs(n) do local ok, p = pcall(GetPath, Enums.PathType[k]) P.log('path', k, ok and p or 'ERROR') end
P.try('interfaces', function() local t = {} for i, c in ipairs(Root().Interfaces:Children()) do t[i] = {c.name, P.kids(c)} end return t end)
P.try('Root', function() return P.kids(Root()) end)
P.try('CmdObj', function() local c = CmdObj() return c.cmdtext, c.lastcommand end)

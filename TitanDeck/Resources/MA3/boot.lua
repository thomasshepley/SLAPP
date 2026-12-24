-- TitanDeck's way in to a grandMA3: the first and only thing sent over OSC.
-- The app strips the comments, joins the lines and sends it in a few pieces
-- (MA3Wire.swift), then runs it with the port to try and this device's token.
-- It opens a small UDP port on the console; everything after that (core.lua
-- included) comes over that port, so the operator's command history isn't
-- filled with TitanDeck's messages.
-- Rules for this file: no double quotes, no dollar signs (a console variable)
-- and no ]==] (they would end the command it travels in), whole-line comments
-- only, and nothing that waits: this runs on the thread that draws the
-- console's screens.
local P,T=...
local ok,so=pcall(require,'socket')
if not ok then Printf('TitanDeck: this console has no network library') return end
if TD and TD.live then
 if so.gettime()-TD.at<2 then TD.add(T) return end
 pcall(TD.close)
end
-- Not udp(): on Windows that opens an IPv6 port, which never hears the app.
local u=(so.udp4 or so.udp)()
u:settimeout(0)
local port
for i=P,P+7 do if u:setsockname('*',i) then port=i break end end
if not port then u:close() Printf('TitanDeck: no free port') return end
local D={u=u,so=so,port=port,live=true,v=0,c={},parts={},at=so.gettime()}
TD=D
function D.add(t) if not D.c[t] then D.c[t]={seen=so.gettime(),re={},order={}} end end
function D.out(c,q,i,n,k,s) if c.ip then D.u:sendto('TD1 '..q..' '..i..' '..n..' '..k..' '..s,c.ip,c.port) end end
function D.say(c,q,k,s)
 s=s or ''
 local n=math.max(1,math.ceil(#s/1100))
 for i=1,n do D.out(c,q,i,n,k,s:sub((i-1)*1100+1,i*1100)) end
end
function D.op(c,o,b)
 if o=='hi' then return tostring(D.v)..' '..D.port end
 if o=='put' then
  local i,n,s=b:match('^(%d+) (%d+) (.*)')
  if D.of~=n then D.parts={} D.of=n end
  D.parts[tonumber(i)]=s
  return i
 end
 if o=='run' then
  local n=tonumber(b)
  for i=1,n do if not D.parts[i] then error('part '..i..' missing',0) end end
  local s=table.concat(D.parts,'',1,n)
  D.parts={}
  local f,e=load(s,'=TitanDeck')
  if not f then error(e,0) end
  return f(D)
 end
 error('unknown '..o,0)
end
function D.rx(c,q,o,b)
 local r=c.re[q]
 if not r then
  local ok,v=pcall(D.op,c,o,b)
  r={ok and 'ok' or 'no',tostring(v==nil and '' or v)}
  c.re[q]=r
  c.order[#c.order+1]=q
  if #c.order>80 then c.re[table.remove(c.order,1)]=nil end
 end
 D.say(c,q,r[1],r[2])
end
function D.drop(t) local c=D.c[t] D.c[t]=nil if c and D.gone then pcall(D.gone,c) end end
function D.close() D.live=false for t in pairs(D.c) do D.drop(t) end D.u:close() end
function D.tick()
 if not D.live then return end
 local now=so.gettime()
 D.at=now
 for _=1,60 do
  local m,ip,p=D.u:receivefrom()
  if not m then break end
  local t,q,o,b=m:match('^TD1 (%w+) (%d+) (%w+) ?(.*)')
  local c=t and D.c[t]
  if c then c.seen=now c.ip=ip c.port=p D.rx(c,q,o,b) end
 end
 local any
 for t,c in pairs(D.c) do if now-c.seen>12 then D.drop(t) else any=true end end
 -- A long job finishes even if the device that asked has gone to sleep.
 if not any and not (D.job and D.job.co) then D.close() return end
 if D.beat then
  local ok,e=pcall(D.beat,now)
  if not ok and e~=D.err then D.err=e Printf('TitanDeck: '..tostring(e)) end
 end
end
D.add(T)
local function again() if D.live then Timer(D.tick,0.03,400,again) end end
again()

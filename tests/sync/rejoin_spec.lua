-- The real network connection callback and chest code run against simulated
-- inventory and packet delivery. Count both sides only once.
local C=require('chests')
local function run(way,scenario,total,amount)
 local now=0
 local function make(n)
   return n>0 and {[0]={path="/Game/Items/Glass.Glass",hex="",flags=1,n=n}} or {}
 end
 local function size(x) return x[0] and x[0].n or 0 end
 local start=way=='get' and total or 0
 local function side(host)
   local r={chest=make(start),bag=make(total-start),out={},host=host}
   local api={now=function()return now end,distance=function()return 180 end,cap=function()return 32 end,
       read=function(x)return x.chest end,write=function(x,vals)x.chest=vals;return true end,
       bag=function()return r.bag end,log=function()end,send=function(...)
          local f={...}; for i,v in ipairs(f) do f[i]=tostring(v) end
          r.out[#r.out+1]=f
       end}
   r.mod=C.new(api)
   r.mod:reset(host)
   r.mod:add('crate',r)
   r.net=assert(loadfile(package.searchpath("network",package.path)))()
   r.net.role=host and "H" or "C"
   r.core={tag=r.net.role,connected=false,setConnected=function(self,x) self.connected=x end, send=function()end}
   r.link=function(up)r.net.connected=up;r.net.syncStart(r.core,now,function()r.mod:reset(host) end)end
   r.link(true)
   return r
 end
 local h,g=side(true),side(false)
 local function xfer(a,b,repeated)
   local f=table.remove(a.out,1); assert(f);local ok=b.mod:receive(f); if repeated then assert(not ok and #b.out==1 and b.out[1][6]=="ok") else assert(ok) end
 end
 local function tick()
   h.mod:tick(now); g.mod:tick(now)
 end
 local function refresh()
  now=now+1.4;tick();xfer(g,h);xfer(h,g);now=now+.4;tick()
  assert(g.mod.boxes.crate.base)
 end
 refresh()
 local delta=way=='get' and -amount or amount
 g.chest=make(start+delta);g.bag=make(total-start-delta)
 assert(size(g.chest)+size(g.bag)==total)
 if scenario~='before_poll' then
 now=now+.35;tick()
 assert(g.mod.boxes.crate.pending and g.out[1][2]=='E')
 if scenario~="before_host" then
   xfer(g,h)
   if scenario=="confirmed" then xfer(h,g) end
 end
 if scenario=="retry" then
   h.out={};now=now+2;tick()
   xfer(g,h,true);xfer(h,g)
 end
 end
 g.link(false);h.link(false)
 h.out={};g.out={}
 now=now+3.1;h.link(true);g.link(true);refresh()
 for i=1,80 do
   now=now+.2;tick()
   while #g.out>0 do xfer(g,h) end
   while #h.out>0 do xfer(h,g) end
 end
 assert(size(h.chest)==size(g.chest))
 return size(h.chest)+size(g.bag),size(h.chest),size(g.bag)
end
local bad, count=0,0
for _,way in ipairs({'get','put'}) do
 for _,scenario in ipairs({'confirmed','retry','after_host','before_host','before_poll'}) do
  local results={}
  for _,range in ipairs({{1,1},{5,5},{10,3}}) do
   local total,amount=range[1],range[2]
   local n,chest,bag=run(way,scenario,total,amount)
   count=count+1
   if n~=total then bad=bad+1 end
   results[#results+1]=string.format('move=%d of %d, end=%d (%d+%d)',amount,total,n,chest,bag)
  end
  print(way,scenario,table.concat(results,' | '))
 end
end
print('Count invariants failed',bad,'out of',count)
assert(count==30 and bad==0)

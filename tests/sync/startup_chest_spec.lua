-- Warmup overlap. The adapter and both books are real Lua. Native slots,
-- the clock and packet delivery are deterministic test doubles.
local dir=...
local f=assert(io.open(dir.."/world_sync.lua","rb"))
local worldSource=f:read("a"):gsub("\r","");f:close()
local x=assert(worldSource:find("function xa.chestId(h)",1,true))
local y=assert(worldSource:find("function W.tick(p, w, onPeer, vehicle)",x,true))
local warmup=worldSource:sub(x,y-1)
local Boxes,Chests=require("boxes"),require("chests")
local function fabric(n)
  return {path="/Game/Data/Assets/Materials/DA_Material_Fabric.DA_Material_Fabric",n=n,hex="",flags=1}
end
local function copy(stock) return assert(Boxes.parse(Boxes.format(stock))) end
local function count(box)
  local n=0;for _,entry in pairs(box.stock)do n=n+entry.n end
  return n
end
local function key(k)return k..':BP_Inventory_PlayerBox_Small_C' end
local function side(t,host)
  local s={out={},writes=0,ops={},notes={},bag={stock={[94]=fabric(1)}},id=5}
  local api={now=function()return t.now end,cap=function()return 100 end,distance=function()return 80 end,
    read=function(h)if not h.bad then return copy(h.stock) end end,
    bag=function()return copy(s.bag.stock),s.id end,
    log=function(v)s.notes[#s.notes+1]=v end,
    write=function(h,items)
      assert(h==s.A or h==s.B,"touched the bag")
      s.writes=s.writes+1
      h.stock=copy(items);return true
    end,
    distinct=function(a,b)return a.a~=b.a and a.inv~=b.inv end,
    send=function(...)
      local f={...};for i,x in ipairs(f)do f[i]=tostring(x)end
      if f[2]=="E" or f[2]=="T" then s.ops[#s.ops+1]=f[2]..f[3] end
      s.out[#s.out+1]=f
    end}
  s.api=api
  s.book=Chests.new(api)
  s.A={a={},inv={},stock={[0]=fabric(3)}}
  s.B={a={},inv={},stock={}}
  if host then s.bag.stock={} end
  function s:register()
    self.book:add(key("A"),self.A);self.book:add(key("B"),self.B);self.book:reset(host)
    for _,k in ipairs({"A","B"})do self.book:source(key(k),self[k],t.now,false) end
  end
  function s:deliver(k,other)
    for i,f in ipairs(self.out)do
      if not k or f[3]==key(k) then return other.book:receive(table.remove(self.out,i)) end
    end
  end
  function s:flush(other)
    while #self.out>0 do self:deliver(nil,other) end
  end
  return s
end
local function prepare(t,h,g,mode)
  local world={GetAddress=function()return 999 end}
  local list={}
  for i,k in ipairs({"A","B"})do
    local a,inv=g[k].a,g[k].inv
    a.k=k
    a.GetAddress=function()return i+10 end
    a.GetClass=function()return {GetFName=function()
      return {ToString=function()return "BP_Inventory_PlayerBox_Small_C" end}
    end}end
    inv.Type=4
    inv.GetAddress=function()return i+20 end
    inv.GetWorld=function()return world end
    inv.GetOwner=function()return a end
    list[i]=inv
  end
  -- Replace native reads by address, just as the regular registry creates
  -- a new Lua handle for the same actor and inventory components.
  local oldRead=g.api.read
  g.api.read=function(o)if o.a and o.a.k and g[o.a.k] then return oldRead(g[o.a.k]) end;return oldRead(o)end
  local W={profile6={}}
  local env=setmetatable({W=W,Net={connected=false,worldId=("a"):rep(32),role="C"},xa=g.api,world=world,pawn={},
    FindAllOf=function(kind)assert(kind=="VoyageBaseInventoryComponent");return list end,
    try=function(fn,...)return fn(...)end,ok=function(o)return o~=nil end,dying=function()return false end,
    idOf=function(a)return a.k end},{__index=_G})
  assert(load(warmup,"@production-startup","t",env))()
  W.profile6.ticket=true
  W.observeChests(t.now)
  assert(not W.chests)
  W.profile6.ticket=nil
  W.observeChests(t.now)
  g.book=assert(W.chests)
  assert(g.writes==0 and #g.out==0)
  h:register()
end
local function pump(t,h,g,n)
  for _=1,n do
    t.now=t.now+.18
    g.book:tick(t.now);h.book:tick(t.now)
    g:flush(h);h:flush(g)
  end
end
local function trial(first,mode)
  local t={now=2}
  local h,g=side(t,true),side(t,false)
  prepare(t,h,g,mode)
  t.now=9.237
  g.A.stock[0].n=2;g.bag.stock[95]=fabric(1)
  t.now=9.518
  g.A.stock[0].n=1;g.bag.stock[96]=fabric(1)
  t.now=9.795
  g:register();g.book:tick(t.now)
  assert(#g.out==2)
  g:deliver(first,h);g:flush(h)
  if mode=="early" then h:flush(g) end
  t.now=9.836
  local sx=mode=="reverse" and 96 or 95
  local sy=191-sx
  g.B.stock[0]=g.bag.stock[sx];g.bag.stock[sx]=nil
  if mode=="middle" then h:flush(g) end
  t.now=10.145
  g.B.stock[1]=g.bag.stock[sy];g.bag.stock[sy]=nil
  if mode=="one slot" then g.B.stock={[0]=fabric(2)} end
  t.now=10.225
  if mode~="idle host" then h.A.stock[0].n=1;h.bag.stock[94]=fabric(2) end
  h.book:tick(t.now)
  if mode=="lost" then h.out={} end
  if mode=="different bag" then g.id=65 end
  if mode=="different item" then g.B.stock[1].flags=2 end
  if mode=="different actor" then g.A.a.GetAddress=function()return 333 end end
  if mode=="partial" then g.B.stock[1]=nil;g.bag.stock[96]=fabric(1) end
  if mode=="failed write" then g.api.write=function()return false end end
  local bag=Boxes.format(g.bag.stock)
  t.now=10.44
  h:flush(g)
  pump(t,h,g,100)
  local before=mode=="idle host" and 3 or 1
  local detail=table.concat({mode,first,count(h.A),count(h.B),count(g.A),count(g.B),table.concat(g.ops,","),tostring(g.book:quiet()),table.concat(g.notes,",")},"/")
  assert(count(h.A)==before and count(h.B)==0 and #g.ops==0 and h.writes==0,detail)
  assert(Boxes.format(g.bag.stock)==bag and count(h.A)+count(h.B)+count(h.bag)==3,detail)
  if mode=="different actor" or mode=="different item" or mode=="different bag" or mode=="partial" or mode=="failed write" then
    assert(not g.book:quiet() and g.writes==0,detail)
  else assert(count(g.A)==before and count(g.B)==0 and g.book:quiet(),detail) end
end
local total,bad=0,0
local function run(f,...)
  total=total+1
  local ok,msg=pcall(f,...)
  if not ok then print("FAIL",msg);bad=bad+1 end
end
for _,first in ipairs({"A","B"})do
  for _,mode in ipairs({"forward","reverse","idle host","early","middle","lost","one slot","different bag","different actor","different item","partial","failed write"})do
    run(trial,first,mode)
  end
end
local function normal(first,mode)
  local t={now=3}
  local h,g=side(t,true),side(t,false)
  prepare(t,h,g,mode)
  if mode=="take" then
    g.A.stock[0].n=2;g.bag.stock[95]=fabric(1)
  elseif mode=="deposit" then
    g.B.stock[0]=g.bag.stock[94];g.bag.stock[94]=nil
  elseif mode=="host only" then h.A.stock[0].n=2;h.bag.stock[94]=fabric(1) end
  t.now=10
  g:register();g.book:tick(t.now)
  assert(#g.out==2)
  g:deliver(first,h);g:flush(h);h:flush(g)
  pump(t,h,g,18)
  local a=(mode=="take" or mode=="host only") and 2 or 3
  local b=mode=="deposit" and 1 or 0
  local expected=(mode=="take" or mode=="deposit") and 1 or 0
  local detail=table.concat({mode,first,count(h.A),count(h.B),count(g.A),count(g.B),table.concat(g.ops,","),tostring(g.book:quiet()),table.concat(g.notes,",")},"/")
  assert(g.book:quiet() and #g.ops==expected and h.writes==expected,detail)
  assert(count(g.A)==a and count(h.A)==a and count(g.B)==b and count(h.B)==b,detail)
  assert(count(h.A)+count(h.B)+count(g.bag)+count(h.bag)==4,detail)
end
for _,first in ipairs({"A","B"})do
  for _,mode in ipairs({"take","deposit","host only","idle"})do run(normal,first,mode) end
end
print(("Startup chests %d/%d"):format(total-bad,total))
assert(bad==0)

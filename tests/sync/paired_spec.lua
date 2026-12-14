-- Uses both actual C instances, real QueueItem / CancelCurrentItem hook
-- definitions from world_sync, and mocked native changes between callbacks.
local dir=...
local function text(n)
  local f=assert(io.open(dir.."/"..n,"rb"))
  local v=f:read("a"):gsub("\r","")
  f:close()
  return v
end
local source=text("world_sync.lua")
local start=assert(source:find('for _, fn in ipairs({ "QueueItem", "SetPaused", "CancelCurrentItem"',1,true))
local stop=assert(source:find('RegisterLoadMapPreHook',start,true))
local hook=source:sub(start,stop-1)
local B,C,F=require("boxes"),require("chests"),require("fabricator_inputs")
local function obj(id,kind)
  return {IsValid=function()return true end,GetAddress=function()return id end,
    GetClass=function()return {GetFName=function()return {ToString=function()return kind end}end}end,
    IsActorBeingDestroyed=function()return false end,
    K2_GetActorLocation=function()return {X=0,Y=0,Z=0}end}
end
local function stock(n)
  return n>0 and {[1]={path="/Game/Data/Assets/Materials/DA_Material_Silicon.DA_Material_Silicon",n=n,hex="",flags=1}} or {}
end
local function count(inv)
  local n=0;for _,v in pairs(inv.stock)do n=n+v.n end;return n
end
local function change(inv,n)
  inv.stock=stock(count(inv)+n)
end
local function weak(o)return {Get=function()return o end}end
local function scene(cold)
  local t={now=0}
  local world,pawn,printer,component=obj(1),obj(2),obj(3,"BP_Module_Fabricator_C"),obj(4,"VoyageFabricatorComponent")
  local function here()return world end
  pawn.GetWorld,component.GetWorld=here,here
  component.GetOwner=function()return printer end
  printer.VoyageFabricator=component
  component.CurrentInventories={}
  local function peer(host)
    local x={out={},writes=0,bagReads=0,bagWrites=0}
    local api={now=function()return t.now end,read=function(h)if not h.bad then return h.stock end end,
      distance=function()return 1991 end,cap=function()return 32 end,
      write=function(h,v)x.writes=x.writes+1;h.stock=v;return true end,
      log=function(s)x.last=s end,bag=function()x.bagReads=x.bagReads+1;return {}end,
      undo=function()x.bagWrites=x.bagWrites+1;return false end,
      send=function(...)
        local f={...};for i,v in ipairs(f)do f[i]=tostring(v)end
        x.out[#x.out+1]=f
      end}
    local b=C.new(api);x.book=b
    b:reset(host)
    for i,k in ipairs({"A","B","C"})do
      local a,inv=obj(100+i),obj(200+i)
      inv.GetWorld=here;inv.GetOwner=function()return a end
      x[k]={a=a,inv=inv,stock=stock(i==1 and 6 or 3)}
      b:add(k,x[k])
      if not host then table.insert(component.CurrentInventories,weak(inv))end
    end
    return x
  end
  local h,g=peer(true),peer(false)
  local input=F.new(g.book,function(id)return ({[101]="A",[102]="B",[103]="C"})[id]end)
  local callbacks={}
  local env=setmetatable({
    RegisterHook=function(path,pre,post)
      callbacks[path:match(":(%w+)$")]={pre=pre,post=post}
      return 1,2
    end,
    core={connected=true},Net={connected=true,role="C"},W={inputs6=input},fabLog2=30,
    try=function(f,...)local ok,z=pcall(f,...);assert(ok,z);return z end,
    pawn=pawn,world=world,os={clock=function()return t.now end}
  },{__index=_G})
  assert(load(hook,"@production-hooks","t",env))()
  t.h,t.g,t.c,t.env=h,g,component,env
  function t:hook(fn,key)
    local callback=callbacks[fn][key]
    if not callback then return end
    local n,m,b,r=#g.out,g.writes,g.bagWrites,g.bagReads
    assert(select("#",callback({get=function()return component end}))==0,"native callback override")
    assert(#g.out==n and g.writes==m and g.bagWrites==b and g.bagReads==r,"mutation inside callback")
  end
  function t:act(fn,mutation)
    self:hook(fn,"pre")
    if mutation then mutation()end
    t.now=t.now+.007
    self:hook(fn,"post")
  end
  function t:print(mutation) self:act("QueueItem",mutation) end
  function t:cancel(mutation) self:act("CancelCurrentItem",mutation) end
  function t:guard(k)
    local b=g.book.boxes[k]
    return b.blocked or b.primeCheck or b.craftUntil and b.craftUntil>=self.now or false
  end
  function t:flush(a,b)
    while #a.out>0 do b.book:receive(table.remove(a.out,1)) end
  end
  function t:tick()
    self.now=self.now+.26
    input:tick(self.now,world,pawn,{printer})
    g.book:tick(self.now);h.book:tick(self.now)
  end
  function t:pump(n)
    for i=1,n do self:tick();self:flush(g,h);self:flush(h,g)end
  end
  function t:verify(A,B1,C1)
    for key,n in pairs({A=A,B=B1,C=C1})do
      assert(count(g[key])==n and count(h[key])==n,key.." counts "..count(g[key])..","..count(h[key]).." expected "..n)
    end
    assert(g.book:quiet() and g.bagWrites==0)
  end
  if not cold then t:pump(8);t:verify(6,3,3)end
  return t,g,h
end
local failed,n=0,0
local function case(name,f)
  local ok,msg=pcall(f)
  n=n+1
  if not ok then failed=failed+1 end
  print((ok and "PASS " or "FAIL ")..name..(ok and "" or " "..tostring(msg)))
end
case("debit and two untouched ship inputs",function()
  local t,g,h=scene()
  t:print(function()change(g.A,-2)end)
  assert(t:guard("A") and not t:guard("B") and not t:guard("C"))
  t:pump(5);t:verify(4,3,3)
end)
case("bag-only payment or rejected empty request",function()
  local t,g,h=scene()
  t:print()
  assert(not t:guard("A") and not t:guard("B") and not t:guard("C"))
  t:pump(5);t:verify(6,3,3)
end)
case("cancel without issue and no refund",function()
  local t,g=scene()
  t:cancel()
  assert(not t:guard("A") and not t:guard("B"))
  t:pump(5);t:verify(6,3,3)
end)
case("cancel observed refund after broad watch has expired",function()
  local t,g,h=scene()
  t:print(function()change(g.A,-2)end)
  t:pump(22);t:verify(4,3,3)
  t:cancel(function()change(g.A,2)end)
  assert(t:guard("A") and not t:guard("B"))
  t:pump(10);t:verify(6,3,3)
end)
case("cancel without delivery before initial debit ACK",function()
  local t,g,h=scene()
  t:print(function()change(g.A,-2)end)
  t:tick();t:flush(g,h)
  t:cancel(function()change(g.A,2)end)
  t:tick();t:flush(h,g);t:pump(10);t:verify(6,3,3)
end)
case("back-to-back orders on the same stack, first ACK delayed",function()
  local t,g,h=scene()
  t:print(function()change(g.A,-2)end)
  t:tick();t:flush(g,h)
  t:print(function()change(g.A,-2)end)
  t:tick();t:flush(h,g)
  assert(t:guard("A") and not t:guard("B"))
  t:pump(8);t:verify(2,3,3)
end)
case("second order does not clear first order guard",function()
  local t,g,h=scene()
  t:print(function()change(g.A,-2)end)
  t:print(function()change(g.B,-1)end)
  assert(t:guard("A") and t:guard("B") and not t:guard("C"))
  t:pump(10);t:verify(4,2,3)
end)
case("two peers spend the same stack, total fits",function()
  local t,g,h=scene()
  t:print(function()change(g.A,-2)end);change(h.A,-2)
  t:pump(10);t:verify(2,3,3)
end)
case("chest B to C transfer while printer debits A",function()
  local t,g,h=scene()
  change(g.B,-1);change(g.C,1)
  t:print(function()change(g.A,-2)end)
  assert(t:guard("A") and not t:guard("B") and not t:guard("C"))
  t:pump(10);t:verify(4,2,4)
end)
case("transfer from charged chest to adjacent one, sufficient stock",function()
  local t,g,h=scene()
  t:print(function()change(g.A,-2)end)
  change(g.A,-1);change(g.B,1)
  t:pump(10);t:verify(3,4,3)
end)
case("unreadable post sample remains guarded",function()
  local t,g,h=scene()
  t:print(function()g.A.bad=true end);g.A.bad=nil
  assert(t:guard("A") and not t:guard("B"))
end)
case("pre source vanishes from list after debit",function()
  local t,g,h=scene()
  t:print(function()change(g.A,-2);table.remove(t.c.CurrentInventories,1)end)
  assert(t:guard("A") and not t:guard("B"))
  t:pump(10);t:verify(4,3,3)
end)
case("late post, different owner, disconnected world and missing callback retain guards",function()
  for _,mode in ipairs({"late","owner","link","none"})do
    local t,g,h=scene()
    t:hook("QueueItem","pre")
    if mode=="late" then t.now=t.now+.9
    elseif mode=="owner" then t.c.GetOwner=function()return t.env.pawn end
    elseif mode=="link" then g.book:reset(false)end
    if mode~="none" then t:hook("QueueItem","post")end
    assert(t:guard("A") and t:guard("B"),mode)
  end
end)
case("duplicate weak entries, cold startup",function()
  local t,g=scene(true)
  table.insert(t.c.CurrentInventories,weak(g.B.inv))
  t:print(function()change(g.A,-2)end)
  assert(t:guard("A") and not t:guard("B"))
  t:pump(10);t:verify(4,3,3)
end)
case("no host mutation from guest-only callbacks",function()
  local t,g,h=scene()
  t.env.Net.role="H";t:print();t:cancel()
  assert(not t:guard("A") and not t:guard("B") and not t:guard("C"))
end)
case("denied shared overdraw never writes the guest backpack",function()
  local t,g,h=scene()
  t:print(function()change(g.A,-4)end);change(h.A,-4)
  t:pump(8)
  assert(g.book.boxes.A.blocked and g.bagWrites==0 and count(h.A)==2)
end)
print(("Paired hooks %d/%d"):format(n-failed,n))
assert(failed==0)

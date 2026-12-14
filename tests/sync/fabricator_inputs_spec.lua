local Feed,C=require("fabricator_inputs"),require("chests")
local now=0
local function obj(id,kind)
  return {IsValid=function(self)return not self.gone end,GetAddress=function()return id end,
    IsActorBeingDestroyed=function()return false end,
    GetClass=function()return {GetFName=function()return {ToString=function()return kind end} end}end,
    K2_GetActorLocation=function(self)return {X=self.x or 0,Y=0,Z=0}end}
end
local world,pawn,printer=obj(1),obj(2),obj(3,"BP_Module_Fabricator_C")
local hand,c=obj(4,"VoyageFabricatorComponent"),obj(5,"VoyageFabricatorComponent")
local box,inv=obj(6),obj(7)
local function here()return world end
pawn.GetWorld,hand.GetWorld,c.GetWorld,inv.GetWorld=here,here,here,here
hand.GetOwner=function()return pawn end
c.GetOwner=function()return printer end
inv.GetOwner=function()return box end
local guest={a=box,inv=inv}
local function weak(o)return {Get=function()return o end}end
local function state(a,b)
  local function mat(k,n)return {path="/Game/Materials/"..k.."."..k,n=n,flags=1,hex=""}end
  return {[1]=mat("Silicon",a),[6]=mat("Aluminium",b)}
end
local function side(host)
  local out={}
  local t=host and {} or guest
  t.d=state(6,22)
  local book=C.new({now=function()return now end,distance=function()return 1990 end,
    read=function(h)return h.d end,cap=function()return 20 end,
    write=function(h,v)h.d=v;return true end,bag=function()return {}end,log=function()end,
    send=function(...)
      local s={...};for i,v in ipairs(s)do s[i]=tostring(v)end
      out[#out+1]=s
    end})
  book:reset(host);book:add("box",t)
  return {book=book,data=t,out=out}
end
local function flush(src,dst)
  while #src.out>0 do assert(dst.book:receive(table.remove(src.out,1)))end
end
for _,mode in ipairs({"old","printer","hand","prime","cancel","loss"})do
  now=0
  local h,g=side(true),side(false)
  local f=Feed.new(g.book,function(addr)if addr==6 then return "box" end end)
  local list={weak(inv),weak(nil),weak(obj(10)),weak({})}
  hand.CurrentInventories,c.CurrentInventories={},{}
  printer.VoyageFabricator,pawn.VoyageFabricator=c,hand
  if mode=="hand" then hand.CurrentInventories=list
  elseif mode~="old" then c.CurrentInventories=list end
  local function tick()
    now=now+.26
    f:tick(now,world,pawn,{printer})
    g.book:tick(now);h.book:tick(now)
    flush(g,h);flush(h,g)
  end
  if mode=="prime" then f:prime(c,pawn,world,now)
  else for _=1,10 do tick()end end
  guest.d=state(4,20)
  if mode=="loss" then c.CurrentInventories={} end
  for _=1,12 do tick()end
  local a,b=guest.d,h.data.d
  assert(g.book:quiet() and h.book:quiet())
  if mode=="old" then
    assert(b[1].n==6 and b[6].n==22 and a[1].n==4 and a[6].n==20)
  else
    for _,s in ipairs({a,b})do assert(s[1].n==4 and s[6].n==20,mode)end
    if mode=="cancel" then
      guest.d=state(6,22)
      for _=1,10 do tick()end
      assert(h.data.d[1].n==6 and h.data.d[6].n==22)
    end
  end
end
local g=side(false)
local f=Feed.new(g.book,function(id)return "box" end)
local impostor=obj(80)
impostor.GetOwner,impostor.GetWorld=inv.GetOwner,inv.GetWorld
c.CurrentInventories={weak(impostor)}
f:prime(c,pawn,world,now);assert(not g.book.boxes.box.supply)
c.CurrentInventories={weak(inv)}
printer.x=6000;f:prime(c,pawn,world,now);assert(not g.book.boxes.box.supply)
printer.x=0;f:prime(c,pawn,obj(82),now);assert(not g.book.boxes.box.supply)
c.GetOwner=function()return pawn end;f:prime(c,pawn,world,now);assert(not g.book.boxes.box.supply)
assert(not g.book:source("box",{},now,true))
print("Distant and invalid fabrication inputs OK")

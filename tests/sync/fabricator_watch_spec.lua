-- Real polling, chest protocol and slot codec. The clock, components,
-- inventories and delivery between the two peers are local test doubles.
local Inputs,Chests,Boxes=require("fabricator_inputs"),require("chests"),require("boxes")
local serial=0
local function object(kind,world)
  serial=serial+1
  return {id=serial,world=world,x=0,
    IsValid=function()return true end,GetAddress=function(o)return o.id end,
    GetWorld=function(o)return o.world end,GetOwner=function(o)return o.owner end,
    IsActorBeingDestroyed=function(o)return o.dying end,
    K2_GetActorLocation=function(o)return {X=o.x,Y=0,Z=0}end,
    GetClass=function()return {GetFName=function()return {ToString=function()return kind end}end}end}
end
local function stock(n)return {[0]={path="/Game/Test/Sample.Sample",flags=1,hex="",n=n}}end
local function copy(t)return assert(Boxes.parse(Boxes.format(t)))end
local function key(i)return "test"..i..":BP_Inventory_PlayerBox_C" end
local target=key(9)
local function trial(cold,delta)
  local world,other=object(),object()
  local function printer(kind,w)
    local a=object(kind,w)
    local f=object("VoyageFabricatorComponent",world)
    a.VoyageFabricator,f.owner,f.CurrentInventories=f,a,{}
    return a,f
  end
  local pawn,hand=printer("Player",world)
  -- The station actor reports a different world. Its owned component and
  -- the resolved inventory references still belong to the active world.
  local station,machine=printer("BP_Module_Fabricator_C",other)
  local now,lookup,events=0,{},{}
  local function peer(host)
    local s={bag=stock(5),out={},slots={},writes=0}
    s.book=Chests.new{
      now=function()return now end,cap=function()return 8 end,
      distance=function(h)return h.distance end,chestId=function(h)return h.inv.id end,
      bag=function()return copy(s.bag),1 end,read=function(h)return copy(h.stock)end,
      write=function(h,nextStock)
        assert(host and h==s.slots[target] and h.observed==Boxes.format(h.stock))
        s.writes=s.writes+1;h.stock=copy(nextStock);return true
      end,
      log=function()end,
      send=function(...)
        local f={...};for i,v in ipairs(f)do f[i]=tostring(v)end
        s.out[#s.out+1]=f
        if f[3]==target then events[#events+1]=f end
      end}
    s.book:reset(host)
    for i=1,9 do
      local a,inv=object("Box",world),object("Inventory",world)
      inv.owner=a
      local h={a=a,inv=inv,stock=stock(10+i),distance=3500}
      s.slots[key(i)]=h
      s.book:add(key(i),h)
      if not host then
        lookup[a.id]=key(i)
        local ref={Get=function()return inv end}
        machine.CurrentInventories[i]=ref
        if i<=6 then hand.CurrentInventories[i]=ref end
      end
    end
    return s
  end
  local g,h=peer(false),peer(true)
  local inputs=Inputs.new(g.book,function(id)return lookup[id]end)
  local function flush(a,b)
    while #a.out>0 do b.book:receive(table.remove(a.out,1)) end
  end
  local function poll(rounds)
    for _=1,rounds do
      now=now+.25
      inputs:tick(now,world,pawn,{station})
      g.book:tick(now);h.book:tick(now)
      flush(g,h);flush(h,g)
    end
  end
  local function watched(total)
    for i=1,9 do
      local b=g.book.boxes[key(i)]
      if i<=total then
        assert(b.base and not b.rest and b.supply>now,"missing live source "..i)
      else
        assert(b.rest and b.rest.stock and b.rest.bag and not b.base and b.supply<=now,"missing rest "..i)
      end
    end
  end
  station.x=2500;poll(24);watched(9)
  station.x=5000;poll(24);watched(9)
  station.x=5001;poll(8);watched(9) -- Grace interval after the last supply poll.
  poll(16);watched(6)
  station.x=2500;machine.world=other;poll(8);watched(6)
  machine.world=world;station.dying=true;poll(8);watched(6)
  station.dying=false;machine.owner=pawn;poll(8);watched(6)
  machine.owner=station;poll(12);watched(9)
  if cold then station.x=5001;poll(24);watched(6) end
  assert(g.writes==0 and h.writes==0)
  -- One balanced native transfer while disconnected. Restore the printer
  -- list on return, without erasing the last closed preimage.
  events={}
  g.slots[target].distance=100
  g.slots[target].stock,g.bag=stock(19+delta),stock(5-delta)
  g.book:reset(false);h.book:reset(true)
  station.x=2500;poll(16)
  local q,s,e,ok=table.unpack(events)
  assert(#events==4 and q[2]=="Q" and s[2]=="S")
  if cold then
    assert(q[6]=="R" and s[6]=="refresh" and s[5]==q[5])
  else
    assert(not q[6] and s[6]=="sync")
  end
  assert(e[2]=="E" and ok[2]=="S" and ok[6]=="ok" and ok[5]==e[4])
  assert(g.writes==0 and h.writes==1 and g.book:quiet() and h.book:quiet())
  assert(g.bag[0].n==5-delta and h.bag[0].n==5)
  for i=1,9 do
    local want=Boxes.format(stock(10+i+(i==9 and delta or 0)))
    assert(Boxes.format(h.slots[key(i)].stock)==want and Boxes.format(g.slots[key(i)].stock)==want)
  end
end
for _,delta in ipairs({-1,1})do trial(false,delta);trial(true,delta)end
print("Station supply, hand references, idle expiry and paired refresh OK")

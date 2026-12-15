-- Two real Lua cores and the production recycler adapters. Unreal objects
-- and the recipe below are fixtures. A physical output is counted once.
local dir=...
local f=assert(io.open(dir.."/world_sync.lua","rb"))
local code=f:read("a");f:close()
local function section(a,b)
  return code:sub(assert(code:find(a,1,true)),assert(code:find(b,1,true))-1)
end
local Core,Boxes,Runtime,Recycler=require("sync_core"),require("boxes"),require("runtime_actor"),require("recycler")
local cargo7=type(require("cargo").stamp)=="function"
local adapter=section("function xa.recyclerRoom()","local unknownSock = {}")
local itemRegistration
if cargo7 and code:find("core.api.itemOrigin",1,true) then
  local i=assert(code:find("local function register(a, isNew)",1,true))
  local first=assert(code:find("if k.item then",i,true))
  local last=assert(code:find("if k.cable then",first,true))
  itemRegistration="local a,isNew=...;local addr=a:GetAddress();local reg={keys={}};local k={item=true};"
    ..code:sub(first,last-1)
end
local key="-1234:BP_Module_Recycler_C"
local mesh="/Game/Blueprints/BP_DynamicMeshActor.BP_DynamicMeshActor_C"
local function material(x)return "/Game/Data/Assets/Materials/DA_Material_"..x..".DA_Material_"..x end
local iron,rubber,plastic=material("Iron"),material("Rubber"),material("Plastic")
local function slot(p,n)return {path=p,n=n,flags=0,hex=""} end
local world=string.rep("c",32)
local dummy=0
FName=function(n)return n end
local function param(v)return {get=function()return v end} end
local function object(name,owner)
  dummy=dummy+1
  local o={address=dummy,name=name,owner=owner}
  function o:IsValid()return not self.gone end
  function o:IsActorBeingDestroyed()return self.dying or false end
  function o:GetAddress()return self.address end
  function o:GetFName()return self end
  function o:ToString()return self.name end
  function o:GetOwner()return self.owner end
  function o:GetWorld()return self.world end
  function o:GetClass()return self.class end
  function o:GetNumOccupiedSlots()local n=0;for _ in pairs(self.slots)do n=n+1 end;return n end
  function o:GetTotalNumItems()local n=0;for _,v in pairs(self.slots)do n=n+v.n end;return n end
  return o
end
local function item(s,pid,path,n)
  local a=object("item")
  a.class,a.world,a.pid=object(mesh),s.world,pid
  function a:K2_GetActorLocation()return {X=10,Y=20,Z=30} end
  a.root=object("mesh",a)
  function a:K2_GetRootComponent() return self.root end
  function a:GetAttachParentActor() end
  function a:HasAnyFlags() return false end
  function a.root:GetAttachParent() end
  function a.class:GetFName() return {ToString=function() return "BP_DynamicMeshActor_C" end} end
  a.InternalInventory=object("InternalInventory",a)
  a.InternalInventory.slots={[0]=slot(path,n)}
  a.pc=object("Persistent",a)
  a.pc.PersistentUniqueIdRuntime,a.pc.RuntimeActorClass=tonumber(pid),a.class
  a.pc.PersistentUniqueId=tonumber(pid)+100000
  function a:ActorHasTag(t)return t=="PersistentRuntimeSpawned" end
  s.reg[a.address]={pid=pid}
  return a
end
local function pose()
  return {x=10,y=20,z=30,w=0,p=0,r=0,binding="L"}
end
local function side(tag,unavailable,origin)
  local key=origin or key
  local s={t=1,world=object("world"),reg={},wire={},logs={},writes=0,born=0,deaths=0,bag=0,
    net={worldId=world,connected=true,role=tag}}
  local function log(m)s.logs[#s.logs+1]=m end
  local function describe(a)
    local x,r=a.InternalInventory.slots[0],pose()
    r.class,r.items=mesh,x.path.."="..x.n
    return r
  end
  local api={now=function()return s.t end,log=log,send=function(m)s.wire[#s.wire+1]=m end,
    canSpawn=function()return true end,cargoAllowed=Runtime.cargo,pose=pose,describe=describe,
    spawn=function(r)
      assert(#r.items==1)
      s.born=s.born+1
      local pid=tostring(-50000-s.born)
      return pid,item(s,pid,r.items[1].path,r.items[1].n)
    end,
    move=function(a,r) if r.held then s.lastHeld=a.pid end end,
    label=function(a)return a.InternalInventory.slots[0].path end,
    destroy=function(a)
      s.deaths=s.deaths+1
      s.c:itemEnd(a.pid,0,a.InternalInventory.slots[0].path)
      a.gone=true
    end}
  s.c=Core.new(api,tag);s.c.connected=true
  if cargo7 then
    function api.cargoWorld()if s.net.connected then return s.net.worldId end end
    function api.itemCurrent(a,pid)return a:IsValid() and a.pid==pid and a.world==s.world end
    function api.itemBasis(a,pid)
      if api.itemCurrent(a,pid) then return "U"..a.pc.PersistentUniqueId end
    end
  end
  local xa={now=api.now,log=log,read=function(h)return h.inv.slots end,
    quick=function(h)return h.inv:GetNumOccupiedSlots() end,distance=function()return 50 end,
    send=function(...)s.c:send(...) end,write=function()s.writes=s.writes+1;return false end}
  local b=Boxes.new(xa);b.host=tag=="H"
  local a=object("recycler")
  a.class,a.world=object("BP_Module_Recycler_C"),s.world
  a.IsGroundRecycler=false
  a.Box=object("Box",a)
  a.parent=object("barge")
  a.key=key
  a.parent.world,a.parent.class=s.world,object("BP_Boat_Barge_C")
  s.reg[a.parent.address]={boat="BP_Boat_Barge_C"}
  function a:GetAttachParentActor()return self.parent end
  a.BP_Physical_Inventory_Output=object("output",a)
  a.BP_Physical_Inventory_Output.class=object("BP_Physical_Inventory_Output_C")
  s.c.movers[key]=a
  local reg={mover=key,machine={}}
  s.reg[a.address]=reg
  for i,name in ipairs({"VoyageBaseInventory","OutputInventoryNew","HiddenPhysicalRecycleInventory"}) do
    local k=key.."#inv"..i
    local inv=object(name,a)
    inv.Type,inv.world,a[name]=i==2 and 1 or 4,s.world,inv
    inv.slots={}
    reg.machine[i]=k
    b:add(k,{a=a,inv=inv,recycler=true})
  end
  a.BP_Physical_Inventory_Output.TargetInventory=a.OutputInventoryNew
  local sub=object("sub")
  function sub:IsPersistentActor(x)return x.pc~=nil end
  function sub:GetPersistentActorComponent(x)return x.pc end
  local W={runtime=Runtime}
  s.hooks={}
  local function hook(path,fn,post)
    local name=assert(path:match(":([%w_]+)$"))
    if name==unavailable then error("missing event") end
    if post then
      -- Native post arguments start with ctx, result. None of the engine's
      -- original argument wrappers should be needed to decode that result.
      s.hooks[name]=function(ctx,...)
        local args=table.pack(...)
        assert(fn(ctx,table.unpack(args,1,args.n-1))==nil)
        assert(post(ctx,args[args.n])==nil)
      end
    else s.hooks[name]=fn end
    if name=="CanStartRecycling" then s.hook=fn end
    return 10,10
  end
  local k=object("Kismet")
  function k:K2_TimerExists(m,fn)
    assert(m==a and fn=="CheckOverlaps")
    return true
  end
  function k:K2_IsTimerPaused()return s.paused==true end
  function k:K2_IsTimerActive()return not s.paused end
  function k:K2_GetTimerRemainingTime()return .048 end
  function k:K2_PauseTimer(m,fn)
    assert(tag=="C" and self:K2_TimerExists(m,fn) and not s.paused)
    s.paused=true
  end
  function k:K2_UnPauseTimer(m,fn)
    assert(tag=="C" and self:K2_TimerExists(m,fn) and s.paused)
    s.paused=false
  end
  local env=setmetatable({xa=xa,api=api,core=s.c,W=W,Net=s.net,world=s.world,boxes=b,
    StaticFindObject=function(path)assert(path=="/Script/Engine.Default__KismetSystemLibrary");return k end,
    LoopInGameThreadWithDelay=function(ms,f)assert(ms==250);s.watchdog=f end,
    byAddr=s.reg,subsystem=sub,pidOf=function(x)return x.pid end,try=function(fn,...)return fn(...) end,
    os={clock=api.now},RegisterHook=hook,
    stateKey=function(o)return o.key end,
    path=function(o)return o.name end,log=log,
    ok=function(o)return o and o:IsValid() end,dying=function(o)return o.dying end},{__index=_G})
  assert(load(adapter,"@recycler-adapter","t",env))()
  if itemRegistration then
    env.Core,env.scanned2,env.NEW_RADIUS=Core,true,900
    env.dist=function()return s.distance or 1320 end
    env.pidOf=function(x)return x.pid,x.pc end
    W.cargoStable=function(pc)return tostring(pc.PersistentUniqueId) end
    s.register=assert(load(itemRegistration,"@recycler-register","t",env))
  end
  s.r=Recycler.new(s.c,xa.recyclerApi())
  W.recycler7=s.r
  s.r:watch(reg)
  local original=RegisterHook
  RegisterHook=hook
  W.recyclerHook()
  RegisterHook=original
  -- Keep the production actor/hand guards, with fixture components and a read-only pawn.
  sub.world=s.world
  local pawn=object("pawn")
  pawn.world=s.world
  function pawn:IsAlive() return true end
  function pawn:GetGrabbedObject() return s.hand and s.hand.root end
  env.pawn,env.kindOf,env.onBoard=pawn,function() return {item=true} end,function() end
  local guards=section("function api.cargoWorld()","function api.destroy(a)")
    ..section("function api.cargoRemoval(a,pid,item)","function W.cargoPierParts(a,pid,item,observe)")
  assert(load(guards,"@cargo-native-guards","t",env))()
  assert((s.hook~=nil)==(unavailable~="CanStartRecycling"))
  local lost=unavailable=="RemoveItem" or unavailable=="DropItem" or unavailable=="SpawnActorForItem"
  assert((W.recyclerEvents==true)==(not lost))
  s.boxes,s.api,s.xa,s.machine=b,api,xa,a
  function s:drain(prefix)
    local out,keep={},{}
    for _,m in ipairs(self.wire) do
      if m:sub(1,#prefix)==prefix then out[#out+1]=m else keep[#keep+1]=m end
    end
    self.wire=keep
    return out
  end
  function s:take(prefix)
    local messages=self:drain(prefix)
    assert(#messages==1,prefix.." expected 1, got "..#messages)
    return messages[1]
  end
  function s:advance(dt)self.t=self.t+dt;self.c:flushItems(self.t);self.r:tick(self.t);self.boxes:tick(self.t) end
  function s:receive(line)
    if line:sub(1,3)=="i7\t" then return self.r:receive(line,self.t) end
    self.c:receive(line)
  end
  function api.hand() end
  function api.grabbed() if s.hand then return s.hand.pid,s.hand end end
  local move, destroy, spawn=api.move,api.destroy,api.spawn
  function api.spawn(r)
    local pid,a=spawn(r)
    s.c.cargo:stamp(s.c,pid,tostring(a.pc.PersistentUniqueId))
    return pid,a
  end
  function api.move(a,r)
    assert(a~=s.hand and not a.gone and a~=s.other,"driving a native hand, gone body or bystander")
    s.moves=(s.moves or 0)+1
    move(a,r)
  end
  function api.destroy(a)
    assert(a~=s.hand and not a.gone and a==s.input,"destroying wrong actor")
    s.reg[a.address]=nil
    destroy(a)
  end
  return s
end

local tire="/Game/Data/Assets/Loot/New/TrashTrash/DA_ItemLoot_TireB.DA_ItemLoot_TireB"
local function feed(s,pid)
  local a=item(s,pid,tire,1)
  s.c:note(pid)
  if cargo7 then s.c.cargo:stamp(s.c,pid,tostring(a.pc.PersistentUniqueId)) end
  s.c:itemBegin(pid,a,false)
  if not s.api.itemCurrent then
    function s.api.itemCurrent(h,k)return s.c.items[k]==h and not h.gone end
  end
  return a
end
local function eligible(s,a,mode)
  local asset=object(tire)
  local output=mode=="wrong-asset" and object(plastic) or asset
  s.hooks.CanRecycleItem(param(s.machine),param(asset),param(a),param(0),param(mode~="refused"),
    nil,param(output),param(mode=="partial" and 1 or 0))
end
local function hit(s,a)s.hooks.OnActorOverlapWithBox(param(s.machine),param(a)) end

-- A frame first delivers lines emitted in a previous frame, then ticks both
-- cores and both recyclers. Replies stay queued until the next frame.
local function count(s,prefix)
  local n=0
  for _,l in ipairs(s.tx) do if l:sub(1,#prefix)==prefix then n=n+1 end end
  return n
end
local function logged(s,text)
  for _,l in ipairs(s.logs) do if l:find(text,1,true) then return true end end
end
local function step(h,g,n)
  for i=1,n do
    h.t,g.t=h.t+.05,g.t+.05
    local ho,go=h:drain(""),g:drain("")
    local function deliver(a,b,lines)
      for _,l in ipairs(lines) do
        a.tx[#a.tx+1]=l
        if not (b.noLease and l:find("^i7\tB\t")) then
          b:receive(l)
        end
      end
    end
    deliver(h,g,ho);deliver(g,h,go)
    for _,s in ipairs({h,g}) do
      s.c:tick()
      s.r:tick(s.t)
      s.boxes:tick(s.t)
      assert(s.writes==0 and not s.other.gone and s.c.items[s.other.pid]==s.other)
    end
  end
end
local function pair(source,order)
  local h,g=side("H"),side("C")
  for _,s in ipairs({h,g}) do
    s.tx={}
    s.other=feed(s,"770")
    s.distance=100
    if source=="saved" then
      s.input=feed(s,"771")
    elseif s.c.tag==source then
      s.input=item(s,"-771",tire,1)
      s.reg[s.input.address]=nil
      assert(s.register(s.input,true))
    end
  end
  step(h,g,36)
  local id=source=="saved" and "771" or source.."-771"
  for _,s in ipairs({h,g}) do
    local a=assert(s.c.items[s.c:loc(id)],"missing initial input "..source.." on "..s.c.tag)
    assert(not s.input or s.input==a)
    s.input=a
    assert(s.api.itemCurrent(a,a.pid) and s.c:net(a.pid)==id and s.c.cargo:known(s.c,a.pid,id))
    assert(s.api.cargoRemoval(a,a.pid,tire)=="free")
  end
  assert(g.paused and g.hook(param(g.machine))==false and h.hook(param(h.machine))==nil)
  if order=="H" then h.hand=h.input;step(h,g,8)
  elseif order=="C" then g.hand=g.input;step(h,g,8)
  elseif order=="before-poll" then h.hand=h.input;step(h,g,1) end
  h.hand,g.hand=h.input,g.input
  if order=="early-regrab" then
    step(h,g,2)
    local t=g.c.cargo.incoming[g.input.pid]
    assert(t and not t.liveLoose and not t.gripProof and g.c.cargo.yielding[g.input.pid])
    g.hand=nil
    step(h,g,1)
    assert(t.released)
    g.hand=g.input
  end
  step(h,g,12)
  assert(count(h,"m7\tG\t")>0 and count(g,"m7\tA\t")>0)
  if order=="C" then
    assert(count(h,"m7\tA\t")>0 and count(g,"M\t")>0)
  elseif not order or order=="same" then
    assert(count(g,"m7\tG\t")>0 and count(h,"m7\tB\t")>0 and count(h,"m7\tA\t")==0)
  end
  assert(h.c.cargo.turns[h.input.pid].ack and not h.c.cargo.incoming[h.input.pid])
  assert(not g.c.cargo.turns[g.input.pid] and g.c.cargo.yielding[g.input.pid])
  assert(h.api.itemHeld(h.input) and g.api.itemHeld(g.input))
  assert(g.api.cargoRemoval(g.input,g.input.pid,tire)=="same")
  return h,g,id
end
-- Explicit native fixture events. The test makes no claim that Unreal will
-- generate this recipe, the collision or the output for an actual tyre.
local function consume(s,id,mode)
  local a=s.input
  assert(not s.paused and s.c.items[a.pid]==a and not a.gone)
  assert(mode=="held" and s.hand==a or mode~="held" and not s.hand)
  assert(s.c:net(a.pid)==id and not s.c.tomb[id])
  if s.c.tag=="H" then
    if mode~="no-can" then eligible(s,a,mode) end
    if mode~="no-hit" then hit(s,mode=="other-hit" and s.other or a) end
  else assert(not s.hooks.CanRecycleItem and not s.hooks.OnActorOverlapWithBox) end
  s.reg[a.address]=nil
  s.c:itemEnd(a.pid,0,tire)
  a.gone,s.hand=true,nil
  if mode~="no-growth" then s.machine.HiddenPhysicalRecycleInventory.slots[15]=slot(rubber,2) end
end
local function materialize(s,missing)
  assert(s.machine.HiddenPhysicalRecycleInventory.slots[15].n==2)
  s.machine.HiddenPhysicalRecycleInventory.slots={}
  local pid=s.c.tag=="H" and "-780" or "-781"
  local a=item(s,pid,rubber,2)
  s.reg[a.address]=nil
  s.hooks.RemoveItem(param(s.machine.OutputInventoryNew),param(object(rubber)),param(2),nil,nil,param(2))
  s.hooks.SpawnActorForItem(nil,param(s.world),nil,nil,param({ItemCount=2}),nil,param({a}))
  if not missing then s.hooks.DropItem(param(s.machine.BP_Physical_Inventory_Output)) end
  assert(s.register(a,true))
  return a
end
local function totals(s)
  local qty,bodies=0,0
  for _,a in pairs(s.c.items) do
    local x=a.InternalInventory.slots[0]
    if x and x.path==rubber and not a.gone then qty,bodies=qty+x.n,bodies+1 end
  end
  return qty,bodies
end
local function expect(s,n)
  local qty,bodies=totals(s)
  assert(qty==n*2 and bodies==n,s.c.tag.." bodies="..bodies.." amount="..qty)
end
local function oneResult(h,g)
  assert(h.r.confirmed==1 and h.r.amount==2 and g.r.confirmed==0)
  assert(count(h,"i7\tO\t")>=1 and count(g,"i7\tA\t")>=1)
  assert(count(h,"N\tH-780\t")>=1 and count(g,"N\tC-781\t")==0)
  for _,s in ipairs({h,g}) do
    expect(s,1)
    local a=assert(s.c.items[s.c:loc("H-780")])
    assert(a.InternalInventory.slots[0].path==rubber and a.InternalInventory.slots[0].n==2)
    assert(s.writes==0 and s.machine.HiddenPhysicalRecycleInventory:GetNumOccupiedSlots()==0)
  end
end
local function replay(h,g)
  -- Re-deliver the exact original output N, offer O and acknowledgment A.
  local before=h.born+g.born
  local n,o,a=0,0,0
  for _,l in ipairs(h.tx) do
    if l:find("N\tH-780\t",1,true)==1 then n=n+1;g:receive(l)
    elseif l:match("^i7\tO\t") then o=o+1;g:receive(l) end
  end
  for _,l in ipairs(g.tx) do if l:match("^i7\tA\t") then a=a+1;h:receive(l) end end
  assert(n>0 and o>0 and a>0)
  step(h,g,25)
  assert(before==h.born+g.born)
  oneResult(h,g)
end
local function guestGate(g)
  assert(g.paused and g.r:passive(g.reg[g.machine.address],g.t) and g.hook(param(g.machine))==false)
  assert(g.input==g.hand and not g.input.gone)
  assert(g.machine.HiddenPhysicalRecycleInventory:GetTotalNumItems()==0)
end
local function hostFirst(source,late)
  local h,g,id=pair(source)
  h.hand=nil
  step(h,g,2)
  consume(h,id)
  assert(h.c.endQ[h.input.pid].proof)
  if not late then
    guestGate(g);g.hand=nil
  end
  step(h,g,18)
  assert(count(h,"D\t"..id.."\t")==1 and h.c.tomb[id] and not h.c.items[h.input.pid])
  assert(count(h,"m7\tY\t")==1 and logged(h,"host physical intake verified"))
  if late then
    guestGate(g)
    assert(g.c.cargo.removal and not g.c.tomb[id] and g.deaths==0)
    assert(logged(g,"contested intake waiting for release") and not logged(g,"delete unconfirmed"))
    step(h,g,100)
    guestGate(g)
    assert(g.c.cargo.removal and not g.c.tomb[id] and g.deaths==0)
    g.hand=nil
    step(h,g,4)
    assert(g.c.tomb[id] and g.deaths==1 and g.input.gone and not g.c.cargo.removal)
    assert(logged(g,"recycler removal after release"))
  else assert(g.c.tomb[id] and g.deaths==1 and g.input.gone) end
  materialize(h)
  step(h,g,60)
  oneResult(h,g)
  replay(h,g)
  if late then
    step(h,g,900)
    assert(not g.c.items[g.input.pid] and g.c.tomb[id] and g.input.gone and g.deaths==1)
    assert(count(h,"D\t"..id.."\t")==1)
    assert(count(g,"D\t")==0 and count(g,"Q")==0)
    oneResult(h,g)
    -- A subsequent ordinary snapshot is redundant and idempotent.
    h.c:snapshot()
    step(h,g,30)
    assert(g.c.tomb[id] and g.deaths==1 and g.input.gone)
    oneResult(h,g)
  end
end
for _,source in ipairs({"saved","H","C"}) do
  hostFirst(source,false)
  hostFirst(source,true)
end
print("PASS H first, C releases before ordinary D: one verified result per peer, three ID origins")
print("PASS H first, C holds five seconds through ordinary D: no removal in hand, one after release, no residual 45s later (3/3)")

local function guestFirst(source,regrip)
  local h,g,id=pair(source)
  guestGate(g)
  -- Losing guest tries to feed first. Its local release does not claim
  -- the winning hand's body or give the guest an intake timer.
  g.hand=nil
  step(h,g,18)
  assert(h.hand==h.input and h.c.items[h.input.pid]==h.input and h.c.held==h.input.pid)
  assert(not h.c.tomb[id] and not g.c.tomb[id] and count(g,"D\t")==0)
  assert(h.machine.HiddenPhysicalRecycleInventory:GetTotalNumItems()==0)
  assert(h.moves==nil and count(g,"M\t")==0)
  h.hand=nil
  if regrip then
    -- Separate, accepted C transfer, after the H release. Let the host
    -- see a genuine held M and intake event, then hold through the D.
    step(h,g,36)
    g.hand=g.input
    step(h,g,12)
    guestGate(g)
    assert(count(h,"m7\tA\t")>0 and count(g,"M\t")>0 and h.lastHeld==h.input.pid)
    assert(h.c.cargo.incoming[h.input.pid].moved and g.c.cargo.turns[g.input.pid].ack)
  else step(h,g,2) end
  consume(h,id)
  assert(h.c.endQ[h.input.pid].proof.mark:sub(1,1)==(regrip and "C" or "H"))
  step(h,g,18)
  assert(count(h,"D\t"..id.."\t")==1 and h.c.tomb[id] and not h.c.items[h.input.pid])
  if regrip then
    assert(g.c.cargo.removal and g.deaths==0 and not g.c.tomb[id])
    assert(logged(h,"host physical intake verified") and logged(g,"recycler removal waiting"))
    for _,line in ipairs(h.tx) do if line:sub(1,2)=="D\t" then g:receive(line) end end
    assert(g.c.cargo.removal and g.deaths==0 and not g.c.tomb[id])
    g.hand=nil
    step(h,g,3)
    assert(logged(g,"recycler removal after release"))
  end
  assert(g.c.tomb[id] and g.input.gone and g.deaths==1)
  materialize(h)
  step(h,g,60)
  oneResult(h,g)
  replay(h,g)
  assert(h.deaths==0 and g.deaths==1 and count(g,"D\t")==0)
end
for _,source in ipairs({"saved","H","C"}) do
  guestFirst(source,false)
  guestFirst(source,true)
end
print("PASS C attempt first with paused guest timer, H still owns; H intake after C release (3/3)")
print("PASS fresh C grant after both release, verified extended D defers once, duplicate D/N/O/A harmless (3/3)")

-- Sensitivity check, NOT a claim of observed engine behavior: expire
-- the guest's machine lease, then provide a second, local sequence of
-- native events. Check both complete and deliberately incomplete proof.
local function leaseLost(missing)
  local h,g,id=pair("saved")
  g.noLease=true
  step(h,g,143)
  assert(not g.paused and not g.r:passive(g.reg[g.machine.address],g.t))
  assert(g.hook(param(g.machine))==nil and h.hand==h.input and g.hand==g.input)
  g.hand=nil
  consume(g,id)
  step(h,g,18)
  assert(not h.c.tomb[id] and h.c.items[h.input.pid]==h.input)
  assert(count(g,"D\t")==0)
  local extra=materialize(g,missing)
  step(h,g,48)
  assert(not extra.gone and g.c.items[extra.pid]==extra)
  assert((not not g.c.cargo.blocked[extra.pid])==not missing)
  assert((count(g,"N\tC-781\t")>0)==missing)
  h.hand=nil
  step(h,g,2)
  consume(h,id)
  step(h,g,18)
  materialize(h)
  step(h,g,70)
  assert(h.r.confirmed==0 and h.r.amount==0 and h.c.tomb[id] and count(g,"i7\tA\t")==0)
  expect(g,2);expect(h,missing and 2 or 1)
  if not missing then assert(logged(g,"unexpected guest output retained locally")) end
end
leaseLost(false);leaseLost(true)
print("LIMIT expired lease plus two injected native outputs: C retains extra locally; missing DropItem permits ordinary guest N on H; no verified receipt")

local function packets(source,mode)
  local h,g,id=pair(source)
  h.hand=nil
  step(h,g,mode=="old-motion" and 22 or 2)
  if mode=="no-grant" then h.c.cargo.turns[h.input.pid].ack=nil end
  consume(h,id,mode)
  if mode=="host-link" then h.c:setConnected(false);h.c:setConnected(true) end
  for i=1,15 do
    step(h,g,1)
    local d=h:drain("D\t")
    if #d>0 then
      local y=h:drain("m7\tY\t")
      assert(#d==1 and #y<=1 and g.hand==g.input and not g.input.gone)
      return h,g,id,y[1],d[1]
    end
  end
  error("missing ordinary D for "..tostring(mode))
end
local function survives(h,g,id,mode)
  -- Isolate decisions on the old transfer. A genuinely new host snapshot
  -- while free is an independent ordinary D, already checked above.
  if mode=="link" then assert(#g:drain("Q\t")==1) end
  g.hand=nil
  step(h,g,6)
  assert(g.deaths==0 and not g.c.tomb[id] and not g.input.gone and not g.other.gone,mode)
  assert(not g.c.cargo.removal and count(g,"D\t")==0 and g.writes+h.writes==0,mode)
  assert(h.r.confirmed==0 and g.r.confirmed==0 and h.r.amount==0 and g.r.amount==0,mode)
end
local neg=0
for _,source in ipairs({"saved","H","C"}) do
  for _,mode in ipairs({"no-can","refused","wrong-asset","partial","no-hit","other-hit","no-growth",
      "no-grant","old-motion","host-link"}) do
    local h,g,id,y,d=packets(source,mode)
    assert(not y and not logged(h,"host physical intake verified"),mode)
    g:receive(d)
    assert(not g.c.cargo.removal,mode)
    survives(h,g,id,mode)
    neg=neg+1
  end
  for _,mode in ipairs({"Y-only","D-only","reversed","foreign-room","wrong-mark","wrong-id",
      "wrong-signature","extra-field","wrong-label","expired-Y","old-Y","link","no-live-M","regrab",
      "token-before","without-stamp"}) do
    local h,g,id,y,d=packets(source)
    assert(y)
    local t=g.c.cargo.incoming[g.input.pid]
    if mode=="foreign-room" then y=y:gsub(world,string.rep("e",32))
    elseif mode=="wrong-mark" then y=y:gsub("\tH1\t","\tH9\t")
    elseif mode=="wrong-id" then y=y:gsub("\t"..id:gsub("%-","%%-").."\t","\t770\t")
    elseif mode=="wrong-signature" then y=y:gsub("TireB","TireC")
    elseif mode=="extra-field" then y=y.."\textra"
    elseif mode=="wrong-label" then d=d:gsub("TireB","TireC")
    elseif mode=="without-stamp" then
      d=source=="saved" and d:gsub("\tU%d+$","") or d.."\tU999"
    elseif mode=="old-Y" then step(h,g,43)
    elseif mode=="link" then g.c:setConnected(false);g.c:setConnected(true)
    elseif mode=="no-live-M" then t.seenLoose=nil
    elseif mode=="token-before" then g.input.InternalInventory.slots[0].flags=17
    elseif mode=="regrab" then
      g.hand=nil;step(h,g,2);g.hand=g.input;step(h,g,3)
    end
    if mode=="reversed" then g:receive(d) end
    if mode~="D-only" then g:receive(y) end
    if mode=="expired-Y" then step(h,g,7);g:receive(y) end
    if mode~="Y-only" and mode~="reversed" then g:receive(d) end
    assert(not g.c.cargo.removal,mode)
    survives(h,g,id,mode)
    neg=neg+1
  end
  for _,mode in ipairs({"expired","link","changed-world","changed-role","lost-owner","other-hand","new-actor",
      "new-root","new-inventory","slot","quantity","signature","metadata","native-id","mapping",
      "lost-lease","support-conflict","native-regrab","unsafe-parent"}) do
    local h,g,id,y,d=packets(source)
    g:receive(y);g:receive(d)
    local a=g.input
    local pid=a.pid
    local removal=assert(g.c.cargo.removal)
    g:receive(y);g:receive(d)
    assert(g.c.cargo.removal==removal and g.deaths==0 and not logged(g,"delete unconfirmed"))
    if mode=="expired" then step(h,g,164)
    elseif mode=="link" then g.c:setConnected(false);g.c:setConnected(true)
    elseif mode=="changed-world" then g.net.worldId=string.rep("e",32)
    elseif mode=="changed-role" then g.net.role="H"
    elseif mode=="lost-owner" then a.InternalInventory.owner=g.other
    elseif mode=="other-hand" then g.hand=g.other;g.c.cargo:retryRemoval(g.c,g.t+.05)
    elseif mode=="new-actor" then g.c.items[pid]=item(g,pid,tire,1)
    elseif mode=="new-root" then
      a.root=object("mesh",a);function a.root:GetAttachParent() end
    elseif mode=="new-inventory" then
      a.InternalInventory=object("InternalInventory",a)
      a.InternalInventory.slots={[0]=slot(tire,1)}
    elseif mode=="slot" then a.InternalInventory.slots={[1]=slot(tire,1)}
    elseif mode=="quantity" then a.InternalInventory.slots[0].n=2
    elseif mode=="signature" then a.InternalInventory.slots[0].path=iron
    elseif mode=="metadata" then a.InternalInventory.slots[0].hex="ff"
    elseif mode=="native-id" then a.pc.PersistentUniqueId=1234
    elseif mode=="mapping" then g.c.l2n[pid]="H-999"
    elseif mode=="lost-lease" then g.c.cargo.incoming[pid]=nil
    elseif mode=="support-conflict" then g.c.cargo.incoming[pid].supportConflict=true
    elseif mode=="unsafe-parent" then function a:GetAttachParentActor() return g.machine end
    elseif mode=="native-regrab" then
      -- Native hand released and re-grabbed before the next C:moves poll.
      g.hand=nil;g.c.cargo:retryRemoval(g.c,g.t+.05)
      g.hand=a;g.c.cargo:retryRemoval(g.c,g.t+.1)
    end
    survives(h,g,id,mode)
    neg=neg+1
  end
  for _,sameFrame in ipairs({true,false}) do
    local h,g,id,y,d=packets(source)
    if sameFrame then g.hand=nil end
    g:receive(y);g:receive(y);g:receive(d);g:receive(d)
    assert(g.c.cargo.removal and g.deaths==0 and not logged(g,"delete unconfirmed"))
    g.hand=nil
    step(h,g,4)
    g:receive(y);g:receive(d)
    assert(g.c.tomb[id] and g.deaths==1 and g.input.gone and not g.other.gone)
  end
end
print("PASS contested intake guards:",neg,"refusals, 6 duplicate and same-frame releases")

-- The native EndPlay can precede the H hand's release poll. Materialize
-- the host result while C is still holding, then poll that same C hand.
for _,source in ipairs({"saved","H","C"}) do
  for _,order in ipairs({"same","C","before-poll","H","early-regrab"}) do
    local h,g,id=pair(source,order)
    assert(h.c.held==h.input.pid and g.c.held==g.input.pid)
    local proof=g.c.cargo.incoming[g.input.pid].gripProof
    consume(h,id,"held")
    assert(h.c.endQ[h.input.pid].proof.mark:match("^H"))
    step(h,g,18)
    assert(count(h,"D\t"..id.."\t")==1 and count(h,"m7\tY\t")==1 and h.c.tomb[id])
    assert(g.deaths==0 and g.hand==g.input and not g.input.gone)
    guestGate(g)
    materialize(h)
    step(h,g,100)
    assert(g.deaths==0 and g.hand==g.input and not g.input.gone)
    oneResult(h,g)
    guestGate(g)
    g.hand=nil
    step(h,g,45)
    if order=="early-regrab" then
      assert(not proof and g.deaths==0 and not g.c.tomb[id] and logged(g,"delete unconfirmed"))
    else
      assert(proof and g.deaths==1 and g.c.tomb[id] and logged(g,"recycler removal after release"))
    end
    oneResult(h,g)
  end
end
print("PASS 12 native-end fixtures with H still holding and C held through output, 3 refusals after early C re-grab")

-- The last held M can still be queued when the host consumes the tyre
-- in its hand. A cancelled D must not send that pose to a new object.
for _,source in ipairs({"saved","H","C"}) do
  for _,mode in ipairs({"raw-reuse","inventory","other-root","new-item","flags"}) do
    local h,g,id=pair(source)
    consume(h,id,"held")
    local last
    for _,line in ipairs(h.tx) do if line:sub(1,2)=="M\t" then last=line end end
    assert(last and g.c.cargo.waiting[id])
    step(h,g,26)
    assert(g.c.cargo.removal and not g.c.cargo.waiting[id])
    local pid=g.input.pid
    if mode=="raw-reuse" then g.c.items[pid]=item(g,pid,tire,1)
    elseif mode=="inventory" then g.input.InternalInventory.slots={[0]=slot(iron,1)}
    elseif mode=="other-root" then
      g.input.root=object("mesh",g.input)
      function g.input.root:GetAttachParent() end
    elseif mode=="new-item" then g.c:itemBegin(pid,item(g,pid,tire,1),true)
    elseif mode=="flags" then g.input.InternalInventory.slots[0].flags=3 end
    local old=g.moves
    g:receive(last)
    assert(not g.c.cargo.waiting[id])
    g.hand=nil
    step(h,g,8)
    g:receive(last)
    step(h,g,10)
    assert(g.moves==old and g.deaths==0 and not g.c.tomb[id] and not g.c.cargo.removal)
    assert(not g.input.gone and not g.other.gone)
  end
end
print("PASS 15 cancelled intake cases with queued and repeated M, no motion or deletion on replacement")

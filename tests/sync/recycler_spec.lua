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
  function s:spawn(n)
    local r=assert(self.c.remoteQ[n])
    assert(self.c:trySpawn(n,r))
    self.c.remoteQ[n]=nil
    return self.c.items[self.c.n2l[n]]
  end
  function s:produce(index,p,n,origin)
    local pid=tostring(-1000-index)
    local a=item(self,pid,p,n)
    if origin then
      self.hooks.RemoveItem(param(self.machine.OutputInventoryNew),param(object(p)),param(n),nil,nil,param(n))
      self.hooks.SpawnActorForItem(nil,param(self.world),nil,nil,param({ItemCount=n}),nil,param({a}))
      self.hooks.DropItem(param(self.machine.BP_Physical_Inventory_Output))
      assert(self.api.itemOrigin(pid,a,false)==true and self.reg[a.address].recycler7.key==origin)
      assert(self.api.itemOrigin(pid,a,false)==nil)
    end
    self.c:itemBegin(pid,a,true)
    self:advance(.51)
    local m=self:take("N\t")
    local id=self.c:net(pid)
    assert(id=="H"..pid)
    -- The hook is called after publishing N. A duplicate invocation
    -- must be harmless even when the cargo core already called it.
    if cargo7 then assert(self.r.pending[id],"production N callback missing")
    else self.api.itemPublished(pid,a,id,describe(a)) end
    self.api.itemPublished(pid,a,id,describe(a))
    return a,id,m,self:take("i7\tO\t")
  end
  return s
end

if itemRegistration then
  for _,mode in ipairs({"verified-host","verified-guest","same-material","unbound-guest","incomplete","ordinary-near"}) do
    local guest=mode:find("guest",1,true)
    local s=side(guest and "C" or "H",nil,mode=="unbound-guest" and "newC"..key or nil)
    if mode=="verified-guest" then assert(s:receive("i7\tB\t"..world.."\t"..key)) end
    local pid="-300"
    local a=item(s,pid,iron,1)
    s.reg[a.address]=nil
    if guest or mode=="ordinary-near" then s.distance=100 end
    if mode~="ordinary-near" and mode~="same-material" then
      s.hooks.RemoveItem(param(s.machine.OutputInventoryNew),param(object(iron)),param(1),nil,nil,param(1))
      s.hooks.SpawnActorForItem(nil,param(s.world),nil,nil,param({ItemCount=1}),nil,param({a}))
      if mode~="incomplete" then s.hooks.DropItem(param(s.machine.BP_Physical_Inventory_Output)) end
    end
    assert(s.register(a,true))
    s:advance(.51)
    local wire=s:drain("N\t")
    if mode=="verified-host" then
      assert(#wire==1 and s.r.pending["H"..pid].key==key)
    elseif mode=="verified-guest" then
      assert(#wire==0 and s.c.cargo.blocked[pid] and not s.c.cargo.deferred[pid])
    elseif mode=="unbound-guest" or mode=="ordinary-near" then
      assert(#wire==1 and not s.c.cargo.blocked[pid])
    else assert(#wire==0 and s.c.cargo.deferred[pid]==a) end
    assert(s.c.items[pid]==a and not a.gone and s.writes==0 and s.deaths==0)
  end
  -- A connected guest can finish a queued output while the intake lease
  -- is absent. Only exact native machine births are isolated. These
  -- checks never infer that a second actor represents the same material.
  for _,mode in ipairs({"bound","before-bind","host-built","lease-lost","lease-during-drop",
      "guest-built","guest-ordinary","guest-incomplete","wrong-room","replacement","guest-foreign",
      "guest-inventory","not-connected","unverified","late-body","guest-debit-failed","guest-replay"}) do
    local id=mode=="host-built" and "newH"..key or mode=="guest-built" and "newC"..key or key
    local s=side("C",nil,id)
    local machine=s.machine
    local reg=s.reg[machine.address]
    local block=mode=="bound" or mode=="before-bind" or mode=="host-built" or mode=="lease-lost"
        or mode=="lease-during-drop"
    if mode=="bound" or mode=="lease-lost" or mode=="lease-during-drop" then
      assert(s:receive("i7\tB\t"..world.."\t"..id) and s.paused)
    end
    if mode=="lease-lost" then
      s.t=s.t+6.4;s.r:tick(s.t);assert(not s.paused)
    end
    if mode=="lease-during-drop" then s.t=s.t+5.85 end
    local a=item(s,"-325",iron,1)
    s.reg[a.address]=nil
    s.distance=100
    if mode=="not-connected" then s.net.connected=false end
    if mode=="unverified" then s.net.worldId=nil end
    if mode=="guest-foreign" then machine.IsGroundRecycler=true end
    if mode~="guest-ordinary" then
      local inv=mode=="guest-inventory" and machine.VoyageBaseInventory or machine.OutputInventoryNew
      s.hooks.RemoveItem(param(inv),param(object(iron)),param(1),nil,nil,param(mode=="guest-debit-failed" and 0 or 1))
      s.hooks.SpawnActorForItem(nil,param(s.world),nil,nil,param({ItemCount=1}),nil,param({a}))
      if mode~="guest-incomplete" then s.hooks.DropItem(param(machine.BP_Physical_Inventory_Output)) end
    end
    if mode=="replacement" then s.r:forget(reg);s.r:watch(reg) end
    if mode=="late-body" then s.t=s.t+2.1 end
    if mode=="lease-during-drop" then s.t=s.t+.31;s.r:tick(s.t);assert(not s.paused) end
    if mode=="wrong-room" then s.net.worldId=string.rep("d",32) end
    if mode=="guest-replay" then s.c:note(a.pid) end
    assert(s.register(a,true))
    s:advance(.55)
    assert((s.c.cargo.blocked[a.pid]~=nil)==block,mode)
    assert((s.r.bindings[reg].localOutput==true)==block,mode)
    if block then
      assert(#s:drain("N\t")==0 and not s.c.cargo.deferred[a.pid] and not s.c.l2n[a.pid],mode)
    elseif mode~="not-connected" and mode~="unverified" and mode~="guest-replay" then
      assert(#s:drain("N\t")==1,mode)
    end
    assert(s.c.items[a.pid]==a and not a.gone and s.writes==0 and s.deaths==0 and s.born==0,mode)
    assert((s.paused==true)==(mode=="bound"),mode)
  end
  print("PASS recycler: 17 authority gaps and guest-origin controls, exact bodies preserved")
  print("PASS recycler: actual cargo registration at 13.2m, proof-only host exception, guest preserves body")
end

-- Missing optional observers must not affect an independently working
-- guest gate. A missing gate itself must not advertise a verified bind.
for _,event in ipairs({"RemoveItem","SpawnActorForItem","DropItem","CanStartRecycling"}) do
  local s=side("C",event)
  local bind=s:receive("i7\tB\t"..world.."\t"..key)
  if event=="CanStartRecycling" then assert(not bind)
  else assert(bind and s.hook(param(s.machine))==false) end
  assert(s.writes==0 and s.deaths==0 and s.born==0)
end

for _,bad in ipairs({"foreign-inventory","wrong-ret","unreadable","bad-event","bad-world","empty","oversize",
    "mismatch","different-component","extra-data","unknown-actor","old-actor","foreign-actor","late-drop"}) do
  local s=side("H")
  local a=item(s,"-414",iron,1)
  local inv=s.machine.OutputInventoryNew
  if bad=="foreign-inventory" then inv=object("OutputInventoryNew",s.machine) end
  local result=param(bad=="wrong-ret" and 2 or 1)
  if bad=="unreadable" then result={} end
  s.hooks.RemoveItem(param(inv),param(object(iron)),param(1),nil,nil,result)
  local list={a}
  if bad=="empty" then list={} end
  if bad=="oversize" then for i=2,9 do list[i]=a end end
  if bad=="extra-data" then a.InternalInventory.slots[0].hex="ff" end
  if bad=="unknown-actor" then a.pc=nil end
  if bad=="old-actor" then s.c:note(a.pid) end
  if bad=="foreign-actor" then a.world=object("elsewhere") end
  local where=bad=="bad-world" and object("other") or s.world
  local data=param({ItemCount=bad=="mismatch" and 2 or 1})
  if bad=="bad-event" then data=nil end
  s.hooks.SpawnActorForItem(nil,param(where),nil,nil,data,nil,param(list))
  if bad=="late-drop" then s.t=s.t+.2 end
  local component=bad=="different-component" and object("output",s.machine) or s.machine.BP_Physical_Inventory_Output
  s.hooks.DropItem(param(component))
  assert(not s.r.births[a.pid] and s.api.itemOrigin(a.pid,a,false)==nil,bad)
  assert(not s.r.drop and s.writes==0 and s.deaths==0 and #s.wire==0,bad)
end

do
  local h,g=side("H"),side("C")
  local function ctx(s)return {get=function()return s.machine end} end
  local reg=g.reg[g.machine.address]
  h.r:watch(h.reg[h.machine.address])
  g.r:watch(reg)
  assert(g.hook(ctx(g))==nil)
  h:advance(.1)
  local binding=h:take("i7\tB\t")
  assert(not h:receive(binding) and h.hook(ctx(h))==nil)
  assert(not g:receive(binding.."\textra"))
  assert(not g:receive(binding:gsub(world,string.rep("a",32))))
  assert(g:receive(binding) and g.hook(ctx(g))==false and g.paused and not h.paused)
  local a=g.machine
  a.VoyageBaseInventory.slots={[3]=slot(iron,2)}
  local oldLogs=#g.logs
  assert(g.hook(ctx(g))==false and g.hook(ctx(g))==false and #g.logs==oldLogs+1)
  assert(g.logs[#g.logs]:find("guest menu input") and a.VoyageBaseInventory.slots[3].n==2)
  a.VoyageBaseInventory.slots={}
  g.net.connected=false;assert(g.hook(ctx(g))==nil);g.net.connected=true
  a.IsGroundRecycler=true;assert(g.hook(ctx(g))==nil);a.IsGroundRecycler=false
  a.OutputInventoryNew.Type=4;assert(g.hook(ctx(g))==nil);a.OutputInventoryNew.Type=1
  a.BP_Physical_Inventory_Output.TargetInventory=a.VoyageBaseInventory
  assert(g.hook(ctx(g))==nil)
  a.BP_Physical_Inventory_Output.TargetInventory=a.OutputInventoryNew
  local boat=g.reg[a.parent.address]
  boat.boat="BP_Boat_Other_C";assert(g.hook(ctx(g))==nil);boat.boat="BP_Boat_Barge_C"
  a.parent.class.name="BP_Boat_Other_C";assert(g.hook(ctx(g))==nil);a.parent.class.name=boat.boat
  a.key="22:BP_Module_Recycler_C";assert(g.hook(ctx(g))==nil);a.key=key
  assert(g.hook(ctx(g))==false)
  g:advance(7);assert(g.hook(ctx(g))==nil and not g.paused)
  assert(g:receive(binding) and g.hook(ctx(g))==false)
  g.r:forget(reg);assert(g.hook(ctx(g))==nil and not g:receive(binding) and not g.paused)
  assert(h.writes+g.writes==0)
end

for _,mode in ipairs({"net-down","core-down","room-change","role-change","reset","watchdog","prepaused",
    "wrong-hitbox","changed-hitbox","moved-machine","lease-timeout","buffer-already-occupied"}) do
  local g=side("C")
  local bind="i7\tB\t"..world.."\t"..key
  local a=g.machine
  local inv=a.HiddenPhysicalRecycleInventory
  inv.slots={[1]=slot(iron,3)}
  if mode=="prepaused" then g.paused=true end
  if mode=="wrong-hitbox" then a.Box.owner=a.parent end
  if mode=="prepaused" or mode=="wrong-hitbox" then
    assert(not g:receive(bind) and g.hook(param(a))==nil)
    g.r:reset()
    assert((g.paused==true)==(mode=="prepaused"))
  else
    assert(g:receive(bind) and g.paused and g.hook(param(a))==false)
    if mode=="net-down" then g.net.connected=false
    elseif mode=="core-down" then g.c.connected=false
    elseif mode=="room-change" then g.net.worldId=string.rep("f",32)
    elseif mode=="role-change" then g.net.role="H"
    elseif mode=="watchdog" then g.t=g.t+1.05;assert(g.watchdog() and not g.paused)
    elseif mode=="lease-timeout" then g.t=g.t+6.01
    elseif mode=="changed-hitbox" then a.Box.name="different"
    elseif mode=="moved-machine" then a.parent=nil
    else g.r:reset() end
    if mode~="watchdog" then g.t=g.t+.25;g.r:tick(g.t) end
    assert(not g.paused and g.hook(param(a))==nil,mode)
  end
  assert(g.writes==0 and g.deaths==0 and inv.slots[1].n==3 and inv.slots[1].path==iron)
end
print("PASS recycler: guest intake lease, teardown and no writes to an occupied machine")

for _,mode in ipairs({"missing-remove","missing-birth","missing-close","late","double-remove","double-spawn",
    "multibody","duplicated-body","wrong-machine","wrong-path","wrong-count","different-actor","stale-room",
    "replacement","expired","interrupted","known","guest-unbound","guest-bound"}) do
  local guest=mode=="guest-unbound" or mode=="guest-bound"
  local s=side(guest and "C" or "H",nil,mode=="guest-unbound" and "newC"..key or nil)
  local reg=s.reg[s.machine.address]
  if mode=="guest-bound" then assert(s:receive("i7\tB\t"..world.."\t"..key)) end
  local pid="-789"
  local a=item(s,pid,iron,2)
  local body={pid=pid,addr=a.address,path=iron,count=2}
  if mode=="known" then s.c:note(pid) end
  if mode~="missing-remove" then s.r:removed(reg,iron,2,s.t) end
  if mode=="double-remove" then s.r:removed(reg,iron,2,s.t) end
  if mode=="wrong-count" then body.count=3 end
  if mode=="different-actor" then body.addr=777777 end
  if mode=="wrong-path" then body.path=rubber end
  if mode=="late" then s.t=s.t+1 end
  local second
  if mode=="duplicated-body" then second=body end
  if mode=="multibody" then
    local other=item(s,"-790",iron,1)
    a.InternalInventory.slots[0].n=1
    body.count=1
    second={pid=other.pid,addr=other.address,path=iron,count=1,a=other}
  end
  if mode~="missing-birth" then s.r:produced({body,second},s.t) end
  if mode=="double-spawn" then s.r:produced({body},s.t) end
  if mode=="interrupted" then s.r:tick(s.t);s:take("i7\tB\t") end
  if mode~="missing-close" then s.r:dropped(mode=="wrong-machine" and {} or reg,s.t) end
  if mode=="expired" then s.t=s.t+3 end
  if mode=="replacement" then s.r:forget(reg) end
  if mode=="stale-room" then s.net.worldId=string.rep("e",32) end
  local v=s.api.itemOrigin(pid,a,false)
  if mode=="guest-bound" then assert(v==false)
  elseif mode=="multibody" then assert(v and s.api.itemOrigin(second.pid,second.a,false))
  else assert(v==nil,mode) end
  assert(s.writes==0 and s.deaths==0 and s.born==0 and #s.wire==0,mode)
end

-- Six observed conflicting output revisions and one input revision.
-- Both owners, delayed higher revisions and pre-registration i must
-- leave every native queue unchanged. The paint protocol remains live.
for _,role in ipairs({"H","C"}) do
  local s=side(role)
  for _,r in ipairs({201,210,212,227,402,415,105}) do
    local k=key.."#inv"..(r==105 and 3 or 2)
    local text=Boxes.format({[15]=slot(iron,3)})
    local b=s.boxes.boxes[k]
    s.boxes:remove(k)
    s.boxes:receive({"i",k,tostring(r),text})
    assert(not s.boxes.shared[k])
    s.boxes:add(k,b.h)
    b.h.inv.slots={[15]=slot(rubber,2)}
    s:advance(3)
    for _,n in ipairs({r,r,r+1,r+100}) do s.boxes:receive({"i",k,tostring(n),text}) end
    s.boxes:snapshot()
    assert(not s.boxes.shared[k] and not s.boxes.rev[k] and s.writes==0)
    assert(b.h.inv.slots[15].path==rubber and b.h.inv.slots[15].n==2)
  end
  local k=key.."#inv1"
  assert(s.boxes:write(s.boxes.boxes[k],"-")==false and s.writes==0 and #s:drain("i\t")==0)
  for _,other in ipairs({"boat#paint","-987:BP_Module_Fabricator_C#inv2","-55:BP_Module_Recycler_Case_C#inv1"}) do
    s.boxes:add(other,{inv={slots={}}})
    s.boxes:receive({"i",other,"1","-"})
  end
  assert(s.writes==3)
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
for _,mode in ipairs({"end-first","hit-first","busy","refused","missing-contact","wrong-actor","wrong-mark",
    "wrong-id","wrong-asset","partial","two-inputs","no-growth","late-growth","disconnect","changed",
    "destroyed-machine","missed-end","late-end","wrong-ticket","reappeared","stale","flags","not-single",
    "two-machines"}) do
  local s=side("H")
  local pid="478"
  local a,b=feed(s,pid),feed(s,"479")
  local hidden=s.machine.HiddenPhysicalRecycleInventory
  if mode=="busy" then hidden.slots={[5]=slot(iron,1)} end
  if mode=="flags" then a.InternalInventory.slots[0].flags=2 end
  if mode=="not-single" then a.InternalInventory.slots[0].n=2 end
  eligible(s,a,mode)
  if mode=="two-inputs" then eligible(s,b) end
  if mode~="missing-contact" and mode~="end-first" then hit(s,mode=="wrong-actor" and b or a) end
  if mode=="late-end" then s.t=s.t+.25 end
  if mode=="two-machines" then
    local reg=s.reg[s.machine.address]
    local other={}
    for k,v in pairs(s.r.intake[reg]) do other[k]=v end
    s.r.intake[{}]=other
  end
  local ticket
  s.reg[a.address]=nil
  if mode~="missed-end" then ticket=s.api.itemConsumption(pid,a,pid,"C1") end
  if mode=="end-first" then hit(s,a) end
  s.c.items[pid]=nil
  if mode=="late-growth" then s.t=s.t+.48 end
  if mode~="no-growth" then hidden.slots[15]=slot(rubber,2) end
  s:advance(.05)
  if mode=="disconnect" then s.r:reset() end
  if mode=="changed" then s.net.worldId=string.rep("e",32) end
  if mode=="destroyed-machine" then s.machine.dying=true end
  if mode=="reappeared" then s.c.items[pid]=a end
  if mode=="stale" then s.t=s.t+2 end
  if mode=="wrong-ticket" then ticket=99 end
  local ok=s.api.itemConsumed(pid,mode=="wrong-id" and "C999" or pid,mode=="wrong-mark" and "C2" or "C1",ticket)
  assert((ok==true)==(mode=="end-first" or mode=="hit-first"),mode)
  assert(not s.api.itemConsumed(pid,pid,"C1",ticket) and s.deaths==0 and s.writes==0)
  if mode=="busy" then assert(hidden.slots[5].n==1) end
end
print("PASS recycler: single-use host input evidence, both EndPlay orders, occupied and ambiguous inputs")

if cargo7 and type(require("cargo").removalProof)=="function" then
  for _,mode in ipairs({"occupied","free","unchanged","expired"}) do
    local h,g=side("H"),side("C")
    local pid="551"
    local a,b=feed(h,pid),feed(g,pid)
    g.api.cargoRemoval=function(body,k,path)
      assert(body==b and k==pid and path==tire)
      return g.c.held and "same" or "free","same-native-body"
    end
    g.c.held=pid
    g.c.cargo:grab(g.c,pid,g.t)
    g.c.cargo:transmit(g.c,pid,pose(),g.t)
    h:receive(g:take("m7\tG\t"))
    g:receive(h:take("m7\tA\t"))
    g.c.cargo:transmit(g.c,pid,pose(),g.t+.02)
    h:receive(g:take("M\t"))
    eligible(h,a);hit(h,a)
    h.reg[a.address]=nil
    h.c:itemEnd(pid,0,tire)
    if mode~="unchanged" then h.machine.HiddenPhysicalRecycleInventory.slots[15]=slot(rubber,2) end
    h:advance(.06);h:advance(.5)
    local d=h:take("D\t")
    assert((d:find("\tC1\t",1,true)~=nil)==(mode~="unchanged"),mode)
    if mode=="free" then g.c.held=nil;g.c.cargo:unheld(g.c,pid) end
    g:receive(d);g:receive(d)
    assert(g.deaths==(mode=="free" and 1 or 0),mode)
    if mode~="free" then
      g.c.held=nil;g.c.cargo:unheld(g.c,pid)
      g.c.cargo:retryRemoval(g.c,g.t+(mode=="expired" and 9 or .2))
      assert(g.deaths==(mode=="occupied" and 1 or 0),mode)
      -- A later ordinary host snapshot is a new direct removal, never a
      -- deferred retry. An expired extended ticket cannot be used again.
      g:receive(d)
      assert(g.deaths==(mode=="expired" and 0 or 1),mode)
    end
  end
  print("PASS recycler: real m7 and D with the host evidence callbacks, held, released, expired, unchanged")
end

-- Fixture recipe: one stack of unprocessed iron -> equal refined count.
-- A second, unrelated body has the same pose, asset and quantity.
local h,g=side("H"),side("C")
local expected=0
for i=1,64 do
  local n=1+i%4
  local path=i%2==0 and iron or plastic
  local feed,bystander=tostring(200+i),tostring(500+i)
  for _,s in ipairs({h,g}) do
    for _,pid in ipairs({feed,bystander}) do
      local input=item(s,pid,path,n)
      s.c:note(pid)
      if cargo7 then s.c.cargo:stamp(s.c,pid,tostring(input.pc.PersistentUniqueId)) end
      s.c:itemBegin(pid,input,false)
    end
  end
  local sender,receiver=i%2==0 and h or g,i%2==0 and g or h
  sender.c.held=feed
  sender.c.cargo:grab(sender.c,feed,sender.t)
  sender.c.cargo:transmit(sender.c,feed,pose(),sender.t)
  if cargo7 then
    assert(#sender:drain("M\t")==0)
    receiver:receive(sender:take("m7\tG\t"))
    sender:receive(receiver:take("m7\tA\t"))
    sender.c.cargo:transmit(sender.c,feed,pose(),sender.t+.02)
  end
  receiver:receive(sender:take("M\t"))
  assert(receiver.lastHeld==feed)
  sender.c.held=nil
  if cargo7 then sender.c.cargo:unheld(sender.c,feed) end
  sender.c.cargo:transmit(sender.c,feed,pose(),sender.t+.04)
  receiver:receive(sender:take("M\t"))
  -- Only the host engine does the fixture conversion.
  h.c:itemEnd(feed,0,path)
  local a,id,m,o=h:produce(i,path,n,key)
  for _,bind in ipairs(h:drain("i7\tB\t"))do assert(g:receive(bind)) end
  local d=h:take("D\t")
  if cargo7 then assert(d:match("\tU"..tostring(100000+tonumber(feed)).."$")) end
  g:receive(d);g:receive(d)
  assert(not g.c.items[feed] and not h.c.items[feed])
  if i%3==0 then assert(not g:receive(o)) end
  g:receive(m);g:receive(m)
  assert(g:receive(o) and g:receive(o))
  g:advance(.25)
  assert(#g:drain("i7\tA\t")==0)
  local copy=assert(g:spawn(id))
  if cargo7 then
    h:receive(g:take("m7\tN\t"))
    assert(not h.c.cargo.offers[id] and h.r.pending[id],"replica ACK cannot certify contents")
  end
  g:receive(m);g:advance(.25)
  for _,line in ipairs(g:drain("m7\tN\t")) do h:receive(line) end
  assert(copy.InternalInventory.slots[0].n==n and g.born==i)
  local ack=g:take("i7\tA\t")
  if i%2==0 then
    h:advance(1)
    assert(h:take("i7\tO\t")==o)
    g:receive(o);g:advance(.25)
    assert(g:take("i7\tA\t")==ack)
  end
  assert(h:receive(ack) and not h:receive(ack))
  h.api.itemPublished(a.pid,a,id,h.api.describe(a))
  for _,bind in ipairs(h:drain("i7\tB\t"))do assert(g:receive(bind)) end
  assert(h.r.size==0 and #h:drain("i7\t")==0)
  expected=expected+n
  assert(h.r.confirmed==i and h.r.amount==expected)
  local pid=receiver.c:loc(id)
  local body=assert(receiver.c.items[pid])
  receiver.bag=receiver.bag+body.InternalInventory.slots[0].n
  receiver.c:itemEnd(pid,0,path);receiver:advance(.55)
  local gone=receiver:take("D\t")
  sender:receive(gone);sender:receive(gone)
  g:receive(m);g:receive(o)
  assert(not g.c.remoteQ[id] and not g.c.items[copy.pid] and not h.c.items[a.pid])
  assert(h.c.items[bystander] and g.c.items[bystander] and h.bag+g.bag==expected)
  assert(h.writes==0 and g.writes==0 and #g:drain("N\t")==0)
end
assert(expected==160 and h.bag+g.bag==160 and h.r.size==0 and g.r.size==0)
print("PASS recycler: 64 balanced fixture cycles, 160 units, 32 lost receipts, independent same-pose bodies")
if cargo7 then print("PASS recycler: m7 hand claims, stamped input D, replica ACK independent of i7") end

for _,bad in ipairs({"count","metadata","extra","world","actor","owner","machine","mapping","tomb","paused",
    "wrong-role","blocked","changed-source","stale-catalog","expired-lease","local-output"}) do
  local h,g=side("H"),side("C")
  local a,id,n,o=h:produce(1,iron,2,key)
  local lease=h:take("i7\tB\t")
  assert(g:receive(lease))
  g:receive(n)
  local copy=g:spawn(id)
  assert(g:receive(o))
  if bad=="count" then copy.InternalInventory.slots[0].n=1
  elseif bad=="metadata" then copy.InternalInventory.slots[0].flags=1
  elseif bad=="extra" then copy.InternalInventory.slots[1]=slot(iron,1)
  elseif bad=="world" then g.net.worldId=string.rep("f",32)
  elseif bad=="actor" then copy.pc.RuntimeActorClass=object(mesh)
  elseif bad=="owner" then copy.InternalInventory.owner=a
  elseif bad=="machine" then g.machine.dying=true
  elseif bad=="expired-lease" then g.t=g.t+7
  elseif bad=="local-output" then
    local other=item(g,"-458",iron,2)
    g.hooks.RemoveItem(param(g.machine.OutputInventoryNew),param(object(iron)),param(2),nil,nil,param(2))
    g.hooks.SpawnActorForItem(nil,param(g.world),nil,nil,param({ItemCount=2}),nil,param({other}))
    g.hooks.DropItem(param(g.machine.BP_Physical_Inventory_Output))
    assert(g.api.itemOrigin(other.pid,other,true)==false)
    assert(g:receive(lease) and not other.gone)
  elseif bad=="stale-catalog" then g.api.describe=function()return {class=mesh,items=plastic.."=2"} end
  elseif bad=="blocked" then g.c.cargo.blocked={[copy.pid]="duplicate native ID"}
  elseif bad=="changed-source" then
    local replacement=object("re-registered")
    g.r.api.machine=function()return replacement end
  elseif bad=="mapping" then g.c.l2n[copy.pid]="H-88"
  elseif bad=="tomb" then g.c.tomb[id]=true
  elseif bad=="paused" then g.net.connected=false
  elseif bad=="wrong-role" then g.c.tag="H" end
  g:advance(.4);h:advance(36)
  assert(#g:drain("i7\tA\t")==0 and h.r.confirmed==0 and h.r.size==0,bad)
  assert(h.writes+g.writes==0 and g.born==1 and h.deaths+g.deaths==0)
end
do
  local h,g=side("H"),side("C")
  local a,id,n,o=h:produce(1,iron,1,key)
  g:receive(n);g:spawn(id)
  assert(g:receive(o))
  g:advance(.2)
  assert(#g:drain("i7\tA\t")==0)
  assert(g:receive(h:take("i7\tB\t")))
  g:advance(.2)
  assert(h:receive(g:take("i7\tA\t")))
end
do
  local h,g=side("H"),side("C")
  local a,id,n,o=h:produce(1,iron,2)
  g:receive(n);g:spawn(id)
  for _,bad in ipairs({o.."\tx",o.."\r",o:gsub("=2$","=0"),o:gsub("=2$","=999999"),o:gsub("=2$","=02"),
    o:gsub("=2$","=2.0"),o:gsub("=2$","=2;bad"),o:gsub(world,string.rep("f",32)),
    o:gsub("H%-1001","H-01001"),o:gsub("H%-1001","C-1001"),o:gsub("i7","i8"),o:gsub("i7\tO","i7\tA"),
    o:gsub("Materials/","../"),o:gsub("\t%-\t","\tinvalid\t"),o..string.rep("x",501)}) do
    assert(not g:receive(bad),bad)
  end
  assert(not h:receive(o) and g:receive(o))
  g:advance(.1)
  local ack=g:take("i7\tA\t")
  assert(not h:receive(ack:gsub("=2$","=3")))
  h.c.items[a.pid]=item(h,a.pid,iron,2)
  assert(not h:receive(ack))
  h.c.items[a.pid]=a
  assert(h:receive(ack) and h.logs[#h.logs]:find("material verified"))
end
print("PASS recycler: 7 conflicting revisions, stale worlds, identity, strict receipts and readback refusal")

do
  local s=side("H")
  local pid,id="-135","H-135"
  local a=item(s,pid,plastic,1)
  s.c.items[pid],s.c.n2l[id],s.c.l2n[pid],s.c.spawned[id]=a,pid,id,pid
  local real=s.xa.read
  local reg=s.reg[s.machine.address]
  s.r:forget(reg)
  s.api.itemPublished(pid,a,id,s.api.describe(a))
  assert(not s.r.pending[id] and #s.wire==0)
  s.r:watch(reg)
  s.xa.read=function()return nil end
  s.api.itemPublished(pid,a,id,s.api.describe(a))
  assert(s.r.pending[id] and #s:drain("i7\tO\t")==0)
  local ack=table.concat({"i7","A",world,"-",id,plastic.."=1"},"\t")
  s.xa.read=real
  assert(not s:receive(ack),"unsolicited receipt accepted")
  s:advance(.2)
  assert(s:take("i7\tO\t")==ack:gsub("i7\tA","i7\tO"))
  assert(s:receive(ack) and not s:receive(ack) and s.r.confirmed==1 and s.r.amount==1)
end

-- A batch of slow spawns cannot hold up the last readable copy.
do
  local s=side("C")
  for i=1,97 do
    local n,pid="H"..(100+i),tostring(-300-i)
    if i<=80 or i==97 then s.c.remoteQ[n]={}
    else
      s.c.items[pid]=item(s,pid,plastic,1)
      s.c.n2l[n],s.c.l2n[pid],s.c.spawned[n]=pid,n,pid
    end
    local line=table.concat({"i7","O",world,"-",n,plastic.."=1"},"\t")
    assert((s:receive(line)==true)==(i<=96))
  end
  local verified=0
  for _=1,12 do
    s:advance(.25)
    local n=#s:drain("i7\tA\t")
    assert(n<=8)
    verified=verified+n
  end
  assert(s.r.size==80 and verified==16)
  s:advance(36)
  assert(s.r.size==0 and s.writes==0 and s.deaths==0 and s.born==0)
end
print("PASS recycler: bounded, fair readback queue with 80 deferred spawns and 16 live copies")

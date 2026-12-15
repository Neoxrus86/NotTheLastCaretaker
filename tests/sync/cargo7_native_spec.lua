-- Reflect only the Unreal boundary. Exercise the real native-id reader,
-- register, grab recovery, inventory description and core, including the
-- ten-second pre-scan window. This is deliberately an offline test.
local W,Core,Net,Cargo=require("world_sync"),require("sync_core"),require("network"),require("cargo")
local function up(f,name,arg)
  for i=1,160 do
    local k,v=debug.getupvalue(f,i)
    if k==name then
      if arg~=nil then debug.setupvalue(f,i,arg) end
      return v
    end
  end
  error("missing upvalue "..name)
end
local api,register=up(W.tick,"api"),up(W.tick,"register")
local function obj(addr)
  return {id=addr,GetAddress=function(s)return s.id end,
    IsValid=function(s)return not s.invalid end,
    IsActorBeingDestroyed=function(s)return s.dying==true end}
end
local function name(s)return {ToString=function()return s end} end
local function id(n)return math.mininteger+n end
local world,other,pawn,sub= obj(11),obj(12),obj(13),obj(14)
local cls,asset,component=obj(51),obj(52),obj(53)
local pair=("ab01"):rep(8)
local mesh="/Game/Blueprints/BP_DynamicMeshActor.BP_DynamicMeshActor_C"
local tire="/Game/Data/Assets/Loot/New/DA_ItemLoot_TireA.DA_ItemLoot_TireA"
function cls:GetFullName()return "Class "..mesh end
function cls:GetFName()return name("BP_DynamicMeshActor_C") end
function asset:GetFullName()return "VoyageItem "..tire end
function pawn:GetGrabbedObject()return self.grip end
function pawn:K2_GetActorLocation()return {X=0,Y=0,Z=0} end
function sub:GetWorld()return self.w or world end
function sub:IsPersistentActor(a)return a.persistent end
function sub:GetPersistentActorComponent(a)return a.native end
local function actor(n,x)
  local a,pc,inv,grip=obj(n+1000),obj(n+2000),obj(n+3000),obj(n+4000)
  pc.PersistentUniqueIdRuntime,pc.PersistentUniqueId=id(n),id(20000+n)
  pc.RuntimeActorClass,pc.owner=cls,a
  function pc:GetOwner()return self.owner end
  a.InternalInventory=inv
  function inv:GetAllItems()return {asset} end
  function inv:GetNumItems(e)assert(e==asset);return self.units or 1 end
  a.x,a.pc,a.w,a.persistent,a.tag=x or n,pc,world,true,true
  a.native,a.VoyagePersistentActor,a.component=pc,pc,pc
  function a:GetClass()return cls end
  function a:GetFName()return name("BP_DynamicMeshActor_C_"..n) end
  function a:GetWorld()return self.w end
  function a:GetComponentByClass(k)assert(k==component);return self.component end
  function a:HasAnyFlags(mask)assert(mask==0x80000);return self.loaded or false end
  function a:ActorHasTag(k)assert(k=="PersistentRuntimeSpawned");return self.tag end
  function a:K2_GetActorLocation()return {X=self.x,Y=5,Z=12} end
  function a:K2_GetActorRotation()return {Pitch=0,Yaw=0,Roll=0} end
  function a:GetAttachParentActor()return self.parent end
  function grip:GetOwner()return a end
  a.grip=grip
  return a,tostring(id(n)),tostring(pc.PersistentUniqueId)
end
local now,c,regs,queue,list,wire,logs,scan
local function reset()
  now=100
  regs,queue,list,wire,logs,scan={},{},{},{},{},0
  os.clock=function()return now end
  api.now=os.clock
  api.send=function(l)wire[#wire+1]=l end
  api.log=function(l)logs[#logs+1]=l end
  api.itemOrigin,api.itemPublished=nil,nil
  Net.role,Net.connected,Net.worldId="C",true,pair
  c=Core.new(api,"C");c.connected=true
  StaticFindObject=function(k)
    if k=="/Script/Voyage.VoyagePersistentActorComponent" then return component end
  end
  FindAllOf=function(k)assert(k=="VoyageDynamicMeshActor");scan=scan+1;return list end
  FName=function(k)return k end
  up(W.tick,"world",world);up(W.tick,"pawn",pawn);up(W.tick,"core",c)
  up(W.tick,"byAddr",regs);up(W.tick,"queue",queue)
  up(register,"scanned2",true)
  up(register,"watchBirth",function()end)
  up(up(register,"kindOf"),"class",{[51]={item=true}})
  up(api.itemBasis,"subsystem",sub)
  W.earlyCargo,pawn.grip,sub.w=nil,nil,nil
end

do
  reset()
  local a,key,stable=actor(10)
  assert(W.cargoId(math.mininteger)==tostring(math.mininteger) and W.cargoId(11.0)=="11")
  assert(not W.cargoId(tonumber(key)+0.0) and not W.cargoId(0) and not W.cargoId(1.5))
  assert(W.cargoComponent(a)==key and W.cargoStable(a.pc)==stable)
  assert(api.itemBasis(a,key)=="U"..stable)
  assert(Cargo.signature(api.describe(a))==mesh.."|"..tire.."=1|-")
  a.VoyagePersistentActor=nil
  assert(W.cargoComponent(a)==key)
  a.component=nil
  assert(W.cargoComponent(a)==key)
  a.pc.owner=other;assert(not W.cargoComponent(a) and not api.itemBasis(a,key))
  a.pc.owner=a;sub.w=other;assert(not W.cargoComponent(a) and not api.itemBasis(a,key))
  sub.w=nil;a.persistent=false;assert(not W.cargoComponent(a))
  a.persistent=true;a.tag=false;assert(not api.itemBasis(a,key))
  a.tag=true;a.pc.RuntimeActorClass=other;assert(not api.itemBasis(a,key))
  a.pc.RuntimeActorClass=cls;a.pc.PersistentUniqueIdRuntime=0
  assert(not register(a,false) and not regs[a.id])
  a.pc.PersistentUniqueIdRuntime=tonumber(key)
  a.w=other;assert(register(a,false) and not regs[a.id])
  a.w=world;assert(register(a,false) and api.itemCurrent(a,key))
  a.pc.PersistentUniqueId=id(999);assert(not api.itemCurrent(a,key))
  a.pc.PersistentUniqueId=tonumber(stable);a.pc.id=888;assert(not api.itemCurrent(a,key))
  assert(#wire==0)
  print("PASS persistent field, component, subsystem, world, owner, exact int64s and stale native handle")
end

do
  reset()
  local a,key=actor(11)
  local cable=actor(45)
  function cable:GetClass()return {GetFName=function()return name("BP_ModuleCable_Mooring_C") end}end
  regs[cable.id]={cable=true}
  pawn.grip=cable.grip
  assert(not api.grabbed() and #logs==0,"a valid mooring was reported as unregistered cargo")
  local b,key2=actor(12)
  a.pc.PersistentUniqueIdRuntime=0
  pawn.grip=a.grip;assert(not api.grabbed())
  a.pc.PersistentUniqueIdRuntime=tonumber(key)
  assert(not api.grabbed(),"same address was not throttled")
  pawn.grip=b.grip;assert(api.grabbed()==key2,"new address delayed by previous failure")
  pawn.grip=a.grip;assert(api.grabbed()==key)
  assert(not c.seen[key] and not c.localBirth[key] and not next(c.newQ))
  c:moves(now)
  assert(#wire==1 and wire[1]:match("^m7\tG\t") and not c.l2n[key])
  for _,v in ipairs(logs) do
    assert(v:find("BP_DynamicMeshActor_C",1,true) and not v:find(key,1,true))
  end
  local collision=actor(13)
  collision.pc.PersistentUniqueIdRuntime=tonumber(key)
  assert(register(collision,true) and not regs[collision.id])
  assert(c.items[key]==a and c.cargo.blocked[key] and not api.grabbed())
  c:itemEnd(key,0,tire);assert(not c.endQ[key])
  print("PASS real hand during missing ID, independent retry, active PID collision stays local")
end

do
  reset()
  local a,key=actor(16)
  list={a};queue[1]={a,now}
  api.lookupItem(key)
  assert(scan==1 and not c.items[key] and not next(c.newQ))
  queue[1]=nil;api.lookupItem(key);assert(scan==1)
  now=now+1
  local otherCopy=actor(17)
  otherCopy.pc.PersistentUniqueIdRuntime=tonumber(key)
  list={a,otherCopy};api.lookupItem(key);assert(not c.items[key])
  list={a};now=now+1;api.lookupItem(key)
  assert(c.items[key]==a and not c.seen[key] and not c.l2n[key] and not next(c.newQ))
  local b,key2=actor(20);list={b}
  now=now+1;Net.connected=false;api.lookupItem(key2);assert(not c.items[key2])
  Net.connected=true;c.tomb[key2]=true;api.lookupItem(key2);assert(not c.items[key2])
  assert(#wire==0)
  print("PASS peer hint only registers a unique existing native actor, no effects on queued births")
end

for _,mode in ipairs({"ready","busy","world","reset","class","attached","stale","different","tomb","contents"})do
  reset()
  local a,key=actor(23)
  pawn.grip=a.grip
  c.connected,Net.connected=false,false
  if mode=="attached" then a.parent=other end
  if mode=="class" then cls.GetFName=function()return name("BP_Unrelated_C") end end
  W.observeCargo(now)
  if mode=="class" then cls.GetFName=function()return name("BP_DynamicMeshActor_C") end end
  if mode~="attached" and mode~="class" then
    local early=assert(W.earlyCargo.items[key])
    for _,v in pairs(early) do assert(type(v)=="string" or type(v)=="number") end
  else assert(not W.earlyCargo) end
  assert(#wire==0 and not next(c.items))
  if mode~="busy" then pawn.grip=nil end
  up(register,"scanned2",false)
  assert(register(a,false) and c.seen[key])
  up(register,"scanned2",true)
  c.connected,Net.connected=true,true
  c.wantSnapshot=true;now=now+10
  W.resumeCargo(now);assert(not next(c.cargo.turns) and #wire==0)
  if mode=="world" then Net.worldId=("00ff"):rep(8)
  elseif mode=="reset" then up(W.tick,"world",other)
  elseif mode=="stale" then now=now+29
  elseif mode=="different" then a.pc.id=499
  elseif mode=="tomb" then c.tomb[key]=true
  elseif mode=="contents" then a.InternalInventory.units=2 end
  c.wantSnapshot=nil;now=now+.2;W.resumeCargo(now)
  assert(not W.earlyCargo)
  if mode=="ready" then
    local t=assert(c.cargo.turns[key])
    assert(t.observed and t.released and not c.held and #wire==0)
    c:moves(now)
    assert(#wire==1 and wire[1]:match("^m7\tG\t") and wire[1]:sub(-2)=="\tL")
  else assert(not next(c.cargo.turns) and #wire==0,mode) end
end
print("PASS native pre-scan grip held or released, snapshot wait, changed world, actor, tomb or contents")

for _,mode in ipairs({"warmup","running","pending","missing","address","component","stable","duplicate","unsafe"})do
  reset()
  local a,key,stable=actor(71)
  pawn.grip=a.grip
  a.pc.PersistentUniqueIdRuntime=0
  if mode=="missing" then a.pc.PersistentUniqueId=0 end
  if mode=="unsafe" then a.pc.PersistentUniqueIdRuntime=tonumber(key)+0.0 end
  if mode=="running" then assert(not api.grabbed()) else W.observeCargo(now) end
  assert(#wire==0 and not next(c.items) and not c.newQ[key])
  if mode=="missing" or mode=="unsafe" then assert(not W.earlyCargo)
  else
    local slot,e=next(W.earlyCargo.items)
    assert(not e.pid and e.stable==stable and e.addr==a.id and e.pc==a.pc.id)
    assert(slot:find("^pending/") and W.earlyCargo.count==1)
    pawn.grip=nil
    now=now+.2;W.resumeCargo(now)
    assert(W.earlyCargo and not next(c.cargo.turns))
    a.pc.PersistentUniqueIdRuntime=tonumber(key)
    if mode=="address" then a.id=a.id+1 end
    if mode=="component" then a.pc.id=a.pc.id+1 end
    if mode=="stable" then a.pc.PersistentUniqueId=id(731) end
    if mode=="duplicate" then a.pc.PersistentUniqueId=tonumber(key) end
    if mode=="pending" then
      pawn.grip=a.grip
      W.observeCargo(now)
      assert(W.earlyCargo.count==1 and e.pid==key)
      pawn.grip=nil
    end
    c:note(key)
    assert(register(a,false))
    now=now+.2;W.resumeCargo(now);c:moves(now)
    if mode=="address" then now=now+29;W.resumeCargo(now) end
    assert(not W.earlyCargo)
    if mode=="warmup" or mode=="running" or mode=="pending" then
      assert(#wire==1 and wire[1]:match("^m7\tG\t") and wire[1]:find("\t"..key.."\tU"..stable.."\t",1,true))
      assert(not wire[1]:find("pending/",1,true) and c.cargo.turns[key].released)
    else assert(#wire==0 and not c.cargo.turns[key],mode) end
  end
end
print("PASS short grip with delayed runtime number, local-only witness and changed owner/component denial")

do
  reset()
  local a,key=actor(24)
  c:note(key);assert(register(a,false))
  c.connected,Net.connected=false,false
  pawn.grip=a.grip;W.observeCargo(now);c:moves(now)
  now=now+.1;pawn.grip=nil;c:moves(now)
  now=now+15;c:moves(now)
  assert(not c.cargo.turns[key] and #wire==0)
  c.connected,Net.connected=true,true
  W.resumeCargo(now);now=now+.1;c:moves(now)
  assert(c.cargo.turns[key] and c.cargo.turns[key].observed and #wire==1)
  assert(wire[1]:match("^m7\tG\t"))
end
print("PASS real hand released after scan but before world confirmation, no stale pre-link turn")


-- The receive callback precedes the local pre-scan resume. Never let a
-- pending genuine host grip disappear solely because the guest G arrived
-- one frame sooner. A stale or mismatched observation cannot block a peer.
for _,mode in ipairs({"host","number","stale","different","role","world","late"})do
  reset()
  local a,key,stable=actor(69)
  Net.role,c.tag="H","H"
  Net.connected,c.connected,Net.worldId=false,false,nil
  if mode=="number" then a.pc.PersistentUniqueIdRuntime=0 end
  pawn.grip=a.grip
  W.observeCargo(now)
  pawn.grip=nil
  local _,e=next(W.earlyCargo.items)
  assert(e)
  a.pc.PersistentUniqueIdRuntime=tonumber(key)
  up(register,"scanned2",false)
  assert(register(a,false))
  Net.connected,c.connected,Net.worldId=true,true,pair
  c.wantSnapshot=nil
  now=now+10
  if mode=="late" then now=now+11;c.wantSnapshot=true
  elseif mode=="stale" then now=now+20
  elseif mode=="different" then e.sig=e.sig.."/"
  elseif mode=="role" then e.role="C"
  elseif mode=="world" then e.w=("0"):rep(32) end
  local g=table.concat({"m7","G",pair,"C1",key,"U"..stable,Cargo.signature(api.describe(a)),"L"},"\t")
  c:receive(g)
  if mode=="late" then
    assert(#wire==0 and not c.cargo.previous[key])
    W.resumeCargo(now)
    now=now+.24
    c:receive(g)
    assert(#wire==0 and not c.cargo.previous[key])
    now=now+.43
    c:receive(g)
    assert(#wire==1 and wire[1]:match("^m7\tA\t"))
    c.wantSnapshot=nil
    W.resumeCargo(now)
    assert(not c.cargo.turns[key])
  elseif mode=="host" or mode=="number" then
    assert(#wire==0 and not c.cargo.previous[key] and not c.cargo.incoming[key])
    W.resumeCargo(now)
    assert(c.cargo.turns[key] and c.cargo.turns[key].released)
    c:receive(g)
    assert(#wire==1 and wire[1]:match("^m7\tB\t"))
    c:moves(now)
    assert(#wire==2 and wire[2]:match("^m7\tG\t"))
  else
    assert(#wire==1 and wire[1]:match("^m7\tA\t"))
    W.resumeCargo(now)
    assert(not c.cargo.turns[key])
  end
end
print("PASS seven receive-before-resume host races, pending, provisional, stale and late snapshot")

-- Both native adapters with their independent by-address maps. Deliver a
-- real pre-scan pickup after the player has already let go. The receiving
-- game must unfasten only its exact pier item, on release evidence alone,
-- without manufacturing a current hand, a spawn, or a printer ticket.
for _,driver in ipairs({"C","H"})do
  for _,mode in ipairs({"normal","delayed","stale","wrong-parent","busy","changed","no-id"})do
    reset()
    local src,key=actor(94,100)
    Net.role,c.tag=driver,driver
    Net.connected,c.connected,Net.worldId=false,false,nil
    if mode=="delayed" then src.pc.PersistentUniqueIdRuntime=0 end
    pawn.grip=src.grip
    W.observeCargo(now)
    assert(W.earlyCargo)
    pawn.grip=nil
    now=now+11
    src.pc.PersistentUniqueIdRuntime=tonumber(key)
    src.x=148
    up(register,"scanned2",false)
    assert(register(src,false) and c.seen[key])
    Net.connected,c.connected,Net.worldId=true,true,pair
    c.wantSnapshot=nil
    W.resumeCargo(now)
    c:moves(now)
    assert(#wire==1 and wire[1]:match("^m7\tG\t") and wire[1]:sub(-2)=="\tL")
    local first={c=c,regs=regs,wire=wire}

    reset()
    local peer=driver=="H" and "C" or "H"
    Net.role,c.tag=peer,peer
    local dst=actor(94,100)
    local pier,pc,part,root,primitive=obj(500),obj(501),obj(502),obj(503),obj(504)
    dst.parent=pier
    function dst:K2_GetRootComponent()return root end
    function dst:K2_GetComponentsByClass(k)assert(k==primitive);return {} end
    function dst:K2_SetActorRotation()end
    function pier:GetClass()return pc end
    function pc:GetFName()return name("BP_StaticWorldActor_C") end
    function pier:GetFName()return name(mode=="wrong-parent" and "Unrelated" or "WorldStaticActor")end
    function pier:GetWorld()return world end
    function part:GetFName()return name("Box")end
    function part:GetOwner()return pier end
    function root:GetAttachParent()if dst.parent then return part end end
    function root:GetOwner()return dst end
    function root:IsA(k)return k==primitive end
    function root:IsSimulatingPhysics()return true end
    function root:IsGravityEnabled()return true end
    function root:SetEnableGravity(v)self.gravity=v end
    function root:SetPhysicsLinearVelocity(v)self.push=v.X end
    function root:SetPhysicsAngularVelocityInDegrees()end
    function root:WakeRigidBody()end
    local detached=0
    function sub:IsActorDetachable(a)return a==dst end
    function sub:DetachActor(a,restore)
      assert(a==dst and not restore and dst.parent==pier and not pawn.grip)
      a.parent=nil
      detached=detached+1
    end
    local find=StaticFindObject
    StaticFindObject=function(k)
      if k=="/Script/Engine.PrimitiveComponent" then return primitive end
      return find(k)
    end
    if mode=="no-id" then dst.pc.PersistentUniqueId=0 end
    c:note(key)
    assert(register(dst,false))
    local view=require("build_view").new({core=c,world=function()return world end,
      subsystem=function()return sub end,static=function()return false end,
      id=up(W.buildInit,"idOf"),kind=up(register,"kindOf"),log=api.log})
    c.build={b=view}
    up(api.move,"held",{})
    now=111.1
    c:receive(first.wire[1])
    if mode=="no-id" then
      assert(#wire==0 and not next(c.cargo.incoming))
    else
      assert(#wire==1 and wire[1]:match("^m7\tA\t"))
      local second={c=c,regs=regs,wire=wire}
      local function use(s)
        c,regs,wire=s.c,s.regs,s.wire
        Net.role=c.tag
        up(W.tick,"byAddr",regs);up(W.tick,"core",c)
      end
      use(first);now=111.2
      c:receive(second.wire[1])
      c:moves(now)
      assert(#wire==2 and wire[2]:match("^M\t") and wire[2]:find("\t0\trelease\tL\t",1,true))
      use(second)
      -- The delayed delivery beyond the lease cannot detach a fixture.
      if mode=="stale" then now=now+10 end
      if mode=="changed" then dst.pc.PersistentUniqueId=id(300)end
      if mode=="busy" then pawn.grip=dst.grip end
      c:receive(first.wire[2])
      local move=up(W.tick,"moveHeld")
      move(now)
      assert(not c.cargo.grips[key] and c.items[key]==dst and not next(c.remoteQ))
      if mode=="normal" or mode=="delayed" then
        assert(detached==1 and not dst.parent and root.push==480,mode)
        local h=up(api.move,"held")[dst.id]
        assert(h and h.to.deferred and not h.to.held and h.to.handRelease)
        move(now+.6)
        assert(root.gravity==true and not next(up(api.move,"held")))
      else
        assert(detached==0 and dst.parent==pier and not root.push,mode)
      end
    end
    sub.IsActorDetachable,sub.DetachActor=nil,nil
  end
end
print("PASS both pre-registration routes, actual pier transition, stale/occupied/changed detachment blocked")

-- Network input can reach the core one frame before the regular hand poll.
-- Neither a valid grant nor a valid D may touch an occupied native hand.
for _,role in ipairs({"H","C"}) do
  reset()
  Net.role,c.tag=role,role
  local a,key,stable=actor(25)
  c:note(key);assert(register(a,false) and not c.held)
  local who=role=="H" and "C" or "H"
  local sig=assert(Cargo.signature(api.describe(a)))
  local grant=table.concat({"m7","G",pair,who.."20",key,"U"..stable,sig,"L"},"\t")
  pawn.grip=a.grip
  assert(api.itemHeld(a))
  c:receive(grant)
  local op=role=="H" and "B" or "A"
  assert(#wire==1 and wire[1]:match("^m7\t"..op.."\t"))
  c:receive("D\t"..key.."\t"..tire.."\tU"..stable)
  assert(not c.tomb[key] and c.items[key]==a and not c.quietDestroy[key])
  if role=="C" then
    assert(c.cargo.yielding[key]=="H20" and not c.held)
    c:receive("M\t"..key.."\t5\t6\t7\t0\t0\t0\t\t1\t\tL\tH20")
    assert(c.cargo.count==1 and c.cargo.waiting[key])
    pawn.grip=nil;c:moves(now)
    assert(not c.cargo.yielding[key] and wire[2]:match("^m7\tR\t"))
  else assert(not c.cargo.yielding[key]) end
end
print("PASS incoming hand claim and delete before first local hand poll")

do
  reset()
  local a,key,stable=actor(27)
  a.pc.PersistentUniqueId=0
  c:note(key);assert(register(a,false))
  assert(not c.cargo.identity[key])
  a.pc.PersistentUniqueId=tonumber(stable)
  assert(api.itemCurrent(a,key) and c.cargo.identity[key]=="U"..stable)
  c:itemEnd(key,3,tire)
  local b=actor(28)
  b.pc.PersistentUniqueIdRuntime=tonumber(key)
  b.pc.PersistentUniqueId=0
  c.tomb[key]=true
  assert(register(b,false) and c.cargo.blocked[key])
  assert(not c.quietDestroy[key] and c.items[key]==b)
end
print("PASS transiently missing stable ID and reused raw key under an old tomb")

for _,mode in ipairs({"near","far","approved","blocked","level","loaded","older","private"}) do
  reset()
  local far=mode=="far" or mode=="approved"
  local a,key=actor(29,far and 10000 or 10)
  local called,published=0,0
  api.itemOrigin=function(pid,h,near)
    called=called+1
    assert(h==a and pid==key and regs[h.id].pid==key and near~=far)
    if mode=="approved" then return true end
    if mode=="blocked" then return false end
  end
  api.itemPublished=function(pid,h,net,rec)
    assert(h==a and pid==key and net=="C"..key and c.l2n[key]==net and c.n2l[net]==pid)
    assert(rec.items==tire.."=1" and wire[#wire]:match("^N\t"))
    published=published+1
  end
  if mode=="level" then c:note(key) end
  if mode=="loaded" then a.loaded=true end
  if mode=="older" then c:note(tostring(id(35))) end
  if mode=="private" then api.privateLoot=function()return true end end
  queue[1]={a,now}
  pawn.grip=a.grip
  local pid=api.grabbed()
  if mode=="blocked" or mode=="private" then
    assert(not pid and c.cargo.blocked[key] and not c.newQ[key])
    c:itemEnd(key,0,tire);assert(not c.endQ[key])
  elseif mode=="level" or mode=="loaded" or mode=="older" then
    assert(pid==key and not c.localBirth[key] and not c.newQ[key])
  else
    assert(pid==key and c.localBirth[key])
    if mode=="far" then assert(c.cargo.deferred[key]==a and not c.newQ[key]) end
    c:moves(now);assert(c.newQ[key] and #wire==0)
  end
  now=now+1;c:flushItems(now)
  if mode=="near" or mode=="far" or mode=="approved" then
    assert(published==1 and #wire==1 and called==1,mode)
  else assert(published==0 and #wire==0,mode) end
end
print("PASS native hand before batch, late level or saved actor, private and recycler output policy")

do
  reset()
  local a,key=actor(30)
  c:note(key);assert(register(a,false))
  local root=obj(114)
  local inv=a.InternalInventory
  local rows={[1]={path=tire,n=1,flags=1,hex=""}}
  local xa=up(api.cargoRemoval,"xa")
  local old=xa.read
  xa.read=function(h)
    assert(h.a==a and h.inv==inv)
    return rows
  end
  function a:K2_GetRootComponent()return root end
  function root:GetOwner()return a end
  function root:GetAttachParent()return self.up end
  function inv:GetOwner()return self.owner or a end
  function inv:GetNumOccupiedSlots()return self.slots or 1 end
  function pawn:IsAlive()return not self.down end
  function pawn:GetWorld()return self.w or world end
  pawn.grip=a.grip
  local state,witness=api.cargoRemoval(a,key,tire)
  assert(state=="same" and type(witness)=="string")
  pawn.grip=nil
  local free,proof=api.cargoRemoval(a,key,tire)
  assert(free=="free" and witness==proof)
  pawn.grip=actor(31).grip;assert(not api.cargoRemoval(a,key,tire));pawn.grip=nil
  pawn.down=true;assert(not api.cargoRemoval(a,key,tire));pawn.down=nil
  pawn.w=other;assert(not api.cargoRemoval(a,key,tire));pawn.w=nil
  a.parent=other;assert(not api.cargoRemoval(a,key,tire));a.parent=nil
  root.up=other;assert(not api.cargoRemoval(a,key,tire));root.up=nil
  inv.owner=other;assert(not api.cargoRemoval(a,key,tire));inv.owner=nil
  inv.slots=2;assert(not api.cargoRemoval(a,key,tire));inv.slots=nil
  rows[1].n=2;assert(not api.cargoRemoval(a,key,tire));rows[1].n=1
  rows[1].hex="01";assert(not api.cargoRemoval(a,key,tire));rows[1].hex=""
  rows[1].flags=2;assert(select(2,api.cargoRemoval(a,key,tire))~=proof);rows[1].flags=1
  assert(not api.cargoRemoval(a,key,"unknown"))
  inv.id=inv.id+1;assert(select(2,api.cargoRemoval(a,key,tire))~=proof)
  xa.read=old
  print("PASS native recycler release, owner, inventory slot, flags, item data and attachment guards")
end

-- The source and the receiver may each have completed their own physical
-- weld onto a static world before the delayed grip reaches the peer.
-- Exercise the real wire parser, exact tuple checks, the relative setter,
-- postconditions and optional rollback. No fake movement API is installed.
for _,mode in ipairs({"fit","equal","partial","refuse","changed","occupied","children","settling","permanent","physics","scale",
    "anchor","inventory","flags","mobile","range","relative","owner","subsystem","collision","reset"})do
  reset()
  local a,key,stamp=actor(94,mode=="equal" and 195 or mode=="range" and 602 or 100)
  local pier,part,root,lib,child=obj(620),obj(621),obj(622),obj(623),obj(624)
  local inv=a.InternalInventory
  local xa=up(api.cargoRemoval,"xa")
  local paths=up(xa.read,"itemPath")
  local previous=paths.DA_ItemLoot_TireA
  paths.DA_ItemLoot_TireA=tire
  local data={ItemCount=1,ItemData={},Flags=2}
  inv.Items={ForEach=function(_,fn)
    fn({get=function()return 4 end},{get=function()
      return {AssetName=name("DA_ItemLoot_TireA"),Data=data}
    end})
  end}
  function inv:GetOwner()return a end
  function inv:GetNumOccupiedSlots()return 1 end
  a.parent=pier
  local function orient(y)return {Pitch=0,Yaw=y or 0,Roll=0} end
  local function pos(x)return {X=x,Y=5,Z=12} end
  root.AttachChildren={child}
  root.RelativeLocation=pos(a.x)
  root.RelativeRotation=orient(mode=="equal" and 85 or 0)
  root.Mobility=2
  function root:GetOwner()return a end
  function root:GetFName()return name("MeshComponent")end
  function root:GetAttachParent()return part end
  function root:IsSimulatingPhysics()return self.sim or false end
  function root:GetCollisionEnabled()return self.collision or 3 end
  function root:IsA()return true end
  function child:GetFName()return name("VoyageInventory")end
  function child:GetOwner()return self.owner or a end
  function a:K2_GetRootComponent()return root end
  function a:K2_GetActorRotation()return root.RelativeRotation end
  function a:GetActorEnableCollision()return true end
  function pier:GetFName()return name("WorldStaticActor") end
  function pier:GetClass()return {GetFName=function()return name("BP_StaticWorldActor_C")end}end
  function pier:GetWorld()return world end
  function pier:K2_GetRootComponent()return part end
  function part:GetWorld()return world end
  function part:GetFName()return name("Box")end
  function part:GetClass()return {GetFName=function()return name("BoxComponent")end}end
  function part:GetOwner()return pier end
  function part:K2_GetComponentToWorld()
    return {Scale3D={X=self.scale or 1,Y=1,Z=1},Translation={X=0,Y=0,Z=0}}
  end
  function lib:TransformRotation(tf,q)return q end
  local find=StaticFindObject
  StaticFindObject=function(k)
    if k=="/Script/Engine.Default__KismetMathLibrary" then return lib end
    return find(k)
  end
  function sub:IsActorDetachable(s)return s==a end
  c:note(key)
  assert(register(a,false))
  local changes=0
  function root:K2_SetRelativeLocationAndRotation(q,r,sweep,hit,teleport)
    assert(not sweep and not teleport and type(hit)=="table" and a.parent==pier and not pawn.grip)
    changes=changes+1
    if mode=="refuse" then return end
    if mode=="partial" and changes==1 then q.X=155 end
    a.x=q.X
    root.RelativeLocation,root.RelativeRotation=q,r
  end
  up(api.move,"held",{})
  local sig=Cargo.signature(api.describe(a))
  if mode=="fit" then
    local p=assert(api.cargoSupport(a,key,tire))
    assert(p.support=="P" and p.fixture and p.anchor==p.fixture)
    local ship,deck=obj(810),obj(811)
    local oldPart=root.GetAttachParent
    function ship:GetFName()return name("BP_Boat_Barge_C1")end
    function ship:GetClass()return {GetFName=function()return name("BP_Boat_Barge_C")end}end
    function ship:GetWorld()return self.w or world end
    function ship:K2_GetRootComponent()return self.mesh or deck end
    function deck:GetWorld()return self.w or world end
    function deck:GetClass()return {GetFName=function()return name(deck.kind or "VoyageFastSceneComponent")end}end
    function deck:GetFName()return name("VehicleMesh")end
    function deck:GetOwner()return self.owner or ship end
    function deck:K2_GetComponentToWorld()return {Scale3D={X=self.scale or 1,Y=1,Z=1}}end
    function root:GetAttachParent()return self.part end
    function lib:InverseTransformLocation(tf,q)return {X=q.X,Y=q.Y-775,Z=q.Z}end
    function lib:InverseTransformRotation(tf,v)return v end
    local oldBoat=up(W.cargoDeckParts,"boatPose",function(k)
      assert(k=="BP_Boat_Barge_C");return {a=ship}
    end)
    local function no()assert(not api.cargoSupport(a,key,tire) and changes==0)end
    a.parent,root.part,root.sim=nil,nil,true
    no()
    root.part=deck;no();root.part=nil;a.parent=ship;no()
    root.part=deck
    no()
    root.RelativeLocation.Y=-770
    local q=assert(api.cargoSupport(a,key,tire))
    assert(q.support=="V" and q.anchor and not q.fixture and q.body==p.body and q.flags==p.flags)
    assert(not api.cargoPier(a,key,tire) and not Cargo.inBarge(q.x,q.y,q.z))
    root.RelativeLocation.Y=-769.5;no();root.RelativeLocation.Y=-770
    deck.w=other;no();deck.w=nil
    ship.w=other;no();ship.w=nil
    deck.kind="SceneComponent";no();deck.kind=nil
    deck.scale=1.01;no();deck.scale=nil
    deck.owner=other;no();deck.owner=nil
    ship.mesh=part;no();ship.mesh=nil
    root.sim=false;no();root.sim=true
    root.collision=0;no();root.collision=nil
    root.AttachChildren[2]=other;no();root.AttachChildren[2]=nil
    child.owner=other;no();child.owner=nil
    pawn.grip=a.grip;no();pawn.grip=nil
    data.ItemData={1};no();data.ItemData={}
    a.persistent=false;no();a.persistent=true
    assert(api.cargoSupport(a,key,tire).support=="V")
    a.parent,root.part,root.sim,root.RelativeLocation.Y=pier,nil,nil,5
    up(W.cargoDeckParts,"boatPose",oldBoat)
    root.GetAttachParent=oldPart
    assert(api.cargoSupport(a,key,tire).support=="P" and changes==0)
    print("PASS read-only pier/hull witness, 18 loose, partial, inventory, support and geometry denials")
  end
  c:receive(table.concat({"m7","G",pair,"H1",key,"U"..stamp,sig,"L"},"\t"))
  assert(#wire==1 and wire[1]:match("^m7\tA\t"))
  for i=1,7 do
    now=now+.2
    if mode=="settling" or mode=="permanent" then
      if mode=="permanent" or i<=3 then
        root.AttachChildren={child,other,other,other,other}
        local q=assert(api.cargoPier(a,key,tire))
        assert(q.pending and not q.fixture and q.anchor and changes==0)
      else root.AttachChildren={child} end
    end
    c:receive(table.concat({"M",key,195,5,12,0,85,0,"",0,"release","H1"},"\t"))
    c:receive(table.concat({"m7","P",pair,"H1",key,i,2},"\t"))
    c.cargo:retry(c,now)
    if i==2 then
      if mode=="changed" then a.pc.PersistentUniqueId=id(304)
      elseif mode=="occupied" then pawn.grip=a.grip
      elseif mode=="children" then root.AttachChildren[2]=other
      elseif mode=="physics" then root.sim=true
      elseif mode=="scale" then part.scale=1.1
      elseif mode=="anchor" then pier.id=921
      elseif mode=="inventory" then data.ItemData={1}
      elseif mode=="flags" then data.Flags=3
      elseif mode=="mobile" then root.Mobility=1
      elseif mode=="relative" then root.RelativeLocation=pos(105)
      elseif mode=="owner" then child.owner=other
      elseif mode=="subsystem" then sub.w=other
      elseif mode=="collision" then root.collision=0
      elseif mode=="reset" then Net.worldId=("1234"):rep(8) end
    end
  end
  if mode=="fit" or mode=="equal" or mode=="settling" then
    assert(changes==(mode=="equal" and 0 or 1) and a.x==195 and root.RelativeRotation.Yaw==85,mode)
    assert(#wire==2 and wire[2]:match("^m7\tT\t"),mode)
  elseif mode=="partial" then assert(changes==2 and a.x==100 and #wire==1,mode)
  else assert(changes==(mode=="refuse" and 1 or 0) and #wire==1,mode) end
  assert(a.parent==pier and not c.cargo.grips[key] and not next(c.tomb) and not next(c.remoteQ))
  paths.DA_ItemLoot_TireA=previous
  sub.IsActorDetachable=nil
end
print("PASS native static pier release, 21 paths including identity, frame, gripped, extra children and rollback")

-- Use the real native deck adapter and deck_finish, with a moving,
-- translated hull. A velocity nudge is permitted only on a loose replica.
-- The exact physical postcondition must be visible to an independent read.
do
  reset()
  local a,key=actor(72,1260)
  local n="H"..tostring(id(91))
  assert(register(a,false))
  c.l2n[key],c.n2l[n],c.spawned[n]=n,key,key
  local ship,hull,body,mathlib,boatClass=obj(201),obj(202),obj(203),obj(204),obj(205)
  local rot,teleports,attachments={Pitch=0,Yaw=0,Roll=0},0,0
  local function point(x)return {X=x,Y=5,Z=12} end
  local function offset(p,d)return {X=p.X+d,Y=p.Y,Z=p.Z} end
  function boatClass:GetFName()return name("BP_Boat_Barge_C") end
  function ship:GetWorld()return world end
  function ship:GetClass()return boatClass end
  function ship:K2_GetRootComponent()return hull end
  function hull:GetFName()return name("VehicleMesh") end
  function hull:GetOwner()return ship end
  function hull:K2_GetComponentToWorld()return {offset=1000} end
  function hull:GetPhysicsLinearVelocity()return {X=15,Y=1,Z=0} end
  function mathlib:TransformLocation(tf,q)return offset(q,tf.offset) end
  function mathlib:InverseTransformLocation(tf,q)return offset(q,-tf.offset) end
  function mathlib:TransformRotation(_,v)return v end
  function mathlib:InverseTransformRotation(_,v)return v end
  function a:K2_GetRootComponent()return body end
  function a:K2_GetActorRotation()return rot end
  function a:GetActorEnableCollision()return true end
  function a:K2_TeleportTo(q,v)
    assert(not a.parent and math.abs(q.X-a.x)<7 and q.Y==5 and q.Z==12)
    teleports=teleports+1
    a.x,rot=q.X,v
    return true
  end
  function body:GetOwner()return a end
  function body:GetAttachParent()return a.parent and hull end
  function body:IsSimulatingPhysics()return true end
  function body:GetCollisionEnabled()return 3 end
  function body:SetPhysicsAngularVelocityInDegrees(v)assert(v.X==0 and v.Y==0 and v.Z==0) end
  function body:SetPhysicsLinearVelocity(v)
    assert(not a.parent and not pawn.grip and math.abs(v.X-(15-240))<1e-8 and v.Y==1 and v.Z==0)
    self.pushes=(self.pushes or 0)+1
  end
  body.AttachChildren={}
  function sub:AttachActor(o,part,restore)
    assert(o==a and part==hull and not restore and not a.parent)
    a.parent=ship
    body.RelativeLocation,body.RelativeRotation=point(a.x-1000),rot
    attachments=attachments+1
    return true
  end
  StaticFindObject=function(k)
    assert(k=="/Script/Engine.Default__KismetMathLibrary")
    return mathlib
  end
  up(W.cargoDeckParts,"boatPose",function(k)assert(k=="BP_Boat_Barge_C");return {a=ship} end)
  local goal={x=90,y=5,z=12,p=0,w=34,r=0}
  local r=assert(api.cargoDeck(a,key))
  assert(r.mode=="L" and r.x==260 and r.boat==201 and r.mesh==202 and r.root==203)
  assert(api.cargoAlign(a,key,goal,r)=="refused")
  c.cargo.deck.entries[n]={active={target=goal,n=2}}
  pawn.grip=a.grip;assert(api.cargoAlign(a,key,goal,r)=="refused" and not api.cargoDeck(a,key))
  pawn.grip=nil
  local alien=obj(700)
  function alien:GetOwner()return other end
  body.AttachChildren={alien};assert(api.cargoAlign(a,key,goal,r)=="refused")
  body.AttachChildren={}
  a.parent=other;assert(api.cargoAlign(a,key,goal,r)=="refused" and api.cargoDeck(a,key).mode=="other")
  a.parent=nil
  assert(api.cargoAlign(a,key,goal,r)=="moving" and body.pushes==1 and teleports==0 and attachments==0)
  a.x=1095
  r=api.cargoDeck(a,key)
  assert(api.cargoAlign(a,key,goal,r)=="attached")
  assert(a.parent==ship and teleports==1 and attachments==1 and a.x==1090)
  local post=assert(api.cargoDeck(a,key))
  assert(post.mode=="V" and post.x==goal.x and post.w==goal.w)
  assert(api.cargoAlign(a,key,goal,post)=="refused" and teleports==1)
  body.RelativeLocation=point(119)
  assert(not api.cargoDeck(a,key),"wrong relative position accepted")
  print("PASS native deck approach, 7 cm fit, post-weld readback, occupied and foreign body rejection")
end

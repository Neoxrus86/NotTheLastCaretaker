-- Test the first local build through Core, Build, Chest, and the live
-- sampling/description adapters. Only native objects and time are simulated.
local dir=...
local file=assert(io.open(dir.."/world_sync.lua","rb"))
local source=file:read("a"):gsub("\r","")
file:close()
local function block(a,b)
  local i=assert(source:find(a,1,true),a)
  return source:sub(i,assert(source:find(b,i+1,true),b)-1)
end
local adapter=block("local function pose(a)","local function dist(")..
  block("local function boatBody(a)","local function boatScore")..
  block("local function boatPose(key)","W.newBoat =")..
  block("local function velOf(a)","local boatVel =")..
  block("function W.deckBoxSample(","function W.deckBoxFollow(")..
  block("function api.pose(a)","function api.describe(a)")..
  block("function api.modDescribe(a)","function W.buildNotice(").."return W"
local Core,Protocol,View=require("sync_core"),require("build_sync"),require("build_view")
local Chest,Boats,Rot=require("chests"),require("boats"),require("rot")
local BOX,BARGE="BP_Inventory_PlayerBox_Small_C","BP_Boat_Barge_C"
local count,failed,serial=0,0,0
local function test(name,fn)
  count=count+1
  local ok,e=pcall(fn)
  if not ok then failed=failed+1;print("FAIL landing "..name.." "..tostring(e)) end
end
local function valid(a)return a and a:IsValid()end
local function obj(name)
  serial=serial+1
  local a={name=name,address=serial}
  function a:GetAddress()return self.address end
  function a:GetFName()return {ToString=function()return self.name end}end
  function a:GetClass()return self.cls end
  function a:GetWorld()return self.world end
  function a:GetOwner()return self.owner end
  function a:GetAttachParentActor()return self.parent end
  function a:GetAttachParent()return self.link end
  function a:K2_GetRootComponent()return self.root end
  function a:K2_GetComponentsByClass()return {self.root} end
  function a:K2_GetActorLocation()return self.loc end
  function a:K2_GetActorRotation()return self.angles end
  function a:K2_GetComponentToWorld()return self.transform end
  function a:IsActorBeingDestroyed()return self.dying end
  function a:ActorHasTag(t)return t=="PersistentRuntimeSpawned" and not self.unregistered end
  function a:IsSimulatingPhysics()return self.sim end
  function a:IsValid()return not self.invalid end
  function a:IsA(cls)return cls and cls.name=="PrimitiveComponent" end
  function a:GetActorEnableCollision()return not self.disabled end
  function a:GetPhysicsLinearVelocity()return self.velocity or {X=0,Y=0,Z=0}end
  return a
end
local primitive,mathlib=obj("PrimitiveComponent"),obj("Kismet")
StaticFindObject=function(path)
  if path=="/Script/Engine.PrimitiveComponent" then return primitive end
  if path=="/Script/Engine.Default__KismetMathLibrary" then return mathlib end
end
FName=function(n)return n end
function mathlib:InverseTransformRotation(t,r)
  assert(t and t.w)
  return Rot.make(r.Pitch,r.Yaw-t.w,r.Roll)
end
local function scene(role,mode)
  local s={messages={},attachments=0,now=0,room="f-9-2",writes=0,held={},reg={}}
  local world,pawn,sub=obj("World"),obj("Pawn"),obj("Subsystem")
  local function actor(name,part,id)
    local a=obj(name.."_01")
    a.world,a.cls,a.root=world,obj(name),obj(part)
    a.root.owner,a.root.sim,a.root.AttachChildren=a,true,{}
    a.persistent=obj("Persistent")
    a.persistent.owner,a.persistent.RuntimeActorClass,a.persistent.PersistentUniqueIdRuntime=a,a.cls,id
    return a
  end
  local boat=actor(BARGE,"VehicleMesh",-900)
  local t={x=1200,y=520,z=20,p=0,w=90,r=0,a=boat}
  boat.loc,boat.angles,boat.root.transform={X=t.x,Y=t.y,Z=t.z},Rot.make(0,t.w,0),t
  s.boat,s.deck,s.sub=boat,t,sub
  sub.world=world
  s.reg[boat.address]={boat=BARGE}
  pawn.loc={X=t.x+700,Y=t.y+600,Z=t.z+160}
  s.pawn=pawn
  function sub:IsPersistentActor(o)return not o.unregistered end
  function sub:GetPersistentActorComponent(o)return o.persistent end
  function sub:AttachActor(a,m,weld)
    s.attachments=s.attachments+1
    if a~=s.a or m~=boat.root or weld~=false then s.wrong=true;return false end
    if s.error=="denied" then return false end
    if s.error=="before" then error("engine rejected") end
    if s.error=="link" then a.root.link=m;return false end
    if s.error=="parent" then a.parent=boat;return false end
    a.parent,a.root.link,a.root.sim=boat,m,false
    if s.error=="after" then error("result unavailable") end
    return s.error~="false"
  end
  local api={now=function()return s.now end,log=function(m)s.log=m end,
    send=function(...)s.messages[#s.messages+1]=table.concat({...},"\t") end,
    distance=function()return 500 end,cap=function()return 30 end,
    read=function(h)if not h.blind then return h.stock end end,
    write=function()s.writes=s.writes+1;return false end,
    bag=function()return {}end,undo=function()s.writes=s.writes+1;return false end}
  local c,h=Core.new(api,role),Chest.new(api)
  c.connected,c.remoteT=true,{}
  h:reset(role=="H")
  s.c,s.h=c,h
  local env=setmetatable({api=api,W={},Boats=Boats,Rot=Rot,core=c,pawn=pawn,held=s.held,byAddr=s.reg,
   boats={boats={[BARGE]={h=boat}}},ok=valid,none=function()return "None" end,
   dying=function(a)return a:IsActorBeingDestroyed()end,
   try=function(fn,...)local ok,r=pcall(fn,...);if ok then return r end end},{__index=_G})
  local W=assert(load(adapter,"@world_sync/landing","t",env))()
  local function id(a)return tostring(a.persistent.PersistentUniqueIdRuntime)end
  local view={core=c,world=function()return world end,subsystem=function()return sub end,
    boat=function(k)if k==BARGE then return t end end,id=id,key=function(a)return a.key end,
    kind=function()return {box=true}end,log=api.log,static=function(a)return a.static end,
    path=function(cls)return "/Game/Blueprints/Interactives/Containers/"..cls.name:sub(1,-3).."."..cls.name end}
  if mode~="no-sample" then view.deckSample=W.deckBoxSample end
  s.b=Protocol.attach(c,View.new(view),function()return s.room end)
  function s:put(a,x,y,z,w)
    local xx,yy,zz,ww=Boats.toWorld(t,x or 280,y or 140,z or 112.35,w or -45)
    a.loc,a.angles={X=xx,Y=yy,Z=zz},Rot.make(0,ww,0)
  end
  function s:new(id,kind)
    local a=actor(kind or BOX,"BoxMesh",id or -71)
    self:put(a)
    return a
  end
  local a=s:new(-71,mode=="other-class" and "BP_Inventory_PlayerBox_Large_C" or BOX)
  local key="new"..role..id(a)..":"..a.cls.name
  s.a,s.key=a,key
  if mode=="unreadable" then s.blind=true end
  if mode=="offline" then c.connected=false end
  if mode~="existing" then assert(s.b:begin(key,a)) end
  a.key=key
  s.reg[a.address]={box=key,mover=key}
  c:moverAdd(key,a)
  s.handle={a=a,inv={},stock={},blind=s.blind}
  h:add(key,s.handle,s.b.guest[key])
  s.box=h.boxes[key]
  function s:step(now)
    self.now=now
    FindAllOf=function(n)
      if n=="VoyageBoatPawn" then return self.ambiguous and {boat,self.ambiguous} or {boat} end
    end
    self.b:tick(now)
    c:tickMods(now)
    if c.connected then h:tick(now) end
    assert(not self.wrong and self.writes==0,"wrong actor, mesh or inventory write")
  end
  function s:reset()
    self.b:reset();h:reset(role=="H")
  end
  function s:offers()
    local n,r=0,nil
    for _,m in ipairs(self.messages)do
      if m:sub(1,2)=="u\t" then
        local k,v=Protocol.parse(m,role=="C" and "H" or "C")
        assert(k==key and v and v.class==view.path(a.cls),"invalid proposal")
        if role=="C" then assert(v.room==self.room and v.source=="")
        else assert(v.source=="-71" and not v.room,"wrong native source") end
        n,r=n+1,v
      end
    end
    return n,r
  end
  function s:first()
    self:step(.51)
    assert(self.attachments==0 and self:offers()==0 and c.modNewQ[key] and not c.modOwn[key])
    assert(self.b.placing[key] and not self.b.sent[key] and not self.b.confirmed[key])
    if role=="C" then
      assert(self.box.creating==self.b.guest[key] and self.box.initial=="-" and not self.box.base)
    end
    self.b:receive("g\tA\t"..key)
    assert(not self.b.confirmed[key],"early ack")
  end
  function s:check(n,mode)
    local count,proposal=self:offers()
    assert(self.attachments==n and not self.wrong,"attach count "..self.attachments)
    if mode==nil then assert(count==0,"unexpected offer");return end
    assert(count==1 and proposal.mount==mode and c.modOwn[key] and self.b.sent[key],"mount or offer")
    assert(not self.b.placing[key] and not self.b.attempted[key] and not self.b.confirmed[key])
    return proposal
  end
  return s
end
for _,role in ipairs({"H","C"})do
  test(role.." first offer follows two observed samples",function()
    local s=scene(role)
    s:first();s:step(.65);s:check(0,nil)
    s:put(s.a,282,141,112.31,-43)
    s:step(.72)
    local r=s:check(1,"V")
    assert(r.f==BARGE and r.x==282 and r.y==141 and r.z==112.31 and r.w==-43)
    s:step(2.3)
    assert(s:offers()==2 and s.attachments==1,"repeated attachment on retry")
    s.b:receive("g\tA\t"..s.key)
    assert(s.b.confirmed[s.key] and not s.b.sent[s.key])
    s.c:snapshot()
    assert(s.attachments==1,"snapshot repeated the mount")
  end)
  for _,variant in ipairs({"no-sample","other-class"})do
    test(role.." ordinary publish "..variant,function()
      local s=scene(role,variant);s:step(.51);s:check(0,"")
    end)
  end
  test(role.." native weld between samples",function()
    local s=scene(role);s:first()
    s.a.parent,s.a.root.link,s.a.root.sim=s.boat,s.boat.root,false
    s:step(.73);s:check(0,"V")
  end)
  test(role.." disconnect discards the contact ticket",function()
    local s=scene(role);s:first()
    s.c.connected=false;s:reset()
    s.c.connected=true;s:reset()
    s:step(.75);s:check(0,"")
  end)
  test(role.." already welded on registration",function()
    local s=scene(role)
    s.a.parent,s.a.root.link,s.a.root.sim=s.boat,s.boat.root,false
    s:step(.51);s:check(0,"V")
  end)
  test(role.." previous build with exact key",function()
    local s=scene(role,"existing")
    s.c.modOwn[s.key]=true
    s:step(.51);s.c:snapshot();s:step(.8)
    assert(s.attachments==0 and not s.b.placing[s.key])
  end)
end
local changes={
 fast=function(s)s.a.root.velocity={X=31,Y=0,Z=0}end,
 tooHigh=function(s)s:put(s.a,280,140,113)end,
 wrongZ=function(s)s:put(s.a,280,140,112.62)end,
 tooFar=function(s)s:put(s.a,700,140)end,
 shift=function(s)s:put(s.a,295,140)end,
 turn=function(s)s:put(s.a,280,140,nil,-25)end,
 pitch=function(s)s.a.angles.Pitch=4 end,
 roll=function(s)s.a.angles.Roll=-3 end,
 noPhysics=function(s)s.a.root.sim=false end,
 disabled=function(s)s.a.disabled=true end,
 child=function(s)s.a.root.AttachChildren={s.boat.root}end,
 runtime=function(s)s.a.unregistered=true end,
 sub=function(s)s.sub.invalid=true end,
 hand=function(s)s.c.held=s.key end,
 touched=function(s)s.c.cargo.touched[s.key]=true end,
 handTail=function(s)s.c.cargo.localUntil[s.key]=8 end,
 held=function(s)s.held[s.a.address]={}end,
 remote=function(s)s.c.remoteT[s.key]=.55 end,
 reg=function(s)s.reg[s.a.address].box="other"end,
 body=function(s)local r=s:new().root;r.owner=s.a;s.a.root=r end,
 changedMesh=function(s)s.boat.root.address=s.boat.root.address+900 end,
}
for name,change in pairs(changes)do
  test("fall back "..name,function()
    local s=scene("C");s:first();change(s);s:step(.72);s:check(0,"")
  end)
end
for _,variant in ipairs({"before","after","false","denied","parent","link"})do
  test("native result "..variant,function()
    local s=scene("H");s:first();s.error=variant;s:step(.72)
    local expected
    if variant=="after" or variant=="false" then expected="V"
    elseif variant=="before" or variant=="denied" then expected="" end
    s:check(1,expected)
    s:step(1.3);s:step(2.9)
    assert(s.attachments==1,"uncertain call retried")
    if not expected then assert(s:offers()==0) end
  end)
end
for _,mode in ipairs({"different-world","replacement","tombstone","end","stale","late","barge-conflict"})do
  test("guest "..mode,function()
    local s=scene("C");s:first()
    if mode=="different-world" then s.room="a-9-3"
    elseif mode=="replacement" then s.c:moverAdd(s.key,s:new())
    elseif mode=="tombstone" then s.c.modTomb[s.key]=true
    elseif mode=="end" then s.c.modEndQ[s.key]=2
    elseif mode=="barge-conflict" then
      s.ambiguous=obj("Barge2");s.ambiguous.cls,s.ambiguous.world=s.boat.cls,s.boat.world
    end
    s:step(mode=="stale" and 2.3 or mode=="late" and 1.2 or .72)
    if mode=="stale" or mode=="late" then s:check(0,"") else s:check(0,nil)end
  end)
end
test("guest first deposit preserved while awaiting acknowledgement",function()
  local s=scene("C");s:first()
  local deposit={[0]={path="/Game/Items/Glass.Glass",n=1,hex="",flags=1}}
  s.handle.stock=deposit
  s:step(.72);s:check(1,"V")
  assert(s.box.initial=="-" and s.box.creating and not s.box.pending)
  for _,m in ipairs(s.messages)do assert(m:sub(1,2)~="c\t","premature inventory edit")end
  s.b:receive("g\tA\t"..s.key)
  s:step(.95)
  assert(s.box.creating.confirmed and s.box.initial=="-" and s.box.unsent)
  assert(s.h:receive({"c","S",s.key,"1","0","sync","-","107-8-5",s.h.session}))
  assert(not s.box.creating and s.box.pending and s.box.pending.prev=="-" and s.writes==0)
  assert(s.handle.stock==deposit and deposit[0].n==1)
  local sent=0
  for _,m in ipairs(s.messages)do if m:sub(1,4)=="c\tE\t" then sent=sent+1 end end
  assert(sent==1,"deposit was replayed")
end)
test("unreadable original inventory blocks a guest offer and the local weld",function()
  local s=scene("C","unreadable");s:step(.52);s:step(.98);s:check(0,nil)
  s.handle.blind=nil;s:step(1.20);s:step(1.40);s:step(1.63)
  s:check(1,"V")
end)
for _,n in ipairs({-71,-82})do
  test("host replacement "..n,function()
    local s=scene("H");s:first()
    local a=s:new(n)
    a.key=s.key;s.c:moverAdd(s.key,a)
    s.reg[a.address]={box=s.key,mover=s.key}
    s:step(.72);s:step(1.1);s:check(0,nil)
  end)
end
for _,mode in ipairs({"handle","inventory","actor"})do
  test("changed inventory before second sample "..mode,function()
    local s=scene("C");s:first()
    if mode=="handle" then s.h:add(s.key,{a=s.a,inv={},stock={}})
    elseif mode=="actor" then s.handle.a=s:new()
    else s.handle.inv={} end
    s:step(.72);s:step(1.1);s:check(0,nil)
  end)
end
test("late guest first offer after unknown generation",function()
  local s=scene("C")
  s.room=nil;s:step(.51);s:step(2.7);s:check(0,nil)
  s.room="f-9-2";s:step(3.3);s:check(0,"")
end)
for _,variant in ipairs({"disconnect","expiry","delay","during-attachment"})do
  test("host replacement after "..variant,function()
    local s=scene("H");s:first()
    local a=s:new()
    a.key=s.key
    s.reg[a.address]={box=s.key,mover=s.key}
    if variant=="disconnect" then
      s.c.connected=false;s:reset();s.c.connected=true;s:reset()
    elseif variant=="delay" then
      s.error="link";s:step(.72)
      s:check(1,nil)
      assert(s.c.modNewQ[s.key])
    elseif variant=="during-attachment" then
      local write=s.sub.AttachActor
      function s.sub:AttachActor(...)
        local result=write(self,...)
        s.c:moverAdd(s.key,a)
        return result
      end
      s:step(.72);s:check(1,nil);return
    end
    s.c:moverAdd(s.key,a)
    s:step(variant=="expiry" and 2.8 or variant=="delay" and 1.15 or .72)
    s:check(variant=="delay" and 1 or 0,nil)
  end)
end
for _,role in ipairs({"H","C"})do
  test(role.." airborne bounce does not count toward two contacts",function()
    local s=scene(role)
    s:put(s.a,280,140,116.3)
    s.a.root.velocity={X=0,Y=0,Z=-106}
    s:step(.52)
    assert(s:offers()==0 and s.c.modNewQ[s.key] and not s.c.modOwn[s.key])
    s:put(s.a,282,142,112.4)
    s.a.root.velocity={X=0,Y=1,Z=0}
    s:step(.74)
    assert(s:offers()==0 and s.attachments==0 and s.c.modNewQ[s.key])
    s:put(s.a,284,143,112.33)
    s:step(.96)
    s:check(1,"V")
  end)
  test(role.." airborne retries bounded",function()
    local s=scene(role)
    s:put(s.a,280,140,119)
    for i=0,3 do s:step(.52+i*.22) end
    s:check(0,"")
    assert(not s.c.modNewQ[s.key])
  end)
  test(role.." native attachment while falling",function()
    local s=scene(role)
    s:put(s.a,280,140,115)
    s:step(.52)
    assert(s:offers()==0)
    s.a.parent,s.a.root.link,s.a.root.sim=s.boat,s.boat.root,false
    s:step(.74);s:check(0,"V")
  end)
end
test("fresh measurements after disconnect before any offer",function()
  local s=scene("C")
  s.now=.25;s.c.connected=false;s:reset()
  s.now=10;s.c.connected=true;s:reset()
  s:step(10.11)
  assert(s:offers()==0 and s.c.modNewQ[s.key])
  s:step(10.33);s:check(1,"V")
end)
test("connection resets cannot buy more placement time",function()
  local s=scene("C")
  s.now=.25;s.c.connected=false;s:reset()
  s.now=16.3;s.c.connected=true;s:reset()
  s:step(16.5);s:check(0,"")
end)
test("changed guest world never regains an expired invitation",function()
  local s=scene("C")
  s.now=.25;s.c.connected=false;s:reset()
  s.now=10;s.room="b-55-9";s.c.connected=true;s:reset()
  s:step(10.11);s:step(10.53);s:check(0,nil)
end)
test("an interrupted bounce cannot cause a new attempt",function()
  local s=scene("C")
  s:put(s.a,280,140,120)
  s:step(.52)
  assert(s:offers()==0)
  s.c.connected=false;s:reset()
  s.now=3;s.c.connected=true;s:reset()
  s:put(s.a,280,140,112.34)
  s:step(3.5);s:check(0,"")
end)
print(("Landing checks %d/%d"):format(count-failed,count))
assert(failed==0,"first landing policy")

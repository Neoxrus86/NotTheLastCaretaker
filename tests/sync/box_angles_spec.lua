-- Real build sender, receiver, world adapters and Runtime. Simulate the native
-- calls with rigid rotations, not independent additions of the three angles.
local dir=...
local f=assert(io.open(dir.."/world_sync.lua","rb"))
local source=f:read("a"):gsub("\r","")
f:close()
local function block(a,b)
  local i=assert(source:find(a,1,true),a)
  return source:sub(i,assert(source:find(b,i+1,true),b)-1)
end
local adapter=block("local function pose(a)","local function dist(")..
  block("function api.world(r)","function api.describe(a)")..
  block("function api.modDescribe(a)","function W.buildNotice(")
local Core,Build,View=require("sync_core"),require("build_sync"),require("build_view")
local Boats,Rot=require("boats"),require("rot")
local BOX,BARGE="BP_Inventory_PlayerBox_Small_C","BP_Boat_Barge_C"
local function axes(rot)
  local p,y,r=math.rad(Rot.p(rot)),math.rad(Rot.w(rot)),math.rad(Rot.r(rot))
  local cp,cy,cr=math.cos(p),math.cos(y),math.cos(r)
  local sp,sy,sr=math.sin(p),math.sin(y),math.sin(r)
  return {{cp*cy,cp*sy,sp},{sr*sp*cy-cr*sy,sr*sp*sy+cr*cy,-sr*cp},
          {-cr*sp*cy-sr*sy,cy*sr-cr*sp*sy,cr*cp}}
end
local function turn(parent,body,inverse)
  local a,b,m=axes(parent),axes(body),{{},{},{}}
  for i=1,3 do for j=1,3 do
    local x=0
    for k=1,3 do x=x+(inverse and a[j][k] or a[k][j])*b[i][k] end
    m[i][j]=x
  end end
  return Rot.make(math.deg(math.atan(m[1][3],math.sqrt(m[1][1]^2+m[1][2]^2))),
                  math.deg(math.atan(m[1][2],m[1][1])),math.deg(math.atan(-m[2][3],m[3][3])))
end
local function angle(a,b)
  local u,v,tr=axes(a),axes(b),0
  for i=1,3 do for j=1,3 do tr=tr+u[i][j]*v[i][j] end end
  return math.deg(math.acos(math.max(-1,math.min(1,(tr-1)/2))))
end
local serial,active=0,nil
local function object(n)
  serial=serial+1
  local o={name=n,id=serial}
  function o:IsValid()return true end
  function o:GetAddress()return self.id end
  function o:GetFName()return {ToString=function()return self.name end}end
  function o:GetWorld()return self.world end
  function o:GetClass()return self.cls end
  function o:IsActorBeingDestroyed()return false end
  function o:GetOwner()return self.owner end
  function o:GetAttachParentActor()return self.parent end
  function o:GetAttachParent()return self.link end
  function o:K2_GetRootComponent()return self.root end
  function o:K2_GetComponentsByClass()return {self.root}end
  function o:K2_GetComponentToWorld()return self.rot end
  function o:K2_GetActorRotation()return self.rot end
  function o:K2_GetActorLocation()return self.loc end
  function o:ActorHasTag(t)return t=="PersistentRuntimeSpawned" end
  return o
end
local primitive,lib,k=object("Primitive"),object("Runtime"),object("Kismet")
FName=function(n)return n end
StaticFindObject=function(path)
  if path=="/Script/Engine.PrimitiveComponent" then return primitive end
  if path=="/Script/Engine.Default__KismetMathLibrary" then return k end
  if path=="/Script/Voyage.Default__VoyageMiscBlueprintFunctionLibrary" then return lib end
end
FindAllOf=function(n)
  if n=="VoyageBoatPawn" then return {active.boat,active.other} end
  if n==active.cls.name then return {active.pending} end
end
function k:InverseTransformRotation(t,r)
  if active.blind then error("unavailable rotation") end
  local q=turn(t,r,true)
  return {pitch=q.Pitch,yaw=q.Yaw,roll=q.Roll}
end
function k:TransformRotation(t,r)
  if active.blind then return {Pitch=0/0,Yaw=0,Roll=0} end
  local q=turn(t,r)
  return {PITCH=q.Pitch,YAW=q.Yaw,ROLL=q.Roll}
end
function k:MakeTransform(loc,rot,scale)return {Translation=loc,Rotation=rot,Scale3D=scale}end
function lib:SpawnRuntimeActorFromClass(world,cls,t)
  active.spawns=active.spawns+1
  assert(world==active.world and cls==active.cls)
  return active.actor(cls,t.Translation,t.Rotation)
end
local function scene(role,module)
  local s={time=0,spawns=0,welds=0,sent={},room="ab-c-1",world=object("World"),cls=object(module or BOX)}
  local sub=object("Subsystem")
  function s.actor(cls,loc,rot)
    local a=object(cls.name.."_1")
    a.world,a.cls,a.loc,a.rot=s.world,cls,loc,rot
    a.root=object(cls==s.cls and "BoxMesh" or "VehicleMesh")
    a.root.owner=a
    a.persistent=object("Persistent")
    a.persistent.owner,a.persistent.RuntimeActorClass,a.persistent.PersistentUniqueIdRuntime=a,cls,-91
    return a
  end
  function sub:IsPersistentActor()return true end
  function sub:GetPersistentActorComponent(a)return a.persistent end
  function sub:AttachActor(a,m,weld)
    s.welds=s.welds+1
    assert(a.cls==s.cls and m==s.boat.root and weld==false)
    a.parent,a.root.link,a.root.relative=s.boat,m,turn(m.rot,a.rot,true)
    return true
  end
  s.boat=s.actor(object(BARGE))
  function s:tilt(p,w,r)
    self.deck={a=self.boat,p=p,w=w,r=r,x=2200,y=-3200,z=12}
    self.boat.root.rot=Rot.make(p,w,r)
  end
  s:tilt(5,171,-6)
  local api={now=function()return s.time end,send=function(m)s.sent[#s.sent+1]=m end,
    log=function(m)s.last=m end,canSpawn=function()return not s.blocked end}
  local c=Core.new(api,role)
  c.connected,s.c=true,c
  local function boat(key)if key==BARGE then return s.deck end end
  local env=setmetatable({api=api,Boats=Boats,Rot=Rot,core=c,boatPose=boat,
    ok=function(a)return a and a:IsValid()end,byAddr={[s.boat.id]={boat=BARGE}},
    try=function(fn,...)return fn(...)end},{__index=_G})
  assert(load(adapter,"@world_sync/angles","t",env))()
  local v=View.new({core=c,world=function()return s.world end,subsystem=function()return sub end,
    boat=boat,id=function(a)return tostring(a.persistent.PersistentUniqueIdRuntime)end,
    key=function(a)return a.key end,kind=function()return module and {module=true} or {box=true}end,static=function()return false end,
    path=function(cls)return (module and "/Game/Blueprints/Modules/Generators/" or "/Game/Blueprints/Interactives/Containers/")..cls.name:sub(1,-3).."."..cls.name end,
    rotate=Rot.make,asset=function()return s.cls end,known=function()return false end,
    mark=function(a,key)a.key=key end,register=function(a)c:moverAdd(a.key,a)end,log=api.log})
  s.b=Build.attach(c,v,function()return s.room end)
  function s:offer(q,loose)
    active=self
    local x,y,z=Boats.toWorld(self.deck,120,-85,112.35,0)
    local a=self.actor(self.cls,{X=x,Y=y,Z=z},turn(self.boat.root.rot,q))
    if not loose then a.parent,a.root.link=self.boat,self.boat.root end
    local key="new"..role.."-91:"..self.cls.name
    assert(self.b:begin(key,a))
    a.key=key
    c:moverAdd(key,a)
    self.time=.51
    c:tickMods(self.time)
    return assert(self.sent[1],self.last),key
  end
  function s:step(msg)
    active=self
    if msg then assert(self.b:receive(msg)) end
    self.time=self.time+.5
    self.b:tick(self.time)
  end
  return s
end
local function send(role,q,module)
  local sender=scene(role,module)
  local m,key=sender:offer(q)
  local receiver=scene(role=="H" and "C" or "H",module)
  receiver.blocked=true
  receiver:step(m)
  assert(receiver.spawns==0 and receiver.b.inbox[key])
  receiver.blocked=false
  receiver:tilt(-6,-144,8)
  receiver:step()
  local a=assert(receiver.c.movers[key],receiver.last)
  local err=angle(q,a.root.relative)
  print(("%s angle %s local yaw %.2f, error %.5f deg"):format(module or "Box",role,q.Yaw,err))
  assert(err<.02,"relative orientation lost")
  local x,y,z=Boats.toDeck(receiver.deck,a.loc.X,a.loc.Y,a.loc.Z,0)
  assert(math.abs(x-120)<.02 and math.abs(y+85)<.02 and math.abs(z-112.35)<.02)
  assert(m:find("\tR\t") and select(2,m:gsub("\t",""))==11)
  local id,r=Build.parse(m,receiver.c.tag)
  assert(id==key and r.mount=="V" and r.deckAngles)
  if role=="C" then assert(r.room==sender.room) else assert(r.source=="-91") end
  receiver:step(m)
  assert(receiver.spawns==1 and receiver.welds==1 and #receiver.sent==2)
  assert(receiver.sent[2]=="g\tA\t"..key)
  return m,key
end
local msg,key=send("C",Rot.make(0,42,0))
send("H",Rot.make(1.123,179.998,-1.73))
send("H",Rot.make(-3.423,-176.776,7.712))
local c=scene("H")
c.blind=true
c:step(msg)
assert(c.spawns==0 and not c.b.attempted[key])
c.blind=false
c:step()
assert(c.spawns==1 and c.welds==1)
local f={}
for s in (msg.."\t"):gmatch("([^\t]*)\t")do f[#f+1]=s end
for i,bad in pairs({[7]="-361",[8]="nan",[9]="",[10]="BP_Boat_Other_C",[11]="X",[12]="bad"})do
  local old=f[i]
  f[i]=bad
  assert(not Build.parse(table.concat(f,"\t"),"H"))
  f[i]=old
end
assert(not Build.parse((msg:gsub("_Small","_Large")),"H"))
local other=scene("H")
other.room="1-2-3"
other:step(msg)
assert(other.spawns==0 and not other.b.inbox[key])
local legacy=scene("C")
legacy.blind=true
local old=legacy:offer(Rot.make(2,55,3))
local _,r=Build.parse(old,"H")
assert(old:find("\tV\t") and not r.deckAngles)
local dest=scene("H")
dest:tilt(-7,99,3)
dest:step(old)
local received=assert(dest.c.movers[key])
assert(angle(received.rot,Rot.make(r.p,r.w+99,r.r))<.001 and dest.welds==1)
local loose=scene("C"):offer(Rot.make(1,2,3),true)
local _,l=Build.parse(loose,"H")
assert(l.mount=="" and not l.deckAngles)
print("Box angles passed, including retry, duplicate, legacy mount and loose box")

-- The completed ST7 wind module ended up on the root even though its
-- placement preview selected a child static mesh. Keep the exact root check.
local wind="BP_Module_WindTurbine_Small_C"
local panel="BP_Module_Rotator_Solar_Panel_Level2_New_C"
for _,module in ipairs({wind,panel})do
  for _,role in ipairs({"H","C"})do
    local q=Rot.make(60,.05,179.99)
    local m,key=send(role,q,module)
    local opposite=role=="H" and "C" or "H"
    local peer=scene(opposite,module)
    -- A concurrent native actor waiting for its ID must prevent creation.
    local x,y,z=Boats.toWorld(peer.deck,120,-85,112.35,0)
    peer.pending=peer.actor(peer.cls,{X=x,Y=y,Z=z},q)
    peer:step(m)
    assert(peer.spawns==0 and not peer.c.movers[key])
    local other=scene(opposite,module)
    other.other=other.actor(object(BARGE))
    other:step(m)
    assert(other.spawns==0 and not other.c.movers[key])
    -- Existing V peers, missing input transform and loose results.
    local old=scene(role,module)
    old.blind=true
    local line=old:offer(q)
    assert(line:find("\tV\t") and Build.parse(line,opposite))
    local loose=scene(role,module):offer(q,true)
    assert(not loose:find("\tR\t") and Build.parse(loose,opposite))
    local retry=scene(opposite,module)
    retry.blind=true
    retry:step(m)
    assert(retry.spawns==0 and not retry.b.attempted[key])
    retry.blind=false;retry:step()
    assert(retry.spawns==1 and retry.welds==1)
    local stem=module:sub(1,-3)
    local notAllowed=m:gsub(stem,"BP_Module_WindTurbine_Other")
    assert(not Build.parse(notAllowed,opposite))
    assert(not Build.parse((m:gsub(BARGE,"BP_Boat_Other_C")),opposite))
  end
end
print("Confirmed wind and panel relative rotations, overlap and duplicate checks passed")

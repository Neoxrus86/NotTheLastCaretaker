-- Exercise the production hook, register(), deck conversion, publication,
-- native creation and acknowledgement. UE objects and time are simulated.
local f=assert(io.open((...).."/world_sync.lua","rb"))
local src=f:read("a"):gsub("\r","");f:close()
local function block(start,finish)
  local i=assert(src:find(start,1,true),start)
  return src:sub(i,assert(src:find(finish,i+1,true),finish)-1)
end
local adapter=block("local function pose(a)","local function attachedToBoat")..
  block("local function register(a, isNew)","local api = { log =")..
  block("function api.world(r)","function api.describe(a)")..
  block("function api.modDescribe(a)","function W.buildNotice(")..
  block('    local ready,h=pcall(RegisterHook,"/Script/Voyage.VoyageFabricator:OnActorSpawned"',
        '    log("build4 result hook=').."return register"
local Core,Build,View=require("sync_core"),require("build_sync"),require("build_view")
local Boats,Rot=require("boats"),require("rot")
local BARGE="BP_Boat_Barge_C"
local PANEL="BP_Module_Rotator_Solar_Panel_Level2_New_C"
local WIND="BP_Module_WindTurbine_Small_C"
local serial,active=0,nil
local function obj(n)
  serial=serial+1
  local x={name=n,addr=serial}
  function x:GetAddress()return self.addr end
  function x:IsValid()return not self.dead end
  function x:GetFName()return {ToString=function()return self.name end} end
  function x:GetClass()return self.cls end
  function x:GetOwner()return self.owner end
  function x:GetWorld()return self.world end
  function x:IsActorBeingDestroyed()return self.dying end
  function x:GetAttachParentActor()return self.parent end
  function x:GetAttachParent()return self.link end
  function x:K2_GetRootComponent()return self.root end
  function x:K2_GetComponentsByClass()return {self.root,self.otherMesh} end
  function x:K2_GetActorLocation()return self.loc end
  function x:K2_GetActorRotation()return self.rot end
  function x:GetComponentByClass()return self.module end
  function x:IsA(cls)return cls and cls.name=="primitive" end
  function x:IsSimulatingPhysics()return self.physics end
  function x:ActorHasTag(k)return k=="PersistentRuntimeSpawned" and not self.missingTag end
  return x
end
local primitive,kismet,lib=obj("primitive"),obj("kismet"),obj("library")
FName=function(n)return n end
function StaticFindObject(p)
  if p=="/Script/Engine.PrimitiveComponent" then return primitive end
  if p=="/Script/Engine.Default__KismetMathLibrary" then return kismet end
  if p=="/Script/Voyage.Default__VoyageMiscBlueprintFunctionLibrary" then return lib end
end
function FindAllOf(class)
  if class=="VoyageBoatPawn" then return {active.boat,active.otherBoat} end
  return active[ class ]
end
function kismet:MakeTransform(loc,rot,scale)return {Translation=loc,Rotation=rot,Scale3D=scale} end
function lib:SpawnRuntimeActorFromClass(world,cls,pose)
  assert(active.world==world and cls==active.cls)
  active.spawns=active.spawns+1
  local a=active:actor(-500-active.spawns)
  a.loc,a.rot=pose.Translation,pose.Rotation
  return a
end
local function scene(role,name)
  local s={now=0,events={},out={},room="ab-cc-1",reg={},keys={},spawns=0,welds=0}
  local world,sub,boat,pawn,maker=obj("world"),obj("sub"),obj("barge"),obj("player"),obj("factory")
  s.world,s.sub,s.boat,s.pawn,s.maker,s.cls=world,sub,boat,pawn,maker,obj(name or PANEL)
  boat.world,maker.world,sub.world=world,world,world
  maker.cls,boat.cls,boat.root=obj("BP_Location_Fabricator_C"),obj(BARGE),obj("VehicleMesh")
  boat.root.owner=boat
  s.reg[boat.addr]={boat=BARGE}
  s.deck={a=boat,x=1000,y=-900,z=9,p=2,r=-4,w=role=="H" and 7 or -100}
  function s:actor(id)
    local a=obj(s.cls.name.."_"..(serial+1))
    a.cls,a.world,a.root,a.module,a.pc=s.cls,world,obj("body"),obj("module"),obj("persist")
    a.pc.RuntimeActorClass,a.pc.PersistentUniqueIdRuntime=s.cls,id
    a.pc.owner,a.root.owner=a,a
    return a
  end
  function sub:IsPersistentActor(a)return not a.unregistered end
  function sub:GetPersistentActorComponent(a)return a.pc end
  function sub:AttachActor(a,mesh,weld)
    assert(mesh==boat.root and not weld)
    s.welds=s.welds+1
    a.parent,a.root.link=boat,mesh
    return true
  end
  function sub:DestroyActor()error("unexpected rollback")end
  local function path(cls)return "/Game/Blueprints/Modules/Generators/"..cls.name:sub(1,-3).."."..cls.name end
  local function id(a)
    local v=a.pc.PersistentUniqueIdRuntime
    if v and v~=0 then return tostring(v) end
  end
  local function key(a)return s.keys[a.addr]end
  local function valid(a)return a and a:IsValid() end
  local function pose(k)if k==BARGE then return s.deck end end
  local function log(m)s.events[#s.events+1]=m end
  local function kind()return {module=true}end
  local function mock()end
  local api={get=mock,now=function()return s.now end,log=log,send=function(m)s.out[#s.out+1]=m end,
    canSpawn=function()return not s.unloaded end,destroy=function()error("no existing actor deletion")end}
  local core=Core.new(api,role)
  s.c,core.connected=core,true
  local env=setmetatable({api=api,core=core,Boats=Boats,Rot=Rot,Net={connected=true},boatPose=pose,
    stateKey=key,idOf=id,byAddr=s.reg,modKey=s.keys,helms={},NEW_RADIUS=900,scanned2=true,pawn=pawn,
    ok=valid,log=log,kindOf=kind,path=path,dying=function(a)return a.dying end,
    power={add=mock},onBoard=function(a)return a.static end,watchBirth=mock,none=mock,
    sockets=mock,machineInventories=mock,try=function(fn,...)return fn(...) end,
    RegisterHook=function(_,call)s.onResult=call;return 1 end},{__index=_G})
  s.register=assert(load(adapter,"@world_sync/register","t",env))()
  local view=View.new({world=function()return s.world end,subsystem=function()return sub end,
    core=core,boat=pose,key=key,kind=kind,log=log,static=env.onBoard,id=id,path=path,rotate=Rot.make,
    asset=function()return s.cls end,mark=function(a,k)s.keys[a.addr]=k end,
    known=function(a)return s.reg[a.addr]~=nil end,register=s.register})
  s.b=Build.attach(core,view,function()return s.room end)
  function s:place(distance,x,y,z,pid)
    active=self
    local a=self:actor(pid or -170)
    local u,v,w,yaw=Boats.toWorld(self.deck,x or -800,y or 40,z or 806.43,80)
    a.loc,a.rot={X=u,Y=v,Z=w},Rot.make(0,yaw,0)
    a.parent,a.root.link=boat,boat.root
    pawn.loc={X=u,Y=v,Z=w-distance*100}
    self.a,self.key=a,"new"..role..id(a)..":"..self.cls.name
    return a
  end
  function s:observe()
    self.onResult({get=function()return maker end},{get=function()return self.a end})
  end
  function s:tick(t)
    active=self;self.now=t
    self.b:tick(t);core:tickMods(t)
  end
  function s:feed(msg,t)
    active=self
    assert(self.b:receive(msg));self:tick(t)
  end
  return s
end
-- Rounded deck points and distances from ST6. No native IDs or raw logs.
local panels={{4.769,2060,-20,327.25},{8.221,2420,0,320.74},{3.138,1540,360,112.66},
  {6.762,-360,-280,806.43},{6.288,-440,20,806.43},{9.552,-800,40,806.43},{12.276,-820,-260,806.43}}
local function series(role,cls,points)
  local src=scene(role,cls)
  local dst=scene(role=="H" and "C" or "H",cls)
  local keys={}
  for i,point in ipairs(points)do
    local t=i*4
    src:tick(t);src.out={}
    local d,x,y,z=table.unpack(point)
    local a=src:place(d,x,y,z,-1000-i)
    src:observe()
    assert(src.register(a,true) and src.c.modNewQ[src.key],"discovery at "..d)
    assert(src.b.origin[src.key].far==(d>=9),"wrong radius at "..d)
    src:tick(t+.6)
    local msg=assert(src.out[1],"no offer at "..d)
    local key,r=Build.parse(msg,dst.c.tag)
    assert(key==src.key and not keys[key] and r.f==BARGE and r.mount=="V")
    assert(math.abs(r.x-x)<.02 and math.abs(r.y-y)<.02 and math.abs(r.z-z)<.02)
    keys[key]=true
    dst.out={};dst:feed(msg,t+.7)
    local copy=assert(dst.c.movers[key])
    assert(copy.parent==dst.boat and copy.root.link==dst.boat.root and dst.spawns==i and dst.welds==i)
    local xx,yy,zz=Boats.toDeck(dst.deck,copy.loc.X,copy.loc.Y,copy.loc.Z,0)
    assert(math.abs(xx-x)<.02 and math.abs(yy-y)<.02 and math.abs(zz-z)<.02)
    assert(dst.out[1]=="g\tA\t"..key)
    -- Lose the first ACK, then replay the same offer.
    src:tick(t+2.25)
    assert(src.out[2]==msg)
    dst:feed(src.out[2],t+2.3)
    assert(dst.out[2]==dst.out[1] and dst.spawns==i and dst.welds==i)
    src:feed(dst.out[2],t+2.4)
    assert(src.b.confirmed[key] and not src.b.sent[key])
  end
  return src.out[1],src.key
end
local msg,key=series("H",PANEL,panels)
local distances={}
for i,d in ipairs({5,8.99,9,9.01,10,15,20,25,30})do distances[i]={d,-900+110*i,100,512} end
series("C",WIND,distances)
series("H",PANEL,distances)
local denied=0
local function negative(mode,change)
  local s=scene("H");local a=s:place(30)
  if mode=="foreignMaker" then s.maker.world=obj("other") end
  if mode=="wrongMaker" then s.maker.cls=obj("OtherFabricator_C") end
  if mode=="known" then s.reg[a.addr]={} end
  if mode=="positiveID" then a.pc.PersistentUniqueIdRuntime=170 end
  if mode~="unwitnessed" then s:observe() end
  change(s,a)
  s.register(a,mode~="loaded");s:tick(s.now+.6)
  assert(not s.c.modNewQ[s.key] and #s.out==0 and not s.b.sent[s.key],mode)
  denied=denied+1
end
for name,fn in pairs({
  loaded=function()end,
  foreignMaker=function()end,
  wrongMaker=function()end,
  known=function()end,
  positiveID=function()end,
  unwitnessed=function(_,a)a.root.physics=true end,
  detached=function(_,a)a.parent,a.root.link=nil,nil end,
  wrongMesh=function(_,a)a.root.link=obj("VehicleMesh")end,
  otherOwner=function(s)s.boat.root.owner=s.maker end,
  duplicateMesh=function(s)s.boat.otherMesh=obj("VehicleMesh")end,
  duplicateBoat=function(s)local o=obj("second");o.world,o.cls=s.world,s.boat.cls;s.otherBoat=o end,
  missingTag=function(_,a)a.missingTag=true end,
  wrongClass=function(_,a)a.pc.RuntimeActorClass=obj(PANEL) end,
  reusedAddress=function(_,a)a.name=a.name.."_2"end,
  differentRoot=function(_,a)a.root=obj("body");a.root.owner=a;a.root.link=a.parent.root end,
  differentComponent=function(s,a)
    a.pc=obj("new component")
    a.pc.owner,a.pc.RuntimeActorClass,a.pc.PersistentUniqueIdRuntime=a,s.cls,-170
  end,
  differentWorld=function(s)s.world=obj("newWorld")end,
  foreignSubsystem=function(s)s.sub.world=obj("newWorld") end,
  olderWorld=function(s)s.room="12-f-b" end,
  lostConnection=function(s)s.b:reset() end,
  foreignPID=function(_,a)a.pc.PersistentUniqueIdRuntime=-172 end,
  invalidated=function(_,a)a.dying=true end,
  seen=function(s)s.c:note("-170") end,
  alias=function(s)s.c.movers["-170:"..PANEL]=obj("saved")end,
  oldTomb=function(s)s.c.modTomb["-170:"..PANEL]=true end,
  tomb=function(s)s.c.modTomb[s.key]=true end,
  ending=function(s)s.c.modEndQ[s.key]=9 end,
  stale=function(s)s.now=3.1 end,
  builtin=function(_,a)a.static=true end,
  disconnected=function(s)s.c.connected=false end
})do negative(name,fn) end
for _,stage in ipairs({"before send","before retry"})do
  for _,change in ipairs({"pid","replaced","loose","role","world","ending","component","boat"})do
    local s=scene("H");local a=s:place(30)
    s:observe();assert(s.register(a,true))
    local sent=0
    if stage=="before retry" then s:tick(.6);sent=1;assert(#s.out==1) end
    if change=="pid" then a.pc.PersistentUniqueIdRuntime=-172
    elseif change=="replaced" then s.c.movers[s.key]=s:actor(-170)
    elseif change=="loose" then a.parent,a.root.link=nil,nil
    elseif change=="component" then
      a.pc=obj("replaced");a.pc.owner,a.pc.RuntimeActorClass,a.pc.PersistentUniqueIdRuntime=a,s.cls,-170
    elseif change=="boat" then
      s.boat.root=obj("VehicleMesh");s.boat.root.owner=s.boat;a.root.link=s.boat.root
    elseif change=="role" then s.c.tag="C"
    elseif change=="world" then s.world=obj("changed")
    else s.c.modEndQ[s.key]=10 end
    s:feed("g\tA\t"..s.key,2.4)
    assert(#s.out==sent and not s.b.confirmed[s.key],stage..change)
    denied=denied+1
  end
end
do
  -- A nearby physical object still uses the ordinary path without a hook.
  local s=scene("H");local a=s:place(5)
  a.root.physics=true
  assert(s.register(a,true));s:tick(.7);assert(#s.out==1 and not s.b.origin[s.key])
end
do
  local s=scene("H");local a=s:place(12)
  a.pc.PersistentUniqueIdRuntime=nil
  s:observe();assert(not s.register(a,true))
  a.pc.PersistentUniqueIdRuntime=-170;a.root.link=nil
  assert(not s.register(a,true) and not s.c.modNewQ[s.key])
  s.now=.3;a.root.link=s.boat.root
  assert(s.register(a,true));s:tick(.9);assert(#s.out==1)
end
do
  local s=scene("C")
  s:feed("x\t"..key,.1);s:feed(msg,.4)
  assert(s.c.modTomb[key] and s.spawns==0)
  assert(not Build.parse(msg:gsub("%-?%d+$","-773"),"C"))
  -- The host also replays builds from an earlier guest. A fresh client
  -- has no previous actor for that key if its deletion arrives first.
  local old=msg:gsub("newH","newC"):gsub("%-?%d+$","-773")
  local prior=assert(Build.parse(old,"C"))
  s:feed("x\t"..prior,.5);s:feed(old,.8)
  assert(s.c.modTomb[prior] and s.spawns==0)
  local host=scene("H")
  host:feed("x\t"..key,.1)
  assert(not host.c.modTomb[key],"unknown guest deletion reserved host identity")
end
print(("ST7 build discovery: ST6 7/7, H+C 5-30 m 18/18, %d refused, retry and early delete OK"):format(denied))

-- Use the shipping BeginPlay hook and queue, with synthetic actor handles.
local function admission(s)
  local env=setmetatable({
    D=require("coop_diag"),core=s.c,byAddr=s.reg,allCables={},register=s.register,queue={},RF_WAS_LOADED=1,
    os={clock=function()return s.now end},
    ok=function(a)return a and a:IsValid()end,
    try=function(f,...)return f(...)end,
    RegisterEndPlayPreHook=function(f)s.finish=f end,
    RegisterBeginPlayPostHook=function(f)s.post=f end,
  },{__index=_G})
  local begin=block("  RegisterBeginPlayPostHook(function(ctx)",'  for _, fn in ipairs({ "OnFabricationStarted",')
  local tick=block("  local batch, keep = queue, {}","  if Net.connected then Net.receive(function(l)")
  local pump=assert(load(begin.."\nreturn function(now)\n"..tick.."\nend","@world_sync/begin","t",env))()
  function s:queue(a)
    function a:HasAnyFlags(flag)assert(flag==1);return self.loaded end
    self.post({get=function()return a end})
  end
  function s:pump()
    active=self
    pump(self.now)
    return #env.queue
  end
end

-- Each side builds two same-class generators 180 ms apart. Delay the
-- first result until after the second, or make the first mount appear
-- after the initial 500 ms publication sample. Drop each first ACK.
local function rapid(cls,mode,same,relative)
  local h,c=scene("H",cls),scene("C",cls)
  local both={h,c}
  for _,s in ipairs(both) do
    admission(s)
    s[cls],s.results,s.acks={},{},{}
    if relative then
      s.deck.p,s.deck.r=0,0
      s.boat.root.K2_GetComponentToWorld=function()return s.deck end
    end
  end
  local function start(s,i)
    local role=s.c.tag
    local id=-(same and 100 or role=="H" and 100 or 220)-i
    local a=s:place(mode=="far" and 14 or 5,(role=="H" and -480 or 50)+165*i,0,112.35,id)
    s[cls][i]=a
    s.results[i]={key=s.key,a=a}
    if mode=="mount" and i==1 then a.parent,a.root.link=nil,nil end
    if i~=1 or mode~="early" and mode~="far" then s:observe() end
    s:queue(a)
  end
  local function drain(src,dst)
    local out=src.out
    src.out={}
    active=dst
    for i=#out,1,-1 do
      local msg=out[i]
      local key=msg:match("^g\tA\t(.+)$")
      if key and not src.acks[key] then
        src.acks[key]=true
      else
        if not key then
          local k,r=Build.parse(msg,dst.c.tag)
          assert(k and r.f==BARGE and r.mount=="V" and (r.deckAngles~=nil)==relative,mode)
        end
        assert(dst.b:receive(msg))
      end
    end
  end
  for step=0,90 do
    local now=step*.06
    for _,s in ipairs(both) do
      s.now=now
      if step==0 then start(s,1) end
      if step==3 then start(s,2) end
      if step==4 and (mode=="early" or mode=="far") then
        active=s
        s.a=s.results[1].a
        s:observe()
      end
      if step==12 and mode=="mount" then
        local a=s.results[1].a
        a.parent,a.root.link=s.boat,s.boat.root
      end
      s:pump();s:tick(now)
    end
    if step%6==0 then drain(h,c);drain(c,h) end
  end
  for _,s in ipairs(both) do
    local t=s==h and c or h
    assert(s.spawns==2 and s.welds==2 and s:pump()==0,mode)
    for _,v in ipairs(s.results) do
      local k=v.key
      assert(s.c.movers[k]==v.a and v.a.parent==s.boat and v.a.root.link==s.boat.root)
      local copy=assert(t.c.movers[k],mode)
      assert(copy.parent==t.boat and copy.root.link==t.boat.root,mode)
      local x,y,z=Boats.toDeck(s.deck,v.a.loc.X,v.a.loc.Y,v.a.loc.Z,0)
      local xx,yy,zz=Boats.toDeck(t.deck,copy.loc.X,copy.loc.Y,copy.loc.Z,0)
      assert(math.abs(xx-x)<.02 and math.abs(yy-y)<.02 and math.abs(zz-z)<.02)
      assert(s.b.confirmed[k] and not s.b.sent[k] and not s.c.modNewQ[k])
    end
  end
end
function kismet:InverseTransformRotation(d,r)return Rot.make(0,Rot.w(r)-d.w,0)end
function kismet:TransformRotation(d,r)return Rot.make(0,Rot.w(r)+d.w,0)end
for _,cls in ipairs({PANEL,WIND}) do
  for _,mode in ipairs({"normal","mount","early","far"}) do
    for _,same in ipairs({false,true}) do
      for _,relative in ipairs({false,true}) do rapid(cls,mode,same,relative) end
    end
  end
end

-- A late result must never inherit a different machine, boat or identity.
local function earlyNegative(cls,role,mode)
  local s=scene(role,cls)
  admission(s)
  local a=s:place(5,100,0,112.35,-817)
  local key=s.key
  if mode=="loaded" then a.loaded=true end
  if mode=="noMount" then a.parent,a.root.link=nil,nil end
  if mode=="old" then s.c:note("-817") end
  s:queue(a);s:pump()
  s.now=.06
  if mode=="endPlay" then
    -- A stale handle must not resume merely because a native address and
    -- all scalar observations happen to be reused after EndPlay.
    s.finish({get=function()return a end},{get=function()return 2 end})
  elseif mode=="role" then s.c.tag=role=="H" and "C" or "H"
  elseif mode=="id" then a.pc.PersistentUniqueIdRuntime=-818
  elseif mode=="component" then
    local p=obj("other")
    p.RuntimeActorClass,p.PersistentUniqueIdRuntime,p.owner=s.cls,-817,a
    a.pc=p
  elseif mode=="root" then a.root=obj("new");a.root.link=s.boat.root;a.root.owner=a
  elseif mode=="instance" then a.name=a.name.."_other"
  elseif mode=="disconnect" then s.b:reset()
  elseif mode=="saved" then s.c:note("-817")
  elseif mode=="world" then s.world=obj("newWorld")
  elseif mode=="room" then s.room="11-22-33"
  elseif mode=="destroyed" then a.dying=true
  elseif mode=="expired" then s.now=2.01
  elseif mode=="wrongMaker" then s.maker.cls=obj("otherMaker")
  elseif mode=="differentBoat" then s.boat.root=obj("VehicleMesh");s.boat.root.owner=s.boat;a.root.link=s.boat.root
  elseif mode=="lostMount" then a.parent,a.root.link=nil,nil
  elseif mode=="notFresh" then a.loaded=true
  elseif mode=="noMount" then a.parent,a.root.link=s.boat,s.boat.root
  elseif mode=="end" then s.c.modEndQ[key]=10
  elseif mode=="tomb" then s.c.modTomb[key]=true end
  if mode~="noResult" then s:observe() end
  s:pump()
  if mode=="postDetach" then a.parent,a.root.link=nil,nil end
  if mode=="postIdentity" then a.pc.PersistentUniqueIdRuntime=-818 end
  local t=s.now
  for i=1,40 do
    s.now=t+i*.1
    s:pump();s:tick(s.now)
  end
  assert(s:pump()==0 and not s.c.modNewQ[key] and not s.b.sent[key] and #s.out==0,mode)
end
for _,cls in ipairs({PANEL,WIND}) do
 for _,role in ipairs({"H","C"}) do
   for _,mode in ipairs({"noResult","loaded","old","saved","role","id","component","root","instance",
      "disconnect","world","room","destroyed","expired","wrongMaker","differentBoat","noMount",
      "lostMount","notFresh","end","tomb","endPlay","postDetach","postIdentity"})do
     earlyNegative(cls,role,mode)
   end
 end
end

-- The delay is bounded. A legitimate loose body remains loose. Off-deck
-- placement must not be delayed. A different body cannot inherit a wait.
for _,cls in ipairs({PANEL,WIND}) do
  for _,role in ipairs({"H","C"}) do
    for _,mode in ipairs({"loose","world","replace","changedRoom","changedId","changedRoot"}) do
      local s=scene(role,cls)
      local a=s:place(5,mode=="world" and 2600 or 100,0,112.35,-818)
      a.parent,a.root.link=nil,nil
      s:observe();assert(s.register(a,true))
      s:tick(.52)
      if mode=="world" then
        assert(#s.out==1 and not select(2,Build.parse(s.out[1],role=="H" and "C" or "H")).f)
      else
        assert(#s.out==0 and s.c.modNewQ[s.key])
        if mode=="replace" then s.c.movers[s.key]=s:actor(-818)
        elseif mode=="changedRoom" then s.room="11-22-33"
        elseif mode=="changedId" then a.pc.PersistentUniqueIdRuntime=-819
        elseif mode=="changedRoot" then a.root=obj("other");a.root.owner=a end
        for i=6,19 do s:tick(i*.1) end
        assert(#s.out==0)
        s:tick(2.01)
        if mode=="loose" then
          assert(#s.out==1)
          local k,r=Build.parse(s.out[1],role=="H" and "C" or "H")
          assert(k==s.key and r.f==BARGE and r.mount=="")
        else assert(#s.out==0 and not s.b.sent[s.key]) end
      end
    end
  end
end

print("PASS 32 rapid build pairs, 128 confirmations, 96 late-result guards and 24 loose-mount checks")

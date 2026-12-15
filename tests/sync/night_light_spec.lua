-- Run actual gear sender, peer P parser and receiver against a minimal UE
-- adapter. Native SwarmHandler behavior is deliberately not simulated.
local rawType = type
function type(v)
  if rawType(v) == "table" and rawget(v,"ue") then return "userdata" end
  return rawType(v)
end
local Gear, Light, Rot = require("gear"), require("night_light"), require("rot")
local peer = require("peer_presence").new(function() end)
local now, seq, created = 4, 0, {}
function os.clock() return now end
local function ue(v)
  seq = seq+1
  v = v or {}
  v.ue, v.id = true, seq
  function v:type() return "UObject" end
  function v:IsValid() return not self.gone end
  function v:GetAddress() return self.id end
  function v:IsActorBeingDestroyed() return self.gone == true end
  return v
end
function StaticFindObject(name) return ue({name=name}) end
local initialRotation, refusePose
local function world()
  local w = ue()
  function w:SpawnActor(cls,p,r)
    local a = ue({loc=p,rot=initialRotation or r,fail=refusePose,moves=0})
    local c = ue()
    if cls.name == "/Script/Engine.SpotLight" then a.SpotLightComponent=c
    else assert(cls.name == "/Script/Engine.PointLight"); a.PointLightComponent=c end
    function c:GetOwner() return a end
    function c:SetMobility(m) self.Mobility=m end
    function c:SetIntensity(v)
      if v>0 then a.movesBeforeLight=a.moves end
      self.Intensity=v
    end
    function c:SetAttenuationRadius(v) self.AttenuationRadius=v end
    function c:SetOuterConeAngle(v) self.OuterConeAngle=v end
    function c:SetInnerConeAngle(v) self.InnerConeAngle=v end
    function c:SetVisibility(v)
      if v then a.everVisible=true end
      self.visible=v
    end
    function c:SetLightColor(v,srgb) assert(srgb); self.color=v end
    function a:SetActorEnableCollision(v) assert(v==false) end
    function a:GetWorld() return w end
    function a:K2_TeleportTo(pos,rot)
      self.moves=self.moves+1
      if self.fail then return false end
      self.loc,self.rot=pos,rot
      return true
    end
    function a:K2_DestroyActor()
      assert(not self.gone and c.Intensity==0 and c.visible==false)
      self.gone=true
    end
    created[#created+1]=a
    return a
  end
  return w
end
local w,pc,head,avatar,pawn = world(),ue(),ue(),ue(),ue()
local here = {X=100,Y=-20,Z=500}
local view = Rot.make(0,91.23,0)
function pc:GetControlRotation() return view end
function avatar:GetWorld() return w end
function avatar:K2_GetActorLocation() return here end
function pawn:GetController() return pc end
function pawn:K2_GetActorLocation() return here end
function pawn:K2_GetComponentsByClass() return {} end
pawn.EquipmentComponent = ue()
function pawn.EquipmentComponent:GetEquippedSlotActor(i) if i==3 then return head end end
local c = ue({Intensity=12000,IntensityUnits=0,AttenuationRadius=1600,InnerConeAngle=20,OuterConeAngle=35,
  LightColor={R=218,G=230,B=187},loc={X=92.5,Y=2.6,Z=569.8},rot=Rot.make(-3.98,93.7,0)})
head.SpotLight,head.bLightEnabled=c,true
function head:GetClass() return self end
function head:GetFName() return self end
function head:ToString() return "BP_Equipment_Headlight_C" end
function head:K2_GetRootComponent() return nil end
function head:K2_GetComponentsByClass() return {c} end
function c:IsA(cls) return cls.name=="/Script/Engine.SpotLightComponent" end
function c:IsVisible() return true end
function c:GetOwner() return head end
function c:K2_GetComponentLocation() return self.loc end
function c:K2_GetComponentRotation() return self.rot end
local function outgoing()
  local got
  Gear.scan(pawn,now,function(l) if l:sub(1,2)=="J\t" then assert(not got); got=l:sub(3) end end)
  return got
end
local function pose(yaw,pitch,speed,extra)
  peer:pose(now,table.concat({100,-20,500,yaw or 91.23,pitch or 0,0,0,speed or 0},",")..(extra or ""))
  assert(peer.last and peer.last.t==now)
end
local function show(data,active,sid)
  if data then Gear.receive("J",data) end
  Gear.show(avatar,w,{pitch=55,yaw=-17},peer.last,active~=false,sid or 1)
end
local function near(a,b,err) assert(math.abs(a-b)<(err or .1),a.." vs "..b) end
local function assertRay(a,b)
  local x,y = Gear.axes(a.Pitch,a.Yaw,0), Gear.axes(b.Pitch,b.Yaw,0)
  for i=1,3 do near(x[i],y[i],.002) end
end
local j=outgoing()
local photometry="spot,12000.0,0,1600,20.0,35.0,218,230,187"
assert(j:find(photometry..",h,",1,true)==1)
pose()
-- A newly created component may initially point away from the requested ray.
initialRotation=Rot.make(-75,0,0)
show(j)
initialRotation=nil
local lamp=assert(created[1])
assert(lamp.movesBeforeLight==1 and lamp.moves==1)
local clone=lamp.SpotLightComponent
assert(clone.visible and clone.IntensityUnits==0 and clone.Intensity==12000 and clone.AttenuationRadius==1600)
assert(clone.InnerConeAngle==20 and clone.OuterConeAngle==35 and clone.Mobility==2)
near(clone.color.R,((218/255+.055)/1.055)^2.4,.000001)
near(Light.linear(3),3/255/12.92,.000001)
for k,v in pairs(c.loc) do near(lamp.loc[k],v) end
assertRay(lamp.rot,c.rot)
now=now+.21
assert(not outgoing())
now=now+1
assert(outgoing()==j)

-- High pitch can wrap yaw by 180 degrees without turning the beam away.
for _,pair in ipairs({{89,179,-1,85},{-90,-130,50,-86},{18,-178,177,13},{0,0,-10,6}}) do
  now=now+.25
  view=Rot.make(pair[1],pair[2],0)
  c.rot=Rot.make(pair[4],pair[3],0)
  pose(pair[2],pair[1])
  show(assert(outgoing()))
  assert(#created==1 and not lamp.gone)
  assertRay(lamp.rot,c.rot)
  for k,v in pairs(c.loc) do near(lamp.loc[k],v) end
end
-- Authoritative switch state wins even before visibility updates.
head.bLightEnabled=false
now=now+.21
local off=outgoing()
assert(off=="-")
show(off)
assert(lamp.gone and not clone.visible and clone.Intensity==0)

local function turnOn()
  pose()
  local n=#created
  show(j)
  assert(#created==n+1 and not created[n+1].gone)
  return created[n+1]
end
local function stayOff(sid)
  local n=#created
  pose()
  show(nil,true,sid)
  assert(#created==n)
end
-- A declined first pose must be hidden without configuring a positive intensity.
refusePose=true
pose()
show(j)
refusePose=nil
local declined=created[#created]
assert(declined.moves==1 and declined.gone and not declined.movesBeforeLight and not declined.everVisible)
now=now+.2
stayOff()
show("-")
now=now+.4
lamp=turnOn()
show(nil,false)
assert(lamp.gone)
stayOff()
lamp=turnOn()
show(nil,true,2)
assert(lamp.gone)
stayOff(2)
lamp=turnOn()
w=world()
show()
assert(lamp.gone)
stayOff()
lamp=turnOn()
Gear.drop()
assert(lamp.gone)
stayOff()
lamp=turnOn()
now=now+1.81
show()
assert(lamp.gone)
pose()
show()
lamp=created[#created]
assert(not lamp.gone)
now=now+.70
pose()
show()
assert(lamp.gone)
stayOff()
lamp=turnOn()
pose(0,0,80)
now=now+.61
show()
assert(lamp.gone)
show("-")
lamp=turnOn()
peer:pose(now,"invalid")
show()
assert(lamp.gone)
show("-")
lamp=turnOn()
peer.last.x=here.X+181
show()
assert(lamp.gone)
show("-")
lamp=turnOn()
lamp.fail=true
show()
assert(lamp.gone)
now=now+.6
show("-")
local failures={
  photometry..",h,0,0,999,0,0",photometry..",h,0,0,70,180,0",photometry..",h,0,0,70,0,nan",
  j:gsub("12000","12001"),j:gsub("1600","1800"),j:gsub("spot","point"),j.."|"..j,
  "|"..j,j.."||"..j,j.."|",j..",0",j:gsub("12000","1e500"),j:gsub("spot","wrong"),string.rep("x",641)
}
for _,bad in ipairs(failures) do
  lamp=turnOn()
  show(bad)
  assert(lamp.gone and lamp==created[#created])
  stayOff()
end
show(photometry.."|point,400.0,0,200,0.0,0.0,255,200,180")
assert(created[#created].PointLightComponent.Intensity==400 and created[#created-1].SpotLightComponent.Intensity==12000)
assert(created[#created].moves==0 and created[#created-1].moves==0)
Gear.drop()
for _,a in ipairs(created) do assert(a.gone) end
print("PASS measured headlamp geometry, on/off, P and J expiry, reconnect, world, movement and "..#failures.." invalid light packets")

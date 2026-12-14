-- The sender observed a finished native weld, not merely a slow object
-- on deck. Do one short-range placement on the receiver. This adapter
-- never creates actors, detaches a parent or processes inventory data.
local Rot=require("rot")
local D={}
local BARGE="BP_Boat_Barge_C"
local function id(o) if o and o:IsValid() then return o:GetAddress() end end
local function name(o)return o:GetFName():ToString()end
local function d2(a,b)return (a.X-b.X)^2+(a.Y-b.Y)^2+(a.Z-b.Z)^2 end
local function d3(a,b)return (a.X-b.x)^2+(a.Y-b.y)^2+(a.Z-b.z)^2 end
local function near(l,r)
  return (l[1]-r[1])^2+(l[2]-r[2])^2+(l[3]-r[3])^2<=.75^2
end

-- The attachment is only final after two matching, independently delivered
-- samples for this same grip. Expired, replaced and unverified records fail closed.
function D.observe(h,r,now)
  local g=r.grip
  if not (r.weld and r.deck and r.handRelease and r.binding=="V" and r.f==BARGE and g
      and g.done and g.loose and g.who and now>=g.done and now-g.done<.3) then
    h.finish=nil
    return
  end
  local a=h.finish
  if not a or a.grip~=g or now<a.last or now-a.last>.34 or not near(a.deck,r.deck) then
    h.finish={grip=g,deck=r.deck,at=now,last=now}
    return
  end
  a.last=now
  r.stable=now-a.at>=.06
end

function D.point(r,boat)
  if r.binding~="V" or r.f~=BARGE or not r.weld or not r.deck or not r.stable then return end
  local a=boat and boat.a
  if not id(a) or name(a:GetClass())~=BARGE or a:IsActorBeingDestroyed() then return end
  local part=a:K2_GetRootComponent()
  if not id(part) or name(part)~="VehicleMesh" or id(part:GetOwner())~=id(a) then return end
  local k=StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
  if not id(k) then return end
  local t=part:K2_GetComponentToWorld()
  local d,w=r.deck,r.weld
  local l={X=d[1],Y=d[2],Z=d[3]}
  local p=k:TransformLocation(t,l)
  local v=k:TransformRotation(t,Rot.make(w.p,w.w,w.r))
  return {x=p.X,y=p.Y,z=p.Z,p=Rot.p(v),w=Rot.w(v),r=Rot.r(v),f=r.f,
    held=false,released=true,binding="V",boat=id(a),mesh=id(part),localPos=l,weld=w,grip=r.grip}
end
local function loose(a,root)
  return id(a) and id(root) and not id(a:GetAttachParentActor()) and not id(root:GetAttachParent())
end
local function single(a,root)
  local children=root.AttachChildren
  if not children or #children>24 then return false end
  for i=1,#children do
    if i>#children then return false end
    local q=children[i]
    if type(q)=="userdata" and (q:type()=="RemoteUnrealParam" or q:type()=="LocalUnrealParam") then q=q:get() end
    if not id(q) or id(q:GetOwner())~=id(a) then return false end
  end
  return true
end
-- The vehicle, subsystem and cargo identity have just been checked by
-- Build. A welded surface can itself reject the last few millimetres.
function D.finish(a,root,sub,boat,mesh,t)
  if not t or t.boat~=id(boat) or t.mesh~=id(mesh) or not t.localPos or not t.weld
      or not loose(a,root) or id(root:GetOwner())~=id(a)
      or not root:IsSimulatingPhysics(FName("None")) or not a:GetActorEnableCollision()
      or not single(a,root) or not (d3(a:K2_GetActorLocation(),t)<49) then return false end
  local function go()
    return a:K2_TeleportTo({X=t.x,Y=t.y,Z=t.z},Rot.make(t.p,t.w,t.r))==true
        and d3(a:K2_GetActorLocation(),t)<1
  end
  local retry=false
  if not go() then
    if not loose(a,root) or not a:GetActorEnableCollision() or not (d3(a:K2_GetActorLocation(),t)<49) then return false end
    local ok,done=pcall(function()
      a:SetActorEnableCollision(false)
      return go()
    end)
    if id(a) then a:SetActorEnableCollision(true) end
    if not ok or not done then return false end
    retry=true
  end
  if not loose(a,root) or not a:GetActorEnableCollision() or id(boat:K2_GetRootComponent())~=id(mesh)
      or not (d3(a:K2_GetActorLocation(),t)<1) then return false end
  if sub:AttachActor(a,mesh,false)~=true or id(a:GetAttachParentActor())~=t.boat
      or id(root:GetAttachParent())~=t.mesh then return false end
  local v=root.RelativeRotation
  local aligned=Rot.same(t.weld,{p=Rot.p(v),w=Rot.w(v),r=Rot.r(v)})
  return aligned and d2(root.RelativeLocation,t.localPos)<1 and sub:IsPersistentActor(a),retry
end
return D

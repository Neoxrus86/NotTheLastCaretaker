-- Persistent host-world objects require a native runtime identity. A plain
-- UWorld:SpawnActor can leave an entry in the archive without a class to
-- restore. This adapter is never used for avatars or temporary visuals.
local P={}
local function live(a)return a and a:IsValid()end
local function address(a)if live(a) then return a:GetAddress() end end
local function finite(n,max)return type(n)=="number" and math.abs(n)<=max end
local function validPose(r)
 return finite(r.x,1e8) and finite(r.y,1e8) and finite(r.z,1e7)
   and finite(r.p,360) and finite(r.w,360) and finite(r.r,360)
end
P.validPose=validPose
local cargo={
 ["/Game/Blueprints/BP_DynamicMeshActor.BP_DynamicMeshActor_C"]=true,
 ["/Game/Blueprints/Props/BP_PartsBox.BP_PartsBox_C"]=true
}
function P.data(path)
 if type(path)~="string" or #path>340 or path:find("//",1,true) then return false end
 local item,object=path:match("^/Game/Data/Assets/[%w_/%-]+/(DA_[%w_%-]+)%.([%w_%-]+)$")
 return item~=nil and item==object
end
-- Preserve only the two low bits observed on a single plain output.
-- Complex inventory payloads and arbitrary native fields never cross here.
function P.flags(class,v)
 if not v or v.n~=1 or v.hex~="" or type(v.flags)~="number" or v.flags%1~=0
     or v.flags<0 or v.flags>3 or not P.data(v.path) then return end
 if class=="/Game/Blueprints/BP_DynamicMeshActor.BP_DynamicMeshActor_C" and v.path:match("%.DA_Prop_[%w_]+$")
     or class=="/Game/Blueprints/Props/BP_PartsBox.BP_PartsBox_C" and v.path:match("%.DA_Part_[%w_]+$") then
  return v.flags
 end
end
function P.cargo(r)
 if not cargo[r.class] or not validPose(r) or #r.items==0 or #r.items>64 then return false end
 if r.flags~=nil then
  local v=r.items[1]
  if #r.items~=1 or not P.flags(r.class,{path=v.path,n=v.n,hex="",flags=r.flags}) then return false end
 end
 local seen={}
 for _,v in ipairs(r.items) do
   if not P.data(v.path) or seen[v.path] or type(v.n)~="number"
      or v.n<1 or v.n%1~=0 or v.n>9999 then return false end
   seen[v.path]=true
 end
 return true
end
function P.prepare(world,cls,r,rotate)
 if not live(world) or not live(cls) or not validPose(r) then return end
 local lib=StaticFindObject("/Script/Voyage.Default__VoyageMiscBlueprintFunctionLibrary")
 local mathlib=StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
 if not live(lib) or not live(mathlib) then return end
 local t=mathlib:MakeTransform({X=r.x,Y=r.y,Z=r.z},rotate(r.p,r.w,r.r),{X=1,Y=1,Z=1})
 if not t or t.Scale3D.X~=1 or t.Scale3D.Y~=1 or t.Scale3D.Z~=1 then return end
 local q=t.Translation
 if not ((q.X-r.x)^2+(q.Y-r.y)^2+(q.Z-r.z)^2<1) then return end
 return {lib=lib,t=t,world=world,cls=cls}
end
function P.create(ticket)
 -- From here on a failed call can have side effects. Never invoke another
 -- spawn to repair an uncertain return, and never copy another actor's data.
 local w,c=ticket.world,ticket.cls
 if not live(w) or not live(c) or not live(ticket.lib) then return end
 local a=ticket.lib:SpawnRuntimeActorFromClass(w,c,ticket.t,{Value=0},nil,nil)
 if not live(a) or address(a:GetWorld())~=address(w) or address(a:GetClass())~=address(c)
     or a:IsActorBeingDestroyed() then return end
 return a
end
function P.registered(sub,a,cls)
 if not live(a) or not live(sub) or not sub:IsPersistentActor(a) then return false end
 local component=sub:GetPersistentActorComponent(a)
 if not live(component) or address(component:GetOwner())~=address(a)
     or address(component.RuntimeActorClass)~=address(cls) then return false end
 local id=component.PersistentUniqueIdRuntime
 return type(id)=="number" and id~=0 and a:ActorHasTag(FName("PersistentRuntimeSpawned"))
end
return P

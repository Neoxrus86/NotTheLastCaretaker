-- No damage or health packets. The guest can report a *native* contact
-- death only for the same particle that was targeting them on the host.
-- All checks are local. Neither engine addresses nor slot indices go on the wire.
local C={}
local Diag=require("night_diag")
local function valid(a) return a and a:IsValid() end
local function id(a) if valid(a) then return a:GetAddress() end end
local function own(c,a)
 return valid(a) and valid(c) and id(c:GetOwner())==id(a)
end
local function key(x)
 if type(x)=="userdata" and (x:type()=="RemoteUnrealParam" or x:type()=="LocalUnrealParam") then x=x:get() end
 if type(x)=="number" and x>=0 and x<=1000000 and x%1==0 then return x end
end
local function copy(v)
 if v and math.abs(v.X)<1e8 and math.abs(v.Y)<1e8 and math.abs(v.Z)<1e8 then return {x=v.X,y=v.Y,z=v.Z} end
end
local function close(v,p,r)
 return v and p and (v.x-p.x)^2+(v.y-p.y)^2+(v.z-p.z)^2<r*r
end
local function localActor(w)
 local p=w.controller
 local a=valid(p) and p.Pawn
 if valid(a) and p:IsLocalController() and not a:IsActorBeingDestroyed() and a:IsAlive() then return a end
end
function C.peer(w,now)
 local x=w.peer4
 local a=localActor(w)
 if not a or not x or not x.last or now<x.last.t or now-x.last.t>1.8 then return end
 local avatar=w.avatar and w.avatar()
 if not valid(avatar) or id(avatar)==id(a) or id(avatar:GetWorld())~=id(a:GetWorld())
     or avatar:IsActorBeingDestroyed() or valid(avatar:GetController()) or avatar.bCanBeDamaged~=false
     or avatar:GetActorEnableCollision() or not avatar:IsAlive() then return end
 local q=copy(avatar:K2_GetActorLocation())
 if close(q,x.last,800) then
  q.blockContact=not x:aligned(now,q.x,q.y,q.z)
  q.actor,q.owner=id(avatar),id(a)
  q.reported={x=x.last.x,y=x.last.y,z=x.last.z}
  -- These references never leave this process. A transition requires the
  -- same two characters and a fresh on-foot position before and after it.
  if not x.last.deck and x.last.speed and x.last.speed>=0 and x.last.speed<4 and now-x.last.t<1.25 then
   q.foot={x=x.last.x,y=x.last.y,z=x.last.z}
   q.poseEpoch=x.last.poseEpoch
  end
  return q,avatar
 end
end
local function attracted(a,k)
 local c=a.VoyageSwarmAttractor
 if not own(c,a) or not c.Enabled then return end
 local t=c.AttractedParticles
 if #t>256 then return end
 local n,found=#t,false
 for i=1,n do
  if i>#t then return end
  local v=key(t[i])
  if v==nil then return end
  if v==k then
   if found then return end
   found=true
  end
 end
 if n==#t then return found end
end
-- Do not interpret "too far", a read error, or a competing local target
-- as a release. The special recheck needs an observed absence in the list.
function C.assignment(w,now,p)
 local q,actor=C.peer(w,now)
 local ownActor=localActor(w)
 -- During avatar interpolation a conflict still vetoes the request.
 -- The caller cannot use a selection or its absence until aligned.
 if actor and ownActor and attracted(ownActor,p.pk)==false then
  return attracted(actor,p.pk)
 end
end
function C.target(w,now,p)
 local q,actor=C.peer(w,now)
 if not actor or q.blockContact or not close(q,p,175) or not attracted(actor,p.pk) then return end
 local host=localActor(w)
 return host and attracted(host,p.pk)==false
end
-- OnTakeAnyDamageHandler runs on the character before the particle's BP
-- death. Record a bounded, one-use ticket for that handler only. In a crowd
-- record the nearby keys as a set, then require the exact BP death callback.
function C.hurt(w,e,ctx,victim,amount,source)
 if not e or e.host or not e.epoch or e.applying then return end
 local a=localActor(w)
 if not a or id(ctx)~=id(a) or id(victim)~=id(a) or type(amount)~="number" or not(amount>0 and amount<=12)
    or not valid(source) or id(source:GetWorld())~=id(a:GetWorld()) then return end
 local prefix=tostring(id(source)).."/"
 local now=e.a.now()
 local at=copy(a:K2_GetActorLocation())
 local list,location={},{}
 local function consider(remote,link)
  if link and link.stamp and (link.shadow or link.stamp==e.stamped[remote]) and link.slot:sub(1,#prefix)==prefix
    and now-link.at<.35 and close(at,link.prev,205) and e.v:sameLife(link.slot,link.stamp) then
   local k=tonumber(link.slot:sub(#prefix+1))
   if k and k>=0 and k<#source.Particles then
    local u=source.Particles[k+1]
    if valid(u.SwarmTemplate) and u.SwarmTemplate:GetFName():ToString()=="DA_SwarmTemplate_Night" then
      local p=copy(u.Location)
      if close(at,p,140) and attracted(a,k) then list[remote],location[remote]=link.stamp,p end
    end
   end
  end
 end
 for remote,link in pairs(e.links) do consider(remote,link) end
 if e.history then
  for remote,r in pairs(e.history.ids) do
   if not e.links[remote] then consider(remote,e.history:shadow(e,r,now)) end
  end
 end
 if next(list) then
  local q=e.contacts
  for i=#q,1,-1 do if now-q[i].t>.115 then table.remove(q,i) end end
  if #q<12 then
   q[#q+1]={t=now,set=list,where=location}
   Diag.hurt(e,list,amount,1)
  else Diag.hurt(e,list,amount,2) end
 else Diag.hurt(e,list,amount,0)
 end
end
function C.verify(e,id,link,now)
 if not link or not link.stamp or not e.contacts then return end
 for i=#e.contacts,1,-1 do
  local x=e.contacts[i]
  if now>=x.t and now-x.t<=.115 and x.set[id]==link.stamp then
   table.remove(e.contacts,i)
   Diag.damage(e,id,nil,nil,3,now-x.t)
   return true,x.where and x.where[id]
  end
 end
end
-- Both engines award their own swarm loot. Remember only the three
-- observed Night drops, with a tight window. A large generic loot radius
-- could suppress ordinary freight or a fabrication result after a fight.
local private={
 ["/Game/Data/Assets/MaterialsFood/DA_Material_Bio_Organic.DA_Material_Bio_Organic"]=true,
 ["/Game/Data/Assets/MaterialsFood/DA_Material_Bio_Waste.DA_Material_Bio_Waste"]=true,
 ["/Game/Data/Assets/Loot/New/Enemies/DA_ItemLoot_Swarm_Night.DA_ItemLoot_Swarm_Night"]=true
}
function C.mark(e,p,now)
 if not e or not p or p.kind~="DA_SwarmTemplate_Night" then return end
 local q=e.drops or {}
 e.drops=q
 local n=#q
 if n>=96 then table.remove(q,1) end
 q[#q+1]={x=p.x,y=p.y,z=p.z,t=now}
end
function C.personal(e,p,rec,now)
 if not e or not p or not e.drops or not rec or rec.class~="/Game/Blueprints/BP_DynamicMeshActor.BP_DynamicMeshActor_C" then return false end
 local name,count=rec.items:match("^([^=;]+)=(%d+)$")
 if not private[name] or tonumber(count)<1 or tonumber(count)>4 then return false end
 for i=#e.drops,1,-1 do
  local v=e.drops[i]
  if now-v.t>2.0 or v.t>now then table.remove(e.drops,i)
  elseif close(v,p,260) then return true end
 end
 return false
end
return C

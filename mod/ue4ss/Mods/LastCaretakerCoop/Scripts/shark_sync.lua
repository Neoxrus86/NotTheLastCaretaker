-- Only the persistent shark retains the same identity across the two
-- loaded saves. Never select a nearby actor or a randomly spawned shark.
local Rot=require("rot")
local S={}
S.__index=S
local CLS="BP_NPC_Shark_C"
local function valid(o) return o and o:IsValid() end
local function addr(o) if valid(o) then return o:GetAddress() end end
local function owner(a,key,wid)
  if not key or not key:match("^%-?%d+:BP_NPC_Shark_C$") or not wid or not valid(a)
      or a:IsActorBeingDestroyed() or addr(a:GetWorld())~=wid
      or a:GetClass():GetFName():ToString()~=CLS then return false end
  local c=a.PersistentComponent
  if not valid(c) or addr(c:GetOwner())~=addr(a) then return false end
  local id=c.PersistentUniqueIdRuntime
  return type(id)=="number" and id~=0 and string.format("%d:",id)..CLS==key
end
S.owner=owner
local function root(a,key,wid,bone)
  if not owner(a,key,wid) or not a:IsAlive() then return end
  local r=a.RootComponent
  if valid(r) and addr(r:GetOwner())==addr(a) and r:IsSimulatingPhysics(bone) then return r end
end
local function bounded(x,limit) return type(x)=="number" and x>=-limit and x<=limit end
local function acceptable(v)
  return bounded(v.x,2000) and bounded(v.y,2000) and bounded(v.z,2000)
      and v.x^2+v.y^2+v.z^2<=2000^2 and bounded(v.p,360) and bounded(v.r,360)
end
function S.new(none,log)
  return setmetatable({active={},none=none,log=log,note=0,frames=0},S)
end
-- Use the swarm heartbeat to age samples. No dependency on wall clock
-- synchronization. Keep the original U format until a round trip succeeds.
function S:sample(a,key,world,clock,now,rot)
  if not clock or not clock.ready or not clock.start or not clock.seq
      or now<clock.ready or now-clock.ready>3.2 or now<clock.start or now-clock.start>2.9 then return end
  local bone=self.none()
  local r=root(a,key,addr(world),bone)
  if not r then return end
  local vel=r:GetPhysicsLinearVelocity(bone)
  local function round(n) return math.floor(n+.5) end
  local v={x=round(vel.X),y=round(vel.Y),z=round(vel.Z),p=round(Rot.p(rot)),r=round(Rot.r(rot)),
      seq=clock.seq,ms=round((now-clock.start)*1000)}
  if acceptable(v) then return v end
end
function S.decode(f)
  if #f~=14 or not f[2]:match("^%-?%d+:BP_NPC_Shark_C$") then return end
  for i=8,14 do
    if #f[i]>10 or not f[i]:match("^%-?%d+$") then return end
  end
  local v={x=tonumber(f[8]),y=tonumber(f[9]),z=tonumber(f[10]),p=tonumber(f[11]),r=tonumber(f[12]),
           seq=tonumber(f[13]),ms=tonumber(f[14])}
  if v.ms>=0 and v.ms<=2900 and v.seq>0 and v.seq<=2147483647 and acceptable(v) then return v end
end
local function age(v,c,now)
  if not c or not c.start or not c.ready or c.seq~=v.seq or not c.lead or now<c.ready or now-c.ready>3.2 then return end
  local dt=now-c.start-v.ms*.001+c.lead
  if dt>=-.04 and dt<=.24 then return math.min(.135,math.max(0,dt)) end
end
local function release(x)
  local a=x.a
  if addr(a)==x.id and owner(a,x.key,x.wid) and addr(a.RootComponent)==x.rid
      and a.EnableBasicSwimming==false then a.EnableBasicSwimming=true end
end
function S:stop(key)
  local x=self.active[key]
  if not x then return end
  self.active[key]=nil
  local ok=pcall(release,x)
  if not ok then self.log("shark6 could not restore swimming") end
end
function S:reset()
  for k in pairs(self.active) do self:stop(k) end
  self.frames,self.note=0,0
end
local function location(a)
  local p=a:K2_GetActorLocation()
  return {x=p.X,y=p.Y,z=p.Z}
end
local function distance(a,b)
  return (a.x-b.x)^2+(a.y-b.y)^2+(a.z-b.z)^2
end
local function clear(a,b,p)
  local x,y,z=b.x-a.x,b.y-a.y,b.z-a.z
  local u,v,w=p.x-a.x,p.y-a.y,p.z-a.z
  local f=math.max(0,math.min(1,(x*u+y*v+z*w)/math.max(1,x*x+y*y+z*z)))
  return (u-f*x)^2+(v-f*y)^2+(w-f*z)^2>1150^2
end
local function project(x,now)
  local t=math.min(.29,now-x.base)
  local v=x.v
  return {x=x.x+t*v.x,y=x.y+t*v.y,z=x.z+t*v.z}
end
local function paired(peer,now)
  local p=peer and peer.last
  if p and now>=p.t and now-p.t<1.35 then return p end
end
-- Outside contact range the guest follows host velocity instead of
-- adding its own forward thrust. Collision, buoyancy, the brain, health
-- and normal attack processing are left enabled.
local function advance(self,x,now,w,pawn,peer)
  local a,v=x.a,x.v
  local other=paired(peer,now)
  if now<x.at or now-x.at>.53 or not other or addr(w)~=x.wid or not valid(pawn)
      or addr(pawn:GetWorld())~=x.wid or not pawn:IsAlive() or addr(a)~=x.id then return false end
  local bone=self.none()
  local r=root(a,x.key,x.wid,bone)
  if not r or addr(r)~=x.rid or a.EnableBasicSwimming~=false then return false end
  local l,t=location(a),project(x,now)
  if not (clear(l,t,location(pawn)) and clear(l,t,other)) then return false end
  local dx,dy,dz=t.x-l.x,t.y-l.y,t.z-l.z
  local err=math.sqrt(dx*dx+dy*dy+dz*dz)
  if err>420 then
    if x.moved or not a:K2_TeleportTo({X=t.x,Y=t.y,Z=t.z},Rot.make(v.p,x.w,v.r)) then return false end
    dx,dy,dz=0,0,0
  elseif not x.moved then
    a:K2_SetActorRotation(Rot.make(v.p,x.w,v.r),true)
  end
  local k=math.min(9,320/math.max(1,err))
  r:SetPhysicsLinearVelocity({X=v.x+dx*k,Y=v.y+dy*k,Z=v.z+dz*k},false,bone)
  x.next,x.moved=now+.026,true
  self.frames=self.frames+1
  if now>=self.note then
    self.log(("shark6 host motion updates=%d delay=%.0fms"):format(self.frames,(x.at-x.base)*1000))
    self.note=now+15
  end
  return true
end
function S:frame(now,w,pawn,peer,online)
  for k,x in pairs(self.active) do
    if not online then self:stop(k)
    elseif now>=x.next or now<x.at then
      local good,driven=pcall(advance,self,x,now,w,pawn,peer)
      if not good or not driven then self:stop(k) end
    end
  end
end
function S:offer(a,key,v,x,y,z,yaw,world,pawn,peer,clock,now)
  local dt=age(v,clock,now)
  local wid=addr(world)
  local other=paired(peer,now)
  local prev=self.active[key]
  if not dt or not other or not wid then self:stop(key);return true end
  local r=root(a,key,wid,self.none())
  if not r then self:stop(key);return false end
  if prev and (prev.wid~=wid or prev.id~=addr(a) or prev.rid~=addr(r)) then
    self:stop(key)
    return true
  end
  if prev and (v.seq<prev.v.seq or (v.seq==prev.v.seq and v.ms<=prev.v.ms)) then return true end
  local p={a=a,key=key,id=addr(a),rid=addr(r),wid=wid,x=x,y=y,z=z,w=yaw,v=v,at=now,base=now-dt,next=now}
  local src,dst,here=location(a),project(p,now),location(pawn)
  local near=math.min(distance(dst,here),distance(dst,other))
  if near>36000^2 then self:stop(key);return true end
  if near<1300^2 or math.min(distance(src,here),distance(src,other))<1200^2 then
    self:stop(key)
    return false
  end
  if not clear(src,dst,here) or not clear(src,dst,other) then self:stop(key);return true end
  if not prev and a.EnableBasicSwimming~=true then return false end
  self.active[key]=p
  if not prev then a.EnableBasicSwimming=false end
  self:frame(now,world,pawn,peer,true)
  return true
end
return S

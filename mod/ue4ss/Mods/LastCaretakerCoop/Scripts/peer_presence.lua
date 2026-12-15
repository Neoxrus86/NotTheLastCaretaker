-- Only the host advertises a fresh, protected remote avatar to local AI.
-- The host offers idle brains a sight stimulus. A guest can also follow
-- a verified player target of the same NPC. Neither side assigns damage.
local P={}
P.__index=P
local function safe(f,...)
  local ok,x=pcall(f,...)
  if ok then return x end
end
local function valid(o) return o and o:IsValid() end
local function address(o) if valid(o) then return o:GetAddress() end end
local function name(o) return o:GetClass():GetFName():ToString() end
local function actor(o,wid)
  return valid(o) and not o:IsActorBeingDestroyed() and address(o:GetWorld())==wid
end
local function dummy(a,wid)
  return actor(a,wid) and name(a):match("^BP_FirstPersonCharacter") and not valid(a:GetController())
    and a:GetActorEnableCollision()==false and a.bCanBeDamaged==false
end
local function component(a,field)
  local c=a[field]
  if valid(c) and address(c:GetOwner())==address(a) then return c end
end
local function swarm(a) return component(a,"VoyageSwarmAttractor") end
local function senses(a) return component(a,"AIPerceptionStimuliSource") end
local function configure(a)
  local c=senses(a)
  if not c then return end
  local n=#c.RegisterAsSourceForSenses
  if n<0 or n>32 then return end
  local sight=StaticFindObject("/Script/AIModule.AISense_Sight")
  if valid(sight) then c:RegisterForSense(sight)
  elseif n==0 then return end
  c:RegisterWithPerceptionSystem()
  return valid(sight) and "sight" or "configured"
end
local function syncAttractor(p,a)
  local own,peer=swarm(p),swarm(a)
  if not own or not peer or address(own)==address(peer) then return end
  if own.Enabled~=true or type(peer.Enabled)~="boolean" then return end
  local m=own.Multiplier
  if type(m)~="number" or not (m>0 and m<=10) then return end
  if type(peer.Multiplier)=="number" and math.abs(peer.Multiplier-m)>.001 then peer.Multiplier=m end
  if not peer.Enabled then peer.Enabled=true end
  return peer.Enabled==true
end
local function withdraw(self)
  local x=self.tracked
  self.tracked=nil
  if not x or not safe(dummy,x.a,x.wid) then return end
  for _,o in pairs(x.offered) do
    safe(function()
      if actor(o.c,x.wid) and address(o.c.CurrentTarget)==x.id then
        o.c:SetCurrentTarget(nil)
      end
    end)
  end
  if x.visual then
    safe(function() local c=senses(x.a) if c then c:UnregisterFromPerceptionSystem() end end)
  end
  if x.attractor then
    safe(function() local c=swarm(x.a) if c then c.Enabled=false end end)
  end
  self.log("peer4 stale avatar withdrawn")
end
local expire
function P:reset()
  if expire then expire(self) end
  self.aim,self.noteAt={},0
  withdraw(self)
  self.last,self.timerBeat,self.next,self.report=nil,nil,0,0
  self.poseEpoch=(self.poseEpoch or 0)+2
end
function P.new(log,sync)
  local self=setmetatable({log=log,sync=sync},P)
  self:reset()
  return self
end
local function decimal(s)
  if not s or #s>18 or not s:match("^%-?%d+%.?%d*$") then return end
  local n=tonumber(s)
  if n and math.abs(n)<1e8 then return n end
end
function P:pose(now,raw)
  local previous=self.last
  -- Invalidate even if this P is malformed and a valid one follows it
  -- in the same network batch. Large steps are counted before smoothing.
  local prior=self.poseEpoch
  self.poseEpoch=prior+1
  self.last,self.timerBeat=nil,nil
  if type(raw)~="string" or #raw>500 or type(now)~="number" then return end
  local n,x,y,z,yaw,pitch,jump,crouch,speed,deck,dx,dy,dz=0
  for s in (raw..","):gmatch("([^,]*),") do
    n=n+1
    if n>13 then return end
    if n==9 then
      if not s:match("^[%w_]+$") then return end
      deck=s
    else
      local v=decimal(s)
      if not v or ((n==6 or n==7) and v~=0 and v~=1) then return end
      if n==1 then x=v elseif n==2 then y=v elseif n==3 then z=v elseif n==4 then yaw=v elseif n==5 then pitch=v
      elseif n==6 then jump=v elseif n==7 then crouch=v elseif n==8 then speed=v
      elseif n==10 then dx=v elseif n==11 then dy=v elseif n==12 then dz=v end
    end
  end
  if n==8 or n==13 then
    local last={x=x,y=y,z=z,t=now,yaw=yaw,pitch=pitch,speed=speed,jump=jump==1,crouch=crouch==1,deck=deck,dx=dx,dy=dy,dz=dz}
    if not deck and speed>=0 and speed<4 then
      local start=previous and previous.anchor
      if start and previous.t<=now and now-previous.t<1.25
          and (x-start.x)^2+(y-start.y)^2+(z-start.z)^2<48^2 then
        self.poseEpoch,last.anchor=prior,start
      else last.anchor={x=x,y=y,z=z} end
      last.poseEpoch=self.poseEpoch
    end
    -- Only an on-foot, continuously stationary guest qualifies. Compare
    -- against the start of the interval so slow drift cannot qualify.
    if n==8 and jump==0 and speed>=0 and speed<4 then
      local s=previous and previous.still
      if s and previous.t<=now and now-previous.t<1.5
          and (s.x-x)^2+(s.y-y)^2+(s.z-z)^2<15^2 then last.still=s
      else last.still={x=x,y=y,z=z,t=now} end
    end
    self.last=last
  end
end
-- The engine avatar may still be interpolating from a previous packet.
-- Keep that avatar for motion, but do not use it as new combat evidence.
local function aligned(self,now,x,y,z)
  local q=self.last
  if not q or now<q.t or q.speed<0 or now-q.t>((q.deck or q.jump or q.speed>=4) and .60 or 1.8) then return false end
  local limit=q.jump and 180 or math.min(165,95+.12*q.speed)
  local tx,ty,tz=q.x,q.y,q.z
  if q.deck then
    -- Use the same full deck transform as the display. Never substitute
    -- a different boat or let a local transform mask an old world pose.
    if (tx-x)^2+(ty-y)^2+(tz-z)^2>=320^2 then return false end
    local w=self.sync
    local boat=w and w.boatPose(q.deck)
    if not boat then return false end
    if w.avatarInWorld then
      tx,ty,tz=w.avatarInWorld(boat,q.dx,q.dy,q.dz,q.crouch)
    else
      tx,ty,tz=w.deck.toWorld(boat,q.dx,q.dy,q.dz,0)
    end
  end
  return (tx-x)^2+(ty-y)^2+(tz-z)^2<limit^2
end
function P:aligned(now,x,y,z)
  return safe(aligned,self,now,x,y,z)==true
end
local function alignedActor(self,now,a)
  local v=a:K2_GetActorLocation()
  return self:aligned(now,v.X,v.Y,v.Z)
end
local function nearby(a,p)
  local l=a:K2_GetActorLocation()
  return (l.X-p.x)^2+(l.Y-p.y)^2+(l.Z-p.z)^2<1000^2
end
local function observed(a)
  local c=swarm(a)
  if not c then return end
  return tostring(c.Enabled).."/"..tostring(c.Multiplier).."/"..tostring(#c.AttractedParticles)
end
local function distance(a,b)
  local q=a:K2_GetActorLocation()
  local x,y,z=q.X,q.Y,q.Z
  local p=b:K2_GetActorLocation()
  return math.sqrt((x-p.X)^2+(y-p.Y)^2+(z-p.Z)^2)
end
-- The local controller always owns damage and hit reactions. Share only a
-- player label from the host. A label cannot address any other game object.
function P:interest(l,now)
  local q=self.last
  if q and now>=q.t and now-q.t<1.25 then
    return math.sqrt((l.X-q.x)^2+(l.Y-q.y)^2+(l.Z-q.z)^2)
  end
  return 1e10
end
local function simple(a,wid)
  local t=StaticFindObject("/Script/Voyage.VoyageNPCSimpleAIController")
  if not actor(a,wid) or not valid(t) or not a:IsAlive() then return end
  local c=a:GetController()
  if actor(c,wid) and c:IsA(t) and address(c.Pawn)==address(a) then return c end
end
function P:target(a,p,other,w,now)
  local wid=address(w)
  if not wid or not actor(p,wid) then return end
  local c=simple(a,wid)
  local v=c and address(c.CurrentTarget)
  if not v then return end
  if v==address(p) and p:IsAlive()==true then return "H" end
  if v==address(other) and dummy(other,wid) and self.last and now-self.last.t<1.25 and alignedActor(self,now,other) then return "C" end
end
local function releaseAim(x)
  if not x or x.tag~="H" or not actor(x.c,x.wid) or address(x.c)~=x.cid
     or address(x.c.CurrentTarget)~=x.tid or not dummy(x.c.CurrentTarget,x.wid) then return end
  x.c:SetCurrentTarget(nil)
end
expire=function(self,now)
  for k,x in pairs(self.aim or {})do
    if now==nil or now<x.at or now-x.at>2.6 then
      safe(releaseAim,x)
      self.aim[k]=nil
    end
  end
end
function P:follow(a,p,other,w,now,tag)
  local wid=address(w)
  if not wid or (tag~="H" and tag~="C") or not actor(p,wid) or not dummy(other,wid)
     or address(p)==address(other) or name(other)~=name(p) or p:IsAlive()~=true
     or self:interest(other:K2_GetActorLocation(),now)>850 then return end
  local c=simple(a,wid)
  if not c then return end
  if tag=="H" and not alignedActor(self,now,other) then return end
  local target=tag=="H" and other or p
  local cid,tid=address(c),address(target)
  local prev=self.aim[cid]
  local current=address(c.CurrentTarget)
  if current==tid then
    if prev and prev.tid==tid then prev.at=now end
    return
  end
  -- Do not interrupt combat with another creature or override a friendly
  -- interaction. Check this world's hostility, range and visibility.
  if current and current~=address(p) and current~=address(other) then return end
  if valid(c.FriendlyTarget) or target:IsAlive()~=true then return end
  if prev and prev.tid==tid and now-prev.tryAt<.5 then return end
  local r=c.TargetGiveUpDistance
  if type(r)~="number" or not(r>0 and distance(a,target)<=math.min(r,8500)) then return end
  local cls=StaticFindObject("/Script/Voyage.VoyageAIComponent")
  if not valid(cls) then return end
  local brain=a:GetComponentByClass(cls)
  if not valid(brain) or address(brain:GetOwner())~=address(a) then return end
  local agg=brain:IsAggressiveTowards(target)
  if type(agg)~="number" or not (agg>0 and agg<1e8) or c:CheckAggroTargetValidity(target)~=true then return end
  if name(a)=="BP_NPC_Shark_C" and a:CanAggroTarget(target)~=true then return end
  if c:LineOfSightTo(target,{X=0,Y=0,Z=0},false)~=true or address(c.CurrentTarget)~=current then return end
  self.aim[cid]={c=c,cid=cid,wid=wid,tid=tid,tag=tag,at=now,tryAt=now}
  c:SetCurrentTarget(target)
  if address(c.CurrentTarget)==tid and now>=self.noteAt then
    self.noteAt=now+1
    self.log("peer5 guest accepted host target="..tag.." actor="..name(a))
  end
end
local function free(c)
  return not valid(c.CurrentTarget) and not valid(c.FriendlyTarget) and not valid(c:GetFocusActor())
end
local function scan(self,p,x,now)
  local base=StaticFindObject("/Script/Voyage.VoyageNPCSimpleAIController")
  local ai=StaticFindObject("/Script/Voyage.VoyageAIComponent")
  if not valid(base) or not valid(ai) then return end
  local n,host,peer,near,aggro,seen,matched,failed=0,0,0,0,0,0,0,0
  for id,o in pairs(x.offered) do
    if not safe(function() return actor(o.c,x.wid) and address(o.c.CurrentTarget)==x.id end) then
      x.offered[id]=nil
      x.cool[id]=now+8
    end
  end
  for id,t in pairs(x.cool) do if now>=t then x.cool[id]=nil end end
  local function consider(a)
    if not actor(a,x.wid) or a:GetFullName():find("Default__",1,true) then return end
    local c=a:GetController()
    if not actor(c,x.wid) or not c:IsA(base) then return end
    n=n+1
    local id=address(c)
    local target=address(c.CurrentTarget)
    if target==x.id then peer=peer+1 elseif target==address(p) then host=host+1 end
    if target or x.cool[id] or not free(c) or a:IsAlive()~=true then return end
    local radius=c.TargetGiveUpDistance
    if type(radius)~="number" or not (radius>0 and radius<1e8) then return end
    local d=distance(a,x.a)
    if not (d<=math.min(1200,radius) and d+200<distance(a,p)) then return end
    near=near+1
    local brain=a:GetComponentByClass(ai)
    if not valid(brain) or address(brain:GetOwner())~=address(a) then return end
    local enemy=brain:IsAggressiveTowards(x.a)
    if type(enemy)~="number" or not (enemy>0 and enemy<1e8) then return end
    if c:CheckAggroTargetValidity(x.a)~=true then return end
    if name(a)=="BP_NPC_Shark_C" and a:CanAggroTarget(x.a)~=true then return end
    aggro=aggro+1
    if c:LineOfSightTo(x.a,{X=0,Y=0,Z=0},false)~=true then return end
    seen=seen+1
    if not free(c) or address(a:GetController())~=id or not dummy(x.a,x.wid) then return end
    x.cool[id]=now+8
    c:SetCurrentTarget(x.a)
    if address(c.CurrentTarget)==x.id then
      x.offered[id]={c=c}
      matched=matched+1
    end
  end
  local inspected=0
  for _,a in pairs(FindAllOf("VoyageNPCBaseCharacter") or {}) do
    if inspected>=96 then break end
    inspected=inspected+1
    if not pcall(consider,a) then failed=failed+1 end
  end
  if now>=self.report or matched>0 then
    self.report=now+10
    self.log(("peer4 sight=%s attractor=enabled/multiplier/count self=%s clone=%s targets self=%d clone=%d sampled=%d closer=%d eligible=%d visible=%d selected=%d unsupported=%d"):format(
      x.visual or "-",safe(observed,p) or "-",safe(observed,x.a) or "-",host,peer,n,near,aggro,seen,matched,failed))
  end
end
-- Preserve an existing attraction during a short one-way stall. Do not
-- offer a new target, renew the pose or authorize a kill from stale data.
local function holding(x,l,now,w,p,a)
  if not x or not x.attractor or not l.still or l.t-l.still.t<1.6
      or now-l.t>5.2 or address(w)~=x.wid or not actor(p,x.wid) or not dummy(a,x.wid)
      or address(a)~=x.id or address(p)==x.id or name(a)~=name(p)
      or not a:IsAlive() or not p:IsAlive() then return false end
  local q=a:K2_GetActorLocation()
  local c=swarm(a)
  return (l.x-q.X)^2+(l.y-q.Y)^2+(l.z-q.Z)^2<80^2
      and c and c.Enabled==true and #c.AttractedParticles>0 and #c.AttractedParticles<=256
end
function P:tick(now,world,pawn,a,isHost,connected)
  local last=self.last
  expire(self,connected and not isHost and last and now or nil)
  if connected and isHost and last and now-last.t>1.8
      and safe(holding,self.tracked,last,now,world,pawn,a) then
    if not last.held then self.log("peer6 retaining stationary swarm target");last.held=true end
    return
  end
  if not connected or not last or now<last.t or now-last.t>1.8 then
    -- Withdraw all combat data at 1.8s. Only an already paused Night timer
    -- can use this timestamp. It carries no pose, target or stationary proof.
    local stamp=last and last.t or self.timerBeat and self.timerBeat.t
    if self.tracked or self.last then self:reset() end
    if connected and not isHost and stamp and now-stamp>1.8 and now-stamp<=5.2 then
      self.timerBeat=self.timerBeat or {t=stamp}
    else
      self.timerBeat=nil
    end
    return
  end
  -- A guest also needs the measured peer pose to validate close groups.
  -- Only the host registers a target with the perception system.
  if not isHost then
    if self.tracked then withdraw(self) end
    return
  end
  if now<self.next then return end
  self.next=now+.4
  local wid=safe(address,world)
  if not wid or not safe(actor,pawn,wid) or not safe(dummy,a,wid)
      or address(a)==address(pawn) or name(a)~=name(pawn) or not safe(nearby,a,last)
      or not safe(function() return a:IsAlive()==true and pawn:IsAlive()==true end) then
    withdraw(self)
    return
  end
  local x=self.tracked
  if not x or x.id~=address(a) or x.wid~=wid then
    withdraw(self)
    x={a=a,id=address(a),wid=wid,scan=now,offered={},cool={}}
    self.tracked=x
    x.visual=safe(configure,a)
    self.report=now
  end
  if safe(syncAttractor,pawn,a) then x.attractor=true end
  if now>=x.scan and safe(alignedActor,self,now,x.a) then
    x.scan=now+1.5
    safe(scan,self,pawn,x,now)
  end
end
return P

-- Only the host advertises a fresh, protected remote avatar to local AI.
-- Never replace an occupied target, force navigation or alter health/collision.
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
function P:reset()
  withdraw(self)
  self.last,self.next,self.report=nil,0,0
end
function P.new(log)
  local self=setmetatable({log=log},P)
  self:reset()
  return self
end
local function decimal(s)
  if not s or #s>18 or not s:match("^%-?%d+%.?%d*$") then return end
  local n=tonumber(s)
  if n and math.abs(n)<1e8 then return n end
end
function P:pose(now,raw)
  self.last=nil
  if type(raw)~="string" or #raw>500 or type(now)~="number" then return end
  local n,x,y,z=0
  for s in (raw..","):gmatch("([^,]*),") do
    n=n+1
    if n>13 then return end
    if n==9 then
      if not s:match("^[%w_]+$") then return end
    else
      local v=decimal(s)
      if not v or ((n==6 or n==7) and v~=0 and v~=1) then return end
      if n==1 then x=v elseif n==2 then y=v elseif n==3 then z=v end
    end
  end
  if n==8 or n==13 then self.last={x=x,y=y,z=z,t=now} end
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
function P:tick(now,world,pawn,a,isHost,connected)
  local last=self.last
  if not connected or not isHost or not last or now<last.t or now-last.t>1.8 then
    if self.tracked or self.last then self:reset() end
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
  if now>=x.scan then
    x.scan=now+1.5
    safe(scan,self,pawn,x,now)
  end
end
return P

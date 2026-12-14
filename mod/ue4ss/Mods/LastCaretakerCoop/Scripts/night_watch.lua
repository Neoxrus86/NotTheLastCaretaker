-- Two independently running spawning timers can leave two different swarms
-- in the same room. While both players share an area, only the host rolls
-- the next Night clutch. Keep the guest's own timers and resume them in place.
local N={}
N.__index=N
local function valid(o)return o and o:IsValid()end
local function id(o)if valid(o) then return o:GetAddress() end end
local function cls(o)return o:GetClass():GetFName():ToString()end
local function belongs(o,wid,kind)
  return valid(o) and cls(o)==kind and id(o:GetWorld())==wid
     and not o:GetFullName():find("Default__",1,true) and not o:IsActorBeingDestroyed()
end
local function near(a,b,range)
  return a and b and (a.x-b.x)^2+(a.y-b.y)^2+(a.z-b.z)^2<range^2
end
local function alive(self,x)
  return belongs(x.a,self.wid,x.kind) and id(x.a)==x.id and valid(self.k)
    and self.k:K2_IsTimerPaused(x.a,x.fn)
end
local function release(self,x)
  if alive(self,x) then
    self.k:K2_UnPauseTimer(x.a,x.fn)
    return not self.k:K2_IsTimerPaused(x.a,x.fn)
  end
  return true
end
function N.new(log)
  return setmetatable({log=log,next=0,owned={}},N)
end
function N:reset()
  local n,fail=0,0
  for _,x in pairs(self.owned)do
    local ok,done=pcall(release,self,x)
    if ok and done then n=n+1 else fail=fail+1 end
  end
  if n+fail>0 then self.log("enemy5 independent Night timers restored="..n.." unverified="..fail) end
  self.owned,self.k,self.wid,self.next,self.active={},nil,nil,0,nil
end
local function take(self,a,kind,fn)
  local k=self.k
  if not belongs(a,self.wid,kind) then return end
  local addr=id(a)
  if self.owned[addr] then return true end
  if not k:K2_TimerExists(a,fn) or k:K2_IsTimerPaused(a,fn) or not k:K2_IsTimerActive(a,fn) then return end
  local t=k:K2_GetTimerRemainingTime(a,fn)
  if type(t)~="number" or not(t>=0 and t<=600) then return end
  local x={a=a,kind=kind,id=addr,fn=fn}
  self.owned[addr]=x
  k:K2_PauseTimer(a,fn)
  if not alive(self,x) then self.owned[addr]=nil;return end
  return true
end
local SPAWNER,EGG="BP_Night_Swarm_Spawner_C","BP_Night_Water_Eggsack_C"
local function update(self,w)
  local wid=id(w)
  if not wid then return end
  if self.wid and self.wid~=wid then self:reset() end
  self.wid=wid
  if not valid(self.k) then self.k=StaticFindObject("/Script/Engine.Default__KismetSystemLibrary") end
  if not valid(self.k) then return end
  for id,x in pairs(self.owned)do if not alive(self,x) then self.owned[id]=nil end end
  local actor
  for _,a in pairs(FindAllOf(SPAWNER) or {})do
    if belongs(a,wid,SPAWNER) then
      if actor then return end
      actor=a
    end
  end
  if not actor or not take(self,actor,SPAWNER,"SpawnEvent") then return end
  local n=0
  for _,o in pairs(FindAllOf(EGG) or {})do
    if n>=80 then break end
    if belongs(o,wid,EGG) and valid(o.SwarmTemplate) and o.SwarmTemplate:GetFName():ToString()=="DA_SwarmTemplate_Night"
       and take(self,o,EGG,"HatchEvent") then n=n+1 end
  end
  if not self.active then self.log("enemy5 local Night generation paused, pending clutches="..n) end
  self.active=true
  return true
end
function N:tick(e,now,w,online)
  local s=e and e.stats
  if not online or not e or e.host or e.spawnFault or not e.atB or now-e.atB>3.4 or now<e.atB
      or not e.readyAt or now-e.readyAt>.65 or not s or s.groups~=1 or s.unknown~=0
      or not near(e.origin,e.mate,self.active and 3950 or 3200) then
    if self.active or next(self.owned) then self:reset() end
    return
  end
  if now<self.next then return end
  self.next=now+1
  local ok,on=pcall(update,self,w)
  if not ok or not on then self:reset();self.next=now+4 end
end
return N

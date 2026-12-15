-- Require agreement between local time loss and the measured water lag.
local G={}
G.__index=G
local function number(x) return type(x)=="number" and x>=0 and x<=1e7 end
local function probes(self,reason)
 self.q,self.near,self.reason={},0,reason
end
local function clear(self,reason)
 self.at,self.level,self.loss,self.accepted,self.held,self.pace=nil,nil,nil,nil,nil,{}
 self.confirmedAt,self.deniedAt=nil,nil
 self.epoch=(self.epoch or 0)+1
 probes(self,reason)
end
function G.new(gap,carry)
 assert(gap>=.25 and gap<=.60)
 local self=setmetatable({maxGap=gap,carry=carry,},G)
 clear(self,"new")
 return self
end
-- An explicit remote refusal cannot carry authorization across the gap.
-- Keep just measured local debt while the same client clock advances.
-- Reproof has a hard deadline including the host's post-save cooldown.
function G:withhold(now)
 if self.held or self.at~=now or not self.loss or self.loss<.70 or self.loss>8.4 then return false end
 self.deniedAt=self.deniedAt or now
 self.accepted,self.confirmedAt,self.pace=nil,nil,{}
 probes(self,"denied")
 return true
end
-- identity must come from local objects, not an incoming packet.
function G:sample(now,level,role,transfer,world,pawn,state)
 if role~="C" or type(transfer)~="string" or transfer==""
    or type(world)~="number" or not (world>0 and world<math.huge)
    or type(pawn)~="number" or not (pawn>0 and pawn<math.huge)
    or not number(now) or not number(level) then
  clear(self,"identity");return
 end
 if self.deniedAt and (now<self.deniedAt or now-self.deniedAt>22) then clear(self,"expired") end
 if transfer~=self.key or world~=self.w or pawn~=self.p then
  clear(self,"identity")
  self.key,self.w,self.p=transfer,world,pawn
 end
 if state=="offline" and self.carry and self.accepted and self.accepted>.7 then
  if not self.at or now<=self.at or now-self.at>self.maxGap or level<=self.level
     or level-self.level>now-self.at+.12 or self.held and now-self.held>5.2
     or not self.held and (not self.confirmedAt or now-self.confirmedAt>5.2) then
   clear(self,"expired");return
  end
  self.held=self.held or now
  self.at,self.level,self.loss,self.pace=now,level,self.accepted,{}
  probes(self,"offline")
  return
 end
 if state~="playing" then clear(self,"forbidden");return end
 if self.held then
  if now<self.held or now-self.held>5.2 or now<=self.at or now-self.at>self.maxGap
     or level<=self.level or level-self.level>now-self.at+.12 then clear(self,"expired");return end
  self.held,self.at,self.level=nil,nil,nil
 end
 if self.at then
  local dt,dw=now-self.at,level-self.level
  if dt==0 and dw==0 then return end
  if dt<=0 or dt>self.maxGap or dw<=0 or dw>dt+.12 then
   clear(self,"discontinuity")
  else
   if self.loss then self.loss=self.loss+dt-dw end
   if dt>.25 or math.abs(dt-dw)>.065 then
    if self.deniedAt then clear(self,"stalled") end
    self.pace={}
    probes(self,"stalled")
   end
  end
 end
 self.at,self.level=now,level
 local p=self.pace
 p[#p+1]={t=now,level=level}
 while #p>1 and now-p[2].t>=1 do table.remove(p,1) end
end
local function slope(q)
 local x,y,xx,xy=0,0,0,0
 for _,s in ipairs(q) do
  local t,w=s.t-q[1].t,s.raw-q[1].raw
  x,y,xx,xy=x+t,y+w,xx+t*t,xy+t*w
 end
 local den=5*xx-x*x
 if den<=0 then return false end
 local m=(5*xy-x*y)/den
 return math.abs(m-1)<=.035
end
function G:probe(now,level,seq,host,rtt,rest,healthy)
 local begin=self.pace[1]
 if self.held or not self.at or not number(now) or not number(level)
     or not number(host) or not number(rtt) or not number(rest) or not number(seq) or seq<1 or seq%1~=0
     or rtt<.002 or rtt>.45 or rest>.12 or now<self.at or now-self.at>.25
     or not begin or now-begin.t<1 or math.abs(now-begin.t-(level-begin.level))>.09 then
  probes(self,"untrusted");return
 end
 local err=host+rtt*.5+rest-level
 local x={at=now,t=now-rtt*.5-rest,seq=seq,raw=host,err=err,own=level,healthy=healthy==true,rtt=rtt}
 local a=self.q[#self.q]
 if a and (seq~=a.seq+1 or now-a.at<.2 or now-a.at>2.5 or host<=a.raw or level<=a.own
     or x.t<=a.t or math.abs(host-a.raw-(x.t-a.t))>.14 or math.abs(level-a.own-(now-a.at))>.12) then
  probes(self,"sequence")
 end
 local q=self.q
 q[#q+1]=x
 if #q>5 then table.remove(q,1) end
 if rtt<=.30 and math.abs(err)<=.10 then
  self.near=self.near+1
  if self.near>=3 then self.loss,self.accepted,self.deniedAt=0,nil,nil end
 else self.near=0 end
 if #q<5 or not self.loss then self.reason="baseline";return end
 local e={}
 for i,v in ipairs(q) do
  -- Baseline observations have no health marker. They may reset the
  -- signed loss, but cannot count toward the five explicit approvals.
  if not v.healthy or v.rtt>.25 then self.reason="host";return end
  e[i]=v.err
 end
 table.sort(e)
 if e[3]<=.85 or e[5]>8 or e[1]<=.80 or e[5]-e[1]>.12 or math.abs(e[3]-err)>.075 or
   not slope(q) or host-level<.60 or rtt>.25 then self.reason="uncertain";return end
 -- Compare against the entire signed local deficit. Loss of time on a
 -- healthy host or an exaggerated remote claim cannot create credit.
 if self.loss<.70 or math.abs(self.loss-e[3])>math.min(.36,.12+.045*e[3]) then
  self.reason="mismatch";return
 end
 self.accepted,self.confirmedAt,self.deniedAt=math.min(self.loss,e[1]),now,nil
 return .045
end
-- Only collect local evidence here. WaveClock verifies and applies each step.
local function valid(a)return a and a:IsValid()end
local function id(a)if valid(a)then return a:GetAddress()end end
local function clearNative(self)
 self.stats,self.game,self.save,self.modeId,self.saveId,self.ctl=nil,nil,nil,nil,nil,nil
end
local function status(self,w,p,net,role,offline)
 if not net or net.blocked or net.loading or not net.worldId or net.role~=role
    or not (offline and net.state=="PAUSED" and net.connected==false
        or not offline and net.state=="READY" and net.connected==true) then return end
 local wid,pid=id(w),id(p)
 if not wid or wid==0 or not pid or pid==0 or id(p:GetWorld())~=wid then return end
 if not valid(self.stats) then self.stats=StaticFindObject("/Script/Engine.Default__GameplayStatics") end
 local st=self.stats
 if not valid(st) or st:IsGamePaused(w)~=false then return end
 local d=st:GetGlobalTimeDilation(w)
 if not number(d) or math.abs(d-1)>.001 then return end
 if not valid(self.game) then self.game=FindFirstOf("VoyageGameInstance") end
 if not valid(self.save) then self.save=FindFirstOf("VoyageGameStateSubsystem") end
 local mode,save=self.game,self.save
 if not valid(mode) or mode:GetCurrentState():ToString()~="Playing" or not valid(save)
    or save:HasPendingSaveGame()~=false then return end
 local age=save:GetTimeSinceLastSave()
 if not number(age) or age<10 or p:IsActorBeingDestroyed()~=false or p:IsAlive()~=true then return end
 local c=p:GetController()
 if not valid(c) or c:IsLocalController()~=true or id(c.Pawn)~=pid then return end
 local m,z,ctl=id(mode),id(save),id(c)
 if not m or not z or not ctl or self.modeId and
     (self.modeId~=m or self.saveId~=z or self.ctl~=ctl) then return end
 self.modeId,self.saveId,self.ctl=m,z,ctl
 return wid,pid
end
function G:read(now,w,p,net,lib,offline,force)
 if not force and self.at and now>=self.at and now-self.at<.080 then return true end
 local wid,pid=status(self,w,p,net,"C",offline)
 if not wid or not valid(lib) then return false end
 local level=lib:GetWorldTimeSeconds(w)
 if not number(level) then return false end
 self:sample(now,level,"C",net.worldId,wid,pid,offline and "offline" or "playing")
 return self.at==now
end
function G:transition(x,now,w,p,net)
 if not self.accepted or self.accepted<.7 or not net or net.role~="C"
    or self.key~=net.worldId or self.w~=id(w) or self.p~=id(p) then return false end
 if net.state=="PAUSED" then
  if not (x.verified==self.w and x.locked and not x.skip) then return false end
  self.handoff=x.lib
  return self:read(now,w,p,net,self.handoff,true,true) and self.held~=nil
 end
 if not self.held or not self:read(now,w,p,net,self.handoff,false,true) then return false end
 self.handoff=nil
 return self.accepted~=nil
end
function G:evaluate(now,level,reply)
 if self.at~=now or not number(level) or math.abs(level-self.level)>.060 then
  clear(self,"water")
  return
 end
 if self.loss and self.loss>=.70 and reply.health~=true then
  probes(self,"host")
  return
 end
 return self:probe(now,level,reply.seq,reply.value,reply.rtt,now-reply.t,reply.health)
end
function G:current(now,w,p,net,level,measured,extended)
 local wid,pid=status(self,w,p,net,"C",false)
 return wid and self.key==net.worldId and self.w==wid and self.p==pid
    and self.at==now and not self.held
    and (not extended or self.confirmedAt==now and self.accepted and self.accepted>=.7)
    and math.abs(level-measured)<=.060 and math.abs(level-self.level)<=.060
end
function G:request(now)
 return self.at and not self.held and now>=self.at and now-self.at<=.20
    and self.loss and self.loss>=.70 and self.loss<=8.4
end
-- Verify ordinary state on every reply. The separate waterV also
-- requires a request and five recent, healthy host samples.
function G:host(now,w,p,net,lib,water,q)
 local a=self.hostWindow or {}
 local last=a[#a]
 if last and (now<=last.t or now-last.t>2.5 or q.seq~=last.seq+1
   or water<=last.v or math.abs(now-last.t-(water-last.v))>.075) then a={} end
 a[#a+1]={t=now,v=water,seq=q.seq}
 if #a>5 then table.remove(a,1) end
 self.hostWindow=a
 local wid,pid=status(self,w,p,net,"H",false)
 if not wid or not valid(lib) then self.hostWindow={};clearNative(self);return false end
 if self.key and (self.key~=net.worldId or wid~=self.w or pid~=self.p) then self.hostWindow={};return false end
 self.key,self.w,self.p=net.worldId,wid,pid
 local t=lib:GetWorldTimeSeconds(w)
 if not number(t) or math.abs(t-water)>.060 then return false end
 q.approved=true
 return q.check and #a==5 and now-a[1].t>=1.1 and math.abs(now-a[1].t-(water-a[1].v))<=.090
end
return G

-- Require agreement between local time loss and the measured water lag.
local G={}
G.__index=G
local function number(x) return type(x)=="number" and x>=0 and x<=1e7 end
local function probes(self,reason)
 self.q,self.near,self.reason={},0,reason
end
local function clear(self,reason)
 self.at,self.level,self.loss,self.accepted,self.held,self.pace=nil,nil,nil,nil,nil,{}
 self.confirmedAt,self.deniedAt,self.wide=nil,nil,nil
 self.epoch=(self.epoch or 0)+1
 probes(self,reason)
end
function G.new(gap,carry)
 assert(gap>=.25 and gap<=.60)
 local self=setmetatable({maxGap=gap,carry=carry,},G)
 clear(self,"new")
 return self
end
-- A slow but stable link can lose the usual three near samples during
-- start-up. Begin at a locally verified alignment, with zero credit.
-- Subsequent writes automatically reduce the signed local deficit.
function G:anchor(now,level)
 if self.at~=now or not number(level) then return end
 clear(self,"aligned")
 self.at,self.level=now,level
 self.pace={{t=now,level=level}}
 self.wide={t=now,level=level}
end
local function wideLoss(self)
 local s=self.wide
 if s and self.at then return self.at-s.t-(self.level-s.level) end
end
-- An explicit remote refusal cannot carry authorization across the gap.
-- Keep just measured local debt while the same client clock advances.
-- Reproof has a hard deadline including the host's post-save cooldown.
function G:withhold(now)
 if self.held or self.at~=now then return false end
 local deficit=wideLoss(self)
 if self.wide then self.wide.pass,self.wide.offered=nil,nil end
 if not (deficit and deficit>=.14 and deficit<=8.4)
    and not (self.loss and self.loss>=.70 and self.loss<=8.4) then return false end
 if self.loss and (self.loss<.70 or self.loss>8.4) then self.loss=nil end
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
 if state~="playing" then self.wide=nil end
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
-- Every slow-link step needs a new five-sample series. Even if an entire
-- RTT were on one path, the raw host clock must already lead the guest.
local function verifyWide(self,q,now)
 local s=self.wide
 local latest=q[5]
 if not latest or latest.rtt<=.25 then return end
 -- Refresh the zero reference only from a complete near series.
 -- On long sessions this avoids counting machine-clock drift as a stall.
 if not s or now-s.t>=30 then
  local near=true
  for _,v in ipairs(q)do if v.rtt<=.25 or math.abs(v.err)>.075 then near=false end end
  if near and slope(q) then self.wide={t=now,level=self.level};return end
  if not s then return end
 end
 local loss=wideLoss(self)
 if not loss or loss<.14 or loss>8.4 or not s.active then return end
 local e,raw={},{}
 for i,v in ipairs(q)do
  if not v.wide or v.rtt<=.25 or v.rtt>.45 then return end
  e[i],raw[i]=v.err,v.raw-v.own
 end
 table.sort(e)
 table.sort(raw)
 if e[1]<=.08 or e[5]>8 or e[5]-e[1]>.12 or math.abs(e[3]-latest.err)>.075
     or not slope(q) or math.abs(loss-e[3])>math.min(.18,.10+.04*e[3]) then return end
 if raw[3]<.035 then s.active=false;return end
 local amount=math.min(.045,loss-.065,e[1]-.035,latest.raw-latest.own-.012)
 if amount<.012 then return end
 s.pass,self.deniedAt=now,nil
 return amount
end
function G:probe(now,level,seq,host,rtt,rest,healthy,wide)
 local begin=self.pace[1]
 if self.held or not self.at or not number(now) or not number(level)
     or not number(host) or not number(rtt) or not number(rest) or not number(seq) or seq<1 or seq%1~=0
     or rtt<.002 or rtt>.45 or rest>.12 or now<self.at or now-self.at>.25
     or not begin or now-begin.t<1 or math.abs(now-begin.t-(level-begin.level))>.09 then
  probes(self,"untrusted");return
 end
 local err=host+rtt*.5+rest-level
 local x={at=now,t=now-rtt*.5-rest,seq=seq,raw=host,err=err,own=level,healthy=healthy==true,wide=wide==true,rtt=rtt}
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
 -- Equal progress after a shared stall cannot leave future credit.
 -- This cancellation also applies on a fast or mixed path. Creating a
 -- slow-path reference still requires the full slow near series above.
 if #q==5 and self.wide and math.abs(wideLoss(self))>=.14 then
  local close=true
  for _,v in ipairs(q)do if math.abs(v.err)>.075 then close=false end end
  if close and slope(q) then
   self.wide,self.accepted,self.confirmedAt=nil,nil,nil
   -- Preserve a continuous fast-path reference only if one existed.
   if self.loss and math.abs(self.loss)>=.14 then self.loss=0 end
  end
 end
 if rtt>.25 then
  local s=self.wide
  if s then
   local loss=wideLoss(self)
   if loss and loss>=.14 and err>=.11 and err<=8 and math.abs(loss-err)<=.22
       and host>level+.012 then s.offered=now end
  end
  local step=verifyWide(self,q,now)
  if step then self.reason="wide";return step end
 end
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
local function refused(self,code) self.diagWhy=code end
local function status(self,w,p,net,role,offline)
 self.diagWhy=nil
 if not net or net.blocked or net.loading or not net.worldId or net.role~=role
    or not (offline and net.state=="PAUSED" and net.connected==false
        or not offline and net.state=="READY" and net.connected==true) then return refused(self,1) end
 local wid,pid=id(w),id(p)
 if not wid or wid==0 or not pid or pid==0 or id(p:GetWorld())~=wid then return end
 if not valid(self.stats) then self.stats=StaticFindObject("/Script/Engine.Default__GameplayStatics") end
 local st=self.stats
 if not valid(st) then return end
 local paused=st:IsGamePaused(w)
 if paused~=false then return refused(self,paused==true and 3 or 2) end
 local d=st:GetGlobalTimeDilation(w)
 if not number(d) or math.abs(d-1)>.001 then return refused(self,4) end
 if not valid(self.game) then self.game=FindFirstOf("VoyageGameInstance") end
 if not valid(self.save) then self.save=FindFirstOf("VoyageGameStateSubsystem") end
 local mode,save=self.game,self.save
 if not valid(mode) or mode:GetCurrentState():ToString()~="Playing" or not valid(save) then return refused(self,4) end
 local pending=save:HasPendingSaveGame()
 if pending~=false then return refused(self,pending==true and 5 or 2) end
 local age=save:GetTimeSinceLastSave()
 if not number(age) or age<10 then return refused(self,number(age) and 6 or 2) end
 if p:IsActorBeingDestroyed()~=false or p:IsAlive()~=true then return refused(self,7) end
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
 if self.loss and self.loss>=.70 and reply.health~=true and not reply.wide
    and not (self.wide and reply.rtt>.25) then
  probes(self,"host")
  return
 end
 return self:probe(now,level,reply.seq,reply.value,reply.rtt,now-reply.t,reply.health,reply.wide)
end
function G:current(now,w,p,net,level,measured,extended,wide)
 local wid,pid=status(self,w,p,net,"C",false)
 return wid and self.key==net.worldId and self.w==wid and self.p==pid
    and self.at==now and not self.held
    and (not wide or self.wide and self.wide.pass==now and self.at==now and not self.deniedAt)
    and (not extended or self.confirmedAt==now and self.accepted and self.accepted>=.7)
    and math.abs(level-measured)<=.060 and math.abs(level-self.level)<=.060
end
function G:request(now,slow)
 local s=self.wide
 if slow and self.at and not self.held and now>=self.at and now-self.at<=.20 and s then
  local loss=wideLoss(self)
  if loss>=.30 then s.active=true elseif loss<.14 then s.active=false end
  if s.active and loss<=8.4 and s.offered and now>=s.offered and now-s.offered<=2.5 then return "wide" end
 end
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
 if not number(t) or math.abs(t-water)>.060 then self.diagWhy=8;return false end
 self.diagLevel=t
 q.approved=true
 return q.check and #a==5 and now-a[1].t>=1.1 and math.abs(now-a[1].t-(water-a[1].v))<=.090
end
return G

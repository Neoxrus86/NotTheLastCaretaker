-- Water runs on level seconds, independently of the persistent day/night clock.
-- An RTT probe uses only a session serial and simulation seconds. Never set
-- elapsed time backwards. One initial alignment in a newly loaded guest
-- level. In the same loaded world a handful of missed frames can be
-- corrected in steps <= 45ms, at most .36s in any rolling minute. The
-- simulation must be advancing steadily on both sides. No OS clock changes.
-- Bound the first adjustment even for a very late join. Larger corrections
-- would also jump unrelated level-time cooldowns.
local Recovery=require("water_debt")
local Observer=require("water_diag")
local D=require("coop_diag")
local MAX_FORWARD=300
local function proved(fn,...)
 local ok,result=pcall(fn,...)
 return ok and result
end
local T={}
T.__index=T
local function valid(x)return x and x:IsValid()end
local function addr(x)if valid(x)then return x:GetAddress()end end
local function time(t)return type(t)=="number" and t>=0 and t<=1e7 end
local function sequence(x)
 if type(x)=="string" and #x<=9 and x:match("^[1-9]%d*$") then return tonumber(x) end
end
local function decimal(v)
 if type(v)~="string" or #v>18 or not v:match("^%d+%.?%d*$") then return end
 local x=tonumber(v)
 if time(x) then return x end
end
local function fmt(t)return string.format("%.5f",t)end
local function system(w)
 local m
 for _,a in pairs(FindAllOf("WaterSubsystem") or {})do
  if valid(a) and addr(a:GetWorld())==addr(w) and not a:GetFullName():find("Default__",1,true) then
   if m then return end
   m=a
  end
 end
 return m
end
function T.new(log,meter)
 local x=setmetatable({log=log,serial=0,meter=meter,diag=Observer.new()},T)
 x:reset()
 return x
end
function T:offline(now,w,p,net)
 local d=self.debt
 if d and (not d.held or not proved(d.read,d,now,w,p,net,d.handoff,true,false)) then self.debt=nil end
end
function T:reset(net,w,p,now)
 self.diag:cut(1,now)
 local d=self.debt
 if not (d and net and proved(d.transition,d,self,now,w,p,net)) then self.debt=nil end
 self.slowSeq=nil
 self.lateSeq,self.lateAt=nil,nil
 self.vNext=0
 if self.meter then self.meter:reset() end
 self.start,self.role,self.wid,self.water,self.lib=nil,nil,nil,nil,nil
 self.skip,self.lastAck,self.locked,self.reportAt=nil,nil,nil,0
 -- A transport reconnect is not a new map. Keep the write budget and the
 -- address of the verified alignment, but never the old network timings.
 self.trims,self.throttle=self.trims or {},self.throttle or 0
 self.latency,self.estimate,self.replySeq,self.replyAt={},nil,nil,nil
 self.asked,self.reply,self.probe,self.last,self.measure=nil,nil,nil,nil,nil
 self.history,self.latest,self.ack,self.next,self.output,self.find,self.logAt={},0,0,0,0,0,0
end
-- Median round trip including scheduling latency, divided by two. A stable
-- estimate needs three nearby samples, and expires without renewed evidence.
-- No assumption of synchronized OS clocks. Directional asymmetry is unknown.
local function sample(self,now,rtt)
 if type(now)~="number" or not (rtt>=.002 and rtt<=.45) then return end
 local a=self.latency
 if #a>0 and (now<a[#a].at or now-a[#a].at>3) then
  a={};self.latency,self.estimate=a,nil
 end
 while #a>=5 or a[1] and now-a[1].at>5.5 do table.remove(a,1) end
 a[#a+1]={at=now,rtt=rtt}
 if #a<3 then return end
 local sorted={}
 for i,x in ipairs(a) do sorted[i]=x.rtt end
 table.sort(sorted)
 local med=sorted[(#a+1)//2]
 if #a%2==0 then med=(med+sorted[#a//2+1])*.5 end
 local count,oldest,last=0,nil,nil
 for _,x in ipairs(a) do
  if math.abs(x.rtt-med)<=math.max(.065,.35*med) then
   count,oldest,last=count+1,oldest or x.at,x.at
  end
 end
 if count>=3 and last-oldest>=.35 and last==now then
  self.estimate={at=now,value=med*.5}
 end
end
function T:lead(now)
 local e=self.estimate
 if e and type(now)=="number" and now>=e.at and now-e.at<=3 then return e.value end
 return nil
end
function T:receive(f,role,now)
 local op=f[1]
 if op=="waterP" or op=="waterV" then
  local seq=sequence(f[2])
  if #f~=2 or not seq or role~=self.role then return true end
  if op=="waterP" and role=="H" and self.asked and self.asked.seq==seq
     and now>=self.asked.t and now-self.asked.t<.15 and now>=self.vNext then
   self.asked.check=true
  elseif op=="waterV" and role=="C" and self.probe and self.probe.ask and self.probe.seq==seq
     and now>=self.probe.t then
   if now-self.probe.t<=.25 then self.probe.health=true end
   if self.probe.wideAsk and now-self.probe.t<=.45 then self.probe.wide=true end
  end
  return true
 end
 if op=="hull7" then
  local seq=sequence(f[2])
  if self.meter and role=="H" and self.role=="H" and seq and seq==self.lastAck and seq==self.replySeq then
   self.meter:receive(now,seq,f)
  end
  return true
 end
 if op~="waterQ" and op~="waterR" and op~="waterA" then return false end
 local seq=sequence(f[2])
 if not seq or self.role and role~=self.role then return true end
 if op=="waterQ" and role=="H" and #f==2 and seq>self.latest and now>=self.ack then
  self.asked,self.latest,self.ack={seq=seq,t=now},seq,now+.15
 elseif op=="waterR" and role=="C" and (#f==3 or #f==4) and self.probe and seq==self.probe.seq then
  local remote,latency=decimal(f[3]),now-self.probe.t
  if remote and latency>=0 and latency<.65 then
   sample(self,now,latency)
   self.reply={seq=seq,value=remote,t=now,rtt=latency,health=self.probe.health,wide=self.probe.wide,approved=f[4]=="1",denied=f[4]=="0"}
   self.probe=nil
  end
 elseif op=="waterR" and role=="C" and seq==self.lateSeq and (#f==3 or #f==4)
     and decimal(f[3]) then
  -- Diagnostic only. Never reuse this stale reply as a timing sample.
  local rtt=now-self.lateAt
  self.lateSeq,self.lateAt=nil,nil
  if f[4]=="1" and rtt>=.002 and rtt<.65 then
   D.sample("water","q_late_ms",math.floor(rtt*1000+.5))
  end
 elseif op=="waterA" and role=="H" and #f==5 and seq<=self.latest and seq>(self.lastAck or 0) then
  local v,r,rtt=decimal(f[3]),decimal(f[4]),decimal(f[5])
  if v and r and rtt and rtt<.65 then
   self.lastAck=seq
   if seq==self.replySeq and now>=self.replyAt and now-self.replyAt<.65 then
    sample(self,now,rtt)
    self.diag:phase(v-r,rtt)
   end
   if now>=self.logAt then
    self.logAt=now+10
    self.log(("water5 guest seq=%d level=%.3f hostEstimate=%.3f difference=%.3fs rtt=%.3fs"):format(seq,v,r,v-r,rtt))
   end
  end
 end
 return true
end
local function discard(self)
 self.debt,self.history,self.last=nil,{},nil
end
local function accept(self,x,now,w,p,seconds,send,net,why)
 local host=x.value+x.rtt*.5+(now-x.t)
 local err=host-seconds
 local diag=self.diag
 diag:phase(-err,x.rtt)
 local read=self.debt
 if self.guarded and not self.skip and read and read.at==now and not read.held then
  diag:pair(now,read.level,seconds,x.seq)
 else diag:cut(why or 2,now) end
 local prev=self.last
 -- A single fast reply can inherit the bias of up to four slower ones.
 -- Keep useful samples on links fluctuating around 250 ms, but do not
 -- let that mixed estimate advance beyond the current raw host reading.
 if self.guarded and self.locked and x.rtt>.25 then self.slowSeq=x.seq end
 self.last={value=x.value,own=seconds,at=now,seq=x.seq}
 -- Acknowledge every measured probe so the host can also maintain a fresh
 -- estimate. Diagnostic output remains rate-limited as before.
 send(table.concat({"h","waterA",x.seq,fmt(seconds),fmt(host),fmt(x.rtt)},"\t"))
 if self.meter then pcall(self.meter.finish,self.meter,now,w,self.lib,seconds,x.seq,x.rtt,send) end
 if now>=self.output then
  self.output=now+8
  self.log(("water5 guest level=%.3f hostEstimate=%.3f difference=%.3fs rtt=%.3fs"):format(seconds,host,-err,x.rtt))
 end
 if seconds<3 or self.skip then
  if self.skip and math.abs(err)>=.075 then diag:reject(now,20,-err,x.rtt) end
  return
 end
 -- Keep ACK/RTT flowing, but never collect an alignment or trim window
 -- while the game, link or save subsystem is unavailable.
 local d=self.debt
 if self.guarded and (not d or d.at~=now) then diag:reject(now,why or 2,-err,x.rtt);discard(self);return end
 if self.guarded and not x.approved then
  diag:reject(now,x.denied and 9 or 10,-err,x.rtt)
  if x.denied and self.locked and self.verified==self.wid and proved(d.withhold,d,now) then
   self.history,self.last={},nil
  else
   discard(self)
  end
  return
 end
 local extra=d and self.locked and self.verified==self.wid and proved(d.evaluate,d,now,seconds,x)
 local extended,wide=false,false
 if not self.locked and (self.adjusted==self.wid or now-(self.initialAt or self.start)>35 or seconds>95) then
  if math.abs(err)>=.075 then diag:reject(now,11,-err,x.rtt) end
  return
 end
 if not prev or x.seq~=prev.seq+1 or x.value<=prev.value or seconds<=prev.own or now-prev.at>2.5 or now-prev.at<.2
     or math.abs(x.value-prev.value-(now-prev.at))>.18 or math.abs(seconds-prev.own-(now-prev.at))>.18 then
  self.history={}
  if prev and math.abs(err)>=.075 then diag:reject(now,12,-err,x.rtt) end
  return
 end
 local t=self.history
 if #t>=5 then table.remove(t,1) end
 t[#t+1]=err
 if #t<5 then return end
 local sorted={table.unpack(t)}
 table.sort(sorted)
 local shift=sorted[3]
 if sorted[5]-sorted[1]>.12 or math.abs(shift-err)>.075 then
  if math.abs(err)>=.075 then diag:reject(now,12,-err,x.rtt) end
  return
 end
 if self.locked then
  if shift<=-.075 and err<0 then diag:reject(now,19,-err,x.rtt) end
  -- A slow host frame can erase the deficit seen in the previous probes.
  -- The newest measurement must still support this forward-only step.
  if x.rtt>.25 then
   wide=self.guarded and x.wide and x.rtt<=.45 and type(extra)=="number" and extra>=.012 and extra<=.045
       and d and d.wide and d.wide.pass==now
   if not wide then
    if shift>=.040 then diag:reject(now,14,-err,x.rtt) end
    return
   end
  end
  extended=not wide and shift>.85
  if shift<.040 or (extended and extra~=.045) or now<self.throttle or err<=.025 then
   if shift>=.040 then
    local whyNot=extended and extra~=.045 and (d and d.reason=="mismatch" and 15 or 13)
       or now<self.throttle and 16 or 18
    diag:reject(now,whyNot,-err,x.rtt)
   end
   return
  end
  while self.trims[1] and now-self.trims[1]>=60 do table.remove(self.trims,1) end
  if #self.trims>=8 then diag:reject(now,17,-err,x.rtt);return end
  shift=math.min(shift-.013,err-.010,wide and extra or .045)
 elseif math.abs(shift)<.075 then
  self.adjusted,self.locked,self.history=self.wid,true,{}
  self.verified=self.wid
  return
 elseif shift<0 or shift>MAX_FORWARD then
  diag:reject(now,shift<0 and 19 or 21,-err,x.rtt)
  if not self.skip then self.log(("water5 kept local clock, difference=%.3f"):format(shift));self.skip=true end
  return
 elseif x.value<=seconds then
  diag:reject(now,18,-err,x.rtt)
  -- For the one large alignment, the raw host sample must already lead.
  -- A slow outbound path alone can make half the RTT look like a deficit.
  return
 end
 if not valid(p) or addr(p:GetWorld())~=self.wid or p:IsActorBeingDestroyed() or not p:IsAlive() then
  diag:cut(7,now);diag:reject(now,7,-err,x.rtt);return
 end
 local c=p:GetController()
 if not valid(c) or not c:IsLocalController() or addr(c.Pawn)~=addr(p) then
  diag:cut(7,now);diag:reject(now,7,-err,x.rtt);return
 end
 local g=FindFirstOf("VoyageGameInstance")
 if not valid(g) or g:GetCurrentState():ToString()~="Playing" then
  diag:cut(4,now);diag:reject(now,4,-err,x.rtt);return
 end
 local lib=self.lib
 local t0=lib:GetWorldTimeSeconds(w)
 if not time(t0) or math.abs(t0-seconds)>.065 or shift<0 or shift>MAX_FORWARD then
  diag:cut(8,now);diag:reject(now,8,-err,x.rtt);return
 end
 local mixed=self.locked and self.slowSeq and x.seq-self.slowSeq<5
 if wide or mixed then
  shift=math.min(shift,x.value-t0-.012)
  if shift<.012 then diag:reject(now,18,-err,x.rtt);return end
 end
 -- Recheck immediately before every write, including ordinary trims
 -- after an extended step and the initial one-time alignment.
 if self.guarded and not (d and proved(d.current,d,now,w,p,net,t0,seconds,extended,wide)) then
  local denied=d and d.diagWhy or 22
  diag:cut(denied,now);diag:reject(now,denied,-err,x.rtt)
  discard(self);return
 end
 local trim=self.locked
 self.adjusted,self.locked,self.history=self.wid,true,{}
 self.throttle=now+2
 if trim then self.trims[#self.trims+1]=now else self.output=0 end
 self.verified,self.skip=nil,true
 lib:SetWorldTimeSeconds(w,t0+shift)
 local after=lib:GetWorldTimeSeconds(w)
 diag:cut()
 local kind=not trim and 1 or wide and 4 or extended and 3 or 2
 if not time(after) or after<=t0 or math.abs(after-(t0+shift))>math.min(.035,shift*.25) then
  diag:step(now,kind,t0,after,false)
  self.skip=true
  self.log("water5 guest level change not verified, further corrections disabled")
 else
  diag:step(now,kind,t0,after,true)
  self.verified,self.skip=self.wid,nil
  if not trim and d and self.guarded and (self:lead(now) or 0)>.125 and x.rtt<=.45 then
   proved(d.anchor,d,now,after)
  end
  if wide then
   d.wide.pass=nil
   d.q,d.near={},0
   pcall(self.log,"water7 guest wide step_ms="..math.floor((after-t0)*1000+.5))
  elseif extended then
   d.accepted=math.max(0,d.accepted-(after-t0))
   d.q,d.near={},0
   pcall(self.log,"water7 guest verified step_ms="..math.floor((after-t0)*1000+.5)
       .." local_loss_ms="..math.floor(d.loss*1000+.5))
  end
  -- For a large verified step the last two measurements can be
  -- translated to the verified level. Never reuse them past the next trim.
  if trim and sorted[1]>=.130 then
   local delta=after-t0
   self.history={t[4]-delta,t[5]-delta}
  end
  if not trim or now>=self.reportAt then
   self.reportAt=now+18
   self.log(("water5 guest %s delta=%.3fs before=%.3f after=%.3f"):format(trim and "drift" or "aligned once",shift,t0,after))
  end
 end
end
function T:tick(now,w,p,role,online,send,net)
 if not online or not valid(w) or not valid(p) or (role~="H" and role~="C") then
  if self.role or self.asked then self:reset()end
  return
 end
 if self.role and (self.wid~=addr(w) or role~=self.role) then self:reset() end
 self.wid,self.role,self.start=addr(w),role,self.start or now
 if net then self.guarded=true end
 if self.guarded and role=="C" and self.initialWid~=self.wid then
  -- A retry on this map must not reopen the initial alignment window.
  self.initialWid,self.initialAt=self.wid,now
 end
 if role=="C" and not self.locked and self.verified==self.wid and self.adjusted==self.wid then
  self.locked=true
 end
 local why
 if self.guarded and role=="C" and not self.skip and self.lib then
  local d=self.debt or Recovery.new(.50,true)
  local epoch=d.epoch
  if not proved(d.read,d,now,w,p,net,self.lib,false,self.reply~=nil) then
   why=d.diagWhy or 2
   self.diag:cut(why,now)
   discard(self)
  else
   if d.epoch~=epoch then self.diag:cut(24,now) end
   if d.epoch~=epoch then self.history,self.last={},nil end
   self.debt=d
  end
 end
 if role=="H" and not self.asked or role=="C" and not self.reply and now<self.next then return end
 if not valid(self.water) or not valid(self.lib) then
  self.diag:cut(2,now)
  if now<self.find then return end
  self.find=now+5
  self.water=system(w)
  self.lib=StaticFindObject("/Script/Voyage.Default__VoyageMiscBlueprintFunctionLibrary")
  if not valid(self.water) or not valid(self.lib) then return end
 end
 if addr(self.water:GetWorld())~=self.wid then self.diag:cut(2,now);self.water=nil;return end
 local t=self.water:GetWaterTimeSeconds()
 if not time(t) or t<1 then self.diag:cut(2,now);return end
 if role=="H" then
  local q=self.asked
  self.asked=nil
  if q and now>=q.t and now-q.t<.15 then
   self.replySeq,self.replyAt=q.seq,now
   local reply={"h","waterR",q.seq,fmt(t)}
   if self.guarded then
    local d=self.debt or Recovery.new(.50,false)
    self.debt=d
    if proved(d.host,d,now,w,p,net,self.lib,t,q) then
     self.vNext=now+.32
     pcall(send,"h\twaterV\t"..q.seq)
    end
    -- Missing state never authorizes a write. Still return timing to
    -- consumers of waterA/lead on both sides.
    reply[5]=q.approved and "1" or "0"
    if q.approved then
     self.diag:pair(now,d.diagLevel,t,q.seq)
    else
     self.diag:cut(d.diagWhy or 2,now)
     self.diag:reject(now,d.diagWhy or 2)
    end
    if not q.approved then self.debt=nil end
   end
   send(table.concat(reply,"\t"))
   if self.meter then pcall(self.meter.begin,self.meter,now,w,self.lib,t,q.seq) end
  end
  return
 end
 local x=self.reply
 self.reply=nil
 if x and now>=x.t and now-x.t<.12 then accept(self,x,now,w,p,t,send,net,why)
 elseif x then self.diag:cut(24,now) end
 if now>=self.next then
  -- Keep only the previous serial and local send time for diagnostics.
  local old=self.probe
  if self.lateSeq then self.lateSeq,self.lateAt=nil,nil end
  if old and net and self.guarded and self.debt and not why and old.seq==self.serial
      and not self.locked and not self.skip and self.adjusted~=self.wid
      and self.initialWid==self.wid and self.initialAt==self.start and now>=self.start
      and now-self.start<12 and now>=old.t and now-old.t<.65 then
   self.lateSeq,self.lateAt=old.seq,old.t
  end
  self.serial=self.serial+1
  self.probe={t=now,seq=self.serial}
  -- Even after 12s, the five-sample stability test must fit its 2.5s gap.
  -- ACKs are also used by motion prediction if water cannot be corrected.
  self.next=now+(now-self.start<12 and .38 or .85)
  send("h\twaterQ\t"..self.serial)
  local d=self.debt
  local ask=d and self.verified==self.wid and now>=self.vNext
      and proved(d.request,d,now,(self:lead(now) or 0)>.125)
  if ask then
   self.probe.wideAsk=ask=="wide"
   self.vNext=now+.32
   self.probe.ask=true
   pcall(send,"h\twaterP\t"..self.serial)
  end
  if self.meter then pcall(self.meter.begin,self.meter,now,w,self.lib,t,self.serial) end
 end
end
return T

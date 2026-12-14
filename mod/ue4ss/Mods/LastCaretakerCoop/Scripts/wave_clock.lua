-- Water runs on level seconds, independently of the persistent day/night clock.
-- An RTT probe uses only a session serial and simulation seconds. Never set
-- elapsed time backwards. One initial alignment in a newly loaded guest
-- level. During that same connection a handful of missed frames can be
-- corrected in steps <= 45ms, at most .36s in any rolling minute. The
-- simulation must be advancing steadily on both sides. No OS clock changes.
-- Bound the first adjustment even for a very late join. Larger corrections
-- would also jump unrelated level-time cooldowns.
local MAX_FORWARD=300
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
function T.new(log)
 local x=setmetatable({log=log,serial=0},T)
 x:reset()
 return x
end
function T:reset()
 self.start,self.role,self.wid,self.water,self.lib=nil,nil,nil,nil,nil
 self.skip,self.lastAck,self.locked,self.reportAt=nil,nil,nil,0
 self.trims,self.throttle={},0
 self.asked,self.reply,self.probe,self.last,self.measure=nil,nil,nil,nil,nil
 self.history,self.latest,self.ack,self.next,self.output,self.find,self.logAt={},0,0,0,0,0,0
end
function T:receive(f,role,now)
 local op=f[1]
 if op~="waterQ" and op~="waterR" and op~="waterA" then return false end
 local seq=sequence(f[2])
 if not seq or self.role and role~=self.role then return true end
 if op=="waterQ" and role=="H" and #f==2 and seq>self.latest and now>=self.ack then
  self.asked,self.latest,self.ack={seq=seq,t=now},seq,now+.15
 elseif op=="waterR" and role=="C" and #f==3 and self.probe and seq==self.probe.seq then
  local remote,latency=decimal(f[3]),now-self.probe.t
  if remote and latency>=0 and latency<.65 then
   self.reply={seq=seq,value=remote,t=now,rtt=latency}
   self.probe=nil
  end
 elseif op=="waterA" and role=="H" and #f==5 and seq<=self.latest and seq>(self.lastAck or 0) then
  local v,r,rtt=decimal(f[3]),decimal(f[4]),decimal(f[5])
  if v and r and rtt and rtt<.65 then
   self.lastAck=seq
   if now>=self.logAt then
    self.logAt=now+10
    self.log(("water5 guest seq=%d level=%.3f hostEstimate=%.3f difference=%.3fs rtt=%.3fs"):format(seq,v,r,v-r,rtt))
   end
  end
 end
 return true
end
local function accept(self,x,now,w,p,seconds,send)
 local host=x.value+x.rtt*.5+(now-x.t)
 local err=host-seconds
 local prev=self.last
 self.last={value=x.value,own=seconds,at=now}
 if now>=self.output then
  self.output=now+8
  send(table.concat({"h","waterA",x.seq,fmt(seconds),fmt(host),fmt(x.rtt)},"\t"))
  self.log(("water5 guest level=%.3f hostEstimate=%.3f difference=%.3fs rtt=%.3fs"):format(seconds,host,-err,x.rtt))
 end
 if seconds<3 or self.skip then return end
 if not self.locked and (self.adjusted==self.wid or now-self.start>35 or seconds>95) then return end
 if not prev or x.value<=prev.value or seconds<=prev.own or now-prev.at>2.5 or now-prev.at<.2
     or math.abs(x.value-prev.value-(now-prev.at))>.18 or math.abs(seconds-prev.own-(now-prev.at))>.18 then
  self.history={}
  return
 end
 local t=self.history
 if #t>=5 then table.remove(t,1) end
 t[#t+1]=err
 if #t<5 then return end
 local sorted={table.unpack(t)}
 table.sort(sorted)
 local shift=sorted[3]
 if sorted[5]-sorted[1]>.12 or math.abs(shift-err)>.075 then return end
 if self.locked then
  if shift<.040 or shift>.85 or now<self.throttle or x.rtt>.25 then return end
  while self.trims[1] and now-self.trims[1]>=60 do table.remove(self.trims,1) end
  if #self.trims>=8 then return end
  shift=math.min(shift-.013,.045)
 elseif math.abs(shift)<.075 then
  self.adjusted,self.locked,self.history=self.wid,true,{}
  return
 elseif shift<0 or shift>MAX_FORWARD then
  if not self.skip then self.log(("water5 kept local clock, difference=%.3f"):format(shift));self.skip=true end
  return
 end
 if not valid(p) or addr(p:GetWorld())~=self.wid or p:IsActorBeingDestroyed() or not p:IsAlive() then return end
 local c=p:GetController()
 if not valid(c) or not c:IsLocalController() or addr(c.Pawn)~=addr(p) then return end
 local g=FindFirstOf("VoyageGameInstance")
 if not valid(g) or g:GetCurrentState():ToString()~="Playing" then return end
 local lib=self.lib
 local t0=lib:GetWorldTimeSeconds(w)
 if not time(t0) or math.abs(t0-seconds)>.065 or shift<0 or shift>MAX_FORWARD then return end
 local trim=self.locked
 self.adjusted,self.locked,self.history=self.wid,true,{}
 self.throttle=now+2
 if trim then self.trims[#self.trims+1]=now else self.output=0 end
 lib:SetWorldTimeSeconds(w,t0+shift)
 local after=lib:GetWorldTimeSeconds(w)
 if not time(after) or math.abs(after-(t0+shift))>.035 then
  self.skip=true
  self.log("water5 guest level change not verified, further corrections disabled")
 elseif not trim or now>=self.reportAt then
  self.reportAt=now+18
  self.log(("water5 guest %s delta=%.3fs before=%.3f after=%.3f"):format(trim and "drift" or "aligned once",shift,t0,after))
 end
end
function T:tick(now,w,p,role,online,send)
 if not online or not valid(w) or not valid(p) or (role~="H" and role~="C") then
  if self.role or self.asked then self:reset()end
  return
 end
 if self.role and (self.wid~=addr(w) or role~=self.role) then self:reset() end
 self.wid,self.role,self.start=addr(w),role,self.start or now
 if role=="H" and not self.asked or role=="C" and not self.reply and now<self.next then return end
 if not valid(self.water) or not valid(self.lib) then
  if now<self.find then return end
  self.find=now+5
  self.water=system(w)
  self.lib=StaticFindObject("/Script/Voyage.Default__VoyageMiscBlueprintFunctionLibrary")
  if not valid(self.water) or not valid(self.lib) then return end
 end
 if addr(self.water:GetWorld())~=self.wid then self.water=nil;return end
 local t=self.water:GetWaterTimeSeconds()
 if not time(t) or t<1 then return end
 if role=="H" then
  local q=self.asked
  self.asked=nil
  if q and now>=q.t and now-q.t<.15 then
   send(table.concat({"h","waterR",q.seq,fmt(t)},"\t"))
  end
  return
 end
 local x=self.reply
 self.reply=nil
 if x and now>=x.t and now-x.t<.12 then accept(self,x,now,w,p,t,send)end
 if now>=self.next then
  self.serial=self.serial+1
  self.probe={t=now,seq=self.serial}
  self.next=now+(now-self.start<12 and .38 or self.locked and .85 or 3)
  send("h\twaterQ\t"..self.serial)
 end
end
return T

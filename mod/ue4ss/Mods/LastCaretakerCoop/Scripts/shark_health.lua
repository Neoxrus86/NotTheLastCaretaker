-- Health of a persistent BP_NPC_Shark_C. Player health never travels here.
-- Guest damage callbacks are turned into requests. The host runs its
-- own damage handler and publishes the health that the engine reports.
local motion=require("shark_sync")
local V={}
V.__index=V
local function id(a) if a and a:IsValid() then return a:GetAddress() end end
local function distance(a,b)
  return (a.x-b.x)^2+(a.y-b.y)^2+(a.z-b.z)^2
end
local function pos(a)
  local l=a:K2_GetActorLocation()
  return {x=l.X,y=l.Y,z=l.Z}
end
local function milli(x) return math.floor(x*1000+.5) end
local function recent(now,t,dt) return t and now>=t and now-t<=dt end
local function number(s,lo,hi)
  if s and #s<=10 and s:match("^%-?%d+$") then
    local v=tonumber(s)
    if v>=lo and v<=hi then return v end
  end
end
function V.applies(key)
  return type(key)=="string" and #key<=36 and key:match("^%-?%d+:BP_NPC_Shark_C$")~=nil
end
local function read(a)
  local c=a.SurvivalComponent
  if not id(c) or id(c:GetOwner())~=id(a) then return end
  local hp,cap
  c.SurvivalAttributes:ForEach(function(k,v)
    if k:get()==8 then
      local b=v:get()
      if b.Value>=0 and b.Value<=b.MaxValue and b.MaxValue>=1 and b.MaxValue<=10000 then
        hp,cap=milli(b.Value),milli(b.MaxValue)
      end
    end
  end)
  if hp and (hp>0)==(a:IsAlive()==true) then return hp,cap,c end
end
function V.new(send,log,deal)
  return setmetatable({send=send,log=log,deal=deal,live={},index={},serial=0},V)
end
function V:reset()
  self.live,self.index,self.serial,self.epoch,self.next={},{},0,nil,nil
end
local function usable(self,r)
  return r and id(r.a)==r.aid and self.live[r.key]==r and motion.owner(r.a,r.key,self.wid)
end
local function write(self,r,c,hp)
  if not usable(self,r) or id(c)~=r.cid or id(c:GetOwner())~=r.aid or not r.a:IsAlive() then return end
  local ok=pcall(function()c:SetAttributeValue(8,hp*.001,true)end)
  if not ok then self.log("shark6 could not change health");return end
  local after=read(r.a)
  if after and math.abs(hp-after)<=1 then return after end
  self.log("shark6 health change unverified")
end
local function publish(self,r,now,hp)
  r.seq=r.seq+1
  r.hp,r.at,r.sent[r.seq%32]=hp,now,{t=now,seq=r.seq}
  self.send("v6","S",self.epoch,r.key,r.life,r.seq,r.ack,hp,r.cap)
end
local function hostStep(self,r,now,hp,c,peer)
  local queue=r.queue
  r.queue={}
  for _,q in ipairs(queue) do
    -- Consume even on rejection. An operation cannot become valid later.
    -- Gaps are legal on a freshly streamed actor. TCP preserves ordering.
    r.ack=q.op
    local proof=r.sent[q.base%32]
    local l=pos(r.a)
    if hp>0 and proof and proof.seq==q.base and recent(now,proof.t,2.3)
        and recent(now,q.at,.36) and peer and recent(now,peer.t,1.4)
        and distance(l,peer)<=12000^2 and distance(q.p,peer)<=12000^2
        and distance(l,q.p)<=900^2 and usable(self,r) and id(c)==r.cid then
      local ok,issued=pcall(self.deal,r.a,q.amount*.001)
      if not ok or not issued then self.log("shark6 host damage unavailable") end
      if not usable(self,r) then return end
      local after,cap,comp=read(r.a)
      if not after or cap~=r.cap or id(comp)~=r.cid then return end
      self.log(("shark6 host result op=%d hp=%.3f->%.3f"):format(q.op,hp*.001,after*.001))
      hp=after
      if hp==0 then r.dead=true end
    else self.log("shark6 host skipped stale or distant hit") end
  end
  if #queue>0 or hp~=r.hp or not recent(now,r.at,.8) then publish(self,r,now,hp) end
end
-- OnTakeAnyDamageHandler is a pre-hook on this game build. Only suppress
-- damage to this exact actor while we have a live host binding. Never cache
-- RemoteUnrealParam objects. No amount is written to either player's HP.
function V:hit(now,ctx,victim,controller,causer,param,pawn)
  if self.host or not self.epoch or not id(ctx) or id(ctx)~=id(victim) then return end
  local r=self.index[id(ctx)]
  if not r or not r.life or not recent(now,r.tick,.55) or not usable(self,r) then return end
  local amount=param:get()
  if type(amount)~="number" or not (amount>0 and amount<=100000) then return end
  local hp,cap,c=read(r.a)
  if not hp or hp<=0 or cap~=r.cap or id(c)~=r.cid then return end
  -- Ambient hits are resolved by the host too. A stale or missing pose
  -- must not let the guest destroy a target while a reply is in flight.
  param:set(0.0)
  if param:get()~=0 or not r.bound or r.zero or not recent(now,r.at,1.8)
      or r.op-r.ack>=16 or not id(pawn) or id(pawn:GetWorld())~=self.wid
      or not pawn:IsAlive() then return end
  local ctl=pawn:GetController()
  if not id(ctl) or not ctl:IsLocalController() or (id(ctl)~=id(controller) and id(pawn)~=id(causer)) then return end
  local p=pos(r.a)
  local value=math.min(cap,milli(amount))
  if distance(p,pos(pawn))>12000^2 or value<1 then return end
  r.op=r.op+1
  self.send("v6","H",self.epoch,r.key,r.life,r.seq,r.op,value,
    math.floor(p.x+.5),math.floor(p.y+.5),math.floor(p.z+.5))
  self.log(("shark6 guest requested hit op=%d amount=%.3f"):format(r.op,value*.001))
end
local function guestStep(self,r,now,hp,c)
  local s=r.state
  if not s or hp==0 or not recent(now,r.at,1.8) then return end
  r.state=nil
  -- If our first view is a corpse, wait for a second distinct report.
  -- Never resurrect an actor or act on the legacy unversioned Y.
  if s.hp==0 and not r.bound then
    if not recent(now,r.zero,2.5) then r.zero=now;return end
    if now-r.zero<.25 then return end
  end
  if s.hp>0 then r.bound,r.zero=true,nil end
  if s.hp==0 or math.abs(hp-s.hp)>1 then
    if write(self,r,c,s.hp) then
      self.log(("shark6 guest verified host hp=%.3f"):format(s.hp*.001))
      if s.hp==0 then r.dead=true end
    end
  end
end
function V:receive(line,now)
  if not self.epoch or type(line)~="string" or #line>180 then return false end
  local f={}
  for x in (line.."\t"):gmatch("([^\t]*)\t") do f[#f+1]=x end
  if f[1]~="v6" or f[3]~=self.epoch or not V.applies(f[4]) then return false end
  local life=number(f[5],1,2147483647)
  local seq=number(f[6],1,2147483647)
  local op=number(f[7],0,2147483647)
  local r=self.live[f[4]]
  if not life or not seq or not op or not r or not recent(now,r.tick,.55) then return false end
  if self.host and f[2]=="H" and #f==11 and life==r.life then
    local amount=number(f[8],1,r.cap)
    local p={x=number(f[9],-99999999,99999999),y=number(f[10],-99999999,99999999),
             z=number(f[11],-99999999,99999999)}
    if not amount or not p.x or not p.y or not p.z or op<=(r.queue[#r.queue] and r.queue[#r.queue].op or r.ack) or op>r.ack+32
        or #r.queue>=16 or seq>r.seq then return false end
    r.queue[#r.queue+1]={at=now,amount=amount,p=p,op=op,base=seq}
  elseif not self.host and f[2]=="S" and #f==9 then
    local hp=number(f[8],0,r.cap)
    if not hp or number(f[9],1,10000000)~=r.cap or r.life and life<r.life then return false end
    if life~=r.life then
      r.life,r.seq,r.ack,r.op,r.bound,r.zero=life,0,op,op,false,nil
    end
    if seq<=r.seq or op<r.ack or op>r.op then return false end
    r.at,r.seq,r.ack,r.state=now,seq,op,{hp=hp}
  else return false end
  self.next=now
  return true
end
local function update(self,key,a,now,peer)
  if not motion.owner(a,key,self.wid) then return end
  local hp,cap,c=read(a)
  if not hp then return end
  local r=self.live[key]
  if not r or r.aid~=id(a) or r.cid~=id(c) or r.cap~=cap or (r.dead and hp>0) then
    if r then self.index[r.aid]=nil end
    self.serial=self.serial+1
    r={a=a,key=key,aid=id(a),cid=id(c),cap=cap,seq=0,ack=0,op=0,queue={},sent={}}
    if self.host then r.life=self.serial end
    self.live[key],self.index[r.aid]=r,r
  end
  r.tick=now
  if self.host then hostStep(self,r,now,hp,c,peer) else guestStep(self,r,now,hp,c) end
  r.dead=r.dead or hp==0
end
function V:tick(now,host,epoch,world,npcs,peer)
  local wid=id(world)
  if self.epoch~=epoch or self.host~=host or self.wid~=wid then
    self:reset()
    self.epoch,self.host,self.wid=epoch,host,wid
  end
  if not wid or not epoch or self.next and now<self.next then return end
  self.next=now+.09
  for k,n in pairs(npcs)do
    if V.applies(k) and not n.loose then update(self,k,n.h,now,peer and peer.last) end
  end
  for k,r in pairs(self.live)do
    if not npcs[k] or not recent(now,r.tick,.55) then
      self.index[r.aid],self.live[k]=nil,nil
    end
  end
end
return V

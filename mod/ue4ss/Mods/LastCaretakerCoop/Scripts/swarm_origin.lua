-- Read-only Night observations during the initial world warmup. A row's
-- ordinal is a rank among unique, exact native states. Index, active-list
-- order, lifecycle token and process address stay local to the engine.
local View=require("swarm_view")
local O={width=86}
O.__index=O
local NIGHT="DA_SwarmTemplate_Night"
local function number(n) return type(n)=="number" and n>=0 and n<1e12 end
local function clean(s)
  return s and s.clean and s.groups==1 and s.unknown==0 and number(s.active) and s.active<=512
    and type(s.members)=="table"
end
local function id(o) if o and o:IsValid() then return o:GetAddress() end end
local function abort(self)
  -- An interrupted local generation cannot fall back to an ordinary M.
  -- Keep only prior occupied keys, never their old identity or permission.
  if self.raw then
    self.hold=self.hold or {}
    for k in pairs(self.bySlot) do self.hold[k]=true end
  end
  self.raw,self.pending,self.failed,self.bySlot,self.recheck=nil,nil,true,{},nil
  if self.rows then
    for _,r in ipairs(self.rows) do r.state,r.event,r.deadAt="lost",nil,nil end
  end
end
-- Lua string comparison can depend on the OS locale. Always compare bytes.
local function less(a,b)
  for i=1,O.width do
    local x,y=a.key:byte(i),b.key:byte(i)
    if x~=y then return x<y end
  end
  return false
end
local function key(v,slot,p)
  local r=v.refs[slot]
  if not r or not p.life or p.born or not v:sameLife(slot,p.life) or r.pk~=p.pk then return end
  -- Read only within the same game-thread call as View:scan. Never retain
  -- a native reference or probe a TArray beyond its current bounds.
  local list=r.h.Particles
  if r.pk<0 or r.pk>=#list then return end
  local u=list[r.pk+1]
  if id(u.SwarmTemplate)~=r.tid then return end
  local q,vel=u.Rotation,p.velocity
  local volume,destroy,asleep=u.SelectedVolumeID,u.bDestroyOnUnload,u.bSleeping
  if type(volume)~="number" or volume%1~=0 or math.abs(volume)>2147483647
      or type(destroy)~="boolean" or type(asleep)~="boolean" or not vel or not q then return end
  local f={p.x,p.y,p.z,vel.x,vel.y,vel.z,q.X,q.Y,q.Z,q.W}
  for i=1,10 do
    if type(f[i])~="number" or not (math.abs(f[i])<1e9) then return end
  end
  f[11],f[12],f[13]=volume,destroy and 1 or 0,asleep and 1 or 0
  return string.pack("<ddddddddddi4BB",table.unpack(f))
end
local function far(p,o)
  -- Swimmers bob around sea level as waves pass. Discard a life that
  -- comes inside 80 m, drops far below the surface or rises over 1 m.
  return o and p.z<100 and p.z> -950 and (p.x-o.x)^2+(p.y-o.y)^2+(p.z-o.z)^2>8000^2
end
local function capture(self,obs)
  local rows,unique={},{}
  for slot,p in pairs(obs.members) do
    if p.kind==NIGHT then
      local k=key(self.v,slot,p)
      if not k or unique[k] or #rows>=160 then return abort(self) end
      unique[k]=true
      rows[#rows+1]={key=k,slot=slot,life=p.life,state="live",far=not self.hitBefore and p.z<0 and far(p,obs.origin)}
    end
  end
  if #rows==0 then return abort(self) end
  table.sort(rows,less)
  local old=self.pending
  if not old then self.pending=rows;return end
  if #old~=#rows then return abort(self) end
  local raw={}
  for i,r in ipairs(rows) do
    if old[i].key~=r.key or old[i].slot~=r.slot or old[i].life~=r.life then return abort(self) end
    r.far=r.far and old[i].far
    r.startedFar=r.far
    raw[i],r.key=r.key,nil
    self.bySlot[r.slot]=i
  end
  self.raw,self.rows,self.pending=table.concat(raw),rows,nil
  self.log("enemy6 initial Night snapshot verified count="..#rows)
end
function O.new(log)
  return setmetatable({v=View.new(log),log=log,bySlot={},next=0},O)
end
function O:hit(slot)
  local i=self.bySlot[slot]
  if i then
    local row=self.rows[i]
    row.far,row.startedFar=nil,nil
  elseif not self.raw then
    self.hitBefore=true
  end
end
-- Call only on the native BP death event for this world. KillParticle
-- entry, disappearance, and being unloaded do not establish a death.
function O:death(slot,now)
  if not self.raw or not slot then return end
  local i=self.bySlot[slot]
  local d=self.recheck and self.recheck[slot]
  local r=i and self.rows[i] or d and d.row
  if not r then return end
  now=now or os.clock()
  if not number(now) or now<self.at or now-self.at>=.5 then return end
  if not d and not r.event and self.v:sameLife(slot,r.life,true) then
    r.event=now
  elseif (d or r.event) and (d and not self.v.births[slot] or not d and self.v.births[slot]==1)
      and not self.v.unkeyed then
    -- The same index received a second BP death AFTER the exact spawn.
    -- Keep only a timestamp and reject any additional notifications.
    r.afterCount=(r.afterCount or 0)+1
    r.after=now
  end
end
-- Use the original View instance for the first real enemy scan. After
-- warmup feed this method that existing scan, with no second array walk.
function O:observe(obs,now)
  if self.hold and clean(obs) then
    for k in pairs(self.hold) do
      local p=obs.members[k]
      if not p or p.kind~=NIGHT or p.born then self.hold[k]=nil end
    end
    if not next(self.hold) then self.hold=nil end
  end
  if self.failed then return end
  if not self.raw or not clean(obs) or not number(now) or now<=self.at or now-self.at>=.6 then
    return abort(self)
  end
  self.at=now
  -- SpawnParticle may return an index one scan before the new life is
  -- listed. A reserved index by itself never proves a death. Allow one
  -- clean follow-up for the other half of this exact BP -> spawn sequence.
  if self.recheck then
    for slot,d in pairs(self.recheck) do
      local p=obs.members[slot]
      if now>=d.at and now-d.at<.56 then
        local r=d.row
        local replaced=p and p.replaces==r.life and p.life~=r.life and p.kind==NIGHT
            and not r.after and self.v:sameLife(slot,p.life)
        local returned=not p and r.afterCount==1 and r.after>d.at and r.after<=now
            and obs.returned and obs.returned[slot]==r.life
        if replaced or returned then
          r.state,r.deadAt="dead",d.at
        end
      end
    end
    self.recheck=nil
  end
  for slot,i in pairs(self.bySlot) do
    local p,r=obs.members[slot],self.rows[i]
    if r.far and (not p or not far(p,obs.origin)) then r.far=nil end
    local recorded=r.event and now>=r.event and now-r.event<.56
    if obs.disputed and obs.disputed[slot] then
      if recorded and not p and obs.queued and obs.queued[slot] and obs.queued[slot].life==r.life then
        self.recheck=self.recheck or {}
        self.recheck[slot]={at=r.event,row=r}
      end
      r.state="lost"
    elseif recorded and not r.after and p and p.born and p.replaces==r.life and p.life~=r.life
        and p.kind==NIGHT and self.v:sameLife(slot,p.life) then
      r.state,r.deadAt="dead",r.event
    elseif not p then
      local dead=recorded or (obs.confirmed and obs.confirmed[slot])
      r.state=dead and "dead" or "gone"
      if dead then r.deadAt=r.event or now end
    elseif p.life~=r.life or p.born or p.kind~=NIGHT or r.event or not self.v:sameLife(slot,r.life) then
      r.state="lost"
    end
    if r.state=="lost" and p and p.kind==NIGHT and not p.born then
      self.hold=self.hold or {}
      self.hold[slot]=true
    end
    if r.state~="live" then self.bySlot[slot],r.event=nil,nil end
  end
end
local function tick(self,world,pawn,now)
  if self.failed or not number(now) then return end
  self.start=self.start or now
  if now<self.start or self.at and (now<self.at or now-self.at>=.6) then return abort(self) end
  if now<self.next or now-self.start>=9.85 then return end
  if not self.raw and now-self.start>1 then return abort(self) end
  self.next=now+(self.raw and .2 or .12)
  local wid=id(world)
  if not wid or not id(pawn) or id(pawn:GetWorld())~=wid or self.wid and self.wid~=wid then
    return abort(self)
  end
  self.wid=wid
  -- Reconfirm that there is exactly one handler before sealing. Subsequent
  -- scans use View's normal cache.
  if self.pending then self.v.cacheWorld=nil end
  local obs=self.v:scan(world,pawn,nil,now,not self.raw)
  if self.raw then return self:observe(obs,now) end
  if not clean(obs) then return abort(self) end
  self.at=now
  capture(self,obs)
end
function O:tick(world,pawn,now)
  if not self.failed and not pcall(tick,self,world,pawn,now) then abort(self) end
end
return O

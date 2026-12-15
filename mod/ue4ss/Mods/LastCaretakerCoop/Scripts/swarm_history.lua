-- Short read-only continuity window for already confirmed Night pairs.
-- Host IDs never restart within this loaded world. Local "life" is an
-- opaque generation table, not a native pointer, saved index or position.
local Match=require("swarm_match")
local J={}
J.__index=J
local NIGHT="DA_SwarmTemplate_Night"
local TTL=75
local function recent(now,t,limit)
  return t and t<=now and now-t<=limit
end
local function remove(self,r)
  if self.slots[r.slot]==r then self.slots[r.slot]=nil end
  if self.ids[r.id]==r then self.ids[r.id]=nil end
end
function J.new(host,serial)
  -- Session scope, not a credential. The transport authenticates the peer.
  local arena=host and string.format("%x-%x-%x",os.time(),math.floor(os.clock()*1000),serial) or nil
  return setmetatable({host=host,arena=arena,slots={},ids={},dead={},order={},nextOffline=0},J)
end
function J:reset()
  self.peer=nil
  for _,r in pairs(self.ids) do r.ask,r.confirm,r.retry,r.sparse=nil,nil,nil,nil end
end
-- Only remove the record that was actually checked. A new occupant of
-- the same slot or a later record for this id must be left alone.
function J:forget(r)
  remove(self,r)
end
function J:room(name)
  if self.host or not name or #name>44 or not name:match("^%x+%-%x+%-%x+$")
      or (self.peer and name~=self.peer) then return false end
  if self.last and self.last~=name then self.slots,self.ids={},{} end
  self.peer,self.last=name,name
  return true
end
function J:bind(slot,stamp,id,epoch,now,birth,late)
  if not stamp or not slot or not id or not epoch or not birth or (not self.host and not self.peer) then return end
  if self.slots[slot] then remove(self,self.slots[slot]) end
  if self.ids[id] then remove(self,self.ids[id]) end
  local r={slot=slot,life=stamp,id=id,epoch=epoch,birth=birth,late=late,at=now,live=now}
  self.ids[id],self.slots[slot]=r,r
end
function J:reuse(slot,stamp,epoch)
  local r=self.slots[slot]
  if self.host and r and r.life==stamp and not r.event and r.epoch~=epoch then
    r.epoch=epoch
    return r.id
  end
end
function J:observing(now)
  return next(self.slots)~=nil and recent(now,self.online,TTL)
end
function J:event(view,slot,now,kind)
  local r=self.slots[slot]
  if self.host and r and (kind=="event" or kind=="player") and recent(now,r.at,.5)
      and view:sameLife(slot,r.life,true) then r.event=now end
end
function J:receipt(id,now)
  if self.dead[id] then return end
  self.dead[id]={at=now}
  self.order[#self.order+1]=id
  while #self.order>256 do self.dead[table.remove(self.order,1)]=nil end
end
function J:observe(obs,now,online)
  if online then self.online=now end
  if not obs or not obs.clean or obs.unknown~=0 or obs.groups~=1 or not recent(now,self.online,TTL) then
    self.slots,self.ids={},{}
    return
  end
  for slot,r in pairs(self.slots) do
    local p=obs.members[slot]
    if not recent(now,r.at,.6) or not recent(now,r.live,TTL) then
      remove(self,r)
    elseif not p then
      -- A missing, unloaded or recycled slot alone can never prove a death.
      if self.host and r.id<=Match.base and not (obs.disputed and obs.disputed[slot])
          and (recent(now,r.event,.56) or (obs.confirmed and obs.confirmed[slot])) then
        self:receipt(r.id,now)
      end
      remove(self,r)
    elseif p.life~=r.life or p.kind~=NIGHT or p.born then
      remove(self,r)
    else
      r.at=now
      if not self.host then r.prev={x=p.x,y=p.y,z=p.z,kind=p.kind} end
    end
  end
end
-- Read-only substitute while the host stream is late. Only an uninterrupted,
-- previously mature pair can supply a contact ticket. This is never used to
-- drive, remove, rebind, or synthesize a damage event.
function J:shadow(e,r,now,afterCall)
  if self.host or not self.peer or not r or r.epoch~=e.epoch or r.firm~=e.epoch
      or not r.prev or not recent(now,r.at,.32) or not recent(now,r.live,4.2)
      or e.links[r.id] or e.reserved[r.slot]~=r.life or self.ids[r.id]~=r
      or not e.v:sameLife(r.slot,r.life,afterCall) then return end
  return {slot=r.slot,stamp=r.life,life=r.life,prev=r.prev,at=r.at,shadow=true}
end
function J:offline(e,now,world,pawn,primary)
  local initial=e.match and e:trackingInitial(now)
  if not initial and not self:observing(now) or now<self.nextOffline then return end
  self.nextOffline=now+.18
  local obs=e.v:scan(world,pawn,primary,now)
  if initial then e.a.initial:observe(obs,now) end
  self:observe(obs,now,false)
end
function J:receive(e,op,epoch,seq,room,id,now)
  if not id or id==0 or not epoch or epoch~=e.epoch or seq>e.seq or e.seq-seq>32 then return false end
  if op=="q" and self.host and room==self.arena then
    local d=self.dead[id]
    if not d or not recent(now,d.at,TTL) or recent(now,d.sent,1) or self.ids[id] then return false end
    d.sent=now
    e.a.send("j","x",epoch,seq,room,id)
    return true
  elseif op=="x" and not self.host and room==self.peer then
    local r=self.ids[id]
    if not r or not r.ask or r.ask.seq~=seq or not recent(now,r.ask.at,1.35) or e.links[id] then return false end
    r.ask,r.confirm=nil,now
    return true
  end
  return false
end

-- The guest uses an old local slot only after every intervening scan has
-- observed that same generation. A new transport must also supply a fresh
-- N/M offer. A live record has priority over a delayed reply about a death.
function J:resolve(e,obs,now,bind,retire,sparse)
  if self.host or not self.peer or not recent(now,e.atB,3.3) or not obs.clean or e.spawnFault
      or not e.mate or not e.stats or e.stats.groups~=1 or e.stats.unknown~=0 then return end
  local quota=8
  for id,r in pairs(self.ids) do
    local link,check=e.links[id],e.removing[id]
    local slot=r.slot
    local p=obs.members[slot]
    local wire=e.remote[id]
    local live=wire and wire.p.kind==NIGHT and not wire.ended and recent(now,wire.t,.45)
    if link and link.stamp==r.life and live then
      r.live=now
      if link.count and link.count>=4 then r.firm=r.epoch end
    -- Once D retires this id, only its exact, in-flight receipt can
    -- request x. Never reissue q for a replacement at that same sequence.
    elseif not link and (check or not e.retired[id]) and p and p.life==r.life and e.reserved[slot]==r.life
        and (id<=Match.base or Match.ready(e,id,now) and Match.id(e,slot,p)==id
          and (p.x-e.mate.x)^2+(p.y-e.mate.y)^2+(p.z-e.mate.z)^2<3400^2
          and (p.x-e.origin.x)^2+(p.y-e.origin.y)^2+(p.z-e.origin.z)^2<3400^2)
        and e.v:sameLife(slot,r.life) and not e.dead[slot] and (not check or check.verify==r) then
      if live then
        r.confirm,r.ask=nil,nil
        local b=e.births[id]
        local same=e.epoch==r.epoch
        local close=(p.x-wire.p.x)^2+(p.y-wire.p.y)^2+(p.z-wire.p.z)^2<720^2
        -- A mature pair may have drifted during a short transport outage.
        -- Only the same uninterrupted local generation and a new host offer
        -- may enter the multi-sample check. Never relax proximity otherwise.
        local continuing=not same and b and b.resume and r.firm==r.epoch and recent(now,r.live,15)
        if (same or b and not b.status) and wire.seen>=2 and (close or continuing) and not wire.notified
            and (wire.previous or same and close and sparse and sparse(e,now,obs,r,p,wire,b)) then
          if bind(id,r,p,wire,same,continuing,close) then
            r.sparse=nil
            r.epoch,r.live,r.birth,r.late=e.epoch,now,e.births[id].seq,e.births[id].late
          end
        end
      elseif recent(now,r.confirm,.35) then
        r.confirm=nil
        remove(self,r)
        retire(id,r,p)
      elseif quota>0 and (check and not check.sent or not check and not recent(now,r.live,.8) and not recent(now,r.retry,2.4)) then
        quota=quota-1
        if check then check.sent=now end
        r.ask,r.retry={at=now,seq=e.seq},now
        e.a.send("j","q",e.epoch,e.seq,self.peer,id)
      end
    end
  end
end
return J

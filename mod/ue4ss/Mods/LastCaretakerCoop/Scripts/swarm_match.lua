-- Prove a shared initial Night population before using any of its IDs.
-- A high ID is never a permission to spawn or to choose the nearest slot.
-- Both peers independently capture and compare every byte. No engine
-- indices, addresses, native references or process-dependent sort order.
local M={base=2147483487}
M.__index=M
local NIGHT="DA_SwarmTemplate_Night"
local function near(a,b,cm)
  return a and b and (a.x-b.x)^2+(a.y-b.y)^2+(a.z-b.z)^2<cm^2
end
local function recent(t,at,limit)return at and t>=at and t-at<limit end
local function room(e)
  return e.history and (e.host and e.history.arena or e.history.peer)
end
function M.new(o)
  return setmetatable({o=o,next=0,attempt=0,used={}},M)
end
local function healthy(e,t)
  local s=e.stats
  return e.epoch and room(e) and not e.spawnFault and recent(t,e.readyAt,.56)
      and near(e.origin,e.mate,3950) and s and s.groups==1 and s.unknown==0
      and (e.host or recent(t,e.atB,3.3))
end
local function permitted(self,e,t)
  local o=self.o
  return o.raw and o.v==e.v and not o.failed and recent(t,o.at,.57) and healthy(e,t)
      and (not o.arena or o.arena==room(e)) and (o.arena or recent(t,o.start,75))
end
-- A proof is local to one connection. After a reset history alone cannot
-- revive a saved rank, even when the same pair of worlds stayed loaded.
function M.ready(e,id,t)
  if id and id<=M.base then return true end
  local m=e.match
  return m and m.agreed and m.epoch==e.epoch and m.o.arena==room(e)
      and (not id or m.o.rows[id-M.base]) and permitted(m,e,t) and true
end
function M.dead(e,id,t,k,life,age)
  if id<=M.base then return true end
  local o=e.a.initial
  local r=o and o.raw and o.rows[id-M.base]
  return r and r.state=="dead" and (not k or r.slot==k and r.life==life)
      and recent(t,r.deadAt,age or 75)
end
function M.id(e,k,p)
  local o=e.a.initial
  local i=o and o.raw and o.bySlot[k]
  local r=i and o.rows[i]
  if r and r.state=="live" and not r.event and r.life==p.life and p.kind==NIGHT then
    return M.base+i
  end
end
local function parts(o)
  if not o.parts then
    local hex={}
    for i=0,255 do hex[string.char(i)]=("%02x"):format(i) end
    o.parts={}
    for i=1,#o.raw,8*o.width do
      local s=o.raw:sub(i,i+8*o.width-1)
      o.parts[#o.parts+1]=(s:gsub(".",hex))
    end
  end
  return o.parts
end
-- C -> H chunks, H -> C chunks, C -> A, H -> Y, C -> R.
-- Do not open the short M offer window until the guest has received Y.
-- A bounded retry restarts from chunk 1. Ignore mixed and repeated chunks.
local function send(self,e,op)
  local o=self.o
  local tag=self.start.."."..self.attempt
  if op=="C" or op=="H" then
    for i,s in ipairs(parts(o)) do
      e.a.send("o6",op,e.epoch,room(e),#o.rows,tag,i,s)
    end
  else
    e.a.send("o6",op,e.epoch,room(e),#o.rows,tag)
  end
end
function M:receive(e,f,now)
  local op=f[2]
  if not permitted(self,e,now) or f[3]~=e.epoch or f[4]~=room(e)
      or f[5]~=tostring(#self.o.rows) or self.failed or type(f[6])~="string"
      or #f[6]>12 then return false end
  local start,a=f[6]:match("^([1-9]%d*)%.([1-4])$")
  start,a=tonumber(start),tonumber(a)
  if not start then return false end
  if e.host and op=="C" and #f==8 and f[7]=="1" and start>(self.start or 0) then
    -- A guest may have restarted its local stream without a host reset.
    -- Accept a new comparison only after a newly emitted B. An old
    -- transcript cannot restart a comparison or refresh an existing one.
    if start~=e.lastB or f[8]~=parts(self.o)[1] or recent(now,self.reopened,1.5) then return false end
    self.start,self.attempt,self.reopened=start,0,now
    self.agreed,self.ack,self.part,self.compared=nil,nil,0,nil
  end
  if self.agreed or start~=self.start then return false end
  if (op=="C" and e.host or op=="H" and not e.host) and #f==8 then
    if e.host and a>self.attempt and f[7]=="1" then
      self.attempt,self.part,self.compared=a,0,nil
    end
    if a~=self.attempt or self.compared or f[7]~=tostring((self.part or 0)+1) then return false end
    local chunks=parts(self.o)
    if f[8]~=chunks[(self.part or 0)+1] then
      self.failed=true
      e.a.log("enemy6 initial Night states differ")
      return false
    end
    self.part=(self.part or 0)+1
    if self.part==#chunks then
      self.compared=true
      send(self,e,e.host and "H" or "A")
    end
    return true
  end
  if #f~=6 or a~=self.attempt or not self.compared then return false end
  if e.host then
    if op=="A" and self.ack~=a then
      self.ack=a
      send(self,e,"Y")
      return true
    end
    if op~="R" or self.ack~=a then return false end
  else
    if op~="Y" then return false end
    send(self,e,"R")
    self.repeats,self.next=2,now+.5
  end
  self.o.arena,self.epoch,self.agreed=room(e),e.epoch,true
  e.a.log("enemy6 initial Night agreed count="..#self.o.rows)
  return true
end
function M:tick(e,obs,now)
  local o=self.o
  if not o.raw or o.at~=now or not e.history or o.v~=e.v then return end
  if not e.host then
    for k,i in pairs(o.bySlot) do
      if not e.reserved[k] then e.reserved[k]=o.rows[i].life end
    end
  end
  if not permitted(self,e,now) then return end
  if not self.agreed then
    if not e.host and not self.failed and now>=self.next and self.attempt<4 then
      self.start=e.lastB
      self.attempt,self.part,self.compared,self.next=self.attempt+1,0,nil,now+2.4
      send(self,e,"C")
    end
    return
  end
  if not M.ready(e,nil,now) then return end
  if not e.host and self.repeats>0 and now>=self.next then
    send(self,e,"R")
    self.repeats,self.next=self.repeats-1,now+1
  end
  local j=e.history
  for i,r in ipairs(o.rows) do
    local id=M.base+i
    if e.host then
      if r.state=="dead" and recent(now,r.deadAt,75) and not j.ids[id] and not self.used[i] then
        j:receipt(id,r.deadAt)
        self.used[i]=true
      end
    elseif not self.used[i] and r.state=="live" and not r.event then
      local k=r.slot
      local p=obs.members[k]
      if p and p.life==r.life and e.reserved[k]==r.life and not j.ids[id] and not j.slots[k]
          and not e.links[id] and not e.retired[id] and not e.dead[k] and o.v:sameLife(k,r.life)
          and near(e.origin,p,3400) and near(e.mate,p,3400) then
        j:bind(k,r.life,id,"initial",now,1,true)
        self.used[i]=true
      end
    end
  end
end
return M

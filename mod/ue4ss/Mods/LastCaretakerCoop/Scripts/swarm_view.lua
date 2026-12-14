-- Game-thread adapter. Only plain values leave scan. Slot names are local to this game.
local View = {}
View.__index = View
local LIMIT, MAX_SPEED = 2000, 600 -- active particles per scan, cm/s
local function safe(f, ...)
  local ok, x = pcall(f, ...)
  if ok then return x end
end
local function address(o)
  if o and o:IsValid() then
    local n = o:GetAddress()
    if type(n) == "number" and n > 0 then return n end
  end
end
local function current(h, wid)
  local id = address(h)
  if not id then return end
  local name = h:GetFullName()
  if name:find("Default__",1,true) or name:find("_GEN_VARIABLE",1,true) then return end
  if safe(function() return h:IsActorBeingDestroyed() end) then return end
  local w = safe(function() return h:GetWorld() end)
  if w and w:IsValid() then
    if address(w) == wid then return id end
    return
  end
  local outer = h
  for _=1,3 do
    outer = outer:GetOuter()
    if not outer or not outer:IsValid() then return end
    if address(outer) == wid then return id end
  end
end
local function finite(x)
  return type(x) == "number" and x >= -1e9 and x <= 1e9
end
local function position(v)
  local x,y,z = v.X,v.Y,v.Z
  if finite(x) and finite(y) and finite(z) then return {x=x,y=y,z=z} end
end
local function count(a)
  if type(a) ~= "userdata" and type(a) ~= "table" then error("missing array") end
  local n = #a
  if n < 0 or n > 1000000 or n % 1 ~= 0 then error("invalid array length") end
  return n
end
-- UE4SS 4.0 can expand an array on an out-of-bounds read. Never probe slots.
local function keyAt(a, i)
  if i < 1 or i > count(a) then return end
  local k = a[i]
  if type(k) == "userdata" or type(k) == "table" then
    local t = k:type()
    if t == "RemoteUnrealParam" or t == "LocalUnrealParam" then k = k:get() end
  end
  if type(k) == "number" and k >= 0 and k <= 1000000 and k % 1 == 0 then return k end
end
local function particle(h,k)
  local a = h.Particles
  if k and k >= 0 and k < count(a) then return a[k+1] end
end
local function identify(p)
  local t = p.SwarmTemplate
  if not t or not t:IsValid() then return nil, "template" end
  local name = t:GetFName():ToString()
  if type(name) ~= "string" or #name > 96 or not name:match("^[%w_%-]+$") then return nil, "name" end
  return name
end
local function sample(h,i)
  local k = keyAt(h.ActiveParticles,i)
  if not k then return nil,"key" end
  local p = particle(h,k)
  if not p then return nil,"bounds" end
  local kind,why = identify(p)
  if not kind then return nil,why end
  local pos = position(p.Location)
  if not pos then return nil,"location" end
  pos.kind,pos.pk = kind,k
  return pos,nil,safe(address,p.SwarmTemplate)
end
local function summary(hist)
  local entries = {}
  for name,n in pairs(hist) do entries[#entries+1] = name.."="..n end
  table.sort(entries)
  local total = #entries
  if total == 0 then return "-" end
  return table.concat(entries,",",1,math.min(10,total)) .. (total > 10 and ",..." or "")
end
-- Cache only validated actors. Re-check their world and lifetime every scan.
local function handlersFor(self,wid,now)
  local function selectCurrent(actors)
    local found = {}
    for _,h in pairs(actors or {}) do
      local id = safe(current,h,wid)
      if id then found[id] = h end
    end
    return found
  end
  local found
  if self.cacheWorld == wid and now >= self.searched and now-self.searched < 4 then
    if not self.handlers then return end
    found = selectCurrent(self.handlers)
  end
  if not found or not next(found) then
    self.handlers,self.cacheWorld,self.searched = nil,wid,now
    found = selectCurrent(safe(FindAllOf,"VoyageSwarmHandler"))
    if not next(found) then return end
  end
  self.handlers = found
  return found
end
-- Scalar history only. A missing map entry is NOT evidence of a prior zero.
local function counters(h)
  local map,n = h.KillCounters,0
  if not map then return nil,"missing" end
  local out,err = {}
  local function read(k,v)
    n=n+1
    if n>512 then err="limit" return end
    local t,value = k:get(),v:get()
    local tid = address(t)
    if not tid or not finite(value) or value<0 or out[tid] then err="entry" return end
    out[tid]=value
  end
  local ok = pcall(function()
    map:ForEach(function(k,v)
      if not pcall(read,k,v) then err="params" end
      if err then return true end
    end)
  end)
  if not ok or err then return nil,err or "iteration" end
  return out,"ok:"..n
end
-- Never read these arrays on normal movement frames. An unreadable or
-- conflicting list is a failed observation, even for an unrelated index.
local function released(h,g)
  local capacity = count(h.Particles)
  local flags = {}
  local function mark(list,tag)
    local n = count(list)
    if n>8192 then return false end
    for i=1,n do
      local pk = keyAt(list,i)
      if not pk or pk>=capacity or g.live[pk] or flags[pk] then return false end
      flags[pk] = tag
    end
    return count(list)==n
  end
  if not mark(h.UnloadedParticles,"unloaded") then return "bad-unloaded" end
  if not mark(h.FreeParticles,"free") then return "bad-free" end
  return flags
end
local function evidence(old,g,k,p,removed,added,flags)
  if old.bad or g.bad then return "incomplete" end
  if not old.name or g.name~=old.name then return "handler" end
  if removed[p.kind]~=1 or added[p.kind] then return "ambiguous" end
  if not p.tid then return "template" end
  local before = old.values and old.values[p.tid]
  local after = g.values and g.values[p.tid]
  if not before or not after then return "no-counter:"..old.state.."/"..g.state end
  if after-before~=1 then return "delta="..tostring(after-before) end
  if type(flags)~="table" then return flags end
  if flags[k]~="free" then return flags[k] or "not-free" end
  if g.free<=old.free then return "no-free-increase" end
  return "confirmed"
end
local function inspect(self,s,handlers,history,wid,now)
  local prev = self.history
  self.history = {wid=wid,now=now,groups=history}
  if not prev or prev.wid~=wid or now-prev.now>=4 then return end
  local events = {}
  for id,old in pairs(prev.groups) do
    local g = history[id]
    local removed,added,flags = {},{}
    if g then
      for k,p in pairs(old.live) do
        local nextP = g.live[k]
        if not nextP or nextP.tid~=p.tid or nextP.kind~=p.kind then removed[p.kind]=(removed[p.kind] or 0)+1 end
      end
      for k,p in pairs(g.live) do
        if not old.live[k] or old.live[k].tid~=p.tid or old.live[k].kind~=p.kind then added[p.kind]=true end
      end
    end
    for k,p in pairs(old.live) do
      if not g or not g.live[k] then
        local why
        if not g then why="handler-lost"
        elseif not (now>prev.now and now-prev.now<0.65) then why="gap"
        elseif old.localRemoval then why="local-remove"
        else
          if not flags then flags=safe(released,handlers[id],g) or "array-read" end
          why=evidence(old,g,k,p,removed,added,flags)
        end
        if why=="confirmed" then s.confirmed[tostring(id).."/"..tostring(k)]=true end
        local key=p.kind..":"..why
        events[key]=(events[key] or 0)+1
      end
    end
  end
  if next(events) then safe(self.log,"swarm evidence "..summary(events)) end
end
local function collect(self,world,pawn,primary,report,now)
  local wid = address(world)
  if not wid or not pawn or not pawn:IsValid() then
    self.handlers,self.cacheWorld = nil,nil
    return nil,"no world or pawn"
  end
  local pos = position(pawn:K2_GetActorLocation())
  if not pos then return nil,"invalid origin" end
  local handlers = handlersFor(self,wid,now)
  if not handlers then return nil,"no handlers" end
  local main = safe(address,primary)
  local refs, types, reasons = {},{},{}
  local s = {origin=pos, groups=0, active=0, unknown=0, unloaded=0, free=0, members={}, confirmed={}}
  local history,states,covered = {},{},0
  local partial = false
  for id,h in pairs(handlers) do
    s.groups = s.groups + 1
    local n = count(h.ActiveParticles)
    if s.groups > 16 or s.active+n > LIMIT then return nil,"scan limit" end
    s.active = s.active+n
    local u = safe(function() return count(h.UnloadedParticles) end)
    local f = safe(function() return count(h.FreeParticles) end)
    if not u or not f then partial = true end
    s.unloaded,s.free = s.unloaded+(u or 0),s.free+(f or 0)
    local prefix = tostring(id).."/"
    local ok,values,state = pcall(counters,h)
    if not ok then values,state=nil,"error" end
    local g = {name=safe(function() return h:GetFullName() end),values=values,state=state,
               live={},free=f,bad=not u or not f}
    history[id]=g
    states[#states+1]=state
    for i=1,n do
      local ok,m,why,tid = pcall(sample,h,i)
      if ok and m then
        local slot = prefix..tostring(m.pk)
        if refs[slot] then return nil,"duplicate key" end
        m.main = id == main
        s.members[slot] = m
        g.live[m.pk]={kind=m.kind,tid=tid}
        if not tid then g.bad=true end
        if values and values[tid] then covered=covered+1 end
        refs[slot] = {h=h,id=id,idx=i,pk=m.pk,kind=m.kind}
        if report then types[m.kind] = (types[m.kind] or 0)+1 end
      else
        g.bad=true
        why = ok and why or "read"
        reasons[why] = (reasons[why] or 0)+1
        s.unknown = s.unknown+1
      end
    end
    if count(h.ActiveParticles) ~= n then return nil,"list changed" end
  end
  inspect(self,s,handlers,history,wid,now)
  if report then
    safe(self.log,string.format("swarm view groups=%d active=%d unloaded=%d free=%d partial=%s unknown=%d reasons=%s types=%s",
      s.groups,s.active,s.unloaded,s.free,tostring(partial),s.unknown,summary(reasons),summary(types))
      .." KillCounters="..table.concat(states,",").." covered="..covered.."/"..s.active)
  end
  self.refs,self.wid = refs,wid
  return s
end
function View.new(log)
  return setmetatable({log=log,refs={},nextLog=0},View)
end
function View:scan(world,pawn,primary,now)
  self.refs,self.wid = {},nil
  local report = now >= self.nextLog
  if report then self.nextLog = now+20 end
  local ok,s,why = pcall(collect,self,world,pawn,primary,report,now)
  if ok and s then return s end
  self.history=nil
  if not ok then
    self.handlers,self.cacheWorld = nil,nil
    why = "read failed"
  end
  if report then safe(self.log,"swarm view gap: "..why) end
  return nil,why
end
local function checked(self,slot,kind,remove,x,y,z)
  local r = self.refs[slot]
  if not r or r.kind ~= kind or current(r.h,self.wid) ~= r.id then return false end
  if keyAt(r.h.ActiveParticles,r.idx) ~= r.pk then return false end
  local p = particle(r.h,r.pk)
  if not p or identify(p) ~= kind then return false end
  if remove then
    self.refs[slot] = nil
    local history=self.history and self.history.groups[r.id]
    if history then history.localRemoval=true end
    return r.h:KillParticle(r.pk) ~= false
  end
  if not (finite(x) and finite(y) and finite(z)) then return false end
  local l = position(p.Location)
  if not l then return false end
  local dx,dy,dz = x-l.x,y-l.y,z-l.z
  local dist = math.sqrt(dx*dx+dy*dy+dz*dz)
  local scale = dist > MAX_SPEED/6 and MAX_SPEED/dist or 6
  local v = p.Velocity
  if not position(v) then return false end
  v.X,v.Y,v.Z = dx*scale,dy*scale,dz*scale
  return true
end
function View:move(slot,kind,x,y,z)
  return safe(checked,self,slot,kind,false,x,y,z) == true
end
function View:remove(slot,kind)
  return safe(checked,self,slot,kind,true) == true
end
return View

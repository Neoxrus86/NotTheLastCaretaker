-- Game-thread adapter. Only plain values leave scan. Slot names are local to this game.
local Motion = require("swarm_motion")
local View = {}
View.__index = View
local LIMIT, MAX_SPEED = 2000, 600 -- active particles per scan, cm/s
local NIGHT = "DA_SwarmTemplate_Night"
local NIGHT_PATH = "/Game/Data/SwarmTemplates/DA_SwarmTemplate_Night.DA_SwarmTemplate_Night"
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
local function sample(h,i,velocity)
  local k = keyAt(h.ActiveParticles,i)
  if not k then return nil,"key" end
  local p = particle(h,k)
  if not p then return nil,"bounds" end
  local kind,why = identify(p)
  if not kind then return nil,why end
  local pos = position(p.Location)
  if not pos then return nil,"location" end
  pos.kind,pos.pk = kind,k
  if velocity and kind==NIGHT then pos.velocity=safe(position,p.Velocity) end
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
  flags.capacity=capacity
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
        local slot=tostring(id).."/"..tostring(k)
        local why
        if not g then why="handler-lost"
        elseif not old.name or old.name~=g.name then why="handler"
        elseif self.unkeyed or self.births[slot] then why="possible-reuse" end
        -- Keep a preceding BP event from outliving its local generation.
        -- A different, identified spawn only invalidates counter inference.
        if why then
          s.disputed=s.disputed or {}
          s.disputed[slot]=true
          if why=="possible-reuse" and not self.unkeyed and self.births[slot]==1
              and self.gone[slot] and prev.clean and s.clean and p.kind==NIGHT
              and prev.now<now and now-prev.now<.6 then
            s.queued=s.queued or {}
            -- A reserved slot must not already be listed as free or
            -- unloaded. One shared read for the whole contested group.
            if not flags then flags=safe(released,handlers[id],g) or "array-read" end
            s.queued[slot]={life=p.life,tid=p.tid,id=id,pk=k,
              reserved=type(flags)=="table" and k<flags.capacity and not flags[k]}
          end
        elseif not (now>prev.now and now-prev.now<0.65) then why="gap"
        elseif old.localRemoval then why="local-remove"
        elseif self.birthCount>0 then why="concurrent-birth"
        else
          if not flags then flags=safe(released,handlers[id],g) or "array-read" end
          why=evidence(old,g,k,p,removed,added,flags)
        end
        if why=="confirmed" then s.confirmed[slot]=true end
        local key=p.kind..":"..why
        events[key]=(events[key] or 0)+1
      end
    end
  end
  if next(events) then safe(self.log,"swarm evidence "..summary(events)) end
end
-- Local identity tokens are plain Lua tables. Lose continuity on a bad scan,
-- changed handler, reused index, death hook or an unexplained spawn callback.
-- A callback without a result key is useful only if every new slot is accounted for.
function View:spawnEvent(slot)
  self.birthCount=self.birthCount+1
  if slot then self.births[slot]=(self.births[slot] or 0)+1 else self.unkeyed=true end
end
function View:lost(slot) self.gone[slot]=true end
local function generations(self,s,history,refs,wid,now)
  local prev=self.history
  local continuous=prev and prev.wid==wid and now>prev.now and now-prev.now<.65
    and s.groups==1 and s.unknown==0 and prev.clean
  local added,matched=0,0
  local clean=s.groups==1 and s.unknown==0
  for id,g in pairs(history) do
    local old=prev and prev.groups[id]
    if g.bad or not g.name then clean=false end
    if not old or old.bad or old.name~=g.name then continuous=false end
  end
  for slot,r in pairs(refs) do
    local old=continuous and prev.groups[r.id].live[r.pk]
    local p=history[r.id].live[r.pk]
    if not old or self.gone[slot] or self.births[slot] or old.tid~=p.tid or old.kind~=p.kind then
      added=added+1
      if self.births[slot] then matched=matched+1 end
    end
  end
  local keyed=0
  for _ in pairs(self.births)do keyed=keyed+1 end
  -- Streaming by itself is not a birth. Only a real local SpawnParticle
  -- callback permits a new network birth. Never bootstrap the initial swarm.
  local certain=clean and continuous and (not self.unkeyed or
    (matched==keyed and self.birthCount==added))
  s.clean=clean
  for slot,r in pairs(refs) do
    local old=certain and prev.groups[r.id].live[r.pk]
    local p=history[r.id].live[r.pk]
    local same=old and old.tid==p.tid and old.kind==p.kind and not self.gone[slot] and not self.births[slot]
    p.life=same and old.life or {}
    r.life,r.tid=p.life,p.tid
    r.lost=self.gone[slot]
    local member=s.members[slot]
    member.life=p.life
    member.born=certain and not same and (self.births[slot]==1 or
       (self.unkeyed and not self.births[slot] and not old))
    -- A known transition is not a death. Expose only the prior local
    -- generation to the consumer that also saw the pre-spawn BP event.
    if old and self.gone[slot] and not self.unkeyed and self.births[slot]==1
        and old.kind==NIGHT and p.kind==NIGHT and old.tid==p.tid
        and member.born and old.life~=member.life then
      member.replaces=old.life
    elseif certain and not old and prev.queued and prev.queued[slot]
        and not self.unkeyed and not self.births[slot] and not self.gone[slot]
        and p.kind==NIGHT and prev.queued[slot].tid==p.tid then
      -- The new particle was queued last scan. Its key became active
      -- on this one. Keep the link for a single observation only.
      member.replaces=prev.queued[slot].life
    end
  end
  s.birthCount,s.changed= self.birthCount,added
  -- A particle can be born and immediately culled before ActiveParticles
  -- contains it. On the single follow-up allowed after a disputed index,
  -- check the free list once, independently of any death notification.
  if certain and not self.unkeyed and prev.queued then
    local flags
    for slot,q in pairs(prev.queued) do
      local g=history[q.id]
      if g and not self.births[slot] and (not g.live[q.pk] or q.reserved) then
        if flags==nil then flags=safe(released,self.handlers[q.id],g) or false end
        if type(flags)=="table" and flags[q.pk]=="free" then
          s.returned=s.returned or {}
          s.returned[slot]=q.life
        elseif q.reserved and type(flags)=="table" and g.live[q.pk] then
          -- An ordinary delayed replacement also needs a clean second
          -- free/unloaded read. The saved-rank proof stays independent.
          s.activated=s.activated or {}
          s.activated[slot]=q.life
        end
      end
    end
  end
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
      local ok,m,why,tid = pcall(sample,h,i,self.velocity)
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
  generations(self,s,history,refs,wid,now)
  inspect(self,s,handlers,history,wid,now)
  self.history.clean,self.history.queued=s.clean,s.queued
  self.pawnId=safe(address,pawn)
  if report then
    safe(self.log,string.format("swarm view groups=%d active=%d unloaded=%d free=%d partial=%s unknown=%d reasons=%s types=%s",
      s.groups,s.active,s.unloaded,s.free,tostring(partial),s.unknown,summary(reasons),summary(types))
      .." KillCounters="..table.concat(states,",").." covered="..covered.."/"..s.active)
  end
  self.refs,self.wid = refs,wid
  return s
end
function View.new(log)
  return setmetatable({log=log,refs={},nextLog=0,birthCount=0,births={},gone={}},View)
end
function View:scan(world,pawn,primary,now,velocity)
  self.velocity=velocity==true
  self.refs,self.wid = {},nil
  local report = now >= self.nextLog
  if report then self.nextLog = now+20 end
  local ok,s,why = pcall(collect,self,world,pawn,primary,report,now)
  self.births,self.gone,self.birthCount,self.unkeyed={},{},0,false
  if ok and s then self.origin=s.origin;return s end
  self.history=nil
  if not ok then
    self.handlers,self.cacheWorld = nil,nil
    why = "read failed"
  end
  if report then safe(self.log,"swarm view gap: "..why) end
  return nil,why
end
function View:sameLife(slot,stamp,afterCall)
  local r=self.refs[slot]
  return stamp~=nil and r~=nil and r.life==stamp and (afterCall or not self.gone[slot])
    and not self.unkeyed and not self.births[slot]
end

-- SwarmTemplates is the handler's local registration list. A world loaded
-- before night can have the real Night asset in memory and no entry yet.
local function registered(h)
  local list=h.SwarmTemplates
  local n=count(list)
  if n>1024 then return nil,"templates" end
  local template
  for i=1,n do
    if i>count(list) then return nil,"template-change" end
    local v=list[i]
    if type(v)=="userdata" then
      local kind=v:type()
      if kind=="RemoteUnrealParam" or kind=="LocalUnrealParam" then v=v:get() end
    end
    if not address(v) then return nil,"invalid-template" end
    if v:GetFName():ToString()==NIGHT then
      if template then return nil,"ambiguous" end
      template=v
    end
  end
  if n~=count(list) then return nil,"template-change" end
  return template
end

-- One existing, loaded asset only. Verify its full local identity and the
-- paused spawner in this exact world. Never load a path supplied by a peer,
-- edit handler arrays or start an independent clutch.
local function firstNight(wid)
  local obj=StaticFindObject(NIGHT_PATH)
  local id=address(obj)
  if not id then return nil,"asset not loaded" end
  if obj:GetFullName()~="VoyageSwarmTemplate "..NIGHT_PATH
      or obj:GetClass():GetFName():ToString()~="VoyageSwarmTemplate" or obj:GetFName():ToString()~=NIGHT then
    return nil,"wrong asset"
  end
  local found
  for _,o in pairs(FindAllOf("VoyageSwarmTemplate") or {}) do
    if address(o) and o:GetFName():ToString()==NIGHT then
      if found or address(o)~=id then return nil,"conflicting asset" end
      found=true
    end
  end
  if not found then return nil,"asset missing" end
  local actor
  for _,a in pairs(FindAllOf("BP_Night_Swarm_Spawner_C") or {}) do
    if safe(current,a,wid) then
      if actor or a:GetClass():GetFName():ToString()~="BP_Night_Swarm_Spawner_C" then return nil,"conflicting spawner" end
      actor=a
    end
  end
  local k=StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
  if actor and address(k) and k:K2_IsTimerPaused(actor,"SpawnEvent")==true then return obj end
  return nil,"spawner not paused"
end

-- This method is called on the game thread only, after processing this
-- frame's moves/removals. No references into a particle array survive SpawnParticle.
local function spawn(self,target,permit)
  if target.kind~=NIGHT or self.birthCount~=0 or not self.wid or not self.pawnId then return nil,"context" end
  local gi=FindFirstOf("VoyageGameInstance")
  if not address(gi) or gi:GetCurrentState():ToString()~="Playing" then return nil,"state" end
  local pc=FindFirstOf("VoyagePlayerController")
  if not address(pc) or address(pc:GetWorld())~=self.wid or address(pc.Pawn)~=self.pawnId
    or not (safe(function() return pc:IsLocalController() end)
       or safe(function() return pc:IsLocalPlayerController() end)) then return nil,"pawn" end
  local origin=position(pc.Pawn:K2_GetActorLocation())
  if not origin then return nil,"origin" end
  local function d(p) return (p.x-target.x)^2+(p.y-target.y)^2+(p.z-target.z)^2 end
  local tight=permit and permit.bound
  if d(origin)<(tight and 135 or 300)^2 or d(origin)>3200^2 then return nil,"range" end
  local h,hid=nil,nil
  for _,candidate in pairs(FindAllOf("VoyageSwarmHandler") or {})do
    local id=safe(current,candidate,self.wid)
    if id then
      if hid and id~=hid then return nil,"handlers" end
      h,hid=candidate,id
    end
  end
  if not h or not self.handlers[hid] or not self.history.clean then return nil,"handler" end
  local template,why=registered(h)
  if why then return nil,why end
  local first=not template
  if first then
    if not tight or permit.first~=true or next(tight) then return nil,"registration guard" end
    local ok,t,reason=pcall(firstNight,self.wid)
    if not ok or not t then return nil,"registration "..(reason or "read failed") end
    template=t
  end
  local tid=address(template)
  local n=count(h.ActiveParticles)
  if n>=180 then return nil,"capacity" end
  local active={}
  for i=1,n do
    local p=sample(h,i)
    if not p or active[p.pk] then return nil,"incomplete" end
    active[p.pk]=true
    if first and p.kind==NIGHT then return nil,"registration conflict" end
    if p.kind==NIGHT and d(p)<=190^2 then
      local slot=tostring(hid).."/"..tostring(p.pk)
      if not tight or not permit.bound[slot] or not self:sameLife(slot,permit.bound[slot]) then
        return nil,"nearby"
      end
    end
  end
  if n~=count(h.ActiveParticles) or current(h,self.wid)~=hid then return nil,"changed" end
  -- From this point onward any failure is indeterminate. Never call again
  -- for the same birth, including on a lost reply or a duplicate packet.
  local k=h:SpawnParticle({SwarmTemplate=template,Location={X=target.x,Y=target.y,Z=target.z},
    Velocity={X=0,Y=0,Z=0},Rotation={X=0,Y=0,Z=0,W=1.0},
    SelectedVolumeID=-1,bDestroyOnUnload=true,bSleeping=false})
  if not finite(k) or k<0 or k>999999 or k%1~=0 or active[k] then return nil,"uncertain" end
  local slot=tostring(hid).."/"..tostring(k)
  -- Some handlers fill a recycled index one tick later. The first read is
  -- diagnostic only. An independent subsequent clean scan is mandatory.
  local initial=safe(function()
    local p=particle(h,k)
    return p and identify(p)==NIGHT and address(p.SwarmTemplate)==tid and d(position(p.Location))<=190^2
  end)
  return {slot=slot,tid=tid,initial=initial==true,first=first}
end
function View:spawnNight(target,permit)
  local ok,r,why=pcall(spawn,self,target,permit)
  if not ok then return nil,"uncertain" end
  return r,why
end
function View:birthMatches(candidate,member)
  local r=self.refs[candidate.slot]
  return member and member.born and member.kind==NIGHT and r and not r.lost and r.tid==candidate.tid
    and self:sameLife(candidate.slot,member.life)
    and (not candidate.first or safe(function() return address(registered(r.h))==candidate.tid end)==true)
end
function View:water(slot,stamp)
  if not self:sameLife(slot,stamp) then return end
  return safe(function()
    local r=self.refs[slot]
    if r.kind~=NIGHT or r.lost or current(r.h,self.wid)~=r.id or keyAt(r.h.ActiveParticles,r.idx)~=r.pk then return end
    local p=particle(r.h,r.pk)
    if not p or identify(p)~=NIGHT or address(p.SwarmTemplate)~=r.tid or p.bSleeping~=false
        or p.bDestroyOnUnload~=false then return end
    local area=p.SelectedVolumeID
    if type(area)=="number" and area%1==0 and area>=0 and area<=1000000 then return area end
  end)
end
local function checked(self,slot,kind,remove,x,y,z,stamp,step,velocity,mate,origin,initial,area,approach,note)
  local r = self.refs[slot]
  local q=r and r.frameNote
  if q and not q.bad then
    -- An intervening command, including a duplicate attempt in the same
    -- frame, must never pass for an independent observation.
    if q.index~=r.idx or r.lost or q.writing then q.bad=true
    elseif q~=note or q.life~=stamp or not origin or not velocity or approach
        or not q.second and (q.frame<1 or q.frame>2 or q.entered==q.frame) then
      q.bad,q.interrupted=true,not q.second and q.output~=nil
    else q.entered=q.frame end
  end
  if not r or r.kind ~= kind or current(r.h,self.wid) ~= r.id then return false end
  if stamp and not self:sameLife(slot,stamp) then return false end
  if keyAt(r.h.ActiveParticles,r.idx) ~= r.pk then
    -- A preceding removal in this tick can compact the list. Locate only
    -- the exact stamped key. Never take the new occupant of the old index.
    if not stamp then return false end
    local a=r.h.ActiveParticles
    local n=count(a)
    if n>LIMIT then return false end
    local found
    for i=1,n do
      if keyAt(a,i)==r.pk then if found then return false end;found=i end
    end
    if not found or count(a)~=n then return false end
    r.idx=found
  end
  local p = particle(r.h,r.pk)
  if not p or identify(p) ~= kind then return false end
  if stamp and address(p.SwarmTemplate)~=r.tid then return false end
  if remove then
    self.refs[slot] = nil
    local history=self.history and self.history.groups[r.id]
    if history then history.localRemoval=true end
    return r.h:KillParticle(r.pk) ~= false
  end
  if not (finite(x) and finite(y) and finite(z)) then return false end
  local l = position(p.Location)
  if not l then return false end
  if q and not q.bad then
    if q.index~=r.idx or r.lost then q.bad=true
    elseif q.frame==2 and not q.second then q.second=l end
  end
  local dx,dy,dz = x-l.x,y-l.y,z-l.z
  local dist = math.sqrt(dx*dx+dy*dy+dz*dz)
  local v = p.Velocity
  if not position(v) then return false end
  if initial then
    if not stamp or kind~=NIGHT or r.lost or area==nil or p.SelectedVolumeID~=area or p.bSleeping~=false or p.bDestroyOnUnload~=false
        or (l.x-initial.x)^2+(l.y-initial.y)^2+(l.z-initial.z)^2>1
        or not Motion.arrival(l,{x=x,y=y,z=z},velocity,self.origin,mate) then return false end
    local loc=p.Location
    loc.X,loc.Y,loc.Z=x,y,z
    v.X,v.Y,v.Z=velocity.x,velocity.y,velocity.z
    return true
  end
  if velocity or approach then
    if not stamp or kind~=NIGHT then return false end
    local at,speed
    if approach then
      if origin then
        if r.lost or p.bSleeping~=false then return false end
        at=Motion.shortfall(l,{x=x,y=y,z=z},step,origin,mate,approach.from,approach.step,approach.elapsed)
        if not at then return false end
        local loc=p.Location
        loc.X,loc.Y,loc.Z=at.x,at.y,at.z
        return true
      end
      if r.lost or p.bSleeping~=false or (l.x-approach.x)^2+(l.y-approach.y)^2+(l.z-approach.z)^2>1 then return false end
      at,speed=Motion.approach(l,{x=x,y=y,z=z},step,self.origin,mate)
    else
      if q and q.second then q.retry=true end
      at,speed=Motion.step(l,{x=x,y=y,z=z},step,velocity,origin or self.origin,mate,origin~=nil)
    end
    if not at then return false end
    if q and q.second then q.writing=true end
    local loc=p.Location
    loc.X,loc.Y,loc.Z=at.x,at.y,at.z
    v.X,v.Y,v.Z=speed.x,speed.y,speed.z
    -- One-frame movement gate. The native Night update clears this itself.
    if origin then p.bSleeping=true end
    if q and not q.bad then
      if q.second then q.wrote,q.writing=true,nil
      else q.input,q.output,q.origin=l,at,origin end
    end
    return true
  end
  -- Only a particle created by this guest for a verified host birth can
  -- receive a small direct correction. During contact the game owns motion
  -- and collision. Never jump an enemy into the local player's capsule.
  local o=self.origin
  -- Once the same stamped Night has diverged at a quay, an under-water
  -- copy can remain below the ledge. Correct height as well as speed
  -- in small steps only when both endpoints are well outside combat.
  -- Keep the normal gain for ordinary motion. Applying a stronger gain to
  -- small errors makes a fast-moving target oscillate near a ramp.
  local far = stamp and dist>115 and o and (l.x-o.x)^2+(l.y-o.y)^2+(l.z-o.z)^2>650^2
      and (x-o.x)^2+(y-o.y)^2+(z-o.z)^2>650^2
  if stamp and kind==NIGHT and step and step>.02 and step<.4 and o
     and dist>18 and ((dist<570 and math.abs(dz)<200) or (far and dist<710 and math.abs(dz)<620))
     and (l.x-o.x)^2+(l.y-o.y)^2+(l.z-o.z)^2>255^2
     and (x-o.x)^2+(y-o.y)^2+(z-o.z)^2>225^2 then
    local f=math.min(far and .76 or .52,math.min(70,step*(far and 660 or 480))/dist)
    local at=p.Location
    at.X,at.Y,at.Z=l.x+dx*f,l.y+dy*f,l.z+dz*f
    dx,dy,dz,dist=dx*(1-f),dy*(1-f),dz*(1-f),dist*(1-f)
  end
  local gain = (stamp and step) and 1/math.max(.14,math.min(.28,step)) or 6
  local scale = dist > MAX_SPEED/gain and MAX_SPEED/dist or gain
  v.X,v.Y,v.Z = dx*scale,dy*scale,dz*scale
  return true
end
function View:arrive(slot,stamp,initial,p,velocity,mate,area)
  if not initial or not p or not stamp or not velocity or not mate then return false end
  return safe(checked,self,slot,NIGHT,false,p.x,p.y,p.z,stamp,nil,velocity,mate,nil,initial,area)==true
end
function View:move(slot,kind,x,y,z,stamp,step)
  return safe(checked,self,slot,kind,false,x,y,z,stamp,step) == true
end
function View:frameOrigin(world,pawn)
  if self.wid and address(world)==self.wid and address(pawn) and address(pawn:GetWorld())==self.wid then
    return position(pawn:K2_GetActorLocation())
  end
end
function View:drive(slot,stamp,p,step,velocity,mate,origin,note)
  if not stamp or not velocity then return false end
  return safe(checked,self,slot,NIGHT,false,p.x,p.y,p.z,stamp,step,velocity,mate,origin,nil,nil,nil,note)==true
end
function View:approach(slot,stamp,from,p,step,mate)
  if not stamp or not from or not p then return false end
  return safe(checked,self,slot,NIGHT,false,p.x,p.y,p.z,stamp,step,nil,mate,nil,nil,nil,from)==true
end
function View:shortfall(slot,stamp,from,p,step,elapsed,dt,mate,origin)
  if not stamp or not from or not p or not origin then return false end
  local track={from=from,step=step,elapsed=elapsed}
  return safe(checked,self,slot,NIGHT,false,p.x,p.y,p.z,stamp,dt,nil,mate,origin,nil,nil,track)==true
end
function View:remove(slot,kind,stamp)
  return safe(checked,self,slot,kind,true,nil,nil,nil,stamp) == true
end
return View

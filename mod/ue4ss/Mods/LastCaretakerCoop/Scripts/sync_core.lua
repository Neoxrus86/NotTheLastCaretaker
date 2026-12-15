-- The Last Caretaker Co-op - unofficial multiplayer mod, MIT license
-- World synchronization core. No Unreal calls here: everything goes through `api`, so it can be tested outside the game.
-- Messages (fields separated by TAB):
--   D id label [native stamp] [world mark signature]  removed / confirmed recycler input
--   N id class x y z p y r items [host slot ID on replay] [simple output flags] [native stamp]
--   M id x y z p y r frame held [release|snapshot] [L|V] [weld] [mark or native stamp]
--   m7 G/A/B/R world mark id ...    item grip claim / acceptance / busy / resample
--   m7 N world id                   exact N mapping exists
--   m7 W/K world id mark ...        observed barge weld at birth or release / native readback
--   m7 P/T world mark id seq flags  settled static hand release / native readback
--   m7 J world mark id stamp support flags seq   read-only support comparison
--   m7 X world id basis label       read-only check of a recent guest removal after reconnect
--   S key value                      state of a light / module / door / switch
--   V door 0..1                      door position while it is dragged
--   L lever value rest               lever position      O lever 0|1   the button really fired
--   H socket cable                   cable held by hand  C socket other|-|~  connected / disconnected
--   K platform distance              elevator position
--   i / b                            containers / boats: see boxes.lua and boats.lua
--   R socket                         cable removed       T socket x,y,z;...  cable shape
--   b7 B/Q/A                         confirm a guest return to the original berth
--   y7 L/A/D/V/F                     recheck a missing final mooring removal
--   Q                                ask for the current situation
local Cargo = require("cargo")
local D = require("coop_diag")
local Restore = require("restore_ids")
local MooringLength = require("mooring_length")
local MooringRecovery = require("mooring_recovery")
local C = {}
C.__index = C
local BURST, DESTROY_DELAY, SPAWN_DELAY, QUIET, LEVER_SPEED = 25, 0.5, 0.4, 1.5, 3.0

function C.new(api, tag)
  return setmetatable({
    api = api, tag = tag, connected = false, itemBreaks = 0, cargo = Cargo.new(), berth = MooringLength.new(),
    mooringRecovery = MooringRecovery.new(),
    items = {}, l2n = {}, n2l = {}, tomb = {}, tombIds = {}, spawned = {}, quietDestroy = {},
    endQ = {}, newQ = {}, localBirth = {}, remoteQ = {}, uncertainSpawn = {}, states = {}, order = {}, idx = 0, shared = {},
    nextSpawnTry = 0, lastMove = 0, trail = {},
    doors = {}, posShared = {}, posT = {}, plats = {}, platShared = {}, movers = {}, seen = {}, modNewQ = {}, modEndQ = {}, modOwn = {}, modTomb = {}, modRemote = {}, modQuiet = {}, deferred = {}, levers = {}, levShared = {}, active = {}, nextShape = 0, baseline = {}, hand = nil, remoteHand = nil, handTry = 0, hasCable = {}, newTries = {}, socks = {}, sockOrder = {}, sockIdx = 0, links = {}, linkTry = {}, nextLink = 0, applied = {}
  }, C)
end

function C:net(pid) return self.l2n[pid] or pid end
function C:loc(net) return self.n2l[net] or net end
function C:send(...)
  if self.connected then self.api.send(table.concat({ ... }, "\t")) end
end

local RT = math.mininteger
local function idParts(pid)
  local v = math.tointeger(tonumber(pid))
  if v and v < 0 then
    local n = v - RT
    return n >> 24, n & 0xFFFFFF
  end
end
C.idParts = idParts
function C:note(pid)
  self.seen[pid] = true
  local g, n = idParts(pid)
  if g and n > (self.baseline[g] or -1) then self.baseline[g] = n end
end
function C:trusted(pid)
  if self.cargo.late[pid] and rawequal(self.cargo.late[pid],self.items[pid]) then return true end
  local g, n = idParts(pid)
  if not g then return true end
  local b = self.baseline[g]
  return b == nil or n <= b
end

function C:allow(key, max)
  local now, a = self.api.now(), self.applied[key]
  if not a or now - a.t > 5 then
    self.applied[key] = { t = now, n = 1 }
    return true
  end
  a.n = a.n + 1
  if a.n == (max or 4) + 1 then self.api.log("too many commands, postponed: " .. key) end
  return a.n <= (max or 4)
end
function C:apply(key, s, v)
  if s.h.up then
    local mine = self.api.get(s.h)
    if mine and mine > v then
      self.shared[key], s.last = mine, mine
      if self:allow("U" .. key, 4) then self:send("S", key, mine) end
      return
    end
  end
  s.quiet = self.api.now() + QUIET
  s.last = v
  self.deferred[key] = nil
  if self.api.get(s.h) ~= v then
    if self:allow(key, 12) then self.api.set(s.h, v) else self.deferred[key] = self.api.now() + 2 end
  end
end
function C:tickDeferred(now)
  for key, t in pairs(self.deferred) do
    if now >= t then
      local s, want = self.states[key], self.shared[key]
      if not s or want == nil then self.deferred[key] = nil else
        s.quiet = now + QUIET
        s.last = want
        self.deferred[key] = nil
        if self.api.get(s.h) ~= want then
          self.applied[key] = nil
          self.api.set(s.h, want)
        end
      end
    end
  end
end
function C:tombMatch(pid, h, net)
  local t = self.tomb[net]
  if not t then return false end
  if self.api.cargoWorld then
    -- Bind a deletion to the *original* identity before the item leaves.
    -- A later BeginPlay may be holding a different actor with the same
    -- number, or a formerly missing secondary ID may now be available.
    local e=self.tombIds[net]
    local w=self.api.cargoWorld()
    if not e or e.unverified or not e.stamp or not w or e.w and e.w~=w or e.pid~=pid or self:loc(net)~=pid
        or e.stamp~=self.cargo.identity[pid] or self.cargo:occupied(self,pid,h)
        or not self.api.itemCurrent or not self.api.itemCurrent(h,pid)
        or t~=true and self.api.label(h)~=t then
      self.cargo:notice(self,"delete replay busy or changed",pid)
      return false
    end
    return true
  end
  if t == true or not idParts(pid) then return true end
  local l = self.api.label(h)
  return not l or l == t
end

function C:itemBegin(pid, h, isNew, policy)
  self.endQ[pid] = nil
  self.items[pid] = h
  -- A streamed saved actor can be reported as new by BeginPlay. Its
  -- initial scan is stronger evidence than that flag. Conversely a new
  -- allocation can reuse a raw ID named in an earlier host snapshot.
  local fresh = isNew and not self.seen[pid] and not self.l2n[pid]
  if fresh then
    self.localBirth[pid] = true
    if policy=="block" or self.api.privateLoot and self.api.privateLoot(h) then
      self.cargo.blocked[pid]=policy=="block" and "reserved output" or "private loot"
    elseif policy=="defer" then self.cargo.deferred[pid]=h end
    if self.cargo.blocked[pid] then D.add("cargo","birth_blocked")
    elseif self.cargo.deferred[pid] then D.add("cargo","birth_deferred")
    else D.add("cargo","birth_ready") end
  end
  if not self.cargo.blocked[pid] and (self.l2n[pid] or self.seen[pid] and not self.localBirth[pid])
      and self:tombMatch(pid, h, self:net(pid)) then
    self.quietDestroy[pid] = true
    self.api.destroy(h)
    return
  end
  if fresh and not (self.cargo.deferred[pid] or self.cargo.blocked[pid]) then
    self.newQ[pid] = self.api.now() + SPAWN_DELAY
  end
end

function C:itemEnd(pid, reason, label)
  local owned=self.items[pid] and not self.tomb[self:net(pid)]
    and self.cargo:known(self,pid,self:net(pid)) and not self.cargo.yielding[pid]
  local proof=owned and reason==0 and not self.quietDestroy[pid] and self.cargo:removalProof(self,pid,label)
  local hand=self.cargo.turns[pid] or self.cargo.incoming[pid]
  if hand or self.quietDestroy[pid] or reason==0 and owned and not self.newQ[pid] then
    local item,n=Cargo.traceItem(hand and hand.sig or label)
    local why=type(reason)=="number" and reason>=0 and reason<=255 and math.tointeger(reason) or -1
    D.event("cargo","endplay",D.ref(self.l2n[pid] or pid),D.ref(pid),hand and D.ref(hand.mark) or 0,
      why,self.quietDestroy[pid] and 1 or self.newQ[pid] and 2 or owned and 3 or 0,item,n,proof and 1 or 0)
  else D.add("cargo","end_other") end
  self.cargo:forget(self, pid)
  self.newTries[pid]=nil
  self.items[pid] = nil
  if reason ~= 0 then self.newQ[pid], self.quietDestroy[pid] = nil, nil; return end
  if self.quietDestroy[pid] then self.quietDestroy[pid] = nil; return end
  if self.newQ[pid] then self.newQ[pid] = nil; return end
  if not owned then return end
  self.endQ[pid] = { t = self.api.now() + DESTROY_DELAY, label = label or "",proof=proof,
    id=self:net(pid),link=self.itemBreaks,
    stamp=self.cargo.identity[pid],w=self.api.cargoWorld and self.api.cargoWorld() }
end

function C:sendSpawn(n, r, source)
  local stamp=source and self.api.cargoWorld and self.cargo.identity[source]
  if stamp then
    -- Host snapshots can rekey an existing guest actor. Preserve the
    -- host actor's own second ID even when its network name starts in C.
    self:send("N",n,r.class,r.x,r.y,r.z,r.p,r.w,r.r,r.items,source,r.flags or "",stamp)
  elseif r.flags~=nil then
    self:send("N",n,r.class,r.x,r.y,r.z,r.p,r.w,r.r,r.items,source or "",r.flags)
  else
    self:send("N", n, r.class, r.x, r.y, r.z, r.p, r.w, r.r, r.items, source)
  end
end

function C:flushItems(now)
  local due = {}
  local removals = {}
  for pid, e in pairs(self.endQ) do
    if now >= e.t then due[#due + 1] = pid; removals[pid] = e end
  end
  for _, pid in ipairs(due) do self.endQ[pid] = nil end
  if #due > BURST then
    D.add("cargo","mass_ignored",#due)
    self.api.log("ignored " .. #due .. " mass removals (loading?)")
  else
    for _, pid in ipairs(due) do
      local n = self:net(pid)
      local entry=removals[pid]
      if self.api.cargoWorld and (entry.id~=n or self:loc(n)~=pid or self.items[pid]
          or self.cargo.blocked[pid] or self.cargo.identity[pid]~=entry.stamp
          or n~=pid and self.spawned[n]~=pid) then
        self.cargo:notice(self,"delete cancelled, registration changed",pid)
      else
        local stamp=self.api.cargoWorld and n==pid and entry.stamp or nil
        self.tomb[n] = entry.label ~= "" and entry.label or true
        -- The world adapter does not tick this queue while disconnected.
        -- An old guest event may first mature after the next handshake.
        local uncertain=self.api.cargoWorld and self.tag=="C" and (not entry.w or entry.link~=self.itemBreaks)
        if self.api.cargoWorld then self.tombIds[n]={pid=pid,stamp=entry.stamp,w=entry.w,unverified=uncertain} end
        self.spawned[n] = nil
        local w=self.api.cargoWorld and self.api.cargoWorld()
        local tracked=self.cargo:watchDelete(self,pid,n,entry,entry.t-DESTROY_DELAY,now)
        if uncertain then
          D.event("cargo","delete",D.ref(n),D.ref(pid),0,11,0)
          if not tracked then self.cargo:deleteConflict(self,pid) end
        elseif not self.api.cargoWorld or w and (not entry.w or entry.w==w) and (n~=pid or stamp) then
          self.cargo:sendRemoval(self,pid,n,entry.label,stamp,entry.proof)
        end
      end
    end
  end
  for pid, t in pairs(self.newQ) do
    if now >= t then
      self.newQ[pid] = nil
      local h = self.items[pid]
      local rec = h and not self.cargo.blocked[pid] and self.api.describe(h)
      if rec and self.api.itemCurrent and not self.api.itemCurrent(h,pid) then rec=nil end
      local tries = (self.newTries[pid] or 0) + 1
      self.newTries[pid] = tries
      if h and not rec and not self.cargo.blocked[pid] then
        if tries < 10 then self.newQ[pid] = now + SPAWN_DELAY
        else
          self.cargo:notice(self,"new item cannot be described",pid)
          if self.localBirth[pid] and rawequal(self.items[pid],h) then self.cargo.deferred[pid]=h end
        end
      end
      if rec and self.api.privateDrop and not self.cargo:occupied(self,pid,h) and not self.cargo.touched[pid]
          and self.api.privateDrop(h,rec,now) then
        self.cargo.blocked[pid]="private drop"
        D.add("cargo","birth_private")
      elseif rec and rawequal(self.items[pid],h) and not self.l2n[pid]
          and not self.tomb[self.tag..pid] and not self.n2l[self.tag..pid] then
        local n = self.tag .. pid
        self.l2n[pid] = n
        self.n2l[n] = pid
        self.spawned[n] = pid
        self.newTries[pid]=nil
        self.cargo:publish(self,pid,h,n,rec,now)
      end
    end
  end
end

function C:trySpawn(n, r)
  if self.tomb[n] or self.n2l[n] or self.uncertainSpawn[n] then return true end
  if r.source then
    local a=self.items[r.source]
    if a and (self.seen[r.source] or self.api.cargoWorld and not self.localBirth[r.source]
        and not self.l2n[r.source]) then
      local function refuse(reason)
        self.cargo:notice(self,reason,r.source)
        self.uncertainSpawn[n]=true
        return true
      end
      if self.cargo.blocked[r.source] or self.api.itemCurrent and not self.api.itemCurrent(a,r.source) then
        return refuse("saved item changed")
      end
      if self.api.cargoWorld and (not r.stamp or self.cargo.identity[r.source]~=r.stamp
          or not self.api.itemBasis or self.api.itemBasis(a,r.source)~=r.stamp) then
        return refuse("saved item identity mismatch")
      end
      if not self.seen[r.source] then
        -- A late level actor is not a reason to create a second body.
        -- Restore still performs its own independent final checks.
        local sig=Cargo.signature(self.api.describe(a))
        if not sig or sig~=Cargo.signature({class=r.class,items=r.payload,flags=r.flags})
            or not self.api.savedItem or not self.api.savedItem(a,r.source,r)
            or not rawequal(self.items[r.source],a) then return refuse("late saved item changed") end
        self.cargo.late[r.source],self.seen[r.source]=a,true
      end
    end
    if self.api.cargoWorld and r.flags==nil and self.seen[r.source] and self.items[r.source]
        and self.cargo:occupied(self,r.source,self.items[r.source]) then
      -- An ordinary saved item can be in the guest's native hand as Q
      -- arrives. Retain the original offer for the existing Restore check
      -- after drop. Never create a second copy or remap a busy body here.
      r.holdUntil=r.holdUntil or self.api.now()+28
      if self.api.now()<r.holdUntil then
        self.cargo:notice(self,"waiting for saved item release",r.source)
        return false
      end
      self.cargo:notice(self,"saved item still held",r.source)
      self.uncertainSpawn[n]=true
      return true
    end
    local handled=Restore.item(self,n,r)
    if handled~=nil then
      if handled then
        local item,qty=Cargo.traceItem(r.payload)
        D.event("cargo","map",D.ref(n),D.ref(r.source),self.n2l[n]==r.source and 3 or 4,item,qty,
          self.connected and 1 or 0)
      end
      if handled then self.cargo:ackSpawn(self,n) end
      return handled
    end
  end
  if not self.cargo:prepare(self, n, r, self.api.now()) then return false end
  if not self.api.canSpawn(r) then return false end
  -- Once creation starts a nil result may mean the actor already exists.
  -- Do not create a second copy on a later snapshot in the same world.
  self.uncertainSpawn[n] = true
  local pid, h = self.api.spawn(r)
  if not pid and h == "assets-pending" then
    self.uncertainSpawn[n] = nil
    r.tries = (r.tries or 0) + 1
    if r.tries < 6 then return false end
    self.cargo:notice(self,"replica assets unavailable",n)
  end
  if not pid then
    if Cargo.validId(n,true) then D.event("cargo","map",D.ref(n),0,5,0,0,self.connected and 1 or 0) end
    return true
  end
  if self.items[pid] or self.l2n[pid] or self.endQ[pid] or self.n2l[n] or self.tomb[n] then
    self.cargo:notice(self,"replica identity conflict",n)
    return true
  end
  self.uncertainSpawn[n] = nil
  self.l2n[pid] = n
  self.n2l[n] = pid
  self.items[pid] = h
  self.newQ[pid] = nil
  self.spawned[n] = pid
  local item,qty=Cargo.traceItem(r.payload)
  D.event("cargo","map",D.ref(n),D.ref(pid),2,item,qty,self.connected and 1 or 0)
  self.cargo.deck:birth(self,n,pid,h,r,false)
  self.cargo:ackSpawn(self,n)
  return true
end

function C:moves(now)
  if now - self.lastMove < 0.04 then return end
  self.lastMove = now
  local pid, h = self.api.grabbed()
  local changed=self.held~=pid
  if self.held and self.held~=pid then self.cargo:unheld(self,self.held) end
  self.held = pid
  for p in pairs(self.cargo.yielding) do
    if p~=pid and not self.cargo:occupied(self,p,self.items[p]) then self.cargo:unheld(self,p) end
  end
  if pid and h and (not self.api.cargoWorld or not self.items[pid] or self.api.cargoWorld()) then
    -- A witnessed fresh runtime birth outside the publication radius may
    -- become relevant much later. Only its own real hand can promote it.
    local a=self.cargo.deferred[pid]
    if a and (changed or not self.newTries[pid]) and rawequal(self.items[pid],a) and self.localBirth[pid]
        and not (self.l2n[pid] or self.newQ[pid] or self.endQ[pid] or self.cargo.blocked[pid])
        and self.api.itemCurrent and self.api.itemCurrent(a,pid) then
      self.cargo.deferred[pid],self.newQ[pid],self.newTries[pid]=nil,now,nil
      self.cargo:notice(self,"new item in hand",pid)
    end
    self.cargo:grab(self, pid, now)
  end
  for p, t in pairs(self.trail) do
    local it = self.items[p] or self.movers[p]
    if now > t or not it then
      self.trail[p], self.cargo.follow[p] = nil,nil
      self.cargo.sent[p], self.cargo.localUntil[p], self.cargo.anchor[p] = nil, nil, nil
    elseif not self.newQ[p] and not self.cargo.yielding[p]
       and (self.cargo:known(self,p,self:net(p)) or self.cargo.turns[p] and self.cargo.localUntil[p])
       and (not self.cargo.follow[p] or now>=self.cargo.follow[p].at) then
      local r = self.api.pose(it)
      if r then self.cargo:transmit(self, p, r, now) end
    end
  end
end

function C:moverAdd(key, h) self.movers[key] = h end
function C:moverRemove(key) self.cargo:forget(self, key); self.movers[key] = nil end

function C:modNew(key) self.modNewQ[key] = self.api.now() + 0.5 end
function C:modEnd(key, reason)
  self.modNewQ[key] = nil
  if reason ~= 0 then return end
  if self.modQuiet[key] then
    self.modQuiet[key] = nil
    return
  end
  self.modEndQ[key] = self.api.now() + 0.4
end
function C:modBegin(key, h)
  self.modEndQ[key] = nil
  self.modRemote[key] = nil
  if self.modTomb[key] then
    self.modQuiet[key] = true
    self.api.destroy(h)
    return true
  end
end
function C:sendMod(key)
  local h = self.movers[key]
  local r = h and self.api.modDescribe and self.api.modDescribe(h)
  if r then self:send("u", key, r.class, r.x, r.y, r.z, r.p, r.w, r.r, r.f or "") end
  return r ~= nil
end
function C:tickMods(now)
  for key, t in pairs(self.modNewQ) do
    if now >= t then
      self.modNewQ[key] = nil
      if self:sendMod(key) then self.modOwn[key] = true end
    end
  end
  local due = {}
  for key, t in pairs(self.modEndQ) do if now >= t then due[#due + 1] = key end end
  for _, key in ipairs(due) do
    self.modEndQ[key] = nil
    if #due <= 10 then
      self.modTomb[key] = true
      self.modOwn[key] = nil
      self:send("x", key)
    end
  end
  if now >= (self.nextMod or 0) then
    self.nextMod = now + 0.5
    for key, r in pairs(self.modRemote) do
      if self.movers[key] or self.modTomb[key] then self.modRemote[key] = nil
      elseif self.api.canSpawn(r) then
        self.modRemote[key] = nil
        self.api.modSpawn(key, r)
      end
    end
  end
end

function C:stateAdd(key, h)
  local s = self.states[key]
  if s then
    s.h = h
  else
    s = { h = h, quiet = 0 }
    self.states[key] = s
    if not self.inOrder then self.inOrder = {} end
    if not self.inOrder[key] then
      self.inOrder[key] = true
      self.order[#self.order + 1] = key
    end
  end
  local want = self.shared[key]
  if want ~= nil then
    self:apply(key, s, want)
  else
    s.last = self.api.get(h)
  end
end

function C:stateRemove(key) self.states[key] = nil end

function C:poll(budget, now)
  for _ = 1, math.min(budget, #self.order) do
    if #self.order == 0 then return end
    if self.idx >= #self.order then self.idx = 0 end
    self.idx = self.idx + 1
    local key = self.order[self.idx]
    local s = self.states[key]
    if not s then
      self.inOrder[key] = nil
      self.order[self.idx] = self.order[#self.order]
      self.order[#self.order] = nil
      self.idx = self.idx - 1
    else
      local v = self.api.get(s.h)
      if v ~= nil and s.last == nil then s.last = v end
      if v ~= nil and v ~= s.last then
        s.last = v
        local want = self.shared[key]
        if now < s.quiet and s.h.hold and want ~= nil and v ~= want then

          if self:allow("H" .. key, 6) then
            self.api.set(s.h, want)
            s.last = want
          end
        elseif now >= s.quiet then
          self.shared[key] = v
          self:send("S", key, v)
        end
      end
    end
  end
end

function C:doorAdd(key, h)
  self.doors[key] = { h = h, last = self.api.doorPos(h), quiet = 0, next = 0 }
  if self.posShared[key] then
    self.doors[key].target = self.posShared[key]
  end
end
function C:doorRemove(key) self.doors[key] = nil end
function C:tickDoors(now)
  for key, d in pairs(self.doors) do
    local p = self.api.doorPos(d.h)
    if p then
      if d.target then

        local diff = d.target - p
        if math.abs(diff) < 0.004 or (d.lastSet and math.abs(p - d.lastSet) > 0.2) then

          if math.abs(diff) < 0.004 and p ~= d.target then self.api.setDoorPos(d.h, d.target) end
          d.target, d.lastSet, d.quiet = nil, nil, now + 0.6
          d.last = self.api.doorPos(d.h)
        else
          local n = p + diff * 0.45
          if math.abs(d.target - n) < 0.01 then n = d.target end
          self.api.setDoorPos(d.h, n)
          d.lastSet, d.last, d.quiet = n, n, now + 0.6
        end
      elseif not d.last then
        d.last = p
      elseif math.abs(p - d.last) > 0.004 or (p ~= d.last and (p <= 0 or p >= 1)) then
        if now < d.quiet then
          d.last = p
        elseif now >= d.next then
          d.last, d.next = p, now + 0.06
          self.posShared[key] = p
          self:send("V", key, string.format("%.4f", p))
        end
      end
    end
  end
end
function C:recentPos(key)
  local t = self.posT[key]
  return t and self.api.now() - t < 2
end

function C:platAdd(key, h)
  local p = self.api.platPos(h)
  self.plats[key] = { h = h, last = p, seen = p, quiet = 0, next = 0, target = self.platShared[key], got = 0, rate = 0 }
end
function C:platRemove(key) self.plats[key] = nil end
function C:tickPlats(now, moving)
  for key, d in pairs(self.plats) do
    local p = (d.target or not moving) and self.api.platPos(d.h)
    if p then
      local dt = math.min(0.2, math.max(0, now - (d.t or now - 0.02)))
      d.t = now
      if d.target then

        local age = now - d.got
        local goal = age < 0.25 and d.target + d.rate * (age - 0.15) or d.target
        local diff = goal - p
        local own = d.set and math.abs(p - d.set) > 1.5
        if math.abs(diff) < 1 and age >= 0.25 then
          if age > 0.5 then d.target, d.set = nil, nil end
        elseif own and math.abs(diff) < 250 and diff * (p - d.set) > 0 then

        else

          local going = age < 0.25 and d.rate ~= 0
          local v = (going and d.rate or 0) + diff * 4
          if not going and math.abs(v) < 20 then v = diff > 0 and 20 or -20 end
          local move = v * dt
          local n
          if math.abs(diff) > 3000 or (not going and math.abs(move) >= math.abs(diff)) then n = goal else n = p + move end
          self.api.setPlat(d.h, n)
          p = self.api.platPos(d.h) or n
        end
        d.set, d.last, d.quiet = p, p, now + 0.8
      elseif now < d.quiet or d.last == nil then
        d.last = p
      elseif (math.abs(p - d.last) > 1 or (d.stop and math.abs(p - d.last) > 0.01)) and now >= d.next then
        d.last, d.next, d.stop = p, now + 0.08, now + 0.1
        self.platShared[key] = p
        self:send("K", key, string.format("%.2f", p))
      elseif d.stop and now >= d.stop then
        d.stop = nil
        self:send("K", key, string.format("%.2f", p))
      end
    end
  end
end

function C:leverAdd(key, h)
  local v, r = self.api.lever(h)
  local l = { h = h, v = v, r = r, quiet = 0, next = 0, on = self.api.leverOn(h), onQuiet = 0 }
  self.levers[key] = l
  local s = self.levShared[key]
  if s then
    l.v, l.r, l.quiet = s.v, s.r, self.api.now() + 0.6
    self.api.setLever(h, s.v, s.r)
  end
end
function C:leverRemove(key) self.levers[key] = nil end
function C:tickLevers(now)
  for key, l in pairs(self.levers) do
    local on = self.api.leverOn(l.h)
    if on ~= nil and on ~= l.on then
      l.on = on
      if now >= l.onQuiet then self:send("O", key, on and "1" or "0") end
    end
    local v, r = self.api.lever(l.h)
    if v and l.target then
      local d = l.target - v
      local step = LEVER_SPEED * math.min(0.1, math.max(0.02, now - (l.t or now - 0.04)))
      l.t = now
      v = math.abs(d) <= step and l.target or v + (d > 0 and step or -step)
      self.api.setLever(l.h, v, l.target)
      l.v, l.r, l.quiet = v, l.target, now + 0.6
      if v == l.target then l.target, l.t = nil, nil end
    elseif v then
      if now < l.quiet or l.v == nil then
        l.v, l.r = v, r
      elseif now >= l.next and (math.abs(v - l.v) > 0.01 or math.abs(r - l.r) > 0.01) then
        l.v, l.r, l.next = v, r, now + 0.06
        self.levShared[key] = { v = v, r = r }
        self:send("L", key, string.format("%.3f", v), string.format("%.3f", r))
      end
    end
  end
end

-- Both ends can be far from the world's origin. Bound the polyline relative
-- to its own length, including intermediate points, before sending or writing it.
function C.cableShape(pts, len)
  if type(len) ~= "number" or not (len > 1 and len < 100000) or #pts < 2 or #pts > 400 then return false end
  local left = 2 * len + 350
  for i, p in ipairs(pts) do
    for j = 1, 3 do
      if type(p[j]) ~= "number" or not (p[j] > -1e9 and p[j] < 1e9) then return false end
    end
    if i > 1 then
      local q = pts[i - 1]
      left = left - math.sqrt((p[1] - q[1]) ^ 2 + (p[2] - q[2]) ^ 2 + (p[3] - q[3]) ^ 2)
      if left < 0 then return false end
    end
  end
  return true
end

-- A remote mooring stays physically secured while the other player holds
-- the free end. Breaking it for the avatar makes the game reel it in.
-- H names the retained anchor. The initial R is for the *other* socket.
C.MOORING_ITEM = "/Game/Data/Assets/Cable/DA_Cable_Mooring.DA_Cable_Mooring"
function C.mooring(key)
  local side = key and key:match("BP_MooringCable_Socket_(%a+)_C")
  if side == "Male" or side == "Female" then return side end
end
local function moorResult(stage, m, target)
  D.event("cable", "finish", stage, D.ref(m.key), D.ref(m.prior), D.ref(target),
    m.direct and 1 or 0, m.receipt and 1 or 0, m.recovery and 1 or 0)
end
function C:waitMooring(key, item)
  self.moor = nil
  local a = self.socks[key]
  if not a or item ~= C.MOORING_ITEM then return end
  local prior = self.api.peer(a.h)
  local b = prior and self.socks[prior]
  local id
  if b and C.mooring(prior) then
    id = self.api.mooringId(a.h, b.h)
    if not id then return end
  elseif prior ~= "-" or self.api.hasCable(a.h) ~= false then return end
  self.moor = { key = key, prior = id and prior, id = id }
  moorResult(1, self.moor)
  self.api.log("cable7 mooring waiting for final sockets")
end
-- Breaking at the boat can reel in immediately, without a hand event.
-- Accept only a C then R for EACH end of the same verified physical pair.
-- A snapshot (C alone), one unloaded socket, or repeated R cannot do this.
function C:reelMooring(key, state)
  local m, now = self.moor, self.api.now()
  if self.handKey or m and not m.direct then return end
  if m and now - m.started > 2 then self.moor, m = nil, nil end
  if not m then
    if not state then return end
    local a = self.socks[key]
    local prior = a and self.api.peer(a.h)
    local b = self.socks[prior]
    if not b or not C.mooring(prior) or C.mooring(prior) == C.mooring(key) then return end
    local id = self.api.mooringId(a.h, b.h)
    if not id then return end
    local shore, boat = key, prior
    if C.mooring(key) == "Male" then shore, boat = prior, key end
    m = { key = shore, prior = boat, id = id, started = now, direct = {} }
    self.moor = m
  end
  if key ~= m.key and key ~= m.prior or m.ended then return end
  local seen = m.direct
  if state then
    seen[key] = seen[key] or state
    if state == "-" then m.empty = true end
  elseif seen[key] then
    seen[key] = "gone"
  end
  if m.empty and seen[m.key] == "gone" and seen[m.prior] == "gone" then
    m.removed, m.ended = now, now
    moorResult(2, m)
    self.api.log("cable7 mooring both ends removed")
  end
end
function C:finishMooring(target)
  local m = self.moor
  self.moor = nil
  if not m or m.ended and self.api.now() - m.ended > 5 then if m then moorResult(3, m) end; return end
  local a, b = self.socks[m.key], m.prior and self.socks[m.prior]
  local to = target and self.socks[target]
  if not a or m.prior and not b or target and (not to or not C.mooring(target)
      or C.mooring(m.key) == C.mooring(target)) then moorResult(4, m); return end
  if not target and m.receipt then
    m.recovery = self.mooringRecovery:authorise(self, m)
    if not m.recovery then moorResult(5, m); return end
  end
  if not self.api.finishMooring(a.h, b and b.h, to and to.h, m.id, m.recovery) then
    moorResult(6, m, target)
    self.api.log("cable7 mooring final sockets not confirmed")
    return
  end
  if not target and m.prior then self.mooringRecovery:lost(self, m.key, m.prior, self.api.now()) end
  -- A return to the same berth wrote nothing. Muting those sockets would
  -- hide the other player's next grab or removal during the quiet period.
  if target ~= m.prior then
    self:forgetLinks(m.key)
    if b then self:forgetLinks(m.prior); self:adopt(m.prior) end
    if to then self:forgetLinks(target); self:adopt(target) end
    self:adopt(m.key)
  elseif target then
    -- A return renews the operated end on the other player's side. Retire
    -- the observer's old receipt too before either player can reel again.
    self.mooringRecovery:forget(m.key)
  end
  self.links[m.key] = target or "-"
  self.berth:returned(self, m, target)
  local result = not target and "removed" or target == m.prior and "unchanged" or "connected"
  moorResult(not target and 7 or target == m.prior and 8 or 9, m, target)
  self.api.log("cable7 mooring final " .. result)
end
function C:tickMooring(now)
  self.berth:tick(self, now)
  self.mooringRecovery:tick(self, now)
  local m = self.moor
  if not m then return end
  if m.direct and now - m.started > 2 then moorResult(10, m); self.moor = nil; return end
  if not m.ended then
    if m.removed and now - m.removed > 5 then m.removed = nil end
    return
  end
  if now - m.ended > 5 then moorResult(3, m); self.moor = nil
  elseif m.removed and now >= math.max(m.removed, m.ended) + 0.2 then self:finishMooring(nil) end
end
function C:touch(key)
  if not C.mooring(key) then self.active[key] = self.api.now() + 4 end
end
function C:tickShapes(now)
  if not self.connected or now < self.nextShape then return end
  self.nextShape = now + 0.12
  local hk = self.hand and self.hand ~= "-" and self.hand:match("^[^\t]+")
  if hk then self:touch(hk) end
  for key, t in pairs(self.active) do
    local s = self.socks[key]
    if now > t or not s then
      self.active[key] = nil
    else
      local pts = self.api.shape(s.h)
      if pts then self:send("T", key, pts) end
    end
  end
end

function C:sockAdd(key, h)
  local side = C.mooring(key)
  self.berth:socket(key, side)
  self.mooringRecovery:register(key, side)
  if not self.socks[key] then self.sockOrder[#self.sockOrder + 1] = key end
  local s = { h = h, quiet = 0 }
  self.socks[key] = s
  s.last, s.has = self.api.peer(h), self.api.hasCable(h)
  if self.links[key] then self.linkTry[key] = 0 end
end

-- C may name either end. A newer removal or change of partner supersedes
-- retries in both directions, including a late socket registration.
function C:forgetLinks(key)
  local s = self.socks[key]
  if s and s.rejected then
    local o = self.socks[s.rejected]
    if o and o.rejected == key then o.rejected = nil end
    s.rejected = nil
  end
  self.links[key], self.linkTry[key] = nil, nil
  for k, p in pairs(self.links) do
    if p == key then self.links[k], self.linkTry[k] = nil, nil end
  end
end
function C:cancelCable(key)
  if not key then return end
  self.berth:forget(key)
  self.mooringRecovery:forget(key)
  if self.moor and (self.moor.key == key or self.moor.prior == key) then self.moor = nil end
  self:forgetLinks(key)
  self.active[key] = nil
  if self.remoteHand and self.remoteHand.key == key then self.remoteHand = nil end
  if self.worn == key then self.worn = nil end
  if self.dropKey == key then self.dropAt, self.dropKey = nil, nil end
end
function C:sockRemove(key)
  self:cancelCable(key)
  self.berth:socket(key)
  self.mooringRecovery:register(key)
  if self.handKey == key then self.handKey = nil end
  if self.api.forgetSocket then self.api.forgetSocket(key) end
  self.socks[key] = nil
  for i, k in ipairs(self.sockOrder) do
    if k == key then table.remove(self.sockOrder, i); break end
  end
end
function C:adopt(key)
  local s = self.socks[key]
  if not s then return end
  self.berth:forget(key)
  self.mooringRecovery:forget(key)
  s.quiet = self.api.now() + QUIET
  s.last = self.api.peer(s.h)
  s.has = self.api.hasCable(s.h)
end
function C:pollSocks(budget, now)
  for _ = 1, math.min(budget, #self.sockOrder) do
    if self.sockIdx >= #self.sockOrder then self.sockIdx = 0 end
    self.sockIdx = self.sockIdx + 1
    local k = self.sockOrder[self.sockIdx]
    local s = self.socks[k]
    -- The adapter can rule out a change, never authorise one. Keep the
    -- original full reads for changes, quiet updates and unknown sockets.
    if s and (now < s.quiet or not self.api.socketUnchanged or not self.api.socketUnchanged(k, s)) then
      if self.socks[k] ~= s then goto nextSocket end
      local p, has = self.api.peer(s.h), self.api.hasCable(s.h)
      if self.socks[k] ~= s then goto nextSocket end
      if s.last ~= p or s.has ~= has then
        if self.berth.base then self.berth:change(k, p) end
        if self.mooringRecovery.byKey[k] then self.mooringRecovery:changed(self, k, s, p, has, now) end
      end
      if now < s.quiet then
        s.last, s.has = p, has
      else
        if p and s.last == nil then s.last = p end
        if s.has == nil then s.has = has end
        if p and p ~= s.last then
          local old = s.last
          s.last = p

          if p ~= "-" or old == "@" or (old and self.socks[old]) then
            local v = p
            if p == "-" and has then v = "~" end
            self.links[k] = v
            self.linkTry[k] = nil
            if p == "-" or k < p or not self.socks[p] then self:send("C", k, v) end
            if p ~= "-" then
              if self.active[p] then self:touch(p) elseif k < p or not self.socks[p] then self:touch(k) end
            elseif has then
              self:touch(k)
            end
          end
        end
        if has ~= nil and has ~= s.has then
          s.has = has
          if not has then self.mooringRecovery:removed(self, k) else s.removed = nil end
        end
      end
    end
    ::nextSocket::
  end
end

function C:pollHand()
  local k, item = self.api.hand()
  local v = k and (k .. "\t" .. (item or "")) or "-"
  if v ~= self.hand and not (v == "-" and self.hand == nil) then
    self.hand = v
    if k then self.mooringRecovery:activity(k) end
    self:send("H", v)
    self.berth:hand(self, k, item)
  end
end
function C:tryLink(k, p, now)
  -- A registration can queue an old snapshot for retry. Moorings require
  -- the dedicated final checks, even if the stored command was a removal.
  if C.mooring(k) or C.mooring(p) then return true end
  local a = self.socks[k]
  if not a then return false end
  local cur = self.api.peer(a.h)
  if C.mooring(cur) then return true end
  if p == "@" then
    self:adopt(k)
    return true
  end
  if (p == "~" or p == "-") and self.worn == k then
    self.worn = nil
    if not self.remoteHand then self.dropAt, self.dropKey = now, k end
  end
  if p == "~" then return true end
  if p == "-" then
    if cur and cur ~= "-" and cur ~= "@" and not (self.remoteHand and self.remoteHand.key == cur)
        and self:allow("C" .. k) then
      self.api.unlink(a.h)
      self:adopt(cur)
    end
    self:adopt(k)
    return true
  end
  local b = self.socks[p]
  if not b then return false end
  if cur ~= p then
    -- Never tear down a different, newer pair or a local player's cable
    -- to satisfy an old retry. Wait for the explicit disconnect instead.
    local bc = self.api.peer(b.h)
    if cur ~= "-" or bc ~= "-" then return false end
    local done = self.api.link(a.h, b.h, (self.linkTry[k] or 0) >= 8)
    if done == nil then
      self:forgetLinks(k)
      a.rejected, b.rejected = p, k
      return true
    end
  end
  self:adopt(k)
  self:adopt(p)
  return self.api.peer(a.h) == p
end
function C:doLinks(now)
  if not self.connected or now < self.nextLink then return end
  self.nextLink = now + 0.5
  local r = self.remoteHand
  if r and not r.attached and (r.tries >= 6 or now - r.at > 3) then
    self.remoteHand = nil
  elseif r and not r.attached and self.socks[r.key] then
    r.tries = r.tries + 1
    local s = self.socks[r.key]
    local peer = self.api.peer(s.h)
    -- false = no hands/avatar yet. nil = stale or a native call already
    -- ran, so replaying this command could break or create a second cable.
    local attached = self.api.hold(s.h, r.item, peer and self.socks[peer] and self.socks[peer].h)
    if attached == nil then self.remoteHand = nil else r.attached = attached end
    self:adopt(r.key)
    if peer then self:adopt(peer) end
  end
  for k, n in pairs(self.linkTry) do
    local p = self.links[k]
    if not p or self:tryLink(k, p, now) then
      self.linkTry[k] = nil
    elseif n >= 20 then
      self.api.log("cable cannot be connected: " .. k .. " -> " .. p)
      self:forgetLinks(k)
    else
      self.linkTry[k] = n + 1
    end
  end
end

function C:setConnected(on, token)
  if on == self.connected then return end
  if not on and self.held and self.items[self.held] then
    local t=self.cargo.turns[self.held]
    D.event("cargo","interrupted",D.ref(self.l2n[self.held] or self.held),D.ref(self.held),t and D.ref(t.mark) or 0)
  end
  if not on then
    -- syncStart can clear temporary grip state several times per link.
    -- Count the actual connected -> disconnected edge exactly once.
    self.itemBreaks=self.itemBreaks+1
    for pid in pairs(self.cargo.turns) do self.trail[pid]=nil end
    self.held=nil
    self.cargo:offline()
  end
  self.connected = on
  self.berth:session(self, on, token)
  self.mooringRecovery:session(self, on, token)
  self.hand, self.remoteHand, self.worn, self.handKey = nil, nil, nil, nil
  self.moor = nil
  self.dropAt, self.dropKey, self.nextLink, self.nextShape = nil, nil, 0, 0
  self.active = {}
  if not on then
    if self.api.resetCables then self.api.resetCables() end
    for k in pairs(self.linkTry) do self:forgetLinks(k) end
    for _,s in pairs(self.socks) do s.rejected, s.removed = nil, nil end
    for k,p in pairs(self.links) do
      local s = self.socks[k]
      if p == "@" or p == "~" or not s or self.api.peer(s.h) ~= p then self.links[k] = nil end
    end
  end
  if on then self:send("Q", self.tag, token) end
end
function C:snapshot()
  local w=self.api.cargoWorld and self.api.cargoWorld()
  for n, l in pairs(self.tomb) do
    local e=self.tombIds[n]
    local stamp=e and e.pid==n and e.stamp or nil
    if not self.api.cargoWorld or w and e and not e.unverified and (not e.w or e.w==w)
        and (not n:match("^%-?%d+$") or stamp) then
      self:send("D", n, l == true and "" or l,stamp)
    end
  end
  for k, p in pairs(self.links) do
    local s = self.socks[k]
    if s and p ~= "@" and not self.linkTry[k] then
      local live = self.api.peer(s.h)
      if live == p or live == "-" and p == "~" and self.api.hasCable(s.h) then self:send("C", k, p) end
    end
  end
  if self.hand and self.hand ~= "-" then self:send("H", self.hand) end
  for k, p in pairs(self.posShared) do self:send("V", k, string.format("%.4f", p)) end
  for k, v in pairs(self.shared) do self:send("S", k, v) end
  for k, p in pairs(self.platShared) do self:send("K", k, string.format("%.2f", p)) end
  for k, l in pairs(self.levShared) do self:send("L", k, string.format("%.3f", l.v), string.format("%.3f", l.r)) end
  for k in pairs(self.modTomb) do self:send("x", k) end
  for k in pairs(self.modOwn) do self:sendMod(k) end
  for n, pid in pairs(self.spawned) do
    local a=self.items[pid]
    local r=a and (not self.api.cargoWorld or self.cargo:known(self,pid,n)
        and not self.endQ[pid] and not self.tomb[n] and not self.quietDestroy[pid]
        and self.api.itemCurrent(a,pid)) and self.api.describe(a)
    if r then
      local source=self.tag=="H" and Restore.runtime(pid) and pid or nil
      self.cargo.deck:birth(self,n,pid,self.items[pid],r,true)
      self:sendSpawn(n, r, source)
    end
  end
  self.cargo:snapshot(self)
end

local function split(l)
  local t = {}
  for f in (l .. "\t"):gmatch("([^\t]*)\t") do t[#t + 1] = f end
  return t
end
local function path(s)
  return s and s:match("^/[%w_/%.%-]+$") and (s:find("^/Game/") or s:find("^/Script/Voyage%.")) and s
end
local function num(s)
  local n = tonumber(s)
  if n and n == n and n > -1e9 and n < 1e9 then return n end
end
local function pose(f, i)
  local r = { x = num(f[i]), y = num(f[i + 1]), z = num(f[i + 2]), p = num(f[i + 3]), w = num(f[i + 4]), r = num(f[i + 5]) }
  return r.x and r.y and r.z and r.p and r.w and r.r and r
end

function C:receive(line)
  if line:sub(1,3)=="y7\t" then
    if #line<=1100 and not line:find("[\r\n%z]") then self.mooringRecovery:receive(self,split(line)) end
    return
  end
  if line:sub(1,3)=="b7\t" then
    if #line<=1900 and not line:find("[\r\n%z]") then self.berth:receive(self,split(line)) end
    return
  end
  if line:sub(1,3)=="m7\t" then
    if #line<=4096 and not line:find("[\r\n%z]") then self.cargo:control(self,split(line)) end
    return
  end
  local f = split(line)
  local t, id = f[1], f[2]
  if not id or id == "" then return end
  if t == "D" then
    local recycler=#f==7 and self.api.cargoWorld and self.tag=="C"
    if not Cargo.validId(id) or #f>4 and not recycler or f[3] and #f[3]>400 then return end
    local pid = self:loc(id)
    if self.api.cargoWorld and id==pid and id:match("^%-?%d+$") then
      if not f[4] or f[4]~=self.cargo:raw(self,pid) then
        self.cargo:notice(self,"delete identity mismatch",pid)
        return
      end
    elseif f[4] and not (recycler and f[4]=="") then return end
    -- A raw saved ID cannot target a tagged body or a fresh local
    -- allocation. Ignore repeated deletes, including while EndPlay is
    -- pending. A later registration still checks its original tombstone.
    if self.tomb[id] or self.quietDestroy[pid] then D.add("cargo","delete_repeat");return end
    local pending=self.remoteQ[id]
    if not self.cargo:known(self,pid,id) and not pending then return end
    local label = f[3] and f[3] ~= "" and f[3] or true
    local h0 = self.items[pid]
    if recycler and not self.cargo:receiveRemoval(self,pid,id,label,f[5],f[6],f[7]) then
      if not self.cargo.removal or self.cargo.removal.pid~=pid then D.add("cargo","intake_denied") end
      return
    end
    if h0 and (self.cargo:occupied(self,pid,h0) or self.cargo.yielding[pid]
        or self.api.itemCurrent and not self.api.itemCurrent(h0,pid)) then
      if not recycler and self.api.cargoWorld and self.cargo:occupied(self,pid,h0)
          and (label==true or self.api.label(h0)==label) then
        if self.cargo:contestedRemoval(self,pid,id,label) then return end
        self.cargo:deleteConflict(self,pid)
      else self.cargo:notice(self,"delete busy or changed",pid) end
      return
    end
    if h0 and label ~= true and idParts(pid) then
      local mine = self.api.label(h0)
      if mine and mine ~= label then
        self.cargo:notice(self,"delete label mismatch",pid)
        return
      end
    end
    self.tomb[id] = label
    D.event("cargo","delete",D.ref(id),D.ref(pid),recycler and D.ref(f[6]) or 0,h0 and 7 or 8,0)
    if self.api.cargoWorld then
      self.tombIds[id]={pid=pid,stamp=self.cargo.identity[pid],w=self.api.cargoWorld()}
    end
    self.cargo:forget(self, pid)
    self.cargo:drop(id)
    self.spawned[id] = nil
    self.remoteQ[id] = nil
    self.newQ[pid] = nil
    self.endQ[pid] = nil
    local h = self.items[pid]
    if h then
      self.quietDestroy[pid] = true
      self.api.destroy(h)
    end
  elseif t == "V" then
    local v = num(f[3])
    if not v or v < 0 or v > 1 then return end
    self.posShared[id] = v
    self.posT[id] = self.api.now()
    local d = self.doors[id]
    if d then d.target, d.lastSet = v, nil end
  elseif t == "Q" then
    self:snapshot()
  elseif t == "K" then
    local v = num(f[3])
    if not v or v < -1e6 or v > 1e6 then return end
    self.platShared[id] = v
    local d = self.plats[id]
    if d then
      local now = self.api.now()
      local gap = now - d.got
      d.rate = d.lastGot and gap > 0.02 and gap < 0.6 and (v - d.lastGot) / gap or 0
      d.target, d.lastGot, d.got = v, v, now
    end
  elseif t == "L" then
    local v, r = num(f[3]), num(f[4])
    if not v or not r or v < -1.01 or v > 1.01 or r < -1.01 or r > 1.01 then return end
    self.levShared[id] = { v = v, r = r }
    local l = self.levers[id]
    if l then

      l.target = math.abs(v - r) > 0.02 and r or v
      l.quiet = self.api.now() + 0.6
    end
  elseif t == "O" then
    local l = self.levers[id]
    if l and (f[3] == "0" or f[3] == "1") and self:allow("O" .. id, 20) then
      l.onQuiet = self.api.now() + 1
      self.api.trip(l.h, f[3] == "1")
      l.on = self.api.leverOn(l.h)
    end
  elseif t == "T" then
    local s = self.socks[id]
    if not self.connected or not s or s.removed or #f ~= 4 or C.mooring(id) then return end
    local len = num(f[4])
    local pts = {}
    for part in (f[3] .. ";"):gmatch("([^;]*);") do
      local x, y, z = part:match("^([^,]+),([^,]+),([^,]+)$")
      x, y, z = num(x), num(y), num(z)
      if not (x and y and z) or #pts >= 400 then return end
      pts[#pts + 1] = { x, y, z }
    end
    if not C.cableShape(pts, len) then return end
    self.active[id] = nil
    self.api.setShape(s.h, pts, len)
  elseif t == "H" then
    if not self.connected then return end
    if id == "-" and #f == 2 then
      if self.moor and self.moor.direct then self.moor = nil end
      if self.moor and not self.moor.ended then self.moor.ended = self.api.now() end
      local r = self.remoteHand
      self.remoteHand, self.handKey = nil, nil
      if r and r.attached and self.worn ~= r.key then
        self.dropAt, self.dropKey = self.api.now() + 0.7, r.key
      end
    elseif #f == 3 and #id <= 400 and id ~= "-" and id ~= "@" and id ~= "~" and self.handKey ~= id then
      local item = f[3]:match("^/Game/Data/Assets/Cable/(DA_Cable_[%w_]+)%.%1$")
      if #f[3] > 256 or f[3] ~= "" and not item then return end
      self.berth:clear()
      self:forgetLinks(id)
      local s = self.socks[id]
      if s then s.removed = nil end
      local old = self.remoteHand
      if old and old.attached then self.dropAt, self.dropKey = self.api.now(), old.key end
      self.handKey = id
      self.moor = nil
      if C.mooring(id) then
        self.mooringRecovery:activity(id)
        self.remoteHand = nil
        self:waitMooring(id, f[3])
        return
      end
      self.remoteHand = { key = id, item = item and f[3], tries = 0, at = self.api.now() }
      if self.dropKey == id then self.dropAt, self.dropKey = nil, nil end
      self.nextLink = 0
    end
  elseif t == "R" then
    if not self.connected or #id > 400 then return end
    if C.mooring(id) then
      if not self.mooringRecovery:acceptRemoval(self, f) then return end
      if self.tag == "C" then self.berth:forget(id) end
      -- H- and R can be split across frames. Let a complete C in the
      -- same update win over transient socket cleanup.
      if self.moor and self.moor.direct then
        self:reelMooring(id)
      elseif self.moor and self.moor.key == id and not self.moor.removed then
        self.moor.removed = self.api.now()
      end
      return
    end
    if #f ~= 2 then return end
    local s = self.socks[id]
    if s and s.removed then return end
    self:cancelCable(id)
    if self.handKey == id then self.handKey = nil end
    if s then s.removed = true end
    if not s or not self.api.hasCable(s.h) then
      if self.api.forgetSocket then self.api.forgetSocket(id) end
    elseif self:allow("R" .. id) then
      local peer = self.api.peer(s.h)
      -- H, C old -, R old, C anchor ~ can arrive together. Only hold()
      -- may detach that end, after validating the whole pair in one step.
      if peer == "-" then self.api.removeCable(s.h)
      elseif peer and peer ~= "@" and not (self.remoteHand and self.remoteHand.key == peer) then
        self.api.unlink(s.h)
        self:adopt(peer)
      end
      self:adopt(id)
    end
  elseif t == "C" then
    local p = f[3]
    if not self.connected or #f ~= 3 or p == "" or p == id or #id > 400 or #p > 400 then return end
    if C.mooring(id) or C.mooring(p) then
      if self.tag == "C" then self.berth:forget(id); self.berth:forget(p) end
      if p ~= "-" and p ~= "~" and not self.wantSnapshot then
        self.mooringRecovery:activity(id)
        self.mooringRecovery:activity(p)
      end
      local m = self.moor
      if p == "-" or p == "~" then
        self:reelMooring(id, p)
      elseif m and m.direct then
        if m.key == id or m.prior == id or m.key == p or m.prior == p then self.moor = nil end
      elseif m and C.mooring(id) and C.mooring(p) and (m.key == id or m.key == p) then
        self:finishMooring(m.key == id and p or id)
      end
      return
    end
    if self.links[id] == p or self.socks[id] and self.socks[id].rejected == p then return end
    self:forgetLinks(id)
    if p == "-" and self.handKey == id then
      if self.remoteHand and self.remoteHand.attached then self.dropAt, self.dropKey = self.api.now(), id end
      self.remoteHand, self.handKey = nil, nil
    end
    if p ~= "-" and p ~= "~" and p ~= "@" then
      self:forgetLinks(p)
      if self.socks[p] then self.socks[p].removed = nil end
      local r = self.remoteHand
      if r and (r.key == id or r.key == p) then
        if r.attached then self.dropAt, self.dropKey = self.api.now() + 0.7, r.key end
        self.remoteHand = nil
      end
    end
    if p ~= "-" and self.socks[id] then self.socks[id].removed = nil end
    self.links[id] = p
    self.linkTry[id] = 0
    if p == "@" then
      self.worn = id
      if self.dropKey == id then self.dropAt, self.dropKey = nil, nil end
    end
    self.nextLink = 0
  elseif t == "S" then
    local v = num(f[3])
    if not v then return end
    self.shared[id] = v
    local s = self.states[id]
    if s then
      self:apply(id, s, v)

      local base = v == 1 and id:match("^(.*)#fix$")
      if base then
        for _, suffix in ipairs({ "#mod", "#switch", "#door" }) do
          local k = base .. suffix
          if self.states[k] and self.shared[k] ~= nil then self.deferred[k] = self.api.now() + 0.6 end
        end
      end
    end
  elseif t == "N" then
    local r = pose(f, 4)
    if not r or not path(f[3]) or self.tomb[id] or self.uncertainSpawn[id] then return end
    if self.n2l[id] then D.add("cargo","spawn_repeat");self.cargo:ackSpawn(self,id);return end
    r.class, r.items = f[3], {}
    for p, n in (f[10] or ""):gmatch("([^=;]+)=(%d+)") do
      if path(p) and #r.items < 64 then r.items[#r.items + 1] = { path = p, n = math.min(math.tointeger(tonumber(n)) or 1, 9999) } end
    end
    if self.api.cargoAllowed then
      if #f==13 and self.api.cargoWorld then
        if not Restore.source(self.tag,id,f[11]) or not f[13]:match("^U%-?%d+$")
            or not Cargo.validId(f[13]:sub(2)) or f[13]=="U"..f[11] then return end
        r.stamp=table.remove(f)
      end
      if #f==12 then
        if not (r.stamp and f[12]=="") and not f[12]:match("^[0-3]$") then return end
        r.flags=tonumber(f[12])
        if f[11]~="" then
          if not Restore.source(self.tag,id,f[11]) then return end
          r.source=f[11]
        end
      elseif #f==11 and Restore.source(self.tag,id,f[11]) then r.source=f[11]
      elseif #f~=10 then return end
      if not Cargo.validId(id,true) or
          (self.api.cargoWorld and self.tag=="C" and id:sub(1,1)=="C" and not r.source) or
          (self.tag=="H" and id:sub(1,1)~="C") or not self.api.cargoAllowed(r) then return end
      local parts={}
      for i,v in ipairs(r.items) do parts[i]=v.path.."="..v.n end
      if table.concat(parts,";")~=f[10] then return end
      r.payload=f[10]
      local pending=self.remoteQ[id]
      if pending and (pending.class~=r.class or pending.flags~=r.flags or pending.payload~=r.payload
          or (pending.source and pending.source~=r.source) or (pending.stamp and pending.stamp~=r.stamp)) then return end
      if not pending then
        local n=0
        for _ in pairs(self.remoteQ) do n=n+1;if n>=384 then return end end
      end
    end
    if #r.items > 0 then
      if self.remoteQ[id] then
        local old=self.remoteQ[id]
        r.resolveUntil,r.tries,r.due,r.holdUntil=old.resolveUntil,old.tries,old.due,old.holdUntil
      end
      self.remoteQ[id] = r
      self.nextSpawnTry = 0
    end
  elseif t == "u" then
    local r = pose(f, 4)
    if not r or not path(f[3]) or #id > 400 or self.modTomb[id] or self.movers[id] then return end
    r.class = f[3]
    if f[10] and f[10] ~= "" then
      r.f = f[10]
      r = self.api.world and self.api.world(r)
      if not r then return end
      r.class = f[3]
    end
    self.modRemote[id] = r
    self.nextMod = 0
  elseif t == "x" then
    if #id > 400 then return end
    self.modTomb[id] = true
    self.cargo:forget(self, id)
    self.modRemote[id] = nil
    self.modNewQ[id] = nil
    self.modOwn[id] = nil
    self.modEndQ[id] = nil
    local h = self.movers[id]
    if h then
      self.modQuiet[id] = true
      self.api.destroy(h)
    end
  elseif t == "M" then
    local r = pose(f, 3)
    if not r or (f[10]~="0" and f[10]~="1") then return end
    if #f>=12 and #f[#f]<=10 and f[#f]:match("^[HC][1-9]%d*$") then r.mark=table.remove(f)
    elseif #f>=12 and #f[#f]<=21 and f[#f]:match("^U%-?%d+$") then r.stamp=table.remove(f) end
    if #f>12 then
      if #f~=15 or f[9]~="BP_Boat_Barge_C" or f[10]~="0" or f[11]~="release" or f[12]~="V" then return end
      local p,w,roll=num(f[13]),num(f[14]),num(f[15])
      if not p or not w or not roll or math.max(math.abs(p),math.abs(w),math.abs(roll))>360 then return end
      r.weld={p=p,w=w,r=roll}
    end
    if math.max(math.abs(r.p),math.abs(r.r),math.abs(r.w))>360
       or math.max(math.abs(r.x),math.abs(r.y))>1e8 or math.abs(r.z)>1e7 then return end
    if f[11] and f[11]~="" and f[11]~="release" and f[11]~="snapshot" then return end
    if f[9] and f[9] ~= "" then r.f = f[9] end
    r.held, r.binding = f[10] == "1", f[12]
    self.cargo:receive(self, id, r, f[11])
  end
end

function C:tick()
  local now = self.api.now()
  self:flushItems(now)
  D.stage(4)
  self:poll(60, now)
  D.stage(5)
  self:tickDoors(now)
  self:tickPlats(now)
  self:tickDeferred(now)
  self:tickLevers(now)
  self:pollHand()
  D.stage(6)
  self:pollSocks(60, now)
  D.stage(7)
  self:tickMooring(now)
  if self.dropAt and now >= self.dropAt then
    local key = self.dropKey
    self.dropAt, self.dropKey = nil, nil
    self.api.drop(key)
  end
  self:doLinks(now)
  self:tickShapes(now)
  D.stage(8)
  self:moves(now)
  D.stage(9)
  self:tickMods(now)
  D.stage(10)
  if now >= self.nextSpawnTry then
    self.nextSpawnTry = now + (next(self.newQ) and 0.2 or 1)
    local nextDue=now+1
    local work={}
    for n,r in pairs(self.remoteQ) do
      if (r.due or 0)<=now and (self.api.canSpawn(r) or self.cargo.waiting[n]) then
        work[#work+1]={n=n,r=r}
      elseif r.due and r.due>now then nextDue=math.min(nextDue,r.due) end
    end
    if #work>12 then
      table.sort(work,function(a,b)
        local x,y=a.r.due or 0,b.r.due or 0
        if x==y then return a.n<b.n end
        return x<y
      end)
      nextDue=math.min(nextDue,now+.12)
    end
    for j=1,math.min(12,#work) do
      local n,r=work[j].n,work[j].r
      if self:trySpawn(n,r) then self.remoteQ[n]=nil
      else
        r.due=now+(next(self.newQ) and .2 or .6)
        nextDue=math.min(nextDue,r.due)
      end
    end
    self.nextSpawnTry=math.min(self.nextSpawnTry,nextDue)
  end
  self.cargo:retry(self, now)
  D.stage(11)
end

return C

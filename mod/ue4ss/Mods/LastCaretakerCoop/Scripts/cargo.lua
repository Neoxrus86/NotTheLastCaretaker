-- Last Caretaker Co-op, item motion. No calls into Unreal in this module.
local M = {}
M.__index = M
local CAP, TTL = 96, 8

function M.new()
  return setmetatable({ waiting = {}, follow = {}, count = 0, touched = {}, grips = {}, localUntil = {}, anchor = {}, sent = {}, nextTry = 0 }, M)
end

-- Keep only the newest M for a given network id. A missing actor is not an
-- instruction to create one. Only N may create an item.
function M:drop(id)
  if self.waiting[id] then self.waiting[id] = nil; self.count = self.count - 1 end
end

function M:forget(c, pid)
  self:drop(c:net(pid))
  self.grips[pid]=nil
  self.follow[pid]=nil
  self.localUntil[pid], self.sent[pid], self.touched[pid], c.trail[pid], self.anchor[pid] = nil, nil, nil, nil, nil
  if c.remoteT then c.remoteT[pid] = nil end
end

function M:offline()
  self.grips,self.follow={},{}
  self.waiting, self.count, self.localUntil, self.sent, self.anchor = {}, 0, {}, {}, {}
end

-- Ship motion is independent on the two PCs. A player standing on the pier
-- can drop cargo onto the deck, and a player on deck can throw it ashore.
-- Only infer a frame within the observed primary barge's deck envelope.
function M.inBarge(x,y,z)
  return math.abs(x) <= 2100 and math.abs(y) <= 690 and z >= -330 and z <= 840
end

local function send(c, id, r, held, kind)
  -- Attachment is meaningful only during a deliberate hand-off. Drift and
  -- bobbing can never be mistaken for permission to detach a mounted object.
  local binding = (held or kind) and r.binding
  if not held and binding=="V" and kind=="release" and r.f=="BP_Boat_Barge_C" and r.weld then
    local function deg(n)return string.format("%.2f",n)end
    c:send("M",id,r.x,r.y,r.z,r.p,r.w,r.r,r.f,"0",kind,binding,deg(r.weld.p),deg(r.weld.w),deg(r.weld.r))
  elseif binding and (not held or binding=="L") then
    c:send("M", id, r.x, r.y, r.z, r.p, r.w, r.r, r.f or "", held and "1" or "0", kind or "", binding)
  else
    c:send("M", id, r.x, r.y, r.z, r.p, r.w, r.r, r.f or "", held and "1" or "0", kind)
  end
end

function M:grab(c, pid, now)
  self.follow[pid]=nil
  self.localUntil[pid], c.trail[pid], self.anchor[pid] = now + 8, now + 8, nil
end

-- Keep a local ordinal for the ordered, reliable hand stream. Both sides
-- must have seen a live loose grab and its explicit release before a new
-- fabricator adjustment can apply. A stale snapshot cannot finish a grip.
local function grip(self,c,pid,who,held,release,binding,now)
  if who~="H" and who~="C" or not c.l2n or not (c.l2n[pid] or c.seen and c.seen[pid] and c:trusted(pid)) then return end
  local t=self.grips[pid]
  if held then
    if not t or t.done or t.expired or t.who~=who then
      local seq=t and t.seq+1 or 1
      t={seq=seq,who=who,mark=who..seq}
      self.grips[pid]=t
    end
    if binding=="L" then t.loose,t.last=true,now end
  elseif release and t and t.who==who and t.loose then
    if now<t.last or now-t.last>.72 then
      -- A delayed release cannot reopen a completed hand-off.
      t.loose,t.done,t.expired=nil,nil,true
      return
    end
    t.done,t.last=now,now
    return t
  end
end

local function near(r, prev)
  return prev and r.f == prev.f and r.binding==prev.binding
    and math.abs(r.x - prev.x) + math.abs(r.y - prev.y) + math.abs(r.z - prev.z) < 2
    and math.abs((r.w - prev.w + 180) % 360 - 180) < 2
    and (r.f or (math.abs(r.p - prev.p) + math.abs(r.r - prev.r) < 3))
end

function M:transmit(c, pid, r, now)
  local held = c.held == pid
  local manual = self.localUntil[pid] and now <= self.localUntil[pid]
  if held then self.touched[pid] = true end
  if held or manual then grip(self,c,pid,c.tag,held,manual,r.binding,now) end
  -- Continue a late deck roll at low rate. As soon as the native weld
  -- appears, return to full rate until the final pose has settled.
  local drift=self.follow[pid]
  if drift then
    -- A different ship is a different frame. Do not infer a deliberate
    -- hand-off from two unrelated deck positions or re-arm that watch.
    if not held and r.binding=="L" and r.f and drift.deck~=r.f then
      self.follow[pid],self.localUntil[pid],c.trail[pid]=nil,nil,nil
      self.sent[pid],self.anchor[pid]=nil,nil
      return
    end
    if manual and not held and r.binding=="L" and r.f then
      -- The deck can keep sliding under a box long after a normal drop.
      -- Measure progress in the barge frame. Small oscillations, heave and
      -- yaw alone cannot renew control. Never follow a jump or a stale pose.
      local d2=(r.x-drift.x)^2+(r.y-drift.y)^2
      if d2>=8^2 or now-drift.last>.7 then
        if d2<150^2 and now>=drift.last and now-drift.last<=.7 then
          drift.deadline=math.min(drift.limit,math.max(drift.deadline,now+14))
          c.trail[pid],self.localUntil[pid]=drift.deadline,drift.deadline
        end
        drift.x,drift.y=r.x,r.y
      end
      drift.last,drift.at=now,now+.23
    else
      self.follow[pid],self.anchor[pid]=nil,nil
      if manual and not held then
        local tail=math.min(drift.deadline,now+(r.binding=="V" and 1.5 or 4))
        c.trail[pid],self.localUntil[pid]=tail,tail
      end
    end
  end
  -- Suppress repeated automatic poses but stay under moveHeld's 0.5s timeout.
  local prev = self.sent[pid]
  if not manual and not held and prev and now - prev.t < 0.22 and near(r, prev) then return end
  self.sent[pid] = { t=now, f=r.f, binding=r.binding, x=r.x, y=r.y, z=r.z, p=r.p, w=r.w, r=r.r }
  send(c, c:net(pid), r, held, manual and not held and "release" or nil)
  if manual and not held then
    -- A loose item may slow down and start sliding again as the boat
    -- pitches. The ordinary eight seconds are not the end of that motion.
    if self.follow[pid] then return end
    local a = self.anchor[pid]
    local quiet=near(r,a) and now-a.t>=.8 and now>=self.localUntil[pid]-(c.movers[pid] and 3 or 6)
    if not near(r,a) then self.anchor[pid]=self.sent[pid] end
    if not drift and r.binding=="L" and r.f and (quiet or now>=self.localUntil[pid]-.5) then
      local count=0
      for _ in pairs(self.follow) do count=count+1 end
      if count<16 then
        local deadline=now+38
        self.follow[pid]={at=now+.23,deadline=deadline,limit=now+180,
          deck=r.f,x=r.x,y=r.y,last=now}
        self.localUntil[pid],c.trail[pid]=deadline,deadline
        return
      end
    end
    if quiet then
      c.trail[pid], self.localUntil[pid], self.anchor[pid], self.sent[pid] = nil, nil, nil, nil
    end
  end
end

function M:snapshot(c)
  if c.tag ~= "H" then return end
  for pid in pairs(self.touched) do
    local id, h = c:net(pid), c.items[pid] or c.movers[pid]
    if h and not c.tomb[id] and not c.modTomb[id] and not c.endQ[pid] and not c.newQ[pid] then
      local r = c.api.pose(h)
      if r then send(c, id, r, false, "snapshot") end
    end
  end
end

local function world(c, r)
  if not r.f then return r end
  if c.api.world then return c.api.world(r) end
end

-- Use the freshest target position AND orientation when an N has to wait
-- for streaming. Re-evaluate the deck transform at spawn time.
function M:prepare(c, id, spawn, now)
  local e = self.waiting[id]
  if not e then return true end
  if now > e.untilT then return false end
  local r = world(c, e.pose)
  if not r then return false end
  spawn.x, spawn.y, spawn.z = r.x, r.y, r.z
  spawn.p, spawn.w, spawn.r = r.p, r.w, r.r
  e.resolved = spawn
  return true
end

local function apply(self, c, id, r, now)
  local pid = c:loc(id)
  if c.tomb[id] or c.modTomb[id] or c.endQ[pid] or c.modEndQ[pid] then return true end
  if (c.l2n[pid] and c.l2n[pid] ~= id and not c.n2l[id]) or c.newQ[pid] then return true end
  if c.held == pid and c.trail[pid] then return true end
  if not r.held and self.localUntil[pid] and now < self.localUntil[pid] then return true end
  local it = c.items[pid] or c.movers[pid]
  if not it or c.remoteQ[id] then return false end
  if not c.n2l[id] and not c:trusted(id) then return true end
  local target = world(c, r)
  if not target then return false end
  target.held, target.released, target.binding = r.held, r.released, r.binding
  target.handRelease=r.handRelease
  if r.held or r.handRelease then
    local token=grip(self,c,pid,c.tag=="C" and "H" or "C",r.held,r.handRelease,r.binding,now)
    if r.weld then
      if not token then return true end
      target.grip,target.weld=token,r.weld
    end
  end
  self.follow[pid]=nil
  if r.held or r.released then self.touched[pid] = true end
  self.localUntil[pid], self.sent[pid], c.trail[pid], self.anchor[pid] = nil, nil, nil, nil
  c.remoteT = c.remoteT or {}
  c.remoteT[pid] = now
  c.api.move(it, target)
  return true
end

function M:receive(c, id, r, kind)
  if #id > 400 or (r.f and #r.f > 200) or (kind == "snapshot" and c.tag ~= "C") then return end
  if r.binding then
    if r.binding~="L" and r.binding~="V" then return end
    if r.held and (kind~="" or r.binding~="L") then return end
    if not r.held and kind~="release" and kind~="snapshot" then return end
    if r.binding=="V" and not r.f then return end
    if r.f and (#r.f>100 or not r.f:match("^BP_Boat_[%w_]+_C$") or not M.inBarge(r.x,r.y,r.z)) then return end
  end
  local now = c.api.now()
  r.released = kind == "release" or kind == "snapshot"
  r.handRelease = kind == "release"
  if apply(self, c, id, r, now) then self:drop(id); return end
  if not self.waiting[id] then
    if self.count >= CAP then return end
    self.count = self.count + 1
  end
  self.waiting[id] = { pose = r, untilT = now + TTL, at = now }
end

function M:retry(c, now)
  if self.count == 0 or now < self.nextTry then return end
  self.nextTry = now + 0.1
  for id, e in pairs(self.waiting) do
    if now > e.untilT then
      -- Do not fall back to the stale original N location when the boat
      -- was never registered. A new N from the host can safely retry.
      if c.remoteQ[id] and c.remoteQ[id] ~= e.resolved then c.remoteQ[id] = nil end
      self:drop(id)
      c.api.log("cargo: expired movement, actor or deck unavailable: " .. id)
    else
      -- Do not resume a stale grab after a streamed actor finally appears.
      if e.pose.held and now - e.at > 0.5 then e.pose.held, e.pose.released, e.pose.binding = false, true, nil end
      if apply(self, c, id, e.pose, now) then self:drop(id) end
    end
  end
end

return M

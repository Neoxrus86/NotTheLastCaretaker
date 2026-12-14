-- Last Caretaker Co-op, item motion. No calls into Unreal in this module.
local M = {}
M.__index = M
local CAP, TTL = 96, 8

function M.new()
  return setmetatable({ waiting = {}, count = 0, touched = {}, localUntil = {}, anchor = {}, sent = {}, nextTry = 0 }, M)
end

-- Keep only the newest M for a given network id. A missing actor is not an
-- instruction to create one. Only N may create an item.
function M:drop(id)
  if self.waiting[id] then self.waiting[id] = nil; self.count = self.count - 1 end
end

function M:forget(c, pid)
  self:drop(c:net(pid))
  self.localUntil[pid], self.sent[pid], self.touched[pid], c.trail[pid], self.anchor[pid] = nil, nil, nil, nil, nil
  if c.remoteT then c.remoteT[pid] = nil end
end

function M:offline()
  self.waiting, self.count, self.localUntil, self.sent, self.anchor = {}, 0, {}, {}, {}
end

-- Ship motion is independent on the two PCs. A player standing on the pier
-- can drop cargo onto the deck, and a player on deck can throw it ashore.
-- Only infer a frame within the observed primary barge's deck envelope.
function M.inBarge(x,y,z)
  return math.abs(x) <= 2100 and math.abs(y) <= 690 and z >= -330 and z <= 840
end

local function send(c, id, r, held, kind)
  c:send("M", id, r.x, r.y, r.z, r.p, r.w, r.r, r.f or "", held and "1" or "0", kind)
end

function M:grab(c, pid, now)
  self.localUntil[pid], c.trail[pid], self.anchor[pid] = now + 8, now + 8, nil
end

local function near(r, prev)
  return prev and r.f == prev.f
    and math.abs(r.x - prev.x) + math.abs(r.y - prev.y) + math.abs(r.z - prev.z) < 2
    and math.abs((r.w - prev.w + 180) % 360 - 180) < 2
    and (r.f or (math.abs(r.p - prev.p) + math.abs(r.r - prev.r) < 3))
end

function M:transmit(c, pid, r, now)
  local held = c.held == pid
  local manual = self.localUntil[pid] and now <= self.localUntil[pid]
  if held then self.touched[pid] = true end
  -- Manual movement and the whole post-release tail keep full resolution.
  -- Suppress repeated automatic poses but stay under moveHeld's 0.5s timeout.
  local prev = self.sent[pid]
  if not manual and not held and prev and now - prev.t < 0.22 and near(r, prev) then return end
  self.sent[pid] = { t=now, f=r.f, x=r.x, y=r.y, z=r.z, p=r.p, w=r.w, r=r.r }
  send(c, c:net(pid), r, held, manual and not held and "release" or nil)
  if manual and not held then
    -- Keep tracking throws for up to 8 s. Require a quiet interval relative
    -- to a fixed point, not just a small velocity in a single frame.
    local a = self.anchor[pid]
    if not near(r, a) then self.anchor[pid] = self.sent[pid]
    elseif now - a.t >= 0.8 and now >= self.localUntil[pid] - (c.movers[pid] and 3 or 6) then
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
  target.held, target.released = r.held, r.released
  if r.held or r.released then self.touched[pid] = true end
  self.localUntil[pid], self.sent[pid], c.trail[pid], self.anchor[pid] = nil, nil, nil, nil
  c.remoteT = c.remoteT or {}
  c.remoteT[pid] = now
  c.api.move(it, target)
  return true
end

function M:receive(c, id, r, kind)
  if #id > 400 or (r.f and #r.f > 200) or (kind == "snapshot" and c.tag ~= "C") then return end
  local now = c.api.now()
  r.released = kind == "release" or kind == "snapshot"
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
      if e.pose.held and now - e.at > 0.5 then e.pose.held, e.pose.released = false, true end
      if apply(self, c, id, e.pose, now) then self:drop(id) end
    end
  end
end

return M

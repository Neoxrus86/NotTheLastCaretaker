-- A guest returning the shore end can leave the boat attached to a much
-- shorter line than the host's. Recover only the former agreed length, never
-- a length supplied by the peer. A new berth, reel-in or reset cancels it.
local L = {}
L.__index = L

function L.new()
  return setmetatable({male = {}, serial = 0}, L)
end

local function sameLine(a, b)
  return a.stamp == b.stamp and a.key == b.key and a.peer == b.peer
      and a.size == b.size and a.min == b.min and a.max == b.max
      and math.abs(a.span - b.span) <= math.min(50, 2 * a.size)
end

function L.same(a, b)
  return a and b and a.session and a.session == b.session and a.mate == b.mate
      and sameLine(a.a, b.a) and sameLine(a.b, b.b)
      and a.a.n == b.a.n and a.b.n == b.b.n
end

function L.extension(old, now)
  if not now or not old.session or now.session ~= old.session or now.mate ~= old.mate or not sameLine(old.a, now.a)
      or not sameLine(old.b, now.b) or old.b.n ~= now.b.n then return end
  local add, target = old.a.n - now.a.n, old.a.n * old.a.size
  -- Only pay out, within the observed size of one safe adjustment. Leave
  -- the target inside the current span and the native spool limit.
  if add >= 1 and add <= 6 and add * old.a.size <= 120 and target <= now.a.span
      and target <= now.a.max and now.a.span <= 2 * now.a.n * now.a.size then return add end
end

function L:clear()
  self.base, self.x, self.next = nil, nil, 0
end

function L:forget(k)
  local p = self.base
  if p and (p.a.key == k or p.a.peer == k or p.b.key == k or p.b.peer == k) then self:clear() end
end

function L:retire(id)
  if self.base and (self.base.a.id == id or self.base.b.id == id) then self:clear() end
end

function L:socket(k, side)
  self:forget(k)
  self.male[k] = side == "Male" or nil
end

-- The normal hold changes just the two current sockets. Once the post-
-- release sample has been taken, any further local change supersedes it.
function L:change(k, peer)
  local a, x = self.base.a, self.x
  if self.role == "C" and x and not x.at and (k == a.key or k == a.peer)
      and (peer == "-" or peer == (k == a.key and a.peer or a.key)) then return end
  self:forget(k)
end

local function token(v)
  return type(v) == "string" and #v <= 32 and v:find("^%d+%-%d+$")
end

function L:session(c, on, t)
  self:clear()
  self.token, self.peer, self.last = nil, nil, 0
  if not on or not token(t) or not c.api.berthPair or not c.api.cargoWorld or not c.transportId then return end
  local w = c.api.cargoWorld()
  if type(w) == "string" and #w == 32 and not w:find("[^0-9a-f]") and (c.tag == "H" or c.tag == "C") then
    self.token, self.world, self.role, self.transport = t, w, c.tag, c.transportId
  end
end

function L:ready(c)
  if not self.token or not c.connected or c.wantSnapshot or not token(c.sentSnapshot) then return false end
  self.peer = self.peer or c.sentSnapshot
  return c.sentSnapshot == self.peer and self.role == c.tag and c.transportId == self.transport
      and c.api.cargoWorld() == self.world
end

-- Discover exactly two secured moorings. A spare is part of the evidence
-- throughout. Key order follows the operated end, never a berth number.
function L:capture(c)
  local k, p, z, q
  for key in pairs(self.male) do
    local a = c.socks[key]
    local b = a and c.socks[a.last]
    if b and b.last == key and a.has and b.has and c.mooring(a.last) == "Female" then
      if z then return end
      if k then z, q = key, a.last else k, p = key, a.last end
    end
  end
  if z and #k <= 400 and #p <= 400 and #z <= 400 and #q <= 400 then return c.api.berthPair(k, p, z, q) end
end

local function orient(p, key)
  if p and p.a.key == key then return p end
  if p and p.b.key == key then return {a = p.b, b = p.a, mate = p.mate, session = p.session} end
end

local function read(c, p, held)
  return c.api.berthPair(p.a.key, p.a.peer, p.b.key, p.b.peer, held)
end

-- Both Q tokens and the transfer id must match the current handshake.
-- The two peers independently construct the full string from local readings.
function L:stamp(p, serial)
  local guest, host = self.token, self.peer
  if self.role == "H" then guest, host = host, guest end
  return table.concat({self.world, guest, host, serial, p.a.key, p.a.peer, p.b.key, p.b.peer,
    p.a.n, p.a.size, p.b.n, p.b.size}, "\t")
end

function L:warn(c, why)
  self:clear()
  c.api.log("cable7 length unconfirmed, left unchanged (" .. why .. ")")
end

-- Ordered after the guest's H and before the first C/R poll.
function L:hand(c, key, item)
  if not self:ready(c) then return end
  if not key then
    if self.x and c.tag == "C" then self.x.ended = c.api.now() end
    return
  end
  local p = not self.x and orient(self.base, key)
  self:clear()
  if c.tag ~= "C" or item ~= c.MOORING_ITEM or c.mooring(key) ~= "Male" then return end
  if not p or c.handKey or c.remoteHand or c.moor then return self:warn(c, "initial pair") end
  local grip = read(c, p, true)
  if not grip or grip.session ~= p.session or grip.a.stamp ~= p.a.stamp or grip.mate ~= p.mate
      or not sameLine(grip.b, p.b) or grip.b.n ~= p.b.n then return self:warn(c, "guest grip") end
  self.serial, self.base = self.serial + 1, p
  self.x = {stamp = self:stamp(p, self.serial), start = c.api.now()}
  c:send("b7", "B", self.x.stamp)
end

function L:returned(c, m, target)
  local x = self.x
  if not x or x.moor ~= m then return end
  if not self:ready(c) or target ~= m.prior or not m.ended or m.removed
      or c.handKey or not L.same(self.base, read(c, self.base)) then return self:warn(c, "host return") end
  x.moor, x.ended = nil, c.api.now()
end

function L:receive(c, f)
  if #f ~= 14 or not self:ready(c) or f[3] ~= self.world or #f[6] > 9
      or not f[6]:match("^[1-9]%d*$") then return end
  local stamp, now, x = table.concat(f, "\t", 3), c.api.now(), self.x
  if f[2] == "B" and c.tag == "H" then
    local n, m = tonumber(f[6]), c.moor
    if n <= self.last or x or not m or not m.id or m.ended or m.direct or m.key ~= c.handKey
        or m.key ~= f[7] or m.prior ~= f[8] or f[4] ~= self.peer or f[5] ~= self.token then return end
    local p = orient(self:capture(c), m.key)
    if not p or m.id ~= p.a.id or self:stamp(p, n) ~= stamp then return self:warn(c, "host pair") end
    self.base, self.last, self.x = p, n, {stamp = stamp, start = now, moor = m}
    return
  end
  if not x or x.stamp ~= stamp or not x.ended or now - x.ended > 5 or now - x.start > 60
      or c.moor or c.handKey or c.remoteHand or c.hand and c.hand ~= "-" then return end
  if f[2] == "Q" and c.tag == "H" and now >= x.ended + 0.25 then
    if not L.same(self.base, read(c, self.base)) then return self:warn(c, "host recheck") end
    self:clear()
    c:send("b7", "A", stamp)
    c.api.log("cable7 length host confirmed original pair")
  elseif f[2] == "A" and c.tag == "C" and x.sent and now - x.sent <= 1 then
    x.accepted = true
  end
end

function L:tick(c, now)
  local x, p = self.x, self.base
  if not self.token or not x and (c.tag ~= "C" or p or now < self.next) then return end
  if not self:ready(c) then
    if x then self:warn(c, "session") end
    return
  end
  if not x then
    if not c.moor and not c.handKey and (not c.hand or c.hand == "-") then
      self.next = now + 5
      self.base = self:capture(c)
    end
    return
  end
  if now - x.start > 60 or x.ended and now - x.ended > 5 or x.moor and c.moor ~= x.moor then
    return self:warn(c, "expired")
  end
  if c.tag ~= "C" or not x.ended or now < x.ended + 0.8 then return end
  if c.hand ~= "-" or c.moor or c.handKey or c.remoteHand then return self:warn(c, "hand") end
  if x.sent then
    if now - x.sent > 1 then return self:warn(c, "reply") end
    if x.accepted then
      self:clear()
      local confirmed = c.api.restoreBerthLength(p, x.short)
      c.api.log(confirmed and ("cable7 length restored "..x.short.a.n*x.short.a.size.." -> "..p.a.n*p.a.size)
        or "cable7 length final readback unconfirmed, no retry")
    end
    return
  end
  if x.at and now - x.at < 0.4 then return end
  local current = read(c, p)
  if L.same(p, current) then return self:clear() end
  if not L.extension(p, current) then return self:warn(c, "guest geometry") end
  if not x.short then
    x.at, x.short = now, current
  elseif L.same(x.short, current) then
    x.sent = now
    c:send("b7", "Q", x.stamp)
  else self:warn(c, "unstable") end
end

return L

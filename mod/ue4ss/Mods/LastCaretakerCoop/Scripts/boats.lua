-- The Last Caretaker Co-op - unofficial multiplayer mod, MIT license
-- Shared boats. Pure logic: every Unreal call goes through `api`.
-- Message: b key x y z yaw vx vy turn driven
-- Whoever drives decides where the boat is; with nobody at the helm the host decides. Waves stay local: only the
-- horizontal position and the heading travel, so the boat always floats on the water each player sees.
local B = {}
B.__index = B
local KEEP = 3 -- seconds of authority after leaving the helm (the boat is still coasting)

local ALIVE = 1.5 -- seconds without messages after which the helm is free again
local FRESH = 5 -- a position older than this is never followed (the owner at rest repeats it every 2 s)
local TIE = 1 -- seconds: taken at the same moment, the host keeps it
function B.new(api) return setmetatable({ api = api, boats = {}, known = {}, host = false, next = 0 }, B) end
function B:add(key, h) self.boats[key] = { h = h, send = 0, mine = 0 } end
function B:remove(key) self.boats[key] = nil end
function B:wake() for _, b in pairs(self.boats) do b.send = 0 end end

-- rotation matrix of an Unreal rotator (rows: forward, right, up)
local function axes(r)
  local sp, cp = math.sin(math.rad(r.p)), math.cos(math.rad(r.p))
  local sy, cy = math.sin(math.rad(r.w)), math.cos(math.rad(r.w))
  local sr, cr = math.sin(math.rad(r.r)), math.cos(math.rad(r.r))
  return { cp * cy, cp * sy, sp }, { sr * sp * cy - cr * sy, sr * sp * sy + cr * cy, -sr * cp },
    { -(cr * sp * cy + sr * sy), cy * sr - cr * sp * sy, cr * cp }
end
local function wrap(a) return (a + 180) % 360 - 180 end
B.wrap = wrap
-- world point -> coordinates on the deck, and back. t = pose of the boat { x, y, z, p, w, r }
function B.toDeck(t, x, y, z, yaw)
  local f, r, u = axes(t)
  local dx, dy, dz = x - t.x, y - t.y, z - t.z
  return dx * f[1] + dy * f[2] + dz * f[3], dx * r[1] + dy * r[2] + dz * r[3], dx * u[1] + dy * u[2] + dz * u[3], wrap(yaw - t.w)
end
function B.toWorld(t, x, y, z, yaw)
  local f, r, u = axes(t)
  return t.x + x * f[1] + y * r[1] + z * u[1], t.y + x * f[2] + y * r[2] + z * u[2], t.z + x * f[3] + y * r[3] + z * u[3], wrap(yaw + t.w)
end
function B.turn(t, x, y) -- deck direction -> world direction, heading only
  local c, s = math.cos(math.rad(t.w)), math.sin(math.rad(t.w))
  return x * c - y * s, x * s + y * c
end

function B:tick(now)
  if now < self.next then return end
  self.next = now + 0.035
  for key, b in pairs(self.boats) do
    local s = self.api.state(b.h)
    if s then
      if s.driven then
        if now >= b.mine then b.send = 0 end
        b.mine = now + KEEP
      end
      if not s.driven then b.since = nil elseif not b.since then b.since = now end
      if self.api.lock then
        local busy = b.r ~= nil and b.r.helm and now - b.got < ALIVE
        if not busy then b.theirs = nil elseif not b.theirs then b.theirs = now end
        if busy and s.driven and now >= (b.nextOut or 0) then
          local ahead = b.since - b.theirs -- > 0: the other player was there first
          local out
          if math.abs(ahead) <= TIE then out = not self.host else out = ahead > 0 end
          if out then
            b.nextOut = now + 0.5
            b.mine = now
            s.driven = false
            self.api.eject(b.h)
          end
        end
        if busy ~= b.locked or (busy and now >= (b.nextLock or 0)) then
          b.locked, b.nextLock = busy, now + 1
          self.api.lock(key, b.h, busy and not s.driven)
        end
      end
      local here = now < b.mine
      local there = b.r and b.r.driven and now - b.got < 1
      local mine
      if here and there then mine = self.host else mine = here or (not there and self.host) end
      if here and not there then mine = true end
      if there and s.driven ~= (b.r.helm or false) then mine = s.driven end -- who is at the helm beats who has just left it
      if mine then
        local speed = math.abs(s.vx) + math.abs(s.vy)
        if now >= b.send then
          b.send = now + ((here or speed > 40 or math.abs(s.turn) > 1) and 0.07 or 2)
          self.api.send("b", key, string.format("%.1f", s.x), string.format("%.1f", s.y), string.format("%.1f", s.z), string.format("%.2f", s.w),
            string.format("%.1f", s.vx), string.format("%.1f", s.vy), string.format("%.2f", s.turn), s.driven and "2" or here and "1" or "0")
        end
      elseif b.r and now - b.got < FRESH then
        self:follow(b, s, now)
      end
    end
  end
end
function B:follow(b, s, now)
  local r = b.r
  local age = math.min(now - b.got, 0.6)
  local x, y = r.x + r.vx * age, r.y + r.vy * age
  local dx, dy, dw = x - s.x, y - s.y, wrap(r.w + r.turn * age - s.w)
  local d = math.sqrt(dx * dx + dy * dy)
  if d > 3000 then
    self.api.jump(b.h, x, y, r.z, r.w)
    return
  end
  local moving = now - b.got < 1 and math.abs(r.vx) + math.abs(r.vy) > 40
  -- at rest small differences are left to the water: pushing a moored boat would only make it shake
  if not moving and d < 40 and math.abs(dw) < 2 then return end
  local vx, vy, turn = 0, 0, 0
  if now - b.got < 1 then vx, vy, turn = r.vx, r.vy, r.turn end
  local function cap(v, m) return math.max(-m, math.min(m, v)) end
  self.api.steer(b.h, vx + cap(dx * 2, 800), vy + cap(dy * 2, 800), turn + cap(dw * 2, 40))
end
local function num(s, m)
  local n = tonumber(s)
  if n and n == n and n > -m and n < m then return n end
end
function B:receive(f)
  if #f~=10 or (f[10]~="0" and f[10]~="1" and f[10]~="2") then return end
  local key = f[2]
  local r = { x = num(f[3], 1e9), y = num(f[4], 1e9), z = num(f[5], 1e9), w = num(f[6], 1000), vx = num(f[7], 20000), vy = num(f[8], 20000), turn = num(f[9], 720), driven = f[10] == "1" or f[10] == "2", helm = f[10] == "2" }
  if not key or not (r.x and r.y and r.z and r.w and r.vx and r.vy and r.turn) then return end
  local b = self.boats[key]
  if b then b.r, b.got = r, self.api.now() end
end
return B

-- The Last Caretaker Co-op - unofficial multiplayer mod, MIT license
-- Shared boats. Pure logic: every Unreal call goes through `api`.
-- Message: b key x y z yaw vx vy turn driven [throttle steering]
-- Whoever drives decides where the boat is; with nobody at the helm the host decides. Waves stay local: only the
-- horizontal position and the heading travel, so the boat always floats on the water each player sees.
local D = require("coop_diag")
-- Aggregates only. Saturate exceptional numeric inputs before passing them to diagnostics.
local function amount(n)
  return n >= 0 and n < 2147483647 and math.floor(n + 0.5) or 2147483647
end
local B = {}
B.__index = B
local KEEP = 3 -- seconds of authority after leaving the helm (the boat is still coasting)

local ALIVE = 1.5 -- seconds without messages after which the helm is free again
local FRESH = 5 -- a position older than this is never followed (the owner at rest repeats it every 2 s)
local TIE = 1 -- seconds: taken at the same moment, the host keeps it
function B.new(api) return setmetatable({ api = api, boats = {}, known = {}, host = false, next = 0 }, B) end
local function clear(self,key,b,now)
  if b.locked and self.api.lock then self.api.lock(key,b.h,false) end
  if self.api.followControls then self.api.followControls(b.h,nil,now,false) end
  b.locked,b.r,b.got,b.theirs=nil,nil,nil,nil
  b.far,b.nextJump=nil,nil
end
function B:add(key, h)
  if self.boats[key] then self:remove(key) end
  self.boats[key] = { h = h, send = 0, mine = 0 }
end
function B:remove(key)
  local b=self.boats[key]
  if b then clear(self,key,b,self.api.now()) end
  self.boats[key]=nil
end
function B:wake() for _, b in pairs(self.boats) do b.send,b.last = 0,nil end end
function B:reset()
  for key,b in pairs(self.boats)do
    clear(self,key,b,self.api.now())
    self.boats[key]={h=b.h,send=0,mine=0}
  end
  self.next=0
end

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
      b.missing=nil
      if s.driven then
        if now >= b.mine then b.send = 0 end
        b.mine = now + KEEP
      end
      if s.driven and not b.since or not s.driven and b.since then
        D.event("boat", "helm", D.ref(key), s.driven and 1 or 0, self.host and 1 or 0)
      end
      if not s.driven then b.since = nil elseif not b.since then b.since = now end
      if self.api.lock then
        local busy = b.r ~= nil and b.r.helm and now - b.got < ALIVE
        if not busy then b.theirs = nil elseif not b.theirs then b.theirs = now end
        if busy and s.driven then
          local ahead = b.since - b.theirs -- > 0: the other player was there first
          -- A long delay can make both players believe they arrived first.
          -- A known earlier guest keeps the seat. Otherwise the host wins.
          local out=not self.host or ahead>TIE
          if out then
            b.mine = now
            if now<(b.nextOut or 0) then goto nextBoat end
            b.nextOut = now + 0.5
            -- Never steer, jump or announce a second owner while waiting
            -- for the native controller to release the seat.
            if not self.api.eject(b.h) then goto nextBoat end
            D.event("boat", "ejected", D.ref(key), self.host and 1 or 0)
            s.driven = false
          end
        end
        local locked=busy and not s.driven
        if locked ~= b.locked or (locked and now >= (b.nextLock or 0)) then
          b.locked, b.nextLock = locked, now + 1
          self.api.lock(key, b.h, locked)
        end
      end
      local here = now < b.mine
      local there = b.r and b.r.driven and now - b.got < 1
      local mine
      if here and there then mine = self.host else mine = here or (not there and self.host) end
      if here and not there then mine = true end
      if there and s.driven ~= (b.r.helm or false) then mine = s.driven end -- who is at the helm beats who has just left it
      if s.driven then mine=true end
      if self.api.followControls then
        local fresh=not mine and b.r and b.r.helm and now>=b.got and now-b.got<.55
        self.api.followControls(b.h,fresh and b.r or nil,now,s.driven)
      end
      if mine then
        local speed = math.abs(s.vx) + math.abs(s.vy)
        local l=b.last
        local changed=l and now-l.at>=.16 and ((s.x-l.x)^2+(s.y-l.y)^2>3^2 or math.abs(wrap(s.w-l.w))>.2)
        if now >= b.send or changed or l and l.driver~=s.driven then
          b.last={at=now,x=s.x,y=s.y,w=s.w,driver=s.driven}
          b.send = now + ((here or speed > 40 or math.abs(s.turn) > 1) and 0.07 or 2)
          local fields={"b", key, string.format("%.1f", s.x), string.format("%.1f", s.y), string.format("%.1f", s.z), string.format("%.2f", s.w),
            string.format("%.1f", s.vx), string.format("%.1f", s.vy), string.format("%.2f", s.turn), s.driven and "2" or here and "1" or "0"}
          if s.driven and self.api.controls then
            local t,r=self.api.controls(b.h)
            if t and r then fields[11],fields[12]=string.format("%.3f",t),string.format("%.3f",r) end
          end
          self.api.send(table.unpack(fields))
        end
      elseif b.r and now - b.got < FRESH then
        self:follow(b, s, now)
      end
    else
      b.missing=b.missing or now
      if now-b.missing>=.55 or b.got and now-b.got>=.55 then
        clear(self,key,b,now)
        b.mine,b.since,b.send,b.last=0,nil,0,nil
      end
    end
    ::nextBoat::
  end
end
function B:follow(b, s, now)
  local r = b.r
  local dt=math.max(0,now-b.got)
  local lead=dt<.35 and self.api.lead and self.api.lead(now)
  if not (type(lead)=="number" and lead>=0 and lead<=.16) then lead=0 end
  local age = math.min(dt+lead, 0.6)
  local x, y = r.x + r.vx * age, r.y + r.vy * age
  local dx, dy, dw = x - s.x, y - s.y, wrap(r.w + r.turn * age - s.w)
  local d = math.sqrt(dx * dx + dy * dy)
  D.sample("boat", "age_ms", amount(dt * 1000))
  D.sample("boat", "lead_ms", amount(lead * 1000))
  D.sample("boat", "error_mm", amount(d * 10))
  D.sample("boat", "yaw_mdeg", amount(math.abs(dw) * 1000))
  if dt>.55 and (r.driven or math.abs(r.vx)+math.abs(r.vy)>40 or d>3000) then D.add("boat", "reject_old"); return end
  if d > 3000 then
    -- An outlier or failed native move must not teleport the barge and
    -- everyone on deck once per frame. Require two plausible fresh poses.
    local prev=b.far
    if prev and prev.r==r then return end
    D.add("boat", "far_seen")
    b.far={r=r,at=b.got}
    if prev and b.got>prev.at and b.got-prev.at<=2.8 and dt<.35 and now>=(b.nextJump or 0)
        and (prev.r.x-r.x)^2+(prev.r.y-r.y)^2<(400+2500*(b.got-prev.at))^2 then
      b.nextJump=now+2
      D.event("boat", "jump", amount(d), amount(dt * 1000), amount((b.got - prev.at) * 1000))
      self.api.jump(b.h,x,y,r.z,r.w)
    end
    return
  end
  b.far=nil
  if dt < .45 and type(s.z) == "number" and type(r.z) == "number" then
    D.sample("boat", "fresh_z_mm", amount(math.abs(r.z - s.z) * 10))
  end
  local moving = dt<.45 and (math.abs(r.vx)+math.abs(r.vy)>40 or r.drift)
  -- at rest small differences are left to the water: pushing a moored boat would only make it shake
  if not moving and d < 9 and math.abs(dw) < .6 then D.add("boat", "quiet"); return end
  local vx, vy, turn = 0, 0, 0
  if dt<.45 then vx, vy, turn = r.vx, r.vy, r.turn end
  local function cap(v, m) return math.max(-m, math.min(m, v)) end
  local ux, uy, uw = vx + cap(dx * 2, 800), vy + cap(dy * 2, 800), turn + cap(dw * 2, 40)
  self.api.steer(b.h, ux, uy, uw)
  if moving then D.add("boat", "steer_move")
  elseif dt < .45 then D.add("boat", "steer_rest")
  else
    D.add("boat", "steer_late")
    -- A past velocity can move the projected target outside the rest thresholds.
    if (r.x - s.x)^2 + (r.y - s.y)^2 < 81 and math.abs(wrap(r.w - s.w)) < .6 then
      D.add("boat", "project_only")
    end
  end
  if math.abs(dx) > 400 or math.abs(dy) > 400 or math.abs(dw) > 20 then D.add("boat", "clipped") end
  D.sample("boat", "demand_cms", amount(math.sqrt(ux * ux + uy * uy)))
  D.sample("boat", "demand_mdps", amount(math.abs(uw) * 1000))
end
local function num(s, m)
  local n = tonumber(s)
  if n and n == n and n > -m and n < m then return n end
end
function B:receive(f)
  if (#f~=10 and #f~=12) or (f[10]~="0" and f[10]~="1" and f[10]~="2") then return end
  local key = f[2]
  local r = { x = num(f[3], 1e9), y = num(f[4], 1e9), z = num(f[5], 1e9), w = num(f[6], 1000), vx = num(f[7], 20000), vy = num(f[8], 20000), turn = num(f[9], 720), driven = f[10] == "1" or f[10] == "2", helm = f[10] == "2" }
  if not key or not (r.x and r.y and r.z and r.w and r.vx and r.vy and r.turn) then return end
  local b = self.boats[key]
  if not b then return end
  if #f==12 then
    if not r.helm then return end
    r.throttle,r.steering=num(f[11],1.001),num(f[12],1.001)
    if not r.throttle or not r.steering or math.abs(r.throttle)>1 or math.abs(r.steering)>1 then return end
  end
  local now=self.api.now()
  if b.r and now>=b.got and now-b.got<.65 then
    r.drift=(r.x-b.r.x)^2+(r.y-b.r.y)^2>2^2
  end
  if b.r and now >= b.got then D.sample("boat", "recv_gap_ms", amount((now - b.got) * 1000)) end
  if r.helm and not (b.r and b.r.helm) or not r.helm and b.r and b.r.helm then
    D.event("boat", "peer_helm", D.ref(key), r.helm and 1 or 0)
  end
  b.r,b.got=r,now
end
return B

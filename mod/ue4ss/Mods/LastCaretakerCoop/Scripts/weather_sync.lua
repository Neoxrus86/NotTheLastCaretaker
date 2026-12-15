-- The Last Caretaker co-op. Sample the active world, never an arbitrary menu world.
-- h  hours|-  sunset|-  climate[,wind]|-  sequence  [hostClimate,wind]
-- h  ack  sequence  levelHours|-  subsystemHours|-  localClimate,wind|-
-- The ack is a new measurement BEFORE the next correction, not an echo.
local PersistentClock = require("world_clock")
local D = require("coop_diag")
local S = {}
S.__index = S
local CLIMATE = { "MaxTemp", "MinTemp", "Temperature", "Precipitation", "Thunder", "CloudCoverage", "FogDensity" }
local WIND = { "Direction", "SpeedInKm" }
-- Generous sanity bounds, not assumptions that cloud/precipitation values are percentages.
local LIMITS = {500, 500, 500, 10000, 100, 100, 1000, 3600, 1000}
local EPS = {.02, .02, .02, .001, .001, .001, .001, .05, .02}
local function guarded(fn, ...)
  local ok, a, b = pcall(fn, ...)
  if ok then return a, b end
end
local function valid(o) return o and o:IsValid() end
local function eligible(o, world)
  if not valid(o) then return false end
  local n = o:GetFullName()
  if n:find("Default__", 1, true) or n:find("_GEN_VARIABLE", 1, true) then return false end
  local w = guarded(function() return o:GetWorld() end)
  if valid(w) then return w:GetAddress() == world:GetAddress() end
  local owner = o
  for _ = 1, 3 do
    owner = owner:GetOuter()
    if not valid(owner) then return false end
    if owner:GetAddress() == world:GetAddress() then return true end
  end
  return false
end
local function find(name, world, level)
  local only, count = nil, 0
  for _, o in pairs(guarded(FindAllOf, name) or {}) do
    if guarded(eligible, o, world) then
      if level and guarded(function()
        local p, l = world.PersistentLevel, o:GetLevel()
        return valid(l) and valid(p) and l:GetAddress() == p:GetAddress()
      end) then return o end
      only, count = o, count + 1
    end
  end
  if count == 1 then return only end
end
local function sane(v, max)
  return type(v) == "number" and v >= -max and v <= max
end
local function parameter(i, n)
  return LIMITS[i] and sane(n, LIMITS[i]) and (i <= 3 or i == 8 or n >= 0)
end
local function hour(v)
  if sane(v, 24) and v >= 0 then return v end
end
-- Normalise for transport and restore the guest object's own unit on write.
local function clock(st)
  local t, sunset = hour(st.Time.TimeOfDay), hour(st.Time.Sunset)
  if t and sunset and sunset > 0 and sunset <= 1.5 and t <= 1 then return t * 24, sunset * 24 end
  return t, sunset
end
local function diff(a, b) return math.abs((a - b + 12) % 24 - 12) end
local function fields(c, w)
  local v = {}
  for i, name in ipairs(CLIMATE) do v[i] = c[name] end
  for i = 1, 7 do if not parameter(i, v[i]) then return end end
  local direction, speed = guarded(function() return w.Direction, w.SpeedInKm end)
  if parameter(8,direction) and parameter(9,speed) then v[8], v[9] = direction, speed end
  return v
end
local function current(ws) return fields(ws.CurrentClimate, guarded(function() return ws.CurrentWind end)) end
local function climate(st) return fields(st.Climate, st.Wind) end
local function csv(v)
  if not v then return "-" end
  local out = {}
  for i=1,#v do out[i]=string.format("%.4f", v[i]) end
  return table.concat(out, ",")
end
local function decode(s)
  if type(s) ~= "string" or #s > 200 then return end
  local v = {}
  for token in (s .. ","):gmatch("([^,]*),") do
    local i, n = #v + 1, tonumber(token)
    if not parameter(i, n) then return end
    v[i] = n
  end
  if #v == 7 or #v == 9 then return v end
end
local function fmt(t) return t and string.format("%.5f", t) or "-" end
local function summary(v)
  return v and string.format("temp=%.2f rain=%.3f windKmh=%s clouds=%.3f", v[3], v[4], fmt(v[9]), v[6]) or "no-climate"
end
local function observedDefault(v)
  -- Fingerprint of the frozen CurrentWorldState captured in 690 host packets.
  local default = {24, 15, 20, 0, 1, .25, 0, 90, 1}
  for i=1,#v do if math.abs(v[i] - default[i]) > .0001 then return false end end
  return true
end
-- Ack numbers are short-lived climate packet serials, never object IDs.
-- Use the four-decimal wire values on both sides of an existing ack.
local function fixed(x) return math.floor(x*10000+.5) end
local function readback(seq, v)
  if not v or not v[9] or observedDefault(v) or seq>2147483647 then
    D.add("water","wx_ack_gap")
    return
  end
  D.event("water","wx_ack",seq,fixed(v[3]),fixed(v[4]),fixed(v[8]),fixed(v[9]),
    fixed(v[6]),fixed(v[7]),fixed(v[5]))
end
function S.new(log)
  local self = setmetatable({ log = log }, S)
  self:reset()
  return self
end
function S:reset()
  self.wxAt, self.wxNext = nil, 0
  self.timer = PersistentClock.new(self.log, eligible)
  self.level, self.ws, self.worldId, self.role = nil, nil, nil, nil
  self.levelTry, self.weatherTry, self.nextPoll = 0, 0, 0
  self.nextLog, self.nextAck, self.seq, self.nextTime = 0, 0, 0, 0
  self.tracks, self.pending, self.ack, self.last, self.lastAck = {}, nil, nil, nil, nil
end
function S:objects(now, world)
  if now >= self.levelTry and not guarded(eligible, self.level, world) then
    self.tracks.l = nil
    self.level = find("VoyageLevelScriptActor", world, true)
    self.levelTry = now + 15
  end
  if now >= self.weatherTry and not guarded(eligible, self.ws, world) then
    self.tracks.s = nil
    self.ws = find("BP_VoyageWeatherSubsystem_C", world) or find("VoyageWeatherSubsystem", world)
    self.weatherTry = now + 15
  end
  if self.level and not guarded(valid, self.level) then self.level, self.levelTry = nil, 0 end
  if self.ws and not guarded(valid, self.ws) then self.ws, self.weatherTry = nil, 0 end
end
local function sample(self)
  local level = guarded(function() return self.level:GetWorldState() end)
  local sub = guarded(function() return self.ws.CurrentWorldState end)
  local l, ls = guarded(clock, level)
  local s, ss = guarded(clock, sub)
  local direct = guarded(current, self.ws)
  return { level = level, sub = sub, l = l, s = s, ls = ls, ss = ss, direct = direct }
end
local function moving(self, key, value, now)
  -- Two independent samples are needed. Do not send a clock that never ticks.
  local track = self.tracks[key] or {}
  self.tracks[key] = track
  if not value then track.moved = nil
  elseif track.value and diff(value, track.value) > 1e-6 then track.moved = now end
  track.value = value
  return value and track.moved and now - track.moved < 3
end
-- A storm edge may separate two players. Query the host's world at the
-- received guest pose, including native volume blending and wind. Retain a
-- sample of the host's own climate so nearby systems in that area can
-- continue to query it on the other computer.
local function atPeer(ws,now,peer)
  if not peer or not sane(peer.t,1e9) or now<peer.t or now-peer.t>1.65
      or not sane(peer.x,1e7) or not sane(peer.y,1e7) or not sane(peer.z,1e7) then return end
  local c,w,water={},{},{}
  if not ws:GetWeather({X=peer.x,Y=peer.y,Z=peer.z},c,w,water) then return end
  local v=fields(c,w)
  if v and v[9] and not observedDefault(v) then return v end
end
function S:host(now, data, send, peer)
  self.wxAt = now
  local level = moving(self, "l", data.l, now)
  local sub = moving(self, "s", data.s, now)
  local t, sunset, source
  if level then t, sunset, source = data.l, data.ls, data.level
  elseif sub then t, sunset, source = data.s, data.ss, data.sub end
  local v = data.direct
  if v and observedDefault(v) then v = nil end
  if source and (not v or not v[9]) then
    local backup = guarded(climate, source)
    if not v then v = backup
    elseif backup and not observedDefault(backup) then v[8], v[9] = backup[8], backup[9] end
  end
  if v and observedDefault(v) then v = nil end
  local remote=guarded(atPeer,self.ws,now,peer)
  local home=remote and v and v[9] and v or nil
  if remote then v=remote end
  -- The persistent timeline is sent separately in its native units.
  if self.timer.primary then t, sunset = nil, nil end
  -- Independent climate updates remain possible if neither clock is live.
  if t or v then
    self.seq = self.seq + 1
    local packet={"h",fmt(t),fmt(sunset),csv(v),tostring(self.seq)}
    if home then packet[6]=csv(home) end
    send(table.concat(packet,"\t"))
  end
  if v and v[9] then D.sample("water","wx_peer",remote and 1 or 0)
  else D.add("water","wx_no_target") end
  if now >= self.nextLog then
    if v and v[9] and self.seq<=2147483647 then
      D.event("water","wx_target",self.seq,remote and 1 or 0,fixed(v[3]),fixed(v[4]),
        fixed(v[8]),fixed(v[9]),fixed(v[6]),fixed(v[7]))
    end
    self.nextLog = now + 15
    self.log("sky host seq=" .. self.seq .. " level=" .. fmt(data.l) .. " sub=" .. fmt(data.s)
      .. " sent=" .. fmt(t) .. " " .. summary(v) .. (remote and " source=peer-point" or " source=local"))
  end
end
local function sequence(s)
  if type(s) == "string" and #s <= 10 and s:match("^[1-9]%d*$") then return tonumber(s) end
end
function S:receive(f, role)
  if self.timer:receive(f, role) then return end
  if role == "H" then
    if f[1] == "ack" and #f == 5 then
      local seq = sequence(f[2])
      if seq and seq <= self.seq and seq > (self.lastAck or 0) then
        local l,s,v = hour(tonumber(f[3])),hour(tonumber(f[4])),decode(f[5])
        if (f[3] ~= "-" and not l) or (f[4] ~= "-" and not s) or (f[5] ~= "-" and not v) then return end
        self.lastAck = seq
        if self.wxAt and self.wxAt>=self.wxNext then
          self.wxNext=self.wxAt+5
          readback(seq,v)
        end
        self.log("sky guest readback seq=" .. seq .. " level=" .. fmt(l) ..
          " sub=" .. fmt(s) .. " " .. summary(v))
      end
    end
    return
  end
  local seq, t, v = sequence(f[4]), hour(tonumber(f[1])), decode(f[3])
  if role ~= "C" or (#f~=4 and #f~=5) or not seq or not (t or v) then return end
  local home=decode(f[5])
  if #f==5 and (not home or not home[9] or not v or not v[9]) then return end
  if f[2] ~= "-" and not hour(tonumber(f[2])) then return end
  if f[1] ~= "-" and not t or f[3] ~= "-" and not v then return end
  local now = os.clock()
  local prev = self.pending or self.last
  if prev and now-prev.at<3.5 and seq<=prev.seq then return end
  self.pending = { t = t, v = v, home = home, seq = seq, at = now }
end
local function setClimate(ws, v)
  local c, w = ws.CurrentClimate, guarded(function() return ws.CurrentWind end)
  for i,name in ipairs(CLIMATE) do
    local cur = c[name]
    if parameter(i,cur) and math.abs(cur-v[i]) > EPS[i] then c[name] = v[i] end
  end
  if w and v[9] then
    for i,name in ipairs(WIND) do
      local k,cur = 7+i,w[name]
      if parameter(k,cur) and math.abs(cur-v[k]) > EPS[k] then w[name] = v[k] end
    end
  end
end
local function setClock(st, t)
  local sunset = hour(st.Time.Sunset)
  st.Time.TimeOfDay = sunset and sunset > 0 and sunset <= 1.5 and t / 24 or t
end
function S:guest(now, data, send)
  local levelLive = moving(self, "l", data.l, now)
  local subLive = moving(self, "s", data.s, now)
  if self.ack and now >= self.ack.due then
    if now - self.ack.due < 2 then
      local serial, values=self.ack.seq,csv(data.direct)
      send(table.concat({"h","ack",tostring(serial),fmt(data.l),fmt(data.s),values}, "\t"))
      readback(serial,decode(values))
    end
    self.ack = nil
    self.nextAck = now + 10
  end
  local p = self.pending
  self.pending = nil
  if p and now - p.at < 2.5 then
    self.last = p
    local report = now >= self.nextLog
    local action = "skip"
    -- Never copy local weather, wave seeds, or a frozen template to the level.
    -- A correction is allowed only for the guest clock observed to advance.
    if not self.timer.primary and p.t and now >= self.nextTime then
      if levelLive and diff(p.t, data.l) > 1/60 then
        self.nextTime, self.tracks.l, self.tracks.s = now + 3, nil, nil
        local ok, err = pcall(function()
          setClock(data.level, p.t)
          self.level:SetWorldState(data.level, 0.0)
        end)
        action = ok and "level" or "level failed " .. tostring(err)
        data.level, data.sub = nil, nil
      elseif not levelLive and subLive and diff(p.t, data.s) > 1/60 then
        self.nextTime, self.tracks.s = now + 3, nil
        local ok, err = pcall(setClock, data.sub, p.t)
        action = ok and "sub" or "sub failed " .. tostring(err)
      end
    end
    if report then
      self.nextLog = now + 15
      self.log("sky guest seq=" .. p.seq .. " requested=" .. fmt(p.t) .. " " .. summary(p.v)
        .. " clock=" .. action)
    end
    if now >= self.nextAck and not self.ack then self.ack = { due = now + .4, seq = p.seq } end
  end
  -- The local weather simulation may recompute its outputs between packets.
  -- Never keep replaying an old packet when the host or bridge goes away.
  if self.last and now - self.last.at > 2.5 then self.last = nil end
  if self.last and self.last.v and data.direct then
    local ok, err = pcall(setClimate, self.ws, self.last.v)
    if not ok and now >= (self.nextError or 0) then
      self.nextError = now + 15
      self.log("sky local climate failed: " .. tostring(err))
    end
  end
end
function S:tick(now, world, role, online, send, peer, lead)
  if not online or not valid(world) then
    if self.role or self.pending then self:reset() end
    return
  end
  if self.role and (role ~= self.role or self.worldId ~= world:GetAddress()) then self:reset() end
  self.role, self.worldId = role, world:GetAddress()
  -- On recovery the field packet may already be waiting in the same frame.
  -- Consume the fresh air sample too, rather than removing both volumes
  -- until the ordinary poll timer expires.
  if now < self.nextPoll and not (role=="C" and self.pending and now>=self.pending.at
      and (not self.last or now-self.last.at>1)) then return end
  self.nextPoll = now + (role == "H" and .26 or .15)
  local ok, err = pcall(self.timer.tick, self.timer, now, world, role, send, lead)
  if not ok and now >= (self.nextClockError or 0) then
    self.nextClockError=now+15
    self.log("clock tick failed: "..tostring(err))
  end
  self:objects(now, world)
  local data = sample(self)
  if role == "H" then self:host(now, data, send, peer) else self:guest(now, data, send) end
end
return S

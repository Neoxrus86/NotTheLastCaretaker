-- Sync Test 2. Transport the game's native persistent timeline, not wall time.
-- h wt   seq WorldTime TimeOffset|-
-- h wack seq observedWorldTime TimeOffset|-   (measured after a later tick)
-- Only the guest may update WorldTime. Offset, overrides and dilation stay local.
local Clock = {}
Clock.__index = Clock
local function safe(fn, ...)
  local ok, result = pcall(fn, ...)
  if ok then return result end
end
local function number(v)
  if type(v) == "number" and v >= -1e10 and v <= 1e10 then return v end
end
local function fmt(v) return v and string.format("%.6f", v) or "-" end
local function parse(v)
  if type(v) == "string" and #v <= 24 and v:match("^%-?%d+%.?%d*$") then return number(tonumber(v)) end
end
local function valid(a, w, eligible)
  return eligible(a, w) and not safe(function() return a:IsActorBeingDestroyed() end)
end
local function find(w, eligible)
  local one, count, persistent, n = nil, 0, nil, 0
  for _, a in pairs(safe(FindAllOf, "BP_PersistentWorldTime_C") or {}) do
    if safe(valid, a, w, eligible) then
      count, one = count+1, a
      if safe(function()
        local p, l = w.PersistentLevel, a:GetOuter()
        return p:IsValid() and l:IsValid() and l:GetAddress() == p:GetAddress()
      end) then persistent, n = a, n+1 end
    end
  end
  if count == 1 then return one end
  if n == 1 then return persistent end
end
local function offset(a) return number(safe(function() return a.TimeOffset end)) end
local function value(a) return number(safe(function() return a.WorldTime end)) end
-- Optional display observation only. No blueprint functions are invoked.
local function sky(a)
  local u = safe(function() return a.UDS end)
  if not safe(function() return u:IsValid() end) then return end
  for _, name in ipairs({"Time of Day", "Time_of_Day", "TimeOfDay"}) do
    local x = number(safe(function() return u[name] end))
    if x then return x end
  end
end
function Clock.new(log, eligible)
  return setmetatable({log=log, eligible=eligible, seq=0, nextFind=0, nextLog=0,
    nextSet=0, nextAck=0, lastAck=0, primary=false}, Clock)
end
function Clock:receive(f, role)
  local k = f[1]
  if k ~= "wt" and k ~= "wack" then return false end
  if #f ~= 4 or type(f[2])~="string" or #f[2]>10 or not f[2]:match("^[1-9]%d*$") then return true end
  local seq, raw, off = tonumber(f[2]), parse(f[3]), parse(f[4])
  if not raw or raw < 0 or (not off and f[4]~="-") then return true end
  if k=="wack" then
    if role=="H" and seq<=self.seq and seq>self.lastAck then
      self.lastAck=seq
      self.log("clock guest readback seq="..seq.." raw="..fmt(raw).." offset="..fmt(off))
    end
    return true
  end
  if role~="C" then return true end
  local now, prev = os.clock(), self.remote
  if prev and now-prev.at < 4 and seq<=prev.seq then return true end
  -- Require two increasing host samples, even after a pause or a reconnect.
  self.pending=nil
  if prev and seq>prev.seq and now-prev.at<3 and raw>prev.raw then
    self.pending={seq=seq,raw=raw,off=off,at=now}
  end
  self.remote={seq=seq,raw=raw,at=now}
  return true
end

function Clock:tick(now, w, role, send)
  if self.actor and not safe(valid,self.actor,w,self.eligible) then
    self.actor,self.last,self.at,self.pending,self.ack,self.remote=nil,nil,nil,nil,nil,nil
    self.lastMove,self.nextFind=nil,0
  end
  if not self.actor and now>=self.nextFind then
    self.nextFind=now+5
    self.actor=find(w,self.eligible)
  end
  local a=self.actor
  local raw=a and value(a)
  if raw and raw<0 then raw=nil end
  local forced=a and safe(function() return a.bOverrideTime end)==true
  local advancing=raw and self.last and self.at and now>self.at and now-self.at<3 and raw>self.last
  -- The guest polls at 5 Hz. A clock exposed in whole seconds may not
  -- advance on the exact poll which consumes the host's packet.
  if not raw or forced or (self.last and raw<self.last) then self.lastMove=nil
  elseif advancing then self.lastMove=now end
  self.last,self.at=raw,now
  self.primary=a~=nil or (role=="C" and self.remote and now-self.remote.at<3) or false
  local active=not forced and (advancing or (role=="C" and self.lastMove and now-self.lastMove<1.25))
  local off=a and offset(a)
  local report=now>=self.nextLog
  if report then
    self.nextLog=now+10
    local state=not a and "missing" or not raw and "unreadable" or forced and "override" or active and "running" or "waiting"
    self.log("clock "..role.." "..state.." raw="..fmt(raw).." offset="..fmt(off).." sky="..fmt(a and sky(a)))
  end
  if role=="H" then
    if active then
      self.seq=self.seq+1
      send(table.concat({"h","wt",tostring(self.seq),fmt(raw),fmt(off)},"\t"))
    end
    return
  end
  if role~="C" then return end
  -- Read the actual local property again after the game has had time to tick.
  if self.ack and now>=self.ack.due then
    if raw and now-self.ack.due<2 and not forced then
      send(table.concat({"h","wack",tostring(self.ack.seq),fmt(raw),fmt(off)},"\t"))
      self.nextAck=now+10
    end
    self.ack=nil
  end
  local p=self.pending
  self.pending=nil
  if not p or now-p.at>1.75 or now<p.at or not active then return end
  local delta=p.raw-raw
  local changed=false
  if math.abs(delta)>1 and now>=self.nextSet then
    self.nextSet=now+4
    local ok=pcall(function() a.WorldTime=p.raw end)
    local after=value(a)
    changed=ok and after and math.abs(after-p.raw)<0.1
    self.log("clock guest "..(changed and "corrected" or "write failed").." seq="..p.seq.." before="..fmt(raw)
      .." requested="..fmt(p.raw).." read="..fmt(after).." offset="..fmt(off).." hostOffset="..fmt(p.off))
    -- A write must not count as evidence of the clock advancing on its own.
    self.last,self.lastMove=after,nil
  end
  if (changed or now>=self.nextAck) and not self.ack then self.ack={seq=p.seq,due=now+0.4} end
end
return Clock

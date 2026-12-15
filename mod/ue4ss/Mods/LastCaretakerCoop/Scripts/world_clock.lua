-- Sync Test 2. Transport the game's native persistent timeline, not wall time.
-- h wt   seq WorldTime TimeOffset|-
-- h wack seq observedWorldTime TimeOffset|-   (measured after a later tick)
-- Only the guest may update WorldTime. Offset, overrides and dilation stay local.
local Observer = require("water_diag")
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
  return setmetatable({log=log, eligible=eligible, diag=Observer.new(), seq=0, nextFind=0, nextLog=0,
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
    local dt=now-prev.at
    self.pending={seq=seq,raw=raw,off=off,at=now,regular=dt>=.14 and dt<1,
      realtime=dt>=.14 and dt<1 and math.abs(raw-prev.raw-dt)<.10}
  else
    self.fine=nil
  end
  self.remote={seq=seq,raw=raw,at=now}
  return true
end

-- Small corrections require a stable 1:1 rate on both computers, a fresh
-- transport estimate and seven consistent signed errors. Do not rewind
-- the persistent clock for minor variations or write on every packet.
local function goal(self,now,raw,p,localRealTime,lead)
  local age=now-p.at
  local timed=type(lead)=="number" and lead>=0 and lead<=.20
  local qualified=localRealTime and p.realtime and age>=0 and age<=.30 and timed
  local target=p.raw+(qualified and (age+lead) or 0)
  local err=target-raw
  if math.abs(err)>1 then
    self.fine=nil
    -- A backlog can arrive across several frames. Without a recent
    -- transport estimate, confirm a rewind on a later eligible pair.
    if err<0 and (not p.regular or age>.30) then return end
    if err<0 and not timed then
      local t=self.rewindAt
      if not t or now<t or now-t>3 then self.rewindAt=now;return end
      if now-t<1 then return end
    end
    self.rewindAt=nil
    return target,false
  end
  self.rewindAt=nil
  if not qualified or now<(self.nextFine or 0) or not (err>.015 and err<=1) then
    self.fine=nil
    return
  end
  local f=self.fine
  if not f or now-f.at>1.2 then f={};self.fine=f end
  f.at=now
  if #f>=7 then table.remove(f,1) end
  f[#f+1]=err
  if #f<7 then return end
  local t={table.unpack(f)}
  table.sort(t)
  if t[7]-t[1]>.12 or math.abs(err-t[4])>.060 or t[4]<.065 then return end
  self.fine=nil
  return raw+math.min(.45,t[4]-.008),true
end
function Clock:tick(now, w, role, send, lead)
  if self.actor and not safe(valid,self.actor,w,self.eligible) then
    self.diag:rawCut()
    self.actor,self.last,self.at,self.pending,self.ack,self.remote=nil,nil,nil,nil,nil,nil
    self.lastMove,self.nextFind,self.fine,self.rewindAt=nil,0,nil,nil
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
  local localRealTime=advancing and now-self.at>=.09 and now-self.at<1
    and math.abs((now-self.at)-(raw-self.last))<.07
  -- The guest polls at 5 Hz. A clock exposed in whole seconds may not
  -- advance on the exact poll which consumes the host's packet.
  if not raw or forced or (self.last and raw<self.last) then self.lastMove,self.rewindAt=nil,nil
  elseif advancing then self.lastMove=now end
  self.last,self.at=raw,now
  self.primary=a~=nil or (role=="C" and self.remote and now-self.remote.at<3) or false
  local active=not forced and (advancing or (role=="C" and self.lastMove and now-self.lastMove<1.25))
  local off=a and offset(a)
  self.diag:sim(now,advancing and not forced and raw or nil,off,role)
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
  -- receive() timestamps a little later than the start of the game frame.
  if p and now<p.at and p.at-now<=.12 then return end
  self.pending=nil
  if not p or now-p.at>1.75 or now<p.at or not active then return end
  local requested,fine=goal(self,now,raw,p,localRealTime,lead)
  local changed=false
  if requested and requested<=1e10 and now>=self.nextSet then
    self.nextSet=now+4
    if fine then self.nextFine=now+15 end
    local ok=pcall(function() a.WorldTime=requested end)
    local after=value(a)
    self.diag:rawCut()
    changed=ok and after and math.abs(after-requested)<(fine and .01 or .1)
    self.diag:step(now,fine and 5 or 6,raw,after,changed)
    self.log("clock guest "..(changed and "corrected" or "write failed").." seq="..p.seq.." before="..fmt(raw)
      .." requested="..fmt(requested).." read="..fmt(after).." offset="..fmt(off).." hostOffset="..fmt(p.off)
      .." fine="..tostring(fine).." lead="..fmt(lead))
    -- A write must not count as evidence of the clock advancing on its own.
    self.last,self.lastMove=after,nil
  end
  if (changed or now>=self.nextAck) and not self.ack then self.ack={seq=p.seq,due=now+0.4} end
end
return Clock

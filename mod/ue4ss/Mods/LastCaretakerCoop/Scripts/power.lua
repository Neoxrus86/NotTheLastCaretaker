-- The Last Caretaker Co-op - unofficial multiplayer mod, MIT license
-- Energy, fuel and water inside machines. Pure logic: every Unreal call goes through `api`.
-- Message: r key type amount type amount ...
-- Fixed barge battery: r key 0 amount @battery7 seq capacity rawDeltaPerSecond|-
-- Both PCs simulate the flow; the host's amounts are the reference, so small differences never add up.
local D=require("coop_diag")
local P = {}
P.__index = P
local TYPES = { [0] = true, [1] = true, [2] = true, [3] = true, [4] = true, [10] = true, [11] = true, [12] = true, [16] = true, [17] = true }
local BUDGET = 12
-- These generators expose a transient type-0 buffer. Its reported limit can
-- change below the live amount. Let local wiring and consumers drive it.
local LOCAL_OUTPUT={
  BP_Module_Rotator_Solar_Panel_Level2_New_C=true,
  BP_Module_Solar_Panel_C=true,
  BP_Module_WindTurbine_Small_C=true,
  BP_Module_DieselGenerator_C=true,
}
function P.new(api)
  return setmetatable({api=api,mods={},order={},idx=0,shared={},host=false,
    pending={},serial=0,seen={}},P)
end
local function onboard(key)
  return type(key)=="string" and #key<=96 and key:match("^BP_Boat_Barge_C%d+LevelInstanceBP_Module_Battery_C_%d+$")~=nil
end
local function finite(v)
  return type(v)=="number" and math.abs(v)<=1e8
end
-- Fixed point x10^4 of a previously obtained game value, never watts.
-- Missing and out-of-range returns are separate from measured zero.
local missing=-2147483647
local function quant(v)
  if not finite(v) or math.abs(v)>214748.3646 then return missing end
  return v<0 and math.ceil(v*10000-.5) or math.floor(v*10000+.5)
end
local function seq(n)return n<=2147483647 and n or 0 end
local function sample(metric,v)
  local n=quant(v)
  if n~=missing then D.sample("build",metric,n) else D.add("build","power_unknown") end
end
local first=setmetatable({},{__mode="k"})
local function amount(v)
  return v and finite(v.n) and finite(v.max) and v.max>0 and v.n>=0 and v.n<=v.max
end
local function decimal(s)
  if type(s)~="string" or #s>20 or not s:match("^%-?%d+%.?%d*$") then return end
  local v=tonumber(s)
  if finite(v) then return v end
end
local function fmt(v) return finite(v) and ("%.4f"):format(v) or "-" end
-- The native full battery fluctuates slightly as local consumers tick.
-- Keep empty transitions precise, but do not top it up for rounding noise.
local function full(v) return v.max-v.n<=math.max(.01,v.max*.0001) end
local function report(self,now,m,kind,line)
  if not self.api.log or now<(m[kind] or 0) then return end
  m[kind]=now+10
  self.api.log("battery7 "..line)
end
-- Keep the two quantities distinct. Only the stored amount is writable.
-- A stable host battery still needs to correct an independently draining guest.
local function publish(self,now,key,m)
  local e=self.api.battery(m.h,key)
  if not amount(e) then D.add("build","bat_host_missing");return end
  local last=m.energy
  if last and now-last.at<4 and last.max==e.max and (last.n==0)==(e.n==0)
      and full(last)==full(e) and math.abs(last.n-e.n)<math.max(.01,e.max*.0005) then return end
  self.serial=self.serial+1
  self.api.send("r",key,"0",fmt(e.n),"@battery7",tostring(self.serial),fmt(e.max),fmt(e.rate))
  m.energy={n=e.n,max=e.max,at=now}
  sample("bat_host",e.n)
  sample("bat_host_rate",e.rate)
  if now>=(m.status or 0) then
    D.event("build","bat_tx",seq(self.serial),quant(e.n),quant(e.max),quant(e.rate))
  end
  report(self,now,m,"status",("host seq=%d amount=%s capacity=%s rawDeltaPerSec=%s"):format(
    self.serial,fmt(e.n),fmt(e.max),fmt(e.rate)))
end
local function receiveBattery(self,key,f)
  local m=self.mods[key]
  if #f~=8 or not m or not m.battery or f[3]~="0"
      or type(f[6])~="string" or #f[6]>10 or not f[6]:match("^[1-9]%d*$") then D.add("build","bat_invalid");return end
  local seq=tonumber(f[6])
  local e={n=decimal(f[4]),max=decimal(f[7]),rate=decimal(f[8])}
  if seq<=(self.seen[key] or 0) or not amount(e) or (not e.rate and f[8]~="-") then
    if seq<=(self.seen[key] or 0) then D.add("build","bat_stale") else D.add("build","bat_invalid") end
    return
  end
  e.seq,e.at,e.mod=seq,self.api.now(),m
  if self.pending[key] then D.add("build","bat_superseded") end
  self.seen[key],self.pending[key]=seq,e
end
local function alignBattery(self,now,key,e)
  local m=self.mods[key]
  if m~=e.mod or now<e.at or now-e.at>.65 or now<(m.wait or 0) then D.add("build","bat_deferred");return end
  local cur=self.api.battery(m.h,key)
  if not amount(cur) then D.add("build","bat_guest_missing");return end
  if math.abs(e.max-cur.max)>.001 then
    D.add("build","bat_mismatch")
    if now>=(m.warning or 0) then D.event("build","bat_capacity",seq(e.seq),quant(e.max),quant(cur.max)) end
    report(self,now,m,"warning",("guest capacity mismatch host=%s local=%s"):format(fmt(e.max),fmt(cur.max)))
    return
  end
  local goal=math.min(cur.max,e.n)
  local tolerance=(goal==0 or cur.n==0) and .01
    or math.max(.01,cur.max*((full(e) or full(cur)) and .0001 or .001))
  local result,after="matched",cur
  if math.abs(goal-cur.n)>tolerance then
    -- At most one attempt per update. No retry from a cached transfer.
    m.wait=now+4
    self.api.set(m.h,0,goal-cur.n,key)
    after=self.api.battery(m.h,key)
    if amount(after) and after.max==cur.max and math.abs(after.n-goal)<=.01 then
      result,m.wait="verified",now+.5
      m.successes=(m.successes or 0)+1
    else
      result="unverified"
      m.failures=(m.failures or 0)+1
    end
  end
  sample("bat_guest",cur.n)
  sample("bat_guest_rate",cur.rate)
  sample("bat_difference",goal-cur.n)
  if result=="verified" then D.add("build","bat_verified")
  elseif result=="unverified" then D.add("build","bat_unverified")
  else D.add("build","bat_matched") end
  if now>=(m[result] or 0) then
    D.event("build","bat_compare",seq(e.seq),result=="verified" and 2 or result=="unverified" and 3 or 1,
      quant(e.n),quant(cur.n),quant(after and after.n),quant(cur.max),quant(e.rate),quant(cur.rate))
  end
  -- Rate-limit each outcome independently, so a preceding match cannot hide
  -- the first correction. Counters belong to this registered module only.
  report(self,now,m,result,
    ("guest seq=%d host=%s before=%s after=%s capacity=%s hostRawDeltaPerSec=%s localRawDeltaPerSec=%s "
      .."result=%s verifiedTotal=%d unverifiedTotal=%d"):format(e.seq,fmt(e.n),fmt(cur.n),
       fmt(after and after.n),fmt(cur.max),fmt(e.rate),fmt(cur.rate),result,m.successes or 0,m.failures or 0))
end
function P:add(key, h, ownerClass)
  if not self.mods[key] then
    local found
    for _, k in ipairs(self.order) do if k == key then found = true end end
    if not found then self.order[#self.order + 1] = key end
  end
  self.pending[key]=nil
  self.mods[key] = { h = h, sent = {}, at = 0, battery=self.api.battery and onboard(key),
    localOutput=LOCAL_OUTPUT[ownerClass] }
  if self.mods[key].localOutput then D.event("build","gen_register",D.ref(key),D.item(ownerClass)) end
  if self.shared[key] then self:apply(key) end
end
function P:remove(key)
  if self.mods[key] and self.mods[key].localOutput then D.event("build","gen_remove",D.ref(key)) end
  self.mods[key],self.pending[key]=nil,nil
end
function P:resend()
  -- syncLine invokes the snapshot callback for a NEW peer request only.
  -- A host may have reloaded the map on the same bridge and restarted its
  -- battery serial. Drop any pending write from the previous host world.
  if not self.host then self.pending,self.seen={},{} end
  for _,m in pairs(self.mods) do m.sent,m.at,m.energy={},0,nil end
end
function P:reset()
  self.shared,self.pending,self.seen={},{},{}
  self:resend()
end
function P:tick(now)
  if not self.host then
    for key,e in pairs(self.pending) do
      self.pending[key]=nil
      alignBattery(self,now,key,e)
    end
    return
  end
  for _ = 1, math.min(BUDGET, #self.order) do
    if self.idx >= #self.order then self.idx = 0 end
    self.idx = self.idx + 1
    local key = self.order[self.idx]
    local m = self.mods[key]
    if m and now - m.at >= 1 then
      m.at = now
      if m.battery then publish(self,now,key,m) end
      local out, send = { "r", key }, false
      for t, e in pairs(self.api.amounts(m.h) or {}) do
        if m.localOutput and t==0 then
          sample("gen_amount",e.n)
          sample("gen_cached_max",e.max)
          if not first[m] then
            first[m]=true
            D.event("build","gen_first",D.ref(key),quant(e.n),quant(e.max))
          end
        end
        if TYPES[t] and e.max > 0 and not ((m.battery or m.localOutput) and t==0) then
          out[#out + 1] = string.format("%d", t)
          out[#out + 1] = string.format("%.2f", e.n)
          local last = m.sent[t]
          if last == nil or math.abs(e.n - last) > e.max * 0.005 then send = true end
        end
      end
      if send and #out <= 24 then
        for i = 3, #out, 2 do m.sent[tonumber(out[i])] = tonumber(out[i + 1]) end
        self.api.send(table.unpack(out))
      end
    end
  end
end
function P:apply(key)
  local m, want = self.mods[key], self.shared[key]
  if not m or not want then return end
  -- A generic resource packet can predate registration or come from a
  -- peer still using the previous build. Never replay its output buffer.
  if m.localOutput and want[0]~=nil then
    D.add("build","gen_ignored")
    want[0]=nil
    if not next(want) then self.shared[key]=nil;return end
  end
  local now = self.api.amounts(m.h) or {}
  for t, n in pairs(want) do
    local e = now[t]
    if e and e.max > 0 then
      local goal = math.min(n, e.max)
      if math.abs(goal - e.n) > math.max(e.max * 0.01, 0.01) then self.api.set(m.h, t, goal - e.n) end
    end
  end
end
function P:receive(f)
  local key = f[2]
  if f[1]~="r" or #f<4 or #f>24 or #f%2~=0 or type(key)~="string" or key == "" or #key > 400 or self.host then return end
  if f[5]=="@battery7" then return receiveBattery(self,key,f) end
  local want, any = {}, false
  for i = 3, math.min(#f, 40), 2 do
    local t, n = math.tointeger(tonumber(f[i])), tonumber(f[i + 1] or "")
    if not t or not TYPES[t] or want[t]~=nil or not n or n ~= n or n < 0 or n > 1e8
        or t==0 and self.api.battery and onboard(key) then return end
    want[t], any = n, true
  end
  if not any then return end
  self.shared[key] = want
  self:apply(key)
end
return P

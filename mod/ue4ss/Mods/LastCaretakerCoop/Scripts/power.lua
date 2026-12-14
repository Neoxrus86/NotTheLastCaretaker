-- The Last Caretaker Co-op - unofficial multiplayer mod, MIT license
-- Energy, fuel and water inside machines. Pure logic: every Unreal call goes through `api`.
-- Message: r key type amount type amount ...
-- Both PCs simulate the flow; the host's amounts are the reference, so small differences never add up.
local P = {}
P.__index = P
local TYPES = { [0] = true, [1] = true, [2] = true, [3] = true, [4] = true, [10] = true, [11] = true, [12] = true, [16] = true, [17] = true }
local BUDGET = 12
function P.new(api) return setmetatable({ api = api, mods = {}, order = {}, idx = 0, shared = {}, host = false }, P) end
function P:add(key, h)
  if not self.mods[key] then
    local found
    for _, k in ipairs(self.order) do if k == key then found = true end end
    if not found then self.order[#self.order + 1] = key end
  end
  self.mods[key] = { h = h, sent = {}, at = 0 }
  if self.shared[key] then self:apply(key) end
end
function P:remove(key) self.mods[key] = nil end
function P:resend() for _, m in pairs(self.mods) do m.sent, m.at = {}, 0 end end
function P:tick(now)
  if not self.host then return end
  for _ = 1, math.min(BUDGET, #self.order) do
    if self.idx >= #self.order then self.idx = 0 end
    self.idx = self.idx + 1
    local key = self.order[self.idx]
    local m = self.mods[key]
    if m and now - m.at >= 1 then
      m.at = now
      local out, send = { "r", key }, false
      for t, e in pairs(self.api.amounts(m.h) or {}) do
        if TYPES[t] and e.max > 0 then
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
  if #f<4 or #f>24 or #f%2~=0 or not key or key == "" or #key > 400 or self.host then return end
  local want, any = {}, false
  for i = 3, math.min(#f, 40), 2 do
    local t, n = math.tointeger(tonumber(f[i])), tonumber(f[i + 1] or "")
    if not t or not TYPES[t] or want[t]~=nil or not n or n ~= n or n < 0 or n > 1e8 then return end
    want[t], any = n, true
  end
  if not any then return end
  self.shared[key] = want
  self:apply(key)
end
return P

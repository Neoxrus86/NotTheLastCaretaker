-- The Last Caretaker Co-op - unofficial multiplayer mod, MIT license
-- Shared containers. Pure logic: every Unreal call goes through `api`.
-- Message: i key revision slot,asset,count,flags,hexdata;...   ("-" = empty)
-- Only containers near the local player are watched: nobody else can change them.
local B = {}
B.__index = B
local CHECK, FULL, SETTLE, MAXLINE = 0.25, 1.5, 2.5, 60000

-- The recycler's three buffers are active engine queues. Replaying even a
-- host-authored snapshot into a running queue can manufacture a second output.
-- Reserve its exact class even before registration and after stream-out.
local function recycler(key)
  return type(key)=="string" and key:match(":BP_Module_Recycler_C#inv%d+$")~=nil
end
function B.new(api) return setmetatable({ api = api, boxes = {}, shared = {}, rev = {}, host = false, next = 0 }, B) end
function B:add(key, h)
  if recycler(key) or h.recycler then
    -- Keep the registered handles available for native identity checks and
    -- restore_ids rekeying, but never treat these buffers as storage boxes.
    self.shared[key],self.rev[key]=nil,nil
    self.boxes[key]={h=h,recycler=true}
    return
  end
  self.boxes[key] = { h = h, quiet = self.api.now() + SETTLE, full = 0, pos = 0, fix = self.shared[key] and 0 or nil }
end
function B:remove(key) self.boxes[key] = nil end

local function path(s) return s and #s < 400 and s:match("^/Game/[%w_/%.%-]+$") end
-- text -> { [slot] = { path, count, flags, hex } }, or nil when invalid
function B.parse(data)
  local out, n = {}, 0
  if data == "-" then return out end
  if type(data) ~= "string" or #data > MAXLINE then return end
  if data:sub(1,1)==";" or data:sub(-1)==";" or data:find(";;",1,true) then return end
  for e in data:gmatch("[^;]+") do
    local slot, p, c, f, hex = e:match("^(%d+),([^,]+),(%d+),(%d+),(%x*)$")
    slot, c, f = math.tointeger(tonumber(slot)), math.tointeger(tonumber(c)), math.tointeger(tonumber(f))
    if not slot or slot > 100000 or not path(p) or not c or c < 1 or c > 1000000 or not f or f > 255 or #hex>8192 or p:find("..",1,true) or #hex % 2 ~= 0 or out[slot] then return end
    n = n + 1
    if n > 2000 then return end
    out[slot] = { path = p, n = c, flags = f, hex = hex }
  end
  if n == 0 then return end
  return out
end
function B.format(slots)
  local order, out = {}, {}
  for s in pairs(slots) do order[#order + 1] = s end
  table.sort(order)
  for _, s in ipairs(order) do
    local e = slots[s]
    out[#out + 1] = string.format("%d,%s,%d,%d,%s", s, e.path, e.n, e.flags, e.hex)
  end
  return #out == 0 and "-" or table.concat(out, ";")
end
local function read(self, box)
  local t = self.api.read(box.h)
  return t and B.format(t) or nil
end
function B:write(box, data)
  if box.recycler then return false end
  local want = B.parse(data)
  if not want then return end
  if self.api.write(box.h, want)==false then box.last=nil;return false end
  box.last, box.sig = read(self, box), self.api.quick(box.h)
end
function B:post(key)
  if recycler(key) or self.boxes[key] and self.boxes[key].recycler then return end
  self.api.send("i", key, tostring(self.rev[key]), self.shared[key])
end
function B:tick(now)
  if now < self.next then return end
  self.next = now + CHECK
  for key, box in pairs(self.boxes) do
    if box.recycler then goto continue end
    if now >= box.pos then
      local d = self.api.distance(box.h)
      box.near = d ~= nil and d < 1500
      box.pos = now + (box.near and 0.5 or d and d < 5000 and 1 or 3)
      if not box.near then box.last, box.sig = nil, nil end -- what happens far away is not a player's doing
    end
    if box.fix and now >= box.quiet then
      -- just loaded: its initial loot may have been rolled again
      box.fix = nil
      local want = self.shared[key]
      if want and read(self, box) ~= want then self:write(box, want) end
    end
    if box.near then
      local sig = self.api.quick(box.h)
      if sig and (sig ~= box.sig or now >= box.full) then
        box.sig, box.full = sig, now + FULL
        local v = read(self, box)
        if v then
          if box.last == nil or now < box.quiet then box.last = v
          elseif v ~= box.last then
            box.last = v
            if #v <= MAXLINE then
              self.shared[key] = v
              self.rev[key] = (self.rev[key] or 0) + 1
              self:post(key)
            else
              self.api.log("container too big to be shared: " .. key)
            end
          end
        end
      end
    end
    ::continue::
  end
end
function B:receive(f)
  local key, rev, data = f[2], math.tointeger(tonumber(f[3] or "")), f[4]
  if recycler(key) or self.boxes[key] and self.boxes[key].recycler then return end
  if #f~=4 or not key or key == "" or #key > 400 or not rev or rev < 1 or rev>1000000000 or not B.parse(data) then return end
  local mine = self.rev[key] or 0
  if data == self.shared[key] then
    self.rev[key] = math.max(mine, rev)
    return
  end
  -- both players changed it at the same moment: the host's version stays
  if rev < mine or (rev == mine and self.host) then
    if self.host then self:post(key) end
    return
  end
  local box = self.boxes[key]
  if box and self:write(box,data)==false then return end
  self.rev[key] = rev
  self.shared[key] = data
end
function B:snapshot()
  for key in pairs(self.shared) do self:post(key) end
end
return B

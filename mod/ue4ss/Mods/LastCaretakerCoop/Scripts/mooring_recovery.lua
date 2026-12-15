-- Final mooring removal can be lost between the last C/R and the next
-- snapshot. Empty snapshots and socket names alone never authorise a reel.
-- L/A bind a host revision and a guest revision to one live, reciprocal pair.
-- D/V/F ask, challenge, then reconfirm a completed local action on that pair.
-- The two Q tokens fence each exchange even across reconnects to the same save.
local D = require("coop_diag")
local function whole(n)
  return type(n) == "number" and n >= 0 and n <= 2147483647 and math.tointeger(n) or 0
end
local function pair(stage, r, value)
  local p = r.proof
  D.event("cable", "pair", stage, D.ref(r.m), whole(r.own), whole(r.peer), whole(p and p.n),
    whole(p and p.size), r.shape and 1 or 0, whole(value))
end
local R = {}
R.__index = R

function R.new()
  return setmetatable({ male = {}, byKey = {}, serial = 0, next = 0 }, R)
end

function R:forget(key)
  local r = self.byKey[key]
  if r then self.byKey[r.m], self.byKey[r.f], self.next = nil, nil, 0 end
end

function R:register(key, side)
  self:forget(key)
  self.male[key] = side == "Male" and 0 or nil
end

function R:activity(key)
  local r = self.byKey[key]
  if r and (r.pending or r.seen) then self:forget(key) end
end

function R:retire(c, addr, reason)
  for k in pairs(self.male) do
    local r = self.byKey[k]
    if r and r.proof.id == addr then
      -- Native destruction can precede this frame's two outgoing C/R
      -- observations. Never treat a retired actor as a live recipient.
      if reason == 0 and c.connected and r.peer and not r.pending then
        r.retired = c.api.now()
      else self:forget(k) end
    end
  end
end

local function token(t)
  return type(t) == "string" and #t <= 32 and t:find("^%d+%-%d+$")
end

function R:session(c, on, t)
  self.token, self.peerToken, self.next = nil, nil, 0
  if on then
    local w = c.api.cargoWorld and c.api.cargoWorld()
    if not c.api.mooringProof or not token(t) or type(w) ~= "string" or #w ~= 32
        or w:find("[^0-9a-f]") or not c.transportId or c.transportId == "" or (c.tag ~= "C" and c.tag ~= "H") then
      self.byKey = {}
      return
    end
    if self.world ~= w or self.id ~= c.transportId or self.role ~= c.tag then self.byKey = {} end
    self.world, self.id, self.role, self.token = w, c.transportId, c.tag, t
  end
  for k in pairs(self.male) do
    local r = self.byKey[k]
    if r then
      if r.watch then r.interrupted = true end
      r.watch = nil
      if not (r.confirmed or r.shape or r.waiting) or r.seen and not r.gone or r.retired and not r.gone then
        self:forget(k)
      else
        r.pending, r.sent, r.tries, r.due = nil, nil, 0, 0
        r.requests = 0
        r.rebind = on and r.confirmed and not r.gone and r.proof.n and {due = 0} or nil
        if on and r.waiting then r.watch = {due = 0, resume = true} end
      end
    end
  end
end

function R:ready(c)
  if not self.token or not c.connected or c.wantSnapshot or not token(c.sentSnapshot) then return false end
  self.peerToken = self.peerToken or c.sentSnapshot
  return c.sentSnapshot == self.peerToken and c.tag == self.role and c.transportId == self.id
      and c.api.cargoWorld() == self.world
end

-- The ordinary socket poller is stopped while offline. Observe only the
-- remembered ends. A transition cancels the old revision without mutating
-- socket history, sending records or applying gameplay actions.
function R:offline(c, world)
  if not next(self.byKey) then return end
  if not world or world ~= self.world or c.transportId ~= self.id or c.tag ~= self.role then
    self.byKey = {}
    return
  end
  for key in pairs(self.male) do
    local r = self.byKey[key]
    if r then
      local a, b = c.socks[r.m], c.socks[r.f]
      if not a or not b or c.api.peer(a.h) ~= (r.gone and "-" or r.f)
          or c.api.peer(b.h) ~= (r.gone and "-" or r.m)
          or c.api.hasCable(a.h) ~= (not r.gone) or c.api.hasCable(b.h) ~= (not r.gone) then
        self:forget(key)
      end
    end
  end
end

local function held(c, r)
  return c.hand == r.m .. "\t" .. c.MOORING_ITEM or c.hand == r.f .. "\t" .. c.MOORING_ITEM
end

local function soleLine(self, c, key, other)
  local kept
  for k in pairs(self.male) do
    if k ~= key and k ~= other then
      local r, s = self.byKey[k], c.socks[k]
      if r and not r.gone then
        if kept then return end
        kept = r
      elseif s and s.last and s.last ~= "-" then return end
    end
  end
  return kept
end

-- Once a real reel has removed one line, the game may shorten the other
-- one without a socket event. Limit new probes to that settling period.
function R:lost(c, key, other, now)
  if not self:ready(c) then return end
  local kept = soleLine(self, c, key, other)
  if kept and kept.confirmed and kept.peer and kept.proof.n and not (kept.seen or kept.retired or kept.pending) then
    kept.lostOther = true
    kept.watch = {start = now, due = now + 0.6}
    pair(3, kept)
  end
end

-- Called before the ordinary poller emits C/R. Watch both local transitions,
-- including the temporary "~" retained end. An adopt/quiet update, offline
-- edit, ambiguous reading or reattachment cannot generate a receipt.
function R:changed(c, key, s, p, has, now)
  local r = self.byKey[key]
  local old = key == r.m and r.f or r.m
  if r.gone or not r.peer or now < s.quiet or not self:ready(c) or p ~= "-"
      or r.when and now - r.when > 2 or c.moor or c.handKey or c.remoteHand
      or c.hand and c.hand ~= "-" and not held(c, r)
      or s.has ~= true or has == nil or r.retired and now - r.retired > 1 then
    return self:forget(key)
  end
  r.pending, r.seen, r.when = nil, r.seen or {}, r.when or now
  if s.last == old then r.seen[key] = "detached"
  elseif s.last ~= "-" or r.seen[key] ~= "detached" then return self:forget(key) end
  if not has then r.seen[key] = "gone" end
  if r.seen[r.m] == "gone" and r.seen[r.f] == "gone" then
    r.gone, r.due, r.tries = now, now + 2.5, 0
    if r.confirmed then
      self:lost(c, r.m, r.f, now)
      pair(9, r)
      c.api.log("cable7 recovery both local ends removed")
    end
  end
end

local function idle(c)
  return not (c.moor or c.handKey or c.remoteHand or c.hand and c.hand ~= "-")
end

local function proof(c, m, f, empty)
  local a, b = c.socks[m], c.socks[f]
  if not a or not b or not idle(c) then return end
  if empty then
    if a.last ~= "-" or b.last ~= "-" or a.has ~= false or b.has ~= false then return end
  elseif a.last ~= f or b.last ~= m or not a.has or not b.has then return end
  return c.api.mooringProof(a.h, b.h, empty)
end

local function matches(c, r, empty, avatar)
  if empty and not r.gone or not empty and (r.seen or r.retired) then return false end
  local p = proof(c, r.m, r.f, empty)
  if p and (not avatar or avatar == p.avatar) and p.sockets == r.proof.sockets
      and (empty or p.id == r.proof.id and p.parts == r.proof.parts) then return p end
end

-- The network avatar can be recreated long before either line is used.
-- Pin it once after Q/q, only while the original pair is still intact.
-- A late avatar within this session cannot replace an already pinned one.
function R:rebind(c, r, now)
  local b, old = r.rebind, r.proof
  b.expires = b.expires or now + 5
  if now > b.expires or not r.confirmed or r.seen or r.retired or r.pending then r.rebind = nil; return end
  if now < b.due or not idle(c) then return end
  b.due = now + 0.6
  local p = matches(c, r)
  if not p then return end
  r.rebind = nil
  if p.avatar and old.avatar ~= p.avatar and p.n == old.n and p.size == old.size and p.body == old.body
      and r == self.byKey[r.m] then
    old.avatar = p.avatar
    pair(4, r)
    c.api.log("cable7 recovery pair rebound after reconnect")
  end
end

-- A successful b7 readback changes only segment counts. Keep the pair
-- revision if the same actor, components and anchors survived. Otherwise
-- discard it, including any request outstanding during the native call.
function R:resized(c, r, restored)
  if r ~= self.byKey[r.m] then return end
  local p = restored and not (r.seen or r.retired or r.pending) and self:ready(c) and proof(c, r.m, r.f, false)
  local old = r.proof
  if p and p.sockets == old.sockets and p.avatar == old.avatar and p.id == old.id and p.body and p.body == old.body then
    r.proof = p
    pair(10, r, old.n)
  else pair(11, r); self:forget(r.m) end
end

local function signature(role, r, n, size)
  local host, guest = r.own, r.peer
  if role == "C" then host, guest = guest, host end
  return table.concat({"s", host, guest, n, size}, ":")
end

-- A small drift can take minutes to consume one segment of slack. After
-- the initial settling period, schedule only these one-off checks of the
-- surviving pair. Missing a check by more than two seconds ends the watch.
local followup = {22, 30, 45, 60, 90, 120, 150, 180}

-- Renew metadata only. Keep old receipts unusable once the local shape
-- has changed. A new L/A requires the same prior host and guest revisions
-- and the same measurements on both sides. No values from L/A are applied.
function R:refresh(c, r, now)
  local w, old = r.watch, r.proof
  -- A resumed exchange has a single 18 s window. A normal watch has
  -- a deadline for each read, including a check brought forward by L.
  w.expires = w.start and w.due + 2 or w.expires or now + 18
  if now > w.expires or r.retired or r.seen or r.pending or not idle(c) then pair(8, r, 1); r.watch = nil; return end
  if now < w.due then return end
  -- The removed line can be installed again before a later reading.
  if soleLine(self, c) ~= r then pair(8, r, 2); r.watch = nil; return end
  w.due = now + 0.6
  local p = proof(c, r.m, r.f, false)
  -- Reconnection recreates the avatar. Pin it on the first valid read
  -- and discard any partial reading from the previous connection.
  if w.resume and not w.avatar then
    if not p then return end
    w.avatar = p.avatar
  end
  if not p or not p.n or p.size ~= old.size or p.id ~= old.id or p.body ~= old.body
      or p.sockets ~= old.sockets or p.avatar ~= (w.avatar or old.avatar) or r ~= self.byKey[r.m] then
    pair(8, r, p and 4 or 3)
    r.watch = nil
    return
  end
  if p.parts == old.parts and not w.short then
    if w.start and now >= w.start + 18 then
      for _, offset in ipairs(followup) do
        if now < w.start + offset then
          w.due = math.max(w.due, w.start + offset)
          return
        end
      end
      pair(8, r, 5)
      r.watch = nil
    end
    return
  end
  if old.n ~= p.n + 1 or w.short and p.parts ~= w.short then pair(8, r, 6); r.watch = nil; return end
  if not w.short then w.short = p.parts; pair(5, r, p.n); return end
  self.serial = self.serial + 1
  local replace = {m = r.m, f = r.f, own = self.serial, proof = p, due = 0, floor = r.peer,
    shape = signature(self.role, r, p.n, p.size), expected = r.waiting}
  self.byKey[r.m], self.byKey[r.f] = replace, replace
  pair(6, replace, old.n)
  c.api.log("cable7 recovery remaining line shortened, checking both peers")
  return replace
end

-- The direct C/R path is faster than recovery. Bind its R records to the
-- same revisions, so a delayed removal cannot act on a replacement line.
-- Direct R can use known revisions before the final A arrives. Recovery
-- still needs both confirmations. Other cables retain their usual format.
function R:removed(c, key)
  local r = self.byKey[key]
  if r and r.waiting then return end
  if r and r.peer and r.seen and r.seen[key] == "gone" and self:ready(c) then
    c:send("R", key, "y7", self.role, self.token, self.peerToken, r.own, r.peer)
  else c:send("R", key) end
end

local function number(v)
  return #v <= 9 and v:match("^[1-9]%d*$") and tonumber(v)
end

function R:acceptRemoval(c, f)
  local r, m = self.byKey[f[2]], c.moor
  if #f == 2 then
    if r and (r.confirmed or r.floor) then D.add("cable", "plain_reject") end
    return not (r and (r.confirmed or r.floor))
  end
  if #f ~= 8 or f[3] ~= "y7" or not r or r.seen or r.retired
      or r.floor and not r.confirmed
      or not m or m.key ~= f[2] and m.prior ~= f[2] or not self:ready(c)
      or f[4] ~= (c.tag == "H" and "C" or "H") or f[5] ~= self.peerToken or f[6] ~= self.token
      or not number(f[7]) or r.peer and f[7] ~= tostring(r.peer) or f[8] ~= tostring(r.own)
      or m.receipt and (m.receipt ~= r or m.revision ~= tonumber(f[7])) then D.add("cable", "receipt_reject"); return end
  m.receipt, m.revision = r, tonumber(f[7])
  D.add("cable", "receipt_match")
  return true
end

function R:authorise(c, m)
  local r = m.receipt
  if r ~= self.byKey[m.key] or r.waiting or r.peer and m.revision ~= r.peer or not self:ready(c) then return end
  local p = matches(c, r)
  if p and p.id == m.id then return p end
end

function R:send(c, r, kind, challenge)
  if kind == "L" then D.add("cable", "offer")
  elseif kind == "D" then pair(12, r, r.tries)
  elseif kind == "V" then pair(13, r)
  elseif kind == "F" then pair(14, r) end
  local shape = (kind == "L" or kind == "A") and r.shape
  c:send("y7", kind, self.world, self.role, self.token, self.peerToken,
    r.own, kind == "L" and 0 or r.peer, challenge or shape or 0, r.m, r.f)
end

function R:receive(c, f)
  if #f ~= 11 or not self:ready(c) or f[3] ~= self.world or f[4] ~= (c.tag == "H" and "C" or "H")
      or f[5] ~= self.peerToken or f[6] ~= self.token then D.add("cable", "pair_gate"); return end
  local kind, peer, r = f[2], number(f[7]), self.byKey[f[10]]
  if not peer or not r or r.m ~= f[10] or r.f ~= f[11] or peer < (r.peer or 0)
      or f[8] ~= (kind == "L" and "0" or tostring(r.own)) then D.add("cable", "revision_gate"); return end
  local now = c.api.now()
  -- The other boat may take up slack first. A valid new proposal for
  -- precisely this pair cancels the old authority, including a pending
  -- D/V/F or a direct C/R awaiting its final check. It cannot authorise
  -- a new one without our own two readings and the matching new L/A.
  if r.waiting or r.expected and peer ~= r.expected then D.add("cable", "revision_gate"); return end
  if kind == "L" and r.lostOther and r.confirmed and not r.seen and not r.retired and r.proof.n and r.proof.n > 1
      and r.peer and peer > r.peer and f[9] == signature(self.role, r, r.proof.n - 1, r.proof.size) then
    r.waiting, r.floor, r.confirmed, r.pending, r.sent = peer, r.peer, false, nil, nil
    -- A valid new proposal may bring one check forward. The same two
    -- local readings and a fresh reciprocal acknowledgement are required.
    if r.watch and r.watch.start and not r.watch.short then r.watch.due = math.min(r.watch.due, now + 0.6) end
    if r.interrupted and not r.watch then r.watch = {due = 0, resume = true} end
    pair(7, r, peer)
    c.api.log("cable7 recovery remaining pair awaiting local match")
    return
  end
  if kind == "L" or kind == "A" then
    -- After a completed renewal the peer may stream a socket out and
    -- back in. Its new registration has no record of the previous shape.
    -- Start a fresh reciprocal pair only for a strictly newer L, never
    -- downgrade a pending renewal or reuse its receipt for a new socket.
    local fresh = kind == "L" and f[9] == "0" and r.shape and r.confirmed and not r.pending and r.peer and peer > r.peer
    if (not fresh and f[9] ~= (r.shape or "0")) or r.floor and peer <= r.floor
        or r.seen or kind == "A" and r.confirmed and peer == r.peer
        or kind == "L" and r.reply and now - r.reply < 0.5 then D.add("cable", "offer_guard"); return end
    local p = matches(c, r)
    if not p or r ~= self.byKey[r.m] or r.shape and (p.n ~= r.proof.n or p.size ~= r.proof.size) then D.add("cable", "proof_reject"); return end
    if fresh then
      self.serial = self.serial + 1
      r = {m = r.m, f = r.f, own = self.serial, proof = p, floor = r.peer}
      self.byKey[r.m], self.byKey[r.f] = r, r
    end
    if r.peer ~= peer then
      r.peer, r.pending, r.confirmed, r.due = peer, nil, false, now + 1
    end
    if kind == "A" then
      r.confirmed, r.expected = true, nil
      pair(2, r)
      c.api.log(r.shape and "cable7 recovery remaining pair confirmed" or "cable7 recovery pair confirmed")
    end
    r.reply = now
    self:send(c, r, "A")
    return
  end
  if not r.confirmed or peer ~= r.peer then return end
  if kind == "D" and f[9] == "0" and not r.pending then
    local p = matches(c, r)
    if not p then return end
    self.serial = self.serial + 1
    r.pending = { challenge = self.serial, expires = now + 2, avatar = p.avatar }
    self:send(c, r, "V", self.serial)
  elseif kind == "V" and number(f[9]) and r.sent and now - r.sent.at <= 2 and matches(c, r, true, r.sent.avatar) then
    r.sent = nil
    c.api.log("cable7 recovery both ends still empty")
    self:send(c, r, "F", f[9])
  elseif kind == "F" and r.pending and not r.pending.apply and now <= r.pending.expires
      and f[9] == tostring(r.pending.challenge) then
    r.pending.apply = now + 0.25
    pair(15, r)
  end
end

function R:tick(c, now)
  if now < self.next or not self:ready(c) then return end
  self.next = now + 0.2
  for k, due in pairs(self.male) do
    local r = self.byKey[k]
    if not r and now >= due and idle(c) then
      local other = c.socks[k] and c.socks[k].last
      if other and c.mooring(other) == "Female" and not self.byKey[other] and #k <= 400 and #other <= 400 then
        local p = proof(c, k, other, false)
        if p and p.id and p.parts then
          self.serial = self.serial + 1
          r = { m = k, f = other, proof = p, own = self.serial, due = 0 }
          self.byKey[k], self.byKey[other] = r, r
          pair(1, r)
        else self.male[k] = now + 2 end
      end
    end
    if r then
      if r.rebind then self:rebind(c, r, now) end
      if r.watch then r = self:refresh(c, r, now) or r end
      if r.gone then
        if not r.confirmed or now - r.gone > 90 then self:forget(k)
        elseif now >= r.due and r.tries < 3 and idle(c) then
          r.tries, r.due = r.tries + 1, now + 3
          local p = matches(c, r, true)
          if p then
            r.sent = {at = now, avatar = p.avatar}
            self:send(c, r, "D")
          end
        end
      elseif r.retired and now - r.retired > 1 then self:forget(k)
      elseif r.seen then
        if now - r.when > 2 then self:forget(k)
        elseif held(c, r) then r.when = now end
      elseif r.pending then
        local request = r.pending
        if now > request.expires then pair(16, r); r.pending = nil
        elseif request.apply and now >= request.apply then
          self:forget(k)
          local p = matches(c, r, false, request.avatar)
          if p then
            pair(17, r)
            c.api.log("cable7 recovery confirmed final removal")
            c.moor = { key = r.f, prior = r.m, id = p.id, recovery = p }
            c:finishMooring()
          else pair(18, r) end
        end
      elseif not r.confirmed and not r.waiting and now >= r.due and (not r.shape or (r.requests or 0) < 6) then
        r.due = now + 3
        if r.shape then
          -- A one-sided change can persist for the entire session. Stop
          -- polling and transmitting after six attempts, without restoring
          -- the old receipt. A late matching L or a new session can resume.
          r.requests = (r.requests or 0) + 1
          local p = matches(c, r)
          if p and p.n == r.proof.n and p.size == r.proof.size then self:send(c, r, "L") end
        else self:send(c, r, "L") end
      end
    end
  end
end

return R

-- The Last Caretaker Co-op - unofficial multiplayer mod, MIT license
-- Append-only files shared with the TCP bridge: nobody ever truncates them, so no message can be lost.
local M = { connected = false, role = "H" }
local sid, fout, fin, buf, nextCheck = nil, nil, nil, "", 0

local dropping=false
local function slurp(p)
  local f = io.open(p, "r")
  if not f then return end
  local s = f:read("*a")
  f:close()
  return s
end

function M.update(now)
  if now < nextCheck then return end
  nextCheck = now + 0.5
  local raw = slurp("coop_session.txt") or ""
  local id, role, st = raw:match("^(%d+) ([HC]) ([01])")
  if not id or #id>24 or not raw:match("^%d+ [HC] [01][%s]*$") and not raw:match("^%d+ [HC] [01]\r?\n") then
    M.unreadable=(M.unreadable or 0)+1
    if M.unreadable>=2 then M.connected=false end
    return
  end
  M.unreadable=0
  if id ~= sid or not fin or not fout then
    if fout then fout:close() end
    if fin then fin:close() end
    sid, buf, dropping = id, "",false
    fout = io.open("coop_out_" .. id .. ".log", "ab")
    fin = io.open("coop_in_" .. id .. ".log", "rb")
  end
  M.role = role
  M.peer = raw:match("^[^\r\n]*\r?\n([^\r\n]+)")
  M.connected = st == "1" and fin ~= nil and fout ~= nil
end

function M.discard()
  buf,dropping = "",false
  if fin then fin:seek("end", 0) end
end

function M.send(l) if fout then fout:write(l, "\n") end end
function M.flush() if fout then fout:flush() end end

function M.receive(cb)
  if not fin then return end
  fin:seek("cur", 0)
  -- Bound one game-thread read. Preserve partial records, never pass a truncated
  -- tail to a handler, and isolate an exception to its own record.
  local d = fin:read(262144)
  if not d or d == "" then return end
  local stream=buf..d
  local pos=1
  while true do
    local e=stream:find("\n",pos,true)
    if not e then break end
    if not dropping and e-pos<=65537 then
      local line=stream:sub(pos,e-1):gsub("\r$","")
      if #line<=65536 and not line:find("[%z\r]") then
        local good,why=pcall(cb,line)
        if not good and (not M.badAt or os.clock()-M.badAt>5) then
          M.badAt=os.clock()
          print("[Coop] skipped record "..tostring(why):sub(1,160).."\n")
        end
      end
    end
    dropping=false
    pos=e+1
  end
  if #stream-pos+1>65537 then dropping=true end
  buf=dropping and "" or stream:sub(pos)
end

-- A freshly loaded game discards pre-world traffic. Its peer's first Q can
-- therefore be gone even on a perfect TCP connection. Acknowledge the snapshot
-- after serialising it, and repeat unanswered requests without replaying
-- already accepted snapshots. Both clients use the same Lua fingerprint.
local serial = 0
local function request(c, now)
  serial = serial + 1
  local token = tostring(os.time()) .. "-" .. tostring(serial)
  c.wantSnapshot, c.syncRetry = token, { at = now + 3, count = 0 }
  if c.connected then c:send("Q", c.tag, token) else c:setConnected(true, token) end
end
function M.syncStart(c, now, onChange)
  local changed = c.transportId ~= sid or c.transportRole ~= M.role
  if changed or c.connected ~= M.connected then
    if not M.connected then M.discard() end
    c.transportId, c.transportRole = sid, M.role
    c:setConnected(false)
    c.remoteQ, c.modRemote = {}, {}
    c.wantSnapshot, c.sentSnapshot, c.syncRetry = nil, nil, nil
    if c.cargo then c.cargo:offline() end
    if onChange then onChange() end
    if M.connected then request(c, now) end
  end
  local r = c.syncRetry
  if r and c.wantSnapshot and now >= r.at then
    if r.count < 6 then
      r.count, r.at = r.count + 1, now + math.min(12, 3 * (r.count + 2))
      c:send("Q", c.tag, c.wantSnapshot)
    else
      c.syncRetry = nil
      c.api.log("snapshot: no reply yet")
    end
  end
end

function M.syncLine(c, line, snapshot)
  local kind = line:sub(1,2)
  if kind ~= "Q\t" and kind ~= "q\t" then return false end
  if not c.connected or #line > 64 then return true end
  if kind == "q\t" then
    local ack = line:sub(3)
    if c.wantSnapshot and c.wantSnapshot == ack then
      c.wantSnapshot, c.syncRetry = nil, nil
      c.api.log("snapshot: peer responded")
    end
    return true
  end
  local role, token = line:match("^Q\t([HC])\t(%d+%-%d+)$")
  if not role then role = line:match("^Q\t([HC])$") end
  if not role or role == c.tag then return true end
  if not token or c.sentSnapshot ~= token then
    local previous = c.sentSnapshot
    local good, err = pcall(snapshot)
    if not good then
      c.api.log("snapshot failed: " .. tostring(err))
      return true
    end
    c.sentSnapshot = token
    if c.tag == "H" then c.api.log("snapshot: sent to peer")
    elseif token and not c.syncRetry and (previous or c.wantSnapshot) then
      -- The host may finish loading after our bounded retries, or reload a
      -- world without reconnecting the bridge. Request its current state.
      if c.wantSnapshot then
        c.syncRetry = { at = c.api.now() + 3, count = 0 }
        c:send("Q", c.tag, c.wantSnapshot)
      else request(c, c.api.now()) end
    end
  end
  if token then c:send("q", token) end
  return true
end


return M

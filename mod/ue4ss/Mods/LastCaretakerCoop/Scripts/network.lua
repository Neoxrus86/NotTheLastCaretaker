-- The Last Caretaker Co-op - unofficial multiplayer mod, MIT license
-- An ONLINE bridge transports records. Only one verified load per bridge,
-- and a live reply from that load on the other PC, admit gameplay.
local D=require("coop_diag")
local statusCode={LOADING=1,WAITING=2,READY=3,PAUSED=4,BLOCKED=5,BAD_SAVE=6,
  WORLD_CHANGED=7,PEER_CHANGED=8,REUSED=9}
local M = { connected = false, bridgeOnline = false, role = "H" }
local sid, session, fout, fin, buf, dropping, nextCheck = nil, nil, nil, nil, "", false, 0
local inbox, generation, reportPending = {}, 0, false
local hostGate
local function log(s) print("[Coop] session7 "..s.."\n") end

local function read(path, limit)
  local f = io.open(path, "rb")
  if not f then return end
  local s = f:read(limit)
  f:close()
  return s or ""
end

local function status()
  local raw = read("coop_session.txt",257)
  if not raw or #raw>256 then return end
  local id, role, up, peer, tail = raw:match("^(%d+) ([HC]) ([01])\r?\n([^\r\n]*)\r?\n(.*)$")
  if not id then id,role,up=raw:match("^(%d+) ([HC]) ([01])%s*$") end
  if not id or #id>24 then return end
  local t={id=id,role=role,up=up=="1",peer=peer}
  local ended=not t.up and tail and tail:match("END7\r?\n$")
  if ended then tail=tail:sub(1,-#ended-1) end
  local transfer,image,digit,link=(tail or ""):match(
    "^ST7 ([0-9a-f]+) ([0-9a-f]+) ([0-9A])\r?\nL7 ([1-9]%d*)\r?\n$")
  if transfer and #transfer==32 and #image==32 and #link<=9 and (digit~="A" or role=="H") then
    t.transfer,t.image,t.digit,t.link=transfer,image,digit,tonumber(link)
    t.terminal=ended~=nil and ended~=false
  end
  return t
end

-- Only fixed states, the local bridge number and role go to the launcher.
local function report()
  if not sid or not reportPending then return end
  local f=io.open("coop_world.txt","wb")
  if not f then return end
  local written=f:write(sid," ",M.role," ",M.state,"\n")
  local closed=f:close()
  reportPending=not (written and closed)
end

local function announce(state, why)
  if M.state==state then return end
  D.event("session","transition",statusCode[M.state] or 0,statusCode[state] or 0)
  D.mark(state=="READY")
  M.state,reportPending=state,true
  log(state.." "..why)
  report()
end

local function disconnect()
  if #inbox>0 then D.add("net","cleared",#inbox) end
  M.connected=false
  inbox={}
  if session then session.nonce,session.rx,session.tx=nil,nil,nil end
end

function M.stop(reason, state)
  if M.blocked then return nil,M.blocked end
  M.blocked=reason
  M.worldId,M.loading=nil,false
  if session then session.onLoad=nil end
  disconnect()
  announce(state or "BLOCKED",reason..". Close both games and bridges, then share the save again.")
  if session and fout then
    -- A killed process may have left a partial line in the append log.
    fout:write("\ns7\tX\t",M.role,"\t",session.transfer,"\n")
    fout:flush()
  end
  D.finish()
  return nil,reason
end

function M.leave()
  -- TravelToWorldWithSaveGame itself may invoke the first pre-load hook.
  if not session then return end
  if session.wid or session.travel then M.stop("local world unloaded","WORLD_CHANGED") end
  session.travel=true
end

local function sameSession(t,reference)
  reference=reference or session
  return t.id==reference.id and t.role==reference.role and (not t.transfer or
    t.transfer==reference.transfer and t.image==reference.image and t.digit==reference.digit
    and t.link>=reference.link)
end

-- The ending may already be in the inbox when OFFLINE wins the race
-- with the game tick. Inspect only its last complete stop, never its payloads.
local function peerStopAtEnd(s,size)
  local count=math.min(size,96)
  if not fin:seek("set",size-count) then return nil,"unreadable bridge inbox" end
  local tail=fin:read(count)
  if not tail or #tail~=count then return nil,"truncated bridge inbox" end
  local role,transfer=("\n"..tail):match("\ns7\tX\t([HC])\t([0-9a-f]+)\r?\n$")
  return role and role~=M.role and transfer==s.transfer
end

-- The bridge writes END7 only after it stops retrying a previous pair.
-- A missing, truncated or ordinary offline record must still allow resume.
local function terminal(t)
  if t and t.terminal then
    sid,M.role=t.id,t.role
    M.bridgeOnline=false
    D.bind(t.role,t.transfer,t.link)
    D.event("session","ended")
    M.stop("previous pair ended")
    return true
  end
  -- The bridge publishes OFFLINE after finishing its input stream.
  -- Try once per verified offline link. A read gap is not an ending.
  local s=session
  if s and fin and t and not t.up and t.transfer and s.offlineRead~=t.link and sameSession(t) then
    s.offlineRead=t.link
    local size=fin:seek("end",0)
    if size and size>0 and peerStopAtEnd(s,size) then
      D.bind(t.role,t.transfer,t.link)
      M.stop("peer ended its world","PEER_CHANGED")
      return true
    end
  end
end

-- Both game ticks can stall for the entire OFFLINE period. The bridge
-- skips unsent log bytes on RESUME, so a new local link always requires a
-- fresh challenge and snapshot. Keep the pinned world and game instances.
local function followLink(s,t)
  if not t or not t.transfer or t.link==s.link then return end
  local hadChallenge=s.nonce~=nil
  disconnect()
  s.link=t.link
  D.mark(false)
  D.bind(t.role,t.transfer,t.link)
  s.probes,s.proof,s.lastProbe=nil,nil,nil
  s.clockStart,s.clockReady,s.replyAt=nil,nil,nil
  if hadChallenge then announce("PAUSED","bridge reconnected, checking the same games") end
end

-- A brief outage can arrive between READY from SAVE3 and the game menu.
-- Pin that receipt without consuming the request or reading a save.
local planned
function M.preflight()
  if M.blocked then return false end
  local t=status()
  if planned and t and not sameSession(t,planned) then
    return M.stop("bridge changed in the menu","WORLD_CHANGED")
  end
  if terminal(t) then return false end
  if t and t.transfer then
    if not planned or planned.link~=t.link then D.bind(t.role,t.transfer,t.link) end
    planned=planned or t
    planned.link=t.link
    sid,M.role=planned.id,planned.role
  end
  if planned and not (t and t.transfer and t.up) then
    announce("PAUSED","waiting for the original bridge before loading")
    return false
  end
  return true
end

local function nonce() return string.format("%016x",math.random(0)) end

local function outbox(t)
  local name="coop_out_"..t.id..".log"
  local previous=read(name,1)
  if previous==nil then return end
  session=t
  fout=io.open(name,"ab")
  if fout then return previous,name end
end

-- Claim the bridge's existing empty outbox before native import or travel.
-- A crash / hot reload loses Lua state, but cannot undo a flushed first
-- record. The bridge creates a new pair of files only on its next launch.
function M.prepare(slot)
  if M.blocked or session then return M.stop("load already claimed","REUSED") end
  local t=status()
  if planned and t and not sameSession(t,planned) then return M.stop("transfer changed","WORLD_CHANGED") end
  if t then sid,M.role=t.id,t.role end
  if terminal(t) then return nil,M.blocked end
  if not t or not t.up or not t.transfer then return M.stop("missing verified save transfer") end
  D.bind(t.role,t.transfer,t.link)
  D.event("session","version",701)
  D.event("session","claim",t.digit=="A" and 1 or 0)
  local previous,out=outbox(t)
  if previous==nil then return M.stop("missing bridge outbox") end
  if previous~="" then return M.stop("bridge already used by a game","REUSED") end
  local id,owner,number=slot:match("^(%d+)/(%d+)_(%d)$")
  if t.digit=="A" then
    id,owner=slot:match("^(%d+)/(%d+)_AutoSave_0$")
    number="A"
  end
  if not id or #id~=17 or owner~=id or number~=t.digit then
    return M.stop("different requested slot","BAD_SAVE")
  end
  fin=io.open("coop_in_"..sid..".log","rb")
  if not fin then return M.stop("bridge inbox unavailable") end
  t.slot,t.instance,t.round=slot,nonce(),0
  local marker=table.concat({"s7","B",M.role,t.transfer,t.instance},"\t").."\n"
  if not fout:write(marker) or not fout:flush() or read(out,#marker+1)~=marker then
    return M.stop("could not claim bridge","REUSED")
  end
  -- The launcher and native path agree. Only a single digit or code 10
  -- leaves this scope, never the path, account, image or bridge marker.
  D.event("save","selected",number=="A" and 10 or tonumber(number))
  M.loading=true
  announce("LOADING","checking selected save")
  return t
end

function M.arm(onLoad)
  if not session or M.blocked then return end
  if M.role=="C" and not session.admitted then return M.stop("guest travelled before host confirmation") end
  local t=status()
  if t and not sameSession(t) then return M.stop("bridge changed during load","WORLD_CHANGED") end
  if terminal(t) then return nil,M.blocked end
  session.armed,session.onLoad=true,onLoad
  return true
end

local function playing()
  local gi=FindFirstOf("VoyageGameInstance")
  return gi and gi:IsValid() and gi:GetCurrentState():ToString()=="Playing"
end

-- Confirm the loaded save only at entry. A later save (including autosave)
-- changes the last slot without replacing the world.
local function loadedSlot()
  local g=FindFirstOf("VoyageGameStateSubsystem")
  if not g or not g:IsValid() or g:HasPendingSaveGame() then return end
  local last=g:GetLastSaveGame()
  if not last or not last:IsValid() then return end
  local slot=g:GetLastSaveSlotName():ToString()
  if slot~="" and slot==last:GetSlotName():ToString() then return slot end
end

-- Check frame liveness too. A missing pawn can suspend the regular tick
-- while frame callbacks are still running.
function M.live(now)
  if M.connected and session and now-session.seen>9 then
    disconnect()
    announce("PAUSED","no live reply, waiting for the same game")
  end
  return M.connected
end

function M.update(now,w)
  local s=session
  M.live(now)
  if s and s.wid and w and w:GetAddress()~=s.wid then
    return M.stop("different local world","WORLD_CHANGED")
  end
  if now<nextCheck then return end
  nextCheck=now+.5
  report()
  local t=status()
  M.bridgeOnline=t~=nil and t.up
  if M.blocked then return end
  if not s then
    if planned and t and sameSession(t,planned) and terminal(t) then return end
    if t then sid,M.role=t.id,t.role end
    if w and M.bridgeOnline and playing() then
      if t.transfer then outbox(t) end
      return M.stop("no verified autoload in this game")
    end
    return
  end
  if t and not sameSession(t) then return M.stop("bridge or transfer changed","WORLD_CHANGED") end
  if terminal(t) then return end
  followLink(s,t)
  -- A read can overlap a status rewrite. Close the gate immediately,
  -- then distinguish a short write from a persistent legacy header.
  if M.bridgeOnline and not t.transfer then
    M.bridgeOnline=false
    disconnect()
    if s.incomplete then return M.stop("missing current bridge proof","WORLD_CHANGED") end
    s.incomplete=true
    announce("PAUSED","incomplete bridge proof")
    return
  end
  s.incomplete=nil
  if w and s.armed and not M.worldId and playing() then
    local wid=w:GetAddress()
    if not wid or wid==0 then return M.stop("unavailable local world","WORLD_CHANGED") end
    s.wid=wid
    local ok,slot=pcall(loadedSlot)
    if ok and slot then
      if slot~=s.slot then return M.stop("loaded a different slot","BAD_SAVE") end
      if s.onLoad then s.onLoad(); s.onLoad=nil end
      M.worldId,M.loading=s.transfer,false
      announce("WAITING","local save verified, waiting for the other game")
    end
  end
  if not t or not t.up then
    disconnect()
    s.clockStart,s.clockReady=nil,nil
    announce("PAUSED","bridge offline, waiting for the same games")
    return
  end
  M.peer=t.peer
  if M.worldId and w and M.role=="H" and not s.peerRound then hostGate(s,now,w) end
end

function M.discard()
  buf,dropping="",false
  if not fin then return end
  local size=fin:seek("end",0)
  if not size then return M.stop("unreadable bridge inbox") end
  -- X is terminal. Do not discard the peer's final stop during a slow
  -- load or after a pause. Leave the cursor at the sampled end.
  if size>0 and session then
    local stopped,err=peerStopAtEnd(session,size)
    if err then return M.stop(err) end
    if stopped then M.stop("peer ended its world","PEER_CHANGED") end
  end
end

function M.send(line)
  if not M.connected or not session or not session.tx then D.add("net","no_link");return end
  if #line+#session.tx>65535 or line:find("[%z\r\n]") then
    D.add("net","invalid_tx")
    if not M.skipped then log("invalid or oversized outbound record"); M.skipped=true end
    return
  end
  if not fout:write(line,session.tx,"\n") then M.stop("could not write bridge outbox")
  else D.sample("net","out_record_b",#line+#session.tx+1) end
end
function M.flush()
  if fout and not fout:flush() then M.stop("could not flush bridge outbox") end
end

local function readLines(cb)
  if not fin:seek("cur",0) then return M.stop("unreadable bridge inbox") end
  -- Bound one game-thread read. Preserve partial records and skip the
  -- complete remainder of an oversized record before parsing another.
  local d,err = fin:read(262144)
  if err then return M.stop("bridge read failed") end
  if not d or d == "" then return end
  D.sample("net","in_chunk_b",#d)
  if #d==262144 then D.add("net","read_limit") end
  local stream=buf..d
  local pos=1
  while true do
    local e=stream:find("\n",pos,true)
    if not e then break end
    if not dropping and e-pos<=65537 then
      local line=stream:sub(pos,e-1):gsub("\r$","")
      if #line<=65536 and not line:find("[%z\r]") then cb(line)
      else D.add("net","invalid_rx") end
    else D.add("net","discarded_rx") end
    dropping=false
    pos=e+1
  end
  if #stream-pos+1>65537 then dropping=true end
  buf=dropping and "" or stream:sub(pos)
  if #buf>0 then D.sample("net","fragment_b",#buf) end
end

-- Only the host samples its advancing game clock. The pre-travel
-- challenge is separate from the post-travel READY exchange.
local function worldSeconds(w)
  if not playing() then return end
  local lib=StaticFindObject("/Script/Voyage.Default__VoyageMiscBlueprintFunctionLibrary")
  if lib and lib:IsValid() then return lib:GetWorldTimeSeconds(w) end
end

local function ended(s,l)
  local role,transfer=l:match("^s7\tX\t([HC])\t([0-9a-f]+)$")
  if role and role~=M.role and transfer==s.transfer then M.stop("peer ended its world","PEER_CHANGED") end
  return M.blocked
end

local function startupLine(...)
  local line=table.concat({"s7",...},"\t")
  if not fout:write(line,"\n") or not fout:flush() then M.stop("could not send startup check") end
end

local function probe(s,l,now)
  if M.blocked or M.role~="H" or s.peerRound or #l>150 or ended(s,l) then return end
  if not s.clockReady or now-s.clockAt>.8 or now<(s.replyAt or 0) then return end
  local transfer,image,guest,q=l:match("^s7\tG\t([0-9a-f]+)\t([0-9a-f]+)\t([0-9a-f]+)\t([0-9a-f]+)$")
  if transfer~=s.transfer or image~=s.image or #guest~=16 or #q~=16 then return end
  if s.peerInstance and guest~=s.peerInstance then return M.stop("another guest requested startup","PEER_CHANGED") end
  if not s.peerInstance then log("host confirmed advancing world clock for guest") end
  s.peerInstance,s.replyAt=guest,now+.35
  startupLine("H",s.transfer,s.image,s.instance,guest,q)
end

hostGate=function(s,now,w)
  local ok,t=pcall(worldSeconds,w)
  if not ok or type(t)~="number" or not (t>=0 and t<1e10) then
    s.clockStart,s.clockReady=nil,nil
    if not s.warned then log("waiting for readable host game time");s.warned=true end
  else
    local gap=s.clockAt and now-s.clockAt or 0
    local dt=s.clockValue and t-s.clockValue or 0
    if not s.clockStart or gap<=0 or gap>1.5 or dt<=0 or dt>1.5 or math.abs(dt-gap)>.4 then
      s.clockStart,s.clockOrigin=now,t
    end
    s.clockAt,s.clockValue=now,t
    s.clockReady=t-s.clockOrigin>=2 and now-s.clockStart>=2
  end
  -- During WARMUP there is no syncStart. Once R starts, let its reader
  -- handle G as well so neither phase can consume the other's records.
  if not s.nonce then readLines(function(l)probe(s,l,now)end) end
end

function M.pauseGuest()
  if session then session.probes,session.proof,session.lastProbe=nil,nil,nil end
end

function M.waitForMenu()
  M.pauseGuest()
  if planned and not M.blocked then announce("LOADING","waiting for local menu, map and idle save service") end
end

local function recent(p,limit)
  if not p then return false end
  local dt,wall=os.clock()-p.at,os.time()-p.wall
  return dt>=0 and dt<=limit and wall>=0 and wall<=limit+1
end

local function current(s)
  if s~=session or M.blocked or M.role~="C" then return false end
  if s.travel then return M.stop("guest world changed before import","WORLD_CHANGED") end
  local t=status()
  if t and not sameSession(t) then return M.stop("bridge changed while waiting for host","WORLD_CHANGED") end
  if terminal(t) then return false end
  followLink(s,t)
  if not t or not t.transfer or not t.up then
    M.pauseGuest()
    announce("PAUSED","waiting for original bridge before guest import")
    return false
  end
  return true
end

local function readProof(s)
  s.probes=s.probes or {}
  for q,p in pairs(s.probes) do if not recent(p,3) then s.probes[q]=nil end end
  readLines(function(l)
    if M.blocked or #l>150 or ended(s,l) then return end
    local transfer,image,host,guest,q=l:match(
      "^s7\tH\t([0-9a-f]+)\t([0-9a-f]+)\t([0-9a-f]+)\t([0-9a-f]+)\t([0-9a-f]+)$")
    if transfer~=s.transfer or image~=s.image or guest~=s.instance or #host~=16 or not recent(s.probes[q],3) then return end
    if s.peerInstance and s.peerInstance~=host then return M.stop("host process changed","PEER_CHANGED") end
    s.peerInstance=host
    if not s.proof or s.probes[q].at>s.proof.at then s.proof=s.probes[q] end
    s.probes[q]=nil
  end)
end

local function ask(s)
  local now=os.clock()
  if s.lastProbe and now>=s.lastProbe and now-s.lastProbe<.35 then return end
  local q=nonce()
  s.lastProbe=now
  s.probes[q]={at=now,wall=os.time()}
  startupLine("G",s.transfer,s.image,s.instance,q)
end

function M.waitForHost(s)
  if not current(s) then return false end
  announce("WAITING","guest waiting in menu for two seconds of advancing host game time")
  readProof(s)
  if not M.blocked then ask(s) end
  if M.blocked then return false end
  if recent(s.proof,3) then
    announce("LOADING","live host confirmed, verifying guest import")
    return true
  end
  return false
end

function M.hostCurrent(s,renew)
  if not current(s) then return false end
  -- A large native import can take several seconds. Let the host answer
  -- during disk/codec work. Never block this callback waiting for it.
  readProof(s)
  if M.blocked or not recent(s.proof,5) then return false end
  if renew then ask(s) end
  return not M.blocked
end

-- The bridge authenticates the connection. These non-secret numbers only
-- distinguish loads and reconnects. A stamp on each line also fences delayed
-- data that could otherwise look like a current Q, chest edit or actor event.
local function stamp(sender,receiver,transfer)
  local v=tonumber(receiver,16)
  return string.format("\t@7%016x",tonumber(sender,16) ~ ((v<<1)|(v>>63)) ~ tonumber(transfer:sub(1,16),16))
end

local function hello(s,now)
  s.beat=s.beat+1
  s.sent[s.beat],s.sent[s.beat-8]=now,nil
  local l=table.concat({"s7","R",M.role,s.transfer,s.image,s.instance,s.round,s.nonce,
    s.echo or "-",s.beat,s.peerBeat or 0},"\t")
  if not fout:write(l,"\n") or not fout:flush() then return M.stop("could not send world check") end
  s.nextHello=now+1.5
end

-- A valid reply may have been queued before OFFLINE or RESUME. Recheck
-- the local link only on entry to READY, at most once per input batch.
local function readyLink(s)
  if s.checkedLink then return true end
  local t=status()
  if t and not sameSession(t) then return M.stop("bridge or transfer changed","WORLD_CHANGED") end
  if terminal(t) then return end
  if t and t.up and t.transfer and t.link==s.link then
    s.checkedLink=true
    return true
  end
  -- Wait for the scheduled poll. The next challenge must be fresh even
  -- if a short status read recovers on the very same connection.
  M.bridgeOnline=false
  followLink(s,t)
  disconnect()
  s.clockStart,s.clockReady=nil,nil
  announce("PAUSED","bridge unavailable during world confirmation")
end

local function control(s,l,now)
  if #l>180 then return end
  if l:sub(1,5)=="s7\tG\t" then return probe(s,l,now) end
  if ended(s,l) then return end
  if not s.peerInstance then return end
  local role,transfer
  local image,instance,round,challenge,echo,beat,ack
  role,transfer,image,instance,round,challenge,echo,beat,ack=l:match(
    "^s7\tR\t([HC])\t([0-9a-f]+)\t([0-9a-f]+)\t([0-9a-f]+)\t(%d+)\t([0-9a-f]+)\t([0-9a-f%-]+)\t(%d+)\t(%d+)$")
  if not role or role==M.role or #transfer~=32 or #image~=32 or #instance~=16 or #challenge~=16
      or #beat>9 or #ack>9 or beat:sub(1,1)=="0"
      or #round>9 or round:sub(1,1)=="0" or echo~="-" and (#echo~=16 or echo:find("-",1,true)) then return end
  if transfer~=s.transfer or image~=s.image then return M.stop("peer has another save transfer","PEER_CHANGED") end
  if s.peerInstance and instance~=s.peerInstance then return M.stop("peer game restarted","PEER_CHANGED") end
  round,beat,ack=tonumber(round),tonumber(beat),tonumber(ack)
  if s.peerRound and round<s.peerRound then return end
  if round~=s.peerRound then
    s.peerInstance,s.peerRound,s.echo,s.peerBeat=instance,round,challenge,beat
    if M.connected then announce("PAUSED","checking the peer connection") end
    M.connected=false
    inbox={}
    hello(s,now)
  elseif challenge~=s.echo then return M.stop("peer proof changed","PEER_CHANGED")
  elseif beat<=s.peerBeat then return
  else s.peerBeat=beat end
  -- Duplicating the last good packet must not keep a dead game alive.
  if M.blocked or echo~=s.nonce or ack<=s.acked or not s.sent[ack] or now-s.sent[ack]>9 then return end
  if not M.connected and not readyLink(s) then return end
  s.seen,s.acked=now,ack
  if not M.connected then
    s.rx=stamp(s.echo,s.nonce,s.transfer)
    s.tx=stamp(s.nonce,s.echo,s.transfer)
    generation=generation+1
    M.connected=true
    announce("READY","both loads verified")
    s.nextReport=now+4
  elseif now>=s.nextReport then
    -- The launcher can age out stale READY even if Lua stalls entirely.
    -- Refresh only on a new peer reply, without repeating the log message.
    reportPending=true
    report()
    s.nextReport=now+4
  end
end

local function exchange(now)
  local s=session
  if not M.worldId or not M.bridgeOnline or M.blocked then return end
  if not s.nonce then
    M.discard()
    if M.blocked then return end
    s.round,s.nonce,s.nextHello=s.round+1,nonce(),now
    s.sent,s.beat,s.acked={},0,0
  end
  if now>=s.nextHello then hello(s,now) end
  s.checkedLink=nil
  readLines(function(l)
    if M.blocked then return end
    if not M.bridgeOnline then return ended(s,l) end
    if l:sub(1,3)=="s7\t" then control(s,l,now)
    elseif M.connected and #l>#s.rx and l:sub(-#s.rx)==s.rx then
      inbox[#inbox+1]=l:sub(1,-#s.rx-1)
    elseif #l>0 then D.add("net",M.connected and "old_link" or "not_ready") end
  end)
end

function M.receive(cb)
  local batch=inbox
  inbox={}
  if #batch>0 then D.sample("net","queued",#batch) end
  for index,line in ipairs(batch) do
    if not M.connected then D.add("net","cut_batch",#batch-index+1);break end
    local good,why=pcall(cb,line)
    if not good then D.add("net","callback_error");D.fault(3,why) end
    if not good and (not M.badAt or os.clock()-M.badAt>5) then
      M.badAt=os.clock()
      print("[Coop] skipped record "..tostring(why):sub(1,160).."\n")
    end
  end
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
-- Two joint hints for the already pinned games, never the individual
-- instance values, challenges or replies. Both peers use H,C round order.
local function readyPair(s)
  if not s or not s.peerRound then return end
  local h,c,x,y=s.instance,s.peerInstance,s.round,s.peerRound
  if M.role=="C" then h,c,x,y=c,h,y,x end
  local a,b=D.ref("pair7/H/"..h.."/"..c),D.ref("pair7/C/"..c.."/"..h)
  if a>0 and b>0 and a~=b then D.event("session","ready_pair",x,y,a,b) end
end
function M.syncStart(c, now, onChange)
  exchange(now)
  local changed = c.transportId ~= sid or c.transportRole ~= M.role or c.worldGeneration ~= generation
  if changed or c.connected ~= M.connected then
    c.worldGeneration=generation
    c.transportId, c.transportRole = sid, M.role
    c:setConnected(false)
    c.remoteQ, c.modRemote = {}, {}
    c.wantSnapshot, c.sentSnapshot, c.syncRetry = nil, nil, nil
    if c.cargo then c.cargo:offline() end
    if onChange then onChange() end
    if M.connected then
      -- Cleanup above may still log the old hand. Open the interval only here.
      pcall(readyPair,session)
      request(c, now)
    end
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
      -- A peer can recover from a long pause after our bounded retries.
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

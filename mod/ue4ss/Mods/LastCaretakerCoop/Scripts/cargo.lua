-- Last Caretaker Co-op, item motion. No calls into Unreal in this module.
local M = {}
M.__index = M
local CAP, TTL = 96, 8
local Runtime=require("runtime_actor")
local Deck=require("cargo_deck")
local D=require("coop_diag")

local function small(t)
  local n=0
  for _ in pairs(t) do n=n+1;if n>=CAP then return false end end
  return true
end

-- Do not round a native int64 through a Lua float, or give different
-- spellings of the same number separate slots in the offer table.
function M.validId(id,tagged)
  if type(id)~="string" or #id>21 then return false end
  local prefix,key=id:match("^([HC]?)(%-?%d+)$")
  if not key or #key>20 or tagged and prefix=="" then return false end
  local n=math.tointeger(tonumber(key))
  return n and n~=0 and tostring(n)==key
end

-- Diagnostics consume existing scalar witnesses only. Never retain an
-- actor or guess an asset from a class, inventory slot or nearby body.
function M.traceItem(raw)
  if type(raw)~="string" or #raw>4000 then return 0,0 end
  local payload=raw:match("^[^|]+|([^|]+)|[^|]*$") or raw
  if payload:find(";",1,true) then return 0,-1 end
  local path,n=payload:match("^([^=]+)=([1-9]%d?%d?%d?)$")
  path=path or payload
  if Runtime.data(path) then return D.item(path),tonumber(n) or 0 end
  return 0,0
end
local function elapsed(now,at)
  if not now or not at or now<at then return 0 end
  return math.floor(math.min(2147483647,(now-at)*1000+.5))
end
local function claim(id,pid,mark,side,basis,sig,loose)
  local item,n=M.traceItem(sig)
  D.event("cargo","claim",D.ref(id),D.ref(pid),D.ref(mark),side,basis=="N" and 1 or 2,item,n,loose=="L" and 1 or 0)
end

-- A turn can emit hundreds of positions. Only the first request for
-- each new phase matters here. Cap chatter from an oscillating support.
local motion=setmetatable({},{__mode="k"})
local function phase(h,id,pid,r,held,side)
  local frame=r.f=="BP_Boat_Barge_C" and 1 or r.f and 2 or 0
  local bind=r.binding=="L" and 1 or r.binding=="V" and 2 or 0
  local mode=held and 1 or 2
  local code=mode+bind*4+frame*16+(r.weld and 64 or 0)
  local old=motion[h] or 0
  if old>=6*128 or old%128==code then return end
  motion[h]=(old//128+1)*128+code
  D.event("cargo","motion",D.ref(id),D.ref(pid),D.ref(h.mark),side,mode,frame,bind,
    (r.weld and 1 or 0)+(h.deferred and 2 or 0)+(old==0 and not held and 4 or 0))
end
local issues={
  ["duplicate native ID"]=1,["reused native ID"]=2,["registered in hand"]=3,
  ["grab unregistered"]=4,["grab unregistered, native ID missing"]=5,
  ["grab unregistered, persistence not verified"]=6,["grab conflicting ID"]=7,
  ["grab native identity changed"]=8,["grab registration refused"]=9,["grab local spawn pending"]=10,
  ["grab replica pending"]=11,["grab ending or tombstoned"]=12,["grab unmapped ID, birth not published"]=13,
  ["grab private loot"]=14,["grab private drop"]=15,["grab reserved output"]=16,
  ["grab duplicate native ID"]=17,["grab reused native ID"]=18,["grab not movable"]=19,
  ["early grip expired or world changed"]=20,["early actor changed"]=21,["new item in hand"]=22,
  ["grab identity unavailable"]=23,["grab awaiting peer"]=24,["grab request rate"]=25,
  ["peer actor not registered"]=26,["peer identity mismatch"]=27,["too many grips"]=28,
  ["expired movement, actor or deck unavailable"]=29,["new item cannot be described"]=30,
  ["N retry stopped"]=31,["replica assets unavailable"]=32,["replica identity conflict"]=33,
  ["saved item changed"]=34,["saved item identity mismatch"]=35,["late saved item changed"]=36,
  ["waiting for saved item release"]=37,["saved item still held"]=38,["late verified"]=39,
  ["static release changed"]=40,["static release refused"]=41,["static release expired"]=42,
  ["static release not verified"]=43,["static release not confirmed"]=44,["deck registration budget"]=45,
  ["deck weld changed"]=46,["deck weld not confirmed"]=47,["deck body or range changed"]=48,
  ["different existing deck weld"]=49,["deck weld readback failed"]=50,["deck fit refused"]=51,
  ["delete replay busy or changed"]=52,["delete cancelled, registration changed"]=53,
  ["delete identity mismatch"]=54,["delete busy or changed"]=55,["delete label mismatch"]=56,
  ["recent deletion checks full"]=57,["recycler removal cancelled"]=58,["grab not cargo"]=59
}
local stateCode={blocked=1,ending=2,tomb=3,queued=4,mapped=5,deferred=6,["local"]=7,
  verified=8,scanned=9,late=10,unregistered=11}
-- The human warning uses the last six digits. Two adjacent identical
-- items can share that suffix. Keep their full-key diagnostics separate
-- without changing the original warning budget or doing extra lookups.
local issued=setmetatable({},{__mode="k"})
local function traceNotice(self,c,t,reason,id,pid,kind,state,mark,sig)
  local code=issues[reason]
  if not code then return end
  local bucket=issued[t]
  if not bucket then bucket={count=0};issued[t]=bucket end
  if bucket.count>=12 then return end
  local turn=not mark and (self.turns[pid] or self.incoming[pid])
  mark=mark or turn and turn.mark
  local net=c.l2n[pid] or id
  if not M.validId(net) then net=nil end
  local key=code.."/"..(net or "-").."/"..(mark or "-")
  if bucket[key] then return end
  bucket[key],bucket.count=true,bucket.count+1
  local item,n=M.traceItem(sig or turn and turn.sig)
  D.event("cargo","notice",net and D.ref(net) or 0,M.validId(pid) and not pid:match("^[HC]") and D.ref(pid) or 0,
    mark and D.ref(mark) or 0,code,stateCode[state] or 0,
    kind=="BP_DynamicMeshActor_C" and 1 or kind=="BP_PartsBox_C" and 2 or 0,item,n)
end

function M.new()
  return setmetatable({ waiting = {}, follow = {}, count = 0, touched = {}, grips = {}, localUntil = {}, anchor = {}, sent = {}, nextTry = 0,
    blocked={}, deferred={}, late={}, offers={}, turns={}, incoming={}, previous={}, yielding={}, serial=0,
    connection=0,identity={},deck=Deck.new(M.signature) }, M)
end

-- Keep item diagnostics useful in a long hold and bounded under rapid
-- changes of target. No network line, asset path or full ID in the log.
function M:notice(c,reason,id,kind,mark,sig)
  if not c.connected or not c.api.log then return end
  local now=c.api.now()
  if not self.logs or now>=self.logs.reset then self.logs={reset=now+6,count=0} end
  local t=self.logs
  local pid=id and c:loc(id)
  local short=pid and tostring(pid):match("(%d+)$")
  short=short and short:sub(-6) or "?"
  local state=pid and (self.blocked[pid] and "blocked" or c.endQ[pid] and "ending"
    or c.tomb[c:net(pid)] and "tomb" or c.newQ[pid] and "queued" or c.l2n[pid] and "mapped"
    or self.deferred[pid] and "deferred" or c.localBirth[pid] and "local"
    or self.late[pid] and "verified" or c.seen[pid] and "scanned"
    or c.items[pid] and "late" or "unregistered") or "unregistered"
  local key=reason..short
  if t.count>=8 or t[key] then traceNotice(self,c,t,reason,id,pid,kind,state,mark,sig);return end
  t.count,t[key]=t.count+1,true
  if not kind and pid and c.items[pid] and c.api.cargoClass then kind=c.api.cargoClass(c.items[pid]) end
  traceNotice(self,c,t,reason,id,pid,kind,state,mark,sig)
  c.api.log(("cargo7 %s id=%s state=%s class=%s"):format(reason,short,state,
    type(kind)=="string" and kind:match("([%w_]+)$") and kind:match("([%w_]+)$"):sub(1,80) or "?"))
end

-- A group high-water mark alone says nothing about this particular
-- actor. A tagged object must have the complete, current bijection.
function M:known(c,pid,id)
  if not pid or not id or self.blocked[pid] or c.newQ[pid] then return false end
  if c.movers[pid] and not c.items[pid] then return true end
  if c.l2n[pid] or c.n2l[id] then
    return c.l2n[pid]==id and c.n2l[id]==pid and c.spawned[id]==pid
  end
  return pid==id and not c.localBirth[pid] and c.seen[pid] and c:trusted(pid)
end

-- Network receive runs before C:moves. A native hand may already hold
-- this object even though c.held still names the previous frame's grip.
function M:occupied(c,pid,a)
  return c.held==pid or a and c.api.itemHeld and c.api.itemHeld(a)
end

-- Passive drift and deletion can occur without a hand claim. Protect
-- those raw keys too, including a replayed tombstone after a reload.
function M:stamp(c,pid,stable)
  local stamp=stable~=pid and stable and stable:match("^%-?%d+$") and M.validId(stable) and "U"..stable or nil
  if self.identity[pid] and self.identity[pid]~=stamp then
    self.blocked[pid]="reused native ID"
    self:notice(c,"reused native ID",pid)
    return
  end
  self.identity[pid]=stamp
end
function M:raw(c,pid)
  if not c.api.cargoWorld or c.l2n[pid] or c.movers[pid] then return end
  return self.identity[pid]
end

local function worldId(c)
  local w=c.connected and c.api.cargoWorld and c.api.cargoWorld()
  if type(w)=="string" and #w==32 and w:match("^[0-9a-f]+$") then return w end
end

-- EndPlay(Destroyed) can mean loot, a machine, or destruction. It does
-- not prove which player, if any, received an item. In particular X is
-- never passed to receive(D) or used to manufacture a tombstone.
function M:deleteConflict(c,pid)
  D.event("cargo","delete",D.ref(c.l2n[pid] or pid),D.ref(pid),0,9,0)
  self:notice(c,"delete unconfirmed — предмет мог остаться у одного игрока. Не подбирайте повторно. Сверьте сумки и наличие предмета у хоста.",pid)
end
local CHECK_TTL=60
function M:watchDelete(c,pid,id,e,at,now)
  if c.tag~="C" or not e.w or not M.validId(id) or pid==id and not e.stamp
      or now<at or now-at>CHECK_TTL or c.itemBreaks>e.link+1
      or #e.label>400 or e.label:find("[%c]") then return end
  self.deleted=self.deleted or {}
  if not small(self.deleted) then self:notice(c,"recent deletion checks full",pid);return end
  self.deleted[id]={origin=c.tombIds[id],at=at,link=e.link,label=e.label}
  return true
end
local function checkDeletes(self,c,now)
  if not self.deleted or now<(self.checkAt or 0) then return end
  self.checkAt=now+.25
  local w,sent=worldId(c),0
  for id,v in pairs(self.deleted) do
    local e=v.origin
    local pid=e.pid
    if now<v.at or now-v.at>CHECK_TTL or c.tag~="C" or w and w~=e.w or c.tombIds[id]~=e
        or not c.tomb[id] or c.items[pid] or c:net(pid)~=id or c:loc(id)~=pid
        or self.blocked[pid] or e.stamp~=self.identity[pid] or c.itemBreaks>v.link+1 then
      self.deleted[id]=nil
    elseif w and c.itemBreaks==v.link+1 and sent<4 then
      self.deleted[id],sent=nil,sent+1
      D.event("cargo","delete",D.ref(id),D.ref(pid),0,10,0)
      c:send("m7","X",w,id,id==pid and e.stamp or "N",v.label)
    end
  end
  if not next(self.deleted) then self.deleted=nil end
end

local function current(c,pid,a)
  return a and rawequal(c.items[pid],a) and not (c.endQ[pid] or c.newQ[pid] or c.quietDestroy[pid]
    or c.tomb[c:net(pid)] or c.uncertainSpawn[c:net(pid)] or c.cargo.blocked[pid])
    and (not c.api.itemCurrent or c.api.itemCurrent(a,pid))
end

-- Compare what the existing actors actually contain. This is matching
-- evidence only: it never goes to LoadAsset, spawn(), or an inventory API.
local function signature(d)
  if not d or type(d.items)~="string" or #d.items>3600 then return end
  local r={class=d.class,x=0,y=0,z=0,p=0,w=0,r=0,items={},flags=d.flags}
  local parts={}
  for s in (d.items..";"):gmatch("([^;]*);") do
    local p,n=s:match("^([^=]+)=([1-9]%d*)$")
    if not p or #n>4 or #parts>=64 then return end
    parts[#parts+1]=s
    r.items[#r.items+1]={path=p,n=tonumber(n)}
  end
  if not Runtime.cargo(r) then return end
  table.sort(parts)
  return d.class.."|"..table.concat(parts,";").."|"..(d.flags or "-")
end
M.signature=signature

-- Send an optional, short-lived proof only for a native recycling event
-- on the host. A normal D, snapshot, consumed ID or a nearby recycler
-- alone must never be able to queue a removal of a guest's held item.
local function singleInput(sig,label)
  if not sig or #sig>500 then return end
  local item=sig:match("^/Game/Blueprints/BP_DynamicMeshActor%.BP_DynamicMeshActor_C|([^|;=]+)=1|%-$")
  if item and (not label or label=="" or label==true or label==item) then return item end
end
function M:removalProof(c,pid,label)
  if c.tag~="H" or not c.api.itemConsumption or not c.api.itemConsumed then return end
  local h=self.incoming[pid]
  local at=h and h.moved and h.mark:match("^C[1-9]%d*$") and h.at
  if not h then
    -- H can also win a simultaneous grip. Only its acknowledged, recent
    -- loose motion qualifies for the same native intake observations.
    h=self.turns[pid]
    at=h and h.ack and not h.supportConflict and h.mark:match("^H[1-9]%d*$") and h.sentLoose
  end
  if not at or not h.liveLoose or not singleInput(h.sig,label) or not rawequal(h.a,c.items[pid])
      or c.api.now()<at or c.api.now()-at>.85
      or h.w~=worldId(c) or h.id~=c:net(pid) or not self:known(c,pid,h.id) then return end
  local ok,ticket=pcall(c.api.itemConsumption,pid,h.a,h.id,h.mark)
  if ok and (type(ticket)=="number" or type(ticket)=="string" and #ticket<=128) then
    return {w=h.w,mark=h.mark,id=h.id,sig=h.sig,connection=self.connection,at=c.api.now(),ticket=ticket}
  end
end
function M:sendRemoval(c,pid,id,label,stamp,e)
  if e and e.connection==self.connection and e.w==worldId(c) and e.id==id and c.api.now()-e.at<2 then
    local ok,consumed=pcall(c.api.itemConsumed,pid,id,e.mark,e.ticket)
    if ok and consumed==true then
      if e.mark:sub(1,1)=="C" then
        D.event("cargo","delete",D.ref(id),D.ref(pid),D.ref(e.mark),2,0)
        c:send("D",id,label,stamp or "",e.w,e.mark,e.sig)
        return
      end
      -- An ordinary D still handles a free peer. Y alone never deletes
      -- anything, and applies only to an uninterrupted losing grip.
      D.event("cargo","intake",D.ref(id),D.ref(pid),D.ref(e.mark),1)
      c:send("m7","Y",e.w,e.mark,id,e.sig)
    end
  end
  D.event("cargo","delete",D.ref(id),D.ref(pid),0,1,0)
  c:send("D",id,label,stamp)
end
local function stillSame(self,c,e)
  local t=e.turn
  local pid=e.pid
  if e.contested then
    if self.incoming[pid]~=t or self.turns[pid] or t.supportConflict or t.gripProof~=e.proof
        or self.identity[pid]~=t.gripIdentity
        or not t.released and self.yielding[pid]~=t.mark or t.released and self.yielding[pid] then return end
  elseif self.turns[pid]~=t or not t.ack or self.yielding[pid] or self.incoming[pid] then return end
  if not c.api.cargoRemoval or c.tag~="C" or not t.liveLoose
      or t.mark~=e.mark or t.sig~=e.sig or t.w~=e.w or t.id~=e.id or not self:known(c,pid,e.id)
      or worldId(c)~=e.w or not current(c,pid,t.a)
      or t.basis~="N" and (self:raw(c,pid)~=t.basis or not c.api.itemBasis
        or c.api.itemBasis(t.a,pid)~=t.basis) then return end
  local state,proof=c.api.cargoRemoval(t.a,pid,e.item)
  if not state or not proof or e.proof and e.proof~=proof then return end
  e.proof=proof
  return state
end
-- Called only for an ordinary D after identity, lifecycle and native
-- occupancy checks. Do not infer a grip from a network ID or an item path.
function M:contestedRemoval(c,pid,id,label)
  local h=self.incoming[pid]
  local pending=self.removal
  if pending and pending.contested and pending.turn==h and pending.id==id and pending.item==label then return true end
  if not h or not h.intakeAt or not h.gripProof or h.attemptedD or h.released
      or c.held~=pid or pending or singleInput(h.sig)~=label then return end
  local now,at=c.api.now(),h.intakeAt
  h.intakeAt,h.attemptedD=nil,true
  local e={pid=pid,id=id,turn=h,mark=h.mark,sig=h.sig,w=h.w,item=label,at=now,
    proof=h.gripProof,contested=true}
  local state=now>=at and now-at<=.25 and stillSame(self,c,e)
  if state~="same" and state~="free" then return end
  -- Network delivery may precede the local hand poll by one frame.
  e.dropped,self.removal=state=="free",e
  -- A confirmed host intake ends this grip's motion even if C later
  -- cancels deletion. Never replay its queued pose onto changed contents.
  h.intakeClosed=true
  self:drop(id)
  D.event("cargo","delete",D.ref(id),D.ref(pid),D.ref(h.mark),3,0)
  self:notice(c,"contested intake waiting for release",pid)
  return true
end
function M:receiveRemoval(c,pid,id,label,w,mark,sig)
  local t=self.turns[pid]
  if not t or t.attemptedD or not mark:match("^C[1-9]%d*$") or #mark>10 then return end
  local item=singleInput(sig,label)
  if not item then return end
  local e={pid=pid,id=id,turn=t,mark=mark,sig=sig,w=w,item=item,at=c.api.now()}
  local state=stillSame(self,c,e)
  if not state then return end
  if state=="free" and not c.held and t.released then return true end
  if t.released or c.held~=pid or state~="same" and state~="free" or self.removal then return end
  e.dropped=state=="free"
  t.attemptedD,self.removal=true,e
  D.event("cargo","delete",D.ref(id),D.ref(pid),D.ref(mark),4,0)
  self:notice(c,"recycler removal waiting for release",pid)
end
function M:retryRemoval(c,now)
  local e=self.removal
  if not e then return end
  local pid=e.pid
  if not e.turn.released and now<(e.poll or 0) then return end
  e.poll=now+.04
  local state=now>=e.at and now-e.at<=TTL and stillSame(self,c,e)
  if state=="same" and not e.dropped and not e.turn.released and c.held==pid then return end
  if state=="free" and not e.turn.released and c.held==pid then e.dropped=true;return end
  self.removal=nil
  D.event("cargo","delete",D.ref(e.id),D.ref(pid),D.ref(e.mark),
    state=="free" and e.turn.released and not c.held and 5 or 6,elapsed(now,e.at))
  if state=="free" and e.turn.released and not c.held then
    -- Dispatch through the ordinary deletion checks, including label,
    -- current native handle, occupancy, stamp and lifecycle state.
    local stamp=self:raw(c,pid)
    c:receive("D\t"..e.id.."\t"..e.item..(stamp and "\t"..stamp or ""))
    if c.tomb[e.id] then self:notice(c,"recycler removal after release",pid);return end
  end
  self:notice(c,"recycler removal cancelled",pid)
  if e.contested then self:deleteConflict(c,pid) end
end

-- U = exact independent persistent ID, N = existing tagged replica pair.
-- Prior startup or level scans are useful for local registration, but
-- cannot distinguish equal items allocated under the same runtime ID.
local function compatible(a,b)
  if type(a)~="string" or type(b)~="string" then return false end
  if a:sub(1,1)=="U" or b:sub(1,1)=="U" then
    -- A saved actor normally carries a second independent 64-bit ID.
    -- Both peers read both exact IDs from their own native component.
    return a==b and a:match("^U%-?%d+$") and M.validId(a:sub(2))
  end
  return a=="N" and b=="N"
end
local function proof(self,c,pid,id,a)
  if not current(c,pid,a) or c.remoteQ[id] then return end
  local basis
  if c.l2n[pid] or c.n2l[id] then
    if not self:known(c,pid,id) then return end
    basis="N"
  elseif pid==id and not c.localBirth[pid] and c.api.itemBasis then
    basis=c.api.itemBasis(a,pid)
    if not basis or basis:sub(1,1)~="U" or self.identity[pid]~=basis then return end
  end
  if not basis then return end
  local s=signature(c.api.describe(a))
  if s and current(c,pid,a) then return basis,s end
end

local function verified(self,c,pid,a,basis)
  if basis~="N" and not c.seen[pid] then
    -- Only this item may pass build_view's native transition check.
    -- In particular do not advance the baseline of the whole ID group.
    self.late[pid],c.seen[pid]=a,true
    self:notice(c,"late verified",pid)
  end
end

local function clearMotion(self,c,pid)
  self.follow[pid],self.localUntil[pid],self.sent[pid],self.anchor[pid],c.trail[pid]=nil,nil,nil,nil,nil
end

-- Never release a native hand or drive the actor while it is still in
-- that hand. The guest yields its write lease until it physically lets go.
local function yieldToHost(self,c,pid,mark)
  if c.tag~="C" then return end
  if self:occupied(c,pid,c.items[pid]) then self.yielding[pid]=mark or self.yielding[pid] or true end
  local t=self.turns[pid]
  D.event("cargo","priority",D.ref(c.l2n[pid] or pid),D.ref(pid),mark and D.ref(mark) or 0,
    t and D.ref(t.mark) or 0,mark and 4 or 5)
  clearMotion(self,c,pid)
  self.turns[pid]=nil
  self:notice(c,"simultaneous grip, host wins",pid)
end

local function peerLive(e,now)
  return e and not e.done and now>=e.at and now-e.at<.85
end

function M:unheld(c,pid)
  local turn=self.turns[pid]
  if turn then turn.released=true end
  local mark=self.yielding[pid]
  if turn or mark then
    local ms=turn and elapsed(turn.last,turn.started) or 0
    D.event("cargo","release",D.ref(c.l2n[pid] or pid),D.ref(pid),turn and D.ref(turn.mark)
      or type(mark)=="string" and D.ref(mark) or 0,mark and 2 or turn.ack and 1 or 0,
      turn and turn.observed and 1 or 0,ms)
    if turn then D.sample("cargo","grip_ms",ms) end
  end
  self.yielding[pid]=nil
  local w=worldId(c)
  if w and type(mark)=="string" then
    local h=self.incoming[pid]
    if h and h.mark==mark then h.released,h.intakeAt=true,nil end
    local blocked=h and h.blockedPier
    if blocked and blocked.ready and h.w==w and h.id==pid and h.mark==mark and h.liveLoose
        and c.tag=="C" and current(c,pid,h.a) and self:known(c,pid,pid) then
      -- While the guest held this item, the host's entire motion tail
      -- could end. Discard the stale target and request a current pose.
      blocked.asked=c.api.now()
      h.done=true
      self:drop(pid)
    end
    -- A long local hold can outlive the host's motion tail. Ask only the
    -- winning live actor for a new sample, never replay an old grip.
    c:send("m7","R",w,mark,c:net(pid))
  end
end

function M:publish(c,pid,h,id,rec,now)
  if c.api.cargoWorld and (self.offers[id] or small(self.offers)) then
    local w=worldId(c)
    self.offers[id]={pid=pid,a=h,sig=signature(rec),w=w,at=now+.8,limit=w and now+35 or nil,n=0}
  end
  self.deck:birth(c,id,pid,h,rec,true)
  local item,n=M.traceItem(rec.items)
  D.event("cargo","map",D.ref(id),D.ref(pid),1,item,n,c.connected and 1 or 0)
  c:sendSpawn(id,rec)
  if c.connected and c.api.itemPublished then c.api.itemPublished(pid,h,id,rec) end
end
function M:ackSpawn(c,id)
  local w=worldId(c)
  local pid=c.n2l[id]
  if w and pid and self:known(c,pid,id) and current(c,pid,c.items[pid]) then c:send("m7","N",w,id) end
end

-- The guest cannot replay a host snapshot. Retry only a bounded set of
-- original N offers whose native handles and contents have not changed.
function M:retryOffers(c,now)
  if not next(self.offers) or now<(self.offerAt or 0) then return end
  self.offerAt=now+.1
  local w=worldId(c)
  local count=0
  for id,e in pairs(self.offers) do
    if e.limit and now>e.limit or e.n>=9 or w and e.w and w~=e.w or not self:known(c,e.pid,id)
        or not rawequal(c.items[e.pid],e.a) then
      self.offers[id]=nil
      self:notice(c,"N retry stopped",id)
    elseif w and now>=e.at and count<4 then
      count=count+1
      local first=not e.w
      if first then e.limit=now+35 end
      e.w,e.n,e.at=w,e.n+1,now+math.min(5,.9*(e.n+1))
      local r=current(c,e.pid,e.a) and c.api.describe(e.a)
      if r and e.sig and signature(r)==e.sig then
        if first then self.deck:birth(c,id,e.pid,e.a,r,true) end
        D.add("cargo","spawn_retry")
        c:sendSpawn(id,r)
        if first and c.api.itemPublished then c.api.itemPublished(e.pid,e.a,id,r) end
      end
    end
  end
end

-- Keep only the newest M for a given network id. A missing actor is not an
-- instruction to create one. Only N may create an item.
function M:drop(id)
  if self.waiting[id] then self.waiting[id] = nil; self.count = self.count - 1 end
end

function M:forget(c, pid)
  if self.removal and self.removal.pid==pid then self.removal=nil end
  if self.pierWatch then self.pierWatch[pid]=nil end
  if self.support then self.support[pid]=nil end
  local id=c:net(pid)
  self.deck:forget(id)
  self:drop(id)
  self.offers[id],self.turns[pid],self.incoming[pid],self.yielding[pid],self.deferred[pid]=nil,nil,nil,nil,nil
  if self.late[pid] then self.late[pid],c.seen[pid]=nil,nil end
  self.grips[pid]=nil
  self.follow[pid]=nil
  self.localUntil[pid], self.sent[pid], self.touched[pid], c.trail[pid], self.anchor[pid] = nil, nil, nil, nil, nil
  if c.remoteT then c.remoteT[pid] = nil end
end

function M:offline()
  self.removal,self.connection=nil,self.connection+1
  self.support,self.supportAt,self.supportNote=nil,nil,nil
  self.pierWatch=nil
  self.deck:offline()
  self.turns,self.incoming,self.yielding={},{},{}
  self.grips,self.follow={},{}
  self.waiting, self.count, self.localUntil, self.sent, self.anchor = {}, 0, {}, {}, {}
  self.intake,self.sweepAt=nil,nil
end

-- Ship motion is independent on the two PCs. A player standing on the pier
-- can drop cargo onto the deck, and a player on deck can throw it ashore.
-- Only infer a frame within the observed primary barge's deck envelope.
function M.inBarge(x,y,z)
  return math.abs(x) <= 2100 and math.abs(y) <= 690 and z >= -330 and z <= 840
end

local function send(c, id, r, held, kind, mark)
  -- Attachment is meaningful only during a deliberate hand-off. Drift and
  -- bobbing can never be mistaken for permission to detach a mounted object.
  local binding = (held or kind) and r.binding
  if not mark and c.api.cargoWorld and id:match("^%-?%d+$") then
    mark=c.cargo:raw(c,id)
    if not mark then return end
  end
  if not held and binding=="V" and kind=="release" and r.f=="BP_Boat_Barge_C" and r.weld then
    local function deg(n)return string.format("%.2f",n)end
    c:send("M",id,r.x,r.y,r.z,r.p,r.w,r.r,r.f,"0",kind,binding,deg(r.weld.p),deg(r.weld.w),deg(r.weld.r),mark)
  elseif binding and (not held or binding=="L") then
    c:send("M", id, r.x, r.y, r.z, r.p, r.w, r.r, r.f or "", held and "1" or "0", kind or "", binding,mark)
  else
    c:send("M", id, r.x, r.y, r.z, r.p, r.w, r.r, r.f or "", held and "1" or "0", kind or (mark and ""),mark)
  end
end

function M:grab(c, pid, now, observed)
  if c.api.cargoWorld and c.items[pid] then
    self.deck:forget(c:net(pid))
    if self.blocked[pid] or self.yielding[pid] then return end
    local e=self.incoming[pid]
    if peerLive(e,now) then
      if c.tag=="C" then yieldToHost(self,c,pid,e.mark);return end
      if worldId(c)==e.w then c:send("m7","B",e.w,e.mark,e.id) end
      D.event("cargo","priority",D.ref(e.id),D.ref(pid),D.ref(e.mark),0,3)
      self:notice(c,"simultaneous grip, host wins",pid)
    end
    self.incoming[pid]=nil
    if self.support then self.support[pid]=nil end
    local t=self.turns[pid]
    if not t or t.released then
      self.serial=self.serial+1
      t={a=c.items[pid],mark=c.tag..self.serial,at=now,started=now,observed=observed}
      self.turns[pid]=t
      D.event("cargo","grip",D.ref(c.l2n[pid] or pid),D.ref(pid),D.ref(t.mark),
        observed and 1 or 0,c.newQ[pid] and 1 or c.l2n[pid] and 2 or c.seen[pid] and 3 or 0)
    end
    t.last=now
    if c.newQ[pid] and not t.observed then
      local r=c.api.pose(t.a)
      if r and r.binding=="L" then t.observed=true end
    end
  end
  self.follow[pid]=nil
  self.localUntil[pid], c.trail[pid], self.anchor[pid] = now + 8, now + 8, nil
  return true
end

-- Match one physical hand event, in a verified world, to a particular
-- native body on each side. Neither an offer nor its ACK creates anything.
-- The first M is sampled after confirmation, not replayed from an old pose.
local function authorize(self,c,pid,r,now,held)
  local w,t,id=worldId(c),self.turns[pid],c:net(pid)
  if not w or not t or self.yielding[pid] or not current(c,pid,t.a) then return end
  if t.w and t.w~=w then return end
  if held and r.binding=="L" then t.observed=true end
  if t.id and t.id~=id then
    -- A verified save replay may have linked this exact actor to an N.
    -- The old raw claim cannot authorize the new key.
    self.serial=self.serial+1
    D.event("cargo","rekey",D.ref(id),D.ref(pid),D.ref(c.tag..self.serial),D.ref(t.id),D.ref(t.mark))
    t.observed=t.observed or t.loose=="L"
    t.mark,t.ack,t.id,t.sig,t.at,t.tries=c.tag..self.serial,nil,nil,nil,now,0
  end
  if t.ack then return t.mark end
  if now<t.at then return end
  if not held and now-t.last>TTL then clearMotion(self,c,pid);return end
  t.tries=(t.tries or 0)+1
  t.at=now+math.min(1.5,t.tries*.22)
  local basis,sig=proof(self,c,pid,id,t.a)
  if not basis or t.sig and t.sig~=sig then self:notice(c,"grab identity unavailable",pid);return end
  if not t.id then
    t.w,t.id,t.sig,t.basis=w,id,sig,basis
    t.loose=(t.observed or held and r.binding=="L") and "L" or "-"
    claim(id,pid,t.mark,1,basis,sig,t.loose)
  end
  if t.basis~=basis then return end
  if t.tries==4 then self:notice(c,"grab awaiting peer",pid,sig:match("^([^|]+)")) end
  if t.tries>1 then D.add("cargo","grant_retry") end
  c:send("m7","G",w,t.mark,id,basis,sig,t.loose)
end

-- An early throw can be over and the body already back on the static
-- world before a connection exists. An unbound M alone says nothing
-- about that parent. P corroborates the immediately preceding release
-- from the same turn. It supplies no pose, key mapping or detach right.
local function pierSample(self,c,pid,h)
  if not c.api.cargoPier or not h or h.id~=pid or h.w~=worldId(c) or h.loose~="L"
      or self.yielding[pid] or self:occupied(c,pid,h.a) or not self:known(c,pid,pid)
      or not h.basis or h.basis~=self:raw(c,pid) then return end
  local item=singleInput(h.sig)
  if not item then return end
  local basis,sig=proof(self,c,pid,pid,h.a)
  if basis==h.basis and sig==h.sig then return c.api.cargoPier(h.a,pid,item) end
end
local function angle(a,b)return math.abs((a-b+180)%360-180) end
function M.pierMatch(a,b)
  return a and b and (a.x-b.x)^2+(a.y-b.y)^2+(a.z-b.z)^2<.18^2
    and angle(a.p,b.p)<.18 and angle(a.w,b.w)<.18 and angle(a.r,b.r)<.18
end
local function sameWaiting(q,v)
  return q and q.anchor and q.anchor==v.anchor and q.body==v.body and q.flags==v.flags and M.pierMatch(q,v)
end

-- An item on the lip of the barge can be welded to the vessel in one
-- simulation and to the pier in the other. Watch only one real, live
-- release. J is a warning about a mount, never a placement instruction.
local function watchSupport(self,c,pid,h,r,source,now)
  if not c.api.cargoSupport or not h or not h.liveLoose or h.supportEnded or h.loose~="L"
      or h.id~=pid or h.basis~=self:raw(c,pid) or not h.basis or not singleInput(h.sig)
      or r.f and r.f~="BP_Boat_Barge_C" then return end
  local e=self.support and self.support[pid]
  if not e or e.h~=h then
    self.support=self.support or {}
    if not small(self.support) then h.supportEnded=true;return end
    e={h=h,pid=pid,source=source,at=now,due=now+.13,n=0}
    self.support[pid]=e
  end
  -- A falling body may have either parent on the following frame.
  -- A missing wire binding triggers only observation, never a verdict.
  if r.binding~="L" then e.released=true end
end
local function supportTurn(self,c,e,now)
  local h,pid=e.h,e.pid
  if now<e.at or now-e.at>TTL or h.w~=worldId(c) or h.id~=pid or h.supportEnded
      or not rawequal(c.items[pid],h.a) or self.yielding[pid] or c:net(pid)~=pid or c.remoteQ[pid]
      or self:raw(c,pid)~=h.basis or not self:known(c,pid,pid) then return false end
  if e.source then return h.ack and h.released and self.turns[pid]==h and not self.incoming[pid] end
  return h.done and h.peer==h.basis and self.incoming[pid]==h and not self.turns[pid]
end
local function supportControl(self,c,pid,id,w,mark,f,now)
  local e=self.support and self.support[pid]
  if not e or #f~=9 or id~=pid or e.h.mark~=mark or e.h.w~=w or e.h.basis~=f[6]
      or f[7]~="V" and f[7]~="P" or not f[8]:match("^%d%d?%d?$") or not f[9]:match("^[1-3]$")
      or not supportTurn(self,c,e,now) then return end
  local flags,n=tonumber(f[8]),tonumber(f[9])
  if flags>255 or tostring(flags)~=f[8] or n<=(e.seen or 0) then return end
  if e.seen and (e.peer~=f[7] or e.flags~=flags) then return end
  e.seen,e.peer,e.flags=n,f[7],flags
  if e.first and now-e.first>=.055 and now-e.first<=2 then e.confirmed=now end
  e.first=e.first or now
  e.due=math.min(e.due,math.max(now,e.poll or now))
end
local function inspectSupport(self,c,e,now)
  local h,pid=e.h,e.pid
  if self:occupied(c,pid,h.a) then return true end
  if not current(c,pid,h.a) then return true end
  local q=c.api.cargoSupport(h.a,pid,singleInput(h.sig))
  e.poll,e.due=now+.14,now+.14
  if not q or not q.anchor or not q.body or not q.flags or q.support~="P" and q.support~="V" then
    if e.sample then return true end
    e.due=now+.24
    return
  end
  local basis,sig=proof(self,c,pid,pid,h.a)
  if basis~=h.basis or sig~=h.sig then return true end
  if not e.sample then e.sample,e.since=q,now;return end
  if q.support~=e.sample.support or not sameWaiting(q,e.sample) then
    -- A legitimate pier adjustment can change the pose before the
    -- diagnostic has been sent. Never corroborate across this change.
    if e.n>0 or q.body~=e.sample.body or q.anchor~=e.sample.anchor or q.flags~=e.sample.flags then return true end
    e.sample,e.since=q,now
    return
  end
  if not e.released or now-e.since<.12 then return end
  if q.support=="P" and e.peer~="V" then e.due=now+TTL;return end
  if e.flags and e.flags~=q.flags then return true end
  if e.n<3 and now>=(e.nextSend or 0) then
    e.n,e.nextSend=e.n+1,now+.21
    c:send("m7","J",h.w,h.mark,pid,h.basis,q.support,q.flags,e.n)
  end
  if not e.confirmed or now-e.confirmed>1.5 or e.n<2 then
    if e.n==3 then e.due=now+TTL end
    return
  end
  if e.peer~=q.support and not h.supportConflict then
    -- Only close corrections belonging to this exact release. Do not
    -- touch the body, cancel the native grip or block the next pickup.
    h.supportConflict,h.pierDone=true,true
    D.event("cargo","support",D.ref(h.id),D.ref(pid),D.ref(h.mark),3,
      q.support=="V" and 2 or 1,e.peer=="V" and 2 or 1)
    if e.source then clearMotion(self,c,pid) end
    self.deck:forget(pid)
    if not self.supportNote or now>=self.supportNote then
      self.supportNote=now+4
      if c.api.log then
        c.api.log("cargo7 support mismatch local="..(q.support=="V" and "barge" or "pier")..
          " Предмет закрепился на барже у одного игрока и на причале у другого. До отплытия хосту нужно взять предмет и положить его ближе к центру палубы или дальше от края причала.")
      end
    end
  end
  return e.n==3
end
local function checkSupports(self,c,now)
  if not self.support or now<(self.supportAt or 0) then return end
  self.supportAt=now+.06
  local tasks={}
  for pid,e in pairs(self.support) do
    if not supportTurn(self,c,e,now) then
      self.support[pid],e.h.supportEnded=nil,true
    elseif now>=e.due then tasks[#tasks+1]=e end
  end
  if #tasks>4 then table.sort(tasks,function(a,b)return a.due<b.due end) end
  for i=1,math.min(4,#tasks)do
    local e=tasks[i]
    if inspectSupport(self,c,e,now) then self.support[e.pid],e.h.supportEnded=nil,true end
  end
  if not next(self.support) then self.support=nil end
end
local function offerPier(self,c,pid,h,r,now,late)
  if not c.api.cargoPier or not h or not h.observed or not h.ack or not h.released
      or h.id~=pid or h.loose~="L" or h.basis=="N" or h.pierDone or h.pierCount==8
      or now<h.last or now-h.last>TTL or now<(h.nextPier or 0) then return end
  h.nextPier=now+.13
  local q=pierSample(self,c,pid,h)
  if h.pierWait and not sameWaiting(q,h.pierWait) then
    h.pierDone=true
    self:notice(c,"static release changed",pid)
    return
  end
  if q and q.pending and q.anchor and M.pierMatch(q,r) and not h.pierSource then
    if not h.pierWait then
      self.pierWatch=self.pierWatch or {}
      if small(self.pierWatch) then
        h.pierWait,h.waitUntil=q,math.min(now+4.5,h.last+TTL)
        self.pierWatch[pid]=h
      end
    end
    h.pierMissing=true
    return
  end
  if not q or not q.fixture or not q.flags or not M.pierMatch(q,r) then
    h.pierMissing,h.pierSource=singleInput(h.sig)~=nil,nil
    return
  end
  h.pierMissing=nil
  local first=h.pierSource
  if not first then h.pierSource=q;return end
  if first.fixture~=q.fixture or first.body~=q.body or first.flags~=q.flags or not M.pierMatch(first,q) then
    h.pierDone=true
    self:notice(c,"static release changed",pid)
    return
  end
  h.pierCount=(h.pierCount or 0)+1
  h.pierSent=now
  if h.pierCount==1 then D.event("cargo","support",D.ref(pid),D.ref(pid),D.ref(h.mark),4,1,late and 1 or 0) end
  if late then send(c,pid,r,false,"release",h.mark) end
  c:send("m7","P",h.w,h.mark,pid,h.pierCount,q.flags)
end
-- Do not extend the general movement stream or reuse a cached pose.
-- Only poll an observed temporary attachment, and re-read a fresh M
-- after the extra children are gone and the same body has settled.
local function pollPier(self,c,now)
  if not self.pierWatch then return end
  local due={}
  for pid,h in pairs(self.pierWatch) do
    if h~=self.turns[pid] or h.pierDone or h.pierCount==8 or h.w~=worldId(c)
        or self.incoming[pid] or self.yielding[pid] or now<h.last or now>h.waitUntil then
      self.pierWatch[pid]=nil
    elseif not c.trail[pid] and now>=h.nextPier then due[#due+1]=h end
  end
  if not next(self.pierWatch) then self.pierWatch=nil end
  if #due>4 then table.sort(due,function(a,b)return a.nextPier<b.nextPier end) end
  for i=1,math.min(#due,4) do
    local h=due[i]
    local pid=h.id
    local r=h==self.turns[pid] and current(c,pid,h.a) and not self:occupied(c,pid,h.a) and c.api.pose(h.a)
    if r and not r.f and not r.binding then offerPier(self,c,pid,h,r,now,true)
    else h.pierDone=true;self:notice(c,"static release changed",pid) end
  end
end
local function pierControl(self,c,pid,id,w,mark,op,f,now)
  local resample=op=="P" and #f==8 and f[8]=="R"
  if pid~=id or (not resample and #f~=7) or not f[6]:match("^[1-8]$") or not c.api.cargoPier
      or not f[7]:match("^%d%d?%d?$") then return end
  local n,flags=tonumber(f[6]),tonumber(f[7])
  if flags>255 or tostring(flags)~=f[7] then return end
  if op=="T" then
    local t=self.turns[pid]
    if t and t.mark==mark and t.id==id and t.w==w and t.pierCount and n<=t.pierCount
        and n>=2 and not t.pierDone and now>=t.pierSent and now-t.pierSent<=TTL and t.released
        and t.pierSource and flags==t.pierSource.flags and n>(t.pierReply or 0) then
      t.pierReply=n
      local sample=pierSample(self,c,pid,t)
      if sample and sample.fixture and M.pierMatch(sample,t.pierSource) and sample.fixture==t.pierSource.fixture
          and sample.body==t.pierSource.body and flags==sample.flags and flags==t.pierSource.flags then
        t.pierDone,t.supportEnded=true,true
        D.event("cargo","support",D.ref(id),D.ref(pid),D.ref(mark),6,1,n)
        self:notice(c,"static release confirmed",id)
      end
    end
    return
  end
  local h=self.incoming[pid]
  if not h or h.mark~=mark or h.w~=w or h.id~=id or h.peer~=h.basis or self.turns[pid]
      or h.pierDone or not c.api.placePier or h.basis~=self:raw(c,pid) then return end
  local blocked=h.blockedPier
  if resample then
    if c.tag=="C" and blocked and not blocked.replied and blocked.asked and blocked.fresh and now>=blocked.asked
        and now-blocked.asked<=1.5 and now-blocked.sampleAt<=.35 and flags==blocked.flags and n>=blocked.n
        and not self.yielding[pid] and not h.pierCheck then
      blocked.replied=true
      if not current(c,pid,h.a) or self:occupied(c,pid,h.a) then return end
      h.pierSince,h.pierCount,h.blockedPier=now,n,nil
      h.pierCheck={at=now,goal=blocked.fresh,flags=flags,ready=true}
    end
    return
  end
  if c.tag=="C" and self.yielding[pid]==mark and h.liveLoose and not h.done then
    local waiting=self.waiting[id]
    local r=waiting and waiting.pose
    if not r or r.mark~=mark or not r.handRelease or r.f or r.binding or now-waiting.at>.35 then return end
    if not blocked then
      h.blockedPier={goal=r,flags=flags,at=waiting.at,n=n}
    elseif n>blocked.n and waiting.at-blocked.at>=.055 and waiting.at-blocked.at<=1.5
        and flags==blocked.flags and M.pierMatch(r,blocked.goal) then
      blocked.ready,blocked.n=true,n
    end
    return
  end
  if not h.done or not h.pierSince or not h.pierGoal
      or n<=(h.pierCount or 0) or now<h.at or now-h.at>.35 or now-h.pierSince>TTL then return end
  local goal=h.pierGoal
  h.pierCount,h.pierGoal=n,nil
  local check=h.pierCheck
  if not check then
    h.pierCheck={at=now,goal=goal,flags=flags}
  elseif check.flags~=flags or not M.pierMatch(check.goal,goal) then
    h.pierDone=true
    self:notice(c,"static release refused",id)
  elseif now-check.at>=.055 and now-check.at<=1.5 then
    check.ready=true
  end
end

-- The receiving physics body may settle several seconds later. Wait for
-- its own attachment, then sample twice without driving its loose motion.
-- A fresh hand or a new session discards the entire incoming turn.
local function settlePier(self,c,pid,h,check,now)
  local function refuse(reason)
    h.pierDone=true
    self:notice(c,reason or "static release refused",pid)
  end
  if now-check.at>7 or now<h.at or self.turns[pid] or self.localUntil[pid] or not check.ready and now-check.at>1.5 then
    return refuse("static release expired")
  end
  if not check.ready or now<(check.poll or 0) then return end
  check.poll=now+.13
  local goal,q=check.goal,pierSample(self,c,pid,h)
  if not q or not q.body or check.body and check.body~=q.body or check.flags~=q.flags then return refuse() end
  check.body=q.body
  if check.transition and not sameWaiting(q,check.transition) then return refuse() end
  if q.pending and q.anchor and not check.before then
    check.transition=check.transition or q
    return
  end
  if not q.fixture and q.loose and not check.before then return end
  if not q.fixture or (q.x-goal.x)^2+(q.y-goal.y)^2+(q.z-goal.z)^2>360^2
      or math.abs(q.z-goal.z)>95 then return refuse() end
  if not check.before then check.before,check.transition=q,nil;return end
  if q.fixture~=check.before.fixture then return refuse() end
  if M.pierMatch(q,goal) then
    h.pierDone,h.supportEnded=true,true
    D.event("cargo","support",D.ref(h.id),D.ref(pid),D.ref(h.mark),5,1,h.pierCount or 0)
    c:send("m7","T",h.w,h.mark,pid,h.pierCount,q.flags)
    self:notice(c,"static release verified",pid)
  elseif not check.placed and M.pierMatch(q,check.before) then
    check.placed=true
    if not c.api.placePier(h.a,pid,check,h) then return refuse() end
  else return refuse() end
end

function M:control(c,f)
  local op,w,mark,id=f[2],worldId(c),f[4],f[5]
  if not w or w~=f[3] or not mark then return end
  if op=="X" then
    if c.tag~="H" or c.itemBreaks==0 or #f~=6 or not M.validId(mark) or #f[6]>400 or f[6]:find("[%c]") then return end
    local pid=c:loc(mark)
    local a=c.items[pid]
    if a and self:known(c,pid,mark) and (pid==mark and self:raw(c,pid)==f[5] or pid~=mark and f[5]=="N")
        and c:allow("m7X",16) and current(c,pid,a) and (f[6]=="" or c.api.label(a)==f[6]) then
      self:deleteConflict(c,pid)
    end
    return
  end
  if op=="W" or op=="K" then return self.deck:control(c,f,w) end
  if op=="N" then
    local e=self.offers[mark]
    if #f==4 then
      if e and e.w==w and self:known(c,e.pid,mark) then
        self.offers[mark]=nil
        D.event("cargo","mapped",D.ref(mark),D.ref(e.pid),e.n)
      end
      self.deck:ready(c,mark,w)
    end
    return
  end
  if #mark>10 or not mark:match("^[HC][1-9]%d*$") or not M.validId(id) then return end
  local pid,now=c:loc(id),c.api.now()
  if op=="Y" then
    local h=self.incoming[pid]
    if #f==6 and c.tag=="C" and h and h.gripProof and not h.released and not h.attemptedD
        and not h.intakeAt and h.id==id and h.w==w and h.mark==mark and h.sig==f[6]
        and self.yielding[pid]==mark and h.seenLoose and now>=h.seenLoose and now-h.seenLoose<2 then
      h.intakeAt=now
      D.event("cargo","intake",D.ref(id),D.ref(pid),D.ref(mark),2)
    end
    return
  end
  if op=="J" then return supportControl(self,c,pid,id,w,mark,f,now) end
  if op=="P" or op=="T" then return pierControl(self,c,pid,id,w,mark,op,f,now) end
  local a,t=c.items[pid],self.turns[pid]
  if op=="G" then
    if #f~=8 or mark:sub(1,1)==c.tag or #f[6]>21 or #f[7]>3800 or (f[8]~="L" and f[8]~="-") then return end
    if not self.intake or now>=self.intake.untilT then self.intake={n=0,untilT=now+.25} end
    if self.intake.n>=10 then self:notice(c,"grab request rate",pid,nil,mark);return end
    self.intake.n=self.intake.n+1
    if not a and pid==id and c.api.lookupItem and id:match("^%-?%d+$") then
      c.api.lookupItem(pid)
      a=c.items[pid]
    end
    if not a or c:net(pid)~=id then
      local kind=f[7]:match("%.([%w_]+)|")
      if kind~="BP_DynamicMeshActor_C" and kind~="BP_PartsBox_C" then kind=nil end
      self:notice(c,"peer actor not registered",id,kind,mark)
      return
    end
    local seq=tonumber(mark:sub(2))
    local old=self.incoming[pid]
    if seq<=(self.previous[pid] or 0) then
      if old and old.mark==mark and old.id==id and old.w==w and old.sig==f[7] and old.peer==f[6]
          and old.loose==f[8] and not old.moved and current(c,pid,old.a) and now>=old.retry then
        old.at,old.retry=now,now+.2
        D.add("cargo","grant_replay")
        c:send("m7","A",w,mark,id,old.basis,old.sig)
      end
      return
    end
    if not old and not small(self.incoming) then self:notice(c,"too many grips",pid,nil,mark);return end
    local basis,sig=proof(self,c,pid,id,a)
    if not compatible(basis,f[6]) or sig~=f[7] then
      self:notice(c,"peer identity mismatch",pid,sig and sig:match("^([^|]+)"),mark,sig)
      return
    end
    local busy=self:occupied(c,pid,a)
    if c.tag=="H" and not busy and not t and c.api.cargoPending and c.api.cargoPending(a,pid,sig,now) then
      -- Network receive may run immediately before the local pre-scan
      -- witness is checked. Leave the guest free to retry that same G.
      return
    end
    self.previous[pid]=seq
    self.deck:forget(id)
    -- Both hands may have released before the grants cross. Keep the
    -- pending host request for this exact object; otherwise each grant
    -- would cancel the other's pending turn and neither pose follows.
    local crossed=t and t.released and t.observed and not t.ack and rawequal(t.a,a)
      and self.localUntil[pid] and now>=t.last and now-t.last<=TTL
      and (not t.id and now-t.last<=.5 or t.id==id and t.w==w and t.basis==basis and t.sig==sig)
    if c.tag=="H" and (busy or crossed) then
      D.event("cargo","priority",D.ref(id),D.ref(pid),D.ref(mark),t and D.ref(t.mark) or 0,busy and 1 or 2)
      c:send("m7","B",w,mark,id)
      self:notice(c,"simultaneous grip, host wins",pid)
      return
    end
    if c.tag=="C" and busy then yieldToHost(self,c,pid,mark)
    else clearMotion(self,c,pid);self.turns[pid]=nil end
    self:drop(id)
    verified(self,c,pid,a,basis)
    self.incoming[pid]={mark=mark,w=w,id=id,a=a,at=now,retry=now+.2,basis=basis,peer=f[6],sig=sig,loose=f[8]}
    claim(id,pid,mark,2,basis,sig,f[8])
    c:send("m7","A",w,mark,id,basis,sig)
    return
  end
  if not t or t.mark~=mark or t.id~=id or t.w~=w then return end
  if t.supportConflict then return end
  if op=="B" and #f==5 and c.tag=="C" and current(c,pid,t.a) then yieldToHost(self,c,pid);return end
  if op=="R" and #f==5 and c.tag=="H" and t.ack and not t.requested
      and now>=t.started and now-t.started<=180 and self:known(c,pid,id) then
    t.requested=true
    D.event("cargo","resample",D.ref(id),D.ref(pid),D.ref(mark))
    local basis,sig=proof(self,c,pid,id,t.a)
    if not basis or basis~=t.basis or sig~=t.sig or self:occupied(c,pid,t.a) then return end
    local r=c.api.pose(t.a)
    if r then send(c,id,r,false,"snapshot") end
    if r and not r.f and not r.binding and t.released and t.liveLoose and t.pierSource
        and t.pierCount and t.pierCount>=2 and (not t.pierDone or t.pierExpired) then
      local q=pierSample(self,c,pid,t)
      if q and q.fixture and q.fixture==t.pierSource.fixture and q.body==t.pierSource.body
          and q.flags==t.pierSource.flags and M.pierMatch(q,r) and M.pierMatch(q,t.pierSource) then
        t.pierSent,t.pierDone,t.pierReply,t.pierExpired=now,nil,nil,nil
        c:send("m7","P",w,mark,id,t.pierCount,q.flags,"R")
      end
    end
    return
  end
  if op~="A" or #f~=7 or t.ack or not compatible(t.basis,f[6]) or f[7]~=t.sig then return end
  local basis,sig=proof(self,c,pid,id,t.a)
  if basis~=t.basis or t.sig~=sig then return end
  verified(self,c,pid,t.a,basis)
  t.ack=true
  local ms=elapsed(now,t.started)
  D.event("cargo","grant",D.ref(id),D.ref(pid),D.ref(mark),t.released and 1 or 0,math.min(t.tries or 0,2147483647),ms)
  D.sample("cargo","grant_ms",ms)
end

-- Keep a local ordinal for the ordered, reliable hand stream. Both sides
-- must have seen a live loose grab and its explicit release before a new
-- fabricator adjustment can apply. A stale snapshot cannot finish a grip.
local function grip(self,c,pid,who,held,release,binding,now,mark)
  if who~="H" and who~="C" or not c.l2n or not (c.l2n[pid] or c.seen and c.seen[pid] and c:trusted(pid)) then return end
  local t=self.grips[pid]
  if held then
    if not t or t.done or t.expired or t.who~=who or mark and t.mark~=mark then
      local seq=t and t.seq+1 or 1
      t={seq=seq,who=who,mark=mark or who..seq}
      self.grips[pid]=t
    end
    if binding=="L" then t.loose,t.last=true,now end
  elseif release and t and t.who==who and t.loose and (not mark or mark==t.mark) then
    if now<t.last or now-t.last>.72 then
      -- A delayed release cannot reopen a completed hand-off.
      t.loose,t.done,t.expired=nil,nil,true
      return
    end
    t.done,t.last=now,now
    return t
  end
end

local function near(r, prev)
  return prev and r.f == prev.f and r.binding==prev.binding
    and math.abs(r.x - prev.x) + math.abs(r.y - prev.y) + math.abs(r.z - prev.z) < 2
    and math.abs((r.w - prev.w + 180) % 360 - 180) < 2
    and (r.f or (math.abs(r.p - prev.p) + math.abs(r.r - prev.r) < 3))
end

function M:transmit(c, pid, r, now)
  local held = c.held == pid
  local manual = self.localUntil[pid] and now <= self.localUntil[pid]
  local mark
  if c.api.cargoWorld and c.items[pid] then
    if self.blocked[pid] or self.yielding[pid] or not worldId(c) then return end
    if held or manual then
      mark=authorize(self,c,pid,r,now,held)
      if not mark then return end
      if self.turns[pid].supportConflict then return end
    elseif not self:known(c,pid,c:net(pid)) or self.deck:busy(c:net(pid)) or peerLive(self.incoming[pid],now)
        or not current(c,pid,c.items[pid]) then return end
  end
  if held or manual then self.touched[pid] = true end
  if held or manual then grip(self,c,pid,c.tag,held,manual,r.binding,now,mark) end
  if mark then
    local h=self.turns[pid]
    if held and r.binding=="L" then h.liveLoose=true
    elseif not held and r.weld and r.binding=="V" and r.f=="BP_Boat_Barge_C" then
      self.deck:release(c,pid,h,true,now)
    end
  end
  -- Continue a late deck roll at low rate. As soon as the native weld
  -- appears, return to full rate until the final pose has settled.
  local drift=self.follow[pid]
  if drift then
    -- A different ship is a different frame. Do not infer a deliberate
    -- hand-off from two unrelated deck positions or re-arm that watch.
    if not held and r.binding=="L" and r.f and drift.deck~=r.f then
      self.follow[pid],self.localUntil[pid],c.trail[pid]=nil,nil,nil
      self.sent[pid],self.anchor[pid]=nil,nil
      return
    end
    if manual and not held and r.binding=="L" and r.f then
      -- The deck can keep sliding under a box long after a normal drop.
      -- Measure progress in the barge frame. Small oscillations, heave and
      -- yaw alone cannot renew control. Never follow a jump or a stale pose.
      local d2=(r.x-drift.x)^2+(r.y-drift.y)^2
      if d2>=8^2 or now-drift.last>.7 then
        if d2<150^2 and now>=drift.last and now-drift.last<=.7 then
          drift.deadline=math.min(drift.limit,math.max(drift.deadline,now+14))
          c.trail[pid],self.localUntil[pid]=drift.deadline,drift.deadline
        end
        drift.x,drift.y=r.x,r.y
      end
      drift.last,drift.at=now,now+.23
    else
      self.follow[pid],self.anchor[pid]=nil,nil
      if manual and not held then
        local tail=math.min(drift.deadline,now+(r.binding=="V" and 1.5 or 4))
        c.trail[pid],self.localUntil[pid]=tail,tail
      end
    end
  end
  -- Suppress repeated automatic poses but stay under moveHeld's 0.5s timeout.
  local prev = self.sent[pid]
  if not manual and not held and prev and now - prev.t < 0.22 and near(r, prev) then return end
  self.sent[pid] = { t=now, f=r.f, binding=r.binding, x=r.x, y=r.y, z=r.z, p=r.p, w=r.w, r=r.r }
  send(c, c:net(pid), r, held, manual and not held and "release" or nil,mark)
  if mark then
    D.add("cargo","motion_tx")
    local h=self.turns[pid]
    if h and h.mark==mark then phase(h,h.id,pid,r,held,1) end
  end
  if mark and held and r.binding=="L" then self.turns[pid].sentLoose=now end
  if manual and not held then
    if mark then watchSupport(self,c,pid,self.turns[pid],r,true,now) end
    if mark and not r.f and not r.binding then offerPier(self,c,pid,self.turns[pid],r,now) end
    -- A loose item may slow down and start sliding again as the boat
    -- pitches. The ordinary eight seconds are not the end of that motion.
    if self.follow[pid] then return end
    local a = self.anchor[pid]
    local quiet=near(r,a) and now-a.t>=.8 and now>=self.localUntil[pid]-(c.movers[pid] and 3 or 6)
    if not near(r,a) then self.anchor[pid]=self.sent[pid] end
    if not drift and r.binding=="L" and r.f and (quiet or now>=self.localUntil[pid]-.5) then
      local count=0
      for _ in pairs(self.follow) do count=count+1 end
      if count<16 then
        local deadline=now+38
        self.follow[pid]={at=now+.23,deadline=deadline,limit=now+180,
          deck=r.f,x=r.x,y=r.y,last=now}
        self.localUntil[pid],c.trail[pid]=deadline,deadline
        return
      end
    end
    if quiet then
      c.trail[pid], self.localUntil[pid], self.anchor[pid], self.sent[pid] = nil, nil, nil, nil
    end
  end
end

function M:snapshot(c)
  if c.tag ~= "H" then return end
  for pid in pairs(self.touched) do
    local id, h = c:net(pid), c.items[pid] or c.movers[pid]
    local turn=self.turns[pid] or self.incoming[pid]
    if h and not (turn and turn.supportConflict) and not c.tomb[id] and not c.modTomb[id] and not c.endQ[pid] and not c.newQ[pid]
        and (not c.api.cargoWorld or not c.items[pid] or self:known(c,pid,id) and current(c,pid,h)) then
      local r = c.api.pose(h)
      if r then send(c, id, r, false, "snapshot") end
    end
  end
end

local function world(c, r)
  if not r.f then return r end
  if c.api.world then return c.api.world(r) end
end

-- Use the freshest target position AND orientation when an N has to wait
-- for streaming. Re-evaluate the deck transform at spawn time.
function M:prepare(c, id, spawn, now)
  local e = self.waiting[id]
  if not e then return true end
  if now > e.untilT then return false end
  local r = world(c, e.pose)
  if not r then return false end
  spawn.x, spawn.y, spawn.z = r.x, r.y, r.z
  spawn.p, spawn.w, spawn.r = r.p, r.w, r.r
  e.resolved = spawn
  return true
end

local function apply(self, c, id, r, now)
  local pid = c:loc(id)
  if c.tomb[id] or c.modTomb[id] or c.endQ[pid] or c.modEndQ[pid] then return true end
  if (c.l2n[pid] and c.l2n[pid] ~= id and not c.n2l[id]) or c.newQ[pid] then return true end
  if self.yielding[pid] and c.held==pid then return false end
  if c.held == pid and c.trail[pid] then return true end
  if not r.held and self.localUntil[pid] and now < self.localUntil[pid] then return true end
  local it = c.items[pid] or c.movers[pid]
  if not it or c.remoteQ[id] then return false end
  if not self:known(c,pid,id) then return true end
  local lease
  if c.items[pid] and c.api.cargoWorld then
    local w=worldId(c)
    if not w or not current(c,pid,it) then return true end
    if self.deck:busy(id) and not (r.held or r.handRelease) then return true end
    lease=self.incoming[pid]
    if lease and lease.supportConflict then return true end
    if self:occupied(c,pid,it) then
      -- A released host grip continues to send its settling trajectory
      -- for a few seconds. The next native guest hand can arrive between
      -- polls, just before that tail. It is a new hand, not a conflict.
      if c.tag=="C" and lease and lease.mark==r.mark and (not lease.done or self.yielding[pid]) then
        if not self.yielding[pid] then yieldToHost(self,c,pid,lease.mark) end
        return false
      end
      return true
    end
    if r.held or r.handRelease then
      if not lease or lease.w~=w or lease.mark~=r.mark or lease.id~=id
          or not rawequal(it,lease.a) or now-lease.at>TTL or r.held and lease.done then return true end
    elseif r.mark or peerLive(lease,now) or id==pid and (not r.stamp or self:raw(c,pid)~=r.stamp) then return true
    else
      local blocked=lease and lease.blockedPier
      if blocked then blocked.fresh=nil end
      if blocked and blocked.asked and r.released and not r.f and not r.binding and r.stamp==lease.basis
          and now>=blocked.asked and now-blocked.asked<=1.5 and M.pierMatch(r,blocked.goal) then
        blocked.fresh,blocked.sampleAt=r,now
      end
      lease=nil
    end
  elseif r.mark or r.stamp then return true end
  local target = world(c, r)
  if not target then return false end
  target.held, target.released, target.binding = r.held, r.released, r.binding
  target.handRelease=r.handRelease
  if lease then
    -- A rapid throw can finish before the G/A exchange. Release only the
    -- current pose. A recorded loose grab may free the pier fixture, but
    -- must not manufacture a live grip for a printer/deck adjustment.
    if r.handRelease and not lease.moved and lease.loose=="L" and now-lease.at<=2 then
      target.deferred=true
      lease.deferred=true
      self:notice(c,"deferred release",pid)
    end
    if r.handRelease and not lease.done and (lease.deferred or lease.liveLoose and now-lease.at<=.85) then
      lease.pierSince=now
    end
    if lease.pierSince and not lease.pierDone and c.api.cargoPier then
      if r.handRelease and not r.binding and not r.f then
        lease.pierGoal={x=r.x,y=r.y,z=r.z,p=r.p,w=r.w,r=r.r}
        if lease.pierCheck and not M.pierMatch(lease.pierGoal,lease.pierCheck.goal) then lease.pierDone=true end
      else
        lease.pierGoal=nil
        if lease.pierCheck or r.binding~="L" or r.f then lease.pierDone=true end
      end
    end
    lease.at,lease.moved,lease.done=now,true,r.handRelease
    if r.handRelease then watchSupport(self,c,pid,lease,r,false,now) end
    if r.handRelease and r.weld and r.binding=="V" and r.f=="BP_Boat_Barge_C" then
      self.deck:release(c,pid,lease,false,now)
    end
  end
  if r.held or r.handRelease then
    local token=grip(self,c,pid,c.tag=="C" and "H" or "C",r.held,r.handRelease,r.binding,now,r.mark)
    if r.weld and not (lease and lease.deferred) then
      if not token then return true end
      target.grip,target.weld=token,r.weld
    end
  end
  self.follow[pid]=nil
  if r.held or r.released then self.touched[pid] = true end
  self.localUntil[pid], self.sent[pid], c.trail[pid], self.anchor[pid] = nil, nil, nil, nil
  c.remoteT = c.remoteT or {}
  c.remoteT[pid] = now
  c.api.move(it, target)
  if lease then
    D.add("cargo","motion_apply")
    phase(lease,id,pid,r,r.held,2)
  end
  return true
end

function M:receive(c, id, r, kind)
  if #id > 400 or (r.f and #r.f > 200) or (kind == "snapshot" and c.tag ~= "C") then return end
  if r.held and kind and kind~="" then return end
  if c.api.cargoWorld and (r.mark or r.stamp or M.validId(id)) then
    if not worldId(c) then return end
    local pid=c:loc(id)
    local h=self.incoming[pid]
    if h and h.intakeClosed and h.id==id then return end
    if r.held or kind=="release" then
      if not r.mark or not h or h.mark~=r.mark or h.id~=id or r.held and h.done then
        D.add("cargo","motion_stale")
        return
      end
    elseif r.mark or id:match("^%-?%d+$") and not r.stamp
        or r.stamp and (not id:match("^%-?%d+$") or not M.validId(r.stamp:sub(2))) then return end
  end
  if r.binding then
    if r.binding~="L" and r.binding~="V" then return end
    if r.held and (kind~="" or r.binding~="L") then return end
    if not r.held and kind~="release" and kind~="snapshot" then return end
    if r.binding=="V" and not r.f then return end
    if r.f and (#r.f>100 or not r.f:match("^BP_Boat_[%w_]+_C$") or not M.inBarge(r.x,r.y,r.z)) then return end
  end
  local now = c.api.now()
  if r.mark and r.held and r.binding=="L" then
    local pid=c:loc(id)
    local h=self.incoming[pid]
    if h and h.mark==r.mark and h.id==id and h.w==worldId(c) and not h.done
        and now>=h.at and now-h.at<=TTL then
      h.liveLoose,h.seenLoose=true,now
      -- C can enter the grip just after the grant. Sample only the first
      -- live H movement while C yields. An observed release closes it.
      if c.tag=="C" and self.yielding[pid]==h.mark and not h.gripChecked and not h.released then
        h.gripChecked=true
        local item=singleInput(h.sig)
        if item and c.api.cargoRemoval and current(c,pid,h.a) and self:known(c,pid,id) then
          local state,token=c.api.cargoRemoval(h.a,pid,item)
          if state=="same" then h.gripProof,h.gripIdentity=token,self.identity[pid] end
        end
      end
    end
  end
  r.released = kind == "release" or kind == "snapshot"
  r.handRelease = kind == "release"
  if apply(self, c, id, r, now) then self:drop(id); return end
  if not self.waiting[id] then
    if self.count >= CAP then return end
    self.count = self.count + 1
    if r.mark then
      D.event("cargo","buffer",D.ref(id),D.ref(c.n2l[id] or id),D.ref(r.mark),r.held and 1 or 2,self.count)
    end
  end
  self.waiting[id] = { pose = r, untilT = now + TTL, at = now }
end

function M:retry(c, now)
  self:retryRemoval(c,now)
  checkDeletes(self,c,now)
  self:retryOffers(c,now)
  checkSupports(self,c,now)
  self.deck:tick(c,now)
  pollPier(self,c,now)
  -- Process eligible native reads in oldest-due order. A burst of
  -- corroborated releases must not scan every inventory in a frame.
  local due
  for _,h in pairs(self.incoming) do
    local e=h.pierCheck
    if e and not h.pierDone and now>=(e.poll or e.at) and (e.ready or now-e.at>1.5) then
      due=due or {}
      due[#due+1]=h
    end
  end
  if due then
    if #due>6 then
      table.sort(due,function(a,b)
        local x,y=a.pierCheck,b.pierCheck
        return (x.poll or x.at)<(y.poll or y.at)
      end)
    end
    for i=1,math.min(#due,6) do
      local h=due[i]
      if self.incoming[h.id]==h then settlePier(self,c,h.id,h,h.pierCheck,now) end
    end
  end
  if now>=(self.sweepAt or 0) then
    self.sweepAt=now+.5
    for pid,t in pairs(self.incoming) do
      if now-t.at>TTL and not self.yielding[pid] and not (t.pierCheck and not t.pierDone and now-t.pierCheck.at<=7)
          and not (t.blockedPier and t.blockedPier.asked and now-t.blockedPier.asked<=1.5) then
        self.incoming[pid]=nil
      end
    end
    for pid,t in pairs(self.turns) do
      if t.pierMissing and not t.pierSent and now>t.nextPier+.5 and not (self.pierWatch and self.pierWatch[pid]==t) then
        t.pierMissing=nil
        self:notice(c,"static release not verified",pid)
      end
      if t.pierSent and not t.pierDone and now-t.pierSent>TTL then
        t.pierDone,t.pierExpired=true,true
        self:notice(c,"static release not confirmed",pid)
      end
      if c.held~=pid and not c.trail[pid] and now-t.last>180 then self.turns[pid]=nil end
    end
  end
  if self.count == 0 or now < self.nextTry then return end
  self.nextTry = now + 0.1
  for id, e in pairs(self.waiting) do
    if now > e.untilT then
      -- Do not fall back to the stale original N location when the boat
      -- was never registered. A new N from the host can safely retry.
      if c.remoteQ[id] and c.remoteQ[id] ~= e.resolved then c.remoteQ[id] = nil end
      self:drop(id)
      self:notice(c,"expired movement, actor or deck unavailable",id)
    else
      -- Do not resume a stale grab after a streamed actor finally appears.
      if e.pose.held and now - e.at > 0.5 then e.pose.held, e.pose.released, e.pose.binding,e.pose.mark = false, true, nil,nil end
      if apply(self, c, id, e.pose, now) then self:drop(id) end
    end
  end
end

return M

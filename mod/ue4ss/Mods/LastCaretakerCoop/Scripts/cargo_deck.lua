-- The creator may finish the original placement of a new tagged body.
-- An accepted real grip may finish its own release, under a separate
-- token. Neither authority can be inferred from a passive pose.
-- This module never spawns, destroys, detaches or writes inventory data.
local Rot=require("rot")
local D={}
D.__index=D
local CAP,WINDOW,SAMPLES=96,32,18
local BARGE="BP_Boat_Barge_C"
local CLASS="/Game/Blueprints/BP_DynamicMeshActor.BP_DynamicMeshActor_C"

-- Keep creation bursts out of the grip trace. One W and one verified K
-- per release side suffice, even if the first reply is lost.
local observed
do
  local D=require("coop_diag")
  local seen=setmetatable({},{__mode="k"})
  function observed(e,t,stage)
    if seen[t]==stage then return end
    seen[t]=stage
    if e.hand then
      D.event("cargo","deck",D.ref(e.id),D.ref(e.pid),D.ref(e.hand.mark),stage,t.n,t.work or 0)
    elseif stage==3 or stage==4 then D.add("cargo","birth_weld") end
  end
end

function D.new(signature)
  return setmetatable({entries={},count=0,serial=0,signature=signature},D)
end
function D:forget(id)
  if self.entries[id] then self.entries[id]=nil;self.count=self.count-1 end
end
function D:offline()
  for id,e in pairs(self.entries)do
    -- Retain only the exact live-creation witness. No sample, transform
    -- or in-flight correction can be resumed on the next connection.
    if e.hand then self:forget(id) else e.resume,e.active=true,nil end
  end
  self.at=nil
end
local function start(self,e,now)
  e.resume=nil
  e.active={untilT=now+WINDOW,due=now,n=0}
  if e.source then
    if e.hand then e.active.mark="R"..e.hand.mark
    else
      self.serial=self.serial+1
      e.active.mark=e.id:sub(1,1)..self.serial
    end
  end
end
local function sameBody(c,e)
  local pid,id,a=e.pid,e.id,e.a
  local m=c.cargo
  if not c.connected or c.api.cargoWorld()~=e.w or not m:known(c,pid,id)
      or not rawequal(c.items[pid],a) or c.tomb[id] or c.endQ[pid] or c.quietDestroy[pid]
      or c.uncertainSpawn[id] or not c.api.itemCurrent(a,pid) or m:occupied(c,pid,a)
      or m.yielding[pid] then return false end
  local h=e.hand
  if not h then
    return c.spawned[id]==pid and c.l2n[pid]==id and c.n2l[id]==pid
      and not (m.turns[pid] or m.incoming[pid] or m.touched[pid] or m.localUntil[pid])
  end
  if h.id~=id or h.w~=e.w or not rawequal(h.a,a) or not h.liveLoose or h.sig~=e.sig
      or (h.basis=="N" and not c.l2n[pid]) or (h.basis~="N" and m:raw(c,pid)~=h.basis) then return false end
  if e.source then return h.ack and h.released and m.turns[pid]==h and not m.incoming[pid] end
  return h.done and m.incoming[pid]==h and not m.turns[pid] and not m.localUntil[pid]
end
local function sameManifest(self,c,e)
  return self.signature(c.api.describe(e.a))==e.sig and sameBody(c,e)
end
local function limit(x,r)
  return type(x)=="number" and x>=-r and x<=r
end
local function valid(s)
  return s and limit(s.x,2100) and limit(s.y,690) and limit(s.z,840) and s.z>=-330
    and limit(s.p,360) and limit(s.w,360) and limit(s.r,360)
end
local function diff(a,b)return (a.x-b.x)^2+(a.y-b.y)^2+(a.z-b.z)^2 end
local function close(a,b)
  return valid(a) and valid(b) and diff(a,b)<.9^2 and Rot.same(a,b)
end

-- One diagnostic per rejected V/V comparison, never an authority to move it.
-- This uses the same samples and limits as close(), before rounding.
local function weldGap(e,t,r)
  local D=require("coop_diag")
  local distance=diff(r,t.target)
  local flags=(distance>=.9^2 and 1 or 0)+(Rot.same(r,t.target) and 0 or 2)
  D.event("cargo","weld_gap",D.ref(e.id),D.ref(e.pid),e.hand and D.ref(e.hand.mark) or 0,
    flags,t.targetN,math.floor(math.sqrt(distance)*10+.5),
    math.floor(Rot.angle(r,t.target)*10+.5),math.floor((r.z-t.target.z)*10+.5))
end

-- A passive M gives no proof of a remote weld. At this point the adapter
-- has read only a local actor parent, not its attachment component. Report
-- a gap in the barge frame, never a V/V verdict or permission to move.
local weak={__mode="v"}
local function gapEvent(e,code,d2,span)
  local D=require("coop_diag")
  D.event("cargo","parent_gap",D.ref(e.id),D.ref(e.pid),0,code,
    math.floor(math.sqrt(d2)*10+.5),math.floor(span*1000+.5))
end
function D:parentGap(c,w,pid,h,on,p,attached,dx,dy,dz,d2,now,frames)
  local e=self.entries[c.l2n[pid]]
  local t=e and e.active
  local s=t and t.parent
  if not s then return end
  local m,r=c.cargo,h.to
  if c.tag~="C" or not c.connected or w~=e.w or not rawequal(e.a,h.a) or e.pid~=pid
      or not rawequal(c.items[pid],e.a) or c.n2l[e.id]~=pid or c.spawned[e.id]~=pid
      or t.n~=0 or e.hand or e.source or c.held==pid or c.tomb[e.id] or c.endQ[pid]
      or c.newQ[pid] or c.remoteQ[e.id] or c.quietDestroy[pid] or c.uncertainSpawn[e.id]
      or m.blocked[pid] or m.touched[pid] or m.turns[pid] or m.incoming[pid]
      or m.yielding[pid] or m.localUntil[pid] or r.held or r.released or r.binding
      or h.t<s.birth or now>t.untilT or s.at and h.t<s.at then t.parent=nil;return end
  if not on or not on.a or r.f~=BARGE or not attached or h.soft then
    if s.x then t.parent=nil end
    return
  end
  if frames~=1 or not (now>=h.t and now-h.t<=.15 and d2>=0 and d2<=360^2) then s.n=0;return end
  local x,y,z=require("boats").toDeck(on,p.x-dx,p.y-dy,p.z-dz,0)
  local a,b,d=table.unpack(r.deck,1,3)
  if not (limit(a,2100) and limit(b,690) and limit(d,840) and d>=-330 and math.abs(d-z)<=2) then
    s.n=0;return
  end
  if not s.x then s.x,s.y,s.z,s.boat,s.queue=x,y,z,on.a,h end
  if not rawequal(s.boat,on.a) or not rawequal(s.queue,h)
      or not ((s.x-x)^2+(s.y-y)^2+(s.z-z)^2<.9^2) then t.parent=nil;return end
  if s.at and (h.t-s.at<.12 or h.t-s.at>.45) then s.n=0 end
  local duplicate=s.at and (s.a-a)^2+(s.b-b)^2+(s.d-d)^2<.05^2
  s.at,s.a,s.b,s.d=h.t,a,b,d
  if duplicate or not s.open and d2<8^2 or s.open and d2>=.9^2 then s.n=0;return end
  if s.n==0 then s.since,s.u,s.v,s.h=h.t,a,b,d end
  s.n=s.n+1
  if s.n<3 then return end
  s.n=0
  if (s.u-a)^2+(s.v-b)^2+(s.h-d)^2<(s.open and .05^2 or 1) then return end
  if s.open then t.parent=nil;gapEvent(e,2,d2,h.t-s.since);return end
  -- One opening and one optional clearance per birth. Do not spend the
  -- shared event budget on several objects in the same creation burst.
  if now<(self.gapNext or 0) then t.parent=nil;return end
  self.gapNext,t.parent=now+5,nil
  gapEvent(e,1,d2,h.t-s.since)
  t.parent,s.open=s,true
end

local function register(self,c,e,now)
  if self.count>=CAP then
    local old
    for _,v in pairs(self.entries)do
      if not v.active and (not old or v.order<old.order) then old=v end
    end
    if old then self:forget(old.id)
    else c.cargo:notice(c,"deck registration budget",e.pid);return end
  end
  self.order=(self.order or 0)+1
  e.order=self.order
  self.entries[e.id],self.count=e,self.count+1
  start(self,e,now)
end

-- Call only from the two successful birth branches, never from a
-- snapshot rekey or a remote hint about an unregistered object.
function D:birth(c,id,pid,a,r,source)
  if not c.api.cargoDeck or not c.api.cargoWorld or not c.api.itemCurrent or self.entries[id]
      or r.class~=CLASS or r.flags~=nil or not id:match("^[HC]%-?%d+$")
      or source~=(id:sub(1,1)==c.tag) then return end
  if source and (id~=c.tag..pid or not c.localBirth[pid]) then return end
  local w=c.api.cargoWorld()
  if type(w)~="string" or #w~=32 or not w:match("^[0-9a-f]+$") then return end
  local sig=self.signature(source and r or {class=r.class,items=r.payload})
  if not sig then return end
  local e={id=id,pid=pid,a=a,sig=sig,w=w,source=source}
  if not sameBody(c,e) then return end
  local pose=c.api.pose(a)
  if not pose or pose.f~=BARGE or not (pose.binding=="L" or pose.binding=="V") then return end
  local now=c.api.now()
  register(self,c,e,now)
  if e.active and not source and c.tag=="C" and pose.binding=="L"
      and not (r.source or r.resolved or r.tries or r.stamp) then
    e.active.parent=setmetatable({birth=now,n=0},weak)
  end
end
-- G/A alone, an early release, a snapshot or another grip cannot grant
-- this right. Require a real loose held M and the same hand's welded V.
-- Do not reopen the older printer or deck_finish grip token on timeout.
function D:release(c,pid,h,source,now)
  if not c.api.cargoDeck or not c.api.itemCurrent or not h or not h.liveLoose or h.deckTried
      or not h.sig or h.sig:sub(1,#CLASS+1)~=CLASS.."|" or h.sig:sub(-2)~="|-"
      or self.entries[h.id] then return end
  local e={id=h.id,pid=pid,a=h.a,w=h.w,sig=h.sig,source=source,hand=h,ready=true}
  if not sameBody(c,e) then return end
  h.deckTried=true
  register(self,c,e,now)
end
function D:releasing(c,id)
  local e=self.entries[id]
  return e and e.hand and not e.source and e.active and e.active.target and sameBody(c,e)
end
function D:ready(c,id,w)
  local e=self.entries[id]
  if e and e.source and e.w==w and sameBody(c,e) then e.ready=true end
end
function D:busy(id)
  local e=self.entries[id]
  local t=e and e.active
  return t and (t.target or t.n>0)
end

-- W carries one independently observed weld in the VehicleMesh frame.
-- K is issued only after a later native read of the actual attachment.
function D:control(c,f,w)
  local op,id,mark=f[2],f[4],f[5]
  local e=self.entries[id]
  local t=e and e.active
  if not t or not mark or e.w~=w or not c.connected then return end
  if e.hand then
    if mark~="R"..e.hand.mark then return end
  elseif #mark>10 or not mark:match("^[HC][1-9]%d*$")
      or mark:sub(1,1)~=id:sub(1,1) then return end
  local now=c.api.now()
  if now>t.untilT then return end
  if op=="K" then
    if #f==5 and e.source and t.mark==mark and t.n>=2 and sameBody(c,e) then
      e.active=nil
      observed(e,t,4)
      c.cargo:notice(c,e.hand and "replica release weld confirmed" or "replica deck weld confirmed",e.pid)
    end
    return
  end
  if op~="W" or e.source or #f~=13 or f[13]~=e.sig or not f[6]:match("^[1-9]%d?$")
      or now<(t.receiveAt or 0) or t.mark and mark~=t.mark then return end
  local serial=tonumber(mark:sub(e.hand and 3 or 2))
  if not t.mark and serial<=(e.last or 0) then return end
  local n=tonumber(f[6])
  if n<=t.n or n>SAMPLES then return end
  local p={x=tonumber(f[7]),y=tonumber(f[8]),z=tonumber(f[9]),
    p=tonumber(f[10]),w=tonumber(f[11]),r=tonumber(f[12])}
  if not valid(p) then return end
  t.receiveAt=now+.055
  if not sameBody(c,e) then self:forget(id);return end
  if not t.mark then
    if not sameManifest(self,c,e) then self:forget(id);return end
    t.mark,e.last=mark,serial
  end
  if t.sample and not close(p,t.sample) then
    c.cargo:notice(c,"deck weld changed",e.pid)
    e.active=nil
    return
  end
  -- A later arrival can wake the reader without replacing this reference.
  if t.sample and now-t.at>=.055 and now-t.at<=.85 then t.target,t.targetN=p,n end
  t.sample,t.at,t.n,t.due=p,now,n,now
  if t.target and not t.verify then observed(e,t,2) end
end

local function source(self,c,e,t,now)
  if not e.ready then t.due=now+.2;return end
  if t.n>=SAMPLES then
    if now-t.at>.9 then c.cargo:notice(c,"deck weld not confirmed",e.pid);e.active=nil end
    return
  end
  local r=c.api.cargoDeck(e.a,e.pid)
  if not r or r.mode~="V" or not valid(r) then
    if t.n>0 then e.active=nil else t.sample,t.due=nil,now+.24 end
    return
  end
  if not t.sample then t.sample,t.due=r,now+.10;return end
  if not close(r,t.sample) or r.boat~=t.sample.boat or r.mesh~=t.sample.mesh or r.root~=t.sample.root then
    if t.n>0 then e.active=nil else t.sample,t.due=r,now+.1 end
    return
  end
  if not sameManifest(self,c,e) then self:forget(e.id);return end
  t.n,t.at,t.due=t.n+1,now,now+.18
  if t.n==1 then observed(e,t,1) end
  local function q(x)return ("%.2f"):format(x) end
  c:send("m7","W",e.w,e.id,t.mark,t.n,q(r.x),q(r.y),q(r.z),q(r.p),q(r.w),q(r.r),e.sig)
end
local function target(self,c,e,t,now)
  if not t.target or now-t.at>.55 then t.due=now+.2;return end
  t.due=now+.07
  local r=c.api.cargoDeck(e.a,e.pid)
  if not r then return end
  if not valid(r) or not (r.mode=="V" or r.mode=="L")
      or t.boat and (r.boat~=t.boat or r.mesh~=t.mesh or r.root~=t.root)
      or math.abs(r.z-t.target.z)>95 or diff(r,t.target)>360^2 then
    c.cargo:notice(c,"deck body or range changed",e.pid)
    e.active=nil
    return
  end
  t.boat,t.mesh,t.root=r.boat,r.mesh,r.root
  if r.mode=="V" then
    if not close(r,t.target) then
      -- Never detach a different native attachment to resolve disagreement.
      pcall(weldGap,e,t,r)
      c.cargo:notice(c,"different existing deck weld",e.pid)
      e.active=nil
    elseif not t.verify then t.verify=now
    elseif now-t.verify>=.055 and sameManifest(self,c,e) then
      c:send("m7","K",e.w,e.id,t.mark)
      observed(e,t,3)
      if t.parent and t.parent.open then
        pcall(gapEvent,e,3,diff(r,t.target),0)
        t.parent=nil
      end
      c.cargo:notice(c,e.hand and "native release weld verified" or "native deck weld verified",e.pid)
      -- Keep the same witness briefly to re-ack if the first K is lost.
      t.target,t.targetN,t.receiveAt,t.untilT=nil,nil,now+.29,math.min(t.untilT,now+1.25)
    end
    return
  end
  if t.verify or t.finished or (t.work or 0)>=32 then
    c.cargo:notice(c,"deck weld readback failed",e.pid)
    e.active=nil
    return
  end
  if not sameManifest(self,c,e) then self:forget(e.id);return end
  t.work=(t.work or 0)+1
  local result=c.api.cargoAlign(e.a,e.pid,t.target,r)
  if result=="attached" then t.finished=true
  elseif result=="refused" then
    e.active=nil
    c.cargo:notice(c,"deck fit refused",e.pid)
  end
end
function D:tick(c,now)
  if self.count==0 or not c.connected or now<(self.at or 0) then return end
  self.at=now+.05
  local jobs={}
  for id,e in pairs(self.entries) do
    if e.resume and c.api.cargoWorld() then
      if e.w==c.api.cargoWorld() then start(self,e,now) else self:forget(id) end
    end
    local t=e.active
    if e.hand and (not t or now>t.untilT) then self:forget(id)
    elseif t and now>t.untilT then e.active=nil
    elseif t and now>=t.due and (e.source or t.target) then jobs[#jobs+1]=e end
  end
  if #jobs>6 then
    -- Finish short exchanges before opening another batch. Round-robin
    -- over 96 bodies would put the next observation outside its validity
    -- window even at 16 frames per second. Keep the same six-job ceiling.
    local function rank(e)
      local t=e.active
      if t.verify or t.finished then return 1 end
      if t.target or t.n>0 then return 2 end
      if t.sample then return 3 end
      return e.ready and 4 or 5
    end
    table.sort(jobs,function(a,b)
      local x,y=rank(a),rank(b)
      if x~=y then return x<y end
      if a.active.due~=b.active.due then return a.active.due<b.active.due end
      return a.order<b.order
    end)
  end
  for i=1,math.min(6,#jobs) do
    local e=jobs[i]
    local t=e.active
    if not sameBody(c,e) then self:forget(e.id)
    elseif e.source then source(self,c,e,t,now)
    else target(self,c,e,t,now) end
  end
end
return D

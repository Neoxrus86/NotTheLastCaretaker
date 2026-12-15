-- A recycler output uses the existing host N id. i7 only checks the
-- contents of the two live copies. It cannot create, delete or pay an item.
-- B world key                          host has this exact barge recycler
-- O/A world key H<pid> asset=count   ("-" means unclassified material)
local Runtime=require("runtime_actor")
local Intake=require("recycler_intake")
local D=require("coop_diag")
local R={}
R.__index=R
local CLASS="/Game/Blueprints/BP_DynamicMeshActor.BP_DynamicMeshActor_C"
local LIMIT,LIFETIME=96,35

-- No actor, address, position, session or recipe data goes to diagnostics.
-- Local batch numbers are only for joining one native debit to its bodies.
local function observed(n)
  return type(n)=="number" and n>=0 and n<=2147483647 and math.tointeger(n) or -1
end
local function keyref(key)
  return key~="-" and D.ref(key) or 0
end
local function debit(self,key,path,count,reason)
  self.diagBatch=(self.diagBatch or 0)%2147483647+1
  local units=observed(count)
  D.event("recycle","out_debit",keyref(key),self.diagBatch,
    type(path)=="string" and #path<=350 and D.item(path) or 0,units,reason)
  if units>0 and units<=9999 then D.sample("recycle","debit_units",units) end
  return self.diagBatch
end
local function discarded(t,reason,n,total)
  if not t or not t.diagBatch or t.diagDiscard then return end
  t.diagDiscard=true
  D.event("recycle","out_discard",keyref(t.key),t.diagBatch,reason,t.count,observed(n),observed(total))
end
local function origin(t,pid,stage)
  D.event("recycle","out_origin",keyref(t.key),t.diagBatch or 0,D.ref(pid),D.item(t.path),observed(t.count),stage)
end
local function receipt(self,t,stage)
  D.event("recycle","out_receipt",D.ref(t.id),D.ref(self.c.n2l[t.id]),keyref(t.key),
    D.item(t.path),t.count,stage,t.tries,t.diagRead or 0)
end
local function waiting(self,t,why)
  if not t.diagRead then
    D.event("recycle","out_wait",D.ref(t.id),D.ref(self.c.n2l[t.id]),keyref(t.key),why)
  end
  if t.diagRead~=why then t.diagRead=why end
end
-- Never copy a rejected wire identifier into a diagnostic tag. Only
-- refer to an already admitted receipt, if one exists.
local function refused(self,reason,t)
  D.add("recycle","i7_refused")
  local owner=t or self
  if owner.diagRefused~=reason then
    D.event("recycle","i7_refusal",reason,t and D.ref(t.id) or 0,t and keyref(t.key) or 0)
    owner.diagRefused=reason
  end
end

local function integer(s)
  if type(s)~="string" or #s>20 or not s:match("^%-?%d+$") then return end
  local n=math.tointeger(tonumber(s))
  if n and n~=0 and tostring(n)==s then return n end
end
local function machine(k)
  if type(k)~="string" then return end
  if k=="-" then return true end
  local id=k:match("^(%-?%d+):BP_Module_Recycler_C$") or k:match("^new[HC](%-?%d+):BP_Module_Recycler_C$")
  return integer(id)
end
local function material(items)
  if type(items)~="string" or #items>350 then return end
  local path,n=items:match("^([^=]+)=(%d+)$")
  n=integer(n)
  if n and n<=9999 and Runtime.data(path) and path:match("%.DA_Material_[%w_]+$") and
      (path:match("^/Game/Data/Assets/Materials/") or path:match("^/Game/Data/Assets/MaterialsFood/")) then
    return path,n
  end
end
local function room(self)
  if not self.c.connected then return end
  local world=self.api.room()
  if type(world)=="string" and #world==32 and world:match("^[0-9a-f]+$") then return world end
end
local function mapped(c,n,pid)
  return pid and c.n2l[n]==pid and c.l2n[pid]==n and c.spawned[n]==pid and c.items[pid]
    and not c.remoteQ[n] and not c.uncertainSpawn[n] and not c.tomb[n] and not c.newQ[pid]
    and not c.endQ[pid] and not c.quietDestroy[pid]
    and not (c.cargo and c.cargo.blocked and c.cargo.blocked[pid])
end
local function readback(self,t)
  local c,n=self.c,t.id
  local pid=c.n2l[n]
  if not mapped(c,n,pid) then waiting(self,t,1);return end
  local a=c.items[pid]
  if t.actor and not rawequal(a,t.actor) then waiting(self,t,2);return end
  if t.key~="-" then
    local source=self.api.machine(t.key)
    if not source or not rawequal(source,t.machine) then waiting(self,t,3);return end
    if c.tag=="C" then
      local active=false
      for reg,b in pairs(self.bindings) do
        if reg.mover==t.key and not b.localOutput and rawequal(b.actor,source)
            and self:passive(reg,c.api.now()) then active=true;break end
      end
      if not active then waiting(self,t,4);return end
    end
  end
  if c.api.itemCurrent and not c.api.itemCurrent(a,pid) then waiting(self,t,5);return end
  if self.api.verify(pid,a,t.path,t.count)~=true then waiting(self,t,6);return end
  -- The slot reader resolves asset names through a local catalogue. The
  -- cargo description independently reads the actual asset references.
  local d=c.api.describe(a)
  if not d or d.class~=CLASS or d.items~=t.items or d.flags~=nil then waiting(self,t,7);return end
  local result=mapped(c,n,pid)
    and rawequal(c.items[pid],a) and t.world==room(self)
  if not result then waiting(self,t,8) end
  return result
end
local function post(self,t,kind)
  self.c:send("i7",kind,t.world,t.key,t.id,t.items)
end
local function add(self,t,now)
  t.due,t.untilAt,t.tries=now,now+LIFETIME,0
  self.pending[t.id],self.size=t,self.size+1
  receipt(self,t,t.actor and 1 or 2)
  D.sample("recycle","pending",self.size)
end
local function remove(self,t)
  self.pending[t.id],self.size=nil,self.size-1
end
local function retry(self,t,now)
  t.tries=t.tries+1
  t.due=now+math.min(8,.6*2^(t.tries-1))
  post(self,t,"O")
  if t.tries==1 then receipt(self,t,3) else D.add("recycle","proof_repeat") end
end
function R.new(c,api)
  return setmetatable({c=c,api=api,pending={},issued=setmetatable({},{__mode="k"}),
    bindings={},births={},intake={},notes={},nextBind=0,size=0,confirmed=0,amount=0},R)
end
function R:notice(why)
  -- Only static local reasons are accepted at these call sites.
  local now=self.c.api.now()
  if now<(self.notes[why] or 0) then return end
  self.notes[why]=now+15
  self.c.api.log("recycler7 "..why)
end

-- A guest-local recycler, an unconfirmed import or a streamed replacement
-- must not inherit the hook permission of a different native machine.
function R:watch(reg)
  if not self.bindings[reg] then self.bindings[reg]={} end
end
function R:forget(reg)
  self.api.timer:release(reg)
  if self.intake[reg] then Intake.abandoned({self.intake[reg]},8) end
  self.intake[reg]=nil
  self.bindings[reg]=nil
  if self.drop and self.drop.reg==reg then discarded(self.drop,11);self.drop=nil end
  for pid,t in pairs(self.births) do if t.reg==reg then origin(t,pid,7);self.births[pid]=nil end end
end
-- The world reset and the disconnect edge both release timers immediately.
-- Keep pending receipts across a short reconnect to the very same import.
function R:reset()
  self.api.timer:reset()
  self.diagRefused=nil
  Intake.abandoned(self.intake,9)
  discarded(self.drop,12)
  for pid,t in pairs(self.births) do origin(t,pid,8) end
  self.intake={}
  self.drop,self.births,self.nextBind=nil,{},0
  for _,b in pairs(self.bindings) do
    b.key,b.world,b.actor,b.at,b.refresh,b.verified,b.diagBlocked=nil,nil,nil,nil,nil,nil,nil
  end
end

-- A native output must be traceable from the exact output inventory to
-- the returned physical bodies and the closing DropItem on its component.
-- Only scalar data crosses the hook boundary. Ambiguity leaves ordinary N
-- handling intact; it is never a reason to merge or destroy a body.
-- During a confirmed import the same barge machine can finish a queued
-- output just before the first B or after the timer lease expires. A
-- complete native debit/birth/drop is enough to keep that local output
-- off the host. This is not permission to stop a timer or acknowledge a
-- result. A guest-created machine still needs the active host binding.
local function imported(k)
  return k:match("^%-?%d+:BP_Module_Recycler_C$") or k:match("^newH%-?%d+:BP_Module_Recycler_C$")
end
function R:removed(reg,p,count,now)
  local key,w=reg and reg.mover,room(self)
  if self.drop then
    discarded(self.drop,1)
    debit(self,key,p,count,1)
    self.drop={ambiguous=true};return
  end
  if not key or key=="-" or not self.bindings[reg] or not w or not machine(key) then
    debit(self,key,p,count,2);return
  end
  if type(p)~="string" or type(count)~="number" or not material(p.."="..count) then
    debit(self,key,p,count,3);return
  end
  if not self.api.machine(key) or self.c.tag=="C" and not imported(key) and not self:passive(reg,now) then
    debit(self,key,p,count,4);return
  end
  self.drop={reg=reg,key=key,world=w,path=p,count=count,at=now,diagBatch=debit(self,key,p,count,0)}
end
local function current(self,t,now)
  return t and not t.ambiguous and now>=t.at and now-t.at<.08 and t.world==room(self)
    and self.bindings[t.reg] and t.reg.mover==t.key
end
function R:produced(bodies,now)
  local t=self.drop
  if not current(self,t,now) then return end
  t.ambiguous=true
  if t.bodies or not bodies or #bodies==0 or #bodies>8 then discarded(t,2);return end
  local seen,total={},0
  for _,v in ipairs(bodies) do
    if type(v)~="table" or not integer(v.pid) or type(v.addr)~="number" or v.addr==0
        or v.path~=t.path or seen[v.pid] or seen[v.addr]
        or type(v.count)~="number" or v.count<1 or v.count%1~=0 or self.births[v.pid]
        or self.c.items[v.pid] or self.c.seen[v.pid] or self.c.l2n[v.pid] then discarded(t,3,#bodies);return end
    total=total+v.count
    seen[v.pid],seen[v.addr]=true,true
  end
  if total==t.count then t.bodies,t.ambiguous=bodies,nil else discarded(t,4,#bodies,total) end
end
function R:dropped(reg,now)
  local t=self.drop
  self.drop=nil
  if not t then return end
  local active=current(self,t,now)
  if not active or t.reg~=reg or not t.bodies or not self.api.machine(t.key) then
    discarded(t,t.ambiguous and 5 or not active and 6 or t.reg~=reg and 7 or not t.bodies and 8 or 9)
    self:notice("release not attributed, incomplete output events")
    return
  end
  D.sample("recycle","batch_bodies",#t.bodies)
  for i,v in ipairs(t.bodies) do
    self.births[v.pid]={addr=v.addr,reg=reg,key=t.key,world=t.world,path=t.path,count=v.count,at=now,
      diagBatch=t.diagBatch}
    local units=observed(v.count)
    D.event("recycle","out_birth",keyref(t.key),t.diagBatch or 0,D.ref(v.pid),D.item(v.path),units,i,#t.bodies)
    D.sample("recycle","birth_units",units)
  end
end
function R:origin(pid,addr,a,now)
  local t=self.births[pid]
  self.births[pid]=nil
  if not t then return end
  local refusal=(addr~=t.addr or now<t.at or now-t.at>2 or t.world~=room(self) or not self.bindings[t.reg]
      or t.reg.mover~=t.key or not self.api.machine(t.key)) and 3
      or (self.c.seen[pid] or self.c.l2n[pid]) and 4
      or not self.api.verify(pid,a,t.path,t.count) and 5
  if refusal then
    origin(t,pid,refusal)
    self:notice("release not attributed, native item changed")
    return
  end
  if self.c.tag=="H" then origin(t,pid,1);return true,t end
  if self.c.tag=="C" then
    self.bindings[t.reg].localOutput=true
    origin(t,pid,2)
    D.sample("recycle","guest_local_units",observed(t.count))
    self.c.api.log("recycler7 unexpected guest output retained locally, inspect before pickup")
    return false
  end
end
function R:bound(reg,now)
  local b=self.bindings[reg]
  if self.c.tag~="C" or not b or not b.key or reg.mover~=b.key
      or now<b.at or now>b.at+6 or b.world~=room(self)
      or not rawequal(self.c.movers[b.key],b.actor) then return end
  return self.api.machine(b.key)
end
function R:passive(reg,now)
  local a=self:bound(reg,now)
  if a and self.api.timer:owns(reg,a) then return a end
end
local function keep(self,reg,b,a,now)
  b.refresh=now+.2
  if self.api.timer:keep(reg,a,now) then
    if not b.verified then
      D.event("recycle","binding",keyref(reg.mover),1)
      self.c.api.log("recycler7 host machine verified")
    end
    b.diagBlocked=nil
    b.verified=true
    return true
  end
  b.verified=nil
  local blocked=a and 2 or 3
  if b.diagBlocked~=blocked then D.event("recycle","binding",keyref(reg.mover),blocked);b.diagBlocked=blocked end
  if a then self:notice("guest intake not paused, host authority unverified") end
end
local function bind(self,k,w,now)
  if self.c.tag~="C" or k=="-" or not machine(k) or not w or w~=room(self) then return end
  for reg,b in pairs(self.bindings) do
    if reg.mover==k then
      local actor=self.api.machine(k)
      if not actor or not rawequal(actor,self.c.movers[k]) then return end
      b.world,b.key,b.actor,b.at=w,k,actor,now
      return keep(self,reg,b,actor,now)
    end
  end
end

-- Only the first locally published host N enters this path. A replay of
-- the world snapshot has the original N id and needs no new transaction.
function R:published(pid,a,n,rec,key)
  local w=room(self)
  if self.c.tag~="H" or not w or not integer(pid) or n~="H"..pid or not a or self.issued[a] or self.pending[n]
      or self.size>=LIMIT or not rec or rec.class~=CLASS or rec.flags~=nil then
    if key and key~="-" then
      D.event("recycle","out_skipped",D.ref(n),D.ref(pid),keyref(key),
        ((a and self.issued[a]) or self.pending[n]) and 5 or self.size>=LIMIT and 1 or 2)
    end
    return
  end
  local path,count=material(rec.items)
  if not path or not machine(key or "-") then
    if key and key~="-" then D.event("recycle","out_skipped",D.ref(n),D.ref(pid),keyref(key),3) end
    return
  end
  if not key or key=="-" then
    -- Only use the unattributed material diagnostic in a world with a
    -- live, mounted recycler. It is never a source or publication proof.
    local mounted=false
    for reg in pairs(self.bindings) do
      if reg.mover and self.api.machine(reg.mover) then mounted=true;break end
    end
    if not mounted then return end
  end
  local t={id=n,world=w,key=key or "-",items=rec.items,path=path,count=count,actor=a}
  if t.key~="-" then t.machine=self.api.machine(t.key) end
  if not mapped(self.c,n,pid) or not rawequal(self.c.items[pid],a)
      or t.key~="-" and not t.machine then
    D.event("recycle","out_skipped",D.ref(n),D.ref(pid),keyref(t.key),4)
    return
  end
  local now=self.c.api.now()
  self.issued[a]=n
  add(self,t,now)
  -- A just-created actor may be readable by GetAllItems before its slot
  -- map is complete. Retry only the check; no receipt precedes a full read.
  if readback(self,t) then retry(self,t,now) else t.due=now+.18 end
  return true
end
function R:receive(line,now)
  if type(line)~="string" or #line>500 or line:find("[\r\n%z]") then refused(self,1);return end
  local world,key=line:match("^i7\tB\t([^\t]+)\t([^\t]+)$")
  if world then return bind(self,key,world,now) end
  local kind,w,k,n,items=line:match("^i7\t([OA])\t([^\t]+)\t([^\t]+)\t(H%-?%d+)\t([^\t]+)$")
  if not kind or w~=room(self) or not machine(k) or not integer(n:sub(2)) then refused(self,2);return end
  local t=self.pending[n]
  if t and (t.world~=w or t.key~=k or t.items~=items or now>=t.untilAt) then
    refused(self,3,t);return
  end
  if kind=="A" then
    if self.c.tag~="H" or not t or not t.actor or t.tries==0 then refused(self,4,t);return end
    if not readback(self,t) then refused(self,5,t);return end
    remove(self,t)
    self.confirmed,self.amount=self.confirmed+1,self.amount+t.count
    receipt(self,t,5)
    if k=="-" then D.sample("recycle","other_units",t.count) else D.sample("recycle","verified_units",t.count) end
    D.sample("recycle","offer_tries",t.tries)
    local elapsed=now-t.untilAt+LIFETIME
    if elapsed>=0 and elapsed<=LIFETIME then D.sample("recycle","receipt_ms",math.floor(elapsed*1000+.5)) end
    local label=k=="-" and "material" or "recycler output"
    self.c.api.log("recycler7 "..label.." verified id="..n:sub(-6).." count="..t.count)
    return true
  end
  if self.c.tag~="C" or self.c.tomb[n] or self.c.uncertainSpawn[n] then refused(self,6,t);return end
  if t then D.add("recycle","proof_repeat");return true end
  if self.size>=LIMIT then refused(self,7);return end
  if not (self.c.n2l[n] or self.c.remoteQ[n]) then refused(self,8);return end
  local path,count=material(items)
  if not path then refused(self,9);return end
  local entry={id=n,world=w,key=k,items=items,path=path,count=count}
  if k~="-" then
    entry.machine=self.api.machine(k)
    if not entry.machine then refused(self,10);return end
  end
  add(self,entry,now)
  return true
end

-- A busy spawn queue, a TCP interruption and a delayed actor may all
-- postpone proof. Retrying the proof must never retry the native recipe.
function R:tick(now)
  if next(self.intake) and not pcall(Intake.tick,self,self.c.api.now()) then
    D.add("recycle","in_error")
    Intake.abandoned(self.intake,11)
    self.intake={}
    self:notice("input confirmation unavailable, no delayed removal")
  end
  if self.drop then discarded(self.drop,10);self:notice("release not attributed, missing DropItem") end
  self.drop=nil
  for pid,t in pairs(self.births) do if now>t.at+2 then origin(t,pid,6);self.births[pid]=nil end end
  local w=room(self)
  for reg,b in pairs(self.bindings) do
    if b.key and (self.c.tag~="C" or not w or b.world~=w or now<b.at or now>b.at+6) then
      D.event("recycle","binding",keyref(b.key),4)
      self.api.timer:release(reg)
      b.key,b.world,b.actor,b.at,b.refresh,b.verified,b.diagBlocked=nil,nil,nil,nil,nil,nil,nil
    elseif b.key and now>=(b.refresh or 0) then
      local a=self:bound(reg,now)
      keep(self,reg,b,a,now)
    end
  end
  if self.c.tag=="H" and w and now>=self.nextBind then
    self.nextBind=now+1.5
    for reg in pairs(self.bindings) do
      local k=reg.mover
      if k and machine(k) and k~="-" and self.api.machine(k) then self.c:send("i7","B",w,k) end
    end
  end
  if self.size==0 then return end
  local due={}
  for n,t in pairs(self.pending) do
    if now>=t.untilAt or self.c.tomb[n] or self.c.uncertainSpawn[n] or w and w~=t.world
        or t.actor and self.c.tag~="H" or not t.actor and self.c.tag~="C" then
      receipt(self,t,now>=t.untilAt and 6 or self.c.tomb[n] and 7 or self.c.uncertainSpawn[n] and 8
        or w and w~=t.world and 9 or 10)
      remove(self,t)
      if t.actor and now>=t.untilAt then self.c.api.log("recycler7 readback expired id="..n:sub(-6)) end
    elseif now>=t.due and w then
      due[#due+1]=t
    end
  end
  -- At low frame rates an unresolved first batch must not monopolize
  -- the budget. The oldest outstanding check gets the next turn.
  if #due>8 then table.sort(due,function(a,b)return a.due<b.due end) end
  for i=1,math.min(8,#due) do
    local t=due[i]
    t.due=now+.18
    if readback(self,t) then
      if t.actor then retry(self,t,now)
      else remove(self,t);post(self,t,"A");receipt(self,t,4) end
    end
  end
end
return R

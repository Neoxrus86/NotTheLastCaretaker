-- Sync Test 4. Synchronise finished module actors, never recipes, queues or costs.
-- u key class x y z pitch yaw roll boat [mount] [host-native-id | w<host arena>]
-- R is a direct V mount with all three angles in VehicleMesh space.
-- x key            native destruction of a tracked module, never a stream-out
-- g A key          registered under this exact key (idempotent)
local D=require("coop_diag")
local B = {}
B.__index = B
local CAP, LIFETIME, MAX_ATTEMPTS = 96, 75, 8

local function count(t)
  local n=0
  for _ in pairs(t) do n=n+1 end
  return n
end
local function numeric(x, limit)
  if type(x)~="string" or #x>24 or not x:match("^%-?%d+%.?%d*$") then return end
  local v=tonumber(x)
  if v and math.abs(v)<=limit then return v end
end
local function pid(x)
  if type(x)~="string" or #x>20 or not x:match("^%-?%d+$") then return false end
  local v=math.tointeger(tonumber(x))
  return v and v~=0 and tostring(v)==x
end
local function keyParts(k)
  if type(k)~="string" or #k>155 then return end
  local side,id,name=k:match("^new([HC])(%-?%d+):([%w_]+_C)$")
  if not side then id,name=k:match("^(%-?%d+):([%w_]+_C)$") end
  if pid(id) and #name<=120 then return name,side,id end
end
-- Keep only the previous diagnostic reason while a waiting ticket is alive.
-- Never index a diagnostic table with an actor, packet, room or native address.
local reasons=setmetatable({},{__mode="k"})
local function ref(k)
  if keyParts(k) then return D.ref(k) end
  return 0
end
local function wait(key,ticket,why)
  D.add("build","waits")
  if reasons[ticket]~=why then
    reasons[ticket]=why
    D.event("build","wait",ref(key),why)
  end
end
local function reject(key,why)
  D.event("build","reject",ref(key),why)
end
local function frame(r)
  if r.deckAngles then return 3 end
  if r.mount=="V" then return 2 end
  return r.f and 1 or 0
end
local function arena(s)
  return type(s)=="string" and #s<=44 and s:match("^%x+%-%x+%-%x+$") or nil
end
-- Reject arbitrary assets and mismatched keys before any LoadAsset call.
function B.allowed(path,name)
  if type(path)~="string" or #path>300 then return false end
  local dir,asset,cls=path:match("^/Game/Blueprints/([%w_/]+)/([%w_]+)%.([%w_]+_C)$")
  if not dir or asset.."_C"~=cls or cls~=name or dir:find("//",1,true) then return false end
  if dir=="Modules" or dir:match("^Modules/") then
    return (asset:match("^BP_Module_[%w_]+$") or asset:match("^BP_SUModule_[%w_]+$"))~=nil
  end
  if dir=="Cables" then return asset:match("^BP_Cable_Extender_Socket_[%w_]+$")~=nil end
  if dir=="Interactives/Containers" then
    return asset=="BP_Inventory_PlayerBox" or asset:match("^BP_Inventory_PlayerBox_[%w_]+$")~=nil
  end
  return false
end
-- R uses VehicleMesh-relative rotation. Only these direct barge mounts
-- have a confirmed build path and native rotation readback.
function B.deckRotation(name,frame)
  return frame=="BP_Boat_Barge_C" and (name=="BP_Inventory_PlayerBox_Small_C"
     or name=="BP_Module_WindTurbine_Small_C" or name=="BP_Module_Rotator_Solar_Panel_Level2_New_C")
end
function B.parse(line,role)
  if type(line)~="string" or #line>700 or line:find("[\r\n%z]") then D.add("build","wire_format");return end
  local f={}
  for s in (line.."\t"):gmatch("([^\t]*)\t") do f[#f+1]=s end
  if #f<10 or #f>12 or f[1]~="u" then D.add("build","wire_format");return end
  local name,side,id=keyParts(f[2])
  -- Guests may only propose new guest modules. Hosts can replay either origin.
  if not side or (role=="H" and side~="C") then D.add("build","wire_origin");return end
  if not B.allowed(f[3],name) then D.add("build","wire_class");return end
  local frame,mount,source=f[10],f[11] or "",f[12] or ""
  if frame~="" and (#frame>100 or not frame:match("^BP_Boat_[%w_]+_C$")) then D.add("build","wire_frame");return end
  local relative=mount=="R"
  if relative then
    if not B.deckRotation(name,frame) then D.add("build","wire_mount");return end
    mount="V"
  end
  if mount~="" and not (mount=="V" and frame~="") then D.add("build","wire_mount");return end
  local room
  if source~="" and role=="H" then
    room=source:sub(1,1)=="w" and arena(source:sub(2))
    if not room then D.add("build","wire_source");return end
    source=""
  elseif source~="" and (role~="C" or not pid(source) or side=="H" and id~=source) then D.add("build","wire_source");return end
  local limit=frame=="" and 1e8 or 10000
  local r={class=f[3], x=numeric(f[4],limit), y=numeric(f[5],limit), z=numeric(f[6],limit),
    p=numeric(f[7],360), w=numeric(f[8],360), r=numeric(f[9],360),
    f=frame~="" and frame or nil, mount=mount, source=source, name=name,room=room}
  if not (r.x and r.y and r.z and r.p and r.w and r.r) then D.add("build","wire_number");return end
  if relative then r.deckAngles={p=r.p,w=r.w,r=r.r} end
  return f[2],r
end
-- Keep the exact native result. An unrelated world or a replacement actor
-- must never turn a delayed proposal into a new build. No inventory payload
-- is replayed here. The chest protocol owns all container edits.
function B:begin(key,a,proof)
  local c=self.c
  local name,side,id=keyParts(key)
  if not a or not name or c.tag~=side or c.seen[id] or proof and (proof.side~=side or proof.id~=id) then reject(key,1);return end
  local old=id..":"..name
  if c.movers[key] or c.modTomb[key] or c.modEndQ[key] or c.modNewQ[key] or c.modOwn[key]
      or self.attempted[key] or self.confirmed[key] or self.sent[key] or self.inbox[key] or self.origin[key]
      or c.movers[old] or c.modEndQ[old] or c.modTomb[old] then
    reject(key,2)
    self:note("refused reused build key "..name)
    return
  end
  if c.tag=="C" and self.room then
    if not c.connected or not a or self.guest[key] or count(self.guest)>=CAP then reject(key,3);return end
    self.guest[key]={actor=a,room=arena(self.room()),current=self.room,expires=c.api.now()+LIFETIME}
  end
  if c.connected and a and self.b.landing and keyParts(key)=="BP_Inventory_PlayerBox_Small_C"
      and not c.modOwn[key] and not self.attempted[key] and not self.confirmed[key] and not self.sent[key] then
    local born=c.api.now()
    self.placing[key]={actor=a,expires=born+2,unseen=self.guest[key] and born+16}
  end
  self.origin[key]=proof
  c:modNew(key)
  D.event("build","queue",ref(key),D.ref(id),D.item(name),side=="H" and 1 or 2,
    proof and 1 or 0,proof and proof.far and 1 or 0,self.placing[key] and 1 or 0)
  return true
end
local function stop(self,key)
  local p=self.guest[key]
  self.placing[key]=nil
  if p then p.failed=true end
  self.guest[key],self.c.modNewQ[key],self.sent[key],self.describing[key]=nil,nil,nil,nil
end
local function ready(self,key,p,now)
  local c=self.c
  local room=arena(self.room())
  -- Build may run just before the next chest poll. Check the exact handle
  -- that witnessed the initial empty read before touching or proposing it.
  local stale=p.box and (not rawequal(p.box.creating,p) or not rawequal(p.box.h,p.handle)
      or not rawequal(p.handle.a,p.actor) or not rawequal(p.handle.inv,p.inv))
  if now>=p.expires or p.failed or stale or not rawequal(c.movers[key],p.actor) or c.modTomb[key] or c.modEndQ[key]
     or (c.transportRole and c.transportRole~="C") or p.room and room and p.room~=room then
    reject(key,now>=p.expires and 4 or p.failed and 5 or stale and 6
      or not rawequal(c.movers[key],p.actor) and 7 or (c.modTomb[key] or c.modEndQ[key]) and 8 or 9)
    stop(self,key)
    self:note("guest proposal stopped "..key)
    return false
  end
  if not c.connected or not room then wait(key,p,1);return end
  p.room=room
  if p.waitEmpty then wait(key,p,2);return end
  return true
end
function B:note(s)
  local now=self.c.api.now()
  if now>=(self.nextLog or 0) then
    self.c.api.log("build4 "..s)
    self.nextLog=now+0.35
  end
end
local function original(self,key,a)
  local m=self.origin[key]
  if not m then return true end
  local ok,same=pcall(self.b.sameResult,a,key,m)
  if not ok or same~=true then reject(key,ok and 10 or 11) end
  return ok and same==true
end
function B:publish(key,again)
  local c=self.c
  local a=c.movers[key]
  local name,side,id=keyParts(key)
  local job=self.guest[key]
  if self.room and c.tag=="C" then
    if not job or side~="C" then reject(key,12);return false end
    local ok=ready(self,key,job,c.api.now())
    if not ok then
      if ok==nil and not again then c.modNewQ[key]=c.api.now()+.35 end
      return false,ok==nil
    end
    local checked,same=pcall(self.b.matches,a,key,name,side,id)
    if not checked or not same then reject(key,13);stop(self,key);return false end
  end
  if not a or not side or c.modTomb[key] or c.modEndQ[key] then reject(key,14);return false end
  if not original(self,key,a) then
    stop(self,key)
    self:note("refused changed result "..name)
    return false
  end
  local ticket=self.placing[key]
  self.placing[key]=nil
  if ticket and not rawequal(a,ticket.actor) then reject(key,15);stop(self,key);return false end
  if ticket and not again and c.connected and side==c.tag
      and not self.sent[key] and not c.modOwn[key] and not self.attempted[key] and not self.confirmed[key]
      and c.api.now()<ticket.expires then
    ticket.unseen=nil
    local ok,wait=pcall(self.b.landing,a,key,ticket,c.api.now())
    if not ok then D.event("build","landing",ref(key),0) end
    if ok and wait then
      D.add("build","landing_wait")
      self.placing[key]=ticket
      c.modNewQ[key]=c.api.now()+.19
      return false,true
    end
  end
  -- An attachment can succeed even if the engine call raised an error.
  -- Describe the observed parent after the attempt in every case.
  local r=c.api.modDescribe(a)
  if ticket and (not rawequal(c.movers[key],a) or c.modTomb[key] or c.modEndQ[key]
      or r and r.source and r.source~=id) then reject(key,16);stop(self,key);return false end
  if not r then
    local n=(self.describing[key] or 0)+1
    self.describing[key]=n
    D.add("build","describe_failed")
    if n==1 or n==8 then D.event("build","describe",ref(key),n) end
    if n<8 then
      c.modNewQ[key]=c.api.now()+0.4
      if ticket then self.placing[key]={actor=a,expires=0} end
    end
    return false
  end
  local proof=self.origin[key]
  if not B.allowed(r.class,name) or (job or proof) and r.source~=id
      or proof and (not rawequal(c.movers[key],a) or c.modTomb[key] or c.modEndQ[key]
        or proof.far and not proof.delivered and (r.f~="BP_Boat_Barge_C" or r.mount~="V")) then
    reject(key,proof and proof.far and not proof.delivered and (r.f~="BP_Boat_Barge_C" or r.mount~="V") and 17 or 18)
    if job or proof then stop(self,key) end
    return false
  end
  self.describing[key]=nil
  if self.b.track then self.b.track(a,key,r) end
  -- A native generator can acquire its VehicleMesh parent after the first
  -- 500 ms sample. Acknowledging the loose copy would end publication.
  -- Defer only that first loose barge offer, never reattach either body.
  if c.connected and proof and not proof.far and not proof.delivered and side==c.tag
      and not again and not self.sent[key] and not self.confirmed[key] and not c.modOwn[key]
      and (name=="BP_Module_WindTurbine_Small_C" or name=="BP_Module_Rotator_Solar_Panel_Level2_New_C")
      and r.f=="BP_Boat_Barge_C" and r.binding=="L" and not r.mount and type(proof.t)=="number" then
    local now=c.api.now()
    if now>=proof.t and now<proof.t+2 then
      D.add("build","weld_pending")
      c.modNewQ[key]=math.min(now+.2,proof.t+2)
      return false,true
    end
  end
  if not c.connected then D.event("build","offline",ref(key),c.tag=="H" and 1 or 0);return c.tag=="H" end
  if job and not ready(self,key,job,c.api.now()) then return false end
  local q=r.deckAngles or r
  local mount=r.deckAngles and "R" or r.mount or ""
  local msg=table.concat({"u",key,r.class,r.x,r.y,r.z,q.p,q.w,q.r,r.f or "",mount,
                           c.tag=="H" and r.source or job and "w"..job.room or ""},"\t")
  if not B.parse(msg,c.tag=="H" and "C" or "H") then reject(key,19);return false end
  local now=c.api.now()
  local prev=self.sent[key]
  local n=again and prev and prev.n+1 or 1
  if prev or count(self.sent)<CAP then
    self.sent[key]={at=now+math.min(n*1.5,8),n=n}
  end
  c:send(msg)
  D.event("build","offer_tx",ref(key),n,frame(r),self.sent[key] and 1 or 0,again and 1 or 0)
  if n==1 then self:note("sent "..name.." frame="..(r.f or "world").." mount="..mount) end
  return true
end
function B:ack(key,a)
  local c=self.c
  if c.movers[key]~=a or c.modTomb[key] or c.modEndQ[key] or not original(self,key,a) then reject(key,20);return false end
  self.inbox[key]=nil
  if c.tag=="H" then c.modOwn[key]=true end
  c:send("g","A",key)
  D.event("build","ack_tx",ref(key))
  return true
end
function B:remove(key)
  local c=self.c
  local name,side,id=keyParts(key)
  if not name or c.modTomb[key] then D.add("build","retire_ignored");return end
  local h=c.movers[key]
  if not h then
    -- A deletion may overtake the first offer. The host can replay an
    -- earlier guest's build to a fresh client. Only a guest-origin key
    -- can be offered by a client. Never search for a body to destroy.
    local remote=side and (c.tag=="C" or c.tag=="H" and side=="C")
    if remote or self.inbox[key] or self.attempted[key] or c.modOwn[key] then
      self.inbox[key],self.sent[key],c.modOwn[key]=nil,nil,nil
      c.modTomb[key]=true
      c.cargo:forget(c,key)
      D.event("build","retire",ref(key),1)
    end
    return
  end
  if side and not (self.attempted[key] or self.confirmed[key] or self.sent[key]) then reject(key,21);return end
  if not side and not (c.seen[id] and c:trusted(id)) then reject(key,22);return end
  local ok,match=pcall(self.b.matches,h,key,name,side,id)
  if not ok or not match or not original(self,key,h) then reject(key,23);self:note("delete skipped: identity mismatch");return end
  self.sent[key],self.inbox[key],self.confirmed[key]=nil,nil,nil
  D.event("build","retire",ref(key),2)
  self.baseReceive(c,"x\t"..key)
end
function B:receive(line)
  local t=line:sub(1,2)
  if t~="u\t" and t~="x\t" and t~="g\t" then return false end
  local c=self.c
  if not c.connected or #line>700 then D.add("build","closed_or_large");return true end
  if t=="g\t" then
    local key=line:match("^g\tA\t([%w_:%-]+)$")
    if key and self.sent[key] and c.movers[key] and not c.modTomb[key] and not c.modEndQ[key]
        and original(self,key,c.movers[key]) then
      local job=self.guest[key]
      if job then
        if not ready(self,key,job,c.api.now()) then return true end
        job.confirmed,self.guest[key]=true,nil
      end
      if self.origin[key] then self.origin[key].delivered=true end
      D.event("build","ack_rx",ref(key),type(self.sent[key])=="table" and self.sent[key].n or 0,job and 1 or 0)
      self.sent[key],self.confirmed[key]=nil,true
      self:note("ack "..key)
    else
      D.add("build","ack_ignored")
      if key and self.sent[key] then reject(key,24) end
    end
    return true
  end
  if t=="x\t" then self:remove(line:sub(3));return true end
  local key,r=B.parse(line,c.tag)
  if not key then D.add("build","offer_invalid");return true end
  if c.modTomb[key] or c.modEndQ[key] then reject(key,25);return true end
  D.event("build","offer_rx",ref(key),D.item(r.name),frame(r),r.source~="" and 1 or 0)
  if c.tag=="H" and self.room and (not r.room or r.room~=arena(self.room())) then reject(key,26);return true end
  if c.tag=="C" and self.room and r.source=="" then reject(key,27);return true end
  if c.tag=="C" and self.guest[key] and not ready(self,key,self.guest[key],c.api.now()) then return true end
  if c.movers[key] then
    local ok,match=pcall(self.b.matches,c.movers[key],key,r.name,true)
    if ok and match then D.event("build","replay",ref(key),1);self:ack(key,c.movers[key])
    else reject(key,28) end
    return true
  end
  -- An earlier call to SpawnActor might have succeeded despite an exception.
  -- Never guess by spawning it again in this world.
  -- The guest's original body may be unloaded, including before its first
  -- acknowledgement. An echoed snapshot cannot authorize a second copy.
  if self.attempted[key] or c.modOwn[key] then reject(key,29);return true end
  local now=c.api.now()
  local pending=self.inbox[key]
  if pending then
    if pending.r.class==r.class and pending.r.mount==r.mount
        and pending.r.source==r.source and pending.r.room==r.room then pending.r=r;D.event("build","replay",ref(key),2)
    else reject(key,30) end
  elseif count(self.inbox)<CAP then
    self.inbox[key]={r=r,at=now,expires=now+LIFETIME}
  else reject(key,31) end
  return true
end
function B:process(key,offer,now)
  local c=self.c
  if now>=offer.expires or c.modTomb[key] or c.modEndQ[key] or self.attempted[key] or c.modOwn[key] then
    reject(key,now>=offer.expires and 32 or 33)
    self.inbox[key]=nil
    return
  end
  if now<offer.at then return end
  offer.at=now+0.4
  local r=offer.r
  if c.tag=="H" and self.room and (not r.room or r.room~=arena(self.room())) then
    reject(key,34)
    self.inbox[key]=nil
    return
  end
  local world=r
  if r.f then
    world=c.api.world(r)
    if not world then wait(key,offer,3);return end
  end
  if not c.api.canSpawn(world) then wait(key,offer,4);return end
  -- Resolve the current boat transform again every time a retry is considered.
  world.class,world.name,world.mount,world.source,world.f=r.class,r.name,r.mount,r.source,r.f
  world.deckAngles=r.deckAngles
  local ready,reason=self.b.prepare(key,world)
  if not ready then
    if reason=="conflict" or reason=="unsupported" then
      self.inbox[key]=nil
      reject(key,reason=="conflict" and 35 or 36)
      self:note("not created: "..reason.." "..r.name)
    else wait(key,offer,5) end
    return
  end
  self.inbox[key],self.attempted[key]=nil,true
  D.event("build","create",ref(key),frame(r))
  local ok,a=pcall(self.b.create,key,world,ready)
  if ok and a and self:ack(key,a) then
    D.event("build","registered",ref(key))
    self:note("registered "..r.name)
  else
    reject(key,not ok and 37 or not a and 38 or 39)
    self:note("creation unconfirmed, no retry "..r.name)
  end
end
function B:tick(now)
  local c=self.c
  if not c.connected or now<(self.nextTick or 0) then return end
  self.nextTick=now+0.1
  for k,t in pairs(self.placing) do if now>=t.expires and not c.modNewQ[k] then self.placing[k]=nil end end
  for key,p in pairs(self.guest) do
    if not c.modNewQ[key] and not self.sent[key] then reject(key,40);stop(self,key)
    else ready(self,key,p,now) end
  end
  -- Resolve an entire simultaneous batch before choosing a winner. Different
  -- identities in the same physical space are never interchangeable.
  local conflicts={}
  for a,x in pairs(self.inbox) do
    for b,y in pairs(self.inbox) do
      if a<b and x.r.class==y.r.class and x.r.f==y.r.f
         and (x.r.x-y.r.x)^2+(x.r.y-y.r.y)^2+(x.r.z-y.r.z)^2<35^2 then
        conflicts[a],conflicts[b]=true,true
      end
    end
  end
  for key in pairs(conflicts) do
    self.inbox[key],self.attempted[key]=nil,true
    reject(key,41)
    self:note("ambiguous simultaneous builds, skipped "..key)
  end
  local budget=4
  for key,t in pairs(self.inbox) do
    if now>=t.at and budget>0 then
      budget=budget-1
      if not pcall(self.process,self,key,t,now) then
        wait(key,t,6)
        self:note("prepare failed "..key)
      end
    end
  end
  for key,t in pairs(self.sent) do
    if not c.movers[key] or c.modTomb[key] or c.modEndQ[key] then reject(key,42);self.sent[key]=nil
    elseif now>=t.at then
      if t.n>=MAX_ATTEMPTS then
        self.sent[key]=nil
        D.event("build","ack_timeout",ref(key),t.n)
        self:note("no registration confirmation "..key)
      else
        t.at=now+1.5
        local sent,wait=self:publish(key,true)
        if not sent and not wait then reject(key,43);self.sent[key]=nil end
      end
    end
  end
end
function B:reset()
  D.event("build","reset",count(self.inbox),count(self.guest),count(self.sent),count(self.placing))
  self.inbox,self.nextTick={},0
  self.b.born,self.b.recent={},nil
  if self.b.phaseEnd then self.b.phaseEnd() end
  -- Never carry a contact or retry an attachment across a connection.
  -- If a guest was interrupted *before* its very first sample, allow a
  -- new pair of measurements within the original absolute deadline.
  for k,t in pairs(self.placing) do
    local p=self.guest[k]
    if self.c.modNewQ[k] then
      t.contact=nil
      t.expires=t.unseen and p and p.room and rawequal(p.actor,t.actor) and t.unseen or 0
    else self.placing[k]=nil end
  end
  -- Never assign an unknown original generation from a later connection.
  for key,p in pairs(self.guest) do if not p.room then reject(key,44);stop(self,key) end end
  -- Preserve issued keys, tombstones and unacknowledged results for this world.
  for _,s in pairs(self.sent) do s.at=self.c.api.now()+1 end
end
function B.attach(c,b,room)
  local self=setmetatable({c=c,b=b,room=room,origin={},placing={},guest={},inbox={},sent={},attempted={},confirmed={},describing={},
                            baseReceive=c.receive},B)
  c.sendMod=function(_,key) return self:publish(key,false) end
  c.build=self
  return self
end
return B

-- UE4SS adapter for finished modules. Work on the game thread only.
-- Do not queue recipes, consume materials or clone inventories.
local D=require("coop_diag")
local Protocol = require("build_sync")
local Runtime = require("runtime_actor")
local Rot = require("rot")
local Saved = require("restore_ids")
local M = {}
local stages={OnFabricationStarted=1,OnFabricationFinished=2,OnFabricationCancelled=3,
  OnFabricationPaused=4,OnFabricationResumed=5}
local function mountReason(why)
  return why=="runtime" and 1 or why=="runtime ID" and 2 or why=="barge" and 3
    or why=="changed mount" and 4 or 0
end
local function refused(key,why)
  D.event("build","body_reject",D.ref(key),why)
end
local function valid(a) return a and a:IsValid() end
local function addr(a) if valid(a) then return a:GetAddress() end end
local function name(a) return a:GetFName():ToString() end
local function className(a) return name(a:GetClass()) end
local function live(a,w)
  if not valid(a) or not valid(w) or a:IsActorBeingDestroyed() then return false end
  local n=name(a)
  return not n:find("Default__",1,true) and not n:find("_GEN_VARIABLE",1,true)
    and addr(a:GetWorld())==addr(w)
end
local function d2(a,r)
  local l=a:K2_GetActorLocation()
  return (l.X-r.x)^2+(l.Y-r.y)^2+(l.Z-r.z)^2
end
local function convert(s)
  if type(s)=="userdata" then
    local k=s:type()
    if k=="RemoteUnrealParam" or k=="LocalUnrealParam" then return s:get() end
  end
  return s
end
-- Boat registry is indexed by class. It alone cannot establish uniqueness.
local function vessel(o,key,mount)
  local unique,seen=nil,{}
  for _,a in pairs(FindAllOf("VoyageBoatPawn") or {}) do
    if live(a,o.world()) and className(a)==key and not seen[addr(a)] then
      if unique then return nil,"conflict" end
      unique=a
      seen[addr(a)]=true
    end
  end
  local pose=o.boat(key)
  if not unique or not pose or addr(pose.a)~=addr(unique) then return end
  if not mount then return unique end
  local root=unique:K2_GetRootComponent()
  if not valid(root) or name(root)~="VehicleMesh" then return end
  local primitive=StaticFindObject("/Script/Engine.PrimitiveComponent")
  if not valid(primitive) then return end
  local components=unique:K2_GetComponentsByClass(primitive)
  if not components or #components>512 then return end
  local mesh,num=nil,0
  for i=1,#components do
    local p=convert(components[i])
    if not valid(p) then return end
    if name(p)=="VehicleMesh" then mesh,num=p,num+1 end
  end
  if num~=1 or addr(mesh)~=addr(root) or addr(mesh:GetOwner())~=addr(unique) then
    return nil,"conflict"
  end
  return unique,mesh
end
local function parentIs(a,boat,mesh)
  local root=a:K2_GetRootComponent()
  return valid(root) and addr(a:GetAttachParentActor())==addr(boat)
     and addr(root:GetAttachParent())==addr(mesh)
end
-- Boat heave, pitch and roll are local to each game. Neither subtracting
-- headings nor copying world pitch/roll preserves a mounted object's tilt.
local function deckAngles(a,mesh)
  local k=StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
  if not valid(k) then return end
  local v=k:InverseTransformRotation(mesh:K2_GetComponentToWorld(),a:K2_GetActorRotation())
  local p,w,r=Rot.p(v),Rot.w(v),Rot.r(v)
  if math.abs(p)<=360 and math.abs(w)<=360 and math.abs(r)<=360 then
    return {p=string.format("%.2f",p),w=string.format("%.2f",w),r=string.format("%.2f",r)}
  end
end
local function supported(o,a)
  local c=className(a)
  if not Protocol.allowed(o.path(a:GetClass()),c) then return false end
  local k=o.kind(a)
  return (k.module or k.box) and not (k.switch or k.door or k.item or k.npc or k.boat or k.cable)
end
function M.new(o)
  local b={born={},waiting=setmetatable({},{__mode="v"})}
  local lastKey,lastAction,lastFailure
  local function mounting(key,attach,why)
    if type(key)=="string" and key:match("^new[HC]%-?%d+:[%w_]+_C$") then
      local token,action=D.ref(key),attach and 1 or 0
      if why~=0 and lastKey==token and lastAction==action and lastFailure==why then
        D.add("build","mount_repeat");return
      end
      lastKey,lastAction,lastFailure=token,action,why
      D.event("build","mount",token,action,why)
    end
  end
  -- The pre-existing callbacks may wrap the same UE actor differently.
  -- Keep only weak keys and numeric labels. Never infer a match by time.
  local phases=setmetatable({},{__mode="k"})
  local results=setmetatable({},{__mode="k"})
  -- Passive edge detection only on the same live Lua handle as a verified
  -- build. Missing/ambiguous pose data never proves a change of attachment.
  local tracks=setmetatable({},{__mode="k"})
  function b.binding(a,mode)
    local t=tracks[a]
    if not t or (mode~="V" and mode~="L") then return end
    local v=mode=="V" and 1 or 0
    if t.mode~=nil and t.mode~=v then D.event("build","binding",t.key,t.mode,v) end
    t.mode=v
  end
  function b.track(a,key,r)
    if type(a)~="table" and type(a)~="userdata" then return end
    local token=D.ref(key)
    local t=tracks[a]
    if not t or t.key~=token then tracks[a]={key=token} end
    b.binding(a,r.mount=="V" and "V" or r.binding)
  end
  local serial=0
  local function nextTrace()
    serial=serial%2147483647+1
    return serial
  end
  function b.phaseEnd()
    phases=setmetatable({},{__mode="k"})
    lastKey,lastAction,lastFailure=nil,nil,nil
  end
  function b.phase(maker,fn)
    local stage=stages[fn]
    if not stage or not maker then return end
    if stage==1 then phases[maker]=nextTrace() end
    D.event("build","phase",phases[maker] or 0,stage)
    if stage==2 or stage==3 then phases[maker]=nil end
  end
  function b.trace(m,code,id)
    local trace=m and results[m]
    if not trace then return end
    if trace.last==code then return end
    trace.last=code
    D.event("build","result",trace.n,code,D.ref(id or m.id))
  end
  function b.notify(hasItem)
    D.event("build","completion",hasItem and 1 or 0)
  end
  function b.retire(key,destroy)
    if type(key)=="string" and key:match("^new[HC]%-?%d+:[%w_]+_C$") then
      D.event("build","end_play",D.ref(key),destroy and 1 or 0)
    end
  end
  local function component(a,m)
    local sub=o.subsystem()
    if not Saved.runtime(m.id) or not valid(sub) or addr(sub:GetWorld())~=m.world
        or not Runtime.registered(sub,a,a:GetClass()) then return nil,"runtime" end
    local pc=sub:GetPersistentActorComponent(a)
    if not valid(pc) or string.format("%d",pc.PersistentUniqueIdRuntime)~=m.id
        or m.component and m.component~=addr(pc) then return nil,"runtime ID" end
    return addr(pc)
  end
  -- OnActorSpawned and queued BeginPlay can straddle a tick. Keep only
  -- scalar evidence from the callback. A UE address alone can be reused.
  local function witness(c,a,world,address,now)
    return {t=now,world=addr(world),side=c.tag,actor=address,instance=name(a),
      class=addr(a:GetClass()),root=addr(a:K2_GetRootComponent()),id=o.id(a),
      room=c.build.room and c.build.room()}
  end
  function b.result(a,maker)
    local world,c=o.world(),o.core
    if not c.connected or not live(maker,world) or className(maker)~="BP_Location_Fabricator_C" then
      D.add("build","maker_ignored");return
    end
    if not live(a,world) or o.static(a) or o.known(a) or o.key(a) then D.add("build","body_ignored");return end
    if not Protocol.allowed(o.path(a:GetClass()),className(a)) then D.add("build","class_ignored");return end
    local now=c.api.now()
    for k,m in pairs(b.born) do if now-m.t>3 then b.trace(m,1);b.born[k]=nil end end
    local address=addr(a)
    if b.born[address] then D.add("build","result_repeat");return end
    local m=witness(c,a,world,address,now)
    b.born[address]=m
    -- A registered component may already exist in the native callback.
    -- Pin it now if available. Missing setup can still finish in BeginPlay.
    if m.id then
      local ok,pc=pcall(component,a,m)
      if ok then m.component=pc end
    end
    local kind=className(a)
    local trace=nextTrace()
    results[m]={n=trace}
    D.event("build","native",trace,phases[maker] or 0,D.ref(m.id),D.item(kind),
      m.root and 1 or 0,m.component and 1 or 0)
    o.log("build4 native result "..kind)
  end
  local function identity(a,root,id,m)
    local c=o.core
    local room=c.build.room and c.build.room()
    return c.tag==m.side and (not m.room or not room or room==m.room)
      and live(a,o.world()) and addr(o.world())==m.world and not o.static(a)
      and addr(a)==m.actor and name(a)==m.instance and addr(a:GetClass())==m.class
      and valid(root) and (not m.root or addr(root)==m.root) and addr(root:GetOwner())==m.actor
      and id and (not m.id or id==m.id) and not c.seen[id]
  end
  -- Beyond the ordinary discovery radius, require a registered runtime
  -- result and a direct attachment to the unique current barge.
  local function mounted(a,m)
    local pc,why=component(a,m)
    if not pc then return nil,why end
    m.component=pc
    if m.delivered then return true end
    local boat,mesh=vessel(o,"BP_Boat_Barge_C",true)
    if not boat or not parentIs(a,boat,mesh) then return nil,"barge" end
    if m.boat and (m.boat~=addr(boat) or m.mesh~=addr(mesh)) then return nil,"changed mount" end
    m.boat,m.mesh=addr(boat),addr(mesh)
    return true
  end
  -- BeginPlay can be drained just before OnActorSpawned. Keep the original
  -- queue entry only for an otherwise unregistered, already welded generator.
  -- A late callback must identify that same runtime body and connection.
  function b.early(a)
    local cls=a:GetClass()
    local kind=name(cls)
    if kind~="BP_Module_WindTurbine_Small_C" and kind~="BP_Module_Rotator_Solar_Panel_Level2_New_C" then return end
    local c,world=o.core,o.world()
    if not live(a,world) or o.static(a) or o.known(a) or o.key(a) or not Protocol.allowed(o.path(cls),kind) then return end
    local p=witness(c,a,world,addr(a),c.api.now())
    if not p.room or not p.root or not p.id or c.seen[p.id] or not mounted(a,p) then return end
    p.scope=b.born
    b.waiting[p.actor]=p
    D.add("build","early_wait")
    return p
  end
  function b.late(a,p)
    if p.scope~=b.born or b.waiting[p.actor]~=p or not o.core.connected then return false end
    local m=b.born[p.actor]
    if not m then return nil end
    if m.t<p.t or m.actor~=p.actor or m.instance~=p.instance or m.world~=p.world
        or m.class~=p.class or m.root~=p.root or m.id~=p.id or m.component~=p.component
        or m.side~=p.side or m.room~=p.room or o.core.build.room()~=p.room
        or not live(a,o.world()) or o.known(a) or o.key(a)
        or not identity(a,a:K2_GetRootComponent(),o.id(a),p) then return false end
    if not m.early then D.add("build","early_result") end
    m.early,m.boat,m.mesh=true,p.boat,p.mesh
    return true
  end
  function b.sameResult(a,key,m)
    if not live(a,o.world()) or o.key(a)~=key or not identity(a,a:K2_GetRootComponent(),o.id(a),m) then
      b.trace(m,2)
      return false
    end
    -- A later hand-off may legitimately change the mount after the ACK.
    if not m.far and not m.early then return true end
    local good,why=mounted(a,m)
    if not good then b.trace(m,10+mountReason(why)) end
    return good
  end
  function b.notice(a)
    if live(a,o.world()) and className(a)=="BP_Location_Fabricator_C" then
      local l=a:K2_GetActorLocation()
      b.recent={t=os.clock(),x=l.X,y=l.Y,z=l.Z}
    end
  end
  function b.eligible(a,root,physical,id,far)
    if not live(a,o.world()) or not valid(root) or not supported(o,a) then return false end
    local m=b.born[addr(a)]
    if m then
      local age=o.core.api.now()-m.t
      if age<0 or age>3 or not o.core.connected or not identity(a,root,id,m) then
        b.trace(m,(age<0 or age>3) and 3 or not o.core.connected and 4 or 5,id)
        o.log("build7 refused stale result "..className(a))
        return false
      end
      m.id,m.root,m.far=id,addr(root),m.far or far
      if m.far or m.early then
        local ok,why=mounted(a,m)
        if not ok then
          b.trace(m,10+mountReason(why),id)
          if m.wait~=why then o.log("build7 waiting for "..why.." "..className(a));m.wait=why end
          return nil -- bounded BeginPlay retry, never fall back to a nearby body
        end
      end
      b.trace(m,m.far and 7 or 6,id)
      return true,m
    end
    if far then return false end
    if physical then return true end
    if b.recent and os.clock()-b.recent.t<2 and d2(a,b.recent)<=180^2 then
      return a:ActorHasTag(FName("Fabricated")) and a:ActorHasTag(FName("PersistentRuntimeSpawned"))
    end
    return false
  end
  -- A just-built small box may weld itself a second after publication.
  -- Observe its real landing twice before advertising a mount. Do not
  -- change existing modules, hand releases or remote replicas.
  function b.landing(a,key,ticket,now)
    local c,frame=o.core,"BP_Boat_Barge_C"
    if not o.deckSample or not live(a,o.world()) or o.static(a) or not supported(o,a)
        or className(a)~="BP_Inventory_PlayerBox_Small_C" or o.key(a)~=key
        or key~="new"..c.tag..o.id(a)..":"..className(a)
        or c.held==key or c.cargo.touched[key] or c.cargo.localUntil[key]
        or c.remoteT and c.remoteT[key] then return end
    local p=o.deckSample(key,a,"BP_Inventory_PlayerBox_Small_C",frame)
    if not p or p.fixed or not (math.abs(p.x)<650 and math.abs(p.y)<520
        and math.abs(p.z-112.35)<.57 and p.vx^2+p.vy^2<30^2) then
      -- The first 500 ms can still include the initial bounce. This
      -- observation only defers the offer, it never counts as contact.
      if ticket.contact or now+.42>=ticket.expires or (ticket.bounces or 0)>=3
          or valid(a:GetAttachParentActor()) then return end
      local r=c.api.pose(a)
      if r and r.binding=="L" and r.f==frame and math.abs(tonumber(r.x))<650
          and math.abs(tonumber(r.y))<520 and math.abs(tonumber(r.z)-112.35)<18 then
        ticket.bounces=(ticket.bounces or 0)+1
        return true
      end
      return
    end
    local boat,mesh=vessel(o,frame,true)
    local sub,body=o.subsystem(),a:K2_GetRootComponent()
    if not boat or not valid(body) or not valid(sub) or addr(sub:GetWorld())~=addr(o.world())
        or not Runtime.registered(sub,a,a:GetClass()) or addr(body)~=addr(p.body)
        or valid(a:GetAttachParentActor()) or valid(body:GetAttachParent())
        or not body:IsSimulatingPhysics(FName("None")) or not a:GetActorEnableCollision() then return end
    local parts=body.AttachChildren
    if not parts or #parts>24 then return end
    for i=1,#parts do
      local part=convert(parts[i])
      if not valid(part) or addr(part:GetOwner())~=addr(a) then return end
    end
    local k=StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
    if not valid(k) then return end
    local r=k:InverseTransformRotation(mesh:K2_GetComponentToWorld(),a:K2_GetActorRotation())
    if not (math.abs(r.Pitch)<2 and math.abs(r.Roll)<2) then return end
    local prev=ticket.contact
    if not prev then
      D.event("build","landing",D.ref(key),1)
      ticket.contact={t=now,x=p.x,y=p.y,z=p.z,w=p.yaw,mesh=addr(mesh),body=addr(body)}
      return true
    end
    local dt=now-prev.t
    if not (dt>=.13 and dt<=.55 and prev.mesh==addr(mesh) and prev.body==addr(body)
        and math.abs(p.z-prev.z)<.23 and math.abs((p.yaw-prev.w+180)%360-180)<8
        and (p.x-prev.x)^2+(p.y-prev.y)^2<(28*dt)^2) then return end
    local reported=sub:AttachActor(a,mesh,false)
    if parentIs(a,boat,mesh) then
      if not c.cargo.localUntil[key] and not c.cargo.touched[key] then c.trail[key]=nil end
      D.event("build","landing",D.ref(key),reported==true and 2 or 3)
      o.log("deck6 first landing confirmed native="..tostring(reported==true))
    else D.event("build","landing",D.ref(key),4) end
  end
  function b.describe(a)
    if not live(a,o.world()) or not supported(o,a) or o.static(a) then return end
    local r=o.core.api.pose(a)
    if not r then return end
    r.class=o.path(a:GetClass())
    local up=a:GetAttachParentActor()
    if valid(up) then
      if not r.f or className(up)~=r.f then D.add("build","bad_frame");return end
      local boat,mesh=vessel(o,r.f,true)
      if not boat or not parentIs(a,boat,mesh) then D.add("build","bad_mount");return end
      r.mount="V"
      if Protocol.deckRotation(className(a),r.f) then
        local ok,q=pcall(deckAngles,a,mesh)
        if ok then r.deckAngles=q end
        if not ok or not q then D.add("build","angle_fallback") end
      end
    elseif valid(a:K2_GetRootComponent():GetAttachParent()) or r.f and not vessel(o,r.f,false) then D.add("build","bad_parent");return end
    r.source=o.id(a)
    return r
  end
  function b.matches(a,key,c,side,id)
    if not live(a,o.world()) or not supported(o,a) or className(a)~=c or o.static(a) then return false end
    if side then return o.key(a)==key end
    return not o.key(a) and o.id(a)==id
  end
  -- A hand movement may change a live body's native weld. Never guess the
  -- identity from distance or class, and never affect a built-in boat part.
  function b.transition(a,key,frame,mount)
    local c,sub=o.core,o.subsystem()
    if not c.connected or c.held==key or not live(a,o.world()) or o.static(a)
       or not valid(sub) or addr(sub:GetWorld())~=addr(o.world()) or not sub:IsPersistentActor(a) then return end
    if addr(c.movers[key])==addr(a) then
      if not supported(o,a) or c.modTomb[key] or c.modEndQ[key] then return end
      local mk=o.key(a)
      if mk then
        if mk~=key or not (c.build.confirmed[key] or c.build.attempted[key]) then return end
      else
        local id=o.id(a)
        if not id or key~=id..":"..className(a) or not c.seen[id] or not c:trusted(id) then return end
      end
    elseif addr(c.items[key])==addr(a) then
      if not o.kind(a).item or o.id(a)~=key or c.endQ[key] or c.tomb[c:net(key)] then return end
      if not c.l2n[key] and not (c.seen[key] and c:trusted(key)) then return end
    else return end
    local root=a:K2_GetRootComponent()
    if not valid(root) or addr(root:GetOwner())~=addr(a) then return end
    if frame==nil and not mount and addr(c.items[key])==addr(a) then
      -- The game welds some loose pier cargo to this exact world fixture.
      -- Only a live hand grab may unfasten it. Never move the fixture.
      local fixture,part=a:GetAttachParentActor(),root:GetAttachParent()
      local pier=live(fixture,o.world()) and className(fixture)=="BP_StaticWorldActor_C"
         and name(fixture)=="WorldStaticActor" and valid(part) and name(part)=="Box"
         and addr(part:GetOwner())==addr(fixture)
      if not (pier or require("printer_mount").canLift(a,key) or o.stacked and o.stacked(a,key))
         or not sub:IsActorDetachable(a) then return end
      sub:DetachActor(a,false)
      if valid(a:GetAttachParentActor()) or valid(root:GetAttachParent()) then return end
      o.log((pier and "cargo5 detached pier item " or "printer6 lifted output ")..className(a))
      return true
    end
    if not frame then return end
    local boat,mesh=vessel(o,frame,true)
    if not boat then mounting(key,mount,1);return end
    if mount then
      if valid(a:GetAttachParentActor()) or valid(root:GetAttachParent())
        or not root:IsSimulatingPhysics(FName("None")) then mounting(key,mount,2);return end
      if sub:AttachActor(a,mesh,false)~=true or not parentIs(a,boat,mesh) then mounting(key,mount,3);return end
    else
      if not parentIs(a,boat,mesh) or not sub:IsActorDetachable(a) then mounting(key,mount,4);return end
      sub:DetachActor(a,false)
      if valid(a:GetAttachParentActor()) or valid(root:GetAttachParent()) then mounting(key,mount,5);return end
    end
    mounting(key,mount,0)
    o.log("cargo5 "..(mount and "attached " or "detached ")..className(a).." frame="..frame)
    return true
  end
  -- Only an already loose, positively identified cargo item may finish a
  -- live hand-off. A saved pose, automatic motion or stale grip cannot.
  function b.finish(a,key,frame,t)
    local c,sub=o.core,o.subsystem()
    local g=c.cargo.grips[key]
    if not g or t.grip~=g or not g.done or not g.loose or g.expired or g.who==c.tag
       or not c.connected or c.held==key or c.trail[key] or c.newQ[key]
       or not live(a,o.world()) or o.static(a) or not o.kind(a).item
       or addr(c.items[key])~=addr(a) or o.id(a)~=key or c.endQ[key]
       or not valid(sub) or addr(sub:GetWorld())~=addr(o.world())
       or not sub:IsPersistentActor(a) or frame~="BP_Boat_Barge_C" then return end
    local n=c:net(key)
    if c.tomb[n] or c.remoteQ[n] or c.uncertainSpawn[n] then return end
    if c.l2n[key] then
      if c.n2l[n]~=key or c.spawned[n]~=key then return end
    elseif not (c.seen[key] and c:trusted(key)) then return end
    local v=className(a)
    if v~="BP_DynamicMeshActor_C" and v~="BP_PartsBox_C" then return end
    local boat,mesh=vessel(o,frame,true)
    if not boat then return end
    local root=a:K2_GetRootComponent()
    if not valid(root) then return end
    local done,retry=require("deck_finish").finish(a,root,sub,boat,mesh,t)
    if not g.logged or done and not g.mounted then
      o.log("cargo6 deck weld verified="..tostring(done==true).." retry="..tostring(retry==true))
      g.logged,g.mounted=true,done
    end
    return done
  end
  function b.prepare(key,r)
    if not valid(o.world()) or not valid(o.subsystem()) then return end
    if o.core.movers[key] then refused(key,1);return nil,"conflict" end
    local ticket={}
    if r.f then
      local boat,mesh=vessel(o,r.f,r.mount=="V")
      if not boat then
        if mesh=="conflict" then refused(key,2) else D.add("build","prep_boat") end
        return nil,mesh
      end
      ticket.boat,ticket.mesh=boat,mesh
    end
    -- A strictly identified body already present in the loaded host save
    -- can be mapped without spawning or deleting an actor. Never substitute
    -- another module based on proximity or a local display name.
    if r.source~="" and r.source then
      local c=o.core
      local old=r.source..":"..r.name
      if c.modTomb[old] or c.modEndQ[old] then refused(key,3);return nil,"conflict" end
      local a=c.movers[old]
      if c.seen and c.seen[r.source] then
        -- This is an existing saved actor. A hand grab or its motion tail
        -- is temporary. Wait in the bounded offer queue instead of spending
        -- the one creation attempt on a rekey that must currently refuse.
        if not a or c.held==old or c.trail[old] then D.add("build","prep_saved");return end
        if c.tag~="C" or not Saved.runtime(r.source) or not c:trusted(r.source)
           or (key:sub(1,4)=="newH" and key~="newH"..old)
           or not b.matches(a,old,r.name,nil,r.source) or o.path(a:GetClass())~=r.class
           or not Runtime.registered(o.subsystem(),a,a:GetClass())
           or d2(a,r)>180^2 or not o.restore then refused(key,4);return nil,"conflict" end
        if r.mount=="V" and not parentIs(a,ticket.boat,ticket.mesh) then D.add("build","prep_parent");return end
        if r.mount~="V" and valid(a:GetAttachParentActor()) then refused(key,5);return nil,"conflict" end
        ticket.saved,ticket.old=a,old
        return ticket
      elseif a then refused(key,6);return nil,"conflict" end
    end
    -- Existing, local simultaneous and remotely created modules all count.
    for _,a in pairs(o.core.movers) do
      if live(a,o.world()) and className(a)==r.name and d2(a,r)<35^2 then refused(key,7);return nil,"conflict" end
    end
    local cls=o.asset(r.class)
    if not valid(cls) then D.add("build","prep_asset");return end
    if o.path(cls)~=r.class or name(cls)~=r.name then refused(key,8);return nil,"unsupported" end
    -- Include native results still waiting for their persistent id.
    for _,a in pairs(FindAllOf(r.name) or {}) do
      if live(a,o.world()) and className(a)==r.name and d2(a,r)<35^2 then refused(key,9);return nil,"conflict" end
    end
    ticket.cls=cls
    if r.deckAngles then
      local k=StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
      if not valid(k) or not valid(ticket.mesh) then D.add("build","prep_transform");return end
      local q=r.deckAngles
      local v=k:TransformRotation(ticket.mesh:K2_GetComponentToWorld(),Rot.make(q.p,q.w,q.r))
      r.p,r.w,r.r=Rot.p(v),Rot.w(v),Rot.r(v)
    end
    ticket.runtime=Runtime.prepare(o.world(),cls,r,o.rotate)
    if not ticket.runtime then D.add("build","prep_runtime");return end
    return ticket
  end
  function b.create(key,r,ticket)
    if ticket.saved then
      local a=ticket.saved
      if o.restore(a,ticket.old,key) then
        b.track(a,key,r)
        D.event("build","restored",D.ref(key),D.ref(ticket.old))
        o.log("build5 linked saved "..r.name)
        return a
      end
      refused(key,10)
      return
    end
    local world,sub=o.world(),o.subsystem()
    if not valid(world) or not valid(sub) or not valid(ticket.cls) then refused(key,11);return end
    if ticket.boat then
      local boat,mesh=vessel(o,r.f,r.mount=="V")
      if not boat or addr(boat)~=addr(ticket.boat) or addr(mesh)~=addr(ticket.mesh) then refused(key,12);return end
    end
    -- No retry past this point. SpawnActor may have committed even on error.
    local a=Runtime.create(ticket.runtime)
    if not valid(a) or o.known(a) or addr(a:GetClass())~=addr(ticket.cls) then refused(key,13);return end
    local created=addr(a)
    local ok,registered=pcall(function()
      if not live(a,world) or not supported(o,a) or d2(a,r)>70^2
         or not Runtime.registered(sub,a,ticket.cls) then refused(key,14);return false end
      o.mark(a,key)
      if r.mount=="V" then
        if not live(ticket.boat,world) or not valid(ticket.mesh)
           or addr(ticket.mesh:GetOwner())~=addr(ticket.boat) then refused(key,15);return false end
        if not valid(a:GetAttachParentActor()) and sub:AttachActor(a,ticket.mesh,false)~=true then refused(key,16);return false end
        if not parentIs(a,ticket.boat,ticket.mesh) or d2(a,r)>70^2 then refused(key,17);return false end
        D.event("build","welded",D.ref(key),r.deckAngles and 1 or 0)
      end
      o.register(a,false)
      local accepted=o.core.movers[key]==a and o.key(a)==key
      if not accepted then refused(key,19) end
      return accepted
    end)
    if ok and registered then b.track(a,key,r);return a end
    -- Roll back this exact new body only. Never use proximity to choose a victim.
    if not ok then refused(key,18);o.log("build5 registration error "..tostring(registered):sub(1,170)) end
    if valid(a) and addr(a)==created and addr(a:GetClass())==addr(ticket.cls) then
      o.block(a,key)
      if live(a,world) then D.event("build","rollback",D.ref(key),1);sub:DestroyActor(a,0.0)
      else D.event("build","rollback",D.ref(key),2) end
      o.log("build4 rejected new body, requested rollback "..r.name)
    else D.event("build","rollback",D.ref(key),3) end
  end
  return b
end
return M

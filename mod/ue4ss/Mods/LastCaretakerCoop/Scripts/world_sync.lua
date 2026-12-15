-- The Last Caretaker Co-op - unofficial multiplayer mod, MIT license
-- Unreal adapter for sync_core and mobs. Everything runs on the game thread.
-- Rules learned the hard way: never call functions that output an FHitResult inside a tick (they leak Lua memory),
-- never use LoopAsync, and pass exactly the number of parameters of the UFunction.
local Core, Net, Mobs, Gear = require("sync_core"), require("network"), require("mobs"), require("gear")
local Rot = require("rot")
local Boxes, Boats, Tag = require("boxes"), require("boats"), require("nametag")
local Power = require("power")
local mobs, boxes, boats, power, enemies
local Enemy, SwarmView = require("enemy_sync"), require("swarm_view")
local lamps, lampLog = 0, 0
local W = {runtime=require("runtime_actor")}
local SPAWN_RADIUS, NEW_RADIUS, WARMUP, RF_WAS_LOADED = 8000, 900, 10, 0x80000
local core, world, pawn, subsystem, since = nil, nil, nil, nil, nil
local byAddr, class, queue, scanned, scanned2 = {}, {}, {}, false, false

local function log(s) print("[Coop] " .. s .. "\n") end
local function ok(o) return o ~= nil and o:IsValid() end
local errAt = {}
local D=require("coop_diag")
local function try(f, ...)
  local good, a, b = pcall(f, ...)
  if good then return a, b end
  D.add("perf","adapter_error")
  D.fault(2,a)
  local e, now = tostring(a), os.clock()
  if not errAt[e] or now - errAt[e] > 30 then
    errAt[e] = now
    log("error: " .. e)
  end
end
local function path(o) return (o:GetFullName():gsub("^%S+%s+", "")) end
local function dying(a)
  local good, r = pcall(function() return a:IsActorBeingDestroyed() end)
  if not good then return true end
  return r
end

local function asset(p)
  local o = StaticFindObject(p)
  if not ok(o) then
    LoadAsset(p)
    o = StaticFindObject(p)
  end
  if ok(o) then return o end
end

local KINDS = {
  item = "/Script/Voyage.VoyageDynamicMeshActor",
  door = "/Script/Voyage.VoyageDoorActor",
  switch = "/Script/Voyage.VoyageModuleGenericSwitchActor",
  cable = "/Script/Voyage.ModulesConnectCable",
  egg = "/Script/Voyage.VoyageEggSackActor",
  npc = "/Script/Voyage.VoyageNPCBaseCharacter",
  boat = "/Script/Voyage.VoyageBoatPawn",
  lamp = "/Game/Blueprints/Props/Lights/BP_LightBase.BP_LightBase_C",
  ladder = "/Game/Blueprints/Props/BP_Ladder_Extendable.BP_Ladder_Extendable_C"
}
local moduleClass, sockClass
local function kindOf(a)
  local key = a:GetClass():GetAddress()
  local k = class[key]
  if k == nil then
    k = { none = true }
    for name, p in pairs(KINDS) do
      local s = StaticFindObject(p)
      if ok(s) and a:IsA(s) then
        k = { [name] = true }
        break
      end
    end
    moduleClass = moduleClass or StaticFindObject("/Script/Voyage.VoyageModuleComponent")
    sockClass = sockClass or StaticFindObject("/Script/Voyage.ModuleSocketComponent")

    local char = StaticFindObject("/Script/Voyage.VoyageBaseCharacter")
    if not k.npc and ok(char) and a:IsA(char) then
      class[key] = { none = true }
      return class[key]
    end
    if not k.item and not k.npc and not k.egg and not k.boat and not k.cable and not k.lamp then
      local base, inv = StaticFindObject("/Game/Blueprints/Interactives/Containers/BP_Container_Base.BP_Container_Base_C"), StaticFindObject("/Script/Voyage.VoyageBaseInventoryComponent")
      local n = a:GetClass():GetFName():ToString()
      if ((ok(base) and a:IsA(base)) or n:find("^BP_Inventory_Container") or n:find("^BP_Inventory_PlayerBox")) and ok(inv) and ok(a:GetComponentByClass(inv)) then
        k.box = true
        k.none = nil
      end
    end
    if not k.item and not k.npc and not k.egg and not k.boat and not k.lamp and ok(moduleClass) and ok(a:GetComponentByClass(moduleClass)) then
      k.module = true
      k.none = nil
    end

    if k.none and ok(sockClass) and ok(a:GetComponentByClass(sockClass)) then
      k.sock = true
      k.none = nil
    end
    class[key] = k
  end
  return k
end

function W.cargoId(n)
  -- UE4SS normally exposes these as Lua integers. A large float may
  -- already have lost bits before it reaches tostring or math.tointeger.
  if type(n)=="number" and n~=0 and (math.type(n)=="integer" or math.abs(n)<2^53) then
    local i=math.tointeger(n)
    if i then return tostring(i) end
  end
end
-- Prefer the reflected field, then the actual component on the owner.
-- A component belonging to a previous actor must never identify this one.
function W.cargoComponent(a)
  local addr=a:GetAddress()
  local function read(pc)
    if not ok(pc) then return end
    local owner=pc:GetOwner()
    if not ok(owner) or owner:GetAddress()~=addr then return end
    local id=W.cargoId(pc.PersistentUniqueIdRuntime)
    if id then return id,pc end
  end
  local id,pc=read(a.VoyagePersistentActor)
  if id then return id,pc end
  local cls=StaticFindObject("/Script/Voyage.VoyagePersistentActorComponent")
  if ok(cls) then id,pc=read(a:GetComponentByClass(cls)) end
  if id then return id,pc end
  if ok(subsystem) and ok(world) and ok(a:GetWorld()) and a:GetWorld():GetAddress()==world:GetAddress()
      and ok(subsystem:GetWorld()) and subsystem:GetWorld():GetAddress()==world:GetAddress()
      and subsystem:IsPersistentActor(a) then return read(subsystem:GetPersistentActorComponent(a)) end
end
function W.cargoStable(pc)
  if not ok(pc) then return end
  return W.cargoId(pc.PersistentUniqueId)
end
local function pidOf(a, item)
  local comp
  if item==true then return W.cargoComponent(a) end
  if item=="egg" then comp=a.Persistent else comp=a.PersistentComponent end
  if type(comp) ~= "userdata" or not comp:IsValid() then return end
  local id = comp.PersistentUniqueIdRuntime
  if type(id) == "number" and id ~= 0 then return string.format("%d", id) end
end

local function onBoard(a)
  local n = a:GetFName():ToString()
  if n:find("^BP_Boat_[%w_]-LevelInstance") then return n end
end
local modKey = {}
local function stateKey(a)
  local mk = modKey[a:GetAddress()]
  if mk then return mk end
  local b = onBoard(a)
  if b then return b end
  local p = pidOf(a, false)
  if p then
    if not core:trusted(p) then return end
    return p .. ":" .. a:GetClass():GetFName():ToString()
  end
  local n = path(a)
  if n:find("_UAID_", 1, true) then return n end
end

local function idOf(a)
  local cls = StaticFindObject("/Script/Voyage.VoyagePersistentActorComponent")
  local comp = ok(cls) and a:GetComponentByClass(cls)
  if not ok(comp) then return end
  local id = comp.PersistentUniqueIdRuntime
  if type(id) == "number" and id ~= 0 then return string.format("%d", id) end
end
local function boxKey(a)
  local mk = modKey[a:GetAddress()]
  if mk then return mk end
  local p = idOf(a)
  if p and core:trusted(p) then return p .. ":" .. a:GetClass():GetFName():ToString() end
  local n = path(a)
  if n:find("_UAID_", 1, true) then return n end
end
W.fab4 = require("fabricator_visual").new(log, function(l) W.send(l) end, boxKey)
W.peer4 = require("peer_presence").new(log,W)
W.phone7 = require("phone_sync").new(log, function(l) W.send(l) end)
W.night5 = require("night_contact")
W.watch5 = require("night_watch").new(log)
W.helm6=require("helm_sync").new(log)
local helms = {}
local sockKey, held = {}, {}
local cables, NAME_NONE = {}, nil
local allCables = {}
local function none()
  NAME_NONE = NAME_NONE or FName("None")
  return NAME_NONE
end
W.shark6=require("shark_sync").new(none,log)
local function label(a)
  local i = a.CurrentVisualizeItem
  if type(i) == "userdata" and i:IsValid() then return path(i) end
end
local function pose(a)
  local l, r = a:K2_GetActorLocation(), a:K2_GetActorRotation()
  local function n(v) return string.format("%.2f", v) end
  return { x = n(l.X), y = n(l.Y), z = n(l.Z), p = n(Rot.p(r)), w = n(Rot.w(r)), r = n(Rot.r(r)) }
end
local function dist(x, y, z)
  local p = pawn:K2_GetActorLocation()
  return math.sqrt((p.X - x) ^ 2 + (p.Y - y) ^ 2 + (p.Z - z) ^ 2)
end

local function attachedToBoat(a)
  local cls = StaticFindObject("/Script/Voyage.VoyageBoatPawn")
  for _ = 1, 8 do
    if not ok(a) then return false end
    if ok(cls) and a:IsA(cls) then return true end
    local up = a:GetAttachParentActor()
    if not ok(up) then up = a:GetParentActor() end
    a = up
  end
  return false
end
local function sockets(a, key, reg)
  if not ok(sockClass) then return end
  local list = a:K2_GetComponentsByClass(sockClass)
  local function retire(k, entry)
    if sockKey[entry[2]] == k then sockKey[entry[2]] = nil end
    core:sockRemove(k)
    -- A replacement on the same module must not leave a stale entry for
    -- restore_ids.module to mistake for another live socket.
    for i, old in ipairs(reg.socks or {}) do
      if old == entry then table.remove(reg.socks, i); break end
    end
  end
  local function each(s)
    if type(s) == "userdata" and s:type() == "RemoteUnrealParam" then s = s:get() end

    local real = ok(s) and (not s.bIsVirtual or s:GetClass():GetFName():ToString():find("SocketView", 1, true) ~= nil)
    if real then
      local sk = key .. "/" .. s:GetFName():ToString()
      local sa = s:GetAddress()
      -- Streaming can publish the new component before the old owner's
      -- EndPlay. The old command queue belongs to that instance only.
      local old = core.socks[sk] and core.socks[sk].registration
      local prior = sockKey[sa]
      local alias = prior and prior ~= sk and core.socks[prior]
      if old or alias then
        if prior == sk and old and old[2] == sa and old.owner == a:GetAddress() then return end
        local w, owner = s:GetWorld(), s:GetOwner()
        if not ok(world) or not ok(w) or w:GetAddress() ~= world:GetAddress()
            or not ok(owner) or owner:GetAddress() ~= a:GetAddress() then return end
        -- The same component can be rediscovered with a different key.
        -- Retire that alias instead of polling the component twice.
        if alias and alias.registration and alias.registration[2] == sa then retire(prior, alias.registration) end
        if old then retire(sk, old) end
      end
      local entry = { sk, sa, owner = a:GetAddress() }
      sockKey[sa] = sk
      reg.socks = reg.socks or {}
      reg.socks[#reg.socks + 1] = entry
      core:sockAdd(sk, s)
      core.socks[sk].registration = entry
    end
  end
  if type(list) == "table" then for _, s in pairs(list) do each(s) end
  else list:ForEach(function(_, s) each(s) end) end
end

local function boatBody(a)
  if not ok(a) or dying(a) then return end
  local root = a:K2_GetRootComponent()
  if ok(root) and root:IsA(StaticFindObject("/Script/Engine.PrimitiveComponent")) then return root end
end
local function boatScore(a)
  if not boatBody(a) then return 0 end
  return path(a):find("_UAID_", 1, true) and 1 or 2
end
local burstWatch, burstLog = nil, 0
local function watchBirth(a)
  if not burstWatch or os.clock() > burstWatch.t or burstLog >= 40 or not ok(a) then return end
  local l = a:K2_GetActorLocation()
  local p = burstWatch.p
  if (l.X - p.x) ^ 2 + (l.Y - p.y) ^ 2 + (l.Z - p.z) ^ 2 > 2500 * 2500 then return end
  burstLog = burstLog + 1
  log("born near the burst sack: " .. a:GetClass():GetFName():ToString())
end
local machineLog, machineSkip = 0, {}
local function machineInventories(a, reg)
  local invC = StaticFindObject("/Script/Voyage.VoyageBaseInventoryComponent")
  if not ok(invC) or onBoard(a) then return end
  local list = a:K2_GetComponentsByClass(invC)
  if not list or #list == 0 then return end
  local n = a:GetClass():GetFName():ToString()
  local fab = StaticFindObject("/Script/Voyage.VoyageFabricatorComponent")
  local isMachine = (ok(fab) and ok(a:GetComponentByClass(fab))) or n:find("Recycl") or n:find("Shred") or n:find("Grind") or n:find("Crush") or n:find("Fabric") or n:find("Craft")
  if not isMachine then
    if not machineSkip[n] then
      machineSkip[n] = true
      log("module with inventory not shared: " .. n)
    end
    return
  end
  local bk = boxKey(a)
  if not bk then return end
  reg.machine = {}
  for i = 1, #list do
    local inv = list[i]
    if type(inv) == "userdata" and inv.get and not pcall(function() return inv:IsValid() end) then inv = inv:get() end
    if pcall(function() return inv:IsValid() end) and ok(inv) then
      local key = bk .. "#inv" .. i
      reg.machine[#reg.machine + 1] = key
      boxes:add(key, { a = a, inv = inv, recycler = n=="BP_Module_Recycler_C" })
    end
  end
  byAddr[a:GetAddress()] = reg
  if n=="BP_Module_Recycler_C" and W.recycler7 then
    W.recycler7:watch(reg)
    try(W.recyclerHook)
  end
  if machineLog < 20 then
    machineLog = machineLog + 1
    if n=="BP_Module_Recycler_C" then log("recycler7 native buffers registered x"..#list)
    else log("machine inventories shared: " .. n .. " x" .. #list) end
  end
end

local function register(a, isNew)
  if not ok(a) or dying(a) then return true end
  if isNew then try(watchBirth, a) end
  local addr = a:GetAddress()
  if not helms[addr] and a:GetClass():GetFName():ToString()=="BP_Steering_C" and onBoard(a) then
    helms[addr]={a=a}
  end
  local k = kindOf(a)
  if k.none then return true end
  local reg = byAddr[addr] or { keys = {} }
  if k.item then
    if ok(world) and (not ok(a:GetWorld()) or a:GetWorld():GetAddress()~=world:GetAddress()) then return true end
    local pid,pc = pidOf(a, true)
    if not pid then return false end
    local old=core.items[pid]
    if ok(old) and old:GetAddress()~=addr and not dying(old) then
      -- Preserve both bodies. In particular an EndPlay of the second
      -- actor must not evict or delete the first actor's registration.
      core.cargo.blocked[pid]="duplicate native ID"
      core.cargo:notice(core,"duplicate native ID",pid,a:GetClass():GetFName():ToString())
      return true
    end
    if not scanned2 then core:note(pid) end
    reg.pid = pid
    reg.cargoPC,reg.cargoStable=ok(pc) and pc:GetAddress() or nil,W.cargoStable(pc)
    core.cargo:stamp(core,pid,reg.cargoStable)
    byAddr[addr] = reg
    local fresh=isNew and scanned2 and not core.seen[pid] and not core.l2n[pid]
    local policy
    if fresh then
      local l=a:K2_GetActorLocation()
      local near=dist(l.X,l.Y,l.Z)<NEW_RADIUS
      local decision
      if core.api.itemOrigin then decision=core.api.itemOrigin(pid,a,near) end
      local group,serial=Core.idParts(pid)
      if decision==false then policy="block"
      elseif not decision and group and core.baseline[group] and serial<=core.baseline[group] then
        -- A streamed old runtime body can pass BeginPlay without RF_WAS_LOADED.
        -- This is a reason to defer it for bilateral identity verification,
        -- never a reason to trust a raw ID or create a twin on the peer.
        fresh=false
      elseif not near and not decision then policy="defer" end
    end
    core:itemBegin(pid,a,fresh,policy)
    return true
  end
  if k.cable then
    reg.cable = true
    byAddr[addr] = reg
    allCables[addr] = a
    return true
  end
  if k.egg then
    local p = pidOf(a, "egg")
    local n = path(a)
    local ek = p and core:trusted(p) and p or (n:find("_UAID_", 1, true) and n)
    if ek then
      reg.egg = ek .. ":" .. a:GetClass():GetFName():ToString()
      byAddr[addr] = reg
      mobs:eggAdd(reg.egg, a)
    end
    return true
  end
  if k.boat then
    local bk = a:GetClass():GetFName():ToString()
    local old = boats.boats[bk]
    local better = boatScore(a)
    if better == 0 then return false end
    if old and ok(old.h) and old.h:GetAddress() ~= addr and boatScore(old.h) >= better then
      log("barca doppia ignorata: " .. path(a))
      return true
    end
    if old and ok(old.h) then byAddr[old.h:GetAddress()] = nil end
    reg.boat = bk
    byAddr[addr] = reg
    boats:add(reg.boat, a)
    W.newBoat()
    reg.keys[1] = reg.boat .. "#anchor"
    core:stateAdd(reg.keys[1], { a = a, t = "anchor" })
    local m = a:GetComponentByClass(StaticFindObject("/Script/Voyage.VoyageModuleComponent"))
    if ok(m) then
      reg.keys[2] = reg.boat .. "#mod"
      core:stateAdd(reg.keys[2], { a = a, t = "mod", m = m })
      reg.power = reg.boat
      power:add(reg.boat, m)
    end
    local pc = a:GetComponentByClass(StaticFindObject("/Script/Voyage.VoyagePaintInventoryComponent"))
    if ok(pc) then
      reg.box = reg.boat .. "#paint"
      boxes:add(reg.box, { a = a, inv = pc, paint = true })
      log("boat paint shared: " .. reg.box)
    end
    log("boat: " .. reg.boat)
    return true
  end
  if k.lamp then
    local lk = onBoard(a)
    if lk then
      byAddr[addr] = reg
      reg.keys[1] = lk .. "#lamp"
      core:stateAdd(reg.keys[1], { a = a, t = "lamp", hold = true })
      lamps = lamps + 1
    end
    return true
  end
  if k.ladder then
    local lk = onBoard(a) or boxKey(a)
    if lk then
      byAddr[addr] = reg
      reg.keys[1] = lk .. "#ladder"
      core:stateAdd(reg.keys[1], { a = a, t = "ladder", up = true })
    end
    return true
  end

  if (k.module or k.box) and not k.switch and not k.door and isNew and not modKey[addr] and not onBoard(a) then
    local id = idOf(a)
    local root = a:K2_GetRootComponent()
    local l = a:K2_GetActorLocation()
    local distance=dist(l.X,l.Y,l.Z)
    local far=not (distance<NEW_RADIUS)
    if scanned2 and core.build and (not far or core.build.b.born[addr]) then
      -- Retry the same queued actor for at most two seconds while its
      -- runtime ID, persistence and VehicleMesh attachment become visible.
      if not id or not ok(root) then
        if core.build.b.trace then core.build.b.trace(core.build.b.born[addr],id and 9 or 8,id) end
        return false
      end
      if core.seen[id] and core.build.b.born[addr] then
        if core.build.b.trace then core.build.b.trace(core.build.b.born[addr],15,id) end
        log("build7 refused saved result id="..id:sub(-6))
        core.build.b.born[addr]=nil
        return true
      end
      if not core.seen[id] then
        local eligible,proof=try(core.build.b.eligible,a,root,
          not far and root:IsA(StaticFindObject("/Script/Engine.PrimitiveComponent"))
            and root:IsSimulatingPhysics(none()),id,far)
        if eligible==nil then return false end
        if eligible then
          local key="new"..core.tag..id..":"..a:GetClass():GetFName():ToString()
          if not core.build:begin(key,a,proof) then return true end
          modKey[addr]=key
          if proof then
            core.build.b.born[addr]=nil
            log(string.format("build7 queued native %s id=%s distance=%.2fm verifiedFarMount=%s",
              a:GetClass():GetFName():ToString(),id:sub(-6),distance/100,tostring(proof.far)))
          end
        elseif core.build.b.born[addr] then return true end
      end
    end
  end
  if k.box then
    local bk = boxKey(a)
    if bk then
      reg.box = bk
      byAddr[addr] = reg
      if not k.module then
        reg.mover = bk
        core:moverAdd(bk, a)
      end
      W.chests:add(bk, { a = a, inv = a:GetComponentByClass(StaticFindObject("/Script/Voyage.VoyageBaseInventoryComponent")) },core.build.guest[bk])
    end
    if not k.module then return true end
  end

  if k.module and not k.box and not reg.machine then try(machineInventories, a, reg) end
  if k.sock then
    local sk = onBoard(a) or boxKey(a)

    if not sk and (path(a):find("/Maps/Boats/", 1, true) or attachedToBoat(a)) then sk = "boat/" .. a:GetFName():ToString() end
    if not sk then
      local l = a:K2_GetActorLocation()
      sk = string.format("loc/%s/%.0f,%.0f,%.0f", a:GetClass():GetFName():ToString(), l.X / 10, l.Y / 10, l.Z / 10)
    end
    if sk then
      byAddr[addr] = reg
      sockets(a, sk, reg)
    end
    return true
  end
  -- On restored player boxes the native property is VoyagePersistentActor,
  -- not PersistentComponent. Keep one identity for inventory AND movement.
  local key = reg.box or stateKey(a)
  if not key and k.module and not k.switch and not k.door and not k.npc
     and a:ActorHasTag(FName("PersistentRuntimeSpawned")) then
    local id=idOf(a)
    if id and core.seen[id] and core:trusted(id) and not onBoard(a) then
      local cls=a:GetClass()
      if require("build_sync").allowed(path(cls),cls:GetFName():ToString()) then
        key=id..":"..cls:GetFName():ToString()
      end
    end
  end
  if not key then
    if k.npc then
      reg.loose = true
      byAddr[addr] = reg
      mobs:npcLoose(a)
    elseif isNew and k.module and not k.switch and not k.door and not k.box and scanned2
        and core.connected and core.build and not core.build.b.born[addr] and core.build.b.early then
      local p=core.build.b.early(a)
      if p then return false,p end
    end
    return true
  end
  byAddr[addr] = reg
  if k.npc then
    reg.npc = key
    mobs:npcAdd(key, a)
    return true
  end
  local function add(suffix, h)
    reg.keys[#reg.keys + 1] = key .. suffix
    core:stateAdd(key .. suffix, h)
  end
  if k.door then
    local h = { a = a, t = "door", key = key .. "#door" }
    add("#door", h)
    reg.door = h.key
    core:doorAdd(h.key, h)
  end
  if k.switch and not try(W.helm6.analogue,a) then
    if a.SwitchType == 0 then
      add("#switch", { a = a, t = "switch" })
    else
      reg.lever = key .. "#lever"
      core:leverAdd(reg.lever, a)
    end
  end
  if k.module then
    sockets(a, key, reg)
  end
  if k.module and not k.switch then
    local m = a:GetComponentByClass(moduleClass)

    local pc = StaticFindObject("/Game/Blueprints/Modules/Utility/MovingPlatform.MovingPlatform_C")
    if ok(pc) and a:IsA(pc) then
      reg.plat = key .. "#plat"
      core:platAdd(reg.plat, a)
      m = nil
    end
    if ok(m) then
      add("#mod", { a = a, t = "mod", m = m })
      add("#fix", { a = a, t = "fix", m = m })
      reg.power = key
      local kind=a:GetClass():GetFName():ToString()
      power:add(key, m, kind)
      if power.meter then pcall(power.meter.track,power.meter,addr,kind) end
      if not k.door then
        if core:modBegin(key, a) then return true end
        reg.mover = key
        core:moverAdd(key, a)
      end
    end
  end
  return true
end

local api = { log = log, now = os.clock, send = function(l) Net.send(l) end }

function api.cargoWorld()
  if core and core.connected and Net.connected and core.tag==Net.role then return Net.worldId end
end
function api.cargoClass(a)
  return try(function()if ok(a) and not dying(a) then return a:GetClass():GetFName():ToString() end end)
end
function api.itemHeld(a)
  return try(function()
    if not ok(a) or not ok(pawn) or dying(pawn) then return false end
    local comp=pawn:GetGrabbedObject()
    local owner=ok(comp) and comp:GetOwner() or nil
    return ok(owner) and owner:GetAddress()==a:GetAddress()
  end)
end
function api.itemCurrent(a,pid)
  return try(function()
    if not core or not ok(a) or dying(a) or not ok(world) or not ok(a:GetWorld())
        or a:GetWorld():GetAddress()~=world:GetAddress() or not ok(core.items[pid])
        or core.items[pid]:GetAddress()~=a:GetAddress() then return false end
    local reg=byAddr[a:GetAddress()]
    if not reg or reg.pid~=pid then return false end
    local id,pc=pidOf(a,true)
    if id~=pid or not ok(pc) or reg.cargoPC and reg.cargoPC~=pc:GetAddress() then return false end
    local stable=W.cargoStable(pc)
    if reg.cargoStable then return reg.cargoStable==stable end
    if stable then
      -- The persistent field may become available after BeginPlay.
      reg.cargoStable=stable
      core.cargo:stamp(core,pid,stable)
    end
    return not core.cargo.blocked[pid]
  end)
end
function api.itemBasis(a,pid)
  return try(function()
    if not ok(world) or not ok(subsystem) or not ok(subsystem:GetWorld())
        or subsystem:GetWorld():GetAddress()~=world:GetAddress() or not ok(a) or dying(a)
        or not ok(a:GetWorld()) or a:GetWorld():GetAddress()~=world:GetAddress() or onBoard(a)
        or not subsystem:IsPersistentActor(a) or not kindOf(a).item then return end
    local id,pc=pidOf(a,true)
    local native=subsystem:GetPersistentActorComponent(a)
    if id~=pid or not ok(pc) or not ok(native) or native:GetAddress()~=pc:GetAddress() then return end
    local loaded=a:HasAnyFlags(RF_WAS_LOADED)
    if not loaded and not W.runtime.registered(subsystem,a,a:GetClass()) then return end
    local stable=W.cargoStable(pc)
    if stable and stable~=pid then return "U"..stable end
    if loaded then return "L" end
    if core.seen[pid] and not core.cargo.late[pid] and core:trusted(pid) then return "S" end
    return "T"
  end)
end

function api.destroy(a)
  try(function()

    if ok(a) and ok(subsystem) and not dying(a) then subsystem:DestroyActor(a, 0.0) end
  end)
end

function api.get(h)
  return (try(function()
    if not ok(h.a) then return nil end
    if h.t == "door" then
      local d = h.a.DoorStateDesired
      if d == 1 or d == 2 then return 1 elseif d == 0 or d == 3 then return 0 end
      return nil
    end
    if h.t == "switch" then return h.a:IsOn() and 1 or 0 end
    if h.t == "fix" then return ok(h.m) and (h.m:IsBroken() and 0 or 1) or nil end
    if h.t == "lamp" then return (h.a.IsOn and 1 or 0) + (h.a.HasPower and 2 or 0) end
    if h.t == "anchor" then return h.a.AnchorsDropped and 1 or 0 end
    if h.t == "ladder" then return (h.a.IsExtended or h.a.IsExtending) and 1 or 0 end
    if ok(h.m) then return h.m.DesiredModuleState end
  end))
end

function api.set(h, v)
  try(function()
    if not ok(h.a) or dying(h.a) then return end
    if h.t == "door" then
      if core:recentPos(h.key) then return end
      h.a:SetDoorState(v == 1 and 2 or 0)

      local m = h.a.ModuleComponent
      if not (ok(m) and m:HasPower()) then h.a:SetDoorPosition(v == 1 and 1.0 or 0.0, true) end
    elseif h.t == "fix" then
      if not ok(h.m) then return end
      local max = h.m:GetMaxDurability()
      local before = h.m:GetDurability()
      if v == 1 then
        h.m:Repair(max)
        if h.m:IsBroken() then
          local ctl = ok(pawn) and pawn:GetController()
          try(function() h.a:RepairEntity(ok(ctl) and ctl or nil, 1.0) end)
        end
        if h.m:IsBroken() then
          local d = h.m.DestructibleObjectReference
          if ok(d) then d:OverrideHealth(max) end
        end
      elseif v == 0 then
        h.m:Break(max)
      end
      log(string.format("%s by the other player: %s, durability %.1f -> %.1f of %.1f, broken %s", v == 1 and "repaired" or "broken", h.a:GetFName():ToString(), before, h.m:GetDurability(), max, tostring(h.m:IsBroken())))
    elseif h.t == "lamp" then
      if v < 0 or v > 3 then return end
      if lampLog < 12 then
        lampLog = lampLog + 1
        log("light on board by the other player: " .. h.a:GetFName():ToString() .. " = " .. string.format("%d", v))
      end
      h.a.HasPower = v >= 2
      if v % 2 == 1 then h.a:TurnLightOn() else h.a:TurnLightOff() end
    elseif h.t == "ladder" then

      if v == 1 and not h.a.IsExtended and not h.a.IsExtending then
        h.a:Extend()
        log("ladder opened by the other player: " .. h.a:GetFName():ToString())
      end
    elseif h.t == "anchor" then
      if v == 1 then h.a:DropAnchors() else h.a:LiftAnchors() end
    elseif h.t == "switch" then

      if h.a.SwitchType == 0 then
        if v == 1 then h.a:TurnON() else h.a:TurnOFF() end
      end
    elseif v >= 0 and v <= 2 and ok(h.m) then
      h.m:SetDesiredModuleState(v)
    end
  end)
end

local deckKey, deckSeen, baseCache = nil, 0, {}
local function boatPose(key)
  local b = boats and boats.boats[key]
  if not b or not boatBody(b.h) then return end
  local l, r = b.h:K2_GetActorLocation(), b.h:K2_GetActorRotation()
  return { x = l.X, y = l.Y, z = l.Z, p = Rot.p(r), w = Rot.w(r), r = Rot.r(r), a = b.h }
end
W.newBoat = function() baseCache = {} end
W.boatPose = function(key) return (try(boatPose, key)) end
W.deck = Boats
W.boatVelocity = function(a)
  return (try(function()
    local root = boatBody(a)
    if not root then return end
    local v = root:GetPhysicsLinearVelocity(none())
    return { X = v.X, Y = v.Y }
  end))
end
local boatOf
W.boatOf = function(c) return boatOf(c) end
boatOf = function(comp)
  local addr = comp:GetAddress()
  local c = baseCache[addr]
  if c ~= nil then return c end
  local a = comp:GetOwner()
  for _ = 1, 8 do
    if not ok(a) then break end
    local reg = byAddr[a:GetAddress()]
    if reg and reg.boat then
      baseCache[addr] = reg.boat
      return reg.boat
    end
    local up = a:GetAttachParentActor()
    if not ok(up) then up = a:GetParentActor() end
    a = up
  end
  baseCache[addr] = false
  return false
end

function W.deckOf(p, vehicle, now)
  return (try(function()
    if not boats then return end
    if ok(vehicle) then
      local reg = byAddr[vehicle:GetAddress()]
      deckKey, deckSeen = reg and reg.boat or nil, now
      return deckKey
    end
    local base = p.BasedMovement.MovementBase
    if ok(base) then
      local k = boatOf(base) or nil
      if not k and base.Mobility == 2 then

        local owner = base:GetOwner()
        local reg = ok(owner) and byAddr[owner:GetAddress()]
        if not reg or not (reg.plat or reg.pid) then
          local l = p:K2_GetActorLocation()
          for key in pairs(boats.boats) do
            local t = boatPose(key)
            if t and math.abs(t.x - l.X) < 3500 and math.abs(t.y - l.Y) < 3500 and math.abs(t.z - l.Z) < 2500 then k = key end
          end
        end
      end
      if k ~= deckKey then log("deck: " .. tostring(k) .. " from " .. base:GetFullName()) end
      deckKey, deckSeen = k, now
    elseif now - deckSeen > 1.5 or not p.CharacterMovement:IsFalling() then
      deckKey = nil
    end
    return deckKey
  end))
end
local driving
local ba = { now = os.clock }
function ba.send(...) if core and core.connected then Net.send(table.concat({ ... }, "\t")) end end
function ba.state(a)
  return (try(function()
    local root = boatBody(a)
    if not root then return end
    local l, r = a:K2_GetActorLocation(), a:K2_GetActorRotation()
    local v, t = root:GetPhysicsLinearVelocity(none()), root:GetPhysicsAngularVelocityInDegrees(none())
    return { x = l.X, y = l.Y, z = l.Z, w = Rot.w(r), vx = v.X, vy = v.Y, turn = t.Z, driven = ok(driving) and driving:GetAddress() == a:GetAddress() }
  end))
end
function ba.steer(a, vx, vy, turn)
  try(function()
    local root = boatBody(a)
    if not root then return end
    local v, t = root:GetPhysicsLinearVelocity(none()), root:GetPhysicsAngularVelocityInDegrees(none())
    root:SetPhysicsLinearVelocity({ X = vx, Y = vy, Z = v.Z }, false, none())
    root:SetPhysicsAngularVelocityInDegrees({ X = t.X, Y = t.Y, Z = turn }, false, none())
  end)
end
function ba.jump(a, x, y, z, yaw)
  try(function()
    local key = a:GetClass():GetFName():ToString()
    local before = deckKey == key and boatPose(key) or nil
    local p = before and pawn:K2_GetActorLocation() or nil
    local px, py, pz
    if p then px, py, pz = Boats.toDeck(before, p.X, p.Y, p.Z, 0) end
    local r = a:K2_GetActorRotation()
    if not a:K2_TeleportTo({ X = x, Y = y, Z = z }, Rot.make(Rot.p(r), yaw, Rot.r(r))) then return end
    local actual=a:K2_GetActorLocation()
    if (actual.X-x)^2+(actual.Y-y)^2>150^2 then return end
    log("boat moved to the other player")
    local after = before and boatPose(key)
    if after then
      local wx, wy, wz = Boats.toWorld(after, px, py, pz, 0)
      local pr = pawn:K2_GetActorRotation()
      pawn:K2_TeleportTo({ X = wx, Y = wy, Z = wz + 10 }, Rot.make(Rot.p(pr), Rot.w(pr), Rot.r(pr)))
    end
  end)
end

function ba.lock(key, boat, busy)
  try(function()
    for addr, e in pairs(helms) do
      if not ok(e.a) or dying(e.a) then helms[addr] = nil
      else
        local root = e.a:K2_GetRootComponent()
        local mine = ok(root) and boatOf(root) or nil
        if not mine then
          local n = onBoard(e.a)
          if n and n:sub(1, #key) == key then mine = key end
        end
        if mine == key then
          if busy and not e.off and e.a:GetActorEnableCollision() then
            e.off = true
            e.a:SetActorEnableCollision(false)
            log("helm taken by the other player")
          elseif not busy and e.off then
            e.off = nil
            e.a:SetActorEnableCollision(true)
            log("helm free")
          end
        end
      end
    end
  end)
end
function ba.eject(a)
  return try(function()
    local ctl = W.controller
    if not ok(ctl) or not ok(ctl.Pawn) or ctl.Pawn:GetAddress() ~= a:GetAddress() then return end
    local done=W.helm6.exit(a,ctl)
    if done then log("helm6 released occupied seat")
    else log("helm6 native exit pending") end
    return done
  end)
end

function ba.controls(b)
  return try(W.helm6.read,b)
end
function ba.followControls(b,r,now,piloting)
  try(W.helm6.tick,W.helm6,b,r,now,piloting)
end
function ba.lead(now)
  return try(W.water5.lead,W.water5,now)
end

local pa = { send = ba.send, now = os.clock, log = log }
local POWER_TYPES, capacity = { 0, 1, 2, 3, 4, 10, 11, 12, 16, 17 }, {}
local powerLog = 0
function pa.battery(m,key)
  return (try(function()
    if not (core and core.connected and Net.connected and ok(world) and ok(m) and ok(moduleClass)) then return end
    local a=m:GetOwner()
    local b=boats and boats.boats.BP_Boat_Barge_C
    if not ok(a) or dying(a) or not b or not boatBody(b.h) then return end
    local reg=byAddr[a:GetAddress()]
    local prefix=b.h:GetFName():ToString().."LevelInstance"
    if not reg or reg.power~=key or onBoard(a)~=key or a:GetClass():GetFName():ToString()~="BP_Module_Battery_C"
        or key:sub(1,#prefix)~=prefix then return end
    -- The streamed battery actor reports the boat's sublevel world. Its
    -- component and both the owner and attachment refer to the live barge.
    local mw,bw=m:GetWorld(),b.h:GetWorld()
    if not ok(mw) or not ok(bw) or mw:GetAddress()~=world:GetAddress() or bw:GetAddress()~=world:GetAddress() then return end
    local owner,parent=a:GetOwner(),a:GetAttachParentActor()
    if not ok(owner) or not ok(parent) or owner:GetAddress()~=b.h:GetAddress()
        or parent:GetAddress()~=b.h:GetAddress() then return end
    local active=a:GetComponentByClass(moduleClass)
    if not ok(active) or active:GetAddress()~=m:GetAddress() then return end
    return {n=m:GetResourceAmount(0),max=m:GetMaxResourceAmount(0),
      rate=try(function() return m:GetResourceDeltaPerSecond(0) end)}
  end))
end
function pa.amounts(m)
  return (try(function()
    if not ok(m) then return end

    local addr, now = m:GetAddress(), os.clock()
    local e = capacity[addr]
    if not e or now > e.t then
      e = { t = now + 20 + (addr % 10) }
      for _, t in ipairs(POWER_TYPES) do
        local max = m:GetMaxResourceAmount(t)
        if max > 0 then e[#e + 1] = { t, max } end
      end
      capacity[addr] = e
    end
    local out = {}
    for _, q in ipairs(e) do out[q[1]] = { n = m:GetResourceAmount(q[1]), max = q[2] } end
    return out
  end))
end
function pa.set(m, t, diff, battery)
  try(function()
    if not ok(m) then return end
    if battery and (Net.role~="C" or t~=0 or not pa.battery(m,battery)) then return end
    if diff > 0 then m:ForceAddResource(t, diff) else m:RemoveResource(t, -diff, 2) end
    if not battery and powerLog < 25 then
      powerLog = powerLog + 1
      log(string.format("resource aligned with the host: %s type %d, %+.1f -> %.1f", m:GetOwner():GetFName():ToString(), t, diff, m:GetResourceAmount(t)))
    end
  end)
end

local xa = { now = os.clock, log = function(s) log(s) end, send = ba.send }
function xa.distance(h)
  return (try(function()
    if not ok(h.a) or dying(h.a) or not ok(pawn) then return end
    local l = h.a:K2_GetActorLocation()
    return dist(l.X, l.Y, l.Z)
  end))
end
function xa.quick(h)
  return (try(function()
    if not ok(h.inv) then return end
    return h.inv:GetTotalNumItems() .. "/" .. h.inv:GetNumOccupiedSlots()
  end))
end
local itemPath = {}
local function learn(inv)
  local function each(e)
    if type(e) == "userdata" and e:type() == "RemoteUnrealParam" then e = e:get() end
    if ok(e) then itemPath[e:GetFName():ToString()] = path(e) end
  end
  local all = inv:GetAllItems()
  if type(all) == "table" then
    for _, e in pairs(all) do each(e) end
  else
    all:ForEach(function(_, e) each(e) end)
  end
end
function xa.read(h,slot)
  return (try(function()
    local inv = h.inv
    if not ok(inv) or not ok(h.a) or dying(h.a) then return end
    local out, miss, skipped = {}, false, 0
    local function pass()
      out, miss, skipped = {}, false, 0
      inv.Items:ForEach(function(k, v)
        local s = v:get()
        local d = s.Data
        local n = d.ItemCount
        if n > 0 then
          -- Count the entire map, but decode only the next removal on a recheck.
          if slot~=nil and k:get()~=slot then skipped=skipped+1;return end
          local name = s.AssetName:ToString()
          local p = itemPath[name]
          if not p then miss = true end
          local hex, size = "", #d.ItemData
          if size>4096 or size<0 then error("inventory slot data unsupported") end
          if size > 0 then
            local b = {}
            for i = 1, size do b[i] = string.format("%02x", d.ItemData[i] & 255) end
            hex = table.concat(b)
          end
          out[k:get()] = { path = p or "", n = n, flags = d.Flags & 255, hex = hex }
        end
      end)
    end
    pass()
    if miss then
      learn(inv)
      pass()
    end
    if miss then return end
    local n=try(function()return inv:GetNumOccupiedSlots()end)
    if type(n)=="number" and n>=0 then
      local count=skipped;for _ in pairs(out)do count=count+1 end
      if count~=n then return end
    end
    return out
  end))
end
-- Stage every changed asset and validate its destination before removing a slot.
-- On an engine refusal, restore local data. Never pass the inventory itself to a peer.
function xa.cap(h)
  return try(function()return math.max(0,math.min(100001,h.inv:GetTotalNumSlots()))end) or 0
end
function xa.bag(identify)
  return try(function()
    local a=W.controller
    if not ok(a) then return end
    local inv=a:GetInventoryComponent(1)
    if not ok(inv) or inv.Type~=1 then return end
    local slots=xa.read({inv=inv,a=a,personal=true})
    if identify then return slots,try(function()return inv:GetAddress()end) end
    return slots
  end)
end
function xa.distinct(a,b)
  return try(function()
    if not ok(a.inv) or not ok(b.inv) or not ok(a.a) or not ok(b.a) then return false end
    return a.inv:GetAddress()~=b.inv:GetAddress() and a.a:GetAddress()~=b.a:GetAddress()
  end)==true
end
function xa.write(h,want,expected)
  local function run()
    local inv=h.inv
    if not ok(inv) or not ok(h.a) or dying(h.a) then return false end
    local have=xa.read(h)
    if not have or not want then return false end
    local function eq(a,b)
      return a==b or a and b and a.path==b.path and a.n==b.n and a.flags==b.flags and a.hex==b.hex
    end
    local changed,items={},{}
    local codec=Boxes.format
    local target,initial=codec(want),codec(have)
    if h.observed and initial~=h.observed then return false end
    if expected and (initial~=expected or h.personal) then return false end
    if target==initial then return true end
    local cls=StaticFindObject("/Script/Voyage.VoyageItem")
    if not ok(cls) then return false end
    local function prepare(a,s)
      if not a then return true end
      if not a.path:match("^/Game/[%w_/.%-]+$") or a.path:find("..",1,true) or #a.hex>8192 or a.n<=0 then return false end
      if not items[a.path] then
        local item=asset(a.path)
        if not ok(item) or not item:IsA(cls) then return false end
        items[a.path]=item
      end
      local i=items[a.path]
      return ok(i) and inv:IsValidSlotIndex(s) and (inv.bIgnoreMaxStackSize or
        not i.MaxStackCount or i.MaxStackCount<=0 or a.n<=i.MaxStackCount)
    end
    for s,a in pairs(have)do
      if not eq(a,want[s]) then
        if not prepare(a,s) then return false end
        changed[s]=true
      end
    end
    for s,a in pairs(want)do
      if not eq(a,have[s]) then
        if not prepare(a,s) then return false end
        changed[s]=true
      end
    end
    -- A paired move changes exactly one public slot. After RemoveSlot,
    -- never refill over someone else's change, even during compensation.
    local empty
    if expected then
      local s=next(changed)
      if not s or next(changed,s) then return false end
      local rest={}
      for k,v in pairs(have)do if k~=s then rest[k]=v end end
      empty=codec(rest)
    end
    local removed=false
    -- On a refusal, compensate only slots we actually changed. A callback
    -- may have replaced an item even if the native call reported failure.
    local cleared,added={},{}
    local function replace(from,to,only)
      for s in pairs(only or changed) do
        if from[s] and not eq(from[s],to[s]) then
          -- A native callback from an earlier removal may replace this slot.
          if removed and not only then
            local actual=xa.read(h,s)
            if not actual or not eq(actual[s],from[s]) then return false end
          end
          if inv:RemoveSlot(s,from[s].n,true)==false then return false end
          if not only then cleared[s]=true end
          removed=true
        end
      end
      for s in pairs(only or changed)do
        local a=to[s]
        if a and not eq(from[s],a) then
          local d={ItemCount=a.n,Flags=a.flags}
          if #a.hex>0 then
            local bytes={}
            for i=1,#a.hex,2 do bytes[#bytes+1]=tonumber(a.hex:sub(i,i+1),16) end
            d.ItemData=bytes
          end
          if expected then
            local actual=xa.read(h)
            if not actual or codec(actual)~=empty then return false end
          elseif only then
            local actual=xa.read(h)
            if not actual or actual[s] then return false end
          end
          local n=inv:AddToSlot(items[a.path],s,d,true)
          if not only and type(n)=="number" and n>0 and n<=a.n then
            added[s]={n=n,path=a.path,flags=a.flags,hex=a.hex}
          end
          if n~=a.n then return false end
        end
      end
      return true
    end
    local fresh=xa.read(h)
    if not fresh or codec(fresh)~=initial then return false end
    local pass,result=pcall(replace,fresh,want)
    local after=xa.read(h) or xa.read(h)
    if after and codec(after)==target then
      if not h.personal and h.a.InitialLootSpawned==false then h.a.InitialLootSpawned=true end
      return true
    end
    -- Failure in one slot must not prevent independent recoveries.
    for attempt=1,3 do
      after=after or xa.read(h)
      if after then
        if codec(after)==initial then break end
        if expected and (not removed or codec(after)~=empty) then break end
        for s in pairs(changed) do
          if not eq(after[s],have[s]) and (not have[s] or cleared[s]) then
            local current=xa.read(h)
            if current and (not current[s] or eq(current[s],added[s]))
                and (not expected or codec(current)==empty) then
              pcall(replace,current,have,{[s]=true})
            end
          end
        end
      end
      after=xa.read(h)
    end
    local last=xa.read(h)
    log("inventory4 write refused, restored="..tostring(last~=nil and codec(last)==initial).." engine="..tostring(pass and result))
    return false
  end
  return try(run)==true
end
function xa.undo(proof,old,new,guard)
  local now,id=xa.bag(guard~=nil)
  if not proof or not now or not old or not new then return false end
  if guard and (not id or guard.id~=id or guard.final~=Boxes.format(now)) then return false end
  local total,delta={},{}
  local function key(e) return e.path.."|"..e.hex.."|"..e.flags end
  local function add(t,sign)
    for _,e in pairs(t) do
      local k=key(e)
      total[k]=(total[k] or 0)+sign*e.n
    end
  end
  add(old,1);add(new,-1)
  for k,n in pairs(total)do if n~=0 then delta[k]=n end end
  add(proof,1);add(now,-1)
  for _,n in pairs(total)do if n~=0 then return false end end
  -- Reject unrelated slot changes, repacking and ambiguous swaps.
  local function compatible(from,to,sign)
    for k,v in pairs(from)do
      local other=to[k]
      if other and key(other)~=key(v) then return false end
      local n=v.n-(other and other.n or 0)
      if n>0 and (delta[key(v)] or 0)*sign<=0 then return false end
    end
    return true
  end
  if not compatible(proof,now,-1) or not compatible(now,proof,1) then return false end
  local a=W.controller
  local inv=a:GetInventoryComponent(1)
  if guard and (not ok(inv) or inv.Type~=1 or inv:GetAddress()~=guard.id) then return false end
  return xa.write({inv=inv,a=a,personal=true,observed=guard and guard.final},proof)
end

function xa.replace(expected,items)
  local a=W.controller
  if not ok(a) then return false end
  local inv=a:GetInventoryComponent(1)
  if not ok(inv) or inv.Type~=1 then return false end
  local h={inv=inv,a=a,personal=true,observed=expected}
  local current=xa.read(h)
  return current and Boxes.format(current)==expected and xa.write(h,items)
end

function api.world(r)
  return (try(function()
    local t = boatPose(r.f)
    if not t then return end
    local x, y, z, yaw = Boats.toWorld(t, r.x, r.y, r.z, r.w)
    return { x = x, y = y, z = z, p = r.p, w = yaw, r = r.r, f = r.f, deck = { r.x, r.y, r.z, r.w } }
  end))
end
function api.pose(a)
  return (try(function()
    if not ok(a) then return end
    local r = pose(a)
    -- A throw may arrive on a moving deck while the thrower is still on shore.
    -- Prefer an actual attachment; for the barge use item-local coordinates.
    local up = a:GetAttachParentActor()
    local reg = ok(up) and byAddr[up:GetAddress()]
    local key = reg and reg.boat
    if not ok(up) then r.binding="L"
    elseif key then
      local root,mesh=a:K2_GetRootComponent(),up:K2_GetRootComponent()
      if ok(root) and ok(mesh) and mesh:GetFName():ToString()=="VehicleMesh" then
        local parent=root:GetAttachParent()
        if ok(parent) and parent:GetAddress()==mesh:GetAddress() then
          r.binding="V"
          local cargo=byAddr[a:GetAddress()]
          if key=="BP_Boat_Barge_C" and cargo and cargo.pid and core.items[cargo.pid] then
            local v=root.RelativeRotation
            r.weld={p=Rot.p(v),w=Rot.w(v),r=Rot.r(v)}
          end
        end
      end
    end
    local t = boatPose(key or "BP_Boat_Barge_C")
    if t then
      local x, y, z, yaw = Boats.toDeck(t, tonumber(r.x), tonumber(r.y), tonumber(r.z), tonumber(r.w))
      if key or core.cargo.inBarge(x, y, z) then
        if key and not core.cargo.inBarge(x,y,z) then r.binding=nil end
        r.x, r.y, r.z, r.w, r.f = string.format("%.2f", x), string.format("%.2f", y), string.format("%.2f", z), string.format("%.2f", yaw), key or "BP_Boat_Barge_C"
      end
    end
    local view=core and core.build and core.build.b
    if view and view.binding then view.binding(a,r.binding) end
    return r
  end))
end

function api.describe(a)
  return (try(function()
    if not ok(a) then return end
    local inv = a.InternalInventory
    if not ok(inv) then return end
    local out, seen = {}, {}
    local function each(e)
      if type(e) == "userdata" and e:type() == "RemoteUnrealParam" then e = e:get() end
      if ok(e) then
        local p = path(e)
        if not seen[p] then
          seen[p] = true
          out[#out + 1] = p .. "=" .. string.format("%d", inv:GetNumItems(e))
        end
      end
    end
    local all = inv:GetAllItems()
    if type(all) == "table" then
      for _, e in pairs(all) do each(e) end
    else
      all:ForEach(function(_, e) each(e) end)
    end
    if #out == 0 then return end
    local r = pose(a)
    r.class = path(a:GetClass())
    r.items = table.concat(out, ";")
    if #out==1 and (r.items:find(".DA_Prop_",1,true) or r.items:find(".DA_Part_",1,true)) then
      local entries=xa.read({inv=inv,a=a})
      if entries then
        local k,v=next(entries)
        if k and not next(entries,k) and v.path.."=1"==r.items then r.flags=W.runtime.flags(r.class,v) end
      end
    end
    return r
  end))
end

function api.label(a) return (try(function() if ok(a) then return label(a) end end)) end

-- Never infer a machine identity from a distance, a matching material or
-- two nearly simultaneous births.
function xa.recyclerRoom()
  if core and core.connected and Net.connected and Net.role==core.tag then return Net.worldId end
end
function xa.recyclerMachine(k)
  if core.tag=="C" and not W.recyclerInstalled then return end
  local a=core.movers[k]
  if not ok(a) or dying(a) or not ok(world) or a:GetWorld():GetAddress()~=world:GetAddress()
      or a:GetClass():GetFName():ToString()~="BP_Module_Recycler_C" or a.IsGroundRecycler~=false
      or core.modTomb[k] or core.modEndQ[k] or stateKey(a)~=k then return end
  local reg=byAddr[a:GetAddress()]
  if not reg or reg.mover~=k or not reg.machine or #reg.machine~=3 then return end
  local box=a.Box
  if not ok(box) or box:GetFName():ToString()~="Box" or not ok(box:GetOwner())
      or box:GetOwner():GetAddress()~=a:GetAddress() then return end
  local boat=a:GetAttachParentActor()
  local parent=ok(boat) and byAddr[boat:GetAddress()]
  if not parent or parent.boat~="BP_Boat_Barge_C" or dying(boat)
      or boat:GetClass():GetFName():ToString()~=parent.boat or boat:GetWorld():GetAddress()~=world:GetAddress() then return end
  local output=a.BP_Physical_Inventory_Output
  if not ok(output) or output:GetClass():GetFName():ToString()~="BP_Physical_Inventory_Output_C"
      or not ok(output:GetOwner()) or output:GetOwner():GetAddress()~=a:GetAddress()
      or not ok(output.TargetInventory) or not ok(a.OutputInventoryNew)
      or output.TargetInventory:GetAddress()~=a.OutputInventoryNew:GetAddress() then return end
  local seen={}
  local roles={VoyageBaseInventory=4,OutputInventoryNew=1,HiddenPhysicalRecycleInventory=4}
  for i,key in ipairs(reg.machine) do
    local b=boxes.boxes[key]
    local h=b and b.recycler and b.h
    if key~=k.."#inv"..i or not h or not ok(h.a) or h.a:GetAddress()~=a:GetAddress()
        or not ok(h.inv) or not ok(h.inv:GetOwner()) or h.inv:GetOwner():GetAddress()~=a:GetAddress()
        or h.inv:GetWorld():GetAddress()~=world:GetAddress() then return end
    local name=h.inv:GetFName():ToString()
    if seen[name] or not roles[name] or h.inv.Type~=roles[name]
        or not ok(a[name]) or a[name]:GetAddress()~=h.inv:GetAddress() then return end
    seen[name]=true
  end
  return a
end
-- Only override the start query for this verified guest replica. Existing
-- interactions, output queues, power and the damage volume remain native.
function xa.recyclerStart()
  if W.recyclerInstalled then return end
  local path="/Game/Blueprints/Modules/Utility/BP_Module_MasterRecycler.BP_Module_MasterRecycler_C:CanStartRecycling"
  local success,pre,post=pcall(RegisterHook,path,function(ctx)
    if not W.recycler7 or not xa.recyclerRoom() or core.tag~="C" then return end
    local blocked=try(function()
      local a=ctx:get()
      local addr=ok(a) and a:GetAddress()
      local reg=addr and byAddr[addr]
      local verified=reg and W.recycler7:passive(reg,os.clock())
      if not verified or verified:GetAddress()~=addr then return end
      if not reg.recyclerBlocked then
        reg.recyclerBlocked=true
        log("recycler7 guest waiting for host input and output")
      end
      -- The guest's manual input is not a transfer to the host. Leave
      -- the contents alone, so it is still possible to take them back.
      local manual=try(function()return a.VoyageBaseInventory:GetNumOccupiedSlots() end)
      if manual==0 then reg.recyclerWarning=nil
      elseif manual and manual>0 and not reg.recyclerWarning then
        reg.recyclerWarning=true
        log("recycler7 guest menu input is local, retrieve before continuing")
      end
      return true
    end)
    if blocked then return false end
  end)
  W.recyclerInstalled=success and (type(pre)=="number" and pre>0 or type(post)=="number" and post>0)
  log("recycler7 start hook="..tostring(W.recyclerInstalled))
end
function W.recyclerHook()
  try(xa.recyclerStart)
  if core.tag=="H" and W.recyclerInputs==nil then
    W.recyclerInputs=require("recycler_intake").install(function()
      if W.recyclerInputs and xa.recyclerRoom() and core.tag=="H" then return W.recycler7 end
    end)
    log("recycler7 input hooks="..tostring(W.recyclerInputs))
  end
  if W.recyclerEvents==nil then
    W.recyclerEvents=require("recycler_output").install(function()
      if W.recyclerEvents and xa.recyclerRoom() then return W.recycler7 end
    end,log)
    log("recycler7 output hooks="..tostring(W.recyclerEvents))
  end
end
function xa.recyclerBody(a)
  if not ok(a) or dying(a) or not ok(world) or a:GetWorld():GetAddress()~=world:GetAddress()
      or not ok(subsystem)
      or path(a:GetClass())~="/Game/Blueprints/BP_DynamicMeshActor.BP_DynamicMeshActor_C"
      or not W.runtime.registered(subsystem,a,a:GetClass()) then return end
  local pid,inv=pidOf(a,true),a.InternalInventory
  if not pid or not ok(inv) or not ok(inv:GetOwner())
      or inv:GetOwner():GetAddress()~=a:GetAddress() or inv:GetNumOccupiedSlots()~=1 then return end
  local slots=xa.read({inv=inv,a=a})
  if not slots then return end
  local k,v=next(slots)
  if k~=nil and not next(slots,k) and v.flags==0 and v.hex=="" then
    return {pid=pid,addr=a:GetAddress(),path=v.path,count=v.n}
  end
end
function xa.recyclerVerify(pid,a,p,n)
  local v=xa.recyclerBody(a)
  local reg=v and byAddr[v.addr]
  return reg and reg.pid==pid and v.pid==pid and v.path==p and v.count==n
end
function xa.recyclerApi()
  return {room=xa.recyclerRoom,machine=xa.recyclerMachine,verify=xa.recyclerVerify,body=xa.recyclerBody,
    timer=require("recycler_timer").new(log,os.clock,StaticFindObject,LoopInGameThreadWithDelay),
    path=path,registered=function(address)return byAddr[address] end,
    world=function()if ok(world) then return world:GetAddress() end end}
end
function api.itemConsumption(pid,a,id,mark)
  if W.recycler7 and xa.recyclerRoom() and core.tag=="H" then
    return (try(require("recycler_intake").ticket,W.recycler7,pid,a,id,mark))
  end
end
function api.itemConsumed(pid,id,mark,ticket)
  if W.recycler7 and xa.recyclerRoom() and core.tag=="H" then
    return try(require("recycler_intake").consumed,W.recycler7,pid,id,mark,ticket)==true
  end
end
function api.itemOrigin(pid,a,nearby)
  if not W.recycler7 or not xa.recyclerRoom() or not W.recycler7.births[pid] then return end
  return (try(function()
    local addr=ok(a) and a:GetAddress()
    local reg=addr and byAddr[addr]
    if not reg or reg.pid~=pid then return end
    local decision,birth=W.recycler7:origin(pid,addr,a,os.clock())
    if birth then reg.recycler7=birth end
    return decision
  end))
end
function api.itemPublished(pid,a,n,rec)
  if not W.recycler7 or not xa.recyclerRoom() or core.tag~="H" then return end
  try(function()
    local reg=ok(a) and byAddr[a:GetAddress()]
    if not reg or reg.pid~=pid then return end
    local t=reg.recycler7
    local source=t and t.world==xa.recyclerRoom() and t.reg.mover==t.key and W.recycler7.bindings[t.reg]
        and t.path.."="..t.count==rec.items and t.key or nil
    W.recycler7:published(pid,a,n,rec,source)
  end)
end

local unknownSock = {}
local Cable = { blocked = {}, items = {} }
local inHand, still, known = nil, {}, {}

-- UE callbacks can invalidate an endpoint or replace the avatar even during
-- a successful call. Never infer ownership just from a non-null wrapper.
function Cable.id(o)
  if ok(o) then return o:GetAddress() end
end
function Cable.live(a)
  return ok(world) and ok(a) and not dying(a) and Cable.id(a:GetWorld()) == world:GetAddress()
end
function Cable.owned(part, actor)
  return ok(part) and Cable.id(part:GetOwner()) == actor:GetAddress()
      and Cable.id(part:GetWorld()) == world:GetAddress()
end
-- Components of streamed actors report the playable world even when the
-- actor reports a separate boat instance or World Partition cell. Require
-- the registered identity and live mount, never just a matching map name.
function Cable.socketOwner(s, key, registration)
  local owner = s:GetOwner()
  if not ok(owner) or dying(owner) or registration and owner:GetAddress() ~= registration.owner then return false end
  local level = owner:GetWorld()
  if not ok(level) then return false end
  local kind = key:match("^(BP_Boat_[%w_]-_C)%d+LevelInstance")
  if kind then
    local entry = boats and boats.boats[kind]
    local boat = entry and entry.h
    if not Cable.live(boat) or Cable.id(owner:GetOwner()) ~= boat:GetAddress() then return false end
    local n = owner:GetFName():ToString()
    if n:find(boat:GetFName():ToString() .. "LevelInstance", 1, true) ~= 1
        or key ~= n .. "/" .. s:GetFName():ToString() then return false end
    local part = owner
    for _ = 1, 8 do
      part = part:GetAttachParentActor()
      if not ok(part) or dying(part) then return false end
      if part:GetAddress() == boat:GetAddress() then return true end
    end
  elseif key:find("^/Game/Maps/[^/]+/_Generated_/") then
    local map = world:GetFName():ToString()
    if level:GetFName():ToString() ~= map then return false end
    local p = path(owner)
    return p:find("/Game/Maps/" .. map .. "/_Generated_/", 1, true) == 1
        and p:find("." .. map .. ":PersistentLevel.", 1, true) ~= nil
        and p:find("_UAID_", 1, true) ~= nil and key == p .. "/" .. s:GetFName():ToString()
  else
    return level:GetAddress() == world:GetAddress()
  end
  return false
end
function Cable.socket(s)
  local addr = Cable.id(s)
  local key = addr and sockKey[addr]
  local slot = key and core and core.socks[key]
  if slot and Cable.id(slot.h) == addr and ok(world) and Cable.id(s:GetWorld()) == world:GetAddress()
      and Cable.socketOwner(s, key, slot.registration) then return key end
end
function Cable.distance(p, q)
  if not p or not q then return math.huge end
  local d = (p.X - q.X) ^ 2 + (p.Y - q.Y) ^ 2 + (p.Z - q.Z) ^ 2
  return d >= 0 and math.sqrt(d) or math.huge
end
function Cable.pair(s, o)
  return Cable.socket(s) and Cable.socket(o) and s:GetAddress() ~= o:GetAddress()
      and Cable.distance(s:K2_GetComponentLocation(), o:K2_GetComponentLocation()) < 100000
end
function Cable.linked(s, o)
  return Cable.pair(s, o) and Cable.id(s:GetConnectedSocket()) == o:GetAddress()
      and Cable.id(o:GetConnectedSocket()) == s:GetAddress()
end

function api.peer(s)
  return (try(function()
    if not Cable.socket(s) then return nil end
    local o = s:GetConnectedSocket()
    if not ok(o) then return "-" end
    local k = Cable.socket(o)
    if k then return k end
    local owner = o:GetOwner()
    if ok(owner) and ok(pawn) and owner:GetAddress() == pawn:GetAddress() then return "@" end
    local oa = o:GetAddress()
    if not unknownSock[oa] then
      unknownSock[oa] = true
      log("socket not shared: " .. o:GetFullName())
    end
  end))
end

function api.hasCable(s)
  return (try(function()
    if not Cable.socket(s) then return nil end
    return s:IsSocketConnectedOrHasCable() and true or false
  end))
end

-- Only skip idle polls. Keep sampling both live fields at the same rate.
-- A change, incomplete mapping or pawn socket always takes the full path
-- (including streamed owner name, cell and boat attachment checks).
function Cable.socketUnchanged(key, slot)
  local s, reg, last = slot.h, slot.registration, slot.last
  if not reg or not reg.owner or not last or last == "@" or slot.has == nil or not core or core.socks[key] ~= slot
      or reg[1] ~= key or sockKey[reg[2]] ~= key or Cable.id(s) ~= reg[2]
      or not ok(world) or Cable.id(s:GetWorld()) ~= world:GetAddress() then return false end
  local owner = s:GetOwner()
  if Cable.id(owner) ~= reg.owner or owner:IsActorBeingDestroyed() then return false end
  local o = s:GetConnectedSocket()
  if ok(o) then
    local a, peer = o:GetAddress(), core.socks[last]
    if not peer or not peer.registration or sockKey[a] ~= last or Cable.id(peer.h) ~= a
        or Cable.id(o:GetOwner()) ~= peer.registration.owner then return false end
  elseif last ~= "-" then return false end
  return ok(s) and (s:IsSocketConnectedOrHasCable() and true or false) == slot.has
end
function api.socketUnchanged(key, slot)
  return (try(Cable.socketUnchanged, key, slot))
end
local cableClass
local function isCable(a)
  if not ok(cableClass) then cableClass = StaticFindObject("/Script/Voyage.ModulesConnectCable") end
  return ok(a) and ok(cableClass) and a:IsA(cableClass)
end

function Cable.parts(c, h)
  if not isCable(c) or not Cable.live(c) or Cable.blocked[c:GetAddress()] then return false end
  local a, b, cc = c.SphereA, c.SphereB, c.Cable
  return Cable.owned(a, c) and Cable.owned(b, c) and Cable.owned(cc, c)
      and a:GetAddress() ~= b:GetAddress()
      and (not h or h.ca == c:GetAddress() and h.first == a:GetAddress() and h.last == b:GetAddress()
          and h.cc == cc:GetAddress() and h.wid == world:GetAddress())
end
function Cable.record(c, s)
  return { c = c, ca = c:GetAddress(), first = c.SphereA:GetAddress(), last = c.SphereB:GetAddress(),
    cc = c.Cable:GetAddress(), wid = world:GetAddress(), s = s, key = sockKey[s:GetAddress()],
    sa = s:GetAddress(), owner = s:GetOwner():GetAddress(), t = os.clock() }
end
function Cable.positions(c, s, h)
  local key = Cable.socket(s)
  if not key or not Cable.parts(c, h) or h and (key ~= h.key or h.sa ~= s:GetAddress()
      or h.owner ~= s:GetOwner():GetAddress()) then return end
  return c.SphereA:K2_GetComponentLocation(), c.SphereB:K2_GetComponentLocation(), s:K2_GetComponentLocation()
end
function Cable.sample(c, s, h)
  local a, b, at = Cable.positions(c, s, h)
  if not a or Cable.distance(a, b) >= 100000 or math.min(Cable.distance(a, at), Cable.distance(b, at)) > 350 then return end
  return a, b, at
end

local function heldCable(p)
  if not Cable.live(p) then return end
  local comp = p:GetGrabbedObject()
  if not ok(comp) then return end
  local a = comp:GetOwner()
  if not Cable.parts(a) then return end
  local sa, sb = a.SphereA, a.SphereB
  if sa:GetAddress() == comp:GetAddress() then return a, sa, sb end
  if sb:GetAddress() == comp:GetAddress() then return a, sb, sa end
end
local function socketOf(sphere)
  local c = sphere
  for _ = 1, 6 do
    if not ok(c) then return end
    local k = sockKey[c:GetAddress()]
    if k then return Cable.socket(c), c end
    c = c:GetAttachParent()
  end
end
function api.hand()
  return try(function()
    if not ok(pawn) then return end
    local a, sp, other = heldCable(pawn)
    if not a then return end
    local k, s = socketOf(other)
    if not k or not Cable.sample(a, s)
        or Cable.distance(sp:K2_GetComponentLocation(), pawn:K2_GetActorLocation()) > 350 then return end
    local it = a.CableItem
    return k, ok(it) and path(it) or ""
  end)
end
local function avatar()
  local a = W.avatar and W.avatar()
  if ok(a) and not dying(a) and not (ok(pawn) and a:GetAddress() == pawn:GetAddress()) then return a end
end
local RESULT = { [0] = "ok", "not a character", "no cable", "cable not found", "socket in use", "one end connected",
  "wrong cable", "invalid operation", "switch cable", "reel in" }
local function plug(s, p)
  local r = s:ConnectCableToSocket(p)
  log("ConnectCableToSocket = " .. tostring(r) .. " " .. tostring(RESULT[r] or ""))
  return r
end
local thaw
local function remember(s, c) known[s:GetAddress()] = Cable.record(c, s) end
local function touches(c, me)
  for _, sp in ipairs({ c.SphereA, c.SphereB }) do
    local key, at = socketOf(sp)
    if key and at:GetAddress() == me then return true end
  end
  return false
end
local function cableLib() return StaticFindObject("/Script/Voyage.Default__VoyageMiscBlueprintFunctionLibrary") end
local function nativeCable(s)
  local good, nc = pcall(function()
    local lib = cableLib()
    if not ok(lib) then return end
    local c = lib:GetCableFromSocket(s)
    if ok(c) then return c end
  end)
  if good then return nc end
end
local function claimedByOther(c, s, o)
  local a, b = nativeCable(s), nativeCable(o)
  return a and a:GetAddress() ~= c:GetAddress() or b and b:GetAddress() ~= c:GetAddress()
end
local function cableOf(s)
  if not Cable.socket(s) then return end
  local me = s:GetAddress()
  local nc = nativeCable(s)
  if nc then
    if Cable.sample(nc, s) then return nc end
    return
  end
  if inHand and inHand.sa == me then
    if Cable.sample(inHand.c, s, inHand) then return inHand.c end
    return
  end
  for addr, c in pairs(allCables) do
    if not Cable.live(c) then allCables[addr] = nil
    elseif Cable.parts(c) and touches(c, me) and Cable.sample(c, s) then return c end
  end
  local h = known[me]
  if h and Cable.sample(h.c, s, h) and s:IsSocketConnectedOrHasCable() then return h.c end
  known[me] = nil
end

local function cableAt(s)
  local c = cableOf(s)
  if not c then return end
  local key = sockKey[s:GetAddress()]
  local a, b = socketOf(c.SphereA), socketOf(c.SphereB)
  if a == key and b ~= key then return c, c.SphereB end
  if b == key and a ~= key then return c, c.SphereA end
  -- A missing attach parent is possible right after BreakConnection. Accept
  -- only one unambiguous nearby anchor, never a guess between loose ends.
  local x, y, at = Cable.sample(c, s)
  if not x then return end
  local left, right = Cable.distance(x, at) < 80, Cable.distance(y, at) < 80
  if left ~= right then return c, left and c.SphereB or c.SphereA end
end

local function quiet(cc) if cc.bEnableCableToCableCollision then cc.bEnableCableToCableCollision = false end end
local function resize(c, n, side)
  if n <= 0 then return end
  local k = #c.Cable.Particles
  if k < 2 or k >= 400 then return end
  quiet(c.Cable)
  if c.Cable.NumSegments ~= k - 1 then c.Cable.NumSegments = k - 1 end
  c:AddSegments(side, math.min(n, 400 - k))
end
local function pin(c, sp, on)
  local first = c.SphereA:GetAddress() == sp:GetAddress()
  local cc = c.Cable
  if first then cc.bAttachStart = on else cc.bAttachEnd = on end
  if first then c.bDisconnectedA = not on else c.bDisconnectedB = not on end
  cc:WakeUp()
end
function Cable.localHand(c)
  if not Cable.live(pawn) then return true end
  local x = pawn:GetGrabbedObject()
  return ok(x) and Cable.id(x:GetOwner()) == c:GetAddress()
end

-- Do not try to release, reattach or reacquire a suspect component. Quarantine
-- that actor until EndPlay. A replacement cable has its own identity.
function Cable.stop(h, reason, away)
  if inHand and inHand.ca == h.ca then h, inHand = inHand, nil end
  still[h.ca], allCables[h.ca], Cable.items[h.key] = nil, nil, nil
  for k, r in pairs(known) do if r.ca == h.ca then known[k] = nil end end
  if core then
    local slot = core.socks[h.key]
    if slot and (slot.h == h.s or slot.registration and slot.registration[2] == h.sa) then slot.noVirtual = true end
    core:cancelCable(h.key)
  end
  if Cable.blocked[h.ca] then return end
  Cable.blocked[h.ca] = true
  log("cable7 stopped: " .. reason .. (away and string.format(", away %.0f cm", away) or ""))
  -- Restore the actor flag only. No calls on the rejected endpoints.
  if h.snap ~= nil and h.wid == Cable.id(world) and Cable.live(h.c) and Cable.id(h.c) == h.ca and isCable(h.c) then
    h.c.bCanSnapFromStretching = h.snap
  end
end

function Cable.physicalOnly(s)
  local key = sockKey[s:GetAddress()]
  local slot = key and core.socks[key]
  return Core.mooring(key) or slot and slot.noVirtual
end
function Cable.freeEnd(h)
  local p = h.sp:GetAttachParent()
  if not ok(p) or p:GetAddress() == h.target then return true end
  if not Cable.owned(p, h.c) then return false end
  local k = socketOf(p)
  return not k or k == h.key
end
function Cable.grip(h, creating)
  if not Cable.live(h.a) or Cable.id(avatar()) ~= h.aa or Cable.id(h.a) ~= h.aa
      or not Cable.owned(h.to, h.a) or Cable.id(h.bone and h.a.Mesh or h.a:K2_GetRootComponent()) ~= h.target
      or Cable.id(h.to) ~= h.target or Cable.id(h.sp) ~= h.endId then return end
  local a, b, at = Cable.positions(h.c, h.s, h)
  if not a or Cable.localHand(h.c) or ok(h.s:GetConnectedSocket()) then return end
  local e, anchor, fixed = a, b, h.c.SphereB
  if h.endId == h.last then e, anchor, fixed = b, a, h.c.SphereA elseif h.endId ~= h.first then return end
  local away = Cable.distance(e, h.a:K2_GetActorLocation())
  -- Plugging a new cable briefly places its end at the local pawn.
  if away > 350 and not (creating and away < 100000 and
      math.min(Cable.distance(e, at), Cable.distance(e, pawn:K2_GetActorLocation())) <= 350) then return nil, away end
  if Cable.distance(e, anchor) >= 100000 or Cable.distance(anchor, at) > 350 then return nil, away, nil, "geometry" end
  local key, mapped = socketOf(fixed), nativeCable(h.s)
  if key and key ~= h.key then return nil, away, nil, "anchor" end
  if mapped and mapped:GetAddress() ~= h.ca then return nil, away, nil, "other cable" end
  if not key and not mapped and not h.s:IsSocketConnectedOrHasCable() then return nil, away, nil, "no cable" end
  if not Cable.freeEnd(h) then return nil, away, nil, "parent" end
  return e, away, at
end

function Cable.check(h, stage, creating)
  local e, away, at, reason = Cable.grip(h, creating)
  if not e then Cable.stop(h, reason and stage .. " (" .. reason .. ")" or stage, away) end
  return e, away, at
end

local function letGo(physics)
  local h = inHand
  inHand = nil
  if not h then return true end
  local good, released = pcall(function()
    if not Cable.check(h, "before drop") then return false end
    if h.snap ~= nil then h.c.bCanSnapFromStretching = h.snap; h.snap = nil end
    if Cable.id(h.sp:GetAttachParent()) == h.target then
      h.sp:K2_DetachFromComponent(1, 1, 1, true)
      if not Cable.check(h, "after detach") then return false end
    end
    pin(h.c, h.sp, false)
    if not Cable.check(h, "after unpin") then return false end
    if physics then h.sp:SetSimulatePhysics(true) end
    return true
  end)
  if not good then Cable.stop(h, "drop error"); return false end
  return released
end
local function freeHands()
  return Cable.live(pawn) and not ok(pawn:GetGrabbedObject()) and Cable.owned(pawn.PhysicsGrabber, pawn)
end

local function borrow(item, f)
  local inv = pawn.WeightInventory
  if not ok(inv) or not ok(item) then return end
  local before = inv:GetNumItems(item)
  if type(before) ~= "number" or before < 0 then return end
  if before < 10 then inv:AddItem(item, { ItemCount = 10 }, true, false) end
  local good, result = pcall(f)
  if ok(inv) and ok(item) then
    local now = inv:GetNumItems(item)
    if now > before then inv:RemoveItem(item, now - before, -1, true)
    elseif now < before then inv:AddItem(item, { ItemCount = before - now }, true, true) end
  end
  if good then return result end
  log("cable error: " .. tostring(result))
end
local HANDS = { "hand_r", "r_hand", "Hand_R", "RightHand", "ik_hand_r" }
local function toAvatar(a, h, sp, creating)
  if not Cable.live(a) or not Cable.sample(h.c, h.s, h) or not ok(sp) then return end
  local mesh, bone = a.Mesh, nil
  if ok(mesh) then
    for _, n in ipairs(HANDS) do
      if mesh:DoesSocketExist(FName(n)) then bone = n; break end
    end
  end
  local to = ok(mesh) and bone and mesh or a:K2_GetRootComponent()
  if not Cable.owned(to, a) then return end
  h.a, h.aa, h.sp, h.endId = a, a:GetAddress(), sp, sp:GetAddress()
  h.to, h.target, h.bone = to, to:GetAddress(), bone
  if not Cable.check(h, "before attach", creating) then return end
  quiet(h.c.Cable)
  sp:SetSimulatePhysics(false)
  if not Cable.check(h, "after physics", creating) then return end
  local r = sp:K2_AttachToComponent(to, bone and FName(bone) or none(), 2, 2, 1, false)
  if not r then
    if Cable.grip(h, creating) then sp:SetSimulatePhysics(true) end
    return Cable.stop(h, "attach refused")
  end
  if not Cable.check(h, "after attach") then return end
  pin(h.c, sp, true)
  if not Cable.check(h, "after pin") then return end
  h.snap = h.c.bCanSnapFromStretching
  h.c.bCanSnapFromStretching = false
  inHand = h
  remember(h.s, h.c)
  log("avatar: holding cable = " .. tostring(r) .. ", bone " .. tostring(bone))
  return true
end

function api.hold(s, itemPath, peerSock)
  return try(function()
    local key = Cable.socket(s)
    if not key or Core.mooring(key) or itemPath == Core.MOORING_ITEM or not Cable.live(pawn) then return end
    local a = avatar()
    if not a or not Cable.live(a) then return false end
    if inHand and inHand.key == key then
      if Cable.check(inHand, "duplicate hold") then return true end
      return
    end
    if inHand and not letGo(true) then return end
    local c, sp = cableAt(s)
    if c then
      if Cable.localHand(c) or itemPath and (not ok(c.CableItem) or path(c.CableItem) ~= itemPath) then return end
      local h = Cable.record(c, s)
      local away = Cable.distance(sp:K2_GetComponentLocation(), a:K2_GetActorLocation())
      if away > 350 then return Cable.stop(h, "before break", away) end
      if peerSock then
        local target = socketOf(sp)
        if not Cable.linked(s, peerSock) or target and target ~= Cable.socket(peerSock)
            or claimedByOther(c, s, peerSock)
            or Cable.distance(sp:K2_GetComponentLocation(), peerSock:K2_GetComponentLocation()) > 350 then return end
      elseif ok(s:GetConnectedSocket()) then return end
      thaw(h.ca)
      if not Cable.sample(c, s, h) then return Cable.stop(h, "after thaw") end
      if peerSock then
        if not Cable.linked(s, peerSock) or claimedByOther(c, s, peerSock) then return end
        log("detaching the cable end for the avatar")
        local peerId = peerSock:GetAddress()
        peerSock:BreakConnection(nil)
        known[peerId] = nil
        if not Cable.sample(c, s, h) or ok(s:GetConnectedSocket()) then return Cable.stop(h, "after break") end
      end
      return toAvatar(a, h, sp)
    end
    if peerSock or ok(s:GetConnectedSocket()) or s:IsSocketConnectedOrHasCable() then return end
    if not itemPath or Cable.distance(s:K2_GetComponentLocation(), a:K2_GetActorLocation()) > 350 then return end
    Cable.items[key] = itemPath
    if not freeHands() then return false end
    local item = asset(itemPath)
    if not ok(item) then return end
    return borrow(item, function()
      if not freeHands() or Cable.socket(s) ~= key or s:IsSocketConnectedOrHasCable() then return end
      log("creating the cable")
      if plug(s, pawn) ~= 0 then return end
      local hc, hs = heldCable(pawn)
      if not hc or not Cable.sample(hc, s) or Cable.id(hc.CableItem) ~= item:GetAddress()
          or not Cable.owned(pawn.PhysicsGrabber, pawn) then return end
      local h = Cable.record(hc, s)
      allCables[h.ca] = hc
      pawn.PhysicsGrabber:ReleaseObject(false)
      if not Cable.sample(hc, s, h) then return Cable.stop(h, "after release") end
      return toAvatar(a, h, hs, true)
    end)
  end)
end
function api.drop(key)
  if inHand and (not key or inHand.key == key) then
    log("avatar: drops the cable")
    letGo(true)
  end
end
function api.removeCable(s)
  try(function()
    local key = Cable.socket(s)
    if not key then return end
    local c = cableOf(s)
    if inHand and inHand.key == key then
      if not c or c:GetAddress() ~= inHand.ca then return Cable.stop(inHand, "removed or replaced") end
      if not letGo(false) then return end
    end
    Cable.items[key] = nil
    local a = avatar()
    if not c or not Cable.live(a) or not Cable.sample(c, s) or Cable.localHand(c)
        or ok(s:GetConnectedSocket()) or not s:IsSocketConnectedOrHasCable() then return end
    still[c:GetAddress()], known[s:GetAddress()] = nil, nil
    log("cable removed: " .. tostring(key))
    s:ReleaseSocketCable(a)
  end)
end

local nextGrow, lastShape = 0, 0
function Cable.grow(h, now)
  local e, away, at = Cable.check(h, "hold")
  if not e then return end
  local measured = away
  local parent = h.sp:GetAttachParent()
  if not ok(parent) or parent:GetAddress() ~= h.target then
    h.lost = (h.lost or 0) + 1
    local attached = h.sp:K2_AttachToComponent(h.to, h.bone and FName(h.bone) or none(), 2, 2, 1, false)
    if not attached then return Cable.stop(h, "reattach refused") end
    e, away, at = Cable.check(h, "after reattach")
    if not e then return end
  end
  pin(h.c, h.sp, true)
  if now - h.t > 0.8 and not h.checked then
    h.checked = true
    log(string.format("held cable: distance from avatar %.0f, reattached %d, method attach", measured, h.lost or 0))
  end
  if not Cable.check(h, "after wake") or now - lastShape < 1 or h.c.Cable.bDisableSimulation then return end
  local d, len = Cable.distance(at, e), h.c:GetCableLength()
  if len and len > 0 and d * 1.15 > len and (h.grown or 0) < 400 and #h.c.Cable.Particles < 400 then
    h.grown = (h.grown or 0) + 1
    resize(h.c, 1, h.endId == h.first and 0 or 1)
    Cable.check(h, "after growth")
  end
end
local function growHeld(now)
  if not inHand or now < nextGrow then return end
  nextGrow = now + 0.1
  local h = inHand
  local good, why = pcall(Cable.grow, h, now)
  if not good then Cable.stop(h, "hold error"); error(why) end
end
local function redraw(cc)
  if cc:IsVisible() then
    cc:SetVisibility(false, false)
    if not ok(cc) then return false end
    cc:SetVisibility(true, false)
  end
  return ok(cc)
end
thaw = function(addr)
  local e = still[addr]
  still[addr] = nil
  if e and e.frozen and Cable.sample(e.c, e.s, e) then
    e.c.Cable.bDisableSimulation = false
    e.c.Cable:WakeUp()
  end
end
local function ends(c)
  local a, b = c.SphereA:K2_GetComponentLocation(), c.SphereB:K2_GetComponentLocation()
  return { a.X, a.Y, a.Z, b.X, b.Y, b.Z }
end
local nextStill, stillLog = 0, 0
local function near(sp, s)
  local a, b = sp:K2_GetComponentLocation(), s:K2_GetComponentLocation()
  return (a.X - b.X) ^ 2 + (a.Y - b.Y) ^ 2 + (a.Z - b.Z) ^ 2 < 80 * 80
end

local function fixEnds(c, s, o)
  if not Cable.linked(s, o) or not Cable.sample(c, s) or Cable.localHand(c)
      or inHand and inHand.ca == c:GetAddress() or claimedByOther(c, s, o) then return false end
  local h = Cable.record(c, s)
  local A, B = c.SphereA, c.SphereB
  local as, ao, bs, bo = near(A, s), near(A, o), near(B, s), near(B, o)
  if (as and bo) or (ao and bs) then return false end
  local bad, to
  if as or ao then bad, to = B, as and o or s
  elseif bs or bo then bad, to = A, bs and o or s
  else return false end
  local function valid()
    return Cable.sample(c, s, h) and Cable.linked(s, o) and not claimedByOther(c, s, o)
        and Cable.distance(bad:K2_GetComponentLocation(), to:K2_GetComponentLocation()) <= 350
  end
  if not valid() then return false end
  bad:SetSimulatePhysics(false)
  if not valid() then return false end
  if ok(bad:GetAttachParent()) then
    bad:K2_DetachFromComponent(1, 1, 1, false)
    if not valid() then return false end
  end
  if not bad:K2_AttachToComponent(to, none(), 2, 2, 1, false) or not valid() then return false end
  pin(c, bad, true)
  if not valid() then return false end
  local p = bad:K2_GetComponentLocation()
  log(string.format("cable end put back on its socket: %.0f %.0f %.0f, done %s", p.X, p.Y, p.Z, tostring(near(bad, to))))
  return true
end
W.fixEnds = fixEnds
local function settle(now)
  if now < nextStill or not next(still) then return end
  nextStill = now + 0.1
  local mine = ok(pawn) and heldCable(pawn) or nil
  for addr, e in pairs(still) do
    try(function()
      if not Cable.sample(e.c, e.s, e) then still[addr] = nil; return end
      local peer = e.s:GetConnectedSocket()
      local linked = ok(peer) and Cable.linked(e.s, peer)
      local count = #e.c.Cable.Particles
      if not e.frozen and count ~= e.count then
        e.count = count
        return
      end
      local held = (mine and mine:GetAddress() == addr) or (inHand and inHand.ca == addr)
      if linked and (e.fixes or 0) < 6 and not held then
        local repaired = fixEnds(e.c, e.s, peer)
        if not Cable.sample(e.c, e.s, e) or not Cable.linked(e.s, peer) then still[addr] = nil; return end
        if repaired then
          e.fixes = (e.fixes or 0) + 1
          if e.frozen then
            e.at = ends(e.c)
            if not redraw(e.c.Cable) or not Cable.sample(e.c, e.s, e) then still[addr] = nil; return end
          end
        end
      end
      if e.frozen then
        local p, moved = ends(e.c), false
        for i = 1, 6 do if math.abs(p[i] - e.at[i]) > 8 then moved = true end end
        if not linked or held or moved then thaw(addr) end
      elseif linked and not held and e.shaped and count >= 2 and count == e.count then

        local a, b = e.c.SphereA:GetAttachParent(), e.c.SphereB:GetAttachParent()
        if (ok(a) and W.boatOf(a)) or (ok(b) and W.boatOf(b)) then still[addr] = nil; return end
        e.frozen, e.at = true, ends(e.c)
        local cc = e.c.Cable
        cc.bDisableSimulation = true
        if not redraw(cc) or not Cable.sample(e.c, e.s, e) then still[addr] = nil; return end
        if stillLog < 12 and #cc.Particles >= 2 then
          stillLog = stillLog + 1
          local ps = cc.Particles
          local f, l = ps[1].position, ps[#ps].position
          log(string.format("connected cable kept still: %d points, length %.0f, ends %.0f %.0f %.0f / %.0f %.0f %.0f, shape %.0f %.0f %.0f / %.0f %.0f %.0f", #ps, cc.CableLength,
            e.at[1], e.at[2], e.at[3], e.at[4], e.at[5], e.at[6], f.X, f.Y, f.Z, l.X, l.Y, l.Z))
        end
      elseif now - e.t > 8 then
        still[addr] = nil
      end
    end)
  end
end
W.still = function() return still end

local shapeLog = 0
function Cable.orientation(pts, a, b)
  if not a or not b then return end
  local function d2(p, x) return (p[1] - x.X) ^ 2 + (p[2] - x.Y) ^ 2 + (p[3] - x.Z) ^ 2 end
  local forward = math.max(d2(pts[1], a), d2(pts[#pts], b))
  local reverse = math.max(d2(pts[#pts], a), d2(pts[1], b))
  if math.min(forward, reverse) <= 350^2 then return reverse < forward end
end
function api.shape(s)
  return (try(function()
    local c = cableOf(s)
    if not c then return end
    local ps = c.Cable.Particles
    local n = #ps
    if n < 2 or n > 400 then return end
    local pts, out = {}, {}
    for i = 1, n do
      local p = ps[i].position
      pts[i] = {p.X, p.Y, p.Z}
    end
    if not Core.cableShape(pts, c.Cable.CableLength) or Cable.orientation(pts, Cable.sample(c, s)) == nil then return end
    for i,p in ipairs(pts) do out[i] = string.format("%.1f,%.1f,%.1f", p[1], p[2], p[3]) end
    return table.concat(out, ";") .. "\t" .. string.format("%.1f", c.Cable.CableLength)
  end))
end
function api.setShape(s, pts, len)
  try(function()
    local key = Cable.socket(s)
    if not key then return end
    if inHand and inHand.key == key and not Cable.check(inHand, "before shape") then return end
    if core.remoteHand and core.remoteHand.key == key and not core.remoteHand.attached then return end
    local c = cableOf(s)
    if not c or Cable.localHand(c) then return end
    local h = Cable.record(c, s)
    local cc = c.Cable
    local rev = Cable.orientation(pts, Cable.sample(c, s, h))
    if rev == nil then return end
    lastShape = os.clock()
    quiet(cc)
    local ps = cc.Particles
    local n = #ps

    local fz = still[c:GetAddress()]
    if n >= 2 and n < #pts and not (fz and fz.frozen) and not cc.bDisableSimulation and not ok(s:GetConnectedSocket()) then
      local want = math.max(#pts, (c.MinSegments or 1) + 1, 2)
      local diff = math.min(20, want - n)
      if diff > 0 then
        resize(c, diff, c.bDisconnectedA and 0 or 1)
        if not Cable.sample(c, s, h) then return Cable.stop(h, "shape resize") end
        ps = cc.Particles
        n = #ps
      end
    end
    if n < 2 or n > 400 then return end
    for i = 1, n do
      local f = (i - 1) / (n - 1)
      if rev then f = 1 - f end
      local q = f * (#pts - 1) + 1
      local k = math.min(math.floor(q), #pts - 1)
      local u, p, r = q - k, pts[k], pts[k + 1]
      local x, y, z = p[1] + (r[1] - p[1]) * u, p[2] + (r[2] - p[2]) * u, p[3] + (r[3] - p[3]) * u
      local e = ps[i]
      local pos, old = e.position, e.OldPosition
      pos.X, pos.Y, pos.Z = x, y, z
      old.X, old.Y, old.Z = x, y, z
    end

    if len and len > 1 and len < 100000 then cc.CableLength = len end
    cc:WakeUp()
    if not Cable.sample(c, s, h) then return Cable.stop(h, "shape wake") end
    if not redraw(cc) or not Cable.sample(c, s, h) then return Cable.stop(h, "shape redraw") end
    -- WakeUp and redraw can rebuild the native particle array. Never index
    -- it with a count captured before either call, even for diagnostics.
    if #cc.Particles ~= n then return end
    local ca = h.ca
    local e = still[ca]
    if e and Cable.sample(e.c, e.s, e) then
      e.t, e.shaped = os.clock(), true
      if e.frozen then e.at = ends(c) end
    else
      h.shaped, still[ca] = true, h
    end
    if shapeLog < 3 then
      shapeLog = shapeLog + 1
      local chk = cc.Particles[n].position
      local want = rev and pts[1] or pts[#pts]
      log(string.format("cable shape: %d points on %d, reversed %s, written %s", #pts, n, tostring(rev), tostring(math.abs(chk.X - want[1]) < 1)))
    end
  end)
end

local function dropCable(addr)
  local c = cables[addr]
  if not c then return end
  cables[addr] = nil
  if Cable.live(c.a) then c.a:K2_DestroyActor() end
end
local function drawCable(s, o)
  if not Cable.linked(s, o) then return end
  local cls = StaticFindObject("/Script/CableComponent.CableActor")
  if not ok(cls) then return end
  local l, e = s:K2_GetComponentLocation(), o:K2_GetComponentLocation()
  local d = math.sqrt((l.X - e.X) ^ 2 + (l.Y - e.Y) ^ 2 + (l.Z - e.Z) ^ 2)
  if not (d > 0 and d <= 5000) then return end
  local c = world:SpawnActor(cls, { X = l.X, Y = l.Y, Z = l.Z }, Rot.make(0, 0, 0))
  if not Cable.live(c) or not Cable.linked(s, o) then return end
  local cc = c.CableComponent
  if not Cable.owned(cc, c) then return end
  cc.CableLength = d * 1.1
  cc.CableWidth = 4.0
  cc.EndLocation = { X = 0, Y = 0, Z = 0 }
  cc:SetAttachEndToComponent(o, none())
  if Cable.live(c) and Cable.linked(s, o) then cables[s:GetAddress()] = { a = c, s = s, o = o } end
end

local nextSweep = 0
local function sweepCables(now)
  if now < nextSweep then return end
  nextSweep = now + 0.25
  for addr, c in pairs(cables) do
    if not Cable.live(c.a) then cables[addr] = nil
    elseif not Cable.linked(c.s, c.o) then try(dropCable, addr) end
  end
end

local function matchCount(c)
  local n = #c.Cable.Particles
  if n >= 2 and n <= 400 and c.Cable.NumSegments ~= n - 1 then c.Cable.NumSegments = n - 1 end
  return n
end
local function fit(c, s, o, valid)
  local a, b = s:K2_GetComponentLocation(), o:K2_GetComponentLocation()
  local n = math.floor(math.sqrt((a.X - b.X) ^ 2 + (a.Y - b.Y) ^ 2 + (a.Z - b.Z) ^ 2) * 0.05)
  local count = matchCount(c)
  if count < 2 or count > 400 then return false end
  local want = math.max(2, math.min(count, n))
  if count > want then
    local min, allow = c.MinSegments, c.bAllowRemoveSegments
    c.MinSegments, c.bAllowRemoveSegments = 1, true
    local success = pcall(function() c:AddSegments(1, want - count) end)
    if not Cable.live(c) then return false end
    c.MinSegments, c.bAllowRemoveSegments = min, allow
    if not success or not valid() then return false end
    count = matchCount(c)
  end
  return n < 2 or count <= n + 1
end

-- The observer's mooring is not paid out while the player walks. Its
-- maximum spool length alone cannot justify stretching a short live cable.
function Cable.mooringSpan(s, to, c)
  local n, len, limit = #c.Cable.Particles, c.Cable.CableLength, c.MaxLength
  if n < 2 or n > 400 or type(len) ~= "number" or type(limit) ~= "number" then return false end
  local d = Cable.distance(s:K2_GetComponentLocation(), to:K2_GetComponentLocation())
  return d > 1 and d <= limit and len > 1 and len < 100000 and d <= 2 * len
end
local function nativeLink(s, o, expected, newMooring)
  local lib = cableLib()
  if not ok(lib) then return false end
  local from, other = cableOf(s), cableOf(o)
  if from and other and from:GetAddress() ~= other:GetAddress() then return end
  local c, source = from or other, from and s or o
  local fresh = not c
  if expected and (not c or not Cable.sample(c, expected.s, expected)) or newMooring and not fresh then return end
  if inHand and (inHand.sa == s:GetAddress() or inHand.sa == o:GetAddress()) then
    if not Cable.check(inHand, "before link") then return end
    if not c or inHand.ca ~= c:GetAddress() then return Cable.stop(inHand, "replacement before link") end
    source = inHand.s
    -- Network order is lexical. Preserve the original A/B attachment order.
    if (inHand.endId == inHand.last) ~= (s:GetAddress() == inHand.sa) then s, o = o, s end
  end
  if fresh then
    if s:IsSocketConnectedOrHasCable() or o:IsSocketConnectedOrHasCable() then return end
    local path = newMooring and Core.MOORING_ITEM or Cable.items[Cable.socket(s)] or Cable.items[Cable.socket(o)]
    local item = path and asset(path)
    local cls = ok(item) and item.CableClass or nil
    if not ok(cls) then return false end
    if not Cable.pair(s, o) or s:IsSocketConnectedOrHasCable() or o:IsSocketConnectedOrHasCable() then return end
    local l = s:K2_GetComponentLocation()
    c = world:SpawnActor(cls, { X = l.X, Y = l.Y, Z = l.Z }, Rot.make(0, 0, 0))
    if not Cable.live(c) then return end
    source = s
    allCables[c:GetAddress()] = c
  end
  if not Cable.sample(c, source) or Cable.localHand(c) then return end
  local h = Cable.record(c, source)
  local function spanOK()
    return not (newMooring or expected) or Cable.mooringSpan(s, o, c)
  end
  local function valid(connected)
    if not ok(lib) or not Cable.sample(c, source, h) or not Cable.pair(s, o) or Cable.localHand(c)
        or claimedByOther(c, s, o) then return false end
    if connected then return Cable.linked(s, o) end
    return not ok(s:GetConnectedSocket()) and not ok(o:GetConnectedSocket())
  end
  thaw(h.ca)
  if not valid() then return Cable.stop(h, "link thaw") end
  if inHand and inHand.ca == h.ca and not letGo(false) then return end
  if not valid() then return Cable.stop(h, "link drop") end
  if newMooring and not spanOK() then c:K2_DestroyActor(); return end
  quiet(c.Cable)
  c.SphereA:SetSimulatePhysics(false)
  if not valid() then return Cable.stop(h, "link first end") end
  c.SphereB:SetSimulatePhysics(false)
  if not valid() then return Cable.stop(h, "link second end") end
  if not fresh then
    lib:DisconnectCable(c, false)
    if not valid() then return Cable.stop(h, "link disconnect") end
  end
  if not spanOK() or not fit(c, s, o, valid) or not spanOK() then
    if fresh and valid() then c:K2_DestroyActor() else Cable.stop(h, "link size") end
    return
  end
  lib:ConnectCable(c, s, o)
  if not valid(true) then return Cable.stop(h, "link not confirmed") end
  matchCount(c)
  remember(s, c)
  remember(o, c)
  still[h.ca] = h
  Cable.items[Cable.socket(s)], Cable.items[Cable.socket(o)] = nil, nil
  c.Cable:WakeUp()
  if not valid(true) then return Cable.stop(h, "link wake") end
  log("connected with the game function: true, " .. (fresh and "new" or "existing") .. " cable")
  return true
end
-- The observer never detaches a mooring to imitate a player's grab. Take
-- an identity sample at H and prove the original pair again at final C/R.
function Cable.moored(s, o)
  if not Cable.linked(s, o) then return end
  local c = cableOf(s)
  if not c or not Cable.sample(c, o) or Cable.localHand(c) or claimedByOther(c, s, o)
      or not ok(c.CableItem) or path(c.CableItem) ~= Core.MOORING_ITEM then return end
  local a, b = socketOf(c.SphereA), socketOf(c.SphereB)
  local k, p = Cable.socket(s), Cable.socket(o)
  if a == k and b == p then return c, true end
  if a == p and b == k then return c, false end
end
function api.mooringId(s, o)
  return (try(function()
    local c = Cable.moored(s, o)
    if c then return c:GetAddress() end
  end))
end
-- The actor has inherited native methods and blueprint members. Resolve
-- the exact native owner and ordered parameter types before using them.
function Cable.berthMethod(instance, class, name, signature)
  local base = "/Script/Voyage." .. class
  local path = base .. ":" .. name
  local cls, fn = StaticFindObject(base), StaticFindObject(path)
  if not ok(cls) or not ok(fn) or not ok(instance) or not instance:IsA(cls)
      or Cable.id(fn:GetOuter()) ~= cls:GetAddress() or fn:GetFName():ToString() ~= name
      or fn:GetFullName() ~= "Function " .. path then return false end
  local fields = {}
  fn:ForEachProperty(function(p)
    fields[#fields+1] = p:GetFName():ToString() .. "/" .. p:GetClass():GetFName():ToString()
  end)
  return table.concat(fields, ",") == signature
end

function Cable.berthSession()
  if not ok(world) or not api.cargoWorld() then return end
  local state = world.GameState
  if not Cable.live(state) or state:GetClass():GetFName():ToString() ~= "BP_VoyageGameState_C" then return end
  local gi, saves = FindFirstOf("VoyageGameInstance"), FindFirstOf("VoyageGameStateSubsystem")
  if not ok(gi) or not ok(saves) or Cable.id(gi:GetWorld()) ~= world:GetAddress()
      or Cable.id(saves:GetWorld()) ~= world:GetAddress() or Cable.id(saves:GetOuter()) ~= gi:GetAddress()
      or not Cable.berthMethod(gi, "VoyageGameInstance", "GetCurrentState", "ReturnValue/NameProperty")
      or not Cable.berthMethod(saves, "VoyageGameStateSubsystem", "HasPendingSaveGame", "ReturnValue/BoolProperty")
      or gi:GetCurrentState():ToString() ~= "Playing" or saves:HasPendingSaveGame() ~= false then return end
  return table.concat({state:GetAddress(), gi:GetAddress(), saves:GetAddress()}, ":")
end

-- Only an integrated physical mooring on the current barge can qualify.
-- Keep local identities as numbers. Never retain a native array or a cable
-- reference in a network transaction.
function Cable.berthLine(boat, key, peer, held)
  local a, b = core.socks[key], core.socks[peer]
  if not a or not b or Core.mooring(key) ~= "Male" or Core.mooring(peer) ~= "Female" then return end
  local s, o = a.h, b.h
  if Cable.socket(s) ~= key or Cable.socket(o) ~= peer
      or Cable.id(s:GetOwner():GetOwner()) ~= boat:GetAddress()
      or s:GetOwner():GetClass():GetFName():ToString() ~= "BP_MooringCable_Socket_Male_C"
      or o:GetOwner():GetClass():GetFName():ToString() ~= "BP_MooringCable_Socket_Female_C" then return end
  local c
  if held then
    local cable, loose = heldCable(pawn)
    if not cable or Cable.id(loose) ~= Cable.id(cable.SphereB) or ok(o:GetConnectedSocket())
        or ok(s:GetConnectedSocket()) or not Cable.sample(cable, s)
        or Cable.distance(loose:K2_GetComponentLocation(), pawn:K2_GetActorLocation()) > 350 then return end
    c = cable
  else
    c = Cable.moored(s, o)
    if not c or Cable.id(c.SphereB:GetAttachParent()) ~= o:GetAddress()
        or Cable.distance(c.SphereB:K2_GetComponentLocation(), o:K2_GetComponentLocation()) > 50 then return end
  end
  if c:GetClass():GetFName():ToString() ~= "BP_ModuleCable_Mooring_C"
      or not ok(c.CableItem) or path(c.CableItem) ~= Core.MOORING_ITEM
      or c.bMooringCable ~= true or c.bIntegratedCable ~= true or still[c:GetAddress()]
      or Cable.id(c.SphereA:GetAttachParent()) ~= s:GetAddress()
      or Cable.distance(c.SphereA:K2_GetComponentLocation(), s:K2_GetComponentLocation()) > 50
      or pawn.WeightInventory:GetNumItems(c.CableItem) ~= 0 then return end
  local cc = c.Cable
  local id = table.concat({world:GetAddress(), boat:GetAddress(), pawn:GetAddress(), s:GetAddress(), o:GetAddress(),
    s:GetOwner():GetAddress(), o:GetOwner():GetAddress(), c:GetAddress(), c.SphereA:GetAddress(),
    c.SphereB:GetAddress(), cc:GetAddress(), c.CableItem:GetAddress()}, ":")
  local sample = { key = key, peer = peer, id = c:GetAddress(), stamp = id }
  if not held then
    local count, size, len = #cc.Particles, math.tointeger(c.CableSegmentLength), cc.CableLength
    local d = Cable.distance(s:K2_GetComponentLocation(), o:K2_GetComponentLocation())
    if c.bIsConnected ~= true or c.bDisconnectedA ~= false or c.bDisconnectedB ~= false
        or c.bCanSnapFromStretching ~= true or cc.bDisableSimulation ~= false
        or c.bAllowAddSegments ~= true or c.bAllowRemoveSegments ~= true
        or not size or not (size > 0 and size <= 100) or c.SavedSegmentLength ~= size or c.SegmentLengthScale ~= 1
        or type(c.MinSegments) ~= "number" or type(c.MaxLength) ~= "number"
        or count < 2 or count > 400 or cc.NumSegments ~= count - 1 or not (c.MinSegments >= 1 and cc.NumSegments >= c.MinSegments)
        or len ~= (count - 1) * size or c:GetCableLength() ~= len
        or not (len <= d and d <= 2 * len and d <= c.MaxLength and c.MaxLength < 100000) then return end
    sample.n, sample.size, sample.span = count - 1, size, d
    sample.min, sample.max = c.MinSegments, c.MaxLength
  end
  return sample, c
end
function Cable.berthPair(key, peer, spare, other, held)
  local session = Cable.berthSession()
  if not session then return end
  local entry = boats and boats.boats["BP_Boat_Barge_C"]
  local boat, mate = entry and entry.h, avatar()
  if not core or not core.connected or not api.cargoWorld() or inHand
      or not Cable.live(pawn) or not pawn:IsAlive() or not ok(pawn.WeightInventory)
      or not Cable.live(mate) or ok(mate:GetGrabbedObject()) or not held and ok(pawn:GetGrabbedObject())
      or not Cable.live(boat) or ok(boat.Driver) or key == spare or peer == other then return end
  local v = boat:GetVelocity()
  if not (v.X^2 + v.Y^2 < 80^2) then return end
  local a, c = Cable.berthLine(boat, key, peer, held)
  if not a then return end
  local b = Cable.berthLine(boat, spare, other)
  if b and a.id ~= b.id and Cable.berthSession() == session then
    return {a = a, b = b, mate = mate:GetAddress(), session = session}, c
  end
end
function api.berthPair(...)
  return (try(Cable.berthPair, ...))
end
function api.restoreBerthLength(original, short)
  local revision
  local restored = try(function()
    if core.tag ~= "C" or core.hand ~= "-" or core.handKey or core.remoteHand or core.moor then return end
    local a, b = original.a, original.b
    local live, c = Cable.berthPair(a.key, a.peer, b.key, b.peer)
    if not core.berth.same(short, live) then return end
    local add = core.berth.extension(original, live)
    if not add or not Cable.berthMethod(c, "ModulesConnectCable", "AddSegments", "Side/IntProperty,Num/IntProperty")
        or Cable.berthSession() ~= live.session then return end
    -- No detach, inventory loan, shape write, simulation flag or WakeUp.
    -- The caller consumes the authorisation even if the native call fails.
    revision = core.mooringRecovery.byKey[a.key]
    c:AddSegments(1, add)
    return core.berth.same(original, api.berthPair(a.key, a.peer, b.key, b.peer))
  end)
  if revision then core.mooringRecovery:resized(core, revision, restored) end
  return restored
end
-- Recovery is allowed only on the same loaded, idle pair. An invalid
-- component, a stale owner or a failed native read cannot prove removal.
-- All addresses stay on this side of the connection.
function api.mooringProof(s, o, empty)
  return (try(function()
    local session = Cable.berthSession()
    if not session or inHand or not Cable.live(pawn) or not pawn:IsAlive()
        or ok(pawn:GetGrabbedObject()) or not Cable.pair(s, o)
        or Core.mooring(Cable.socket(s)) ~= "Male" or Core.mooring(Cable.socket(o)) ~= "Female" then return end
    local entry = boats and boats.boats["BP_Boat_Barge_C"]
    local boat, mate, lib = entry and entry.h, avatar(), cableLib()
    if not ok(lib) or not Cable.live(boat) or ok(boat.Driver) or not Cable.live(mate) or ok(mate:GetGrabbedObject())
        or Cable.id(s:GetOwner():GetOwner()) ~= boat:GetAddress()
        or s:GetOwner():GetClass():GetFName():ToString() ~= "BP_MooringCable_Socket_Male_C"
        or o:GetOwner():GetClass():GetFName():ToString() ~= "BP_MooringCable_Socket_Female_C" then return end
    local speed = boat:GetVelocity()
    if not (speed.X^2 + speed.Y^2 < 80^2) then return end
    -- The remote avatar is rebuilt on reconnect. Bind it to this challenge
    -- only, while keeping the original local anchors across the outage.
    local p = {avatar = mate:GetAddress(), sockets = table.concat({session, world:GetAddress(), boat:GetAddress(),
      pawn:GetAddress(), s:GetAddress(), o:GetAddress(),
      s:GetOwner():GetAddress(), o:GetOwner():GetAddress()}, ":")}
    if empty then
      for _, endpoint in ipairs({s, o}) do
        if ok(endpoint:GetConnectedSocket()) or endpoint:IsSocketConnectedOrHasCable() ~= false
            or ok(lib:GetCableFromSocket(endpoint)) or cableOf(endpoint) then return end
      end
    else
      local c, first = Cable.moored(s, o)
      if not c or c:GetClass():GetFName():ToString() ~= "BP_ModuleCable_Mooring_C"
          or c.bMooringCable ~= true or c.bIntegratedCable ~= true or c.bIsConnected ~= true
          or c.bDisconnectedA ~= false or c.bDisconnectedB ~= false or still[c:GetAddress()] then return end
      p.id = c:GetAddress()
      p.body = table.concat({c.SphereA:GetAddress(), c.SphereB:GetAddress(),
        c.Cable:GetAddress(), c.CableItem:GetAddress(), first and 1 or 0}, ":")
      p.parts = table.concat({p.body, c.Cable.NumSegments, c.Cable.CableLength, #c.Cable.Particles}, ":")
      -- Optional evidence for a fresh receipt if losing another mooring
      -- lets the anchored boat take up slack. It never sets a cable length.
      local n, size = math.tointeger(c.Cable.NumSegments), math.tointeger(c.CableSegmentLength)
      if boat.AnchorsDropped == true and n and size and n >= 1 and n < 400 and size >= 1 and size <= 100
          and c.SavedSegmentLength == size and c.SegmentLengthScale == 1
          and c.Cable.CableLength == n * size and #c.Cable.Particles == n + 1 then
        p.n, p.size = n, size
      end
    end
    if Cable.berthSession() == session then return p end
  end))
end
function Cable.canMoor(s, to, c)
  if not ok(cableLib()) or not Cable.pair(s, to) or not to:IsSocketAvailable()
      or ok(to:GetConnectedSocket()) or to:IsSocketConnectedOrHasCable() or cableOf(to) then return false end
  return not c or Cable.mooringSpan(s, to, c)
end
function api.finishMooring(s, old, to, id, recovery)
  return (try(function()
    local side = Core.mooring(Cable.socket(s))
    if not side or not Cable.live(pawn) then return end
    local c, first
    if old then
      c, first = Cable.moored(s, old)
      if not c or c:GetAddress() ~= id then return end
      if Cable.id(to) == old:GetAddress() then return true end
    elseif id or ok(s:GetConnectedSocket()) or s:IsSocketConnectedOrHasCable() or cableOf(s) then return end
    if to then
      local other = Core.mooring(Cable.socket(to))
      if not other or side == other or not Cable.canMoor(s, to, c) then return end
      if not old then
        if not s:IsSocketAvailable() then return end
        if side == "Female" then s, to = to, s end
        return nativeLink(s, to, nil, true)
      end
    end
    if not old then return true end
    local h = Cable.record(c, s)
    local peerId = old:GetAddress()
    thaw(id)
    if not Cable.sample(c, s, h) or api.mooringId(s, old) ~= id
        or to and not Cable.canMoor(s, to, c) then return end
    if recovery then
      local male, female = old, s
      if side == "Male" then male, female = s, old end
      local p = api.mooringProof(male, female)
      if to or not p or p.id ~= id or p.avatar ~= recovery.avatar
          or p.sockets ~= recovery.sockets or p.parts ~= recovery.parts then return end
    end
    known[h.sa], known[peerId] = nil, nil
    old:BreakConnection(nil)
    if not Cable.socket(s) or not Cable.socket(old) or ok(s:GetConnectedSocket()) or ok(old:GetConnectedSocket()) then return end
    if not to then return true end
    if not Cable.sample(c, s, h) or not Cable.canMoor(s, to, c) then return end
    if not first then s, to = to, s end
    return nativeLink(s, to, h)
  end))
end
function api.link(s, o, fallback)
  return try(function()
    if not Cable.pair(s, o) then return end
    if Cable.linked(s, o) then return true end
    if ok(s:GetConnectedSocket()) or ok(o:GetConnectedSocket()) then return end
    -- Only a missing asset/library is retryable. A failed physical transition
    -- must never be followed by another native grab or a fallback on stale ends.
    local done = nativeLink(s, o)
    if done == false and (Cable.physicalOnly(s) or Cable.physicalOnly(o)) then
      log("cable7 socket requires a physical cable")
      return
    end
    if done ~= false or not fallback then return done end
    if not Cable.pair(s, o) or not s:IsSocketAvailable() or not o:IsSocketAvailable()
        or s:IsSocketConnectedOrHasCable() or o:IsSocketConnectedOrHasCable()
        or cableOf(s) or cableOf(o) then return end
    log("cable connected (fallback): " .. tostring(sockKey[s:GetAddress()]))
    s:EstablishConnection(o, 1)
    if Cable.linked(s, o) then
      if not cableOf(s) and not cableOf(o) then try(drawCable, s, o) end
      return true
    end
  end)
end
function api.unlink(s)
  try(function()
    if not Cable.socket(s) then return end
    local peer = s:GetConnectedSocket()
    if not Cable.linked(s, peer) then return end
    local c = cableOf(s) or cableOf(peer)
    local sa, oa = s:GetAddress(), peer:GetAddress()
    if c then
      if Cable.localHand(c) or inHand and inHand.ca == c:GetAddress() then return end
      thaw(c:GetAddress())
      if not Cable.sample(c, s) or not Cable.sample(c, peer) or not Cable.linked(s, peer)
          or claimedByOther(c, s, peer) then return end
    elseif not cables[sa] and not cables[oa] then return end
    known[sa], known[oa] = nil, nil
    log("cable disconnected: " .. tostring(sockKey[sa]))
    s:BreakConnection(nil)
  end)
end

function api.forgetSocket(key)
  if inHand and inHand.key == key then Cable.stop(inHand, "socket ended") end
  Cable.items[key] = nil
  for a, e in pairs(known) do if e.key == key then known[a] = nil end end
  for a, e in pairs(still) do if e.key == key then still[a] = nil end end
end
function Cable.retire(addr, reason)
  if core and core.berth then core.berth:retire(addr) end
  if core and core.mooringRecovery then core.mooringRecovery:retire(core, addr, reason) end
  if core and core.moor and core.moor.id == addr then core.moor = nil end
  if inHand and (inHand.ca == addr or inHand.aa == addr) then
    if inHand.ca == addr then inHand.snap = nil end
    Cable.stop(inHand, "actor ended")
  end
  for k, e in pairs(known) do if e.ca == addr then known[k] = nil end end
  still[addr], Cable.blocked[addr] = nil, nil
end
function api.resetCables()
  if inHand then try(letGo, true) end
  for addr in pairs(still) do try(thaw, addr) end
  inHand, known, still, Cable.items = nil, {}, {}, {}
  nextGrow, lastShape, nextStill, nextSweep = 0, 0, 0, 0
end

function api.lever(a)
  return try(function()
    if not ok(a) then return end
    return a.Value, a.ResetTarget
  end)
end
function api.setLever(a, v, r)
  try(function()
    if not ok(a) or dying(a) then return end
    a.Value = v
    a.ResetTarget = r
    a.bResetting = false
    a.bChangedValue = true
    a:WakeUp()
  end)
end

function api.leverOn(a)
  return (try(function()
    if not ok(a) then return nil end
    return a.bIsOn and true or false
  end))
end

function api.trip(a, on)
  try(function()
    if not ok(a) or dying(a) then return end
    local p = a:GetParentModule()
    local before = ok(p) and p.DesiredModuleState or nil
    local shown, rest = a.Value, a.ResetTarget
    a.Value = on and 0.0 or 1.0
    a:SetValue(on and 1.0 or 0.0, false)
    log("button " .. (on and "pressed" or "released") .. " by the other player: " .. a:GetFName():ToString() .. " type " .. tostring(a.SwitchType))
    a.Value, a.ResetTarget = shown, rest
    a.bIsOn = on
    if before and ok(p) and p.DesiredModuleState ~= before then p:SetDesiredModuleState(before) end
  end)
end

function api.platPos(a)
  return (try(function() if ok(a) then return a.PlatformDistance end end))
end
local platLog = {}
function api.setPlat(a, d)
  try(function()
    if not ok(a) or dying(a) then return end
    local c = a.MovingPlatformComponent
    if not ok(c) then return end
    local pl = a.Platform
    local before = ok(pl) and pl:K2_GetComponentLocation() or nil
    local x, y, z
    if before then x, y, z = before.X, before.Y, before.Z end
    a.PlatformDistance = d
    c:UpdatePlatformLocation()
    local addr = a:GetAddress()
    if x and (platLog[addr] or 0) < 3 then
      platLog[addr] = (platLog[addr] or 0) + 1
      local l = pl:K2_GetComponentLocation()
      log(string.format("elevator %s: distance %.0f, moved %.1f %.1f %.1f, state %s", a:GetFName():ToString(), d, l.X - x, l.Y - y, l.Z - z, tostring(c.State)))
    end
  end)
end

function api.doorPos(h)
  return (try(function() if ok(h.a) then return h.a.DoorPosition end end))
end
function api.setDoorPos(h, v)
  try(function() if ok(h.a) and not dying(h.a) then h.a:SetDoorPosition(v, true) end end)
end

local ma = { now = os.clock, log = function(s) log(s) end }
function ma.onEvent(p) if p then burstWatch = { p = p, t = os.clock() + 8 } end end
function ma.send(...) if core and core.connected then Net.send(table.concat({ ... }, "\t")) end end
function ma.pos(a)
  return (try(function()
    if not ok(a) then return end
    local l = a:K2_GetActorLocation()
    return { x = l.X, y = l.Y, z = l.Z }
  end))
end
function ma.eggDead(a)
  return (try(function()
    if not ok(a) then return nil end
    if a.EggSackInfo.bDestroyed or a.EggSackInfoGenerated.bDestroyed then return true end
    return false
  end))
end
local STATICS = "/Script/Engine.Default__GameplayStatics"
local function damage(a, amount)
  local gs, dt = StaticFindObject(STATICS), StaticFindObject("/Script/Engine.DamageType")
  if not ok(gs) or not ok(dt) or not ok(pawn) then return end
  local ctl = pawn:GetController()
  return gs:ApplyDamage(a, amount, ok(ctl) and ctl or nil, pawn, dt)
end
-- Use the existing guest avatar as the causer. Crediting the host's
-- player controller here would change aggro and local progression.
function ma.sharkDamage(a,amount)
  local av=avatar()
  if not av or not ok(world) or not ok(av:GetWorld()) or av:GetWorld():GetAddress()~=world:GetAddress()
      or not ok(a) or dying(a) or not a:IsAlive() or a.bCanBeDamaged~=true then return end
  local gs,dt=StaticFindObject(STATICS),StaticFindObject("/Script/Engine.DamageType")
  if not ok(gs) or not ok(dt) then return end
  gs:ApplyDamage(a,amount,nil,av,dt)
  return true
end
W.sharkHP=require("shark_health").new(ma.send,log,ma.sharkDamage)
ma.vital=W.sharkHP.applies
function ma.eggHealth(a)
  return (try(function() if ok(a) then return a.EggSackInfo.Health end end))
end
function ma.hurt(a, v)
  try(function() if ok(a) and not dying(a) then damage(a, v) end end)
end
function ma.burst(a, mul)
  try(function()
    if not ok(a) or dying(a) then return end
    local hp = a.EggSackInfo.Health
    local r = damage(a, math.max(1.0, hp) * 1.05 * (mul or 1))
    log(string.format("egg sack: remote damage x%d, health %.1f -> %.1f, dealt %s, burst %s", mul or 1, hp, a.EggSackInfo.Health, tostring(r), tostring(a.EggSackInfo.bDestroyed)))
  end)
end
function ma.forceBurst(a)
  try(function()
    if not ok(a) or dying(a) then return end
    log("egg sack: still intact, partial burst")
    a:DestroyEgg(false)
  end)
end
function ma.removeEgg(a)
  try(function() if ok(a) and not dying(a) and ok(subsystem) then subsystem:DestroyActor(a, 0.0) end end)
end
function ma.hideEgg(a)
  try(function()
    if not ok(a) or dying(a) then return end
    a:SetActorHiddenInGame(true)
    a:SetActorEnableCollision(false)
  end)
end
local handler, handlerTry, handlerCount = nil, 0, -1
local fabLog2 = 0
local function swarm()
  if handler and ok(handler) then return handler end
  local now = os.clock()
  if now < handlerTry then return end
  handlerTry = now + 5
  local best, bn, count = nil, -1, 0
  local all = FindAllOf("VoyageSwarmHandler") or {}
  if not next(all) then all = { FindFirstOf("VoyageSwarmHandler") } end
  for _, h in pairs(all) do
    if ok(h) then
      count = count + 1
      local n = #h.ActiveParticles
      if n > bn then best, bn = h, n end
    end
  end
  if count ~= handlerCount then
    handlerCount = count
    log("swarm handlers: " .. count .. ", monsters in the busiest: " .. bn)
  end
  handler = best
  if ok(handler) then return handler end
  handler = nil
end
local handlerCheck = 0
local function recheckSwarm()
  local now = os.clock()
  if now < handlerCheck then return end
  handlerCheck = now + 3
  if handler and ok(handler) and #handler.ActiveParticles == 0 then handler, handlerTry = nil, 0 end
end
local swarmLog = false
function ma.active()
  return (try(function()
    recheckSwarm()
    local h = swarm()
    if not h then return end
    local list = h.ActiveParticles
    local n = #list
    if n > 2000 then return end
    local out = {}
    for i = 1, n do out[i] = list[i] end
    if not swarmLog then
      swarmLog = true
      log("active swarm monsters: " .. n)
    end
    return out
  end))
end
function ma.particle(k)
  return (try(function()
    local h = swarm()
    if not h or k < 0 or k + 1 > #h.Particles then return end
    local l = h.Particles[k + 1].Location
    return { x = l.X, y = l.Y, z = l.Z }
  end))
end
function ma.night(k)
  return (try(function()
    local h=swarm()
    if not h or type(k)~="number" or k<0 or k%1~=0 or k>=#h.Particles then return end
    local t=h.Particles[k+1].SwarmTemplate
    if ok(t) then return t:GetFName():ToString()=="DA_SwarmTemplate_Night" end
  end))
end
function ma.kill(k)
  try(function()
    local h = swarm()
    if h and k >= 0 and k + 1 <= #h.Particles then h:KillParticle(k) end
  end)
end
function ma.steer(k, x, y, z)
  try(function()
    local h = swarm()
    if not h or k < 0 or k + 1 > #h.Particles then return end
    local p = h.Particles[k + 1]
    local l, v = p.Location, p.Velocity
    local dx, dy, dz = x - l.X, y - l.Y, z - l.Z
    if dx * dx + dy * dy + dz * dz > 250000 then
      l.X, l.Y, l.Z = x, y, z
      v.X, v.Y, v.Z = 0, 0, 0
    else
      v.X, v.Y, v.Z = dx * 6, dy * 6, dz * 6
    end
  end)
end
function ma.npcAlive(a)
  return (try(function()
    if not ok(a) or dying(a) then return nil end
    return a:IsAlive() and true or false
  end))
end
function ma.npcPose(a,key)
  return (try(function()
    if not ok(a) or dying(a) or not ok(pawn) then return end
    local l = a:K2_GetActorLocation()
    local now=os.clock()
    local nearest=math.min(dist(l.X,l.Y,l.Z),W.peer4:interest(l,now))
    -- An NPC following a diver can be out of range of the host's boat.
    if nearest>35000 then return end
    local canSample=key and key:match("^%-?%d+:BP_NPC_Shark_C$") and enemies and core.connected
    if nearest>22000 and not canSample then return end
    local rot=a:K2_GetActorRotation()
    local shark
    if canSample then
      shark=try(W.shark6.sample,W.shark6,a,key,world,enemies.motion,now,rot)
    end
    if not shark and nearest>22000 then return end
    local label=try(W.peer4.target,W.peer4,a,pawn,avatar(),world,now) or "-"
    return {x=l.X,y=l.Y,z=l.Z,w=Rot.w(rot),target=label,shark=shark,
      gap=nearest<3500 and .09 or shark and .18 or nearest<9000 and .2 or .8}
  end))
end
function ma.npcMove(a,x,y,z,yaw,tag,key,shark)
  try(function()
    if Net.role~="C" or not ok(a) or not ok(pawn) or dying(a) or not a:IsAlive()
        or not ok(world) or a:GetWorld():GetAddress()~=world:GetAddress() then return end
    if ma.vital(key) and not W.shark6.owner(a,key,world:GetAddress()) then return end
    local now=os.clock()
    local near=math.min(dist(x,y,z),W.peer4:interest({X=x,Y=y,Z=z},now))
    if key and not shark then W.shark6:stop(key) end
    if shark and enemies and core.connected and Net.connected then
      if W.shark6:offer(a,key,shark,x,y,z,yaw,world,pawn,W.peer4,enemies.motion,now) then
        if tag=="C" or tag=="H" then try(W.peer4.follow,W.peer4,a,pawn,avatar(),world,now,tag) end
        return
      end
    end
    if not(near<=23000) then return end
    local l=a:K2_GetActorLocation()
    local d=math.sqrt((l.X-x)^2+(l.Y-y)^2+(l.Z-z)^2)
    local close=near<=4000
    if d>(close and 22 or 60) then
      local k=d>420 and 1 or close and .72 or .5
      a:K2_TeleportTo({X=l.X+(x-l.X)*k,Y=l.Y+(y-l.Y)*k,Z=l.Z+(z-l.Z)*k},Rot.make(0,yaw,0))
    end
    if tag=="C" or tag=="H" then
      try(W.peer4.follow,W.peer4,a,pawn,avatar(),world,now,tag)
    end
  end)
end
function ma.npcKill(a)
  try(function()
    if not ok(a) or dying(a) then return end
    log("enemy killed by the other player: " .. a:GetFName():ToString())
    local s = a.SurvivalComponent
    if ok(s) then s:SetAttributeValue(8, 0.0, true) end
  end)
end
function ma.addr(a) return (try(function() if ok(a) then return a:GetAddress() end end)) end
function ma.connected() return core and core.connected or false end
function ma.nearPeer(a, r)
  return (try(function()
    local av = W.avatar and W.avatar()
    if not ok(a) or not ok(av) then return false end
    local l, p = a:K2_GetActorLocation(), av:K2_GetActorLocation()
    return (l.X - p.X) ^ 2 + (l.Y - p.Y) ^ 2 + (l.Z - p.Z) ^ 2 < r * r
  end)) or false
end
function ma.npcClass(a)
  return (try(function()
    if not ok(a) then return end
    local c = path(a:GetClass())
    if c:match("^/Game/[%w_/%.%-]+$") then return c end
  end))
end
function ma.canSpawnNpc(x, y, z) return (try(function() return ok(pawn) and ok(world) and dist(x, y, z) < SPAWN_RADIUS end)) or false end
local npcSpawnLog = 0
function ma.npcSpawn(cls, x, y, z, yaw)
  return (try(function()
    if Net.role~="C" or not ma.canSpawnNpc(x,y,z) or type(cls)~="string" or #cls>300
        or not cls:match("^/Game/[%w_/%-]+%.[%w_%-]+_C$") then return end
    local base=StaticFindObject("/Script/Voyage.VoyageNPCBaseCharacter")
    local c=StaticFindObject(cls)
    if not ok(c) and cls:match("^/Game/Blueprints/AI/Characters/[%w_/]+%.BP_NPC_[%w_]+_C$") then
      c=asset(cls)
    end
    if not ok(c) or not ok(base) or path(c)~=cls then return end
    local ancestor=c
    for _=1,20 do
      if not ok(ancestor) or ancestor:GetAddress()==base:GetAddress() then break end
      ancestor=ancestor:GetSuperStruct()
    end
    if not ok(ancestor) or ancestor:GetAddress()~=base:GetAddress() then return end
    local a = world:SpawnActor(c, { X = x, Y = y, Z = z }, Rot.make(0, yaw, 0))
    if not ok(a) then
      local gs = StaticFindObject(STATICS)
      local r = math.rad(yaw) / 2
      local t = { Rotation = { X = 0, Y = 0, Z = math.sin(r), W = math.cos(r) }, Translation = { X = x, Y = y, Z = z }, Scale3D = { X = 1, Y = 1, Z = 1 } }
      a = gs:BeginDeferredActorSpawnFromClass(world, c, t, 1, nil, 0)
      if ok(a) then a = gs:FinishSpawningActor(a, t, 0) end
      log("monster copy placed anyway: " .. tostring(ok(a)))
    end
    if not ok(a) then return end
    if npcSpawnLog < 10 then
      npcSpawnLog = npcSpawnLog + 1
      log("monster copied from the host: " .. a:GetClass():GetFName():ToString())
    end
    return a
  end))
end
function ma.npcDestroy(a)
  try(function() if ok(a) and not dying(a) then a:K2_DestroyActor() end end)
end

local skySync = require("weather_sync").new(log)
W.field5=require("weather_field").new(log)
W.water5=require("wave_clock").new(log,require("ship_readback").new(log,W.boatPose))
function W.weatherExpiry(now)
  if W.field5.interrupted and not try(W.field5.keepsLink,W.field5,now,world,pawn,Net) then
    try(W.field5.reset,W.field5)
  end
end
function W.weatherReset(link)
  if not (link and try(W.field5.linkChange,W.field5,os.clock(),world,pawn,Net,skySync)) then
    try(W.field5.reset,W.field5)
  end
  if link then try(W.water5.reset,W.water5,Net,world,pawn,os.clock())
  else try(W.water5.reset,W.water5) end
  skySync:reset()
end

local floaters, floatNext, floatScan, floatLog = {}, 0, 0, false
local function scanFloaters()
  local cls = StaticFindObject("/Script/Water.BuoyancyComponent")
  if not ok(cls) then return end
  local names = {}
  for _, c in pairs(FindAllOf("BuoyancyComponent") or {}) do
    try(function()
      local a = c:GetOwner()
      if not ok(a) or dying(a) then return end
      local addr = a:GetAddress()
      if floaters[addr] then return end
      local reg = byAddr[addr]
      if reg and (reg.boat or reg.pid or reg.mover) then return end
      if a:IsA(StaticFindObject("/Script/Engine.Pawn")) then return end
      if kindOf(a).boat or onBoard(a) or attachedToBoat(a) then return end
      local key = stateKey(a)
      if not key then return end
      floaters[addr] = { a = a, key = key }
      local n = a:GetClass():GetFName():ToString()
      names[n] = (names[n] or 0) + 1
    end)
  end
  if not floatLog or next(names) then
    floatLog = true
    local l = {}
    for n, c in pairs(names) do l[#l + 1] = n .. " x" .. c end
    log("floating objects shared: " .. (#l > 0 and table.concat(l, ", ") or "none"))
  end
end
local floatByKey = {}

local nearList, nearNext, knockNext, knockLog = {}, 0, 0, 0
local function velOf(a)
  local root = a:K2_GetRootComponent()
  if not ok(root) or not root:IsA(StaticFindObject("/Script/Engine.PrimitiveComponent")) or not root:IsSimulatingPhysics(none()) then return end
  local v = root:GetPhysicsLinearVelocity(none())
  return { X = v.X, Y = v.Y, Z = v.Z }
end
local boatVel = {}
local function speedOf(a, pass)
  local root = a:K2_GetRootComponent()
  if not ok(root) then return 0 end
  local primitive = pass.primitive or StaticFindObject("/Script/Engine.PrimitiveComponent")
  if not primitive or not root:IsA(primitive) then return 0 end
  -- Only a successful class match can populate this pass-local lookup.
  pass.primitive = primitive
  if not root:IsSimulatingPhysics(none()) then return 0 end
  local v = root:GetPhysicsLinearVelocity(none())
  local x, y, z = v.X, v.Y, v.Z
  local l = a:K2_GetActorLocation()
  for _, b in ipairs(boatVel) do
    if (l.X - b.X) ^ 2 + (l.Y - b.Y) ^ 2 + (l.Z - b.Z) ^ 2 < 3000 * 3000 then
      x, y, z = x - b.v.X, y - b.v.Y, z - b.v.Z
      break
    end
  end
  return math.sqrt(x * x + y * y + z * z)
end
-- Read only a verified box on the active barge. Keep the local component
-- only between this sample and the immediate same-thread velocity update.
function W.deckBoxSample(key,a,cls,boat)
  if not ok(a) or dying(a) or held[a:GetAddress()] or not ok(pawn)
      or not core.build.b.matches(a,key,cls,true) then return end
  local body=a:K2_GetRootComponent()
  local reg=byAddr[a:GetAddress()]
  local vessel=boatPose(boat)
  local parent=a:GetAttachParentActor()
  local fixed=ok(parent)
  if not reg or reg.mover~=key or reg.box~=key or not vessel or not ok(body)
      or body:GetOwner():GetAddress()~=a:GetAddress() then return end
  local link=body:GetAttachParent()
  if fixed then
    if core.tag~="H" or parent:GetAddress()~=vessel.a:GetAddress() or not ok(link)
        or link:GetAddress()~=vessel.a:K2_GetRootComponent():GetAddress()
        or link:GetFName():ToString()~="VehicleMesh" then return end
  elseif ok(link) then return end
  local b=velOf(vessel.a)
  -- A native weld can turn off simulation on the child component.
  local v=fixed and b or velOf(a)
  if not v or not b or (v.X-b.X)^2+(v.Y-b.Y)^2>55^2 or math.abs(v.Z-b.Z)>75 then return end
  local loc,p=a:K2_GetActorLocation(),pawn:K2_GetActorLocation()
  local d=(loc.X-p.X)^2+(loc.Y-p.Y)^2+(loc.Z-p.Z)^2
  if d<125^2 or d>2200^2 then return end
  local x,y,z,yaw=Boats.toDeck(vessel,loc.X,loc.Y,loc.Z,Rot.w(a:K2_GetActorRotation()))
  return {x=x,y=y,z=z,yaw=(yaw+180)%360-180,fixed=fixed,angle=math.rad(vessel.w),body=body,vx=v.X-b.X,vy=v.Y-b.Y}
end
function W.deckBoxFollow(k,a,l,x,y,yaw)
  if core.held==k or not Net.connected or Net.role~="C" or not ok(a) or not ok(l.body)
      or ok(a:GetAttachParentActor()) or ok(l.body:GetAttachParent()) or not l.body:IsSimulatingPhysics(none())
      or l.body:GetOwner():GetAddress()~=a:GetAddress() then return end
  local u,v=math.cos(l.angle),math.sin(l.angle)
  if x~=0 or y~=0 then
    local dx,dy=x*u-y*v-l.vx,x*v+y*u-l.vy
    local scale=math.min(1,34/math.max(1,math.sqrt(dx*dx+dy*dy)))
    l.body:SetPhysicsLinearVelocity({X=dx*scale,Y=dy*scale,Z=0},true,none())
  end
  local active=x~=0 or y~=0
  if yaw and yaw~=0 then
    local success,turned=pcall(function()
      local w=l.body:GetPhysicsAngularVelocityInDegrees(none())
      if math.abs(w.Z)>=85 then return end
      local delta=math.max(-44,math.min(44,yaw-w.Z))
      l.body:SetPhysicsAngularVelocityInDegrees({X=0,Y=0,Z=delta},true,none())
      return true
    end)
    active=active or success and turned
  end
  return active
end
local function knocks(now)
  if not core.connected then return end
  local host = Net.role == "H"
  if now >= nearNext then
    nearNext = now + 1
    nearList = {}
    local p = pawn:K2_GetActorLocation()
    local function add(key, a)
      if not ok(a) or dying(a) then return end
      local l = a:K2_GetActorLocation()
      local d = (l.X - p.X) ^ 2 + (l.Y - p.Y) ^ 2 + (l.Z - p.Z) ^ 2
      if d < 1500 * 1500 or (host and d < 6000 * 6000) then nearList[#nearList + 1] = { key, a } end
    end
    for k, a in pairs(core.items) do try(add, k, a) end
    for k, a in pairs(core.movers) do try(add, k, a) end
  end
  if now < knockNext then return end
  knockNext = now + 0.15
  boatVel = {}
  for _, b in pairs(boats.boats) do
    try(function()
      if not ok(b.h) then return end
      local l, v = b.h:K2_GetActorLocation(), b.h:GetVelocity()
      boatVel[#boatVel + 1] = { X = l.X, Y = l.Y, Z = l.Z, v = { X = v.X, Y = v.Y, Z = v.Z } }
    end)
  end
  local p = pawn:K2_GetActorLocation()
  local rt = core.remoteT or {}
  local pass = {}
  local function inspect(e)
    local key, a = e[1], e[2]
    -- The one-second proximity cache may outlive a streamed actor.
    if not rawequal(core.items[key],a) and not rawequal(core.movers[key],a) then return end
    if core.trail[key] or (rt[key] and now - rt[key] < 2) then return end
    if not ok(a) or dying(a) then return end
    if ok(a:GetAttachParentActor()) or onBoard(a) then return end
    local sp = speedOf(a, pass)
    if sp < 25 or sp<68 and W.deckBoxes6:steering(key,now) then return end
    local l = a:K2_GetActorLocation()
    local mine = sp >= 40 and (l.X - p.X) ^ 2 + (l.Y - p.Y) ^ 2 + (l.Z - p.Z) ^ 2 < 600 * 600

    if mine or host then
      core.trail[key] = now + 3
      if knockLog < 30 then
        knockLog = knockLog + 1
        log(string.format("moving by itself, shared: %s (%.0f cm/s)", a:GetClass():GetFName():ToString(), sp))
      end
    end
  end
  for _, e in ipairs(nearList) do try(inspect, e) end
end

function W.extras(now)
  if not core or not ok(pawn) then return end
  try(knocks, now)
  local host = Net.role == "H"

  local stamp=os.clock()
  try(skySync.tick,skySync,stamp,world,Net.role,core.connected and Net.connected,W.send,W.peer4.last,W.water5:lead(stamp))
  try(W.water5.tick,W.water5,os.clock(),world,pawn,Net.role,core.connected and Net.connected,W.send,Net)
  try(W.field5.tick,W.field5,os.clock(),world,pawn,Net.role,core.connected and Net.connected,W.send,skySync,W.peer4.last,Net)

  if now >= floatScan then
    floatScan = now + 10
    scanFloaters()
    floatByKey = {}
    for addr, f in pairs(floaters) do
      if ok(f.a) and not dying(f.a) then floatByKey[f.key] = f else floaters[addr] = nil end
    end
  end
  if host and core.connected and now >= floatNext then
    floatNext = now + 0.2
    for _, f in pairs(floaters) do
      if ok(f.a) and not dying(f.a) then
        local l = f.a:K2_GetActorLocation()
        if dist(l.X, l.Y, l.Z) < SPAWN_RADIUS then
          local q = f.sent
          if not q or math.abs(q.X - l.X) + math.abs(q.Y - l.Y) + math.abs(q.Z - l.Z) > 4 or now - f.t > 3 then
            local r = f.a:K2_GetActorRotation()
            f.sent, f.t = { X = l.X, Y = l.Y, Z = l.Z }, now
            W.send(string.format("f\t%s\t%.1f\t%.1f\t%.1f\t%.2f\t%.2f\t%.2f", f.key, l.X, l.Y, l.Z, Rot.p(r), Rot.w(r), Rot.r(r)))
          end
        end
      end
    end
  end
end

local brokenLog = 0
function W.broken(a)
  if not core or not core.connected or not ok(pawn) then return end
  local n = path(a)
  if not n:find("_UAID_", 1, true) or #n > 400 then return end
  local dc = StaticFindObject("/Script/Voyage.VoyageDestructibleObjectComponent")
  local l = a:K2_GetActorLocation()
  if dist(l.X, l.Y, l.Z) > 3000 then return end
  local destructible = ok(dc) and ok(a:GetComponentByClass(dc))
  if brokenLog < 30 then
    brokenLog = brokenLog + 1
    log("map piece removed here: " .. a:GetClass():GetFName():ToString() .. (destructible and " (breakable)" or ""))
  end
  if destructible then W.send("e\t" .. n) end
end

local fabEcho, fabLog = false, 0
local function fabKey(a)
  local n = path(a)
  if n:find("_UAID_", 1, true) then return n end
  local l = a:K2_GetActorLocation()
  return string.format("fab/%.0f,%.0f,%.0f", l.X / 50, l.Y / 50, l.Z / 50)
end
local function uniqueFab(key)
  if not key or #key==0 or #key>400 or not ok(world) then return end
  local match
  for _, a in pairs(FindAllOf("VoyageFabricator") or {}) do
    if ok(a) and not dying(a) and a:GetClass():GetFName():ToString()~="BP_Location_Fabricator_C"
       and ok(a:GetWorld()) and a:GetWorld():GetAddress()==world:GetAddress() and fabKey(a)==key then
      if match then return end
      match=a
    end
  end
  return match
end
function W.fabEvent(a, fn)
  if fabEcho or not core or not core.connected or not ok(a) or not ok(pawn) then return end
  if fn == "OnFabricationFinished" and W.buildNotice then try(W.buildNotice, a) end
  local l = a:K2_GetActorLocation()
  if dist(l.X, l.Y, l.Z) > 3000 then return end
  if fabLog < 30 then
    fabLog = fabLog + 1
    log("fabricator " .. fn .. ": " .. a:GetClass():GetFName():ToString())
  end
  -- Construction placement holograms are transient. A duplicate completion
  -- event can create a second native job. Send only the finished body via u.
  if a:GetClass():GetFName():ToString()~="BP_Location_Fabricator_C" then
    local key=fabKey(a)
    local match=uniqueFab(key)
    if match and match:GetAddress()==a:GetAddress() then
      W.send("a\t" .. key .. "\t" .. fn)
    end
  elseif core.build and core.build.b.phase then
    core.build.b.phase(a,fn)
  end
end

function W.extraReceive(k, f)
  if not core then return end
  if k == "a" then
    if #f~=2 then return end
    local key, fn = f[1], f[2]
    if not key or #key > 400 or not (fn == "OnFabricationStarted" or fn == "OnFabricationFinished" or fn == "OnFabricationCancelled" or fn == "OnFabricationPaused" or fn == "OnFabricationResumed") then return end
    local a=uniqueFab(key)
    if a then
      fabEcho = true
      local good, err = pcall(function() a[fn](a) end)
      fabEcho = false
      log("fabricator " .. fn .. " from the friend: " .. (good and "ok" or tostring(err)))
      return
    end
    log("fabricator absent or ambiguous")
    return
  end
  if k == "h" then
    if W.water5:receive(f,Net.role,os.clock()) or W.field5:receive(f,Net.role,os.clock()) then return end
    skySync:receive(f, Net.role)
  elseif k == "f" then
    if Net.role == "H" then return end
    local fl = floatByKey[f[1] or ""]
    local x, y, z, pp, w, r = tonumber(f[2]), tonumber(f[3]), tonumber(f[4]), tonumber(f[5]), tonumber(f[6]), tonumber(f[7])
    if not fl or not (x and y and z and pp and w and r) or not ok(fl.a) or dying(fl.a) then return end
    if not (math.max(math.abs(x),math.abs(y),math.abs(z))<1e8 and math.max(math.abs(pp),math.abs(w),math.abs(r))<=3600) then return end
    local l = fl.a:K2_GetActorLocation()
    if (l.X - x) ^ 2 + (l.Y - y) ^ 2 + (l.Z - z) ^ 2 < 9 then return end
    fl.a:K2_TeleportTo({ X = x, Y = y, Z = z }, Rot.make(pp, w, r))
  elseif k == "e" then
    local n = f[1]
    if not n or #n > 400 or not n:find("_UAID_", 1, true) or not n:match("^/Game/[%w_/%.%-:]+$") then return end
    local a = StaticFindObject(n)
    local dc=StaticFindObject("/Script/Voyage.VoyageDestructibleObjectComponent")
    if ok(a) and ok(dc) and not dying(a) and path(a)==n and ok(a:GetWorld()) and a:GetWorld():GetAddress()==world:GetAddress()
        and not onBoard(a) and ok(a:GetComponentByClass(dc)) then
      local p=a:K2_GetActorLocation()
      if dist(p.X,p.Y,p.Z)>SPAWN_RADIUS then return end
      local k=kindOf(a)
      if k.boat or k.npc or k.item or k.box or k.module then return end
      log("map piece removed by the friend: " .. a:GetClass():GetFName():ToString())
      a:K2_DestroyActor()
    end
  end
end

-- Exact, local readback for a single, plain item held over a recycler.
-- Never infer an empty hand from an unknown owner or a stale pawn.
function api.cargoRemoval(a,pid,item)
  return try(function()
    if not api.itemCurrent(a,pid) or not ok(pawn) or dying(pawn) or not pawn:IsAlive()
        or not ok(pawn:GetWorld()) or pawn:GetWorld():GetAddress()~=world:GetAddress()
        or not ok(subsystem) or not ok(subsystem:GetWorld()) or subsystem:GetWorld():GetAddress()~=world:GetAddress()
        or not subsystem:IsPersistentActor(a) or core.l2n[pid] and not W.runtime.registered(subsystem,a,a:GetClass())
        or a:GetClass():GetFName():ToString()~="BP_DynamicMeshActor_C"
        or ok(a:GetAttachParentActor()) or onBoard(a) then return end
    local root,inv=a:K2_GetRootComponent(),a.InternalInventory
    if not ok(root) or not ok(root:GetOwner()) or root:GetOwner():GetAddress()~=a:GetAddress()
        or ok(root:GetAttachParent()) or not ok(inv) or not ok(inv:GetOwner())
        or inv:GetOwner():GetAddress()~=a:GetAddress() or inv:GetNumOccupiedSlots()~=1 then return end
    local rows=xa.read({inv=inv,a=a})
    if not rows then return end
    local k,v=next(rows)
    if not k or next(rows,k) or not v or v.path~=item or v.n~=1 or v.hex~="" then return end
    local comp=pawn:GetGrabbedObject()
    local state="free"
    if ok(comp) then
      local owner=comp:GetOwner()
      if not ok(owner) or owner:GetAddress()~=a:GetAddress() then return end
      state="same"
    end
    return state,table.concat({pawn:GetAddress(),root:GetAddress(),inv:GetAddress(),k,v.flags},"/")
  end)
end

-- The game's static world root is an identity transform. A real throw
-- can weld an item back onto that root before the first release packet.
-- Never infer this parent from a world position or from a missing frame.
function W.cargoPierParts(a,pid,item,observe)
  if not api.cargoWorld() or not api.itemCurrent(a,pid) or core.held==pid
      or not ok(pawn) or dying(pawn) or not pawn:IsAlive() or pawn:GetWorld():GetAddress()~=world:GetAddress()
      or core.l2n[pid] or core.n2l[pid] or core.endQ[pid] or core.newQ[pid] or core.quietDestroy[pid]
      or core.tomb[pid] or core.remoteQ[pid] or core.uncertainSpawn[pid] or not core.cargo:known(core,pid,pid)
      or not core.cargo:raw(core,pid) or api.itemBasis(a,pid)~=core.cargo:raw(core,pid)
      or a:GetClass():GetFName():ToString()~="BP_DynamicMeshActor_C" then return end
  local comp=pawn:GetGrabbedObject()
  if ok(comp) and (not ok(comp:GetOwner()) or comp:GetOwner():GetAddress()==a:GetAddress()) then return end
  local root,inv=a:K2_GetRootComponent(),a.InternalInventory
  if not ok(root) or root:GetFName():ToString()~="MeshComponent" or root.Mobility~=2
      or not ok(root:GetOwner()) or root:GetOwner():GetAddress()~=a:GetAddress()
      or not ok(inv) or not ok(inv:GetOwner()) or inv:GetOwner():GetAddress()~=a:GetAddress()
      or inv:GetNumOccupiedSlots()~=1 then return end
  local rows=xa.read({inv=inv,a=a})
  if not rows then return end
  local slot,v=next(rows)
  if not slot or next(rows,slot) or v.path~=item or v.n~=1 or v.hex~="" then return end
  local r={item=item,flags=v.flags,body=table.concat({a:GetAddress(),root:GetAddress(),inv:GetAddress(),slot},"/")}
  local up,part=a:GetAttachParentActor(),root:GetAttachParent()
  if not ok(up) and not ok(part) then r.loose=true;return r end
  if observe and ok(up) and ok(part) and up:GetClass():GetFName():ToString()=="BP_Boat_Barge_C" then
    return W.readCargoSupport(a,pid,root,up,part,r)
  end
  if not ok(up) or not ok(part) or dying(up) or up:GetFName():ToString()~="WorldStaticActor"
      or up:GetClass():GetFName():ToString()~="BP_StaticWorldActor_C"
      or up:GetWorld():GetAddress()~=world:GetAddress() or part:GetWorld():GetAddress()~=world:GetAddress()
      or part:GetFName():ToString()~="Box" or part:GetClass():GetFName():ToString()~="BoxComponent"
      or not ok(part:GetOwner()) or part:GetOwner():GetAddress()~=up:GetAddress()
      or up:K2_GetRootComponent():GetAddress()~=part:GetAddress() or not subsystem:IsActorDetachable(a)
      or not a:GetActorEnableCollision() or root:GetCollisionEnabled()~=3 or root:IsSimulatingPhysics(none()) then return end
  local children=root.AttachChildren
  if not children or #children<1 or #children>8 then return end
  local k=StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
  if not ok(k) then return end
  local tf=part:K2_GetComponentToWorld()
  local t,s,rot=tf.Translation,tf.Scale3D,k:TransformRotation(tf,Rot.make(0,0,0))
  if not (t.X^2+t.Y^2+t.Z^2<.01^2 and (s.X-1)^2+(s.Y-1)^2+(s.Z-1)^2<.001^2
      and math.max(math.abs(Rot.p(rot)),math.abs(Rot.w(rot)),math.abs(Rot.r(rot)))<.01) then return end
  local q,y=a:K2_GetActorLocation(),a:K2_GetActorRotation()
  r.x,r.y,r.z,r.p,r.w,r.r=q.X,q.Y,q.Z,Rot.p(y),Rot.w(y),Rot.r(y)
  local l,b=root.RelativeLocation,root.RelativeRotation
  if not core.cargo.pierMatch(r,{x=l.X,y=l.Y,z=l.Z,p=Rot.p(b),w=Rot.w(b),r=Rot.r(b)}) then return end
  r.anchor=table.concat({up:GetAddress(),part:GetAddress()},"/")
  -- Extra children sometimes remain briefly after a real release.
  -- A pending result grants no mesh and cannot authorize any write.
  if #children>1 then r.pending=true;return r end
  local child=children[1]
  if type(child)=="userdata" and (child:type()=="RemoteUnrealParam" or child:type()=="LocalUnrealParam") then child=child:get() end
  if not ok(child) or child:GetFName():ToString()~="VoyageInventory"
      or not ok(child:GetOwner()) or child:GetOwner():GetAddress()~=a:GetAddress() then return end
  r.fixture=r.anchor.."/"..child:GetAddress()
  return r,root
end
function api.cargoPier(a,pid,item)
  return (try(W.cargoPierParts,a,pid,item))
end
-- Independent readback only. A mount outside the placement envelope
-- cannot satisfy cargoPier, deck_finish, cargoAlign or a wake-up request.
function W.readCargoSupport(a,pid,root,up,part,r)
  if part:GetClass():GetFName():ToString()~="VoyageFastSceneComponent"
      or part:GetWorld():GetAddress()~=world:GetAddress() or not subsystem:IsActorDetachable(a)
      or not a:GetActorEnableCollision() or root:GetCollisionEnabled()~=3 or not root:IsSimulatingPhysics(none()) then return end
  local children=root.AttachChildren
  if not children or #children~=1 then return end
  local child=children[1]
  if type(child)=="userdata" and (child:type()=="RemoteUnrealParam" or child:type()=="LocalUnrealParam") then child=child:get() end
  if not ok(child) or child:GetFName():ToString()~="VoyageInventory"
      or not ok(child:GetOwner()) or child:GetOwner():GetAddress()~=a:GetAddress() then return end
  local q=W.cargoDeckParts(a,pid)
  if not q or q.mode~="V" or q.boat~=up:GetAddress() or q.mesh~=part:GetAddress()
      or q.root~=root:GetAddress() then return end
  local tf=part:K2_GetComponentToWorld()
  local s=tf.Scale3D
  local p,v=root.RelativeLocation,root.RelativeRotation
  if not ((s.X-1)^2+(s.Y-1)^2+(s.Z-1)^2<.001^2 and
      core.cargo.pierMatch(q,{x=p.X,y=p.Y,z=p.Z,p=Rot.p(v),w=Rot.w(v),r=Rot.r(v)})) then return end
  r.x,r.y,r.z,r.p,r.w,r.r=q.x,q.y,q.z,q.p,q.w,q.r
  r.support,r.anchor="V",table.concat({q.boat,q.mesh,child:GetAddress()},"/")
  return r
end
function api.cargoSupport(a,pid,item)
  return (try(function()
    if not ok(a) or dying(a) or not ok(a:GetAttachParentActor()) then return end
    local q=W.cargoPierParts(a,pid,item,true)
    if q and q.fixture then q.support,q.anchor="P",q.fixture end
    if q and q.support then return q end
  end))
end
function api.placePier(a,pid,check,h)
  return try(function()
    local before,goal=check.before,check.goal
    local function same()
      if not core or core.cargo.incoming[pid]~=h or h.pierCheck~=check or h.pierDone
          or h.w~=api.cargoWorld() or h.a~=a or core.cargo.localUntil[pid] or core.cargo.turns[pid]
          or core.cargo.yielding[pid] or not h.done or not h.pierSince or not check.placed then return end
      local q,root=W.cargoPierParts(a,pid,before.item)
      if q and root and q.fixture==before.fixture and q.body==before.body and q.flags==before.flags then
        return q,root
      end
    end
    local q,root=same()
    if not q or not core.cargo.pierMatch(q,before) or math.abs(q.z-goal.z)>95
        or (q.x-goal.x)^2+(q.y-goal.y)^2+(q.z-goal.z)^2>360^2 then return end
    local function fit(mesh,p)
      mesh:K2_SetRelativeLocationAndRotation({X=p.x,Y=p.y,Z=p.z},Rot.make(p.p,p.w,p.r),false,{},false)
    end
    -- Do not detach, teleport the parent, toggle simulation or overwrite
    -- collision. Roll back a partial fit only while every handle matches.
    local good=pcall(fit,root,goal)
    local after,mesh=same()
    if after and good and core.cargo.pierMatch(after,goal) then return true end
    if after and not core.cargo.pierMatch(after,before) then fit(mesh,before) end
  end)
end

-- Distinguish the original physical placement of a newly created replica
-- from a grip, inventory change or a saved actor already on this deck.
function W.cargoDeckParts(a,pid)
  if not api.cargoWorld() or not api.itemCurrent(a,pid) or api.itemHeld(a)
      or core.held==pid or core.endQ[pid] or core.newQ[pid] or core.quietDestroy[pid] or onBoard(a)
      or a:GetClass():GetFName():ToString()~="BP_DynamicMeshActor_C" or not kindOf(a).item
      or not ok(subsystem) or not ok(subsystem:GetWorld())
      or subsystem:GetWorld():GetAddress()~=world:GetAddress()
      or not W.runtime.registered(subsystem,a,a:GetClass()) then return end
  local n=core:net(pid)
  if not core.cargo:known(core,pid,n) or core.tomb[n] or core.remoteQ[n]
      or core.uncertainSpawn[n] or core.cargo.blocked[pid] then return end
  local b=boatPose("BP_Boat_Barge_C")
  local boat=b and b.a
  if not ok(boat) or dying(boat) or boat:GetWorld():GetAddress()~=world:GetAddress()
      or boat:GetClass():GetFName():ToString()~="BP_Boat_Barge_C" then return end
  local mesh,root=boat:K2_GetRootComponent(),a:K2_GetRootComponent()
  if not ok(mesh) or mesh:GetFName():ToString()~="VehicleMesh" or not ok(mesh:GetOwner())
      or mesh:GetOwner():GetAddress()~=boat:GetAddress() or not ok(root)
      or not ok(root:GetOwner()) or root:GetOwner():GetAddress()~=a:GetAddress() then return end
  local up,part=a:GetAttachParentActor(),root:GetAttachParent()
  local mode
  if ok(up) and ok(part) and up:GetAddress()==boat:GetAddress() and part:GetAddress()==mesh:GetAddress() then
    mode="V"
  elseif not ok(up) and not ok(part) then mode="L"
  else return {mode="other"} end
  local k=StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
  if not ok(k) then return end
  local tf=mesh:K2_GetComponentToWorld()
  local q=k:InverseTransformLocation(tf,a:K2_GetActorLocation())
  local rot=k:InverseTransformRotation(tf,a:K2_GetActorRotation())
  local r={mode=mode,boat=boat:GetAddress(),mesh=mesh:GetAddress(),root=root:GetAddress(),
    x=q.X,y=q.Y,z=q.Z,p=Rot.p(rot),w=Rot.w(rot),r=Rot.r(rot)}
  if mode=="V" then
    local v,weld=root.RelativeLocation,root.RelativeRotation
    if (q.X-v.X)^2+(q.Y-v.Y)^2+(q.Z-v.Z)^2>1
        or not Rot.same(r,{p=Rot.p(weld),w=Rot.w(weld),r=Rot.r(weld)}) then return end
  end
  return r,{b=b,boat=boat,mesh=mesh,root=root}
end
function api.cargoDeck(a,pid)
  return (try(W.cargoDeckParts,a,pid))
end
function api.cargoAlign(a,pid,goal,observed)
  return try(function()
    local r,v=W.cargoDeckParts(a,pid)
    if not r or not v or r.mode~="L" or observed.boat~=r.boat or observed.mesh~=r.mesh
        or observed.root~=r.root or core.cargo.localUntil[pid]
        or core.cargo.touched[pid] and not core.cargo.deck:releasing(core,core:net(pid))
        or not core.cargo.deck:busy(core:net(pid)) or not a:GetActorEnableCollision() then return "refused" end
    if held[a:GetAddress()] then return end
    local root=v.root
    if not root:IsSimulatingPhysics(none()) or root:GetCollisionEnabled()==0 then return end
    local children=root.AttachChildren
    if not children or #children>24 then return "refused" end
    for i=1,#children do
      local q=children[i]
      if type(q)=="userdata" and (q:type()=="RemoteUnrealParam" or q:type()=="LocalUnrealParam") then q=q:get() end
      if not ok(q) or not ok(q:GetOwner()) or q:GetOwner():GetAddress()~=a:GetAddress() then return "refused" end
    end
    local deck=require("deck_finish")
    local point=deck.point({f="BP_Boat_Barge_C",binding="V",weld=goal,
      deck={goal.x,goal.y,goal.z,goal.w},stable=true},v.b)
    if not point then return end
    local l=a:K2_GetActorLocation()
    local dx,dy,dz=point.x-l.X,point.y-l.Y,point.z-l.Z
    local d=math.sqrt(dx*dx+dy*dy+dz*dz)
    if d>360 or math.abs(dz)>110 or api.itemHeld(a) then return "refused" end
    if d<7 then
      local done=deck.finish(a,root,subsystem,v.boat,v.mesh,point)
      return done and "attached" or "refused"
    end
    -- Keep collision on during the approach, in the vessel's velocity
    -- frame. Only deck_finish may do the final sub-seven-centimetre fit.
    local vel=v.mesh:GetPhysicsLinearVelocity(none())
    local k=math.min(8,240/d)
    root:SetPhysicsLinearVelocity({X=vel.X+dx*k,Y=vel.Y+dy*k,Z=vel.Z+dz*k},false,none())
    root:SetPhysicsAngularVelocityInDegrees({X=0,Y=0,Z=0},false,none())
    return "moving"
  end)
end
function api.privateLoot(a)
  return mobs and mobs:isPrivateLoot(ma.pos(a)) or false
end

function api.privateDrop(a,rec,now)
  local localDrop=enemies and enemies.drops and W.night5.personal(enemies,ma.pos(a),rec,now)
  if localDrop and not enemies.loggedDrop then
    log("enemy5 private Night loot retained locally")
    enemies.loggedDrop=true
  end
  return localDrop
end
function api.canSpawn(r) return ok(pawn) and dist(r.x, r.y, r.z) < SPAWN_RADIUS end
api.cargoAllowed=W.runtime.cargo
function api.savedItem(a,pid,r)
  return try(function()
    if not ok(a) or dying(a) or not ok(world) or a:GetWorld():GetAddress()~=world:GetAddress()
       or not ok(subsystem) or pidOf(a,true)~=pid or not kindOf(a).item then return false end
    local l=a:K2_GetActorLocation()
    if (l.X-r.x)^2+(l.Y-r.y)^2+(l.Z-r.z)^2>240^2 then return false end
    local reg=byAddr[a:GetAddress()]
    return reg and reg.pid==pid and W.runtime.registered(subsystem,a,a:GetClass())
  end)
end

function api.spawn(r)
  return try(function()
    if not W.runtime.cargo(r) or not ok(subsystem) or not api.canSpawn(r) then return end
    local cls=asset(r.class)
    local itemType=StaticFindObject("/Script/Voyage.VoyageItem")
    if not ok(cls) or not ok(itemType) then return nil,"assets-pending" end
    if path(cls)~=r.class then return end
    local list={}
    for _,it in ipairs(r.items) do
      local o=asset(it.path)
      if not ok(o) then return nil,"assets-pending" end
      if not o:IsA(itemType) or path(o)~=it.path then return end
      list[#list+1]={o,it.n}
    end
    local ticket=W.runtime.prepare(world,cls,r,Rot.make)
    if not ticket then return nil,"assets-pending" end
    local a=W.runtime.create(ticket)
    if not ok(a) or byAddr[a:GetAddress()] then log("cargo5 native creation unconfirmed");return end
    local addr=a:GetAddress()
    local good,pid=pcall(function()
      if not W.runtime.registered(subsystem,a,cls) or not kindOf(a).item then return end
      local pid=pidOf(a,true)
      if not pid or core.items[pid] or core.l2n[pid] or core.endQ[pid] or core.cargo.blocked[pid]
          or core.cargo.identity[pid] or core.tomb[pid] or core.quietDestroy[pid] then return end
      local inv=a.InternalInventory
      if not ok(inv) or inv:GetNumOccupiedSlots()~=0 then return end
      for _,it in ipairs(list) do
        local data={ItemCount=it[2],Flags=r.flags}
        if inv:AddItem(it[1],data,true,true)~=it[2] or inv:GetNumItems(it[1])~=it[2] then return end
      end
      if r.flags~=nil then
        local entries=xa.read({inv=inv,a=a})
        if not entries then return end
        local k,v=next(entries)
        if not k or next(entries,k) or v.path~=r.items[1].path or W.runtime.flags(r.class,v)~=r.flags then return end
      end
      a:UpdateMeshFromItems(false)
      return pid
    end)
    if good and pid then
      local _,pc=pidOf(a,true)
      core.cargo:stamp(core,pid,W.cargoStable(pc))
      byAddr[addr]={keys={},pid=pid,cargoPC=ok(pc) and pc:GetAddress() or nil,cargoStable=W.cargoStable(pc)}
      return pid,a
    end
    log("cargo5 new item rejected "..(good and "verification" or tostring(pid):sub(1,145)))
    if ok(a) and a:GetAddress()==addr and not dying(a) and a:GetClass():GetAddress()==cls:GetAddress() then
      byAddr[addr]={keys={}}
      subsystem:DestroyActor(a,0.0)
    end
  end)
end

function api.move(a, r)
  try(function()
    if not ok(a) or dying(a) or onBoard(a) then return end
    local addr = a:GetAddress()
    local h = held[addr]
    if h and (not ok(h.a) or h.a:GetAddress()~=addr) then held[addr],h=nil,nil end
    if not h then
      local root = a:K2_GetRootComponent()
      h = { a = a, c = ok(root) and root:IsA(StaticFindObject("/Script/Engine.PrimitiveComponent")) and root or nil }
      held[addr] = h
    end
    local now,reg=os.clock(),byAddr[addr]
    -- TCP can deliver the hand and the release in a single frame.
    -- Keep a short-lived, item-specific proof without replaying old poses.
    if (r.held and r.binding=="L" or r.deferred and r.handRelease and r.binding) and reg and reg.pid then
      h.lift,h.liftAt=reg.pid,now
    elseif not r.handRelease or not r.binding then
      h.lift,h.liftAt=nil,nil
    end
    require("deck_finish").observe(h,r,now)
    h.to, h.t = r,now
    if Net and Net.role=="C" and reg and reg.pid and core.l2n[reg.pid] then
      h.gapFrames=(h.gapFrames or 0)+1
    end
  end)
end
local ZERO = { X = 0, Y = 0, Z = 0 }
local function angle(f, t) return f + ((t - f + 180) % 360 - 180) * 0.5 end
local function soften(h)
  if h.soft then return end
  h.soft = {}
  local function one(c)
    if type(c) == "userdata" and c:type() == "RemoteUnrealParam" then c = c:get() end
    if not ok(c) or c:GetCollisionEnabled() == 0 then return end
    local e = { c = c }
    for ch = 0, 31 do
      if c:GetCollisionResponseToChannel(ch) == 2 then
        e[#e + 1] = ch
        c:SetCollisionResponseToChannel(ch, 1)
      end
    end
    h.soft[#h.soft + 1] = e
  end
  local list = h.a:K2_GetComponentsByClass(StaticFindObject("/Script/Engine.PrimitiveComponent"))
  if type(list) == "table" then for _, c in pairs(list) do one(c) end
  else list:ForEach(function(_, c) one(c) end) end
  if h.c and ok(h.c) then
    h.grav = h.c:IsGravityEnabled()
    h.c:SetEnableGravity(false)
  end
end
local function harden(h)
  local soft = h.soft
  if not soft then return end
  h.soft = nil
  for _, e in ipairs(soft) do
    try(function()
      if not ok(e.c) then return end
      for _, ch in ipairs(e) do e.c:SetCollisionResponseToChannel(ch, 2) end
    end)
  end
  try(function()
    if not (h.c and ok(h.c) and h.grav) then return end
    h.c:SetEnableGravity(true)
    if not ok(h.a:GetAttachParentActor()) then h.c:WakeRigidBody(none()) end
  end)
end
local function moveHeld(now)
  for addr, h in pairs(held) do
    local reg = byAddr[addr]
    if not ok(h.a) or dying(h.a) then
      held[addr] = nil
    elseif now - h.t > 0.5 or (core.held and reg and (reg.pid == core.held or reg.mover == core.held))
        or reg and reg.pid and core.api and core.api.itemHeld and core.api.itemHeld(h.a) then
      held[addr] = nil
      harden(h)
    else
      try(function()
        local l, r, t = h.a:K2_GetActorLocation(), h.a:K2_GetActorRotation(), h.to
        local on = t.deck and boatPose(t.f)
        if t.deck and not on then harden(h);return end
        if on then
          local x, y, z, yaw = Boats.toWorld(on, t.deck[1], t.deck[2], t.deck[3], t.deck[4])
          t = require("deck_finish").point(t,on) or
            { x = x, y = y, z = z, p = t.p, w = yaw, r = t.r, held = t.held, released = t.released, binding=t.binding, f=t.f }
        end
        local dx, dy, dz = t.x - l.X, t.y - l.Y, t.z - l.Z
        local d2 = dx * dx + dy * dy + dz * dz
        local up = h.a:GetAttachParentActor()
        local key=reg and (reg.pid or reg.mover)
        if not key or not core.connected then harden(h);return end
        local yawError=math.abs((Rot.w(r)-t.w+180)%360-180)
        local attached=ok(up)
        if h.gapFrames then
          local frames,deck=h.gapFrames,core.cargo and core.cargo.deck
          h.gapFrames=nil
          if deck then pcall(deck.parentGap,deck,core,Net and Net.connected and Net.worldId,
            key,h,on,t,attached,dx,dy,dz,d2,now,frames) end
        end
        if attached then
          -- Do not use generic scene detachment on a persistent weld. An
          -- automatic update (e.g. heave) must never break an existing weld.
          harden(h)
          if not t.binding or (not t.held and on and on.a:GetAddress()==up:GetAddress()
              and d2<12^2 and (t.binding=="V" or yawError<9)) or now<(h.switchAt or 0) then return end
          local parent=byAddr[up:GetAddress()]
          local frame=parent and parent.boat
          local hand=t.held and t.binding=="L" or h.to.handRelease and h.lift==key
              and h.liftAt and now>=h.liftAt and now-h.liftAt<.45
          if not frame and not (reg.pid and hand) then return end
          h.switchAt=now+.25
          if not core.build.b.transition(h.a,key,frame,false) then return end
          h.lift,h.liftAt=nil,nil
          if not frame and ok(h.c) and not h.c:IsSimulatingPhysics(none()) then h.c:SetSimulatePhysics(true) end
          h.rest=nil
        end
        -- A stale attachment reference must never move the vehicle.
        if ok(h.a:GetAttachParentActor()) or (ok(h.c) and ok(h.c:GetAttachParent())) then return end
        if t.binding=="V" and on and d2<7^2 and not t.held and t.released then
          -- Wait for corroboration before rounding a real deck rotation
          -- back to a heading. The generic path still supports old senders.
          if h.to.grip and h.to.weld and not t.localPos then return end
          harden(h)
          if now<(h.switchAt or 0) then return end
          h.switchAt=now+.35
          if t.localPos and reg.pid and core.items[key] then
            h.rest=core.build.b.finish(h.a,key,t.f,t) or nil
            return
          end
          -- Recheck the actual location after restoring collision. A failed
          -- teleport can leave this body on the wrong side of a bulkhead.
          if not h.a:K2_TeleportTo({X=t.x,Y=t.y,Z=t.z},Rot.make(t.p,t.w,t.r)) then return end
          local p=h.a:K2_GetActorLocation()
          if (p.X-t.x)^2+(p.Y-t.y)^2+(p.Z-t.z)^2<7^2 then
            h.rest=core.build.b.transition(h.a,key,t.f,true) or nil
          end
          return
        end
        if t.held or t.binding=="V" then h.rest = nil
        elseif d2 < 64 or (h.rest and d2 < (t.released and 144 or 1600)) then
          -- Restore collisions before the next physics step with the velocity
          -- of the moving deck, not the last correction towards it.
          if t.released and on and h.soft and h.c and ok(h.c) and h.c:IsSimulatingPhysics(none()) then
            local bv = on.a:K2_GetRootComponent():GetPhysicsLinearVelocity(none())
            h.c:SetPhysicsLinearVelocity({ X = bv.X, Y = bv.Y, Z = bv.Z }, false, none())
          end
          h.rest = true
          harden(h)
          return
        else h.rest = nil end
        soften(h)
        local phys = h.c and ok(h.c) and h.c:IsSimulatingPhysics(none())
        local done = false
        if not phys or d2 > 160000 then
          done = h.a:K2_TeleportTo({ X = t.x, Y = t.y, Z = t.z }, Rot.make(t.p, t.w, t.r))
          if done == false and now - (h.forced or 0) > 0.5 then
            h.forced = now
            local was=h.a:GetActorEnableCollision()
            if was then h.a:SetActorEnableCollision(false) end
            done=try(function()return h.a:K2_TeleportTo({ X = t.x, Y = t.y, Z = t.z }, Rot.make(t.p, t.w, t.r))end)==true
            if was and ok(h.a) then h.a:SetActorEnableCollision(true) end
          end
        end
        if phys and not done then

          local function v(d) return math.max(-1500, math.min(1500, d * 10)) end
          local bx, by, bz = 0, 0, 0
          if on then
            local bv = on.a:K2_GetRootComponent():GetPhysicsLinearVelocity(none())
            bx, by, bz = bv.X, bv.Y, bv.Z
          end
          h.c:SetPhysicsLinearVelocity({ X = bx + v(dx), Y = by + v(dy), Z = bz + v(dz) }, false, none())
          h.c:SetPhysicsAngularVelocityInDegrees(ZERO, false, none())
          h.a:K2_SetActorRotation(Rot.make(angle(Rot.p(r), t.p), angle(Rot.w(r), t.w), angle(Rot.r(r), t.r)), true)
        end
      end)
    end
  end
end

function api.modDescribe(a)
  if core and core.build then return try(core.build.b.describe,a) end
end
function W.buildNotice(a)
  if core and core.build then try(core.build.b.notice,a) end
end
function W.buildInit()
  local b=require("build_view").new({
    world=function() return world end, subsystem=function() return subsystem end,
    boat=W.boatPose, core=core, log=log, path=path, id=idOf, static=onBoard, deckSample=W.deckBoxSample,
    stacked=function(a,pid)return W.printer6 and W.printer6:canLiftStack(a,pid,os.clock())end,
    kind=kindOf, asset=asset, rotate=Rot.make, register=register,
    key=function(a) return modKey[a:GetAddress()] end,
    known=function(a) return byAddr[a:GetAddress()]~=nil end,
    mark=function(a,k) modKey[a:GetAddress()]=k end,
    restore=function(a,old,k)
      local addr=a:GetAddress()
      if held[addr] then return end
      return require("restore_ids").module(core,byAddr[addr],a,old,k,W.chests,boxes,power,sockKey,modKey,addr)
    end,
    block=function(a,k)
      local addr=a:GetAddress()
      modKey[addr]=k
      byAddr[addr]=byAddr[addr] or {keys={}}
      core.modQuiet[k]=true
      if core.movers[k]==a then core:moverRemove(k) end
    end
  })
  require("build_sync").attach(core,b,function()
    local h=enemies and enemies.history
    if h and h.host==(core.tag=="H") then return h.host and h.arena or h.peer end
  end)
  W.printer6=require("printer_mount").new(core,
    function(a,pid)
      local key=a:GetAddress()
      local reg=byAddr[key]
      return reg and reg.pid==pid and not held[key] and not onBoard(a)
    end,idOf,function()return subsystem end,
    function(dest,src,long)
      if not ok(pawn) or not pawn:IsAlive() or not Net.connected then return false end
      local function far(a)
        local l=a:K2_GetActorLocation()
        local function clear(p)return (l.X-p.X)^2+(l.Y-p.Y)^2+(l.Z-p.Z)^2>(long and 340 or 125)^2 end
        return clear(dest) and clear(src)
      end
      local peer=avatar()
      return far(pawn) and ok(peer) and far(peer)
    end,log,function()return W.fab4.actors end)
end

-- A native object can be grabbed before its BeginPlay reaches our batch,
-- after a streamed reload, or after an initially empty component gained
-- its ID. Rebuild only a local registration here. A previously unseen raw
-- ID still needs the other game's independent m7 check before it can move.
local function retryGrab(a, addr)
  local k = kindOf(a)
  if not k.item then return nil,"not cargo" end
  local pid = pidOf(a, true)
  if not pid then return nil,"unregistered, native ID missing" end
  if core.cargo.blocked[pid] then return nil,core.cargo.blocked[pid] end
  local id=core:net(pid)
  if core.endQ[pid] or core.tomb[id] or core.quietDestroy[pid] then return nil,"ending or tombstoned" end
  if core.remoteQ[id] or core.uncertainSpawn[id] then return nil,"replica pending" end
  local prev = core.items[pid]
  if ok(prev) and prev:GetAddress() ~= addr then return nil,"conflicting ID" end
  if core.newQ[pid] and not ok(prev) then return nil,"local spawn pending" end
  local fresh=false
  if not core.seen[pid] and not core.l2n[pid] then
    if not api.itemBasis(a,pid) then return nil,"unregistered, persistence not verified" end
    -- Keep the birth indication when the regular 150-actor batch is
    -- backlogged. A hand by itself is never permission to send a new N.
    for _,e in ipairs(queue) do
      if ok(e[1]) and e[1]:GetAddress()==addr then
        fresh=not a:HasAnyFlags(RF_WAS_LOADED)
        break
      end
    end
  end
  register(a,fresh)
  if byAddr[addr] and byAddr[addr].pid==pid then return byAddr[addr] end
  return nil,"registration refused"
end
function api.lookupItem(pid)
  return try(function()
    local now=os.clock()
    if not api.cargoWorld() or core.items[pid] or core.localBirth[pid] or core.cargo.blocked[pid]
        or core.newQ[pid] or core.endQ[pid] or core.tomb[pid] or core.l2n[pid] or core.n2l[pid]
        or now<(core.cargo.lookupAt or 0) then return end
    core.cargo.lookupAt=now+.65
    local found,n=nil,0
    for _,a in pairs(FindAllOf("VoyageDynamicMeshActor") or {}) do
      n=n+1
      if n>512 then return end
      if ok(a) and not dying(a) and ok(a:GetWorld()) and a:GetWorld():GetAddress()==world:GetAddress()
          and pidOf(a,true)==pid then
        if found and found:GetAddress()~=a:GetAddress() then return end
        found=a
      end
    end
    if found and not byAddr[found:GetAddress()] and api.itemBasis(found,pid) then
      -- A remote hint can discover an existing actor. It must never cause
      -- a queued birth, a native spawn or a destroy through registration.
      for _,e in ipairs(queue) do
        if ok(e[1]) and e[1]:GetAddress()==found:GetAddress() then return end
      end
      register(found,false)
    end
  end)
end
local function skipped(a,reason,pid)
  local kind=a:GetClass():GetFName():ToString()
  -- The native hand also reports the free end of a mooring cable.
  -- It has its own registration and must not consume the item log budget.
  if not pid and kind~="BP_DynamicMeshActor_C" and kind~="BP_PartsBox_C" then return end
  core.cargo:notice(core,"grab "..reason,pid,kind)
end
function api.grabbed()
  return try(function()
    local c = pawn:GetGrabbedObject()
    if not ok(c) then return end
    local a = c:GetOwner()
    if not ok(a) or dying(a) then return end
    local addr = a:GetAddress()
    local reg = byAddr[addr]
    if not reg and core.connected then
      local g,now=core.cargo,os.clock()
      if g.retryAddr~=addr or now>=(g.retryAt or 0) then
        g.retryAddr,g.retryAt=addr,now+.12
        reg,g.retryWhy=retryGrab(a,addr)
        if reg then core.cargo:notice(core,"registered in hand",reg.pid,a:GetClass():GetFName():ToString()) end
        if not reg and g.retryWhy=="unregistered, native ID missing" then try(W.observeCargo,now) end
      end
      if not reg then
        skipped(a,g.retryWhy or "unregistered",kindOf(a).item and pidOf(a,true) or nil)
        return
      end
    end
    local pid = reg and (reg.pid or reg.mover)
    if not pid then skipped(a, "unregistered"); return end
    local tracked = reg.pid and core.items[pid] or core.movers[pid]
    if not ok(tracked) or tracked:GetAddress() ~= addr then skipped(a, "conflicting ID",pid); return end
    if reg.pid then
      if core.cargo.blocked[pid] then skipped(a,core.cargo.blocked[pid],pid);return end
      if ok(world) and not api.itemCurrent(a,pid) then skipped(a,"native identity changed",pid);return end
      if core.tomb[core:net(pid)] or core.endQ[pid] then skipped(a,"ending or tombstoned",pid);return end
      if core.localBirth[pid] and not core.newQ[pid] and not core.l2n[pid] and not core.cargo.deferred[pid] then
        skipped(a,"unmapped ID, birth not published",pid)
        return
      end
      return pid, a
    end
    if c:IsA(StaticFindObject("/Script/Engine.PrimitiveComponent")) then
      if c:IsSimulatingPhysics(none()) then return pid, a end
      -- Some loose storage modules suspend physics during an actual grab.
      -- Keep mounted modules and unrelated non-physical structures excluded.
      if a:GetClass():GetFName():ToString():match("^BP_SUModule_")
        and not ok(a:GetAttachParentActor()) and not onBoard(a)
        and not core.modTomb[pid] and not core.modEndQ[pid] then return pid, a end
    end
    skipped(a, "not movable")
  end)
end

-- Record just the native identity of a real loose grip during the initial
-- scan delay. Do not retain an engine object or derive a path from a pose.
function W.observeCargo(now)
  if not ok(world) or not ok(pawn) or dying(pawn) then return end
  local comp=pawn:GetGrabbedObject()
  if not ok(comp) then return end
  local a=comp:GetOwner()
  if not ok(a) or dying(a) or not ok(a:GetWorld()) or a:GetWorld():GetAddress()~=world:GetAddress()
      or ok(a:GetAttachParentActor()) then return end
  local kind=a:GetClass():GetFName():ToString()
  if kind~="BP_DynamicMeshActor_C" and kind~="BP_PartsBox_C" then return end
  local id,pc=pidOf(a,true)
  if not id then
    -- The real owner and the persistent ID can already be available
    -- on a new component whose runtime number is still zero. This is
    -- a local observation only. Never put an address on the wire.
    pc=a.VoyagePersistentActor
    if not ok(pc) or not ok(pc:GetOwner()) or pc:GetOwner():GetAddress()~=a:GetAddress()
        or pc.PersistentUniqueIdRuntime~=0 or not W.cargoStable(pc) then return end
  end
  if not ok(pc) then return end
  local t=W.earlyCargo or {count=0,items={}}
  W.earlyCargo=t
  local addr=a:GetAddress()
  local provisional="pending/"..addr
  local slot=t.items[provisional] and provisional or id or provisional
  if t.items[slot] then
    local old=t.items[slot]
    if old.addr==addr and old.pc==pc:GetAddress() and old.stable==W.cargoStable(pc)
        and (not old.pid or old.pid==id) then old.last,old.pid=now,id end
    return
  end
  if t.count>=16 then return end
  local sig=require("cargo").signature(api.describe(a))
  if not sig then return end
  t.count=t.count+1
  t.items[slot]={pid=id,addr=addr,pc=pc:GetAddress(),stable=W.cargoStable(pc),
    world=world:GetAddress(),role=Net.role,w=Net.worldId,last=now,sig=sig,kind=kind}
  local item,n=require("cargo").traceItem(sig)
  D.event("cargo","early",D.ref(id),D.ref(t.items[slot].stable),item,n,1)
end
function api.cargoPending(a,pid,sig,now)
  local early=W.earlyCargo
  if not early or not ok(a) or not ok(world) then return end
  local addr=a:GetAddress()
  local e=early.items[pid] or early.items["pending/"..addr]
  if e and e.role=="H" and e.world==world:GetAddress() and (not e.w or e.w==api.cargoWorld())
      and e.addr==addr and e.sig==sig and now>=e.last and now-e.last<=28 then
    -- Allow the local 0.14 s resume pass and one peer retry. Waiting
    -- for the initial snapshot must not consume the other player's TTL.
    e.grace=e.grace or now+.32
    return now<=e.grace
  end
end
function W.resumeCargo(now)
  local early=W.earlyCargo
  if not early or now<(early.at or 0) then return end
  early.at=now+.14
  local w=api.cargoWorld()
  for slot,e in pairs(early.items) do
    local reg=byAddr[e.addr]
    local pid=e.pid or reg and reg.pid
    if e.role~=Net.role or e.world~=world:GetAddress() or e.w and w and e.w~=w or now-e.last>28
        or pid and (core.endQ[pid] or core.tomb[core:net(pid)] or core.cargo.blocked[pid]) then
      early.items[slot]=nil
      core.cargo:notice(core,"early grip expired or world changed",pid,e.kind)
    elseif pid and w and not core.wantSnapshot then
      if not core.items[pid] then api.lookupItem(pid) end
      local a=core.items[pid]
      if ok(a) and not core.newQ[pid] then
        early.items[slot]=nil
        local id,pc=pidOf(a,true)
        if a:GetAddress()==e.addr and id==pid and ok(pc) and pc:GetAddress()==e.pc
            and W.cargoStable(pc)==e.stable and api.itemCurrent(a,pid)
            and (e.pid or e.stable~=id and reg and reg.cargoPC==e.pc and reg.cargoStable==e.stable)
            and require("cargo").signature(api.describe(a))==e.sig then
          local comp=pawn:GetGrabbedObject()
          local owner=ok(comp) and comp:GetOwner() or nil
          if not (ok(owner) and owner:GetAddress()==e.addr) and not core.cargo.turns[pid]
              and not core.cargo.incoming[pid] and not (core.remoteT and core.remoteT[pid]) then
            if core.cargo:grab(core,pid,now,true) then
              local item,n=require("cargo").traceItem(e.sig)
              D.event("cargo","early",D.ref(pid),D.ref(e.stable),item,n,2)
              core.cargo:unheld(core,pid)
              core.cargo:notice(core,"early release queued",pid,e.kind)
            end
          end
        else core.cargo:notice(core,"early actor changed",pid,e.kind) end
      end
    end
  end
  if not next(early.items) then W.earlyCargo=nil end
end


function W.reset()
  modKey, capacity, unknownSock = {}, {}, {}
  -- Map unload is not a normal drop. Do not call any of the old actors.
  known, still, Cable.blocked, Cable.items = {}, {}, {}, {}
  inHand, cableClass, shapeLog, stillLog = nil, nil, 0, 0
  nextGrow, lastShape, nextStill, nextSweep = 0, 0, 0, 0
end
local function reset()
  W.earlyCargo=nil
  for _,h in pairs(held) do if ok(h.a) then try(harden,h) end end
  try(W.fab4.reset, W.fab4)
  try(W.peer4.reset, W.peer4)
  try(W.phone7.reset,W.phone7)
  try(W.shark6.reset,W.shark6)
  W.sharkHP:reset()
  W.printer6,W.inputs6=nil,nil
  if W.recycler7 then try(W.recycler7.reset,W.recycler7) end
  W.recycler7=nil
  try(W.helm6.release,W.helm6)
  try(W.watch5.reset,W.watch5)
  if core then log("world session closed") end
  core, since, byAddr, class, queue, scanned, scanned2, subsystem = nil, nil, {}, {}, {}, false, false, nil
  sockKey, held, cables, allCables, moduleClass, sockClass = {}, {}, {}, {}, nil, nil
  W.reset()
  enemies,W.quests,W.chests,W.profile6,W.origin6 = nil,nil,nil,nil,nil
  W.xp7=nil
  mobs, boxes, boats, power, handler, swarmLog = nil, nil, nil, nil, nil, false
  deckKey, baseCache, driving, helms = nil, {}, nil, {}
  lamps, lampLog = 0, 0
  floaters, floatByKey, floatLog = {}, {}, false
  W.weatherReset()
  nearList, burstWatch, handlerCount = {}, nil, -1
  Tag.forget()
  Gear.drop()
end

-- Probe reflected game functions at startup and after the world has loaded.
-- No callback parameters or engine objects are kept between frames.
local hooks={}
local function observingSwarm()
  if enemies then return core and (core.connected or enemies:observing()) end
  local o=W.origin6
  return o and not o.failed
end
local function observeParticle(hp,kp,kind)
  if not observingSwarm() then return end
  pcall(function()
    local h,k=hp:get(),kp:get()
    if type(k)=="number" and k>=0 and k%1==0 and ok(h) then
      local slot=tostring(h:GetAddress()).."/"..tostring(k)
      if not enemies then
        if kind=="call" then W.origin6.v:lost(slot) elseif kind=="hit" then W.origin6:hit(slot) end
      elseif kind=="hit" then enemies:hit(slot) else enemies:death(slot,kind) end
    end
  end)
end
-- On the BP death notification the particle may still expose its
-- Instigator. Missing attribution is never a player kill.
local function nativeDeath(ctx,_,param)
  if not observingSwarm() or enemies and enemies.applying then return end
  pcall(function()
    local h,k=ctx:get(),param:get()
    if not ok(h) or type(k)~="number" or k<0 or k%1~=0 or k>=#h.Particles then return end
    if not enemies or not core.connected then
      local slot=tostring(h:GetAddress()).."/"..tostring(k)
      if enemies then enemies:death(slot,"event")
      else W.origin6:death(slot,os.clock());W.origin6.v:lost(slot) end
      return
    end
    local who="event"
    local okRead,byMe=pcall(function()
      if not ok(W.controller) then return false end
      local data=h:GetParticle(k)
      local source=data.Instigator:Get()
      if not ok(source) then return false end
      if source:GetAddress()==W.controller:GetAddress() or
             (ok(W.controller.Pawn) and source:GetAddress()==W.controller.Pawn:GetAddress()) then return true end
      local ps=W.controller.PlayerState
      return ok(ps) and ps:GetAddress()==source:GetAddress()
    end)
    if okRead and byMe then who="player" end
    enemies:death(tostring(h:GetAddress()).."/"..tostring(k),who)
  end)
end
local function support()
  if hooks.xp7==nil then
    hooks.xp7,hooks.cap7=require("experience").hook(function()
      if core and core.connected and Net.connected and W.profile6 and not W.profile6.ticket then
        return W.xp7,W.controller,byAddr,core
      end
    end)
    log("xp7 source hooks="..tostring(hooks.xp7).."/"..tostring(hooks.cap7))
  end
  if hooks.questStep==nil then
    hooks.questStep=require("quests").hook(function()
      if core and core.connected and Net.connected then return W.quests,W.controller end
    end)
    log("quests completion hook="..tostring(hooks.questStep))
  end
  local function hook(key,fn)
    if hooks[key] then return end
    local full="/Script/Voyage.Voyage"..key
    local okHook,pre,post=pcall(RegisterHook,full,fn)
    hooks[key]=okHook and ((type(pre)=="number" and pre>0) or (type(post)=="number" and post>0))
    log("enemy3 "..key.." registered="..tostring(hooks[key])..(okHook and "" or " "..tostring(pre):sub(1,160)))
  end
  -- This Blueprint is only in memory after the map streams in.
  if (core or W.origin6) and not hooks.blueprint then
    local path="/Game/Blueprints/AI/Swarm/BP_SwarmHandler.BP_SwarmHandler_C:OnParticleDeath_Event"
    local done,pre,post=pcall(RegisterHook,path,nativeDeath)
    hooks.blueprint=done and ((type(pre)=="number" and pre>0) or (type(post)=="number" and post>0))
    log("enemy3 BP death registered="..tostring(hooks.blueprint)..(done and "" or " "..tostring(pre):sub(1,130)))
  end
  if not hooks.spawn then
    local success,pre,post=pcall(RegisterHook,"/Script/Voyage.VoyageSwarmHandler:SpawnParticle",function()end,
      function(ctx,result)
        if not observingSwarm() then return end
        local slot=try(function()
          local h,k=ctx:get(),result:get()
          if ok(h) and type(k)=="number" and k>=0 and k<=1000000 and k%1==0 then
            return tostring(h:GetAddress()).."/"..tostring(k)
          end
        end)
        if not enemies then W.origin6.v:spawnEvent(slot)
        elseif slot or enemies:trackingInitial(os.clock()) then enemies:spawnEvent(slot)
        elseif enemies.host then enemies:uncertainSpawn() end
      end)
    hooks.spawn=success and type(post)=="number" and post>0
    log("enemy4 spawn hook="..tostring(hooks.spawn))
  end
  hook("SwarmHandler:KillParticle",function(h,k)observeParticle(h,k,"call")end)
  hook("SwarmHandler:DamageParticle",function(h,k)observeParticle(h,k,"hit")end)
  hook("BaseCharacter:OnTakeAnyDamageHandler",function(ctx,victim,amount,kind,controller,causer)
    if not enemies or not core or not core.connected or Net.role~="C" then return end
    try(function()
      W.night5.hurt(W,enemies,ctx:get(),victim:get(),amount:get(),causer:get())
      if Net.connected and next(W.sharkHP.index) then
        W.sharkHP:hit(os.clock(),ctx:get(),victim:get(),controller:get(),causer:get(),amount,pawn)
      end
    end)
  end)
end
function W.start()
  do
    local ready,h=pcall(RegisterHook,"/Script/Voyage.VoyageFabricator:OnActorSpawned",function(ctx,param)
      if not core or not core.build or not core.connected then return end
      try(function()
        local maker=ctx:get()
        if not Net.connected then return end
        core.build.b.result(param:get(),maker)
      end)
    end)
    log("build4 result hook="..tostring(ready and h~=nil and h~=-1))
  end
  support()
  RegisterBeginPlayPostHook(function(ctx)
    if core and #queue < 20000 then queue[#queue + 1] = { ctx:get(), os.clock() } end
  end)
  RegisterEndPlayPreHook(function(ctx, reason)
    if not core then return end
    local addr = ctx:get():GetAddress()
    if core.build then
      if core.build.b.trace then core.build.b.trace(core.build.b.born[addr],16) end
      core.build.b.born[addr]=nil
      if core.build.b.waiting then core.build.b.waiting[addr]=nil end
    end
    local reg = byAddr[addr]
    local why = reason:get()
    if allCables[addr] or inHand and (inHand.ca == addr or inHand.aa == addr)
        or reg and reg.cable then Cable.retire(addr, why) end
    if not reg then
      if why == 0 then try(W.broken, ctx:get()) end
      return
    end
    byAddr[addr] = nil
    if reg.loose then mobs:looseEnd(ctx:get(), addr) end
    if why == 0 and (reg.pid or reg.mover or reg.egg) then
      local far = true
      try(function()
        if not ok(pawn) then return end
        local l = ctx:get():K2_GetActorLocation()
        far = dist(l.X, l.Y, l.Z) > (reg.egg and 8000 or 3000)
      end)
      if far then why = 3 end
    end
    for _, k in ipairs(reg.keys) do core:stateRemove(k) end
    if reg.egg then mobs:eggRemove(reg.egg, why) end
    if reg.npc then mobs:npcRemove(reg.npc) end
    if reg.box then W.chests:remove(reg.box);boxes:remove(reg.box) end
    if reg.machine and W.recycler7 then W.recycler7:forget(reg) end
    for _, mk in ipairs(reg.machine or {}) do boxes:remove(mk) end
    if reg.boat then
      boats:remove(reg.boat)
      baseCache = {}
    end
    if reg.door then core:doorRemove(reg.door) end
    if reg.lever then core:leverRemove(reg.lever) end
    if reg.plat then core:platRemove(reg.plat) end
    if reg.power then power:remove(reg.power) end
    if reg.mover then
      core:moverRemove(reg.mover)
      core:modEnd(reg.mover, why)
      if core.build and core.build.b.retire then core.build.b.retire(reg.mover,why==0) end
    end
    modKey[addr] = nil
    for _, s in ipairs(reg.socks or {}) do
      local slot = core.socks[s[1]]
      if slot and slot.registration == s then
        core:sockRemove(s[1])
        if sockKey[s[2]] == s[1] then sockKey[s[2]] = nil end
      end
    end
    held[addr] = nil
    allCables[addr] = nil
    if reg.pid then
      local known=core.items[reg.pid]
      if ok(known) and known:GetAddress()==addr then
        core:itemEnd(reg.pid,why,try(label,ctx:get()))
      end
    end
  end)
  for _, fn in ipairs({ "OnFabricationStarted", "OnFabricationFinished", "OnFabricationCancelled", "OnFabricationPaused", "OnFabricationResumed" }) do
    local good, err = pcall(RegisterHook, "/Script/Voyage.VoyageFabricator:" .. fn, function(ctx) try(W.fabEvent, ctx:get(), fn) end)
    if not good then log("hook " .. fn .. " not available: " .. tostring(err)) end
  end
  for _, fn in ipairs({ "QueueItem", "SetPaused", "CancelCurrentItem", "NotifyBuildCompleted" }) do
    local path="/Script/Voyage.VoyageFabricatorComponent:"..fn
    local paired=fn=="QueueItem" or fn=="CancelCurrentItem"
    local function observeComponent(ctx, instigator, item)
      try(function()
        if fn == "NotifyBuildCompleted" then
          -- Static function on the class default object. It has no actor owner.
          if W.buildNotice and not fabEcho and core and core.connected then
            local completed = try(function() return item:get() end)
            try(W.buildNotice, nil, completed)
            if core.build and core.build.b.notify then core.build.b.notify(completed~=nil) end
          end
          return
        end
        if paired and core and core.connected and Net.connected and Net.role=="C" and W.inputs6 then
          try(W.inputs6.prime,W.inputs6,ctx:get(),pawn,world,os.clock(),fn)
        end
        if fabLog2 >= 30 then return end
        fabLog2 = fabLog2 + 1
        local c = ctx:get()
        local o = c:GetOwner()
        log("fabricator component " .. fn .. " on " .. (ok(o) and o:GetClass():GetFName():ToString() or "?") .. ", queue " .. #c.ItemQueue)
      end)
    end
    if paired then
      local registered=pcall(RegisterHook,path,observeComponent,function(ctx)
        try(function()
          if core and core.connected and Net.connected and Net.role=="C" and W.inputs6 then
            W.inputs6:finish(ctx:get(),pawn,world,os.clock())
          end
        end)
      end)
      if not registered then pcall(RegisterHook,path,observeComponent) end
    else pcall(RegisterHook,path,observeComponent) end
  end
  RegisterLoadMapPreHook(function()
    Net.leave()
    reset()
    pawn = nil
    if W.onReset then W.onReset() end
  end)
  log("ready")
end

local lastFrame, slowFrames = 0, 0
function W.frame()
  lastFrame = os.clock()
  if W.field5.interrupted then W.weatherExpiry(lastFrame) end
  if not Net.live(lastFrame) then
    -- Without a pawn the normal tick can be absent for many frames.
    -- Disable event hooks now and still force syncStart's reset on return.
    if core and core.connected then
      core:setConnected(false)
      core.worldGeneration=nil
      try(Tag.drop)
      try(Gear.show,nil,world)
      if W.onPeerGone then try(W.onPeerGone) end
    end
    return
  end
  if next(W.shark6.active) then
    try(W.shark6.frame,W.shark6,lastFrame,world,pawn,W.peer4,core and core.connected and Net.connected and Net.role=="C")
  end
  if not core or not ok(pawn) then return end
  local now = os.clock()
  try(core.tickPlats, core, now, true)
  if enemies and Net.role=="C" and enemies.play and core.connected and Net.connected then
    try(enemies.frame,enemies,now,world,pawn)
  end
  local a = W.avatar and W.avatar()
  local ctl = W.controller
  if ok(ctl) and ok(world) then try(Tag.update, ok(a) and not dying(a) and a or nil, world, Net.connected and (Net.peer or "Player") or nil, ctl, now) end
end

function W.send(l) if Net.connected then Net.send(l) end end

local function scan()
  scanned = true
  subsystem = FindFirstOf("VoyagePersistentSubsystem")
  for _, pc in pairs(FindAllOf("VoyagePersistentActorComponent") or {}) do
    try(function() core:note(string.format("%d", pc.PersistentUniqueIdRuntime)) end)
  end
  for _, cn in ipairs({ "ModulesConnectCable", "VoyageDynamicMeshActor", "VoyageDoorActor", "VoyageModuleGenericSwitchActor", "VoyageEggSackActor", "VoyageNPCBaseCharacter", "VoyageBoatPawn", "BP_Steering_C", "BP_LightBase_C", "BP_Ladder_Extendable_C" }) do
    for _, a in pairs(FindAllOf(cn) or {}) do try(register, a, false) end
  end
  for _, m in pairs(FindAllOf("VoyageModuleComponent") or {}) do
    try(function()
      local o = m:GetOwner()
      if ok(o) and not byAddr[o:GetAddress()] then register(o, false) end
    end)
  end
  for _, i in pairs(FindAllOf("VoyageBaseInventoryComponent") or {}) do
    try(function()
      local o = i:GetOwner()
      if ok(o) and not byAddr[o:GetAddress()] then
        local k = kindOf(o)
        if k.box then register(o, false) end
      end
    end)
  end
  for _, s in pairs(FindAllOf("ModuleSocketComponent") or {}) do
    try(function()
      local o = s:GetOwner()
      if ok(o) and not byAddr[o:GetAddress()] then
        local k = kindOf(o)
        if k.sock then register(o, false) end
      end
    end)
  end
  local items, st = 0, 0
  for _ in pairs(core.items) do items = items + 1 end
  for _ in pairs(core.states) do st = st + 1 end
  local eg, np = 0, 0
  for _ in pairs(mobs.eggs) do eg = eg + 1 end
  for _ in pairs(mobs.npcs) do np = np + 1 end
  local pn = 0
  for _ in pairs(core.plats) do pn = pn + 1 end
  log("elevators and platforms: " .. pn)
  local bn = 0
  for _ in pairs(boxes.boxes) do bn = bn + 1 end
  for _ in pairs(W.chests.boxes) do bn=bn+1 end
  log("containers: " .. bn)
  log("lights on board: " .. lamps)
  log(string.format("scan: %d items, %d states, %d sockets, %d egg sacks, %d enemies", items, st, #core.sockOrder, eg, np))
  scanned2 = true
end

-- During world warmup, observe only nearby player boxes. No networking,
-- actor registration or writes until the normal scanner owns their keys.
function xa.chestId(h)
  return try(function()
    if ok(h.a) and ok(h.inv) and not dying(h.a) then
      return tostring(h.a:GetAddress()).."/"..tostring(h.inv:GetAddress())
    end
  end)
end
function W.observeChests(now)
  if not Net.worldId or Net.role~="C" or W.profile6.ticket or not ok(world) or not ok(pawn) then return end
  W.chests=W.chests or require("chests").new(xa)
  if now<(W.chests.nextEarly or 0) then return end
  W.chests.nextEarly=now+1
  local wid=world:GetAddress()
  for _,inv in pairs(FindAllOf("VoyageBaseInventoryComponent") or {}) do
    try(function()
      if not ok(inv) or inv:GetWorld():GetAddress()~=wid or inv.Type~=4 then return end
      local a=inv:GetOwner()
      if not ok(a) or dying(a) then return end
      local kind=a:GetClass():GetFName():ToString()
      if not kind:match("^BP_Inventory_PlayerBox[%w_]*_C$") then return end
      local h={a=a,inv=inv}
      if (xa.distance(h) or 1e9)>=1600 then return end
      local id=idOf(a)
      if id then W.chests:observeStart(id..":"..kind,h) end
    end)
  end
end
function W.tick(p, w, onPeer, vehicle)
  driving = vehicle
  local now = os.clock()
  Net.update(now,w)
  if Net.loading then return end
  if Net.blocked then
    if core or W.profile6 then
      if core then core:setConnected(false) end
      try(Tag.drop)
      try(Gear.show,nil,world)
      if W.onPeerGone then try(W.onPeerGone) end
      reset()
    end
    return
  end
  pawn = p
  since = since or now
  world = w
  if not W.profile6 then
    W.profile6=require("guest_profile").new({bag=xa.bag,replace=xa.replace,send=W.send,log=log})
  end
  -- Restoration uses the locally verified import during warmup. Waiting
  -- for the peer here would consume the short pre-interaction window.
  try(W.profile6.early,W.profile6,now,Net.role,Net.worldId~=nil)
  if now - since < WARMUP then
    try(W.observeCargo,now)
    if now-since>=2 then try(W.observeChests,now) end
    if not W.origin6 then
      W.origin6=require("swarm_origin").new(log)
      support()
    end
    if hooks.spawn and hooks.blueprint then W.origin6:tick(w,p,now) end
    return
  end
  if not core then
    core = Core.new(api, Net.role)
    W.buildInit()
    mobs = Mobs.new(ma)
    support()
    try(function()
      local cls=StaticFindObject("/Script/Voyage.VoyageSwarmHandler")
      if not ok(cls) then return end
      local names={}
      cls:ForEachFunction(function(fn)
        if #names<30 then names[#names+1]=fn:GetFName():ToString() end
      end)
      log("enemy3 swarm API: "..table.concat(names,","))
    end)
    enemies = Enemy.new({nightSpawn=true,motion=true,playback=true,continuity=true,initial=W.origin6,
      peer=function(t) return W.night5.peer(W,t) end,
      target=function(t,p) return W.night5.target(W,t,p) end,
      assignment=function(t,p) return W.night5.assignment(W,t,p) end,
      contact=W.night5.verify,
      shared=function() return W.watch5.active end,
      hostOnline=function() return core and core.connected and Net.connected and Net.role=="H" end,
      lifetime=function()
      return hooks.blueprint==true and hooks.spawn==true
    end,now=ma.now,send=ma.send,log=log,
    localLoot=function(p,t) W.night5.mark(enemies,p,t) end,
    loot=function(p)
      if p and p.kind=="DA_SwarmTemplate_Night" then W.night5.mark(enemies,p,ma.now())
      else mobs:lootWindow(p) end
    end},W.origin6 and W.origin6.v or SwarmView.new(log))
    W.chests=W.chests or require("chests").new(xa)
    if W.chests.start then log("chest6 observed before sync count="..W.chests.start.n) end
    W.deckBoxes6=require("deck_boxes").new(core,W.chests,W.deckBoxSample,W.deckBoxFollow)
    W.inputs6=require("fabricator_inputs").new(W.chests,function(addr)
      local r=byAddr[addr]
      if r and not r.boat then return r.box end
    end)
    W.quests=require("quests").new(log,W.send,function()return W.chests and W.chests.session end)
    W.xp7=require("experience").new(log,W.send)
    boxes = Boxes.new(xa)
    W.recycler7=require("recycler").new(core,xa.recyclerApi())
    boats = Boats.new(ba)
    power = Power.new(pa)
    local loaded,meter=pcall(function() return require("power_meter").new() end)
    if loaded then power.meter=meter else D.event("build","meter_guard",4) end
  end
  core.tag = Net.role
  mobs.host = Net.role == "H"
  boats.host = Net.role == "H"
  boxes.host = boats.host
  power.host = boats.host
  if not scanned then scan() end

  -- Verify the other load before processing any gameplay message.
  Net.syncStart(core, now, function()
    if W.recycler7 then try(W.recycler7.reset,W.recycler7) end
    try(W.fab4.reset, W.fab4)
    try(W.peer4.reset, W.peer4)
    try(W.phone7.reset,W.phone7)
    try(W.shark6.reset,W.shark6)
    W.sharkHP:reset()
    try(W.helm6.release,W.helm6)
    try(boats.reset,boats)
    try(power.reset,power)
    try(W.watch5.reset,W.watch5)
    W.weatherReset(true)
    for _,h in pairs(held) do if ok(h.a) then try(harden,h) end end
    held={}
    core.build:reset()
    enemies:reset(mobs.host)
    W.chests:reset(mobs.host)
    W.xp7:link(Net.role,W.chests.session)
    W.deckBoxes6:reset()
    W.profile6:link()
    W.quests:reset()
    try(Tag.drop)
    try(Gear.show,nil,world)
    if W.onPeerGone then try(W.onPeerGone) end
  end)
  if Net.blocked then reset(); return end
  if not Net.connected then
    -- Preserve passive observation and pending chest receipts for the
    -- same pair. Do not run deferred remote physics or spawn queues.
    if W.field5.interrupted then W.weatherExpiry(os.clock()) end
    if W.water5.debt then try(W.water5.offline,W.water5,os.clock(),world,pawn,Net) end
    core.mooringRecovery:offline(core, Net.worldId)
    if enemies.history then
      try(enemies.history.offline,enemies.history,enemies,os.clock(),world,pawn,handler)
    end
    for _,e in pairs(helms) do
      if e.off then
        try(function()
          e.off=nil
          if ok(e.a) and not dying(e.a) then e.a:SetActorEnableCollision(true) end
        end)
      end
    end
    return
  end
  D.phase(1) -- through the input read and link checks
  local batch, keep = queue, {}
  queue = {}
  for i, e in ipairs(batch) do
    if i > 150 then
      keep[#keep + 1] = e
    else
      try(function()
        local a = e[1]
        if not ok(a) or byAddr[a:GetAddress()] then return end
        local fresh=not a:HasAnyFlags(RF_WAS_LOADED)
        if e[3] then
          if not fresh or now-e[2]>=2 or not core.build then return end
          local ready=core.build.b.late(a,e[3])
          if ready==nil then keep[#keep+1]=e;return end
          if not ready then return end
        end
        local done,early=register(a,fresh)
        if not done and now-e[2]<2 then
          e[3]=early or e[3]
          keep[#keep+1]=e
        end
      end)
    end
  end
  for _, e in ipairs(queue) do keep[#keep + 1] = e end
  queue = keep

  D.phase(2) -- pending registrations
  if Net.connected then Net.receive(function(l)
    if #l>65536 then return end
    local t = l:sub(1, 2)
    local k = t:sub(1, 1)
    if l:sub(1,3)=="p6\t" then try(W.profile6.receive,W.profile6,l,Net.role,os.clock())
    elseif l:sub(1,3)=="x7\t" then try(W.xp7.receive,W.xp7,l,os.clock())
    elseif l:sub(1,3)=="d6\t" then try(W.deckBoxes6.receive,W.deckBoxes6,l,os.clock())
    elseif l:sub(1,3)=="v6\t" then try(W.sharkHP.receive,W.sharkHP,l,os.clock())
    elseif l:sub(1,3)=="f6\t" then try(W.printer6.receive,W.printer6,l,now)
    elseif l:sub(1,3)=="t7\t" then try(W.phone7.receive,W.phone7,l,os.clock())
    elseif l:sub(1,3)=="i7\t" then try(W.recycler7.receive,W.recycler7,l,now)
    elseif t == "P\t" or t == "E\t" then
      if k == "P" then try(W.peer4.pose, W.peer4, now, l:sub(3)) end
      onPeer(k, l:sub(3))
    elseif t == "v\t" then try(W.fab4.receive, W.fab4, l, now)
    elseif t == "A\t" or t == "J\t" or t == "B\t" then Gear.receive(k, l:sub(3))
    elseif t == "I\t" then try(Gear.play, avatar(), l:sub(3))
    elseif t == "i\t" or t == "b\t" or t == "r\t" then
      local f = {}
      for v in (l .. "\t"):gmatch("([^\t]*)\t") do f[#f + 1] = v end
      local s = k == "i" and boxes or k == "b" and boats or power
      try(s.receive, s, f)
    elseif t == "h\t" or t == "f\t" or t == "e\t" or t == "a\t" then
      local f = {}
      for v in (l:sub(3) .. "\t"):gmatch("([^\t]*)\t") do f[#f + 1] = v end
      try(W.extraReceive, k, f)
    elseif t=="z\t" then try(W.quests.receive,W.quests,l,now)
    elseif t=="c\t" and #l<=60700 then
      local fs={}
      for v in (l.."\t"):gmatch("([^\t]*)\t") do
        if #fs>=9 then return end
        fs[#fs+1]=v
      end
      try(W.chests.receive,W.chests,fs)
    elseif t == "j\t" or l:sub(1,3)=="o6\t" then
      if #l <= (k=="j" and 240 or 1500) then
        local f = {}
        for v in (l .. "\t"):gmatch("([^\t]*)\t") do
          if #f>=14 then return end
          f[#f+1]=v
        end
        try(enemies.receive,enemies,f)
      end
    elseif t=="u\t" or t=="x\t" or t=="g\t" then
      try(core.build.receive,core.build,l)
    elseif t:sub(2) == "\t" and Mobs.types[k] then
      local f = {}
      for v in (l:sub(3) .. "\t"):gmatch("([^\t]*)\t") do f[#f + 1] = v end
      table.insert(f, 1, k)
      try(mobs.receive, mobs, f)
    else
      if t == "Q\t" or t == "q\t" then
        Net.syncLine(core, l, function()
          W.quests:snapshot()
          Gear.forget()
          boats:wake()
          power:resend()
          -- Only the host may replay saved world state on reconnect.
          -- Ordinary guest changes still travel via their normal events.
          if core.tag == "H" then
            W.chests:snapshot()
            boxes:snapshot()
            core:snapshot()
          end
        end)
        return
      end
      if W.onOther and W.onOther(l) then return end
      try(core.receive, core, l)
    end
  end) end
  D.phase(3) -- dispatch, including snapshot handling
  -- A handler can close the transport while attempting a reply. Do not
  -- run a deferred world update after that failure, even on this tick.
  if not Net.connected then core:setConnected(false); return end
  if core.connected then try(W.resumeCargo,now)
  elseif now-since<28 then try(W.observeCargo,now) end
  D.stage(1)
  try(core.build.tick,core.build,now)
  D.stage(2)
  try(W.fab4.tick, W.fab4, now, world, pawn, core.connected, try(avatar))
  try(W.peer4.tick, W.peer4, now, world, pawn, try(avatar), Net.role == "H", core.connected)
  D.stage(3)
  core:tick()
  try(W.recycler7.tick,W.recycler7,now)
  try(W.printer6.tick,W.printer6,now,Net.connected and enemies.epoch or nil,world)
  if core.held and core.movers[core.held] then
    local hr = byAddr[core.movers[core.held]:GetAddress()]
    for _, sk in ipairs(hr and hr.socks or {}) do
      local so = core.socks[sk]
      if so and so.has then core:touch(sk) end
    end
  end
  D.phase(4) -- actors, items, building and machines
  if core.connected and Net.connected then
    try(W.sharkHP.tick,W.sharkHP,os.clock(),mobs.host,enemies.epoch,world,mobs.npcs,W.peer4)
  end
  try(mobs.tick, mobs)
  if core.connected then
    if (not hooks.blueprint or not hooks.spawn) and now>=(hooks.next or 0) and (hooks.attempts or 0)<4 then
      hooks.next,hooks.attempts=now+8,(hooks.attempts or 0)+1
      support()
    end
    -- Claims are timestamped inside receive() above. The frame start can
    -- predate the newest report, making valid same-frame deaths look future.
    try(enemies.tick, enemies, os.clock(), world, pawn, handler, mobs)
  end
  try(W.watch5.tick,W.watch5,enemies,os.clock(),world,core.connected and Net.connected and Net.role=="C",W.peer4.last or W.peer4.timerBeat)
  D.phase(5) -- creatures and swarm
  try(W.extras, now)
  D.stage(12)
  if core.connected then
    try(W.inputs6.tick,W.inputs6,now,world,pawn,W.fab4.actors)
    try(W.chests.tick,W.chests,now)
    if Net.connected then try(W.deckBoxes6.tick,W.deckBoxes6,os.clock()) end
    D.stage(13)
    try(W.profile6.tick,W.profile6,os.clock(),Net.role,W.chests)
    try(W.quests.tick,W.quests,now,W.controller)
    if Net.connected then
      local transfer=not W.profile6.ticket and Net.bridgeOnline and not Net.blocked and Net.worldId or nil
      if transfer then
        try(W.phone7.tick,W.phone7,os.clock(),world,pawn,Net.role,W.chests.session,transfer,W.controller)
      elseif W.phone7.me then
        try(W.phone7.reset,W.phone7)
      end
    end
    if Net.connected and not W.profile6.ticket then try(W.xp7.tick,W.xp7,os.clock(),W.controller,world,W.fab4.sentHands) end
    D.stage(14)
    try(boxes.tick, boxes, now)
    D.stage(15)
    try(boats.tick, boats, os.clock())
    try(power.tick, power, os.clock())
    if power.meter and Net.connected and not W.profile6.ticket then
      pcall(power.meter.tick,power.meter,now,world,moduleClass,boats.boats.BP_Boat_Barge_C,byAddr,power.mods)
    end
    D.stage(16)
  end
  if core.connected and ok(pawn) then
    try(Gear.scan, pawn, now, Net.send)
    try(Gear.montages, pawn, now, Net.send)
  end
  try(Gear.show, avatar(), world, W.aim, W.peer4.last, core.connected and Net.connected, core.transportId)
  if now - lastFrame <= 0.15 and lastFrame > 0 then slowFrames = 0
  else
    slowFrames = slowFrames + 1
    if slowFrames == 25 then log("frame timer not available: using the normal one") end
    W.frame()
    lastFrame = 0
  end
  D.stage(17)
  moveHeld(os.clock())
  sweepCables(now)
  if core.connected and Net.connected then
    try(growHeld, now)
    try(settle, now)
  end
  Net.flush()
end

return W

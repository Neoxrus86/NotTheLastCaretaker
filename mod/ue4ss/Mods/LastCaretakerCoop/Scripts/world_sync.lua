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
local function try(f, ...)
  local good, a, b = pcall(f, ...)
  if good then return a, b end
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

local function pidOf(a, item)
  local comp
  if item then comp = a.VoyagePersistentActor else comp = a.PersistentComponent end
  if item == "egg" then comp = a.Persistent end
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
  local function each(s)
    if type(s) == "userdata" and s:type() == "RemoteUnrealParam" then s = s:get() end

    local real = ok(s) and (not s.bIsVirtual or s:GetClass():GetFName():ToString():find("SocketView", 1, true) ~= nil)
    if real then
      local sk = key .. "/" .. s:GetFName():ToString()
      local sa = s:GetAddress()
      sockKey[sa] = sk
      reg.socks = reg.socks or {}
      reg.socks[#reg.socks + 1] = { sk, sa }
      core:sockAdd(sk, s)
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
      boxes:add(key, { a = a, inv = inv })
    end
  end
  byAddr[a:GetAddress()] = reg
  if machineLog < 20 then
    machineLog = machineLog + 1
    log("machine inventories shared: " .. n .. " x" .. #list)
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
    local pid = pidOf(a, true)
    if not pid then return false end
    if not scanned2 then core:note(pid) end
    reg.pid = pid
    byAddr[addr] = reg
    local l = a:K2_GetActorLocation()
    core:itemBegin(pid, a, isNew and dist(l.X, l.Y, l.Z) < NEW_RADIUS)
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
    if scanned2 and core.build and dist(l.X,l.Y,l.Z)<NEW_RADIUS then
      -- Queue processing will retry this actor for at most two seconds.
      if not id or not ok(root) then return false end
      if not core.seen[id] and try(core.build.b.eligible,a,root,
          root:IsA(StaticFindObject("/Script/Engine.PrimitiveComponent")) and root:IsSimulatingPhysics(none())) then
        local key="new"..core.tag..id..":"..a:GetClass():GetFName():ToString()
        if core.movers[key] or core.modTomb[key] then return true end
        if not core.build:begin(key,a) then return true end
        modKey[addr]=key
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
      power:add(key, m)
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

local pa = { send = ba.send }
local POWER_TYPES, capacity = { 0, 1, 2, 3, 4, 10, 11, 12, 16, 17 }, {}
local powerLog = 0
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
function pa.set(m, t, diff)
  try(function()
    if not ok(m) then return end
    if diff > 0 then m:ForceAddResource(t, diff) else m:RemoveResource(t, -diff, 2) end
    if powerLog < 25 then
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

local unknownSock = {}

function api.peer(s)
  return (try(function()
    if not ok(s) then return nil end
    local o = s:GetConnectedSocket()
    if not ok(o) then return "-" end
    local k = sockKey[o:GetAddress()]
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
    if not ok(s) then return nil end
    return s:IsSocketConnectedOrHasCable() and true or false
  end))
end
local cableClass
local function isCable(a)
  cableClass = cableClass or StaticFindObject("/Script/Voyage.ModulesConnectCable")
  return ok(a) and ok(cableClass) and a:IsA(cableClass)
end

local function heldCable(p)
  local comp = p:GetGrabbedObject()
  if not ok(comp) then return end
  local a = comp:GetOwner()
  if not isCable(a) then return end
  local sa, sb = a.SphereA, a.SphereB
  if ok(sa) and sa:GetAddress() == comp:GetAddress() then return a, sa, sb end
  return a, sb, sa
end
local function socketOf(sphere)
  local c = sphere
  for _ = 1, 6 do
    if not ok(c) then return end
    local k = sockKey[c:GetAddress()]
    if k then return k, c end
    c = c:GetAttachParent()
  end
end
function api.hand()
  return try(function()
    if not ok(pawn) then return end
    local a, _, other = heldCable(pawn)
    if not a then return end
    local k = socketOf(other)
    if not k then return end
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
local inHand

local thaw local known = {}
local function remember(s, c) if ok(s) and c then known[s:GetAddress()] = c end end
local function touches(c, me)
  for _, sp in ipairs({ c.SphereA, c.SphereB }) do
    local _, at = socketOf(sp)
    if at and at:GetAddress() == me then return true end
  end
  return false
end
local function cableLib() return StaticFindObject("/Script/Voyage.Default__VoyageMiscBlueprintFunctionLibrary") end
local function cableOf(s)
  if not ok(s) then return end
  local good, nc = pcall(function() return cableLib():GetCableFromSocket(s) end)
  if good and type(nc) == "userdata" and nc:IsValid() and not dying(nc) then return nc end
  local me = s:GetAddress()
  if inHand and ok(inHand.c) and inHand.s:GetAddress() == me then return inHand.c end
  for addr, c in pairs(allCables) do
    if not ok(c) or dying(c) then allCables[addr] = nil
    elseif touches(c, me) then return c end
  end
  local c = known[me]
  if c and ok(c) and not dying(c) and (ok(s:GetConnectedSocket()) or s:IsSocketConnectedOrHasCable()) then return c end
  known[me] = nil
end

local function cableAt(s)
  local c = cableOf(s)
  if not c then return end
  local me = s:GetAddress()
  local function plugged(sp)
    local at = sp:GetAttachParent()
    return ok(at) and at:GetAddress() == me
  end
  if plugged(c.SphereA) then return c, c.SphereB end
  if plugged(c.SphereB) then return c, c.SphereA end

  local l = s:K2_GetComponentLocation()
  local function d2(sp)
    local q = sp:K2_GetComponentLocation()
    return (q.X - l.X) ^ 2 + (q.Y - l.Y) ^ 2 + (q.Z - l.Z) ^ 2
  end
  if d2(c.SphereA) > d2(c.SphereB) then return c, c.SphereA end
  return c, c.SphereB
end

local function quiet(cc) if cc.bEnableCableToCableCollision then cc.bEnableCableToCableCollision = false end end
local function resize(c, n, side)
  if n <= 0 then return end
  quiet(c.Cable)
  local k = #c.Cable.Particles
  if k < 2 then return end
  if c.Cable.NumSegments ~= k - 1 then c.Cable.NumSegments = k - 1 end
  c:AddSegments(side, n)
end
local function pin(c, sp, on)
  local first = c.SphereA:GetAddress() == sp:GetAddress()
  local cc = c.Cable
  if first then cc.bAttachStart = on else cc.bAttachEnd = on end
  if first then c.bDisconnectedA = not on else c.bDisconnectedB = not on end
  cc:WakeUp()
end
local function letGo(physics)
  local h = inHand
  inHand = nil
  if not h or not ok(h.sp) or not ok(h.c) or dying(h.c) then return end
  if h.grab then
    if ok(h.a) and ok(h.a.PhysicsGrabber) and ok(h.a:GetGrabbedObject()) then h.a.PhysicsGrabber:ReleaseObject(false) end
    return
  end
  if h.snap ~= nil then h.c.bCanSnapFromStretching = h.snap and true or false end
  h.sp:K2_DetachFromComponent(1, 1, 1, true)
  pin(h.c, h.sp, false)
  if physics then h.sp:SetSimulatePhysics(true) end
end
local function freeHands() return ok(pawn) and not ok(pawn:GetGrabbedObject()) and ok(pawn.PhysicsGrabber) end

local function borrow(item, f)
  local inv = pawn.WeightInventory
  local before = ok(inv) and ok(item) and inv:GetNumItems(item) or nil
  if before and before < 10 then inv:AddItem(item, { ItemCount = 10 }, true, false) end
  local good, e = pcall(f)
  if before then
    local now = inv:GetNumItems(item)
    if now > before then inv:RemoveItem(item, now - before, -1, true)
    elseif now < before then inv:AddItem(item, { ItemCount = before - now }, true, true) end
  end
  if not good then log("cable error: " .. tostring(e)) end
end
local HANDS = { "hand_r", "r_hand", "Hand_R", "RightHand", "ik_hand_r" }
local function toAvatar(a, c, sp, s)
  letGo(false)
  local mesh, bone = a.Mesh, nil
  if ok(mesh) then
    for _, n in ipairs(HANDS) do
      if mesh:DoesSocketExist(FName(n)) then bone = n; break end
    end
  end
  local to = ok(mesh) and bone and mesh or a:K2_GetRootComponent()

  quiet(c.Cable)
  sp:SetSimulatePhysics(false)
  local r = sp:K2_AttachToComponent(to, bone and FName(bone) or none(), 2, 2, 1, false)
  pin(c, sp, true)
  remember(s, c)
  local snap = c.bCanSnapFromStretching
  inHand = { c = c, sp = sp, s = s, a = a, to = to, bone = bone, t = os.clock(), snap = snap }
  c.bCanSnapFromStretching = false
  log("avatar: holding cable = " .. tostring(r) .. ", bone " .. tostring(bone))
  return true
end

function api.hold(s, itemPath, peerSock)
  W.lastItem = itemPath or W.lastItem
  return (try(function()
    local a = avatar()
    if not a or not ok(s) then return false end
    if inHand and ok(inHand.c) and inHand.s:GetAddress() == s:GetAddress() then return true end
    if ok(peerSock) then
      log("detaching the cable end for the avatar")
      peerSock:BreakConnection(nil)
    end
    local c, sp = cableAt(s)
    if c then
      thaw(c:GetAddress())
      return toAvatar(a, c, sp, s)
    end
    if s:IsSocketConnectedOrHasCable() then
      log("the socket has a cable but it was not found in the world")
      return false
    end
    local item = itemPath and asset(itemPath)
    if not item or not freeHands() then return false end
    borrow(item, function()
      log("creating the cable")
      plug(s, pawn)
      local hc, hs = heldCable(pawn)
      if hc then allCables[hc:GetAddress()] = hc end
      if not hc then log("cable not created"); return end
      pawn.PhysicsGrabber:ReleaseObject(false)
      if ok(hc) and not dying(hc) then
        toAvatar(a, hc, hs, s)
      end
    end)
    return inHand ~= nil
  end)) or false
end
function api.drop()
  try(function()
    if inHand then
      log("avatar: drops the cable")
      letGo(true)
    end
  end)
end
function api.removeCable(s)
  try(function()
    if not ok(s) then return end
    if inHand and inHand.s:GetAddress() == s:GetAddress() then letGo(false) end
    log("cable removed: " .. tostring(sockKey[s:GetAddress()]))
    s:ReleaseSocketCable(avatar())
  end)
end

local nextGrow, lastShape = 0, 0
local function growHeld(now)
  if not inHand or now < nextGrow then return end
  nextGrow = now + 0.1
  local h = inHand
  if not ok(h.c) or dying(h.c) or not ok(h.s) or not ok(h.a) or dying(h.a) then
    inHand = nil
    return
  end
  local e, p = h.sp:K2_GetComponentLocation(), h.a:K2_GetActorLocation()
  local away = math.sqrt((e.X - p.X) ^ 2 + (e.Y - p.Y) ^ 2 + (e.Z - p.Z) ^ 2)
  if not h.grab then
    local at = h.sp:GetAttachParent()
    if not ok(at) or at:GetAddress() ~= h.to:GetAddress() then
      h.lost = (h.lost or 0) + 1
      h.sp:K2_AttachToComponent(h.to, h.bone and FName(h.bone) or none(), 2, 2, 1, false)
    end
    pin(h.c, h.sp, true)
  end
  if now - h.t > 0.8 and not h.checked then
    h.checked = true
    log(string.format("held cable: distance from avatar %.0f, reattached %d, method %s", away, h.lost or 0, h.grab and "grab" or "attach"))
    if away > 350 and not h.grab and ok(h.a.PhysicsGrabber) then
      letGo(true)
      h.a.PhysicsGrabber:GrabSelected(h.sp, h.sp:K2_GetComponentLocation(), none())
      local g = h.a:GetGrabbedObject()
      log("second method, grabbed = " .. tostring(ok(g)))
      inHand = { c = h.c, sp = h.sp, s = h.s, a = h.a, to = h.to, bone = h.bone, t = now, grab = true }
      return
    end
  end
  if now - lastShape < 1 or ok(h.s:GetConnectedSocket()) or h.c.Cable.bDisableSimulation then return end
  local a = h.s:K2_GetComponentLocation()
  local d = math.sqrt((a.X - e.X) ^ 2 + (a.Y - e.Y) ^ 2 + (a.Z - e.Z) ^ 2)
  local len = h.c:GetCableLength()
  if len and d * 1.15 > len and (h.grown or 0) < 400 then
    h.grown = (h.grown or 0) + 1
    quiet(h.c.Cable)
    h.c:AddSegments(h.sp:GetAddress() == h.c.SphereA:GetAddress() and 0 or 1, 1)
  end
end

local still = {}
local function redraw(cc)
  if cc:IsVisible() then
    cc:SetVisibility(false, false)
    cc:SetVisibility(true, false)
  end
end
thaw = function(addr)
  local e = still[addr]
  still[addr] = nil
  if e and e.frozen and ok(e.c) and not dying(e.c) then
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
  local A, B = c.SphereA, c.SphereB
  local as, ao, bs, bo = near(A, s), near(A, o), near(B, s), near(B, o)
  if (as and bo) or (ao and bs) then return false end
  local good, bad, to
  if as or ao then good, bad, to = A, B, as and o or s
  elseif bs or bo then good, bad, to = B, A, bs and o or s
  else return false end
  bad:SetSimulatePhysics(false)
  if ok(bad:GetAttachParent()) then bad:K2_DetachFromComponent(1, 1, 1, false) end
  bad:K2_AttachToComponent(to, none(), 2, 2, 1, false)
  pin(c, bad, true)
  local p = bad:K2_GetComponentLocation()
  log(string.format("cable end put back on its socket: %.0f %.0f %.0f, done %s", p.X, p.Y, p.Z, tostring(near(bad, to))))
  return true
end
W.fixEnds = fixEnds
local function settle(now)
  if now < nextStill then return end
  nextStill = now + 0.1
  local mine = ok(pawn) and heldCable(pawn) or nil
  for addr, e in pairs(still) do
    try(function()
      if not ok(e.c) or dying(e.c) then still[addr] = nil; return end
      local linked = ok(e.s) and ok(e.s:GetConnectedSocket())
      local count = #e.c.Cable.Particles
      if not e.frozen and count ~= e.count then
        e.count = count
        return
      end
      if linked and (e.fixes or 0) < 6 and not (mine and mine:GetAddress() == addr) and not (inHand and ok(inHand.c) and inHand.c:GetAddress() == addr) then
        if fixEnds(e.c, e.s, e.s:GetConnectedSocket()) then
          e.fixes = (e.fixes or 0) + 1
          if e.frozen then
            e.at = ends(e.c)
            redraw(e.c.Cable)
          end
        end
      end
      local held = (mine and mine:GetAddress() == addr) or (inHand and ok(inHand.c) and inHand.c:GetAddress() == addr)
      if e.frozen then
        local p, moved = ends(e.c), false
        for i = 1, 6 do if math.abs(p[i] - e.at[i]) > 8 then moved = true end end
        if not linked or held or moved then thaw(addr) end
      elseif linked and not held and e.shaped and #e.c.Cable.Particles == e.count then

        local a, b = e.c.SphereA:GetAttachParent(), e.c.SphereB:GetAttachParent()
        if (ok(a) and W.boatOf(a)) or (ok(b) and W.boatOf(b)) then still[addr] = nil; return end
        e.frozen, e.at = true, ends(e.c)
        local cc = e.c.Cable
        cc.bDisableSimulation = true
        redraw(cc)
        if stillLog < 12 then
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
function api.shape(s)
  return (try(function()
    local c = cableOf(s)
    if not c then return end
    local ps = c.Cable.Particles
    local n = #ps
    if n < 2 or n > 400 then return end
    local out = {}
    for i = 1, n do
      local p = ps[i].position
      out[i] = string.format("%.1f,%.1f,%.1f", p.X, p.Y, p.Z)
    end
    return table.concat(out, ";") .. "\t" .. string.format("%.1f", c.Cable.CableLength)
  end))
end
function api.setShape(s, pts, len)
  try(function()
    local c = cableOf(s)
    if not c then return end
    lastShape = os.clock()
    local cc = c.Cable
    local a = c.SphereA:K2_GetComponentLocation()
    local function d2(p) return (p[1] - a.X) ^ 2 + (p[2] - a.Y) ^ 2 + (p[3] - a.Z) ^ 2 end
    local rev = d2(pts[#pts]) < d2(pts[1])
    quiet(cc)
    local ps = cc.Particles
    local n = #ps

    local fz = still[c:GetAddress()]
    if n >= 2 and n < #pts and not (fz and fz.frozen) and not cc.bDisableSimulation and not ok(s:GetConnectedSocket()) then
      local want = math.max(#pts, (c.MinSegments or 1) + 1, 2)
      local diff = math.min(20, want - n)
      if diff > 0 then
        resize(c, diff, c.bDisconnectedA and 0 or 1)
        ps = cc.Particles
        n = #ps
      end
    end
    if n < 2 then return end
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

    redraw(cc)
    local ca = c:GetAddress()
    local e = still[ca]
    if e then
      e.t, e.shaped = os.clock(), true
      if e.frozen then e.at = ends(c) end
    else
      still[ca] = { c = c, s = s, t = os.clock(), shaped = true }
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
  if ok(c.a) and not dying(c.a) then c.a:K2_DestroyActor() end
end
local function drawCable(s, o)
  local cls = StaticFindObject("/Script/CableComponent.CableActor")
  if not ok(cls) then return end
  local l, e = s:K2_GetComponentLocation(), o:K2_GetComponentLocation()
  local d = math.sqrt((l.X - e.X) ^ 2 + (l.Y - e.Y) ^ 2 + (l.Z - e.Z) ^ 2)
  if d > 5000 then return end
  local c = world:SpawnActor(cls, { X = l.X, Y = l.Y, Z = l.Z }, Rot.make(0, 0, 0))
  if not ok(c) then return end
  local cc = c.CableComponent
  cc.CableLength = d * 1.1
  cc.CableWidth = 4.0
  cc.EndLocation = { X = 0, Y = 0, Z = 0 }
  cc:SetAttachEndToComponent(o, none())
  cables[s:GetAddress()] = { a = c, s = s }
end

local nextSweep = 0
local function sweepCables(now)
  if now < nextSweep then return end
  nextSweep = now + 0.25
  for addr, c in pairs(cables) do
    local alive = ok(c.s) and api.peer(c.s)
    if not ok(c.a) then cables[addr] = nil
    elseif alive == false or alive == "-" then try(dropCable, addr) end
  end
end

local function matchCount(c)
  local n = #c.Cable.Particles
  if n >= 2 and c.Cable.NumSegments ~= n - 1 then c.Cable.NumSegments = n - 1 end
  return n
end
local function fit(c, s, o)
  local a, b = s:K2_GetComponentLocation(), o:K2_GetComponentLocation()
  local n = math.floor(math.sqrt((a.X - b.X) ^ 2 + (a.Y - b.Y) ^ 2 + (a.Z - b.Z) ^ 2) * 0.05)
  local count = matchCount(c)
  local want = math.max(2, math.min(count, n))
  if count > want then
    local min, allow = c.MinSegments, c.bAllowRemoveSegments
    c.MinSegments, c.bAllowRemoveSegments = 1, true
    c:AddSegments(1, want - count)
    c.MinSegments, c.bAllowRemoveSegments = min, allow
    count = matchCount(c)
  end
  return n < 2 or count <= n + 1
end

local function nativeLink(s, o)
  local lib = cableLib()
  local c = cableOf(s) or cableOf(o)
  if not c and inHand and ok(inHand.c) and not dying(inHand.c) and (inHand.s:GetAddress() == s:GetAddress() or inHand.s:GetAddress() == o:GetAddress()) then c = inHand.c end
  local fresh = not c
  if fresh then
    local item = W.lastItem and asset(W.lastItem)
    local cls = item and item.CableClass
    if type(cls) ~= "userdata" or not cls:IsValid() then return false end
    local l = s:K2_GetComponentLocation()
    c = world:SpawnActor(cls, { X = l.X, Y = l.Y, Z = l.Z }, Rot.make(0, 0, 0))
    if not ok(c) then return false end
    allCables[c:GetAddress()] = c
  end
  local ca = c:GetAddress()
  thaw(ca)
  if inHand and ok(inHand.c) and inHand.c:GetAddress() == ca then letGo(false) end
  quiet(c.Cable)
  c.SphereA:SetSimulatePhysics(false)
  c.SphereB:SetSimulatePhysics(false)
  if not fresh then lib:DisconnectCable(c, false) end
  if not fit(c, s, o) then
    log("cable too long for the game function: " .. #c.Cable.Particles .. " points")
    if fresh then c:K2_DestroyActor() end
    return false
  end
  lib:ConnectCable(c, s, o)
  matchCount(c)
  local to = s:GetConnectedSocket()
  local good = ok(to) and to:GetAddress() == o:GetAddress()
  if good then

    for _, sp in ipairs({ c.SphereA, c.SphereB }) do
      local at = sp:GetAttachParent()
      if ok(at) and (at:GetAddress() == s:GetAddress() or at:GetAddress() == o:GetAddress()) then
        sp:K2_DetachFromComponent(1, 1, 1, false)
        sp:K2_AttachToComponent(at, none(), 2, 2, 1, false)
      end
    end
    remember(s, c)
    remember(o, c)
    still[ca] = { c = c, s = s, t = os.clock() }
    c.Cable:WakeUp()
  end
  log(string.format("connected with the game function: %s, %s cable", tostring(good), fresh and "new" or "existing"))
  return good
end
function api.link(s, o, fallback)
  try(function()
    if not (ok(s) and ok(o)) then return end
    local good, res = pcall(nativeLink, s, o)
    if good and res then return end
    if not good then log("cable error: " .. tostring(res)) end
    if not fallback then
      if not freeHands() then return end
      local c, sp = cableAt(s)
      local to = o
      if not c then
        c, sp = cableAt(o)
        to = s
      end
      local item = c and c.CableItem or (W.lastItem and asset(W.lastItem)) or nil
      borrow(item, function()
        if c then
          thaw(c:GetAddress())
          letGo(true)
          pawn.PhysicsGrabber:GrabSelected(sp, sp:K2_GetComponentLocation(), none())
        elseif item then
          log("creating the cable")
          plug(s, pawn)
          to = o
        end
        local hc = heldCable(pawn)
        if hc then
          plug(to, pawn)
          remember(s, hc)
          remember(o, hc)
          local ca = hc:GetAddress()
          still[ca] = still[ca] or { c = hc, s = s, t = os.clock() }
          if ok(s:GetConnectedSocket()) then pcall(fixEnds, hc, s, o) end
          if ok(pawn:GetGrabbedObject()) then pawn.PhysicsGrabber:ReleaseObject(false) end
        else
          log("cable end not grabbed")
        end
      end)
      log("connected with the real cable = " .. tostring(api.peer(s) == sockKey[o:GetAddress()]))
      return
    end
    if not (s:IsSocketAvailable() and o:IsSocketAvailable()) then return end
    letGo(true)
    log("cable connected (fallback): " .. tostring(sockKey[s:GetAddress()]))
    s:EstablishConnection(o, 1)
    if not cableAt(s) and not cableAt(o) then try(drawCable, s, o) end
  end)
end
function api.unlink(s, hold)
  try(function()
    if not ok(s) then return end
    local uc = cableOf(s)
    if uc then thaw(uc:GetAddress()) end
    log("cable disconnected: " .. tostring(sockKey[s:GetAddress()]))
    s:BreakConnection(nil)
  end)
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
    local rot=a:K2_GetActorRotation()
    local shark
    if key and key:match("^%-?%d+:BP_NPC_Shark_C$") and enemies and core.connected then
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
W.water5=require("wave_clock").new(log)
function W.weatherReset()
  try(W.field5.reset,W.field5)
  try(W.water5.reset,W.water5)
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
local function speedOf(a)
  local v = velOf(a)
  if not v then return 0 end
  local l = a:K2_GetActorLocation()
  for _, b in ipairs(boatVel) do
    if (l.X - b.X) ^ 2 + (l.Y - b.Y) ^ 2 + (l.Z - b.Z) ^ 2 < 3000 * 3000 then
      v = { X = v.X - b.v.X, Y = v.Y - b.v.Y, Z = v.Z - b.v.Z }
      break
    end
  end
  return math.sqrt(v.X * v.X + v.Y * v.Y + v.Z * v.Z)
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
  for _, e in ipairs(nearList) do
    local key, a = e[1], e[2]
    try(function()
      -- The one-second proximity cache may outlive a streamed actor.
      if not rawequal(core.items[key],a) and not rawequal(core.movers[key],a) then return end
      if not ok(a) or dying(a) or core.trail[key] or (rt[key] and now - rt[key] < 2) then return end
      if ok(a:GetAttachParentActor()) or onBoard(a) then return end
      local sp = speedOf(a)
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
    end)
  end
end

function W.extras(now)
  if not core or not ok(pawn) then return end
  try(knocks, now)
  local host = Net.role == "H"

  local stamp=os.clock()
  try(skySync.tick,skySync,stamp,world,Net.role,core.connected and Net.connected,W.send,W.peer4.last,W.water5:lead(stamp))
  try(W.water5.tick,W.water5,os.clock(),world,pawn,Net.role,core.connected and Net.connected,W.send)
  try(W.field5.tick,W.field5,os.clock(),world,pawn,Net.role,core.connected and Net.connected,W.send,skySync,W.peer4.last)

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
        local l, r = f.a:K2_GetActorLocation(), f.a:K2_GetActorRotation()
        if dist(l.X, l.Y, l.Z) < SPAWN_RADIUS then
          local q = f.sent
          if not q or math.abs(q.X - l.X) + math.abs(q.Y - l.Y) + math.abs(q.Z - l.Z) > 4 or now - f.t > 3 then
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
      if not pid or core.items[pid] or core.l2n[pid] then return end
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
      byAddr[addr]={keys={},pid=pid}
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
    if r.held and r.binding=="L" and reg and reg.pid then
      h.lift,h.liftAt=reg.pid,now
    elseif not r.handRelease or not r.binding then
      h.lift,h.liftAt=nil,nil
    end
    require("deck_finish").observe(h,r,now)
    h.to, h.t = r,now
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
    elseif now - h.t > 0.5 or (core.held and reg and (reg.pid == core.held or reg.mover == core.held)) then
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
        if ok(up) then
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

-- Only retry registration for an existing item that was independently
-- recorded by the initial persistent ID scan. Never invent a new network ID
-- or guess that two adjacent pieces of the same material are the same one.
local function retryGrab(a, addr)
  local k = kindOf(a)
  if not k.item then return end
  local pid = pidOf(a, true)
  if not pid or not core.seen[pid] or not core:trusted(pid) or core.newQ[pid]
    or core.endQ[pid] or core.tomb[core:net(pid)] or core.remoteQ[core:net(pid)] then return end
  local prev = core.items[pid]
  if ok(prev) and prev:GetAddress() ~= addr then return end
  register(a, false)
  return byAddr[addr]
end
local function skipped(a, reason)
  local now = os.clock()
  if core.connected and now >= (core.grabLogAt or 0) then
    core.grabLogAt = now + 3
    log("cargo: grab " .. reason .. " " .. a:GetClass():GetFName():ToString())
  end
end
function api.grabbed()
  return try(function()
    local c = pawn:GetGrabbedObject()
    if not ok(c) then return end
    local a = c:GetOwner()
    if not ok(a) or dying(a) then return end
    local addr = a:GetAddress()
    local reg = byAddr[addr]
    if not reg and core.connected and os.clock() >= (core.grabRetryAt or 0) then
      core.grabRetryAt = os.clock() + 0.3
      reg = retryGrab(a, addr)
    end
    local pid = reg and (reg.pid or reg.mover)
    if not pid then skipped(a, "unregistered"); return end
    local tracked = reg.pid and core.items[pid] or core.movers[pid]
    if not ok(tracked) or tracked:GetAddress() ~= addr then skipped(a, "conflicting ID"); return end
    if reg.pid then
      if not core.newQ[pid] and not core.l2n[pid] and not core:trusted(pid) then skipped(a, "unmapped ID") end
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


function W.reset() modKey = {}; known, still, unknownSock, capacity = {}, {}, {}, {}; inHand, cableClass, shapeLog = nil, nil, 0 end
local function reset()
  for _,h in pairs(held) do if ok(h.a) then try(harden,h) end end
  try(W.fab4.reset, W.fab4)
  try(W.peer4.reset, W.peer4)
  try(W.shark6.reset,W.shark6)
  W.sharkHP:reset()
  W.printer6,W.inputs6=nil,nil
  try(W.helm6.release,W.helm6)
  try(W.watch5.reset,W.watch5)
  if core then log("world session closed") end
  core, since, byAddr, class, queue, scanned, scanned2, subsystem = nil, nil, {}, {}, {}, false, false, nil
  sockKey, held, cables, allCables, moduleClass, sockClass = {}, {}, {}, {}, nil, nil
  W.reset()
  enemies,W.quests,W.chests,W.profile6,W.origin6 = nil,nil,nil,nil,nil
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
        elseif slot or enemies:trackingInitial(os.clock()) then enemies:spawnEvent(slot) end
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
        if not ok(maker) or maker:GetClass():GetFName():ToString()~="BP_Location_Fabricator_C" then return end
        core.build.b.result(param:get())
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
    local reg = byAddr[addr]
    if not reg then
      if reason:get() == 0 then try(W.broken, ctx:get()) end
      return
    end
    byAddr[addr] = nil
    if reg.loose then mobs:looseEnd(ctx:get(), addr) end
    local why = reason:get()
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
    end
    modKey[addr] = nil
    for _, s in ipairs(reg.socks or {}) do
      core:sockRemove(s[1])
      sockKey[s[2]] = nil
    end
    held[addr] = nil
    allCables[addr] = nil
    if reg.pid then core:itemEnd(reg.pid, why, try(label, ctx:get())) end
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
          end
          return
        end
        if paired and core and core.connected and Net.connected and Net.role=="C" and W.inputs6 then
          try(W.inputs6.prime,W.inputs6,ctx:get(),pawn,world,os.clock())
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
    reset()
    pawn = nil
    if W.onReset then W.onReset() end
  end)
  log("ready")
end

local lastFrame, slowFrames = 0, 0
function W.frame()
  lastFrame = os.clock()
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
  if not Net.connected or Net.role~="C" or W.profile6.ticket or not ok(world) or not ok(pawn) then return end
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
  Net.update(now)
  pawn = p
  since = since or now
  world = w
  if not W.profile6 then
    W.profile6=require("guest_profile").new({bag=xa.bag,replace=xa.replace,send=W.send,log=log})
  end
  try(W.profile6.early,W.profile6,now,Net.role,Net.connected)
  if now - since < WARMUP then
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
    boxes = Boxes.new(xa)
    boats = Boats.new(ba)
    power = Power.new(pa)
    Net.discard()
  end
  core.tag = Net.role
  mobs.host = Net.role == "H"
  boats.host = Net.role == "H"
  boxes.host = boats.host
  power.host = boats.host
  if not scanned then scan() end

  local batch, keep = queue, {}
  queue = {}
  for i, e in ipairs(batch) do
    if i > 150 then
      keep[#keep + 1] = e
    else
      try(function()
        local a = e[1]
        if not ok(a) or byAddr[a:GetAddress()] then return end
        if not register(a, not a:HasAnyFlags(RF_WAS_LOADED)) and now - e[2] < 2 then keep[#keep + 1] = e end
      end)
    end
  end
  for _, e in ipairs(queue) do keep[#keep + 1] = e end
  queue = keep

  -- A peer may already have sent Q while this world was loading.
  Net.syncStart(core, now, function()
    try(W.fab4.reset, W.fab4)
    try(W.peer4.reset, W.peer4)
    try(W.shark6.reset,W.shark6)
    W.sharkHP:reset()
    try(W.helm6.release,W.helm6)
    try(boats.reset,boats)
    try(W.watch5.reset,W.watch5)
    W.weatherReset()
    for _,h in pairs(held) do if ok(h.a) then try(harden,h) end end
    held={}
    core.build:reset()
    enemies:reset(mobs.host)
    W.chests:reset(mobs.host)
    W.deckBoxes6:reset()
    W.profile6:link()
    W.quests:reset()
    if W.onPeerGone then try(W.onPeerGone) end
  end)
  if Net.connected then Net.receive(function(l)
    if #l>65536 then return end
    local t = l:sub(1, 2)
    local k = t:sub(1, 1)
    if l:sub(1,3)=="p6\t" then try(W.profile6.receive,W.profile6,l,Net.role,os.clock())
    elseif l:sub(1,3)=="d6\t" then try(W.deckBoxes6.receive,W.deckBoxes6,l,os.clock())
    elseif l:sub(1,3)=="v6\t" then try(W.sharkHP.receive,W.sharkHP,l,os.clock())
    elseif l:sub(1,3)=="f6\t" then try(W.printer6.receive,W.printer6,l,now)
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
  try(core.build.tick,core.build,now)
  try(W.fab4.tick, W.fab4, now, world, pawn, core.connected, try(avatar))
  try(W.peer4.tick, W.peer4, now, world, pawn, try(avatar), Net.role == "H", core.connected)
  core:tick()
  try(W.printer6.tick,W.printer6,now,Net.connected and enemies.epoch or nil,world)
  if core.held and core.movers[core.held] then
    local hr = byAddr[core.movers[core.held]:GetAddress()]
    for _, sk in ipairs(hr and hr.socks or {}) do
      local so = core.socks[sk]
      if so and so.has then core:touch(sk) end
    end
  end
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
  elseif enemies.history then
    try(enemies.history.offline,enemies.history,enemies,os.clock(),world,pawn,handler)
  end
  try(W.watch5.tick,W.watch5,enemies,os.clock(),world,core.connected and Net.connected and Net.role=="C",W.peer4.last or W.peer4.timerBeat)
  try(W.extras, now)
  if not core.connected and next(helms) then
    for _, e in pairs(helms) do
      if e.off then
        try(function()
          e.off = nil
          if ok(e.a) and not dying(e.a) then e.a:SetActorEnableCollision(true) end
        end)
      end
    end
  end
  if core.connected then
    try(W.inputs6.tick,W.inputs6,now,world,pawn,W.fab4.actors)
    try(W.chests.tick,W.chests,now)
    if Net.connected then try(W.deckBoxes6.tick,W.deckBoxes6,os.clock()) end
    try(W.profile6.tick,W.profile6,os.clock(),Net.role,W.chests)
    try(W.quests.tick,W.quests,now,W.controller)
    try(boxes.tick, boxes, now)
    try(boats.tick, boats, os.clock())
    try(power.tick, power, now)
  end
  if core.connected and ok(pawn) then
    try(Gear.scan, pawn, now, Net.send)
    try(Gear.montages, pawn, now, Net.send)
  end
  try(Gear.show, avatar(), world, W.aim)
  if now - lastFrame <= 0.15 and lastFrame > 0 then slowFrames = 0
  else
    slowFrames = slowFrames + 1
    if slowFrames == 25 then log("frame timer not available: using the normal one") end
    W.frame()
    lastFrame = 0
  end
  moveHeld(os.clock())
  sweepCables(now)
  try(growHeld, now)
  try(settle, now)
  Net.flush()
end

return W

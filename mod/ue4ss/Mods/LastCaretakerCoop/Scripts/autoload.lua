-- The Last Caretaker Co-op - unofficial multiplayer mod, MIT license
-- Loads a save straight from the main menu when the launcher asks for it.
-- The launcher writes coop_autoload.txt ("slot=<user>/<user>_<n>" and "time=<unix seconds>") before it starts the game.
local M = {}
local Import = require("save_import")
local Profile = require("guest_profile")
local FILE = "coop_autoload.txt"
local GS = nil
local menuSince, fixUntil = nil, nil
local failed = false

local function log(s) print("[Coop] autoload: " .. s .. "\n") end
local function ok(o) return o ~= nil and o.IsValid ~= nil and o:IsValid() end

local function readRequest()
  local f = io.open(FILE, "r")
  if not f then return nil end
  local s = f:read("*a") or ""
  f:close()
  local slot, t = s:match("slot=([%w_/]+)"), tonumber(s:match("time=(%d+)"))
  return slot or "", t or 0
end

local function activeRole()
  local f = io.open("coop_session.txt", "rb")
  if not f then return end
  local header = f:read(96) or ""
  f:close()
  return header:match("^%d+ ([HC]) 1\r?\n")
end

local function tick()
  if failed then return end -- leave the player in the menu; never load another world on error
  local gi = FindFirstOf("VoyageGameInstance")
  if not ok(gi) then return end
  local state = gi:GetCurrentState():ToString()

  if fixUntil then
    -- the menu leaves the mouse in interface mode: give the controls back to the game
    local pc = FindFirstOf("VoyagePlayerController")
    if state == "Playing" and ok(pc) and ok(pc.Pawn) then
      local wb = StaticFindObject("/Script/UMG.Default__WidgetBlueprintLibrary")
      if ok(wb) then wb:SetInputMode_GameOnly(pc, false) end
      pc.bShowMouseCursor = false
      log("controls back to the game")
      fixUntil = nil
    elseif os.time() > fixUntil then fixUntil = nil end
    return
  end

  local slot, t = readRequest()
  if not slot then menuSince = nil return end
  if state ~= "MainMenu" and state ~= "Welcome" then
    -- the player is already in a world (or the request is old): forget it
    if state == "Playing" then os.remove(FILE) log("request ignored, already playing") end
    menuSince = nil
    return
  end
  if os.time() - t > 600 or slot == "" then os.remove(FILE) log("old request ignored") return end
  menuSince = menuSince or os.time()
  if os.time() - menuSince < 3 then return end -- let the menu finish opening
  os.remove(FILE)
  local role = activeRole()
  if not role then
    failed = true
    log("SAVE IMPORT FAILED; no active session, staying in the main menu")
    return
  end
  GS = GS or StaticFindObject("/Script/Engine.Default__GameplayStatics")
  local imported, why, ticket = Import.complete(slot, GS, nil, Profile.incoming, role)
  if not imported then
    failed = true
    log("SAVE IMPORT FAILED; staying in the main menu: " .. tostring(why))
    return
  end
  if not GS:DoesSaveGameExist(slot, 0) then log("slot not found: " .. slot) return end
  local sg = GS:LoadGameFromSlot(slot, 0)
  if not ok(sg) then log("could not read " .. slot) return end
  local r = gi:TravelToWorldWithSaveGame(gi.WorldMap:ToString(), sg, slot, { InternalId = 0 })
  log("loading " .. slot .. ": " .. tostring(r))
  if r then
    Profile.arm(ticket)
    fixUntil = os.time() + 120
  end
end

LoopInGameThreadWithDelay(1000, function()
  local good, err = pcall(tick)
  if not good then failed = true; log("error; staying in the main menu: " .. tostring(err)) end
  return false
end)

return M

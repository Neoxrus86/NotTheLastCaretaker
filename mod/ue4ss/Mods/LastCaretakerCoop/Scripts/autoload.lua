-- The Last Caretaker Co-op - unofficial multiplayer mod, MIT license
-- Loads a save straight from the main menu when the launcher asks for it.
-- The launcher writes coop_autoload.txt ("slot=<user>/<user>_<n>" and "time=<unix seconds>") before it starts the game.
local M = {}
local Import = require("save_import")
local Profile = require("guest_profile")
local Net = require("network")
local FILE = "coop_autoload.txt"
local GS = nil
local menuSince, fixUntil = nil, nil
local failed = false
local waiting

local function log(s) print("[Coop] autoload: " .. s .. "\n") end
local function ok(o) return o ~= nil and o.IsValid ~= nil and o:IsValid() end

local function readRequest()
  local f = io.open(FILE, "r")
  if not f then return nil end
  local s = f:read(256) or ""
  f:close()
  local slot, t = s:match("^slot=([%w_/]+)\r?\ntime=(%d+)\r?\n$")
  return slot or "", tonumber(t) or 0
end

local function loadHost(slot,expected)
  -- The game's own Saved directory also respects -UserDir. Check the
  -- transfer on both sides of the native read, including a cloud restore.
  local lib=StaticFindObject("/Script/Engine.Default__KismetSystemLibrary")
  if not ok(lib) then return end
  local root=lib:GetProjectSavedDirectory():ToString():gsub("\\","/"):gsub("/+$","")
  if not root:match("^%a:/") or root:find("..",1,true) then return end
  local path=root.."/SaveGames/"..slot..".sav"
  local function matches()
    local t=Profile.incoming(path,slot,expected.digit=="A")
    return t and t.slot==slot and t.save==expected.image
  end
  if not matches() then return end
  local sg=GS:LoadGameFromSlot(slot,0)
  if not ok(sg) then return end
  local actual=sg:GetFullSaveGamePath(slot):ToString():gsub("\\","/")
  if actual==path and matches() then return sg end
end

local function ready(gi)
  if not ok(gi) or not ok(GS) then return false end
  local state=gi:GetCurrentState():ToString()
  if state~="MainMenu" and state~="Welcome" then return false end
  local map=gi.WorldMap:ToString()
  if not map or map=="" or map=="None" then return false end
  local saves=FindFirstOf("VoyageGameStateSubsystem")
  return not ok(saves) or not saves:HasPendingSaveGame()
end

local function stopWaiting(why)
  failed=true
  Net.stop(why,"BAD_SAVE")
end

local function tick()
  if failed then return end -- leave the player in the menu; never load another world on error
  if waiting then
    local slot,t=readRequest()
    if slot~=waiting.slot or t~=waiting.t then return stopWaiting("guest request changed before import") end
    if os.time()-t>600 or t>os.time() then return stopWaiting("host did not become ready in time") end
  end
  local gi = FindFirstOf("VoyageGameInstance")
  if not ok(gi) then menuSince=nil;Net.waitForMenu();return end
  local state = gi:GetCurrentState():ToString()
  if Net.worldId and (state=="MainMenu" or state=="Welcome") then Net.leave() end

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
    if waiting then return stopWaiting("guest left the menu before host confirmation") end
    -- the player is already in a world (or the request is old): forget it
    if state == "Playing" then os.remove(FILE) log("request ignored, already playing") end
    menuSince = nil
    return
  end
  if os.time() - t > 600 or t > os.time() or slot == "" then
    os.remove(FILE)
    Net.stop("invalid or expired autoload request","BAD_SAVE")
    return
  end
  if not Net.preflight() then Net.pauseGuest();return end
  if not ok(GS) then GS=StaticFindObject("/Script/Engine.Default__GameplayStatics") end
  if not ready(gi) then
    menuSince=nil
    Net.waitForMenu()
    return
  end
  menuSince = menuSince or os.time()
  if os.time() - menuSince < 3 then return end
  local expected = waiting and waiting.expected or Net.prepare(slot)
  if not expected then failed=true; return end
  if expected.role=="C" then
    waiting=waiting or {slot=slot,t=t,expected=expected,gi=gi:GetAddress()}
    if gi:GetAddress()~=waiting.gi then return stopWaiting("local game instance changed in menu") end
    if not Net.waitForHost(expected) then
      if Net.blocked then failed=true end
      return
    end
    expected.beforeCommit=function(publish)
      local current=FindFirstOf("VoyageGameInstance")
      local s,stamp=readRequest()
      if not ready(current) or current:GetAddress()~=waiting.gi or s~=slot or t~=stamp or
         os.time()-t>600 or t>os.time() or not Net.hostCurrent(expected,true) then return false end
      if not publish then return true end
      if not os.remove(FILE) then return false end
      expected.admitted=true
      return true
    end
  elseif not os.remove(FILE) then
    return stopWaiting("could not claim autoload request")
  end
  local imported, why, ticket, published = Import.complete(slot, GS, nil, Profile.incoming, expected.role, expected)
  waiting,expected.beforeCommit=nil,nil
  if not imported then
    failed = true
    Net.stop("save import failed","BAD_SAVE")
    log("SAVE IMPORT FAILED; staying in the main menu: " .. tostring(why))
    return
  end
  if not GS:DoesSaveGameExist(slot, 0) then return Net.stop("missing selected slot","BAD_SAVE") end
  -- Travel with the verified native read-back. Do not reopen a guest slot
  -- that another writer could already have replaced.
  local sg = published
  if expected.role=="H" then sg=loadHost(slot,expected) end
  if not ok(sg) then
    return Net.stop("selected save changed or unreadable","BAD_SAVE")
  end
  if expected.role=="C" and not (expected.admitted and ready(gi) and Net.hostCurrent(expected)) then
    return stopWaiting("guest import finished but host confirmation lost before travel")
  end
  local r = gi:TravelToWorldWithSaveGame(gi.WorldMap:ToString(), sg, slot, { InternalId = 0 })
  log("loading " .. slot .. ": " .. tostring(r))
  -- Start the profile's short restore window at the verified world, even
  -- if loading this map takes several minutes.
  if r and Net.arm(function() Profile.arm(ticket) end) then
    fixUntil = os.time() + 120
  else
    Net.stop("travel to selected save failed","BAD_SAVE")
  end
end

LoopInGameThreadWithDelay(1000, function()
  local good, err = pcall(tick)
  if not good then
    failed = true
    Net.stop("autoload error","BAD_SAVE")
    log("error; staying in the main menu: " .. tostring(err))
  end
  return false
end)

return M

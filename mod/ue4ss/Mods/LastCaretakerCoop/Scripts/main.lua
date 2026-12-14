-- The Last Caretaker Co-op - unofficial multiplayer mod, MIT license
local UEHelpers = require("UEHelpers")

local W = require("world_sync")
local Rot = require("rot")
local Avatar = require("avatar")
require("autoload")
local DummyActor = nil
local peerPose,peerAt = nil,0
local function onPeer(kind, data)
    if kind=="P" and type(data)=="string" and #data<=500 then
        local n=0
        for field in (data..","):gmatch("([^,]*),") do
            n=n+1
            if n==9 then
                if not field:match("^[%w_]+$") then return end
            else
                local v=tonumber(field)
                if not v or not (math.abs(v)<1e8) then return end
            end
        end
        if n==8 or n==13 then peerPose,peerAt=data,os.clock() end
    end
end
local lastChar, lastPoseSent = nil, 0
W.avatar = function() if DummyActor and DummyActor:IsValid() then return DummyActor end end

local lastSentX, lastSentY, lastSentZ, lastSentYaw, lastSentPitch = 0, 0, 0, 0, 0
local lastSentJumping, lastSentCrouched = false, false
local targetX, targetY, targetZ, targetYaw, targetPitch = 0, 0, 0, 0, 0
local targetJumping, targetCrouched, targetSpeed = false, false, 0.0
local curX, curY, curZ, curYaw, curPitch = 0, 0, 0, 0, 0
local hasReceivedInitial = false
local lastSpawnAttempt = 0
local frame = nil

local function NormalizePitch(rawPitch)
    local p = rawPitch or 0.0
    if p > 180.0 then p = p - 360.0 end
    if p > 75.0 then p = 75.0 end
    if p < -75.0 then p = -75.0 end
    return p
end

local cachedPC, nextLook = nil, 0

local function GetSafePlayerController()
    local now = os.clock()
    if cachedPC and cachedPC:IsValid() and now < nextLook then return cachedPC end
    nextLook = now + 1
    local best, any
    pcall(function()
        for _, c in pairs(FindAllOf("PlayerController") or {}) do
            pcall(function()
                if not c:IsValid() or c:GetFullName():find("Default__", 1, true) or not c:IsLocalPlayerController() then return end
                any = any or c
                local p = c.Pawn
                if not best and p and p:IsValid() and not p:IsActorBeingDestroyed() then best = c end
            end)
        end
    end)
    cachedPC = best or any
    if not cachedPC then pcall(function() cachedPC = FindFirstOf("PlayerController") end) end
    if not (cachedPC and cachedPC:IsValid()) then pcall(function() cachedPC = UEHelpers.GetPlayerController() end) end
    return cachedPC
end

local lastState, stateAt, lastFail = nil, 0, nil
local function State(s)
    if s ~= lastState or os.clock() - stateAt > 60 then
        if s ~= lastState or s ~= "active" then print("[Coop] state: " .. s .. "\n") end
        lastState, stateAt = s, os.clock()
    end
end

local function SetupCloneActor(clone, myPawn, initialLoc, initialRot)
    if not clone or not clone:IsValid() then return end
    pcall(function()
        clone.AutoPossessPlayer = 0
        clone.AutoPossessAI = 0
        clone.AIControllerClass = nil
        clone.bUseControllerRotationYaw = false
        clone.bUseControllerRotationPitch = false
        clone.bUseControllerRotationRoll = false
        clone:SetActorEnableCollision(false)
        Avatar.prepare(clone)

        local halfHeight = 90.0
        local cap = clone.CapsuleComponent
        if cap and cap:IsValid() then
            cap:SetCollisionEnabled(0)
            cap:SetGenerateOverlapEvents(false)
            pcall(function() halfHeight = cap:GetScaledCapsuleHalfHeight() end)
        end
        if not halfHeight or halfHeight <= 0 then halfHeight = 90.0 end

        local mesh = clone.Mesh
        if mesh and mesh:IsValid() then

            mesh:K2_SetRelativeLocationAndRotation({ X = 0.0, Y = 0.0, Z = -halfHeight }, Rot.make(0.0, -90.0, 0.0), false, {}, false)
        end

        local mov = clone.CharacterMovement
        if mov and mov:IsValid() then
            mov.bRunPhysicsWithNoController = true
            mov.bOrientRotationToMovement = false
            mov.bUseControllerDesiredRotation = false
            mov.MaxWalkSpeedCrouched = 300.0
            mov.NavAgentProps.bCanCrouch = true
        end
    end)
end

local function ApplyActorState(actor, myPawn, x, y, z, yaw, normPitch, velX, velY, velZ, isJumping, isCrouching, speed)
    if not actor or not actor:IsValid() then return end

    if myPawn and actor == myPawn then return end

    local rot = Rot.make(0.0, yaw, 0.0)
    pcall(function()

        actor:K2_TeleportTo({ X = x, Y = y, Z = z }, rot)
        actor:FaceRotation(rot, 0.0)
    end)

    pcall(function()
        local mov = actor.CharacterMovement
        if mov and mov:IsValid() then
            mov.Velocity = { X = velX, Y = velY, Z = velZ }
            mov.Acceleration = { X = velX, Y = velY, Z = velZ }
            if isJumping then
                mov.MovementMode = 3
            else
                mov.MovementMode = 1
            end
            mov.bWantsToCrouch = isCrouching
        end
    end)

    pcall(function()
        if isCrouching then
            actor:Crouch(true)
        else
            actor:UnCrouch(true)
        end
    end)

    pcall(function()
        local mesh = actor.Mesh
        if mesh and mesh:IsValid() then
            local anim = mesh:GetAnimInstance()
            if anim and anim:IsValid() then
                anim.Speed = speed
                anim.GroundSpeed = speed
                anim.Velocity = { X = velX, Y = velY, Z = velZ }
                anim.IsMoving = (speed > 15.0)
                anim.bIsMoving = (speed > 15.0)
                anim.bIsFalling = isJumping
                anim.IsFalling = isJumping
                anim.bIsJumping = isJumping

                anim.bIsCrouched = isCrouching
                anim.IsCrouched = isCrouching
                anim.bIsCrouching = isCrouching
                anim.bCrouch = isCrouching

                anim.AimPitch = normPitch
                anim.Pitch = normPitch
            end
        end
    end)
end

LoopInGameThreadWithDelay(40, function()
    do
        local good, fail = pcall(function()
            local PC = GetSafePlayerController()
            if not PC or not PC:IsValid() then State("no controller") return end
            local myPawn = PC.Pawn
            if not myPawn or not myPawn:IsValid() then State("no character") return end
            local World = PC:GetWorld()
            if not World or not World:IsValid() then return end

            local pawnClass = nil
            pcall(function() pawnClass = myPawn:GetClass() end)
            if not pawnClass or not pawnClass:IsValid() then return end

            local className, vehicle = "", nil
            pcall(function() className = pawnClass:GetFName():ToString() end)
            if not className:find("BP_FirstPersonCharacter") then

                if lastChar and lastChar:IsValid() then
                    vehicle = myPawn
                    myPawn = lastChar
                end
            end
            if not vehicle and not className:find("BP_FirstPersonCharacter") then
                if DummyActor and DummyActor:IsValid() then
                    pcall(function() DummyActor:K2_DestroyActor() end)
                    DummyActor = nil
                end
                State("waiting: " .. className)
                return
            end

            if not vehicle then lastChar = myPawn end
            State("active")
            W.controller = PC
            W.tick(myPawn, World, onPeer, vehicle)

            local loc = myPawn:K2_GetActorLocation()
            local ctrlRot = PC:GetControlRotation()
            local rot = myPawn:K2_GetActorRotation()
            if not loc then return end

            local x = loc.X or 0
            local y = loc.Y or 0
            local z = loc.Z or 0
            local yaw = (ctrlRot and Rot.w(ctrlRot)) or (rot and Rot.w(rot)) or 0
            local rawPitch = (ctrlRot and Rot.p(ctrlRot)) or 0
            local normPitch = NormalizePitch(rawPitch)

            local deck = W.deckOf(myPawn, vehicle, os.clock())
            local deckAt = deck and W.boatPose(deck)
            local dk = ""
            if deckAt then
                local a, b, c, d = W.deck.toDeck(deckAt, x, y, z, yaw)
                dk = string.format(",%s,%.2f,%.2f,%.2f,%.2f", deck, a, b, c, d)
            end

            local myVel = myPawn:GetVelocity()
            if deckAt and myVel then
                local bv = W.boatVelocity(deckAt.a)
                if bv then myVel = { X = myVel.X - bv.X, Y = myVel.Y - bv.Y, Z = myVel.Z } end
            end
            local velX = (myVel and myVel.X) or 0
            local velY = (myVel and myVel.Y) or 0
            local velZ = (myVel and myVel.Z) or 0
            local speed = math.sqrt(velX * velX + velY * velY)

            local myMov = myPawn.CharacterMovement
            local isJumping = (myMov and myMov:IsValid() and myMov:IsFalling()) or false
            local isCrouching = (myPawn.bIsCrouched == true) or (myMov and myMov:IsValid() and (myMov:IsCrouching() or myMov.bWantsToCrouch)) or false

            local dx = math.abs(x - lastSentX)
            local dy = math.abs(y - lastSentY)
            local dz = math.abs(z - lastSentZ)
            local dyaw = math.abs(yaw - lastSentYaw)
            local dpitch = math.abs(normPitch - lastSentPitch)
            local stateChanged = (isJumping ~= lastSentJumping) or (isCrouching ~= lastSentCrouched)

            if dk ~= "" and os.clock() - lastPoseSent > 0.1 or dx > 0.5 or dy > 0.5 or dz > 0.5 or dyaw > 0.3 or dpitch > 0.5 or stateChanged or os.clock() - lastPoseSent > 1 then
                lastPoseSent = os.clock()
                lastSentX, lastSentY, lastSentZ, lastSentYaw, lastSentPitch = x, y, z, yaw, normPitch
                lastSentJumping = isJumping
                lastSentCrouched = isCrouching

                W.send("P	" .. string.format("%.2f,%.2f,%.2f,%.2f,%.2f,%d,%d,%.2f",
                    x, y, z, yaw, normPitch, isJumping and 1 or 0, isCrouching and 1 or 0, speed) .. dk)
            end

            if peerPose and os.clock()-peerAt>6 then W.onPeerGone() end
            if peerPose then
                local data = peerPose
                if data and data ~= "" then
                    local sx, sy, sz, syaw, spitch, sjump, scrouch, sspeed = string.match(
                        data,
                        "([^,]+),([^,]+),([^,]+),([^,]+),([^,]+),?([^,]*),?([^,]*),?([^,\r\n]*)"
                    )
                    if sx and sy and sz and syaw then
                        local nx = tonumber(sx) or 0
                        local ny = tonumber(sy) or 0
                        local nz = tonumber(sz) or 0
                        local nyaw = tonumber(syaw) or 0
                        local npitch = NormalizePitch(tonumber(spitch) or 0)

                        local distToSelf = math.sqrt((nx - x)^2 + (ny - y)^2 + (nz - z)^2)
                        if true then
                            targetJumping = (tonumber(sjump) == 1)
                            targetCrouched = (tonumber(scrouch) == 1)
                            targetSpeed = tonumber(sspeed) or 0.0

                            local fk, fx, fy, fz, fw = data:match("^[^,]+,[^,]+,[^,]+,[^,]+,[^,]+,[^,]*,[^,]*,[^,]*,([%w_]+),([^,]+),([^,]+),([^,]+),([^,\r\n]+)")
                            fx, fy, fz, fw = tonumber(fx), tonumber(fy), tonumber(fz), tonumber(fw)
                            local at = fk and fx and fy and fz and fw and W.boatPose(fk) or nil
                            if not at then fk = nil end
                            if fk ~= frame then

                                local old = frame and W.boatPose(frame)
                                if old then curX, curY, curZ, curYaw = W.deck.toWorld(old, curX, curY, curZ, curYaw) end
                                if at then curX, curY, curZ, curYaw = W.deck.toDeck(at, curX, curY, curZ, curYaw) end
                                frame = fk
                                if DummyActor and DummyActor:IsValid() then
                                    DummyActor:K2_DetachFromActor(1, 1, 1)
                                    if at then DummyActor:K2_AttachToActor(at.a, FName("None"), 1, 1, 1, false) end
                                end
                            end
                            if at then nx, ny, nz, nyaw = fx, fy, fz, fw end
                            targetX, targetY, targetZ, targetYaw, targetPitch = nx, ny, nz, nyaw, npitch

                            if not hasReceivedInitial then
                                curX, curY, curZ = nx, ny, nz
                                curYaw, curPitch = nyaw, npitch
                                hasReceivedInitial = true
                            end
                        end
                    end
                end
            end

            if hasReceivedInitial then
                if not DummyActor or not DummyActor:IsValid() or DummyActor == myPawn then
                    local now = os.time()
                    if now - lastSpawnAttempt > 2 then
                        lastSpawnAttempt = now
                        local sx, sy, sz = targetX, targetY, targetZ
                        local fa = frame and W.boatPose(frame)
                        if fa then sx, sy, sz = W.deck.toWorld(fa, sx, sy, sz, 0) elseif frame then return end
                        local spawnLoc = { X = sx, Y = sy, Z = sz }
                        local spawnRot = Rot.make(0, targetYaw, 0)

                        pcall(function()
                            local spawned = World:SpawnActor(myPawn:GetClass(), spawnLoc, spawnRot)
                            if spawned and spawned:IsValid() then
                                if spawned ~= myPawn then
                                    DummyActor = spawned
                                    SetupCloneActor(DummyActor, myPawn, spawnLoc, spawnRot)
                                    curX, curY, curZ = targetX, targetY, targetZ
                                    curYaw, curPitch = targetYaw, targetPitch
                                    if fa then DummyActor:K2_AttachToActor(fa.a, FName("None"), 1, 1, 1, false) end
                                    print("[Coop] Remote puppet avatar spawned cleanly!\n")
                                else
                                    print("[Coop] Prevented spawning self as dummy!\n")
                                end
                            end
                        end)
                    end
                else
                    local wrong
                    pcall(function() wrong = Avatar.check(DummyActor, os.clock()) end)
                    if wrong and Avatar.mayRebuild(os.clock()) then
                        print("[Coop] avatar da rifare: " .. wrong .. "\n")
                        DummyActor:K2_DestroyActor()
                        DummyActor, lastSpawnAttempt = nil, 0
                        Avatar.forget()
                        return
                    end
                    local lerpFactor = 0.35
                    local dist = math.sqrt((targetX - curX)^2 + (targetY - curY)^2 + (targetZ - curZ)^2)

                    if dist > 1200.0 then
                        curX, curY, curZ = targetX, targetY, targetZ
                        curYaw, curPitch = targetYaw, targetPitch
                    else
                        curX = curX + (targetX - curX) * lerpFactor
                        curY = curY + (targetY - curY) * lerpFactor
                        curZ = curZ + (targetZ - curZ) * lerpFactor

                        local diffYaw = (targetYaw - curYaw) % 360
                        if diffYaw > 180 then diffYaw = diffYaw - 360 end
                        curYaw = curYaw + diffYaw * lerpFactor
                        curPitch = curPitch + (targetPitch - curPitch) * lerpFactor
                    end

                    local velX = (targetX - curX) * 25.0
                    local velY = (targetY - curY) * 25.0
                    local velZ = (targetZ - curZ) * 25.0

                    local px, py, pz, pyaw = curX, curY, curZ, curYaw
                    local fa = frame and W.boatPose(frame)
                    if fa then
                        px, py, pz, pyaw = W.deck.toWorld(fa, curX, curY, curZ, curYaw)
                        velX, velY = W.deck.turn(fa, velX, velY)
                    elseif frame then
                        return
                    end
                    W.aim = { yaw = pyaw, pitch = curPitch }
                    ApplyActorState(
                        DummyActor,
                        myPawn,
                        px, py, pz,
                        pyaw, curPitch,
                        velX, velY, velZ,
                        targetJumping, targetCrouched, targetSpeed
                    )
                end
            end
        end)
        if not good and fail ~= lastFail then
            lastFail = fail
            print("[Coop] error: " .. tostring(fail) .. "\n")
        end
    end
    return false
end)

W.onPeerGone=function()
    local a=DummyActor
    DummyActor,frame,peerPose,hasReceivedInitial,lastSpawnAttempt=nil,nil,nil,false,0
    pcall(Avatar.forget)
    if a and a:IsValid() and a~=lastChar then pcall(function()a:K2_DestroyActor()end) end
end
W.onReset=function()
    cachedPC,nextLook,lastChar,DummyActor,frame=nil,0,nil,nil,nil
    peerPose,hasReceivedInitial,lastSpawnAttempt=nil,false,0
end
W.start()

LoopInGameThreadAfterFrames(1, function()
    W.frame()
    return false
end)

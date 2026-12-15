-- The Last Caretaker Co-op - unofficial multiplayer mod, MIT license
local UEHelpers = require("UEHelpers")

local D = require("coop_diag")
local W = require("world_sync")
local Rot = require("rot")
local Avatar = require("avatar")
require("autoload")
local DummyActor = nil
local peerPose,peerAt = nil,0
local function onPeer(kind, data)
    if kind=="P" then
        local pose=Avatar.parsePose(data)
        if pose then
            local seen=os.clock()
            if peerPose and seen>=peerAt then
                D.sample("avatar","pose_gap_ms",math.floor((seen-peerAt)*1000+.5))
            end
            peerPose,peerAt=pose,seen
        else D.add("avatar","bad_pose") end
    end
end
local lastChar, lastPoseSent = nil, 0
W.avatar = function() if DummyActor and DummyActor:IsValid() then return DummyActor end end

local lastSentX, lastSentY, lastSentZ, lastSentYaw, lastSentPitch = 0, 0, 0, 0, 0
local lastSentJumping, lastSentCrouched = false, false
local lastSentDeck, lastSentSpeed, deckSample = nil,0,nil
local lastSpawnAttempt = 0
local track, consumed, frame, parentId = Avatar.track(),nil,nil,nil
local standing, crouched, acceleration = 90,90,2000
local shape
local lastFrame, lastCrouch = nil,nil
local nextFrameError = 0
W.avatarInWorld = function(ship,x,y,z,crouch)
    return Avatar.inWorld(ship,x,y,z,0,crouch and crouched or standing)
end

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

local function CapsuleHeight(actor)
    local good,h=pcall(function() return actor.CapsuleComponent:GetScaledCapsuleHalfHeight() end)
    if good and type(h)=="number" and h>0 and h<500 then return h end
end

local function GroundSpeed(actor)
    local v=actor:GetVelocity()
    return v and math.sqrt(v.X*v.X+v.Y*v.Y) or 0
end

local function Replica(actor, pawn)
    if not actor or not actor:IsValid() or actor:IsActorBeingDestroyed() or not pawn or not pawn:IsValid()
        or actor:GetAddress()==pawn:GetAddress() then return false end
    local controller=actor:GetController()
    return not (controller and controller:IsValid())
end

local function SetupCloneActor(clone,source)
    standing=CapsuleHeight(clone) or 90
    crouched,acceleration,lastCrouch=standing,2000,nil
    shape={height=standing,scale=1,offset=0}
    pcall(function()
        clone.AutoPossessPlayer = 0
        clone.AutoPossessAI = 0
        clone.AIControllerClass = nil
        clone.bUseControllerRotationYaw = false
        clone.bUseControllerRotationPitch = false
        clone.bUseControllerRotationRoll = false
        clone:SetActorEnableCollision(false)
        Avatar.prepare(clone)

        local cap = clone.CapsuleComponent
        if cap and cap:IsValid() then
            cap:SetCollisionEnabled(0)
            cap:SetGenerateOverlapEvents(false)
            pcall(function()
                local scale=standing/cap:GetUnscaledCapsuleHalfHeight()
                if scale>.1 and scale<10 then shape.scale=scale end
            end)
        end

        local mesh = clone.Mesh
        if mesh and mesh:IsValid() then

            pcall(function()
                local dz=source.Mesh.RelativeLocation.Z+source.CapsuleComponent:GetUnscaledCapsuleHalfHeight()
                if math.abs(dz)<15 then shape.offset=dz end
            end)
            pcall(function()
                local z=shape.offset-standing/shape.scale
                mesh:K2_SetRelativeLocationAndRotation({ X = 0.0, Y = 0.0, Z = z }, Rot.make(0.0, -90.0, 0.0), false, {}, false)
            end)
        end

        local mov = clone.CharacterMovement
        if mov and mov:IsValid() then
            -- Movement state feeds the animation graph. Letting native
            -- physics integrate it would move this same clone twice.
            mov.bRunPhysicsWithNoController = false
            pcall(function() mov:SetComponentTickEnabled(false) end)
            mov.bOrientRotationToMovement = false
            mov.bUseControllerDesiredRotation = false
            pcall(function()
                local h=shape.scale*mov.CrouchedHalfHeight
                if h>0 and h<standing then crouched=h end
            end)
            pcall(function()
                local max=mov.MaxAcceleration
                if max>0 and max<1e5 then acceleration=max end
            end)
            mov.MaxWalkSpeedCrouched = 300.0
            mov.NavAgentProps.bCanCrouch = true
        end
    end)
end

-- With the clone's movement tick off, Crouch alone only records intent.
-- Keep the capsule and the mesh base aligned while the centre lowers.
local function MatchHeight(actor,height)
    if math.abs(height-shape.height)<.001 or actor:GetActorEnableCollision()~=false then return end
    local cap,mesh=actor.CapsuleComponent,actor.Mesh
    if not cap or not cap:IsValid() or not mesh or not mesh:IsValid() then return end
    local h=height/shape.scale
    cap:SetCapsuleHalfHeight(h,false)
    local v=mesh.RelativeLocation
    mesh.RelativeLocation={X=v.X,Y=v.Y,Z=shape.offset-h}
    shape.height=height
end

local function ApplyActorState(actor, x, y, z, yaw, s, velX, velY)
    local normPitch,velZ,isJumping,isCrouching,speed=s.pitch,s.vz,s.jump,s.crouch,s.speed
    pcall(MatchHeight,actor,standing+(crouched-standing)*s.lowering)
    actor:K2_TeleportTo({ X = x, Y = y, Z = z }, Rot.make(0.0, yaw, 0.0))
    pcall(function()
        local mov = actor.CharacterMovement
        if mov and mov:IsValid() then
            mov.Velocity = { X = velX, Y = velY, Z = velZ }
            -- Approximate horizontal input for animation only. No vertical
            -- drive or nonzero acceleration while standing still.
            local drive=s.moving and not isJumping and math.min(acceleration/speed,10) or 0
            mov.Acceleration = { X = velX*drive, Y = velY*drive, Z = 0 }
            mov.MovementMode = isJumping and 3 or 1
            mov.bWantsToCrouch = isCrouching
        end
    end)

    if lastCrouch~=isCrouching then
        pcall(function()
            if isCrouching then actor:Crouch(true) else actor:UnCrouch(true) end
            actor.bIsCrouched=isCrouching
            lastCrouch=isCrouching
        end)
    end

    pcall(function()
        local mesh = actor.Mesh
        if mesh and mesh:IsValid() then
            local anim = mesh:GetAnimInstance()
            if anim and anim:IsValid() and anim:GetClass():GetFName():ToString()=="ABP_Manny_New_C" then
                -- Actual fields on the Voyage animation blueprint.
                anim.ShouldMove = s.moving
                anim.IsFalling = isJumping
                anim.IsCrouching = isCrouching
                anim.Pitch = normPitch
                anim.Velocity = { X = velX, Y = velY, Z = velZ }
                anim.CharacterVelocity = { X = velX, Y = velY, Z = velZ }
                local w=math.rad(yaw)
                local c,r=math.cos(w),math.sin(w)
                -- Measured on this graph during a walk and a jump.
                anim.GroundSpeedForward = (velX*c+velY*r)*.5
                anim.GroundSpeedRight = (velY*c-velX*r)*.5
                anim.GroundSpeedUp = velZ*.5
            end
        end
    end)
end

-- Aggregate visual transitions, not packets. No names or positions.
local motionLog={next=0,n=0,changes=0}
local function ObservePose(now,s,x,y,z)
    local d=motionLog
    d.n=d.n+1
    if d.moving~=nil and s.moving~=d.moving then d.changes=d.changes+1 end
    d.moving=s.moving
    if now>=peerAt then D.sample("avatar","pose_age_ms",math.floor((now-peerAt)*1000+.5)) end
    if W.fab4 and W.fab4.playing then D.add("avatar","craft_frames") end
    if now<d.next then return end
    d.next=now+3
    local actual,tick,err,gait=-1,"?",-1,"?"
    pcall(function()
        local m=DummyActor.CharacterMovement
        local v=m.Velocity
        actual=math.sqrt(v.X*v.X+v.Y*v.Y)
        tick=tostring(m:IsComponentTickEnabled())
    end)
    pcall(function()
        local p=DummyActor:K2_GetActorLocation()
        err=math.sqrt((x-p.X)^2+(y-p.Y)^2+(z-p.Z)^2)
    end)
    pcall(function() gait=tostring(DummyActor.Mesh:GetAnimInstance().ShouldMove) end)
    local q=track.latest
    D.add("avatar","switches",d.changes)
    if err>=0 then D.sample("avatar","error_mm",math.floor(err*10+.5)) end
    if gait~="?" and gait~=tostring(s.moving) then D.add("avatar","gait_mismatch") end
    print(("[Coop] avatar7 deck=%s frames=%d switches=%d move=%s gait=%s source=%.1f measured=%.1f applied=%.1f read=%.1f tick=%s err=%.2f h=%.1f/%.1f\n")
        :format(tostring(s.frame~=nil),d.n,d.changes,tostring(s.moving),gait,q.source,q.measured,s.speed,actual,tick,err,standing,crouched))
    d.n,d.changes=0,0
end

local function RenderAvatar(now)
    if not peerPose or now-peerAt>6 or not Replica(DummyActor,lastChar) then return end
    local s=track:read(now)
    if not s then return end
    local x,y,z,yaw,vx,vy=s.x,s.y,s.z,s.yaw,s.vx,s.vy
    if s.frame then
        local ship=W.boatPose(s.frame)
        if not ship or ship.a:GetAddress()~=parentId then return end
        local h=standing+(crouched-standing)*s.lowering
        x,y,z,yaw=Avatar.inWorld(ship,x,y,z,yaw,h)
        vx,vy=W.deck.turn(ship,vx,vy)
    end
    W.aim={yaw=yaw,pitch=s.pitch}
    ApplyActorState(DummyActor,x,y,z,yaw,s,vx,vy)
    ObservePose(now,s,x,y,z)
    if W.fab4 and W.fab4.playing then W.fab4:frame(now,lastChar,DummyActor) end
end

-- Prime once per existing game-thread loop. Neither pass grants an entry.
local primeTimer = require("phone_journal").prime
local primeFrame = primeTimer
local lastLoopAt,wasPlaying
LoopInGameThreadWithDelay(40, function()
    if primeTimer then primeTimer("timer"); primeTimer=nil end
    do
        local started=os.clock()
        D.pump()
        local inPlay=D.playing()
        local span=inPlay and D.beginLoop(started)
        local beforeTick,afterTick
        local gap=lastLoopAt and started>=lastLoopAt and math.floor((started-lastLoopAt)*1000+.5)
        if gap then
            D.sample("perf","gap_ms",gap)
            if inPlay and wasPlaying then D.sample("perf","play_gap_ms",gap) end
        end
        lastLoopAt=started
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
                if Replica(DummyActor,myPawn) then pcall(function() DummyActor:K2_DestroyActor() end) end
                DummyActor = nil
                State("waiting: " .. className)
                return
            end

            if not vehicle then lastChar = myPawn end
            State("active")
            W.controller = PC
            beforeTick=os.clock()
            W.tick(myPawn, World, onPeer, vehicle)
            afterTick=os.clock()
            D.sample("perf","world_us",math.floor((afterTick-beforeTick)*1000000+.5))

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

            local myMov = myPawn.CharacterMovement
            local isJumping = (myMov and myMov:IsValid() and myMov:IsFalling()) or false
            -- A pending crouch can be denied, or precede the capsule
            -- change by a tick. Send the state that matches this pose.
            local isCrouching = myPawn.bIsCrouched==true or (myMov and myMov:IsValid() and myMov:IsCrouching()) or false

            local now=os.clock()
            local deck = W.deckOf(myPawn, vehicle, now)
            local deckAt = deck and W.boatPose(deck)
            local dk,speed="",0
            if deckAt then
                local h=CapsuleHeight(myPawn) or 90
                local a,b,c,d=Avatar.onDeck(deckAt,x,y,z,yaw,h)
                local boarding=not vehicle and not deckSample and lastSentSpeed>10
                    and not lastSentDeck and now-lastPoseSent<=.30
                local sample={deck=deckAt.a:GetAddress(),x=a,y=b,z=c-h,at=now,jump=isJumping}
                speed,deckSample=Avatar.deckSpeed(deckSample,sample,deckAt),sample
                -- No previous point in this frame yet. A stride already
                -- in progress can use the pawn's own speed for one tick.
                if boarding then speed=GroundSpeed(myPawn) end
                dk=string.format(",%s,%.2f,%.2f,%.2f,%.2f",deck,a,b,c,d)
            else
                deck,deckSample=nil,nil
                speed=GroundSpeed(myPawn)
            end

            local dx = math.abs(x - lastSentX)
            local dy = math.abs(y - lastSentY)
            local dz = math.abs(z - lastSentZ)
            local dyaw = math.abs(yaw - lastSentYaw)
            local dpitch = math.abs(normPitch - lastSentPitch)
            local stateChanged = isJumping~=lastSentJumping or isCrouching~=lastSentCrouched
                or deck~=lastSentDeck or (lastSentSpeed>10 and speed<=10)

            if dk ~= "" and now-lastPoseSent>.1 or dx>.5 or dy>.5 or dz>.5 or dyaw>.3 or dpitch>.5 or stateChanged or now-lastPoseSent>1 then
                lastPoseSent,lastSentDeck,lastSentSpeed=now,deck,speed
                lastSentX, lastSentY, lastSentZ, lastSentYaw, lastSentPitch = x, y, z, yaw, normPitch
                lastSentJumping = isJumping
                lastSentCrouched = isCrouching

                W.send("P	" .. string.format("%.2f,%.2f,%.2f,%.2f,%.2f,%d,%d,%.2f",
                    x, y, z, yaw, normPitch, isJumping and 1 or 0, isCrouching and 1 or 0, speed) .. dk)
            end

            if peerPose and os.clock()-peerAt>6 then W.onPeerGone() end
            if not peerPose then return end
            local q=peerPose
            local ship=q[9] and W.boatPose(q[9])
            local fk=ship and q[9] or nil
            local id=ship and ship.a:GetAddress() or nil
            local changed=frame~=fk or parentId~=id
            if changed then
                D.add("avatar","new_frame")
                local old=frame and W.boatPose(frame)
                if old and old.a:GetAddress()~=parentId then old=nil end
                if not track:rebase(old,ship,fk,standing,crouched,q) then track=Avatar.track() end
                frame,parentId=fk,id
                if Replica(DummyActor,myPawn) then
                    pcall(function()
                        DummyActor:K2_DetachFromActor(1,1,1)
                        if ship then DummyActor:K2_AttachToActor(ship.a,FName("None"),1,1,1,false) end
                    end)
                end
            end
            if changed or q~=consumed then
                local i=ship and 10 or 1
                track:push{at=peerAt,frame=fk,wx=q[1],wy=q[2],wz=q[3],x=q[i],y=q[i+1],z=q[i+2],yaw=q[i+3],
                    pitch=NormalizePitch(q[5]),jump=q[6]==1,crouch=q[7]==1,source=q[8]}
                consumed=q
            end
            if not DummyActor or not DummyActor:IsValid() then
                local stamp=os.time()
                if stamp-lastSpawnAttempt<=2 then return end
                lastSpawnAttempt=stamp
                local s=track.latest
                local sx,sy,sz,sw=s.x,s.y,s.z,s.yaw
                if ship then sx,sy,sz,sw=Avatar.inWorld(ship,sx,sy,sz,sw,CapsuleHeight(myPawn) or 90) end
                local spawned=World:SpawnActor(myPawn:GetClass(),{X=sx,Y=sy,Z=sz},Rot.make(0,sw,0))
                if not Replica(spawned,myPawn) then return end
                DummyActor=spawned
                SetupCloneActor(DummyActor,myPawn)
                if ship then DummyActor:K2_AttachToActor(ship.a,FName("None"),1,1,1,false) end
                print("[Coop] Remote puppet avatar spawned cleanly!\n")
                lastFrame=nil
            elseif Replica(DummyActor,myPawn) then
                local wrong
                pcall(function() wrong=Avatar.check(DummyActor,now) end)
                if wrong and Avatar.mayRebuild(now) then
                    print("[Coop] avatar da rifare: "..wrong.."\n")
                    DummyActor:K2_DestroyActor()
                    DummyActor,lastSpawnAttempt=nil,0
                    Avatar.forget()
                    return
                end
            end
            -- Keep the old timer as fallback if the frame hook is absent.
            if not lastFrame or now-lastFrame>.080 then
                D.add("avatar","fallback")
                RenderAvatar(now)
            end
        end)
        local finished=os.clock()
        local cost=math.floor((finished-started)*1000000+.5)
        D.sample("perf","loop_us",cost)
        if inPlay and D.playing() then
            D.sample("perf","play_loop_us",cost)
            if (wasPlaying and gap and gap>=250) or cost>=100000 then
                D.event("perf","slow",wasPlaying and gap or -1,cost)
            end
        end
        wasPlaying=inPlay and D.playing()
        if span then D.endLoop(span,finished,good,beforeTick,afterTick) end
        if not good then D.add("perf","loop_error");D.fault(1,fail) end
        if not good and fail ~= lastFail then
            lastFail = fail
            print("[Coop] error: " .. tostring(fail) .. "\n")
        end
    end
    return false
end)

local function ClearPose()
    DummyActor,peerPose,consumed,parentId,frame,lastFrame=nil,nil,nil,nil,nil,nil
    lastSpawnAttempt,lastPoseSent,lastSentDeck,lastSentSpeed,deckSample=0,0,nil,0,nil
    track=Avatar.track()
    motionLog.n,motionLog.changes,motionLog.moving=0,0,nil
    W.aim=nil
    pcall(Avatar.forget)
end
W.onPeerGone=function()
    local a=DummyActor
    ClearPose()
    pcall(function() if Replica(a,lastChar) then a:K2_DestroyActor() end end)
end
W.onReset=function()
    cachedPC,nextLook,lastChar=nil,0,nil
    ClearPose()
end
W.start()

LoopInGameThreadAfterFrames(1, function()
    if primeFrame then primeFrame("frame"); primeFrame=nil end
    local now=os.clock()
    local span=D.beginFrame(now)
    local good,fail=pcall(RenderAvatar,now)
    if not good then D.add("avatar","frame_error");D.fault(4,fail) end
    if good then lastFrame=now
    elseif fail~=lastFail and now>=nextFrameError then
        nextFrameError=now+3
        lastFail=fail
        print("[Coop] avatar frame error: "..tostring(fail).."\n")
    end
    W.frame()
    if span then D.endFrame(span,good) end
    return false
end)

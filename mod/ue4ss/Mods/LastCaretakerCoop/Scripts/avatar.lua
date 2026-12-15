-- The Last Caretaker Co-op - unofficial multiplayer mod, MIT license
-- The avatar is a whole game character with its own health, survival needs and ragdoll. If it "dies" on this PC the
-- body falls away and stays behind while the actor (and the name above it) keeps moving: the player becomes invisible.
local A = {}
local Boats = require("boats")
local state
local function ok(o) return type(o) == "userdata" and o:IsValid() end
local function log(s) print("[Gear] " .. s .. "\n") end
local function soft(f) pcall(f) end
local NONE
local function none() NONE = NONE or FName("None") return NONE end

function A.prepare(a)
  soft(function() a.bCanBeDamaged = false end)
  soft(function() if ok(a.SurvivalComponent) then a.SurvivalComponent:SetComponentTickEnabled(false) end end)
  state = nil
end
local function bodies(a)
  local out = {}
  local function one(c)
    if type(c) == "userdata" and c:type() == "RemoteUnrealParam" then c = c:get() end
    if ok(c) and c:IsVisible() and not c.bHiddenInGame and ok(c.SkinnedAsset) then out[#out + 1] = c end
  end
  local list = a:K2_GetComponentsByClass(StaticFindObject("/Script/Engine.SkeletalMeshComponent"))
  if type(list) == "table" then for _, c in pairs(list) do one(c) end
  else list:ForEach(function(_, c) one(c) end) end
  return out
end
local function refill(a)
  local m = a.PlayerModuleComponent
  if not ok(m) then return end
  local max = m:GetMaxResourceAmount(0)
  local have = m:GetResourceAmount(0)
  if max > 0 and have < max * 0.6 then m:ForceAddResource(0, max - have) end
end
-- nil = fine; otherwise the reason why the avatar must be built again
function A.check(a, now)
  if not ok(a) or a:IsActorBeingDestroyed() then return end
  local addr = a:GetAddress()
  if not state or state.addr ~= addr then state = { addr = addr, born = now, next = now + 2, fuel = now } end
  local s = state
  if now < s.next then return end
  s.next = now + 1
  if now >= s.fuel then
    s.fuel = now + 10
    soft(function() refill(a) end)
    soft(function() a.bCanBeDamaged = false end)
  end
  if a.bHidden then
    a:SetActorHiddenInGame(false)
    log("avatar was hidden: shown again")
  end
  local alive = true
  soft(function() alive = a:IsAlive() end)
  if alive == false then return "dead" end
  if not s.parts then
    s.parts = bodies(a)
    return
  end
  local l = a:K2_GetActorLocation()
  for _, c in ipairs(s.parts) do
    if not ok(c) then return "body lost" end
    if c:IsSimulatingPhysics(none()) then return "ragdoll" end
    local q = c:K2_GetComponentLocation()
    if math.abs(q.X - l.X) + math.abs(q.Y - l.Y) + math.abs(q.Z - l.Z) > 450 then return "body left behind" end
    if not c:IsVisible() or c.bHiddenInGame then
      s.fixes = (s.fixes or 0) + 1
      if s.fixes > 6 then return "body hidden" end
      c:SetVisibility(true, false)
      c:SetHiddenInGame(false, false)
      log("avatar body was hidden: shown again")
    end
  end
end
-- not more than one rebuild every 5 s, and one every 30 s if it keeps happening
local last, count = -100, 0
function A.mayRebuild(now)
  if now - last > 120 then count = 0 end
  if now - last < (count >= 4 and 30 or 5) then return false end
  last, count = now, count + 1
  return true
end
function A.forget() state = nil end

-- The capsule stays world-upright. Its centre therefore describes an arc
-- in deck space even if both feet are still. Project the lower endpoint,
-- retaining a centre-height Z so walking, jumping and crouching use the
-- same reference. The other PC can have a completely different wave.
function A.onDeck(ship, x, y, z, yaw, height)
  local a,b,c,w = Boats.toDeck(ship, x, y, z-height, yaw)
  return a,b,c+height,w
end
function A.inWorld(ship, x, y, z, yaw, height)
  local a,b,c,w = Boats.toWorld(ship, x, y, z-height, yaw)
  return a,b,c+height,w
end

-- Sender. Use the actual sample interval, including ticks without a P.
-- Character velocity minus hull linear velocity omits the rotating base
-- and can subtract the base twice on a walking character.
function A.deckSpeed(previous, sample, ship)
  if not previous or previous.deck~=sample.deck then return 0 end
  local dt=sample.at-previous.at
  if dt<.008 or dt>.30 then return 0 end
  if sample.jump then
    -- Project along gravity onto the plane of take-off. A single
    -- rotation of the delta would still see the previous jump height
    -- moving sideways as the hull rolls between the two measurements.
    sample.floor=previous.floor or previous.z
    local ux,uy,uz=Boats.toDeck(ship,ship.x,ship.y,ship.z+1,0)
    if uz>.5 then
      local lift=(sample.z-sample.floor)/uz
      sample.gx,sample.gy=sample.x-ux*lift,sample.y-uy*lift
    end
  end
  local dx=(sample.gx or sample.x)-(previous.gx or previous.x)
  local dy=(sample.gy or sample.y)-(previous.gy or previous.y)
  local speed=math.sqrt(dx*dx+dy*dy)/dt
  return speed<=3000 and speed or 0
end

function A.parsePose(raw)
  if type(raw)~="string" or #raw>500 then return end
  local values={}
  for field in (raw..","):gmatch("([^,]*),") do
    local n=#values+1
    if n>13 then return end
    if n==9 then
      if not field:match("^[%w_]+$") then return end
      values[n]=field
    else
      if #field>18 or not field:match("^%-?%d+%.?%d*$") then return end
      local v=tonumber(field)
      if not v or not (math.abs(v)<1e8) or ((n==6 or n==7) and v~=0 and v~=1) then return end
      values[n]=v
    end
  end
  if (#values==8 or #values==13) and values[8]>=0 then return values end
end

-- Receiver. Use a short interpolation delay on the game thread instead
-- of a fixed fraction once per network poll. No extrapolation past a stop.
local Track={}
Track.__index=Track
local DELAY=.110
function A.track() return setmetatable({poses={}},Track) end

local function correction(self,t)
  local c=self.correction
  if not c then return 0,0,0 end
  local f=math.min(1,math.max(0,(t-c.start)/.24))
  local k=1-f*f*(3-2*f)
  return c.x*k,c.y*k,c.z*k
end

-- A jump may leave the retained deck frame before the next landing.
-- Re-express the *buffered* poses with the same live transforms, so no
-- world/deck subtraction or one-frame jump to the newest sample occurs.
function Track:rebase(old,ship,key,standing,crouched,raw)
  if not self.latest then return true end
  if self.latest.frame and not old or key and not ship then return false end
  local ox,oy,oz=correction(self,self.cursor or self.latest.at)
  self.correction=nil
  local turn={w=(old and old.w or 0)-(ship and ship.w or 0)}
  for _,p in ipairs(self.poses) do
    p.x,p.y,p.z=p.x+ox,p.y+oy,p.z+oz
    local h=p.crouch and crouched or standing
    if old then p.x,p.y,p.z,p.yaw=A.inWorld(old,p.x,p.y,p.z,p.yaw,h) end
    if ship then p.x,p.y,p.z,p.yaw=A.onDeck(ship,p.x,p.y,p.z,p.yaw,h) end
    p.vx,p.vy=Boats.turn(turn,p.vx,p.vy)
    p.frame=key
  end
  -- Each deck P contains *simultaneous* world and local positions.
  -- Different waves can separate the two representations by a metre.
  -- Remove just this discrepancy before measuring a stride/jump, then
  -- ease the visual offset to zero. Genuine travel is left untouched.
  local a=self.latest
  local x,y,z=a.wx,a.wy,a.wz
  if ship then
    x,y,z=A.onDeck(ship,x,y,z,0,a.crouch and crouched or standing)
    local u,v,w=A.onDeck(ship,raw[1],raw[2],raw[3],0,raw[7]==1 and crouched or standing)
    x,y,z=x+raw[10]-u,y+raw[11]-v,z+raw[12]-w
  end
  local dx,dy,dz=a.x-x,a.y-y,a.z-z
  local d2=dx*dx+dy*dy+dz*dz
  if d2>1 and d2<320^2 then
    for _,p in ipairs(self.poses) do p.x,p.y,p.z=p.x-dx,p.y-dy,p.z-dz end
    self.correction={x=dx,y=dy,z=dz,start=a.at}
  end
  return true
end

function Track:push(p)
  local q=self.poses
  local a=q[#q]
  if a and p.at-a.received>=0 and p.at-a.received<.008 then
    -- A network batch contains no timestamps. Only its newest pose
    -- carries a usable arrival time.
    q[#q]=nil
    a=q[#q]
  end
  p.received=p.at
  p.speed,p.vx,p.vy,p.vz,p.moving,p.measured=0,0,0,0,false,0
  if a and (p.frame~=a.frame or p.at<=a.received or p.at-a.received>.30
    or (p.x-a.x)^2+(p.y-a.y)^2+(p.z-a.z)^2>1200^2) then
    q,a={},nil
    self.poses=q
  end
  if a then
    local dt=p.at-a.received
    local minimum=dt*.75
    local dx,dy=p.x-a.x,p.y-a.y
    local distance=math.sqrt(dx*dx+dy*dy)
    p.measured=distance/dt
    -- A speed alone cannot start a walk on a rolling deck. Require
    -- relative travel, allowing for the sender's 40 ms sampling period
    -- and packets arriving early/late. Never gate position or aim on gait.
    local speed=math.min(p.source,3000)
    if p.frame then speed=math.min(speed,distance/math.max(.04,dt*.65)) end
    p.moving=distance>.001 and speed>(a.moving and 10 or (p.frame and 22 or 18))
    if p.moving then
      p.speed=speed
      if a.moving then
        p.speed=speed+(a.speed-speed)*math.exp(-dt/.060)
        -- During a steady stride the travelled distance and transmitted
        -- speed give a better interval than the jittery receive clock.
        -- Bound any phase adjustment and never reorder the samples.
        local mean=(p.source+a.source)*.5
        if not p.jump and not a.jump and mean>=45 and math.abs(p.source-a.source)<mean*.12
          and dx*a.vx+dy*a.vy>.95*distance*a.speed then
          local interval=distance/mean
          minimum=math.min(minimum,interval)
          p.at=math.max(p.received-.040,math.min(p.received+.040,a.at+interval))
        end
      end
      p.vx,p.vy=dx*p.speed/distance,dy*p.speed/distance
    end
    if p.jump then
      p.vz=math.max(-2000,math.min(2000,(p.z-a.z)/dt))
      -- The buffered airborne pose now has neighbours on both sides.
      -- Avoid feeding a single uneven receive interval to the graph.
      local prior=q[#q-1]
      if a.jump and prior and prior.jump then
        local slope=(p.z-prior.z)/(p.received-prior.received)
        a.vz=math.max(-2000,math.min(2000,slope))
      end
    end
    -- Carry part of a late phase across turns. A sudden reversal must
    -- not squeeze a full stride into a 1 ms interval.
    p.at=math.max(a.at+math.max(.001,minimum),p.at)
  end
  if not a then self.cursor,self.correction=nil,nil end
  if #q>=8 then table.remove(q,1) end
  q[#q+1]=p
  self.latest=p
end

function Track:read(now)
  local q=self.poses
  if #q==0 then return end
  local t=now-DELAY
  -- If the buffer ran dry, catch up gradually. Without this bound a
  -- late packet can compress several missing frames into one step.
  if self.cursor and self.active and now>=self.readAt and now-self.readAt<.22 then
    t=math.min(t,self.cursor+1.30*(now-self.readAt))
  end
  self.cursor,self.readAt=math.min(t,self.latest.at),now
  while #q>1 and q[2].at<=t do table.remove(q,1) end
  local a,b=q[1],q[2] or q[1]
  local f=b==a and 0 or math.max(0,(t-a.at)/(b.at-a.at))
  local function blend(x,y) return x+(y-x)*f end
  local s=f<.5 and a or b
  local fresh=now-self.latest.received<=.22
  local moving=fresh and s.moving
  -- Stop the graph on stale data, while retaining the catch-up bound
  -- until either a real stop or a fully discontinuous sample arrives.
  self.active=s.moving
  local speed=moving and s.speed or 0
  local vx,vy=moving and s.vx or 0,moving and s.vy or 0
  if moving and a.moving and b.moving and f>0 then
    -- Turn with the observed segment, including a full reversal.
    speed=blend(a.speed,b.speed)
    vx,vy=b.vx*speed/b.speed,b.vy*speed/b.speed
  end
  local ox,oy,oz=correction(self,t)
  return {
    x=blend(a.x,b.x)+ox, y=blend(a.y,b.y)+oy, z=blend(a.z,b.z)+oz,
    yaw=Boats.wrap(a.yaw+Boats.wrap(b.yaw-a.yaw)*f), pitch=blend(a.pitch,b.pitch),
    frame=s.frame, jump=s.jump, crouch=s.crouch, moving=moving, speed=speed,
    lowering=blend(a.crouch and 1 or 0,b.crouch and 1 or 0),
    vx=vx, vy=vy, vz=fresh and (a.jump and b.jump and blend(a.vz,b.vz) or s.vz) or 0
  }
end
return A

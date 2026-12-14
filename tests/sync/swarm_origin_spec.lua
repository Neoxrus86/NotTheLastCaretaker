-- Real initial snapshot code and SwarmView. Fake UE arrays are read-only inputs.
local O=require("swarm_origin")
local function obj(k)
  return {IsValid=function()return true end,GetAddress=function()return k end}
end
local function wrap(v)return {get=function()return v end}end
local function v(x,y,z)return {X=x,Y=y,Z=z}end
local function fixture(n,reverse)
  local w,p,h,t=obj(1),obj(2),obj(reverse and 21 or 11),obj(42)
  function p:GetWorld()return w end
  function p:K2_GetActorLocation()return v(0,0,0)end
  function h:GetWorld()return w end
  function h:GetFullName()return "CurrentHandler" end
  function h:IsActorBeingDestroyed()return false end
  function t:GetFName()return {ToString=function()return "DA_SwarmTemplate_Night" end}end
  h.count,h.free,h.calls=0,0,0
  h.Particles,h.ActiveParticles,h.FreeParticles,h.UnloadedParticles={},{},{},{}
  h.KillCounters={ForEach=function(_,f) f(wrap(t),wrap(h.count)) end}
  for i=1,n do
    local k=reverse and n-i or i-1
    h.ActiveParticles[i]=k
    h.Particles[k+1]={SwarmTemplate=t,Location=v(i/400,2,3),Velocity=v(-3,4,-5),
      Rotation={X=0,Y=0,Z=-.5,W=1},SelectedVolumeID=-1,bDestroyOnUnload=false,bSleeping=false}
  end
  local extra
  function FindAllOf(name)
    assert(name=="VoyageSwarmHandler")
    h.calls=h.calls+1
    return {h,extra}
  end
  function h:second()
    extra=setmetatable(obj(13),{__index=h})
  end
  local o=O.new(function()end)
  local function step(now) o:tick(w,p,now) end
  return o,h,step,w,p
end
local function pair(n,reverse)
  local o,h,tick,w,p=fixture(n,reverse)
  tick(0)
  assert(not o.raw and not o.failed)
  tick(.16)
  assert(o.raw and #o.raw==n*86 and #o.rows==n and h.calls==2)
  return o,h,tick,w,p
end
local a=pair(92)
local b=pair(92,true)
assert(a.raw==b.raw)
for i=1,92 do
  assert(a.rows[i].slot~=b.rows[i].slot and a.bySlot[a.rows[i].slot]==i)
  assert(a.rows[i].life~=b.rows[i].life)
end
local o,h,step,w,p=pair(92)
local raw=o.raw
local function row(k)return o.rows[assert(o.bySlot["11/"..k])]end
local dead,lost,gone,changed=row(0),row(1),row(2),row(3)
o:death(dead.slot,.2)
assert(dead.state=="live" and o.v:sameLife(dead.slot,dead.life))
h.ActiveParticles[1]=91
h.ActiveParticles[92]=nil
h.FreeParticles[1]=0
-- Losing a key, a new spawn with the same index, and an uncorroborated
-- call must never be turned into an additional confirmed death.
o.v:spawnEvent(lost.slot)
h.ActiveParticles[3]=90
h.ActiveParticles[91]=nil
h.UnloadedParticles[1]=2
o.v:lost(changed.slot)
step(.4)
assert(dead.state=="dead" and dead.deadAt==.2 and not o.bySlot[dead.slot])
assert(lost.state=="lost" and gone.state=="gone" and changed.state=="lost")
assert(o.raw==raw and h.calls==2)
for i=1,94 do step(.4+i*.1) end
assert(o.raw==raw and h.calls<=5)
local survivor=row(45)
local obs=assert(o.v:scan(w,p,h,10.02))
o:observe(obs,10.02)
assert(survivor.state=="live" and o.v:sameLife(survivor.slot,survivor.life))
assert(o.raw==raw and not o.failed)
o:observe(obs,10.7)
assert(o.failed and not o.raw and survivor.state=="lost" and not next(o.bySlot))
-- A single disappearance confirmed by SwarmView's native counter checks.
o,h,step=pair(2)
local confirmed=row(0)
h.ActiveParticles={1}
h.FreeParticles={0}
h.count=1
step(.4)
assert(confirmed.state=="dead" and confirmed.deadAt==.4)
-- A death event followed by immediate recycling is never a confirmed absence.
o,h,step=pair(2)
local recycled=row(0)
o:death(recycled.slot,.2)
o.v:spawnEvent(recycled.slot)
step(.4)
assert(recycled.state=="lost")
-- No proof may survive a divergent, ambiguous or partial second sample.
for _,change in ipairs({
  function(t)t:second()end,
  function(t)t.Particles[2].Location.X=t.Particles[1].Location.X end,
  function(t)t.Particles[1].Location.Z=1.01 end,
  function(t)t.Particles[1].Velocity.X=0/0 end,
  function(t)t.Particles[1].Rotation.W=nil end,
  function(t)t.Particles[1].bDestroyOnUnload=true end,
  function(t)t.Particles[1].SelectedVolumeID=5 end,
  function(t)t.ActiveParticles={1,2}end,
  function(t)t.ActiveParticles={1,1}end,
  function(t)t.FreeParticles=nil end,
}) do
  o,h,step=fixture(2)
  step(0)
  change(h)
  step(.17)
  assert(o.failed and not o.raw and not next(o.bySlot))
end
o,h,step=fixture(2)
h.Particles[1].Location.X=h.Particles[2].Location.X
step(0)
assert(o.failed and not o.raw)
o,h,step=fixture(161)
step(0)
assert(o.failed and not o.raw)
o,h,step=fixture(2)
step(0)
step(.62)
assert(o.failed and not o.raw)

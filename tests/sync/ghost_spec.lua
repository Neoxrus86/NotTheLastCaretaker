-- All native objects here are simple tables. Exercise the actual pose parser,
-- Night observation, cached contact, rebound and fatal claim application.
local Presence,C,E,Boats=require("peer_presence"),require("night_contact"),require("enemy_sync"),require("boats")
local function obj(id)
  local t={}
  function t:GetAddress()return id end
  function t:IsValid()return true end
  function t:IsActorBeingDestroyed()return false end
  function t:IsAlive()return true end
  function t:K2_GetActorLocation()return {X=self.x or 0,Y=self.y or 0,Z=self.z or 0} end
  return t
end
local world,me,other,pc,c=obj(1),obj(2),obj(3),obj(4),obj(5)
function me:GetWorld()return world end
function other:GetWorld()return world end
function other:GetController()end
function other:GetActorEnableCollision()return false end
other.bCanBeDamaged=false
me.x=900
pc.Pawn=me
function pc:IsLocalController()return true end
function c:GetOwner()return other end
c.Enabled,c.AttractedParticles=true,{12}
other.VoyageSwarmAttractor=c
local localList=obj(15)
function localList:GetOwner() return me end
localList.Enabled,localList.AttractedParticles=true,{}
me.VoyageSwarmAttractor=localList
local w={controller=pc,avatar=function()return other end,deck=Boats}
local boat
function w.boatPose(key) if key=="Barge" then return boat end end
local s=Presence.new(function()end,w)
w.peer4=s
local night="DA_SwarmTemplate_Night"
local function at(x,l) return {x=x,y=0,z=0,pk=12,kind=night,life=l} end
local function claim(offset,method)
  local t,life,removed=17,{},0
  local function peer(now)return C.peer(w,now)end
  local function target(now,p)return C.target(w,now,p)end
  local e=E.new({now=function()return t end,send=function()end,log=function()end,
    peer=peer,target=target,contact=C.verify,nightSpawn=true,lifetime=true},
    {sameLife=function(_,k,l)return k=="slot" and l==life end,
     remove=function(_,k,kind,l)
       assert(k=="slot" and l==life and kind==night)
       removed=removed+1
       return true
     end})
  e:reset(true)
  e.seq,e.beat,e.epoch=83,100,"1-3"
  local home=at(me.x)
  local q="0,0,0,0,0,0,0,0"
  s:pose(t,q)
  e.mate,e.origin=peer(t),home
  local b={id=7,seen=20,p=at(50,life),birth=26,reply="bound",life=life,t=t}
  e.localIds.slot=b
  local function frame(x)
    t=t+.1
    local p=at(x,life)
    e.mate=peer(t)
    e:publish(t,{origin=home,members={slot=p},clean=true,unknown=0},{{slot="slot",p=p,d=100000}}, {})
  end
  c.AttractedParticles={12}
  frame(45)
  frame(45)
  if method=="rebound" then frame(150);frame(275) end
  if method~="live" then c.AttractedParticles={} end
  if method=="live" then b.contact,b.proof,b.firstTouch=nil,nil,nil end
  local f={"j","T","1-3",tostring(e.seq),"7",night,"45","0","0"}
  assert(e:receive(f))
  assert(not e:receive(f))
  -- A newer player pose can arrive in the very same receive batch as T.
  s:pose(t,tostring(offset)..",0,0,0,0,0,0,0")
  t=t+.05
  e.mate=assert(peer(t))
  local p=at(method=="rebound" and 330 or 45,life)
  local obs={origin=home,members={slot=p},clean=true,unknown=0}
  e:applyClaims(t,obs)
  e:applyClaims(t+.02,obs)
  assert(removed<=1)
  if offset>200 then
    frame(45)
    if not OBSERVE then assert(not b.contact and not b.proof and not b.firstTouch) end
  end
  return removed
end
for _,kind in ipairs({"live","cached","rebound"}) do
  assert(claim(0,kind)==1)
  assert(claim(85,kind)==1)
  for _,delta in ipairs({334,790}) do
    local n=claim(delta,kind)
    if OBSERVE then print("old pose",kind,delta,n) else assert(n==0,kind) end
  end
end
if OBSERVE then return end
local function pose(raw) s:pose(19,raw) end
pose("0,0,0,0,0,0,0,0")
assert(s:aligned(20.7,94,0,0) and not s:aligned(20.81,0,0,0) and not s:aligned(19,95,0,0))
pose("0,0,0,0,0,0,0,500")
assert(s:aligned(19.55,150,0,0) and not s:aligned(19.61,0,0,0) and not s:aligned(19,157,0,0))
pose("0,0,0,0,0,1,0,0")
assert(s:aligned(19.2,0,0,179) and not s:aligned(19.2,0,0,180))
boat={x=175,y=80,z=12,p=17,w=92,r=-15}
local x,y,z=Boats.toWorld(boat,15,26,-35,0)
pose("0,0,0,0,0,0,0,0,Barge,15,26,-35,0")
assert(s:aligned(19.3,x,y,z) and not s:aligned(19.3,0,0,0))
assert(not s:aligned(19.7,x,y,z))
boat.x=700
assert(not s:aligned(19.3,Boats.toWorld(boat,15,26,-35,0)))
boat=nil
assert(not s:aligned(19.3,0,0,0))
pose("0,0,0,0,0,0,0,0,Other,0,0,0,0")
assert(not s:aligned(19.2,0,0,0))
pose("bad")
assert(not s:aligned(19.1,0,0,0))

-- No new assignment to a lagging actor. Once it catches up, ordinary
-- hostility, proximity, visibility and target withdrawal still work.
local npc,ctl,ai,class,attractor=obj(11),obj(12),obj(13),obj(14),obj(15)
function class:GetFName()return {ToString=function() return "BP_FirstPersonCharacter_C" end} end
function other:GetClass()return class end
me.GetClass=other.GetClass
me.VoyageSwarmAttractor=attractor
attractor.Enabled,attractor.Multiplier,c.Multiplier=true,1,1
function attractor:GetOwner()return me end
function npc:GetWorld()return world end
function npc:GetFullName()return "NPC" end
function npc:GetClass()return self end
function npc:GetFName()return {ToString=function()return "NPC" end} end
function npc:GetController()return ctl end
function npc:GetComponentByClass()return ai end
function ai:GetOwner()return npc end
function ai:IsAggressiveTowards()return 1 end
function ctl:GetWorld()return world end
function ctl:IsA()return true end
function ctl:CheckAggroTargetValidity()return true end
function ctl:LineOfSightTo()return true end
function ctl:GetFocusActor()end
function ctl:SetCurrentTarget(a)self.CurrentTarget=a end
function StaticFindObject()return class end
function FindAllOf()return {npc} end
ctl.Pawn,ctl.TargetGiveUpDistance=npc,1500
npc.x=180
local far="790,0,0,0,0,0,0,0"
local near="10,0,0,0,0,0,0,0"
s:pose(24,far)
s:tick(24,world,me,other,true,true)
assert(not ctl.CurrentTarget)
s:follow(npc,me,other,world,24,"H")
assert(not ctl.CurrentTarget)
s:pose(24.5,near)
s:tick(24.5,world,me,other,true,true)
assert(ctl.CurrentTarget==other and s:target(npc,me,other,world,24.5)=="C")
s:pose(24.6,far)
assert(not s:target(npc,me,other,world,24.6))
s:reset()
assert(not ctl.CurrentTarget)
print("PASS active, cached, rebound, replacement pose, moving, jumping, full deck and NPC guards")

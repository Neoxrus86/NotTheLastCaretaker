-- Real guest scheduling, movement writer and frame checks, synthetic UE objects.
local E,V=require("enemy_sync"),require("swarm_view")
local night="DA_SwarmTemplate_Night"
local function obj(n) return {IsValid=function()return true end,GetAddress=function()return n end} end
local w,h,pawn,typ=obj(1),obj(8),obj(3),obj(4)
function h:GetWorld() return w end
function h:GetFullName() return "World.Swarm" end
function h:IsActorBeingDestroyed() return false end
function pawn:GetWorld()return w end
function pawn:K2_GetActorLocation() return {X=self.x,Y=0,Z=0} end
function typ:GetFName()return {ToString=function()return night end} end
function FindAllOf()return {h} end
local slot="8/0"
local function pt(x)return {x=x,y=0,z=0,kind=night} end
local function check(initial,after,expire,expect,dx)
  local u={SwarmTemplate=typ,Location={X=0,Y=0,Z=0},Velocity={X=0,Y=0,Z=0},bSleeping=false}
  h.ActiveParticles,h.Particles,h.FreeParticles,h.UnloadedParticles={0},{u},{},{}
  local v=V.new(function()end)
  local now=10
  local e=E.new({shared=true,motion=true,playback=true,nightSpawn=true,lifetime=true,
    now=function()return now end,send=function()error("unexpected message")end,log=function()end},v)
  pawn.x=-initial
  local life=assert(v:scan(w,pawn,h,now-.1,true)).members[slot].life
  local a={slot=slot,stamp=life,life=life,count=6,at=now-.1,seq=8,prev=pt(0)}
  e.links[1],e.stamped[1],e.reserved[slot],e.births[1]=a,life,life,{at=now-.3,status="bound"}
  local function scan()
    local obs=assert(v:scan(w,pawn,h,now,true))
    e.origin,e.mate,e.stats,e.readyAt,e.atB=obs.origin,pt(1500),obs,now,now
    e.motion={ready=now,lead=.05}
    local x=dx or 0
    e.remote[1]={p=pt(x),seq=a.seq+1,t=now,previous=pt(x),motion={base=now-.1,ms=100,v=pt(-150)}}
    e:follow(now,obs,{{slot=slot,p=obs.members[slot],d=pawn.x^2}})
    assert(e.links[1]==a)
  end
  scan()
  if expire then
    -- Keep the same life alive while beyond the corridor.
    for i=1,26 do pawn.x=-610;now=now+.1;scan() end
  end
  u.Location.X,u.Velocity.X,u.bSleeping=0,0,false
  pawn.x=-after
  now=now+.1
  local drives=e.driven
  scan()
  now=now+.015
  e:frame(now,w,pawn)
  if OBSERVE then
    print("initial",initial,"current",after,"sleep",u.bSleeping,"velocity",u.Velocity.X)
  elseif expect=="coast" then
    assert(not e.play and e.driven==drives+1 and not u.bSleeping and u.Velocity.X<0)
    assert(math.abs(u.Location.X)<=76 and math.abs(u.Velocity.X)<=600)
  elseif expect=="frame" then
    assert(e.play and e.play[1]==a and e.driven==drives and u.bSleeping and u.Velocity.X==0)
  elseif expect=="guard" then
    assert(not e.play and e.driven==drives and not u.bSleeping)
  end
  assert(not next(e.claims) and not next(e.removing) and e.removed==0)
end
check(115,330,false,"coast")
check(180,420,false,"coast")
check(195,330,false,"frame")
check(170,440,false,"frame")
check(115,330,true,"frame")
check(115,227,false,"guard")
check(115,315,false,"guard",-120)
if not OBSERVE then print("PASS near return, first approach, expiry, clearance and frame playback") end

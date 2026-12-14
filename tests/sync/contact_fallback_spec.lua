-- Exercise the ordinary steering path after the motion path declines a sample.
-- Engine objects are tables. The guest, scan, movement writer and gates are real Lua.
local E,V,M=require("enemy_sync"),require("swarm_view"),require("swarm_motion")
local night="DA_SwarmTemplate_Night"
local function obj(id)
  return {IsValid=function() return true end,GetAddress=function() return id end}
end
local function pt(x,y,z) return {x=x,y=y or 0,z=z or 0} end
local w,h,pawn,typ=obj(1),obj(2),obj(3),obj(4)
function h:GetWorld() return w end
function h:GetFullName() return "World.Swarm" end
function h:IsActorBeingDestroyed() return false end
function pawn:GetWorld() return w end
function pawn:K2_GetActorLocation() return {X=0,Y=0,Z=0} end
function typ:GetFName() return {ToString=function() return night end} end
function FindAllOf() return {h} end
h.ActiveParticles,h.FreeParticles,h.UnloadedParticles={0},{},{}
local t=50
local function check(label,x,target,y,other,expected,mode,previous)
  local u={SwarmTemplate=typ,Location={X=x,Y=y,Z=0},Velocity={X=8,Y=9,Z=10},bSleeping=false}
  h.Particles={u}
  local view=V.new(function() end)
  local obs=assert(view:scan(w,pawn,h,t,true))
  local slot="2/0"
  local p=assert(obs.members[slot])
  local c=E.new({nightSpawn=true,lifetime=true,motion=true,shared=true,playback=true,
    now=function() return t end,log=function() end,send=function() error("unexpected message") end},view)
  c.mate=other and pt(other)
  c.stats,c.readyAt,c.origin=obs,t,obs.origin
  c.motion={ready=t,lead=.05}
  local r={t=t,p=pt(target,y),previous=pt(previous or target,y),seq=6}
  r.p.kind=night
  if mode=="fast" then
    r.motion={base=t-.1,ms=100,v=pt(0)}
    assert(not M.target(c.motion,t,.1,p,r,obs.origin,c.mate),label)
  end
  c.remote[1]=r
  local a={slot=slot,life=p.life,prev=pt(x,y),at=t-.1,count=6,seq=5}
  c.links[1]=a
  if mode~="unverified" then
    a.stamp=p.life
    c.stamped[1],c.reserved[slot],c.births[1]=p.life,p.life,{status="bound",at=t-.6}
  end
  c:follow(t,obs,{{slot=slot,p=p,d=x*x+y*y}})
  local l,v=u.Location,u.Velocity
  local changed=l.X~=x or l.Y~=y or l.Z~=0 or v.X~=8 or v.Y~=9 or v.Z~=10
  assert(a.seq==6 and c.links[1]==a and not c.play and not u.bSleeping,label)
  if OBSERVE then print(label,l.X,v.X,c.moved) end
  if not OBSERVE then
    assert(changed==expected and c.moved==(expected and 1 or 0),
      ("%s location=%.1f velocity=%.1f"):format(label,l.X,v.X))
  end
end
check("guest crossing",260,-240,0,1500,false,"fast")
check("host avatar crossing",900,1400,0,1150,false,"fast")
check("close velocity only",120,-105,0,1400,false,"fast")
check("unstamped Night crossing",150,-150,0,1300,false,"unverified")
check("projected final point",310,180,0,1550,true,"ordinary",280)
check("missing avatar still protects guest",260,-240,0,nil,false)
check("tangent",260,-240,140,1500,false)
check("same path passes outside",260,-240,142,1500,true)
check("marked same side close",180,96,0,1100,true,"fast")
check("inside body",160,32,0,1100,false,"fast")
check("no near control if unverified",180,96,0,1100,false,"unverified")
check("same side distant",870,720,0,1560,true)
check("distant unverified",870,720,0,1560,true,"unverified")
if not OBSERVE then print("PASS Night fallback contact guards and distant steering") end

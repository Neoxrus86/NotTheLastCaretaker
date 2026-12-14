-- The actual host/guest parser, scheduling gates, path caps and native adapter.
-- A table stands in for an Unreal particle. No game runs in this suite.
local E,V,M=require("enemy_sync"),require("swarm_view"),require("swarm_motion")
local kind="DA_SwarmTemplate_Night"
local t,tx=1,{}
local function api()
  return {motion=true,playback=true,shared=true,nightSpawn=true,lifetime=true,now=function() return t end,
    send=function(...)
      local out={}
      for i,x in ipairs{...} do out[i]=tostring(x) end
      tx[#tx+1]=out
    end,log=function() end}
end
local function q(x,y,z) return {x=x,y=y or 0,z=z or 0} end
local function new(id)
  return {IsValid=function(o) return not o.invalid end,GetAddress=function() return id end}
end
local w,h,pawn,typ=new(1),new(11),new(12),new(17)
function pawn:K2_GetActorLocation() return {X=self.x or 0,Y=0,Z=0} end
function pawn:GetWorld() return w end
function h:GetWorld() return w end
function h:GetFullName() return "SwarmLab" end
function h:IsActorBeingDestroyed() return false end
function typ:GetFName() return {ToString=function() return kind end} end
function FindAllOf() return {h} end
local part={SwarmTemplate=typ,Location={X=701,Y=0,Z=0},Velocity={X=49,Y=0,Z=0},bSleeping=false}
h.ActiveParticles,h.FreeParticles,h.UnloadedParticles,h.Particles={0},{},{},{part}
local v=V.new(function() end)
local C=E.new(api(),v)
local H=E.new(api(),{})
H:reset(true)
local ep=H.epoch
local function send(to,op,seq,...)
  local row={"j",op,ep,tostring(seq)}
  for _,x in ipairs{...} do row[#row+1]=tostring(x) end
  return to:receive(row)
end
M.beat(H.motion,1,1)
H.seq=1
t=1.055
assert(send(C,"B",1,1,1,1,0,0,0) and tx[#tx][2]=="Y")
t=1.105
assert(H:receive(tx[#tx]) and tx[#tx][2]=="Z")
assert(not send(H,"Y",1))
assert(not send(H,"Y",2))
t=1.16
assert(C:receive(tx[#tx]) and not send(C,"Z",1,105))
assert(math.abs(C.motion.lead-.0525)<.0001)
local life={}
local a={id=5,p=q(700),t=t,life=life,birth=2}
a.p.kind=kind
H.seq=2
H:emit("S",a,q(99))
assert(#tx[#tx]==9 and C:receive(tx[#tx]))
a.reply="bound"
a.t=1.256;H.seq=3
a.p.x=710
H:emit("S",a,q(100))
assert(#tx[#tx]==13)
t=1.312
for _,tail in ipairs{{256,100,0},{256,"nan",0,0},{256,0,0,1201},{256,1200,1,0},
                       {-1,0,0,0},{3000,0,0,0},{256,1,0,0,0},{256,1e50,0,1}} do
  assert(not send(C,"S",3,5,kind,710,0,0,table.unpack(tail)))
end
assert(not send(C,"D",3,5,kind,710,0,0,256,0,0,0))
assert(not send(C,"S",3,5,"Different",710,0,0,256,0,0,0))
assert(C:receive(tx[#tx]) and not C:receive(tx[#tx]))
local r=C.remote[5]
local home,peer=q(0),q(1500)
local p,velocity=M.target(C.motion,t,.1,q(701),r,home,peer)
assert(p and math.abs(p.x-715.35)<.05 and velocity.x==100)
assert(not M.target(C.motion,t+.35,.1,q(701),r,home,peer))
assert(not M.target(C.motion,t,.1,q(700),r,q(490),peer))
assert(not M.target(C.motion,t,.1,q(700),r,home,q(860)))
assert(not M.target(C.motion,t,.1,q(200),r,q(455),peer))
assert(not M.target(C.motion,t,.1,q(700,0,190),r,home,peer))
assert(not M.target(C.motion,t,.33,q(701),r,home,peer))
assert(not M.target(C.motion,t,.1,q(161),r,home,peer))

local slot="11/0"
local obs=assert(v:scan(w,pawn,h,t,true))
local obj=assert(obs.members[slot])
local stamp=obj.life
assert(obj.velocity.x==49 and obs.clean and v:sameLife(slot,stamp))
C.origin,C.mate,C.readyAt=home,peer,t
C.links[5]={slot=slot,prev=q(700),at=t-.1,count=6,seq=2,life=stamp,stamp=stamp}
C.stamped[5],C.reserved[slot],C.births[5]=stamp,stamp,{status="bound",seq=2}
C:follow(t,obs,{{slot=slot,p=obj,d=701^2}})
assert(C.play and C.play[5] and part.Location.X==701)
t=t+.016
C:frame(t,w,pawn)
assert(part.bSleeping and C.frameMoves==1 and part.Location.X>710 and part.Location.X<=716.37)
part.bSleeping=false
local after=part.Location.X
local function blocked()
  t=t+.012
  C:frame(t,w,pawn)
  assert(not part.bSleeping and part.Location.X==after and C.frameMoves==1)
end
pawn.x=520;blocked();pawn.x=0
C.a.shared=false;blocked();C.a.shared=true
C.damage[slot]=t;blocked();C.damage[slot]=nil
C.dead[slot]={};blocked();C.dead[slot]=nil
C.reserved[slot]={};blocked();C.reserved[slot]=stamp
h.ActiveParticles={};blocked();h.ActiveParticles={0}
r.ended=t;blocked();r.ended=nil
v:spawnEvent(slot);blocked()
assert(not v:drive(slot,stamp,q(750),.04,q(20),peer,home))
t=t+.25
blocked()
C:reset(false)
assert(not C.play and not C.motion.ready and not C.motion.lead)
assert(not send(C,"Z",1,105) and not send(H,"Z",1,105))
local stale={}
M.beat(stale,8,10)
assert(not M.reply(stale,7,10.1,100) and not M.reply(stale,8,10.4,60))
assert(not M.encode(stale,10.45,q(50)))
assert(M.encode({start=0,ready=1},1.1,q(1201))==nil)
assert(M.encode({start=0,ready=1},1.1,q(0/0))==nil)
-- Both write modes enforce independent movement bounds even if the caller
-- supplies a fresh packet whose projected position is far from the slot.
for _,dt in ipairs{.004,.016,.033,.05,.08} do
  for d=-500,500,5 do
    local dest=q(1200+d)
    local z,u=M.step(q(1200),dest,dt,q(600,100),home,q(2400),true)
    assert(z and math.abs(z.x-1200)<=math.min(26,dt*960)+1e-6)
    assert(u.x==0 and u.y==0 and u.z==0)
    local q2,v2=M.step(q(1200),dest,math.max(dt,.05),q(1100),home,q(2400))
    assert(q2 and math.abs(q2.x-1200)<=76.0001 and math.abs(v2.x)<=600.001)
  end
end
print("Host path, echo, one-frame playback, identity, contact, overload and stale-data guards OK")

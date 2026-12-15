-- A ledge can cancel the replica's velocity every tick. Model that case
-- using the production publisher, receiver, solver and UE array adapter.
local E,V,M=require("enemy_sync"),require("swarm_view"),require("swarm_motion")
local night="DA_SwarmTemplate_Night"
local function obj(n)return {GetAddress=function()return n end,IsValid=function()return true end} end
local world,h,pawn,template=obj(1),obj(2),obj(3),obj(4)
function h:GetWorld()return world end
function h:GetFullName()return "SwarmLab" end
function h:IsActorBeingDestroyed()return false end
function template:GetFName()return {ToString=function()return night end}end
function pawn:K2_GetActorLocation()return self.loc end
function FindAllOf()return {h} end
local function at(x,y,z) return {x=x,y=y,z=z,kind=night} end
local function gap(l,p) return math.sqrt((l.X-p.x)^2+(l.Y-p.y)^2+(l.Z-p.z)^2) end
local function run(mode)
  local now=20
  local pos={X=1800,Y=0,Z=-330}
  local goal=at(1800,0,760)
  local dt,stride=.1,1
  local peer=at(-300,0,0)
  peer.actor,peer.owner,peer.reported=2,3,at(-300,0,0)
  pawn.loc={X=0,Y=0,Z=0}
  if mode=="horizontal" then pos.Y,pos.Z=-1800,0;goal=at(1800,1800,0) end
  if mode=="sparse" then dt,stride=.36,4;pos.X,goal.x=3500,3500 end
  if mode=="extreme" then goal.z=6200 end
  if mode=="through" then pawn.loc.X=1750 end
  if mode=="mate" then peer.x=1850 end
  if mode=="raw" then peer.reported.x=1820 end
  if mode=="tangent" then peer.x=1150 end
  if mode=="blocked" then peer.blockContact=true end
  if mode=="step" then dt=.49 end
  if mode=="skip" then stride=6 end
  if mode=="playback" then pos.Z=0;goal.z=36 end
  local u={Location=pos,Velocity={X=0,Y=0,Z=0},SwarmTemplate=template,bSleeping=mode=="sleep"}
  h.ActiveParticles,h.Particles,h.FreeParticles,h.UnloadedParticles={0},{u},{},{}
  local slot="2/0"
  local view=V.new(function()end)
  local life=view:scan(world,pawn,h,now,true).members[slot].life
  local recovered,starts=0,0
  local e=E.new({now=function()return now end,log=function(l)
      if l:find("drift recovered",1,true) then recovered=recovered+1 end
      if l:find("large drift",1,true) then starts=starts+1 end
    end,send=function()end,nightSpawn=true,lifetime=true,shared=mode~="independent",motion=true},view)
  e.epoch,e.seq,e.lastB,e.beat,e.atB,e.mate="1-2",40,40,1e6,now,peer
  e.stats={groups=1,unknown=mode=="bad-host" and 1 or 0}
  local link={slot=slot,life=life,stamp=life,at=now,count=20,seq=40,prev=at(pos.X,pos.Y,pos.Z)}
  if mode=="playback" then link.drift=now-.5 end
  e.links[8],e.stamped[8],e.reserved[slot],e.births[8]=link,life,life,{seq=15,status="bound",at=15}
  e.remote[8]={p=goal,t=now,seq=40,seen=10}
  if mode=="fault" then e.spawnFault=true end
  if mode=="damage" then e.damage[slot]=now end
  if mode=="young" then link.count=1 end
  local expected=mode=="vertical" or mode=="horizontal" or mode=="sparse"
  local maxStep=0
  for i=1,(expected and 84 or mode=="playback" and 1 or 5) do
    now=now+dt
    local seq=link.seq+stride
    e.lastB,e.atB=seq-1,now
    e.motion={start=now-.1,ready=now,lead=.055}
    if mode=="stale" then e.motion.ready=now-3.5 end
    if mode=="late" then e.motion.start=now-.42 end
    if mode=="old-heartbeat" then e.atB=now-3.3 end
    if mode=="owner" then peer.owner=peer.owner+1 end
    if mode=="identity" then e.reserved[slot]={} end
    local packet={"j","S",e.epoch,tostring(seq),"8",night,tostring(goal.x),tostring(goal.y),tostring(goal.z)}
    if mode~="untimed" then
      for _,x in ipairs({"100","0","0","0"}) do packet[#packet+1]=x end
    end
    assert(e:receive(packet),mode.." packet "..seq)
    local start=at(pos.X,pos.Y,pos.Z)
    u.Velocity={X=0,Y=0,Z=0} -- contact cancelled the preceding command
    local obs=view:scan(world,pawn,h,now,true)
    if mode=="unclean" then obs.clean=false end
    if mode=="reused" then view:spawnEvent(slot) end
    if mode=="stale-key" then h.ActiveParticles={} end
    e.origin=obs.origin
    e:follow(now,obs,{{slot=slot,p=obs.members[slot],d=2000^2}})
    h.ActiveParticles={0}
    local step=gap(pos,start)
    local v=u.Velocity
    maxStep=math.max(maxStep,step)
    assert(v.X*v.X+v.Y*v.Y+v.Z*v.Z<=600.0001^2 and step<=70.0001,mode)
    if i<3 and mode~="playback" then assert(step==0,mode) end
    if mode=="horizontal" and i<=5 then assert(step==0) end
    if mode=="playback" or gap(pos,goal)<180 and recovered>0 then break end
    if mode=="reused" or mode=="unclean" or mode=="identity" or mode=="young" then
      assert(not e.links[8],mode)
      break
    end
  end
  assert(e.removed==0 and not next(e.claims))
  return gap(pos,goal),maxStep,starts,recovered,e.approaches
end
-- Acceptance criteria
for _,mode in ipairs({"vertical","horizontal","sparse"}) do
  local remain,step,began,finished,corrections=run(mode)
  assert(remain<180 and step>0 and began==1 and finished==1 and corrections>=3,mode)
end
local _,step,_,recovered=run("playback")
assert(step>0 and recovered==1,"recovery counted on transfer to close playback")
for _,mode in ipairs({"through","mate","raw","blocked","tangent","extreme","untimed","stale","step","skip",
    "late","owner","identity","bad-host","old-heartbeat","independent","damage","sleep","reused",
    "young","stale-key","unclean","fault"})do
  local _,max=run(mode)
  assert(max==0,mode)
end
-- Do not increase the far update rate. A bound distant Night needs
-- timestamps without being eligible for ordinary close playback.
local t,sent=10,{}
local E1=E.new({now=function()return t end,log=function()end,motion=true,nightSpawn=true,lifetime=true,
    send=function(...)sent[#sent+1]={...}end,peer=function()end}, {})
E1:reset(true)
E1.seq,E1.beat,E1.mate=12,21,at(0,0,0)
E1.motion={start=9.9,ready=9.9}
local p=at(4500,10,0)
p.velocity,p.life=at(50,0,0),{}
local o={origin=at(0,0,0),members={k=p},active=1,unknown=0,clean=true,groups=1}
local rows={{slot="k",p=p,d=4500^2}}
E1.localIds.k={id=1,p=p,seen=11,t=t-.1,birth=3,life=p.life,reply="bound"}
for i=1,6 do E1:publish(t,o,rows,{});t=t+.1 end
assert(#sent==2 and #sent[1]==13 and #sent[2]==13 and sent[1][2]=="S" and sent[2][4]-sent[1][4]==4)
assert(not M.approach(at(700,0,0),at(2000,0,0),.1,at(0,0,0),at(0,0,0)))
local raw=at(-300,0,0)
raw.reported=at(-300,0,0)
assert(not M.approach(at(700,0,0),at(2000,0,0),0/0,at(0,0,0),raw))
print("PASS sustained vertical, lateral and sparse recovery, safety radius, cadence, 23 exclusions")

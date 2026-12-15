-- Timed host S, guest observations and the real adapter. The mock engine
-- cancels native motion without changing the active key or the lifetime.
local E,V,M=require("enemy_sync"),require("swarm_view"),require("swarm_motion")
local night="DA_SwarmTemplate_Night"
local function object(id)
  return {IsValid=function()return true end,GetAddress=function()return id end}
end
local world,h,pawn,asset=object(1),object(2),object(3),object(4)
function pawn:GetWorld()return world end
function h:GetWorld()return world end
function h:GetFullName()return "Lab" end
function h:IsActorBeingDestroyed()return false end
function asset:GetFName()return {ToString=function()return night end}end
function pawn:K2_GetActorLocation()return self.loc end
function FindAllOf()return {h}end
local function point(x,z)return {x=x,y=0,z=z or 0,kind=night}end
local function peer()
  local p=point(-380)
  p.actor,p.owner,p.reported=5,6,point(-380)
  return p
end
local function run(mode,near,far)
  local t,p,live,calls=20,peer(),peer(),0
  local v=V.new(function()end)
  local e=E.new({now=function()return t end,send=function()end,log=function()end,
      nightSpawn=true,lifetime=true,motion=true,playback=true,shared=true,
      peer=function()
        calls=calls+1
        if mode=="throw" then error("remote gone") end
        return live
      end},v)
  e.epoch,e.seq,e.lastB,e.beat,e.atB,e.mate="2-3",40,40,1e6,t,p
  e.stats={groups=1,unknown=0}
  pawn.loc={X=0,Y=0,Z=0}
  h.ActiveParticles,h.Particles,h.FreeParticles,h.UnloadedParticles={},{},{},{}
  local goals={}
  for i=1,near+far do
    local close=i<=near
    local x=close and (310+i*12) or (1600+10*i)
    local l={X=x,Y=0,Z=close and 0 or -500}
    h.ActiveParticles[i]=i-1
    h.Particles[i]={Location=l,Velocity={X=0,Y=0,Z=0},SwarmTemplate=asset,bSleeping=false}
    goals[i]=point(close and x+40 or x,close and 0 or 600)
  end
  local initial=v:scan(world,pawn,h,t,true)
  for i,g in ipairs(goals) do
    local k="2/"..(i-1)
    local m=initial.members[k]
    e.links[i]={slot=k,prev=point(m.x,m.z),at=t,count=20,seq=40,stamp=m.life,life=m.life}
    e.stamped[i],e.reserved[k],e.births[i]=m.life,m.life,{status="bound",seq=12,at=17}
    e.remote[i]={p=g,t=t,seq=40,seen=10}
  end
  local function observe(seq)
    t=t+.15
    e.lastB,e.atB,e.readyAt=seq-1,t,t
    e.motion={start=t-.1,ready=t,lead=.06}
    local obs=assert(v:scan(world,pawn,h,t,true))
    local rows={}
    e.origin=obs.origin
    for i,g in ipairs(goals) do
      assert(e:receive({"j","S",e.epoch,tostring(seq),tostring(i),night,tostring(g.x),"0",tostring(g.z),"100","0","0","0"}))
      local k="2/"..(i-1)
      local m=obs.members[k]
      rows[i]={slot=k,p=m,d=m.x^2+m.z^2}
    end
    e:follow(t,obs,rows)
  end
  for j=41,43 do observe(j) end
  local i,k,u=near+1,"2/"..near,h.Particles[near+1]
  assert(e.approaches==far and u.Location.Z==-430 and not u.bSleeping)
  local count,returns=0,0
  for id,a in pairs(e.play or {}) do
    count=count+1
    if a.frameReach then returns=returns+1;assert(id>near) end
  end
  assert(count<=16 and returns==math.min(4,far,math.max(0,16-near)))
  for id=1,math.min(near,16) do assert(e.play[id] and not e.play[id].frameReach) end
  if mode=="overload" then
    e.playAt=t-.01
    t=t+.095
    e:frame(t,world,pawn)
    assert(not e.advanceFrames or e.advanceFrames==0)
    assert(e.slowUntil and e.slowUntil>t)
    local j=e.driven
    observe(44)
    assert(not e.play and not e.playAt and e.driven>j)
    for n=45,48 do observe(n) end
    assert(e.play and e.play[1])
    e:reset(false)
    assert(not e.play and not e.slowUntil)
    return
  end
  if mode=="native" then u.Location.Z=u.Location.Z+24 end
  if mode=="lateral" then u.Location.Y=120 end
  if mode=="backward" then u.Location.Z=-495 end
  if mode=="sleeping" then u.bSleeping=true end
  if mode=="reused" then v:spawnEvent(k) end
  if mode=="missing" then h.ActiveParticles={} end
  if mode=="owner" then live.owner=19 end
  if mode=="actor" then live.actor=20 end
  if mode=="bad" then live=12 end
  if mode=="no-raw" then live.reported=nil end
  if mode=="blocked" then live.blockContact=true end
  if mode=="raw" then live.reported.x=1600 end
  if mode=="close" then live.x=1600 end
  if mode=="pawn" then pawn.loc.X=1800 end
  if mode=="stale" then e.remote[i].t=t-.2 end
  if mode=="unknown" then e.stats.unknown=1 end
  if mode=="groups" then e.stats.groups=2 end
  if mode=="stamp" then e.reserved[k]={} end
  if mode=="damage" then e.damage[k]=t end
  if mode=="death" then e.dead[k]={} end
  if mode=="end" then e.remote[i].ended=t end
  if mode=="off" then e.a.shared=false end
  if mode=="jump" then e.remote[i].seq=44 end
  local before=u.Location.Z
  u.Velocity={X=3,Y=41,Z=0}
  e.playAt=t
  t=t+.04
  e:frame(t,world,pawn)
  local moved=u.Location.Z-before
  if mode=="crowd" or mode=="normal" then
    assert(e.advanceFrames==returns and calls==(returns>0 and 1 or 0))
    assert(e.frameMoves==math.min(near,16))
    assert(math.abs(moved-(returns>0 and 24 or 0))<.0001)
    if mode=="normal" then
      e:frame(t,world,pawn)
      assert(e.advanceFrames==1,"same timestamp cannot repeat")
      t=t+.06
      e:frame(t,world,pawn)
      assert(e.advanceFrames==2 and math.abs(u.Location.Z-before-50)<.001)
    end
  else
    assert(e.advanceFrames==0 and moved==0,mode)
  end
  assert(u.Velocity.X==3 and u.Velocity.Y==41 and u.Velocity.Z==0 and u.bSleeping==(mode=="sleeping"))
  assert(not next(e.claims) and e.removed==0)
end
run("normal",0,1)
for _,n in ipairs({0,2,12,14,15,16,19}) do run("crowd",n,8) end
run("overload",1,1)
for _,mode in ipairs({"native","lateral","backward","sleeping","reused","missing","owner","actor",
    "bad","no-raw","blocked","raw","close","pawn","stale","unknown","groups","stamp","damage",
    "death","end","off","jump","throw"})do run(mode,0,1) end
local home,p,from,dest=point(0),peer(),point(1200),point(2400)
local at=M.shortfall(point(1270),dest,.07,home,p,from,.15,.02)
assert(at and math.abs(at.x-1282)<.001,"first tick bounded by elapsed interval")
for _,cut in ipairs({0,.0001,.17,.9,0/0}) do
  assert(not M.shortfall(point(1270),dest,.03,home,p,from,.15,cut))
end
assert(not M.shortfall(point(1270),dest,.03,point(550),p,from,.15,.04),"original route must clear player")
assert(not M.shortfall(point(1270),point(1850),.03,home,p,from,.15,.04),"stop when gap drops below 6 m")
print("PASS bounded return after native shortfall, nearest 16, low rate fallback and 24 guards")

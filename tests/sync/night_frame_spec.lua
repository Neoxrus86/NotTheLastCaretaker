-- The real frame adapter with ordinary Lua tables. No native code or transport.
local E,V,N,D=require("enemy_sync"),require("swarm_view"),require("night_diag"),require("coop_diag")
local kind="DA_SwarmTemplate_Night"
local function point(x) return {x=x,y=0,z=0,kind=kind} end
local function mock(id)
  return {IsValid=function()return true end,GetAddress=function()return id end}
end
local function run(mode)
  local result={}
  D.sample=function(scope,k,n)
    if scope~="night" or k:sub(1,5)~="step_" then return end
    assert(not result[k] and (n==0 or n==1))
    result[k]=n
  end
  D.add=function(_,k)assert(k~="diag_guard")end
  local w,pawn,h,typ=mock(1),mock(2),mock(3),mock(4)
  function pawn:K2_GetActorLocation()return {X=0,Y=0,Z=0}end
  function pawn:GetWorld()return w end
  function h:GetWorld()return w end
  function h:GetFullName()return "swarm"end
  function h:IsActorBeingDestroyed()return false end
  function typ:GetFName()return {ToString=function()return kind end}end
  function FindAllOf()return {h}end
  local loc={X=570,Y=0,Z=0}
  local reads=0
  local particle=setmetatable({SwarmTemplate=typ,Velocity={X=0,Y=0,Z=0},bSleeping=false},
    {__index=function(_,k)
       if k=="Location" then reads=reads+1;return loc end
     end})
  h.ActiveParticles,h.FreeParticles,h.UnloadedParticles,h.Particles={0},{},{},{particle}
  local v=V.new(function()end)
  local c=E.new({motion=true,playback=true,shared=true,nightSpawn=true,lifetime=true,
          now=function()return 1 end,send=function()error("network")end,log=function()end},v)
  local obs=assert(v:scan(w,pawn,h,1,true))
  local slot="3/0"
  local p=assert(obs.members[slot])
  local life=p.life
  local a={slot=slot,prev=point(570),at=1,count=20,seq=10,life=life,stamp=life,frameStep=.125}
  local r={p=point(800),previous=point(780),seq=10,t=1,motion={base=.9,ms=100,v=point(420)}}
  c.play,c.remote[5],c.links[5]={[5]=a},r,a
  c.stamped[5],c.reserved[slot],c.births[5]=life,life,{status="bound",seq=2}
  c.host,c.epoch,c.seq,c.atB,c.readyAt=false,"1-2",10,1,1
  c.motion={start=.9,ready=1,lead=.055}
  c.origin,c.mate=point(0),point(-1600)
  c.mate.actor,c.mate.owner,c.mate.reported=5,6,point(-1600)
  c.stats={groups=1,unknown=0}
  if mode=="near" then c.mate.reported=point(350) end
  if mode=="old" then c.motion.lead=.21 end
  if mode=="young" then a.count=3 end
  if mode=="host" then c.host=true end
  N.scan(c,1,obs,{{slot=slot,p=p,d=570^2}})
  if mode=="near" or mode=="old" or mode=="host" or mode=="young" then
    assert(not c.frameNote and not next(result))
    return
  end
  assert(c.frameNote and v.refs[slot].frameNote==c.frameNote)
  reads=0
  c:frame(1.016,w,pawn)
  assert(reads==2 and c.frameMoves==1 and loc.X>585 and loc.X<586)
  local first=loc.X
  if mode=="intervening" then
    -- A separate ordinary call before the next measured frame invalidates it.
    assert(v:drive(slot,life,point(800),.016,point(420),c.mate,c.origin))
  elseif mode=="duplicate" then
    assert(v:drive(slot,life,point(800),.016,point(420),c.mate,c.origin,c.frameNote))
  elseif mode=="return" or mode=="later" then loc.X=570
  elseif mode=="middle" then loc.X=577
  elseif mode=="swapped" then v.refs[slot].idx=2
  elseif mode=="missing" then
    c.readyAt=nil
    c:frame(1.028,w,pawn)
    c.readyAt=1
  elseif mode=="birth" then c.births[5].seq=3
  elseif mode=="lost" then c.damage[slot]=1
  elseif mode=="reused" then c.reserved[slot]={}
  elseif mode=="actor" then c.mate.actor=77
  elseif mode=="group" then c.stats.groups=2
  elseif mode=="block" then c.mate.blockContact=true
  elseif mode=="unavailable" then
    N.unavailable(c,1.04)
    assert(result.step_skip==0 and not c.frameNote)
    return
  elseif mode=="refused" then particle.Velocity={X="invalid"}
  elseif mode=="partial" then
    particle.Velocity=setmetatable({},{__index=function()return 0 end,
                                       __newindex=function()error("write denied")end})
  elseif mode=="late" then c.motion.ready=-4 end
  reads=0
  c:frame(1.055,w,pawn)
  if mode=="refused" then
    assert(reads==1 and loc.X==first and c.frameMoves==1)
    particle.Velocity={X=0,Y=0,Z=0}
  elseif mode=="partial" then
    assert(c.frameMoves==1 and loc.X>first)
    particle.Velocity={X=0,Y=0,Z=0}
  elseif mode=="normal" then assert(reads==2 and c.frameMoves==2 and loc.X>610) end
  if mode=="further" then c:frame(1.07,w,pawn) end
  local final=assert(v:scan(w,pawn,h,1.125,true))
  local seen=assert(final.members[slot])
  r.seq,r.t=11,1.125
  if mode=="return" then seen.x=570 end
  if mode=="no_gain" then r.p=point(880) end
  if mode=="jump" then r.seq=15 end
  if mode=="epoch" then c.epoch="3-4" end
  if mode=="death" then r.ended=true end
  if mode=="index" then v.refs[slot].idx=2 end
  if mode=="life" then seen.life={} end
  if mode=="dirty" then final.clean=false end
  N.finishStep(c,1.125,final)
  assert(not c.frameNote)
  if mode=="normal" or mode=="later" or mode=="middle" or mode=="no_gain"
      or mode=="return" or mode=="further" or mode=="refused" then
    local gain=(mode=="no_gain" or mode=="return") and 0 or 1
    assert(result.step_trial==(mode=="refused" and 0 or 1))
    assert(result[mode=="refused" and "step_alone" or "step_repeat"]==gain)
    assert(result[(mode=="return" or mode=="later") and "step_back"
             or mode=="middle" and "step_other" or "step_kept"]==gain)
    assert(not result.step_skip)
  else
    assert(result.step_skip==((mode=="intervening" or mode=="duplicate") and 1 or 0))
    assert(not result.step_trial)
  end
end
local modes={"normal","return","later","middle","refused","no_gain","further","swapped","index",
             "duplicate","intervening","missing","birth","lost","reused","actor","group","block",
             "unavailable","late","jump","epoch","death","life","dirty","young","near","old","host","partial"}
for _,name in ipairs(modes)do
  local ok,reason=pcall(run,name)
  assert(ok,name.." "..tostring(reason))
end
print("PASS sampled guest steps, observed inputs, subsequent retries, identity changes and skipped frames")

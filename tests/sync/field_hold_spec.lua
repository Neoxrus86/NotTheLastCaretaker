-- Exercise the real timer and weather adapters against controlled UE objects.
local Night,Field=require("night_watch"),require("weather_field")
local function silent()end
local idx,world=0,nil
local function make(kind)
 idx=idx+1
 local v={id=idx,w=world,kind=kind}
 function v:GetFullName()return self.kind end
 function v:GetFName()return {ToString=function()return self.kind end}end
 function v:GetClass()return self end
 function v:GetWorld()return self.w end
 function v:GetAddress()return self.id end
 function v:IsValid()return not self.destroyed end
 function v:IsActorBeingDestroyed()return false end
 function v:K2_DestroyActor()self.destroyed=true end
 function v:K2_GetActorLocation()return {X=self.x or 0,Y=0,Z=0}end
 return v
end
world=make("play")
local pawn,ws=make("pawn"),make("weather")
ws.WeatherVolumes={ForEach=silent}
local system,spawner=make("Kismet"),make("BP_Night_Swarm_Spawner_C")
local volume,default=make("VoyageWeatherVolumeActor"),make("DA_WeatherPreset_Default")
default.WaveProperties={{}}
function StaticFindObject(path)
 if path:find("Kismet")then return system end
 if path:find("WeatherVolume")then return volume end
 error("unexpected object lookup")
end
local function egg()
 local o=make("BP_Night_Water_Eggsack_C")
 o.SwarmTemplate=make("DA_SwarmTemplate_Night")
 return o
end
local eggs={}
function FindAllOf(k)
 if k=="VoyageWeatherPreset" then return {default} end
 if k==spawner.kind then return {spawner} end
 if k=="BP_Night_Water_Eggsack_C" then return eggs end
 error("unexpected enumeration")
end
function system:K2_IsTimerPaused(a)return a.paused end
function system:K2_TimerExists()return true end
function system:K2_IsTimerActive(a)return not a.paused end
function system:K2_GetTimerRemainingTime()return 14 end
function system:K2_PauseTimer(a)a.paused=true end
function system:K2_UnPauseTimer(a)a.paused=false end
function world:SpawnActor(c)
 local a=make(c.kind)
 a.Volume=make("component")
 a.Volume.Climate,a.Volume.Wind={},{}
 function a.Volume:GetOwner()return a end
 return a
end
local origin={x=0,y=0,z=0}
for _,why in ipairs({"resume","late","moved","another","epoch","offline","unknown","failure","partial","far","invalid","clock"})do
 local w=Night.new(silent)
 local e={epoch="one",atB=9,readyAt=10,stats={groups=1,unknown=0},origin=origin,mate=origin}
 local peer={t=10}
 eggs={egg(),egg()}
 eggs[2].paused=true
 w:tick(e,10,world,true,peer)
 assert(w.active and spawner.paused and eggs[1].paused and not w.owned[eggs[2].id])
 eggs[3]=egg()
 e.readyAt=11.81
 w:tick(e,11.81,world,true,peer) -- the previous monster scan may still have a mate
 assert(not w.active and spawner.paused and not eggs[3].paused)
 e.mate=nil
 e.readyAt=14.4
 w:tick(e,14.4,world,true,peer)
 assert(not w.active and spawner.paused and eggs[1].paused and not eggs[3].paused)
 local now=14.7
 if why=="resume" then
   e.atB,e.mate,peer.t=now,origin,now
 elseif why=="late" then now=15.21
 elseif why=="moved" then e.origin={x=221,y=0,z=0}
 elseif why=="epoch" then e.epoch="two"
 elseif why=="unknown" then e.stats.unknown=1
 elseif why=="failure" then e.spawnFault=true
 elseif why=="partial" then e.atB=14.6
 elseif why=="far" then e.mate={x=4100,y=0,z=0}
 elseif why=="invalid" then eggs[1].destroyed=true
 elseif why=="clock" then now=8.5 end
 e.readyAt=now
 w:tick(e,now,why=="another" and make("menu") or world,why~="offline",peer)
 if why=="resume" then
   assert(w.active and eggs[3].paused)
   w:reset()
 end
 assert(not spawner.paused and not eggs[3].paused and not next(w.owned) and eggs[2].paused,why)
end
-- Run in the same order as world_sync. A timed-out on-foot pose must be
-- unavailable to combat. Only the last timestamp survives for owned timers.
for _,why in ipairs({"resume","expire","disconnect","bad","reset","changed"}) do
 local peer=require("peer_presence").new(silent)
 local w=Night.new(silent)
 local e={epoch="one",atB=9,readyAt=10,stats={groups=1,unknown=0},origin=origin,mate=origin}
 local function advance(now,online)
   peer:tick(now,world,pawn,nil,false,online)
   e.readyAt=now
   w:tick(e,now,world,online,peer.last or peer.timerBeat)
 end
 local raw="0,0,0,0,0,0,0,0"
 eggs={egg()}
 peer:pose(10,raw)
 advance(10,true)
 assert(w.active and spawner.paused)
 e.mate=nil
 advance(11.84,true)
 assert(not peer.last and not w.active and spawner.paused,"pose expiry must not restart the generator")
 assert(peer.timerBeat.t==10 and not peer.timerBeat.x and not peer.timerBeat.still)
 advance(13.5,true)
 assert(not peer.last and spawner.paused)
 if why=="bad" then peer:pose(13.6,"bad")
 elseif why=="reset" then peer:reset()
 elseif why=="changed" then e.atB=13.6
 elseif why=="resume" then
    peer:pose(13.6,raw)
    e.atB,e.mate=13.6,origin
 end
 advance(why=="expire" and 15.21 or 13.65,why~="disconnect")
 if why=="resume" then
   assert(w.active and peer.last and not peer.timerBeat and spawner.paused)
   w:reset()
 end
 assert(not spawner.paused and not next(w.owned),why)
end
-- The host heartbeat can expire while the final deck pose is still valid.
-- Never roll a new clutch or refresh the old deadline during this gap.
for _,why in ipairs({"resume","pose-only","busy","unknown","lost","far","moved","timeout","offline"}) do
 local peer=require("peer_presence").new(silent)
 local watch=Night.new(silent)
 local e={epoch="one",atB=13.10,stats={groups=1,unknown=0},origin=origin,mate=origin}
 local function pose(t)peer:pose(t,"145,-16,12,90,0,0,0,15,BP_Boat_Barge_C,0,0,0,90")end
 local function step(now)
  peer:tick(now,world,pawn,nil,false,true)
  e.readyAt=now
  watch:tick(e,now,world,why~="offline" or now<16.5,peer.last or peer.timerBeat)
 end
 eggs={egg()}
 pose(13.10);step(13.10)
 pose(14.88);step(14.88);step(16.40)
 assert(watch.active and spawner.paused and eggs[1].paused)
 eggs[2]=egg()
 if why=="busy" then pose(16.50)
 elseif why=="unknown" then e.stats.unknown=1
 elseif why=="lost" then e.mate=nil
 elseif why=="far" then e.mate={x=4000,y=0,z=0}
 elseif why=="moved" then e.origin={x=221,y=0,z=0} end
 step(16.518)
 if why=="resume" or why=="timeout" or why=="pose-only" then
  assert(not watch.active and spawner.paused and eggs[1].paused and not eggs[2].paused,why)
  e.mate=nil
  step(16.74);step(17.09)
  assert(not peer.last and peer.timerBeat and not watch.active and spawner.paused)
  if why=="timeout" then step(20.09)
  else
   pose(17.78)
   e.mate=origin
   if why=="resume" then e.atB=17.78 end
   step(17.78)
   if why=="resume" then
    assert(watch.active and spawner.paused and eggs[2].paused)
    watch:reset()
   end
  end
 end
 assert(not spawner.paused and not eggs[1].paused and not eggs[2].paused and not next(watch.owned),why)
end
-- Following a stall, pose and heartbeat can both arrive one frame before
-- the next 5 Hz enemy scan observes the avatar. Do not briefly unpause.
for _,why in ipairs({"restore","timeout","far","invalid","change"}) do
 local w=Night.new(silent)
 local e={epoch="one",atB=9,readyAt=10,stats={groups=1,unknown=0},origin=origin,mate=origin}
 eggs={egg()}
 w:tick(e,10,world,true,{t=10})
 e.mate,e.readyAt=nil,12.8
 w:tick(e,12.82,world,true,{t=10})
 local peer={t=12.91,x=0,y=0,z=0}
 e.atB=12.91
 w:tick(e,12.92,world,true,peer)
 assert(spawner.paused and not w.active and eggs[1].paused,"valid pose precedes local scan")
 if why=="restore" then
   e.mate=origin
 elseif why=="far" then peer.x=7000
 elseif why=="invalid" then peer.x=nil
 elseif why=="change" then e.epoch="other" end
 e.readyAt=why=="timeout" and 13.36 or 13.06
 peer.t=e.readyAt
 w:tick(e,e.readyAt,world,true,peer)
 if why=="restore" then
   assert(w.active and spawner.paused)
   w:reset()
 end
 assert(not spawner.paused and not next(w.owned),why)
end
for _,why in ipairs({"resume","late","moving","lost","offline","partial","replaced","newpawn","invalid","bad"})do
 local field=Field.new(silent)
 local sky={ws=ws,last={at=9.94,v={20,12,16,20,.4,.01,.1,12,21}}}
 field.info={at=10,layers={}}
 pawn.x=0
 field:tick(10,world,pawn,"C",true,silent,sky)
 local air,base=field.created.air.a,field.created.base.a
 local v=air.Volume
 assert(field.still and v.Climate.Temperature==16 and base.Volume.WeatherMask==32)
 v.Modified=false
 field:tick(11.5,world,pawn,"C",true,silent,sky)
 assert(not v.Modified and field.still.held)
 sky.last=nil
 field:tick(13.9,world,pawn,"C",true,silent,sky)
 assert(not air.destroyed and not base.destroyed and not v.Modified)
 local now,who=14.4,pawn
 if why=="resume" then
  field.info={at=now,layers={}}
  sky.last={at=now,v={21,12,17,10,.4,.01,.1,12,21}}
 elseif why=="late" then now=15.15
 elseif why=="moving" then pawn.x=1100
 elseif why=="lost" then sky.ws=nil
 elseif why=="partial" then field.info={at=now,layers={}}
 elseif why=="replaced" then sky.ws=make("other")
 elseif why=="newpawn" then who=make("pawn")
 elseif why=="invalid" then base.destroyed=true
 elseif why=="bad" then sky.last={at=9.94,v={}} end
 field:tick(now,world,who,"C",why~="offline",silent,sky)
 if why=="resume" then
   assert(not air.destroyed and v.Modified and v.Climate.Temperature==17 and not field.still.held)
   field:reset()
 end
 assert(air.destroyed and base.destroyed and not field.still,why)
end
print("Short stalls retain verified layers and only owned timers, then resume or release")

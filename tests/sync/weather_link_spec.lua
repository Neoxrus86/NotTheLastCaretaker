-- Exercise real weather and bridge logic with local engine doubles.
local Sky,Field=require("weather_sync"),require("weather_field")
local function nop()end
local function yes()return true end
local serial,w=0,nil
local function obj(kind)
 serial=serial+1
 local a={id=serial,kind=kind}
 function a:GetFullName()return self.kind end
 function a:GetFName()return {ToString=function()return self.kind end}end
 function a:GetAddress()return self.id end
 function a:GetWorld()return w end
 function a:GetClass()return self end
 function a:IsValid()return not self.gone end
 function a:K2_GetActorLocation()return {X=0,Y=0,Z=0} end
 function a:K2_DestroyActor()self.gone=true end
 function a:IsActorBeingDestroyed()return false end
 return a
end
w=obj("play")
local player,ws=obj("pawn"),obj("BP_VoyageWeatherSubsystem_C")
local ocean=obj("DA_WeatherPreset_Default")
ocean.WaveProperties={{}}
local volume=obj("VoyageWeatherVolumeActor")
function w:SpawnActor(cls)
 local a=obj(cls.kind)
 a.Volume=obj("component")
 a.Volume.Climate,a.Volume.Wind={},{}
 function a.Volume:GetOwner()return a end
 return a
end
local old=FindAllOf
local original=StaticFindObject
function StaticFindObject(path)
 if path=="/Script/Voyage.VoyageWeatherVolumeActor" then return volume end
end
function FindAllOf(cls)
 if cls==ws.kind then return {ws} end
 if cls=="VoyageWeatherPreset" then return {ocean} end
 return {}
end
ws.GetWeather=function()return false end
ws.WeatherVolumes={ForEach=nop}
ws.CurrentClimate={MaxTemp=23,MinTemp=10,Temperature=18,Precipitation=0,Thunder=0,CloudCoverage=.5,FogDensity=0}
ws.CurrentWind={Direction=90,SpeedInKm=4}
local clock,now=os.clock,0
os.clock=function()return now end
local W,Net={},{}
local world,pawn=w,player
local skySync
local function try(fn,...)
 local ok,r=pcall(fn,...)
 if ok then return r end
end
local count,calls,spawn=0,0,0
local oldSpawn=w.SpawnActor
function w:SpawnActor(...)
 spawn=spawn+1
 return oldSpawn(self,...)
end
local function send() calls=calls+1 end
local function ok(cond,msg)assert(cond,msg); count=count+1 end
local Wind=require('wave_clock')
-- Load only the actual weather bridge, with native objects replaced.
local home=... or "candidate"
local stream=assert(io.open(home.."/world_sync.lua","rb"))
local source=stream:read("*a")
stream:close()
local adapter=assert(source:match("(function W%.weatherExpiry%(.+)local floaters, floatNext"))
assert(source:find("W.weatherReset(true)",1,true))
assert(source:find("W.weatherExpiry(lastFrame)",1,true))
assert(source:find("W.weatherExpiry(os.clock())",1,true))
assert(source:find("W.send,skySync,W.peer4.last,Net)",1,true))
local env=setmetatable({W=W,try=try,os=os},{__index=function(_,k)
 if k=="Net" then return Net end
 if k=="skySync" then return skySync end
 if k=="world" then return world end
 if k=="pawn" then return pawn end
 error("unknown adapter key")
end})
assert(load(adapter,"weather bridge","t",env))()
local field,air,base,initialCalls,initialSpawn
local function draw(t,seq,only)
 now=t
 if seq and only~="waves" then
  skySync:receive({"-","-","23,10,"..(seq==14 and "13" or "17")..",12,0,.51,0,10,18",tostring(seq)},"C")
 end
 if seq and only~="air" then
  field:receive({"field",tostring(seq),"-","0"},"C",now)
 end
 skySync:tick(now,w,"C",true,send)
 field:tick(now,w,pawn,"C",true,send,skySync,nil,Net)
end
local function setup()
 world,pawn=w,obj("pawn")
 Net={role="C",connected=true,state="READY",worldId="one"}
 skySync=Sky.new(nop)
 field=Field.new(nop)
 W.field5=field; W.water5=Wind.new(nop)
 draw(10,14)
 air=field.created.air.a; base=field.created.base.a
 ok(field.still and field.still.airSeq==14 and field.still.waveSeq==14)
 ok(air.Volume.Climate.Temperature==13)
 initialCalls,initialSpawn=calls,spawn
end
local function pause(ts)
 now=ts; Net.state="PAUSED";Net.connected=false
 W.weatherReset(true)
end
local function idle(ts)
 now=ts
 W.weatherExpiry(now)
 ok(calls==initialCalls and spawn==initialSpawn,"emitted offline")
end
local function retained()
 ok(field.interrupted and not air.gone and not base.gone and field.created.air.a==air and field.created.base.a==base,"dropped held pair")
 ok(air.Volume.Climate.Temperature==13,"old layer changed")
end
local function released()
 ok(not field.interrupted and air.gone and base.gone and not next(field.created),"failed cleanup")
end
local function online(ts)
 now=ts; Net.state="READY";Net.connected=true
 W.weatherReset(true)
 ok(not field.info and not field.still and field.lastSeq==0 and not skySync.last and not skySync.pending,"session retained inputs")
end
-- Observed offline durations on C in trials 27 to 29, plus both delivery orders.
for _,seconds in ipairs({3.274,2.775,3.143,3.087,2.771,2.720,2.743,3.258})do
 for _,order in ipairs({"all","air","waves"})do
  setup();pause(10.3);retained()
  for t=10.4,10.3+seconds,.1 do idle(t);retained() end
  online(10.3+seconds);retained()
  draw(now+.01,nil);retained()
  draw(now+.15,1,order)
  if order~="all" then retained();draw(now+.15,1,order=="air" and "waves" or "air") end
  ok(not field.interrupted and field.still and field.still.airSeq==1 and field.still.waveSeq==1)
  ok(air.Volume.Climate.Temperature==17 and not base.gone and spawn==initialSpawn,"respawned on recovery")
  W.weatherReset();released()
 end
end
for _,change in ipairs({
 function()Net.blocked=true end,
 function()Net.state="WAITING" end,
 function()Net.loading=true end,
 function()Net.role="H" end,
 function()Net.worldId="two" end,
 function()Net.worldId=nil end,
 function()world=obj('world2') end,
 function()pawn=obj('other') end,
 function()pawn=nil end,
 function()pawn.gone=true end,
 function()pawn.IsActorBeingDestroyed=yes end,
 function()pawn.K2_GetActorLocation=function()return {X=1000,Y=0,Z=0} end end,
 function()field.interrupted.pair.ws=0 end,
 function()pawn.K2_GetActorLocation=function()error("lost")end end
})do
 setup();pause(10.4);retained()
 change();idle(10.65);released()
end
setup();pause(10.4);base.Volume.GetOwner=function()return air end
idle(10.8)
ok(not field.interrupted and not base.gone and air.gone,"touched object after ownership changed")
setup();pause(10.3);idle(15.19);retained();idle(15.21);released()
setup();pause(11.02);released()
setup();pause(9.95);released()
setup();pause(10.6);online(12.5);draw(12.6,1,"waves");retained()
draw(12.8,2,"waves");retained();draw(12.97,3,"waves");released()
setup();pause(10.3);online(14.6);draw(14.65,1,"air");retained()
pause(14.85);idle(15.09);retained();idle(15.21);released()
setup();pause(10.4);online(12.6);draw(12.62,1,"waves")
skySync:receive({"-","-","23,10,15,12,0,.51,0","1"},"C")
draw(12.8,nil);released()
setup();pause(10.4);W.weatherReset();released()
setup();Net.role="H";pause(10.4);released()
setup();Net.worldId="two";pause(10.4);released()
setup();field.still=nil;pause(10.4);released()
setup();field.still.air=8.7;pause(10.4);released()
setup();field.still.wave=8.1;pause(10.4);released()
setup();field.still.air=9.7;pause(10.4);idle(14.91);released()
setup();field.still.wave=9.65;pause(10.4);idle(14.86);released()
setup();field.still.key=nil;pause(10.1);released()


-- Test exactly one pair of fixed-format messages across changes and failures.
local messages={}
local function capture(s)
 if s:match("^weather7 ")then messages[#messages+1]=s end
end
local function logged()
 messages={}
 setup()
 field.log=capture
end
local function expect(kind,ms)
 ok(#messages==2 and messages[1]=="weather7 hold begin",table.concat(messages,"/"))
 ok(messages[2]=="weather7 hold end result="..kind.." ms="..ms,table.concat(messages,"/"))
end
logged();pause(10.25);idle(11.50);retained();online(13.25)
draw(13.40,1,"air");retained();draw(13.55,1,"waves")
ok(not field.interrupted and not air.gone and not base.gone)
draw(13.75,2);W.weatherReset();W.weatherReset();expect("paired",3300)
logged();pause(10.5);idle(12);online(12.25);draw(12.3,nil)
pause(12.6);idle(14.1);idle(15.31);released();W.weatherReset();expect("released",4810)
logged();pause(10.1);Net.blocked=true;idle(10.28);released();expect("released",180)
logged();pause(10.1);now=10.25;W.weatherReset();W.weatherReset();expect("released",150)
logged();Net.role="H";pause(10.4);released();ok(#messages==0)
logged();pause(11.5);released();ok(#messages==0)
logged();field.still=nil;pause(10.4);released();ok(#messages==0)
logged();field.log=function(s)if s:match("^weather7 ")then error("test")end end
pause(10.2);retained();online(13.01);draw(13.22,1)
ok(not field.interrupted and not air.gone and not base.gone)
print("PASS one hold begin/end, times, no rejected attempts, logging failure")

-- Native references unavailable before, during or after a pause.
logged();skySync.ws=obj("other");pause(10.2);released();ok(#messages==0)
logged();skySync.ws.GetWorld=function()error("expired")end;pause(10.2);released()
ws.GetWorld=function()return w end
logged();pause(10.2);ok(field.interrupted.ws==nil)
online(12.8);skySync.ws=obj("other")
now=12.9;field:tick(now,w,pawn,"C",true,send,skySync,nil,Net);released()
expect("released",2700)
logged();pause(10.2);online(12.8)
pawn.GetWorld=function()error("invalid pawn")end
now=12.9;field:tick(now,w,pawn,"C",true,send,skySync,nil,Net);released()
expect("released",2700)
logged();pause(10.2);base.Volume.GetOwner=function()error("owner invalid")end
idle(10.4);ok(not field.interrupted and not next(field.created) and not base.gone and air.gone)
logged();pause(10.2);world.GetAddress=function()error("invalid world")end
idle(10.4);ok(not field.interrupted and not next(field.created))
os.clock,StaticFindObject,FindAllOf=clock,original,old
print("PASS link changes and stale native references, "..count.." checks")

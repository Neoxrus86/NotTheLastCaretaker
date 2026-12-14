-- Combined guest adapter regression. A resumed pair of packets can arrive
-- before the next scheduled sky poll, when the field poll is already due.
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
local function trial(pause,first,missing)
 local field,sky=Field.new(nop),Sky.new(nop)
 local function tick(t,feed,draw,only)
  now=t
  if feed and only~="field" then
   sky:receive({"-","-","23,10,"..(feed==1 and "13" or "17")..",12,0,.51,0,10,18",tostring(feed)},"C")
  end
  if feed and only~="air" then
   assert(field:receive({"field",tostring(feed),"-","0"},"C",now))
  end
  sky:tick(now,w,"C",true,nop)
  if draw then field:tick(now,w,player,"C",true,nop,sky) end
 end
 tick(10,1,true)
 local air,base=field.created.air.a,field.created.base.a
 assert(air.Volume.Climate.Temperature==13)
 tick(11.2,nil,true)
 tick(10+pause-.23,nil,true)
 tick(10+pause-.04,nil,false)
 assert(field.still.held and not sky.last and not air.gone and not base.gone)
 tick(10+pause,2,true,first)
 if first then
  assert(not air.gone and not base.gone and field.still.held,first)
  if missing then
   tick(10+pause+.17,3,true,first)
   if pause<5 then tick(10+pause+.34,4,true,first) end
   assert(base.gone and not field.still,"repeated partial updates extended a deadline")
   return
  end
  tick(10+pause+.17,2,true,first=="field" and "air" or "field")
 end
 assert(not air.gone and not base.gone and field.created.air.a==air and field.created.base.a==base)
 assert(air.Volume.Climate.Temperature==17 and not field.still.held)
 tick(10+pause+5.45,nil,true)
 assert(air.gone and base.gone)
end
for _,pause in ipairs({2.9,3.85})do
 trial(pause)
 for _,first in ipairs({"air","field"}) do
  trial(pause,first,false)
  trial(pause,first,true)
 end
end
trial(5.05,"field",true)
-- A small lead on the persistent clock must not freeze weather layers.
do
 local field,sky=Field.new(nop),Sky.new(nop)
 local a=obj("BP_PersistentWorldTime_C")
 sky.timer.actor=a
 for i=1,10 do
  now=20+i*.3
  a.WorldTime=100+now+.2
  local before=a.WorldTime
  sky:receive({"wt",tostring(i),tostring(100+now-.08),"350"},"C")
  sky:receive({"-","-","23,10,"..(10+i)..",12,0,.51,0,10,18",tostring(i)},"C")
  field:receive({"field",tostring(i),"-","0"},"C",now)
  sky:tick(now,w,"C",true,nop,nil,.08)
  field:tick(now,w,player,"C",true,nop,sky)
  assert(a.WorldTime==before and field.created.base and field.created.air.a.Volume.Climate.Temperature==10+i)
 end
end
os.clock,StaticFindObject,FindAllOf=clock,original,old
print("PASS weather with guest clock lead, staggered recovery and bounded partial updates")

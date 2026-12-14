-- Exercise the real weather adapter with simulated Unreal objects.
local Sky=require("weather_sync")
local function copy(o)
  if type(o) ~= "table" then return o end
  local r = {}
  for k,v in pairs(o) do r[k]=copy(v) end
  return r
end
local function obj(id, world, name)
  return {
    IsValid = function() return true end,
    GetFullName = function() return name or "active" end,
    GetWorld = function() return world end,
    GetAddress = function() return id end
  }
end
local world, menu = obj(1), obj(2)
world.PersistentLevel = obj(3, world)
local state = {
  Time = {TimeOfDay=9, Sunset=21, DayDuration=110, Sunrise=6},
  Climate = {MaxTemp=24, MinTemp=15, Temperature=20, Precipitation=0, Thunder=1, CloudCoverage=.25, FogDensity=0},
  Wind = {Direction=90, SpeedInKm=1},
  Waves = {NumWaves=16, Seed=0, Randomness=0, MinWavelength=521, MaxWavelength=6000, WavelengthFalloff=2,
    MinAmplitude=4, MaxAmplitude=80, AmplitudeFalloff=2, DirectionAngularSpreadDeg=1325, SmallWaveSteepness=.4,
    LargeWaveSteepness=.2, SteepnessFalloff=1}, untouched=1234
}
local rescans=0
local now, scans, writes = 1, 0, 0
local function context()
  local ls, ws = obj(4,world),obj(5,world)
  ls.state, ws.CurrentWorldState = copy(state), copy(state)
  ws.CurrentClimate, ws.CurrentWind = copy(state.Climate),copy(state.Wind)
  ls.GetLevel = function() return world.PersistentLevel end
  ls.GetWorldState = function(self) return copy(self.state) end
  ls.SetWorldState = function(self,s,delay)
    assert(delay == 0 and s.Time.DayDuration==110 and s.untouched==1234)
    self.state=copy(s)
    local fresh=copy(ws.CurrentWorldState)
    ws.CurrentWorldState=fresh
    writes=writes+1
  end
  return ls,ws
end
local hlevel, hws = context()
local glevel, gws = context()
local stale = obj(6,menu)
stale.CurrentWorldState = copy(state)
local bad = obj(7, world, "Class Default__Bad")
bad.CurrentWorldState = copy(state)
local level,ws = hlevel,hws
local find0,clock0 = FindAllOf,os.clock
os.clock = function() return now end
FindAllOf = function(n)
  if n=="BP_PersistentWorldTime_C" then rescans=rescans+1;return {} end
  scans = scans+1
  if n=="VoyageLevelScriptActor" then return {stale, bad, level} end
  if n=="BP_VoyageWeatherSubsystem_C" then return {bad, stale, ws} end
  if n=="VoyageWeatherSubsystem" then return {bad, stale, ws} end
  error(n)
end
local sent, acks, logs = {}, {}, {}
local function log(s) logs[#logs+1] = s end
local function hostsend(s) sent[#sent+1]=s end
local function sendack(s) acks[#acks+1]=s end
local function parse(s)
  local a={}
  for f in (s:sub(3).."\t"):gmatch("([^\t]*)\t") do a[#a+1]=f end
  return a
end
local H,G=Sky.new(log),Sky.new(log)
local function tickhost()
  level,ws=hlevel,hws
  H:tick(now,world,"H",true,hostsend)
end
local function tickguest()
  level,ws=glevel,gws
  G:tick(now,world,"C",true,sendack)
end
tickhost()
assert(H.ws==hws and H.level==hlevel)
G:reset()
glevel.state.Time.Sunset=21/24
glevel.state.Time.TimeOfDay=.099
glevel.state.Waves.Seed=1970347144
tickguest()
now=now+1
hlevel.state.Time.TimeOfDay = 23+47/60
hws.CurrentClimate.Precipitation = 5.483
hws.CurrentClimate.Temperature = 17
hws.CurrentWind.SpeedInKm = 18
tickhost()
local f=parse(sent[#sent])
assert(math.abs(tonumber(f[1])-23-47/60)<1e-4)
assert(f[3]:find("17.0000,5.4830",1,true) and f[3]:find("18.0000",1,true))
assert(hws.CurrentWorldState.Time.TimeOfDay==9 and writes==0)
glevel.state.Time.TimeOfDay=0.10
glevel.state.Time.Sunset = 21/24
G:receive(f,"C")
tickguest()
assert(math.abs(glevel.state.Time.TimeOfDay*24-tonumber(f[1]))<1e-6)
assert(gws.CurrentClimate.Precipitation==5.483 and gws.CurrentWind.SpeedInKm==18)
assert(glevel.state.Waves.Seed==1970347144 and writes==1 and #acks==0)
assert(glevel.state.Climate.Temperature==20 and gws.CurrentWorldState.Climate.Precipitation==0)
now=now+.5
gws.CurrentClimate.Precipitation=8.906
tickguest()
assert(#acks==1 and acks[1]:find("8.9060",1,true) and gws.CurrentClimate.Precipitation==5.483)
H:receive({"ack","1","1e300","9","-"},"H")
H:receive({"ack","2","1","9","-"},"H")
H:receive({"ack","1","1","9","bad"},"H")
assert(H.lastAck==nil)
H:receive(parse(acks[1]),"H")
assert(logs[#logs]:find("readback",1,true))
local logged=#logs
H:receive(parse(acks[1]),"H")
assert(#logs==logged)
print("Active world, direct climate and wind, preserved local waves, day fractions, delayed guest readback OK")
now=now+1
glevel.state.Time.TimeOfDay=0.29
G:receive(f,"C")
tickguest()
assert(writes==1)
print("Clock write cooldown OK")
now=now+4
gws.CurrentClimate.Precipitation=6
tickguest()
assert(gws.CurrentClimate.Precipitation==6)
tickhost()
local weatherOnly=parse(sent[#sent])
assert(weatherOnly[1]=="-" and weatherOnly[3]~="-")
G:receive(weatherOnly,"C")
now=now+.25
tickguest()
assert(writes==1 and gws.CurrentClimate.Precipitation==5.483)
now=now+1
hws.CurrentWind=nil
hws.CurrentClimate.Temperature=19
tickhost()
local partial=parse(sent[#sent])
assert(partial[1]=="-" and partial[3]:find("19.0000,5.4830",1,true))
gws.CurrentWind=nil
G:receive(partial,"C")
tickguest()
assert(gws.CurrentClimate.Temperature==19 and writes==1)
print("Missing wind, expired state, frozen time and climate-only safety OK")
for _, p in ipairs({{"1","21","2,4,,", "2"},{"1e309","21","-","3"},{"90","21","-","4"},{"1","21","-","@"},
  {"1","21","10000,-989,-4057,0,1,0,1", "2"},{"1","21","5,4,4,-1,0,0,0", "3"},
  {"1","21","-9223372036854775808,-1,-10,0,0,0,1", "3"},
  {"1","21","5,4,4,0,0,0,0,90,-1", "3"},{"1","inf","-", "4"},
  {"1","21","5,4,4,0,0,0,0,90,inf", "5"},{"1","21","5,4,4,0,0,0,0,90,4,13", "5"}}) do
  now=now+1
  G:receive(p,"C")
  assert(G.pending==nil)
  tickguest()
end
assert(writes==1)
H:reset()
assert(H.lastAck==nil)
G:receive(f,"C")
G:tick(now,world,"C",false,sendack)
now=now+1
tickguest()
assert(writes==1)
hws.CurrentWorldState.Time.Sunset=21/24
hws.CurrentWorldState.Time.TimeOfDay=0.999
tickhost()
now=now+1
hws.CurrentWorldState.Time.TimeOfDay=0.001
tickhost()
assert(tonumber(parse(sent[#sent])[1])==.024)
print("Invalid packets, disconnect, reset and midnight rollover OK")
G:reset()
glevel.state.Time.TimeOfDay=9
glevel.state.Time.Sunset=21
gws.CurrentWind=copy(state.Wind)
for k=1,5 do
  now=now+1
  G:receive({"15.5","21","-20,-80,-32.50,2,0,1.374,0,-85,36",tostring(k)},"C")
  tickguest()
end
assert(writes==1 and glevel.state.Time.TimeOfDay==9 and gws.CurrentWorldState.Time.TimeOfDay==9)
assert(gws.CurrentClimate.Temperature==-32.5 and gws.CurrentWind.Direction==-85)
local changes=0
local function observable(t)
  return setmetatable({}, {__index=t,__newindex=function(_,k,v) changes=changes+1 t[k]=v end})
end
gws.CurrentClimate=observable(gws.CurrentClimate)
gws.CurrentWind=observable(gws.CurrentWind)
for k=6,15 do
  now=now+1
  glevel.state.Time.TimeOfDay=9+k/100
  G:receive({tostring(9+k/100),"21","-20,-80,-32.501,2,0,1.374,0,-85,36",tostring(k)},"C")
  tickguest()
end
assert(writes==1 and changes==0)
print("Cold climates, static templates, no redundant guest climate/level writes OK")
now=now+1
glevel.GetWorldState=function()error("unavailable")end
gws.CurrentClimate=setmetatable({}, {__index=function()error("unsupported")end})
gws.CurrentWorldState.Time.TimeOfDay=11
G:receive(f,"C")
assert(G.pending==nil,"stale packet after seq 15 accepted")
G:receive({f[1],f[2],f[3],"16"},"C")
tickguest()
assert(writes==1 and gws.CurrentWorldState.Time.TimeOfDay==tonumber(f[1]))
G:reset()
now=now+1
gws.CurrentWorldState=nil
G:receive(f,"C")
tickguest()
assert(writes==1)
print("Unsupported world/field and independent advancing subsystem fallback OK")
-- The host can see a different weather cell at the guest position.
hlevel,hws=context()
hws.CurrentClimate.Temperature=23
hws.CurrentWind.SpeedInKm=7
level,ws=hlevel,hws
local calls=0
function hws:GetWeather(point,c,w,water)
  calls=calls+1
  assert(point.X==200 and point.Y==-300 and point.Z==120)
  for k,v in pairs(self.CurrentClimate) do c[k]=v end
  c.Temperature=12.5;c.Precipitation=47
  w.Direction=74;w.SpeedInKm=25
  return true
end
local function sample(peer)
  H:tick(now,world,"H",true,hostsend,peer)
  return parse(sent[#sent])
end
H:reset();G:reset()
now=now+5
local q=sample({t=now,x=200,y=-300,z=120})
assert(calls==1 and #q==5 and q[3]:find("12.5000,47.0000",1,true) and q[5]:find("23.0000",1,true))
G:receive(q,"C");assert(G.pending.v[3]==12.5 and G.pending.home[3]==23)
G:reset()
q[5]="12,broken"
G:receive(q,"C");assert(not G.pending)
now=now+.5;assert(#sample({t=now-2,x=200,y=-300,z=120})==4 and calls==1)
now=now+.5;assert(#sample({t=now,x=0/0,y=-300,z=120})==4 and calls==1)
now=now+.5;assert(#sample({t=now+1,x=200,y=-300,z=120})==4 and calls==1)
hws.GetWeather=function()error("not loaded")end
now=now+.5;assert(#sample({t=now,x=200,y=-300,z=120})==4)
print("PASS native climate query at fresh peer coordinates, malformed and fallback cases")
os.clock, FindAllOf=clock0,find0

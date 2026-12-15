-- Two real wave_clock instances. Synthetic engine readings, no time writes.
local lines={}
local env=setmetatable({print=function(s)lines[#lines+1]=s end},{__index=_G})
local D=assert(loadfile("candidate/coop_diag.lua","t",env))()
package.loaded.coop_diag=D
local function saw(text)
  for _,line in ipairs(lines) do if line:find(text,1,true) then return true end end
  error("missing diagnostic "..text)
end
D.bind("H",("ab"):rep(16),1)
local Wave,Meter=require("wave_clock"),require("ship_readback")
local now,side,queries=0,"H",0
local function yes()return true end
local function no()return false end
local function nop()end
local w={IsValid=yes,GetAddress=function()return 81 end}
local function world()return w end
local pawn={IsValid=yes,GetWorld=world}
local boat={IsValid=yes,GetAddress=function()return 12 end,GetWorld=world,IsActorBeingDestroyed=no}
function boat:GetModuleResourcesAvailable(t)assert(t==0);return (side=="H" and 6000 or 5998)-now end
function boat:GetModuleMaxResources(t)assert(t==0);return 6013 end
local function pose(key)
  assert(key=="BP_Boat_Barge_C")
  return {x=30+10*now,y=23,z=50*now+(side=="H" and 0 or 30),
    w=(178+now*10+180)%360-180,p=now*3+(side=="C" and 1 or 0),r=(side=="H" and -.9 or 1.1)+now*.2,a=boat}
end
local function seconds()return 150+now+(side=="H" and 0 or 7)end
local water={IsValid=yes,GetWorld=world,GetFullName=function()return "Water" end,GetWaterTimeSeconds=seconds}
local lib={IsValid=yes,SetWorldTimeSeconds=function()error("no clock write")end}
function lib:GetWaterHeightAtLocation(area,point)
  assert(area==w and math.abs(point.X)==600 and math.abs(point.Y)==900 and point.Z==0)
  queries=queries+1
  return 10*now+(side=="C" and (point.X>0 and 1 or -2) or 0)
end
function FindAllOf(name)assert(name=="WaterSubsystem");return {water}end
function StaticFindObject()return lib end
local function parts(line)
  local t={}
  for x in (line:sub(3).."\t"):gmatch("([^\t]*)\t") do t[#t+1]=x end
  return t
end
local logs={}
local function log(s) logs[#logs+1]=s end
local function pair()
  local host=Wave.new(log,Meter.new(log,pose))
  local guest=Wave.new(nop,Meter.new(nop,pose))
  local q,r,ack,hull
  local function tx(s)
    local f=parts(s)
    if f[1]=="waterQ" then q=f
    elseif f[1]=="waterR" then r=f
    elseif f[1]=="waterA" then ack=f
    elseif f[1]=="hull7" then hull=f
    else error(f[1]) end
  end
  now,side=0,"C"
  guest:tick(now,w,pawn,"C",true,tx)
  now,side=.08,"H"
  host:receive(q,"H",now)
  host:tick(now,w,pawn,"H",true,tx)
  now,side=.16,"C"
  guest:receive(r,"C",now)
  now=.19 -- consume after another 30ms, still interpolate at t=80ms
  guest:tick(now,w,pawn,"C",true,tx)
  now,side=.27,"H"
  assert(q and #q==2 and r and #r==3 and ack and #ack==5)
  return host,guest,hull,ack
end
do
  local h,c,f,a=pair()
  assert(#f==15 and f[1]=="hull7" and f[2]==a[2])
  assert(tonumber(f[8])==178.8 and tonumber(f[13])==157.08)
  assert(queries==12)
  assert(h:receive(f,"H",now) and h.meter.sample,"reject before ACK")
  h:receive(a,"H",now)
  for i,v in pairs({[2]="20",[3]="nan",[4]="1.1e5",[5]="-inf",[6]="200",[9]="1x",[13]="3601",[14]="9999"}) do
    local bad={table.unpack(f)}
    bad[i]=v
    h:receive(bad,"H",now)
    assert(h.meter.sample,"invalid field "..i)
  end
  h:receive(f,"C",now);assert(h.meter.sample)
  h:receive(f,"H",now)
  local x=logs[#logs]
  for _,s in ipairs({"pairs=1","phaseMAE=7.000s","guestMinusHost=7.000s","waveMAE=1.50cm","wavePeak=2.00cm",
      "zMAE=30.00cm","pitchMAE=1.000deg","rollMAE=2.000deg","opposite=1/1",
      "gridPairs=1","amountRawMAE=2.000","capacityRawMAE=0.000","waveSamples=4/4"})do
    assert(x:find(s,1,true),x)
  end
  local count=#logs
  h:receive(f,"H",now)
  assert(#logs==count and queries==12 and not h.meter.window,"one sample per probe, no remote queries")
  assert(not c.locked and not h.locked)
  D.finish()
  for _,text in ipairs({
    "event boat hull 1 7000 7000 2000 1 1 4 15",
    "h_phase_ms=1/7000/7000/7000", "h_abs_phase_ms=1/7000/7000/7000",
    "h_roll_mdeg=1/2000/2000/2000", "h_pitch_mdeg=1/1000/1000/1000",
    "h_z_mm=1/300/300/300", "h_tilt=1", "h_opposite=1",
    "h_wave_mm=4/60/10/20", "skipped=0 invalid=0 failed=0"
  }) do saw(text) end
  D.bind("H",("cd"):rep(16),1)
end
do
  local old=lib.GetWaterHeightAtLocation
  function lib:GetWaterHeightAtLocation(area,point)
    if point.X<0 and side=="C" and now==0 then return -100000 end
    return old(self,area,point)
  end
  local h,c,f,a=pair()
  assert(tonumber(f[9])==-100000 and tonumber(f[11])==-100000,"missing endpoint must not interpolate")
  h:receive(a,"H",now);h:receive(f,"H",now)
  local partial=logs[#logs]
  assert(partial:find("waveSamples=2/4",1,true) and partial:find("waveMAE=1.00cm",1,true),partial)
  lib.GetWaterHeightAtLocation=function()return -100000 end
  h,c,f,a=pair()
  assert(#f==15 and a)
  h:receive(a,"H",now);h:receive(f,"H",now)
  local empty=logs[#logs]
  for _,entry in ipairs({"waveSamples=0/4","waveMAE=missing","wavePeak=missing","phaseMAE=7.000s",
      "zMAE=30.00cm","rollMAE=2.000deg","gridPairs=1"}) do
    assert(empty:find(entry,1,true),empty)
  end
  D.finish()
  saw("event boat hull 1 7000 7000 2000 1 1 2 10")
  saw("event boat hull 1 7000 7000 2000 1 1 0 -1")
  saw("h_wave_mm=2/20/10/10")
  lib.GetWaterHeightAtLocation=old
end
do
  local h,c,f,a=pair()
  h:receive(a,"H",now)
  local count=#logs
  h:receive(f,"H",now+.5)
  assert(#logs==count)
  h:reset()
  h:receive(f,"H",now)
  assert(not h.meter.sample and #logs==count)
end
do
  local old=lib.GetWaterHeightAtLocation
  lib.GetWaterHeightAtLocation=function()error("native query unavailable")end
  local h,c,f,a=pair()
  assert(not f and a,"a diagnostic failure must not interrupt the clock protocol")
  lib.GetWaterHeightAtLocation=old
end
do
  local old=boat.GetModuleMaxResources
  boat.GetModuleMaxResources=function()error("meter unavailable")end
  local h,c,f,a=pair()
  assert(#f==13)
  h:receive(a,"H",now);h:receive(f,"H",now)
  assert(not logs[#logs]:find("gridPairs") and logs[#logs]:find("hull7"))
  boat.GetModuleMaxResources=old
end
do
  local m=Meter.new(log,pose)
  local function once(start,last,age,rtt,alter)
    now,side=0,"C"
    m:begin(now,w,lib,start,2)
    if alter then alter() end
    local out
    now=age
    m:finish(now,w,lib,last,2,rtt,function(s)out=parts(s)end)
    return out
  end
  local f=once(3599.91,.09,.18,.18)
  assert(f and math.abs(tonumber(f[13]))<.0001,"water wrap")
  assert(not once(210,211,.16,.16),"clock jumped during the exchange")
  assert(not once(200,200.4,.4,.4),"excessive RTT")
  assert(not once(200,200.4,.4,.25),"backlogged response")
  local addr=boat.GetAddress
  assert(not once(200,200.15,.15,.15,function()boat.GetAddress=function()return 13 end end))
  assert(not once(200,200.15,.15,.15,function()boat.IsActorBeingDestroyed=yes end))
  boat.GetAddress,boat.IsActorBeingDestroyed=addr,no
end
do
  local count=#logs
  local m=Meter.new(log,pose)
  local old,checks=StaticFindObject,0
  function StaticFindObject(path)
    assert(path=="/Script/Engine.Default__GameplayStatics")
    checks=checks+1
    return {IsValid=yes,IsGamePaused=yes,GetGlobalTimeDilation=function()return 1 end}
  end
  m:begin(100,w,lib,3599.9,1)
  m:begin(101,w,lib,.9,2)
  m:begin(103,w,lib,.9,4) -- packet loss
  assert(checks==0 and #logs==count)
  m:begin(104,w,lib,.9,5)
  assert(checks==1 and logs[#logs]:find("shortfall=1.000s paused=true dilation=1.000",1,true))
  m:begin(105,w,lib,.9,6)
  assert(checks==1 and #logs==count+1)
  m:reset()
  m:begin(120,w,lib,.9,7)
  assert(checks==1)
  function StaticFindObject()error("no gameplay stats")end
  m:begin(121,w,lib,1.4,8)
  assert(m.sample and logs[#logs]:find("shortfall=0.500s paused=- dilation=-",1,true))
  StaticFindObject=old
end
print("PASS synchronized hull, tilt, native height and stored energy diagnostics, isolated from engine writes")

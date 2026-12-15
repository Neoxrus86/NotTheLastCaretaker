-- Real client adapter with a deterministic reply path. Native values are doubles.
local Clock=require("wave_clock")
local function yes()return true end
local function no()return false end
local function key(k)return function()return k end end
local function run(case,early)
 local now,adjust,blocked,nread=0,0,false,0
 local untilAt=early and 6 or 14
 if case=="startup"then untilAt=10 end
 if case=="late"then untilAt=36 end
 local function test(k)return case==k and blocked end
 local w={IsValid=yes,GetAddress=key(10)}
 local p={IsValid=yes,GetAddress=key(11),GetWorld=key(w),IsAlive=yes,IsActorBeingDestroyed=no}
 local c={IsValid=yes,GetAddress=key(12),IsLocalController=yes,Pawn=p}
 p.GetController=key(c)
 local flipped=false
 local save={IsValid=yes,GetAddress=key(13),HasPendingSaveGame=function()
  nread=nread+1
  if test("throws")then error("pending unavailable")end
  if test("flip")and nread>=2 then flipped=true end
  return test("save")or test("late")or (test("flip")and flipped)
 end,GetTimeSinceLastSave=function()
  if case=="startup"then return now end
  if test("age")then return 9.99 end
  if test("unknown")then return nil end
  return 300
 end}
 local game={IsValid=yes,GetAddress=key(14),GetCurrentState=function()
  return {ToString=key(test("menu")and "Menu"or "Playing")}
 end}
 local stat={IsValid=yes,IsGamePaused=function()return test("pause")end,
  GetGlobalTimeDilation=function()return test("scale")and .8 or 1 end}
 local link={connected=true,state="READY",role="C",worldId="pair"}
 local function current()return 8+now+adjust end
 local water={IsValid=yes,GetWorld=key(w),GetWaterTimeSeconds=current,GetFullName=key("water")}
 local count,acks,asked=0,0,nil
 local lib={IsValid=yes,GetWorldTimeSeconds=current,SetWorldTimeSeconds=function(_,world,new)
  assert(world==w and not blocked and now>=untilAt,case..": forbidden write at "..now)
  assert(acks>=5,case..": old samples survived")
  local shift=new-current()
  assert(shift>0 and (early and shift<3 or shift<=.045001))
  count=count+1
  adjust=adjust+shift
 end}
 function FindFirstOf(k)
  if k=="VoyageGameInstance"then return game end
  if k=="VoyageGameStateSubsystem"then return save end
 end
 function FindAllOf()return {water}end
 function StaticFindObject(k)if k:find("GameplayStatics",1,true)then return stat else return lib end end
 local x=Clock.new(function()end)
 local function send(text)
  local op,n=text:match("^h\t(%w+)\t(%d+)")
  if op=="waterQ"then asked=n end
  if op=="waterA"and now>=untilAt then acks=acks+1 end
  if now>untilAt-1.5 and now<untilAt and case:match("^host_")then
   assert(x:lead(now),"RTT unavailable on denied reply")
  end
  assert(op~="waterP","no unexplained credit")
 end
 for j=1,(case=="late"and 1150 or 620)do
  now=j/25
  nread=0
  blocked=(early or now>=9) and now<untilAt
  link.state=test("link") and "PAUSED"or "READY"
  link.connected=not test("down")
  link.loading=test("loading")
  link.blocked=test("blocked")
  if case=="late" and j==825 then
   link.state,link.connected="PAUSED",false
   x:reset(link,w,p,now)
   asked=nil
  else
   if asked then
    local delta=early and 2 or now>=8 and .52 or 0
    local flag="1"
    if test("host_no")then flag="0"
    elseif test("host_missing")then flag=nil
    elseif test("host_bad")then flag="true" end
    x:receive({"waterR",asked,tostring(8+now-.02+delta),flag},"C",now)
    asked=nil
   end
   local net=link
   if test("no_net")then net=nil end
   x:tick(now,w,p,"C",true,send,net)
  end
 end
 if case=="late"then assert(count==0,"reconnect reopened initial window")
 elseif early then assert(count==1 and math.abs(adjust-2)<.001,case)
 else assert(count>0 and adjust<.6,case)end
end
for _,k in ipairs({"host_no","host_missing","host_bad","age","unknown","save","throws","menu","pause","scale","link","loading","blocked","down","flip"})do
 run(k,true)
 run(k,false)
end
run("no_net",false)
run("startup",true)
run("late",true)
-- A mixture of unmarked baseline replies and one explicit marker must
-- never pay for a high-lag step. Also test equality at the 700 ms limit.
local Guard=require("water_debt")
local function markers(loss,marked)
 local g=Guard.new(.50,true)
 local net={role="C",worldId="pair"}
 local n=0
 for i=1,121 do
  local t=i*.05
  g:sample(t,100+t,"C",net.worldId,10,11,"playing")
  if i==40 then g.loss=loss end
  if i>40 and i%16==0 then
   n=n+1
   if loss<.7 and n==5 then g.loss=.71 end
   local reply={value=100+t+.811,seq=n,rtt=.08,t=t,health=n>5-marked}
   local out=g:evaluate(t,100+t,reply)
   assert((out==.045)==(n==5 and marked==5),"unmarked sample credited")
  end
 end
 assert(n==5)
end
for i=0,5 do markers(.70,i);markers(.69,i)end
print("PASS guarded first alignment, fresh samples, clock write interlocks and marker boundary")

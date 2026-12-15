-- Actual host adapter. All denied replies still carry the ordinary clock
-- and may refresh RTT, but cannot carry the premium confirmation.
local Clock=require("wave_clock")
local function key(x)return function()return x end end
local yes,no=key(true),key(false)
local mode
local w={IsValid=yes,GetAddress=key(1)}
local p={IsValid=yes,GetAddress=key(2),GetWorld=key(w),IsAlive=yes,IsActorBeingDestroyed=no}
local c={IsValid=yes,GetAddress=key(3),IsLocalController=yes,Pawn=p}
p.GetController=key(c)
local g={IsValid=yes,GetAddress=key(4),GetCurrentState=function()
 return {ToString=key(mode=="menu"and"Menu"or"Playing")}
end}
local s={IsValid=yes,GetAddress=key(5),HasPendingSaveGame=function()
 if mode=="throws"then error("unavailable")end
 return mode=="save"
end,GetTimeSinceLastSave=function()return mode=="recent"and 9.9 or 60 end}
local st={IsValid=yes,IsGamePaused=function()return mode=="pause"end,GetGlobalTimeDilation=key(1)}
local now=0
local function seconds()return 40+now end
local lib={IsValid=yes,GetWorldTimeSeconds=seconds,SetWorldTimeSeconds=function()error("host write")end}
local water={IsValid=yes,GetWorld=key(w),GetWaterTimeSeconds=seconds,GetFullName=key("water")}
function FindFirstOf(k)if k=="VoyageGameInstance"then return g end;if k=="VoyageGameStateSubsystem"then return s end end
function FindAllOf()return {water}end
function StaticFindObject(k)return k:find("GameplayStatics",1,true)and st or lib end
for _,m in ipairs({"menu","save","recent","pause","throws","loading"})do
 local h=Clock.new(function()end)
 local net={connected=true,state="READY",role="H",worldId="x"}
 mode,now="",0
 local ack,markers=0,0
 local function send(text)
  if text:find("waterR",1,true)then
   assert(text:sub(-2)=="\t"..(mode==""and"1"or"0"))
   ack=ack+1
  elseif text:find("waterV",1,true)then
   assert(mode=="")
   markers=markers+1
  end
 end
 h:tick(now,w,p,"H",true,send,net)
 for i=1,16 do
  mode=i<=10 and m or ""
  net.loading=mode=="loading"
  now=.5*i
  h:receive({"waterQ",tostring(i)},"H",now)
  h:receive({"waterP",tostring(i)},"H",now)
  h:tick(now,w,p,"H",true,send,net)
  h:receive({"waterA",tostring(i),"40","40","0.120"},"H",now+.06)
  if i>=3 then assert(math.abs(h:lead(now+.06)-.06)<.00001)end
  assert(markers==math.max(0,i-14))
 end
 assert(ack==16 and markers==2)
end
print("PASS host refusals, RTT continuity and independent five-sample markers")

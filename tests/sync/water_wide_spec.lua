-- Load the actual clock modules. Local fake actor and independent queued
-- directions only. The early one-time alignment always leads by ten seconds.
local Clock=require("wave_clock")
local function run(mode)
  local function fixed(x)return function()return x end end
  local yes,no=fixed(true),fixed(false)
  local side,t="C",0
  local function on(s)return side==s and t>=24 and t<26 end
  local w={IsValid=yes,GetAddress=function()return mode=="world"and on("C") and 20 or 10 end}
  local p={IsValid=yes,GetWorld=fixed(w),GetAddress=function()return mode=="pawn"and on("C") and 21 or 11 end,
   IsAlive=function()return not(mode=="playerLost" and on("C"))end,IsActorBeingDestroyed=no}
  local ctl={IsValid=yes,IsLocalController=yes,GetAddress=function()return mode=="ctl"and on("C")and 130 or 12 end,Pawn=p}
  p.GetController=fixed(ctl)
  local game={IsValid=yes,GetCurrentState=function()return {ToString=fixed(mode=="menu"and on("C")and"Menu"or"Playing")}end,GetAddress=fixed(13)}
  local stats={IsValid=yes,IsGamePaused=function()return mode=="pause"and on("C")end,
   GetGlobalTimeDilation=function()return mode=="scale"and on("C")and .8 or 1 end}
  local function deny()
   return side=="H" and (mode=="saveH" and t>=33 and t<44 or mode=="longH"and t>=33 and t<63 or mode=="deny"and t>=19)
  end
  local lastSaveCall
  local save={IsValid=yes,HasPendingSaveGame=function()
   if side=="C" and mode=="saveRace" and t>22 then
    if lastSaveCall==t then return true end
    lastSaveCall=t
   end
   if mode=="error" and on("C") then error("unavailable")end
   return mode=="save" and on("C")or deny()
  end,GetTimeSinceLastSave=function()return (mode=="age" and on("C") or mode=="deadline" and side=="H" and t>=33 and t<44) and 9 or 999 end,GetAddress=function()return mode=="saveMode"and on("C")and 20 or 14 end}
  function FindFirstOf(k)return k=="VoyageGameInstance"and game or save end
  local guest={role="C",connected=true,state="READY",worldId="pair"}
  local host={role="H",connected=true,state="READY",worldId="pair"}
  local offset,level,remote=0,8,18
  local function current()return side=="H"and remote or level+offset end
  local ocean={IsValid=yes,GetWorld=fixed(w),GetWaterTimeSeconds=function()return current()+(mode=="clockFalse"and on("C")and .25 or 0)end,GetFullName=fixed("Water")}
  local fresh,pending=0,{}
  local result={writes={},asked=0,markers=0,denials=0,attempt=0}
  local c,h=Clock.new(function()end),Clock.new(function()end)
  local lib={IsValid=yes,GetWorldTimeSeconds=current}
  function lib:SetWorldTimeSeconds(world,value)
   local delta=value-current()
   assert(side=="C" and not deny() and delta>0 and world==w)
   if not result.initial then
    result.initial=delta
    assert(math.abs(delta-10)<.2 and t<12)
   else
    assert(t>=25 and mode~="deny" and delta<=.045001 and fresh>=5,"no renewed permission "..mode)
    fresh=0
    local used=0
    for _,v in ipairs(result.writes)do if t-v<60 then used=used+1 end end
    assert(used<8,"budget")
    assert(value<remote,"overshoot")
    result.attempt=result.attempt+1
    if mode=="refused"then return end
    if (mode=="saveH" or mode=="deadline")and t>=33 then assert(t>48);result.resume=result.resume or t end
    if mode=="longH" then assert(t<33)end
    result.writes[#result.writes+1]=t
   end
   offset=offset+delta
  end
  function FindAllOf()return {ocean}end
  function StaticFindObject(k)return k:find("GameplayStatics",1,true)and stats or lib end
  local function send(line)
   local f={};for s in line:sub(3):gmatch("[^\t]+")do f[#f+1]=s end
   if f[1]=="waterP"then
    result.asked=result.asked+1
    if mode=="noP"then return end
    if mode=="oldP"then f[2]=tostring(tonumber(f[2])-1)end
   end
   if f[1]=="waterV"then
    result.markers=result.markers+1
    if mode=="noV"or mode=="fewV" and result.markers>4 then return end
    if mode=="malformedV"then f[3]="spoiled"end
    if mode=="staleV" then f[2]=tostring(tonumber(f[2])-1)end
   end
   if f[1]=="waterR" then
    if f[4]=="0"then result.denials=result.denials+1 end
    if t>=19 and mode=="badflag"then f[4]="x"end
    if t>=19 and mode=="noFlag"then f[4]=nil end
    if t>=19 and mode=="fake"then f[3]=tostring(tonumber(f[3])+1.25)end
   end
   local step=mode=="stale"and t>18 and 13 or 8
   if mode=="reverse"and t>18 then step=side=="H"and 15 or 1 end
   if mode=="asym"and t>18 then step=side=="H"and 1 or 15 end
   pending[#pending+1]={i=math.floor(t*50+.5)+step,side=side=="H"and"C"or"H",f=f}
  end
  local duration=mode=="long"and 3900 or (mode=="recover"or mode=="saveH"or mode=="deadline")and 230 or 80
  local onset=mode=="long"and 3660 or 20
  for j=1,math.floor(duration*50)do
   t=j/50
   local slow=t>onset and t<=onset+2.5 and mode~="normal"and mode~="fake"
   local lost=slow and .010 or 0
   if mode=="tiny"then lost=lost*.065 end
   level=level+.02-lost
   remote=remote+.02-lost*(mode=="both"and 1 or mode=="some"and .6 or 0)
   if mode=="jump"and j==1200 then level=level-.8 end
   if mode=="advance"and j==1200 then level=level+.4 end
   if mode=="role" then guest.role=t>=24 and t<26 and "H"or"C"end
   if mode=="transport" and t>=24 and t<26 then guest.state="PAUSED";guest.connected=false
   else guest.state="READY";guest.connected=true end
   host.loading=mode=="hostLoad" and t>=19
   if mode=="deniedFirst"and t>=19 then host.blocked=true end
   guest.worldId=mode=="tamper"and t>=24 and "other"or"pair"
   guest.loading=mode=="loading"and t>=24 and t<26
   guest.blocked=mode=="blocked"and t>=24 and t<26
   local remaining={}
   for _,item in ipairs(pending)do
    if item.i>j then remaining[#remaining+1]=item else
     local x=item.f
     if x[1]=="waterV"then fresh=fresh+1 end
     if x[1]=="waterR"and x[4]~="1"then fresh=0 end
     if item.side=="C"then c:receive(x,"C",t)else h:receive(x,"H",t)end
    end
   end
   pending=remaining
   side="H";h:tick(t,w,p,"H",true,send,host)
   side="C";c:tick(t,w,p,"C",true,send,guest)
  end
  result.n=#result.writes
  result.err=remote-level-offset
  result.total=offset-result.initial
  if mode=="normal"or mode=="fake"or mode=="tiny"then assert(result.asked==0 and result.n==0)end
  if mode=="refused"then assert(result.attempt==1 and c.skip)end
  if mode=="recover"or mode=="long"or mode=="saveH"or mode=="deadline"then
   assert(result.n>=20 and result.err>.08 and result.err<.235,mode.." residual")
   if mode=="saveH"or mode=="deadline"then assert(result.resume and result.resume<55)end
  elseif mode=="longH"then assert(result.n>0)
  elseif mode=="asym"or mode=="reverse"then assert(result.err>0)
  else assert(result.n==0,mode.." unexpectedly moved")end
end
local cases={
  "normal","fake","tiny","recover","both","some","menu",
  "pause","age","save","saveH","longH","stale","noV",
  "staleV","fewV","badflag","noFlag","deny","pawn","world",
  "tamper","loading","blocked","error","scale","refused","asym",
  "reverse","jump","advance","long","deadline","saveRace","role",
  "ctl","saveMode","transport","playerLost","malformedV","oldP","hostLoad",
  "clockFalse","noP","deniedFirst",
}
for _,mode in ipairs(cases)do run(mode)end
print("PASS "..#cases.." wide RTT cases, fresh proof after denied save, signed loss and no clock overshoot")

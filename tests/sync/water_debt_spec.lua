local Clock=require("wave_clock")
local yes=function()return true end
local no=function()return false end
local mode,paused,save,age,scale,pending=true,false,false,500,1,false
local stats={IsValid=yes,IsGamePaused=function()return paused end,GetGlobalTimeDilation=function()return scale end}
local game={IsValid=yes,GetAddress=function()return 3 end,GetCurrentState=function()return {ToString=function()return mode and "Playing" or "Menu" end}end}
local slot={IsValid=yes,GetAddress=function()return 4 end,HasPendingSaveGame=function()return pending end,GetTimeSinceLastSave=function()return age end}
function FindFirstOf(k)if k=="VoyageGameInstance"then return game elseif k=="VoyageGameStateSubsystem" and not save then return slot end end
function StaticFindObject(k)if k=="/Script/Engine.Default__GameplayStatics"then return stats end end
local function run(case)
 mode,paused,save,age,scale,pending=true,false,false,500,1,false
 local w={IsValid=yes,GetAddress=function()return 10 end}
 local pawnid=11
 local p={IsValid=yes,GetAddress=function()return pawnid end,GetWorld=function()return w end,IsActorBeingDestroyed=no,IsAlive=yes}
 local ctl={IsValid=yes,GetAddress=function()return 12 end,IsLocalController=yes,Pawn=p}
 p.GetController=function()return ctl end
 local H,C=Clock.new(function()end),Clock.new(function()end)
 local now,off=0,0
 local reads,gestures={},{}
 local asks,verified,markers=0,0,0
 local freeze,firstAfter,lastBefore,denials,clean=0,nil,nil,0,0
 local committedAttempts=0
 local savedCall=slot.HasPendingSaveGame
 local lastAsk,lastMark=nil,nil
 C.log=function(x)if x:find("water7 guest verified",1,true)then verified=verified+1 end end
 local hostTime,guestTime=100,100
 local net={}
 for _,e in ipairs({H,C})do
  local role=e==H and "H"or"C"
  net[e]={role=role,connected=true,state="READY",worldId="one"}
  local function current()return e==H and hostTime or guestTime+off end
  local water={IsValid=yes,GetWorld=function()return w end,GetWaterTimeSeconds=current}
  local lib={IsValid=yes,GetWorldTimeSeconds=current,SetWorldTimeSeconds=function(o,v,value)
   if case:match("^cut")then
    if now>=36 then
     assert(clean>=5 and now>=freeze and now<185,"missing fresh approvals")
     firstAfter=firstAfter or now
    else lastBefore=now end
   end
   assert(e==C and v==w and not paused and mode and not save and not pending and scale==1)
   local diff=value-current();assert(diff>0 and diff<=.045001)
   local used=0
   for _,k in ipairs(gestures)do if now-k<60 then used=used+1 end end
   assert(used<8)
   gestures[#gestures+1]=now
   committedAttempts=committedAttempts+1
   if case=="refused" then return end
   if case=="recover" and now>=63 then
    assert(now>64.15 and markers>=5,"old samples used after reconnect")
   end
   if case=="legacy"then assert(asks==0 and markers==0)end
   off=off+diff
  end}
  reads[e]={water,lib}
  e.role,e.wid,e.start,e.locked,e.adjusted,e.verified=role,10,0,true,10,10
  e.water,e.lib=water,lib
 end
 local queue={}
 local function deliver(src)
  return function(str)
   local v={};for part in str:gmatch("[^\t]+")do v[#v+1]=part end;table.remove(v,1)
   if case:match("^cut")then
    if v[1]=="waterV"then clean=clean+1 end
    if v[1]=="waterR"and v[4]=="0"then
     clean=0;denials=denials+1
     if case=="cutmissing"then v[4]=nil end
     if case=="cutbad"then v[4]="bogus" end
    end
   end
   if v[1]=="waterP" then
    assert(src==C and #v==2 and v[2]:match("^%d+$") and (not lastAsk or now-lastAsk>=.319999))
    asks=asks+1;lastAsk=now
    if case=="missing_request" then return end
    if case=="wrong_request" then v[2]=tostring(tonumber(v[2])+1)end
    if case=="large_request" then v[3]="bad"end
   end
   if v[1]=="waterV" then
    assert(src==H and #v==2 and v[2]:match("^%d+$") and (not lastMark or now-lastMark>=.319999))
    lastMark=now;markers=markers+1
    if case=="first_four" and markers>4 then return end
   end
   if v[1]=="waterV" and case=="no_marker" then return end
   if v[1]=="waterV" and case=="reordered" then
    queue[#queue+1]={when=now+.08,target=C,msg={"waterR",v[2],tostring(hostTime)}}
   end
   if v[1]=="waterV" and case=="wrong_type" then v[2]="1e+28" end
   if v[1]=="waterV" and case=="stale" then v[2]=tostring(tonumber(v[2])-1)end
   if v[1]=="waterV" and case=="oversized" then v[2]=string.rep("0",20)..v[2] end
   if v[1]=="waterV" and case=="missing_number" then v[2]=nil end
   if v[1]=="waterV" and case=="wrong"then v[2]=tostring(tonumber(v[2])+1)end
   if v[1]=="waterV" and case=="overlong"then v[3]="x"end
   queue[#queue+1]={when=now+.08,target=src==H and C or H,msg=v}
  end
 end
 for j=1,4400 do
  now=j/25
  local slow=now>20 and now<=(case=="legacy"and 21 or 25)
  hostTime=hostTime+((slow and case=="both")and .02 or (slow and case=="host_lost_less")and .03 or .04)
  guestTime=guestTime+((slow and case~="normal"and case~="remote"and case~="gradual")and .02 or .04)
  if case=="gradual" and now>25 and now<35 then hostTime=hostTime+.001 end
  if case=="remote" and j==626 then hostTime=hostTime+2.5 end
  if now>25 and case=="hostslow"then hostTime=hostTime-.006 end
  if now>=25 and now<26 then
   if case=="inaccessible"then slot.HasPendingSaveGame=function()error("save unavailable")end end
   if case=="pause"then paused=true elseif case=="menu"then mode=false elseif case=="save"then pending=true elseif case=="scale"then scale=.95 elseif case=="age"then age=0 end
   if case=="pawn"then pawnid=15 end
   if case=="key"then net[C].worldId="two"end
  else paused=false;mode=true;pending=false;scale=1;age=400;slot.HasPendingSaveGame=savedCall end
  local interruption=(case=="recover"or case=="long"or case=="changed_offline"or case=="save_offline") and now>=60 and now<(case=="recover"and 63 or 67)
  for _,e in ipairs({H,C})do
   local n=net[e]
   if n.connected==interruption then
    n.connected=not interruption;n.state=interruption and "PAUSED"or "READY"
    e:reset(n,w,p,now)
    e.water,e.lib=table.unpack(reads[e])
    queue={}
   end
  end
  if interruption then
   if now>61 and case=="changed_offline"then net[C].worldId="changed"end
   if now>61 and case=="save_offline"then pending=true end
   markers=0
   if C.debt then C:offline(now,w,p,net[C]) end
  else
   while queue[1]and queue[1].when<=now do
    local m=table.remove(queue,1)
    m.target:receive(m.msg,net[m.target].role,now)
   end
   local oldPause,oldAge,oldMode,oldPending,oldScale=paused,age,mode,pending,scale
   if now>20 then
    if case=="deny_host" then mode=false end
    if case=="host_age" then age=7 end
    if case=="host_pending" then pending=true end
    if case=="host_paused" then paused=true end
    if case=="host_scale" then scale=.91 end
    if case=="host_nolocal" then ctl.IsLocalController=no end
    if case=="host_missing" then slot.IsValid=function()error("gone")end end
    if case=="host_role" then net[H].role="C" end
    if case=="host_inactive" then net[H].connected=false end
    if case=="host_blocked" then net[H].blocked="blocked" end
    if case=="host_loading" then net[H].loading=true end
   end
   freeze=case=="cutshort" and 37 or case=="cutlate" and 65 or 47
   local halt=case:match("^cut")and now>=36 and now<freeze
   if halt then pending=true end
   H:tick(now,w,p,"H",true,deliver(H),net[H])
   if halt then
    oldPending=case=="cutlocal"
    if case=="cutjump" and now==40 then guestTime=guestTime+.33 end
    if case=="cutchange"then net[C].worldId="different" end
   end
   ctl.IsLocalController=yes
   slot.IsValid=yes
   paused,age,mode,pending,scale=oldPause,oldAge,oldMode,oldPending,oldScale
   C:tick(now,w,p,"C",true,deliver(C),net[C])
  end
 end
 if case:match("^cut")then
  assert(denials>0 and lastBefore and lastBefore<36)
  if case=="cutshort"or case=="cutnormal" then
   assert(firstAfter and firstAfter>=freeze+6 and firstAfter<58 and verified>=16,case)
  else assert(not firstAfter,case)end
 end
 if case:match("^host_") or case=="deny_host" or case=="reordered" or case=="wrong_type"
    or case=="stale" or case=="oversized" or case=="missing_number" then
  assert(#gestures==0 and verified==0,case)
 end
 if case=="normal" or case=="legacy" or case=="remote" or case=="gradual"then assert(asks==0 and markers==0 and verified==0) end
 if case=="gradual" then assert(#gestures>0 and off<.30) end
 if case=="legacy" then assert(#gestures>0 and off<.55) end
 if case=="refused"then assert(committedAttempts==1 and off==0 and verified==0 and C.skip) end
 if case=="long"or case=="save_offline"or case=="changed_offline"then assert(#gestures>0 and gestures[#gestures]<60)end
 if case=="slow" or case=="recover" then assert(verified==#gestures)end
 if case=="remote"or case=="first_four"or case=="host_lost_less" or case=="inaccessible" or case=="wrong_request"or case=="large_request"or case=="missing_request"then assert(#gestures==0,case)end
 if case=="normal"or case=="both"or case=="pause"or case=="menu"or case=="save"or case=="scale"or case=="age"or case=="pawn"or case=="key"or case=="no_marker"or case=="wrong"or case=="overlong" then assert(#gestures==0,case)end
 if case=="slow"or case=="recover"then assert(#gestures>=16,case)end
 if case=="long"then assert(#gestures>=1 and #gestures<=8)end
end
for _,k in ipairs({"cutnormal","cutshort","cutlate","cutmissing","cutbad","cutlocal","cutchange","cutjump","deny_host","host_age","host_pending","host_paused","host_scale","host_nolocal","host_missing","host_role","host_inactive","host_blocked","host_loading","reordered","wrong_type","stale","oversized","missing_number",
 "host_lost_less","missing_request","wrong_request","large_request","legacy","first_four","refused","inaccessible","save_offline","changed_offline","gradual","remote","normal","slow","recover","long","both","pause","menu","save","scale","age","pawn","key","no_marker","wrong","overlong"})do run(k)end
print("PASS two clock adapters, existing budget and fault barriers")

-- A previously slow path must not tip a fast, sub-threshold series into a write.
local Wave=require("wave_clock")
local function key(x)return function()return x end end
local yes,no=key(true),key(false)
local function obj(id,x)x.IsValid=yes;x.GetAddress=key(id);return x end
local w=obj(1,{})
local p=obj(2,{GetWorld=key(w),IsAlive=yes,IsActorBeingDestroyed=no})
p.GetController=key(obj(3,{Pawn=p,IsLocalController=yes}))
local game=obj(4,{GetCurrentState=key({ToString=key("Playing")})})
local save=obj(5,{HasPendingSaveGame=no,GetTimeSinceLastSave=key(500)})
local stats=obj(6,{IsGamePaused=no,GetGlobalTimeDilation=key(1)})
local net={role="C",state="READY",connected=true,worldId="one"}
function FindFirstOf(k)return k=="VoyageGameInstance"and game or save end
local function run(up,down,jitter)
 local now,extra,loss=0,0,0
 local function level()return 10+now+extra-loss end
 local water=obj(7,{GetFullName=key("Water"),GetWorld=key(w),GetWaterTimeSeconds=level})
 local lib=obj(8,{GetWorldTimeSeconds=level,SetWorldTimeSeconds=function(_,_,v)extra=extra+v-level() end})
 function FindAllOf()return {water}end
 function StaticFindObject(k)return k:find("GameplayStatics",1,true)and stats or lib end
 local x,q=Wave.new(function()end),{}
 for i=1,jitter and 9000 or 2000 do
  now=i/50
  if jitter then loss=math.max(0,math.min(.5,(now-15)/2))end
  if q[i]then x:receive(q[i],"C",now)end
  x:tick(now,w,p,"C",true,function(line)
   local seq=line:match("^h\twaterQ\t(%d+)$")
   if not seq then return end
   local a,b=8,8
   if now>25 then a,b=6,3 elseif now>15 then a,b=up,down end
   if jitter then a,b=now>14 and tonumber(seq)%2==0 and 7 or 6,6 end
   q[i+a+b]={"waterR",seq,("%.5f"):format(10+now+a/50),"1"}
  end,net)
 end
 assert(x.locked and x.verified==1 and x.serial>40)
 return extra
end
assert(run(8,8)==0)
local late,slow=run(16,10),run(10,6)
assert(late==0 and slow==0,("mixed RTT caused %.3fs / %.3fs forward with equal clocks"):format(late,slow))
local made=run(0,0,true)
assert(made>.30 and made<=.5,("lost .500s at alternating 240/260ms RTT, corrected %.3fs"):format(made))
print("PASS no spurious fast trim after slow replies with equal level clocks")

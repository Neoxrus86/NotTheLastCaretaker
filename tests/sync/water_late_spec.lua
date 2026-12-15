-- Late startup replies are diagnostic only. Keep the active probe intact.
local now,lines=0,{}
os.clock=function()return now end
local env=setmetatable({print=function(s)lines[#lines+1]=s end},{__index=_G})
local D=assert(loadfile("candidate/coop_diag.lua","t",env))()
package.loaded.coop_diag=D
local Wave=require("wave_clock")
local function fixed(v)return function()return v end end
local yes,no=fixed(true),fixed(false)
local function obj(id,t)t.IsValid=yes;t.GetAddress=fixed(id);return t end
local world=obj(1,{})
local p=obj(2,{GetWorld=fixed(world),IsAlive=yes,IsActorBeingDestroyed=no})
p.GetController=fixed(obj(3,{Pawn=p,IsLocalController=yes}))
local game=obj(4,{GetCurrentState=fixed({ToString=fixed("Playing")})})
local save=obj(5,{HasPendingSaveGame=no,GetTimeSinceLastSave=fixed(120)})
local stats=obj(6,{IsGamePaused=no,GetGlobalTimeDilation=fixed(1)})
local function level()return 8+now end
local water=obj(7,{GetFullName=fixed("Water"),GetWorld=fixed(world),GetWaterTimeSeconds=level})
local lib=obj(8,{GetWorldTimeSeconds=level,SetWorldTimeSeconds=function()error("unexpected write")end})
function FindFirstOf(k)return k=="VoyageGameInstance" and game or save end
function FindAllOf()return {water}end
function StaticFindObject(k)return k:find("GameplayStatics",1,true) and stats or lib end
local net={role="C",state="READY",connected=true,worldId="test"}
local sent={}
local function tx(line)sent[#sent+1]=line end
local function tick(x,t)
 now=t
 x:tick(now,world,p,"C",true,tx,net)
end
local function reply(x,i,t,flag,role,value)
 now=t
 assert(x:receive({"waterR",tostring(i),value or "10.00000",flag},role or "C",now))
end
D.bind("C",("a1"):rep(16),1)
local x=Wave.new(function()end)
tick(x,0)
for i=1,30 do
 local t=i*400/1000
 tick(x,t)
 assert(sent[i+1]=="h\twaterQ\t"..(i+1))
 local probe=x.probe
 if i==1 then
  reply(x,i,t+.08,"1")
  reply(x,i,t+.09,"1") -- duplicate
 elseif i==2 then reply(x,i,t+.24,"1")
 elseif i==3 then reply(x,i,t+.26,"1") -- 660 ms
 elseif i==4 then reply(x,i,t+.08,"0")
 elseif i==5 then reply(x,i,t+.08,nil)
 elseif i==6 then reply(x,i,t+.08,"1","C","invalid")
 elseif i==7 then reply(x,i,t+.08,"1","H")
 elseif i==8 then reply(x,i+100,t+.08,"1")
 elseif i==30 then reply(x,i,t+.08,"1") end -- startup interval is closed
 assert(x.probe==probe and not x.reply and not x.last and #x.latency==0)
end
reply(x,31,12.18,"1")
tick(x,12.19)
assert(#sent==32 and sent[32]:match("^h\twaterA\t31\t"))
assert(#x.latency==1 and x.last.seq==31)
local y=Wave.new(function()end)
tick(y,13)
tick(y,13.4)
y:reset()
reply(y,1,13.48,"1")
D.finish()
local text=table.concat(lines)
assert(text:find("q_late_ms=2/1120/480/640",1,true))
assert(text:find("skipped=0 invalid=0 failed=0",1,true))
print("PASS stale replies counted once, with no change to the active probe or ACKs")

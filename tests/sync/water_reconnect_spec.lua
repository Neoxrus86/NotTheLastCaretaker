-- Real transport-independent modules. Controlled UWorld and game-thread time.
local Wave=require("wave_clock")
local Clock=require("world_clock")
local function nop()end
local function yes()return true end
local function no()return false end
local wid=41
local w={IsValid=yes,GetAddress=function()return wid end}
local p={IsValid=yes,GetAddress=function()return 22 end,GetWorld=function()return w end,
 IsActorBeingDestroyed=no,IsAlive=yes}
local ctl={IsValid=yes,IsLocalController=yes,Pawn=p}
p.GetController=function()return ctl end
local sec,inject,steps=0,false,{}
local ocean={IsValid=yes,GetWorld=p.GetWorld,GetFullName=function()return "ocean"end,
  GetWaterTimeSeconds=function()return sec end}
local lib={IsValid=yes,GetWorldTimeSeconds=ocean.GetWaterTimeSeconds,
  SetWorldTimeSeconds=function(_,world,t)
   assert(world==w and t>=sec and t<=sec+300)
   steps[#steps+1]=t-sec
   if not inject then sec=t end
  end}
local gi={IsValid=yes,GetCurrentState=function()return {ToString=function()return "Playing"end}end}
function FindAllOf(name) assert(name=="WaterSubsystem")return {ocean} end
function StaticFindObject()return lib end
function FindFirstOf()return gi end
local function parts(line)
 local f={}
 for x in (line:sub(3).."\t"):gmatch("([^\t]*)\t") do f[#f+1]=x end
 return f
end
local function ask(x,t,seq,lag)
 local sent
 x:tick(t,w,p,"C",true,function(l)if l:find("waterQ") then sent=l end end)
 if sent then
  assert(parts(sent)[1]=="waterQ")
  seq=parts(sent)[2]
 end
 return seq
end
-- Complete both directions at known latencies. Verify freshness, outliers,
-- duplicates and a world change, independently of the write mechanism.
do
 sec,steps=200,{}
 local host,guest=Wave.new(nop),Wave.new(nop)
 local r={.16,.17,.15,.39,.165,.155}
 for i,dt in ipairs(r)do
  local t=i
  local seq=assert(ask(guest,t))
  local answer,ack
  host:receive({"waterQ",seq},"H",t+dt/2)
  host:tick(t+dt/2,w,p,"H",true,function(l)answer=parts(l)end)
  assert(answer and answer[1]=="waterR" and answer[2]==seq)
  guest:receive(answer,"C",t+dt)
  guest:tick(t+dt,w,p,"C",true,function(l) if l:find("waterA") then ack=parts(l) end end)
  assert(ack and ack[1]=="waterA")
  host:receive(ack,"H",t+1.5*dt)
  host:receive(ack,"H",t+1.5*dt+.002)
  for _,x in ipairs({host,guest})do
   if i<3 then assert(x:lead(t+.6)==nil)
   else assert(math.abs(x:lead(t+.6)-.08)<.006) end
  end
 end
 for _,x in ipairs({host,guest})do
  assert(x:lead(5)==nil and x:lead(10)==nil)
  x:reset()
  assert(x:lead(6.6)==nil)
 end
 assert(#steps==0)
end
local function run(x,start,duration,resume,diff,dropUntil,outbound)
 local t,reply=start,nil
 sec,steps=resume,{}
 local source=sec+diff
 while t<start+duration do
  if reply and t>=reply.at-.000001 then
   x:receive(reply.packet,"C",t)
   reply=nil
  end
  local seq=ask(x,t)
  if seq and t>=(dropUntil or 0) then
   reply={at=t+.16,packet={"waterR",seq,("%.5f"):format(source+(outbound or .08))}}
  end
  t,source,sec=t+.04,source+.04,sec+.04
 end
 return source-sec
end
-- No initial replies for 18s. Enough time remains within the 35s window.
do
 local x=Wave.new(nop)
 local gap=run(x,0,33,6,18,18)
 assert(#steps==1 and math.abs(gap)<.001,"late acquisition")
 x:reset()
 gap=run(x,37,30,1620,.201)
 assert(#steps>=4 and #steps<=5 and gap>=0 and gap<.035,"same-world rejoin")
 for _,size in ipairs(steps)do assert(size>0 and size<=.045001) end
 local first=#steps
 x:reset()
 run(x,68,18,1651,.60)
 assert(#steps+first<=8,"budget reset at reconnect")
 x:reset()
 assert(math.abs(run(x,90,14,1700,-.2)+.2)<.001 and #steps==0)
 x:reset()
 assert(math.abs(run(x,108,14,1800,10)-10)<.001 and #steps==0)
end
do
 local x=Wave.new(nop)
 inject=true
 run(x,0,8,4,14)
 assert(#steps==1 and x.skip)
 x:reset()
 inject=false
 run(x,12,10,17,.3)
 assert(#steps==0,"must not rearm a refused alignment")
end
print("PASS verified water realignment after transport reset, budgets and bidirectional latency")
-- A stable 20/140 ms path and its inverse are indistinguishable from the
-- same 80/80 ms RTT. The estimator is a midpoint, not a direction sensor.
for _,up in ipairs({.02,.14}) do
 local x=Wave.new(nop)
 local gap=run(x,0,10,7,20,nil,up)
 assert(#steps==1 and math.abs(gap-(.08-up))<.001)
 assert(math.abs(x:lead(10)-.08)<.001)
 x:reset()
 gap=run(x,12,32,260,.201,nil,up)
 assert(gap>=-.061 and gap<=.101)
 for _,step in ipairs(steps) do assert(step>0 and step<=.045001) end
 x:reset()
 assert(#steps<=8 and x:lead(44)==nil)
end
-- Missing first verification, stale replies, too-large offsets and role
-- changes must never authorize new level clock writes.
for _,case in ipairs({{1600,.201,0},{4,300.5,0},{4,-1,0},{4,20,36}})do
 local x=Wave.new(nop)
 run(x,0,48,case[1],case[2],case[3])
 assert(#steps==0)
end
do
 local x=Wave.new(nop)
 sec=260
 for i=1,6 do
  local seq=assert(ask(x,i))
  x:receive({"waterR",seq,"nan"},"C",i+.16)
  x:receive({"waterR",seq,"271"},"C",i+.66)
  x:receive({"waterR",tostring(tonumber(seq)+1),"271"},"C",i+.18)
  assert(not x.reply and not x:lead(i+.7))
 end
 run(x,7,5,300,.10)
 assert(x:lead(12))
 x:tick(12,w,p,"H",true,nop)
 assert(not x:lead(12))
 run(x,13,5,306,.10)
 assert(x:lead(18))
 wid=42
 x:tick(18,w,p,"C",true,nop)
 assert(not x:lead(18))
 wid=41
end
print("PASS 20/140 and 140/20 ms asymmetric paths, bounded phase error, warmup, unconfirmed level, stale/invalid probe and transition guards")
-- A persistent clock reading is taken before the RTT packet traverses
-- the wire. Inter-frame poll delay should not count against the guest.
local originalClock=os.clock
local function trial(diff,leader,rate,forced,bad,frame)
 local now=0
 local delay=frame and .14 or .06
 os.clock=function()return now end
 local a={WorldTime=400,TimeOffset=350,IsActorBeingDestroyed=no,bOverrideTime=forced}
 local writes=0
 local c=Clock.new(nop,yes)
 c.actor=a
 local function tick(t)
  local before=a.WorldTime
  c:tick(t,w,"C",nop,leader)
  if a.WorldTime~=before then writes=writes+1 end
 end
 tick(now)
 for i=1,26 do
  local send=i*.30
  now=send+.08
  c:receive({"wt",tostring(i),("%.6f"):format(400+diff+send*rate+(bad and i%2*.22 or 0)),"350"},"C")
  a.WorldTime=a.WorldTime+(i==1 and now+delay or .3)*rate
  if frame then
   a.WorldTime=a.WorldTime-(delay+.001)*rate
   tick(now-.001)
   a.WorldTime=a.WorldTime+(delay+.001)*rate
  end
  tick(now+delay)
 end
 os.clock=originalClock
 return 400+diff+(now+delay)*rate-a.WorldTime,writes
end
for _,diff in ipairs({.08,.29,27.437})do
 local remaining,count=trial(diff,.08,1,false,false,false)
 assert(count==1 and math.abs(remaining)<.012,"persistent correction "..remaining)
end
local remaining,count=trial(10,.08,1,false,false,true)
assert(count==1 and math.abs(remaining)<.012)
for _,arg in ipairs({{.29,nil,1,false,false,false},{.31,.08,0,false,false,false},
 {-.23,.08,1,false,false,false},{.29,.08,1,true,false,false},{.31,.08,1,false,true,false}})do
 local _,count=trial(table.unpack(arg,1,6))
 assert(count==0)
end
-- A pair of old packets in one frame cannot establish that the guest is
-- really ahead. A normally spaced pair can confirm a large discrepancy.
for _,mode in ipairs({"burst","aged","fresh"})do
 local actor={WorldTime=500,TimeOffset=350,IsActorBeingDestroyed=no,bOverrideTime=false}
 local t=0
 os.clock=function()return t end
 local c=Clock.new(nop,yes)
 c.actor=actor
 c:tick(0,w,"C",nop,.08)
 local function receive(at,i,raw)
  t=at
  c:receive({"wt",tostring(i),tostring(raw),"350"},"C")
 end
 receive(mode=="burst" and 2.4 or mode=="aged" and .6 or 2.1,1,500.52)
 receive(mode=="aged" and .9 or 2.4,2,500.82)
 actor.WorldTime,t=502.4,2.4
 c:tick(t,w,"C",nop,.08)
 if mode=="fresh" then assert(actor.WorldTime<501)
 else assert(actor.WorldTime==502.4,mode) end
 os.clock=originalClock
end
print("PASS persistent day clock scheduling, bounded forward trim, no stale rewind or paused changes")

-- A normal acquisition first, then a
-- transport reset in the same world. All reads come from the existing doubles.
do
 local function restored()
  inject=false
  local x=Wave.new(nop)
  run(x,0,9,8,0)
  assert(x.verified==wid and #steps==0)
  x:reset()
  local t,applied=12,0
  local function reply(offset)
   t=t+.90
   sec=120+t+applied
   local seq=assert(ask(x,t))
   if offset==nil then return end
   local host=120+t+.060+offset
   sec=sec+.120
   local before=sec
   assert(x:receive({"waterR",seq,("%.5f"):format(host)},"C",t+.120))
   x:tick(t+.120,w,p,"C",true,nop)
   assert(sec>=before and sec<=before+.045001)
   applied=applied+sec-before
  end
  return x,reply
 end
 -- Four consistent samples can become obsolete when the host loses 69 ms.
 for _,offset in ipairs({-.020,.012,.024,.030}) do
  local x,reply=restored()
  for i=1,5 do reply(.049) end
  reply(offset)
  if offset>.025 then
   assert(#steps==1 and steps[1]<=offset-.00999,"latest deficit caps a trim")
  else assert(#steps==0,"latest probe contradicts an irreversible adjustment") end
 end
 -- A refused small write used to fit inside the absolute readback tolerance.
 do
  local x,reply=restored()
  inject=true
  for i=1,16 do reply(.042) end
  inject=false
  assert(#steps==1 and x.skip and not x.verified,"refused small trim must disarm")
  x:reset()
  run(x,31,10,151,.25)
  assert(#steps==0,"same-world reconnect must not rearm a failed write")
 end
 -- Two translated measurements require three fresh replies and the full
 -- cooldown. A missed probe or session reset drops the translated history.
 for _,why in ipairs({"steady","drop","reset","ordinary"}) do
  local x,reply=restored()
  local offset=why=="ordinary" and .120 or .29
  for i=1,6 do reply(offset) end
  assert(#steps==1)
  if why=="drop" then reply(nil) elseif why=="reset" then x:reset() end
  for i=1,2 do reply(offset) end
  assert(#steps==1)
  reply(offset)
  if why=="steady" then assert(#steps==2,"slow recovery")
  else
   assert(#steps==1,"insufficient fresh samples after "..why)
   for i=1,3 do reply(offset) end
   assert(#steps==2)
  end
 end
 for _,offset in ipairs({-.170,-.390}) do
  local _,reply=restored()
  for i=1,30 do reply(offset) end
  assert(#steps==0,"guest lead must never trigger a level write")
 end
 -- No answers for the first 15 seconds. Then 580 ms outbound and 20 ms
 -- inbound make a real guest lead of 170 ms look like a deficit of 110 ms.
 do
  local x=Wave.new(nop)
  sec,steps=7,{}
  ask(x,0)
  for i=1,12 do
   local t=15+i*.90
   sec=7+t
   local seq=assert(ask(x,t))
   sec=sec+.60
   x:receive({"waterR",seq,("%.5f"):format(7+t+.58-.17)},"C",t+.60)
   x:tick(t+.60,w,p,"C",true,nop)
  end
  assert(#steps==0 and not x.verified,"ambiguous late join must not jump")
 end
end
print("PASS probe reversal, refused small trim, lost reply, reconnect, recovery rate and guest lead")

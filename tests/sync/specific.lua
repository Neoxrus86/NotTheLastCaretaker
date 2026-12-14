-- Regression cases first observed with real paired Windows game processes.
local Core,R,Runtime = require("sync_core"),require("restore_ids"),require("runtime_actor")
local beam="/Game/Data/Assets/Loot/New/Metal/DA_ItemLoot_Trash_Metal_Beam_03.DA_ItemLoot_Trash_Metal_Beam_03"
local class="/Game/Blueprints/BP_DynamicMeshActor.BP_DynamicMeshActor_C"
local deck="BP_Boat_Barge_C"
local function pose(x,y,z,b)
 return {x=x,y=y,z=z,p=1.5,w=1.6,r=.2,binding=b,f=deck}
end
local function side(role)
 local s={t=0,events={},spawned=0,removed=0}
 local api={
   send=function(v)s.events[#s.events+1]=v end, now=function()return s.t end, log=function()end,
   describe=function(h)return h.d end, pose=function(h)s.reads=(s.reads or 0)+1;return h.r end,
   move=function(h,v) s.moved=h;h.r=v end,world=function(v)return v end,
   cargoAllowed=Runtime.cargo, hand=function()end,
   grabbed=function()if s.grab then return s.grab.pid,s.grab end end,
   destroy=function()s.removed=s.removed+1 end, canSpawn=function()return true end,
   spawn=function(r)s.spawned=s.spawned+1;return tostring(500+s.spawned),{r=r}end,
   savedItem=function(a,pid,r)return a.pid==pid and not s.invalid end,
 }
 s.c=Core.new(api,role)
 s.c.connected=true
 function s:step(t)self.t=t;self.c:tick()end
 function s:item(pid,n,x)
   local h={pid=pid,d={items=beam.."="..n,class=class,x=113,y=227,z=51,p=1,w=1,r=1},r=pose(x,15,16,"L")}
   self.c:note(pid);self.c:itemBegin(pid,h,false);return h
 end
 return s
end
local pidA,pidB="-9223372036854775807","-9223372036854775806"
local nidA,nidB="H"..pidA,"C"..pidA
local h=side("H")
for _,p in ipairs({{pidA,nidA},{pidB,nidB}}) do
 local pid,n=table.unpack(p)
 h:item(pid,1,5)
 h.c.spawned[n]=pid
 h.c.n2l[n]=pid
 h.c.l2n[pid]=n
end
h.c:snapshot()
assert(#h.events==2)
local function feed(c,t)
 for _,e in ipairs(h.events) do c.c:receive(e) end
 c:step(t)
end
local c=side("C")
local a,b=c:item(pidA,1,11),c:item(pidB,1,22)
feed(c,1); feed(c,2)
assert(c.spawned==0 and c.c:loc(nidA)==pidA and c.c:loc(nidB)==pidB and c.c:net(pidB)==nidB)
c.c:receive("M\t"..nidB.."\t21\t2\t11\t0\t30\t0\t"..deck.."\t1\t\tL")
assert(c.moved==b and a.r.x==11 and b.r.x==21)
c.c:receive("D\t"..nidB.."\t");feed(c,3)
assert(c.removed==1 and c.spawned==0)
local mismatch=side("C")
mismatch:item(pidA,4,5);mismatch.c:note(pidB)
feed(mismatch,1);mismatch:step(9);feed(mismatch,10)
assert(mismatch.spawned==0 and next(mismatch.c.n2l)==nil and mismatch.removed==0)
local none=side("C")
feed(none,1);feed(none,2)
assert(none.spawned==2)
local blocked=side("H")
feed(blocked,1)
assert(blocked.spawned==0)
local third=side("C")
third.c:note(pidA);third.c:note(pidB);feed(third,1);third:item(pidA,1,5);third:step(2)
assert(third.c:loc(nidA)==pidA and third.spawned==0)
assert(R.runtime(pidA) and not R.runtime("0") and not R.runtime("-12345678912345678912"))
assert(not R.source("C","H"..pidA,pidB) and not R.source("H","C"..pidA,pidB))
local invalid=side("H")
local nline="N\tC"..pidA.."\t"..class.."\t120\t2\t2\t0\t0\t0\t"..beam.."=1"
for _,pattern in ipairs({"=0","=01","=10000","=1;"..beam.."=2","=1;","=1!","=1\t"..pidB}) do invalid.c:receive(nline:sub(1,-3)..pattern) end
invalid.c:receive((nline:gsub("BP_DynamicMeshActor_C","BP_RandomActor_C")))
invalid.c:receive((nline:gsub("Game/Data/Assets","Game/Other")))
invalid.c:receive((nline:gsub("Trash_Metal_Beam_03=","Trash_Metal_Hammer=")))
invalid:step(1)
assert(invalid.spawned==0 and not next(invalid.c.remoteQ))
invalid.c:receive(nline);invalid:step(2);assert(invalid.spawned==1)
print("PASS exact host save IDs, both origins, delayed registration, replay, conflict, refused invalid creation")
do
 local s=side("C")
 local body=s:item(pidA,1,120)
 s.grab=body;s:step(.2);s.grab=nil
 for j=5,600 do
   local x=j*.05
   body.r=pose(math.min(590,120+x*20),12,110,x<23.5 and "L" or "V")
   s:step(x)
 end
 assert(not s.c.trail[pidA] and not s.c.cargo.follow[pidA])
 assert(s.events[#s.events]:match("^M\t"..pidA:gsub("%-","%%-").."\t590\t.*release\tV$"),s.events[#s.events])
 assert(#s.events<270 and s.reads<275,"tail must not scan at full rate")
 local b=s:item(pidB,1,14)
 s.grab=b;s:step(31);s.grab=nil
 for i=1,120 do s:step(31+i*.05) end
 assert(s.c.cargo.follow[pidB])
 s.c:receive("M\t"..pidB.."\t11\t2\t6\t0\t0\t0\t"..deck.."\t1\t\tL")
 assert(not s.c.cargo.follow[pidB] and not s.c.trail[pidB] and s.moved==b)
 print("PASS loose beam tracked through 23.5s on deck, native weld and handoff, packets="..#s.events)
end
do
 local s=side("C")
 local c=s.c
 local body={}
 local old=pidA..":BP_Inventory_PlayerBox_Small_C"
 local key="newC"..pidB..":BP_Inventory_PlayerBox_Small_C"
 local reg={mover=old,box=old,power=old,keys={old.."#mod",old.."#fix"},machine={old.."#inv1"},socks={{old.."/Panel",123}}}
 c.movers[old]=body
 c.inOrder={[old.."#mod"]=true,[old.."#fix"]=true}
 c.order={table.unpack(reg.keys)}
 c.states[old.."#mod"]={h=body};c.states[old.."#fix"]={h=body}
 local chests={boxes={[old]={h={a=body},pending=true}},parked={}}
 local boxes={boxes={[old.."#inv1"]={h=body}},shared={}}
 local power={mods={[old]={h=body}},order={old}}
 local sock,mod={[123]=old.."/Panel"},{}
 c.socks[sock[123]]={h=body}
 c.sockOrder={sock[123]}
 c.links[sock[123]]="P"
 c.links.P=sock[123]
 local function restore()return R.module(c,reg,body,old,key,chests,boxes,power,sock,mod,17)end
 assert(not restore() and c.movers[old]==body and not c.movers[key])
 chests.boxes[old].pending=nil
 c.held=old;assert(not restore());c.held=nil
 c.modTomb[key]=true;assert(not restore());c.modTomb[key]=nil
 assert(restore() and not restore())
 assert(not c.movers[old] and c.movers[key]==body and reg.mover==key)
 assert(reg.box==key and mod[17]==key and chests.boxes[key].h.a==body and not chests.boxes[old])
 assert(power.mods[key].h==body and power.order[1]==key and boxes.boxes[key.."#inv1"].h==body)
 assert(sock[123]==key.."/Panel" and c.links.P==sock[123] and c.links[sock[123]]=="P")
 assert(c.order[1]==key.."#mod" and c.order[2]==key.."#fix")
 print("PASS loaded chest and module reindex, refusal with pending transfer / held / tomb")
end
do
 local Wave=require("wave_clock")
 local seconds,real,writes=3,0,0
 local w={IsValid=function()return true end,GetAddress=function()return 12 end}
 local function valid(o)o.IsValid=w.IsValid;return o end
 local p=valid({GetWorld=function()return w end,IsAlive=w.IsValid,IsActorBeingDestroyed=function()return false end,GetAddress=function()return 42 end})
 local pc=valid({Pawn=p,IsLocalController=w.IsValid})
 p.GetController=function()return pc end
 local sub=valid({GetWorld=p.GetWorld,GetFullName=function()return "Ocean" end,GetAddress=function()return 46 end,GetWaterTimeSeconds=function()return seconds end})
 local lib=valid({GetWorldTimeSeconds=sub.GetWaterTimeSeconds,SetWorldTimeSeconds=function(_,u,t)
   assert(u==w and t>=seconds and t<=seconds+300)
   seconds=t;writes=writes+1
 end})
 local g=valid({GetCurrentState=function()return {ToString=function()return "Playing" end}end})
 function FindAllOf(k)assert(k=="WaterSubsystem");return {sub} end
 function StaticFindObject()return lib end
 function FindFirstOf()return g end
 local function trial(shift,jitter,stall)
  seconds,real,writes=4,0,0
  local guest=Wave.new(function()end)
  local seq
  local function tx(s)seq=s:match("^h\twaterQ\t(%d+)$") or seq end
  for i=1,24 do
   guest:tick(real,w,p,"C",true,tx)
   if seq then
    guest:receive({"waterR",seq,tostring(4+real+shift+(jitter and i%2 or 0))},"C",real+.1)
    seq=nil
   end
   real=real+.1;if not stall then seconds=seconds+.1 end
   guest:tick(real,w,p,"C",true,tx)
   real=real+.36;if not stall then seconds=seconds+.36 end
  end
  guest:reset()
  return writes,seconds-4-real
 end
 local count,x=trial(166)
 assert(count==1 and math.abs(x-166)<.1)
 assert(trial(-1)==0 and trial(301)==0 and trial(22,true)==0 and trial(21,false,true)==0)
 print("PASS clock stable late join, refusal on backwards / too large / jitter / paused")
end

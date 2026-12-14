-- A fresh guest loads a newer host archive while the printer output
-- still has a session ID on H. Mock native objects, not the protocols.
local dir=...
local Core,Runtime,Printer=require("sync_core"),require("runtime_actor"),require("printer_mount")
local Net=require("network")
local file=assert(io.open(dir.."/world_sync.lua","rb"))
local source=file:read("a");file:close()
local function section(a,b)return source:sub(assert(source:find(a,1,true)),assert(source:find(b,1,true))-1) end
local native=section("function api.describe(a)","function api.label(a)")..section("function api.savedItem(a,pid,r)","function api.spawn(r)")
local pid,previous="-9223372036854775806","-9223372036854775807"
local chip={"Props/BP_PartsBox.BP_PartsBox_C","DA_Part_LogicChip"}
local beam={"BP_DynamicMeshActor.BP_DynamicMeshActor_C","DA_Prop_Beam_Long"}
local function asset(name)return "/Game/Data/Assets/Parts/"..name.."."..name end
local function handle(address)
 return {IsValid=function()return true end,GetAddress=function()return address end}
end
FName=function(x)return x end
local function side(role,part)
 local s={t=0,wire={},removed=0,spawns=0,moved={},world=handle(1)}
 local a,pc,sub,reg,kind,it,inv=handle(2),handle(3),handle(4),{pid=pid},handle(5),handle(6),handle(7)
 a.X,a.count,a.flags,a.InternalInventory=10,1,3,inv
 it.path,kind.path=asset(part[2]),"/Game/Blueprints/"..part[1]
 pc.PersistentUniqueIdRuntime,pc.RuntimeActorClass=tonumber(pid),kind
 function pc:GetOwner()return a end
 function a:GetWorld()return s.world end
 function a:GetClass()return kind end
 function a:K2_GetActorLocation()return {X=self.X,Y=25,Z=16} end
 function a:ActorHasTag(t)return t=="PersistentRuntimeSpawned" end
 function sub:IsPersistentActor(obj)return obj==a end
 function sub:GetPersistentActorComponent(obj)assert(obj==a);return pc end
 function inv:GetAllItems()return {it} end
 function inv:GetNumItems(k)assert(k==it);return a.count end
 local function pose(obj)return {x=obj.X,y=25,z=16,p=1,w=2,r=3} end
 local api={
  send=function(l)s.wire[#s.wire+1]=l end,now=function()return s.t end,log=function(m)s.log=m end,
  hand=function()end,grabbed=function()if s.held then return pid,a end end,
  pose=function(obj)
   local r=pose(obj);r.f="BP_Boat_Barge_C";r.binding=s.deck and "V" or "L"
   if s.deck then r.weld={p=1,w=2,r=3} end
   return r
  end,
  world=function(r)return r end,cargoAllowed=Runtime.cargo,canSpawn=function()return true end,
  spawn=function()s.spawns=s.spawns+1;return pid,a end,
  label=function()return part[2] end,
  destroy=function(o)assert(o==a);s.removed=s.removed+1 end,
  move=function(o,v)assert(o==a);s.moved[#s.moved+1]=v end,
 }
 local env=setmetatable({
  api=api,subsystem=sub,world=s.world,byAddr={[2]=reg},W={runtime=Runtime},pose=pose,
  path=function(o)return o.path end,ok=function(o)return o and o:IsValid() end,
  kindOf=function()return {item=true} end,dying=function()return false end,
  try=function(f)return f()end,pidOf=function()return tostring(pc.PersistentUniqueIdRuntime)end,
  xa={read=function(h)
   assert(h.a==a and h.inv==inv)
   return {{path=it.path,flags=a.flags,n=a.count,hex=""}}
  end}
 },{__index=_G})
 assert(load(native,"@saved-item-adapter","t",env))()
 s.c=Core.new(api,role);s.c.connected=true
 s.a,s.pc,s.sub,s.reg,s.kind,s.asset=a,pc,sub,reg,kind,it
 function s:tick(t)self.t=t;self.c:tick() end
 function s:deliver(h)
  h.t=self.t
  for _,line in ipairs(self.wire)do h.c:receive(line)end
  self.wire={}
 end
 return s
end
local function pair(part,origin)
 local h,c=side("H",part),side("C",part)
 h.c:note(previous)
 c.c:note(pid);c.c:itemBegin(pid,c.a,false)
 local n=origin=="C" and "C"..previous or "H"..pid
 if origin=="C" then
  c.c:sendSpawn(n,c.c.api.describe(c.a));c:deliver(h)
 else h.c:itemBegin(pid,h.a,true) end
 h:tick(1);h.wire={};h.c:snapshot()
 assert(#h.wire==1 and h.c:net(pid)==n and not h.c:trusted(pid) and c.c:trusted(pid))
 assert(h.wire[1]:find("\t"..pid.."\t3",1,true))
 return h,c,n,h.wire[1]
end
local function transfer(part,origin,mode)
 local h,c,n,offer=pair(part,origin)
 if mode=="early" then c.c:receive(offer);c:tick(1) end
 if mode=="second" then
  c.held=true;c:tick(1.05);c:deliver(h)
  c.held=false;c:tick(1.11);c:deliver(h)
 end
 c.held=true;c.a.X=101
 c:tick(1.2);c:deliver(h)
 if mode~="early" then assert(#h.moved==0 and c.c:net(pid)==pid)end
 if mode=="after" then c.held=false end
 if mode=="rejoin" then
  for _,side in ipairs({c,h})do
   Net.role=side.c.tag;Net.connected=false;Net.syncStart(side.c,1.21)
   Net.connected=true;Net.syncStart(side.c,1.25)
   side.wire={}
  end
  h.c.cargo.touched[pid]=true;h.c:snapshot()
  assert(#h.wire==2 and h.wire[1]==offer and h.wire[2]:find("\tsnapshot\t",1,true))
  h:deliver(c)
 end
 c.c:receive(offer);c:tick(1.3);c:deliver(h)
 local linked=c.c:net(pid)==n and c.c:loc(n)==pid and c.c.spawned[n]==pid
 assert(c.c.items[pid]==c.a and c.spawns==0 and c.removed==0 and #c.moved==0)
 local printer=Printer.new(c.c)
 printer:tick(1.31,"epoch",c.world)
 local stale=table.concat({"f6","epoch",1,n,65,part[2],500,0,0,0,0,0},"\t")
 if linked then assert(printer:receive(stale,1.32))else printer:receive(stale,1.32)end
 assert(not printer.pending[n])
 if mode=="after" then
  c.deck=true;c:tick(1.38);c:deliver(h)
  assert(#h.moved==0,"release without a paired hand must not weld")
  c.deck=false;c.held=true
 end
 c.a.X=180;c:tick(1.45);c:deliver(h)
 c.held=false;c.deck=true;c.a.X=185
 c:tick(1.55);c:deliver(h)
 local last=h.moved[#h.moved]
 local weld=last and last.handRelease and last.weld and last.x==185
 local g=c.c.cargo.grips[pid]
 local paired=weld and last.grip and g and g.done and last.grip.mark==g.mark
 c.c:receive(offer);c:tick(1.65);c:deliver(h)
 c:tick(10);c:deliver(h)
 if paired then
  local function rest(seq,mark)
   local fields={"f6","epoch",seq,n,65,part[2],500,0,0,0,0,0,"rest",mark}
   assert(printer:receive(table.concat(fields,"\t"),10+seq/100))
   return printer.pending[n]
  end
  assert(not rest(2,"C99"))
  assert(rest(3,last.grip.mark),"a paired hand must allow the matching observation")
  assert(not rest(4,"H99"))
 end
 c.c:itemEnd(pid,0,part[2]);c:tick(10.6)
 local del=c.wire[#c.wire]
 c:deliver(h);c.c:receive(offer);c:tick(11.2)
 assert(linked and paired and h.removed==1 and del=="D\t"..n.."\t"..part[2]
   and c.spawns==0 and c.removed==0 and c.c.tomb[n] and h.c.tomb[n],
   ("linked=%s moves=%d paired=%s removed=%d %s"):format(tostring(linked),#h.moved,tostring(paired),h.removed,tostring(c.log)))
end
local cases,fail=0,{}
local function run(name,fn,...)
 cases=cases+1
 local ok,err=pcall(fn,...)
 if not ok then fail[#fail+1]=name.." "..tostring(err) end
end
for _,part in ipairs({chip,beam})do
 for _,origin in ipairs({"H","C"})do
  for _,mode in ipairs({"early","held","second","after","rejoin"})do
   run(part[2].." "..origin.." "..mode,transfer,part,origin,mode)
  end
 end
end
for name,alter in pairs({
 asset=function(c)c.asset.path=asset("DA_Part_Different")end,
 count=function(c)c.a.count=2 end,
 flags=function(c)c.a.flags=2 end,
 class=function(c)c.kind.path="/Game/Blueprints/"..beam[1] end,
 native=function(c)c.pc.PersistentUniqueIdRuntime=tonumber(previous)end,
 world=function(c)c.world=handle(22)end,
 removed=function(c)c.c.tomb[pid]=true end,
 pending=function(c)c.c.endQ[pid]={t=8}end,
 registry=function(c)c.reg.pid=previous end,
 range=function(c)c.a.X=251 end,
 persistent=function(c)c.sub.IsPersistentActor=function()return false end end,
 unflagged=function(c,captured)return captured:sub(1,-3)end,
})do
 run(name,function()
  local h,c,n,offer=pair(chip,"H")
  c.held=true;c:tick(1.2);c:deliver(h)
  offer=alter(c,offer) or offer
  c.c:receive(offer);c:tick(1.3);c:deliver(h)
  c.held=false;c.c:receive(offer);c:tick(1.5);c:deliver(h)
  assert(not c.c.n2l[n] and not c.c.l2n[pid] and c.c.uncertainSpawn[n])
  assert(c.spawns==0 and #h.moved==0 and h.removed==0 and c.removed==0)
 end)
end
print("Saved outputs "..(cases-#fail).."/"..cases)
assert(#fail==0,table.concat(fail,"\n"))

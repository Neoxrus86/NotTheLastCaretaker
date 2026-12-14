-- Offline tests with stub Unreal objects. No game required.
local dir=(...) or debug.getinfo(1,"S").source:sub(2):match("^(.*)[/\\]") or "."
local function module(name) return assert(loadfile(dir.."/"..name..".lua"))() end
local Printer,Presence=module("fabricator_visual"),module("peer_presence")
local originalFind,originalStatic=FindAllOf,StaticFindObject
local makeId=0
local function obj(name)
  makeId=makeId+1
  local id=makeId
  local o={name=name}
  function o:GetAddress() return id end
  function o:IsValid() return not self.invalid end
  function o:GetFName() return {ToString=function()return name end} end
  function o:GetFullName() return self.full or name end
  function o:GetClass() return self.cls end
  function o:GetWorld() return self.world end
  function o:IsActorBeingDestroyed() return self.dying or false end
  function o:K2_GetActorLocation() return {X=self.x or 0,Y=0,Z=0} end
  function o:GetOwner() return self.owner end
  function o:IsAlive() return not self.dead end
  return o
end
local world,other=obj("world"),obj("other")
local logs={}
local function log(s) logs[#logs+1]=s end
local function player(label)
  local p=obj(label)
  p.cls,p.world=obj("BP_FirstPersonCharacter_New_C"),world
  function p:GetController() return self.pc end
  function p:GetActorEnableCollision() return self.collide end
  p.collide=false
  p.bCanBeDamaged=false
  local a=obj("attractor")
  a.owner,a.Enabled,a.Multiplier,a.AttractedParticles=p,false,0,{}
  p.VoyageSwarmAttractor=a
  local s=obj("source")
  s.owner,s.RegisterAsSourceForSenses,s.reg,s.unreg=p,{},0,0
  function s:RegisterForSense(cls) self.RegisterAsSourceForSenses[1]=cls end
  function s:RegisterWithPerceptionSystem() self.reg=self.reg+1 end
  function s:UnregisterFromPerceptionSystem() self.unreg=self.unreg+1 end
  p.AIPerceptionStimuliSource=s
  return p
end
local own,peer=player("local"),player("remote")
own.bCanBeDamaged=true
own.pc=obj("controller")
own.VoyageSwarmAttractor.Enabled=true
own.VoyageSwarmAttractor.Multiplier=1
local sight,itCls,item=obj("sight"),obj("VoyageItem"),obj("DA_Battery")
local npcCls,aiCls=obj("controller"),obj("ai")
item.full="VoyageItem /Game/Items/DA_Battery.DA_Battery"
function item:IsA(c) return c==itCls end
local actors,unexpected,worlds={},0,{}
function StaticFindObject(p)
  if p=="/Script/Voyage.VoyageNPCSimpleAIController" then return npcCls end
  if p=="/Script/Voyage.VoyageAIComponent" then return aiCls end
  if p=="/Script/AIModule.AISense_Sight" then return sight end
  if p=="/Script/Voyage.VoyageItem" then return itCls end
  if p=="/Game/Items/DA_Battery.DA_Battery" then return item end
end
function FindAllOf(cls)
  if cls=="BP_Module_Fabricator_C" then return actors end
  if cls=="VoyageNPCBaseCharacter" then return worlds end
  return {}
end
local function machine(id,x)
  local o=obj("machine")
  o.key,o.x,o.world,o.cls=id,x,world,obj("BP_Module_Fabricator_C")
  local c=obj("VoyageFabricator")
  c.ItemQueue={}
  c.owner=o
  c.ProgressTimerMax=8
  c.ProgressTimerRemaining=6
  function c:HasWork() return #self.ItemQueue>0 end
  function c:IsPaused() return self.paused or false end
  function c:QueueItem() unexpected=unexpected+1 end
  function c:SetPaused() unexpected=unexpected+1 end
  o.VoyageFabricator=c
  o.starts,o.stops,o.updates,o.sw=0,0,0,0
  function o:StartFabVisualization(it) assert(it==item) self.starts=self.starts+1 end
  function o:StopFabVisualization() self.stops=self.stops+1 end
  function o:UpdateProgress(v) self.progress=v self.updates=self.updates+1 end
  o["Switch Effects"]=function(a,on) a.effects=on a.sw=a.sw+1 end
  return o,c
end
local function key(a) return a.key end
local output={}
local function send(msg) output[#output+1]=msg end
local sender=Printer.new(log,send,key)
local observer=Printer.new(log,function() unexpected=unexpected+1 end,key)
local a,localQ=machine("newH123:BP_Module_Fabricator_C",100)
local b,remoteQ=machine(a.key,120)
local function sync(now)
  actors={a}
  sender:tick(now,world,own,true)
  local packet=output[#output]
  assert(packet and observer:receive(packet,now),packet)
  assert(not observer:receive(packet,now))
  actors={b}
  observer:tick(now,world,own,true)
end
localQ.ItemQueue={{Item=item}}
sync(0)
assert(b.starts==1 and b.stops==0 and b.effects and b.progress==.25)
localQ.ProgressTimerRemaining=4
sync(.2)
assert(b.starts==1 and b.progress==.5)
localQ.paused=true
sync(.4)
assert(b.effects==false and b.starts==1 and b.stops==0)
localQ.paused=false
sync(.6)
assert(b.effects==true)
localQ.ItemQueue={}
sync(.8)
assert(b.stops==1 and b.effects==false and #remoteQ.ItemQueue==0)
localQ.ItemQueue={{Item=item}}
sync(1)
assert(b.starts==2 and b.stops==1)
observer:tick(3.1,world,own,true)
assert(b.stops==2 and not b.effects)
assert(not observer:receive("v\t9\tfake\trun\t../../Bad\t123\t0\t0\t0",3.2))
assert(not observer:receive(output[1].."\tx",3.2))
assert(not observer:receive("v\t9\tfake\trun\t/Game/A.B\t1001\t0\t0\t0",3.2))
sync(3.5)
assert(b.starts==3)
observer:tick(3.6,world,own,false)
assert(b.stops==3 and not b.effects)
remoteQ.ItemQueue={{Item=item}}
local busy=Printer.new(log,function()end,key)
actors={b}
assert(busy:receive(output[1],0))
busy:tick(0,world,own,true)
assert(b.starts==3 and #remoteQ.ItemQueue==1)
remoteQ.ItemQueue={}
local ambiguous=Printer.new(log,function()end,key)
actors={b,machine(b.key,160)}
assert(ambiguous:receive(output[1],0))
ambiguous:tick(0,world,own,true)
assert(b.starts==3)
assert(unexpected==0)
-- Current fabrication can be the second queue item. Invalid native indexes are not read.
localQ.ItemQueue={{Item=obj("unknown")},{Item=item}}
localQ.CurrentFabricationId=42
function localQ:GetQueueIndexByFabricationId(id) assert(id==42) return self.idx end
setmetatable(localQ.ItemQueue,{__index=function()unexpected=unexpected+1 error("out of range")end})
localQ.idx=1
local qPrinter=Printer.new(log,send,key)
actors={a}
local nOut=#output
qPrinter:tick(4,world,own,true)
assert(#output==nOut+1 and output[#output]:find("DA_Battery"))
localQ.idx=-1
qPrinter:tick(4.2,world,own,true)
assert(output[#output]:find("end") and unexpected==0)
actors={}
local function setupHands(a)
  local anim,fx,q=obj("anim"),obj("fx"),obj("personal")
  anim.cls,anim.CraftWeight=obj("ABP_Manny_New_C"),0
  a.Mesh={GetAnimInstance=function() return anim end}
  fx.owner,fx.cls,fx.on=a,obj("NiagaraComponent"),false
  function fx:IsActive() return self.on end
  function fx:Activate(b) assert(b==false) self.on=true end
  function fx:Deactivate() self.on=false end
  a.CraftingFX=fx
  q.owner=a
  function q:HasWork() return self.job==true end
  function q:IsPaused() return self.paused==true end
  a.VoyageFabricator=q
  return anim,fx,q
end
local localAnim,_,personal=setupHands(own)
local otherAnim,otherFX=setupHands(peer)
own.bCraftingFXActive,localAnim.CraftWeight,personal.job=true,.42,true
local hSender=Printer.new(log,send,key)
local hReceiver=Printer.new(log,function() end,key)
hSender:tick(5,world,own,true)
assert(output[#output]=="v\t1\t@hands\trun\t420")
assert(hReceiver:receive(output[#output],5))
hReceiver:tick(5,world,own,true,own)
assert(not own.CraftingFX.on and localAnim.CraftWeight==.42)
hReceiver:tick(5.2,world,own,true,peer)
assert(otherFX.on and otherAnim.CraftWeight==.42)
assert(not hReceiver:receive("v\t2\t@hands\trun\t1001",5.2))
personal.paused=true
hSender:tick(5.4,world,own,true)
assert(hReceiver:receive(output[#output],5.4))
hReceiver:tick(5.4,world,own,true,peer)
assert(not otherFX.on and otherAnim.CraftWeight==0)
assert(hReceiver:receive("v\t3\t@hands\trun\t750",6))
hReceiver:tick(6,world,own,true,peer)
hReceiver:tick(8.1,world,own,true,peer)
assert(not otherFX.on and otherAnim.CraftWeight==0)
own.bCraftingFXActive=false
local target=Presence.new(log)
local pose="1,2,3,4,5,0,0,0"
local sensor,attract=peer.AIPerceptionStimuliSource,peer.VoyageSwarmAttractor
local function call(t,host,connected,a) target:tick(t,world,own,a or peer,host,connected) end
target:pose(0,"a,0,0,1,2,3,4,0")
call(0,true,true)
assert(sensor.reg==0)
target:pose(.1,pose)
call(.1,false,true)
assert(sensor.reg==0)
target:pose(.2,pose)
call(.2,true,true,own)
assert(own.AIPerceptionStimuliSource.reg==0)
peer.pc=obj("possessed")
target:pose(.8,pose)
call(.8,true,true)
assert(sensor.reg==0)
peer.pc=nil
peer.world=other
call(1.3,true,true)
assert(sensor.reg==0)
peer.world=world
call(1.8,true,true)
assert(sensor.reg==1 and sensor.RegisterAsSourceForSenses[1]==sight)
assert(attract.Enabled and attract.Multiplier==1)
call(2.3,true,true)
assert(sensor.reg==1)
call(4,true,true)
assert(sensor.unreg==1 and not attract.Enabled)
target:pose(5,pose)
call(5,true,true)
assert(sensor.reg==2 and attract.Enabled)
call(5.1,true,false)
assert(sensor.unreg==2 and not attract.Enabled)
assert(not peer.bCanBeDamaged and not peer.collide and own.bCanBeDamaged)
assert(own.VoyageSwarmAttractor.Enabled and own.AIPerceptionStimuliSource.unreg==0)
-- A single nearby unoccupied hostile sees the clone, far/busy/ineligible ones do not.
local function npc(opts)
  local a,c,brain=obj("npc"),obj("simple"),obj("brain")
  a.cls,a.world,a.x=obj("BP_NPC_Shark_C"),world,opts.x or 350
  c.world,c.TargetGiveUpDistance=world,opts.radius or 2500
  c.CurrentTarget,c.FriendlyTarget,c.n=opts.target,opts.friend,0
  brain.owner=a
  function a:GetController() return c end
  function a:GetComponentByClass(cls) assert(cls==aiCls) return brain end
  function a:CanAggroTarget(b) return not opts.dry and b==peer end
  function brain:IsAggressiveTowards(b) return b==peer and (opts.attitude or 1) or 0 end
  function c:IsA(cls) return cls==npcCls end
  function c:GetFocusActor() return opts.focus end
  function c:CheckAggroTargetValidity(b) return not opts.skip and b==peer end
  function c:LineOfSightTo(b,v,alt)
    if opts.busyNow then self.CurrentTarget=own end
    return b==peer and v.X==0 and alt==false and not opts.hidden
  end
  function c:SetCurrentTarget(b)
    assert((not b and self.CurrentTarget==peer) or (b==peer and self.CurrentTarget==nil))
    self.CurrentTarget=b self.n=self.n+1
  end
  worlds[#worlds+1]=a
  return c
end
own.x=2000
local selectOne,moved=npc({}),npc({})
local rejected={}
for _,opts in ipairs({{target=own},{focus=own},{friend=own},{dry=true},{hidden=true},{busyNow=true},
    {attitude=0},{attitude=-1},{skip=true},{x=1500},{x=1100},{radius=300}}) do
  rejected[#rejected+1]=npc(opts)
end
target:pose(9,pose)
call(9,true,true)
assert(selectOne.CurrentTarget==peer and selectOne.n==1 and moved.n==1)
for _,c in ipairs(rejected) do assert(c.n==0) end
moved.CurrentTarget=own
call(11,true,true)
assert(selectOne.CurrentTarget==nil and selectOne.n==2 and moved.n==1 and moved.CurrentTarget==own)
target:pose(12,pose)
target:pose(12.1,"bad")
call(12.2,true,true)
assert(selectOne.n==2)
for _,s in ipairs({pose..",foo",pose..",?",pose..",boat,1,2,3,4,5",
  "1,2,3,4,5,0,0,NaN","1,2,3,4,5,1,2,3","1,2,3,4,5,0,0,100000000"}) do
  target:pose(12.3,s)
  assert(target.last==nil)
end
target:pose(12.4,pose..",TestBoAt_1,1,2,3,4")
assert(target.last and target.last.x==1)
-- Keep only existing attraction of an already verified, still avatar.
worlds={}
local function stand(last)
  target:reset()
  attract.AttractedParticles={3}
  peer.x=1
  for t=20,22 do target:pose(t,t==22 and last or pose);call(t,true,true) end
  assert(attract.Enabled)
end
stand(pose);call(26.7,true,true)
assert(attract.Enabled and target.last.held and target.last.t==22)
assert(target:interest({X=1,Y=2,Z=3},26.7)>1e8)
call(27.4,true,true);assert(not attract.Enabled)
stand(pose);call(24,true,true);call(24.1,true,false);assert(not attract.Enabled)
stand(pose);attract.AttractedParticles={};call(24,true,true);assert(not attract.Enabled)
stand(pose);peer.x=150;call(24,true,true);assert(not attract.Enabled)
for _,input in ipairs({"1,2,3,4,5,0,0,23","1,2,3,4,5,1,0,0","25,2,3,4,5,0,0,0",
    pose..",boat,1,2,3,4"}) do
  stand(input);call(24,true,true);assert(not attract.Enabled)
end
FindAllOf,StaticFindObject=originalFind,originalStatic
print("ST4 simulated UE4SS OK, native queues untouched, activity gated by pose and role")

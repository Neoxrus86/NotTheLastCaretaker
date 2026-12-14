-- Real protocol and movement adapter with synthetic UE objects.
local Mob,S=require("mobs"),require("shark_sync")
local cls="BP_NPC_Shark_C"
local key="-77:"..cls
local function object(addr)
  return {GetAddress=function() return addr end,IsValid=function()return true end}
end
local w,r,a,p,c=object(1),object(2),object(3),object(4),object(5)
a.class,a.RootComponent,a.PersistentComponent=cls,r,c
a.EnableBasicSwimming=true
function a:IsActorBeingDestroyed()return false end
function a:IsAlive()return not self.dead end
function a:GetWorld()return w end
function a:GetClass()return {GetFName=function()return {ToString=function()return a.class end} end}end
function p:GetWorld()return w end
function p:IsAlive()return true end
p.x=0
function p:K2_GetActorLocation()return {X=self.x,Y=0,Z=0}end
a.l={X=3000,Y=0,Z=0}
function a:K2_GetActorLocation()return self.l end
function a:K2_TeleportTo(q,rot)self.l=q;self.rot=rot;self.jumps=(self.jumps or 0)+1;return true end
function a:K2_SetActorRotation(rot,teleport)assert(teleport);self.rot=rot end
function c:GetOwner()return a end
function r:GetOwner()return a end
c.PersistentUniqueIdRuntime=-77
function r:IsSimulatingPhysics(n)assert(n=="None");return not self.stopped end
function r:GetPhysicsLinearVelocity(n)assert(n=="None");return {X=80,Y=-30,Z=5}end
function r:SetPhysicsLinearVelocity(v,add,n)
  assert(not add and n=="None" and a.EnableBasicSwimming==false)
  self.writes=(self.writes or 0)+1
  self.last=v
end
local b=S.new(function()return "None" end,function()end)
local t=15.4
local clock={seq=57,start=15,ready=15.1,lead=.085}
local peer={last={x=0,y=100,z=0,t=15}}
local rot={Pitch=7,Yaw=97,Roll=-9}
local v=b:sample(a,key,w,clock,t,rot)
assert(v and v.x==80 and v.y==-30 and v.z==5 and v.p==7 and v.r==-9 and v.ms==400)
assert(not b:sample(a,key,w,{},t,rot) and not b:sample(a,"-1:"..cls,w,clock,t,rot))
local sent={}
local function text(...)
  local out={}
  for i,k in ipairs({...})do out[i]=tostring(k) end
  return out
end
local count=0
local api={now=function()return t end,connected=function()return true end,
    log=function()end,npcAlive=function()return true end,
    send=function(...)sent[#sent+1]=text(...)end,
    npcPose=function(q,k)assert(k==key and q==a);return {x=3000,y=0,z=0,w=97,shark=v,target="H"}end,
    npcMove=function(q,x,y,z,yaw,label,k,u)
      count=count+1
      assert(q==a and label=="H" and k==key)
      if u then assert(b:offer(q,k,u,x,y,z,yaw,w,p,peer,clock,t)) end
    end}
local host,guest=Mob.new(api),Mob.new(api)
host.host=true
for _,side in ipairs{host,guest}do side:npcAdd(key,a)end
host:tickNpcs(t);host:tickNpcs(t+.1);host:tickNpcs(t+.35)
assert(#sent==2 and #sent[1]==14 and sent[1][1]=="U" and sent[1][7]=="H")
local packet=sent[1]
host:receive(packet)
for _,pair in ipairs{{2,"7:other"},{3,"NaN"},{6,"-721"},{7,"other"},{8,"2001"},{8,"1e3"},{9,"-1999"},
    {10,"-9223372036854775808"},{11,"361"},{12,"-362"},{13,"-2"},{14,"2901"},{15,"0"}} do
  local f={table.unpack(packet)}
  f[pair[1]]=pair[2]
  guest:receive(f)
end
guest:receive({table.unpack(packet,1,13)})
assert(count==0)
guest:receive({table.unpack(packet,1,7)})
assert(count==1 and a.EnableBasicSwimming)
guest:receive(packet)
assert(count==2 and not a.EnableBasicSwimming and r.writes==1 and a.rot.Pitch==7 and a.rot.Roll==-9)
assert(not a.jumps and r.last.X>80)
guest:receive(packet);assert(r.writes==1)
b:frame(t+.05,w,p,peer,true);assert(r.writes==2)
b:frame(t+.54,w,p,peer,true);assert(not next(b.active) and a.EnableBasicSwimming)
local function offer(dist)
  return b:offer(a,key,v,dist or 3001,0,0,97,w,p,peer,clock,t)
end
assert(not offer(800) and a.EnableBasicSwimming)
assert(offer(-3000) and a.EnableBasicSwimming and not a.jumps)
assert(offer(4380) and not a.EnableBasicSwimming and a.jumps==1)
b:frame(t+.06,w,p,peer,false);assert(a.EnableBasicSwimming)
assert(offer() and not a.EnableBasicSwimming)
p.x=2900
b:frame(t+.06,w,p,peer,true);assert(a.EnableBasicSwimming)
p.x=0
for _,event in ipairs{"reset","die","world","stop","stale"} do
  assert(offer() and not a.EnableBasicSwimming)
  a.dead=event=="die"
  r.stopped=event=="stop"
  peer.last.t=event=="stale" and 5 or 15
  if event=="reset" then b:reset() else b:frame(t+.06,event=="world" and object(22) or w,p,peer,true) end
  assert(not next(b.active) and a.EnableBasicSwimming,event)
  a.dead,r.stopped,peer.last.t=false,false,15
end
a.EnableBasicSwimming=false
assert(not offer());b:reset();assert(not a.EnableBasicSwimming)
a.EnableBasicSwimming=true
clock.seq=61
assert(offer() and a.EnableBasicSwimming)
clock.seq=57
assert(offer() and not a.EnableBasicSwimming)
-- Never write through an old entry after the engine reuses an object.
c.PersistentUniqueIdRuntime=-99
b:reset();assert(not a.EnableBasicSwimming)
print("Shark motion, fallback, identity and lifecycle OK")

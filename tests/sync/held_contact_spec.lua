-- Exercise the adapter and publication of a contact using synthetic actors.
-- No room coordinates, player info, paths from a live computer or engine calls.
local C=require("night_contact")
local E=require("enemy_sync")
local Core=require("sync_core")
local night="DA_SwarmTemplate_Night"
local function obj(n) return {GetAddress=function()return n end,IsValid=function()return true end} end
local a,w,h,v,source=obj(1),obj(2),obj(3),obj(4),obj(5)
function a:GetWorld()return w end
function a:IsAlive()return true end
function a:IsActorBeingDestroyed()return false end
function a:K2_GetActorLocation()return {X=0,Y=0,Z=0} end
function h:GetWorld()return w end
function source:GetWorld()return w end
local attr=obj(6)
function attr:GetOwner()return a end
attr.Enabled=true
attr.AttractedParticles={12}
a.VoyageSwarmAttractor=attr
local pawn={controller=obj(8)}
pawn.controller.Pawn=a
function pawn.controller:IsLocalController()return true end
function v:GetFName()return {ToString=function()return night end}end
local function at(x)return {x=x,y=0,z=0,kind=night}end
local pos={X=-25,Y=0,Z=0}
h.Particles={}
for i=1,13 do h.Particles[i]={Location=pos,SwarmTemplate=v}end
local t,wire=11,{}
local stamp={}
local api={now=function()return t end,nightSpawn=true,lifetime=true,contact=C.verify,log=function()end,
  send=function(...) wire[#wire+1]={...} end}
local view={sameLife=function(_,k,s)return k=="3/12" and s==stamp end}
-- Consume native damage tickets for a continuously identified Night
-- particle while updates from the host are temporarily unavailable.
local function paused(fault)
 local sent={}
 local e=E.new({now=api.now,log=function()end,contact=C.verify,nightSpawn=true,
     lifetime=true,continuity=true,send=function(...) sent[#sent+1]={...} end},view)
 local k,seq="3/12",93
 e.epoch="1-9";e.seq=seq;e.stamped[7]=stamp;e.reserved[k]=stamp
 e.mate=at(825);e.origin=at(0);e.atB=t
 e.births[7]={at=t-10,seq=11,key="1-9/7",status="bound"}
 e.stats={unknown=0,groups=1};e.spent["1-9/7"]=true
 local obs={clean=true,origin=e.origin,members={},unknown=0,groups=1,active=1}
 local part=at(-39);part.life=stamp;obs.members[k]=part
 assert(e.history:room("ab-1-2"))
 e.history:bind(k,stamp,7,e.epoch,t,11)
 e.links[7]={slot=k,prev=at(-20),stamp=stamp,life=stamp,count=fault=="young" and 2 or 14,at=t}
 e.remote[7]={p=at(-30),seq=seq,t=t}
 e.history:observe(obs,t,true);e:resolve(t,obs)
 e.links[7]=nil;e.remote[7]=nil
 for i=1,12 do
   t=t+.18
   if fault=="dirty" and i==5 then obs.clean=false else obs.clean=true end
   e.history:observe(obs,t,true)
   e:prune(t)
 end
 if fault=="other" then e.epoch="2-6" end
 if fault=="noA" then attr.Enabled=false end
 if fault~="noHit" then C.hurt(pawn,e,a,a,2,h) end
 attr.Enabled=true
 if fault=="expired" then t=t+.18 end
 e:death(k,"event")
 obs.members[k]=nil;obs.active=0
 t=t+.08;e.history:observe(obs,t,true);e:follow(t,obs,{})
 if not e.heldTouch[7] then return 0 end
 if fault=="reset" then e:reset(false);assert(not next(e.heldTouch));return 0 end
 if fault=="moved" then obs.origin=at(98) end
 if fault=="reuse" then obs.members[k]=at(-8) end
 if fault=="late" then t=t+4.3 end
 if fault=="otherHost" then e.mate=at(-28) end
 e.atB=t
 for s=seq+1,seq+(fault=="long" and 70 or 5) do
   t=t+.10
   e.seq=s
   local p=at(fault=="far" and -355 or -60)
   e.remote[7]={p=p,seq=s,t=t,seen=s-seq,previous=s>seq+1 and p,
       ended=fault=="ended" and t or nil}
   e:follow(t,obs,{})
 end
 local count,last=0,nil
 for i,f in ipairs(sent) do
   if f[2]=="T" then
     local r=assert(sent[i+1])
     assert(r[2]=="R" and r[3]==f[3] and r[4]==f[4] and r[5]==f[5] and r[6]==11 and r[7]=="reported")
     assert(f[5]==7 and tonumber(f[7])==-25 and (last and f[4]-last>=6 or not last and f[4]==seq+2))
     last=f[4]
     count=count+1
   end
 end
 return count
end
assert(paused()==1)
local repeated=paused("long")
assert(repeated>1 and repeated<=7)
for _,bad in ipairs({"noHit","noA","expired","other","dirty","young","reset","late","moved","otherHost","reuse","ended","far"})do
 assert(paused(bad)==0,bad)
end

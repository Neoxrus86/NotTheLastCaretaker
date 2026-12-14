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
local c=E.new(api,view)
c.epoch="1-9";c.seq=90;c.beat=100;c.stamped[7]=stamp
local link={slot="3/12",life=stamp,stamp=stamp,prev=at(-4),count=10,at=t-.03}
c.links[7]=link;c.remote[7]={p=at(-322),seq=90,t=t}
local function hurt(s,amount)C.hurt(pawn,c,a,a,amount or 2,s)end
hurt(source);hurt(h,0);hurt(h,13)
assert(#c.contacts==0)
attr.Enabled=false;hurt(h);attr.Enabled=true
pos.X=-180;hurt(h);pos.X=-25
assert(#c.contacts==0)
hurt(h);pos.X=900
local ok,p=C.verify(c,7,link,t+.02)
assert(ok and p.x==-25 and not C.verify(c,7,link,t+.03))
pos.X=-25;hurt(h)
assert(not C.verify(c,7,link,t+.13))
t=t+.16;hurt(h)
assert(#c.contacts==1)
c:death("3/12","event")
assert(c.dead["3/12"].evidence=="touch" and c.dead["3/12"].impact.x==-25)
c:follow(t,{origin=at(0),unknown=0,clean=true,members={},active=0},{})
assert(#wire==1 and wire[1][2]=="T" and tonumber(wire[1][7])==-25)
local function flow(fault)
 local real={}
 local removed=0
 local current=true
 local frame=21
 local av=at(0)
 local here=at(950)
 local tar=true
 local link={sameLife=function(_,k,s)return k=="k" and s==real and current end,
  remove=function(_,k,b,s)assert(k=="k" and b==night and s==real and current);removed=removed+1;return true end}
 local b=E.new({now=api.now,send=function()end,log=function()end,nightSpawn=true,lifetime=true,
   target=function()return tar end,contact=true},link)
 b:reset(true);b.epoch="1-9";b.seq=80;b.origin=here;b.mate=av
 b.localIds.k={id=7,seen=28,p=at(-50),birth=33,reply="bound",life=real,t=t}
 for i=1,10 do
   t=t+.1
   tar=i<=4 and fault~="other"
   local p=at(i<=4 and -52 or -52-45*(i-4))
   p.pk=12;p.life=real
   b:publish(t,{clean=true,origin=here,members={k=p}},{{slot="k",p=p,d=1000000}},{})
 end
 local f={}
 for i,x in ipairs(wire[1]) do f[i]=tostring(x) end
 if fault=="late" then t=t+1 end
 if fault=="attack" then f[2]="K" end
 if b:receive(f) then
   assert(not b:receive(f))
   t=t+.1
   local p=at(-355);p.life=real;p.pk=12
   if fault=="reuse" then p.life={} end
   if fault=="gone" then current=false end
   if fault=="home" then here=p end
   if fault=="lost" then b.mate=nil end
   b:applyClaims(t,{clean=true,members={k=p},origin=here,unknown=0})
   if removed>0 then assert(not b:receive(f)) end
 end
 return removed
end
assert(flow("good")==1)
for _,k in ipairs({"late","attack","reuse","gone","home","lost","other"})do assert(flow(k)==0,k)end
print("PASS one-use hit ticket, matching jump, clean track, vanished target, stale or reused key")
local e={};local x=at(95)
local r={class="/Game/Blueprints/BP_DynamicMeshActor.BP_DynamicMeshActor_C",
 items="/Game/Data/Assets/MaterialsFood/DA_Material_Bio_Organic.DA_Material_Bio_Organic=1"}
local d=r.items
C.mark(e,x,t)
assert(C.personal(e,at(40),r,t+.5))
assert(not C.personal(e,at(440),r,t+.5))
local sent={}
local function drop(id,str,held)
 local a=Core.new({now=api.now,privateDrop=function(h,rec,now)return C.personal(e,h,rec,now)end,
   send=function(m) sent[#sent+1]=m end,describe=function()r.items=str;return r end},"H")
 a.connected=true
 a:itemBegin(id,at(100),true)
 if held then a.held=id end
 a:flushItems(t+.6)
end
-- Populate the synthetic item pose for sendSpawn
r.x,r.y,r.z,r.w,r.p,r.r="100","0","0","0","0","0"
drop("1",d);assert(#sent==0)
drop("2",d,true);assert(#sent==1)
drop("3","/Game/Data/Assets/Cable/DA_Cable_Water.DA_Cable_Water=5");assert(#sent==2)
drop("4",d.."0");assert(#sent==3)
t=t+4
drop("5",d);assert(#sent==4)
print("PASS personal loot and different, carried, expired or larger cargo")

local Helm,Boats=require("helm_sync"),require("boats")
local idx=0
local function obj(n,k)
 idx=idx+1
 local a={n=n,id=idx}
 if k then a.c=obj(k) end
 function a:IsValid()return not self.gone end
 function a:GetAddress()return self.id end
 function a:GetClass()return self.c end
 function a:GetFName()return {ToString=function()return self.n end}end
 function a:IsActorBeingDestroyed()return false end
 function a:GetWorld()return self.world end
 return a
end
local w,b,pc,d=obj("world"),obj("BP_Boat_Barge_C14","BP_Boat_Barge_C"),obj("pc"),obj("pawn")
b.world,d.world=w,w
pc.Pawn,b.Driver=b,d
function b:GetDriver()return self.Driver end
function b:OnExitVehicle()
 self.exits=(self.exits or 0)+1
 pc.Pawn,self.Driver=d,nil
end
function b:GetThrottleActual()return .31 end
function b:GetSteeringActual()return -.5 end
assert(Helm.read(b)==.31)
pc.Pawn=d
assert(not Helm.exit(b,pc) and not b.exits)
pc.Pawn=b;d.world=obj("other")
assert(not Helm.exit(b,pc) and not b.exits)
d.world=w
assert(Helm.exit(b,pc) and not b.Driver and pc.Pawn==d and b.exits==1)
local function control(k)
 local c="BP_"..k.."_C"
 local parent=obj("p",c)
 local o=obj(b.n.."LevelInstance"..c.."_0BP_Module_Generic_Switch_CSwitch","BP_Module_Generic_Switch_C")
 parent.Switch=obj("child")
 parent.Switch.ChildActor=o
 o.SwitchType,o.AllowNegative,o.Value,o.OutputDataKey=0,true,0,{ToString=function()return k end}
 function o:GetOwner()return b end
 function o:GetAttachParentActor()return parent end
 function o:SetValue(v,silent)
   assert(silent and not self.GrabbedLast and not self.IsLocked)
   self.Value=v;self.writes=(self.writes or 0)+1;return v
 end
 function o:WakeUp()end
 return o
end
local t,r=control("Throttle"),control("Steering")
local all={t,r}
function FindAllOf()return all end
local h=Helm.new(function()end)
assert(Helm.analogue(t) and Helm.analogue(r))
local frame={throttle=.62,steering=-.15}
all[3]=control("Throttle")
h:tick(b,frame,1)
assert(not t.writes and not r.writes,"ambiguous control")
all[3]=nil
h:tick(b,frame,3.1)
assert(t.Value==.62 and r.Value==-.15)
h:tick(b,frame,3.2)
assert(t.writes==1 and r.writes==1)
t.GrabbedLast=true
r.Value=.45
h:release()
assert(t.Value==.62 and r.Value==.45)
t.Value,t.GrabbedLast=0,false
b.AnchorsDropped=true
h:tick(b,frame,4)
assert(t.Value==0 and r.Value==-.15)
b.AnchorsDropped=false
h:tick(b,frame,4.1)
h:tick(b,nil,5)
assert(t.Value==0 and r.Value==0)
h:tick(b,frame,5.1)
b.Driver=d
h:tick(b,nil,5.2,true)
assert(t.Value==.62 and r.Value==-.15,"never force the new local driver to zero")
b.Driver=nil
local now=1
local function side(host)
 local v={x=0,y=0,z=0,w=0,vx=0,vy=0,turn=0,driven=false}
 local a={now=function()return now end,state=function()return v end,lead=function()return .08 end,
  lock=function(_,_,on)v.locked=on end, eject=function()v.ejected=true;v.driven=false;return true end,
  controls=function()return .62,-.2 end,followControls=function(_,f)v.last=f end,
  jump=function()v.jumped=true end,steer=function(_,vx,vy,w)v.adjust={vx,vy,w}end,
  send=function(...)v.out={...}end}
 local c=Boats.new(a);c.host=host;c:add("boat",{})
 return c,v
end
local host,p=side(true)
local guest,q=side(false)
p.driven,q.driven=true,true
host:tick(now);guest:tick(now)
assert(#p.out==12 and p.out[10]=="2")
host:receive(q.out);guest:receive(p.out)
now=1.1;host:tick(now);guest:tick(now)
assert(not p.ejected and q.ejected and q.locked and q.last.throttle==.62)
local old=guest.boats.boat.r
for _,x in ipairs({"nan","inf","1.00001","-1.08",""})do
 p.out[11]=x;guest:receive(p.out)
 assert(guest.boats.boat.r==old)
end
p.out[11]="0.310";p.out[10]="0"
guest:receive(p.out)
assert(guest.boats.boat.r==old)
now=1.7;guest:tick(now)
assert(not q.last,"release controls on stale input")
now=2.8;guest:tick(now)
assert(not q.locked)
guest:reset()
assert(not guest.boats.boat.r)
p.driven,p.x,p.vx=true,50,300
q.x,q.vx=74,300
now=3;host:tick(now);guest:receive(p.out);guest:tick(now)
assert(q.adjust and math.abs(q.adjust[1]-300)<.01,"lead the sender by the measured transit")
p.x=4400;now=3.2;host:tick(now);guest:receive(p.out)
now=3.84;guest:tick(now)
assert(not q.jumped and not q.last,"no long jump on a stale driving record")
guest:reset();host:reset()
p.x,p.vx,p.driven=0,0,false
now=5;host:tick(now)
local rest=p.out
assert(#rest==10)
p.x=3.5;now=5.2;host:tick(now)
assert(p.out~=rest,"send a slow drift without waiting two seconds")
local waited,pilot=side(false)
pilot.driven=true
local attempts=0
waited.api.eject=function()attempts=attempts+1;return false end
waited:receive({"b","boat","4500","0","0","0","0","0","0","2","0.2","0.3"})
waited:tick(now)
now=now+.20;waited:tick(now)
assert(attempts==1 and not pilot.out and not pilot.jumped and not pilot.last)
now=now+.32;waited:tick(now)
assert(attempts==2 and not pilot.out and not pilot.jumped and not pilot.last)
print("PASS native seat release, confirmed bridge controls, helm races and bounded latency compensation")

-- Validate engine write bounds on a transparent stand-in, no native code.
local View=require("swarm_view")
local function obj(n)
 return {GetAddress=function()return n end,IsValid=function()return true end}
end
local w,h,t=obj(1),obj(2),obj(3)
function h:GetFullName()return "world.swarms"end
function h:GetWorld()return w end
local night="DA_SwarmTemplate_Night"
function t:GetFName()return {ToString=function()return night end} end
local p={SwarmTemplate=t}
h.ActiveParticles={0};h.Particles={p}
local life={}
local v=setmetatable({origin={x=0,y=0,z=0},refs={[1]={kind=night,id=2,tid=3,pk=0,idx=1,h=h,life=life}},wid=1,gone={},births={}}, {__index=View})
local function step(x,y,z,a,b,c,typ,dt)
 p.Location={X=x,Y=y,Z=z}
 p.Velocity={X=0,Y=0,Z=0}
 local stamp=life
 if typ=="key"then stamp={}elseif typ=="anon" then stamp=nil end
 local ok=v:move(1,night,a,b,c,stamp,dt)
 return ok,p.Location.X,p.Location.Y,p.Location.Z,p.Velocity.X,p.Velocity.Y,p.Velocity.Z
end
local n=0
local function close(a,b)assert(math.abs(a-b)<.001,tostring(a).." vs "..tostring(b)) end
for _,x in ipairs({0,95,190}) do
 for _,a in ipairs({0,135,190,214}) do
  for _,opt in ipairs({{"key",.1},{"anon",.1},{"normal",.1},{"normal",.02},{"normal",.8}})do
   local ok,nx,ny,nz,vx,vy,vz=step(x,0,0,a,0,0,opt[1],opt[2])
   assert(ok==(opt[1]~="key") and nx==x and ny==0 and nz==0 and vx*vx+vy*vy+vz*vz<=600.001^2)
   n=n+1
  end
 end
end
local function dx(distance,error,dt,typ)
 local ok,x,y,z,vx,vy,vz=step(distance,0,0,distance,0,error,typ or "normal",dt or .10)
 assert(ok and x==distance and y==0 and math.abs(z)<=70 and math.abs(vz)<=600.001)
 return z
end
close(dx(1500,36),18.72)
close(dx(1500,105),48)
close(dx(1500,335),66)
close(dx(1500,-410,.18),-70)
close(dx(550,335),0)
close(dx(1500,700),0)
close(dx(1500,335,.42),0)
close(dx(1500,335,.1,"anon"),0)
print("PASS dock height recovery, normal gain, bounded velocity and step, "..n.." contact / stale cases")

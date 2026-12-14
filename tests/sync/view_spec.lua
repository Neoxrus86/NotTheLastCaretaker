-- Standalone Lua test. No UE4SS or game files needed. Optional argument: v3 directory.
local dir = (...) or debug.getinfo(1,"S").source:sub(2):match("^(.*[/\\])").."v3"
local View = assert(loadfile(dir.."/swarm_view.lua"))()
local reads, kills, logs = 0,{},{}
local function arr(t)
  return setmetatable(t,{__index=function() reads=reads+1 error("unexpected array access") end})
end
local function object(id)
  return {IsValid=function(self) return not self.invalid end,GetAddress=function() return id end}
end
local w,other,pawn = object(10),object(11),object(22)
function pawn:K2_GetActorLocation() return {X=1,Y=2,Z=3} end
local function mob(name)
  local t = object(55)
  t.name=name
  function t:GetFName() return {ToString=function() return self.name end} end
  return {Location={X=0,Y=0,Z=0},Velocity={X=0,Y=0,Z=0},SwarmTemplate=t}
end
local function group(id,name,world)
  local h = object(id)
  h.world=world
  function h:GetFullName() return name end
  function h:GetWorld() return self.world end
  function h:IsActorBeingDestroyed() return self.dying end
  function h:KillParticle(k) kills[#kills+1] = {id,k} end
  h.ActiveParticles=arr{0}
  h.Particles=arr{mob("A")}
  h.FreeParticles,h.UnloadedParticles=arr{4,5},arr{6}
  return h
end
local a,b = group(31,"main",w),group(32,"secondary",w)
local default,old = group(33,"Default__Test",w),group(34,"past",other)
local list={a,b,a,old,default}
local function wrap(k,name)
  return {type=function() return name end,get=function() return k end}
end
local searches = 0
function FindAllOf(name)
  assert(name=="VoyageSwarmHandler")
  searches=searches+1
  return list
end
local v=View.new(function(s) logs[#logs+1]=s end)
local aa,bb="31/0","32/1"
b.ActiveParticles=arr{wrap(1,"LocalUnrealParam"),wrap(0,"RemoteUnrealParam"),2,3,4,-1,0.1,200}
b.Particles=arr{mob("B"),mob("B-1_"),mob("bad/name"),mob(("b"):rep(97)),mob("C")}
b.Particles[5].SwarmTemplate=nil
local s=assert(v:scan(w,pawn,a,0))
assert(s.origin.x==1 and s.origin.y==2 and s.origin.z==3 and s.groups==2 and s.active==9)
assert(s.free==4 and s.unloaded==2 and s.unknown==6 and reads==0)
assert(s.members[aa].main and s.members[aa].pk==0 and not s.members[bb].main)
assert(s.members[bb].kind=="B-1_" and s.members["32/0"].kind=="B")
assert(#logs==1 and logs[1]:find("template=1") and logs[1]:find("name=2"))
assert(not v:move(aa,"X",1,2,3) and not v:move(aa,"A",0/0,2,3))
assert(not v:remove(aa,"X") and not v:remove("31/3","A"))
assert(v:move(aa,"A",1,-2,3))
local p=a.Particles[1]
assert(p.Velocity.X==6 and p.Velocity.Y==-12 and p.Velocity.Z==18)
assert(v:move(aa,"A",3000,4000,0))
assert(p.Velocity.X==360 and p.Velocity.Y==480 and p.Location.X==0 and p.Location.Y==0)
a.ActiveParticles=arr{}
assert(not v:remove(aa,"A") and not v:move(aa,"A",1,2,3))
a.ActiveParticles=arr{0}
a.Particles=arr{}
assert(not v:remove(aa,"A") and reads==0)
a.Particles=arr{mob("Other")}
assert(not v:remove(aa,"A") and not v:move(aa,"A",1,2,3))
a.Particles=arr{p}
a.world=other
assert(not v:remove(aa,"A"))
a.world=w
a.dying=true
assert(not v:remove(aa,"A"))
a.dying=false
assert(#kills==0)
assert(v:remove(bb,"B-1_") and not v:remove(bb,"B-1_"))
assert(#kills==1 and kills[1][1]==32 and kills[1][2]==1)
assert(v:scan(w,pawn,a,1).groups==2 and searches==1)
assert(v:scan(w,pawn,a,3.99).groups==2 and searches==1)
assert(v:scan(w,pawn,a,4).groups==2 and searches==2)
assert(v:scan(other,pawn,nil,4.1).groups==1 and searches==3)
assert(v:scan(w,pawn,a,4.2).groups==2 and searches==4)
list={b}
assert(v:scan(w,pawn,nil,19).groups==1 and #logs==1)
assert(not v:remove(aa,"A"))
list={default,old}
b.invalid=true
local gap,err=v:scan(w,pawn,nil,20)
assert(searches==6 and not gap and err and #logs==2 and not v:remove(bb,"B-1_"))
list={a}
a.ActiveParticles=arr{0,0}
assert(not v:scan(w,pawn,a,21) and searches==6)
assert(not v:scan(w,pawn,a,24) and searches==7)
a.ActiveParticles=arr{}
local empty=assert(v:scan(w,pawn,a,25))
assert(empty.active==0 and not next(empty.members) and reads==0)
a.ActiveParticles=nil
assert(not v:scan(w,pawn,a,26))
a.ActiveParticles=setmetatable({},{__len=function() return 2001 end})
assert(not v:scan(w,pawn,a,27))
assert(#kills==1 and reads==0)
print("swarm_view fake UE4SS: ok; 0 invalid array reads")

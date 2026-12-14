-- Run via dofile("work/sync/view_spec3b.lua") or pass the candidate folder.
local base = debug.getinfo(1,"S").source:sub(2):match("^(.*[/\\])") or "./"
local View=assert(loadfile(((...) or base.."v3b").."/swarm_view.lua"))()
local function obj(id,name)
  return {IsValid=function(self) return not self.invalid end,GetAddress=function() return id end,
          GetFName=function() return {ToString=function() return name end} end}
end
local w,pawn=obj(1),obj(2)
function pawn:K2_GetActorLocation() return {X=0,Y=0,Z=0} end
local a,b,copy=obj(71,"A"),obj(72,"B"),obj(73,"A")
local function wrap(v) return {get=function() return v end} end
local function counters(t)
  return {ForEach=function(_,fn)
    for key,value in pairs(t) do if fn(wrap(key),wrap(value)) then break end end
  end}
end
local function handler(id)
  local h=obj(id)
  h.name="Swarm"..id
  function h:GetFullName() return self.name end
  function h:GetWorld() return w end
  function h:IsActorBeingDestroyed() return self.dying or false end
  function h:KillParticle(k) assert(k==0) end
  h.ActiveParticles,h.FreeParticles,h.UnloadedParticles={0,1},{},{}
  h.Particles={}
  for _,t in ipairs({a,b,a}) do
    h.Particles[#h.Particles+1]={SwarmTemplate=t,Location={X=1,Y=2,Z=3}}
  end
  h.KillCounters=counters({[a]=0,[b]=3})
  return h
end
local h,logs,v
local function begin(setup)
  h,logs=handler(11),{}
  function FindAllOf() return {h} end
  v=View.new(function(line) logs[#logs+1]=line end)
  if setup then setup(h) end
  local s=assert(v:scan(w,pawn,h,0))
  assert(not next(s.confirmed))
  assert(logs[1]:find("KillCounters="))
  h.ActiveParticles={1}
  h.FreeParticles={0}
  h.KillCounters=counters({[a]=1,[b]=3})
end
local tested=0
local function check(reason,now)
  local s=assert(v:scan(w,pawn,h,now or .2))
  if reason=="confirmed" then assert(s.confirmed["11/0"])
  else assert(not next(s.confirmed),reason) end
  assert(table.concat(logs):find(reason,1,true),reason.." "..table.concat(logs))
  tested=tested+1
end
begin()
assert(logs[1]:find("covered=2/2"))
check("confirmed")
assert(not next(v:scan(w,pawn,h,.4).confirmed))
begin() h.FreeParticles={} check("not-free")
begin() h.UnloadedParticles={0} h.FreeParticles={} check("unloaded")
begin() h.UnloadedParticles={0} check("bad-free")
begin() h.FreeParticles={0,0} check("bad-free")
begin() h.UnloadedParticles={-1} check("bad-unloaded")
begin() h.FreeParticles={0,1} check("bad-free")
begin() h.UnloadedParticles=nil check("incomplete")
begin() h.ActiveParticles={1,80} check("incomplete")
begin() h.KillCounters=nil check("no-counter")
begin(function(g) g.KillCounters=counters({[b]=3}) end) check("no-counter")
begin() h.KillCounters=counters({[a]=0,[b]=4}) check("delta=0")
begin() h.KillCounters=counters({[copy]=1}) check("no-counter")
begin() h.KillCounters=counters({[a]=2}) check("delta=2")
begin() h.KillCounters=counters({[a]=0/0}) check("no-counter")
begin() h.KillCounters={ForEach=function(_,f) f(wrap(a),wrap(1)) error("partial") end}
check("iteration")
begin() h.KillCounters={ForEach=function(_,f) f(wrap(a),wrap(1)) f({},wrap(1)) end}
check("params")
begin(function(g) g.ActiveParticles={0,1,2} end)
h.FreeParticles={0,2} check("ambiguous")
begin() h.ActiveParticles={1,2} check("ambiguous")
begin() h.name="Different" check("handler")
begin() check("gap",1)
begin() assert(v:remove("11/0","A")==false)
-- A local request made before the disappearance must not be echoed.
begin()
h.ActiveParticles={0,1}
assert(v:remove("11/0","A"))
h.ActiveParticles={1}
check("local-remove")
begin()
local old=h.ActiveParticles
h.ActiveParticles=nil
assert(not v:scan(w,pawn,h,.1))
h.ActiveParticles=old
assert(not next(v:scan(w,pawn,h,.2).confirmed))
-- No indexing free/unloaded arrays on normal scans.
local indexed=0
local trap=setmetatable({},{__len=function() return 1 end,__index=function() indexed=indexed+1 error("bad index") end})
begin(function(g) g.FreeParticles=trap end)
assert(indexed==0)
h.FreeParticles=trap
check("array-read")
assert(indexed==1)
print("swarm_view 3b simulated counters and lifecycle OK",tested)

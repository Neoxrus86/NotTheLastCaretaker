-- Run the production registration, socket poll and restored-module rename.
-- Count calls into simulated UObject methods, not wall-clock performance.
local dir=...
local Core=require("sync_core")
local function up(fn,k,...)
  for i=1,100 do
    local n,v=debug.getupvalue(fn,i)
    if n==k then
      if select("#",...)>0 then debug.setupvalue(fn,i,...) end
      return v
    end
    if not n then break end
  end
  error("missing "..k)
end
local function scene(fast)
  local t={time=10,counts={},wire={},unsafe=0,logs={}}
  local function count(k) t.counts[k]=(t.counts[k] or 0)+1 end
  local seq=0
  local function obj(name,owner,world)
    seq=seq+1
    local a={id=seq,name=name,owner=owner,world=world or t.world}
    local function call(k)
      if a.invalid then t.unsafe=t.unsafe+1;error("expired "..k) end
      count(k)
    end
    function a:IsValid() count("valid");return not self.invalid end
    function a:GetAddress() call("address");return self.id end
    function a:GetOwner() call("owner");return self.owner end
    function a:GetWorld() call("world");return self.world end
    function a:IsActorBeingDestroyed() call("dying");return self.dying end
    function a:GetFullName() call("path");return "Class "..self.name end
    function a:GetFName() call("name");return {ToString=function()return self.name end} end
    function a:GetAttachParentActor() call("parent");return self.parent end
    function a:GetConnectedSocket() call("peer");return self.peer end
    function a:IsSocketConnectedOrHasCable() call("has");return self.peer~=nil or self.cable==true end
    function a:K2_GetComponentsByClass() return self.parts end
    return a
  end
  local env=setmetatable({print=function(msg)t.logs[#t.logs+1]=msg end},{__index=_G})
  local W=assert(loadfile(dir.."/world_sync.lua","t",env))()
  local api=up(W.tick,"api")
  api.now=function()return t.time end
  api.send=function(msg)t.wire[#t.wire+1]=msg end
  if not fast then api.socketUnchanged=nil end
  local c=Core.new(api,"C")
  local register=up(W.tick,"register")
  local sockets,by=up(register,"sockets"),up(register,"byAddr")
  local guard=up(api.hold,"Cable")
  t.keys=up(guard.socket,"sockKey")
  t.c,t.api,t.obj,t.by=c,api,obj,by
  t.world=obj("VoyageWorld2")
  t.boat,t.cell,t.sub,t.pawn=obj("BP_Boat_Barge_C14"),obj(t.world.name),obj("BoatLevel"),obj("Pawn")
  t.boats={boats={BP_Boat_Barge_C={h=t.boat}}}
  up(W.tick,"core",c);up(W.tick,"world",t.world);up(W.tick,"pawn",t.pawn);up(W.tick,"boats",t.boats)
  up(sockets,"sockClass",obj("SocketClass"))
  c:setConnected(true,"test");t.wire={}
  function t:add(id,kind,part)
    local k=kind=="boat" and t.boat.name.."LevelInstanceBP_MooringCable_Socket_Male_C_"..id
      or kind=="cell" and "/Game/Maps/VoyageWorld2/_Generated_/Test.VoyageWorld2:PersistentLevel.BP_MooringCable_Socket_Female_C_UAID_TEST_"..id
      or id
    local a=part and part.owner or obj(k)
    if kind=="boat" then a.world,a.owner,a.parent=t.sub,t.boat,t.boat
    elseif kind=="cell" then a.world=t.cell end
    local s=part or obj("Port",a)
    a.parts={s}
    by[a.id]=by[a.id] or {keys={}}
    sockets(a,k,by[a.id])
    assert(t.keys[s.id]==k.."/Port")
    return s
  end
  function t:poll(n)
    t.time=t.time+.06
    c:pollSocks(n or 60,t.time)
    assert(t.unsafe==0,"read expired component")
    for _,s in ipairs(t.logs) do assert(not s:find("error:",1,true),s) end
  end
  return t
end
local function stress(fast)
  local t=scene(fast)
  local s={}
  for i=1,132 do
    s[i]=t:add("S"..i,i<=48 and "boat" or i<=65 and "cell" or "base")
  end
  for i=1,132,4 do s[i].peer,s[i+1].peer=s[i+1],s[i] end
  for _=1,3 do t:poll() end
  t.counts,t.wire={},{}
  for _=1,150 do t:poll() end
  local n=t.counts
  assert(n.peer==9000 and n.has==9000 and #t.wire==0,"changed the number of socket samples")
  local total,owner=0,0
  for k,v in pairs(n) do
    total=total+v
    if k~="peer" and k~="has" and k~="valid" and k~="address" then owner=owner+v end
  end
  return total,owner,n
end
local before,deep=stress(false)
local after,left,counts=stress(true)
assert(after*2<before and left*2<deep and not counts.parent and not counts.path and not counts.name)
print("PASS 9000 live socket samples, mock method calls",before,after,"owner/world/name/parent calls",deep,left)

local function exercise(fast)
  local t=scene(fast)
  local c=t.c
  local a,b=t:add("1","boat"),t:add("1","cell")
  local k,p=t.keys[a.id],t.keys[b.id]
  local function pair()
    a.peer,b.peer,a.cable,b.cable=b,a,nil,nil
    t:poll()
  end
  local function loose()
    a.peer,b.peer,a.cable,b.cable=nil,nil,nil,nil
    t:poll()
  end
  pair()
  assert(#t.wire==1 and t.wire[1]=="C\t"..p.."\t"..k)
  a.peer,b.peer,a.cable=nil,nil,true
  t:poll()
  assert(t.wire[2]=="C\t"..k.."\t~" and t.wire[3]=="C\t"..p.."\t-" and t.wire[4]=="R\t"..p)
  a.cable=nil;t:poll()
  assert(t.wire[5]=="R\t"..k)
  pair()
  local n=#t.wire
  loose()
  assert(#t.wire==n+4)
  -- A stale mount, old World Partition cell or replaced owner must not
  -- publish a physical change. The first poll after repair must see it.
  local function check(o,field,v,s,key)
    local old=o[field]
    o[field]=v
    s.cable=true;t:poll()
    assert(c.socks[key].has==false,field)
    o[field]=old;t:poll()
    assert(c.socks[key].has==true,field)
    s.cable=false;t:poll()
    assert(t.wire[#t.wire]=="R\t"..key)
  end
  check(a.owner,"parent",nil,a,k)
  check(a.owner,"owner",t.obj("WrongBoat"),a,k)
  check(t.boats.boats.BP_Boat_Barge_C,"h",nil,a,k)
  check(t.boat,"dying",true,a,k)
  check(a,"owner",t.obj("WrongOwner"),a,k)
  check(a,"world",t.cell,a,k)
  check(a,"invalid",true,a,k)
  check(b.owner,"name","/Game/Maps/Other/Bad",b,p)
  check(t.cell,"name","OtherCell",b,p)
  check(b,"world",t.cell,b,p)
  check(b.owner,"invalid",true,b,p)
  check(t.keys,b.id,nil,b,p)
  local x=t:add("A")
  local y=t.obj("Port",t.obj("Unknown"))
  x.peer=y;t:poll()
  assert(c.socks["A/Port"].last=="-")
  t:add("Z",nil,y);t:poll()
  assert(t.wire[#t.wire]=="C\tA/Port\tZ/Port","late registration lost")
  local owner=y.owner
  y.owner=t.pawn;t:poll()
  assert(t.wire[#t.wire]=="C\tA/Port\t@","registered socket changed owner without changing address")
  y.owner=owner;t:poll()
  assert(t.wire[#t.wire]=="C\tA/Port\tZ/Port")
  x.peer=t.obj("Port",t.pawn);t:poll()
  assert(c.socks["A/Port"].last=="@")
  x.peer=nil;t:poll()
  assert(t.wire[#t.wire]=="R\tA/Port")
  local anchor=t:add("B")
  x.peer,anchor.peer=anchor,x
  c:adopt("A/Port");c:adopt("B/Port")
  n=#t.wire
  x.peer,anchor.peer=nil,nil
  t:poll();t.time=t.time+2;t:poll()
  assert(#t.wire==n and not c.socks["A/Port"].has and c.socks["B/Port"].last=="-")
  local old,new="-10:BP_Module_C","newC-100:BP_Module_C"
  local module=t:add(old)
  module.peer,x.peer=x,module;t:poll()
  local actor=module.owner
  local reg=t.by[actor.id]
  reg.power,reg.mover,c.movers[old]=old,old,actor
  local power={mods={[old]={h=actor}},order={old}}
  local newKey=new.."/Port"
  assert(require("restore_ids").module(c,reg,actor,old,new,nil,nil,power,t.keys,{},actor.id))
  assert(not c.socks[old.."/Port"] and c.socks[newKey].registration[1]==newKey and c.socks["A/Port"].last==newKey)
  n=#t.wire;t:poll()
  assert(#t.wire==n,"rekey emitted a phantom change")
  module.peer,x.peer=nil,nil;t:poll()
  assert(#t.wire==n+4 and t.wire[#t.wire]=="R\t"..newKey)
  return table.concat(t.wire,"\n")
end
assert(exercise(false)==exercise(true),"wire changes at the same sample")
print("PASS identical immediate C/R for mooring, hand, late mapping, stale world, mount and restored building key")

do
  local t=scene(true)
  local a=t:add("old")
  local reg=t.by[a.owner.id]
  a.cable=true;t:poll()
  t.c.remoteHand={key="old/Port"}
  local prior=t.c.socks["old/Port"]
  a.world=t.cell;t:add("old",nil,a);a.world=t.world
  assert(t.c.socks["old/Port"]==prior)
  t:add("new",nil,a)
  assert(not t.c.socks["old/Port"] and #t.c.sockOrder==1 and not t.c.remoteHand)
  assert(#reg.socks==1 and reg.socks[1][1]=="new/Port")
  a.cable=false;t:poll()
  assert(#t.wire==1 and t.wire[1]=="R\tnew/Port","sent duplicate R for retired key")
  local replacement=t.obj("Port",a.owner)
  t:add("new",nil,replacement)
  assert(not t.keys[a.id] and #reg.socks==1 and reg.socks[1][2]==replacement.id)
  t.keys[replacement.id]=nil
  t:add("new",nil,replacement)
  assert(t.keys[replacement.id]=="new/Port" and #reg.socks==1)
  t:poll()
  assert(#t.wire==1)
end
for _,mode in ipairs({"expire","rename","renameQuiet"}) do
  local t=scene(true)
  local a=t:add("initial")
  a.cable=true;t:poll()
  if mode=="renameQuiet" then t.c:adopt("initial/Port") end
  local getter=a.GetConnectedSocket
  function a:GetConnectedSocket()
    self.GetConnectedSocket=getter
    if mode=="expire" then self.invalid=true
    else t:add("redirected",nil,self);self.cable=false end
  end
  t:poll()
  assert(#t.wire==0,"published a stale sample")
  if mode~="expire" then
    t:poll()
    assert(#t.wire==1 and t.wire[1]=="R\tredirected/Port")
  end
end
print("PASS one poll key per component, restored missing registration and invalidation during socket read")

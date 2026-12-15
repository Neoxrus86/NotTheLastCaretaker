-- The complete in-game adapter is loaded unchanged. Only the UE objects and
-- time are simulated. Exercise the real H/C/R/T parser, retry loop and ticks.
local dir = ...
local Core = require("sync_core")
local function state(fn, name, ...)
  for i=1,100 do
    local key,v=debug.getupvalue(fn,i)
    if key==name then
      if select("#",...)>0 then debug.setupvalue(fn,i,...) end
      return v
    end
    if not key then break end
  end
  error("missing adapter state "..name)
end
local function point(x) return {X=x,Y=5,Z=10} end
local function fixture(mode)
  local t={now=10,logs={},sent={},calls={},writes=0,unsafe=0}
  function t:count(k) return self.calls[k] or 0 end
  function t:event(k,obj)
    self.writes=self.writes+1
    self.calls[k]=self:count(k)+1
    if self.after then self.after(k,obj) end
  end
  local seq=0
  local function obj(x,owner)
    seq=seq+1
    local v={id=seq,x=x,owner=owner,world=t.world}
    function v:IsValid() return not self.invalid end
    function v:read()
      if self.invalid then t.unsafe=t.unsafe+1;error("read after invalidation "..self.id) end
    end
    function v:GetAddress() self:read();return self.id end
    function v:GetWorld() self:read();return self.world end
    function v:IsActorBeingDestroyed() self:read();return self.dying or false end
    function v:GetOwner() self:read();return self.owner end
    function v:GetAttachParent() self:read();return self.parent end
    function v:GetFullName() self:read();return self.path or "World Socket" end
    function v:K2_GetComponentLocation() self:read();return point(self.x) end
    function v:K2_GetActorLocation() self:read();return point(self.x) end
    function v:GetGrabbedObject() self:read();return self.grab end
    function v:SetSimulatePhysics(on) self:read();self.sim=on;t:event("physics",self) end
    function v:K2_AttachToComponent(to)
      self:read();to:read()
      if not t.refuse then self.parent,self.x=to,to.x end
      t:event("attach",self)
      return not t.refuse
    end
    function v:K2_DetachFromComponent()
      self:read();self.parent=nil;t:event("detach",self)
    end
    function v:WakeUp() self:read();t:event("wake",self) end
    function v:IsVisible() self:read();return false end
    function v:GetConnectedSocket() self:read();return self.peer end
    function v:IsSocketConnectedOrHasCable() self:read();return self.peer~=nil or self.cable~=nil end
    function v:IsSocketAvailable() self:read();return not self:IsSocketConnectedOrHasCable() end
    function v:EstablishConnection(other)
      self:read();other:read()
      self.peer,other.peer=other,self
      t:event("virtual",self)
    end
    function v:BreakConnection(character)
      self:read();assert(not character and self.peer)
      self.peer.peer=nil
      self.peer,self.cable=nil,nil
      for _,e in ipairs({t.A,t.B}) do if e.parent==self then e.parent=nil end end
      t:event("break",self)
    end
    function v:ReleaseSocketCable(a)
      self:read();assert(a==t.avatar and self.cable and not self.peer)
      self.cable=nil;t:event("remove",self)
    end
    function v:ConnectCableToSocket(p)
      self:read();assert(p==t.pawn and not p.grab and not self.cable)
      self.cable,t.A.parent,t.B.parent,p.grab=t.c,self,nil,t.B
      t.B.x=p.x
      t.inv.n=t.inv.n-1
      t:event("plug",self)
      return 0
    end
    function v:GrabSelected() t:event("forbidden",self);error("manual grab") end
    return v
  end
  t.obj=obj
  t.world=obj()
  local x=341162
  t.x=x
  t.avatar,t.pawn=obj(x+170),obj(x-1400)
  t.avatar.Mesh=obj(x+200,t.avatar)
  function t.avatar.Mesh:DoesSocketExist(bone) return bone=="hand_r" end
  t.pawn.PhysicsGrabber=obj(nil,t.pawn)
  t.avatar.PhysicsGrabber=obj(nil,t.avatar)
  function t.pawn.PhysicsGrabber:ReleaseObject()
    self:read();assert(t.pawn.grab==t.B)
    t.pawn.grab=nil;t:event("release",self)
  end
  t.inv=obj(nil,t.pawn)
  t.pawn.WeightInventory=t.inv
  t.inv.n=2
  function t.inv:GetNumItems(item) assert(item==t.item);return self.n end
  function t.inv:AddItem(item,r) assert(item==t.item);self.n=self.n+r.ItemCount;t:event("give",self) end
  function t.inv:RemoveItem(item,n) assert(item==t.item);self.n=self.n-n;t:event("restore",self) end
  t.s,t.o=obj(x,obj(x)),obj(x+200,obj(x+200))
  t.c,t.lib,t.cls,t.item=obj(x),obj(),obj(),obj()
  local c=t.c
  local asset=mode=="fresh" and "DA_Cable_Electricity" or "DA_Cable_Data"
  t.path="/Game/Data/Assets/Cable/"..asset.."."..asset
  t.item.path="Item "..t.path
  t.A,t.B,t.cc=obj(x,c),obj(x+200,c),obj(x,c)
  c.Cable,c.SphereA,c.SphereB,c.CableItem=t.cc,t.A,t.B,t.item
  c.bCanSnapFromStretching,c.MinSegments=true,1
  t.cc.CableLength,t.cc.Particles,t.cc.NumSegments=200,{},1
  for i=1,2 do t.cc.Particles[i]={position=point(x+(i-1)*200),OldPosition=point(x)} end
  function c:IsA(cls) self:read();return cls==t.cls end
  function c:GetCableLength() self:read();return self.Cable.CableLength end
  function c:AddSegments(side,n)
    self:read()
    for _=1,n do table.insert(t.cc.Particles,{position=point(x+200),OldPosition=point(x+200)}) end
    for _=-1,n,-1 do table.remove(t.cc.Particles) end
    t:event("resize",self)
  end
  function t.lib:GetCableFromSocket(s) self:read();s:read();return s.cable end
  function t.lib:DisconnectCable(a)
    a:read();assert(a==c)
    t.s.cable,t.o.cable,t.A.parent,t.B.parent=nil,nil,nil,nil
    t:event("disconnect",a)
  end
  function t.lib:ConnectCable(a,s,o)
    a:read();s:read();o:read();assert(a==c and s~=o)
    if not t.reject then
      s.cable,o.cable,s.peer,o.peer=c,c,o,s
      t.A.parent,t.B.parent,t.A.x,t.B.x=s,o,s.x,o.x
    end
    t:event("connect",a)
  end
  if mode~="fresh" then t.s.cable,t.A.parent=c,t.s end
  if mode=="paired" then t.s.peer,t.o.peer,t.o.cable,t.B.parent=t.o,t.s,c,t.o end
  local env=setmetatable({
    os=setmetatable({clock=function()return t.now end},{__index=os}),
    print=function(line)t.logs[#t.logs+1]=line end,
    FName=function(n)return n end,
    StaticFindObject=function(n)
      if n=="/Script/Voyage.ModulesConnectCable" then return t.cls end
      if n=="/Script/Voyage.Default__VoyageMiscBlueprintFunctionLibrary" then return t.lib end
      if n==t.path then return t.item end
    end
  },{__index=_G})
  local W=assert(loadfile(dir.."/world_sync.lua","t",env))()
  local api=state(W.tick,"api")
  api.send=function(line)t.sent[#t.sent+1]=line end
  api.grabbed=function()end -- no ordinary cargo in this world
  local core=Core.new(api,"H")
  state(W.tick,"core",core)
  state(W.tick,"world",t.world)
  state(W.tick,"pawn",t.pawn)
  W.avatar=function()return t.avatar end
  W.boatOf=function()end
  t.api,t.W,t.core=api,W,core
  t.grow=state(W.tick,"growHeld")
  t.settle=state(W.tick,"settle")
  t.guard=state(api.hold,"Cable")
  t.keys=state(t.guard.socket,"sockKey")
  t.keys[t.s.id],t.keys[t.o.id]="a","b"
  core:sockAdd("a",t.s);core:sockAdd("b",t.o)
  core:adopt("a");core:adopt("b")
  core:setConnected(true,"test")
  function t:recv(msg) core:receive(msg) end
  function t:held() return state(t.grow,"inHand") end
  function t:tick(sec)
    self.now=self.now+(sec or .11)
    core:tick()
    if core.connected then self.grow(self.now);self.settle(self.now) end
  end
  function t:take()
    self:recv("H\ta\t"..self.path)
    if self.s.peer then
      self:recv("C\tb\t-");self:recv("R\tb");self:recv("C\ta\t~")
    end
    self:tick()
  end
  function t:clean()
    assert(self.unsafe==0 and self:count("forbidden")==0,table.concat(self.logs))
    for _,line in ipairs(self.logs) do assert(not line:find("error:",1,true),line) end
  end
  return t
end

do
  local t=fixture("paired")
  t:take()
  t:clean()
  assert(t:held() and t.B.parent==t.avatar.Mesh and not t.c.bCanSnapFromStretching,table.concat(t.logs))
  assert(t:count("break")==1 and t:count("attach")==1)
  t:recv("H\ta\t"..t.path);t:recv("C\ta\t~");t:recv("R\tb");t:tick()
  assert(t:count("attach")==1 and t:count("break")==1)
  for _,d in ipairs({30,119,97,33,110,180,33,110,34,117,169,141,35,350}) do
    t.B.parent,t.B.x=nil,t.avatar.x+d
    t:tick()
    assert(t:held() and t.B.parent==t.avatar.Mesh)
  end
  assert(t:held().checked and t:count("attach")==15)
  t:recv("H\t-");t:recv("C\tb\ta");t:tick()
  t:clean()
  assert(not t:held() and t.s.peer==t.o and t.o.peer==t.s and t.c.bCanSnapFromStretching,table.concat(t.logs))
  assert(t:count("disconnect")==1 and t:count("connect")==1)
  t:recv("C\tb\ta");t:tick(1)
  t:clean()
  assert(t:count("connect")==1)
end
print("PASS paired data cable, repeat H/C/R, normal hand distances and reverse reconnection")

local shape="T\ta\t341162,5,10;341362,5,10\t200"
for _,phase in ipairs({"immediate","timed","later","drop","remove","shape","link"}) do
  local t=fixture("paired")
  t:take()
  if phase~="immediate" then
    for i=1,7 do t.B.parent=nil;t:tick() end
    if phase=="later" then t:tick(.3);assert(t:held().checked) end
  end
  local count=t.writes
  t.B.parent,t.B.x=nil,t.avatar.x-341362
  if phase=="drop" then t.api.drop("a")
  elseif phase=="remove" then t:recv("R\ta")
  elseif phase=="shape" then t:recv(shape)
  elseif phase=="link" then t:recv("H\t-");t:recv("C\ta\tb") end
  t:tick()
  assert(not t:held() and not t.core.remoteHand and t.c.bCanSnapFromStretching,phase)
  if phase=="timed" then assert(table.concat(t.logs):find("away 341362 cm",1,true)) end
  assert(not next(t.W.still()) and not next(t.core.linkTry),phase)
  t:recv("H\ta\t"..t.path);t:recv(shape);t:recv("R\ta");t:recv("R\ta");t:tick(2)
  assert(t.writes==count and t.guard.blocked[t.c.id],phase..table.concat(t.logs))
  t:clean()
end
print("PASS 341362 cm hand anomaly before/during/after the old check, drop, remove, shape, link")

local stale={
  function(t)t.A.invalid=true end,
  function(t)t.B.invalid=true end,
  function(t)t.cc.invalid=true end,
  function(t)t.s.invalid=true end,
  function(t)t.s.owner.dying=true end,
  function(t)t.c.dying=true end,
  function(t)t.avatar.invalid=true end,
  function(t)t.avatar.Mesh.invalid=true end,
  function(t)t.avatar.Mesh=t.obj(t.avatar.x,t.avatar) end,
  function(t)t.avatar=t.obj(t.avatar.x) end,
  function(t)t.B.owner=t.obj(t.x) end,
  function(t)t.A.world=t.obj() end,
  function(t)t.s.world=t.obj() end,
  function(t)t.avatar.world=t.obj() end,
  function(t)t.cc.owner=t.o.owner end,
  function(t)t.s.cable=t.obj() end,
  function(t)t.A.parent=t.o end,
  function(t)t.B.parent=t.obj(t.B.x,t.o.owner) end,
  function(t)t.c.world=t.obj() end,
  function(t)t.s.owner.world=t.obj() end,
  function(t)t.c.SphereA=t.c.SphereB end,
  function(t)t.c.SphereB=t.obj(t.B.x,t.c) end,
  function(t)t.c.Cable=t.obj(nil,t.c) end,
  function(t)t.keys[t.s.id]="other" end,
  function(t)t.s.peer=t.o end,
  function(t)t.B.parent=t.o end,
  function(t)t.pawn.grab=t.B end,
  function(t)t.B.x=0/0 end,
  function(t)t.A.x=math.huge end,
  function(t)t.B.x=t.avatar.x+351 end,
  function(t)t.A.x=t.avatar.x+4000 end,
  function(t)state(t.W.tick,"world",t.obj()) end,
}
for i,invalidate in ipairs(stale) do
  local t=fixture("paired")
  t:take();assert(t:held())
  local count=t.writes
  invalidate(t)
  t.grow(t.now+.2)
  assert(not t:held() and not t.core.remoteHand and t.writes==count,i)
  t.api.drop("a");t.grow(t.now+2)
  assert(t.writes==count,i)
  t:clean()
end
print("PASS stale hand guards",#stale)

do
  local t=fixture("fresh")
  t:take();t:clean()
  assert(t:held() and t:count("release")==1 and t:count("plug")==1 and t.inv.n==2)
  t:recv("H\t-");t:recv("C\ta\t@");t:tick(1)
  assert(t:held() and t.core.worn=="a")
  t:recv("H\ta\t"..t.path);t:recv("C\ta\t~");t:tick();t:tick(.8)
  assert(t:held() and not t.core.worn and t:count("plug")==1)
  t:recv("H\t-");t:recv("R\ta");t:recv("R\ta");t:tick(1)
  assert(not t:held() and t:count("remove")==1 and t.inv.n==2)
  t:clean()
end
print("PASS new electrical cable, worn to hand, single removal and restored local stock")

for _,phase in ipairs({"break","physics","attach","wake","release","detach","disconnect","connect","resize"}) do
  local t=fixture(phase=="release" and "fresh" or "paired")
  local stopAt
  local function poison(k)
    if k==phase then
      stopAt=t.writes
      t.B.invalid=true
    end
  end
  if phase=="detach" or phase=="disconnect" or phase=="connect" or phase=="resize" then
    t:take()
    t.after=poison
    if phase=="resize" then
      t:recv("T\ta\t341162,5,10;341212,5,10;341262,5,10;341362,5,10\t200")
    else
      t:recv("H\t-");t:recv("C\ta\tb")
    end
    t:tick()
  else
    t.after=poison
    t:take()
  end
  assert(stopAt and not t:held(),phase)
  local allowance=phase=="release" and 1 or 0 -- the inventory rollback
  for i=1,12 do t:tick(.55) end
  assert(t.writes==stopAt+allowance and t.inv.n==2,phase..table.concat(t.logs))
  t:clean()
end
print("PASS invalidation during nine native operations stops all further cable mutations")

do
  local t=fixture("paired")
  local at="341162,5,10;341362,5,10"
  local parts=t.cc.Particles
  assert(t.api.shape(t.s)=="341162.0,5.0,10.0;341362.0,5.0,10.0\t200.0")
  t:recv("T\ta\t341360,5,10;341160,5,10\t205")
  assert(parts[1].position.X==341160 and parts[2].OldPosition.X==341360 and t.cc.CableLength==205)
  local count=t.writes
  for _,bad in ipairs({
    at,at.."\t",at.."\t-1",at.."\t1e300",at.."\t200\tx",at..";\t200",
    "junk;"..at.."\t200","1,2,nan;"..at.."\t200","1,2,1e309;"..at.."\t200",
    ("341162,5,10;"):rep(400).."341360,5,10\t200",
    "341162,5,10;0,0,-16\t5180","341162,5,10;0,0,-16;341362,5,10\t5180",
    "10,5,10;210,5,10\t200"
  }) do
    t:recv("T\ta\t"..bad)
    assert(t.writes==count and t.cc.CableLength==205,bad:sub(1,45))
  end
  parts[2].position.X=0
  assert(not t.api.shape(t.s))
  parts[1].position.X=40
  assert(not t.api.shape(t.s),"entire polyline detached from the actual endpoints")
  t:clean()
end
print("PASS malformed, oversized, origin-spanning and translated T records rejected in both directions")

do
  local t=fixture("paired")
  t:take();t:recv("H\t-");t:tick(.3);assert(t:held())
  t:tick(.5)
  assert(not t:held() and t.B.sim and t.c.bCanSnapFromStretching)
  t:take();assert(t:held())
  t:recv("C\ta\t-");t:tick();t:tick(.8)
  assert(not t:held() and not t.core.remoteHand,"anchor disconnected without R")
  t:take();assert(t:held())
  t.s.cable=nil
  local before=t.writes
  t:recv("R\ta");t:tick()
  assert(not t:held() and t.writes==before,"R after the cable had already vanished")
  t:clean()
end
print("PASS delayed drop, lost R, removal after native disappearance")

do
  local t=fixture("paired")
  t:take();t.reject=true
  t:recv("H\t-");t:recv("C\ta\tb");t:tick()
  for i=1,30 do
    t:recv(i%2==0 and "C\ta\tb" or "C\tb\ta")
    t:tick(.51)
  end
  t:clean()
  assert(t:count("connect")==1 and t:count("virtual")==0 and not next(t.core.linkTry),"failed native link was replayed")
end
do
  local t=fixture("paired")
  t:recv("H\ta\t/Game/Data/Assets/Cable/DA_Cable_Electricity.DA_Cable_Electricity")
  t:tick()
  assert(t.writes==0 and t.s.peer==t.o,"wrong item disturbed a pair")
  t:clean()
end
print("PASS failed native connection cannot fall through to grab or virtual retry, wrong item rejected")

do
  local t=fixture("fresh")
  for _,msg in ipairs({"H\ta\t/Game/Anything.A","H\ta\t"..t.path.."\textra","H\ta\t",
    "C\ta\ta","C\ta\tb\textra","R\ta\textra"}) do t:recv(msg);t:tick() end
  assert(t.writes==0 and not t:held())
  t:recv("H\tmissing\t"..t.path);t:recv("C\tmissing\tb")
  for i=1,24 do t:tick(.6) end
  assert(not t.core.remoteHand and not next(t.core.linkTry) and not next(t.core.links))
  t.keys[t.s.id]="missing";t.core:sockAdd("missing",t.s)
  for i=1,12 do t:tick(.6) end
  assert(t.writes==0 and t:count("virtual")==0,"late socket revived expired work")
  t:clean()
end
do
  local t=fixture("paired")
  t:take();t:recv(shape);assert(next(t.W.still()))
  t:recv("H\t-");t:recv("C\tmissing\ta")
  t.core:setConnected(false)
  assert(not t:held() and not t.core.dropAt and not t.core.remoteHand and not next(t.core.linkTry))
  assert(not next(t.guard.items) and not next(t.W.still()))
  local count=t.writes
  t:recv("H\ta\t"..t.path);t:recv("C\ta\tb");t:recv("R\ta");t:recv(shape)
  t:tick(1);t.core:setConnected(true,"next");t:tick(1)
  assert(t.writes==count and not t:held())
  t:clean()
end
do
  local t=fixture("paired")
  t:take();t:recv(shape)
  local before=t.writes
  t.core:sockRemove("a");t:tick()
  assert(not t:held() and not next(t.W.still()) and t.writes==before)
  t:clean()
end
do
  local t=fixture("paired")
  t:take();t:recv(shape)
  local before=t.writes
  t.A.invalid,t.avatar.invalid=true,true
  state(t.W.start,"reset")()
  assert(not t:held() and not next(t.W.still()) and not next(t.guard.items) and not next(t.guard.blocked))
  t.grow(t.now+2);t.settle(t.now+2)
  assert(t.writes==before)
  t:clean()
end
print("PASS command expiry, socket removal, transport reconnect and world reset")

for _,phase in ipairs({"physics","detach","attach","wake"}) do
  local t=fixture("paired")
  t.B.x=t.o.x+100
  local stop
  t.after=function(k)
    if k==phase then stop=t.writes;t.A.invalid=true end
  end
  assert(not t.W.fixEnds(t.c,t.s,t.o))
  assert(stop and t.writes==stop)
  t:clean()
end
print("PASS socket repair aborts immediately if the opposite end is lost")

-- The sender can poll the held socket either before or after the released
-- one. Use both real cores, including local hand detection and outbound T.
for _,order in ipairs({{"a","b"},{"b","a"}}) do
  local guest,host=fixture("paired"),fixture("paired")
  guest.core.tag="C"
  guest.core.sockOrder=order
  guest.sent,host.sent={},{}
  local wire={}
  local function step(dt)
    guest:tick(dt)
    for _,line in ipairs(guest.sent) do
      host:recv(line)
      local k=line:sub(1,1)
      wire[k]=(wire[k] or 0)+1
    end
    guest.sent={}
    host:tick(dt)
  end
  guest.s.peer,guest.o.peer,guest.o.cable,guest.B.parent=nil,nil,nil,nil
  guest.pawn.grab,guest.pawn.x=guest.B,guest.avatar.x
  step(2)
  assert(host:held() and host:count("break")==1 and host:count("attach")==1)
  for _=1,8 do step(.16) end
  assert(wire.H==1 and wire.R==1 and wire.C==2 and wire.T>=8 and host:held())
  assert(host.W.still()[host.c.id].shaped)
  guest.pawn.grab=nil
  guest.s.peer,guest.o.peer,guest.o.cable,guest.B.parent=guest.o,guest.s,guest.c,guest.o
  step(.2);step(.9)
  assert(host.s.peer==host.o and host.o.peer==host.s and not host:held())
  assert(wire.H==2 and wire.C==3 and host:count("connect")==1 and #host.sent==0)
  guest:clean();host:clean()
end
print("PASS paired adapters, both socket orders, detach/hold/shape/relink with no echo")

do
  local t=fixture("paired")
  t.after=function(k)
    if k=="wake" then t.cc.Particles={} end
  end
  t:recv(shape)
  assert(t:count("wake")==1)
  t:clean()
end
do
  local t=fixture("paired")
  t:take()
  local foreign=t.obj(t.o.x,t.o.owner)
  t.after=function(k)
    if k=="disconnect" then t.o.peer,foreign.peer=foreign,t.o end
  end
  t:recv("H\t-");t:recv("C\ta\tb");t:tick()
  assert(t.o.peer==foreign and t:count("connect")==0,"replaced a newer connection during disconnect")
  t:clean()
end
print("PASS particle array resized at wake and socket claimed during link")

-- A live barge and a World Partition cell each return a separate actor
-- world. Their socket components are both in the playable world.
for _,bad in ipairs({"none","owner","parent","name","barge","wrongBoat","component","ended","replacement",
    "cell","map","path","identity","shore","shoreComponent","shoreName","cellEnded","cellReplaced"}) do
  local t=fixture("paired")
  local b,part,shore=t.obj(t.x),t.s.owner,t.o.owner
  local sub,cell=t.obj(),t.obj()
  local function named(o,n)
    o.name=n
    function o:GetFName() self:read();return {ToString=function()return self.name end} end
  end
  named(t.world,"VoyageWorld2");named(cell,t.world.name)
  named(b,"BP_Boat_Barge_C19")
  named(part,b.name.."LevelInstanceBP_MooringCable_Socket_Male_C_1")
  function part:GetAttachParentActor() return self.parent end
  part.world,part.owner,part.parent=sub,b,b
  local entry={h=b}
  state(t.W.tick,"boats",{boats={BP_Boat_Barge_C=entry}})
  named(t.s,"VoyageModuleSocketView");named(t.o,t.s.name)
  shore.world=cell
  local path="/Game/Maps/VoyageWorld2/_Generated_/C01.VoyageWorld2:PersistentLevel.BP_MooringCable_Socket_Female_C_UAID_DEMO_55"
  if bad=="map" then path=path:gsub("Maps/VoyageWorld2","Maps/Other")
  elseif bad=="path" then path=path:gsub("C01%.VoyageWorld2","C01.Other") end
  shore.path="BP_MooringCable_Socket_Female_C "..path
  local male,female=part.name.."/"..t.s.name,path.."/"..t.o.name
  t.path,t.item.path=Core.MOORING_ITEM,"Item "..Core.MOORING_ITEM
  t.core:sockRemove("a");t.core:sockRemove("b")
  t.keys[t.s.id],t.keys[t.o.id]=male,female
  t.core:sockAdd(male,t.s);t.core:sockAdd(female,t.o)
  t.core:adopt(male);t.core:adopt(female)
  if bad=="owner" then part.owner=nil
  elseif bad=="parent" then part.parent=nil
  elseif bad=="name" then b.name="BP_Boat_Barge_C1"
  elseif bad=="barge" then b.world=sub
  elseif bad=="wrongBoat" then part.owner=t.obj(t.x)
  elseif bad=="component" then t.s.world=sub
  elseif bad=="ended" then b.dying=true
  elseif bad=="cell" then cell.name="Other"
  elseif bad=="identity" then shore.path=shore.path.."0"
  elseif bad=="shore" then shore.dying=true
  elseif bad=="shoreComponent" then t.o.world=cell
  elseif bad=="shoreName" then t.o.name="Other"
  elseif bad=="cellEnded" then cell.invalid=true end
  local take=bad=="cellReplaced" and female or male
  local free=take==male and female or male
  t:recv("H\t"..take.."\t"..t.path)
  t:recv("C\t"..free.."\t-");t:recv("R\t"..free);t:recv("C\t"..take.."\t~")
  t:tick()
  if bad=="none" then
    assert(t.core.moor and not t:held() and t.writes==0,table.concat(t.logs))
    t:recv("H\t-");t:recv("C\t"..female.."\t"..male);t:tick()
    assert(t.s.peer==t.o and not t.core.moor and t.writes==0,table.concat(t.logs))
  elseif bad=="replacement" or bad=="cellReplaced" then
    assert(t.core.moor,table.concat(t.logs))
    local count=t.writes
    if bad=="replacement" then entry.h=nil else cell.invalid=true end
    t:recv("H\t-");t:recv("R\t"..take);t:tick(.4)
    assert(not t.core.moor and count==t.writes)
  else
    assert(not t.core.moor and not t:held() and t.writes==0,bad..":"..t.writes.." "..table.concat(t.logs))
  end
  t:clean()
end
print("PASS streamed barge and shore sockets, current component world, live mount and cell identity")

-- Run the real registration and EndPlay hooks with a simulated
-- replacement that arrives first. A key alone must not transfer a hand command.
for _,stage in ipairs({"pending","holding"}) do
  local t=fixture("fresh")
  local env=state(t.W.start,"_ENV")
  local ended
  env.RegisterHook=function() return 1,2 end
  env.RegisterBeginPlayPostHook=function() end
  env.RegisterEndPlayPreHook=function(f) ended=f end
  env.RegisterLoadMapPreHook=function() end
  t.W.start()
  local register=state(t.W.tick,"register")
  local sockets=state(register,"sockets")
  state(sockets,"sockClass",t.cls)
  local by=state(register,"byAddr")
  local function add(actor,s)
    function actor:K2_GetComponentsByClass() return {s} end
    function s:GetFName() return {ToString=function() return "Socket" end} end
    by[actor.id]=by[actor.id] or {keys={}}
    sockets(actor,"device",by[actor.id])
  end
  local function finish(actor)
    ended({get=function()return actor end},{get=function()return 3 end})
  end
  t.core:sockRemove("a")
  add(t.s.owner,t.s)
  local key="device/Socket"
  t:recv("H\t"..key.."\t"..t.path)
  add(t.s.owner,t.s)
  local stray=t.obj(t.x,t.obj(t.x))
  stray.world=t.obj()
  add(stray.owner,stray)
  assert(t.core.remoteHand and t.core.socks[key].h==t.s)
  if stage=="holding" then t:tick();assert(t:held()) end
  local writes=t.writes
  local replacement=t.obj(t.x,t.obj(t.x))
  add(replacement.owner,replacement)
  t:tick()
  assert(t.writes==writes and not t:held() and not t.core.remoteHand,"stale command replayed")
  finish(t.s.owner)
  assert(t.core.socks[key].h==replacement and t.keys[t.s.id]==nil and t.keys[replacement.id]==key)
  local owner=replacement.owner
  replacement.owner=t.obj(t.x)
  assert(not t.guard.socket(replacement))
  replacement.owner=owner
  assert(t.guard.socket(replacement)==key)
  if stage=="pending" then
    t:recv("H\t"..key.."\t"..t.path);t:tick()
    assert(t:held() and t:count("plug")==1)
  end
  writes=t.writes
  finish(owner)
  assert(not t.core.socks[key] and not t.keys[replacement.id] and not t:held() and writes==t.writes)
  t:clean()
end
print("PASS socket replacement before old EndPlay, including pending and active holds")

local male="boat/BP_MooringCable_Socket_Male_C_1/View"
local female="/cell/BP_MooringCable_Socket_Female_C_UAID_SITE_1/View"
local other="/cell/BP_MooringCable_Socket_Female_C_UAID_SITE_2/View"
local function moored()
  local t=fixture("paired")
  t.c.MaxLength=2000
  t.path,t.item.path=Core.MOORING_ITEM,"Item "..Core.MOORING_ITEM
  t.core:sockRemove("a");t.core:sockRemove("b")
  t.keys[t.s.id],t.keys[t.o.id]=male,female
  t.core:sockAdd(male,t.s);t.core:sockAdd(female,t.o)
  t.core:adopt(male);t.core:adopt(female)
  t.next=t.obj(t.x+275,t.obj(t.x+275))
  t.keys[t.next.id]=other
  t.core:sockAdd(other,t.next)
  t.sent={}
  return t
end

-- A real release starts with H anchor, C berth -, R berth, C anchor ~.
-- The remote player still holds the free end. Only a later R anchor means
-- removal. A final C in either direction confirms where it went.
for _,case in ipairs({"same","reverse","sameBeforeDrop","interleaved","remove","removeEarly",
    "redirect","occupied","overstretch","timeout","disconnect","replace","retire","stale","otherHand","invalidated"}) do
  local t=moored()
  for _,packet in ipairs({"H\t"..male.."\t"..t.path,"C\t"..female.."\t-","R\t"..female,
      "C\t"..male.."\t~","H\t"..male.."\t"..t.path}) do
    t:recv(packet);t:tick()
  end
  local sample="T\t"..male.."\t341162,5,10;341362,5,10\t200"
  for _=1,20 do t:recv(sample);t:tick(.13) end
  assert(t.core.moor and not t:held() and t.writes==0 and t.s.peer==t.o and t.o.peer==t.s)
  assert(not next(t.W.still()) and not next(t.core.active) and not next(t.core.linkTry))
  if case=="sameBeforeDrop" then t:recv("C\t"..female.."\t"..male) end
  if case=="removeEarly" then t:recv("R\t"..male);t:tick(.5);assert(t.writes==0) end
  t:recv("H\t-")
  if case=="same" or case=="sameBeforeDrop" or case=="interleaved" or case=="reverse" then
    if case=="interleaved" then t:recv("R\t"..male) end
    local pair=case=="reverse" and male.."\t"..female or female.."\t"..male
    t:recv("C\t"..pair);t:recv("C\t"..pair)
    t:recv(sample);t:recv("R\t"..female)
    assert(table.concat(t.logs):find("final unchanged",1,true))
  elseif case=="redirect" or case=="occupied" or case=="overstretch" then
    if case=="occupied" then t.next.peer=t.obj() end
    if case=="overstretch" then t.c.MaxLength=225 end
    for _=1,3 do t:recv("C\t"..other.."\t"..male) end
  else
    if case=="timeout" then t:tick(6)
    elseif case=="disconnect" then t.core:setConnected(false);t.core:setConnected(true,"again")
    elseif case=="replace" then t.core:sockRemove(female);t.core:sockAdd(female,t.o)
    elseif case=="retire" then t.guard.retire(t.c.id)
    elseif case=="stale" then t.B.invalid=true
    elseif case=="otherHand" then t.pawn.grab=t.B
    elseif case=="invalidated" then t.after=function(k) if k=="break" then t.o.invalid=true end end end
    t:recv("R\t"..male);t:recv("R\t"..male)
  end
  for i=1,14 do t:tick(.5) end
  if case=="remove" or case=="removeEarly" or case=="invalidated" then
    assert(t:count("break")==1 and t.writes==1 and not t.s.peer and not t.o.peer,case)
  elseif case=="redirect" then
    assert(t:count("break")==1 and t:count("connect")==1 and t.s.peer==t.next and t.next.peer==t.s and not t.o.peer)
  else
    assert(t.writes==0 and t.s.peer==t.o and t.o.peer==t.s,case..table.concat(t.logs))
  end
  assert(t:count("virtual")==0 and t:count("attach")==0 and not t.core.moor and not t:held())
  assert(t.inv.n==2)
  t:clean()
end
print("PASS final-only mooring hold, return, transfer, removal, races and loss of the original pair")

do
  local t=moored()
  t.s.peer,t.o.peer,t.s.cable,t.o.cable=nil,nil,nil,nil
  assert(t.api.link(t.o,t.s,true)==nil and t.writes==0)
  t:recv("C\t"..female.."\t"..male)
  t:recv("R\t"..male);t:tick(.8)
  assert(t.writes==0 and not t:held())
  t:clean()
end
do
  local t=fixture("paired")
  t:take();t.B.x=0;t:tick()
  assert(t.guard.blocked[t.c.id] and not t:held())
  local stop=t.writes
  t.c.invalid,t.A.invalid,t.B.invalid=true,true,true
  t.s.cable,t.o.cable=nil,nil
  t.guard.retire(t.c.id)
  t:recv("H\t-");t:recv("C\tb\ta")
  for _=1,15 do t:tick(.6) end
  assert(t.writes==stop and t:count("virtual")==0)
  t:clean()
end
print("PASS no virtual link on absent mooring or quarantined cable after native reel-in")

for _,takeFirst in ipairs({true,false}) do
  for _,remove in ipairs({true,false}) do
    local guest,host=moored(),moored()
    guest.core.tag="C"
    local anchor,loose=guest.s,guest.o
    local endHeld,endFixed=guest.B,guest.A
    if takeFirst then anchor,loose,endHeld,endFixed=loose,anchor,endFixed,endHeld end
    local wire={}
    local function step(dt)
      guest:tick(dt)
      for _,line in ipairs(guest.sent) do
        local k=line:sub(1,1)
        wire[k]=(wire[k] or 0)+1
        host:recv(line)
      end
      guest.sent={}
      host:tick(dt)
    end
    anchor.peer,loose.peer,loose.cable,endHeld.parent=nil,nil,nil,nil
    guest.pawn.grab,guest.pawn.x=endHeld,guest.avatar.x
    step(2)
    for _=1,22 do step(.12) end
    assert(host.core.moor and not host:held() and host.writes==0)
    assert(wire.H==1 and wire.C==2 and wire.R==1 and not wire.T)
    guest.pawn.grab=nil
    if remove then
      anchor.cable,endFixed.parent=nil,nil
    else
      anchor.peer,loose.peer,loose.cable,endHeld.parent=loose,anchor,guest.c,loose
    end
    step(.1);step(.4)
    if remove then
      assert(wire.R==2 and host.writes==1 and host:count("break")==1)
      assert(not host.s.peer and not host.o.peer)
      host.s.cable,host.o.cable=nil,nil
    else
      assert(wire.C==3 and host.writes==0 and host.s.peer==host.o and host.o.peer==host.s)
    end
    step(.3);step(2)
    assert(not wire.T and wire.H==2 and #host.sent==0 and not host.core.moor)
    assert(guest.writes==0 and host.inv.n==2)
    guest:clean();host:clean()
  end
end
print("PASS both mooring adapters, both released ends, no shape traffic or echo, one final removal")

for _,case in ipairs({"near","far","empty","invalid"}) do
  local t=moored()
  t.s.peer,t.o.peer,t.s.cable,t.o.cable,t.A.parent,t.B.parent=nil,nil,nil,nil,nil,nil
  if case=="far" then t.o.x,t.B.x=t.x+1593,t.x+1593
  elseif case=="empty" then t.cc.Particles={}
  elseif case=="invalid" then t.cc.CableLength=0/0 end
  t.item.CableClass=t.cls
  function t.world:SpawnActor(cls,where)
    assert(cls==t.cls and where.X==t.s.x)
    t:event("spawn",t.c)
    return t.c
  end
  function t.c:K2_DestroyActor()
    self:read();self.invalid=true;t:event("cleanup",self)
  end
  t:recv("H\t"..male.."\t"..t.path);t:recv("C\t"..male.."\t~");t:tick()
  assert(t.core.moor and t.writes==0)
  t:recv("H\t-")
  for _=1,3 do t:recv("C\t"..female.."\t"..male);t:tick() end
  assert(t:count("spawn")==1 and t:count("plug")==0 and t.inv.n==2)
  if case=="near" then
    assert(t:count("connect")==1 and t.s.peer==t.o and t.o.peer==t.s and t.A.parent==t.s and t.B.parent==t.o)
  else
    assert(t:count("cleanup")==1 and t.writes==2 and not t.s.peer and not t.o.peer)
  end
  t:clean()
end
print("PASS new physical mooring only on explicit final C, no inventory loan")

do
  local left,right=moored(),moored()
  right.core.tag="C"
  local function step(a,b,dt)
    a:tick(dt)
    for _,line in ipairs(a.sent) do b:recv(line) end
    a.sent={};b:tick(dt);assert(#b.sent==0)
  end
  local function take(a)
    a.s.peer,a.o.peer,a.o.cable,a.B.parent=nil,nil,nil,nil
    a.pawn.grab,a.pawn.x=a.B,a.avatar.x
  end
  take(right);step(right,left,2)
  right.pawn.grab,right.s.peer,right.o.peer,right.o.cable,right.B.parent=nil,right.o,right.s,right.c,right.o
  step(right,left,.2)
  assert(not left.core.moor and left.writes==0)
  take(left);step(left,right,.2)
  left.pawn.grab,left.s.cable,left.A.parent=nil,nil,nil
  step(left,right,.2);step(left,right,.4)
  assert(right:count("break")==1,"quiet window suppressed the other player's removal")
  left:clean();right:clean()
end
print("PASS immediate other-player removal after unchanged return")

for _,case in ipairs({"wake","library","particles","parentChanged"}) do
  local t=moored()
  t:recv("H\t"..male.."\t"..t.path)
  assert(t.core.moor)
  if case=="wake" then
    local h=t.guard.record(t.c,t.s)
    h.frozen=true
    t.W.still()[h.ca]=h
    t.after=function(k)if k=="wake" then t.next.peer=t.obj() end end
  elseif case=="library" then
    t.lib.invalid=true
    state(t.W.start,"allCables")[t.c.id]=t.c
  elseif case=="particles" then
    t.cc.Particles={}
  elseif case=="parentChanged" then
    t.B.parent=t.next
  end
  t:recv("H\t-");t:recv("C\t"..other.."\t"..male)
  assert(t:count("break")==0 and t:count("connect")==0 and t.s.peer==t.o and t.o.peer==t.s,case)
  t:clean()
end
print("PASS occupied after wake or unavailable transfer preserves the original mooring")

-- At the boat the game can reel in immediately without ever entering H.
-- The sockets can be polled in either order, or one frame apart.
for _,case in ipairs({"board","reversePoll","split","reeling","missingR","missingC","onlyR",
    "duplicate","timeout","disconnect","retire","replace","stale","localHand","held","returned","redirected"}) do
  local t=moored()
  local a,b=female,male
  if case=="reversePoll" then a,b=b,a end
  local function event(k,p)
    t:recv((p and "C\t"..k.."\t"..p or "R\t"..k))
    if case=="split" then t:tick(.18) end
  end
  if case~="onlyR" then event(a,"-") end
  event(a);event(a)
  if case=="timeout" then t:tick(2.1)
  elseif case=="disconnect" then t.core:setConnected(false);t.core:setConnected(true,"again")
  elseif case=="duplicate" then b=a
  elseif case=="replace" then t.core:sockRemove(a);t.core:sockAdd(a,t.o) end
  if case~="onlyR" and case~="missingC" then event(b,case=="reeling" and "~" or "-") end
  if case~="missingR" then event(b) end
  assert(t.writes==0,"must wait for final C")
  if case=="retire" then t.guard.retire(t.c.id)
  elseif case=="stale" then t.B.invalid=true
  elseif case=="localHand" then t.pawn.grab=t.B
  elseif case=="held" then t:recv("H\t"..male.."\t"..t.path)
  elseif case=="returned" then event(a,b)
  elseif case=="redirected" then event(b,other) end
  t:tick(.25)
  if case=="board" or case=="reversePoll" or case=="split" or case=="reeling" then
    assert(t.writes==1 and t:count("break")==1 and not t.s.peer and not t.o.peer,case)
    assert(table.concat(t.logs):find("final removed",1,true))
    t.s.cable,t.o.cable=nil,nil
    for _=1,3 do event(a,"-");event(a);event(b,"-");event(b) end
    t:tick(.9)
    assert(t.writes==1 and #t.sent==0,case)
  else
    t:tick(3)
    assert(t.writes==0 and t.s.peer==t.o and t.o.peer==t.s,case)
    if case~="held" then assert(not t.core.moor) end
  end
  assert(not t:held() and t.inv.n==2)
  t:clean()
end
print("PASS boat-side reel without hand requires both C/R pairs and a live unchanged cable")

for _,order in ipairs({"boat","pier","reel"}) do
  local guest,host=moored(),moored()
  guest.core.tag="C"
  local wire={}
  local function step(dt)
    guest:tick(dt)
    for _,line in ipairs(guest.sent) do
      host:recv(line)
      local k=line:sub(1,1)
      wire[k]=(wire[k] or 0)+1
    end
    guest.sent={}
    host:tick(dt)
  end
  step(2)
  if order=="pier" then guest.core.sockOrder={female,male,other} end
  guest.s.peer,guest.o.peer,guest.o.cable,guest.B.parent=nil,nil,nil,nil
  if order=="reel" then
    step(.1)
    assert(wire.C==2 and wire.R==1 and host.writes==0)
  end
  guest.s.cable,guest.A.parent=nil,nil
  step(.1)
  assert(wire.C==2 and wire.R==2 and not wire.H and not wire.T and host.writes==0)
  step(.3)
  assert(host:count("break")==1 and host.writes==1 and not host.s.peer and not host.o.peer)
  host.s.cable,host.o.cable=nil,nil
  step(.3);step(2)
  assert(#host.sent==0 and not host.core.moor and guest.writes==0)
  guest:clean();host:clean()
end
print("PASS both real socket pollers, no hand event, one board-side removal without echo")

-- A free socket across the deck is within the 20 m spool capacity but
-- much farther away than the cable the observer actually has deployed.
for _,distance in ipairs({307,335,520,521,1593,1861,2001}) do
  local t=moored()
  local alt="boat/BP_MooringCable_Socket_Male_C_7/View"
  t.core:sockRemove(other)
  t.keys[t.next.id]=alt
  t.core:sockAdd(alt,t.next)
  t.o.x,t.B.x=t.x+307,t.x+307
  t.next.x=t.o.x-distance
  t.cc.CableLength,t.cc.NumSegments=260,13
  for i=3,14 do
    local p=t.x+(i-1)*20
    t.cc.Particles[i]={position=point(p),OldPosition=point(p)}
  end
  t:recv("H\t"..female.."\t"..t.path)
  t:recv("H\t-");t:recv("C\t"..female.."\t"..alt)
  if distance<=520 then
    assert(t:count("break")==1 and t:count("connect")==1 and t.A.parent==t.next and t.B.parent==t.o)
  else
    assert(t.writes==0 and t.s.peer==t.o and t.o.peer==t.s,distance)
  end
  t:clean()
end
print("PASS check deployed length as well as spool capacity before moving a boat-side mooring")

-- Both live Lua adapters handle actual H/C/R and Q/q lines. UE objects,
-- clock, connection boundaries and line delivery are simulated.
local Net=require("network")
local function sizes(line,n)
  local cc=line.c.Cable
  cc.NumSegments,cc.CableLength,cc.Particles=n,n*line.c.CableSegmentLength,{}
  for i=1,n+1 do cc.Particles[i]={} end
end
local function mooringRig(role,n)
  local t=fixture("paired")
  local core=t.core
  core:setConnected(false);core.tag=role
  core:sockRemove("a");core:sockRemove("b")
  local function named(o,n)
    o.name=n
    function o:GetFName()self:read();return {ToString=function()return self.name end}end
    return o
  end
  local function class(o,n)
    local kind=named(t.obj(),n)
    function o:GetClass() self:read();return kind end
  end
  t.inv.n=0
  function t.pawn:IsAlive()return true end
  local env=state(t.W.tick,"_ENV")
  local previous,lookup=env.StaticFindObject,{}
  t.gi,t.gs,t.saves=t.obj(),t.obj(),t.obj()
  class(t.gs,"BP_VoyageGameState_C")
  t.world.GameState=t.gs
  t.gi.active="Playing"
  t.saves.reads,t.saves.pending,t.saves.owner=0,false,t.gi
  function t.saves:GetOuter()return self.owner end
  function t.saves:HasPendingSaveGame()
    self.reads=self.reads+1
    if self.reads==self.startOn then self.pending=true end
    return self.pending
  end
  function t.gi:GetCurrentState()return {ToString=function()return self.active end}end
  env.FindFirstOf=function(k)
    if k=="VoyageGameInstance" then return t.gi end
    if k=="VoyageGameStateSubsystem" then return t.saves end
  end
  env.StaticFindObject=function(k)return lookup[k] or previous(k)end
  local function reflect(instance,owner,symbol,fields,types)
    local base="/Script/Voyage."..owner
    local path=base..":"..symbol
    local cls=previous(base) or named(t.obj(),owner)
    local fn=named(t.obj(),symbol)
    fn.owner,fn.path=cls,"Function "..path
    lookup[base],lookup[path]=cls,fn
    function fn:GetOuter()return self.owner end
    function fn:ForEachProperty(cb)
      for _,k in ipairs(fields())do
        local v=named(t.obj(),k)
        class(v,types[k] or "UnknownProperty")
        cb(v)
      end
    end
    if instance then function instance:IsA(c)return c==cls end end
    return fn
  end
  t.parameters,t.argTypes={"Side","Num"},{Side="IntProperty",Num="IntProperty",Extra="IntProperty"}
  t.fn=reflect(nil,"ModulesConnectCable","AddSegments",function()return t.parameters end,t.argTypes)
  local function result()return {"ReturnValue"}end
  t.stateFn=reflect(t.gi,"VoyageGameInstance","GetCurrentState",result,{ReturnValue="NameProperty"})
  t.saveFn=reflect(t.saves,"VoyageGameStateSubsystem","HasPendingSaveGame",result,{ReturnValue="BoolProperty"})
  t.path,t.item.path=Core.MOORING_ITEM,"Item "..Core.MOORING_ITEM
  local sub,cell=t.obj(),named(t.obj(),"Sea")
  named(t.world,cell.name)
  local boat=named(t.obj(t.x),"BP_Boat_Barge_C732")
  function boat:GetVelocity()return {X=self.speed or 0,Y=0,Z=0}end
  t.boat=boat
  state(t.W.tick,"boats",{boats={BP_Boat_Barge_C={h=boat}}})
  local function line(index,count,span)
    local x=t.x+index*800
    local s,o=t.obj(x,t.obj(x)),t.obj(x+span,t.obj(x+span))
    local c=t.obj(x)
    class(c,"BP_ModuleCable_Mooring_C")
    class(s.owner,"BP_MooringCable_Socket_Male_C")
    class(o.owner,"BP_MooringCable_Socket_Female_C")
    named(s,"VoyageModuleSocketView");named(o,s.name)
    named(s.owner,boat.name.."LevelInstanceBP_MooringCable_Socket_Male_C_"..index)
    s.owner.world,s.owner.owner=sub,boat
    function s.owner:GetAttachParentActor()return self.owner end
    o.owner.world=cell
    local path="/Game/Maps/Sea/_Generated_/Cell.Sea:PersistentLevel.BP_MooringCable_Socket_Female_C_UAID_TEMP_"..index
    o.owner.path="BP_MooringCable_Socket_Female_C "..path
    local k,p=s.owner.name.."/"..s.name,path.."/"..o.name
    s.peer,o.peer,s.cable,o.cable=o,s,c,c
    c.Cable,c.SphereA,c.SphereB,c.CableItem=t.obj(x,c),t.obj(x,c),t.obj(x+span,c),t.item
    c.SphereA.parent,c.SphereB.parent=s,o
    c.IsA,c.GetCableLength=t.c.IsA,t.c.GetCableLength
    c.bMooringCable,c.bIntegratedCable,c.bCanSnapFromStretching=true,true,true
    c.bIsConnected,c.bDisconnectedA,c.bDisconnectedB=true,false,false
    c.bAllowAddSegments,c.bAllowRemoveSegments,c.Cable.bDisableSimulation=true,true,false
    c.CableSegmentLength,c.SavedSegmentLength,c.SegmentLengthScale=20,20,1
    c.MinSegments,c.MaxLength=8,2000
    local r={s=s,o=o,k=k,p=p,c=c,n=count}
    sizes(r,count)
    function c:AddSegments(side,add)
      assert(self==t.target.c and role=="C" and side==1 and add>=1 and add<=6)
      t:event("plus",self)
      if not t.refuse then sizes(r,self.Cable.NumSegments+add) end
    end
    t.keys[s.id],t.keys[o.id]=k,p
    core:sockAdd(k,s);core:sockAdd(p,o)
    return r
  end
  t.target=line(n==3 and 47 or 1,14,305)
  t.spare=line(n==3 and 82 or 0,11,262)
  if n==0 then t.target,t.spare=t.spare,t.target end
  t.worldId=string.rep("e",32)
  t.api.cargoWorld=function()if core.connected then return t.worldId end end
  function t:join()
    core:setConnected(false)
    core.sentSnapshot,core.wantSnapshot,core.syncRetry=nil,nil,nil
    core.transportId="current"
    t.sent={}
    state(Net.syncStart,"request")(core,t.now)
  end
  function t:grab()
    local a=self.target
    a.s.peer,a.o.peer,a.o.cable,a.c.SphereB.parent=nil,nil,nil,nil
    self.pawn.grab,self.pawn.x=a.c.SphereB,a.c.SphereB.x
  end
  function t:back(count)
    local a=self.target
    self.pawn.grab,a.s.peer,a.o.peer,a.o.cable,a.c.SphereB.parent=nil,a.o,a.s,a.c,a.o
    sizes(a,count)
  end
  t:join()
  return t
end
local function lengthPair(n)
  local h,g=mooringRig("H",n),mooringRig("C",n)
  local d={lines={}}
  function d:flush(a,b)
    local lines=a.sent
    a.sent={}
    for _,msg in ipairs(lines) do
      local k=msg:match("^b7\t(.)\t")
      if k then self.lines[k]=msg end
      if not self.filter or self:filter(a,b,msg,k) then
        if not Net.syncLine(b.core,msg,function()if b.core.tag=="H" then b.core:snapshot()end end)then b:recv(msg)end
      end
    end
  end
  function d:step(n)
    for i=1,n or 1 do
      g:tick(.1);h:tick(.1)
      self:flush(g,h);self:flush(h,g)
    end
  end
  function d:check(expected)
    assert(h.writes==0 and g.writes==expected and g:count("plus")==expected,table.concat(h.logs)..table.concat(g.logs))
    assert(g.inv.n==0 and h.inv.n==0)
    h:clean();g:clean()
  end
  d:step(22)
  assert(g.core.berth.base,table.concat(g.logs))
  return d,g,h
end

-- A normal same-length return and a lost Q look alike on the host.
-- Neither is a local readback, nor should the host issue a new packet.
for _,case in ipairs({"same","lostQ","restored","hard","held","guest"}) do
  local d,g,h=lengthPair(1)
  local D=require("coop_diag")
  local original,closed,expired,noReply,unchanged=D.event,0,0,0,0
  D.event=function(group,op,...)
    if group=="cable" then
      local a,b,n=...
      if op=="length_closed" then
        assert(select("#",...)==2 and a==D.ref(h.target.k) and b==1)
        closed=closed+1
      elseif op=="length_fail" and a==7 then expired=expired+1
      elseif op=="length_fail" and a==9 then noReply=noReply+1
      elseif op=="length" and a==10 then unchanged=unchanged+1 end
    end
    return original(group,op,...)
  end
  function d:filter(_,_,_,kind) return case~="lostQ" or kind~="Q" end
  g:grab();d:step(10)
  assert(d.lines.B)
  if case=="held" or case=="guest" then
    local c=(case=="guest" and g or h).core
    c.berth:tick(c,c.berth.x.start+61)
    assert(expired==1 and closed==0)
  else
    g:back((case=="lostQ" or case=="restored") and 8 or g.target.n)
    d:step(30)
    local b=h.core.berth
    if case=="restored" then
      d:step(45)
      assert(d.lines.Q and d.lines.A and not b.x and closed==0 and expired==0)
    elseif case=="hard" then
      b:tick(h.core,b.x.start+61)
      assert(expired==1 and closed==0)
    else
      assert(b.x.ended and not b.x.moor and not d.lines.A)
      b.x.ended=math.ceil(b.x.ended) -- exact seconds keep the strict >5 boundary representable
      local endAt=b.x.ended
      b:tick(h.core,endAt+5)
      assert(b.x and closed==0)
      local before=#h.sent
      b:tick(h.core,endAt+5.01);b:tick(h.core,endAt+6)
      assert(closed==1 and expired==0 and not b.x and not b.base and #h.sent==before)
      assert(table.concat(h.logs):find("cable7 length request window closed",1,true))
      assert(not table.concat(h.logs):find("cable7 length unconfirmed",1,true))
      if case=="same" then assert(not d.lines.Q and unchanged==1 and noReply==0)
      else assert(d.lines.Q and unchanged==0 and noReply==1) end
    end
  end
  D.event=original
  d:check(case=="restored" and 1 or 0)
end
print("PASS neutral host window, unchanged guest, lost Q, hard expiry and confirmed restoration")

for _,n in ipairs({1,0,3}) do
  local d,g,h=lengthPair(n)
  for step=1,2 do
    local prior=d.lines.A
    d.lines={}
    g:grab()
    d:step(30)
    g:back(8)
    d:step(10);d:check(step-1)
    if prior then g:recv(prior) end
    d:step(20)
    assert(d.lines.B and d.lines.Q and d.lines.A and prior~=d.lines.A)
    for i=1,3 do g:recv(d.lines.A);h:recv(d.lines.Q) end
    d:step(8);d:check(step)
    assert(g.target.c.Cable.CableLength==g.target.n*20 and h.target.c.Cable.CableLength==g.target.n*20)
    assert(g.spare.c.Cable.CableLength==g.spare.n*20 and h.spare.c.Cable.CableLength==g.spare.n*20)
    assert(g.target.s.peer==g.target.o and g.target.o.peer==g.target.s)
  end
end
print("PASS original mooring 220/280 cm restored once on guest, distinct slots, repeated real returns and old acknowledgements")

for _,case in ipairs({"noB","noH","noC","noDrop","noQ","noA","lateA","lateQ","preA","badB","badA",
  "changedWorld","changedRole","changedToken","lostBridge","changedTransport","newSession","lateReturn","endPlay",
  "guestStock","hostStock","spareStock","noMate","guestGrab","hostGrab","otherGrab","driver","moving","wrongBoat",
  "changedOwner","changedClass","invalid","dying","wrongAsset","integrated","notMooring","changedPair","component",
  "particles","wrongCount","wrongScale","wrongSize","wrongSaved","unusable","sleep","snapping","wrongFlag","spareGone",
  "spareReplaced","spareLength","newCable","sameIdNewEnds","signature","noForce","tension","drift","overspool",
  "noLoss","tooShort","tooLong","overBudget","slack","unstable","reuse","nativeRefusal","changedHost","wrongMate"}) do
  local d,g,h=lengthPair(1)
  local r,s=g.target,g.spare
  local c=r.c
  function d:filter(a,b,msg,k)
    if case=="noB" and k=="B" or case=="noQ" and k=="Q" or case=="noA" and k=="A"
        or case=="noH" and msg:sub(1,2)=="H\t" and msg~="H\t-"
        or case=="noC" and msg:sub(1,2)=="C\t" and msg:find(r.p,1,true) and msg:find(r.k,1,true)
        or case=="noDrop" and msg=="H\t-" then return false end
    if case=="lateA" and k=="A" then g.now=g.now+2 end
    if case=="lateQ" and k=="Q" then h.now=h.now+6 end
    if (case=="badB" and k=="B") or (case=="badA" and k=="A") then
      for i=1,14 do
        local fs={}
        for v in (msg.."\t"):gmatch("([^\t]*)\t") do fs[#fs+1]=v end
        fs[i]="invalid"
        b:recv(table.concat(fs,"\t"))
      end
      b:recv(msg.."\t");b:recv(msg.."\r");b:recv(msg..string.rep("x",2000))
      return false
    end
    if case=="preA" then
      if k=="B" then g:recv((msg:gsub("^b7\tB","b7\tA"))) end
      if k=="A" then return false end
    end
    return true
  end
  if case=="noMate" then g.avatar.invalid=true
  elseif case=="hostStock" then h.inv.n=1
  elseif case=="guestStock" then g.inv.n=1
  elseif case=="changedClass" then function c:GetClass()return g.boat end
  elseif case=="noForce" then g.parameters={"wrong"} end
  g:grab();d:step(5)
  if case=="lateReturn" then g.now=g.now+70;h.now=h.now+70 end
  g:back(case=="noLoss" and 14 or case=="tooLong" and 15 or case=="tooShort" and 7 or 8)
  if case=="overBudget" then c.MinSegments=6;sizes(r,7)
  elseif case=="changedHost" then sizes(h.target,13)
  elseif case=="unstable" then d:step(11);sizes(r,9)
  elseif case=="guestGrab" then g.pawn.grab=g.obj()
  elseif case=="hostGrab" then h.pawn.grab=h.obj()
  elseif case=="otherGrab" then g.avatar.grab=g.obj()
  elseif case=="spareStock" then g.inv.n=1 end
  if case=="reuse" then g.core:sockRemove(r.p);g.core:sockAdd(r.p,r.o) end
  if case=="hostStock" or case=="guestStock" then h.inv.n,g.inv.n=0,0 end
  for i=1,20 do d:step();if d.lines.A then break end end
  local approved=d.lines.A
  if case=="changedWorld" then g.worldId=string.rep("9",32)
  elseif case=="changedRole" then g.core.tag="H"
  elseif case=="changedToken" then g.core.sentSnapshot="99-888"
  elseif case=="changedTransport" then g.core.transportId="another"
  elseif case=="lostBridge" then g.core:setConnected(false)
  elseif case=="newSession" then h:join();g:join();d:step(5);if approved then g:recv(approved)end
  elseif case=="endPlay" then g.guard.retire(c.id)
  elseif case=="driver" then g.boat.Driver=g.pawn
  elseif case=="moving" then g.boat.speed=81
  elseif case=="wrongBoat" then g.boat.world=g.obj()
  elseif case=="changedOwner" then r.s.owner.owner=nil
  elseif case=="invalid" then c.SphereA.invalid=true
  elseif case=="dying" then c.dying=true
  elseif case=="wrongAsset" then g.item.path="Item /Game/Data/Assets/Cable/DA_Cable_Data.DA_Cable_Data"
  elseif case=="integrated" then c.bIntegratedCable=false
  elseif case=="notMooring" then c.bMooringCable=false
  elseif case=="changedPair" then r.s.peer=s.o
  elseif case=="component" then r.o.world=g.obj()
  elseif case=="particles" then c.Cable.Particles={}
  elseif case=="wrongCount" then c.Cable.NumSegments=9
  elseif case=="wrongScale" then c.SegmentLengthScale=0.5
  elseif case=="wrongSize" then c.CableSegmentLength=30
  elseif case=="wrongSaved" then c.SavedSegmentLength=40
  elseif case=="unusable" then c.bAllowAddSegments=false
  elseif case=="sleep" then c.Cable.bDisableSimulation=true
  elseif case=="snapping" then c.bCanSnapFromStretching=false
  elseif case=="wrongFlag" then c.bDisconnectedA=true
  elseif case=="spareGone" then s.o.peer=nil
  elseif case=="spareReplaced" then g.core:sockAdd(s.p,s.o)
  elseif case=="spareLength" then sizes(s,10)
  elseif case=="newCable" then c.id=c.id+1000
  elseif case=="sameIdNewEnds" then c.SphereA.id=c.SphereA.id+1000
  elseif case=="signature" then g.parameters={"Num","Side"}
  elseif case=="tension" then r.o.x=r.s.x+325;c.SphereB.x=r.o.x
  elseif case=="drift" then s.o.x=s.s.x+320;s.c.SphereB.x=s.o.x
  elseif case=="overspool" then c.MaxLength=250
  elseif case=="slack" then r.o.x=r.s.x+274;c.SphereB.x=r.o.x
  elseif case=="wrongMate" then g.avatar.id=g.avatar.id+1000
  elseif case=="nativeRefusal" then g.refuse=true end
  d:step(55)
  if approved then g:recv(approved);d:step(5) end
  if case=="spareStock" then g.inv.n=0 end
  assert(g.writes==(case=="nativeRefusal" and 1 or 0),case.." "..table.concat(g.logs))
  d:check(case=="nativeRefusal" and 1 or 0)
end
print("PASS no extra inventory, wrong pair, resource, motion, tension, stock, hands, replay, stale session or malformed authorisation")

for _,case in ipairs({"hostCapture","hostReturn","hostReply","hostLate","hostUnknown","guestHold","guestSample1","guestSample2",
    "guestApply","guestLate","guestUnknown","guestInstance","guestMenu","hostMenu","staleSaves","hostWorld","guestWorld","changedState",
    "stateDying","noState","stateInvalid","owner","method","fieldType","missingFn","signature"}) do
  local d,g,h=lengthPair(0)
  if case=="hostCapture" then h.saves.pending=true
  elseif case=="guestHold" then g.saves.pending=true end
  g:grab();d:step(6)
  if case=="hostCapture" then h.saves.pending=false
  elseif case=="guestHold" then g.saves.pending=false
  elseif case=="hostReturn" then h.saves.pending=true end
  g:back(8);d:step(4)
  if case=="hostReturn" then h.saves.pending=false
  elseif case=="hostReply" then h.saves.pending=true
  elseif case=="hostLate" then h.saves.startOn=h.saves.reads+2
  elseif case=="hostUnknown" then h.saves.pending=nil
  elseif case=="guestSample1" then g.saves.pending=true
  elseif case=="hostMenu" then h.gi.active="Loading"
  elseif case=="hostWorld" then h.gs.world=h.obj() end
  d:step(7)
  if case=="guestSample1" then g.saves.pending=false
  elseif case=="guestSample2" then g.saves.pending=true end
  for i=1,10 do d:step();if d.lines.A then break end end
  if case=="guestApply" then g.saves.pending=true
  elseif case=="guestLate" then g.saves.startOn=g.saves.reads+3
  elseif case=="guestUnknown" then g.saves.pending=nil
  elseif case=="guestInstance" then g.gi.invalid=true
  elseif case=="guestMenu" then g.gi.active="Menu"
  elseif case=="staleSaves" then g.saves.invalid=true
  elseif case=="guestWorld" then g.gs.world=g.obj()
  elseif case=="changedState" then g.gs.id=g.gs.id+500
  elseif case=="stateDying" then g.gs.dying=true
  elseif case=="noState" then g.world.GameState=nil
  elseif case=="stateInvalid" then g.gs.invalid=true
  elseif case=="owner" then g.fn.owner=g.obj()
  elseif case=="method" then g.fn.name="Reset"
  elseif case=="fieldType" then g.argTypes.Side="FloatProperty"
  elseif case=="missingFn" then g.fn.invalid=true
  elseif case=="signature" then g.parameters={"Side","Num","Extra"} end
  d:step(12)
  g.saves.pending,h.saves.pending=false,false
  if d.lines.A then g:recv(d.lines.A) end
  d:step(14)
  assert(g.writes==0 and h.writes==0,case.." "..table.concat(g.logs)..table.concat(h.logs))
  if case:find("^host") then assert(not d.lines.A,case) end
  d:check(0)
end
print("PASS no confirmation or write while saving, state changed, unknown status, wrong method, owner or parameter types")

-- Exercise both Lua adapters and the actual Q/q parser. We control only
-- delivery and the UE objects. No transport or game is started here.
do
local male,female
local function pair(role,index,anchored)
  local function side(who)
    local t=mooringRig(who,index or 1)
    t.boat.AnchorsDropped=anchored
    t.s,t.o,t.c=t.target.s,t.target.o,t.target.c
    t.A,t.B,t.cc=t.c.SphereA,t.c.SphereB,t.c.Cable
    t.next=t.obj(t.x+275,t.obj(t.x+275))
    t.next.owner.GetClass=t.o.owner.GetClass
    t.keys[t.next.id]=other
    t.core:sockAdd(other,t.next)
    return t
  end
  local a,b=side(role),side(role=="H" and "C" or "H")
  male,female=a.target.k,a.target.p
  local p={a=a,b=b,seen={},world=string.rep("6",32)}
  function p:connect(online)
    for _,t in ipairs({a,b}) do
      local c=t.core
      c:setConnected(false)
      -- A real transport reset discards the replica and creates another.
      t.avatar=t.obj(t.x+170)
      c.sentSnapshot,c.wantSnapshot,c.syncRetry=nil,nil,nil
      c.transportId=t.sid or "game"
      t.api.cargoWorld=function() if c.connected then return t.w or self.world end end
      t.sent={}
      if online~=false then state(Net.syncStart,"request")(c,t.now) end
    end
  end
  function p:line(t,u,msg)
    if not Net.syncLine(u.core,msg,function() if u.core.tag=="H" then u.core:snapshot() end end) then
      u:recv(msg)
    end
  end
  function p:flush(t,u)
    local lines=t.sent
    t.sent={}
    for _,msg in ipairs(lines) do
      local k=msg:match("^y7\t(.)\t") or msg:sub(1,1)
      self.seen[k]=(self.seen[k] or 0)+1
      if not self.filter or self:filter(t,u,msg,k) then self:line(t,u,msg) end
    end
  end
  function p:step(n,dt)
    for i=1,n or 1 do
      a:tick(dt or .1); b:tick(dt or .1)
      self:flush(a,b);self:flush(b,a)
    end
  end
  function p:reel()
    a.s.peer,a.o.peer,a.s.cable,a.o.cable,a.A.parent,a.B.parent=nil,nil,nil,nil,nil,nil
    a:tick(.1)
    assert(#a.sent==4,table.concat(a.sent," | "))
  end
  function p:check(removed)
    assert(a.writes==0 and b.writes==(removed and 1 or 0) and b:count("break")==b.writes,
      a.core.tag.." writes="..a.writes..","..b.writes.." expected="..tostring(removed).."\n"..table.concat(a.logs).."\n"..table.concat(b.logs))
    if removed then assert(not b.s.peer and not b.o.peer)
    else assert(b.s.peer==b.o and b.o.peer==b.s) end
    assert(a.inv.n==0 and b.inv.n==0)
    assert(a.spare.s.peer==a.spare.o and b.spare.s.peer==b.spare.o)
    a:clean();b:clean()
  end
  p:connect()
  p:step(22)
  assert(a.core.mooringRecovery.byKey[male].confirmed and b.core.mooringRecovery.byKey[male].confirmed)
  return p,a,b
end

for _,role in ipairs({"H","C"}) do
  for n=0,4 do
    local p,a,b=pair(role,n%2)
    p:reel()
    for i=1,n do p:line(a,b,a.sent[i]) end
    b:tick(.05)
    p:check(false)
    p:connect()
    p:step(60)
    assert(p.seen.V==1 and p.seen.F==1)
    p:check(true)
  end
end
print("PASS reconnect after 0/1/2/3/4 delivered C/R records, either player, exactly one final break")

for _,role in ipairs({"H","C"}) do
  for mask=0,15 do
    local p,a,b=pair(role,mask%2)
    p:reel()
    for i=1,4 do if mask & (1 << (i-1)) ~= 0 then p:line(a,b,a.sent[i]) end end
    a.sent={}
    p:step(12)
    p:check(mask==15)
    p:step(88);p:check(true)
    assert((p.seen.F or 0)==(mask==15 and 0 or 1),mask)
  end
end
print("PASS all subsets of C/R delivery from both roles with the same physical anchors")

for _,case in ipairs({"partial","quiet","actor","sameAddress","replaceMale","replaceFemale","ownerA","ownerB","sublevel",
    "otherWorld","otherSession","role","actorRetired","streaming","physical","localHand","remoteHand",
    "reinstallSender","reinstallRecipient","retireBeforePoll","retireLater","noAck","changedToken","responseTimeout",
    "noRequest","noVerify","noFinal","expired","cableReturned","oldOrder","missingLibrary","partialTimeout","hotJoin"}) do
  local p,a,b=pair("C")
  local should=false
  if case=="noAck" then b.core.mooringRecovery.byKey[male].confirmed=false end
  if case=="streaming" then a.guard.retire(a.c.id,2)
  elseif case=="retireBeforePoll" then a.guard.retire(a.c.id,0);should=true end
  if case=="partial" or case=="partialTimeout" then
    a.s.peer,a.o.peer,a.o.cable,a.B.parent=nil,nil,nil,nil
    a:tick(.1);a.sent={}
    if case=="partialTimeout" then
      a:tick(2.4)
      a.s.cable,a.A.parent=nil,nil
      a:tick(.1);a.sent={}
    end
  elseif case=="quiet" then
    a.core.socks[male].quiet=a.now+1
    a.s.peer,a.o.peer,a.s.cable,a.o.cable,a.A.parent,a.B.parent=nil,nil,nil,nil,nil,nil
    a:tick(.1);a.sent={}
  else p:reel() end
  if case=="retireLater" then a.guard.retire(a.c.id,0);should=true
  elseif case=="otherWorld" then p.world=string.rep("b",32)
  elseif case=="otherSession" then b.sid="changed"
  elseif case=="role" then b.core.tag,a.core.tag="C","H"
  elseif case=="actor" then b.c.id=b.c.id+100
  elseif case=="sameAddress" then b.cc.id=b.cc.id+100
  elseif case=="actorRetired" then b.guard.retire(b.c.id,0)
  elseif case=="replaceMale" then b.core:sockAdd(male,b.s)
  elseif case=="replaceFemale" then a.core:sockRemove(female);a.core:sockAdd(female,a.o)
  elseif case=="ownerA" then a.s.owner=a.obj(a.x)
  elseif case=="ownerB" then b.o.owner=b.obj(b.x)
  elseif case=="sublevel" then b.o.world=b.obj()
  elseif case=="physical" then a.lib.GetCableFromSocket=function()return a.c end
  elseif case=="missingLibrary" then a.lib.invalid=true
  elseif case=="localHand" then b.pawn.grab=b.B
  elseif case=="remoteHand" then a.pawn.grab=a.B
  elseif case=="expired" then a.now=a.now+95
  elseif case=="hotJoin" then b.core.mooringRecovery=require("mooring_recovery").new();b.core.mooringRecovery:register(male,"Male")
  elseif case=="reinstallSender" then
    a.s.peer,a.o.peer,a.s.cable,a.o.cable,a.A.parent,a.B.parent=a.o,a.s,a.c,a.c,a.s,a.o
    a:tick(.1)
  elseif case=="reinstallRecipient" then
    b.s.peer,b.o.peer,b.s.cable,b.o.cable,b.A.parent,b.B.parent=nil,nil,nil,nil,nil,nil
    b:tick(.1)
    b.s.peer,b.o.peer,b.s.cable,b.o.cable,b.A.parent,b.B.parent=b.o,b.s,b.c,b.c,b.s,b.o
    b:tick(.1)
  end
  p:connect()
  if case=="oldOrder" then b.core.links[male]=female;should=true end
  function p:filter(t,u,msg,k)
    if case=="changedToken" and k=="D" then
      for i=1,11 do
        local fields={}
        for x in (msg.."\t"):gmatch("([^\t]*)\t") do fields[#fields+1]=x end
        fields[i]="invalid"
        p:line(t,u,table.concat(fields,"\t"))
      end
      p:line(t,u,msg.."\t");p:line(t,u,msg.."\r")
      return false
    elseif case=="responseTimeout" and k=="F" then
      b.now=b.now+2.5
    end
    if case=="noRequest" and k=="D" or case=="noVerify" and k=="V" or case=="noFinal" and k=="F" then return false end
    if case=="cableReturned" and k=="V" then
      a.s.cable,a.o.cable=a.c,a.c
    end
    return true
  end
  p:step(110)
  p:check(should)
end
print("PASS stale sessions, revisions, reinstalled ends, partial reads, late confirmation and occupied sockets")

for _,role in ipairs({"H","C"}) do
  for _,case in ipairs({"newH","newC","newCable","sameIdNewParts","removedSlot","lateActorEnd","grip",
      "disconnect","newSave","replay","retry","senderReattach","senderAbort","otherChallenge","earlyF","invalidAnchor","outOfOrder"}) do
    local p,a,b=pair(role)
    p:reel();p:connect()
    local first
    function p:filter(t,u,msg,k)
      if k=="V" and case=="earlyF" then
        p:line(a,b,msg:gsub("\tV\t","\tF\t"))
        return false
      end
      if k=="F" and not first then
        first=msg
        if case=="retry" or case=="otherChallenge" then return false end
        if case=="outOfOrder" then
          p:line(t,u,msg);p:line(t,u,msg)
        end
      elseif k=="F" and case=="otherChallenge" then
        p:line(t,u,first)
        return false
      end
      return true
    end
    for i=1,40 do
      p:step()
      if first then break end
    end
    assert(first or case=="earlyF",case)
    if case=="newH" then p:line(a,b,"H\t"..male.."\t"..a.path)
    elseif case=="newC" then p:line(a,b,"C\t"..female.."\t"..male)
    elseif case=="newCable" then b.c.id=b.c.id+100
    elseif case=="sameIdNewParts" then b.A.id=b.A.id+100
    elseif case=="removedSlot" then b.core:sockRemove(female);b.core:sockAdd(female,b.o)
    elseif case=="lateActorEnd" then b.guard.retire(b.c.id,0)
    elseif case=="grip" then b.pawn.grab=b.A
    elseif case=="disconnect" then p:connect(false)
    elseif case=="newSave" then p.world=string.rep("8",32);p:connect()
    elseif case=="replay" then
      function p:filter(t,u,msg,k) return k~="F" end
      p:connect();p:step(8)
      p:line(a,b,first)
    elseif case=="senderReattach" then
      a.s.peer,a.o.peer,a.s.cable,a.o.cable,a.A.parent,a.B.parent=a.o,a.s,a.c,a.c,a.s,a.o
    elseif case=="senderAbort" then
      a.s.cable,a.A.parent,a.pawn.grab,a.pawn.x=a.c,a.s,a.B,a.B.x
    elseif case=="invalidAnchor" then b.s.invalid=true
    end
    p:step(120)
    p:check(case=="retry" or case=="outOfOrder")
  end
end
print("PASS final removal reproved after quiet period, retry, replay, new operation and old response rejection")

for _,role in ipairs({"H","C"}) do
  for _,case in ipairs({"held","returned","handoff","newRevision","interrupted","triggerAfterReturn"}) do
    local p,a,b=pair(role)
    local before=a.core.mooringRecovery.byKey[male].own
    a.s.peer,a.o.peer,a.o.cable,a.B.parent=nil,nil,nil,nil
    a.pawn.grab,a.pawn.x=a.B,a.B.x
    p:step(80);p:check(false)
    if case=="interrupted" then p:connect(false) end
    if case=="returned" or case=="triggerAfterReturn" or case=="newRevision" then
      a.pawn.grab,a.s.peer,a.o.peer,a.o.cable,a.B.parent=nil,a.o,a.s,a.c,a.o
      if case=="triggerAfterReturn" then p:step(5) else p:step(50) end
      p:check(false)
      local fresh=a.core.mooringRecovery.byKey[male]
      assert(fresh and fresh.confirmed and fresh.own>before,case)
      if case~="returned" then p:reel() end
    elseif case=="handoff" then
      a.pawn.grab,a.s.peer,a.next.peer,a.next.cable,a.B.parent=nil,a.next,a.s,a.c,a.next
      a:tick(.1)
    else
      a.pawn.grab,a.s.cable,a.A.parent=nil,nil,nil
      a:tick(.1)
    end
    p:connect();p:step(80)
    p:check(case=="held" or case=="newRevision" or case=="triggerAfterReturn")
  end
end
print("PASS retained shore end, unchanged return, new confirmation after reinstall, interrupted action and transfer")

for _,case in ipairs({"offlineRecipient","offlineSender","offlineChanged","lateReplica","observerSaving","senderSaving",
    "unknownSave","changedState","driver","speed","otherCable","changedLength","avatarBusy","newReplica",
    "beforeNative","afterNative","intentionalRejoin","unchangedRejoin","delayedReplica","lostWorld"}) do
  local p,a,b=pair("C")
  local old=b.core.mooringRecovery.byKey[male].own
  p:reel()
  p:connect(false)
  local function watch()
    for _,t in ipairs({a,b}) do t.core.mooringRecovery:offline(t.core,p.world) end
  end
  watch()
  if case=="offlineRecipient" then
    b.s.peer,b.o.peer,b.o.cable,b.B.parent=nil,nil,nil,nil
    watch()
    b.s.peer,b.o.peer,b.o.cable,b.B.parent=b.o,b.s,b.c,b.o
    watch()
  elseif case=="offlineSender" then
    a.s.peer,a.o.peer,a.s.cable,a.o.cable,a.A.parent,a.B.parent=a.o,a.s,a.c,a.c,a.s,a.o
    watch()
    a.s.peer,a.o.peer,a.s.cable,a.o.cable,a.A.parent,a.B.parent=nil,nil,nil,nil,nil,nil
    watch()
  elseif case=="offlineChanged" then
    b.core.mooringRecovery:offline(b.core,string.rep("3",32))
  elseif case=="lostWorld" then
    a.core.mooringRecovery:offline(a.core,nil)
  end
  p:connect()
  if case=="observerSaving" then b.saves.pending=true
  elseif case=="senderSaving" then a.saves.pending=true
  elseif case=="unknownSave" then b.saves.pending=nil
  elseif case=="changedState" then b.gs.id=b.gs.id+1000
  elseif case=="driver" then b.boat.Driver=b.pawn
  elseif case=="speed" then b.boat.speed=90
  elseif case=="otherCable" then b.c.bMooringCable=false
  elseif case=="changedLength" then sizes(b.target,10)
  elseif case=="avatarBusy" then b.avatar.grab=b.A
  elseif case=="delayedReplica" then
    b.avatar.invalid=true
    p:step(12)
    b.avatar=b.obj(b.x)
  end
  if case=="intentionalRejoin" then p:step(1);p:connect() end
  if case=="lateReplica" or case=="newReplica" or case=="beforeNative" or case=="afterNative" then
    for i=1,24 do p:step();if p.seen.F then break end end
    assert(p.seen.F and not b.saves.pending and b.writes==0,case)
    if case=="lateReplica" then b.avatar=b.obj(b.x)
    elseif case=="newReplica" then b.avatar.invalid=true
    elseif case=="beforeNative" then b.saves.startOn=b.saves.reads+3
    else b.after=function(k)if k=="break" then b.saves.pending=true end end end
  end
  p:step(110)
  local expected=case=="afterNative" or case=="intentionalRejoin" or case=="unchangedRejoin" or case=="delayedReplica"
  assert(b.writes==(expected and 1 or 0),case.." "..table.concat(b.logs))
  if case=="offlineRecipient" then
    assert(not b.core.mooringRecovery.byKey[male] or b.core.mooringRecovery.byKey[male].own~=old)
  end
  p:check(expected)
end
print("PASS offline reinstall, replaced replicas, save and world guards through the final pre-native check")

for _,role in ipairs({"C","H"}) do
  for index=0,1 do
    local p,a,b=pair(role,index)
    p:reel()
    local old=a.sent
    p:step(14);p:check(true)
    -- Reinstall on exactly the same sockets, even reusing every actor ID.
    for _,t in ipairs({a,b}) do
      t.s.peer,t.o.peer,t.s.cable,t.o.cable,t.A.parent,t.B.parent=t.o,t.s,t.c,t.c,t.s,t.o
    end
    p:step(60)
    assert(a.core.mooringRecovery.byKey[male].confirmed and b.core.mooringRecovery.byKey[male].confirmed)
    for _,msg in ipairs(old) do p:line(a,b,msg) end
    p:step(25)
    assert(a.writes==0 and b.writes==1 and b.s.peer==b.o and b.o.peer==b.s)
    p:reel();p:step(12)
    assert(a.writes==0 and b.writes==2 and not b.s.peer and not b.o.peer)
    assert(a.inv.n==0 and b.inv.n==0 and b.spare.s.peer==b.spare.o)
  end
end
print("PASS full old C/R replay blocked after same-ID reinstall, fresh direct reel accepted")

for _,case in ipairs({"senderAckLost","observerAckLost","noAcks","untracked","missingSender","missingObserver",
    "badStamp","truncated","oldToken","newCable","saving","newRevision","activeHand","held"}) do
  local p,a,b=pair("C")
  local ra,rb=a.core.mooringRecovery,b.core.mooringRecovery
  if case=="senderAckLost" or case=="noAcks" then ra.byKey[male].confirmed=false end
  if case=="observerAckLost" or case=="noAcks" then rb.byKey[male].confirmed=false end
  if case=="missingSender" or case=="untracked" then ra:forget(male) end
  if case=="missingObserver" or case=="untracked" then rb:forget(male) end
  if case=="held" then
    a.s.peer,a.o.peer,a.o.cable,a.B.parent=nil,nil,nil,nil
    a.pawn.grab,a.pawn.x=a.B,a.B.x
    p:step(80);p:check(false)
    a.pawn.grab,a.s.cable,a.A.parent=nil,nil,nil
    a:tick(.1)
  else p:reel() end
  for _,msg in ipairs(a.sent) do
    if msg:sub(1,2)=="R\t" then
      if case=="badStamp" then
        local fields={}
        for x in (msg.."\t"):gmatch("([^\t]*)\t") do fields[#fields+1]=x end
        assert(#fields==8 and fields[3]=="y7")
        for i=3,8 do
          local old=fields[i]
          fields[i]="wrong"
          p:line(a,b,table.concat(fields,"\t"))
          fields[i]=old
        end
        msg=msg.."\t"
      elseif case=="truncated" then msg=msg:match("^R\t[^\t]+") end
    end
    if case=="oldToken" then rb.token="99999-7" end
    p:line(a,b,msg)
  end
  a.sent={}
  if case=="newCable" then b.cc.id=b.cc.id+100
  elseif case=="saving" then b.saves.pending=true
  elseif case=="newRevision" then b.core:sockAdd(male,b.s)
  elseif case=="activeHand" then b.pawn.grab=b.B end
  p:step(12)
  local ok=case=="senderAckLost" or case=="observerAckLost" or case=="noAcks" or case=="untracked" or case=="held"
  assert(not p.seen.F and b.writes==(ok and 1 or 0),case)
  p:check(ok)
end
print("PASS direct R revisions, malformed or one-sided proofs, grip and save checks, intact held release")

for _,role in ipairs({"H","C"}) do
  for _,otherPlayer in ipairs({false,true}) do
    for delay=1,3 do
      local p,a,b=pair(role,1)
      a:grab();p:step(20)
      a:back(14);p:step(delay)
      local u,v=otherPlayer and b or a,otherPlayer and a or b
      u.s.peer,u.o.peer,u.s.cable,u.o.cable,u.A.parent,u.B.parent=nil,nil,nil,nil,nil,nil
      p:step(10)
      assert(not p.seen.F and u.writes==0 and v.writes==1 and v:count("break")==1)
      assert(not v.s.peer and not v.o.peer and v.spare.s.peer==v.spare.o)
    end
  end
end
print("PASS either player can reel immediately after an unchanged return during pair renewal")

for _,case in ipairs({"short","hostReel","guestReel","refused","changedPart","retired","challenge","changedSession"}) do
  local p,a,b=pair("C")
  a:grab();p:step(18)
  a:back(8);p:step(8)
  local ra,rb=a.core.mooringRecovery,b.core.mooringRecovery
  local old=ra.byKey[male]
  local body,parts=old.proof.body,old.proof.parts
  assert(old.confirmed and old.own==rb.byKey[male].peer)
  a.refuse=case=="refused"
  a.after=function(kind)
    if kind~="plus" then return end
    if case=="changedPart" then a.cc.id=a.cc.id+1000
    elseif case=="retired" then a.guard.retire(a.c.id,0)
    elseif case=="challenge" then old.pending={expires=a.now+2}
    elseif case=="changedSession" then a.core.transportId="different" end
  end
  for i=1,20 do p:step();if a.writes>0 then break end end
  assert(a:count("plus")==1 and b.writes==0,case)
  local fresh=ra.byKey[male]
  if case=="short" or case=="hostReel" or case=="guestReel" then
    assert(fresh==old and fresh.proof.body==body and fresh.proof.parts~=parts)
    if case~="short" then
      local u,v=case=="hostReel" and b or a,case=="hostReel" and a or b
      u.s.peer,u.o.peer,u.s.cable,u.o.cable,u.A.parent,u.B.parent=nil,nil,nil,nil,nil,nil
      p:step(10)
      assert(v:count("break")==1 and u:count("break")==0 and not p.seen.F)
    end
  else assert(fresh~=old,case) end
  assert(a.inv.n==0 and b.inv.n==0 and a.spare.s.peer==a.spare.o and b.spare.s.peer==b.spare.o)
end
print("PASS length readback retains only unchanged actors and permits immediate direct removal")

-- The native solver can remove one segment of slack from the remaining
-- line after a board-side reel. The mod only renews its receipt for that
-- same cable. It must never add a segment, even when the archive is longer.
do
local function remove(line)
  line.s.peer,line.o.peer,line.s.cable,line.o.cable=nil,nil,nil,nil
  line.c.SphereA.parent,line.c.SphereB.parent=nil,nil
end
local function current(t)
  return t.core.mooringRecovery.byKey[t.target.k]
end
local function shorten(t,loss)
  sizes(t.target,t.target.n-(loss or 1))
  t.o.x=t.s.x+t.cc.CableLength-7
  t.B.x=t.o.x
end
local function releaseSpare(p,a,b)
  local function release(self)
    assert(self==b.spare.s or self==b.spare.o)
    b:event("spare",self)
    remove(b.spare)
  end
  b.spare.s.BreakConnection,b.spare.o.BreakConnection=release,release
  remove(a.spare)
  p:step(20)
  assert(b:count("spare")==1 and b.writes==1 and a.writes==0)
  assert(current(a).watch and current(b).watch)
end

for _,role in ipairs({"C","H"}) do
  for _,case in ipairs({"direct","missed","otherPlayer","again","old","localSlot","remoteSlot","offlineSlot",
      "oldHello","lateSave","damaged","lostA","partial","onlyOne","mismatch",
      "manual","save","support","newActor","component","size","hands","reset","expired","afterLoad","unstable"}) do
    local p,a,b=pair(role,case=="otherPlayer" and 0 or 1,true)
    local left,right=current(a),current(b)
    local ia,ib=a.core.mooringRecovery,b.core.mooringRecovery
    assert(left.confirmed and right.confirmed and left.proof.n and right.proof.n)
    if case~="afterLoad" then releaseSpare(p,a,b) end
    if case=="expired" then p:step(186,1) end
    if case=="reset" then p:connect();p:step(20) end
    if case=="save" then b.saves.pending=true end
    if case=="support" then b.boat.AnchorsDropped=false end
    if case=="newActor" then b.c.id=b.c.id+1000 end
    if case=="component" then b.cc.id=b.cc.id+1000 end
    if case=="hands" then b.avatar.grab=b.B end
    if case=="size" then b.c.SavedSegmentLength=19 end
    if case=="damaged" or case=="lostA" then
      function p:filter(t,u,line,k)
        if k=="L" or k=="A" then
          if case=="damaged" then
            p:line(t,u,(line:gsub("\ts:", "\ts:0:")))
            return false
          end
          if k=="A" then return false end
        end
        return true
      end
    end
    shorten(a,case=="manual" and 2 or 1)
    p:step()
    if case~="onlyOne" then shorten(b,(case=="mismatch" or case=="manual") and 2 or 1) end
    if case=="unstable" then
      for i=1,9 do
        p:step()
        if current(b).watch and current(b).watch.short then break end
      end
      assert(current(b).watch.short)
      shorten(b,2)
    end
    if case~="partial" then p:step(65) end
    local register=case=="localSlot" or case=="remoteSlot" or case=="offlineSlot"
    local good=case=="direct" or case=="missed" or case=="otherPlayer" or case=="again" or case=="old"
      or case=="oldHello" or case=="lateSave" or register
    local valid=current(a).confirmed and current(b).confirmed and current(a).own>left.own and current(b).own>right.own
    assert(not not valid==good,case)
    if good then
      assert(current(a).shape==current(b).shape and current(a).shape and current(a).peer==current(b).own)
    end
    if register then
      left,right=current(a),current(b)
      if case=="offlineSlot" then p:connect(false) end
      local t=case=="remoteSlot" and b or a
      t.core:sockAdd(male,t.s)
      if case=="offlineSlot" then p:connect() end
      p:step(60)
      assert(current(a).own>left.own and current(b).own>right.own)
      assert(current(a).confirmed and current(b).confirmed and not current(a).shape and not current(b).shape)
    elseif case=="oldHello" or case=="lateSave" then
      local prior=current(b)
      if case=="lateSave" then b.saves.pending=true end
      local stamp=table.concat({"y7","L",p.world,role,ia.token,ib.token,
        current(a).own+(case=="lateSave" and 1 or 0),0,0,male,female},"\t")
      p:line(a,b,stamp);p:step(5)
      assert(current(b)==prior and current(b).shape and current(b).confirmed)
      b.saves.pending=false
    end
    if case=="old" or register then
      for _,k in ipairs({male,female}) do
        p:line(a,b,"C\t"..k.."\t-")
        p:line(a,b,"R\t"..k)
        p:line(a,b,table.concat({"R",k,"y7",role,ia.token,ib.token,left.own,right.own},"\t"))
      end
      p:step(25)
    elseif case=="again" then
      p:connect();p:step(20)
    end
    assert(a.writes==0 and b.writes==(case=="afterLoad" and 0 or 1),case)
    assert(a.s.peer==a.o and b.s.peer==b.o and a:count("plus")==0 and b:count("plus")==0)
    if case~="afterLoad" then
      local u,v=case=="otherPlayer" and b or a,case=="otherPlayer" and a or b
      remove(u.target)
      u:tick(.1)
      if case=="missed" then u.sent={} end
      p:step(110)
      assert(v:count("break")== (good and 1 or 0) and u:count("break")==0,case)
      assert((not v.s.peer)==good and (not v.o.peer)==good,case)
      assert(a.writes+b.writes==(good and 2 or 1),case)
      assert((p.seen.F or 0)==(case=="missed" and 1 or 0),case)
    end
    assert(a.inv.n==0 and b.inv.n==0)
    a:clean();b:clean()
  end
end

-- Only one game takes up slack. Hold the old authorization, including
-- in-flight direct and recovery paths. A later match needs two readings
-- of the same line and a new exchange, even across a transport restart.
for _,role in ipairs({"H","C"}) do
  for _,case in ipairs({"idle","stale","direct","pending","lostL","lostA","late","lateAfterReset","unequalReset",
      "offline","expired","unsupported","different","saving","wrongStamp","plain"}) do
    local p,a,b=pair(role,1,true)
    releaseSpare(p,a,b)
    local ra,rb=a.core.mooringRecovery,b.core.mooringRecovery
    local left,right=current(a),current(b)
    local proposal,requests=nil,0
    local block=case=="direct" or case=="pending" or case=="lostL" or case=="wrongStamp"
    local noAck=case=="lostA"
    function p:filter(t,u,line,k)
      if k=="L" and t==a and line:find("\ts:",1,true) then
        proposal,requests=proposal or line,requests+1
        if block then return false end
      elseif noAck and k=="A" and line:find("\ts:",1,true) then return false end
      return true
    end
    local function old(k)
      p:line(a,b,"C\t"..k.."\t-")
      local msg=table.concat({"R",k,"y7",role,ra.token,rb.token,left.own,right.own},"\t")
      p:line(a,b,case=="plain" and "R\t"..k or msg)
    end
    local function receipt(kind,n)
      p:line(a,b,table.concat({"y7",kind,p.world,role,ra.token,rb.token,left.own,right.own,n,male,female},"\t"))
    end
    shorten(a);p:step(16)
    assert(proposal)
    if case=="direct" then
      old(male);old(female)
      assert(b.core.moor and b.core.moor.receipt)
      p:line(a,b,proposal)
    elseif case=="pending" then
      receipt("D",0)
      local challenge=assert(right.pending).challenge
      p:line(a,b,proposal);receipt("F",challenge)
      assert(not right.pending)
    elseif case=="wrongStamp" then
      p:line(a,b,(proposal:gsub("\ts:","\ts:0:")))
      p:line(a,b,(proposal:gsub(":20\t",":30\t")))
      assert(not right.waiting and right.confirmed)
      p:line(a,b,proposal)
    elseif case=="lostL" then
      assert(not right.waiting and right.confirmed)
      block=false
      p:connect();p:step(24)
    end
    assert(right.waiting and not right.confirmed,case)
    if case=="idle" then
      p:step(350)
      assert(requests==6)
    elseif case=="late" then p:step(110);shorten(b)
    elseif case=="lostL" then shorten(b)
    elseif case=="lostA" then shorten(b);p:step(40);noAck=false;p:connect()
    elseif case=="lateAfterReset" then
      p:step(210);p:connect();p:step(24)
      assert(right.waiting and not right.confirmed)
      shorten(b)
    elseif case=="unequalReset" then
      p:connect();p:step(30);p:line(a,b,proposal)
      assert(right.waiting and not right.confirmed and current(a).shape and not current(a).confirmed)
      old(male);old(female)
    elseif case=="offline" then p:connect(false);shorten(b);p:connect()
    elseif case=="expired" then p:step(186,1);shorten(b)
    elseif case=="unsupported" then b.boat.AnchorsDropped=false;shorten(b)
    elseif case=="different" then b.cc.id=b.cc.id+200;shorten(b)
    elseif case=="saving" then b.saves.pending=true;shorten(b);p:step(20);b.saves.pending=false
    elseif case=="stale" or case=="plain" then old(male);old(female) end
    p:step(95)
    local good=case=="late" or case=="lateAfterReset" or case=="offline" or case=="lostL" or case=="lostA"
    local x,y=current(a),current(b)
    assert((x.confirmed==true)==good and (y.confirmed==true)==good,case)
    assert(a.writes==0 and b.writes==1 and a.s.peer==a.o and b.s.peer==b.o,case)
    if good then
      assert(x.own>left.own and y.own>right.own and x.shape==y.shape and x.peer==y.own)
      old(male);old(female);p:step(25)
      assert(b.writes==1 and b.o.peer==b.s)
      remove(a.target)
      if case=="lostL" or case=="lateAfterReset" then a:tick(.1);a.sent={} end
      p:step(120)
      assert(b:count("break")==1 and not b.s.peer and not b.o.peer,case)
    end
    assert(a.inv.n==0 and b.inv.n==0)
    a:clean();b:clean()
  end
end
print("PASS unilateral slack, bounded proposals, in-flight C/R and D/F, late or interrupted matching")

-- The avatar was rebuilt long *before* either board-side reel. Pin only
-- that replica on Q/q, keep both revisions and sample late native slack.
for _,role in ipairs({"C","H"}) do
  for _,case in ipairs({"once","twice","lateAvatar","saving","oneSide","replaced"}) do
    local p,a,b=pair(role,case=="once" and 0 or 1,true)
    local left,right=current(a),current(b)
    local ia,ib=left.own,right.own
    for i=1,case=="once" and 1 or 2 do
      p:connect(false);p:connect()
      local avatar=right.proof.avatar
      if case=="lateAvatar" then b.avatar.invalid=true end
      if case=="saving" then b.saves.pending=true end
      p:step(9)
      if case=="lateAvatar" or case=="saving" then assert(right.proof.avatar==avatar) end
      b.avatar.invalid,b.saves.pending=false,false
      p:step(54)
      assert(left==current(a) and right==current(b) and left.own==ia and right.own==ib)
      assert(left.confirmed and right.confirmed and left.peer==ib and right.peer==ia)
      assert(left.proof.avatar==a.avatar.id and right.proof.avatar==b.avatar.id,case)
      assert(not left.rebind and not right.rebind and a.writes+b.writes==0)
    end
    releaseSpare(p,a,b)
    if case=="replaced" then b.avatar=b.obj(b.x) end
    p:step(137);shorten(a)
    p:step(4)
    if case~="oneSide" then shorten(b) end
    p:step(65)
    local good=case~="oneSide" and case~="replaced"
    local x,y=current(a),current(b)
    if good then
      assert(x.confirmed and y.confirmed and x.own>ia and y.own>ib and x.shape and x.shape==y.shape,case)
    else assert(not x.confirmed and y.waiting and not y.confirmed,case) end
    assert(a.writes==0 and b.writes==1 and a.s.peer==a.o and b.s.peer==b.o)
    remove(a.target)
    if case=="twice" then a:tick(.1);a.sent={} end
    p:step(115)
    assert(b:count("break")== (good and 1 or 0) and a.writes+b.writes==(good and 2 or 1),case)
    assert(a.inv.n==0 and b.inv.n==0)
    a:clean();b:clean()
  end
end
for _,case in ipairs({"age","support","actor","component","owner","shape","state","pending"}) do
  local p,a,b=pair("C",1,true)
  local r=current(b)
  local original=r.proof.avatar
  p:connect()
  if case=="age" then b.saves.pending=true
  elseif case=="support" then b.boat.AnchorsDropped=false
  elseif case=="actor" then b.c.id=b.c.id+500
  elseif case=="component" then b.cc.id=b.cc.id+500
  elseif case=="owner" then b.o.owner.id=b.o.owner.id+500
  elseif case=="shape" then shorten(b)
  elseif case=="state" then b.gs.id=b.gs.id+500
  elseif case=="pending" then r.pending={expires=b.now+1} end
  p:step(66)
  b.saves.pending=false
  p:step(17)
  assert(current(b)==r and r.proof.avatar==original and original~=b.avatar.id and not r.rebind,case)
  assert(a.writes+b.writes==0 and a.inv.n==0 and b.inv.n==0)
  a:clean();b:clean()
end
print("PASS earlier reconnects pin only an intact mooring and preserve late two-sided renewal")

-- Finite checks after the first 18 s. The two Lua adapters share no
-- actor references or measurements. Each must observe its own change.
for _,role in ipairs({"C","H"}) do
  for _,case in ipairs({"quiet","last","staggered","single","mismatch","moved","saving","changed","gap","unstable"}) do
    local p,a,b=pair(role,case=="staggered" and 0 or 1,true)
    local left,right=current(a),current(b)
    releaseSpare(p,a,b)
    p:step(172)
    local count={[a]=0,[b]=0}
    for _,t in ipairs({a,b}) do
      local read=t.api.mooringProof
      t.api.mooringProof=function(s,...)
        if s==t.s then count[t]=count[t]+1 end
        return read(s,...)
      end
    end
    if case=="gap" then p:step(1,9) end
    if case=="staggered" then shorten(a) end
    p:step(141,1)
    if case=="quiet" then
      assert(count[a]==7 and count[b]==7 and left.watch and right.watch)
      p:step(65,1)
      assert(count[a]==8 and count[b]==8 and not left.watch and not right.watch)
    end
    if case~="staggered" then shorten(a) end
    if case~="single" then shorten(b,case=="mismatch" and 2 or 1) end
    if case=="saving" then b.saves.pending=true
    elseif case=="moved" then b.boat.speed=80
    elseif case=="changed" then b.cc.id=b.cc.id+500 end
    p:step(19,1)
    if case=="unstable" then
      for _=1,18 do
        p:step()
        if right.watch and right.watch.short then break end
      end
      assert(right.watch and right.watch.short)
      shorten(b,2)
    end
    p:step(67)
    local valid=case=="last" or case=="staggered"
    local x,y=current(a),current(b)
    assert((not not (x.confirmed and y.confirmed and x.shape and x.shape==y.shape))==valid,case)
    assert(a.writes==0 and b.writes==1 and a.inv.n==0 and b.inv.n==0 and a.s.peer==a.o and b.s.peer==b.o)
    if valid then
      assert(x.own>left.own and y.own>right.own and x.peer==y.own and y.peer==x.own)
      remove(a.target)
      if case=="staggered" then a:tick(.1);a.sent={} end
      p:step(100)
      assert(b:count("break")==1 and b.writes==2 and a.writes==0)
    end
    a:clean();b:clean()
  end
end
-- A matching L can wake the other side early. Its second read must
-- still be timely, even if the original scheduled check is far away.
for _,role in ipairs({"C","H"}) do
  local p,a,b=pair(role,1,true)
  local right=current(b)
  releaseSpare(p,a,b)
  p:step(172)
  local scheduled=right.watch.due
  shorten(a);shorten(b)
  for _=1,48 do
    a:tick(.1);p:flush(a,b)
    if right.waiting then break end
  end
  assert(right.waiting and right.watch.due<scheduled)
  b:tick(.8)
  assert(right.watch.short and right.watch.due<scheduled)
  b:tick(3.1)
  assert(not right.watch and right.waiting)
  p:step(77)
  assert(not current(a).confirmed and not current(b).confirmed and b.writes==1 and a.writes==0)
end
print("PASS eight idle checks, expiry, staggered match and final removal after late slack")

-- An old "-" from the first reel must never run through the ordinary
-- cable retry queue after registration. Another attached support also
-- cancels the late watch, even before it has its own receipt.
for _,role in ipairs({"C","H"}) do
  for _,case in ipairs({"local","replace","register","beforeProof","onlyPeer"}) do
    local p,a,b=pair(role,case=="local" and 0 or 1,true)
    releaseSpare(p,a,b)
    p:step(172)
    for _,t in ipairs({a,b}) do
      if case~="onlyPeer" or t==b then
        local line=t.spare
        if case=="replace" then
          t.core:sockRemove(line.k);t.core:sockRemove(line.p)
          line.c.id=line.c.id+200
        end
        line.s.peer,line.o.peer,line.s.cable,line.o.cable=line.o,line.s,line.c,line.c
        line.c.SphereA.parent,line.c.SphereB.parent=line.s,line.o
        if case=="register" or case=="replace" then
          t.core:sockAdd(line.k,line.s);t.core:sockAdd(line.p,line.o)
        end
        if case=="beforeProof" then line.c.bIsConnected=false end
      end
    end
    shorten(a);shorten(b)
    p:step(76)
    assert(not current(b).watch and not current(b).shape,case)
    assert(a.writes==0 and b.writes==1 and a.s.peer==a.o and b.s.peer==b.o,case)
    assert(b.spare.s.peer==b.spare.o and (case=="onlyPeer")==(a.spare.s.peer==nil),case)
    assert(not next(a.core.linkTry) and not next(b.core.linkTry))
    assert(a.inv.n==0 and b.inv.n==0)
    a:clean();b:clean()
  end
end
print("PASS reinstalling the first mooring cancels later checks and never replays an old removal")
end
print("PASS natural one-segment change, reciprocal renewal and stale, single-sided or lost observations")
end

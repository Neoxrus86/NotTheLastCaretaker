-- The actual wire, frame conversion, chest handles, build checks, velocity
-- adapter and attachment are used. Only world objects and physics are mocks.
local dir=...
local f=assert(io.open(dir.."/world_sync.lua","rb"))
local src=f:read("a"):gsub("\r","")
f:close()
local function block(a,b)
  local i=assert(src:find(a,1,true),a)
  return src:sub(i,assert(src:find(b,i+1,true),b)-1)
end
local adapter=block("local function boatBody(a)","local function boatScore")..
  block("local function boatPose(key)","W.newBoat =")..
  block("local nearList, nearNext, knockNext, knockLog","function W.extras(now)")..
  "W.knocks=knocks;return W"
local Boxes,Core,Chest=require("deck_boxes"),require("sync_core"),require("chests")
local Build,Boats,Rot=require("build_view"),require("boats"),require("rot")
local BOX,BARGE="BP_Inventory_PlayerBox_Small_C","BP_Boat_Barge_C"
local KEY,OTHER="newC-71:"..BOX,"newH-72:"..BOX
local HOST,GUEST="100-11-1","200-22-2.3"
local count,failed=0,0
local function case(name,fn)
  count=count+1
  local ok,err=pcall(fn)
  if not ok then failed=failed+1;print("FAIL deck box "..name.." "..tostring(err)) end
end
local id=10
local function obj(name)
  id=id+1
  local o={id=id,name=name}
  function o:GetAddress()return self.id end
  function o:IsValid()return not self.invalid end
  function o:IsActorBeingDestroyed()return self.dying==true end
  function o:GetFName()return {ToString=function()return self.name end}end
  function o:GetClass()return self.class end
  function o:GetWorld()return self.world end
  function o:K2_GetRootComponent()return self.root end
  function o:K2_GetComponentsByClass()return {self.root} end
  function o:GetAttachParentActor()return self.parent end
  function o:GetAttachParent()return self.link end
  function o:GetOwner()return self.owner end
  function o:K2_GetActorLocation()return self.loc end
  function o:K2_GetActorRotation()return self.angle end
  function o:IsSimulatingPhysics()return self.sim end
  function o:GetPhysicsLinearVelocity()return self.velocity or {X=0,Y=0,Z=0} end
  function o:GetPhysicsAngularVelocityInDegrees()return self.spin or {X=0,Y=0,Z=0} end
  function o:GetVelocity()return self.root:GetPhysicsLinearVelocity() end
  function o:IsA(p)return p and p.name=="PrimitiveComponent" end
  return o
end
local primitive=obj("PrimitiveComponent")
StaticFindObject=function(path)if path=="/Script/Engine.PrimitiveComponent" then return primitive end end
FName=function(n)return n end
local function fixture(role)
  local s={role=role or "C",now=1,out={},mounts={},drives={},turns={},held={},reg={},bad=0}
  local world,pawn,sub=obj("World"),obj("Player"),obj("Subsystem")
  local api={
    send=function(l)s.out[#s.out+1]=l end,
    now=function()return s.now end,log=function(l)s.last=l end
  }
  local c,h=Core.new(api,s.role),Chest.new(api)
  s.c,s.h,s.pawn=c,h,pawn
  c.connected,c.remoteT=true,{}
  h.host,h.instance,h.session=s.role=="H",HOST,GUEST
  local function actor(name,component)
    local a,body=obj(name.."_1"),obj(component)
    a.class,a.root,a.world=obj(name),body,world
    body.owner,body.sim=a,true
    function body:SetPhysicsLinearVelocity(v,add,bone)
      s.drives[#s.drives+1]={body=self,v=v,add=add,bone=bone,t=s.now}
      if s.physics then
        local u=self:GetPhysicsLinearVelocity()
        self.velocity={X=u.X+v.X,Y=u.Y+v.Y,Z=u.Z+v.Z}
      end
    end
    function body:SetPhysicsAngularVelocityInDegrees(v,add,bone)
      s.turns[#s.turns+1]={body=self,v=v,add=add,bone=bone,t=s.now}
      if s.physics then
        local u=self:GetPhysicsAngularVelocityInDegrees()
        self.spin={X=u.X+v.X,Y=u.Y+v.Y,Z=u.Z+v.Z}
      end
    end
    return a
  end
  local boat=actor(BARGE,"VehicleMesh")
  s.boat=boat
  local deck={a=boat,x=2200,y=4300,z=90,p=0,w=s.role=="C" and 90 or 0,r=0}
  s.deck=deck
  boat.loc,boat.angle={X=deck.x,Y=deck.y,Z=deck.z},Rot.make(0,deck.w,0)
  pawn.loc={X=deck.x+700,Y=deck.y+700,Z=deck.z+120}
  s.net={connected=true,role=s.role}
  local boats={boats={[BARGE]={h=boat}}}
  local env=setmetatable({W={},Boats=Boats,Rot=Rot,boats=boats,core=c,pawn=pawn,Net=s.net,
    held=s.held,byAddr=s.reg,none=function()return "None" end,
    log=api.log,try=function(fn,...)return fn(...) end,onBoard=function(a)return a.parent end,
    ok=function(o)return o and o:IsValid() end,dying=function(a)return a:IsActorBeingDestroyed() end},
    {__index=_G})
  s.W=assert(load(adapter,"@world_sync/deck","t",env))()
  sub.world=world
  function sub:IsPersistentActor(a)return not a.temporary end
  function sub:AttachActor(a,mesh)
    s.mounts[#s.mounts+1]={a=a,mesh=mesh,t=s.now}
    if s.partial=="parent" then a.parent=boat;return false end
    if s.partial=="link" then a.root.link=mesh;return false end
    if s.partial=="threw" then a.parent=boat;a.root.link=mesh;error("result unavailable") end
    if s.decline then return false end
    a.parent,a.root.link,a.root.sim=boat,mesh,false
    return true
  end
  function sub:DetachActor()s.bad=s.bad+1 end
  c.build={attempted={},confirmed={},guest={}}
  c.build.b=Build.new({core=c,world=function()return world end,subsystem=function()return sub end,
    kind=function(o)return {box=o.class.name==BOX,boat=o.class.name==BARGE} end,
    path=function(t)return "/Game/Blueprints/Interactives/Containers/"..t.name:sub(1,-3).."."..t.name end,
    key=function(a)return a.key end,static=function(a)return a.static end,log=api.log,
    boat=function(k)if k==BARGE then return deck end end})
  s.d=Boxes.new(c,h,s.W.deckBoxSample,s.W.deckBoxFollow)
  s.W.deckBoxes6=s.d
  function s:put(a,x,y,z,yaw)
    local u,v,w,r=Boats.toWorld(deck,x,y or 32,z or 104,yaw or 0)
    a.loc,a.angle={X=u,Y=v,Z=w},Rot.make(0,r,0)
  end
  function s:add(k,x)
    local a=actor(BOX,"BoxMesh")
    a.key=k
    self:put(a,x)
    self.reg[a.id]={box=k,mover=k}
    c:moverAdd(k,a);h:add(k,{a=a,inv={}})
    local b=h.boxes[k]
    b.authority,b.base,b.viewer,b.watch=HOST,"-",GUEST,100
    c.modOwn[k],c.build.confirmed[k]=true,true
    return a,b
  end
  s.a,s.b=s:add(KEY,100)
  s.other=s:add(OTHER,102)
  function s:tick(t)
    self.now=t
    FindAllOf=function(n)if n=="VoyageBoatPawn" then return self.ambiguous and {boat,self.ambiguous} or {boat} end end
    self.d:tick(t)
    assert(self.bad==0,"unexpected detach")
    for _,m in ipairs(self.mounts) do assert(m.a==self.a and m.mesh==boat.root,"wrong actor or parent") end
    for _,v in ipairs(self.drives) do
      assert(v.body==self.a.root and v.add and v.v.Z==0,"wrong body or vertical velocity")
      assert(v.v.X^2+v.v.Y^2<=34.001^2,"unbounded impulse")
    end
    for _,v in ipairs(self.turns) do
      assert(v.body==self.a.root and v.add and v.v.X==0 and v.v.Y==0,"wrong body or tilt")
      assert(math.abs(v.v.Z)<=44.001,"unbounded angular impulse")
    end
  end
  function s:quiet()
    assert(#self.drives==0 and #self.turns==0 and #self.mounts==0 and self.bad==0,"unexpected movement or attachment")
  end
  function s:flush(peer,t)
    for _,l in ipairs(self.out) do peer.d:receive(l,t) end
    self.out={}
    peer:tick(t)
  end
  return s
end
local function line(i,mode,x,k)
  return table.concat({"d6",HOST,GUEST,k or KEY,i,mode or "L",x or 1120,320,1040,0},"\t")
end
local function push(s,i,t,mode,x)
  s.d:receive(line(i,mode,x),t)
  s:tick(t)
end
local function loose(s)
  for i=1,3 do push(s,i,1+.2*i,"L",990+i*10) end
end
local function settle(s,base,t)
  for i=1,6 do push(s,base+i,t+i*.2,"V",1020) end
end
case("actual host packets, heading and healthy handoff",function()
  local h,s=fixture("H"),fixture()
  for i=1,6 do
    h:put(h.a,110+i)
    h:tick(i*.2)
    h:flush(s,i*.2)
  end
  assert(#s.drives>=1,"no loose motion")
  local v=s.drives[1].v
  assert(math.abs(v.X)<.001 and v.Y>0,"barge axes not rotated")
  local n=#s.drives
  s:tick(1.23);assert(#s.drives==n,"same measurement applied twice")
  s:put(s.a,115)
  h.a.parent,h.a.root.link,h.a.root.sim=h.boat,h.boat.root,false
  local fixed=0
  for i=7,15 do
    h:tick(i*.2)
    for _,l in ipairs(h.out) do if l:find("\tV\t",1,true) then fixed=fixed+1 end end
    h:flush(s,i*.2)
  end
  assert(fixed>=3,"host stopped sending after native weld disabled simulation")
  assert(#s.mounts==1 and #s.drives==n and s.a.parent==s.boat,"no verified guest attachment")
end)
case("continuous settle and duplicate fixed packets",function()
  local s=fixture();loose(s);settle(s,3,1.6)
  assert(#s.mounts==1 and s.a.parent==s.boat and #s.drives==0)
  for i=1,9 do push(s,i,3+i*.2,"L",1200) end
  assert(#s.mounts==1 and #s.drives==0)
end)
case("timing, missing sequence and stale delivery",function()
  local s=fixture()
  for i=1,10 do push(s,i,1) end
  push(s,11,1.2);push(s,11,1.21);push(s,7,1.3);push(s,13,1.4)
  push(s,14,1.6);s:quiet()
  s.d:receive(line(15),1.8);s:tick(2.01);s:quiet()
  push(s,16,2.6);push(s,17,2.8);s:quiet()
  push(s,18,3);assert(#s.drives==1)
  s:tick(3.01);s:tick(11);assert(#s.drives==1)
end)
case("fixed-only packets cannot authorize a weld",function()
  local s=fixture();settle(s,0,1);s:quiet()
end)
case("reset and old connection",function()
  local s=fixture();loose(s)
  s.h:reset(false);s.d:reset();s.b.resume=nil
  settle(s,3,1.6)
  for i=1,8 do push(s,i,4+i*.2) end
  s:quiet()
end)
case("no attachment on a burst",function()
  local s=fixture();loose(s)
  for i=4,16 do push(s,i,1.65,"V",1020) end
  s:quiet()
end)
case("no movement from malformed or unrelated frames",function()
  local s=fixture()
  local rows={
    {1,"M"},{2,"101-22-1"},{3,"200-22-2.2"},{4,"-71:"..BOX},{4,"newC-71:"..BARGE},
    {5,"0"},{5,"2147483648"},{6,"W"},{7,"18000"},{7,"nan"},{8,"7000"},{9,"350"},{10,"4001"}}
  for _,row in ipairs(rows)do
    s.d:reset()
    for i=1,5 do
      local fields={}
      for v in line(i):gmatch("[^\t]+")do fields[#fields+1]=v end
      fields[row[1]]=row[2]
      s.d:receive(table.concat(fields,"\t"),i*.2)
      s:tick(i*.2)
    end
  end
  s:quiet()
end)
local exclude={
  held=function(s)s.c.held=KEY end,
  hand=function(s)s.held[s.a.id]={} end,
  tail=function(s)s.c.trail[KEY]=7 end,
  localLease=function(s)s.c.cargo.localUntil[KEY]=8 end,
  remoteLease=function(s)s.c.remoteT[KEY]=1.2 end,
  pending=function(s)s.b.pending={} end,
  blocked=function(s)s.b.blocked=true end,
  reconciling=function(s)s.b.resume=true end,
  pair=function(s)s.b.pair={} end,
  creating=function(s)s.b.creating={} end,
  tomb=function(s)s.c.modTomb[KEY]=true end,
  ending=function(s)s.c.modEndQ[KEY]=true end,
  registered=function(s)s.c.modNewQ[KEY]=true end,
  wrongBox=function(s)s.reg[s.a.id].box=OTHER end,
  wrongMover=function(s)s.c.movers[KEY]=s.other end,
  wrongOwner=function(s)s.a.root.owner=s.boat end,
  parent=function(s)s.a.parent=s.boat end,
  welded=function(s)s.a.root.link=s.boat.root end,
  noPhysics=function(s)s.a.root.sim=false end,
  outside=function(s)s:put(s.a,900) end,
  height=function(s)s:put(s.a,100,32,144) end,
  nearPawn=function(s)s.pawn.loc=s.a.loc end,
  fast=function(s)s.a.root.velocity={X=100,Y=0,Z=0} end,
  static=function(s)s.a.static=true end,
  stale=function(s)s.a.dying=true end,
  offline=function(s)s.c.connected=false;s.net.connected=false end,
}
for name,mutate in pairs(exclude)do
  case("lease or guard "..name,function()
    local s=fixture()
    push(s,1,1);push(s,2,1.2);s.d:receive(line(3),1.4)
    mutate(s);s:tick(1.4);s:quiet()
    s=fixture();loose(s)
    mutate(s);settle(s,3,1.6);s:quiet()
  end)
end
case("host cannot accept positions",function()
  local s=fixture("H")
  for i=1,6 do push(s,i,1+i*.2) end
  s:quiet()
end)
case("wrong handle must not inherit a pending velocity",function()
  local s=fixture()
  push(s,1,1);push(s,2,1.2);s.d:receive(line(3),1.4)
  local _,same=s:add(KEY,100)
  assert(s.b==same,"fixture must exercise in-place C:add")
  s:tick(1.4);s:quiet()
end)
case("wrong handle must not inherit previous looseness",function()
  local s=fixture()
  loose(s)
  local _,same=s:add(KEY,100)
  assert(s.b==same)
  settle(s,3,1.6);s:quiet()
end)
case("fresh verified L to V after one missing packet",function()
  local s=fixture()
  loose(s)
  push(s,5,2,"V",1020)
  push(s,6,2.2,"V",1020)
  s:quiet()
  settle(s,6,2.2)
  assert(#s.mounts==1,"one missing frame erased the entire loose history")
end)
case("temporary grip observed between frames ends the loose episode",function()
  local s=fixture();loose(s)
  s.c.held=KEY;s:tick(1.7)
  s.c.held=nil
  settle(s,3,1.6);s:quiet()
end)
case("authority changes before follow",function()
  local s=fixture()
  push(s,1,1);push(s,2,1.2);s.d:receive(line(3),1.4)
  s.b.authority="900-11-1";s:tick(1.4);s:quiet()
end)
case("new viewer generation before follow",function()
  local s=fixture()
  push(s,1,1);push(s,2,1.2);s.d:receive(line(3),1.4)
  s.h.session="200-22-2.4";s:tick(1.4);s:quiet()
end)
case("new handle in place with same h identity",function()
  local s=fixture()
  push(s,1,1);push(s,2,1.2);s.d:receive(line(3),1.4)
  local handle=s.b.h
  local a=s:add(KEY,100)
  handle.a=a;s.b.h=handle
  s:tick(1.4);s:quiet()
end)
case("no immediate retry after failure, next loose episode may settle",function()
  local s=fixture();s.decline=true
  loose(s);settle(s,3,1.6)
  assert(#s.mounts==1 and not s.a.parent,"unverified repeated attempts")
  s.decline=false
  for i=1,4 do push(s,9+i,2.8+i*.2,"L",990+i*10) end
  settle(s,13,3.6)
  assert(#s.mounts==2 and s.a.parent==s.boat,"blocked present world forever")
end)
for _,partial in ipairs({"parent","link","threw"}) do
  case("partial native attachment "..partial,function()
    local s=fixture();s.partial=partial
    loose(s)
    for i=4,24 do push(s,i,1+.2*i,"V",1020) end
    assert(#s.mounts==1 and #s.drives==0,"already linked actor was manipulated")
  end)
end
case("one bounded retry after an unambiguous failure",function()
  local s=fixture();s.decline=true
  loose(s)
  for i=4,28 do push(s,i,1+.2*i,"V",1020) end
  assert(#s.mounts==2 and s.mounts[2].t-s.mounts[1].t>=.699,"retry budget or delay")
  assert(not s.a.parent and #s.drives==0)
end)
case("no second attempt if a new hand intervenes during backoff",function()
  local s=fixture();s.decline=true
  loose(s);settle(s,3,1.6);assert(#s.mounts==1)
  s.c.held=KEY;s:tick(2.9);s.c.held=nil;s.decline=false
  settle(s,9,2.8)
  assert(#s.mounts==1 and not s.a.parent and #s.drives==0)
end)
case("fixed stream with no loose proof does not even drive",function()
  local s=fixture()
  for i=1,10 do push(s,i,1+.2*i,"V",1120) end
  s:quiet()
end)
case("expired proof cannot be resurrected by fresh fixed measurements",function()
  local s=fixture();loose(s)
  settle(s,3,8);s:quiet()
end)
case("wrapped yaw represents the same heading",function()
  local s=fixture();s:put(s.a,100,32,104,180)
  for i=1,11 do
    local raw=line(i,i<4 and "L" or "V",i<4 and 990+i*10 or 1020)
    raw=raw:gsub("\t0$","\t"..(i%2==0 and "1799" or "-1799"))
    s.d:receive(raw,1+i*.2);s:tick(1+i*.2)
  end
  assert(#s.mounts==1 and #s.drives==0)
end)
case("two barge actors cannot be confused for the final weld",function()
  local s=fixture()
  s.ambiguous=obj("Other_Barge")
  s.ambiguous.class,s.ambiguous.world=s.boat.class,s.boat.world
  loose(s);settle(s,3,1.6);s:quiet()
end)
case("host does not send outside interest, contact or ownership",function()
  for _,kind in ipairs({"viewer","watch","ownership","locked","grasp","network"}) do
    local h=fixture("H")
    if kind=="viewer" then h.b.viewer=nil
    elseif kind=="watch" then h.b.watch=0
    elseif kind=="ownership" then h.c.modOwn[KEY]=nil
    elseif kind=="locked" then h.b.blocked=true
    elseif kind=="grasp" then h.c.held=KEY
    elseif kind=="network" then h.c.connected=false end
    for i=1,6 do h:put(h.a,100+i);h:tick(i*.2) end
    assert(#h.out==0,"leaked host movement "..kind)
  end
end)
case("mount after an actual new hand episode",function()
  local s=fixture();loose(s);settle(s,3,1.6)
  assert(#s.mounts==1)
  s.c.held=KEY;s:tick(2.9)
  s.a.parent,s.a.root.link,s.a.root.sim=nil,nil,true
  s.c.held=nil
  for i=1,4 do push(s,9+i,3+i*.2,"L",990+i*10) end
  settle(s,13,3.8)
  assert(#s.mounts==2 and s.a.parent==s.boat,"old successful mount blocks future hand episode")
end)
case("coalesced pair between loose and stable frames",function()
  local s=fixture();loose(s)
  push(s,4,1.8,"V",1020);push(s,5,1.8,"V",1020)
  s:quiet()
  settle(s,5,1.8)
  assert(#s.mounts==1,"coalesced pair erased loose history")
end)
case("nearby watched boxes do not starve a moving box",function()
  local s=fixture("H")
  for i=1,9 do s:add("newC-"..i..":"..BOX,80+i) end
  local pos={}
  for i=1,26 do
    for k,b in pairs(s.h.boxes)do
      pos[k]=(pos[k] or 80)+1
      s:put(b.h.a,pos[k])
    end
    s:tick(i*.2)
  end
  local seen={}
  for _,l in ipairs(s.out) do
    local k=assert(l:match("^d6\t[^\t]+\t[^\t]+\t([^\t]+)\t"))
    seen[k]=(seen[k] or 0)+1
  end
  local n=0
  for k in pairs(s.h.boxes)do if (seen[k] or 0)>=3 then n=n+1 end end
  assert(n==11,("only %d/11 boxes sent"):format(n))
end)
case("rapidly turning fixed endpoint cannot authorize a loose mount",function()
  local s=fixture();loose(s)
  for i=4,9 do
    local raw=line(i,"V",1020):gsub("\t0$","\t"..(i%2==0 and "100" or "-100"))
    s.d:receive(raw,1+i*.2);s:tick(1+i*.2)
  end
  s:quiet()
end)
case("direct parent is required on host",function()
  local h=fixture("H")
  for i=1,5 do h:put(h.a,100+i);h:tick(i*.2) end
  assert(#h.out>=2)
  h.out={}
  h.a.parent,h.a.root.link=h.other,h.other.root
  for i=6,10 do h:tick(i*.2) end
  assert(#h.out==0)
end)
local function prime(s,yaw)
  for i=1,3 do
    local raw=line(i):gsub("\t0$","\t"..tostring(yaw or 0))
    s.d:receive(raw,.8+i*.2)
    s:tick(.8+i*.2)
  end
end
case("bounded repeat and expiry despite duplicate frames",function()
  local s=fixture()
  s.physics=true
  prime(s)
  assert(#s.drives==1 and math.abs(s.drives[1].v.Y-34)<.001)
  s:tick(1.434);assert(#s.drives==1,"repeat started too early")
  for _,ms in ipairs({36,72,108,143,179,214})do
    local t=1.4+ms/1000
    s.d:receive(line(3),t)
    s:tick(t)
  end
  assert(#s.drives>=5 and #s.drives<=7,"no bounded resampling")
  assert(math.abs(s.drives[2].v.Y-5)<.001,"failed to subtract the current velocity")
  for i,v in ipairs(s.drives)do
    assert(v.t-1.4<=.215 and (i==1 or v.t-s.drives[i-1].t>.03499),"repeat deadline")
  end
  local n=#s.drives
  s:tick(1.652);s:tick(2.3)
  assert(#s.drives==n)
end)
case("late first tick and stale second tick have different limits",function()
  local s=fixture()
  push(s,1,1);push(s,2,1.2)
  s.d:receive(line(3),1.4);s:tick(1.506);s:quiet()
  s=fixture();prime(s)
  s:tick(1.614);assert(#s.drives==2)
  s=fixture();prime(s)
  s:tick(1.616);assert(#s.drives==1)
end)
case("resample after crossing the target",function()
  local s=fixture()
  prime(s)
  s:put(s.a,124)
  s:tick(1.44)
  assert(#s.drives==2 and s.drives[1].v.Y>0 and s.drives[2].v.Y<0,"cached velocity")
end)
case("new coalesced or skipped frame cancels an earlier repeat",function()
  for _,n in ipairs({4,5})do
    local s=fixture();prime(s)
    push(s,n,1.43)
    s:tick(1.48);s:tick(1.58)
    assert(#s.drives==1,"old repeat survived new measurement")
  end
end)
for name,mutate in pairs(exclude)do
  case("repeat cancelled "..name,function()
    local s=fixture()
    s.physics=true
    prime(s,260)
    assert(#s.drives==1 and #s.turns==1)
    mutate(s)
    s:tick(1.44);s:tick(1.5)
    assert(#s.drives==1 and #s.turns==1 and #s.mounts==0,"actuation after invalidation")
  end)
end
case("a detached former guest weld cannot spend the old fixed proof",function()
  local s=fixture();loose(s);settle(s,3,1.6)
  assert(#s.mounts==1)
  s.a.parent,s.a.root.link,s.a.root.sim=nil,nil,true
  s:put(s.a,93,32,104,28)
  settle(s,9,2.8)
  assert(#s.mounts==1 and #s.drives==0 and #s.turns==0)
end)
case("changing the chest handle between repeats",function()
  local s=fixture();prime(s,450)
  assert(#s.drives==1 and #s.turns==1)
  s:add(KEY,100);s:tick(1.44)
  assert(#s.drives==1 and #s.turns==1)
end)
case("clearing pending state does not revive an old repeat",function()
  local s=fixture();prime(s,450)
  s.b.pending={};s:tick(1.41);s.b.pending=nil;s:tick(1.44)
  assert(#s.drives==1 and #s.turns==1)
end)
case("yaw only and crossing the signed heading boundary",function()
  for _,sign in ipairs({-1,1})do
    local s=fixture()
    s.physics=true
    s:put(s.a,112,32,104,sign*176)
    prime(s,-sign*1760)
    assert(#s.drives==0 and #s.turns==1 and s.turns[1].v.Z==sign*44)
    s:tick(1.44)
    assert(#s.turns==2 and s.turns[2].v.Z==sign*11,"angular velocity did not subtract actual spin")
    s:tick(1.62);assert(#s.turns==2)
  end
end)
case("do not replace an existing fast spin",function()
  local s=fixture()
  s:put(s.a,112)
  s.a.root.spin={X=0,Y=0,Z=-91}
  prime(s,350)
  s:quiet()
  assert(not s.d:steering(KEY,1.41),"blocked turn masked unrelated movement")
end)
for _,method in ipairs({"GetPhysicsAngularVelocityInDegrees","SetPhysicsAngularVelocityInDegrees"})do
  case("angular error preserves linear correction "..method,function()
    local s=fixture();s.physics=true
    s.a.root[method]=function()error("unavailable angular operation") end
    prime(s,420)
    assert(#s.drives==1 and #s.turns==0 and s.d:steering(KEY,1.41))
    s:tick(1.44)
    assert(#s.drives==2 and #s.turns==0,"failed angular operation cancelled a horizontal repeat")
  end)
end
case("V can correct before settling, with a 14 ms repeat and a hard age limit",function()
  local s=fixture();loose(s)
  push(s,4,1.8,"V",1060)
  assert(#s.drives==1 and #s.mounts==0)
  s:tick(1.813);assert(#s.drives==1,"V repeat too early")
  for i=1,14 do
    local t=1.8+i*.015
    s.d:receive(line(4,"V",1060),t)
    s:tick(t)
  end
  assert(#s.drives==15 and #s.mounts==0,"V timer or duplicated measurement")
  for i=2,#s.drives do assert(s.drives[i].t-s.drives[i-1].t>=.01399) end
  s:tick(2.026);s:tick(2.18)
  assert(#s.drives==15 and #s.mounts==0,"stale V repeat")
end)
case("two stationary V reports cannot authorize attachment",function()
  local s=fixture();loose(s)
  for i=4,5 do
    local t=1+.2*i
    push(s,i,t,"V",1020)
    for j=1,9 do s:tick(t+j*.02) end
    s:quiet()
  end
  push(s,6,2.2,"V",1020)
  assert(#s.mounts==1 and s.a.parent==s.boat)
end)
for _,kind in ipairs({"settle","pending","hand","native","lost","old"}) do
  case("short V resampling at the attachment boundary "..kind,function()
    local s=fixture();loose(s)
    for i=4,6 do push(s,i,1+i*.2,"V",1040) end
    assert(#s.drives>=1 and #s.mounts==0)
    s:put(s.a,101)
    s:tick(2.216);assert(#s.mounts==0,"exactly 3 cm is not inside")
    s:put(s.a,101.25)
    local n=#s.drives
    if kind=="pending" then s.b.pending={}
    elseif kind=="hand" then s.c.held=KEY
    elseif kind=="native" then s.a.parent,s.a.root.link,s.a.root.sim=s.boat,s.boat.root,false
    elseif kind=="lost" then s.net.connected=false;s.c.connected=false;s.d:reset() end
    s:tick(kind=="old" and 2.421 or 2.232)
    assert(#s.drives==n and #s.mounts==(kind=="settle" and 1 or 0),"wrong V attachment or stale actuation")
  end)
end
case("V turn waits for a stable heading pair",function()
  local s=fixture();loose(s)
  for i=4,5 do
    local t=1+i*.2
    local raw=line(i,"V",1060):gsub("\t0$","\t200")
    s.d:receive(raw,t);s:tick(t)
    assert(#s.turns==i-4 and #s.mounts==0,"turn attempted too early")
  end
end)
local function nearby(s)
  local p=s.a.loc
  s.pawn.loc={X=p.X+350,Y=p.Y,Z=p.Z}
end
case("feedback suppression, higher external speed and expiry",function()
  local s=fixture();s.physics=true;nearby(s)
  s.a.root.velocity={X=0,Y=0,Z=25}
  prime(s);s.W.knocks(1.41)
  assert(not s.c.trail[KEY],"own movement became a hand trail")
  s.W.knocks(1.66)
  assert(s.c.trail[KEY],"guard survived its window")
  s=fixture();nearby(s);prime(s)
  s.a.root.velocity={X=0,Y=80,Z=0}
  s.W.knocks(1.41)
  assert(s.c.trail[KEY],"external impact hidden")
end)
-- Deterministic surrogate: a translating, rotated deck, lateral drift toward
-- a constant slip speed and exponential drag. Integrate exactly between
-- ticks. This does not simulate UE welding, friction contacts or rolling.
local function advance(s,dt,drag,slip)
  local hull=s.boat.root.velocity
  local deck=s.deck
  local function damp(v,limit)
    local w=limit+(v-limit)*math.exp(-drag*dt)
    return w,limit*dt+(v-w)/drag
  end
  local a=s.a
  local body,r=a.root,a.angle
  local v,w=body:GetPhysicsLinearVelocity(),body:GetPhysicsAngularVelocityInDegrees()
  local x,dx=damp(v.X,hull.X)
  local y,dy=damp(v.Y,hull.Y+slip)
  local z,da=damp(w.Z,0)
  if a.parent then dx,dy,da=hull.X*dt,hull.Y*dt,0 end
  body.velocity,body.spin={X=x,Y=y,Z=0},{X=0,Y=0,Z=z}
  a.loc.X,a.loc.Y=a.loc.X+dx,a.loc.Y+dy
  a.angle=Rot.make(0,Rot.w(r)+da,0)
  deck.x,deck.y=deck.x+hull.X*dt,deck.y+hull.Y*dt
  s.boat.loc.X,s.boat.loc.Y=deck.x,deck.y
  s.pawn.loc.X,s.pawn.loc.Y=deck.x+700,deck.y+700
end
local function trajectory(drag,slip)
  local h,s=fixture("H"),fixture()
  s.physics=true
  s:put(s.a,60,41,104,-20)
  s.boat.root.velocity={X=31,Y=-14,Z=0}
  s.a.root.velocity={X=31,Y=-14+slip,Z=0}
  local fixed,first=0,nil
  for i=0,400 do
    local t=1+i*.02
    if i>0 then advance(s,.02,drag,slip) end
    if i%10==0 then
      if i<=80 then h:put(h.a,109+i//10,32,104,14)
      else h.a.parent,h.a.root.link,h.a.root.sim=h.boat,h.boat.root,false end
      h:tick(t)
      for _,raw in ipairs(h.out) do if raw:find("\tV\t",1,true) then fixed=fixed+1 end end
      h:flush(s,t)
    else s:tick(t) end
    if s.a.parent and not first then first={#s.drives,#s.turns} end
  end
  local loc=s.a.loc
  local x,y,_,yaw=Boats.toDeck(s.deck,loc.X,loc.Y,loc.Z,Rot.w(s.a.angle))
  local distance=math.sqrt((x-117)^2+(y-32)^2)
  local turn=math.abs((yaw-14+180)%360-180)
  print(("Deck box model drag=%g drift=%g V=%d linear=%d angular=%d distance=%.2f yaw=%.2f mounts=%d"):format(
    drag,slip,fixed,#s.drives,#s.turns,distance,turn,#s.mounts))
  return s,distance,turn,first,fixed
end
for _,drag in ipairs({.5,5,12})do
  case("simulated drift "..drag,function()
    local s,d,yaw,first,n=trajectory(drag,-19)
    assert(n>=28 and #s.mounts==1 and s.a.parent==s.boat,"no verified finish")
    assert(d<3 and yaw<5 and first[1]==#s.drives and first[2]==#s.turns,"post-mount writes")
  end)
end
case("replacement actor should not inherit a recent correction mask",function()
  local s=fixture()
  nearby(s);prime(s)
  local other=s:add(KEY,100)
  other.root.velocity={X=0,Y=45,Z=0}
  s.W.knocks(1.41)
  assert(s.c.trail[KEY],"new moving actor silenced by previous correction")
end)
case("cached previous moving actor cannot tag its replacement",function()
  local s=fixture()
  nearby(s)
  s.W.knocks(1)
  s:add(KEY,100)
  s.a.root.velocity={X=0,Y=45,Z=0}
  s.W.knocks(1.3)
  assert(not s.c.trail[KEY],"cached actor started sharing its replacement")
end)
case("pure turn did not create existing horizontal motion",function()
  local s=fixture()
  nearby(s);s:put(s.a,112)
  s.a.root.velocity={X=0,Y=45,Z=0}
  prime(s,600)
  assert(#s.drives==0 and #s.turns==1)
  s.W.knocks(1.41)
  assert(s.c.trail[KEY],"turn suppressed unrelated movement")
end)
print(("Deck box cases %d/%d"):format(count-failed,count))
assert(failed==0,"deck box regression")

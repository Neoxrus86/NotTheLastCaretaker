-- Real adapters and core. Mocked engine observations, no native motion.
local W,Core,Net=require("world_sync"),require("sync_core"),require("network")
local Diag,Boats=require("coop_diag"),require("boats")
local BARGE="BP_Boat_Barge_C"
local CLASS="/Game/Blueprints/BP_DynamicMeshActor.BP_DynamicMeshActor_C"
local TIRE="/Game/Data/Assets/Loot/New/TrashTrash/DA_ItemLoot_TireB.DA_ItemLoot_TireB"
local function up(f,name,value)
  for i=1,200 do
    local k,v=debug.getupvalue(f,i)
    if k==name then
      if value~=nil then debug.setupvalue(f,i,value) end
      return v
    end
  end
  error("missing "..name)
end
local api,step=up(W.tick,"api"),up(W.tick,"moveHeld")
local realTime=os.clock
local function init(role)
  local z={time=1,role=role or "C",id="H-123456789",pid="-234567891",wire={},events={},calls={},registry={}}
  local t={x=100,y=20,z=110,p=0,w=0,r=0,mode="L",addr=70}
  local pose={x=1e4,y=8e3,z=500,p=1,w=-80,r=-2}
  local parent,root={},{}
  z.pose,z.body,pose.a,z.parent=pose,t,parent,parent
  local function call(k)z.calls[k]=(z.calls[k] or 0)+1 end
  function t:IsValid()call("valid");return true end
  function t:IsActorBeingDestroyed()call("dying");return false end
  function t:GetAddress()call("addr");return self.addr end
  function t:GetFName()return {ToString=function()return "BP_DynamicMeshActor_C" end} end
  function t:K2_GetRootComponent()call("root");return root end
  function t:GetAttachParentActor()call("parent");return self.mode=="V" and parent or nil end
  function t:K2_GetActorLocation()
    call("xyz")
    local x,y,z=Boats.toWorld(pose,self.x,self.y,self.z,0)
    return {X=x,Y=y,Z=z}
  end
  function t:K2_GetActorRotation()call("angles");return {Pitch=0,Yaw=0,Roll=0} end
  function parent:IsValid()call("parent_valid");return true end
  function root:IsValid()call("root_valid");return true end
  function root:IsA()return true end
  function root:GetAttachParent()call("root_parent");return self.fixed and parent end
  StaticFindObject=function(k)assert(k=="/Script/Engine.PrimitiveComponent");call("primitive");return {} end
  local function strict(f,...)return f(...)end
  up(step,"try",strict)
  up(step,"boatPose",function(key)call("boat");assert(key==BARGE);return pose end)
  up(step,"held",{})
  up(step,"byAddr",z.registry)
  os.clock=function()return z.time end
  Net.role,Net.connected,Net.worldId=z.role,true,("ab09"):rep(8)
  api.now=os.clock
  api.send=function(l)z.wire[#z.wire+1]=l end
  api.log=function()end
  api.cargoClass=function()return "BP_DynamicMeshActor_C" end
  api.pose=function(o)call("pose");return {binding=o.mode,f=BARGE}end
  api.itemHeld=function(o)call("occupied");return z.busy end
  api.itemCurrent=function(o,pid)call("current");return o==t and pid==z.pid end
  api.canSpawn=function()return true end
  api.spawn=function()z.registry[t.addr]={pid=z.pid};return z.pid,t end
  api.describe=function()call("manifest");return {class=CLASS,items=TIRE.."=1"}end
  api.cargoDeck=function(o)
    call("weld")
    return {mode=o.mode,x=o.x,y=o.y,z=o.z,p=0,w=0,r=0,boat=7,mesh=8,root=9}
  end
  api.cargoAlign=function()error("unexpected cargo alignment") end
  local c=Core.new(api,z.role)
  up(step,"core",c)
  z.c=c
  c.connected=true
  if z.role=="H" then z.id="C-123456789" end
  Diag.event=function(d,k,...)
    if d=="cargo" and k=="parent_gap" then
      if z.broken then error("mock event error") end
      z.events[#z.events+1]={...}
    end
  end
  c:receive(table.concat({"N",z.id,CLASS,100,20,110,0,0,0,TIRE.."=1"},"\t"))
  assert(c:trySpawn(z.id,assert(c.remoteQ[z.id])))
  c.remoteQ[z.id]=nil
  assert(c.n2l[z.id]==z.pid and c.l2n[z.pid]==z.id and c.items[z.pid]==t)
  assert(#z.wire==1 and z.wire[1]:match("^m7\tN\t"))
  t.mode="V"
  function z:queue(x,delay,y,v)
    z.time=z.time+(delay or .21)
    pose.x,pose.y,pose.z=pose.x+3,pose.y-2,pose.z+.1
    pose.p,pose.w,pose.r=pose.p+.05,pose.w+1.15,pose.r-.05
    c:receive(table.concat({"M",z.id,x,y or t.y,v or t.z,0,0,0,BARGE,0},"\t"))
  end
  function z:feed(x,delay,y,v)self:queue(x,delay,y,v);step(z.time)end
  function z:open()for _,x in ipairs({109,110.3,112})do self:feed(x) end end
  function z:weld(x)
    local sig=CLASS.."|"..TIRE.."=1|-"
    for i=1,2 do
      self.time=self.time+.21
      c:receive(table.concat({"m7","W",Net.worldId,z.id,"H1",i,x,t.y,t.z,0,0,0,sig},"\t"))
      c.cargo.deck:tick(c,self.time)
    end
    self.time=self.time+.1
    c.cargo.deck:tick(c,self.time)
  end
  return z
end

-- End of reusable mock.
do
  local z=init()
  z:open()
  assert(#z.events==1)
  local e=z.events[1]
  assert(e[1]==Diag.ref(z.id) and e[2]==Diag.ref(z.pid) and e[3]==0 and e[4]==1 and e[5]==120 and e[6]==420)
  assert(z.calls.parent==3 and z.calls.pose==1 and z.calls.root==1 and not z.calls.weld and not z.calls.root_parent)
  z:feed(100.6);z:feed(100.3)
  assert(#z.events==1)
  z:feed(100.1)
  assert(#z.events==2 and z.events[2][4]==2 and z.events[2][5]==1)
  z:open()
  assert(#z.events==2 and #z.wire==1 and z.body.x==100)
end
for _,same in ipairs({true,false}) do
  local z=init()
  z:open();z:weld(same and 100 or 109)
  if same then
    assert(#z.events==2 and z.events[2][4]==3 and z.events[2][5]==0 and z.wire[2]:match("^m7\tK\t"))
  else assert(#z.events==1 and #z.wire==1) end
end
for _,reason in ipairs({"same","tick","burst","old","gap","tight","high","low","vertical","member","identity",
    "moved","vessel","nativehand","grip","role","end","tomb","occupied","offline","world","wake","throw","expired","broken"}) do
  local z=init(reason=="role" and "H" or "C")
  local c,pid=z.c,z.pid
  z:feed(109);z:feed(110.3)
  if reason=="same" then z:feed(110.3)
  elseif reason=="tick" then for i=1,10 do step(z.time+i*.02) end
  elseif reason=="burst" then z:queue(111);z:feed(112)
  elseif reason=="old" then z:queue(112);step(z.time+.16)
  elseif reason=="gap" then z:feed(112,.46)
  elseif reason=="tight" then z:feed(112,.1)
  elseif reason=="high" then z:feed(500)
  elseif reason=="low" then z:feed(107.9)
  elseif reason=="vertical" then z:feed(112,nil,20,113)
  elseif reason=="member" then z:queue(112);c.spawned[z.id]=nil;step(z.time)
  elseif reason=="identity" then z:queue(112);c.items[pid]={};step(z.time)
  elseif reason=="moved" then z.body.x=101;z:feed(112)
  elseif reason=="vessel" then z.pose.a={};z:feed(112)
  elseif reason=="nativehand" then z:queue(112);z.busy=true;step(z.time)
  elseif reason=="grip" then z:queue(112);c.cargo.turns[pid]={};step(z.time)
  elseif reason=="role" then z:feed(112)
  elseif reason=="end" then z:queue(112);c.endQ[pid]={};step(z.time)
  elseif reason=="tomb" then z:queue(112);c.tomb[z.id]=true;step(z.time)
  elseif reason=="occupied" then z:queue(112);c.held=pid;step(z.time)
  elseif reason=="offline" then c.cargo:offline();c.cargo.deck:tick(c,z.time);z:open()
  elseif reason=="world" then z:queue(112);Net.worldId=("af23"):rep(8);step(z.time)
  elseif reason=="wake" then z:queue(112);c.cargo.deck:forget(z.id);step(z.time)
  elseif reason=="throw" then z:queue(112);up(step,"held")[z.body.addr].to.released=true;step(z.time)
  elseif reason=="expired" then z.time=z.time+32;z:open()
  elseif reason=="broken" then z.broken=true;z:feed(112);z:weld(100)
  else error(reason) end
  assert(#z.events==0 and #z.wire==(reason=="broken" and 2 or 1),reason)
end
print("PASS parent gap on distinct accepted M only, near and welded clearance, 25 rejection paths")

for _,reason in ipairs({"busy","dropped","duplicate","drift","renew","mixed","blocked","noack"}) do
  local z=init()
  z:open()
  z:feed(100.6);z:feed(100.3)
  if reason=="busy" then z:queue(100.1);z.busy=true;step(z.time)
  elseif reason=="dropped" then z:feed(100.1,.48)
  elseif reason=="duplicate" then z:feed(100.6)
  elseif reason=="drift" then z.body.y=z.body.y+1;z:feed(100.1)
  elseif reason=="renew" then z.c.cargo:offline();z.c.cargo.deck:tick(z.c,z.time);z:feed(100.1)
  elseif reason=="mixed" then z:feed(103);z:feed(100.1)
  elseif reason=="blocked" then z:queue(100.1);z.c.cargo.blocked[z.pid]=true;step(z.time)
  elseif reason=="noack" then z:weld(114) end
  assert(#z.events==1 and z.events[1][4]==1,reason)
end
print("PASS eight incomplete or unrelated close sequences cannot clear a parent gap")

do
  local z=init()
  local c,land,rows=z.c,{a={},x=0,y=0,z=0,p=0,w=0,r=0},{}
  local deck=c.cargo.deck
  c.api.itemCurrent=function(o,pid)return c.items[pid]==o end
  deck:forget(z.id)
  for i=1,96 do
    local id,pid="H"..i,tostring(100+i)
    local a={mode="L"}
    c.items[pid],c.spawned[id],c.n2l[id],c.l2n[pid]=a,pid,pid,id
    deck:birth(c,id,pid,a,{class=CLASS,payload=TIRE.."=1"},false)
    assert(deck.entries[id])
    rows[i]={pid=pid,a=a}
  end
  local function sample(i,x,t)
    local h=rows[i]
    h.t=t
    h.to={f=BARGE,deck={x,0,110,0}}
    deck:parentGap(c,Net.worldId,h.pid,h,land,{x=x,y=0,z=110},true,x,0,0,x*x,t,1)
  end
  for j=1,3 do for i=1,95 do sample(i,8+j,1+j*.24) end end
  assert(#z.events==1 and deck.count==96)
  for j=1,3 do sample(96,8+j,6.2+j*.24) end
  assert(#z.events==2)
  for j=1,3 do for i=1,96 do sample(i,.15*j,7+j*.24) end end
  assert(#z.events==4 and z.events[3][4]==2 and z.events[4][4]==2)
  for j=1,3 do for i=1,96 do sample(i,8+j,15+j*.24) end end
  assert(#z.events==4 and deck.count==96)
end
print("PASS 96 simultaneous mapped bodies, throttled openings, no rearming or unpaired clearance")

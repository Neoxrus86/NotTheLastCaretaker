-- Synthetic public regression. The runner supplies printer_mount_spec's
-- UE fixtures and both production adapter blocks. No saved game is needed.
local Core,Build=require("sync_core"),require("build_view")
local Boats,Rot=require("boats"),require("rot")
local barge,key,pid="BP_Boat_Barge_C","H-98","-98"
local function fields(s)
  local f={}
  for v in (s.."\t"):gmatch("([^\t]*)\t")do f[#f+1]=v end
  return f
end
local function packet(binding)
  return {"M",key,"24","75","49","-87","5","-115",barge,"0","release",binding or "V","-89.10","0.00","-110.00"}
end
local function stability()
  local D,h=require("deck_finish"),{}
  local g={who="C",loose=true}
  local function sample(at,grip,dx)
    grip.done=at
    local r={binding="V",f=barge,handRelease=true,grip=grip,
      weld={p=-89.1,w=0,r=-110},deck={24+(dx or 0),75,49}}
    D.observe(h,r,at)
    return r.stable
  end
  assert(not sample(1,g) and not sample(1,g),"same tick cannot prove stability")
  assert(sample(1.12,g),"matching samples")
  assert(not sample(3,g),"expired samples")
  assert(not sample(3.12,g,2),"moving point")
  local other={who="C",loose=true}
  assert(not sample(3.24,other,2),"new hand")
  assert(sample(3.36,other,2),"settled new hand")
end
local function protocol()
  local calls=0
  local host=Core.new({now=fixed(3),world=function(r)return r end,
    move=function()calls=calls+1 end},"H")
  host.connected=true
  host.items[pid],host.l2n[pid],host.n2l[key],host.spawned[key]={},key,pid,pid
  local function accept(f)
    local prior=calls
    host:receive(table.concat(f,"\t"))
    return calls>prior
  end
  assert(accept({"M",key,24,75,49,-87,5,-115,barge,1,"","L"}))
  assert(accept(packet()),"valid extended release")
  local old=packet()
  old[13],old[14],old[15]=nil,nil,nil
  assert(accept(old),"existing 12-field releases must still work")
  for _,change in ipairs({{9,"BP_Boat_Tug_C"},{9,""},{10,"1"},{11,""},{11,"snapshot"},
      {12,"L"},{12,""},{13,"nan"},{14,"9999"},{15,""},{15,"-1e500"},{16,"1"}})do
    local f=packet()
    f[change[1]]=change[2]
    assert(not accept(f),"malformed extended release at "..change[1])
  end
  local f=packet()
  f[15]=nil;assert(not accept(f),"partial rotation")
  f[14]=nil;assert(not accept(f),"partial rotation")
  host.tag="C"
  f=packet();f[11]="snapshot"
  assert(not accept(f),"snapshot must not carry a hand finish")
end
local function regrip()
  local now=3
  local host=Core.new({now=function()return now end,world=function()return {}end,move=function()end},"H")
  host.connected=true
  host.items[pid],host.l2n[pid],host.n2l[key],host.spawned[key]={},key,pid,pid
  local down=table.concat({"M",key,24,75,49,-87,5,-115,barge,1,"","L"},"\t")
  local up=table.concat(packet(),"\t")
  host:receive(down)
  now=now+.1;host:receive(up)
  local first=assert(host.cargo.grips[pid])
  assert(first.done and first.mark=="C1")
  now=now+3;host:receive(up)
  now=now+.2;host:receive(down)
  local second=assert(host.cargo.grips[pid])
  assert(second~=first and second.mark=="C2" and not second.done,"expired grip reused")
end
local function run(mode)
  local _,_,world,a,_,sub,root=make("H",true)
  local boat=object("BP_Boat_Barge_C1",world)
  boat.class=object(barge)
  local hull=object("VehicleMesh",world,boat)
  local deck={x=70,y=60,z=10,p=5,w=40,r=0,a=boat}
  local function boatPose(f)if f==barge then return deck end end
  boat.K2_GetRootComponent=fixed(hull)
  boat.K2_GetComponentsByClass=fixed({hull})
  hull.K2_GetComponentToWorld=fixed(deck)
  hull.GetPhysicsLinearVelocity=fixed({X=0,Y=0,Z=0})
  FindAllOf=fixed({boat})
  local now=10
  local function clock()return now end
  local os={clock=clock}
  local function ok(o)return o and o:IsValid()end
  local function none()return "None"end
  local function dying(o)return o:IsActorBeingDestroyed()end
  local function onBoard()end
  local function try(fn,...)
    local ok,x,y,z=pcall(fn,...)
    assert(ok,x)
    return x,y,z
  end
  local x,y,z=Boats.toWorld(deck,24,75,49,0)
  local function xyz(dx)return {X=x+(dx or 0),Y=y,Z=z}end
  local location=xyz()
  local angleNow=Rot.make(-84.1,40,-110)
  local conversions,ordinary,forced,switches,mounts=0,0,0,0,0
  local logLines={}
  local function log(s)logLines[#logLines+1]=s end
  -- A known transform: the deck pitches +5 degrees and yaws +40,
  -- the item's local yaw and the deck's roll are both zero.
  function k:TransformRotation(tf,r)
    assert(tf==deck and math.abs(Rot.w(r))<.01)
    conversions=conversions+1
    return Rot.make(Rot.p(r)+5,40,Rot.r(r))
  end
  function k:InverseTransformRotation(tf,r)
    assert(tf==deck)
    return Rot.make(Rot.p(r)-5,Rot.w(r)-40,Rot.r(r))
  end
  function k:TransformLocation(tf,v)
    local a,b,c=Boats.toWorld(tf,v.X,v.Y,v.Z,0)
    return {X=a,Y=b,Z=c}
  end
  function k:InverseTransformLocation(tf,v)
    local a,b,c=Boats.toDeck(tf,v.X,v.Y,v.Z,0)
    return {X=a,Y=b,Z=c}
  end
  function a:K2_GetActorLocation()return location end
  function a:K2_GetActorRotation()return angleNow end
  function a:K2_GetComponentsByClass()return {}end
  function a:K2_SetActorRotation(r)angleNow=r end
  function a:SetActorEnableCollision(v)
    if not v then switches=switches+1 end
    self.coll=v
  end
  function a:K2_TeleportTo(p,r)
    assert(self==a and not self.mesh,"never move a welded actor")
    if self.coll then
      ordinary=ordinary+1
      if mode=="displaced" then location=xyz(8);return true end
      if mode~="success" and mode~="legacy" and mode~="release-only"
         and mode~="offline" and mode~="stale-series" and mode~="angle-mismatch"
         and mode~="angle-equivalent" then return false end
    else
      forced=forced+1
      assert(ordinary>0,"normal placement must be tried first")
      if mode=="exception" then error("native teleport failure")end
      if mode=="refusal" then return false end
    end
    location,angleNow=p,r
    return true
  end
  function root:IsA()return true end
  function root:IsGravityEnabled()return true end
  function root:SetEnableGravity(v)self.gravity=v end
  function root:WakeRigidBody()end
  function root:SetPhysicsLinearVelocity()end
  function root:SetPhysicsAngularVelocityInDegrees()end
  function sub:AttachActor(o,part)
    assert(o==a and part==hull and a.coll and not a.mesh)
    mounts=mounts+1
    a.mesh=part
    root.RelativeLocation=k:InverseTransformLocation(deck,location)
    root.RelativeRotation=k:InverseTransformRotation(deck,angleNow)
    if mode=="angle-mismatch" then root.RelativeRotation=Rot.make(-89.1,40,-110) end
    if mode=="angle-equivalent" then root.RelativeRotation=Rot.make(-90.9,180,70) end
    return true
  end
  local function pose(o)
    local q,r=o:K2_GetActorLocation(),o:K2_GetActorRotation()
    return {x=q.X,y=q.Y,z=q.Z,p=Rot.p(r),w=Rot.w(r),r=Rot.r(r)}
  end
  local api={now=clock,log=log}
  local core=Core.new(api,"H")
  core.connected=true
  core.items[pid],core.l2n[pid],core.n2l[key],core.spawned[key]=a,key,pid,pid
  local held={}
  local byAddr={[a:GetAddress()]={pid=pid},[boat:GetAddress()]={boat=barge}}
  core.build={b=Build.new({world=fixed(world),subsystem=fixed(sub),static=fixed(false),
    log=log,core=core,kind=fixed({item=true}),id=fixed(pid),boat=boatPose})}
  -- Insert the exact pose adapter here.
  -- Insert the exact movement adapter here.
  if mode=="send" then
    local out
    local guest=Core.new({now=clock,send=function(s)out=fields(s)end},"C")
    guest.connected=true
    guest.l2n["-88"]=key
    a.mesh=nil
    local loose=assert(api.pose(a))
    assert(loose.binding=="L" and not loose.weld)
    guest.held="-88"
    guest.cargo:grab(guest,"-88",now)
    guest.cargo:transmit(guest,"-88",loose,now)
    assert(#out==12 and out[10]=="1" and out[12]=="L")
    root.RelativeRotation=Rot.make(-89.103,0,-110)
    a.mesh=hull
    local v=assert(api.pose(a))
    assert(v.binding=="V" and v.weld and math.abs(v.weld.p+89.103)<.01)
    guest.held=nil
    guest.cargo:transmit(guest,"-88",v,now+.1)
    assert(#out==15 and out[2]==key and out[11]=="release" and out[12]=="V")
    assert(tonumber(out[13])==-89.1 and tonumber(out[14])==0 and tonumber(out[15])==-110)
    guest.items["-88"]=a;guest.tag="H";guest.api.pose=fixed(v)
    guest.cargo:snapshot(guest)
    assert(#out==12 and out[11]=="snapshot")
    return
  end
  a.mesh=nil
  local function deliver(f)
    now=now+.06
    core:receive(table.concat(f,"\t"))
    moveHeld(now)
    assert(a.coll,"collision flag leaked")
  end
  if mode~="release-only" then
    deliver({"M",key,24,75,49,-87,5,-115,barge,1,"","L"})
    deliver({"M",key,24,75,49,-87,5,-115,barge,0,"release","L"})
  end
  if mode=="other-parent" then a.mesh=object("MeshComponent",world,object("foreign",world)) end
  if mode=="other-child" then root.AttachChildren[2]=object("MeshComponent",world,object("foreign",world)) end
  if mode=="wrong-owner" then root.owner=object("another actor",world) end
  if mode=="stale-series" then now=now+4;moveHeld(now) end
  if mode=="offline" then held={};core.cargo:offline() end
  if mode=="nonpersistent" then sub.IsPersistentActor=fixed(false) end
  if mode=="not-simulating" then root.asleep=true end
  if mode=="changed-registration" then core.items[pid]=nil end
  if mode=="local-hand" then core.held=pid end
  if mode=="expired" then
    deliver(packet())
    now=now+.6
    moveHeld(now)
    assert(not held[a:GetAddress()] and not a.mesh and switches==0)
    return
  end
  if mode=="outside" then location=xyz(8) end
  if mode=="legacy" then
    -- Existing 12-field packets can show a large yaw change about an
    -- almost vertical axis. A matching hull must stay attached.
    a.mesh=hull
    angleNow=Rot.make(-87,45,-115)
    root.RelativeRotation=Rot.make(-89.10,0,-110)
  end
  for i=1,30 do
    local f=packet()
    if mode=="legacy" then f[13],f[14],f[15]=nil,nil,nil end
    if mode=="moving" then f[3]=i%2==1 and "20" or "28" end
    if mode~="moving" and i>6 then f[7],f[8]="20","-130" end
    deliver(f)
  end
  now=now+.6;moveHeld(now)
  assert(not held[a:GetAddress()] and a.coll and not sub.detached,mode.." detached or leaked state")
  if mode=="angle-equivalent" or mode=="angle-mismatch" then
    local g=assert(core.cargo.grips[pid])
    assert(mounts==1 and a.mesh==hull and g.logged and (g.mounted==true)==(mode=="angle-equivalent"),
      "orientation verification "..mode)
  elseif mode=="success" or mode=="collision" then
    assert(a.mesh==hull and mounts==1 and conversions>0,mode.." did not weld exactly once")
    assert(math.abs(Rot.p(angleNow)+84.1)<.01 and math.abs(Rot.w(angleNow)-40)<.01 and
      math.abs(Rot.r(angleNow)+110)<.01,"expected host-space orientation")
    if mode=="success" then assert(switches==0 and ordinary==1)
    else assert(switches==1 and forced==1 and ordinary>=1)end
  elseif mode=="legacy" then
    assert(a.mesh==hull and mounts==0 and switches==0)
  elseif mode=="refusal" or mode=="exception" then
    assert(not a.mesh and forced>0 and mounts==0 and switches==forced)
  else
    assert(switches==0 and mounts==0,mode.." bypassed a safety check")
    if mode=="displaced" then assert(ordinary>=1) end
    if mode=="release-only" or mode=="offline" or mode=="stale-series" then
      assert(ordinary==0,mode.." downgraded to an unguarded legacy weld")
    end
  end
end
local failures={}
local function check(name,fn)
  local ok,reason=pcall(fn,name)
  if not ok then failures[#failures+1]=name.." "..tostring(reason) end
end
check("protocol",protocol)
check("stability",stability)
check("regrip",regrip)
for _,mode in ipairs({"send","success","collision","legacy","angle-mismatch","angle-equivalent",
  "release-only","expired","moving","outside",
  "displaced","stale-series","offline","nonpersistent","not-simulating","other-parent","other-child","wrong-owner",
  "changed-registration","local-hand","refusal","exception"})do check(mode,run)end
for _,message in ipairs(failures)do print("FAIL "..message)end
assert(#failures==0)
print("PASS deck finish: local rotation, repeat convergence, expiry and collision restoration")

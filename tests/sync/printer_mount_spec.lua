-- Host/guest welds use different world origins. The component-space pose
-- must match even when the boat moves between publication and application.
local Mount=require("printer_mount")
local id=0
local function object(label,world,owner)
 id=id+1
 local a={key=id,world=world,owner=owner,label=label}
 function a:GetAddress()return self.key end
 function a:IsValid()return not self.destroyed end
 function a:IsActorBeingDestroyed()return false end
 function a:GetWorld()return self.world end
 function a:GetOwner()return self.owner end
 function a:GetClass()return self.class or self end
 function a:GetFName()return {ToString=function()return self.label end}end
 return a
end
local function fixed(a)return function()return a end end
local net="C-88"
local k=object("math")
function k:TransformLocation(tf,p)return {X=tf.delta+p.X,Y=p.Y,Z=p.Z}end
function k:TransformRotation(tf,r)return r end
function k:InverseTransformLocation(tf,p)return {X=p.X-tf.delta,Y=p.Y,Z=p.Z}end
function k:InverseTransformRotation(tf,r)return r end
StaticFindObject=fixed(k)
FName=function(s)return s end
local function make(tag,part)
 local w=object("main")
 local u=object("BP_Boat_Barge_C9LevelInstanceBP_Module_Fabricator_C_1",object("stream"))
 u.class=object("BP_Module_Fabricator_C")
 u.VoyageFabricator=object("component",w,u)
 local m=object("SM_Fabricator_Exterior",w,u)
 u.SM_Fabricator_Exterior,u.K2_GetRootComponent=m,fixed(m)
 m.delta=tag=="H" and -80 or 500
 function m:K2_GetComponentToWorld()return self end
 local a=object(part and "BP_PartsBox_C" or "BP_DynamicMeshActor_C",w)
 local pid=tag=="H" and "-98" or "-88"
 a.VoyagePersistentActor=object("pid",w,a)
 a.VoyagePersistentActor.PersistentUniqueIdRuntime=tonumber(pid)
 local root=object("root",w,a)
 root.AttachChildren={object("VoyageInventory",w,a)}
 local x=tag=="H" and 383.458 or 190
 root.RelativeLocation={X=x,Y=12,Z=3}
 root.RelativeRotation={Pitch=-2.22,Yaw=161,Roll=.4}
 a.mesh,a.coll=m,true
 function root:GetAttachParent()return a.mesh end
 function root:IsSimulatingPhysics()return not self.asleep end
 function root:SetSimulatePhysics(t)self.asleep=not t end
 function a:GetAttachParentActor()return self.mesh and self.mesh.owner end
 function a:K2_GetRootComponent()return root end
 function a:K2_GetActorLocation()return k:TransformLocation(self.home or m,root.RelativeLocation) end
 function a:GetActorEnableCollision()return self.coll end
 function a:SetActorEnableCollision(t)self.coll=t end
 function a:K2_TeleportTo(p,r)
  assert(not self.mesh,"cannot move the parent")
  if self.block and self.coll then return false end
  self.moves=(self.moves or 0)+1
  root.RelativeLocation={X=p.X-(self.home or m).delta,Y=p.Y,Z=p.Z}
  root.RelativeRotation=r
  if self.throw and self.moves==1 then error("simulated native failure")end
  return true
 end
 local inv=object("inv",w,a)
 a.InternalInventory=inv
 inv.GetNumOccupiedSlots=fixed(1)
 local asset=part and "DA_Part_LogicChip" or "DA_Prop_Iron_Beam_Long"
 inv.Items={ForEach=function(_,fn)
  fn(1,{get=fixed({AssetName={ToString=fixed(asset)},Data={ItemCount=1,ItemData={}}})})
 end}
 local sys=object("subsystem",w)
 sys.IsPersistentActor,sys.IsActorDetachable=fixed(true),fixed(true)
 function sys:DetachActor(o)
  assert(o==a,"only detach the requested output")
  self.detached=(self.detached or 0)+1
  if self.refuse then return false end
  o.mesh=nil
  root.asleep=true
  return true
 end
 function sys:AttachActor(o,mesh)
  if self.fail and self.detached==1 and o.moves==1 then return false end
  o.mesh=mesh
  return true
 end
 local c={tag=tag,connected=true,spawned={[net]=pid},n2l={[net]=pid},l2n={[pid]=net},items={[pid]=a},
    tomb={},endQ={},newQ={},trail={},remoteQ={},uncertainSpawn={},remoteT={},
    cargo={touched={},follow={},waiting={}}}
 function c:send(...)self.line=table.concat({...},"\t")end
 local notices={}
 local t=Mount.new(c,fixed(true),fixed("-113"),fixed(sys),function()return not c.near end,
  function(s)notices[#notices+1]=s end)
 t:tick(1,"epoch",w)
 return t,c,w,a,m,sys,root,notices
end
-- Both actors were created by the network. The weld may differ.
local function rig(tag,kind)
 local t,c,w,a,m,s,r,notices=make(tag,true)
 local owner=m.owner
 local boat=object("BP_Boat_Barge_C9",w)
 boat.class=object("BP_Boat_Barge_C")
 local hull=object("VehicleMesh",w,boat)
 boat.K2_GetRootComponent=fixed(hull)
 owner.GetAttachParentActor=fixed(boat)
 t.machines=fixed({owner})
 if kind=="hull" then a.mesh=hull
 elseif kind=="box" then
  local up=object("BP_PartsBox_C",w)
  local b=object("MeshComponent",w,up)
  up.GetAttachParentActor=fixed(owner)
  up.K2_GetRootComponent=fixed(b)
  b.GetAttachParent=fixed(m)
  up.VoyagePersistentActor=object("pid",w,up)
  up.VoyagePersistentActor.PersistentUniqueIdRuntime=-7
  up.InternalInventory=object("inv",w,up)
  up.InternalInventory.GetNumOccupiedSlots=fixed(1)
  up.InternalInventory.Items=a.InternalInventory.Items
  c.l2n["-7"],c.n2l["H-7"],c.spawned["H-7"],c.items["-7"]="H-7","-7","-7",up
  a.mesh=b
 end
 if a.mesh~=m then
   a.home=a.mesh
   a.home.K2_GetComponentToWorld=m.K2_GetComponentToWorld
   a.home.delta=m.delta+60
   r.RelativeLocation.X=r.RelativeLocation.X-60
 end
 t.sent={} -- the helper's first observation preceded this fixture setup
 return t,c,w,a,m,s,r,notices
end
for _,part in ipairs({false,true})do
 local ht,h,hw=make("H",part)
 ht:tick(1.25,"epoch",hw)
 assert(not h.line)
 ht:tick(1.52,"epoch",hw)
 assert(h.line and not ht:receive(h.line,1.53))
 for _,reason in ipairs({"ok","blocked","busy","moved","frame","near","stale","world","lost","epoch","uncertain",
                           "retry","fail","refuse","throw","id","owner","label","name","gone","held","remote","large"})do
  local t,c,w,a,m,s,r,notices=make("C",part)
  assert(Mount.canLift(a,"-88") and not Mount.canLift(a,"-99"))
  for _,line in ipairs({h.line.."\textra",h.line:gsub("epoch","old"),h.line:gsub("C%-88","C-42"),
     (h.line:gsub("38346","9999999"))})do assert(not t:receive(line,1.53))end
  local line=h.line
  if reason=="label" then line=line:gsub("DA_[%w_]+","DA_Part_Other") end
  if reason=="owner" then line=line:gsub("%-113","-321") end
  assert(t:receive(line,1.53) and not t:receive(line,1.54))
  m.delta=800
  if reason=="busy" then c.endQ["-88"]={}
  elseif reason=="gone" then c.tomb[net]=true
  elseif reason=="held" then c.held="-88"
  elseif reason=="remote" then c.remoteT["-88"]=1.52
  elseif reason=="uncertain" then c.uncertainSpawn[net]=true
  elseif reason=="blocked" then a.block=true
  elseif reason=="near" or reason=="retry" then c.near=true
  elseif reason=="moved" then c.l2n["-88"]="other"
  elseif reason=="frame" then m.world=object("menu")
  elseif reason=="id" then a.VoyagePersistentActor.PersistentUniqueIdRuntime=-89
  elseif reason=="name" then m.label="Other"
  elseif reason=="large" then r.RelativeLocation.X=-450
  elseif reason=="fail" then s.fail=true
  elseif reason=="refuse" then s.refuse=true
  elseif reason=="throw" then a.block=true;a.throw=true
  elseif reason=="lost" then c.connected=false end
  t:tick(reason=="stale" and 3 or 1.7,reason=="epoch" and "next" or "epoch",reason=="world" and object("other") or w)
  if reason=="retry" then
   assert(not a.moves);c.near=false;t:tick(2,"epoch",w)
  end
  assert(a.coll and a.mesh==m and m.delta==800,reason)
  if reason=="ok" or reason=="blocked" or reason=="retry" then
   assert(a.moves==1 and math.abs(r.RelativeLocation.X-383.46)<.01 and #notices==1,reason)
   t:tick(2.2,"epoch",w)
   assert(a.moves==1)
  elseif reason=="fail" or reason=="refuse" or reason=="throw" then
   assert(t.failed[net] and notices[1]:find("restored=true") and r.RelativeLocation.X==190,reason)
  else assert(not s.detached and not a.moves,reason) end
 end
end
for _,source in ipairs({"printer","hull","box"})do
 for _,target in ipairs({"printer","hull","box"})do
  local ht,h,hw=rig("H",source)
  ht:tick(1.25,"epoch",hw)
  ht:tick(1.65,"epoch",hw)
  assert(h.line,source)
  local t,c,w,a,m,s,r=rig("C",target)
  local mesh=a.mesh
  assert(t:receive(h.line,1.69))
  t:tick(1.77,"epoch",w)
  if target=="hull" and source=="hull" then assert(not a.moves)
  else
   assert(a.moves==1 and a.mesh==mesh,source.."/"..target)
   assert(math.abs(a:K2_GetActorLocation().X-m.delta-383.46)<.01)
  end
 end
end
for _,why in ipairs({"busy","duplicate","badOwner","broken","far","unbound","changed","name","rollback"})do
 local ht,h,hw=rig("H","printer")
 ht:tick(1.25,"epoch",hw)
 ht:tick(1.65,"epoch",hw)
 local box=why=="busy" or why=="unbound" or why=="changed"
 local t,c,w,a,m,s,r=rig("C",box and "box" or "hull")
 if why=="busy" then c.held="-7"
 elseif why=="unbound" then c.n2l["H-7"]=nil
 elseif why=="changed" then c.remoteT["-7"]=1.5
 elseif why=="duplicate" then t.machines=fixed({m.owner,m.owner})
 elseif why=="badOwner" then m.owner.GetAttachParentActor=fixed(object("other",w))
 elseif why=="broken" then m.owner.SM_Fabricator_Exterior=object("other",w)
 elseif why=="far" then r.RelativeLocation.X=675
 elseif why=="name" then a.mesh.label="NotVehicleMesh"
 elseif why=="rollback" then s.fail=true end
 assert(t:receive(h.line,1.69))
 t:tick(1.77,"epoch",w)
 if why=="rollback" then assert(t.failed[net] and r.RelativeLocation.X==130 and a.mesh==a.home)
 else assert(not a.moves and not s.detached,why) end
end
-- A delayed correction must not take precedence over subsequent hand activity.
local ht,h,hw=rig("H","printer")
ht:tick(1.25,"epoch",hw)
ht:tick(1.65,"epoch",hw)
for _,mode in ipairs({"direct-root","direct-field","box-field","late-item","late-base","manual-hull","manual-box",
                      "has-child","rebound","following","queued"})do
 local kind=mode=="manual-hull" and "hull" or (mode:find("box") or mode=="late-base") and "box" or "printer"
 local t,c,w,a,m,s,r=rig("C",kind)
 local parent,x=a.mesh,r.RelativeLocation.X
 assert(t:receive(h.line,1.69))
 if mode=="direct-root" then m.owner.K2_GetRootComponent=fixed(object(m.label,w,m.owner))
 elseif mode:find("field") then m.owner.SM_Fabricator_Exterior=object(m.label,w,m.owner)
 elseif mode:find("manual") then c.cargo.touched["-88"]=true
 elseif mode=="following" then c.cargo.follow["-88"]={}
 elseif mode=="queued" then c.cargo.waiting[net]={}
 elseif mode=="has-child" then
   local child=object("BP_PartsBox_C",w)
   child.GetAttachParentActor=fixed(a)
   r.AttachChildren[2]=object("MeshComponent",w,child)
   c.items["-99"],c.spawned["H-99"],c.trail["-99"]=child,"-99",4
   c.l2n["-99"],c.n2l["H-99"]="H-99","-99"
 elseif mode=="rebound" then
   c.items["-88"],c.l2n["-88"]=nil,nil
   c.items["-99"],c.l2n["-99"],c.n2l[net],c.spawned[net]=a,net,"-99","-99"
   a.VoyagePersistentActor.PersistentUniqueIdRuntime=-99
 else c.remoteT[mode=="late-base" and "-7" or "-88"]=1.70 end
 t:tick(1.77,"epoch",w)
 t:tick(2.91,"epoch",w) -- Remote motion is now older than 1.2s. The packet is still under 1.25s.
 assert(not s.detached and not a.moves and a.mesh==parent and r.RelativeLocation.X==x,mode)
end
do
 local t,c,w,a,m,s,r=rig("C","printer")
 c.near=true
 assert(t:receive(h.line,1.69))
 t:tick(1.77,"epoch",w)
 assert(t.pending[net] and not s.detached)
 c.near=false
 local mesh=object(m.label,w,m.owner)
 mesh.delta,mesh.K2_GetComponentToWorld=m.delta,m.K2_GetComponentToWorld
 a.mesh,m.owner.SM_Fabricator_Exterior,m.owner.K2_GetRootComponent=mesh,mesh,fixed(mesh)
 t:tick(2.1,"epoch",w)
 assert(not s.detached and not t.pending[net],"changed native component after deferral")
end
-- On a mixed weld a blocked destination only permits a return to the original pose.
for _,kind in ipairs({"box","hull"})do
 local t,c,w,a,m,s,r,notices=rig("C",kind)
 local parent,x=a.mesh,r.RelativeLocation.X
 a.block=true
 assert(t:receive(h.line,1.69))
 t:tick(1.77,"epoch",w)
 assert(t.failed[net] and a.coll and a.mesh==parent and r.RelativeLocation.X==x,kind)
 assert(notices[1]:find("restored=true"),kind)
end
do
 local t,c,w,a,m,s,r=rig("H","hull")
 local scans=0
 t.machines=function()scans=scans+1;return {m.owner} end
 r.RelativeLocation.X=1600
 for i=1,10 do t:tick(1+.21*i,"epoch",w) end
 assert(not c.line and scans<5,"distant deck cargo rescanned too often")
end
-- Two equivalent near-pole orientations from the mixed weld trial.
for _,sign in ipairs({1,-1})do
 local h,c,w,_,_,_,r=make("H")
 r.RelativeRotation={Pitch=88.47*sign,Yaw=-119.60,Roll=-179.41*sign}
 h:tick(1.3,"epoch",w)
 h:tick(1.8,"epoch",w)
 for _,gap in ipairs({0,15})do
  local t,g,gw,a,m,s,root=make("C")
  root.RelativeLocation.X=383.39
  root.RelativeRotation={Pitch=88.75*sign,Yaw=-112.05+gap,Roll=-171.80*sign}
  assert(t:receive(c.line,1.82))
  t:tick(1.9,"epoch",gw)
  assert((s.detached or 0)==(gap>0 and 1 or 0),"near-pole rotation")
 end
end
-- Once a player has grabbed an output both ends must attest to the same
-- completed hand movement. Old automatic packets may never move the item.
do
 local function grip(c,pid,n)
   c.cargo.touched[pid]=true
   c.cargo.grips={[pid]={mark="C"..n,done=1.7}}
 end
 local host,c,hw=rig("H","printer")
 grip(c,"-98",3)
 host:tick(2,"epoch",hw)
 assert(not c.line)
 host:tick(3.5,"epoch",hw)
 host:tick(4,"epoch",hw)
 assert(c.line:match("rest\tC3$"))
 for _,why in ipairs({"ok","other","old","new","far","fresh","mixed","above","held"})do
  local t,g,w,a,m,s,r=rig("C",why=="mixed" and "hull" or "printer")
  grip(g,"-88",why=="other" and 4 or 3)
  if why~="far" then r.RelativeLocation.X=365 end
  if why=="fresh" then g.cargo.grips["-88"].done=3.9 end
  if why=="above" then r.AttachChildren[2]=object("MeshComponent",w,object("other",w)) end
  assert(t:receive(why=="old" and h.line or c.line,4.15))
  if why=="new" then grip(g,"-88",4) end
  if why=="held" then g.held="-88" end
  t:tick(4.4,"epoch",w)
  assert((a.moves==1)==(why=="ok"),why)
 end
end
print("PASS fabricator relative position, identity, hand activity, obstruction, rollback and stale records")

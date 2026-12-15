-- Reconcile an already welded single output of a barge fabricator.
-- Require the same network identity and a verified common machine frame.
-- A record by itself can never create an object, start a job or pick a
-- target by proximity. All calls occur on the game thread.
local D=require("coop_diag")
local Rot=require("rot")
local function route(via,mark)return mark and 4 or via=="box" and 3 or via=="hull" and 2 or 1 end
local M={}
M.__index=M
local function id(o) if o and o:IsValid() then return o:GetAddress() end end
local function name(o)return o:GetFName():ToString()end
local function cls(o)return name(o:GetClass())end
local function parent(a,root)
  local machine,part=a:GetAttachParentActor(),root:GetAttachParent()
  local world=id(a:GetWorld())
  if not world or not id(machine) or not id(part) or machine:IsActorBeingDestroyed()
     or cls(machine)~="BP_Module_Fabricator_C"
     or not name(machine):match("^BP_Boat_Barge_C%d*LevelInstanceBP_Module_Fabricator_C_%d+$")
     or name(part)~="SM_Fabricator_Exterior" or id(part:GetOwner())~=id(machine)
     or id(part:GetWorld())~=world or id(machine:K2_GetRootComponent())~=id(part)
     or id(machine.SM_Fabricator_Exterior)~=id(part) then return end
  -- The level actor may have a different UWorld. Its mesh and live
  -- fabricator component, however, must both belong to the playing world.
  local f=machine.VoyageFabricator
  if not id(f) or id(f:GetOwner())~=id(machine) or id(f:GetWorld())~=world then return end
  return machine,part
end
local function item(a)
  if not id(a) or a:IsActorBeingDestroyed() then return end
  local kind=cls(a)
  if kind~="BP_DynamicMeshActor_C" and kind~="BP_PartsBox_C" then return end
  local root,pc=a:K2_GetRootComponent(),a.VoyagePersistentActor
  if not id(root) or id(root:GetOwner())~=id(a) or not id(pc) or id(pc:GetOwner())~=id(a) then return end
  local v=pc.PersistentUniqueIdRuntime
  if type(v)=="number" and v~=0 then return root,string.format("%d",v) end
end
-- Called only for an explicit live hand grab, after the normal checks
-- in build_view. This also covers a printed object in a reloaded save.
function M.canLift(a,pid)
  local root,key=item(a)
  return key==pid and root~=nil and parent(a,root)~=nil
end
local function asset(a)
  local inv=a.InternalInventory
  if not id(inv) or id(inv:GetOwner())~=id(a) or inv:GetNumOccupiedSlots()~=1 then return end
  local k
  inv.Items:ForEach(function(_,v)
    local x=v:get()
    if x.Data.ItemCount==1 and #x.Data.ItemData==0 then k=x.AssetName:ToString() end
  end)
  if k and #k<=120 and (cls(a)=="BP_DynamicMeshActor_C" and k:match("^DA_Prop_[%w_]+$")
     or cls(a)=="BP_PartsBox_C" and k:match("^DA_Part_[%w_]+$")) then return k end
end
local function allowed(v)
  return v and v.x^2+v.y^2+v.z^2<900^2 and math.abs(v.p)<=360
      and math.abs(v.w)<=360 and math.abs(v.r)<=360
end
local function distance(a,b)return (a.x-b.x)^2+(a.y-b.y)^2+(a.z-b.z)^2 end
local function d2(a,b)return (a.X-b.X)^2+(a.Y-b.Y)^2+(a.Z-b.Z)^2 end
local function close(a,b)return distance(a,b)<=2^2 and Rot.same(a,b)end
local function pose(root)
  local t,r=root.RelativeLocation,root.RelativeRotation
  return {x=t.X,y=t.Y,z=t.Z,p=Rot.p(r),w=Rot.w(r),r=Rot.r(r)}
end
-- A local physics weld can end at the hull or on another parts box even
-- for matching outputs. Normalize both observations to the *same verified*
-- fabricator. Do not detach or drive a parent in order to move its child.
local function beside(v)
  return allowed(v) and v.x>=-60 and v.x<=650 and math.abs(v.y)<=220 and math.abs(v.z)<=225
end
local function convert(from,to,v)
  local k=StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
  if not id(k) or not id(from) or not id(to) then return end
  local frame,other=from:K2_GetComponentToWorld(),to:K2_GetComponentToWorld()
  local wp=k:TransformLocation(frame,{X=v.x,Y=v.y,Z=v.z})
  local wr=k:TransformRotation(frame,Rot.make(v.p,v.w,v.r))
  local p=k:InverseTransformLocation(other,wp)
  local r=k:InverseTransformRotation(other,wr)
  return {x=p.X,y=p.Y,z=p.Z,p=Rot.p(r),w=Rot.w(r),r=Rot.r(r)}
end
local function viaHull(self,up,part)
  if not self.machines or cls(up)~="BP_Boat_Barge_C" or not name(up):match("^BP_Boat_Barge_C%d+$")
      or name(part)~="VehicleMesh" or id(up:K2_GetRootComponent())~=id(part) then return end
  local machine,mesh
  for _,f in pairs(self.machines() or {}) do
    if id(f) and not f:IsActorBeingDestroyed() and cls(f)=="BP_Module_Fabricator_C"
        and name(f):match("^"..name(up).."LevelInstanceBP_Module_Fabricator_C_%d+$")
        and id(f:GetAttachParentActor())==id(up) then
      if machine then return end
      machine,mesh=f,f:K2_GetRootComponent()
    end
  end
  if not id(mesh) or name(mesh)~="SM_Fabricator_Exterior" or id(mesh:GetOwner())~=id(machine)
      or id(machine.SM_Fabricator_Exterior)~=id(mesh) or id(mesh:GetWorld())~=self.wid then return end
  local f=machine.VoyageFabricator
  if id(f) and id(f:GetOwner())==id(machine) and id(f:GetWorld())==self.wid then return machine,mesh,"hull" end
end
local function viaBox(a,up,part)
  local kind=cls(up)
  if (kind~="BP_PartsBox_C" and kind~="BP_DynamicMeshActor_C") or id(up)==id(a)
      or name(part)~="MeshComponent" or id(up:K2_GetRootComponent())~=id(part)
      or not asset(up) or not item(up) then return end
  local m,mesh=parent(up,part)
  if m then return m,mesh,"box" end
end
local function alternate(self,a,root)
  local up,part=a:GetAttachParentActor(),root:GetAttachParent()
  if not id(up) or not id(part) or up:IsActorBeingDestroyed() or id(part:GetOwner())~=id(up)
      or id(up:GetWorld())~=self.wid or id(part:GetWorld())~=self.wid then return end
  if cls(up)=="BP_PartsBox_C" then return viaBox(a,up,part) end
  return viaHull(self,up,part)
end
local function paired(c,net,pid)
  return pid and net and c.spawned[net]==pid and c.n2l[net]==pid and c.l2n[pid]==net
    and not (c.tomb[net] or c.uncertainSpawn[net] or c.endQ[pid] or c.newQ[pid]
    or c.remoteQ[net] or c.held==pid or c.trail[pid])
end
local function settled(c,pid,now)
  local g=c.cargo
  if not (g and g.touched and g.touched[pid]) then return true end
  local t=g.grips and g.grips[pid]
  if t and t.done and now-t.done>=1.3 then return true,t.mark end
  return false
end
local function idle(c,net,pid,now)
  if not paired(c,net,pid) or c.remoteT and c.remoteT[pid] and now-c.remoteT[pid]<1.2 then return false end
  local g=c.cargo
  return settled(c,pid,now) and not (g and (g.follow and g.follow[pid]
    or g.waiting and g.waiting[net] or g.localUntil and g.localUntil[pid] and now<g.localUntil[pid]))
end
local function stableBase(self,up,net,now)
  local c=self.core
  local _,base=item(up)
  local tag=c.l2n[base]
  return tag and tag~=net and idle(c,tag,base,now) and id(c.items[base])==id(up) and self.check(up,base)
end
-- Invoked only for an actual remote hand movement. The child is expected to
-- be in motion. The supporting box must still be an idle network output.
function M:canLiftStack(a,pid,now)
  local c=self.core
  local net=c.l2n[pid]
  if not c.connected or not self.wid or not paired(c,net,pid) or id(a)~=id(c.items[pid])
     or not id(a) or id(a:GetWorld())~=self.wid then return false end
  local root,key=item(a)
  if not root or key~=pid or not asset(a) then return false end
  local machine,_,via=alternate(self,a,root)
  return via=="box" and machine~=nil and stableBase(self,a:GetAttachParentActor(),net,now) or false
end
local function observed(self,net,now)
  local c=self.core
  local pid=c.spawned[net]
  if not idle(c,net,pid,now) then return end
  local a=c.items[pid]
  local root,key=item(a)
  if not root or key~=pid or id(a:GetWorld())~=self.wid or not self.check(a,pid) then return end
  local machine,frame,via=parent(a,root)
  if not machine then machine,frame,via=alternate(self,a,root) end
  if not machine then return end
  local _,mark=settled(c,pid,now)
  if mark and via then return end
  local up,part=a:GetAttachParentActor(),root:GetAttachParent()
  if via=="box" and not stableBase(self,up,net,now) then return end
  local owner=self.machine(machine)
  local k=asset(a)
  if not k or not owner or not owner:match("^%-?%d+$") then return end
  local before=pose(root)
  local v=before
  if via then v=convert(part,frame,before) end
  if via and not beside(v) or not allowed(v) then return end
  return v,{a=a,root=root,up=up,part=part,pid=pid,net=net,k=k,owner=owner,via=via,frame=frame,before=before,mark=mark}
end
local function target(k,tf,v)
  local p=k:TransformLocation(tf,{X=v.x,Y=v.y,Z=v.z})
  local r=k:TransformRotation(tf,Rot.make(v.p,v.w,v.r))
  return {p=p,r=r}
end
local function attached(t)
  return id(t.a:GetAttachParentActor())==id(t.up) and id(t.root:GetAttachParent())==id(t.part)
end
local function loose(t)
  return not id(t.a:GetAttachParentActor()) and not id(t.root:GetAttachParent())
end
local function set(t,sub,to)
  if not loose(t) or not id(t.part) or id(t.part:GetOwner())~=id(t.up) then return false end
  if not t.root:IsSimulatingPhysics(FName("None")) then t.root:SetSimulatePhysics(true) end
  local a=t.a
  local function go()
    return a:K2_TeleportTo(to.p,to.r)==true and d2(a:K2_GetActorLocation(),to.p)<3^2
  end
  if not go() then
    if not loose(t) or not a:GetActorEnableCollision() then return false end
    if t.mixed and not to.rollback then return false end
    a:SetActorEnableCollision(false)
    local ok,done=pcall(go)
    if id(a) then a:SetActorEnableCollision(true) end
    if not ok or not done then return false end
  end
  return loose(t) and sub:AttachActor(a,t.part,false)==true and attached(t)
end
local function place(self,t,before,v)
  local a=t.a
  local sub,k=self.subsystem(),StaticFindObject("/Script/Engine.Default__KismetMathLibrary")
  if not id(sub) or id(sub:GetWorld())~=self.wid or not id(k)
      or not sub:IsPersistentActor(a) or not sub:IsActorDetachable(a)
      or not a:GetActorEnableCollision() or not t.root:IsSimulatingPhysics(FName("None")) then return end
  local tf=t.part:K2_GetComponentToWorld()
  local to,back=target(k,tf,v),target(k,tf,before)
  back.rollback=true
  if not attached(t) or d2(a:K2_GetActorLocation(),back.p)>2^2
      or d2(to.p,back.p)>700^2 or not self.clear(to.p,back.p,t.k:find("Beam_Long",1,true)~=nil) then return end
  -- Never drag a stacked item. Inspect native children at the point of a
  -- correction, not on idle scans. World VFX are not other cargo.
  local list=t.root.AttachChildren
  if not list or #list>24 then return end
  for i=1,#list do
    if i>#list then return end
    local child=list[i]
    if type(child)=="userdata" and (child:type()=="RemoteUnrealParam" or child:type()=="LocalUnrealParam") then child=child:get() end
    if not id(child) then return end
    local owner=child:GetOwner()
    if not id(owner) or id(owner)~=id(a) and not (name(child):match("^NiagaraComponent_%d+$")
        and name(owner)=="VoyageWorldSettings") then return end
  end
  -- One synchronous native detach/move/reattach, with a checked fallback.
  -- Never teleport a child if the native weld is still present.
  D.event("build","print_move",D.ref(t.net),D.item(t.k),route(t.via,t.mark),t.mixed and 1 or 0)
  local ok,done=pcall(function()
    sub:DetachActor(a,false)
    return set(t,sub,to) and close(pose(t.root),v) and sub:IsPersistentActor(a)
  end)
  if ok and done then return true end
  local restored,changed=pcall(function()
    if id(a)~=id(self.core.items[t.pid]) or not id(a) or not id(t.part)
       or id(a:K2_GetRootComponent())~=id(t.root) then return false end
    if not a:GetActorEnableCollision() then a:SetActorEnableCollision(true) end
    if attached(t) then
      if close(pose(t.root),before) then return true end
      if not sub:IsActorDetachable(a) then return false end
      sub:DetachActor(a,false)
    end
    return set(t,sub,back) and close(pose(t.root),before)
  end)
  D.event("build","print_restore",D.ref(t.net),ok and 1 or 0,restored and changed==true and 1 or 0)
  self.log("printer6 move refused, restored="..tostring(restored and changed==true))
  return false
end
local function reset(self,epoch,wid)
  self.epoch,self.wid,self.at=epoch,wid,0
  self.sequence,self.last,self.cursor=0,0,0
  self.sent,self.pending,self.failed={},{},{}
  self.warnAt=0
end
function M.new(core,check,machine,subsystem,clear,log,machines)
  local p=setmetatable({core=core,check=check,machine=machine,subsystem=subsystem,clear=clear,log=log,machines=machines},M)
  reset(p)
  return p
end
local function validKey(net)
  return type(net)=="string" and #net<=21 and net:match("^[HC]%-?%d+$")~=nil
end
function M:receive(line,now)
  if self.core.tag~="C" or not self.core.connected or not self.epoch or type(line)~="string" or #line>280 then return false end
  local f={}
  for x in (line.."\t"):gmatch("([^\t]*)\t")do f[#f+1]=x end
  local rest=#f==14 and f[13]=="rest" and #f[14]<=10 and f[14]:match("^[HC][1-9]%d*$")
  if (#f~=12 and not rest and not (#f==13 and (f[13]=="hull" or f[13]=="box"))) or f[1]~="f6" or f[2]~=self.epoch or #f[3]>10 or not f[3]:match("^%d+$")
      or not validKey(f[4]) or not self.core.spawned[f[4]] or #f[5]>20 or not f[5]:match("^%-?%d+$")
      or #f[6]>120 or not f[6]:match("^DA_[%w_]+$") then D.add("build","print_invalid");return false end
  local seq=tonumber(f[3])
  if seq<=self.last or seq>2147483647 then D.add("build","print_stale");return false end
  local v={}
  for i,k in ipairs({"x","y","z","p","w","r"})do
    local n=f[6+i]
    if #n>7 or not n:match("^%-?%d+$") then D.add("build","print_invalid");return false end
    v[k]=tonumber(n)*.01
  end
  if not allowed(v) or f[13] and not beside(v) then D.add("build","print_invalid");return false end
  self.last=seq
  local c,net=self.core,f[4]
  local pid=c.spawned[net]
  self.pending[net]=nil
  local _,mark=settled(c,pid,now)
  if idle(c,net,pid,now) and mark==f[14] then
    self.pending[net]={at=now,pid=pid,remote=c.remoteT and c.remoteT[pid],a=c.items[pid],
      owner=f[5],k=f[6],v=v,via=not rest and f[13] or nil,mark=mark}
    D.add("build","print_pending")
  else D.add("build","print_busy") end
  return true
end
local function host(self,now,net)
  local s=self.sent[net]
  if s and now<s.at then return end
  local v,t=observed(self,net,now)
  if not v or t.mark and not beside(v) then
    if s and s.v then D.event("build","print_lost",D.ref(net),route(s.via,s.mark)) end
    self.sent[net]={at=now+1.15};return
  end
  if not s or s.owner~=t.owner or s.k~=t.k or s.via~=t.via or s.mark~=t.mark or not close(s.v,v) then
    self.sent[net]={v=v,at=now+.3,owner=t.owner,k=t.k,via=t.via,mark=t.mark,count=0}
    return
  end
  s.count=s.count+1
  s.at=now+(s.count<4 and .8 or 8)
  self.sequence=self.sequence+1
  local function n(x)return math.floor(x*100+.5)end
  local fields={"f6",self.epoch,self.sequence,net,t.owner,t.k,n(v.x),n(v.y),n(v.z),n(v.p),n(v.w),n(v.r),t.via}
  if t.mark then fields[13],fields[14]="rest",t.mark end
  self.core:send(table.unpack(fields))
  D.add("build","print_sent")
  if s.count==1 then D.event("build","print_tx",D.ref(net),D.item(t.k),D.ref(t.owner),route(t.via,t.mark)) end
end
local function guest(self,now,net)
  local s=self.pending[net]
  if not s then return end
  local c=self.core
  if now<s.at or now-s.at>1.25 or c.spawned[net]~=s.pid or c.items[s.pid]~=s.a
      or (c.remoteT and c.remoteT[s.pid])~=s.remote then D.add("build","print_expired");self.pending[net]=nil;return end
  local v,t=observed(self,net,now)
  if not v then D.add("build","print_unseen");self.pending[net]=nil;return end
  -- If proximity deferred a correction, never carry it to a replacement
  -- parent, mesh or child with a recycled persistent ID.
  if s.up and (s.up~=id(t.up) or s.part~=id(t.part) or s.frame~=id(t.frame)
      or s.root~=id(t.root) or s.actor~=id(t.a)) then
    D.event("build","print_changed",D.ref(net))
    self.pending[net]=nil;return
  end
  s.up,s.part,s.frame,s.root,s.actor=id(t.up),id(t.part),id(t.frame),id(t.root),id(t.a)
  if s.mark~=t.mark or t.mark and (s.via or t.via or not beside(v) or distance(v,s.v)>70^2)
     or s.owner~=t.owner or s.k~=t.k or distance(v,s.v)>700^2
      or close(v,s.v) or self.failed[net]==(s.mark or true) then
    if s.owner~=t.owner or s.k~=t.k then D.add("build","print_mismatch")
    else D.add("build","print_skip") end
    self.pending[net]=nil;return
  end
  if (t.via or s.via) and (not beside(v) or not beside(s.v) or t.via=="hull" and s.via=="hull") then
    D.add("build","print_route")
    self.pending[net]=nil;return
  end
  local goal=s.v
  if t.via then goal=convert(t.frame,t.part,s.v) end
  if not goal or not allowed(goal) then D.add("build","print_goal");self.pending[net]=nil;return end
  -- The same station can block TeleportTo for an adjustment of just a few
  -- centimetres. Allow its checked retry for a small, confirmed direct rest.
  t.mixed=t.via or s.via or (t.mark and distance(v,s.v)>25^2)
  local done=place(self,t,t.before,goal)
  if done==nil then D.add("build","print_deferred");return end
  self.pending[net]=nil
  if done then D.event("build","print_verified",D.ref(net));self.log("printer6 verified output on matching fabricator")
  else self.failed[net]=s.mark or true end
end
function M:tick(now,epoch,world)
  local wid=id(world)
  if not self.core.connected or not wid then epoch=nil end
  if epoch~=self.epoch or wid~=self.wid then reset(self,epoch,wid) end
  if not epoch or now<self.at then return end
  self.at=now+.2
  local isHost=self.core.tag=="H"
  local queue=isHost and self.core.spawned or self.pending
  local keys={}
  for k in pairs(queue)do
    if validKey(k) and self.core.spawned[k] then keys[#keys+1]=k
    elseif not isHost then self.pending[k]=nil end
  end
  if isHost then
    for k in pairs(self.sent)do if not self.core.spawned[k] then self.sent[k]=nil end end
  end
  -- Round robin also on guests so a player standing next to one stack
  -- cannot starve every later record during the proximity grace period.
  if #keys>8 then table.sort(keys) end
  for _=1,math.min(8,#keys)do
    self.cursor=self.cursor%#keys+1
    local k=keys[self.cursor]
    local ok,err=pcall(isHost and host or guest,self,now,k)
    if not ok then
      D.add("build","print_error")
      self.pending[k]=nil
      if isHost then self.sent[k]={at=now+1.15} end
      if now>=self.warnAt then
        self.warnAt=now+10
        self.log("printer6 observation skipped "..tostring(err):sub(1,130))
      end
    end
  end
end
return M

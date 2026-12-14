-- The runner supplies the same controlled fixtures as printer_mount_spec.
local Core=require('sync_core')
local Build=require('build_view')
local Rot=require('rot')
local function run(mode,stacked)
  local t,c,w,a,m,sys,root
  if stacked then t,c,w,a,m,sys,root=rig("H","box")
  else t,c,w,a,m,sys,root=make("H",false) end
  local parent=a.mesh
  local pid="-98"
  local now=10
  local function clock()return now end
  local os={clock=clock}
  local function ok(o)return o and o:IsValid() end
  local function dying(o)return o:IsActorBeingDestroyed() end
  local function none()return "None" end
  local function onBoard()return nil end
  local function try(fn,...)
    local ok,a,b=pcall(fn,...)
    assert(ok,a)
    return a,b
  end
  local api={now=clock}
  local held={}
  local byAddr={[a:GetAddress()]={pid=pid}}
  local core=Core.new(api,"H")
  core.connected=true
  for _,key in ipairs({"items","spawned","l2n","n2l"}) do core[key]=c[key] end
  t.core=core
  if mode=="base-held" then core.held="-7"
  elseif mode=="base-unbound" then core.n2l["H-7"]=nil
  elseif mode=="base-remote" then core.remoteT={["-7"]=now}
  elseif mode=="base-gone" then core.tomb["H-7"]=true
  elseif mode=="base-wrong-mesh" then parent.label="Other"
  elseif mode=="base-wrong-frame" then m.owner.SM_Fabricator_Exterior=object(m.label,w,m.owner) end
  core.build={b=Build.new({world=fixed(w),subsystem=fixed(sys),static=fixed(false),log=function()end,
         stacked=function(o,key)return t:canLiftStack(o,key,now) end,
         core=core,kind=fixed({item=true}),id=fixed(pid)})}
  function a:K2_GetActorRotation()return root.RelativeRotation end
  function a:K2_GetComponentsByClass()return {} end
  function a:K2_SetActorRotation()end
  function root:IsA()return true end
  function root:IsGravityEnabled()return true end
  function root:SetEnableGravity(v)self.g=v end
  function root:WakeRigidBody()end
  function root:SetPhysicsLinearVelocity()end
  function root:SetPhysicsAngularVelocityInDegrees()end
  -- Insert the exact movement adapter here.
  local guest=Core.new({now=clock,send=function(s)core:receive(s)end},"C")
  guest.connected=true
  guest.l2n["-88"]=net
  local r={x=550,y=0,z=0,p=0,w=0,r=0,binding="L"}
  if mode~="release-only" then
    guest.held="-88";guest.cargo:grab(guest,"-88",now)
    guest.cargo:transmit(guest,"-88",r,now)
  end
  if mode=="stale" then now=now+.65 end
  if mode=="disconnect" then held={};core.cargo:offline() end
  if mode=="separate" then moveHeld(now);now=now+.05 end
  if mode=="local" then core.held=pid end
  if mode=="drift" then
    guest.held=nil;guest.cargo.localUntil["-88"]=nil
    guest.cargo:transmit(guest,"-88",r,now+.3)
  elseif mode=="snapshot" then
    core.tag="C"
    core:receive("M\t"..net.."\t550\t0\t0\t0\t0\t0\t\t0\tsnapshot\tL")
  elseif mode~="held-only" and mode~="local" and mode~="snapshot" then
    guest.held=nil
    if mode=="release-only" then guest.cargo:grab(guest,"-88",now) end
    guest.cargo:transmit(guest,"-88",r,now)
    if mode=="multi" then
      guest.cargo:transmit(guest,"-88",r,now+.1)
      guest.cargo:transmit(guest,"-88",r,now+.2)
    end
  end
  moveHeld(now)
  if mode=="same-tick" or mode=="release-only" then
    for i=1,10 do
      now=now+.1
      guest.cargo:transmit(guest,"-88",r,now)
      moveHeld(now)
    end
  end
  local can=mode=="held-only" or mode=="separate" or mode=="same-tick" or mode=="multi"
  assert((sys.detached or 0)==(can and 1 or 0) and (a.mesh==nil)==can,mode)
  if mode=="same-tick" or mode=="multi" then
    local remote,localGrip=assert(core.cargo.grips[pid]),assert(guest.cargo.grips["-88"])
    assert(remote.mark=="C1" and remote.mark==localGrip.mark and remote.done and localGrip.done)
    guest.held="-88";guest.cargo:grab(guest,"-88",now+.65)
    guest.cargo:transmit(guest,"-88",r,now+.65)
    assert(core.cargo.grips[pid].mark=="C2" and not core.cargo.grips[pid].done)
    core.cargo:offline()
    assert(not core.cargo.grips[pid])
  elseif mode=="release-only" or mode=="snapshot" then
    local g=core.cargo.grips[pid]
    assert(not g or not g.done)
  end
  if not can then assert(a.mesh==parent,mode) end
  if stacked then assert(parent:GetAttachParent()==m and c.items["-7"]:GetAttachParentActor()==m.owner,mode) end
end
for _,mode in ipairs({"held-only","separate","same-tick","multi","release-only","local","stale","snapshot","drift","disconnect"})do
  run(mode,false)
  run(mode,true)
end
for _,mode in ipairs({"base-held","base-unbound","base-remote","base-gone","base-wrong-mesh","base-wrong-frame"})do
  run(mode,true)
end

print("PASS direct and stacked output grabs, coalesced releases, base identity and activity guards")

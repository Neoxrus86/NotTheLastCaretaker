-- UE4SS adapter for finished modules. Work on the game thread only.
-- Do not queue recipes, consume materials, clone inventories or edit source actors.
local Protocol = require("build_sync")
local M = {}
local function valid(a) return a and a:IsValid() end
local function addr(a) if valid(a) then return a:GetAddress() end end
local function name(a) return a:GetFName():ToString() end
local function className(a) return name(a:GetClass()) end
local function live(a,w)
  if not valid(a) or not valid(w) or a:IsActorBeingDestroyed() then return false end
  local n=name(a)
  return not n:find("Default__",1,true) and not n:find("_GEN_VARIABLE",1,true)
    and addr(a:GetWorld())==addr(w)
end
local function d2(a,r)
  local l=a:K2_GetActorLocation()
  return (l.X-r.x)^2+(l.Y-r.y)^2+(l.Z-r.z)^2
end
local function convert(s)
  if type(s)=="userdata" then
    local k=s:type()
    if k=="RemoteUnrealParam" or k=="LocalUnrealParam" then return s:get() end
  end
  return s
end
-- Boat registry is indexed by class. It alone cannot establish uniqueness.
local function vessel(o,key,mount)
  local unique,seen=nil,{}
  for _,a in pairs(FindAllOf("VoyageBoatPawn") or {}) do
    if live(a,o.world()) and className(a)==key and not seen[addr(a)] then
      if unique then return nil,"conflict" end
      unique=a
      seen[addr(a)]=true
    end
  end
  local pose=o.boat(key)
  if not unique or not pose or addr(pose.a)~=addr(unique) then return end
  if not mount then return unique end
  local root=unique:K2_GetRootComponent()
  if not valid(root) or name(root)~="VehicleMesh" then return end
  local primitive=StaticFindObject("/Script/Engine.PrimitiveComponent")
  if not valid(primitive) then return end
  local components=unique:K2_GetComponentsByClass(primitive)
  if not components or #components>512 then return end
  local mesh,num=nil,0
  for i=1,#components do
    local p=convert(components[i])
    if not valid(p) then return end
    if name(p)=="VehicleMesh" then mesh,num=p,num+1 end
  end
  if num~=1 or addr(mesh)~=addr(root) or addr(mesh:GetOwner())~=addr(unique) then
    return nil,"conflict"
  end
  return unique,mesh
end
local function parentIs(a,boat,mesh)
  local root=a:K2_GetRootComponent()
  return valid(root) and addr(a:GetAttachParentActor())==addr(boat)
     and addr(root:GetAttachParent())==addr(mesh)
end
local function supported(o,a)
  local c=className(a)
  if not Protocol.allowed(o.path(a:GetClass()),c) then return false end
  local k=o.kind(a)
  return (k.module or k.box) and not (k.switch or k.door or k.item or k.npc or k.boat or k.cable)
end
function M.new(o)
  local b={born={}}
  local function remember(a)
    if not live(a,o.world()) or not Protocol.allowed(o.path(a:GetClass()),className(a)) then return end
    local now=os.clock()
    for k,m in pairs(b.born) do if now-m.t>3 then b.born[k]=nil end end
    b.born[addr(a)]={t=now,c=className(a)}
    o.log("build4 native result "..className(a))
  end
  b.result=remember
  function b.notice(a)
    if live(a,o.world()) and className(a)=="BP_Location_Fabricator_C" then
      local l=a:K2_GetActorLocation()
      b.recent={t=os.clock(),x=l.X,y=l.Y,z=l.Z}
    end
  end
  function b.eligible(a,root,physical)
    if not live(a,o.world()) or not valid(root) then return false end
    if not supported(o,a) then return false end
    local m=b.born[addr(a)]
    local witness=m and os.clock()-m.t<=3 and m.c==className(a)
    -- Prior physical module detection is preserved. A non-physical result
    -- additionally needs native provenance, not a timer or class name alone.
    if witness or physical then return true end
    if b.recent and os.clock()-b.recent.t<2 and d2(a,b.recent)<=180^2 then
      return a:ActorHasTag(FName("Fabricated")) and a:ActorHasTag(FName("PersistentRuntimeSpawned"))
    end
    return false
  end
  function b.describe(a)
    if not live(a,o.world()) or not supported(o,a) or o.static(a) then return end
    local r=o.core.api.pose(a)
    if not r then return end
    r.class=o.path(a:GetClass())
    local up=a:GetAttachParentActor()
    if valid(up) then
      if not r.f or className(up)~=r.f then return end
      local boat,mesh=vessel(o,r.f,true)
      if not boat or not parentIs(a,boat,mesh) then return end
      r.mount="V"
    elseif r.f and not vessel(o,r.f,false) then return end
    r.source=o.id(a)
    return r
  end
  function b.matches(a,key,c,side,id)
    if not live(a,o.world()) or not supported(o,a) or className(a)~=c or o.static(a) then return false end
    if side then return o.key(a)==key end
    return not o.key(a) and o.id(a)==id
  end
  function b.prepare(key,r)
    if not valid(o.world()) or not valid(o.subsystem()) then return end
    if o.core.movers[key] then return nil,"conflict" end
    local ticket={}
    if r.f then
      local boat,mesh=vessel(o,r.f,r.mount=="V")
      if not boat then return nil,mesh end
      ticket.boat,ticket.mesh=boat,mesh
    end
    -- A host snapshot can arrive after its updated world was loaded as a new
    -- guest save. Treat the native slot as a conflict, never adopt or erase it.
    if r.source~="" and r.source and o.core.movers[r.source..":"..r.name] then
      return nil,"conflict"
    end
    -- Existing, local simultaneous and remotely created modules all count.
    for _,a in pairs(o.core.movers) do
      if live(a,o.world()) and className(a)==r.name and d2(a,r)<35^2 then return nil,"conflict" end
    end
    local cls=o.asset(r.class)
    if not valid(cls) then return end
    if o.path(cls)~=r.class or name(cls)~=r.name then return nil,"unsupported" end
    -- Include native results still waiting for their persistent id.
    for _,a in pairs(FindAllOf(r.name) or {}) do
      if live(a,o.world()) and className(a)==r.name and d2(a,r)<35^2 then return nil,"conflict" end
    end
    ticket.cls=cls
    return ticket
  end
  function b.create(key,r,ticket)
    local world,sub=o.world(),o.subsystem()
    if not valid(world) or not valid(sub) or not valid(ticket.cls) then return end
    if ticket.boat then
      local boat,mesh=vessel(o,r.f,r.mount=="V")
      if not boat or addr(boat)~=addr(ticket.boat) or addr(mesh)~=addr(ticket.mesh) then return end
    end
    -- No retry past this point. SpawnActor may have committed even on error.
    local a=world:SpawnActor(ticket.cls,{X=r.x,Y=r.y,Z=r.z},o.rotate(r.p,r.w,r.r))
    if not valid(a) or o.known(a) or addr(a:GetClass())~=addr(ticket.cls) then return end
    local created=addr(a)
    local ok,registered=pcall(function()
      if not live(a,world) or not supported(o,a) or d2(a,r)>70^2 then return false end
      o.mark(a,key)
      if r.mount=="V" then
        if not live(ticket.boat,world) or not valid(ticket.mesh)
           or addr(ticket.mesh:GetOwner())~=addr(ticket.boat) then return false end
        if valid(a:GetAttachParentActor()) then return false end
        if sub:AttachActor(a,ticket.mesh,false,true)~=true then return false end
        if not parentIs(a,ticket.boat,ticket.mesh) or d2(a,r)>70^2 then return false end
      end
      o.register(a,false)
      return o.core.movers[key]==a and o.key(a)==key
    end)
    if ok and registered then return a end
    -- Roll back this exact new body only. Never use proximity to choose a victim.
    if valid(a) and addr(a)==created and addr(a:GetClass())==addr(ticket.cls) then
      o.block(a,key)
      if live(a,world) then sub:DestroyActor(a,0.0) end
      o.log("build4 rejected new body, requested rollback "..r.name)
    end
  end
  return b
end
return M

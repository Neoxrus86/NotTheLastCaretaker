-- Read-only event bridge. Native post hooks receive the return value
-- immediately after context. Capture the inputs in pre, keep only scalar
-- values and Lua state, and never replay a native inventory operation.
local D=require("coop_diag")
local O={}
local function observed(n)
  return type(n)=="number" and n>=0 and n<=2147483647 and math.tointeger(n) or -1
end
local function interrupt(r,reason)
  local t=r.drop
  if t and t.diagBatch and not t.diagDiscard then
    D.event("recycle","out_discard",D.ref(t.key),t.diagBatch,reason,observed(t.count),-1,-1)
  end
  r.drop=nil
end
local function addr(a)if a and a:IsValid() then return a:GetAddress() end end
local function name(a)return a:GetFName():ToString()end
local function owner(r,component,field)
  if not addr(component) then return end
  local a=component:GetOwner()
  local actor=addr(a)
  if not actor then return end
  local reg=r.api.registered(actor)
  if not reg or not reg.mover or not r.bindings[reg] or addr(r.api.machine(reg.mover))~=actor
      or addr(a[field])~=addr(component) then return end
  return reg
end
local function removing(r,ctx,item,quantity)
  local inv=ctx:get()
  if not addr(inv) or name(inv)~="OutputInventoryNew" then return end
  local reg=owner(r,inv,"OutputInventoryNew")
  if not reg then return end
  local n=quantity:get()
  local asset=item:get()
  if type(n)~="number" or n%1~=0 or n<1 or n>9999 or not addr(asset) then
    D.event("recycle","out_debit_refused",D.ref(reg.mover),0,observed(n),-1,1)
    interrupt(r,13)
    r:notice("release not attributed, inventory debit unverified")
    return
  end
  return {reg=reg,inv=addr(inv),path=r.api.path(asset),n=math.tointeger(n)}
end
local function removed(r,t,ctx,result)
  local same=addr(ctx:get())==t.inv
  local actual
  if same then actual=result:get() end
  if not same or actual~=t.n then
    D.event("recycle","out_debit_refused",D.ref(t.reg.mover),type(t.path)=="string" and D.item(t.path) or 0,
      t.n,observed(actual),same and 3 or 2)
    interrupt(r,14)
    r:notice("release not attributed, inventory debit unverified")
    return
  end
  r:removed(t.reg,t.path,t.n,r.c.api.now())
end
local function spawning(r,_,where,_,_,data)
  local drop=r.drop
  if not drop or drop.ambiguous then return end
  local w=addr(where:get())
  local same=w and w==r.api.world()
  local n
  if same then n=data:get().ItemCount end
  if not same or n~=drop.count then
    D.event("recycle","out_spawn_refused",D.ref(drop.key),drop.diagBatch or 0,same and 2 or 1,
      drop.count,observed(n))
    drop.ambiguous=true
    r:notice("release not attributed, spawned quantity unverified")
    return
  end
  return drop
end
local function spawned(r,drop,_,result)
  if drop~=r.drop or drop.ambiguous then return end
  local list=result:get()
  if not list or #list<1 or #list>8 then
    D.event("recycle","out_spawn_refused",D.ref(drop.key),drop.diagBatch or 0,3,drop.count,-1)
    drop.ambiguous=true
    r:notice("release not attributed, spawned count unverified")
    return
  end
  local bodies={}
  for i=1,#list do
    local a=list[i]
    if type(a)=="userdata" and (a:type()=="RemoteUnrealParam" or a:type()=="LocalUnrealParam") then a=a:get() end
    local entry=addr(a) and r.api.body(a)
    if not entry then
      D.event("recycle","out_spawn_refused",D.ref(drop.key),drop.diagBatch or 0,4,drop.count,i)
      drop.ambiguous=true
      r:notice("release not attributed, spawned identity unverified")
      return
    end
    bodies[i]=entry
  end
  r:produced(bodies,r.c.api.now())
end
function O.drop(r,ctx)
  if not r.drop then return end
  local reg=owner(r,ctx:get(),"BP_Physical_Inventory_Output")
  r:dropped(reg,r.c.api.now())
end
function O.install(current,log)
  local function run(f,r,...)
    local pass,value=pcall(f,r,...)
    if pass then return value end
    D.add("recycle","out_error")
    interrupt(r,15)
    if not r.warned then
      log("recycler7 output observer unavailable, no machine attribution")
      r.warned=true
    end
  end
  local function native(path,pre,post)
    local depth,stack=0,{}
    local function before(...)
      depth=depth+1
      local r=current()
      if not r then return end
      if depth>8 then D.add("recycle","out_error");interrupt(r,16);return end
      local entry=run(pre,r,...)
      if entry then stack[depth]={r,entry} end
    end
    local function after(ctx,result)
      if depth<=0 then return end
      local entry=stack[depth]
      stack[depth]=nil
      depth=depth-1
      if entry and entry[1]==current() then run(post,entry[1],entry[2],ctx,result) end
    end
    local ok,b,c=pcall(RegisterHook,path,before,after)
    return ok and type(b)=="number" and b>0 and type(c)=="number" and c>0
  end
  local path="/Game/Blueprints/Fabrication/BP_Physical_Inventory_Output.BP_Physical_Inventory_Output_C:DropItem"
  local ok,a,b=pcall(RegisterHook,path,function(ctx)
    local r=current()
    if r then run(O.drop,r,ctx) end
  end)
  return ok and (type(a)=="number" and a>0 or type(b)=="number" and b>0)
    and native("/Script/Voyage.VoyageMiscBlueprintFunctionLibrary:SpawnActorForItem",spawning,spawned)
    and native("/Script/Voyage.VoyageBaseInventoryComponent:RemoveItem",removing,removed)
end
return O

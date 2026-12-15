-- Optional evidence for retrying the host's existing D after a late hand
-- release. This observer never removes an actor or touches an inventory.
local Runtime=require("runtime_actor")
local I={}
local EARLY,GROWTH,TTL=.16,.4,1.8
local function address(a)if a and a:IsValid() then return a:GetAddress() end end
local function valid(r,t,now)
  return t and r.c.tag=="H" and t.world==r.api.room() and now>=t.at and now<=t.at+TTL
    and r.bindings[t.reg] and t.reg.mover==t.key and address(r.api.machine(t.key))==t.machine
end
local function get(r,ctx)
  if r.c.tag~="H" or not r.c.connected or not r.api.room() then return end
  local a=ctx:get()
  local addr=address(a)
  local reg=addr and r.api.registered(addr)
  if reg and reg.mover and r.bindings[reg] and address(r.api.machine(reg.mover))==addr then return reg,a end
end
local function full(a,t)
  local inv=a.HiddenPhysicalRecycleInventory
  if not t.inv or address(inv)~=t.inv then return end
  local slots,n=inv:GetNumOccupiedSlots(),inv:GetTotalNumItems()
  return slots>0 and slots<=n and n<=9999
end
local function candidate(r,ctx,asset,actor,amount,can,_,item,remainder)
  local reg,a=get(r,ctx)
  if not reg or not actor then return end
  local h=actor:get()
  local addr=address(h)
  if not addr or can:get()~=true then return end
  local now=r.c.api.now()
  local old=r.intake[reg]
  if old and now>=old.at and now<=old.at+GROWTH then
    -- Two possible contributors make a later inventory increase ambiguous.
    r.intake[reg]={at=now}
    return
  end
  local inv=a.HiddenPhysicalRecycleInventory
  if amount:get()~=0 or remainder:get()~=0 or not address(asset:get())
      or address(asset:get())~=address(item:get())
      or inv:GetNumOccupiedSlots()~=0 or inv:GetTotalNumItems()~=0 then return end
  local body=r.api.body(h)
  if not body or body.count~=1 or body.addr~=addr or not Runtime.data(body.path)
      or body.path~=r.api.path(asset:get()) then return end
  local pid=body.pid
  local source=r.api.registered(addr)
  if not source or source.pid~=pid or address(r.c.items[pid])~=addr
      or not r.c.api.itemCurrent or not r.c.api.itemCurrent(h,pid) then return end
  local id=r.c:net(pid)
  if not id or r.c.tomb[id] or r.c.newQ[pid] or r.c.endQ[pid] then return end
  r.intake[reg]={reg=reg,key=reg.mover,machine=address(a),inv=address(inv),at=now,world=r.api.room(),
    pid=pid,addr=addr,id=id}
end
local function overlap(r,ctx,actor)
  local reg=get(r,ctx)
  local t=reg and r.intake[reg]
  if not t or not t.pid or t.overlap or not actor then return end
  local now=r.c.api.now()
  local addr=address(actor:get())
  if now<=t.at+EARLY and addr==t.addr and valid(r,t,now) then t.overlap=true end
end
-- EndPlay can be delivered before the Blueprint overlap callback returns.
-- Match it by the still-owned local actor, never by the dropped position.
function I.ticket(r,pid,h,id,mark)
  if not h or type(mark)~="string" or #mark>10 or not mark:match("^[CH][1-9]%d*$")
      or not rawequal(h,r.c.items[pid]) then return end
  local now=r.c.api.now()
  local candidate
  for _,t in pairs(r.intake) do
    if t.pid==pid and now<=t.at+EARLY then
      -- Never pick a machine by iteration order when volumes overlap.
      if candidate or t.id~=id or t.ticket or address(h)~=t.addr or not valid(r,t,now) then return end
      candidate=t
    end
  end
  if not candidate then return end
  r.serial=(r.serial or 0)+1
  candidate.mark,candidate.ticket=mark,r.serial
  return candidate.ticket
end
function I.tick(r,now)
  for reg,t in pairs(r.intake) do
    if not t.pid then
      if now>t.at+GROWTH or now<t.at then r.intake[reg]=nil end
    elseif not valid(r,t,now) or now>t.at+EARLY and not (t.overlap and t.ticket)
        or now>t.at+GROWTH and not t.grew then
      r.intake[reg]=nil
    elseif t.overlap and t.ticket and not t.grew and not r.c.items[t.pid] then
      t.grew=full(r.c.movers[t.key],t)
    end
  end
end
function I.consumed(r,pid,id,mark,ticket)
  if type(ticket)~="number" or r.c.items[pid] then return end
  local now=r.c.api.now()
  for reg,t in pairs(r.intake) do
    if t.ticket==ticket then
      r.intake[reg]=nil
      if t.pid==pid and t.id==id and t.mark==mark and t.grew and t.overlap and valid(r,t,now) then
        r.c.api.log("recycler7 host physical intake verified")
        return true
      end
      return
    end
  end
end
function I.install(current)
  local function watch(path,handler)
    local ok,b,c=pcall(RegisterHook,path,function(...)
      local r=current()
      if r and not pcall(handler,r,...) then
        r.intake={}
        r:notice("input observer unavailable, no delayed removal")
      end
    end)
    return ok and (type(b)=="number" and b>0 or type(c)=="number" and c>0)
  end
  local dir="/Game/Blueprints/Modules/Utility/"
  return watch(dir.."BP_Module_Recycler.BP_Module_Recycler_C:CanRecycleItem",candidate)
    and watch(dir.."BP_Module_MasterRecycler.BP_Module_MasterRecycler_C:OnActorOverlapWithBox",overlap)
end
return I

-- Optional evidence for retrying the host's existing D after a late hand
-- release. This observer never removes an actor or touches an inventory.
local Runtime=require("runtime_actor")
local D=require("coop_diag")
local I={}
local EARLY,GROWTH,TTL=.16,.4,1.8
-- An input is a physical actor. Hidden inventory units are a separate
-- observation, never an inferred recipe or a count of accepted actors.
local function lost(t,reason)
  D.event("recycle","in_lost",D.ref(t.id),D.ref(t.pid),D.ref(t.key),D.ref(t.mark),
    D.ref(t.ticket),reason,t.overlap and 1 or 0,t.grew and 1 or 0)
end
function I.abandoned(entries,reason)
  if type(entries)~="table" then return end
  for _,t in pairs(entries) do if type(t)=="table" and t.pid then lost(t,reason) end end
end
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
  local ready=slots>0 and slots<=n and n<=9999
  if ready then
    local units=math.tointeger(n)
    D.event("recycle","in_buffer",D.ref(t.id),D.ref(t.pid),D.ref(t.key),D.ref(t.mark),
      D.ref(t.ticket),math.tointeger(slots) or -1,units or -1)
    if units then D.sample("recycle","hidden_units",units) end
  end
  return ready
end
local function candidate(r,ctx,asset,actor,amount,can,_,item,remainder)
  local reg,a=get(r,ctx)
  if not reg or not actor then return end
  local h=actor:get()
  local addr=address(h)
  if not addr then return end
  if can:get()~=true then D.add("recycle","in_cannot");return end
  local now=r.c.api.now()
  local old=r.intake[reg]
  if old and now>=old.at and now<=old.at+GROWTH then
    -- Two possible contributors make a later inventory increase ambiguous.
    if old.pid then lost(old,1) end
    D.add("recycle","in_competing")
    r.intake[reg]={at=now}
    return
  end
  local inv=a.HiddenPhysicalRecycleInventory
  if amount:get()~=0 or remainder:get()~=0 or not address(asset:get())
      or address(asset:get())~=address(item:get()) then D.add("recycle","in_asset");return end
  if inv:GetNumOccupiedSlots()~=0 or inv:GetTotalNumItems()~=0 then D.add("recycle","in_busy");return end
  local body=r.api.body(h)
  if not body or body.count~=1 or body.addr~=addr or not Runtime.data(body.path)
      or body.path~=r.api.path(asset:get()) then D.add("recycle","in_body");return end
  local pid=body.pid
  local source=r.api.registered(addr)
  if not source or source.pid~=pid or address(r.c.items[pid])~=addr
      or not r.c.api.itemCurrent or not r.c.api.itemCurrent(h,pid) then D.add("recycle","in_stale");return end
  local id=r.c:net(pid)
  if not id or r.c.tomb[id] or r.c.newQ[pid] or r.c.endQ[pid] then D.add("recycle","in_stale");return end
  r.intake[reg]={reg=reg,key=reg.mover,machine=address(a),inv=address(inv),at=now,world=r.api.room(),
    pid=pid,addr=addr,id=id}
  if old and old.pid then lost(old,2) end
  D.event("recycle","in_candidate",D.ref(id),D.ref(pid),D.ref(reg.mover),D.item(body.path),math.tointeger(body.count))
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
      if candidate or t.id~=id or t.ticket or address(h)~=t.addr or not valid(r,t,now) then
        D.add("recycle","in_ticket_miss")
        D.event("recycle","in_ticket_refused",D.ref(t.id),D.ref(pid),D.ref(t.key),D.ref(mark),
          candidate and 1 or t.id~=id and 2 or t.ticket and 3 or 4)
        return
      end
      candidate=t
    end
  end
  if not candidate then return end
  r.serial=(r.serial or 0)+1
  candidate.mark,candidate.ticket=mark,r.serial
  D.event("recycle","in_ticket",D.ref(id),D.ref(pid),D.ref(candidate.key),D.ref(mark),
    D.ref(candidate.ticket),candidate.overlap and 1 or 0)
  return candidate.ticket
end
function I.tick(r,now)
  for reg,t in pairs(r.intake) do
    if not t.pid then
      if now>t.at+GROWTH or now<t.at then r.intake[reg]=nil end
    elseif not valid(r,t,now) then
      lost(t,(now<t.at or now>t.at+TTL) and 3 or 6)
      r.intake[reg]=nil
    elseif now>t.at+EARLY and not (t.overlap and t.ticket) then
      lost(t,4)
      r.intake[reg]=nil
    elseif now>t.at+GROWTH and not t.grew then
      lost(t,5)
      r.intake[reg]=nil
    elseif t.overlap and t.ticket and not t.grew and not r.c.items[t.pid] then
      t.grew=full(r.c.movers[t.key],t)
    end
  end
end
function I.consumed(r,pid,id,mark,ticket)
  if type(ticket)~="number" then return end
  if r.c.items[pid] then D.add("recycle","in_ticket_miss");return end
  local now=r.c.api.now()
  for reg,t in pairs(r.intake) do
    if t.ticket==ticket then
      r.intake[reg]=nil
      if t.pid==pid and t.id==id and t.mark==mark and t.grew and t.overlap and valid(r,t,now) then
        D.event("recycle","in_confirm",D.ref(id),D.ref(pid),D.ref(t.key),D.ref(mark),D.ref(ticket))
        D.sample("recycle","in_ms",math.floor((now-t.at)*1000+.5))
        r.c.api.log("recycler7 host physical intake verified")
        return true
      end
      lost(t,(t.pid~=pid or t.id~=id or t.mark~=mark) and 7
        or not t.grew and 12 or not t.overlap and 13 or 14)
      return
    end
  end
  D.add("recycle","in_ticket_miss")
end
function I.install(current)
  local function watch(path,handler)
    local ok,b,c=pcall(RegisterHook,path,function(...)
      local r=current()
      if r and not pcall(handler,r,...) then
        D.add("recycle","in_error")
        I.abandoned(r.intake,10)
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

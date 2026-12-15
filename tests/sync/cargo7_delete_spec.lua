-- Two Lua cores and the actual item protocol. The Unreal side is a
-- deterministic fixture. Positions below are observations of calls into
-- the movement adapter, not an assertion about Unreal rigid-body physics.
local Core,Runtime,Cargo=require("sync_core"),require("runtime_actor"),require("cargo")
local world=("17ae"):rep(8)
local mesh="/Game/Blueprints/BP_DynamicMeshActor.BP_DynamicMeshActor_C"
local function path(name)return "/Game/Data/Assets/Loot/New/Metal/"..name.."."..name end
local iron=path("DA_Material_Iron")
local tire=path("DA_ItemLoot_TireA")
local trash=path("DA_ItemLoot_Trash_SUModule_Furnace")
local function pid(n)return tostring(math.mininteger+n) end
local function target(x)return {x=x,y=10,z=300,p=0,w=35,r=0,binding="L"} end
local function describe(a)
  if a.unreadable then return end
  local r=target(a.x)
  r.class,r.items,r.flags=a.kind or mesh,a.content or a.label.."="..(a.n or 1),a.flags
  return r
end
local function side(tag)
  local s={t=0,w=world,wire={},logs={},reads=0,writes=0,born=0,dead=0,published=0,tag=tag}
  local c
  local api={now=function()return s.t end,send=function(line)s.wire[#s.wire+1]=line end,
    log=function(l)s.logs[#s.logs+1]=l end,cargoAllowed=Runtime.cargo,
    cargoWorld=function()if c.connected then return s.w end end,
    describe=function(a)s.reads=s.reads+1;return describe(a) end,
    label=function(a)return a.label end,
    canSpawn=function()return not s.far end,
    hand=function()end,
    grabbed=function()if s.hand then return s.hand.pid,s.hand end end,
    itemCurrent=function(a,k)return a and not a.gone and a.pid==k and a.w==s.w end,
    itemBasis=function(a,k)return a.basis or a.stable and "U"..a.stable end,
    itemPublished=function(k,a,id,d)
      assert(c.l2n[k]==id and c.n2l[id]==k and c.items[k]==a and d.items)
      s.published=s.published+1
    end,
    destroy=function(a)
      assert(a~=s.hand and not a.gone)
      s.dead=s.dead+1
      a.gone=true
      c:itemEnd(a.pid,0,a.label)
    end,
    spawn=function(r)
      s.born=s.born+1
      local k=s.collision or pid((tag=="H" and 20000 or 30000)+s.born)
      local a={pid=k,label=r.items[1].path,x=r.x,n=r.items[1].n,w=s.w}
      if s.uncertain then return end
      return k,a
    end,
    world=function(r)if not s.noFrame then return r end end,
    pose=function(a)
      local r=target(a.x)
      if a.deck then r.f="BP_Boat_Barge_C" end
      if a.weld then r.binding,r.weld="V",{p=-88,w=0,r=0} end
      return r
    end,
    move=function(a,r)
      assert(a~=s.hand,"write to occupied hand")
      assert(not a.gone and a.w==s.w)
      s.writes=s.writes+1
      a.x,a.last,a.calls=r.x,r,(a.calls or 0)+1
      if r.held then a.lifts=(a.lifts or 0)+1 end
      if r.deferred then a.early=(a.early or 0)+1 end
    end}
  c=Core.new(api,tag)
  c.connected=true
  s.c=c
  function s:add(k,x,label,fresh,stable,policy)
    local a={pid=k,x=x,label=label or tire,w=self.w,stable=stable or tostring(40000+(tonumber(k)-math.mininteger))}
    if fresh==nil then c:note(k) end
    c.cargo:stamp(c,k,a.stable)
    c:itemBegin(k,a,fresh,policy)
    return a
  end
  function s:deliver(dest,mask)
    local batch=self.wire
    self.wire={}
    for _,line in ipairs(batch) do
      if not mask or mask(line,dest,self) then dest.c:receive(line) end
    end
  end
  return s
end
local function pair()
  local h,g=side("H"),side("C")
  local t=0
  local function tick(n,mask,dt)
    for _=1,n or 1 do
      t=t+(dt or .06)
      h.t,g.t=t,t
      h.c:tick();g.c:tick()
      -- Both clients see their native hand before either delivery. Each
      -- round trip therefore requires at least one more frame.
      h:deliver(g,mask);g:deliver(h,mask)
    end
  end
  return h,g,tick
end
local function count(t)local i=0;for _ in pairs(t)do i=i+1 end;return i end
local function check(mark,pattern)return mark and mark:match(pattern) end
local keys={}
for n=1,12 do keys[n]=pid(n*13) end


-- EndPlay(0) is a destruction report. In particular, this fixture does
-- not establish whether anyone actually collected the item. Verify that
-- a conflict in availability is visible in the recipient's log
-- without giving the guest a snapshot or an extra right to delete.
local function flagged(s)
  local n=0
  for _,v in ipairs(s.logs)do
    if v:find("cargo7 delete unconfirmed",1,true) and v:find("Не подбирайте повторно",1,true) then n=n+1 end
  end
  return n
end
local function simulate(mode,kind,collector)
  local h,g,tick=pair()
  h.c.api.itemHeld=function(a)return a==h.hand end
  g.c.api.itemHeld=function(a)return a==g.hand end
  local key=keys[2]
  local id=kind=="saved" and key or kind..key
  if kind=="saved" then h:add(key,15,iron);g:add(key,15,iron)
  else
    local side=kind=="H" and h or g
    side:add(key,15,iron,true)
  end
  local deletes,received,snapshots,checks=0,0,0,0
  local function transport(line,to,from)
    if line:sub(1,2)=="Q\t" then
      if to==h then h.c:snapshot();snapshots=snapshots+1 end
      return false
    end
    if line:sub(1,2)=="D\t" then
      deletes=deletes+1
      if mode=="cut" and deletes==1 then return false end
      received=received+1
    end
    if line:sub(1,5)=="m7\tX\t" then
      assert(to==h and from==g)
      checks=checks+1
    end
    return true
  end
  tick(40,transport)
  local src=collector=="C" and g or h
  local dst=collector=="C" and h or g
  local mine,other=src.c.items[src.c:loc(id)],dst.c.items[dst.c:loc(id)]
  assert(mine and other and mine.label==iron and other.label==iron and not next(src.c.cargo.offers) and not next(dst.c.cargo.offers))
  if mode=="occupied" then dst.hand=other;tick(8,transport)end
  -- The actor disappeared. This is not itself a pickup receipt.
  mine.gone=true
  src.c:itemEnd(mine.pid,0,mine.label)
  assert(src.c.endQ[mine.pid],"unexpected blocked EndPlay")
  tick(9,transport)
  assert(src.c.tomb[id] and deletes==1)
  if mode=="cut" then
    h.c:setConnected(false);g.c:setConnected(false)
    h.c:setConnected(true);g.c:setConnected(true)
  end
  if mode=="occupied" then dst.hand=nil end
  tick(750,transport)
  local live=dst.c.items[dst.c:loc(id)]==other and not other.gone
  local staleProxy=live and not dst.c.tomb[id] and src.c.tomb[id] and true or false
  assert(snapshots==(mode=="cut" and 1 or 0))
  assert(checks==(mode=="cut" and collector=="C" and 1 or 0))
  if mode=="clean" or mode=="cut" and collector=="H" then
    assert(not staleProxy and dst.dead==1 and flagged(dst)==0 and received==1)
  else
    assert(staleProxy and dst.dead==0 and flagged(dst)==1 and deletes==1 and flagged(src)==0)
  end
end
for _,role in ipairs({"H","C"})do
  for _,kind in ipairs({"saved","H","C"})do
    for _,mode in ipairs({"clean","cut","occupied"})do simulate(mode,kind,role)end
  end
end
print("PASS 18 raw and both mapped D paths, clean, cut, held, warning without an extra delete")

-- No authority from X, an empty role, a reflected tomb, a reused slot,
-- queued shutdown, stream-out, mass unload, or a different session.
local function reconnect(s)
  s.c:setConnected(false)
  s.c:setConnected(true)
  s.wire={}
end
local function checks(s)
  s.t=s.t+.26
  s.c.cargo:retry(s.c,s.t)
  local n=0
  for _,v in ipairs(s.wire) do if v:sub(1,5)=="m7\tX\t" then n=n+1 end end
  s.wire={}
  return n
end
for _,mode in ipairs({"stream","travel","editor","quit","mass","quiet","duplicate","source","local-new",
    "reflected","world","expired","second-cut","stamp","busy-then-replaced","changed","fresh","lost-lease",
    "clean","first-cut"})do
  local g,k=side("C"),keys[1]
  local c=g.c
  local a=g:add(k,1,iron)
  local why=({stream=3,travel=1,editor=2,quit=4})[mode] or 0
  if mode=="quiet" then c.quietDestroy[k]=true end
  if mode=="lost-lease" then c.cargo.yielding[k]=true end
  if mode=="duplicate" then c.items[k]=nil end
  if mode=="reflected" then c:receive("D\t"..k.."\t"..iron.."\t"..c.cargo.identity[k]) end
  c:itemEnd(k,why,iron)
  if mode=="mass" then
    for i=1,25 do
      local j=pid(9000+i)
      g:add(j,1,iron);c:itemEnd(j,0,iron)
    end
  elseif mode=="source" then
    c.l2n[k],c.n2l["H"..k],c.spawned["H"..k]="H"..k,k,k
  elseif mode=="local-new" then g:add(k,1,iron)
  elseif mode=="stamp" then c.cargo.identity[k]="U321" end
  g.t=g.t+1
  c:flushItems(g.t)
  if why~=0 or mode=="mass" or mode=="quiet" or mode=="duplicate" or mode=="lost-lease"
      or mode=="source" or mode=="local-new" or mode=="stamp" or mode=="reflected" then
    assert(#g.wire==0 and (mode=="reflected" or not next(c.tomb)),mode)
  end
  if mode=="world" then g.w=("fe"):rep(16)
  elseif mode=="expired" then g.t=g.t+65
  elseif mode=="second-cut" then reconnect(g)
  elseif mode=="busy-then-replaced" then c.items[k]={w=g.w,pid=k,label=iron}
  elseif mode=="changed" then c.cargo.identity[k]="U327"
  elseif mode=="fresh" then g.c=Core.new(c.api,"C");g.c.connected=true end
  if mode~="clean" then reconnect(g) end
  assert(checks(g)==(mode=="first-cut" and 1 or 0),mode)
  assert(checks(g)==0 and not g.c.cargo.removal,mode)
end
print("PASS 20 refusal and expiry paths including unload, source, changed stamp, old epoch and replay")

for _,tag in ipairs({"H","C"})do
  local s,k=side(tag),keys[1]
  local a=s:add(k,10,iron)
  local c=s.c
  local x=table.concat({"m7","X",world,k,c.cargo.identity[k],iron},"\t")
  c:receive(x)
  assert(flagged(s)==0)
  reconnect(s)
  local stamp=c.cargo.identity[k]
  for _,l in ipairs({x.."\t",x:gsub(world,("aa"):rep(16)),x:gsub(stamp,"N"),x:gsub(stamp,"U01"),
    x:gsub("Iron","Brass"),x.."\r",x:sub(1,55)..string.rep("a",5000)})do c:receive(l) end
  assert(flagged(s)==0)
  for n=1,10000 do c:receive(x) end
  assert(flagged(s)==(tag=="H" and 1 or 0) and #s.logs<5 and #s.wire==0)
  assert(s.dead==0 and c.items[k]==a and not next(c.tomb) and not c.cargo.removal)
end
print("PASS 20,000 advisory frames never grant removal, queue, echo or force a grip")

-- Shutdown can stop the world tick before the half-second guard ends.
-- A guest's uncertain event must not destroy a later BeginPlay even if
-- the same visible type, slot, secondary ID and mapping all return.
for _,kind in ipairs({"saved","H","C"})do
  for _,mode in ipairs({"offline","across","twice","expired"})do
    local g,k=side("C"),keys[2]
    local c=g.c
    local a=g:add(k,10,iron)
    local id=kind=="saved" and k or kind..k
    if id~=k then c.l2n[k],c.n2l[id],c.spawned[id]=id,k,k end
    if mode=="offline" then c:setConnected(false) end
    a.gone=true
    c:itemEnd(k,0,iron)
    reconnect(g)
    if mode=="twice" then reconnect(g) end
    g.t=mode=="expired" and 90 or 4
    c:flushItems(g.t)
    assert(c.tomb[id] and c.tombIds[id].unverified and #g.wire==0)
    local b=g:add(k,10,iron,nil,a.stable)
    c:snapshot()
    assert(not b.gone and g.dead==0 and #g.wire==0 and checks(g)==0)
  end
end
print("PASS 12 guest events crossing a disconnect cannot delete a new registration or appear as a snapshot D")

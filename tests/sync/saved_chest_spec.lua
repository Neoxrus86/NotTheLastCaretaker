-- A host offers an already saved chest under its network key. Keep the
-- guest's observed delta across the old native key -> network key handoff.
local Core,Chests,Build,View,Saved=require("sync_core"),require("chests"),require("build_sync"),require("build_view"),require("restore_ids")
local cls="BP_Inventory_PlayerBox_Small_C"
local asset="/Game/Blueprints/Interactives/Containers/BP_Inventory_PlayerBox_Small."..cls
local id="-91"
local old=id..":"..cls
local function stock(n)
  return n>0 and {[0]={path="/Game/Items/Glass.Glass",n=n,flags=1,hex=""}} or {}
end
local function count(inv)
  local n=0
  for _,v in pairs(inv.stock)do n=n+v.n end
  return n
end
local function handle(n,label)
  local o={address=n}
  function o:IsValid()return true end
  function o:GetAddress()return self.address end
  function o:GetFName()return {ToString=function()return label end}end
  return o
end
FName=function(x)return x end
local function scene(key)
  local s={time=0,bag=4,queue={},logs={},spawns=0,undo=0}
  local w,sub,a,kind,pc=handle(1,"world"),handle(2,"subsystem"),handle(3,"saved"),handle(4,cls),handle(5,"pc")
  function a:IsActorBeingDestroyed()return false end
  function a:GetWorld()return w end
  function a:GetClass()return kind end
  function a:GetAttachParentActor()end
  function a:ActorHasTag(k)return k=="PersistentRuntimeSpawned"end
  function a:K2_GetActorLocation()return {X=10,Y=5,Z=1}end
  function sub:IsPersistentActor(o)return o==a end
  function sub:GetPersistentActorComponent(o)assert(o==a);return pc end
  function pc:GetOwner()return a end
  pc.PersistentUniqueIdRuntime,pc.RuntimeActorClass=tonumber(id),kind
  local reg={box=old,mover=old,keys={}}
  local modKey={}
  local function log(msg)s.logs[#s.logs+1]=msg end
  local function clock()return s.time end
  local function peer(host)
    local p={out={},slot={stock=stock(3),a=host and {} or a}}
    p.book=Chests.new({
      now=clock,log=log,cap=function()return 40 end,distance=function()return 200 end,
      read=function(h)return h.stock end,write=function(h,v)h.stock=v;return true end,
      send=function(...)
        local f={...}
        for j,t in ipairs(f)do f[j]=tostring(t)end
        p.out[#p.out+1]=f
      end,
      bag=function()return stock(s.bag)end,undo=function()s.undo=s.undo+1;return false end,
    })
    p.book:reset(host)
    p.book:add(host and key or old,p.slot)
    return p
  end
  local g,h=peer(false),peer(true)
  local c=Core.new({now=clock,log=log,canSpawn=function()return true end,
    send=function(line)s.queue[#s.queue+1]=line end},"C")
  c.connected=true;c:note(id);c:moverAdd(old,a)
  local adapter=View.new({core=c,world=function()return w end,subsystem=function()return sub end,
    static=function()return false end,kind=function()return {box=true}end,
    key=function(o)return modKey[o:GetAddress()]end,
    id=function(o)assert(o==a);return id end,path=function(o)assert(o==kind);return asset end,
    asset=function()s.spawns=s.spawns+1;error("must not create a second object")end,
    restore=function(actor,initial,k)
      return Saved.module(c,reg,actor,initial,k,g.book,{}, {},{},modKey,a:GetAddress())
    end,log=log})
  local build=Build.attach(c,adapter)
  local function flush(x,y)
    while #x.out>0 do y.book:receive(table.remove(x.out,1))end
  end
  function s:tick(dt)
    self.time=self.time+(dt or .24)
    build:tick(self.time)
    g.book:tick(self.time);h.book:tick(self.time)
    flush(g,h);flush(h,g)
  end
  function s:offer()
    build:receive(table.concat({"u",key,asset,10,5,1,0,0,0,"","",id},"\t"))
  end
  function s:finish(expected)
    for i=1,40 do
      if i%6==0 then self:offer() end
      self:tick()
    end
    local report=("host=%d guest=%d bag=%d total=%d linked=%s quiet=%s"):format(
      count(h.slot),count(g.slot),self.bag,count(h.slot)+self.bag,tostring(reg.box==key),tostring(g.book:quiet()))
    assert(not c.movers[old] and c.movers[key]==a and reg.box==key and s.spawns==0,report)
    assert(s.undo==0 and g.book:quiet() and count(g.slot)==expected and count(h.slot)==expected,report)
    assert(#s.queue>0 and s.queue[1]=="g\tA\t"..key)
  end
  s.core,s.g,s.h,s.build,s.actor,s.reg=c,g,h,build,a,reg
  s:tick(1.1)
  assert(g.book.boxes[old].initial and not g.book.boxes[old].base)
  return s
end
local failures,total=0,0
local function test(label,f)
  total=total+1
  local pass,why=pcall(f)
  if not pass then failures=failures+1;print("FAIL "..label.." "..tostring(why))end
end
for _,key in ipairs({"newH"..old,"newC-101:"..cls})do
  for _,mode in ipairs({"before-poll","observed","held","trail"})do
    for _,n in ipairs({-1,1})do
      test(key.." "..mode.." delta="..n,function()
        local s=scene(key)
        s.g.slot.stock=stock(3+n)
        s.bag=s.bag-n
        if mode~="before-poll" then s:tick()end
        if mode=="held" then s.core.held=old end
        if mode=="trail" then s.core.trail[old]=s.time+1 end
        s:offer();s:tick()
        s.core.held,s.core.trail[old]=nil,nil
        s:finish(3+n)
      end)
    end
  end
  test(key.." host added materials during guest withdrawal",function()
    local s=scene(key)
    s.g.slot.stock=stock(2);s.bag=5
    s.h.slot.stock=stock(6)
    s:offer();s:tick()
    s:finish(5)
  end)
  test(key.." simultaneous additions preserve totals",function()
    local s=scene(key)
    s.g.slot.stock=stock(4);s.bag=3
    s.h.slot.stock=stock(5)
    s:offer();s:tick()
    s:finish(6)
  end)
  test(key.." exhausted stock must block ambiguous withdrawal",function()
    local s=scene(key)
    s.g.slot.stock=stock(2);s.bag=5
    s.h.slot.stock=stock(0)
    s:offer()
    for i=1,8 do s:tick()end
    assert(s.g.book.boxes[key].blocked and not s.g.book:quiet() and count(s.h.slot)==0 and s.undo==0)
  end)
  test(key.." different host world remains fenced",function()
    local s=scene(key)
    local b=s.g.book.boxes[old]
    b.authority,b.rev,b.base="500-400-3",10,b.initial
    s.g.slot.stock=stock(2);s.bag=5
    s:offer()
    for i=1,8 do s:tick()end
    assert(s.g.book.boxes[key].blocked and not s.g.book:quiet() and count(s.h.slot)==3 and s.undo==0)
  end)
  for _,field in ipairs({"pending","pair","blocked","reloaded","creating","unreadable"})do
    test(key.." must not rekey a "..field.." chest",function()
      local s=scene(key)
      local c=s.g.book.boxes[old]
      c[field]=true
      if field=="unreadable" then c.reloaded=false end
      local restore=s.build.b
      local offer={name=cls,source=id,class=asset,mount="",x=10,y=5,z=1}
      local ticket=assert(restore.prepare(key,offer))
      assert(not restore.create(key,offer,ticket) and s.reg.box==old and s.g.book.boxes[old]==c and s.spawns==0)
    end)
  end
  test(key.." no rebind or fallback spawn after expiry",function()
    local s=scene(key)
    s.core.held=old
    s:offer();s:tick()
    s.core.held=nil;s:tick(80)
    assert(s.reg.box==old and not next(s.build.inbox) and s.spawns==0)
  end)
end
print(("Saved chest links %d/%d"):format(total-failures,total))
assert(failures==0)

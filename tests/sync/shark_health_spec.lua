-- Exercise real parsing, mutation and the authority boundary with synthetic
-- objects. Integration observations are documented in docs/sync.
local HP,M=require("shark_health"),require("mobs")
local cls="BP_NPC_Shark_C"
local key="-77:"..cls
local function obj(addr)
  return {GetAddress=function()return addr end,IsValid=function(t)return not t.invalid end}
end
local function ref(v) return {get=function()return v end,set=function(_,x)v=x end}end
local function side(host)
  local e={host=host,epoch="epoch",out={},count=0,logs={},writes=0}
  local w,p,a,u,ctl,comp=obj(1),obj(2),obj(3),obj(4),obj(5),obj(6)
  function p:GetWorld()return w end
  function p:IsAlive()return not self.dead end
  function p:GetController()return ctl end
  function p:K2_GetActorLocation()return {X=self.x or 0,Y=0,Z=0}end
  function ctl:IsLocalController()return true end
  function u:GetOwner()return a end
  function a:GetWorld()return w end
  function a:GetClass()return {GetFName=function()return {ToString=function()return cls end}end}end
  function a:IsActorBeingDestroyed()return false end
  function a:IsAlive()return self.hp>0 end
  function a:K2_GetActorLocation()return {X=self.x,Y=0,Z=0}end
  function comp:GetOwner()return a end
  comp.SurvivalAttributes={ForEach=function(_,fn)
    fn(ref(1),ref({Value=10,MaxValue=200}))
    fn(ref(8),ref({Value=a.hp,MaxValue=600}))
  end}
  function comp:SetAttributeValue(x,v,notify)
    assert(not host and x==8 and notify and v>=0 and v<=600 and a:IsAlive())
    a.hp,e.writes=v,e.writes+1
  end
  a.hp,a.x,a.PersistentComponent,a.SurvivalComponent=600,1200,u,comp
  u.PersistentUniqueIdRuntime=-77
  local function send(...)e.out[#e.out+1]=table.concat({...},"\t")end
  local function deal(actor,amount)
    assert(host and actor==a and amount>0 and amount<=600)
    e.count=e.count+1
    if e.miss then return false end
    a.hp=math.max(0,a.hp-amount*(e.scale or 1))
    return true
  end
  local function log(msg)e.logs[#e.logs+1]=msg end
  e.hp=HP.new(send,log,deal)
  e.a,e.u,e.p,e.c=a,u,p,ctl
  e.mob=M.new({now=function()return 50 end, send=send,log=log,
    npcAlive=function()return a:IsAlive()end, pos=function()return {}end,
    connected=function()return true end, vital=HP.applies,
    npcKill=function()error("unexpected Y")end})
  e.mob.host=host
  e.mob:npcAdd(key,a)
  function e:tick(t,x)
    self.hp:tick(t,host,self.epoch,w,self.mob.npcs,{last={t=t,x=x or 0,y=0,z=0}})
  end
  function e:get(t,from,i)return self.hp:receive(from.out[i or #from.out],t)end
  function e:hit(t,amount,actor,other)
    local v=ref(amount)
    self.hp:hit(t,actor or a,actor or a,other or ctl,other or p,v,p)
    return v:get()
  end
  return e
end
local function pair()
  local h,c=side(true),side(false)
  h:tick(1);c:tick(1)
  assert(c:hit(1.02,15)==15,"before handshake")
  assert(c:get(1.04,h));c:tick(1.05)
  return h,c
end
local h,c=pair()
assert(h:hit(1.06,30)==30 and c:hit(1.07,50,c.p)==50)
assert(c:hit(1.08,10,nil,obj(99))==0 and #c.out==0,"ambient has no guest request")
assert(c:hit(1.09,30)==0 and c.a.hp==600 and #c.out==1)
assert(h:get(1.13,c) and not h:get(1.14,c))
h.a.hp=575
h.scale=.5
h:tick(1.15)
assert(h.count==1 and h.a.hp==560,"host computes final loss")
assert(not h:get(1.16,c))
assert(c:get(1.19,h));c:tick(1.20)
assert(c.a.hp==560 and c.writes==1)
assert(not c:get(1.21,h) and not c:get(1.21,h,1))
assert(not h:get(1.22,h) and not c:get(1.22,c))
-- Two callbacks in the same simulation step. A replay cannot multiply damage.
assert(c:hit(1.24,24)==0 and c:hit(1.24,16)==0)
assert(h:get(1.28,c,2) and h:get(1.28,c,3) and not h:get(1.28,c,3))
h:tick(1.29)
assert(h.count==3 and h.a.hp==540)
assert(c:get(1.33,h));c:tick(1.34);assert(c.a.hp==540)
-- Server vetoes stale or distant requests and the guest never dies ahead of time.
assert(c:hit(1.35,600)==0 and c.a.hp==540)
assert(h:get(1.39,c));h:tick(1.4,15000)
assert(h.a.hp==540 and c.a.hp==540)
for i=1,30 do h:tick(1.4+i*.11);c:tick(1.4+i*.11) end
assert(c:hit(4.71,600)==0 and #c.out==4)
assert(c:get(4.72,h));c:tick(4.73)
assert(c:hit(4.75,600)==0)
for i=1,26 do h:tick(4.75+i*.11);c:tick(4.75+i*.11) end
assert(h:get(7.63,c));h:tick(7.64);assert(h.a.hp==540)
assert(c:get(7.68,h));c:tick(7.69);assert(c.a.hp==540)
h.miss=true
assert(c:hit(7.7,60)==0 and h:get(7.74,c))
h:tick(7.75);assert(h.a.hp==540 and h.count==4)
assert(c:get(7.79,h));c:tick(7.80)
h.miss,h.scale=false,1
assert(c:hit(7.81,600)==0 and c.a.hp==540)
assert(h:get(7.85,c));h:tick(7.86);assert(h.a.hp==0)
assert(c:get(7.90,h));c:tick(7.91);assert(c.a.hp==0)
for _,e in ipairs({h,c}) do
  local n=#e.out
  e.mob:tickNpcs(8)
  assert(#e.out==n and #e.mob.loot==1)
end
-- A late join requires two distinct matching corpse reports.
local late=side(false)
late:tick(7.92);assert(late:get(7.93,h));late:tick(7.94)
assert(late.a.hp==600 and not late:get(7.95,h))
late:tick(8.55);h:tick(8.72);assert(late:get(8.75,h));late:tick(8.76)
assert(late.a.hp==0 and late.writes==1)
-- A stale identity, a reused address, a role change, and malformed packets.
h,c=pair()
for _,e in ipairs({h,c})do
  e.mob:receive({"Y",key});assert(e.mob.npcs[key].alive)
end
assert(c:hit(1.08,50)==0)
local msg=c.out[1]
for _,s in ipairs({msg.."\t",msg:gsub("epoch","other"),msg:gsub("-77","77"),
  msg:gsub("50000","600001"),msg:gsub("1200","nan"),msg:gsub("50000","-1"),
  msg:gsub("\t1\t1\t1\t","\t2\t1\t1\t"),msg:gsub("\t1\t1\t1\t","\t1\t0\t1\t"),
  string.rep("v",210)})do assert(not h.hp:receive(s,1.12),s)end
assert(h:get(1.13,c))
h.u.PersistentUniqueIdRuntime=-31
h:tick(1.15)
assert(h.count==0 and h.a.hp==600)
c.u.PersistentUniqueIdRuntime=-31
assert(c:hit(1.16,50)==50)
c.u.PersistentUniqueIdRuntime=-77
c.hp:reset()
assert(c:hit(1.18,50)==50 and not c:get(1.18,h))
h.u.PersistentUniqueIdRuntime=-77
h.epoch,c.epoch="new","new";h:tick(1.20);c:tick(1.20)
assert(h.a.hp==600 and not h:get(1.22,c) and not c:get(1.22,h,1))
assert(c:get(1.23,h));c:tick(1.24)
assert(c:hit(1.25,30)==0)
h.mob:npcRemove(key);h:tick(1.32)
h.mob:npcAdd(key,h.a);h:tick(1.45)
assert(not h:get(1.48,c))
assert(c:get(1.49,h));c:tick(1.50)
for i=1,22 do assert(c:hit(1.52,1)==0)end
assert(#c.out==18,"bounded pending requests")
for i=4,18 do assert(h:get(1.56,c,i))end
assert(not h:get(1.56,c,3),"no reordering after skipped sequence")
h:tick(1.57);assert(h.a.hp==585 and h.count==15)
assert(c:get(1.61,h));c:tick(1.62);assert(c.a.hp==585)
print("Host-authoritative persistent shark health OK")

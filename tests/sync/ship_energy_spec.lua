-- Real power state machine and world adapter, controlled reflection boundary.
local Power=require("power")
local key="BP_Boat_Barge_C1LevelInstanceBP_Module_Battery_C_1"
local now=20
local function clock()return now end
local function endpoint(host,n,max)
  local e={sent={},logs={},n=n,max=max,rate=0,writes=0}
  local a={now=clock,
    log=function(s)e.logs[#e.logs+1]=s end,
    send=function(...)e.sent[#e.sent+1]={...} end,
    amounts=function(h)return {[0]={n=h.n,max=h.max}} end,
    battery=function(h,k)
      assert(k==key)
      if not h.absent then return {n=h.n,max=h.max,rate=h.rate} end
    end,
    set=function(h,t,delta,k)
      assert(not host and t==0 and k==key)
      h.writes=h.writes+1
      if not h.refuse then h.n=h.n+delta end
    end}
  local p=Power.new(a)
  p.host=host
  p:add(key,e)
  return p,e
end
local function packet(seq,n,max,rate)
  return {"r",key,"0",tostring(n),"@battery7",tostring(seq),tostring(max or 6000),tostring(rate or "-")}
end
do
  local host,h=endpoint(true,3600,6000)
  local guest,g=endpoint(false,3250,6000)
  h.rate,g.rate=6,-3.3
  host:tick(now)
  local wire=h.sent[1]
  assert(#h.sent==1 and #wire==8 and wire[2]==key and wire[5]=="@battery7")
  assert(tonumber(wire[4])==3600 and tonumber(wire[7])==6000 and tonumber(wire[8])==6)
  guest:receive(wire)
  assert(g.writes==0)
  guest:tick(now)
  assert(g.n==h.n and g.rate==-3.3 and h.rate==6 and g.writes==1)
  assert(g.logs[1]:find("result=verified") and g.logs[1]:find("hostRawDeltaPerSec=6"))
  -- Sending the same revision twice cannot recharge the local load.
  g.n=3100
  guest:receive(wire)
  guest:tick(now)
  assert(g.n==3100 and g.writes==1)
  for i=1,3 do now=now+1;host:tick(now) end
  assert(#h.sent==1)
  now=now+1;host:tick(now)
  assert(#h.sent==2)
  guest:receive(h.sent[2]);guest:tick(now)
  assert(g.n==3600 and g.writes==2,"unchanged source must be resent")
  h.n=3604
  now=now+1;host:tick(now)
  assert(#h.sent==3)
  guest:receive(h.sent[3]);guest:tick(now)
  assert(g.writes==2,"avoid injecting noise")
  h.n=3608
  now=now+1;host:tick(now)
  guest:receive(h.sent[4]);guest:tick(now)
  assert(g.writes==3 and g.n==3608)
  -- Coalesce a queue into one latest value before a write.
  now=now+1
  guest:receive(packet(5,3700));guest:receive(packet(7,3850));guest:receive(packet(6,3710))
  guest:tick(now)
  assert(g.writes==4 and g.n==3850)
  host:receive(packet(8,3600));host:tick(now)
  assert(h.writes==0 and h.n==3608)
end
do
  local p,g=endpoint(false,5999.8,6000)
  p:receive(packet(1,6000));p:tick(now)
  assert(g.n==5999.8 and g.writes==0,"do not compensate tiny fluctuations at full charge")
  now=now+1;g.n=5998
  p:receive(packet(2,6000));p:tick(now)
  assert(g.n==6000 and g.writes==1)
  assert(#g.logs==2 and g.logs[2]:find("result=verified verifiedTotal=1 unverifiedTotal=0",1,true))
  now=now+1;g.n=.14
  p:receive(packet(3,0));p:tick(now)
  assert(g.n==0 and g.writes==2)
  local host,h=endpoint(true,5999.98,6000)
  host:tick(now)
  now=now+1;h.n=6000;host:tick(now)
  now=now+1;h.n=5999.8;host:tick(now)
  assert(#h.sent==1)
  now=now+1;h.n=5998;host:tick(now)
  assert(#h.sent==2,"propagate departure from the full band")
end
for _,scenario in ipairs({"removed","absent","role","replaced","reset","expired","future","capacity","vanished"})do
  local p,g=endpoint(false,3050,6000)
  if scenario=="absent" then p:remove(key) end
  p:receive(packet(1,4000))
  if scenario=="removed" then p:remove(key);p:add(key,g)
  elseif scenario=="absent" then p:add(key,g)
  elseif scenario=="role" then p.host=true
  elseif scenario=="replaced" then p:add(key,g)
  elseif scenario=="reset" then p:reset()
  elseif scenario=="expired" then now=now+.8
  elseif scenario=="future" then now=now-.1
  elseif scenario=="capacity" then g.max=9000
  elseif scenario=="vanished" then g.absent=true end
  p:tick(now)
  assert(g.writes==0,scenario)
end
for i,x in pairs({[1]="X",[2]="other",[3]="1",[4]="1e5",[5]="@battery",[6]="0",[7]="nan",[8]="inf"})do
  local p,g=endpoint(false,3400,6000)
  local f=packet(1,4000)
  f[i]=x
  p:receive(f);p:tick(now)
  assert(not p.seen[key] and g.writes==0,i)
end
do
  local p,g=endpoint(false,5000,6000)
  local bad={packet(1,0,0),packet(1,-1),packet(1,6001),packet(1,5000,1e9),
    packet(1,4000,6000,1e9),{"r",key,"0","1234"}}
  for _,f in ipairs(bad)do p:receive(f);p:tick(now) end
  assert(g.writes==0)
  g.refuse=true
  p:receive(packet(1,4000));p:tick(now)
  assert(g.writes==1 and g.n==5000 and g.logs[1]:find("result=unverified"))
  g.refuse=false
  now=now+1;p:receive(packet(2,3600));p:tick(now)
  now=now+5;p:tick(now)
  assert(g.n==5000 and g.writes==1,"no queued retry")
  p:receive(packet(3,3450));p:tick(now)
  assert(g.n==3450 and g.writes==2)
  assert(g.logs[#g.logs]:find("verifiedTotal=1 unverifiedTotal=1",1,true))
end
do
  local p,g=endpoint(true,200,6000)
  local other="1:BP_Module_DieselGenerator_C"
  p:add(other,g)
  p:tick(now)
  assert(#g.sent==2 and g.sent[2][2]==other and #g.sent[2]==4)
  now=now+5;p:tick(now)
  assert(#g.sent==3 and g.sent[3][2]==key)
  p:resend();now=now+.1;p:tick(now)
  assert(#g.sent==5)
end

-- Host map reload on the same transport, then a retry of the same handshake.
do
  local Net=require("network")
  local p,g=endpoint(false,500,6000)
  local c={connected=true,tag="C",wantSnapshot="1-1",syncRetry={},send=function()end,
           api={log=function()end}}
  local snapshots=0
  local function hello(token)
    assert(Net.syncLine(c,"Q\tH\t"..token,function()
      snapshots=snapshots+1
      p:resend()
    end))
  end
  hello("7-1")
  p:receive(packet(999,5050))
  hello("8-1")
  p:tick(now)
  assert(g.n==500 and g.writes==0 and snapshots==2,"cancel prior map's pending transfer")
  p:receive(packet(1,480));p:tick(now)
  assert(g.n==480 and g.writes==1)
  now=now+1
  hello("8-1")
  p:receive(packet(1,520));p:tick(now)
  assert(g.n==480 and g.writes==1 and snapshots==2,"duplicate peer request cannot reset battery serial")
end

-- Exercise the actual owner, live module, world and registration checks.
do
  local World=require("world_sync")
  local function up(fn,k,x)
    for i=1,255 do
      local name,value=debug.getupvalue(fn,i)
      if name==k then if x~=nil then debug.setupvalue(fn,i,x) end;return value end
      if not name then break end
    end
    error(k)
  end
  local a=up(World.tick,"pa")
  local serial=0
  local function object(name)
    serial=serial+1
    local o={serial=serial,name=name}
    function o:IsValid()return not self.gone end
    function o:GetAddress()return self.serial end
    function o:GetWorld()return self.world end
    function o:GetFName()return {ToString=function()return self.name end} end
    function o:IsActorBeingDestroyed()return self.dying==true end
    return o
  end
  local w,foreign,c=object("world"),object("foreign"),object("moduleClass")
  local b,root,owner,m=object("BP_Boat_Barge_C1"),object("root"),object(key),object("m")
  local reg={[owner.serial]={power=key}}
  b.world,m.world,owner.world=w,w,foreign -- streamed level actor
  owner.owner,owner.parent=b,b
  function owner:GetOwner()return self.owner end
  function owner:GetAttachParentActor()return self.parent end
  owner.cls=object("BP_Module_Battery_C")
  owner.component=m
  function owner:GetClass()return self.cls end
  function owner:GetComponentByClass(q)assert(q==c);return self.component end
  function b:K2_GetRootComponent()return root end
  function root:IsA()return true end
  function StaticFindObject()return c end
  local net=up(World.tick,"Net")
  net.connected,net.role=true,"C"
  up(World.tick,"core",{connected=true})
  up(World.tick,"boats",{boats={BP_Boat_Barge_C={h=b}}})
  up(World.tick,"world",w)
  up(World.tick,"byAddr",reg)
  up(a.battery,"moduleClass",c)
  m.n=100
  function m:GetOwner()return owner end
  function m:GetResourceAmount(t)assert(t==0);return self.n end
  function m:GetMaxResourceAmount(t)assert(t==0);return 6000 end
  function m:GetResourceDeltaPerSecond(t)assert(t==0);return -2 end
  function m:ForceAddResource(t,x)assert(t==0);self.n=self.n+x end
  function m:RemoveResource(t,x,how)assert(t==0 and how==2);self.n=self.n-x end
  assert(a.battery(m,key).rate==-2)
  a.set(m,0,80,key);a.set(m,0,-10,key);assert(m.n==170)
  for _,bad in ipairs({{b,"world",foreign},{m,"world",foreign},{owner,"component",object("wrong")},
      {owner,"owner",object("wrong owner")},{owner,"parent",object("wrong attachment")},
      {owner,"dying",true},{b,"dying",true},{b,"name","BP_Boat_Barge_C10"},{owner.cls,"name","Other"},
      {reg[owner.serial],"power","another"},{net,"connected",false},{m,"gone",true}}) do
    local o,k,v=table.unpack(bad)
    local prior=o[k]
    o[k]=v
    assert(not a.battery(m,key),k)
    a.set(m,0,10,key);assert(m.n==170,k)
    o[k]=prior
  end
  net.role="H"
  a.set(m,0,10,key);assert(m.n==170)
end
print("PASS barge battery snapshots, raw rates, boundaries, lifetimes, native readback and host authority")

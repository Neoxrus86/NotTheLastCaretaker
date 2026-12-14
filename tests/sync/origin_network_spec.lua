-- Integration contract for the actual origin matcher. The game API and the
-- clock are simulated. All j/o6 traffic goes through E:receive and E:tick.
local O=require("swarm_origin")
local E=require("enemy_sync")
local BASE=2147483487
local NIGHT="DA_SwarmTemplate_Night"
local function n(t)local k=0;for _ in pairs(t)do k=k+1 end;return k end
local function object(i)
  return {IsValid=function()return true end,GetAddress=function()return i end}
end
local function vec(x)return {X=x or 0,Y=0,Z=0}end
local function wrap(x)return {get=function()return x end}end
local clock,active,host,guest,hold,joined,received,intercept
local mobs={reserved=function()return false end}
function FindAllOf(kind)assert(kind=="VoyageSwarmHandler");return {active.h}end
local function engine(isHost,num,change)
  local hid=isHost and 11 or 21
  local w,p,h,t=object(1),object(2),object(hid),object(4)
  function p:GetWorld()return w end
  function p:K2_GetActorLocation()return vec()end
  function h:GetWorld()return w end
  function h:GetFullName()return "LocalHandler" end
  function h:IsActorBeingDestroyed()return false end
  function t:GetFName()return {ToString=function()return NIGHT end}end
  h.ActiveParticles,h.Particles,h.FreeParticles,h.UnloadedParticles={},{},{},{}
  h.KillCounters={ForEach=function(_,f)f(wrap(t),wrap(0))end}
  local side={host=isHost,w=w,p=p,h=h,queue={},slots={},keys={},ord={},calls=0,killed={},num=num}
  for i=1,num do
    -- Mirror local indices. The two engines cannot agree by array offset.
    local k=isHost and i-1 or num-i
    side.keys[i],side.slots[i]=k,hid.."/"..k
    h.ActiveParticles[i]=k
    local x=num>5 and (900+i*.125) or (400+325*i)
    if change and i==1 then x=x+1e-9 end
    h.Particles[k+1]={SwarmTemplate=t,Location=vec(x),Velocity=vec(),Rotation={X=0,Y=0,Z=0,W=1},
                      SelectedVolumeID=-1,bDestroyOnUnload=false,bSleeping=false}
  end
  function side:drop(k)
    for i,v in ipairs(h.ActiveParticles)do
      if v==k then
        table.remove(h.ActiveParticles,i)
        h.FreeParticles[#h.FreeParticles+1]=k
        return
      end
    end
    error("missing local slot")
  end
  function h:KillParticle(k)
    side.killed[k]=(side.killed[k] or 0)+1
    side:drop(k)
    return true
  end
  local o=O.new(function()end)
  side.o=o
  function o.v:spawnNight()side.calls=side.calls+1;return nil,"unexpected" end
  local a={initial=o,now=function()return clock end,log=function()end,
      peer=function()if joined then return {x=50,y=0,z=0} end end,
      shared=function()return joined end,nightSpawn=true,lifetime=true,continuity=true}
  function a.send(...)
    local f={}
    for i,value in ipairs{...}do f[i]=tostring(value) end
    assert(f[1]=="j" or f[1]=="o6")
    side.queue[#side.queue+1]=f
  end
  function side:warm()
    active=self
    o:tick(w,p,clock)
    if o.raw and not self.ord[1] then
      for i=1,num do self.ord[i]=assert(o.bySlot[self.slots[i]]) end
    end
  end
  function side:start()
    assert(o.raw and #o.raw==num*86)
    self.e=E.new(a,o.v)
    self.e:reset(isHost)
  end
  function side:tick()
    active=self
    self.e:tick(clock,w,p,h,mobs)
  end
  function side:vanish(i,proof)
    local slot=self.slots[i]
    if proof then
      if self.e then self.e:death(slot,"event")
      else o:death(slot,clock);o.v:lost(slot) end
    end
    self:drop(self.keys[i])
  end
  return side
end
local function deliver(a,b)
  local batch=a.queue
  a.queue={}
  for _,f in ipairs(batch)do
    if f[1]=="o6" then received.o6=received.o6+1 end
    if not (hold and f[1]=="o6") then
      local accepted=b.e:receive(f)
      if intercept then intercept(a,b,f,accepted) end
    end
  end
end
local function tick(count)
  for _=1,count do
    clock=clock+.12
    host:tick();deliver(host,guest)
    guest:tick();deliver(guest,host)
    assert(host.calls==0 and guest.calls==0,"spawn attempted for an existing life")
    assert(not next(host.killed),"an origin message removed a host particle")
  end
end
local function setup(count,deaths,proof,change,early)
  clock,joined,hold,intercept,received=0,false,false,nil,{o6=0}
  host,guest=engine(true,count),engine(false,count,change)
  -- H warmup starts 27 s before C. Deliberately discard every early D.
  for i=0,369 do
    clock=i/10
    if i==8 then
      for k=1,early or 0 do host:vanish(k,proof) end
    elseif i==130 then
      for k=(early or 0)+1,deaths do host:vanish(k,proof) end
    end
    if i==100 then host:start() end
    if i<100 then host:warm() else host:tick();host.queue={} end
    if i>=270 then guest:warm() end
  end
  guest:start()
  joined=true
  assert((host.o.raw==guest.o.raw)==not change)
end
local function live(i)
  local id=BASE+host.ord[i]
  local row=guest.o.rows[guest.ord[i]]
  local a=host.e.localIds[host.slots[i]]
  local g=guest.e.links[id]
  assert(a and a.id==id and a.life==host.o.rows[host.ord[i]].life,"wrong host identity")
  assert(g and g.slot==guest.slots[i] and g.stamp==row.life and g.count>=4,"wrong guest identity")
  assert(guest.e.stamped[id]==row.life and guest.e.reserved[row.slot]==row.life)
end

-- Full dense population. No proximity rule could disambiguate these.
setup(92,22,true,false,11)
local replies={}
intercept=function(a,b,f,ok)
  if a==host and f[1]=="j" and f[2]=="x" and ok then replies[#replies+1]=f end
end
tick(105)
assert(received.o6>0 and #replies==22 and guest.e.removed==22 and n(guest.killed)==22)
for i=1,22 do
  assert(guest.killed[guest.keys[i]]==1)
  local r=host.o.rows[host.ord[i]]
  assert(r.state=="dead" and r.deadAt and r.deadAt<14)
end
for i=23,92 do live(i) end
assert(n(guest.e.links)==70)
for _,f in ipairs(replies)do assert(not guest.e:receive(f)) end
tick(4)
assert(guest.e.removed==22)
-- Once a normal stamped link exists, the usual D path remains sufficient.
host:vanish(23,true)
tick(8)
assert(guest.killed[guest.keys[23]]==1 and guest.e.removed==23)

-- No fingerprint yet. A single isolated enemy is a tempting nearest match.
setup(1,0,false,false)
hold=true
tick(45)
assert(received.o6>0 and not next(guest.e.links) and not next(guest.killed))
-- The generic isolated-neighbour fallback must not authorize a guest
-- claim before that guest has proved the initial population.
local only=tostring(BASE+host.ord[1])
local seq=tostring(host.e.seq)
local epoch=host.e.epoch
assert(not host.e:receive({"j","K",epoch,seq,only,NIGHT,"725","0","0"}))
assert(not host.e:receive({"j","T",epoch,seq,only,NIGHT,"725","0","0"}))
assert(not guest.e:receive({"j","x",epoch,seq,host.e.history.arena,only}))
-- No local neighbour remains to block a generic spawn. A late M for the
-- reserved range must still never create another particle.
guest:vanish(1,false)
guest.e:receive({"j","M",epoch,seq,only,seq})
tick(24)
assert(not next(guest.e.links) and not next(guest.killed))

-- One float differs. Both lists must be compared in full.
setup(3,1,true,true)
tick(70)
assert(received.o6>0 and not next(guest.e.links) and not next(guest.killed))

-- Missing without a valid native event or counter must stay local.
setup(2,1,false,false)
tick(70)
assert(host.o.rows[host.ord[1]].state=="gone" and not next(guest.killed))
live(2)

-- A valid reply arrives just before a slot is recycled. No retry on the
-- replacement. Old epoch replies must remain invalid after a new transport.
setup(2,1,true,false)
local prior
intercept=function(a,b,f,ok)
  if a==host and f[1]=="j" and f[2]=="x" and ok and not prior then
    prior=f
    guest.e:spawnEvent(guest.slots[1])
  end
end
tick(70)
assert(prior and not next(guest.killed))
assert(guest.o.rows[guest.ord[1]].state=="lost")
host.e:reset(true);guest.e:reset(false)
tick(8)
assert(not guest.e:receive(prior))
tick(55)
assert(not next(guest.killed))
live(2)

-- Reconnect after a valid match. Replaying the initial exchange must not
-- authorize a current-epoch M before both manifests have been compared again.
setup(2,0,false,false)
local old={}
intercept=function(a,b,f)
  if f[1]=="o6" or f[1]=="j" and f[2]=="M" then old[#old+1]={b=b,f=f} end
end
tick(65)
live(1);live(2)
assert(#old>0)
intercept=nil
local oldEpoch=host.e.epoch
host.e:reset(true);guest.e:reset(false)
hold=true
tick(28)
assert(host.e.epoch~=oldEpoch and guest.e.epoch==host.e.epoch)
for _,packet in ipairs(old) do packet.b.e:receive(packet.f) end
local id=BASE+host.ord[1]
local wire=assert(guest.e.remote[id])
local q=tostring(wire.seq)
guest.e:receive({"j","M",host.e.epoch,q,tostring(id),q})
tick(6)
assert(not next(guest.e.links) and not next(guest.killed),"old proof or an early M survived reset")

-- One previously bound guest index is recycled during a transport change.
-- The other one must resume after a fresh proof, independent of its neighbour.
setup(2,0,false,false)
tick(65)
live(1);live(2)
host.e:reset(true);guest.e:reset(false)
guest.e:spawnEvent(guest.slots[1])
tick(70)
assert(guest.o.rows[guest.ord[1]].state=="lost")
assert(not guest.e.links[BASE+host.ord[1]] and not next(guest.killed))
live(2)

-- A disappearance during warmup has no automatic death authority either.
setup(2,1,false,false,1)
assert(host.o.rows[host.ord[1]].state=="gone")
tick(70)
assert(not next(guest.killed))
live(2)

-- A KillParticle entry followed by absence is not a death certificate.
do
  setup(2,0,false,false)
  tick(65)
  live(1);live(2)
  host.e:death(host.slots[1],"call")
  host:vanish(1,false)
  tick(38)
  assert(host.o.rows[host.ord[1]].state=="gone" and not next(guest.killed),"call-only retirement")
  host.e:death(host.slots[2],"call")
  host:vanish(2,true)
  tick(24)
  assert(guest.killed[guest.keys[2]]==1 and n(guest.killed)==1,"call then verified BP")
end

-- Disappearance after a possible replacement leaves no verified current
-- generation. Neither a +1 counter nor a previous BP proves which life left.
do
  local function missing(slotKnown,recordEvent,counter)
    setup(1,0,false,false)
    tick(65)
    live(1)
    local slot=host.slots[1]
    if recordEvent then host.e:death(slot,"event") end
    host.e:spawnEvent(slotKnown and slot or nil)
    if counter then
      local template=host.h.Particles[1].SwarmTemplate
      host.h.KillCounters={ForEach=function(_,f)f(wrap(template),wrap(1))end}
    end
    local view=host.o.v
    local original=view.scan
    local disputed,confirmed
    function view:scan(...)
      local obs=original(self,...)
      disputed=obs.disputed and obs.disputed[slot]
      confirmed=obs.confirmed[slot]
      self.scan=original
      return obs
    end
    host:vanish(1,false)
    tick(35)
    local row=host.o.rows[host.ord[1]]
    assert(disputed and not confirmed and row.state=="lost" and not row.deadAt,"unproven generation")
    assert(not next(guest.killed),"uncertain replacement removed a guest")
    assert(not host.e:receive({"j","q",host.e.epoch,tostring(host.e.seq),host.e.history.arena,
      tostring(BASE+host.ord[1])}),"stale receipt from a disputed index")
  end
  missing(true,false,true)
  missing(false,false,true)
  missing(true,true,false)
  missing(false,true,false)
  missing(true,true,true)
end

-- A transition marker is local to a single clean scan. The separate BP
-- event must PRECEDE the spawn. A marker alone cannot authorize retirement.
do
  local function marker(mode)
    setup(1,0,false,false)
    tick(65)
    live(1)
    local slot=host.slots[1]
    local row=host.o.rows[host.ord[1]]
    local old=row.life
    if mode=="lateBP" then host.e:spawnEvent(slot) end
    if mode~="noBP" then host.e:death(slot,"event") end
    if mode~="lateBP" then host.e:spawnEvent(slot) end
    if mode=="twice" then host.e:spawnEvent(slot) end
    if mode=="unkeyed" then host.e:spawnEvent(nil) end
    local view=host.o.v
    local original=view.scan
    local before=row.event
    local marker
    function view:scan(...)
      local obs=original(self,...)
      local p=assert(obs.members[slot])
      marker=p.replaces
      if marker then assert(p.born and marker==old and p.life~=old) end
      self.scan=original
      return obs
    end
    clock=clock+.24
    host:tick()
    if mode=="ordered" then
      assert(before and marker==old,"missing exact transition")
    else
      assert(not (before and marker) and row.state~="dead","ambiguous transition certified")
    end
  end
  for _,m in ipairs{"ordered","twice","unkeyed","noBP","lateBP"} do marker(m) end
end

-- Losing the last acknowledgement cannot strand all live initial slots
-- after the guest finally receives a new proof on the same connection.
do
  setup(2,0,false,false)
  local send=host.e.a.send
  local replies=0
  host.e.a.send=function(ch,op,...)
    if ch=="o6" and op=="Y" then
      replies=replies+1
      if replies==1 then return end
    end
    return send(ch,op,...)
  end
  tick(110)
  assert(replies>=2 and host.e.match.agreed and guest.e.match.agreed)
  live(1);live(2)
end

-- A validated death can precede every M for that rank. Recover only with
-- current proof, using the usual q/x exchange, once per guest generation.
do
  setup(2,0,false,false)
  local offers=0
  local id=tostring(BASE+host.ord[1])
  intercept=function(a,b,f)
    if a==host and f[2]=="M" and f[5]==id then offers=offers+1 end
  end
  for _=1,24 do tick(1);if guest.e.match.agreed then break end end
  assert(guest.e.match.agreed)
  host:vanish(1,true)
  tick(65)
  assert(offers==0 and guest.killed[guest.keys[1]]==1 and guest.e.removed==1)
  live(2)
end

-- Losing the observation window during a transport reset must not convert
-- displaced initial survivors into ordinary spawn offers for the guest.
do
  setup(2,0,false,false)
  tick(65)
  live(1);live(2)
  host.e:reset(true);guest.e:reset(false)
  clock=clock+1
  host.h.Particles[1].Location=vec(1500)
  host.h.Particles[2].Location=vec(1850)
  tick(65)
  assert(not next(guest.killed) and guest.calls==0)
end

-- An expired BP cannot be refreshed by setting the receipt time to the
-- later scan. Choose a time inside that narrow difference.
do
  setup(1,0,false,false)
  tick(65)
  live(1)
  local when=clock
  host:vanish(1,true)
  for i=1,625 do
    clock=when+i*.12
    host:tick()
    host.queue={}
  end
  local row=host.o.rows[host.ord[1]]
  assert(row.state=="dead" and row.deadAt==when)
  clock=when+75.06
  assert(not host.e:receive({"j","q",host.e.epoch,tostring(host.e.seq),
     host.e.history.arena,tostring(BASE+host.ord[1])}),"receipt outlived original BP")
end

-- A completed receipt still has a short delivery window. Do not use an
-- old x as a future answer, even if the same life has stayed visible.
do
  setup(2,1,true,false)
  local send,answer=host.e.a.send,nil
  host.e.a.send=function(ch,op,...)
    if ch=="j" and op=="x" then
      local f={ch,op,...}
      for i,v in ipairs(f)do f[i]=tostring(v)end
      answer=answer or f
      return
    end
    return send(ch,op,...)
  end
  for _=1,38 do tick(1);if answer then break end end
  assert(answer)
  tick(12)
  assert(not guest.e:receive(answer))
  tick(8)
  assert(not next(guest.killed))
end

-- Save callback ordering in a dense burst. The engine can expose the
-- new life directly or insert one empty sample first. In the latter case
-- the single empty sample cannot, by itself, justify any removal.
do
  local function recycle(mode)
    setup(2,0,false,false)
    tick(65)
    live(1);live(2)
    local slot,k=host.slots[1],host.keys[1]
    local row=host.o.rows[host.ord[1]]
    host.e:death(slot,"event")
    host.e:spawnEvent(slot)
    if mode~="immediate" then
      host:drop(k)
      clock=clock+.24
      host:tick();deliver(host,guest)
      guest:tick();deliver(guest,host)
      assert(not next(guest.killed) and row.state~="dead")
      if mode=="late" then clock=clock+.24;host:tick() end
      if mode=="twice" then host.e:spawnEvent(slot) end
      if mode=="unknown" then host.e:spawnEvent(nil) end
      table.remove(host.h.FreeParticles)
      host.h.ActiveParticles[#host.h.ActiveParticles+1]=k
    end
    host.h.Particles[k+1].Location=vec(17000)
    tick(65)
    if mode=="immediate" or mode=="queued" then
      assert(row.state=="dead" and guest.killed[guest.keys[1]]==1 and guest.e.removed==1)
    else
      assert(row.state~="dead" and not next(guest.killed))
    end
    live(2)
  end
  for _,mode in ipairs{"immediate","queued","late","twice","unknown"} do recycle(mode) end
end

-- Natural culling may dispatch the second BP event either side of
-- the first empty scan. A second empty scan and the native free list
-- are independent checks, never a replacement for both events.
do
  local function culled(mode)
    setup(2,0,false,false)
    tick(65)
    live(1);live(2)
    local slot,k=host.slots[1],host.keys[1]
    local row=host.o.rows[host.ord[1]]
    if mode~="first" then host.e:death(slot,"event") end
    if mode=="early" then host.e:death(slot,"event") end
    host.e:spawnEvent(slot)
    host:drop(k)
    if mode=="same" then
      clock=clock+.03
      host.e:death(slot,"event")
    end
    clock=clock+.22
    host:tick();deliver(host,guest)
    guest:tick();deliver(guest,host)
    assert(not next(guest.killed) and row.state~="dead")
    if mode~="same" and mode~="early" then host.e:death(slot,mode=="call" and "call" or "event") end
    if mode=="duplicate" then host.e:death(slot,"event") end
    if mode=="twice" then host.e:spawnEvent(slot) end
    if mode=="unknown" then host.e:spawnEvent(nil) end
    if mode=="expired" then clock=clock+.36 end
    if mode=="busy" then host.h.FreeParticles={} end
    if mode=="duplicateFree" then host.h.FreeParticles[2]=k end
    if mode=="unloaded" then host.h.FreeParticles={};host.h.UnloadedParticles={k} end
    if mode=="ambiguous" then host.h.UnloadedParticles={k} end
    if mode=="switched" then function host.h:GetFullName()return "OtherHandler" end end
    if mode=="active" then host.h.FreeParticles={};host.h.ActiveParticles[2]=k end
    tick(50)
    if mode=="same" or mode=="between" then
      assert(row.state=="dead" and guest.killed[guest.keys[1]]==1 and guest.e.removed==1,mode)
    else
      assert(row.state~="dead" and not next(guest.killed),mode)
    end
    if mode~="expired" and mode~="switched" and mode~="unknown" then live(2) end
  end
  for _,mode in ipairs{"same","between","first","early","duplicate","call","unknown","twice",
      "expired","busy","unloaded","duplicateFree","ambiguous","switched","active"} do culled(mode) end
end

-- Loss of identity alone is never a reason to create a generic replica.
for _,mode in ipairs{"unkeyed","call"} do
  setup(2,0,false,false)
  tick(65)
  live(1);live(2)
  if mode=="unkeyed" then host.e:spawnEvent(nil) else host.e:death(host.slots[1],"call") end
  host.h.Particles[1].Location=vec(1500)
  host.h.Particles[2].Location=vec(1850)
  tick(65)
  assert(host.o.rows[host.ord[1]].state=="lost" and not host.e.localIds[host.slots[1]])
  assert(not next(guest.killed) and guest.calls==0)
end

-- Repeating the delivery receipt must survive one missing R and no
-- additional permission must be inferred from a duplicate response.
do
  setup(2,0,false,false)
  local send=guest.e.a.send
  local n=0
  guest.e.a.send=function(ch,op,...)
    if ch=="o6" and op=="R" then n=n+1;if n==1 then return end end
    return send(ch,op,...)
  end
  tick(75)
  assert(n>=2)
  live(1);live(2)
end

-- A local reader restart gets a new B while the same host keeps its epoch.
-- Both manifests still have to agree again, even with an existing history.
do
  setup(2,0,false,false)
  tick(65);live(1);live(2)
  local epoch,prior=guest.e.epoch,guest.e.match.start
  guest.e:reset(false)
  tick(75)
  assert(guest.e.epoch==epoch and guest.e.match.start>prior and guest.e.match.agreed)
  live(1);live(2)
  host.e:reset(true)
  tick(75)
  assert(guest.e.epoch~=epoch)
  live(1);live(2)
end

-- Far initial swimmers only. The measured host state may initialize the
-- guest copy once during join. Both worlds still share exactly one slot.
local function distant(mode)
  clock,joined,hold,intercept,received=0,false,false,nil,{o6=0}
  host,guest=engine(true,1),engine(false,1)
  for _,s in ipairs{host,guest} do
    local p=s.h.Particles[1]
    p.Location=vec(14200);p.Location.Z=-95;p.SelectedVolumeID=23
    p.Velocity=vec(-380)
  end
  for i=0,369 do
    clock=i/10
    if i==100 then host:start();host.e.a.motion=true end
    if i==250 then
      local p=host.h.Particles[1]
      p.Location=vec(mode=="cross" and -1500 or mode=="close" and 900 or 1450)
      p.Location.Z=mode=="surface" and 15 or -150
    end
    if i<100 then host:warm() else host:tick();host.queue={} end
    if i>=270 then guest:warm() end
    if mode=="before" and i==270 then guest.o:hit(guest.slots[1]) end
    if i==332 then
      if mode=="breach" then guest.h.Particles[1].Location.Z=31 end
      if mode=="above" then guest.h.Particles[1].Location.Z=126 end
      if mode=="deep" then guest.h.Particles[1].Location.Z=-1100 end
      if mode=="approached" then guest.h.Particles[1].Location.X=7500 end
    end
    if i==351 then guest.h.Particles[1].Location=vec(14200);guest.h.Particles[1].Location.Z=-95 end
  end
  guest:start()
  guest.e.a.motion=mode~="no-motion"
  joined=true
  local moved=0
  local ref=guest.h.Particles[1]
  local before=guest.o.rows[1].life
  local function place(view,...)
    moved=moved+1
    local done=require("swarm_view").arrive(view,...)
    if done then assert(ref.Location.X==1450 and ref.Location.Z==-150 and ref.Velocity.X==-380) end
    return mode~="failedWrite" and done or false
  end
  guest.o.v.arrive=place
  if mode=="hit" then guest.e:hit(guest.slots[1]) end
  if mode=="hostHit" then host.e:hit(host.slots[1]) end
  if mode=="earlyHit" then host.o:hit(host.slots[1]) end
  if mode=="rejoin" then
    -- Complete proof with no matching volume, then reset the transport while
    -- the original swimmer is still far away. No late initialization.
    ref.SelectedVolumeID=37
    tick(30)
    assert(guest.o.arena and moved==0)
    host.e:reset(true);guest.e:reset(false)
    ref.SelectedVolumeID=23
  end
  if mode=="oneArea" then
    local water=guest.e.v.water
    local calls=0
    function guest.e.v:water(...)
      calls=calls+1
      if calls==1 then return water(self,...) end
      return 37
    end
  end
  if mode=="noNewFrame" or mode=="failedWrite" then
    for i=1,55 do
      tick(1)
      if moved>0 then break end
    end
    assert(moved==1)
    local seq=guest.e.remote[BASE+1].seq
    clock=clock+.235
    guest:tick()
    assert(not guest.e.links[BASE+1] and guest.e.remote[BASE+1].seq==seq)
    tick(35)
    live(1)
    assert(moved==1)
    return
  end
  if mode=="local" then guest.e.a.shared=function() return false end end
  if mode=="sleep" then ref.bSleeping=true end
  if mode=="volume" then ref.SelectedVolumeID=1 end
  if mode=="unset" then ref.SelectedVolumeID=-1 end
  if mode=="busy" then ref.bDestroyOnUnload=true end
  if mode=="old" then guest.o.start=clock-25 end
  if mode=="recycle" then guest.e:spawnEvent(guest.slots[1]) end
  if mode=="late" then
    local send=host.e.a.send
    host.e.a.send=function(channel,op,...)
      if channel=="j" and op=="M" then return end
      return send(channel,op,...)
    end
  end
  tick(85)
  assert(guest.calls==0 and not next(guest.killed) and ref==guest.h.Particles[1])
  if mode=="ok" or mode=="breach" then
    assert(moved==1 and guest.o.rows[1].life==before and math.abs(ref.Location.X-1450)<50 and ref.Location.Z==-150)
    live(1)
    host.e:reset(true);guest.e:reset(false)
    tick(60);live(1)
    assert(moved==1)
  else
    assert(ref.Location.X==14200 and ref.Location.Z==-95 and ref.Velocity.X==-380,mode)
    assert(not next(guest.e.links) and moved<=1)
  end
end
for _,mode in ipairs{"ok","cross","close","surface","hit","sleep","volume","unset","busy","recycle","no-motion","local","old","late",
    "earlyHit","hostHit","noNewFrame","failedWrite","oneArea","breach","above","deep","before","approached","rejoin"} do
  distant(mode)
end

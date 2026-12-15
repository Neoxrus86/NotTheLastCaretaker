-- Real View generations, E:tick, E:receive and history on two Lua engines.
-- Simulated particles and clock. No native game or live transport.
local E,V=require("enemy_sync"),require("swarm_view")
-- Exercise the actual adapter. Night timers are paused only by the guest.
local dir=...
local file=assert(io.open(dir.."/world_sync.lua","rb"))
local source=file:read("*a");file:close()
local hostOnline=assert(source:match("hostOnline=(function%(%) [^\r\n]- end),"))
local bind=assert(load("return function(core,Net) return "..hostOnline.." end","@hostOnline","t",{}))()
assert(bind({connected=true},{connected=true,role="H"})())
assert(not bind({connected=false},{connected=true,role="H"})())
assert(not bind({connected=true},{connected=false,role="H"})())
assert(not bind({connected=true},{connected=true,role="C"})())
local NIGHT="DA_SwarmTemplate_Night"
local function pkt(...)
  local f={...}
  for i=1,#f do f[i]=tostring(f[i]) end
  return f
end
local function pos(x) return {x=x,y=0,z=0} end
local function vec(x) return {X=x,Y=0,Z=0} end
local function obj(id,tag)
  return {IsValid=function()return true end,GetAddress=function()return id end,
    GetFName=function()return {ToString=function()return tag end}end}
end
local function wrap(v)return {get=function()return v end}end
local handler
function FindAllOf(k)assert(k=="VoyageSwarmHandler");return {handler} end
local mobs={reserved=function()return false end}
local function trial(mode)
  local now,shared=40,true
  local w,me,h,t=obj(1),obj(2),obj(11),obj(4,NIGHT)
  handler=h
  function me:GetWorld()return w end
  function me:K2_GetActorLocation()return vec(0) end
  function h:GetWorld()return w end
  function h:GetFullName()return "TrialSwarm" end
  function h:IsActorBeingDestroyed()return false end
  h.ActiveParticles,h.Particles,h.FreeParticles,h.UnloadedParticles={},{},{},{}
  h.KillCounters={ForEach=function(_,f)f(wrap(t),wrap(0))end}
  local hostCalls,guestCalls,newborn,ack,traffic,dead,live,logs=0,0,0,0,0,{},{},{}
  function h:KillParticle() hostCalls=hostCalls+1;error("host write") end
  local function make(x,template)
    return {SwarmTemplate=template or t,Location=vec(x),Velocity=vec(0)}
  end
  local function slot(i)return "11/"..(i-1) end
  local function id(i)return 172+i end
  local function peer() return {x=10,y=0,z=0,owner=2,actor=3,reported=pos(10)} end
  local function logger(s)logs[#logs+1]=s end
  local function api(sender,isHost)
    return {now=function()return now end,peer=peer,nightSpawn=true,lifetime=true,continuity=true,
      shared=function()if not isHost then return true end end,
      hostOnline=bind({connected=mode~="private"},{connected=mode~="offline",role=isHost and mode~="wrong role" and "H" or "C"}),
      log=logger,send=sender}
  end
  local group=mode=="wave" or mode=="mixed"
  local queued=mode:match("^queued")
  local returned=mode:match("^queued return")
  local count=group and 14 or 1
  for i=1,count do
    h.ActiveParticles[i]=i-1
    h.Particles[i]=make(1100+i)
  end
  local v=V.new(logger)
  local host=E.new(api(function(...)
    local f=pkt(...)
    if f[2]=="D" then
      local n=tonumber(f[5])
      assert(not dead[n] and n>=173 and n<173+count,"new or repeated D")
      assert(tonumber(f[7])==1100+n-172,"D must carry previous position")
      dead[n]=f
    elseif f[2]=="S" then live[tonumber(f[5])]=f end
  end,true),v)
  host:reset(true)
  host.nextId,host.seq,host.lastB,host.beat=220,40,40,1e6
  local before=assert(v:scan(w,me,h,now))
  assert(before.clean and before.active==count)
  host.history:observe(before,now,true)
  local epoch=host.epoch
  local members={}
  local obs={members=members,clean=true,groups=1,active=count,free=0,unloaded=0,unknown=0,origin=pos(0)}
  local gview={}
  function gview:scan()return obs end
  function gview:sameLife(k,life) return members[k] and members[k].life==life end
  function gview:remove(k,kind,life)
    assert(self:sameLife(k,life) and kind==NIGHT and members[k].original,"replaced guest occupant")
    guestCalls=guestCalls+1
    members[k]=nil
    return true
  end
  function gview:spawnNight() newborn=newborn+1;error("unexpected spawn") end
  function gview:move()return false end
  local guest=E.new(api(function(_,op,ep,seq,n,b,s)
    if op=="R" and s=="removed" then ack=ack+1
    elseif op~="A" and op~="R" then traffic=traffic+1 end
  end),gview)
  guest.epoch,guest.seq,guest.lastB,guest.atB,guest.beat=epoch,40,40,now,1e6
  guest.stats={groups=1,unknown=0,active=count}
  assert(guest.history:room(host.history.arena))
  for i=1,count do
    local k,n,life=slot(i),id(i),before.members[slot(i)].life
    host.localIds[k]={id=n,life=life,t=now,seen=15,birth=30,p={kind=NIGHT,x=1100+i,y=0,z=0}}
    if mode~="unbound" and mode~="queued unbound" and (not group or n~=176 and n~=182) then
      assert(host:receive(pkt("j","R",epoch,40,n,30,"bound")))
      assert(host.history.ids[n].life==life and host.receipts[n].birth==30)
      local g="guest/"..(count-i)
      local p={life={},kind=NIGHT,x=1100+i,y=0,z=0,original=true}
      members[g]=p
      guest.links[n]={slot=g,prev=p,life=p.life,stamp=p.life,count=8,seq=40,at=now}
      guest.remote[n]={p=p,seq=40,t=now,seen=10}
      guest.stamped[n],guest.reserved[g],guest.closed[n]=p.life,p.life,true
      guest.births[n]={status="bound",seq=30,key=epoch.."/"..n,at=now-2}
      guest.spent[epoch.."/"..n]=true
      guest.history:bind(g,p.life,n,epoch,now,30,true)
    end
  end
  local function retire(i)
    local k,n=slot(i),id(i)
    if mode=="blind before" then host:uncertainSpawn() end
    if mode=="reverse" then host:spawnEvent(k) end
    if mode=="call" or mode=="call and event" then host:death(k,"call") end
    if mode~="no event" and mode~="call" then host:death(k,mode=="player" and "player" or "event") end
    if mode=="duplicate" then host:death(k,"event") end
    if group and (n==182 or n>183) then
      for j=#h.ActiveParticles,1,-1 do
        if h.ActiveParticles[j]==i-1 then table.remove(h.ActiveParticles,j) end
      end
      h.FreeParticles[#h.FreeParticles+1]=i-1
      return
    end
    if mode~="reverse" and mode~="no spawn" then host:spawnEvent(k) end
    if mode=="twice" or mode=="mixed" and i==3 then host:spawnEvent(k) end
    if mode=="duplicate after" or mode=="mixed" and i==1 then host:death(k,"event") end
    if mode=="unkeyed" then host:spawnEvent(nil) end
    if mode=="blind after" then host:uncertainSpawn() end
    if queued then
      h.ActiveParticles={}
      if mode=="queued twice" then host:spawnEvent(k) end
      if mode=="queued unkeyed" then host:spawnEvent(nil) end
      if mode=="queued free" or mode=="queued return free" then h.FreeParticles={0} end
      if mode=="queued unloaded" then h.UnloadedParticles={0} end
      if mode=="queued short" then h.Particles={} end
      if mode=="queued bad list" then h.FreeParticles={99} end
      return
    end
    local template=t
    if mode=="other template" or mode=="mixed" and i==2 then template=obj(9,"DA_SwarmTemplate_Electricity") end
    if mode=="template clone" then template=obj(9,NIGHT) end
    h.Particles[i]=make(mode=="outside" and 9100 or 4600+i,template)
  end
  now=now+.08
  for i=1,count do retire(i) end
  if mode=="wrong notice" then host.receipts[173].birth=31 end
  if mode=="new notice" then host.receipts[173]={birth=30,at=now} end
  if mode=="done" then host.receipts[173].done=true end
  if mode=="stale" then now=now+.54 end
  if mode=="world" then host.history.arena="1-1-4" end
  if mode=="lost" then host.localIds[slot(1)].missing=now end
  if mode=="claimed" then host.localIds[slot(1)].claimed=true end
  if mode=="older epoch" then host.history.ids[173].epoch="7-5" end
  if mode=="corrupt" then h.ActiveParticles[#h.ActiveParticles+1]=9000 end
  now=now+.12
  host:tick(now,w,me,h,mobs)
  local expected=mode=="ordered" or mode=="outside" or mode=="player" or mode=="guest reused"
      or mode=="call and event" or group
  if queued then
    local k=slot(1)
    assert(not next(dead) and host.replacements.exact==0 and not host.history.dead[173],mode)
    assert(not host:receive(pkt("j","q",epoch,host.seq,host.history.arena,173)),mode)
    assert(not host.localIds[k] and not host.history.ids[173],mode)
    if mode=="queued" then assert(host.queuedNight[k] and host.queuedCount.held==1) end
    if mode=="queued reconnect" then host:reset(true) end
    if mode=="queued offline" then host.a.hostOnline=function()return false end end
    if mode=="queued arena" then host.history.arena="1-2-3" end
    if mode=="queued done" then host.receipts[173].done=true end
    if mode=="queued receipt" then host.receipts[173]={birth=30,at=now} end
    if mode=="queued stolen" then host.history:bind(k,{},173,epoch,now,30,true) end
    if mode=="queued slot" then host.history:bind(k,{},215,epoch,now,32,true) end
    if mode=="queued return same instant" then host:death(k,"event") end
    now=now+.03
    if mode=="queued late" then now=now+.34 end
    if mode=="queued next spawn" then host:spawnEvent(k) end
    if mode=="queued next blind" then host:uncertainSpawn() end
    if mode=="queued next unkeyed" then host:spawnEvent(nil) end
    if mode=="queued next BP" then host:death(k,"event") end
    if mode=="queued next hit" then host:hit(k) end
    h.ActiveParticles,h.FreeParticles,h.UnloadedParticles={0},{},{}
    local template=mode=="queued clone" and obj(9,NIGHT) or t
    if mode=="queued kind" then template=obj(8,"DA_SwarmTemplate_Electricity") end
    h.Particles[1]=make(4601,template)
    if mode=="queued active free" then h.FreeParticles={0} end
    if mode=="queued active unloaded" then h.UnloadedParticles={0} end
    if mode=="queued invalid" then h.ActiveParticles={0,0} end
    if mode=="queued unknown" then h.ActiveParticles={0,17} end
    if mode=="queued vacant" then h.ActiveParticles={} end
    if returned then
      h.ActiveParticles,h.FreeParticles={},{0}
      if mode=="queued return unloaded" then h.FreeParticles,h.UnloadedParticles={},{0} end
      if mode=="queued return missing" then h.FreeParticles={} end
      if mode=="queued return duplicate key" then h.FreeParticles={0,0} end
      if mode~="queued return no BP" and mode~="queued return same instant" then
        host:death(k,mode=="queued return call" and "call" or "event")
      end
      if mode=="queued return twice" then host:death(k,"event") end
      if mode=="queued return spawn" then host:spawnEvent(k) end
    end
    now=now+.09;host.nextScan=now
    host:tick(now,w,me,h,mobs)
    expected=mode=="queued" or mode=="queued return" or mode=="queued guest reused"
    assert(not next(host.queuedNight) and not live[173],mode)
    if expected then
      assert(host.queuedCount.sent==1 and host.queuedCount[returned and "returned" or "active"]==1,mode)
      assert((returned and not live[221]) or (not returned and live[221] and host.localIds[k].id==221))
      assert(host:receive(pkt("j","q",epoch,host.seq,host.history.arena,173)),mode)
      assert(not host:receive(pkt("j","q",epoch,host.seq,host.history.arena,173)),mode)
      assert(not host:receive(pkt("j","q",epoch,host.seq,host.history.arena,221)),mode)
    else
      assert(not host.history.dead[173] and not next(dead),mode)
      assert(not host:receive(pkt("j","q",epoch,host.seq,host.history.arena,173)),mode)
      if mode=="queued unbound" then assert(host.queuedCount.active==1 and host.queuedCount.sent==0) end
      h.FreeParticles,h.UnloadedParticles,h.ActiveParticles={},{},{0}
      now=now+.12;host.nextScan=now
      host:tick(now,w,me,h,mobs)
      assert(not host.history.dead[173] and not next(dead),mode.." delayed false D")
    end
  end
  local total=0
  for n,f in pairs(dead)do
    total=total+1
    assert(expected and not live[n] and n~=176,mode.." emitted unproven D")
    if n~=182 and n<184 then assert(host.history.dead[n],"missing previous receipt") end
    if guest.links[n] then
      if mode=="guest reused" or mode=="queued guest reused" then
        members[guest.links[n].slot]={kind=NIGHT,x=1100,y=0,z=0,life={}}
      end
      assert(guest:receive(f))
      assert(not guest:receive(f),"duplicate death")
    end
  end
  local want=group and (mode=="mixed" and 10 or 13) or expected and 1 or 0
  assert(total==want,mode.." emitted "..total)
  if group then
    local n=mode=="mixed" and 7 or 10
    assert(host.replacements.exact==n and host.replacements.sent==n-1,mode)
  elseif mode=="unbound" or mode=="done" then
    assert(host.replacements.exact==1 and host.replacements.sent==0 and not host.history.dead[173])
    assert(table.concat(logs," "):find("exact=1 sent=0",1,true))
  end
  if expected then
    guest:tick(now,1,2,3,mobs)
    now=now+.12;guest.nextScan=now
    guest:tick(now,1,2,3,mobs)
    local okCount=(mode=="guest reused" or mode=="queued guest reused") and 0 or group and want-1 or want
    assert(guestCalls==okCount and ack==okCount,mode)
    local emitted=host.declared
    host.nextScan=now
    host:tick(now,w,me,h,mobs)
    assert(host.declared==emitted and not host.history.dead[221])
  end
  assert(hostCalls==0 and newborn==0 and traffic==0,mode)
end
local cases={"ordered","outside","player","call and event","unbound","reverse","no event","no spawn","call",
  "duplicate","twice","duplicate after","unkeyed","blind before","blind after","other template","template clone","wrong notice",
  "new notice","done","lost","stale","world","claimed","older epoch","private","corrupt","guest reused","wave","mixed",
  "queued","queued twice","queued unkeyed","offline","wrong role",
  "queued free","queued unloaded","queued short","queued bad list","queued clone","queued kind","queued invalid",
  "queued active free","queued active unloaded","queued unknown","queued vacant","queued next BP","queued next spawn",
  "queued next blind","queued next unkeyed","queued next hit","queued late","queued guest reused","queued return",
  "queued return free","queued return unloaded","queued return missing","queued return no BP","queued return same instant",
  "queued return duplicate key","queued return twice","queued return spawn","queued return call","queued unbound",
  "queued reconnect","queued offline","queued arena","queued done","queued receipt","queued stolen","queued slot"}
for _,mode in ipairs(cases)do trial(mode) end
print("PASS old Night D, exact replacement count, guest readback, simultaneous wave",#cases)

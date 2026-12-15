-- The shape of the 16th trace, with a model of the engine callbacks.
-- Real View, history, death handling and private-drop filter at each end.
-- The stream has no slot keys. Both key sets and the replacements are synthetic.
local E,View,Contact=require("enemy_sync"),require("swarm_view"),require("night_contact")
local NIGHT="DA_SwarmTemplate_Night"
local function packet(...)
  local a={...}
  for i=1,#a do a[i]=tostring(a[i]) end
  return a
end
local function obj(n,label)
  return {IsValid=function()return true end,GetAddress=function()return n end,
    GetFName=function()return {ToString=function()return label end}end}
end
local function point(x,y,z) return {x=x,y=y or 0,z=z or 0,kind=NIGHT} end
local function vec(p)return {X=p.x,Y=p.y,Z=p.z} end
local function param(v)return {get=function()return v end}end
local active
function FindAllOf(k)assert(k=="VoyageSwarmHandler");return {active} end
local mobs={reserved=function()return false end}
local function fixture(i)
  local x=({998,998,863,852,827,867,857,870,830,845})[i]
  return point(x,i*2),point(x+4,i*2),point(8420+i),2760+i
end
local function trial(mode,phase)
  local now,host,guest=100
  local queued=mode:match("^queued")
  local mixed=mode=="mixed" or mode=="queued mixed"
  local reconnect=mode=="queued reconnect"
  local function build(hid)
    local isHost=hid==1
    local w,me,h,t=obj(hid+10),obj(hid+20),obj(hid),obj(hid+30,NIGHT)
    local queue,removed,invalid={},{},0
    local a={queue=queue,removed=removed,handler=h}
    local function slot(k)return hid.."/"..k end
    a.slot=slot
    function me:GetWorld()return w end
    function me:K2_GetActorLocation()return vec(point(0,isHost and 0 or 1200)) end
    function h:GetWorld()return w end
    function h:GetFullName()return "TrialSwarm"..hid end
    function h:IsActorBeingDestroyed()return false end
    h.ActiveParticles,h.Particles,h.FreeParticles,h.UnloadedParticles={},{},{},{}
    h.KillCounters={ForEach=function(_,f)f(param(t),param(0))end}
    function a.put(k,p,source,clone)
      h.Particles[k+1]={SwarmTemplate=clone and obj(123,NIGHT) or t,
        Location=vec(p),Velocity=vec(point(0)),source=source}
    end
    function h:KillParticle(k)
      local n=h.Particles[k+1].source
      if isHost or not n or removed[n] or not a.e.applying then invalid=invalid+1;return false end
      for j,b in ipairs(h.ActiveParticles) do
        if b==k then
          removed[n]=true
          table.remove(h.ActiveParticles,j)
          h.FreeParticles[#h.FreeParticles+1]=k
          a.e:death(slot(k),"event")
          return true
        end
      end
      invalid=invalid+1
      return false
    end
    function h:SpawnParticle()invalid=invalid+1;return false end
    local log=function()end
    local api={now=function()return now end,log=log,nightSpawn=true,lifetime=true,continuity=true,
      shared=function()if not isHost then return true end end,
      hostOnline=function()return isHost end,
      peer=function()
        local p=point(0,isHost and 1200 or 0)
        p.owner,p.actor,p.reported=5,6,point(p.x,p.y)
        return p
      end,
      send=function(...)queue[#queue+1]=packet(...) end,
      localLoot=function(p,at)Contact.mark(a.e,p,at) end,
      loot=function(p)Contact.mark(a.e,p,now) end}
    a.e=E.new(api,View.new(log))
    if isHost then a.e:reset(true) end
    function a.scan()
      active=h
      return assert(a.e.v:scan(w,me,h,now))
    end
    function a.tick()
      active=h
      a.e.nextScan=now
      a.e:tick(now,w,me,h,mobs)
      assert(invalid==0,"unexpected guest reset, changed occupant, spawn or host mutation")
    end
    return a
  end
  host,guest=build(1),build(2)
  local H,C=host.e,guest.e
  local epoch,room=H.epoch,H.history.arena
  H.seq,H.nextId,H.lastB,H.beat=3517,254,3508,1e6
  C.epoch,C.seq,C.lastB,C.atB,C.beat=epoch,3517,3508,now,1e6
  C.stats={groups=1,unknown=0,active=76}
  assert(C.history:room(room))
  local function guestKey(i)return (7*i+phase)%11 end
  local far=point(-5400)
  for i=0,10 do
    guest.handler.ActiveParticles[i+1]=i
    guest.put(i,far)
  end
  for i=1,10 do
    local p,q=fixture(i)
    host.handler.ActiveParticles[i]=i-1
    host.put(i-1,p,193+i)
    guest.put(guestKey(i),q,193+i)
  end
  local before,other=host.scan(),guest.scan()
  H.history:observe(before,now,true)
  for i=1,10 do
    local k,n,g=host.slot(i-1),193+i,guest.slot(guestKey(i))
    local p,q,_,b=fixture(i)
    local a,r=before.members[k].life,other.members[g].life
    H.localIds[k]={life=a,id=n,p=p,t=now,seen=800,birth=b,late=true}
    assert(H:receive(packet("j","R",epoch,3517,n,b,"bound")))
    C.remote[n]={p=p,seq=3517,t=now,seen=800}
    C.links[n]={slot=g,prev=q,life=r,stamp=r,count=600,seq=3517,at=now}
    C.reserved[g],C.stamped[n],C.closed[n]=r,r,true
    C.births[n]={status="bound",seq=b,key=epoch.."/"..n,at=now-75,late=true}
    C.spent[epoch.."/"..n]=true
    C.history:bind(g,r,n,epoch,now,b,true)
    C.history.ids[n].firm=epoch
  end
  now=now+.05
  for i=1,10 do
    if mode~="no BP" then H:death(host.slot(i-1),"event") end
  end
  if mode=="blind" then H:uncertainSpawn() end
  for i=1,12 do
    local k=i-1
    if i>10 then host.handler.ActiveParticles[i]=k end
    local _,_,p=fixture(math.min(i,10))
    if mode~="no key" then H:spawnEvent(host.slot(k)) end
    if mixed and i==3 then H:spawnEvent(host.slot(k)) end
    if mixed and i==4 then H:death(host.slot(k),"event") end
    host.put(k,p,nil,mixed and i==2)
  end
  if queued then host.handler.ActiveParticles={10,11} end
  now=now+.075;host.tick()
  local activeCount=12
  if queued then
    assert(#host.queue==0 and H.declared==0 and H.queuedCount.sent==0)
    for i=1,10 do
      assert(not H.history.dead[193+i] and not H:receive(packet("j","q",epoch,H.seq,room,193+i)))
    end
    if reconnect then
      H:reset(true)
      assert(H.epoch~=epoch and H.history.arena==room and not next(H.queuedNight))
      H.beat=1e6
    end
    now=now+.035
    for i=1,10 do
      local k=i-1
      if mode=="queued return" or mixed and i>4 and i%2==0 then
        H:death(host.slot(k),"event")
        host.handler.FreeParticles[#host.handler.FreeParticles+1]=k
        activeCount=activeCount-1
      else
        host.handler.ActiveParticles[#host.handler.ActiveParticles+1]=k
      end
    end
    now=now+.085;host.tick()
    assert(not next(H.queuedNight) and H.replacements.exact==0)
    if mixed then assert(H.queuedCount.active==4 and H.queuedCount.returned==3) end
  end
  local reuses=mode=="reused" or mode=="late reuse" or mode=="queued reused" or mode=="queued late reuse"
  local reject=mode=="blind" or mode=="no key" or mode=="no BP" or reconnect
  local delayed=mode=="late" or mode=="late reuse" or mode=="queued late" or mode=="queued late reuse"
  local function change()
    local k=guestKey(5)
    guest.put(k,select(2,fixture(5)),nil)
    C:spawnEvent(guest.slot(k))
  end
  if reuses and not delayed then change() end
  local offered,ack={},{}
  for _,f in ipairs(host.queue) do
    local n=tonumber(f[5])
    assert(f[1]=="j" and f[2]=="D" and not offered[n] and n>=194 and n<=203)
    local p=fixture(n-193)
    assert(tonumber(f[7])==p.x and tonumber(f[8])==p.y and tonumber(f[9])==p.z)
    offered[n]=true
    if not delayed then assert(C:receive(f) and not C:receive(f)) end
  end
  guest.tick()
  if delayed then
    -- Hold D out of this stream. Old-generation q/x must still be safe,
    -- even if an occupant is replaced after transmission of x.
    for i=1,7 do
      now=now+.19;guest.tick()
      if i==6 then assert(#guest.queue==8) end -- the usual q budget
    end
    local sent=0
    for _,f in ipairs(guest.queue) do
      if f[2]=="q" then assert(H:receive(f));sent=sent+1 end
    end
    assert(sent==10)
    for _,f in ipairs(host.queue) do
      if f[2]=="x" then assert(C:receive(f) and not C:receive(f)) end
    end
    if reuses then change() end
    now=now+.10;guest.tick()
  end
  now=now+.12;guest.tick()
  for _,f in ipairs(guest.queue) do
    assert(f[1]=="j" and (f[2]=="R" or delayed and f[2]=="q"))
    if f[2]=="R" and f[7]=="removed" then
      local n=tonumber(f[5])
      assert(not ack[n] and guest.removed[n])
      ack[n]=true
    end
  end
  local count=0
  for i=1,10 do
    local n=193+i
    local proven=not reject and not (mixed and i>=2 and i<=4)
    assert((offered[n] or false)==proven and (H.history.dead[n]~=nil)==proven)
    local gone=proven and not (reuses and i==5)
    -- With D deliberately omitted, the old birth notification has expired
    -- by the time x arrives. That path verifies absence locally, without R.
    assert((guest.removed[n] or false)==gone and (ack[n] or false)==(gone and not delayed))
    if gone then count=count+1 end
  end
  local sent=reject and 0 or mixed and 7 or 10
  if queued then
    assert(H.queuedCount.active+H.queuedCount.returned==sent and H.queuedCount.sent==sent)
  else assert(H.replacements.exact==sent and H.replacements.sent==sent) end
  assert(C.taggedKills==count and #guest.handler.ActiveParticles==11-count and #host.handler.ActiveParticles==activeCount)
  assert(#(H.drops or {})==((mode=="no BP" or reconnect) and 0 or 10) and #(C.drops or {})==count)
  for _,e in ipairs({H,C}) do
    for _,d in ipairs(e.drops or {}) do
      local class="/Game/Blueprints/BP_DynamicMeshActor.BP_DynamicMeshActor_C"
      local name="/Game/Data/Assets/MaterialsFood/DA_Material_Bio_Organic.DA_Material_Bio_Organic"
      local function private(p,items)return Contact.personal(e,p,{class=class,items=items},now) end
      assert(private(d,name.."=1") and private(d,name.."=4"))
      assert(not private(far,name.."=1") and not private(point(8421),name.."=1"))
      assert(not private(d,name.."=5") and not private(d,"cargo=1") and not private(d,name.."=1;cargo=1"))
    end
  end
end
local cases={"exact","mixed","no key","blind","no BP","reused","late","late reuse",
  "queued","queued return","queued mixed","queued reused","queued reconnect","queued late","queued late reuse"}
for _,mode in ipairs(cases) do
  for phase=0,10 do trial(mode,phase) end
end
print("PASS simultaneous Night replacements, slot permutation, stale receipts and private drops",#cases*11)

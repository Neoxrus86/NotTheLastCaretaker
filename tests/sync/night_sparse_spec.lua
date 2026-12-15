-- Staggered long-range host samples from the same epoch. Timing and
-- coordinates are synthetic. Exercise both real history state machines.
local E=require("enemy_sync")
local night="DA_SwarmTemplate_Night"
local function pkt(...)
  local f={...}
  for i=1,#f do f[i]=tostring(f[i])end
  return f
end
local function pt(x)return {x=x,y=0,z=0}end
local function trial(mode,denied)
  local t,epoch,id,birth,arena=30,"2-3",7,22,"f-e-d"
  local c,h,reply
  local spawned,moves,removed,ack,queries,ready,reported=0,0,0,0,0,0,0
  local who=pt(14)
  who.actor,who.owner,who.reported=1,2,pt(14)
  local function observation()
    local p=pt(mode=="near" and 1350 or 3300)
    p.kind,p.life=night,{}
    return {origin=pt(0),members={k=p},clean=true,groups=1,unknown=0,active=1,unloaded=0,free=4}
  end
  local own,other=observation(),observation()
  local life,hostLife=own.members.k.life,other.members.k.life
  local function make(obs,isHost)
    local v={}
    function v:scan()return obs end
    function v:sameLife(k,stamp)return k=="k" and obs.members[k] and obs.members[k].life==stamp end
    function v:move()moves=moves+1;return false end
    function v:spawnNight()spawned=spawned+1;error("unexpected sparse birth")end
    function v:remove(k,kind,stamp)
      assert(not isHost and kind==night and stamp==life and self:sameLife(k,stamp))
      removed=removed+1
      if mode~="no readback" then obs.members[k]=nil end
      return true
    end
    local function send(...)
      local f=pkt(...)
      if isHost and f[2]=="x" then assert(not reply);reply=f end
      if not isHost then
        if f[2]=="q" then
          queries=queries+1
          h.seq=tonumber(f[4])
          h:receive(f)
        elseif f[2]=="R" and f[7]=="removed" then
          assert(tonumber(f[6])==birth and not own.members.k)
          ack=ack+1
        elseif f[2]=="R" and f[7]=="lost" then
          assert(tonumber(f[6])==birth and mode~="new record","stale receipt on a replacement")
        elseif f[2]=="K" or f[2]=="T" then reported=reported+1 end
      end
    end
    local e=E.new({now=function()return t end,peer=function()return who end,
        log=function(s)if s:find("resumed sparse Night",1,true)then ready=ready+1 end end,
        nightSpawn=true,lifetime=true,continuity=true,motion=true,shared=true,send=send},v)
    if isHost then e:reset(true);e.history.arena=arena else assert(e.history:room(arena)) end
    e.epoch,e.seq,e.lastB,e.beat,e.atB,e.mate=epoch,40,40,1e6,t,who
    e.stats={groups=1,unknown=0,active=110}
    e.history:bind("k",obs.members.k.life,id,epoch,t,birth,true)
    return e
  end
  h,c=make(other,true),make(own,false)
  local key=epoch.."/"..id
  c.stamped[id],c.reserved.k,c.closed[id],c.spent[key]=life,life,true,true
  c.births[id]={seq=birth,key=key,status="bound",at=t-1,late=true}
  c.remote[id]={p={x=3300,y=0,z=0,kind=night},seq=40,seen=12,t=t}
  local record=c.history.ids[id]
  local function scan(delta)
    t=t+delta
    c.nextScan=t
    h.history:observe(other,t,true)
    c:tick(t,1,2,3,{})
  end
  local function send(s,step)
    local p=own.members.k
    local seq=c.seq+step
    local x=mode=="near" and 1350 or 3300
    if mode=="jump" and s%2==0 then x=x+550 end
    p.x=x
    if mode=="distant" then p.x=p.x+390 end
    c.lastB,c.atB=seq-1,t
    c.motion={start=t-.15,lead=.08,ready=mode=="clock" and t-5 or t}
    local f=pkt("j","S",epoch,seq,id,night,x,0,0)
    if mode~="untimed" then
      for _,v in ipairs({"150","0","0","0"})do f[#f+1]=v end
    end
    assert(c:receive(f))
    assert(not c.remote[id].previous,"staggered S never creates an adjacent sample")
  end
  for s=1,(denied and 4 or 7)do
    scan(.12);scan(.12)
    if s==3 then
      if mode=="reuse" then own.members.k.life={} end
      if mode=="stamp" then c.stamped[id]={} end
      if mode=="reserved" then c.reserved.k={} end
      if mode=="wrong birth" then c.births[id].seq=birth+1 end
      if mode=="wrong key" then c.births[id].key="2-4/7" end
      if mode=="not spent" then c.spent[key]=nil end
      if mode=="unknown" then own.unknown=1 end
      if mode=="lost" then c.births[id].status="lost" end
      if mode=="damage" then c.damage.k=t end
      if mode=="actor" then who.actor=19 end
      if mode=="owner" then who.owner=13 end
      if mode=="raw" then who.reported.x=3220 end
      if mode=="blocked" then who.blockContact=true end
      if mode=="independent" then c.a.shared=false end
      if mode=="other epoch" then record.epoch="1-2" end
      if mode=="expired" then record.live=t-16 end
      if mode=="other room" then c.history:reset();assert(c.history:room("a-b-c")) end
      if mode=="before death" then c.history:observe(nil,t,true) end
    end
    send(s,mode=="stride" and 5 or s%3+2)
    if mode=="closed" and s>=3 then c.closed[id]=nil end
    scan(.08)
    if s<=3 or denied then
      assert(not c.links[id] and ready==0 and moves==0,mode)
    else
      assert(c.links[id] and c.links[id].life==life and c.links[id].count==s-3 and ready==1,mode)
    end
    assert(spawned==0 and reported==0 and removed==0)
  end
  if denied then return end
  -- The S to D duration is longer than the ordinary direct removal window.
  scan(.12);scan(.12);scan(.12)
  local seq=c.seq+3
  t=t+.057
  if mode~="host alive" then
    h:death("k","event")
    other.members.k=nil
    h.history:observe(other,t,true)
    assert(h.history.dead[id] and hostLife~=life)
  end
  assert(c:receive(pkt("j","D",epoch,seq,id,night,3300,0,0)))
  scan(.01)
  assert(not c.links[id] and c.removing[id] and c.removing[id].verify==record and removed==0)
  assert(not c:receive(pkt("j","x",epoch,seq,arena,id)),"unsolicited x")
  scan(.05)
  assert(removed==0 and queries>0)
  if mode=="host alive" then
    assert(not reply)
  else
    assert(reply and reply[2]=="x")
    assert(not c:receive(pkt("j","x",epoch,seq-1,arena,id)))
    assert(not c:receive(pkt("j","x",epoch,seq,"a-b-c",id)))
    if mode~="timeout" then
      assert(c:receive(reply) and not c:receive(reply))
    end
  end
  if mode=="replace after x" then own.members.k.life={} end
  if mode=="birth after x" then c.births[id].seq=123 end
  if mode=="new record" then
    local nextLife={}
    own.members.k.life=nextLife
    c.stamped[id],c.reserved.k=nextLife,nextLife
    c.births[id]={key=key,seq=birth+10,status="bound",at=t,late=true}
    c.history:bind("k",nextLife,id,epoch,t,birth+10,true)
  end
  if mode=="scope after x" then who.actor=22 end
  if mode=="missing after x" then own.members.k=nil end
  if mode=="dirty after x" then own.clean=false end
  if mode=="owner after x" then who.owner=42 end
  if mode=="damage after x" then c.damage.k=t end
  if mode=="reset after x" then c:reset(false) end
  scan(.08)
  assert(ack==0)
  for j=1,18 do scan(.12) end
  if mode=="normal" then assert(removed==1 and ack==1,mode)
  elseif mode=="no readback" then assert(removed==1 and ack==0,mode)
  else assert(removed==0 and ack==0,mode) end
  assert(spawned==0 and reported==0)
  if mode=="new record" then
    assert(c.history.ids[id]~=record and c.history.slots.k.life==own.members.k.life)
    assert(c.births[id].status=="bound")
  end
  if reply then assert(not c:receive(reply)) end
end
for _,mode in ipairs({"near","jump","distant","clock","untimed","stride","stamp","reuse","reserved",
    "wrong birth","wrong key","not spent","closed","unknown","lost","damage","actor","owner",
    "raw","blocked","independent","other epoch","expired","other room","before death"})do trial(mode,true) end
for _,mode in ipairs({"normal","host alive","timeout","replace after x","missing after x","scope after x",
    "dirty after x","birth after x","new record","damage after x","reset after x","owner after x","no readback"})do trial(mode) end
print("PASS suspended distant Night, sparse fresh samples, late D proof and generation changes")

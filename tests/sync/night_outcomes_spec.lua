
-- Synthetic particles, normal guest receive and follow paths. No engine.
local D=require("coop_diag")
local N=require("night_diag")
local E=require("enemy_sync")
local added,original={},D.add
D.add=function(domain,key,n)
  if domain=="night" then added[key]=(added[key] or 0)+(n or 1) end
end
local night="DA_SwarmTemplate_Night"
local function pt(x)return {x=x,y=0,z=0}end
local function trial(mode)
  added={}
  local t,epoch,id,birth=21,"2-7",7,5
  local sent,removed={},0
  local life={}
  local p=pt(640)
  p.kind,p.life=night,life
  local obs={origin=pt(0),clean=true,unknown=0,active=1,groups=1,members={slot=p}}
  local view={}
  function view:sameLife(slot,stamp)
    return slot=="slot" and stamp==life and obs.members.slot==p
  end
  function view:remove(slot,kind,stamp)
    assert(kind==night and self:sameLife(slot,stamp))
    removed=removed+1
    if mode~="retained" then obs.members.slot=nil end
    return true
  end
  local c=E.new({now=function()return t end,nightSpawn=true,shared=true,lifetime=true,
      send=function(_,op,epoch,seq,id,a,b)sent[#sent+1]=op=="R" and b or op end,
      log=function()end},view)
  c.epoch,c.seq,c.lastB,c.firstSeq,c.atB,c.beat=epoch,11,11,1,t,1000
  c.stats={groups=1,unknown=0}
  local function link(n,z)
    c.births[n]={seq=birth,at=t,status="bound"}
    c.stamped[n],c.reserved.slot,c.closed[n]=z,z,true
    c.links[n]={stamp=z,life=z,count=8,prev=p,slot="slot",at=t,seq=11}
    c.remote[n]={seq=11,p=p,t=t,seen=8}
  end
  local function receive(n,x)
    return c:receive({"j","D",epoch,"12",tostring(n),night,tostring(x or 640),"0","0"})
  end
  local function scan(dt)
    t=t+dt
    c:follow(t,obs,obs.members.slot and {{slot="slot",p=obs.members.slot,d=640^2}}or{})
  end
  link(id,life)
  if mode=="burst" then
    for n=1,300 do
      c.remote[n]={seq=11,p=p,t=t,seen=8}
      c.links[n],c.stamped[n],c.births[n],c.closed[n]=nil,nil,nil,nil
      assert(receive(n))
    end
    assert(added.d_no_pair==300 and added.d_end==300 and not added.d_watch)
  elseif mode=="cap" then
    for n=1,270 do link(n,{});assert(receive(n))end
    assert(added.d_unknown==14 and added.d_watch==256 and added.d_end==14)
    N.unavailable(c,t+81)
    assert(added.d_end==270 and added.d_unknown==270)
    N.unavailable(c,t+90)
    assert(added.d_end==270)
  elseif mode=="rejected" then
    assert(not receive(id,766))
    c.remote[id].t=t-.9
    assert(not receive(id))
    c.remote[id]=nil
    assert(not receive(id))
    c.remote[id]={seq=11,p=p,t=t,seen=8}
    assert(receive(id,765) and not receive(id,765))
    assert(added.d_far==1 and added.d_stale==2 and added.death==1 and added.d_watch==1)
  elseif mode=="blocked" or mode=="waiting" or mode=="natural" then
    c.births[id].status="blocked"
    c.stamped[id]=nil
    c.links[id]=mode=="natural" and {life=life}or nil
    if mode=="waiting" then c.waiting={id=id} end
    assert(receive(id))
    if mode=="blocked" then assert(added.d_no_pair==1)else assert(added.d_unknown==1)end
  elseif mode=="before" or mode=="overlap" or mode=="hit" or mode=="counter" or mode=="replace" then
    if mode=="hit" then c.damage.slot=t end
    c:death("slot",mode=="counter" and "counter" or "event")
    obs.members.slot=nil
    if mode=="overlap" then
      assert(receive(id))
      scan(.01)
      assert(added.d_overlap==1 and sent[1]=="lost")
    else
      scan(.01)
      assert(sent[1]=="G" and sent[2]=="lost")
      if mode=="replace" then c.stamped[id]={} end
      assert(receive(id))
      if mode=="before" then assert(added.d_first==1)
      else assert(added.d_unknown==1)end
    end
    assert(added.d_end==1 and not added.d_clear and removed==0)
  elseif mode=="direct" or mode=="retained" or mode=="changed" or mode=="incomplete" then
    assert(receive(id))
    scan(.01)
    assert(removed==1 and not added.d_end)
    if mode=="changed" then obs.members.slot=pt(640);obs.members.slot.life={} end
    if mode=="incomplete" then obs.clean=false end
    scan(.035)
    if mode=="direct" then
      assert(added.d_clear==1 and sent[1]=="removed")
      scan(.03)
      assert(added.d_end==1 and removed==1)
    else
      assert(not added.d_clear)
      N.unavailable(c,t+81)
      assert(added.d_unknown==1 and added.d_end==1)
    end
  else
    assert(receive(id))
    c.remote[id],c.links[id]=nil,nil
    local d={life=life,slot="slot",at=t+5,recovered=true}
    c.removing[id]=d
    if mode=="late" then c.stamped[id],c.births[id]=nil,nil
    elseif mode=="other life" then d.life={}
    elseif mode=="other birth" then c.births[id].seq=13
    elseif mode=="other stream" then c.epoch="3-6"
    elseif mode=="reconnect" then c.births={[id]={seq=birth,at=t,status="bound"}}
    elseif mode=="unbound" then c.stamped[id],c.births[id],d.recovered=nil,nil,nil
    elseif mode=="after expiry" then d.at=t+81
    else error(mode)end
    obs.members.slot=nil
    t=d.at
    scan(.04)
    if mode=="late" then assert(added.d_late==1 and not added.removed)
    elseif mode=="other stream" or mode=="reconnect" then assert(not added.d_end)
    else assert(added.d_unknown==1 and not added.d_late)end
    N.absent(c,id,d,t)
    assert((added.d_end or 0)<=1)
  end
  assert(not added.diag_guard,mode)
  assert((added.d_end or 0)==(added.d_clear or 0)+(added.d_first or 0)+(added.d_late or 0)
      +(added.d_overlap or 0)+(added.d_unknown or 0)+(added.d_no_pair or 0),mode)
end
for _,mode in ipairs({"direct","before","overlap","hit","counter","replace","retained","changed",
  "incomplete","late","other life","other birth","other stream","unbound","after expiry","blocked",
  "waiting","natural","rejected","burst","cap","reconnect"})do trial(mode)end
D.add=original
print("PASS guest death outcomes, no implied confirmation from absent counters or callbacks")

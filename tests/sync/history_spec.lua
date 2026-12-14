local E,H=require("enemy_sync"),require("swarm_history")
local night="DA_SwarmTemplate_Night"
local t,sent=1,{}
local function api()
  return {nightSpawn=true,shared=true,peer=function()return {x=500,y=500,z=0}end,lifetime=true,
    continuity=true,log=function()end,now=function()return t end,send=function(...)
      local a={}
      for i,v in ipairs{...} do a[i]=tostring(v) end
      sent[#sent+1]=a
    end}
end
local slot="w/3"
local id=7
local stamp={}
local view={active=true,removed=0}
function view:sameLife(k,x) return k==slot and x==stamp and self.active end
function view:remove(k,kind,x)
  assert(self:sameLife(k,x) and kind==night)
  self.removed=self.removed+1
  return true
end
local p={x=625,y=150,z=7,life=stamp,kind=night}
local o={members={[slot]=p},active=1,origin={x=0,y=0,z=0},clean=true,groups=1,unknown=0,confirmed={}}
local gone={members={},active=0,origin=o.origin,clean=true,groups=1,unknown=0,confirmed={}}
function view:scan()return o end
local host=E.new(api(),view)
host:reset(true)
local room=host.history.arena
local guest=E.new(api(),view)
local function packet(to,op,seq,...)
  local f={"j",op,host.epoch,tostring(seq)}
  for _,v in ipairs{...} do f[#f+1]=tostring(v) end
  return to:receive(f)
end
local function hello(n)
  host.seq=n
  assert(packet(guest,"B",n,1,1,1,0,0,0,room))
  guest.mate=guest.a.peer()
  guest.origin=o.origin
end
hello(5)
assert(not packet(guest,"B",6,1,1,1,0,0,0,room.."1"))
local old=host.epoch
host.nextId=id
for _,e in ipairs{host,guest}do
  e.history:observe(o,t,true)
  e.history:bind(slot,stamp,id,old,t,4,true)
end
guest.reserved[slot]=stamp
-- Same session: a short pause doesn't turn stale information into a
-- command. Two consecutive live frames are needed to bind the pair again.
local function tick(active)
  t=t+.18
  for _,e in ipairs{host,guest} do
    if active then e.history:observe(o,t,true) else e.history:offline(e,t) end
  end
end
for _=1,9 do tick(true) end
local function sample(seq)
  host.seq=seq
  assert(packet(guest,"S",seq,id,night,629,150,7))
  guest:resolve(t,o)
end
sample(6)
assert(not guest.links[id])
tick(true);sample(7)
assert(guest.links[id] and guest.links[id].stamp==stamp and guest.links[id].count==1)
-- A second transport in the same world keeps a monotonic identity. It
-- still requires explicit authorization by the host under the new epoch.
host:reset(true);guest:reset(false)
for _=1,12 do tick(false) end
assert(host.epoch~=old and host.nextId==id and host.history.arena==room)
assert(not host.history:reuse(slot,{},host.epoch))
assert(host.history:reuse(slot,stamp,host.epoch)==id)
assert(not host.history:reuse(slot,stamp,host.epoch))
hello(1)
for s=2,5 do tick(true);sample(s) end
assert(not guest.links[id])
assert(packet(guest,"M",5,id,5))
guest:resolve(t,o)
assert(guest.links[id] and guest.links[id].stamp==stamp and guest.births[id].status=="bound")
assert(sent[#sent][2]=="R" and sent[#sent][7]=="bound")

-- A confirmed host death while offline. An unsolicited X, another world,
-- a changed slot and a replay never authorize a removal.
host:reset(true);guest:reset(false)
for _=1,9 do tick(false) end
host.history:event(view,slot,t,"event")
t=t+.16
host.history:observe(gone,t,false)
guest.history:observe(o,t,false)
hello(1)
assert(host.history.dead[id])
assert(not packet(guest,"x",1,room,id))
guest:resolve(t,o)
local query=sent[#sent]
assert(query[2]=="q" and query[5]==room)
assert(not packet(host,"q",1,"1-a-b",id))
assert(not packet(host,"q",1,room,id+1))
assert(host:receive(query))
assert(not host:receive(query))
local answer=sent[#sent]
assert(answer[2]=="x" and not packet(guest,"x",1,room,id+1))
assert(guest:receive(answer) and not guest:receive(answer) and view.removed==0)
view.active=false
guest:resolve(t,o)
assert(view.removed==0)
view.active=true
guest:resolve(t,o)
assert(view.removed==1 and guest.removing[id].recovered)
guest:resolve(t,o)
assert(view.removed==1)
local function noProof(mode)
  local j=H.new(true,5)
  j:observe(o,t,true)
  j:bind(slot,stamp,id,"1-1",t,1)
  if mode~="missing" then j:event(view,slot,t,mode=="call" and "call" or "event") end
  if mode=="reused" then
    o.members[slot]={kind=night,life={}}
    j:observe(o,t+.1,false)
    o.members[slot]=p
  end
  if mode=="unclean" then j:observe(nil,t+.05,false) end
  j:observe(gone,t+(mode=="long gap" and .75 or .2),false)
  assert(not j.dead[id] and not j.ids[id])
end
for _,why in ipairs{"missing","call","reused","unclean","long gap"} do noProof(why) end
guest:reset(false)
guest.history:bind(slot,stamp,id,old,t,4,true)
assert(not guest.history.ids[id])
hello(2)
guest.history:bind(slot,stamp,id,host.epoch,t,4,true)
guest:reset(false)
assert(packet(guest,"B",3,1,1,1,0,0,0,"ab-0-1") and not guest.history.ids[id])
assert(not guest:receive(answer))
-- Keep a hard bound on the offline observation window and death ledger.
local j=H.new(true,7)
j:observe(o,t,true)
j:bind(slot,stamp,id,old,t,4,true)
for i=1,500 do j:observe(o,t+i*.2,false) end
assert(not j:observing(t+100) and not j.slots[slot])
for i=1,400 do j:receipt(i,t) end
assert(#j.order==256 and not j.dead[1] and j.dead[400])
print("Short pause, new epoch, explicit host death, stale receipts and slot reuse OK")

-- A real join can start with queued S/M packets from before the guest read
-- its first B. Existing contacts must wait for a reply in the current epoch.
local Sync=require("enemy_sync")
local now=0
local sent={}
local p={x=1800,y=0,z=10,kind="DA_SwarmTemplate_Night",life={},born=false}
local origin={x=0,y=0,z=0}
local v={scan=function()
 return {members={a=p},origin=origin,clean=true,groups=1,active=1,unknown=0,unloaded=0,free=59}
end}
local api={now=function()return now end,peer=function()return origin end,
 log=function()end,send=function(...)sent[#sent+1]={...}end,nightSpawn=true,lifetime=true}
local e=Sync.new(api,v)
local function steps(n)
 for i=1,n do now=now+.21;e:tick(now,1,2,3,{}) end
end
local function replies()
 local n=0
 for _,f in ipairs(sent) do if f[2]=="M" then n=n+1 end end
 return n
end
local function ack(ep,n)
 return e:receive({"j","A",ep,tostring(n),"1","0","1","0","0"})
end
e:reset(true)
steps(20)
assert(e.seq==20 and replies()==0)
assert(not ack(e.epoch,21) and not ack("1-1",19))
steps(4);assert(replies()==0)
local old=e.epoch
assert(ack(old,22))
steps(4);assert(replies()==0)
steps(1);assert(replies()==1)
local birth=e.localIds.a.birth
assert(birth==29 and e:receive({"j","R",old,"29","1","29","bound"}))
steps(7);assert(replies()==1)
e:reset(true);sent={}
steps(12);assert(not ack(old,10))
steps(6);assert(replies()==0)
assert(ack(e.epoch,15))
steps(20);assert(replies()==8)
print("PASS late swarm waits for current guest, five extra frames, no repeat after ACK, bounded retries and reset")

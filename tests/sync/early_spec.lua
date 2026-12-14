-- Synthetic timing cases. Confirm the exact spawned copy four times even after D.
local E=require("enemy_sync")
local run=function(E,frames,fault,pending)
 local d=frames[#frames]
 local s=frames[#frames-1]
 local id=assert(tonumber(d[5]))
 local stamp,slot={},'k'
 local t,erased=10,0
 local k=d[6]
 local point={kind=k,x=tonumber(s[7]),y=tonumber(s[8]),z=tonumber(s[9]),pk=4,life=stamp,born=true}
 local function dupe(p)return {x=p.x,y=p.y,z=p.z,kind=p.kind}end
 local status,initialized
 local view={
   sameLife=function(_,slot,v)return v==stamp and slot=="k" and (not initialized or fault~='failed') end,
   birthMatches=function(_,c,p)return p~=nil and p.life==stamp and p.born end,
   move=function()return false end,
   remove=function(_,s1,k1,v)assert(v==stamp and s1=='k' and k1==k);erased=erased+1;return true end
 }
 local e=E.new({log=function()end,now=function()return t end,
    send=function(j,op,epoch,seq,who,birth,val)if op=='R' then status=val end end,
    lifetime=true,nightSpawn=true},view)
 e.epoch=d[3];e.seq=tonumber(frames[1][4])-1;e.atB=t;e.lastB=e.seq;e.beat=80
 local o={unknown=0,clean=true,origin={x=point.x+1200,y=point.y,z=point.z},active=1,members={k=point}}
 local rows={{p=point,slot="k",d=1200^2}}
 for i=1,#frames-1 do assert(e:receive(frames[i]));t=t+.094 end
 local key=e.epoch.."/"..id
 e.births[id]={key=key,at=t-.3,seq=e.seq-1}
 e.spent[key]=true;e.reserved.k=true;e.closed[id]=true
 e.waiting={id=id,c={slot="k",tid=8},target=dupe(point),at=t-.13}
 if not pending then e:follow(t,o,rows);assert(status=="bound");t=t+.05 end
 initialized=true
 local f={}
 for i,x in ipairs(d)do f[i]=x end
 if fault=='epoch' then f[3]='1-1' end
 if fault=='wrong' then f[5]='919' end
 if fault=='back' then f[4]=s[4] end
 if fault=='invalid' then f[7]=tostring(tonumber(f[7])+555) end
 if fault=='old' then t=t+.91 end
 if fault=='kind' then f[6]='other' end
 if fault~='absent' then e:receive(f) end
 if fault=='expiry' then t=t+.47 end
 if fault=='local' then point.x=point.x+520 end
 if fault=='dirty' then o.clean=false end
 if fault=='unknown' then o.unknown=1 end
 if fault=='identity' then point.life={} end
 if fault=='permission' then e.spent[key]=nil end
 if fault=='closed' then e.closed[id]=nil end
 if fault=='paused' then e.a.nightSpawn=false end
 if fault=='stop' then e:reset(false) end
 if fault=='few' then e.remote[id].seen=1 end
 local moment=t
 for i=1,6 do
   if erased==0 then
    if i==2 then
      if fault=='missing' then o.members={};rows={} end
      if fault=='recycle' then point.life={} end
      if fault=='reserve' then e.reserved.k={} end
      if fault=='stamp' then e.stamped[id]={} end
      if fault=='diff' then point.kind="wrongtype" end
      if fault=='shift' then point.x=point.x+175 end
      if fault=='timeout' then t=t+.36 end
      if fault=='anonymous' and e.links[id] then e.links[id].stamp=nil end
      if fault=='notbound' then e.births[id].status="lost" end
    end
    e:follow(t,o,rows)
    if erased>0 then
     assert(i>=(pending and 4 or 3) and t-moment<.45 and not e:receive(d))
     t=t+.06;o.members={};e:follow(t,o,{})
     assert(status=="removed" and e.taggedKills==1)
    end
   end
   t=t+.061
 end
 return erased
end
local faults={"valid","epoch","wrong","back","invalid","old","kind","absent","expiry","local","dirty","unknown","identity","permission","closed","paused","stop","few","missing","recycle","reserve","stamp","diff","shift","timeout","anonymous","failed","notbound"}

local n=0
for size=2,4 do
 local t={}
 for i=1,size+1 do
   local x=i<=size and i*7 or size*7
   t[i]={"j",i<=size and "S" or "D","42-1",tostring(20+i),"8","DA_SwarmTemplate_Night",tostring(x),"152","56"}
 end
 for _,waiting in ipairs({true,false}) do
   for _,case in ipairs(faults)do
     assert(run(E,t,case,waiting)==(case=="valid" and 1 or 0),case)
     n=n+1
   end
 end
end
assert(n==168)
print("PASS short life D while spawning or just bound, 6 timed completions and 162 protected cases")

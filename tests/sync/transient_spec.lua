-- Hold an eligible offer briefly when a peer transform becomes unavailable.
-- The ordinary validity, spacing and capacity gates must remain in force.
local E=require("enemy_sync")
local function run(case)
 local now,n,shared=10,0,true
 local z={x=0,y=0,z=0}
 local api={now=function()return now end,log=function()end,send=function()end,
   nightSpawn=true,lifetime=true,peer=function()return z end,shared=function()return shared end}
 local e=E.new(api,{spawnNight=function(_,p)
   assert(case=="valid" and p.x==1871 and shared)
   n=n+1
   return {slot="new",initial=false}
 end})
 e.epoch="6-4";e.seq=80;e.mate=z
 local o={origin=z,groups=1,clean=true,active=48,unknown=0,members={}}
 e:tryBirth(now,o)
 local p={x=2140,y=0,z=0,kind="DA_SwarmTemplate_Night"}
 local b={at=9.38,seq=73,key="6-4/31",late=true}
 local r={t=10,p=p,seen=8,seq=80}
 e.births[31]=b;e.remote[31]=r
 for i=1,35 do e.calls[i]=now-2 end
 e.mate=nil;now=10.12
 e:tryBirth(now,o);assert(n==0 and not b.status)
 shared=false;e.mate=z;now=10.25;r.t=now
 e:tryBirth(now,o);assert(n==0 and not b.status)
 now=10.39;shared=true;r.t=now;r.seq=83;p.x=1871
 if case=="never" then e.mate=nil;shared=false;now=11.12;r.t=now end
 if case=="permanent" then shared=false;now=11.13;r.t=now end
 if case=="stale" then r.t=9.12 end
 if case=="ended" then r.ended=now end
 if case=="old" then b.at=1 end
 if case=="crowd" then o.active=189 end
 if case=="conflict" then o.members.k=p end
 if case=="close" then p.x=24 end
 if case=="far" then p.x=4300 end
 if case=="dirty" then o.clean=false end
 if case=="unknown" then o.unknown=5 end
 if case=="closed" then e.closed[31]=true end
 if case=="consumed" then e.spent[b.key]=true end
 if case=="paused" then api.nightSpawn=false end
 if case=="unloaded" then e:reset(false);assert(not e.lastShared) end
 if case=="full" then for i=36,132 do e.calls[i]=10 end end
 e:tryBirth(now,o);e:tryBirth(now+.01,o)
 if case=="valid" then assert(n==1 and e.spent[b.key])
 else assert(n==0,case) end
end
for _,f in ipairs({"valid","never","permanent","stale","ended","old","crowd","conflict","close","far","dirty","unknown","closed","consumed","paused","unloaded","full"})do run(f) end
print("PASS one missing peer observation then inactive spawner, safe recovery and 16 refused cases")

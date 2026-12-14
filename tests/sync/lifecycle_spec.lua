-- Final link retirement after spatial divergence, and guest-only loss repair.
-- The fixtures use no real installed game files or network endpoints.
local E=require("enemy_sync")
local n="DA_SwarmTemplate_Night"
local function at(x,token)return {kind=n,x=x,y=0,z=0,life=token,pk=1}end
local function drift(mode)
 local now,wire,motion,erased,ok=10,{},0,0,true
 local life={}
 local view={
   sameLife=function(_,k,t)return k=="k" and t==life and ok end,
   move=function(_,k,kind,x,y,z,t,step)
     assert(k=="k" and kind==n and t==life and not step)
     motion=motion+1
     return true
   end,
   remove=function(_,k,kind,t)
     assert(k=="k" and kind==n and t==life and ok)
     erased=erased+1
     return true
   end
 }
 local c=E.new({now=function()return now end,send=function(...)wire[#wire+1]={...}end,
    lifetime=true,nightSpawn=true,log=function()end},view)
 c.epoch="1-3";c.seq=51;c.lastB=48;c.beat=200;c.atB=now
 c.origin=at(-500);c.mate=at(-650)
 c.stamped[7]=life;c.reserved.k=life
 c.births[7]={at=7,seq=16,status="bound"}
 local p=at(400,life)
 local r=at(mode=="distant" and 1850 or mode=="nearSwap" and 425 or 1250)
 c.links[7]={at=now-.12,slot="k",prev=at(401,life),count=10,stamp=life,life=life,seq=50}
 c.remote[7]={p=r,seq=51,t=now,first=16,seen=10}
 local obs={origin=c.origin,clean=true,unknown=0,active=1,members={k=p}}
 local rows={{p=p,slot="k"}}
 if mode=="close" then c.mate=at(350) end
 if mode=="hostClose" then obs.origin=at(1175) end
 if mode=="single" then c.links[7].count=1 end
 if mode=="anonymous" then c.links[7].stamp=nil end
 if mode=="swap" or mode=="nearSwap" then c.stamped[7]={} end
 if mode=="nearSwap" then c.links[7].seq=51 end
 if mode=="different" then p.life={} end
 if mode=="reserve" then c.reserved.k={} end
 if mode=="disabled" then c.a.lifetime=false end
 if mode=="reuse" then ok=false end
 if mode=="bad" then obs.clean=false end
 if mode=="unknown" then obs.unknown=1 end
 if mode=="interrupted" then c.links[7].at=now-.72 end
 c:follow(now,obs,rows)
 if mode=="normal" then assert(c.links[7] and motion==1 and erased==0) end
 if mode=="close" or mode=="hostClose" or mode=="distant" then
   assert(motion==0 and c.links[7])
 end
 now=now+.11
 local pkt={"j","D",c.epoch,"52","7",n,tostring(r.x),"0","0"}
 if mode=="timeout" then now=now+1.3
 else assert(c:receive(pkt));assert(not c:receive(pkt)) end
 if mode=="newAfter" then p.life={} end
 if mode=="jump" then p.x=p.x+345 end
 if mode=="unclean" then obs.clean=false end
 c:follow(now,obs,rows)
 now=now+.11
 obs.members=mode=="failedDelete" and {k=p} or {}
 c:follow(now,obs,mode=="failedDelete" and rows or {})
 if mode=="failedDelete" then
   now=now+.4;c:follow(now,obs,rows)
   assert(erased==1 and c.taggedKills==0)
   return
 end
 assert(erased==c.taggedKills and erased<=1)
 if erased==1 then
   assert(wire[#wire][7]=="removed" and not c:receive(pkt))
   return true
 end
 return false
end
for _,m in ipairs({"normal","close","hostClose","distant"})do assert(drift(m),m)end
for _,m in ipairs({"single","anonymous","reserve","swap","nearSwap","different","reuse","disabled",
  "bad","unknown","interrupted","timeout","newAfter","jump","unclean","failedDelete"})do assert(not drift(m),m)end
print("PASS verified remote D through drift, no warp near either player, 16 invalid or unconfirmed cases")
local function repair(mode)
 local now,life,offered=23,{},{}
 local h=E.new({now=function()return now end,log=function()end,nightSpawn=true,lifetime=true,
   send=function(_,op,ep,seq,id,birth)
     if op=="M" or op=="N" then
       assert(op=="M" and id==8 and birth>=93 and seq>=birth and now>=28.7)
       offered[id]=true
     end
   end},{})
 h:reset(true);h.seq=40;h.nextId=7;h.beat=100;h.firstGuestFrame=5
 h.origin=at(-800);h.mate=at(0)
 local p=at(550,life)
 local a={id=7,seen=16,p=p,t=now,life=life,reply="bound",birth=16}
 h.localIds.k=a;h.receipts[7]={at=now,birth=16}
 local function receive(op,id,seq,...)return h:receive({"j",op,h.epoch,tostring(seq),tostring(id),...})end
 local status="lost"
 if mode=="stray" then status="reported"
 elseif mode=="claim" or mode=="badclaim" then
   status="reported"
   assert(not receive("T",7,40,n,mode=="claim" and "0" or "?", "0","0"))
 elseif mode~="alone" then
   assert(receive("G",7,40,n,"event","0"))
   assert(not receive("G",7,40,n,"event","0"))
 end
 if mode=="mismatch" then h.seq=41 end
 if mode=="removed" then status="removed" end
 local b=mode=="badbirth" and "15" or "16"
 local res=receive("R",7,h.seq,b,status)
 assert(res==(mode~="badbirth"))
 assert(not receive("R",7,h.seq,b,status))
 if mode=="expired" or mode=="nopeer" then h.mate=nil end
 if mode=="near" then h.mate=at(450) end
 if mode=="far" then h.mate=at(-2000) end
 if mode=="once" then a.repaired=true end
 if mode=="confirmed" then a.claimed=true end
 if mode=="processing" then h.claims[7]={t=now} end
 if mode=="inactive" then h.a.nightSpawn=false end
 local obs={clean=mode~="badscan",origin=h.origin,members={k=p},unknown=0}
 for i=1,(mode=="expired" and 220 or 65)do
   now=now+.11
   if i==181 then h.mate=at(0) end
   if i==15 and mode=="dead" then
     h:death("k","event");obs.members={};h:publish(now,obs,{},{})
     assert(h.nextId==7 and not h.localIds.k and not next(offered))
     return false
   end
   h:publish(now,obs,{{slot="k",p=p,d=1350^2}},{})
   if i<=47 then assert(h.nextId==7) end
 end
 if offered[8] then
   local x=h.localIds.k
   assert(x.id==8 and x.repaired and h.nextId==8 and x.life==life)
   assert(receive("R",8,h.seq,tostring(x.birth),"bound"))
   assert(receive("G",8,h.seq,n,"call","0"))
   assert(receive("R",8,h.seq,tostring(x.birth),"lost"))
   for i=1,70 do
     now=now+.11;h:publish(now,obs,{{slot="k",p=p,d=1350^2}},{})
   end
   assert(h.nextId==8 and not x.missing)
   return true
 end
 assert(h.nextId==7 and not next(offered))
 return false
end
assert(repair("good") and repair("claim"))
for _,m in ipairs({"stray","alone","mismatch","badbirth","near","far","nopeer","confirmed","processing",
    "badscan","inactive","once","dead","expired","removed","badclaim"})do assert(not repair(m),m)end
print("PASS exact survivor re-offered once after grace, no reissue for 16 unrelated/unsafe cases")

local function route(stress)
 local now=10
 local token,velocity={},0
 local view={sameLife=function(_,slot,q)return slot=="k" and q==token end,
  move=function(_,slot,kind,x,y,z,u,step)
    assert(u==token and not step)
    velocity=velocity+1;return true
  end}
 local e=E.new({lifetime=true,nightSpawn=true,shared=stress~="private",now=function()return now end,
                log=function()end,send=function()end},view)
 local p=at(2000,token)
 local dest=at(stress=="extreme" and 8451 or 5200)
 local here=at(stress=="through" and 3860 or 100)
 e.mate=at(stress=="other" and 3100 or stress=="near" and 1780 or -100)
 e.seq=40;e.atB=now;e.beat=90;e.epoch="2-8";e.lastB=40
 e.links[8]={slot="k",count=12,stamp=token,life=token,at=now-.1,prev=p,seq=39}
 e.stamped[8]=token;e.births[8]={seq=11,status="bound",at=1};e.reserved.k=token
 for i=1,9 do
   now=now+.1
   e.remote[8]={p=dest,seq=40+i,t=now-(stress=="lag" and .42 or 0),seen=stress=="short" and 3 or 18}
   e:follow(now,{origin=here,members={k=p},unknown=0,clean=true},{{slot="k",p=p}})
   if i<=5 then assert(velocity==0) end
 end
 assert(e.links[8] and e.residual.n==9 and e.residual.large==9)
 if stress=="near" then assert(e.closeError.n==9 and e.farError.n==0) end
 if stress=="good" then assert(e.farError.n==9 and e.closeError.n==0) end
 return velocity
end
assert(route("good")==4)
for _,s in ipairs({"private","near","extreme","through","other","lag","short"})do assert(route(s)==0,s)end
print("PASS long path velocity only, both avatars protected, bad or stale observations ignored")

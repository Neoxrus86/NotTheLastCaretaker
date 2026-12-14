-- Centimetre offsets from a recorded exchange. Only the guest position
-- was subtracted. Sample 515, kill and readback are from two real worlds.
local E=require("enemy_sync")
local function trial(case,delta)
 local now,erased,matched=10,0,0
 local stamp={}
 local kind="DA_SwarmTemplate_Night"
 local function pt(x,y,z)
   return {x=x,y=y,z=z,kind=kind,life=stamp}
 end
 local host,mate=pt(213,614,0),pt(0,0,0)
 local view={
    sameLife=function(_,slot,s)return slot=="k" and s==stamp and case~="wrong-life" end,
    remove=function(_,slot,k,life)
      assert(slot=="k" and k==kind and life==stamp)
      erased=erased+1;return true
    end
 }
 local e=E.new({now=function()return now end,log=function(l)
     if l:find("guest frame matched",1,true) then matched=matched+1 end
   end,send=function()end,nightSpawn=true,lifetime=true},view)
 e:reset(true)
 e.seq,e.epoch,e.mate,e.origin,e.nextId=514,"1-4",mate,host,46
 local a={id=46,life=stamp,birth=466,reply="bound",seen=14,t=now-.1,p=pt(-153,-189,-67)}
 e.localIds.k=a
 e.receipts[46]={birth=466,at=now-2}
 local o={clean=true,origin=host,groups=1,active=1,unknown=0,unloaded=0,free=0,members={}}
 local function publish(p)
   o.members.k=p
   e:publish(now,o,{{p=p,slot="k",d=800^2}},{})
 end
 if case=="dirtyframe" then o.clean=false end
 if case=="unbound" then a.reply=nil end
 if case=="host-close" then host.x,host.y=33,53 end
 if case=="wrong-pos" then publish(pt(-194,-193,-67)) else publish(pt(-175,-193,-67)) end
 o.clean=true
 local step=delta or 1
 for i=1,step do
   now=now+.088
   o.clean=case~="dirtywire"
   if case=="gap" then now=now+.23 end
   if case=="moved" then mate.x=113 end
   if case=="displaced" then publish(pt(-346,-199,-67))
   elseif case=="edge" then publish(pt(-179,-193,-67))
   else publish(pt(-196,-199,-67)) end
 end
 o.clean=true
 local f={"j","K",e.epoch,"515","46",kind,"12","-218","-56"}
 if case=="other" then f[5]="47" end
 if case=="unknown" then o.unknown=1 end
 if case=="type" then f[6]="Other" end
 if case=="wrong-epoch" then f[3]="8-1" end
 if case=="missing" then f[4]="514" end
 if case=="other-frame" then f[4]="516" end
 if case=="duplicate" then e.receipts[46].done=true end
 if case=="other-birth" then e.receipts[46].birth=23 end
 if case=="unconfirmed" then e.receipts[46]=nil end
 if case=="late" then now=now+.47 end
 if case=="touch" then f[2]="T" end
 if case=="pause" then e.a.nightSpawn=false end
 if case=="disabled" then e.a.lifetime=false end
 if case=="peer-lost" then e.mate=nil end
 if case=="guest-far" then mate.y=49 end
 if case=="minimal" then a.seen=4 end
 if case=="normal" then f[7]="-57" end
 local accepted=e:receive(f)
 if accepted then
   assert(not e:receive(f))
   assert(e:receive({"j","R",e.epoch,"515","46","466","reported"}))
 end
 now=now+.077
 o.members.k=pt(-208,-208,-67)
 if case=="dirty" then o.clean=false end
 if case=="reused" then o.members.k.life={} end
 if case=="gone" then o.members.k=nil end
 if case=="dead" then e.dead.k=true end
 if case=="warp" then o.members.k=pt(-335,-208,-67) end
 if case=="stall" then now=now+.22 end
 if case=="cancel" then e.a.nightSpawn=false end
 if case=="peer-disconnect" then e.mate=nil end
 if case=="peer-ran" then mate.x=108 end
 if case=="approach" then o.origin=pt(45,113,0) end
 if case=="invalidated" then a.frames=nil end
 if case=="reset" then e:reset(true) end
 e:applyClaims(now,o)
 if erased==1 then assert(not e:receive(f)) end
 e:applyClaims(now+.01,o)
 assert(erased==matched+(case=="normal" and 1 or 0),case)
 return erased
end
for i=1,4 do assert(trial("valid",i)==1,"lag "..i) end
assert(trial("valid",5)==0)
assert(trial("edge")==1 and trial("normal")==1)
local faults={"dirtyframe","unbound","host-close","wrong-pos","dirtywire","gap","moved",
  "displaced","other","unknown","type","wrong-epoch","missing","other-frame","duplicate",
  "other-birth","unconfirmed","late","touch","pause","disabled","peer-lost","guest-far",
  "minimal","dirty","reused","gone","dead","warp","stall","cancel","peer-disconnect",
  "peer-ran","approach","invalidated","reset","wrong-life"}
for _,c in ipairs(faults) do assert(trial(c)==0,c) end
print("PASS lagged K exact host frame, normal and boundary, replay blocked, "..(#faults+1).." exclusions")

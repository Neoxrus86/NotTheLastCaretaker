-- Real counters, synthetic burst. The per-kind quotas are independent of
-- the recorder's global window. The total counts omitted observation attempts.
local d=require("coop_diag")
local total,events={},{}
d.add=function(name,key)
  assert(name=="night")
  total[key]=(total[key] or 0)+1
end
d.event=function(name,key)
  assert(name=="night")
  events[key]=(events[key] or 0)+1
end
local n=require("night_diag")
local e={host=true,epoch="safe",seq=2,births={},links={},receipts={},localIds={},
         mate={x=40,y=0,z=30}}
local obs={origin={x=1,y=1,z=1}}
for i=1,11 do
  local at=(i-1)*2
  e.localIds={{p={kind="DA_SwarmTemplate_Night",x=20,y=11,z=2},
              id=i,t=at,birth=i,seen=3,reply="bound"}}
  n.scan(e,at,obs,{})
end
assert(events.focus==8 and events.scope==8 and total.cut_focus==3)
for i=1,15 do
  n.damage(e,7,1,1,1,.1)
  n.claim(e,7,"K",1,0,2,.01)
  n.gap(e,7,1,1,2)
  n.offer(e,7,1,false,false)
  n.light(21+i*.25,1,i%2)
  n.light(21+i*.25,1,i%2) -- unchanged state
end
assert(events.life==12 and events.damage==8 and events.claim==12 and events.lamp==6)
assert(total.cut_life==5 and total.cut_damage==7 and total.cut_gap==13)
assert(total.cut_claim==3 and total.cut_lamp==9 and total.suppressed==40)
assert(total.lamp==15 and not total.diag_guard)
n.light(27,2,1)
assert(events.lamp==7 and total.suppressed==40)
n.light(52,1,0)
assert(events.lamp==8 and total.suppressed==40)
print("PASS six night detail quotas and independent lamp resets")

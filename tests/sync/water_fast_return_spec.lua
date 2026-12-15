-- Preserve a prior fast reference, with zero credit, after an equal slow series.
local Debt=require("water_debt")
local function offer(shared,remote,haveFast)
 local d=Debt.new(.5,true)
 local seq,ask,due,rtt=0
 local function common(t)return math.max(0,math.min(shared,(t-15)*shared))end
 local function later(t)return math.max(0,math.min(1.5,(t-24)*.5))end
 for i=1,1500 do
  local t=i/25
  local own=10+t-common(t)-(remote and 0 or later(t))
  d:sample(t,own,"C","one",1,2,"playing")
  if i%22==0 then
   seq=seq+1
   rtt=((t<8 and haveFast) or t>=24)and .24 or .32
   ask=d:request(t,rtt>.25)
   due=i+(rtt==.24 and 6 or 8)
  elseif i==due then
   local at=t-rtt/2
   local h=10+at-common(at)+(remote and later(at)or 0)
   local step=d:evaluate(t,own,{value=h,rtt=rtt,t=t,seq=seq,health=t>32 and ask==true})
   if step then assert(step==.045 and t>32 and d.accepted>=.7);return true end
  end
 end
 return false
end
for _,s in ipairs({0,.15,.20,.50})do
 assert(not offer(s,true,true),"host progress alone must not create credit")
 assert(not offer(s,false,false),"a missing fast reference must stay absent")
 assert(offer(s,false,true),("lost valid fast measurements after shared %.2fs stall"):format(s))
end
print("PASS fast loss after a shared stall on a slower link, no borrowed credit")

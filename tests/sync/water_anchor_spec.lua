-- Equal clocks after a shared slowdown must not leave credit for a
-- subsequent host-only jump, even if the network timing class changed.
local Debt=require("water_debt")
local function loss(t,start)return math.max(0,math.min(.5,(t-start)/2))end
local function offered(shared,localLoss,nextAt,path)
 local d=Debt.new(.5,true)
 local ask,seq=nil,0
 local rtt,due
 for i=1,2500 do
  local t=i/25
  local c=10+t-(shared and loss(t,15)or 0)-(localLoss and loss(t,nextAt)or 0)
  d:sample(t,c,"C","one",1,2,"playing")
  if i%22==0 then
   seq=seq+1
   local fast=t>=17 and t<nextAt and (path=="fast"or path=="mixed"and seq%2==0)
   rtt,due=fast and .24 or .32,i+(fast and 6 or 8)
   ask=d:request(t,not fast)
  elseif i==due then
   local at=t-rtt*.5
   local h=10+at-(shared and loss(at,15)or 0)+(localLoss and 0 or loss(at,nextAt))
   local step=d:evaluate(t,c,{value=h,rtt=rtt,t=t,seq=seq,wide=t>nextAt+6 and ask=="wide"})
   if step then return true end
  end
 end
 return false
end
for _,nextAt in ipairs({24,60})do
 assert(offered(false,true,nextAt) and not offered(false,false,nextAt))
 assert(offered(true,true,nextAt),"fresh local loss ignored")
 for _,path in ipairs({"slow","fast","mixed"})do
  assert(not offered(true,false,nextAt,path),"stale shared loss on "..path)
 end
end
print("PASS fresh local loss after shared slowdown and no stale wide credit")

-- A delayed pair can arrive on separate, normally spaced frames.
local Clock=require("world_clock")
local original=os.clock
local function noop()end
local function run(samples,lead)
 local now=0
 os.clock=function()return now end
 local actor={WorldTime=500,TimeOffset=350,IsActorBeingDestroyed=function()return false end}
 local clock=Clock.new(noop,function()return true end)
 clock.actor=actor
 local world,writes={},{}
 clock:tick(now,world,"C",noop,lead)
 for seq,s in ipairs(samples)do
  actor.WorldTime=actor.WorldTime+s[1]-now
  now=s[1]
  clock:receive({"wt",tostring(seq),("%.6f"):format(500+now+s[2]),"350"},"C")
  local before=actor.WorldTime
  clock:tick(now,world,"C",noop,lead)
  assert(actor.TimeOffset==350)
  if actor.WorldTime~=before then writes[#writes+1]={now,actor.WorldTime-before} end
 end
 os.clock=original
 return writes
end
local function once(v,t,delta)
 assert(#v==1 and v[1][1]==t and math.abs(v[1][2]-delta)<1e-5)
end
-- No RTT estimate. The next fresh sample cancels the apparent guest lead.
assert(#run({{.3,0},{.6,0},{5,-1.75},{5.27,-1.75},{5.55,0}})==0,"split backlog rewound clock")
-- A previous suspicion cannot confirm a new one after recovery or expiry.
assert(#run({{.3,-2},{.6,-2},{.9,0},{1.5,-2},{1.8,-2}})==0,"recovered")
assert(#run({{.3,-2},{.6,-2},{4.1,-2},{4.4,-2}})==0,"expired")
-- A persistent lead must still converge, even with intermittent packets.
once(run({{.3,-2},{.6,-2},{1.2,-2},{1.5,-2},{1.8,-2}}),1.8,-2)
once(run({{.3,-2},{1.4,-2},{1.7,-2},{2.8,-2},{3.1,-2}}),3.1,-2)
-- Fresh RTT and forward corrections retain the original timing.
once(run({{.3,-2},{.6,-2}},.08),.6,-1.92)
once(run({{.3,27},{.6,27}}),.6,27)
print("PASS split clock backlog, confirmation expiry, persistent lead and forward correction")

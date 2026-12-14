-- Synthetic local coordinates in cm. No engine, captures or clocks required.
local E=require("enemy_sync")
local kind="DA_SwarmTemplate_Night"
local function scenario(mode)
  local t,life,removed=10,{},0
  local peer={x=0,y=0,z=0,actor=3,owner=2,foot={x=0,y=0,z=0}}
  local home={x=900,y=0,z=0}
  local selected=true
  local e=E.new({
    now=function()return t end,send=function()end,log=function()end,
    peer=function()return peer end,contact=function()end,
    target=function()return selected end,assignment=function()return selected end,
    lifetime=true,nightSpawn=true
  },{
    sameLife=function(_,slot,l)return slot=="a" and l==life end,
    remove=function(_,slot,k,l)
      assert(slot=="a" and l==life and k==kind)
      removed=removed+1
      return true
    end
  })
  e:reset(true)
  e.seq,e.beat,e.epoch,e.origin=74,20,"1-1",home
  local function point(x,y,z) return {x=x,y=y,z=z,pk=4,life=life,kind=kind} end
  e.localIds.a={id=3,p=point(19,0,-61),life=life,seen=15,birth=37,reply="bound",t=t}
  e.receipts[3]={birth=37,at=t-.8}
  local function observe(p,rival)
    local obs={origin=home,members={a=p},clean=true,groups=1,unknown=0,active=1}
    if rival then obs.members.b=point(p.x+100,p.y,p.z) end
    return obs,{{slot="a",p=p,d=800000}}
  end
  local pass=mode:find("^pass")
  local path=pass and {45,50,52,41,36,15,4,-11,-22,-39} or {20,21,22}
  for n,x in ipairs(path) do
    t=t+.11
    e.mate=peer
    if mode=="pass-abrupt" and n>=6 then x=-42 end
    if mode=="pass-owner" and n==7 then peer.owner=8 else peer.owner=2 end
    e:publish(t,observe(point(x,0,-60),n==3 and mode=="rival" or n==7 and mode=="pass-crowd"))
  end
  local seq=tostring(e.seq)
  t=t+.06
  local coords={
    opposite={"-100","0","31"},angled={"76","52","31"},
    across={"112","0","14"},high={"100","0","45"},far={"110","0","44"}
  }
  local c=coords[mode] or (pass and {"97","0","-45"} or {"100","0","31"})
  local f={"j","T","1-1",seq,"3",kind,c[1],c[2],c[3]}
  assert(e:receive(f))
  if mode~="no-ack" then assert(e:receive({"j","R","1-1",seq,"3","37","reported"})) end
  local start=t
  peer={x=0,y=110,z=0,actor=3,owner=2,foot={x=0,y=330,z=0},blockContact=true}
  local function tick(dt,y,z,on)
    t=start+dt
    selected=on
    if dt>.15 then peer.y,peer.blockContact=330,false end
    local p=point(pass and -39 or 22,y,z)
    if mode=="replaced" and dt>=.87 then p.life={} end
    local obs,rows=observe(p)
    e.mate=peer
    e:applyClaims(t,obs)
    if dt<1.86 then assert(removed==0,mode) end
    if removed==0 then e:publish(t,obs,rows,{}) end
  end
  tick(.06,5,-60,true)
  tick(.24,20,-60,true)
  tick(.45,40,-60,true)
  tick(.66,60,-60,true)
  tick(.87,92,-60,true)
  tick(1.08,115,-60,true)
  tick(1.28,125,-60,mode=="no-release" or mode=="late-release")
  tick(1.48,170,-40,mode=="no-release")
  if mode=="timeout" or pass then
    tick(1.69,180,-35,false)
    tick(1.91,200,-20,false)
    tick(2.03,242,-10,true)
    tick(2.17,280,10,true)
  else
    tick(1.68,242,-10,true)
    tick(1.86,280,10,mode~="one-return")
  end
  return removed
end
assert(scenario("late-return")==1)
assert(scenario("pass-return")==1)
for _,mode in ipairs({"rival","opposite","no-ack","replaced","no-release","one-return",
    "late-release","timeout","angled","across","high","far","pass-owner","pass-crowd","pass-abrupt"})do
  assert(scenario(mode)==0,mode)
end
print("PASS isolated contact after a step, delayed reacquisition and negative controls")

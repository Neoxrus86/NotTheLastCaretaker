-- Check the packet order on a real guest tick between two scheduled scans.
-- No game callback writes the wire. Only a clean scan can report the event.
local E=require("enemy_sync")
local night="DA_SwarmTemplate_Night"
local function point(x,y,z,l)
  return {kind=night,x=x,y=y or 0,z=z or 0,life=l,pk=5}
end
local function guest(mode)
  local t,stamp,wire,n=10,{}, {},0
  local view={}
  function view:sameLife(k,l) return k=="s" and l==stamp and mode~="reused" end
  function view:scan()
    n=n+1
    local blocked=mode=="dirty"
    return {origin=point(330),members={},groups=1,active=0,unloaded=0,clean=not blocked,
      unknown=blocked and 1 or 0}
  end
  local e=E.new({
    now=function()return t end,log=function()end,nightSpawn=true,lifetime=true,
    send=function(k,x,_,seq,id)
      assert(k=="j" and seq==76 and id==7)
      wire[#wire+1]=x
    end,
    contact=function()if mode~="nohit" then return true,point(96) end end
  },view)
  e.epoch,e.seq,e.beat,e.nextScan,e.nextLog="1-1",76,100,t+.12,100
  e.stamped[7]=stamp
  e.births[7]={status="bound",seq=25,at=t-.9}
  e.links[7]={slot="s",stamp=stamp,life=stamp,count=11,at=t-.04,prev=point(95)}
  e.remote[7]={t=t-.08,seq=76,p=point(30)}
  e:death("s",mode=="counter" and "counter" or "event")
  assert(#wire==0 and n==0)
  t=t+.03
  e:tick(t)
  wire[#wire+1]="P"
  t=t+.04
  e:tick(t)
  if mode=="clean" then
    assert(table.concat(wire)=="TRP" and n==1)
  elseif mode=="dirty" then
    assert(n==1 and not table.concat(wire):find("T"))
  else
    assert(n==0 and table.concat(wire)=="P")
  end
end
for _,mode in ipairs({"clean","dirty","nohit","counter","reused"})do guest(mode) end

-- A short turn immediately below the peer. The trajectory brackets the
-- reported direction. It is insufficient without release and reacquisition.
local function test(mode,middle)
  local t,life,removed,selected=10,{},0,true
  local mover={x=0,y=0,z=0,actor=8,owner=2,foot=point(0),poseEpoch=9}
  local home=point(890)
  local e=E.new({
    now=function()return t end,log=function()end,send=function()end,
    peer=function()return mover end,target=function()return selected end,contact=true,
    assignment=function()return selected end,nightSpawn=true,lifetime=true
  },{
    sameLife=function(_,k,l)return k=="s" and l==life end,
    remove=function(_,k,kind,l)
      assert(k=="s" and kind==night and l==life)
      removed=removed+1
      return true
    end
  })
  e:reset(true)
  e.epoch,e.seq,e.beat,e.origin="1-1",50,100,home
  e.localIds.s={id=7,life=life,p=point(-20,-40,-60,life),seen=18,reply="bound",birth=10,t=t}
  e.receipts[7]={at=t,birth=10}
  local function obs(p)
    return {origin=home,groups=1,members={s=p},clean=true,active=1,unknown=0},{{slot="s",p=p,d=800000}}
  end
  local path={{-20,-43},{-11,-50},{-4,-54},{1,-58},{5,-53},{8,-43},{10,-31},{15,-20},{14,1},{15,22}}
  for i,xy in ipairs(path)do
    t=t+.1
    mover.actor=mode=="changed" and i==5 and 9 or 8
    local x,y=xy[1],xy[2]
    if mode=="same" and i>=8 then y=math.abs(y) end
    if mode=="vertical" and i==9 then x,y=1,0 end
    if mode=="fast" and i==5 then x=x+55 end
    selected=not (mode=="break" and i==6)
    local o,r=obs(point(x,y,-65,life))
    if mode=="pair" and i==7 then o.members.other=point(-101,35,0,{}) end
    e.mate=mover
    e:publish(t,o,r,{})
  end
  t=t+.045
  local seq=tostring(e.seq-(middle and 1 or 0))
  local x=mode=="opposite" and "-105" or "105"
  local z=mode=="high" and "43" or "8"
  local jump={x=0,y=0,z=0,actor=8,owner=2,foot=point(0,330),poseEpoch=10,blockContact=true}
  if mode=="order" then mover=jump end
  assert(e:receive({"j","T","1-1",seq,"7",night,x,"0",z}),mode)
  if mode~="unpaired" then
    assert(e:receive({"j","R","1-1",seq,"7","10","reported"}))
  end
  mover=jump
  for i,y in ipairs({28,52,93,135,169,209,236,263}) do
    t=t+.115
    if i>1 then mover.y,mover.blockContact=330,false end
    e.mate=mover
    selected=i==1 or i>=7 or mode=="held"
    if mode=="last" and i==8 then selected=false end
    local o,r=obs(point(14,y,-42,life))
    e:applyClaims(t,o)
    if i<8 then assert(removed==0,mode) end
    if removed==0 then e:publish(t,o,r,{}) end
  end
  return removed
end
for _,middle in ipairs({false,true})do
  assert(test("valid",middle)==1)
  for _,why in ipairs({"pair","changed","same","vertical","fast","break","opposite","high","order","unpaired","held","last"})do
    assert(test(why,middle)==0,why)
  end
end
print("PASS prioritized guest scan, two host samples for a turn and missed-evidence controls")

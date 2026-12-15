-- The isolated 68C65E72 trace: ID 86, N 1076, R bound 1090, R lost
-- at 1095. Only relative host displacements and intervals are retained.
-- Guest samples after the logged -13,-19,+1120 cm separation, scan timing,
-- poses, and engine readback are modeled. No native game or live transport.
local E=require("enemy_sync")
local id,kind,birth,epoch=86,"DA_SwarmTemplate_Night",1076,"4-3"
-- seq, elapsed seconds, dx/dy/dz, modeled local height, velocity if timed.
local trace={
  {1090,.113,0,0,0,-2100},
  {1091,.113,38,1,-214,-2220},
  {1092,.113,26,13,-235,-2330},
  {1095,.383,-25,23,-864,-2480,-277,28,35},
  {1098,.345,23,-81,-844,-3500,-49,-433,74},
  {1101,.355,97,-49,-932,-4550,-63,-419,51},
  {1104,.390,-36,-183,40,-5150,-97,-410,175},
  {1107,.440,-37,-123,88,-5148,-68,-199,225},
  {1110,.376,-59,-36,70,-5078,-305,-37,230},
  {1113,.376,-130,11,73,-5005,-446,69,229},
  {1116,.372,-162,22,84,-4921,-449,40,232},
  {1119,.390,-188,10,98,-4823,-428,72,234},
  {1122,.374,-133,52,85,-4738,-304,190,235},
  {1125,.412,-83,82,90,-4648,-141,215,235},
}
local function pkt(...)
  local f={...}
  for i=1,#f do f[i]=tostring(f[i]) end
  return f
end
local function point(x,z)return {x=x,y=0,z=z or 0} end
local function trial(mode)
  local t,key,stamp=30,epoch.."/"..id,{}
  local watch,restored,moves,marks,removed,spawned,lost,confirmed,traffic=0,0,0,0,0,0,0,0,0
  local peer=point(-500)
  peer.actor,peer.owner,peer.reported=3,4,point(-500)
  local p=point(950,-2100)
  p.kind,p.life=kind,stamp
  local own={origin=point(0),clean=true,unknown=0,groups=1,active=1,free=8,unloaded=0,members={k=p}}
  local view={}
  function view:scan()return own end
  function view:birthMatches(c,m)return c.slot=="k" and m==p and m.life==stamp end
  function view:sameLife(slot,life)
    return own.members[slot] and own.members[slot].life==life
  end
  function view:move()moves=moves+1;return false end
  view.drive,view.approach,view.shortfall=view.move,view.move,view.move
  function view:spawnNight()spawned=spawned+1;error("second spawn") end
  function view:remove(slot,k,life)
    assert(slot=="k" and k==kind and life==stamp and self:sameLife(slot,life))
    removed=removed+1
    own.members.k=nil
    return true
  end
  local function send(_,op,ep,seq,n,b,status)
    if op=="R" then
      assert(n==id and b==birth and ep==epoch,"wrong receipt")
      if status=="lost" then lost=lost+1
      elseif status=="removed" then assert(not own.members.k);confirmed=confirmed+1
      else assert(status=="bound");marks=marks+1 end
    elseif op~="A" and op~="Y" then traffic=traffic+1 end
  end
  local e=E.new({now=function()return t end,peer=function()return peer end,send=send,
    nightSpawn=true,lifetime=true,continuity=true,motion=true,shared=true,log=function(message)
      if message:find("observing Night descent",1,true) then watch=watch+1 end
      if message:find("resumed Night descent",1,true) then restored=restored+1 end
    end},view)
  e.epoch,e.seq,e.lastB,e.beat,e.atB,e.mate=epoch,1089,1085,1e6,t,peer
  e.stats={groups=1,unknown=0,active=88}
  assert(e.history:room("1-2-3"))
  local b={seq=birth,key=key,late=mode=="late M",at=t-1.8}
  e.births[id],e.closed[id],e.spent[key],e.reserved.k=b,true,true,true
  e.waiting={id=id,at=t,c={slot="k",initial=false},target=point(950,-2100)}
  e.remote[id]={seq=1089,first=birth,seen=14,p={kind=kind,x=917,y=17,z=-2097},t=t}
  local function scan()
    e.nextScan=t
    e:tick(t,1,2,3,{})
  end
  local x,y,z=950,0,-2287
  local fixed
  for j,row in ipairs(trace)do
    local seq,dt=row[1],row[2]
    x,y,z=x+row[3],y+row[4],z+row[5]
    local a,bx,c=p.x,p.y,p.z
    local parts=j>=4 and 3 or 1
    local xx=x-(j==4 and 13 or 0)
    local yy=y-(j==4 and 19 or 0)
    local height=row[6]
    if mode=="horizontal" and j==4 then xx=x+140 end
    if mode=="too high" and j==4 then height=z+1400 end
    if mode=="still apart" and j>6 then height=z+480 end
    for u=1,parts do
      t=t+dt/parts
      p.x,p.y,p.z=a+(xx-a)*u/parts,bx+(yy-bx)*u/parts,c+(height-c)*u/parts
      if u<parts then scan() end
    end
    if j==4 then
      if mode=="nearby" then own.origin.z=-2000 end
      if mode=="older" then e.links[id].boundAt=t-1 end
      if mode=="unshared" then e.a.shared=false end
      if mode=="foreign" then e.history.ids[id].birth=birth+1 end
    end
    if j==6 then
      if mode=="different slot" then own.members.k=nil;own.members.new=p end
      if mode=="reuse" then p.life={} end
      if mode=="unknown" then own.unknown=1 end
      if mode=="unclean" then own.clean=false end
      if mode=="owner" then peer.owner=7 end
      if mode=="actor" then peer.actor=8 end
      if mode=="reported" then peer.reported.z=-4500 end
      if mode=="blocked" then peer.blockContact=true end
      if mode=="damage" then e:hit("k") end
      if mode=="clock gap" then t=t+.5 end
      if mode=="stamp" then e.stamped[id]={} end
      if mode=="reserve" then e.reserved.k={} end
      if mode=="birth" then b.seq=birth+1 end
      if mode=="replace" then e.births[id]={seq=birth,key=key,status="bound",at=t} end
      if mode=="reuse id" then
        local other=point(x,z)
        other.kind,other.life,other.y=kind,{},y
        own.members.other=other
        e.reserved.other=other.life
        e.history:bind("other",other.life,id,epoch,t,birth+1,false)
      end
      if mode=="expired" then e.descents[id].start=t-6 end
      if mode=="near return" then own.origin.z=-4100 end
      if mode=="local jump" then p.z=p.z-720 end
      if mode=="world" then e.history:reset();assert(e.history:room("4-5-6")) end
      if mode=="reset" then
        e:reset(false)
        assert(not next(e.descents) and not e.history.ids[id] and e.spent[key])
        return
      end
    end
    e.lastB,e.atB=seq-1,t
    e.motion={start=t-.15,lead=.08,ready=t}
    local f=pkt("j","S",epoch,seq,id,kind,x,y,z)
    if row[7] and not (j==4 and mode=="untimed" or j==6 and mode=="no motion") then
      for _,v in ipairs({150,row[7],row[8],row[9]})do f[#f+1]=tostring(v) end
    end
    if j==6 and mode=="D while watching" then
      local r=e.remote[id]
      f=pkt("j","D",epoch,seq,id,kind,r.p.x,r.p.y,r.p.z)
    end
    assert(e:receive(f),mode)
    scan()
    if j==1 then assert(marks==1 and e.links[id].count==1) end
    if j==4 then
      if mode=="late M" or mode=="horizontal" or mode=="too high" or mode=="nearby" or mode=="older"
          or mode=="unshared" or mode=="foreign" or mode=="untimed" then
        assert(lost==1 and watch==0 and removed==0 and traffic==0 and spawned==0,mode)
        return
      end
      assert(watch==1 and lost==0 and not e.links[id] and not e.history.ids[id],mode)
      fixed=moves
    end
    if j>=4 and j<=11 then
      assert(moves==fixed and removed==0 and traffic==0 and spawned==0 and marks==1,mode)
      if j<11 then assert(not e.links[id] and restored==0,mode)end
    end
    if j==6 and mode~="restore" and mode~="still apart" then
      assert(not e.descents[id] and not e.links[id] and restored==0,mode)
      if mode=="birth" or mode=="replace" then assert(lost==0,mode) end
      if mode=="reuse id" then
        assert(lost==0 and e.history.ids[id].birth==birth+1)
        t=t+.12
        assert(e:receive(pkt("j","S",epoch,e.seq+1,id,kind,x,y,z)))
        scan()
        assert(not e.links[id] and e.history.ids[id].birth==birth+1 and removed==0)
      end
      return
    end
    if j==11 and mode=="restore" then
      assert(e.links[id].count==1 and e.links[id].stamp==stamp and e.links[id].slot=="k")
      assert(e.history.ids[id].life==stamp and not e.history.ids[id].firm)
    end
  end
  if mode=="still apart" then
    assert(not e.links[id] and restored==0 and moves==fixed and removed==0 and traffic==0)
    return
  end
  assert(e.links[id].count==4 and restored==1 and lost==0 and marks==1)
  t=t+.12
  assert(e:receive(pkt("j","D",epoch,e.seq+1,id,kind,x,y,z)))
  scan()
  assert(removed==1 and confirmed==0)
  t=t+.10;scan()
  assert(removed==1 and confirmed==1 and lost==0 and marks==1 and traffic==0 and spawned==0)
end
local cases={"restore","late M","horizontal","too high","nearby","older","unshared","foreign","untimed",
  "different slot","reuse","unknown","unclean","owner","actor","reported","blocked","damage","clock gap",
  "stamp","reserve","birth","replace","reuse id","expired","near return","local jump","no motion",
  "world","D while watching","reset","still apart"}
for _,mode in ipairs(cases) do trial(mode) end
print("PASS Night 86 read-only descent, exact birth only, blocked paths and verified readback",#cases)

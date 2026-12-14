-- Reordered observations around a guest step. Table fixtures exercise the
-- real pose parser, frame ring, proof, receipt matching and host-side kill.
local Presence,C,E,Boats=require("peer_presence"),require("night_contact"),require("enemy_sync"),require("boats")
local function obj(id)
  local t={}
  function t:GetAddress()return id end
  function t:IsValid()return true end
  function t:IsActorBeingDestroyed()return false end
  function t:IsAlive()return true end
  function t:K2_GetActorLocation()return {X=self.x or 0,Y=self.y or 0,Z=self.z or 0} end
  return t
end
local world,me,other,pc,c=obj(1),obj(2),obj(3),obj(4),obj(5)
function me:GetWorld()return world end
function other:GetWorld()return world end
function other:GetController()end
function other:GetActorEnableCollision()return false end
other.bCanBeDamaged=false
me.x=900
pc.Pawn=me
function pc:IsLocalController()return true end
function c:GetOwner()return other end
c.Enabled,c.AttractedParticles=true,{12}
other.VoyageSwarmAttractor=c
local w={controller=pc,avatar=function()return other end,deck=Boats}
local s=Presence.new(function()end,w)
w.peer4=s
local night="DA_SwarmTemplate_Night"
local function at(x,l) return {x=x,y=0,z=0,pk=12,kind=night,life=l} end
local own=obj(6)
own.Enabled=true
function own:GetOwner()return me end
me.VoyageSwarmAttractor=own

local function scenario(mode)
  local t,life,removed=17,{},0
  local function peer(now)return C.peer(w,now)end
  local function target(now,p)return C.target(w,now,p)end
  local function assignment(now,p)return C.assignment(w,now,p)end
  local e=E.new({now=function()return t end,send=function()end,log=function()end,
    peer=peer,target=target,assignment=assignment,contact=C.verify,nightSpawn=true,lifetime=true},
    {sameLife=function(_,k,l)return k=="slot" and l==life end,
     remove=function(_,k,kind,l)
       assert(k=="slot" and l==life and kind==night)
       removed=removed+1
       return true
     end})
  e:reset(true)
  e.seq,e.beat,e.epoch=83,100,"1-3"
  s:reset()
  other.x,me.x=0,900
  own.AttractedParticles=mode=="shared-key" and {12} or {}
  own.Enabled=mode~="own-off"
  local home=at(me.x)
  local function pose(x,tail) s:pose(t,tostring(x)..",0,0,0,0,"..(tail or "0,0,0")) end
  pose(0)
  e.mate,e.origin=peer(t),home
  local b={id=7,seen=20,p=at(-40,life),birth=26,reply="bound",life=life,t=t}
  e.localIds.slot=b
  e.receipts[7]={birth=26,at=t}
  local function observation(x,crowd)
    local p=at(x,life)
    local obs={origin=home,members={slot=p},clean=true,unknown=0}
    if crowd then obs.members.rival=at(x+93,{}) end
    return obs,{{slot="slot",p=p,d=100000}}
  end
  local function frame(x,rival)
    t=t+.1
    e.mate=peer(t)
    local obs,rows=observation(x,rival)
    e:publish(t,obs,rows,{})
  end
  c.AttractedParticles=mode=="one" and {} or {12}
  frame(-45)
  c.AttractedParticles=mode=="bad-tail" and {12,-1} or {12}
  frame(-65,mode=="crowd")
  own.Enabled,own.AttractedParticles=true,{}
  local seq=tostring(e.seq)
  if mode=="later-rival" then frame(-75,true) end
  if mode=="later-shared" then
    own.AttractedParticles={12}
    frame(-75)
    own.AttractedParticles={}
  end
  if mode=="later-release" then
    c.AttractedParticles={}
    frame(-75)
  end
  if mode=="prior" then frame(-75) end
  if mode=="late" then t=t+.42 end
  if mode=="before" then pose(-334) end
  local f={"j","T","1-3",seq,"7",night,mode=="opposite" and "40" or "-86","0","0"}
  if mode=="wrongframe" then f[4]=tostring(e.seq-1) end
  if mode:sub(1,7)=="direct-" then
    local branch=mode:sub(8)
    if branch=="early-step" or branch=="early-run" then
      pose(-334,branch=="early-run" and "1,0,600" or "1,0,0")
      other.x=-176
    end
    e.nextScan=t+.16
    assert(e:receive(f))
    assert(e.nextScan>t)
    local function tick()
      t=t+.05
      e.mate=peer(t)
      local o=observation(-60,false)
      e:applyClaims(t,o)
    end
    if branch=="split" then
      tick()
      assert(removed==0 and e.claims[7])
    end
    local reported={"j","R","1-3",seq,"7","26","reported"}
    if branch=="birth" then reported[6]="27" end
    if branch=="lost" then reported[7]="lost" end
    if branch=="sequence" then reported[4]=tostring(e.seq-1) end
    if branch~="missing" then e:receive(reported) end
    if branch=="valid" or branch=="split" then assert(e.nextScan<=t) end
    if branch=="retry" then
      c.AttractedParticles={-1}
      tick()
      assert(removed==0 and not e.claims[7])
      c.AttractedParticles={12}
      frame(-60)
      t=t+.05
      f[4],reported[4]=tostring(e.seq),tostring(e.seq)
      assert(e:receive(f) and e:receive(reported))
    end
    if branch=="conflict" then own.AttractedParticles={12} end
    if branch=="corrupt" then c.AttractedParticles={12,-1} end
    if branch=="disabled" then own.Enabled=false end
    if branch=="late-step" or branch=="late-run" then
      pose(-334,branch=="late-run" and "1,0,600" or "1,0,0")
      other.x=-176
    end
    if branch=="walk" then pose(-12,"0,0,185");other.x=-10 end
    if branch=="changed" then other.GetAddress=function()return 45 end end
    if branch=="switched" then me.GetAddress=function()return 51 end end
    tick()
    if branch=="missing" then t=t+.4;tick();assert(not e.claims[7]) end
    other.GetAddress=function()return 3 end
    me.GetAddress=function()return 2 end
    return removed
  end
  assert(e:receive(f),mode)
  assert(not e:receive(f))
  if mode~="noack" then
    local ack={"j","R","1-3",seq,"7",mode=="birth" and "27" or "26",mode=="lost" and "lost" or "reported"}
    local ok=e:receive(ack)
    assert(ok==(mode~="birth"))
  end
  local to=mode=="far" and -420 or -334
  if mode=="batch" then pose(195) end
  if mode=="damaged" then s:pose(t,"unknown") end
  if mode=="sprint" then pose(to,"0,0,500") end
  pose(to,mode=="run" and "0,0,500" or "1,0,0")
  local function tick(x,n)
    t=t+((mode=="gap" and n==3) and .35 or .115)
    if n>=3 then
      other.x=to
      if mode=="second" and n==5 then other.x=to-80 end
      if mode=="bounce" and n==4 then pose(0) end
      pose(other.x)
    end
    c.AttractedParticles=(n<3 or n>=5 or mode=="noRelease") and {12} or {}
    if mode=="blend-conflict" then own.AttractedParticles=n==1 and {12} or {} end
    if n==3 then
      if mode=="unreadable" then c.AttractedParticles={-1} end
      if mode=="host" then own.AttractedParticles={12} end
      if mode=="owner" then other.GetAddress=function()return 45 end end
    end
    if mode=="tail-return" and n==6 then c.AttractedParticles={12,-1} end
    if mode=="duplicate" and n==6 then c.AttractedParticles={12,12} end
    if mode=="oneReturn" and n==6 then c.AttractedParticles={} end
    local obs,rows=observation(x,mode=="rival" and n==4)
    if mode=="dirty" and n==3 then obs.clean=false end
    if mode=="replace" and n==4 then obs.members.slot.life={} end
    if mode=="reset" and n==4 then e:reset(true);return end
    e.mate=assert(peer(t))
    e:applyClaims(t,obs)
    if n<6 then assert(removed==0,mode) end
    if not e.localIds.slot or removed~=0 then return end
    e:publish(t,obs,rows,{})
  end
  for n,x in ipairs({-85,-95,-110,-170,-236,-254})do tick(x,n) end
  other.GetAddress=function()return 3 end
  assert(removed<=1)
  return removed
end

for _,m in ipairs({"valid","split","retry","walk"})do assert(scenario("direct-"..m)==1,m) end
for _,m in ipairs({"birth","sequence","lost","missing","conflict","disabled","corrupt","changed","switched",
    "early-step","early-run","late-step","late-run"}) do assert(scenario("direct-"..m)==0,m) end
assert(scenario("exact")==1)
assert(scenario("prior")==1)
for _,m in ipairs({"one","crowd","late","before","wrongframe","opposite","noack","birth","lost",
    "run","far","gap","second","unreadable","host","owner","noRelease","oneReturn","rival","dirty","replace","reset",
    "shared-key","own-off","bad-tail","tail-return","duplicate","batch","damaged","sprint","bounce","later-rival","later-shared",
    "later-release","blend-conflict"})do
  assert(scenario(m)==0,m)
end
print("PASS step after impact, exact receipt, release, two fresh targets and negative controls")

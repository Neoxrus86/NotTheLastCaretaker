-- Passive Night gap diagnostics follow one host lifetime after G 0 + R lost.
-- A test double supplies the already observed positions. No UE or sockets.
local Enemy=require("enemy_sync")
local night="DA_SwarmTemplate_Night"
local function run(mode)
  local t,life=100,{}
  local p={x=64,y=0,z=-55,life=life,pk=19,kind=night}
  local home={x=1200,y=0,z=0}
  local m={x=0,y=0,z=0,actor=25,owner=26,reported={x=0,y=0,z=0}}
  local obs={origin=home,groups=1,active=1,unloaded=0,free=99,unknown=0,clean=true,members={k=p}}
  local warning,ending,death,offer=0,nil,0,0
  local valid,requested=true,false
  local view={
    scan=function()return obs end,
    sameLife=function(_,k,v)return k=="k" and p.life==v end,
    remove=function()requested=true end,
    spawnNight=function()requested=true end
  }
  local h=Enemy.new({
    lifetime=true,nightSpawn=true,continuity=true,now=function()return t end,
    peer=function()return m end,target=function(_,item)return mode~="untargeted" and item.pk==19 end,
    log=function(text)
      if text:find("enemy7 confirmed Night gap ",1,true) then
        warning=warning+1
        if mode=="logError" then error("diagnostics unavailable") end
        valid=valid and text:find("id=15 birth=300 ",1,true) and t>105.2
            and (text:find("target=0",1,true)~=nil)==(mode=="untargeted")
      elseif text:find("enemy7 Night gap end ",1,true) then
        valid=valid and not ending and text:find("id=15 birth=300 ",1,true)
        ending=text:match("reason=(%w+)")
      end
    end,
    send=function(_,op)
      if op=="D"then death=death+1 end
      if op=="M"then offer=offer+1 end
      requested=requested or op=="K" or op=="T"
    end
  },view)
  h:reset(true)
  h.seq,h.firstGuestFrame,h.nextId=410,5,15
  h.localIds.k={id=15,birth=300,seen=40,t=t,life=life,p=p}
  local function receive(op,seq,...)
    return h:receive({"j",op,h.epoch,tostring(seq),"15",...})
  end
  assert(receive("R",405,"300","bound"))
  if mode~="noG" then assert(receive("G",410,night,"event",mode=="hit" and "1" or "0")) end
  if mode~="noR" then assert(receive("R",mode=="wrongFrame" and 409 or 410,"300","lost")) end
  for i=1,(mode=="limit" and 920 or 79)do
    t=t+.11
    if i==18 then
      if mode=="owner" then m.owner=27 end
      if mode=="actor" then m.actor=28 end
      if mode=="unknown" then obs.unknown=1 end
      if mode=="damage" then h.damage.k=t end
      if mode=="reused" then p.life={};h.firstGuestFrame=nil end
    end
    if mode=="raw" then m.reported.x=-400 end
    if i==62 then
      if mode=="death" or mode=="logError" then h:death("k","event");obs.members={};obs.active=0 end
      if mode=="offer" then m.x,m.reported.x=-430,-430 end
      if mode=="interrupted" then m.blockContact=true end
    end
    h:tick(t,nil,nil,nil,{})
    assert(h.accepted==0 and h.contactKills==0 and not next(h.claims))
  end
  local reason=({death="death",logError="death",offer="offer",limit="limit",interrupted="interrupted"})[mode]
  local expected=reason or mode=="present" or mode=="untargeted"
  assert(valid and not requested,mode)
  assert(warning==(expected and 1 or 0) and ending==reason,mode)
  assert(death==(reason=="death" and 1 or 0),mode)
  assert((offer>0)==(mode=="offer"),mode)
end
for _,mode in ipairs({"present","untargeted","death","offer","interrupted","limit","logError",
    "noG","noR","wrongFrame","hit","actor","owner","raw","unknown","reused","damage"})do run(mode)end
print("PASS one bounded Night gap per life, 17 reports, endings and exclusions")

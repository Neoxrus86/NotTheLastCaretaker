-- Guest BP death without T. The original host life must never be removed.
-- Drive the real host tick, receipt pruning and M announcement, with no UE.
local E=require("enemy_sync")
local night="DA_SwarmTemplate_Night"
local function run(mode)
  local now,life,aligned,online,valid=100,{},true,true,true
  local host={x=625,y=-180,z=1}
  local peer={x=0,y=0,z=1}
  local p={x=-5,y=96,z=-70,pk=126,kind=night,life=life}
  local obs={origin=host,groups=1,active=1,unloaded=0,free=100,clean=true,unknown=0,members={k=p}}
  local changes=0
  local view={
    scan=function() return obs end,
    sameLife=function(_,slot,token) return valid and slot=="k" and token==p.life end,
    remove=function() changes=changes+1 end,
    spawnNight=function() changes=changes+1 end
  }
  local offer,offers,dead=nil,0,0
  local h=E.new({
    now=function() return now end, log=function() end,
    lifetime=true,nightSpawn=true,continuity=true,
    peer=function()
      if online then return {x=peer.x,y=peer.y,z=peer.z,blockContact=not aligned} end
    end,
    target=function(_,q) return online and aligned and q.pk==126 and peer.x==0 end,
    send=function(_,op,epoch,seq,id,birth)
      if op=="D" then dead=dead+1; return end
      if op=="M" or op=="N" then
        assert(op=="M" and id==16 and now>119 and online and aligned,mode)
        assert((p.x-peer.x)^2+(p.y-peer.y)^2+(p.z-peer.z)^2>320^2,mode)
        if offer then assert(offer==birth,mode) end
        offer,offers=birth,offers+1
      end
    end,
  },view)
  h:reset(true)
  h.seq,h.nextId,h.firstGuestFrame=603,15,25
  h.origin,h.mate=host,peer
  h.localIds.k={id=15,life=life,seen=84,p=p,birth=519,t=now-.11}
  local function rx(op,seq,id,...)
    return h:receive({"j",op,h.epoch,tostring(seq),tostring(id),...})
  end
  assert(rx("R",602,15,"519","bound"))
  if mode=="reported" then
    -- A well-formed T recorded for the short recovery path, rejected
    -- independently on this host. It is not a paired G and R lost.
    assert(not rx("T",602,15,night,"800","0","0"))
  elseif mode~="bareR" then assert(rx("G",602,15,night,"event","0")) end
  if mode~="bareG" then
    local seq=mode=="wrongSeq" and 603 or 602
    local birth=mode=="wrongBirth" and "518" or "519"
    local ok=rx("R",seq,15,birth,mode=="removed" and "removed" or mode=="reported" and "reported" or "lost")
    if mode=="wrongBirth" then assert(not ok) end
    assert(not rx("R",seq,15,birth,"lost"))
  end
  local retreat=210
  local function tick()
    now=now+.11
    h:tick(now,nil,nil,nil,{})
    assert(changes==0 and h.accepted==0 and h.contactKills==0,mode)
  end
  for i=1,retreat+56 do
    if i==170 and mode=="retreat" then assert(not h.receipts[15],mode) end
    if mode=="interrupted" then online=not (i>=95 and i<=108) end
    if mode=="incomplete" then
      obs.clean=i~=103
      obs.unknown=obs.clean and 0 or 1
    end
    if mode=="latePeer" then online=i>=retreat end
    if i==retreat-5 then
      if mode=="priorDeath" then
        h:death("k","event")
        obs.members,obs.active={},0
      elseif mode=="changedLife" then
        p.life={}
        -- A new native life has normal late-join privileges. A new M
        -- does not prove a repair. Do not let this test conflate the two.
        h.firstGuestFrame=nil
      elseif mode=="disabled" then h.a.nightSpawn=false
      elseif mode=="stale" then aligned=false
      elseif mode=="noPeer" then online=false
      elseif mode=="badScan" then obs.clean=false; obs.unknown=1
      elseif mode=="invalid" then valid=false end
    end
    if i>retreat and mode~="near" then
      if mode=="far" then peer.x=-2500
      elseif mode=="oneFrame" then peer.x=i==retreat+1 and -500 or 0
      else peer.x=-math.min(500,42*(i-retreat)) end
    end
    tick()
    if i<=retreat then assert(not offer,mode) end
    if mode=="changedLife" and i==retreat then
      assert(h.localIds.k.life~=life and not h.localIds.k.repaired and not h.localIds.k.missing)
      return
    end
  end
  if mode=="retreat" then
    local a=h.localIds.k
    assert(offer and offers<=8 and a.id==16 and a.life==life and a.repaired,
      "a continuously verified survivor was never offered after the guest moved away")
    assert(rx("R",h.seq,16,tostring(offer),"bound"))
    assert(rx("G",h.seq,16,night,"event","0"))
    assert(rx("R",h.seq,16,tostring(offer),"lost"))
    for i=1,230 do tick() end
    assert(h.nextId==16 and h.localIds.k.life==life and dead==0)
  else
    assert(not offer and h.nextId==15,mode)
    assert(dead==(mode=="priorDeath" and 1 or 0),mode)
  end
end
for _,mode in ipairs({"bareG","bareR","wrongSeq","wrongBirth","removed","priorDeath","changedLife",
    "near","far","stale","noPeer","badScan","disabled","invalid","interrupted","incomplete",
    "latePeer","reported","oneFrame","retreat"}) do run(mode) end
print("PASS delayed survivor offer after safe retreat, one identity, 19 rejection cases")

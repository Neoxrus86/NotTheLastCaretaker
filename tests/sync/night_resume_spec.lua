-- Two production state machines, synthetic life tokens and positions.
-- A transport reset must not turn an existing copy into a new birth.
local Enemy=require("enemy_sync")
local NIGHT="DA_SwarmTemplate_Night"
local function frame(x)
  local p={x=x,y=0,z=0,actor=x+1501,owner=x+1502,reported={x=x,y=0,z=0}}
  return {members={},origin=p,active=0,clean=true,groups=1,unknown=0,unloaded=0,free=100}
end
local function wire(...)
  local f={...}
  for i=1,#f do f[i]=tostring(f[i]) end
  return f
end
local function count(t)
  local n=0
  for _ in pairs(t) do n=n+1 end
  return n
end
local function scenario(mode)
  local now,h,c=20
  local H,C=frame(800),frame(0)
  local many=mode=="wave"
  local n=many and 70 or 1
  local bound,removed,lost,blocked,moved,attempts,extended=0,0,0,0,0,0,{}
  local function make(here,there,host)
    local v={}
    function v:scan()return here end
    function v:sameLife(k,life)return here.members[k] and here.members[k].life==life end
    function v:move(k,kind,x,y,z,stamp)
      assert(not host and self:sameLife(k,stamp) and kind==NIGHT)
      moved=moved+1
      return true
    end
    function v:spawnNight()attempts=attempts+1;error("a resume offer spent a birth")end
    function v:remove(k,kind,stamp)
      assert(not host and self:sameLife(k,stamp) and kind==NIGHT)
      here.members[k],here.active=nil,here.active-1
      return true
    end
    return Enemy.new({nightSpawn=true,lifetime=true,continuity=true,
      shared=function()return not host and mode~="independent" end,
      now=function()return now end,log=function()end,peer=function()return there.origin end,
      send=function(...)
        local f=wire(...)
        local op=f[2]
        if host then
          if op=="M" and f[7] then
            assert(f[7]=="r" and #f==7)
            extended[f[5]]=true
            if not c.births[tonumber(f[5])] then
              local malformed={table.unpack(f)}
              malformed[7]="bad"
              assert(not c:receive(malformed))
              malformed[2],malformed[7]="N","r"
              assert(not c:receive(malformed))
            end
          end
          local accepted=c:receive(f)
          if op=="M" and f[7] and (mode=="no guest record" or mode=="immature") then
            assert(not accepted,mode)
          else
            assert(accepted,mode.." host "..op)
            if op=="M" and f[7] then
              local ordinary={table.unpack(f,1,6)}
              assert(not c:receive(ordinary),"a repeated M lost the resume-only marker")
            end
          end
        elseif op=="R" then
          if f[7]=="bound" then bound=bound+1
          elseif f[7]=="removed" then removed=removed+1
          elseif f[7]=="lost" then lost=lost+1
          elseif f[7]=="blocked" then blocked=blocked+1
          else error("unexpected receipt "..tostring(f[7])) end
          local ok=h:receive(f)
          assert(ok or mode=="recovered" and f[7]=="removed",mode.." receipt "..f[7])
        elseif op=="q" or op=="A" then h:receive(f)
        else error("unrequested guest event "..op) end
      end},v)
  end
  h,c=make(H,C,true),make(C,H,false)
  h:reset(true)
  local old,arena=h.epoch,h.history.arena
  h.seq,h.nextId=100,n
  H.active,C.active=n,n
  assert(c:receive(wire("j","B",old,100,1,n,n,0,0,100,arena)))
  c.mate,c.origin=H.origin,C.origin
  c.history:observe(C,now,true)
  h.history:observe(H,now,true)
  for i=1,n do
    local x=(many and i<=61 or mode=="recovered" or mode=="near") and 1720 or 2420
    if mode=="outer" then x=3200 end
    local k="slot"..i
    local a={x=x,y=i,z=10,kind=NIGHT,life={}}
    local p={x=x,y=i,z=10,kind=NIGHT,life={}}
    H.members[k],C.members[k]=a,p
    h.history:bind(k,a.life,i,old,now,80,true)
    c.history:bind(k,p.life,i,old,now,80,true)
    c.remote[i]={p=a,seq=100,t=now,seen=20}
    c.links[i]={slot=k,stamp=p.life,life=p.life,at=now,count=mode=="immature" and 2 or 20,seq=100}
    c.reserved[k]=p.life
  end
  c:resolve(now,C)
  h:reset(true);c:reset(false)
  assert(h.epoch~=old and h.history.arena==arena and not c.history.peer)
  local offline=mode=="stale" and 90 or 14
  for s=1,offline do
    now=now+.18
    for i=1,n do
      local p=C.members["slot"..i]
      local shift=mode=="recovered" and 3600 or (many and i<=41 and 15 or many and i<=47 and 696 or 980)
      p.y=i+shift*s/offline
    end
    h.history:observe(H,now,false)
    c.history:observe(C,now,false)
  end
  if mode=="no guest record" then c.history:observe(nil,now,false) end
  if mode=="no host record" then h.history:observe(nil,now,false) end
  if mode=="independent" then assert(c.a.shared()==false) end
  if mode=="misaligned" then H.origin.blockContact=true end
  if mode=="outer raw" then C.origin.reported.x=-900 end
  if mode=="host life" then H.members.slot1.life={} end
  if mode=="host unknown" then H.unknown=1 end
  local function tick()
    now=now+.21
    h:tick(now,1,2,3,{})
    c:tick(now,1,2,3,{})
    assert(attempts==0 and not c.spawnFault,mode)
  end
  for i=1,7 do
    tick()
    assert(bound==0 and moved==0 and not next(c.links),mode)
  end
  assert(h.seq==7 and c.history.peer==arena,mode)
  if many then
    for i=42,47 do C.members["slot"..i].y=i+744 end
  elseif mode=="reuse" then C.members.slot1.life={}
  elseif mode=="swap" then H.origin.actor=H.origin.actor+5
  elseif mode=="discontinuity" then C.members.slot1.y=C.members.slot1.y+480
  elseif mode=="dirty" then C.clean=false
  elseif mode=="gap" then now=now+.61
  elseif mode=="replacement" then H.members.slot1.life={}
  elseif mode=="recovered" then
    h:death("slot1","event")
    H.active,H.members.slot1=0,nil
  end
  for i=8,9 do tick();assert(bound==0 and moved==0,mode) end
  tick()
  if mode=="swap" or mode=="discontinuity" then
    assert(bound==0 and moved==0,mode)
    tick()
    assert(bound==1 and c.links[1].count==4,mode)
  elseif many or mode=="near" then
    assert(count(c.links)==n and bound==n and moved==0,mode)
    assert(count(extended)==(many and 9 or 0))
    for i=1,n do
      local link=c.links[i]
      assert(link.count==4 and link.stamp==C.members["slot"..i].life)
      assert(h.localIds["slot"..i].reply=="bound" and h.receipts[i].birth==7)
    end
    tick()
    assert(lost==0 and count(c.links)==n and moved>0)
    for k in pairs(H.members) do h:death(k,"event");H.members[k]=nil end
    H.active=0
    tick();tick()
    assert(C.active==0 and removed==n and not next(c.links))
    assert(not next(c.removing) and c.removed==n and c.taggedKills==n)
  elseif mode=="recovered" then
    for _=1,8 do tick() end
    assert(bound==0 and removed==1 and c.removed==1 and C.active==0)
  else
    for _=1,9 do tick() end
    assert(not next(c.links) and bound==0 and moved==0 and removed==0,mode)
    if mode=="outer" or mode=="outer raw" or mode=="host life" or mode=="no host record"
        or mode=="stale" or mode=="host unknown" then
      assert(not next(extended),mode)
    end
  end
  assert(attempts==0 and blocked==0 and lost==0,mode)
end
for _,mode in ipairs({"wave","near","outer","outer raw","swap","discontinuity","host life","no guest record",
    "no host record","reuse","immature","independent","misaligned","recovered","gap","dirty","stale",
    "host unknown","replacement"}) do scenario(mode) end
print("PASS 70 prior Night pairs, four fresh frames, drift, explicit deaths, resume-only offers and ownership guards")

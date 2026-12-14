-- Two real enemy_sync instances with fake observations and an in-memory
-- wire. Only host life A (#15) is missing locally. Host B (#14) is
-- continuously mirrored. The two pass through the very same XYZ.
local Enemy=require("enemy_sync")
local night="DA_SwarmTemplate_Night"
local function run(mode)
  local h,c
  local now,birth,loss=100,519,602
  local host,peer={x=675,y=-150,z=1},{x=0,y=0,z=1}
  local A,B,cb,ca={},{},{},{}
  local function body(x,life,pk) return {kind=night,x=x,y=80,z=-70,life=life,pk=pk} end
  local function frame(origin,k)
    return {groups=1,active=k,unloaded=0,free=100,clean=true,unknown=0,origin=origin,members={}}
  end
  local H,C=frame(host,2),frame(peer,1)
  H.members.a,H.members.b=body(-60,A,126),body(60,B,239)
  C.members.b=body(60,cb,88)
  local function wire(target,...)
    local f={...}
    for i=1,#f do f[i]=tostring(f[i]) end
    return target:receive(f)
  end
  local offers,spawns,removals=0,0,0
  local function setup(here,there,isHost)
    local view={
      scan=function() return here end,
      sameLife=function(_,k,life) return here.members[k] and here.members[k].life==life end,
      remove=function() removals=removals+1 end,
      move=function() return true end,
      spawnNight=function(_,p)
        spawns=spawns+1
        if not isHost then
          C.active=2
          C.members.a=body(p.x,ca,53)
          return {slot="a",initial=false}
        end
      end,
      birthMatches=function(_,candidate,p)
        return candidate.slot=="a" and p and p.life==ca
      end,
    }
    return Enemy.new({
      now=function() return now end,log=function() end,continuity=true,
      peer=function() return there end,shared=function() return true end,lifetime=true,nightSpawn=true,
      send=function(...)
        local _,op,_,_,id=...
        if isHost then
          if op=="M" or op=="N" then
            assert(op=="M" and id==16 and now>123,mode)
            offers=offers+1
          end
          assert(wire(c,...),mode.." H "..op)
        elseif op=="R" then
          assert(wire(h,...),mode.." C receipt")
        end
      end,
    },view)
  end
  h=setup(H,peer,true)
  c=setup(C,host,false)
  h:reset(true)
  h.seq,h.nextId,h.firstGuestFrame=603,15,25
  h.origin,h.mate=host,peer
  c.mate,c.origin=host,peer
  assert(wire(c,"j","B",h.epoch,603,1,2,2,0,0,100,h.history.arena))
  for k,m in pairs(H.members) do
    local id=k=="a" and 15 or 14
    h.localIds[k]={id=id,life=m.life,seen=84,p=m,birth=birth,t=now-.1}
    assert(wire(h,"j","R",h.epoch,loss,id,birth,"bound"))
    c.births[id]={seq=birth,at=now-10,key=h.epoch.."/"..id,status=k=="a" and "lost" or "bound"}
    c.remote[id]={seq=603,p=m,t=now,first=birth,seen=84,notified=k=="a"}
    c.closed[id]=true
  end
  c.links[14]={slot="b",prev=C.members.b,at=now-.1,count=30,seq=603,stamp=cb,life=cb}
  c.reserved.b,c.stamped[14]=cb,cb
  assert(wire(h,"j","G",h.epoch,loss,15,night,"event","0"))
  assert(wire(h,"j","R",h.epoch,loss,mode=="mixed" and 14 or 15,birth,"lost"))
  local crossed=false
  for i=1,275 do
    -- Cross after 22 seconds, then separate. On the crossing tick both
    -- particles are at (0,80,-70), with the same type and host birth.
    local x=math.max(-60,math.min(60,12*(i-205)))
    local ax,bx=x,-x
    if x==0 then crossed=true end
    if i>210 then
      local shift=math.min(475,(i-210)*35)
      if mode=="other" then bx=bx-shift
      else ax=ax+shift end
    end
    local swap=mode=="reuse" and i>=205
    if swap then
      -- Recycled life tokens can earn independent late-join offers,
      -- which must not be confused with the pending loss repair.
      h.firstGuestFrame=nil
    end
    H.members.a,H.members.b=body(ax,swap and B or A,126),body(bx,swap and A or B,239)
    C.members.b=body(bx,cb,88)
    now=now+.11
    h:tick(now,nil,nil,nil,{})
    c:tick(now,nil,nil,nil,{})
    assert(removals==0 and h.accepted==0 and h.contactKills==0,mode)
    if swap then
      for _,r in pairs(h.localIds) do assert(not r.repaired and not r.missing,mode) end
      assert(crossed and offers==0 and spawns==0,mode)
      return
    end
    assert(h.localIds.b.life==B and h.localIds.b.id==14 and not h.localIds.b.repaired,mode)
    assert(c.links[14] and c.links[14].slot=="b" and c.links[14].stamp==cb,mode)
    assert(not c.links[15] and c.reserved.b==cb,mode)
  end
  assert(crossed,mode)
  if mode=="correct" then
    assert(offers>=1 and offers<=8 and spawns==1,mode.." lost host life was never restored")
    assert(h.localIds.a.life==A and h.localIds.a.id==16 and h.localIds.a.reply=="bound",mode)
    assert(c.links[16] and c.links[16].stamp==ca and c.links[16].slot=="a",mode)
  else
    assert(offers==0 and spawns==0 and h.localIds.a.id==15,mode)
  end
end
for _,mode in ipairs({"other","mixed","reuse","correct"}) do run(mode) end
print("PASS crossing targets, 3 rejected substitutions and 1 verified guest rebind")

-- A descending Night and a runner in a crowd. Synthetic, relative cm.
-- Use the real host publisher, packet parser, next scan and readback.
local E=require("enemy_sync")
local kind="DA_SwarmTemplate_Night"
local function pt(x,y,z) return {x=x,y=y,z=z} end
local paths={
  fall={hit=pt(-170,217,197),samples={
    {-213,270,358},{-203,258,315},{-192,245,258},{-180,230,190},
    {-167,216,110},{-153,202,17},{-138,191,-81},{-124,182,-58}}},
  run={hit=pt(232,-95,-72),samples={
    {246,-96,-72},{210,-88,-72},{178,-78,-72},{147,-66,-72},
    {118,-53,-72},{85,-37,-71},{45,-28,-72},{22,-28,-72}}},
}
local function trial(path,mode)
  local t,stamp,erased,proof=5,{},0,0
  local live=true
  local obs={members={},origin=pt(-1500,500,0),clean=true,unknown=0,groups=1,active=2,unloaded=0,free=5}
  local peer=pt(0,0,0)
  peer.actor,peer.owner,peer.reported=12,44,pt(0,0,0)
  local view={
    scan=function() return obs end,
    sameLife=function(_,k,s) return k=="a" and s==stamp and live end,
    remove=function(_,k,template,life)
      assert(k=="a" and template==kind and life==stamp and live)
      erased=erased+1
      return true
    end,
  }
  local e=E.new({now=function()return t end,nightSpawn=true,lifetime=true,continuity=true,
    peer=function()return peer end,send=function()end,log=function(line)
      if line:find("verified earlier Night pass",1,true) then proof=proof+1 end
    end},view)
  e:reset(true)
  e.seq,e.nextId,e.mate,e.origin=34,7,peer,obs.origin
  local function send(op,n,id,...)
    return e:receive({"j",op,e.epoch,tostring(n),tostring(id),...})
  end
  local rival={}
  local function fresh(i)
    local p=pt(table.unpack(path.samples[i]))
    p.kind,p.life=kind,stamp
    local other=pt(p.x+150,p.y,p.z)
    -- By the quoted frame the other body may be closer to the reported
    -- position. Its slot must never become the victim of the old K.
    if i>=5 then other=pt(path.hit.x+43,path.hit.y,path.hit.z) end
    if mode=="crowd" and i<=4 then other=pt(p.x+100,p.y,p.z) end
    other.kind,other.life=kind,rival
    obs.members.a,obs.members.b=p,other
    return p
  end
  local a={id=7,life=stamp,seen=16,birth=16,p=fresh(1),t=t}
  e.localIds.a=a
  if mode~="unbound" then assert(send("R",34,7,"16","bound")) end
  for i=1,7 do
    t=t+.10
    local p=fresh(i)
    peer.reported=pt(0,path==paths.run and math.min(0,(i-6)*9) or 0,0)
    if i==5 then
      if mode=="dirty" then obs.clean=false end
      if mode=="previous-owner" then peer.owner=42 end
      if mode=="gap" then t=t+.22 end
      if mode=="jump" then p.z=p.z+170 end
    end
    e:publish(t,obs,{{slot="a",p=p,d=1500^2}},{})
    obs.clean,peer.owner=true,44
  end
  if mode=="disabled" then e.a.lifetime=false end
  if mode=="repaired" then a.repaired=true end
  if mode=="other-birth" then a.birth=17 end
  if mode=="other-player" then peer.actor=39 end
  if mode=="far" then peer.reported=pt(0,145,0) end
  if mode=="missing" then a.missing=t end
  if mode=="blocked" then peer.blockContact=true end
  if mode=="expired" then t=t+.55 end
  local hit=path.hit
  local function k()
    return send("K",mode=="old-frame" and 35 or 40,mode=="wrong-id" and 8 or 7,kind,
      tostring(hit.x),tostring(mode=="off-path" and hit.y-43 or hit.y),tostring(hit.z))
  end
  local function ack()
    return send("R",mode=="sequence" and 39 or 40,7,mode=="birth" and "15" or "16",
      mode=="lost" and "lost" or "reported")
  end
  if mode=="early-receipt" then ack() end
  if k() then
    assert(not k())
    if mode=="split" then
      t=t+.02
      e:applyClaims(t,obs)
      assert(erased==0 and e.claims[7])
    end
    if mode=="late" then t=t+.31 end
    e.nextScan=t+1
    if mode~="bare" then ack() end
    if mode=="ok" or mode=="split" then assert(e.nextScan==t and not ack()) end
    assert(erased==0)
    t=t+.08
    local p=fresh(8)
    if mode=="recycled" then p.life={} end
    if mode=="invalid" then live=false end
    if mode=="owner" then peer.owner=48 end
    if mode=="invalidated" then a.trace=nil end
    if mode=="changed" then a.birth=123 end
    if mode=="new-near-host" then obs.origin=pt(30,0,0) end
    if mode=="dirty-apply" then obs.clean=false end
    if mode=="warp" then p.x=p.x-280 end
    if mode=="rejoin" then e:reset(true) end
    e:applyClaims(t,obs)
    if mode=="bare" then t=t+.31;e:applyClaims(t,obs) end
  end
  if erased>0 then
    assert(not k() and not ack() and proof==1 and obs.members.b.life==rival)
    assert(e.accepted==1 and e.confirmed==0)
    e.nextScan=t
    t=t+.1;e:tick(t)
    assert(e.confirmed==1 and e.accepted==1 and not next(e.postKill))
  end
  return erased
end
local invalid={"unbound","crowd","dirty","previous-owner","gap","jump","disabled","repaired",
  "other-birth","other-player","far","missing","blocked","expired","old-frame","wrong-id",
  "off-path","sequence","birth","lost","early-receipt","late","bare","recycled","invalid",
  "owner","invalidated","changed","new-near-host","dirty-apply","warp","rejoin"}
for name,path in pairs(paths) do
  for _,m in ipairs({"ok","split"}) do assert(trial(path,m)==1,name.."/"..m) end
  for _,m in ipairs(invalid) do assert(trial(path,m)==0,name.."/"..m) end
end
print("PASS falling and crowded Night tracks, split K/R, readback, "..2*#invalid.." invalid cases")

-- Two Lua peers with a distant, unambiguous ID. Other host samples have
-- advanced the wire counter. Both K and R must quote this particle's S.
local function ordinary(mode)
  local now,token,stamp,removed,events=10,{},{},0,{}
  local peer=pt(0,0,0)
  peer.actor,peer.owner,peer.reported=8,9,pt(0,0,0)
  local function api(send)
    return {now=function()return now end,nightSpawn=true,lifetime=true,peer=function()return peer end,
            log=function()end,send=function(...)
              local a={...}
              for i,x in ipairs(a)do a[i]=tostring(x)end
              send(a)
            end}
  end
  local g=E.new(api(function(row)events[#events+1]=row end),{
    sameLife=function(_,k,s)return k=="g" and s==stamp and mode~="reused" end})
  local h=E.new(api(function(row)assert(g:receive(row))end),{
    sameLife=function(_,k,s)return k=="h" and s==token end,
    remove=function(_,k,typeName,s)
      assert(k=="h" and typeName==kind and s==token)
      removed=removed+1
      return true
    end})
  h:reset(true)
  h.seq,h.nextId,h.beat,h.mate,h.origin=39,7,1e6,peer,pt(0,1200,0)
  assert(g:receive({"j","B",h.epoch,"39","1","2","2","0","0","0"}))
  g.beat=now+5
  local p=pt(4100,0,0)
  p.kind,p.life=kind,token
  local obs={origin=h.origin,clean=true,unknown=0,groups=1,members={h=p}}
  h.localIds.h={id=7,birth=12,seen=16,t=now,p=p,life=token}
  if mode~="unbound" then assert(h:receive({"j","R",h.epoch,"39","7","12","bound"})) end
  for i=1,3 do
    now=now+.09
    h:publish(now,obs,{{slot="h",p=p,d=4100^2}},{})
  end
  assert(g.remote[7].seq==40 and h.seq==42)
  local n=mode=="too-old" and 45 or h.seq
  assert(g:receive({"j","S",h.epoch,tostring(n),"8",kind,"4099","0","0"}))
  local prior=pt(4118,0,0)
  prior.kind=kind
  g.links[7]={slot="g",life=stamp,stamp=stamp,prev=prior,at=now-.05,count=8}
  g.stamped[7],g.reserved.g=stamp,stamp
  g.births[7]={seq=12,status=mode=="not-bound" and "lost" or "bound",at=now-1}
  g.nextScan=now+1
  g:death("g",mode=="unattributed" and "event" or "player")
  if mode~="reused" and mode~="unattributed" then assert(g.nextScan==now) end
  now=now+.01
  g:follow(now,{clean=mode~="unclean",origin=pt(0,0,0),unknown=0,members={}}, {})
  local k,r=events[1],events[2]
  if mode=="reused" then assert(k[2]=="R" and k[7]=="lost" and not r);return 0 end
  if mode=="too-old" or mode=="unattributed" or mode=="not-bound" or mode=="unclean" then
    assert(k[2]=="G" and k[7]=="event" and (not r or r[7]=="lost"))
    return 0
  end
  assert(k[2]=="K" and k[4]=="40" and k[5]=="7")
  assert(r[2]=="R" and r[4]==k[4] and r[5]==k[5] and r[6]=="12" and r[7]=="reported")
  if mode=="wrong-frame" then k[4],r[4]="42","42" end
  if mode=="wrong-epoch" then k[3]="bad" end
  if mode=="far" then k[7]="4410" end
  if mode=="out-of-order" then assert(h:receive(r)) end
  if h:receive(k) then
    assert(not h:receive(k))
    h:applyClaims(now,obs)
    assert(removed==0)
    if mode=="mismatch" then r[4]="41" end
    if mode=="expired" then now=now+.31 end
    if mode~="bare" then h:receive(r) end
    if mode=="blocked" then peer.blockContact=true end
    if mode=="moved" then peer.reported.x=275 end
    if mode=="owner" then peer.owner=10 end
    if mode=="changed" then p.life={} end
    if mode=="dirty" then obs.clean=false end
    h:applyClaims(now+.01,obs)
    h:applyClaims(now+.32,obs)
  end
  return removed
end
assert(ordinary("normal")==1)
local refused={"reused","unattributed","not-bound","unclean","wrong-frame","wrong-epoch","out-of-order",
               "mismatch","expired","bare","blocked","moved","owner","changed","dirty","unbound","far","too-old"}
for _,m in ipairs(refused) do assert(ordinary(m)==0,m) end
print("PASS attributed distant Night, staggered S and exact split K/R, "..#refused.." exclusions")

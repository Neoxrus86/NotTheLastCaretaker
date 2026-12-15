-- Two real cores. The synthetic body API reproduces a measured initial
-- mismatch: the fresh host iron is welded, the replica continues to slide.
-- No held M, no fabricated grip and no second spawn can fix that mismatch.
local Core,Runtime=require("sync_core"),require("runtime_actor")
local world=("5ab3"):rep(8)
local key="-9223372036854774300"
local other="-9223372036854774200"
local asset="/Game/Data/Assets/Materials/DA_Material_Iron.DA_Material_Iron"
local mesh="/Game/Blueprints/BP_DynamicMeshActor.BP_DynamicMeshActor_C"
local frame="BP_Boat_Barge_C"
local function body(pid,x,mode)
  return {pid=pid,x=x,y=-274.14,z=110.34,p=-.1,w=7.52,r=-.61,mode=mode,root=321,mesh=101,boat=100}
end
local function side(tag)
  local s={tag=tag,lines={},log={},t=0,world=world,writes=0,spawn=0,go=0}
  local c
  local api={now=function()return s.t end,hand=function()end,log=function(l)s.log[#s.log+1]=l end,
    grabbed=function()if s.hand then return s.hand.pid,s.hand end end,
    itemHeld=function(a)return s.hand==a end,
    send=function(l)s.lines[#s.lines+1]=l end,
    cargoAllowed=Runtime.cargo,canSpawn=function()return true end,
    world=function(r)return r end,
    cargoWorld=function()if c.connected then return s.world end end,
    itemCurrent=function(a,pid)return a.pid==pid and not a.gone end,
    pose=function(a)return {f=frame,binding=a.mode,x=a.x,y=a.y,z=a.z,p=a.p,w=a.w,r=a.r}end,
    describe=function(a)return {class=mesh,x=a.x,y=a.y,z=a.z,p=a.p,w=a.w,r=a.r,
      items=asset.."="..(a.count or 1)}end,
    spawn=function(r)
      s.spawn=s.spawn+1
      s.a=body(other,r.x+(s.offset or 170),"L")
      return other,s.a
    end,
    cargoDeck=function(a)
      if s.unavailable then return end
      local p={}
      for k,v in pairs(a)do p[k]=v end
      return p
    end,
    cargoAlign=function(a,p,t,observed)
      assert(s.hand~=a and s.a==a and a.mode=="L" and observed.root==a.root and c.items[p]==a)
      s.writes=s.writes+1
      if s.reject then return "refused" end
      if s.falseAttach then return "attached" end
      if math.abs(t.x-a.x)>=7 then
        a.x=a.x+math.max(-22,math.min(22,t.x-a.x));return "moving"
      end
      s.go=s.go+1
      a.x,a.mode=t.x,"V"
      return "attached"
    end,move=function()error("deck evidence cannot synthesize a hand or passive movement")end,
    destroy=function()error("unexpected deletion")end}
  c=Core.new(api,tag);s.c=c;c.connected=true
  return s
end
local function run(tag,offset)
  local a,b=side(tag),side(tag=="C" and "H" or "C")
  local n=tag..key
  b.offset=offset
  a.a=body(key,-264.73,"V")
  a.c:itemBegin(key,a.a,true)
  local trace={W=0,K=0,N=0}
  local function deliver(s,d)
    local lines=s.lines;s.lines={}
    for _,l in ipairs(lines)do
      local op=l:match("^m7\t([WK])\t") or l:match("^(N)\t")
      if op then trace[op]=trace[op]+1;trace["last"..op]=l end
      -- In game Q is consumed by Net.syncLine. The reconnect test below
      -- invokes the host's snapshot exactly once, as that callback does.
      if not l:match("^Q\t") and (not op or not trace.mask or trace.mask(op,l,trace[op])) then d.c:receive(l) end
    end
  end
  local function tick(num)
    for _=1,num or 1 do
      a.t=a.t+.06;b.t=a.t
      a.c:tick();b.c:tick()
      deliver(a,b);deliver(b,a)
    end
  end
  return a,b,tick,trace,n
end
for _,tag in ipairs({"H","C"}) do
  for _,offset in ipairs({0,26,90,170,315}) do
    local a,b,tick,x,n=run(tag,offset)
    x.mask=function(op,l,k)return op=="N" or k>1 end
    tick(100)
    assert(x.W>=3 and x.W<=18 and x.K==2 and x.N==1 and b.spawn==1)
    assert(b.a.mode=="V" and b.a.x==a.a.x and b.go==1 and a.writes==0 and b.writes<=32)
    assert(not next(a.c.cargo.grips) and not next(b.c.cargo.grips))
    assert(not a.c.cargo.deck.entries[n].active)
    local messages=x.W
    tick(50)
    assert(x.W==messages and b.go==1)
  end
end
print("PASS fresh barge iron, both source roles, 0-315 cm correction, one lost W and K, no fake hand")

-- Wrong native attachment. Keep the measurement local, never write or
-- acknowledge a different weld. Angles must be spatial, including poles.
local Rot,Diag=require("rot"),require("coop_diag")
local function observeGaps(f,broken)
  local old,records=Diag.event,{}
  Diag.event=function(domain,key,...)
    if domain=="cargo" and key=="weld_gap" then
      records[#records+1]={...}
      if broken then error("observer unavailable") end
    end
    return old(domain,key,...)
  end
  f()
  Diag.event=old
  return records
end
-- After four missing W messages, a new sample may
-- wake the body reader without replacing the previous comparison target.
for _,tag in ipairs({"H","C"}) do
  local a,b,tick,x=run(tag,1.4)
  local at,from
  b.unavailable=true
  local records=observeGaps(function()
    x.mask=function(op,_,k)
      if op~="W" then return true end
      if k==2 then at,from=a.t,a.a.x;a.a.x=a.a.x+.7 end
      if k==7 then
        assert(a.t-at>.85 and math.abs(b.a.x-a.a.x)<.9 and math.abs(b.a.x-from)>.9)
        b.unavailable=nil
      end
      return k<=2 or k>=7
    end
    for _=1,150 do
      tick()
      if b.a then b.a.mode="V" end
    end
  end)
  assert(#records==1 and records[1][4]==1 and records[1][6]==14)
  assert(b.writes==0 and x.K==0 and b.spawn==1 and x.N==1)
  assert(records[1][5]==2,"weld_gap labelled a different target")
end
do
  local pole,alias={p=90,w=-180,r=-180},{p=90,w=0,r=0}
  assert(Rot.same(pole,alias) and Rot.angle(pole,alias)<.00001)
  assert(math.abs(Rot.angle({p=0,w=-179,r=0},{p=0,w=179,r=0})-2)<.00001)
  for _,tag in ipairs({"H","C"})do
    for _,trial in ipairs({{60.12,8.51,0,3},{0,180,0,2},{0,0,-2.4,1},{.89,1.01,0,2},
                           {.91,.99,0,1},{11,0,0,1,true},{0,.99,0,0},{0,0,0,0}})do
      local dx,angle,height,flags,broken=table.unpack(trial)
      local a,b,tick,x,n=run(tag,dx)
      local records=observeGaps(function()
        x.mask=function(op)return op~="W" end
        tick(15)
        assert(b.a and x.lastW and x.W<17)
        b.a.mode,b.a.w,b.a.z="V",a.a.w+angle,a.a.z+height
        x.mask=nil
        tick(110)
      end,broken)
      assert(b.writes==0 and b.spawn==1 and x.N==1)
      if flags==0 then
        assert(x.K==1 and #records==0)
      else
        assert(x.K==0 and #records==1)
        local r=records[1]
        assert(#r==8 and r[1]==Diag.ref(n) and r[2]==Diag.ref(other) and r[3]==0)
        assert(r[4]==flags and r[5]>=2 and r[5]<=18)
        assert(r[6]==math.floor(math.sqrt(dx^2+height^2)*10+.5) and r[7]==math.floor(angle*10+.5))
        assert(r[8]==math.floor(height*10+.5))
      end
    end
  end
end
print("PASS native attachment gaps, position vs angle before rounding, both roles, no collision or body writes")

-- Repeat a real G/A + held L + release V exchange. The ordinary pose
-- adapter deliberately leaves a free, drifting body, as happened when
-- the other native hand hid the older 0.72 s deck_finish token.
for _,origin in ipairs({"H","C"})do
  for _,from in ipairs({"H","C"})do
    for _,mode in ipairs({"mapped","raw","held","expired","early","stale","busy","contents","offline","otherweld"})do
      local a,b,tick,x,n=run(origin,0)
      tick(44)
      assert(x.K==1 and b.go==1 and x.N==1)
      local src,dst=a,b
      if from~=origin then src,dst=b,a end
      for _,s in ipairs({src,dst})do
        local pose=s.c.api.pose
        s.c.api.pose=function(o)
          local r=pose(o)
          if r.binding=="V" then r.weld={p=o.p,w=o.w,r=o.r} end
          return r
        end
        s.c.api.move=function(o,r)
          assert(o==s.a and s.hand~=o)
          if r.held then o.mode="L" end
        end
        if mode=="raw" then
          s.c.cargo.deck:forget(n)
          s.c.items[s.a.pid],s.c.l2n[s.a.pid],s.c.n2l[n],s.c.spawned[n]=nil,nil,nil,nil
          s.c.localBirth[s.a.pid]=nil
          s.a.pid=key
          s.c:note(key);s.c:itemBegin(key,s.a,false);s.c.cargo:stamp(s.c,key,"4512")
          s.c.api.itemBasis=function()return "U4512" end
        end
      end
      local old,beats,go=x.lastW,x.W,dst.go
      src.hand,src.a.mode,src.a.x=src.a,"L",-201
      tick(mode=="early" and 1 or 10)
      src.hand=nil
      src.a.x=-177
      tick(4)
      dst.a.mode,dst.a.x="L",-240
      if mode=="held" or mode=="expired" then
        dst.hand=dst.a
        if mode=="expired" then
          -- Network intake just before the local hand poll. Keep the
          -- actual incoming grip, suppressing writes while occupied.
          dst.c.api.grabbed=function()end
        end
        tick(20)
        dst.hand=nil
        tick(7)
      end
      if mode=="stale" then dst.c:receive(old) end
      if mode=="busy" then dst.c.api.itemHeld=function()return true end end
      if mode=="contents" then dst.a.count=2 end
      src.a.mode="V"
      if mode=="offline" then
        tick(2)
        src.c:setConnected(false);dst.c:setConnected(false)
      end
      if mode=="otherweld" then
        dst.a.mode="V"
        local log=observeGaps(function()tick(90)end)
        assert(#log==1 and log[1][1]==Diag.ref(n) and log[1][2]==Diag.ref(dst.a.pid))
        assert(log[1][3]==Diag.ref(src.tag.."1") and log[1][4]==1 and log[1][6]==630)
      else tick(90) end
      if mode=="mapped" or mode=="raw" or mode=="expired" or mode=="stale" then
        assert(x.K==2 and dst.go==go+1 and dst.a.x==src.a.x and dst.a.mode=="V",mode)
        assert(x.lastW:find("\tR"..src.tag.."1\t",1,true))
      else
        assert(x.K==1 and dst.go==go,mode)
        if mode=="early" or mode=="held" then assert(x.W==beats,mode) end
      end
      assert(x.N==1 and b.spawn==1 and a.spawn==0)
    end
  end
end
print("PASS marked weld after actual hand-off, raw and tagged keys, expired earlier grip and stale birth")

-- All 200 trips re-use the same physical identities. The ordinary
-- adapter delivers the loose hand, but intentionally cannot do the
-- final weld. Require fresh, native feedback on the actual destination.
do
  local a,b,tick,x,n=run("H",0)
  tick(45)
  assert(b.go==1 and x.K==1)
  for _,s in ipairs({a,b})do
    local pose=s.c.api.pose
    s.c.api.pose=function(o)
      local r=pose(o)
      if r.binding=="V" then r.weld={p=o.p,w=o.w,r=o.r} end
      return r
    end
    s.c.api.move=function(o,r)
      assert(o==s.a and s.hand~=o)
      if r.held then o.mode,o.x="L",r.x end
    end
  end
  local used={}
  for i=1,200 do
    local src,dst=a,b
    if i%2==0 then src,dst=b,a end
    local goal=i%2==1 and -191 or -375
    local old=dst.a.x
    src.hand=src.a
    src.a.mode,src.a.x="L",goal+8
    tick(7+i%9)
    assert(dst.a.mode=="L" and dst.a.x==goal+8 and math.abs(old-goal)>30)
    src.hand=nil
    src.a.x=goal
    tick(3+i%14)
    dst.a.x=goal+(i%6+1)*16
    src.a.mode="V"
    local polls=0
    while polls<96 and x.K<i+1 do tick(1);polls=polls+1 end
    assert(x.K==i+1 and dst.a.mode=="V" and dst.a.x==goal and src.a.x==goal,i)
    local mark=assert(x.lastK:match("\t(R[HC]%d+)$"))
    assert(not used[mark] and mark:sub(2,2)==src.tag)
    used[mark]=true
    assert(a.c:net(key)==n and b.c:net(other)==n and a.c.items[key]==a.a and b.c.items[other]==b.a)
    assert(x.N==1 and b.spawn==1 and a.spawn==0)
  end
  assert(a.go==100 and b.go==101)
end
print("PASS 100 moves per side on one barge item, 200 distinct release welds and no replacement bodies")

do
  local a,b,tick,x,n=run("H",90)
  tick(80);assert(b.go==1 and x.K==1)
  local old=x.lastW
  a.c:setConnected(false);b.c:setConnected(false)
  b.a.x,b.a.mode=a.a.x+170,"L"
  tick(40)
  assert(b.go==1)
  a.c:setConnected(true);b.c:setConnected(true)
  a.c:snapshot()
  tick(1)
  b.c:receive(old)
  tick(70)
  assert(x.K==2 and b.go==2 and b.spawn==1 and b.a.x==a.a.x and x.N==2)
  assert(x.lastW~=old)
  a.c:setConnected(false);b.c:setConnected(false)
  a.world,b.world=("ff"):rep(16),("ff"):rep(16)
  a.c:setConnected(true);b.c:setConnected(true)
  tick(60)
  assert(not next(a.c.cargo.deck.entries) and not next(b.c.cargo.deck.entries))
  assert(x.K==2 and b.go==2 and b.spawn==1)
end
print("PASS reconnect + replay without duplicate N body, old sequence and new world rejected")

do
  local a,b,tick,x,n=run("C",26)
  a.c.connected=false
  tick(840)
  assert(a.c.cargo.offers[n] and x.N==0 and x.W==0 and b.spawn==0)
  a.c:setConnected(true)
  tick(80)
  assert(x.N==1 and x.K==1 and b.spawn==1 and b.a.x==a.a.x and b.a.mode=="V")
end
print("PASS guest birth during a long initial world check, verified send and weld after link")

for _,mode in ipairs({"tomb","unmapped","foreign","changed","unproven","one","wrongworld","old",
    "unstable","notwelded","occupied","lost-body","other","far","different-weld","wrong-id","extreme"}) do
  local a,b,tick,x,n=run("H",mode=="far" and 405 or 170)
  x.mask=function(op,l,k)return op~="W" end
  tick(19)
  assert(x.lastW and b.spawn==1)
  local w=x.lastW
  if mode=="tomb" then b.c.tomb[n]=true
  elseif mode=="unmapped" then b.c.n2l[n]=nil
  elseif mode=="foreign" then b.c.items[other]=body(other,10,"L")
  elseif mode=="changed" then b.a.count=2
  elseif mode=="unproven" then b.c.cargo.deck:forget(n)
  elseif mode=="wrongworld" then b.world=("ba"):rep(16)
  elseif mode=="occupied" then b.c.api.itemHeld=function()return true end
  elseif mode=="lost-body" then b.a.gone=true
  elseif mode=="other" then b.a.mode="other"
  elseif mode=="different-weld" then b.a.mode="V"
  elseif mode=="wrong-id" then w=w:gsub("H%-[0-9]+","H-101")
  elseif mode=="extreme" then w=w:gsub("\t%-264%.73\t","\t-9223372036854775808\t") end
  b.c:receive(w)
  local replacement=w:gsub("(\tH[0-9]+\t)%d+\t",function(p)return p.."14\t" end)
  if mode=="notwelded" then a.a.mode="L";replacement=w
  elseif mode=="unstable" then replacement=replacement:gsub("\t%-264%.73\t","\t-236.00\t")
  elseif mode=="old" then replacement=w end
  tick(2)
  if mode~="one" then b.c:receive(replacement) end
  tick(90)
  assert(b.writes==0 and x.K==0 and b.spawn==1,mode)
end
print("PASS 17 invalid deck cases, including forged worlds, change of native body and occupied hand")

for _,failure in ipairs({"reject","falseAttach"})do
  local a,b,tick,x=run("C")
  b[failure]=true
  tick(240)
  assert(b.writes==1 and b.go==0 and b.spawn==1 and x.K==0 and x.W==18)
end
print("PASS bounded delivery, rejected fit and false attach do not produce a physical acknowledgement")

do
  local a,b=side("H"),side("C")
  local count,proofs,acks,budget=96,0,0,0
  b.c.api.spawn=function(r)
    b.spawn=b.spawn+1
    local k=tostring(math.mininteger+5000+b.spawn)
    return k,body(k,r.x,"V")
  end
  local ids={}
  for j=1,count do
    local k=tostring(math.mininteger+500+j)
    ids[j]="H"..k
    a.c:itemBegin(k,body(k,-100-j*5,"V"),true)
  end
  for i=1,650 do
    a.t=i*.06;b.t=a.t
    a.c:tick();b.c:tick()
    local sent=0
    for _,l in ipairs(a.lines)do
      if l:match("^m7\tW\t") then sent=sent+1;proofs=proofs+1 end
      b.c:receive(l)
    end
    a.lines={}
    for _,l in ipairs(b.lines)do
      if l:match("^m7\tK\t") then acks=acks+1 end
      a.c:receive(l)
    end
    b.lines={}
    budget=math.max(budget,sent)
  end
  assert(b.spawn==count and b.writes==0 and a.writes==0 and budget<=6)
  assert(acks==count and proofs<=count*18,"deck load acks="..acks.." proofs="..proofs)
  print("PASS 96 simultaneous barge births, per-tick budget and physical readback, proofs="..proofs)
end

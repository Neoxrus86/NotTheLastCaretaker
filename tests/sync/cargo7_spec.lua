-- Two Lua cores and the actual item protocol. The Unreal side is a
-- deterministic fixture. Positions below are observations of calls into
-- the movement adapter, not an assertion about Unreal rigid-body physics.
local Core,Runtime,Cargo=require("sync_core"),require("runtime_actor"),require("cargo")
local world=("17ae"):rep(8)
local mesh="/Game/Blueprints/BP_DynamicMeshActor.BP_DynamicMeshActor_C"
local function path(name)return "/Game/Data/Assets/Loot/New/Metal/"..name.."."..name end
local iron=path("DA_Material_Iron")
local tire=path("DA_ItemLoot_TireA")
local trash=path("DA_ItemLoot_Trash_SUModule_Furnace")
local function pid(n)return tostring(math.mininteger+n) end
local function target(x)return {x=x,y=10,z=300,p=0,w=35,r=0,binding="L"} end
local function describe(a)
  if a.unreadable then return end
  local r=target(a.x)
  r.class,r.items,r.flags=a.kind or mesh,a.content or a.label.."="..(a.n or 1),a.flags
  return r
end
local function side(tag)
  local s={t=0,w=world,wire={},logs={},reads=0,writes=0,born=0,dead=0,published=0,tag=tag}
  local c
  local api={now=function()return s.t end,send=function(line)s.wire[#s.wire+1]=line end,
    log=function(l)s.logs[#s.logs+1]=l end,cargoAllowed=Runtime.cargo,
    cargoWorld=function()if c.connected then return s.w end end,
    describe=function(a)s.reads=s.reads+1;return describe(a) end,
    label=function(a)return a.label end,
    canSpawn=function()return not s.far end,
    hand=function()end,
    grabbed=function()if s.hand then return s.hand.pid,s.hand end end,
    itemCurrent=function(a,k)return a and not a.gone and a.pid==k and a.w==s.w end,
    itemBasis=function(a,k)return a.basis or a.stable and "U"..a.stable end,
    itemPublished=function(k,a,id,d)
      assert(c.l2n[k]==id and c.n2l[id]==k and c.items[k]==a and d.items)
      s.published=s.published+1
    end,
    destroy=function(a)
      assert(a~=s.hand and not a.gone)
      s.dead=s.dead+1
      a.gone=true
      c:itemEnd(a.pid,0,a.label)
    end,
    spawn=function(r)
      s.born=s.born+1
      local k=s.collision or pid((tag=="H" and 20000 or 30000)+s.born)
      local a={pid=k,label=r.items[1].path,x=r.x,n=r.items[1].n,w=s.w}
      if s.uncertain then return end
      return k,a
    end,
    world=function(r)if not s.noFrame then return r end end,
    pose=function(a)
      local r=target(a.x)
      if a.deck then r.f="BP_Boat_Barge_C" end
      if a.weld then r.binding,r.weld="V",{p=-88,w=0,r=0} end
      return r
    end,
    move=function(a,r)
      assert(a~=s.hand,"write to occupied hand")
      assert(not a.gone and a.w==s.w)
      s.writes=s.writes+1
      a.x,a.last,a.calls=r.x,r,(a.calls or 0)+1
      if r.held then a.lifts=(a.lifts or 0)+1 end
      if r.deferred then a.early=(a.early or 0)+1 end
    end}
  c=Core.new(api,tag)
  c.connected=true
  s.c=c
  function s:add(k,x,label,fresh,stable,policy)
    local a={pid=k,x=x,label=label or tire,w=self.w,stable=stable or tostring(40000+(tonumber(k)-math.mininteger))}
    if fresh==nil then c:note(k) end
    c.cargo:stamp(c,k,a.stable)
    c:itemBegin(k,a,fresh,policy)
    return a
  end
  function s:deliver(dest,mask)
    local batch=self.wire
    self.wire={}
    for _,line in ipairs(batch) do
      if not mask or mask(line,dest,self) then dest.c:receive(line) end
    end
  end
  return s
end
local function pair()
  local h,g=side("H"),side("C")
  local t=0
  local function tick(n,mask,dt)
    for _=1,n or 1 do
      t=t+(dt or .06)
      h.t,g.t=t,t
      h.c:tick();g.c:tick()
      -- Both clients see their native hand before either delivery. Each
      -- round trip therefore requires at least one more frame.
      h:deliver(g,mask);g:deliver(h,mask)
    end
  end
  return h,g,tick
end
local function count(t)local i=0;for _ in pairs(t)do i=i+1 end;return i end
local function check(mark,pattern)return mark and mark:match(pattern) end
local keys={}
for n=1,12 do keys[n]=pid(n*13) end

-- A settled item on WorldStaticActor is an unbound release. The ordinary
-- movement adapter cannot move it. The second case models a receiver
-- whose copy remains loose for several seconds past the final M.
for _,driver in ipairs({"H","C"}) do
  for _,mode in ipairs({"early","live","equal","moving","stale","busy","reconnect","world","stamp",
      "body","anchor","flags","other","changed","replayed","missing","wrong","readback","range",
      "late","no-fit","partial","still-loose","source-unknown","source-moved"}) do
    local src,dst,tick=pair()
    if driver=="C" then src,dst=dst,src end
    local key=keys[1]
    local a,b=src:add(key,195),dst:add(key,mode=="range" and 560 or mode=="equal" and 195 or 100)
    local twin=dst:add(keys[2],100)
    local original=b.x
    local write,P,T,tries=0,0,0,0
    for _,s in ipairs({src,dst}) do
      s.c.api.itemHeld=function(o)return s.busy==o end
      s.c.api.cargoPier=function(o,k,item)
        assert((o==a or o==b) and k==key and item==tire)
        if o==a and mode=="source-unknown" or o==b and mode=="other" then return end
        local q=target(o.x)
        q.body,q.flags,q.fixture=s.body or s.tag,s.flags or 1,s.anchor or s.tag
        if s.loose then q.loose,q.fixture=true,nil end
        return q
      end
      s.c.api.pose=function(o)
        local q=target(o.x)
        if not s.loose then q.binding=nil end
        return q
      end
    end
    dst.c.api.placePier=function(o,k,e,h)
      assert(o==b and k==key and dst.c.cargo.incoming[k]==h and not dst.loose and not dst.busy)
      tries=tries+1
      if mode=="no-fit" then return end
      write=write+1
      b.x=mode=="partial" and 150 or e.goal.x
      return true
    end
    dst.c.api.move=function(o,r)assert(o==b and (r.handRelease or r.held))end
    local last
    local function watch(line,to,from)
      assert(not line:match("^[DN]\t"))
      if line:match("^m7\tP\t") then
        P=P+1
        assert(from==src and P<=8)
        if mode=="missing" then return false end
        if mode=="replayed" and P>1 then to.c:receive(last);return false end
        if mode=="wrong" then
          to.c:receive(line:gsub("\t%d+$","\t256"))
          to.c:receive(line:gsub("\t%d+$","\t01"))
          to.c:receive(line:gsub(world,("abcd"):rep(8)))
          return false
        end
        if mode=="source-moved" and P==1 then a.x=202 end
        last=line
      elseif line:match("^m7\tT\t") then
        T=T+1
        assert(from==dst and b.x==a.x and not dst.loose)
      end
      return true
    end
    if mode=="live" or mode=="late" then
      src.hand,src.loose,dst.loose=a,true,true
      tick(15,watch)
      src.hand=nil
      tick(14,watch)
      src.loose=nil
    else
      assert(src.c.cargo:grab(src.c,key,src.t,true))
      src.c.cargo:unheld(src.c,key)
      if mode=="still-loose" then dst.loose=true end
    end
    for i=1,170 do
      tick(1,watch)
      local lease=dst.c.cargo.incoming[key]
      local check=lease and lease.pierCheck
      if i==77 and mode=="live" or i==152 and mode=="late" then dst.loose=nil end
      if check and check.before and not check.placed then
        if mode=="moving" then b.x=101
        elseif mode=="busy" then dst.busy=b
        elseif mode=="stamp" then b.stable="178"
        elseif mode=="changed" then b.n=2
        elseif mode=="reconnect" then dst.c.cargo:offline()
        elseif mode=="body" then dst.body="changed"
        elseif mode=="anchor" then dst.anchor="changed"
        elseif mode=="flags" then dst.flags=2
        elseif mode=="world" then dst.w=("f"):rep(32)
        elseif mode=="stale" then check.at=check.at-10 end
      end
      if write>0 and mode=="readback" then dst.busy=b end
    end
    if last then for _=1,20 do dst.c:receive(last) end end
    tick(1,watch)
    assert(twin.x==100 and dst.dead==0)
    assert(dst.born==0 and not next(dst.c.tomb) and write<=1 and tries<=1)
    if mode=="early" or mode=="live" or mode=="equal" then
      assert(P>=2 and P<=8 and T==1 and b.x==a.x and write==(mode=="equal" and 0 or 1),mode)
      assert(src.c.cargo.turns[key].pierDone and (not src.c.cargo.grips[key] or mode=="live"),mode)
    elseif mode=="readback" or mode=="partial" then assert(T==0 and write==1,mode)
    else
      assert(T==0 and write==0 and (b.x==original or mode=="moving"),mode)
      assert(tries==(mode=="no-fit" and 1 or 0),mode)
    end
  end
end
print("PASS static pier release, early + live, delayed local weld, 50 success and rejection cases")

-- A change of support is native state. It cannot be guessed from the
-- coordinates of a release. Model two independent endpoints and a second
-- real grip on the same object, including a delayed copy of the first J.
for _,driver in ipairs({"H","C"})do
  for _,mode in ipairs({"mismatch","reverse","first-lost","both-pier","both-barge","falling","no-parent",
      "unknown","changed","actor","anchor","flags","hand","stale","world","offline","slot","stamp",
      "other-key","other-turn","other-world","other-basis","other-flags","malformed","duplicate","instant","late"})do
    local h,g,tick=pair()
    local src,dst=h,g
    if driver=="C" then src,dst=g,h end
    local key=keys[1]
    local a,b=src:add(key,160),dst:add(key,160)
    local twin=dst:add(keys[2],160)
    local matched=mode=="mismatch" or mode=="reverse" or mode=="first-lost"
    local messages,saved,reread,T={H=0,C=0},{},0,0
    local restoring=false
    local function mismatch(s)
      local n=0
      for _,log in ipairs(s.logs)do
        if log:find("cargo7 support mismatch",1,true) then
          assert(log:find("local=",1,true) and not log:find(key,1,true))
          n=n+1
        end
      end
      return n
    end
    for _,s in ipairs({src,dst}) do
      s.c.api.itemHeld=function(o)return s.busy==o end
      s.c.api.pose=function(o)
        local q=target(o.x)
        if s.mount then q.binding=nil end
        if s.mount=="V" then q.f,q.y="BP_Boat_Barge_C",-770 end
        return q
      end
      s.c.api.move=function(o,r)
        assert(o==s.c.items[key] and o~=s.hand and (r.handRelease or r.held))
        if restoring and r.held then reread=reread+1 end
      end
      s.c.api.cargoSupport=function(o,k,item)
        assert(k==key and o==s.c.items[k] and item==tire)
        s.reads7=(s.reads7 or 0)+1
        if not s.mount then return end
        local q=target(o.x)
        q.body,q.flags,q.support,q.anchor=s.body or s.tag,s.flags or 1,s.mount,s.anchor or s.mount
        return q
      end
      s.c.api.cargoPier=function(o,k,item)
        if s.mount=="P" then
          local q=target(o.x)
          q.body,q.flags,q.fixture=s.tag,1,s.tag
          return q
        end
      end
      s.c.api.placePier=function()error("support report authorized a write")end
    end
    local function watch(line,to,from)
      assert(not line:match("^[ND]\t") and not line:match("^m7\t[WK]\t"))
      if line:match("^m7\tT\t") then T=T+1 end
      if not line:match("^m7\tJ\t") then return true end
      assert(not restoring)
      saved[#saved+1]={line,to}
      local n=messages[from.tag]+1
      messages[from.tag]=n
      assert(n<=3 and line:sub(-1)==tostring(n))
      if mode=="first-lost" and n==1 then return false end
      if mode=="other-key" then to.c:receive((line:gsub("\t"..key:gsub("%-","%%-").."\t","\t"..keys[2].."\t")));return false end
      if mode=="other-turn" then to.c:receive((line:gsub("\t"..driver.."1\t","\t"..driver.."2\t")));return false end
      if mode=="other-world" then to.c:receive((line:gsub(world,("ab"):rep(16))));return false end
      if mode=="other-basis" then to.c:receive((line:gsub("\tU%d+\t","\tU45\t")));return false end
      if mode=="other-flags" then to.c:receive((line:gsub("\tV\t1\t","\tV\t2\t")));return false end
      if mode=="malformed" then
        for _,suffix in ipairs({"\t-\t1\t1","\tV\t256\t2","\tV\t01\t2","\tV\t1\t4","\tV\t1\t1\tx"})do
          to.c:receive((line:gsub("\tV\t1\t%d$",suffix)))
        end
        return false
      end
      if mode=="duplicate" or mode=="instant" then
        if n==1 then
          for i=1,100 do to.c:receive(line) end
          if mode=="instant" then to.c:receive((line:gsub("1$","2")));to.c:receive((line:gsub("1$","3"))) end
        end
        return false
      end
      if mode=="late" then return false end
      return true
    end
    src.hand=a;tick(11,watch)
    src.hand=nil;tick(8,watch)
    assert((src.reads7 or 0)>0 and (dst.reads7 or 0)>0 and #saved==0)
    if mode~="falling" then
      src.mount=(mode=="reverse" or mode=="both-pier") and "P" or "V"
      dst.mount=(mode=="reverse" or mode=="both-barge") and "V" or "P"
    end
    if mode=="unknown" then dst.mount="?" end
    if mode=="no-parent" then dst.mount=nil end
    local changed=false
    for i=1,170 do
      tick(1,watch)
      local e=dst.c.cargo.support and dst.c.cargo.support[key]
      if e and e.sample and not changed then
        changed=true
        if mode=="changed" then dst.body="replacement"
        elseif mode=="actor" then dst.c.items[key]=twin
        elseif mode=="anchor" then dst.anchor="foreign"
        elseif mode=="flags" then dst.flags=2
        elseif mode=="hand" then dst.busy=b
        elseif mode=="stale" then e.at=e.at-9
        elseif mode=="world" then dst.w=("cd"):rep(16)
        elseif mode=="offline" then dst.c.cargo:offline()
        elseif mode=="slot" then b.n=2
        elseif mode=="stamp" then b.stable="75" end
      end
    end
    assert(not src.c.cargo.support and not dst.c.cargo.support)
    local expect=matched and 1 or 0
    assert(mismatch(src)==expect and mismatch(dst)==expect,mode.."/"..driver)
    assert(T==(mode=="both-pier" and 1 or 0) and a.x==160 and b.x==160 and twin.x==160,mode)
    assert(src.dead+dst.dead+src.born+dst.born==0 and not next(src.c.tomb) and not next(dst.c.tomb))
    for _,q in ipairs(saved)do q[2].c:receive(q[1]) end
    if matched then
      assert(messages.H==3 and messages.C==3 and src.c.cargo.turns[key].supportConflict)
      restoring=true
      h.mount,g.mount=nil,nil
      h.hand=h.c.items[key];tick(12,watch)
      for _,q in ipairs(saved)do q[2].c:receive(q[1]) end
      h.hand=nil;tick(7,watch)
      h.mount,g.mount="P","P";tick(165,watch)
      assert(reread>0 and T==1 and mismatch(h)==1 and mismatch(g)==1)
    end
  end
end
print("PASS support comparison, 54 opposite hand, fall, withheld or replayed reports and host recovery cases")


-- Saturate the bounded incoming table. Deliberate releases only, at
-- 10 offers per time slice. Hold the free body through initial polls.
do
  local dst=side("C")
  local pids,reads,peak,total,writes,ack={},0,0,0,0,0
  dst.c.api.move=function(a,r)assert(not a.gone)end
  dst.c.api.cargoPier=function(o,k,item)
    reads=reads+1
    local q=target(o.x)
    q.body,q.flags=k,1
    if dst.t>5 then q.fixture="peer" else q.loose=true end
    return q
  end
  dst.c.api.placePier=function(o,k,e,h)
    assert(not o.placed and dst.t>5)
    o.placed=true
    writes=writes+1
    o.x=e.goal.x
    return true
  end
  for i=1,96 do
    local k=pid(1000+i)
    local b=dst:add(k,100)
    dst.t=.28*math.floor((i-1)/10)
    local g={"m7","G",world,"H"..i,k,"U"..b.stable,Cargo.signature(dst.c.api.describe(b)),"L"}
    dst.c:receive(table.concat(g,"\t"))
    assert(dst.c.cargo.incoming[k])
    pids[k]=i
  end
  dst.t=2.82
  for k,i in pairs(pids) do
    dst.c:receive(table.concat({"M",k,150,10,300,0,35,0,"","1","","L","H"..i},"\t"))
  end
  for n=1,2 do
    dst.t=dst.t+.2
    for k,i in pairs(pids) do
      dst.c:receive(table.concat({"M",k,145,10,300,0,35,0,"","0","release","H"..i},"\t"))
      dst.c:receive(table.concat({"m7","P",world,"H"..i,k,n,1},"\t"))
    end
  end
  for i=1,200 do
    dst.t=dst.t+.04
    reads=0
    dst.c.cargo:retry(dst.c,dst.t)
    peak,total=math.max(peak,reads),total+reads
  end
  for _,m in ipairs(dst.wire) do
    if m:find("^m7\tT") then ack=ack+1 else assert(m:find("^m7\tA")) end
  end
  assert(peak<=6 and total<=600 and writes==96 and ack==96)
end

do
  local src,dst,tick=pair()
  local k=pid(520)
  local a=src:add(k,140)
  dst:add(k,100)
  local offers,reads={},0
  src.c.api.cargoPier=function(o,key,item)
    reads=reads+1
    if src.unavailable then return end
    local q=target(o.x)
    q.body,q.fixture,q.flags="H","root",1
    return q
  end
  src.c.api.pose=function(o)local q=target(o.x);q.binding=nil;return q end
  dst.c.api.move=function()end
  local function trace(line,to,from)
    if line:match("^m7\tP\t")then offers[#offers+1]=line end
    return true
  end
  assert(src.c.cargo:grab(src.c,k,src.t,true))
  src.c.cargo:unheld(src.c,k)
  tick(40,trace)
  assert(#offers>=2 and #offers<=8)
  local ack=offers[2]:gsub("\tP\t","\tT\t")
  local changed=ack:gsub("\t1$","\t2")
  src.unavailable,reads=true,0
  for i=1,10000 do src.c:receive(changed) end
  assert(reads==0)
  for i=1,10000 do src.c:receive(ack) end
  assert(reads==1 and not src.c.cargo.turns[k].pierDone)
  src.unavailable=false
  tick(180,trace)
  src.c:receive(ack)
  assert(src.c.cargo.turns[k].pierDone and #src.logs==1 and src.logs[1]:find("static release not confirmed",1,true))
end
print("PASS 96 static releases under budget, 20,000 invalid/repeated receipts, stale ACK diagnosed")


-- Crossed pre-READY releases, then a real simultaneous grip whose
-- guest keeps the body beyond the host's entire settling tail.
do
  local function conflict(mode,delay)
    local h,g,tick=pair()
    local key=keys[1]
    local a,b=h:add(key,150),g:add(key,40)
    local twin=g:add(keys[2],40)
    local frames,placed,requests,answers,acks=0,0,0,0,0
    for _,s in ipairs({h,g})do
      s.c.api.pose=function(o)
        local q=target(o.x)
        if not s.hand then q.binding=nil end
        return q
      end
      s.c.api.itemHeld=function(o)return s.busy==o or s.hand==o end
      s.c.api.move=function(o,r)
        assert(o==b and not s.hand and not s.busy)
        frames=frames+1
      end
      s.c.api.cargoPier=function(o,k,item)
        assert(k==key and item==tire and not s.hand)
        local q=target(o.x)
        q.body,q.fixture,q.flags=k,s.part or s.tag,s.flags or 1
        return q
      end
      s.c.api.placePier=function(o,k,e,turn)
        assert(s==g and k==key and o==b and not s.hand and not s.busy)
        placed=placed+1
        o.x=e.goal.x
        return true
      end
    end
    local function watch(l,to,from)
      assert(not l:match("^[ND]\t"))
      if l:match("^m7\tR\t") then
        requests=requests+1
        if mode=="connection" then to.c.cargo:offline() end
        if mode=="missing-R" then return false end
      elseif l:match("^m7\tP\t") then
        if l:sub(-2)=="\tR" then
          answers=answers+1
          if mode=="missing-reply" then return false end
          if mode=="bad-mark" then to.c:receive(l:gsub("\tH1\t","\tH99\t"));return false end
          if mode=="bad-flags" then to.c:receive(l:gsub("\t1\tR$","\t3\tR"));return false end
          if mode=="world" then to.w=("c"):rep(32) end
          if mode=="busy" then to.busy=b end
          if mode=="stale-reply" then to.t=to.t+4;to.c:receive(l);to.t=to.t-4;return false end
          if mode=="wrong-id" then to.c:receive(l:gsub("\t%-?%d+\t8\t1","\t"..keys[2].."\t8\t1"));return false end
          for _=1,3 do to.c:receive(l) end
        elseif mode=="no-proofs" then return false end
      elseif l:find("\tsnapshot\t",1,true) then
        if mode=="no-snapshot" then return false end
        if mode=="false-snapshot" then to.c:receive(l:gsub("\t210\t","\t239\t"));return false end
      elseif l:match("^m7\tT\t") then
        assert(b.x==a.x)
        acks=acks+1
      end
      return true
    end
    local function arm(s)
      assert(s.c.cargo:grab(s.c,key,s.t,true))
      s.c.cargo:unheld(s.c,key)
    end
    if mode=="crossed" or mode=="reverse" then
      arm(h);arm(g)
      if mode=="reverse" then
        h.t,g.t=.041,.041
        h.c:moves(h.t);g.c:moves(g.t)
        g:deliver(h,watch);h:deliver(g,watch)
      end
    elseif mode=="priority" or mode=="before-send" then
      if mode=="before-send" then arm(h) end
      h.c.api.cargoPending=function(o,k,sig,now)return o==a and k==key and now<.1 end
      arm(g)
      g.t,h.t=.041,.041
      g.c:moves(g.t);g:deliver(h,watch)
      if mode=="priority" then
        assert(not h.c.cargo.incoming[key] and not h.c.cargo.previous[key])
        arm(h)
      end
    else
      h.hand,g.hand=a,b
      tick(10,watch)
      h.hand=nil;a.x=210
      tick(delay,watch)
      assert(placed==0 and b.x==40 and g.hand==b and frames==0)
      if mode=="source-moved" then a.x=214 end
      if mode=="different-parent" then h.part="changed" end
      if mode=="changed-flags" then h.flags=4 end
      if mode=="changed-item" then a.n=2 end
      if mode=="recipient-item" then b.n=2 end
      if mode=="stale-id" then b.stable="8374" end
      g.hand=nil
    end
    tick(180,watch)
    assert(requests<=1 and answers<=1 and placed<=1 and twin.x==40 and h.dead==0 and g.dead==0)
    if mode=="ok" or mode=="crossed" or mode=="reverse" or mode=="priority" or mode=="before-send" then
      assert(a.x==b.x and placed==1 and acks==1,mode..delay)
      if mode=="ok" and delay>=35 then assert(answers==1 and requests==1) end
    else
      assert(b.x==40 and placed==0 and acks==0,mode)
    end
  end
  for _,mode in ipairs({"crossed","reverse","priority","before-send"}) do conflict(mode,0) end
  for _,delay in ipairs({2,20,35,60,80,150,400}) do conflict("ok",delay) end
  for _,mode in ipairs({"connection","missing-R","missing-reply","bad-mark","bad-flags","world","busy",
      "stale-reply","wrong-id","no-proofs","no-snapshot","false-snapshot","source-moved","different-parent",
      "changed-flags","changed-item","recipient-item","stale-id"}) do conflict(mode,150) end
  print("PASS crossed early releases and late static host resample, 11 success and 18 refusal cases")
end


-- A settled mesh can retain several extra scene components after the
-- last regular movement sample. Wait for a clean, independently measured
-- inventory root. Neither the attachment nor its pose may change.
for _,driver in ipairs({"H","C"}) do
  for _,mode in ipairs({"both","recipient","sender","permanent","destination","changed","body","anchor",
      "source-flag","source-busy","forget","offline","peer-anchor","peer-body","peer-changed","peer-busy"}) do
    local src,dst,tick=pair()
    if driver=="C" then src,dst=dst,src end
    local k=keys[1]
    local a,b=src:add(k,175),dst:add(k,187.55)
    local twin=dst:add(keys[2],187.55)
    local start,attempts,offers,acks,late,paired,startP=0,0,0,0,0,0,nil
    local function blocked(s)
      if s==src then
        return mode~="recipient" and (mode=="permanent" or s.t-start<2.44)
      end
      return mode~="sender" and (mode=="destination" or s.t-start<(mode=="both" and 2.44 or 5.2))
    end
    for _,s in ipairs({src,dst})do
      s.c.api.itemHeld=function(o)return s.busy==o or s.hand==o end
      s.c.api.pose=function(o)
        local q=target(o.x)
        if not s.hand and s.t-start>=1.21 then q.binding=nil end
        return q
      end
      s.c.api.cargoPier=function(o,key,item)
        assert((o==a or o==b) and key==k and item==tire)
        local q=target(o.x)
        q.body,q.flags,q.anchor=s.body or s.tag,s.flags or 0,s.anchor or s.tag
        if blocked(s) then q.pending=true else q.fixture=s.tag.."/inventory" end
        return q
      end
    end
    dst.c.api.move=function(o,r)assert(o==b and (r.held or r.handRelease))end
    dst.c.api.placePier=function(o,key,check,h)
      assert(not blocked(src) and not blocked(dst) and not dst.busy and o==b and key==k)
      attempts=attempts+1
      o.x=check.goal.x
      return true
    end
    local function capture(line,to,from)
      assert(not line:find("^[ND]\t"))
      if line:match("^m7\tP\t") then
        assert(not blocked(src))
        startP=startP or src.t-start
        offers=offers+1
        if src.t-start>2.3 then paired=paired+1 end
      elseif line:match("^m7\tT\t") then
        acks=acks+1
      elseif line:match("^M\t") and src.t-start>2.3 then
        assert(not blocked(src) and from==src and line:find("\t0\trelease\t",1,true))
        late=late+1
      end
      return true
    end
    src.hand=a
    tick(18,capture)
    start,src.hand,a.x=src.t,nil,195
    tick(36,capture)
    assert(not src.c.trail[k] and attempts==0)
    if mode=="changed" then a.x=196
    elseif mode=="body" then src.body="foreign"
    elseif mode=="anchor" then src.anchor="other"
    elseif mode=="source-flag" then src.flags=2
    elseif mode=="source-busy" then src.busy=a
    elseif mode=="forget" then src.c.cargo:forget(src.c,k)
    elseif mode=="offline" then src.c.cargo:offline() end
    tick(26,capture)
    if mode=="peer-anchor" then dst.anchor="other"
    elseif mode=="peer-body" then dst.body="foreign"
    elseif mode=="peer-changed" then b.x=189
    elseif mode=="peer-busy" then dst.busy=b end
    tick(155,capture)
    assert(offers<=8 and late==paired and twin.x==187.55 and not src.c.cargo.pierWatch)
    if mode=="both" or mode=="sender" or mode=="recipient" then
      assert(attempts==1 and offers>=2 and acks==1 and a.x==b.x,mode)
      if mode~="recipient" then assert(startP>2.44 and paired>=2) end
      for _,m in ipairs(src.logs)do assert(not m:find("static release not verified",1,true)) end
    else
      assert(attempts==0 and acks==0 and b.x~=195,mode)
    end
  end
end
print("PASS 32 delayed inventory-only attachments, both roles, lifecycle and movement exclusions")

-- One hundred complete trips each way, twelve objects including identical
-- neighbors in an identical starting pose. A stale M from before the
-- return trip must never control the next event.
do
  local h,g,tick=pair()
  for _,id in ipairs(keys) do h:add(id,300);g:add(id,300) end
  local marks,stale={},{}
  local function trace(line,to,from)
    local mark=line:match("^m7\tG\t%x+\t([HC]%d+)\t")
    if mark then
      assert(not marks[mark],"unexpected retransmission")
      marks[mark]=true
    end
    if line:sub(1,2)=="M\t" and line:find("\t1\t\tL\t",1,true) then stale[from.tag]=line end
    return true
  end
  local function carry(src,dst,key,x)
    local a,b=src.c.items[key],dst.c.items[key]
    local same={}
    for k,v in pairs(dst.c.items)do same[k]=v.x end
    src.hand=a;a.x=x-50
    tick(5,trace)
    assert(b.last and b.last.held and b.x==x-50,"grip not visible at peer")
    src.hand=nil;a.x=x
    tick(3,trace)
    assert(b.last.handRelease and not b.last.held and b.x==x,"missed return drop")
    local localMark,peer=src.c.cargo.grips[key],dst.c.cargo.grips[key]
    assert(localMark and localMark.done and peer and peer.done and localMark.mark==peer.mark)
    for k,v in pairs(dst.c.items)do if k~=key then assert(v.x==same[k]) end end
    for _,s in ipairs({src,dst})do
      assert(s.dead==0 and s.born==0 and count(s.c.items)==#keys and s.c.cargo.count==0)
    end
  end
  for j=1,100 do
    local key=keys[1+(j-1)%#keys]
    carry(g,h,key,j*100)
    local old=stale.C
    carry(h,g,key,j*100+160)
    local n=h.writes;h.c:receive(old);assert(h.writes==n,"stale hand restored")
  end
  assert(count(marks)==200 and h.c.cargo.serial==100 and g.c.cargo.serial==100)
  assert(count(h.c.cargo.turns)<=#keys and count(g.c.cargo.incoming)<=#keys)
  print("PASS m7 100 guest -> host and 100 host -> guest, 12 same-type objects, 200 marks")
end

-- Equal raw PID, location, asset and quantity on two independent births.
-- Neither is a replica of the other, including the former twin case.
for _,kind in ipairs({tire,trash,iron}) do
  local h,g,tick=pair()
  local k=keys[1]
  local a,b=h:add(k,5,kind,true,"501"),g:add(k,5,kind,true,"502")
  h.hand,g.hand=a,b
  tick(16)
  local x,y=h.c.items[h.c:loc("C"..k)],g.c.items[g.c:loc("H"..k)]
  assert(x and y and x~=a and y~=b and h.born==1 and g.born==1)
  assert(h.published==1 and g.published==1)
  a.x,b.x=320,750;tick(5)
  assert(x.x==750 and y.x==320 and a.x==320 and b.x==750)
  h.hand,g.hand=nil,nil;tick(2)
  h.c:itemEnd(k,0,kind);tick(11)
  assert(g.dead==1 and y.gone and not b.gone and x and not x.gone and h.dead==0)
  g.c:receive("D\t"..k.."\t"..kind.."\tU501")
  assert(not b.gone and not g.c.tomb[k])
  h.c:snapshot();h:deliver(g);tick(3)
  assert(h.born==1 and g.born==1 and g.dead==1)
end
print("PASS independent native PID collisions, identical material or trash, targeted delete")

-- Both actors arrived after the initial scan. Both exact native IDs,
-- class, complete manifest and same world are needed for the late path.
do
  local h,g,tick=pair()
  local k=keys[8]
  h.c:note(keys[1]);g.c:note(keys[1])
  local a,b=h:add(k,100,tire,false),g:add(k,100,tire,false)
  assert(not h.c:trusted(k) and not h.c.seen[k])
  g.hand=b;b.x=234
  tick(6)
  assert(a.x==234 and a.last.held and h.c.seen[k] and h.c:trusted(k) and g.c:trusted(k))
  assert(not h.c:trusted(keys[7]) and not g.c:trusted(keys[9]),"group trust expanded")
  g.hand=nil;tick(2)
  h.c:itemEnd(k,3,tire)
  assert(not h.c.seen[k] and not h.c:trusted(k))
  assert(not h.c.cargo.late[k] and not h.c.endQ[k])
end
for _,reason in ipairs({"second","quantity","asset","world","class","native","missing","T","end","tomb","private","contents","late","mixed","startup"})do
  local h,g,tick=pair()
  local k=keys[6]
  h.c:note(keys[1])
  local a,b=h:add(k,10,tire,false),g:add(k,10,tire,false)
  if reason=="second" then a.stable="999";h.c.cargo.identity[k]="U999"
  elseif reason=="quantity" then a.n=2
  elseif reason=="asset" then a.label=iron
  elseif reason=="world" then h.w=("bc"):rep(16);a.w=h.w
  elseif reason=="class" then a.kind="/Game/Blueprints/BP_Other.BP_Other_C"
  elseif reason=="native" then a.gone=true
  elseif reason=="missing" then h.c.items[k]=nil
  elseif reason=="T" then a.basis,b.basis="T","T"
  elseif reason=="mixed" then a.basis,b.basis="S","T"
  elseif reason=="startup" then a.basis,b.basis="S","S"
  elseif reason=="end" then h.c.endQ[k]={t=90}
  elseif reason=="tomb" then h.c.tomb[k]=true
  elseif reason=="private" then h.c.cargo.blocked[k]="private loot"
  elseif reason=="contents" then a.content=tire.."=1;"..iron.."=2"
  elseif reason=="late" then a.basis="U0" end
  g.hand=b;b.x=55;tick(8);g.hand=nil;tick(30)
  assert(h.writes==0 and h.born==0 and h.dead==0 and a.x==10 and not h.c.seen[k],reason)
end
print("PASS verified late registration and rejection of 15 identity or lifecycle conflicts")

-- The native hand can open and close before an ACK, including while N
-- or its response has been delayed or discarded. No stale hold is sent.
for _,mode in ipairs({"late-hand","late-N","late-ACK","early","remote-load","far-new"}) do
  local h,g,tick=pair()
  local k=keys[2]
  local fresh=(mode=="late-N" or mode=="late-ACK" or mode=="far-new") and true or nil
  local a=not fresh and mode~="remote-load" and h:add(k,5)
  local b=g:add(k,5,tire,fresh,nil,mode=="far-new" and "defer" or nil)
  local dropped=0
  local function loss(line)
    if (mode=="late-N" and line:match("^N\t") or mode=="late-ACK" and line:match("^m7\tN\t")
        or mode=="late-hand" and line:match("^m7\tA\t")) and dropped==0 then
      dropped=1;return false
    end
    return true
  end
  if mode=="early" then
    assert(g.c.cargo:grab(g.c,k,g.t,true));g.c.cargo:unheld(g.c,k)
  else g.hand=b;tick(1,loss);g.hand=nil end
  b.x=135
  if mode=="remote-load" then tick(7,loss);a=h:add(k,5,tire,false) end
  tick(40,loss)
  if fresh then
    a=h.c.items[h.c:loc("C"..k)]
    assert(h.born==1 and g.published==1 and not next(g.c.cargo.offers),mode)
  end
  assert(a and a.x==135 and a.last.handRelease and not a.lifts and a.early==1,mode)
  if mode:find("late",1,true) then assert(dropped==1) end
end
print("PASS early drop, late peer, far witnessed birth and missing grip or N acknowledgements")

do
  local h,g,tick=pair()
  local k=keys[6]
  local a,b=h:add(k,22),g:add(k,22)
  h.hand=a;a.unreadable=true;tick(2)
  a.x=286;a.unreadable=nil;h.hand=nil
  tick(14)
  assert(b.early==1 and not b.lifts and b.x==286 and h.c.cargo.touched[k])
  tick(40)
  b.x=22
  h.c:snapshot();h:deliver(g)
  assert(b.x==286 and not b.last.handRelease)
  a.gone=true;a.x=914
  h.c:snapshot();h:deliver(g)
  assert(b.x==286,"stale host actor escaped through snapshot")
end
print("PASS brief loose grab before descriptor readiness, verified snapshot and stale-body exclusion")

do
  local h,g,tick=pair()
  local k=keys[5];local n="H"..k
  local a,b=h:add(k,15),g:add(k,15)
  h.c.l2n[k],h.c.n2l[n],h.c.spawned[n]=n,k,k
  g.c.api.savedItem=function(o,p,r)return o==b and p==k and r.source==p end
  g.hand=b;tick(2)
  h.c:snapshot();h:deliver(g);tick(17)
  assert(g.c.remoteQ[n] and g.c.remoteQ[n].holdUntil and not g.c.l2n[k])
  assert(g.born==0 and h.writes==0 and not g.c.uncertainSpawn[n])
  g.hand=nil;b.x=114;tick(22)
  assert(g.c.l2n[k]==n and g.c.n2l[n]==k and g.c.items[k]==b and g.born==0 and h.born==0)
  assert(a.x==114 and a.last.handRelease and not a.lifts and a.early==1)
end
print("PASS saved replay while guest hand occupied, original actor linked after release, no duplicate")

-- An N from a host snapshot can match one primary ID, the class, the
-- exact manifest AND the location in a different startup actor. Never
-- let that old restore shortcut give a later D control of this body.
for _,mode in ipairs({"different","absent","same","late","invalid","downgrade","wrong-role"}) do
  local h,g=side("H"),side("C")
  local k=keys[5]
  local a=h:add(k,15,iron,true,"144221")
  local fresh
  if mode=="late" then fresh=false;g.c:note(keys[1]) end
  local b=g:add(k,15,iron,fresh,mode=="different" and "144222" or "144221")
  local n="H"..k
  if mode=="late" then assert(not g.c:trusted(k)) end
  g.c.api.savedItem=function(o,p,r)return o==b and p==k and r.source==p end
  h.t,g.t=1,1
  h.c:flushItems(h.t)
  local live=assert(h.wire[1])
  h.wire={}
  h.c:snapshot()
  local offer=assert(h.wire[1])
  if mode=="absent" then offer=offer:gsub("\t\tU144221$","")
  elseif mode=="invalid" then offer=offer:gsub("U144221$","U0144221")
  elseif mode=="downgrade" then
    g.c:receive(offer)
    offer=offer:gsub("\t\tU144221$","")
  elseif mode=="wrong-role" then
    n="C"..k
    offer=live:gsub("^N\tH","N\tC")
  end
  g.c:receive(offer);g.c:tick()
  if mode=="same" or mode=="late" or mode=="downgrade" then
    assert(g.c.n2l[n]==k and g.c.l2n[k]==n and g.c.items[k]==b and g.c.spawned[n]==k,mode)
  else
    assert(not g.c.n2l[n] and not g.c.l2n[k],mode)
    g.c:receive("D\t"..n.."\t"..iron)
  end
  assert(g.born==0 and g.dead==0 and g.writes==0 and not b.gone and a.x==15,mode)
end
print("PASS host replay requires both exact native IDs on startup and late same-position bodies")

-- A guest-originated printed item can have a C network key and a
-- different native key in the host slot. Keep both IDs, including
-- when zero is a real output flag.
for _,flag in ipairs({0,1,3})do
  local h,g=side("H"),side("C")
  local k,n=keys[5],"C"..keys[1]
  local beam=path("DA_Prop_Beam_Long")
  local a,b=h:add(k,15,beam,nil,"144221"),g:add(k,15,beam,nil,"144221")
  a.flags,b.flags=flag,flag
  h.c.l2n[k],h.c.n2l[n],h.c.spawned[n]=n,k,k
  g.c.api.savedItem=function(o,p,r)return o==b and p==k and r.source==p and r.flags==flag end
  h.t,g.t=1,1
  h.c:snapshot()
  assert(h.wire[1]:find("\t"..k.."\t"..flag.."\tU144221",1,true))
  h:deliver(g);g.c:tick()
  assert(g.c.n2l[n]==k and g.c.items[k]==b and g.c.l2n[k]==n)
  assert(g.born==0 and g.dead==0 and g.writes==0)
  a.gone=true
  h.c:snapshot()
  assert(#h.wire==0,"stale host item in N snapshot")
end
print("PASS host saved slot stamps, different C key and output flags round-trip")

-- Simultaneous grip. The host wins only for the shared target. No writes
-- to a hand, no native drop, and a long losing hold requests a fresh pose.
for _,delay in ipairs({1,6,65,190}) do
  local h,g,tick=pair()
  local k=keys[3]
  local a,b=h:add(k,20),g:add(k,20)
  local dl,dr=h:add(keys[4],50),g:add(keys[4],50)
  h.hand,g.hand=a,b;a.x,b.x=230,410
  tick(6)
  assert(g.c.cargo.yielding[k] and not h.c.cargo.yielding[k])
  assert(h.writes==0 and g.writes==0 and g.c.held==k and not g.c.trail[k])
  h.c:receive("D\t"..k.."\t"..tire.."\t"..h.c.cargo.identity[k])
  assert(not a.gone and not h.c.tomb[k])
  h.hand=nil;a.x=270;tick(delay)
  assert(a.x==270 and b.x==410 and h.writes==0 and g.writes==0)
  g.hand=nil;tick(6)
  assert(a.x==270 and b.x==270 and g.c.cargo.yielding[k]==nil,delay)
  g.hand=b;b.x=590;h.hand=dl;dl.x=320;tick(8)
  assert(a.x==590 and dr.x==320 and h.dead==0 and g.dead==0)
  assert(not g.c.cargo.yielding[k] and not h.c.cargo.yielding[keys[4]])
end
print("PASS host wins concurrent hand, occupied guest preserved, resample after long hold, next grab")

do
  local h,g,tick=pair()
  local k=keys[5]
  local a,b=h:add(k,50,tire,nil,"18"),g:add(k,50,tire,nil,"19")
  b.x=200;g.c.trail[k]=1;tick(5)
  assert(h.writes==0 and a.x==50)
  g.c:itemEnd(k,0,tire);tick(12)
  assert(h.dead==0 and not h.c.tomb[k])
  for _,v in ipairs({"","\tU19","\tU018","\tU18\textra"}) do
    h.c:receive("D\t"..k.."\t"..tire..v)
  end
  assert(h.dead==0)
  h.c:receive("D\t"..k.."\t"..tire.."\tU18")
  assert(h.dead==1)
end
do
  local h,g,tick=pair()
  local k=keys[7]
  local a,b=h:add(k,5,tire,true,nil,"block"),g:add(k,5,tire,nil)
  h.hand=a;tick(15)
  h.hand=nil;h.c:itemEnd(k,0,tire);tick(25)
  assert(g.writes==0 and g.born==0 and g.dead==0 and not b.gone)
end
print("PASS passive motion and D require second ID, blocked outputs stay private")

-- A delete accepted while the old actor existed is not a blanket rule
-- for that number. A subsequent stream-in can reuse its numeric ID and
-- even have the same label. Never borrow its new stamp for a snapshot.
do
  local tested=0
  for _,tagged in ipairs({false,true})do
    for _,remote in ipairs({false,true})do
      for _,mode in ipairs({"same","missing","changed","occupied","held","label","world","unknown-label","unmapped","lag"})do
        if (tagged or mode~="unmapped") and (not remote or mode~="lag") then
          tested=tested+1
          local s,k=side("H"),keys[3]
          local c=s.c
          local a=s:add(k,100,tire,tagged and true or nil)
          if tagged then s.t=1;c:flushItems(s.t) end
          local n=c:net(k)
          local stamp=c.cargo.identity[k]
          if mode=="missing" then c.cargo.identity[k]=nil end
          s.wire={}
          if remote then
            c:receive("D\t"..n.."\t"..tire..(tagged and "" or "\t"..stamp))
            if mode=="missing" and not tagged then
              assert(not a.gone and not c.tomb[n])
              c:itemEnd(k,3,tire)
            else assert(a.gone and c.tomb[n]) end
          else
            c:itemEnd(k,0,tire)
            if mode=="lag" then s.w=("fb"):rep(16) end
            s.t=s.t+1;c:flushItems(s.t)
            assert(c.tomb[n])
            if mode=="lag" or mode=="missing" and not tagged then assert(#s.wire==0) end
          end
          if mode=="occupied" then c.api.itemHeld=function()return true end end
          if mode=="held" then c.held=k end
          if mode=="unmapped" then c.n2l[n]=keys[5] end
          if mode=="world" then s.w=("aa"):rep(16) end
          if mode=="unknown-label" then c.api.label=function()end end
          local killed=s.dead
          local stable=(mode=="missing" or mode=="changed") and "802" or a.stable
          local b=s:add(k,100,mode=="label" and iron or tire,true,stable)
          if mode=="same" then assert(b.gone and s.dead==killed+1)
          else assert(not b.gone and s.dead==killed and not c.quietDestroy[k],mode) end
          s.wire={}
          c:snapshot()
          if mode=="missing" and not tagged or mode=="world" or mode=="lag" then
            assert(#s.wire==0,"old D escaped with a new stamp or world")
          elseif mode=="same" then
            assert(#s.wire==1 and s.wire[1]=="D\t"..n.."\t"..tire..(tagged and "" or "\t"..stamp))
          end
        end
      end
    end
  end
  assert(tested==36)
end
print("PASS 36 local/remote deletion replays, guarded hand, original stamp, mapping and world")

-- No queue growth on forged leases or unknown operations. One hundred
-- legitimate delayed spawn offers stay below the bounded retry budget.
do
  local h,g,tick=pair()
  local k=keys[1];local a=h:add(k,60)
  local sig=assert(Cargo.signature(describe(a)))
  for i=1,10000 do
    local id=pid(100+i)
    h.c:receive(table.concat({"m7","G",world,"C"..i,id,"U40013",sig,"L"},"\t"))
    h.c:receive("M\t"..id.."\t3\t1\t4\t0\t0\t0\t\t1\t\tL\tC"..i)
    h.c:receive("D\t"..id.."\t"..tire.."\tU1")
  end
  assert(#h.logs<=8 and not next(h.c.cargo.previous) and not next(h.c.cargo.incoming))
  assert(h.writes==0 and h.dead==0 and h.c.cargo.count==0 and not next(h.c.tomb))
  for _,id in ipairs({"C0","C01","C-00","H+1","C-9223372036854775809","H999999999999999999999"})do
    assert(not Cargo.validId(id,true))
  end
  assert(Cargo.validId("H"..tostring(math.mininteger),true))
  for i=1,100 do g:add(pid(i+1000),i,iron,true) end
  tick(9)
  assert(count(g.c.cargo.offers)<=96 and count(h.c.remoteQ)<=100)
  tick(110)
  assert(h.born==100 and g.published==100 and not next(g.c.cargo.offers))
  assert(count(h.c.items)==101 and h.dead==0 and h.writes==0)
end
print("PASS 10,000 invalid marks + D and M, bounded diagnostics, 100 simultaneous spawn offers")

do
  local h,g,tick=pair()
  local k=keys[3]
  local a=g:add(k,0,tire,true)
  a.unreadable=true
  tick(110)
  assert(g.c.cargo.deferred[k]==a and not g.c.newQ[k] and g.published==0)
  assert(not g.c.l2n[k] and not next(h.c.items) and h.born==0)
  a.unreadable=nil
  g.hand=a;tick(10)
  a.x=750;g.hand=nil;tick(5)
  local b=h.c.items[h.c:loc("C"..k)]
  assert(b and b.x==750 and g.published==1 and h.born==1)
end
print("PASS late readable description, no guessed birth, real hand retries only the original actor")

do
  local h=side("H")
  local grants={}
  for i=1,120 do
    local key=pid(i)
    local a=h:add(key,5)
    local sig=assert(Cargo.signature(describe(a)))
    grants[i]=table.concat({"m7","G",world,"C"..i,key,"U"..a.stable,sig,"L"},"\t")
  end
  for i=1,10000 do h.c:receive(grants[1+(i-1)%120]) end
  assert(h.reads<=10 and #h.wire<=10 and count(h.c.cargo.incoming)<=10 and #h.logs<=8)
  for i=11,120 do
    if i%10==1 then h.t=h.t+.26 end
    h.c:receive(grants[i])
  end
  assert(count(h.c.cargo.incoming)==96)
  h.t=h.t+9;h.c:tick()
  assert(not next(h.c.cargo.incoming))
  h.c:receive(grants[1]);assert(not h.c.cargo.incoming[pid(1)],"old grip revived")
  h.c:receive(grants[120]);assert(h.c.cargo.incoming[pid(120)])
  assert(h.writes==0 and h.dead==0 and h.born==0)
end
print("PASS 10,000 correctly formed requests, input budget, lease cap, expiry, no old claim replay")

-- Deliver before each local hand poll, preserving order under asymmetric
-- one-way delays. This includes the native hand being ahead of c.held.
local function delayed(a,b,peak)
  local h,g=side("H"),side("C")
  h.c.api.itemHeld=function(o)return h.hand==o end
  g.c.api.itemHeld=function(o)return g.hand==o end
  local frame,serial=0,0
  local out,back={},{}
  local function flush(q,d)
    while q[1] and q[1].due<=frame do d.c:receive(table.remove(q,1).line) end
  end
  local function enqueue(s,q,lag)
    for _,line in ipairs(s.wire)do
      serial=serial+1
      local jitter=peak and 1 or (serial*(a+b))%3-1
      local due=math.max(frame+1,frame+lag+jitter,q[#q] and q[#q].due or 0)
      q[#q+1]={line=line,due=due}
    end
    s.wire={}
  end
  local function tick()
    frame=frame+1
    h.t,g.t=frame*.06,frame*.06
    flush(out,g);flush(back,h)
    h.c:tick();g.c:tick()
    enqueue(h,out,a);enqueue(g,back,b)
  end
  -- Tick 1 emits G. Each of G, A and the first M can spend an
  -- additional frame in transit. The order of unrelated Lua table
  -- entries changes which message receives the positive jitter.
  local firstPose=1+(a+1)+(b+1)+(math.max(a,b)+1)
  return h,g,tick,firstPose
end
for _,tx in ipairs({1,4,9})do
  for _,rx in ipairs({1,5,11})do
    local k=keys[7]
    for _,lead in ipairs({-4,0,5})do
      for _,tail in ipairs({-24,0,25})do
        local h,g,tick=delayed(tx,rx)
        local a,b=h:add(k,10),g:add(k,10)
        for i=0,160 do
          if i==math.max(0,-lead) then h.hand=a end
          if i==math.max(0,lead) then g.hand=b end
          if i==32+math.max(0,-tail) then h.hand=nil;a.x=990 end
          if i==32+math.max(0,tail) then g.hand=nil;b.x=-990 end
          if h.hand then a.x=800 end
          if g.hand then b.x=-800 end
          tick()
        end
        assert(a.x==990 and b.x==990 and not g.c.cargo.yielding[k])
        assert(h.dead+g.dead+h.born+g.born==0)
      end
    end
    local h,g,tick=delayed(tx,rx)
    local a,b=h:add(k,10),g:add(k,10)
    for j=1,12 do
      local src=j%2==1 and g or h
      local x=src.c.items[k]
      src.hand=x;x.x=j*100
      for i=1,(j%3==1 and 1 or j%3==2 and 4 or 18)do tick() end
      src.hand=nil;x.x=j*100+40
      for i=1,3*(tx+rx)+25 do tick()end
      assert(a.x==j*100+40 and b.x==a.x and not g.c.cargo.yielding[k])
    end
    assert(h.dead+g.dead+h.born+g.born==0)
  end
end
print("PASS asymmetric delay with ordered jitter, 81 races and 108 alternating brief/normal hand-offs")

-- The separate real deck lanes prove actual simultaneous movement.
-- Here push identity further: make both initial positions, quantities,
-- asset, numeric runtime ID and secondary number coincide across *new*
-- local births. Exchange lanes, overlap the return paths, and alternate
-- those trials with co-located saved peer items. Only the hand key may
-- select a body. No pickup or anonymous drift may merge the pile.
for _,peak in ipairs({false,true})do
  local h,g,tick,firstPose=delayed(5,2,peak)
  local pairsOfKeys={}
  for i,k in ipairs(keys)do
    local fresh=i%2==1 and true or nil
    h:add(k,300,iron,fresh)
    g:add(k,300,iron,fresh)
    if fresh then
      pairsOfKeys[#pairsOfKeys+1]={"H"..k,"C"..k}
    end
  end
  for i=1,48 do tick()end
  for i=2,10,4 do pairsOfKeys[#pairsOfKeys+1]={keys[i],keys[i+2]} end
  local function bodies(s)
    local t={}
    for k,a in pairs(s.c.items)do
      local id=s.c:net(k)
      assert(not t[id] and s.c:loc(id)==k and not a.gone)
      t[id]=a
    end
    assert(s.born==6 and s.published==6 and s.dead==0 and count(t)==18)
    return t
  end
  local h0,c0=bodies(h),bodies(g)
  local old={}
  for k in pairs(h0)do assert(c0[k]);old[k]=300 end
  for i=1,100 do
    local u=pairsOfKeys[1+((i-1)//2)%#pairsOfKeys]
    local x,y=u[1],u[2]
    if i%2==0 then x,y=y,x end
    h.hand,g.hand=h0[x],c0[y]
    h.hand.x,g.hand.x=310,310
    for j=1,firstPose do
      tick()
      if peak and j==firstPose-1 then
        assert(not c0[x].last or not c0[x].last.held,"peer moved before the full G/A/M path")
      end
    end
    local hPose,cPose=h0[y].last,c0[x].last
    assert(hPose and cPose and hPose.held and cPose.held and h0[y].x==310 and c0[x].x==310
      and hPose.mark==g.c.cargo.turns[g.hand.pid].mark and cPose.mark==h.c.cargo.turns[h.hand.pid].mark,
      ("missed simultaneous grip in round %d after %d ticks (peak=%s)"):format(i,firstPose,tostring(peak)))
    local hx,cy=300+i%5,300-i%5
    h.hand.x,g.hand.x=hx,cy
    if i%2==0 then h.hand=nil else g.hand=nil end
    for j=1,4 do tick()end
    h.hand,g.hand=nil,nil
    for j=1,12 do tick()end
    old[x],old[y]=hx,cy
    local a,b=bodies(h),bodies(g)
    for k,v in pairs(old)do
      assert(a[k]==h0[k] and b[k]==c0[k] and a[k].x==v and b[k].x==v,"misdirected motion")
    end
    assert(h0[y].last.handRelease and c0[x].last.handRelease)
    assert(not next(h.c.cargo.yielding) and not next(g.c.cargo.yielding))
  end
  assert(h.c.cargo.serial==100 and g.c.cargo.serial==100)
end
print("PASS 100 parallel two-body swaps each under varying and maximum G/A/M delay on coincident items")

-- Only D from the host with both the original hand and confirmed
-- recycling evidence may survive the interval while the guest still
-- holds the exact input. The next ordinary D must retain its old guards.
for _,fresh in ipairs({false,true})do
  for _,mode in ipairs({"success","no-contact","no-output","disconnected","world","slot",
      "changed","owner","regrab","other","expired","stale","wrong-id","replayed","wrong-mark",
      "duplicate","blocked","vanished","replaced","held-at-poll","offline-before-D"}) do
    local h,g,tick=pair()
    local k=keys[11]
    local a,b,net
    if fresh then
      b=g:add(k,12,tire,true)
      net="C"..k
      tick(14)
      a=h.c.items[h.c:loc(net)]
    else
      a,b,net=h:add(k,12,tire),g:add(k,12,tire),k
    end
    assert(a and g.c:net(k)==net)
    local proof,contact,output="fixture/1",0,0
    h.c.api.itemConsumption=function(pid,item,id,mark)
      assert(h.c.tag=="H" and pid==a.pid and item==a and id==net and mark=="C1")
      contact=contact+1
      if mode~="no-contact" then return "ticket1" end
    end
    h.c.api.itemConsumed=function(pid,id,mark,ticket)
      assert(pid==a.pid and id==net and mark=="C1" and ticket=="ticket1")
      output=output+1
      return mode~="no-output"
    end
    g.c.api.cargoRemoval=function(item,pid,expected)
      assert(item==b and pid==k and expected==tire)
      if g.hand and g.hand~=b or b.n~=nil then return end
      return g.hand and "same" or "free",proof
    end
    g.c.api.itemHeld=function(item)return g.hand==item end
    g.hand=b;tick(7)
    local held=assert(g.c.cargo.turns[k])
    assert(held.ack and held.liveLoose and held.mark=="C1" and a.last.held)
    h.c:itemEnd(a.pid,0,tire)
    assert(contact==1)
    if mode=="offline-before-D" then h.c:setConnected(false);h.c:setConnected(true) end
    local original
    local function filter(l,to,from)
      if l:sub(1,2)=="Q\t" then return false end
      if l:sub(1,2)~="D\t" then return true end
      assert(from==h and to==g)
      original=l
      if mode=="wrong-id" then to.c:receive(l:gsub("^D\t[^\t]+\t","D\tC-100\t"));return false end
      if mode=="wrong-mark" then to.c:receive(l:gsub("\tC1\t","\tC2\t"));return false end
      if mode=="held-at-poll" then g.hand=nil end
      return true
    end
    tick(9,filter)
    assert(original and g.dead==0 and not b.gone and not g.c.tomb[net],mode)
    local active=mode~="no-contact" and mode~="no-output" and mode~="offline-before-D"
      and mode~="wrong-id" and mode~="wrong-mark"
    assert((g.c.cargo.removal~=nil)==active,mode)
    if mode=="disconnected" or mode=="replayed" then
      g.hand=nil
      g.c:setConnected(false);g.c:setConnected(true)
      if mode=="replayed" then g.c:receive(original) end
    elseif mode=="world" then g.w=("ff"):rep(16)
    elseif mode=="slot" then proof="fixture/2"
    elseif mode=="owner" then proof="another/1"
    elseif mode=="changed" then b.n=2
    elseif mode=="regrab" then
      g.c.cargo:unheld(g.c,k);g.c.cargo:grab(g.c,k,g.t)
    elseif mode=="other" then g.hand=g:add(keys[4],4,tire)
    elseif mode=="expired" then tick(150,filter)
    elseif mode=="stale" then held.sig=held.sig.."x"
    elseif mode=="duplicate" then
      local t=g.c.cargo.removal.at
      tick(5,filter);g.c:receive(original)
      assert(g.c.cargo.removal.at==t and g.dead==0)
    elseif mode=="blocked" then g.c.cargo.blocked[k]=true
    elseif mode=="vanished" then g.c:itemEnd(k,3,tire)
    elseif mode=="replaced" then g.c.items[k]={pid=k,label=tire,x=9,w=world} end
    if mode~="held-at-poll" then
      tick(4,filter)
      assert(g.dead==0 and not g.c.tomb[net],mode)
    end
    g.hand=nil;tick(4,filter)
    local succeeds=mode=="success" or mode=="duplicate" or mode=="held-at-poll"
    assert(g.dead==(succeeds and 1 or 0) and not g.c.cargo.removal,mode)
    if succeeds then
      assert(b.gone and g.c.tomb[net])
      g.c:receive(original);assert(g.dead==1)
    else assert(not b.gone and not g.c.tomb[net],mode) end
    assert(output<=1)
  end
end
print("PASS host recycling D after real guest release, 42 mapped/raw success and denial cases")

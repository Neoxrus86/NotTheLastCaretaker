-- Two real chest protocols, an in-memory wire and simulated native slots.
-- A close is represented by leaving the watch radius or unloading the actor.
local Chest,Boxes=require("chests"),require("boxes")
local function entry(n,kind)return {path="/Game/I."..(kind or "Glass"),n=n,flags=1,hex="fa05"}end
local function stock(n)return n==0 and {} or {[0]=entry(n)}end
local function copy(t)return assert(Boxes.parse(Boxes.format(t)))end
local function count(t)local n=0;for _,v in pairs(t)do n=n+v.n end;return n end
local function scene()
  local s={now=0}
  local function peer(host)
    local x={A={a={},inv={},stock=stock(150)},B={a={},inv={},stock=stock(50)},
      bag=stock(100),bagId=3,out={},log={},sent={},writes=0,undos=0}
    local api={now=function()return s.now end,distance=function()return x.far and 2200 or 40 end,
      cap=function()return 12 end,distinct=function(a,b)return a.inv~=b.inv and a.a~=b.a end,
      read=function(h)if not h.bad then return copy(h.stock) end end,
      write=function(h,t,expect)
        assert(not expect or expect==Boxes.format(h.stock))
        x.writes=x.writes+1
        if x.refuse then return false end
        h.stock=copy(t)
        if x.fault then error("lost native return") end
        return true
      end,
      log=function(m)x.log[#x.log+1]=m end,
      bag=function()return copy(x.bag),x.bagId end,
      undo=function(proof,old,new)
        assert(not host and count(old)-count(new)==count(x.bag)-count(proof))
        x.bag=copy(proof);x.undos=x.undos+1;return true
      end,
      send=function(...)
        local f={...};for i,v in ipairs(f)do f[i]=tostring(v)end
        local op=f[2];x.sent[op]=(x.sent[op] or 0)+1
        x.out[#x.out+1]=f
      end}
    x.c=Chest.new(api);x.c:reset(host)
    for _,k in ipairs({"A","B"})do x.c:add(k,x[k]) end
    function x:take(op,key)
      for i,row in ipairs(self.out)do
        if row[2]==op and (not key or key==row[3]) then return table.remove(self.out,i) end
      end
      error("missing "..op.." "..table.concat(self.log,","))
    end
    function x:flush(to)
      while #self.out>0 do to.c:receive(table.remove(self.out,1)) end
    end
    return x
  end
  local h,g=peer(true),peer(false)
  function s:step(delta)
    self.now=self.now+(delta or .23)
    g.c:tick(self.now);h.c:tick(self.now)
  end
  function s:pump(n)
    for _=1,n do self:step();g:flush(h);h:flush(g) end
  end
  function s:rejoin(delta)
    h.out,g.out={},{}
    h.c:reset(true);g.c:reset(false);s.now=s.now+(delta or .5)
  end
  function s:equal()
    for _,k in ipairs({"A","B"}) do
      assert(Boxes.format(h[k].stock)==Boxes.format(g[k].stock),k.." differs")
    end
    assert(count(h.A.stock)+count(h.B.stock)+count(g.bag)==300,"unbalanced")
    assert(g.c:quiet() and h.c:quiet(),"unsettled "..table.concat(g.log,","))
  end
  function s:edit(phase,close)
    assert(g.c.boxes.A.base and g.c.boxes.B.base and g.c:quiet())
    local left,right=g.A,g.B
    if phase==4 then left,right=right,left end
    local amount=phase==2 and -1 or 1
    left.stock=stock(count(left.stock)-amount)
    if phase<=2 then g.bag=stock(count(g.bag)+amount) else right.stock=stock(count(right.stock)+amount) end
    g.far=close;self:step()
    return g:take(phase<=2 and "E" or "T")
  end
  s:step(1.2)
  local q=g:take("Q","A")
  assert(h.c:receive(q));g:flush(h);h:flush(g)
  return s,h,g,q
end
local failures,checks={},0
local function check(name,fn)
  checks=checks+1
  local ok,why=pcall(fn)
  if not ok then failures[#failures+1]=name..": "..tostring(why) end
end
check("100 changes, one and two chests, drops, duplicates and reconnects",function()
  local s,h,g=scene()
  local requests,receipts={},{}
  local writes=0
  for i=1,100 do
    local phase=(i-1)%4+1
    local req=s:edit(phase,i%7==0)
    local mode=math.floor((i-1)/4)%5
    requests[#requests+1]=req
    local ack
    if mode~=0 and mode~=2 then
      assert(h.c:receive(req));ack=h:take(req[2]=="E" and "S" or "R",req[3])
      assert(ack[6]=="ok")
      receipts[#receipts+1]=ack
    end
    if mode==2 or mode==3 then
      s:rejoin()
      assert(not h.c:receive(req))
      if ack then assert(not g.c:receive(ack)) end
    elseif mode==4 then
      assert(not h.c:receive(req));assert(g.c:receive(ack));assert(not g.c:receive(ack))
    end
    s:pump(11)
    g.far=false;s:pump(7)
    writes=writes+(phase<=2 and 1 or 2)
    assert(h.writes==writes and g.undos==0,"changed twice at "..i)
    s:equal()
  end
  assert(writes==150 and count(h.A.stock)==150 and count(h.B.stock)==50 and count(g.bag)==100)
  for _,m in ipairs(requests) do assert(not h.c:receive(m)) end
  for _,m in ipairs(receipts) do assert(not g.c:receive(m)) end
  assert(h.writes==150 and g.undos==0);s:equal()
  print("ST7 chests 100/100, 50 E + 50 T, 150 verified host writes, zero excess or loss")
end)
check("100 edits while both players use the same slot",function()
  local s,h,g=scene()
  h.A.stock=stock(1);s:pump(3)
  for cycle=1,25 do
    for step=1,4 do
      local key=step==4 and "B" or "A"
      local sign=cycle%2==0 and 1 or -1
      local delta=step==1 and -1 or step==2 and 1 or step==3 and -1 or sign
      local hostDelta=step==4 and -sign or step==3 and 0 or delta
      local left,right=g[key],h[key]
      left.stock=stock(count(left.stock)+delta)
      g.bag=stock(count(g.bag)-delta)
      s.now=s.now+.23;g.c:tick(s.now)
      local req=g:take("E",key)
      if hostDelta~=0 then
        right.stock=stock(count(right.stock)+hostDelta)
        h.bag=stock(count(h.bag)-hostDelta)
      end
      assert(h.c:receive(req))
      local ack=h:take("S",key)
      assert(ack[6]==(step==1 and "deny" or "ok"))
      if cycle%3==0 then
        s:rejoin()
      elseif cycle%3==1 then
        assert(not h.c:receive(req))
      end
      -- A duplicate receipt, or a query after a drop or reconnect.
      s:pump(11)
      assert(not g.c:receive(ack))
      assert(Boxes.format(left.stock)==Boxes.format(right.stock))
      assert(count(h.A.stock)+count(h.B.stock)+count(h.bag)+count(g.bag)==251)
      assert(h.c:quiet() and g.c:quiet())
    end
  end
  assert(h.writes==75 and g.undos==25 and count(h.A.stock)==1 and count(h.B.stock)==50)
  print("ST7 shared slot 100/100, 75 accepted, 25 clean denials, both bags and chests balanced")
end)
for _,kind in ipairs({1,3})do
  local label=kind==1 and "E" or "T"
  check("old Q must not restore "..label.." after reset",function()
    local s,h,g,q=scene()
    local delayed=s:edit(kind)
    s:rejoin()
    assert(not h.c:receive(q))
    assert(not h.c:receive(delayed) and h.writes==0)
    s:pump(12);s:equal()
    assert(not h.c:receive(q),"old Q overrode the new session")
    assert(not h.c:receive(delayed))
  end)
  for _,paid in ipairs({false,true})do
    check("expired "..label.." settles once, paid="..tostring(paid),function()
      local s,h,g=scene()
      local delayed=s:edit(kind)
      if paid then assert(h.c:receive(delayed)) end
      s:rejoin(30)
      s:pump(22)
      local writes=(kind==1 and 1 or 2)
      assert(h.writes==(paid and writes or 0),"expired edit committed")
      s:equal()
      assert(not h.c:receive(delayed))
      local replay={table.unpack(delayed)};replay[8]=g.c.session
      assert(not h.c:receive(replay) and h.writes==(paid and writes or 0))
    end)
  end
end
for _,phase in ipairs({1,3})do
  check("unobserved old operation after viewer expiry "..phase,function()
    local s,h,g=scene()
    local req=s:edit(phase)
    s.now=s.now+17
    assert(h.c:receive(req))
    local ack=h:take(phase==1 and "S" or "R")
    assert(ack[6]=="deny" and h.writes==0 and g.c:receive(ack))
    s:pump(7);s:equal()
    assert(not h.c:receive(req) and h.writes==0)
  end)
  check("expired viewer cannot revive operations through an ordinary Q "..phase,function()
    local s,h,g,q=scene()
    local req=s:edit(phase)
    s.now=s.now+17
    assert(h.c:receive(q))
    if phase==3 then assert(h.c:receive({"c","Q","B",q[4],"0"})) end
    h.out={}
    assert(h.c:receive(req))
    local ack=h:take(phase==1 and "S" or "R")
    assert(ack[6]=="deny" and h.writes==0 and g.c:receive(ack))
    s:pump(10);s:equal()
    local fresh=s:edit(phase)
    assert(h.c:receive(fresh));s:pump(10);s:equal()
    assert(h.writes==(phase==1 and 1 or 2))
  end)
  check("receipt query overtakes a delayed mutation "..phase,function()
    local s,h,g=scene()
    local req=s:edit(phase)
    for _,dt in ipairs({5,5,6}) do
      s:step(dt)
      for _,f in ipairs(g.out)do if f[2]=="Q" then h.c:receive(f) end end
      h.out,g.out={},{}
    end
    -- Both watches have been refreshed. The closing Q must already
    -- prevent an old E or T, even before the E? or T? gets through.
    assert(h.c.boxes.A.watch>s.now)
    assert(h.c:receive(req))
    local ack=h:take(phase==1 and "S" or "R")
    assert(ack[6]=="deny" and h.writes==0 and g.c:receive(ack))
    s:pump(10);s:equal()
  end)
  check("changed component before unresolved retry "..phase,function()
    local s,h,g=scene()
    local req=s:edit(phase)
    g.A.inv={}
    s:pump(16)
    assert(h.writes==0 and g.writes==0 and g.undos==0 and g.c.boxes.A.blocked)
    assert(not h.c:receive(req) and h.writes==0)
  end)
end
for _,key in ipairs({"A","B"})do
  check("lost T, unrelated change before retry "..key,function()
    local s,h,g=scene()
    local req=s:edit(3)
    g[key].stock[4]=entry(1,"Other")
    s:step(1.5);g:flush(h);h:flush(g)
    assert(h.writes==0 and g.writes==0 and g.c.boxes.A.blocked and g.c.boxes.B.blocked)
    assert(not h.c:receive(req) and h.writes==0)
  end)
  check("lost T, unreadable half at retry "..key,function()
    local s,h,g=scene()
    s:edit(3)
    g[key].bad=true
    s:step(1.5);g:flush(h);h:flush(g)
    assert(h.writes==0 and g.writes==0 and not g.c:quiet())
    g[key].bad=nil
    s:pump(12);s:equal()
    assert(h.writes==2 and g.writes==0)
  end)
end
check("lost viewer with no transport reset",function()
  local s,h,g=scene()
  local req=s:edit(1)
  h.c.boxes.A.viewer=nil
  assert(not h.c:receive(req));s:pump(35)
  assert(h.writes==1 and (g.sent.E or 0)<=3);s:equal()
end)
check("different host process, same live guest, no stale debit",function()
  local s,h,g=scene()
  -- Anonymous equivalent of the ST6 request for 246 -> 242.
  local function contents(n)return {[0]=entry(200,"Other"),[1]=entry(n,"Iron"),[2]=entry(n,"Plastic")}end
  h.A.stock=contents(23);s:pump(4)
  assert(count(g.A.stock)==246)
  g.A.stock=contents(21);s:step()
  local req=g:take("E")
  h.c.instance="7-34-2";h.c.boxes.A.viewer=nil
  assert(not h.c:receive(req))
  for _=1,40 do s:step(2.1);g:flush(h);h:flush(g)end
  assert(g.c.boxes.A.blocked and not g.c:quiet(),"changed host not detected")
  assert(g.sent.E<=2 and count(h.A.stock)==246 and count(g.A.stock)==242)
  assert(h.writes==0 and g.undos==0)
  print("ST7 changed host, E sends "..g.sent.E..", zero stale writes")
end)
check("unanswered edits back off to queries until the same host returns",function()
  local s,h,g=scene()
  local req=s:edit(1)
  assert(h.c:receive(req));h.out={}
  local queries=0
  for _=1,40 do
    s:step(2.1)
    for _,f in ipairs(g.out)do
      if f[2]=="Q" and f[3]=="A" then
        assert(f[5]==req[4])
        queries=queries+1
      end
    end
    g.out={}
  end
  assert(g.sent.E==2 and not g.sent["E?"] and queries>0 and queries<=13 and not g.c:quiet())
  s:pump(40);assert(h.writes==1);s:equal()
end)
check("another world cannot refresh a clean or newly encountered chest",function()
  local s,h,g=scene()
  g.C={a={},inv={},stock=stock(10)}
  g.c:add("C",g.C);s:step(1.1)
  for _,key in ipairs({"B","C"})do
    local f={"c","S",key,"2","0","sync","-","104-92-2",g.c.session}
    assert(not g.c:receive(f) and g.c.boxes[key].blocked)
  end
  assert(g.writes==0 and count(g.B.stock)==50 and count(g.C.stock)==10)
end)
check("older guest cannot resume through a delayed query",function()
  local s,h,g,q=scene()
  local req=s:edit(1)
  assert(h.c:receive({"c","Q","A","340-123-99.1","0"}))
  assert(not h.c:receive(q) and not h.c:receive(req))
  assert(h.writes==0)
end)
check("single ambiguous native return, lost fault, reconnect",function()
  local s,h,g=scene()
  local req=s:edit(1);h.fault=true
  h.c:receive(req)
  local fault=h:take("S")
  assert(fault[6]=="fault" and h.c.boxes.A.blocked)
  s:rejoin()
  assert(not g.c:receive(fault));s:pump(12)
  assert(g.c.boxes.A.blocked and not g.c:quiet() and h.writes==1 and g.writes==0 and g.undos==0)
end)
check("an unchanged old revision cannot be a successful edit",function()
  local s,h,g=scene()
  local req=s:edit(1)
  local stale={"c","S","A",req[5],req[4],"ok",Boxes.format(h.A.stock),h.c.instance,g.c.session}
  assert(not g.c:receive(stale) and g.c.boxes.A.pending and g.writes==0)
  assert(h.c:receive(req));h:flush(g);s:equal()
end)
check("refusal with lost receipt and stable backpack",function()
  local s,h,g=scene();h.refuse=true
  local req=s:edit(1,true)
  assert(h.c:receive(req));local deny=h:take("S")
  assert(deny[6]=="deny")
  s:pump(16);assert(not g.c:receive(deny))
  assert(g.undos==1 and h.writes==1 and count(h.A.stock)==150);s:equal()
end)
check("replacement bag cannot pay a denial",function()
  local s,h,g=scene();h.refuse=true
  local req=s:edit(1)
  assert(h.c:receive(req));g.bagId=4
  assert(not g.c:receive(h:take("S")))
  assert(g.c.boxes.A.blocked and g.undos==0 and g.writes==0)
end)
check("direct host handle replacement invalidates old revisions",function()
  local s,h=scene()
  local delayed=s:edit(1)
  h.A={a={},inv={},stock=stock(160)};h.c:add("A",h.A)
  h.c:receive(delayed)
  assert(h.writes==0 and count(h.A.stock)==160)
end)
for _,replace in ipairs({false,true})do
  check("guest close before poll, replaced="..tostring(replace),function()
    local s,h,g=scene()
    g.A.stock=stock(149);g.bag=stock(101)
    g.c:remove("A")
    assert(not g.c:quiet() and #g.out==0)
    if replace then g.A={a={},inv={},stock=stock(149)} end
    g.c:add("A",g.A);s:pump(12)
    if replace then
      assert(g.c.boxes.A.blocked and h.writes==0 and g.writes==0 and g.undos==0)
    else assert(h.writes==1);s:equal() end
  end)
end
check("unsubmitted close after first Q before first S",function()
  local s,h,g=scene()
  local b=g.c.boxes.A
  b.base,b.authority,b.rev=nil,nil,0
  g.A.stock=stock(149);g.bag=stock(101)
  g.c:remove("A")
  assert(not g.c:quiet())
  g.c:add("A",g.A);s:pump(12)
  assert(h.writes==1);s:equal()
end)
check("range exit, unreadable final observation",function()
  local s,h,g=scene()
  g.A.stock=stock(149);g.bag=stock(101);g.far=true;g.A.bad=true
  s:pump(4);assert(not g.c:quiet() and h.writes==0)
  g.A.bad=nil;s:pump(12)
  assert(h.writes==1);s:equal()
end)
print(("ST7 chest checks %d/%d"):format(checks-#failures,checks))
assert(#failures==0,table.concat(failures,"\n"))

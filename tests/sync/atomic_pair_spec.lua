-- Uses both actual C instances, real QueueItem / CancelCurrentItem hook
-- definitions from world_sync, and mocked native changes between callbacks.
local dir=...
local function text(n)
  local f=assert(io.open(dir.."/"..n,"rb"))
  local v=f:read("a"):gsub("\r","")
  f:close()
  return v
end
local source=text("world_sync.lua")
local start=assert(source:find('for _, fn in ipairs({ "QueueItem", "SetPaused", "CancelCurrentItem"',1,true))
local stop=assert(source:find('RegisterLoadMapPreHook',start,true))
local hook=source:sub(start,stop-1)
local B,C,F=require("boxes"),require("chests"),require("fabricator_inputs")
local function obj(id,kind)
  return {IsValid=function()return true end,GetAddress=function()return id end,
    GetClass=function()return {GetFName=function()return {ToString=function()return kind end}end}end,
    IsActorBeingDestroyed=function()return false end,
    K2_GetActorLocation=function()return {X=0,Y=0,Z=0}end}
end
local function stock(n)
  return n>0 and {[1]={path="/Game/Data/Assets/Materials/DA_Material_Silicon.DA_Material_Silicon",n=n,hex="",flags=1}} or {}
end
local function count(inv)
  local n=0;for _,v in pairs(inv.stock)do n=n+v.n end;return n
end
local function change(inv,n)
  inv.stock=stock(count(inv)+n)
end
local function weak(o)return {Get=function()return o end}end
local function scene(cold)
  local t={now=0}
  local world,pawn,printer,component=obj(1),obj(2),obj(3,"BP_Module_Fabricator_C"),obj(4,"VoyageFabricatorComponent")
  local function here()return world end
  pawn.GetWorld,component.GetWorld=here,here
  component.GetOwner=function()return printer end
  printer.VoyageFabricator=component
  component.CurrentInventories={}
  local function peer(host)
    local x={out={},writes=0,bagReads=0,bagWrites=0}
    local api={now=function()return t.now end,read=function(h)if not h.bad then return h.stock end end,
      distance=function()return 1991 end,cap=function()return 32 end,
      write=function(h,v)x.writes=x.writes+1;h.stock=v;return true end,
      log=function(s)x.last=s end,bag=function()x.bagReads=x.bagReads+1;return {}end,
      undo=function()x.bagWrites=x.bagWrites+1;return false end,
      send=function(...)
        local f={...};for i,v in ipairs(f)do f[i]=tostring(v)end
        x.out[#x.out+1]=f
      end}
    local b=C.new(api);x.book=b
    b:reset(host)
    for i,k in ipairs({"A","B","C"})do
      local a,inv=obj(100+i),obj(200+i)
      inv.GetWorld=here;inv.GetOwner=function()return a end
      x[k]={a=a,inv=inv,stock=stock(i==1 and 6 or 3)}
      b:add(k,x[k])
      if not host then table.insert(component.CurrentInventories,weak(inv))end
    end
    return x
  end
  local h,g=peer(true),peer(false)
  local input=F.new(g.book,function(id)return ({[101]="A",[102]="B",[103]="C"})[id]end)
  local callbacks={}
  local env=setmetatable({
    RegisterHook=function(path,pre,post)
      callbacks[path:match(":(%w+)$")]={pre=pre,post=post}
      return 1,2
    end,
    core={connected=true},Net={connected=true,role="C"},W={inputs6=input},fabLog2=30,
    try=function(f,...)local ok,z=pcall(f,...);assert(ok,z);return z end,
    pawn=pawn,world=world,os={clock=function()return t.now end}
  },{__index=_G})
  assert(load(hook,"@production-hooks","t",env))()
  t.h,t.g,t.c,t.env=h,g,component,env
  function t:hook(fn,key)
    local callback=callbacks[fn][key]
    if not callback then return end
    local n,m,b,r=#g.out,g.writes,g.bagWrites,g.bagReads
    assert(select("#",callback({get=function()return component end}))==0,"native callback override")
    assert(#g.out==n and g.writes==m and g.bagWrites==b and g.bagReads==r,"mutation inside callback")
  end
  function t:act(fn,mutation)
    self:hook(fn,"pre")
    if mutation then mutation()end
    t.now=t.now+.007
    self:hook(fn,"post")
  end
  function t:print(mutation) self:act("QueueItem",mutation) end
  function t:cancel(mutation) self:act("CancelCurrentItem",mutation) end
  function t:guard(k)
    local b=g.book.boxes[k]
    return b.blocked or b.primeCheck or b.craftUntil and b.craftUntil>=self.now or false
  end
  function t:flush(a,b)
    while #a.out>0 do b.book:receive(table.remove(a.out,1)) end
  end
  function t:tick()
    self.now=self.now+.26
    input:tick(self.now,world,pawn,{printer})
    g.book:tick(self.now);h.book:tick(self.now)
  end
  function t:pump(n)
    for i=1,n do self:tick();self:flush(g,h);self:flush(h,g)end
  end
  function t:verify(A,B1,C1)
    for key,n in pairs({A=A,B=B1,C=C1})do
      assert(count(g[key])==n and count(h[key])==n,key.." counts "..count(g[key])..","..count(h[key]).." expected "..n)
    end
    assert(g.book:quiet() and g.bagWrites==0)
  end
  if not cold then t:pump(8);t:verify(6,3,3)end
  return t,g,h
end
local failed,n=0,0
local function case(name,f)
  local ok,msg=pcall(f)
  n=n+1
  if not ok then failed=failed+1 end
  print((ok and "PASS " or "FAIL ")..name..(ok and "" or " "..tostring(msg)))
end
-- Two chests, one transfer receipt and no private inventory mutation.
local function request(from,to)
  local t,g,h=scene()
  from,to=from or "B",to or "C"
  change(g[from],-2);change(g[to],2)
  t:tick()
  local req
  for _,f in ipairs(g.out)do
    if f[2]=="T" then assert(not req and f[3]==from and f[4]==to);req=f end
    assert(f[2]~="E" and #f<=9)
  end
  g.out={};h.out={}
  assert(req and not g.book:quiet())
  return t,g,h,req
end
local function answer(t,g,h,req,status)
  assert(h.book:receive(req))
  local ack=assert(table.remove(h.out,1))
  assert(ack[2]=="R" and ack[6]==status and #ack==9,table.concat(ack,"/"))
  return ack
end
local function blocked(g)
  assert(g.book.boxes.B.blocked and g.book.boxes.C.blocked and not g.book:quiet())
  assert(g.bagWrites==0)
end
local function reconnect(g,h)
  g.book:reset(false);h.book:reset(true);g.out={};h.out={}
end
for _,a in ipairs({"A","B","C"})do for _,b in ipairs({"A","B","C"})do
  if a~=b then case("exact "..a.." to "..b,function()
    local t,g,h,r=request(a,b)
    local ack=answer(t,g,h,r,"ok")
    assert(g.book:receive(ack))
    assert(not g.book:receive(ack))
    t:pump(9)
    local n={A=6,B=3,C=3};n[a]=n[a]-2;n[b]=n[b]+2
    t:verify(n.A,n.B,n.C)
    assert(h.writes==2 and g.writes==0)
  end)end
end end
for _,mode in ipairs({"lost request","lost ACK","rejoin before host","rejoin after host","duplicate","changed ACK"})do
  case(mode,function()
    local t,g,h,req=request()
    local ack
    if mode~="lost request" and mode~="rejoin before host" then
      ack=answer(t,g,h,req,"ok")
    end
    if mode:find("rejoin") then
      reconnect(g,h)
      if ack then assert(not g.book:receive(ack)) end
      assert(not h.book:receive(req))
    elseif mode=="duplicate" then
      local altered={table.unpack(req)}
      altered[6]=req[6]:gsub(",2$",",1")
      assert(not h.book:receive(altered) and #h.out==0)
      assert(not h.book:receive(req) and #h.out==1)
    elseif mode=="changed ACK" then
      local bad={table.unpack(ack)};bad[7]="8,8";assert(not g.book:receive(bad))
    end
    t:pump(20);t:verify(6,1,5)
    assert(h.writes==2 and g.writes==0)
  end)
end
for _,side in ipairs({"B","C"})do
  case("host conflict on "..side..", lost denial, reconnect",function()
    local t,g,h,req=request()
    h[side].stock=stock(side=="B" and 0 or 8)
    answer(t,g,h,req,"deny")
    reconnect(g,h)
    t:pump(18);t:verify(6,side=="B" and 0 or 3,side=="C" and 8 or 3)
    assert(h.writes==0 and g.bagWrites==0)
  end)
  case("guest edited "..side.." while denial in flight",function()
    local t,g,h,req=request()
    h.B.stock=stock(0)
    local ack=answer(t,g,h,req,"deny")
    g[side].stock=stock(8)
    assert(not g.book:receive(ack));blocked(g)
    assert(count(g[side])==8 and g.writes==0 and count(h.C)==3)
  end)
  case("declined native write to "..side,function()
    local t,g,h,req=request()
    local api=h.book.api
    local write=api.write
    api.write=function(o,n)if o==h[side] then return false end;return write(o,n)end
    local ack=answer(t,g,h,req,"deny")
    assert(g.book:receive(ack))
    t:pump(12);t:verify(6,3,3)
    assert(h.writes==(side=="B" and 0 or 2))
  end)
  case("failed guest reversal "..side.." preserves other slots",function()
    local t,g,h,req=request();h.B.stock=stock(0)
    local ack=answer(t,g,h,req,"deny")
    local api=g.book.api;local write=api.write
    api.write=function(o,n)if o==g[side] then return false end;return write(o,n)end
    assert(not g.book:receive(ack));blocked(g)
    assert(count(g.B)==1 and count(g.C)==5 and count(h.B)==0 and count(h.C)==3)
  end)
  for _,failure in ipairs({"once","permanent"})do
    case("guest reversal readback "..failure.." after "..side,function()
      local t,g,h,req=request();h.B.stock=stock(0)
      local ack=answer(t,g,h,req,"deny")
      local api=g.book.api
      local write,read=api.write,api.read
      local active=false
      api.write=function(o,x,expected)
        if g.book.boxes.B.pair then assert(B.format(o.stock)==expected) end
        local ok=write(o,x)
        if o==g[side] and expected then active=true end
        return ok
      end
      api.read=function(o)
        if active and o==g[side] then
          if failure=="once" then active=false end
          return nil
        end
        return read(o)
      end
      if failure=="once" then
        assert(g.book:receive(ack));t:pump(8);t:verify(6,0,3)
      else
        assert(not g.book:receive(ack));blocked(g)
        assert(not g.book:receive(ack) and g.writes==(side=="C" and 1 or 2))
        assert(count(g.B)+count(g.C)<=6 and count(h.C)==3)
      end
    end)
  end
  for _,failure in ipairs({"once","permanent","exception"})do
    case("host readback "..failure.." after "..side,function()
      local t,g,h,req=request()
      local api=h.book.api
      local write,read=api.write,api.read
      local active=false
      api.write=function(o,x)
        local z=write(o,x)
        if o==h[side] then active=true end
        return z
      end
      api.read=function(o)
        if active and o==h[side] then
          if failure=="once" then active=false end
          if failure=="exception" then error("simulated invalid inventory") end
          return nil
        end
        return read(o)
      end
      local ack=answer(t,g,h,req,failure=="once" and "ok" or "fault")
      if failure=="once" then
        assert(g.book:receive(ack));t:pump(10);t:verify(6,1,5)
        assert(h.writes==2)
      else
        assert(not g.book:receive(ack));blocked(g);blocked(h)
        assert(not h.book:receive(req))
        assert(h.writes==(side=="B" and 1 or 2))
        assert(count(h.B)+count(h.C)<=6)
      end
    end)
  end
end
case("lost fault response while host inventories are suspended",function()
  local t,g,h,req=request()
  h.book.api.distinct=function()return false end
  answer(t,g,h,req,"fault")
  reconnect(g,h);t:pump(5)
  blocked(h);blocked(g);assert(h.writes==0 and g.writes==0)
end)
case("different host world cannot inherit a pending transfer",function()
  local t,g,h,req=request()
  answer(t,g,h,req,"ok")
  reconnect(g,h);h.book.instance="111-222-333"
  t:pump(5);blocked(g)
  assert(h.writes==2 and g.writes==0)
end)
case("guest streaming while pending retains the transfer",function()
  local t,g,h,req=request()
  local ack=answer(t,g,h,req,"ok")
  g.book:remove("B");assert(not g.book:quiet() and not g.book:receive(ack))
  g.book:add("B",g.B);t:pump(12)
  t:verify(6,1,5);assert(h.writes==2 and g.writes==0)
end)
case("host streaming after lost receipt does not duplicate payment",function()
  local t,g,h,req=request()
  answer(t,g,h,req,"ok")
  h.book:remove("B");h.book:add("B",h.B)
  t:pump(13);t:verify(6,1,5)
  assert(h.writes==2 and g.writes==0)
end)
case("concurrent printer debit and transfer denied as a pair",function()
  local t,g,h=scene()
  t:print(function()change(g.A,-2)end)
  change(g.B,-2);change(g.C,2);change(h.B,-3)
  t:pump(12);t:verify(4,0,3)
  assert(h.writes==1 and g.bagWrites==0)
end)
case("full stack to empty slot with flags and metadata",function()
  local t,g,h=scene()
  for _,x in ipairs({g,h})do
    x.B.stock[1].hex="01ff";x.C.stock={}
  end
  -- Publish an authoritative metadata change from the host only.
  g.B.stock=stock(3);g.C.stock=stock(3);t:pump(6)
  t:verify(6,3,0)
  g.C.stock[0]=g.B.stock[1];g.B.stock={}
  t:pump(6);t:verify(6,0,3)
  assert(h.C.stock[0].hex=="01ff" and h.C.stock[0].flags==1 and h.writes==2)
end)
case("third-party destination edit before second write",function()
  local t,g,h,req=request()
  local api=h.book.api;local write=api.write
  api.write=function(o,x)
    assert(o~=h.C,"overwrote destination")
    local result=write(o,x)
    if h.writes==1 then h.C.stock=stock(8) end
    return result
  end
  local ack=answer(t,g,h,req,"deny")
  assert(g.book:receive(ack));t:pump(10);t:verify(6,3,8)
end)
case("third-party source edit before compensation",function()
  local t,g,h,req=request()
  local api=h.book.api;local write=api.write
  api.write=function(o,x)
    if o==h.C then h.B.stock=stock(9);return false end
    return write(o,x)
  end
  local ack=answer(t,g,h,req,"fault")
  assert(not g.book:receive(ack));blocked(g);blocked(h)
  assert(count(h.B)==9 and count(h.C)==3 and h.writes==1)
end)
case("failed restore must not issue a second credit",function()
  local t,g,h,req=request()
  local api=h.book.api;local write=api.write
  api.write=function(o,x)if h.writes>0 then return false end;return write(o,x)end
  local ack=answer(t,g,h,req,"fault")
  assert(not g.book:receive(ack));blocked(g);blocked(h)
  assert(count(h.B)==1 and count(h.C)==3 and h.writes==1)
end)
case("changed metadata, amounts and ambiguous third chest never select a pair",function()
  for _,mode in ipairs({"flags","hex","amount","third"}) do
    local t,g,h=scene()
    change(g.B,-2);change(g.C,mode=="amount" and 1 or 2)
    if mode=="flags" then g.C.stock[1].flags=2
    elseif mode=="hex" then g.C.stock[1].hex="ef"
    elseif mode=="third" then change(g.A,2)end
    t:tick()
    for _,f in ipairs(g.out)do assert(f[2]~="T",mode)end
  end
end)
case("ambiguous deposits all six iteration orders",function()
  for _,order in ipairs({"ABC","ACB","BAC","BCA","CAB","CBA"})do
    local t,g,h=scene()
    setmetatable(g.book.boxes,{__pairs=function(tab)
      local i=0
      return function()
        i=i+1
        if i<=3 then local k=order:sub(i,i);return k,tab[k] end
      end
    end})
    change(g.A,2);change(g.B,-2);change(g.C,2)
    t:tick()
    for _,f in ipairs(g.out)do assert(f[2]~="T",order)end
  end
end)
case("stale requests cannot be replayed after another change",function()
  local t,g,h,req=request()
  local ack=answer(t,g,h,req,"ok")
  assert(g.book:receive(ack));t:pump(5)
  change(g.C,-1);t:pump(8);t:verify(6,1,4)
  assert(not h.book:receive(req));t:pump(3);t:verify(6,1,4)
end)
-- Keep the pair intact while two fresh Q replies are in flight. A change
-- in the 160 ms before a disconnect may not even have reached the first poll.
local function repeatPair(mode,first,conflict)
  local t,g,h=scene()
  if mode=="after-ok" or mode=="after-deny" then
    change(g.B,-1);change(g.C,1)
    t:tick()
    if mode=="after-deny" then change(h.B,-1) end
    t:flush(g,h);t:flush(h,g)
    assert(g.book.boxes.B.resume and g.book.boxes.C.resume)
    assert(count(g.C)==(mode=="after-ok" and 4 or 3))
  end
  local issued={}
  local send=g.book.api.send
  g.book.api.send=function(...)
    local v={...}
    if v[2]=="T" or v[2]=="E" then issued[#issued+1]=v[2]..v[3] end
    return send(...)
  end
  local expected=count(h.C)
  change(g.B,-2);change(g.C,2)
  if conflict then change(h.B,-count(h.B)) end
  if mode=="disconnect" or mode=="late-poll" then reconnect(g,h) end
  if mode=="late-poll" then g.book.boxes[first=="B" and "C" or "B"].at=t.now+9 end
  t:tick();t:flush(g,h)
  -- Neither reply may consume the matching half as a standalone edit.
  local function deliver(k)
    for i,v in ipairs(h.out)do
      if v[2]=="S" and v[3]==k then g.book:receive(table.remove(h.out,i));return true end
    end
  end
  assert(deliver(first))
  t:flush(h,g)
  t:pump(15)
  local detail=("wire=%s B=%d C=%d quiet=%s"):format(table.concat(issued,","),
    count(h.B),count(h.C),tostring(g.book:quiet()))
  assert(#issued==1 and issued[1]=="TB",detail)
  assert(g.book:quiet() and g.bagWrites==0,detail)
  t:verify(6,conflict and 0 or (mode=="after-ok" and 0 or 1),expected+(conflict and 0 or 2))
end
for _,first in ipairs({"B","C"})do
  for _,mode in ipairs({"after-ok","after-deny","disconnect","late-poll"})do
    case("pair survives "..mode.." with source conflict, first S="..first,function()
      repeatPair(mode,first,true)
    end)
    if mode~="after-deny" then
      case("pair survives "..mode.." accepted, first S="..first,function()
        repeatPair(mode,first,false)
      end)
    end
  end
end

-- A second native transfer can finish before the first pair receipt arrives.
-- Test both sides of the actual protocol, with no single-inventory fallback.
local function again(g,n)
  change(g.B,-n);change(g.C,n)
end
local function onlyTransfer(g,first,n)
  local r
  for _,f in ipairs(g.out)do
    assert(f[2]~="E")
    if f[2]=="T" then assert(not r);r=f end
  end
  assert(r and tonumber(r[5])==tonumber(first[5])+1 and r[6]=="2,2,1,1,"..math.abs(n))
  assert(r[3]==(n>0 and "B" or "C") and r[4]==(n>0 and "C" or "B"))
  assert(g.writes==0 and g.bagWrites==0 and not g.book:quiet())
  return r
end
for _,n2 in ipairs({1,-1,-2,-3})do
  for _,status in ipairs({"ok","deny"})do
    for _,poll in ipairs({false,true})do
      case("preack "..status.." delta="..n2.." polled="..tostring(poll),function()
        local t,g,h,r=request()
        if status=="deny" then h.B.stock=stock(0) end
        local ack=answer(t,g,h,r,status)
        again(g,n2)
        if poll then t:tick() end
        assert(g.book:receive(ack))
        assert(not g.book:receive(ack))
        if status=="ok" then
          onlyTransfer(g,r,n2)
          t:pump(12);t:verify(6,1-n2,5+n2)
          assert(h.writes==4 and g.writes==0)
        else
          assert(count(g.B)==3 and count(g.C)==3 and g.writes==(n2==-2 and 0 or 2))
          for _,f in ipairs(g.out)do assert(f[2]=="Q") end
          t:pump(12);t:verify(6,0,3);assert(h.writes==0)
        end
      end)
    end
  end
end
for _,mode in ipairs({"lost first T","lost first R","first reconnect","lost deny","lost second T",
                        "lost second R","second reconnect","second deny","denied return"})do
  case("preack "..mode,function()
    local t,g,h,r=request()
    if mode=="lost deny" then h.B.stock=stock(0) end
    local ack
    if mode~="lost first T" then ack=answer(t,g,h,r,mode=="lost deny" and "deny" or "ok") end
    local d=mode=="denied return" and -2 or 1
    again(g,d)
    if mode=="first reconnect" then
      reconnect(g,h);assert(not g.book:receive(ack))
    elseif mode:find("second") or mode=="denied return" then
      assert(g.book:receive(ack))
      local r2=onlyTransfer(g,r,d)
      g.out={}
      if mode=="second deny" or mode=="denied return" then h.C.stock=stock(8) end
      if mode~="lost second T" then
        local deny=mode=="second deny" or mode=="denied return"
        local ack2=answer(t,g,h,r2,deny and "deny" or "ok")
        if mode=="second reconnect" then reconnect(g,h);assert(not g.book:receive(ack2)) end
        if deny then assert(g.book:receive(ack2));assert(count(g.B)==1 and count(g.C)==5) end
      end
    end
    t:pump(23)
    if mode=="lost deny" then t:verify(6,0,3);assert(h.writes==0)
    elseif mode=="second deny" or mode=="denied return" then t:verify(6,1,8);assert(h.writes==2)
    else t:verify(6,0,6);assert(h.writes==4 and g.writes==0) end
  end)
end
for _,status in ipairs({"ok","deny"})do
  for _,mode in ipairs({"foreign count","other slot","flags","payload","third chest","single observed",
    "changed again","printer","reload","replacement","inventory","actor","aliased","unreadable",
    "lost observation","parked edit","capacity"})do
    case("preack refuse "..mode.." "..status,function()
      local t,g,h,r=request()
      if status=="deny" then h.B.stock=stock(0) end
      local ack=answer(t,g,h,r,status)
      if mode=="lost observation" then g.B.bad=true;t:tick();g.B.bad=false end
      if mode=="parked edit" then change(g.A,-1);t:tick();g.out={};g.book:remove("A") end
      if mode=="printer" then t:print(function()again(g,1)end)
      elseif mode=="single observed" then change(g.B,-1);t:tick();change(g.C,1)
      else again(g,1) end
      if mode=="foreign count" then change(g.C,1)
      elseif mode=="other slot" then g.C.stock[1].n=5;g.C.stock[0]=stock(1)[1]
      elseif mode=="flags" then g.C.stock[1].flags=2
      elseif mode=="payload" then g.C.stock[1].hex="01ff"
      elseif mode=="third chest" then change(g.A,1)
      elseif mode=="changed again" then t:tick();again(g,-1)
      elseif mode=="reload" then g.book:remove("B");g.book:add("B",g.B)
      elseif mode=="replacement" then
        g.B={inv=g.B.inv,a=g.B.a,stock=g.B.stock};g.book:add("B",g.B)
      elseif mode=="inventory" then g.B.inv=obj(501)
      elseif mode=="actor" then g.C.a=obj(602)
      elseif mode=="aliased" then g.book.api.distinct=function()return false end
      elseif mode=="capacity" then g.book.api.cap=function()return 1 end
      elseif mode=="unreadable" then g.C.bad=true end
      local l,r2=B.format(g.B.stock),B.format(g.C.stock)
      assert(not g.book:receive(ack));blocked(g)
      assert(B.format(g.B.stock)==l and B.format(g.C.stock)==r2 and g.writes==0)
      for _,f in ipairs(g.out)do assert(f[2]~="E" and f[2]~="T")end
    end)
  end
end
case("preack foreign change during reversal",function()
  local t,g,h,r=request()
  h.B.stock=stock(0)
  local ack=answer(t,g,h,r,"deny")
  again(g,1)
  local api=g.book.api;local write=api.write
  api.write=function(o,x)
    assert(o~=g.B,"overwrote foreign contents")
    local result=write(o,x)
    if g.writes==1 then g.B.stock=stock(8) end
    return result
  end
  assert(not g.book:receive(ack));blocked(g)
  assert(count(g.B)==8 and count(g.C)==6 and g.writes==2)
end)
case("preack replacement during reversal never credits a new inventory",function()
  local t,g,h,r=request()
  h.B.stock=stock(0)
  local ack=answer(t,g,h,r,"deny")
  again(g,1)
  local api=g.book.api;local write=api.write
  api.write=function(o,x)
    assert(o~=g.B,"credited replacement")
    local result=write(o,x)
    g.B.inv=obj(503)
    return result
  end
  assert(not g.book:receive(ack));blocked(g)
  assert(count(g.B)==0 and g.writes==1)
end)
case("preack full stack to zero then metadata-preserving return",function()
  local t,g,h=scene()
  h.B.stock[1].hex="01ff";h.C.stock={}
  t:pump(6);t:verify(6,3,0)
  g.C.stock[0]=g.B.stock[1];g.B.stock={}
  t:tick();t:flush(g,h)
  local ack=assert(table.remove(h.out,1))
  assert(ack[2]=="R" and ack[6]=="ok")
  g.B.stock[1]=g.C.stock[0];g.C.stock={}
  local writes=g.writes
  assert(g.book:receive(ack))
  assert(g.out[1][2]=="T" and g.out[1][6]:match(",0,1,3$"))
  t:pump(12);t:verify(6,3,0)
  assert(h.B.stock[1].hex=="01ff" and g.B.stock[1].hex=="01ff" and h.writes==4 and g.writes==writes)
end)
case("preack repeated retries do not issue a second operation before R",function()
  local t,g,h,r=request()
  local ack=answer(t,g,h,r,"ok")
  again(g,1)
  for _=1,16 do t:tick()end
  local retries=0
  for _,f in ipairs(g.out)do
    if f[2]=="T" then assert(f[5]==r[5] and f[6]==r[6]);retries=retries+1
    else assert(f[2]=="Q") end
  end
  assert(retries>=2 and not g.book:quiet() and g.writes==0)
  t:flush(g,h)
  assert(g.book:receive(ack))
  onlyTransfer(g,r,1)
  t:flush(h,g);t:pump(10);t:verify(6,0,6)
  assert(h.writes==4 and g.writes==0)
end)

-- Run all three-box orders, reverse delivery and overlapping fourth debits.
do
  local function order(g,letters)
    setmetatable(g.book.boxes,{__pairs=function(tab)
      local i=0
      return function()
        i=i+1
        if i<=#letters then local key=letters:sub(i,i);return key,tab[key] end
      end
    end})
  end
  local function trial(letters,deny,replay)
    local t,g,h=scene()
    order(g,letters)
    t:print(function() change(g.A,-2) end)
    change(g.B,-2);change(g.C,2)
    if deny then change(h.B,-3) end
    t:tick()
    local edit,move
    for _,f in ipairs(g.out)do
      if f[2]=="E" then assert(f[3]=="A" and not edit,letters.." single edit "..f[3]);edit=f
      elseif f[2]=="T" then assert(f[3]=="B" and f[4]=="C" and not move);move=f end
    end
    assert(edit and move and g.bagWrites==0 and g.writes==0)
    t:flush(g,h)
    if replay then
      -- Lose original receipts. Retry both requests, then deliver the old
      -- receipts again in reverse order after normal reconciliation.
      local old=h.out;h.out={}
      h.book:receive(move);h.book:receive(edit)
      t:flush(h,g);t:pump(10)
      for i=#old,1,-1 do g.book:receive(old[i]) end
    else t:flush(h,g) end
    t:pump(12)
    t:verify(4,deny and 0 or 1,deny and 3 or 5)
    assert(h.writes==(deny and 1 or 3) and g.bagWrites==0)
    assert(count(h.A)+count(h.B)+count(h.C)==(deny and 7 or 10))
  end
  for _,letters in ipairs({"ABC","ACB","BAC","BCA","CAB","CBA"})do
    case("printer and transfer "..letters,function()
      for _,deny in ipairs({false,true})do
        trial(letters,deny,false)
        trial(letters,deny,true)
      end
    end)
  end
  -- Host has consumed A's printer debit. Its receipt is still in flight
  -- when the UI shows a second, independent B <-> C transfer.
  local function delayed(letters,deny,mode,src,dst)
    local t,g,h=scene()
    order(g,letters)
    t:print(function() change(g.A,-2) end)
    t:tick();t:flush(g,h)
    assert(count(h.A)==4 and g.book.boxes.A.pending and #h.out==1)
    local send,seq,requests,edits=g.book.api.send,nil,0,0
    g.book.api.send=function(...)
      local f={...}
      if f[2]=="E" and f[3]~="A" then edits=edits+1 end
      if f[2]=="T" then
        assert(f[3]==src and f[4]==dst and (not seq or seq==f[5]),"wrong or repeated transfer")
        requests,seq=requests+1,f[5]
      end
      send(...)
    end
    change(g[src],-2);change(g[dst],2)
    if deny then change(h[src],-3) end
    t:tick()
    assert(edits==0 and requests==0 and not g.book:quiet(),"premature request")
    local a,b=g.book.boxes[src],g.book.boxes[dst]
    assert(a.pair and a.pair==b.pair and not a.pair.seq,"missing reservation")
    local old,read=h.out[1],g.book.api.read
    if mode=="lost" then h.out={}
    elseif mode=="reconnect" then reconnect(g,h)
    elseif mode=="return" then change(g[src],2);change(g[dst],-2)
    elseif mode=="unload" or mode=="unload sink" then
      local key=mode=="unload" and src or dst
      g.book:remove(key);order(g,(letters:gsub(key,"")))
    elseif mode=="read error" then
      g.book.api.read=function(o)if o==g[src] then error("invalid inventory") end;return read(o)end
    elseif mode=="unreadable" then g[src].bad=true
    elseif mode=="missing sink" then g[dst].bad=true end
    t:flush(h,g)
    if mode=="unload" or mode=="unload sink" or mode=="unreadable" or mode=="read error" or mode=="missing sink" then
      t:pump(32)
      assert(not g.book:quiet() and requests==0 and edits==0 and g.writes==0 and g.bagWrites==0)
      assert(count(h[src])==(deny and 0 or 3) and count(h[dst])==3 and h.writes==1)
      if mode=="unload" or mode=="unload sink" then
        local key=mode=="unload" and src or dst
        g.book:add(key,g[key]);order(g,letters)
      else g[src].bad,g[dst].bad,g.book.api.read=nil,nil,read end
    end
    t:pump(12)
    local moved=mode~="return"
    local x,y=deny and 0 or (moved and 1 or 3),deny and 3 or (moved and 5 or 3)
    t:verify(4,src=="B" and x or y,src=="B" and y or x)
    assert(not g.book:receive(old))
    t:pump(20)
    t:verify(4,src=="B" and x or y,src=="B" and y or x)
    assert(edits==0 and requests==(moved and 1 or 0) and h.writes==(moved and not deny and 3 or 1))
  end
  for _,letters in ipairs({"ABC","ACB","BAC","BCA","CAB","CBA"})do
    for _,mode in ipairs({"ack","lost","reconnect","unload","unload sink","unreadable","read error","missing sink","return"})do
      case("delayed printer "..letters.." "..mode,function()
        for _,deny in ipairs({true,false}) do
          delayed(letters,deny,mode,"B","C")
          delayed(letters,deny,mode,"C","B")
        end
      end)
    end
  end
  for _,mode in ipairs({"handle","actor","inventory","capacity","alias","revision","base","world",
      "new count","flags","changed during wait","changed while missing","unearned receipt"})do
    case("queued transfer rejects "..mode,function()
      local t,g,h=scene()
      order(g,"ACB")
      t:print(function() change(g.A,-2) end)
      t:tick();t:flush(g,h)
      change(g.B,-2);change(g.C,2);change(h.B,-3)
      t:tick()
      local a,b=g.book.boxes.B,g.book.boxes.C
      if mode=="handle" then
        g.book:remove("B")
        g.B={inv=g.B.inv,a=g.B.a,stock=g.B.stock}
        g.book:add("B",g.B)
      elseif mode=="actor" then g.B.a=obj(998)
      elseif mode=="inventory" then g.C.inv=obj(999)
      elseif mode=="capacity" then g.book.api.cap=function()return 1 end
      elseif mode=="alias" then g.book.api.distinct=function()return false end
      elseif mode=="revision" then a.rev=a.rev+1
      elseif mode=="base" then b.base="-"
      elseif mode=="world" then reconnect(g,h);h.book.instance="111-222-333"
      elseif mode=="new count" then change(g.C,1)
      elseif mode=="flags" then g.B.stock[1].flags=2
      elseif mode=="changed during wait" then change(g.C,1);t:tick();change(g.C,-1)
      elseif mode=="changed while missing" then
        g.B.bad=true;change(g.C,1);t:tick();change(g.C,-1);g.B.bad=nil
      elseif mode=="unearned receipt" then
        assert(not g.book:receive({"c","R","B","C",tostring(g.book.serial+1),"ok","2,2",a.authority,g.book.session}))
        assert(not g.book:quiet() and g.writes==0)
        g.B.inv=obj(700)
      end
      local before,after=B.format(g.B.stock),B.format(g.C.stock)
      t:flush(h,g)
      for i=1,12 do
        t:tick()
        for _,f in ipairs(g.out)do assert(f[2]=="Q" or f[2]=="E" and f[3]=="A")end
        t:flush(g,h);t:flush(h,g)
      end
      blocked(g)
      assert(before==B.format(g.B.stock) and after==B.format(g.C.stock) and g.writes==0 and h.writes==1)
      assert(count(h.B)==0 and count(h.C)==3)
    end)
  end
  local function endPlay(g,key)
    local first=assert(source:find("RegisterEndPlayPreHook(function(ctx, reason)",1,true))
    local last=assert(source:find('for _, fn in ipairs({ "OnFabricationStarted"',first,true))
    local actor=g[key].a
    local handler,removed
    local env=setmetatable({
      RegisterEndPlayPreHook=function(fn)handler=fn end,
      byAddr={[actor:GetAddress()]={box=key,keys={}}},core={},W={chests=g.book},
      boxes={remove=function(_,k)removed=k end},modKey={},held={},allCables={}
    },{__index=_G})
    assert(load(source:sub(first,last-1),"@production-endplay","t",env))()
    handler({get=function()return actor end},{get=function()return 3 end})
    assert(removed==key and not g.book.boxes[key])
  end
  -- Native EndPlay can precede the first poll after TransferSlot. Exercise
  -- both a readable final sample and the dying actor path that returns nil.
  local function beforePoll(letters,side,mode,deny,job)
    local t,g,h=scene()
    order(g,letters)
    if job then t:print(function()change(g.A,-2)end);t:tick();t:flush(g,h) end
    local send,moves=g.book.api.send,0
    g.book.api.send=function(...)
      local f={...}
      assert(f[2]~="E" or f[3]=="A","issued a single "..f[3])
      if f[2]=="T" then
        assert(f[3]=="B" and f[4]=="C")
        moves=moves+1
      end
      return send(...)
    end
    change(g.B,-2);change(g.C,2)
    if deny then change(h.B,-3) end
    local queue,read=#g.out,g.book.api.read
    if mode=="exception" then
      g.book.api.read=function(o)if o==g[side] then error("expired component") end;return read(o)end
    elseif mode~="EndPlay" then g[side].bad=true end
    local unload=mode=="EndPlay" or mode=="dying"
    if unload then
      endPlay(g,side)
      order(g,(letters:gsub(side,"")))
      assert(#g.out==queue and g.writes==0 and g.bagWrites==0,"work inside EndPlay")
    end
    t:pump(10)
    assert(moves==0 and not g.book:quiet() and count(h.B)==(deny and 0 or 3) and count(h.C)==3)
    assert(g.writes==0 and g.bagWrites==0)
    g[side].bad,g.book.api.read=nil,read
    if unload then g.book:add(side,g[side]);order(g,letters) end
    t:pump(12)
    t:verify(job and 4 or 6,deny and 0 or 1,deny and 3 or 5)
    assert(moves==1 and h.writes==(job and 1 or 0)+(deny and 0 or 2))
  end
  for _,letters in ipairs({"ABC","ACB","BAC","BCA","CAB","CBA"})do
    for _,side in ipairs({"B","C"})do
      for _,mode in ipairs({"EndPlay","dying","read gap","exception"})do
        case("before poll "..letters.." "..side.." "..mode,function()
          for _,deny in ipairs({false,true})do
            beforePoll(letters,side,mode,deny,false)
            beforePoll(letters,side,mode,deny,true)
          end
        end)
      end
    end
  end
  for _,side in ipairs({"B","C"})do
    for _,mode in ipairs({"wrapper","actor","inventory","foreign count","flags","new host","slot limit"})do
      case("unreadable EndPlay rejects "..side.." "..mode,function()
        local t,g,h=scene()
        change(g.B,-2);change(g.C,2)
        g[side].bad=true;g.book:remove(side)
        t:pump(6)
        g[side].bad=nil
        if mode=="wrapper" then g[side]={inv=g[side].inv,a=g[side].a,stock=g[side].stock}
        elseif mode=="actor" then g[side].a=obj(909)
        elseif mode=="inventory" then g[side].inv=obj(919)
        elseif mode=="foreign count" then change(g[side],1)
        elseif mode=="flags" then g[side].stock[1].flags=3
        elseif mode=="new host" then reconnect(g,h);h.book.instance="123-234-345"
        elseif mode=="slot limit" then g.book.api.cap=function()return 1 end end
        g.book:add(side,g[side])
        local l,r=B.format(g.B.stock),B.format(g.C.stock)
        for i=1,16 do
          t:tick()
          for _,f in ipairs(g.out)do assert(f[2]=="Q","unverified edit") end
          t:flush(g,h);t:flush(h,g)
        end
        blocked(g)
        assert(count(h.B)==3 and count(h.C)==3 and B.format(g.B.stock)==l and B.format(g.C.stock)==r)
        assert(g.writes==0 and h.writes==0)
      end)
    end
  end
  for _,mode in ipairs({"idle","other pair","bag in","bag out","printer","different item","too small"})do
    case("unrelated unload permits "..mode,function()
      local t,g,h=scene()
      local bag=stock(4)
      g.book.api.bag=function()return bag,64 end
      if mode=="different item" then h.A.stock[1].flags=2 end
      if mode=="too small" then h.A.stock=stock(1) end
      t:pump(4)
      if mode=="other pair" then change(g.B,-2);change(g.C,2)
      elseif mode=="bag in" then change(g.C,2);bag=stock(2)
      elseif mode=="bag out" then change(g.C,-2);bag=stock(6)
      elseif mode=="printer" then t:print(function()change(g.C,-2)end)
      elseif mode=="different item" or mode=="too small" then change(g.C,2) end
      local before=g.writes
      g.A.bad=true;g.book:remove("A")
      assert(#g.out==0 and not g.book.parked.A and g.writes==before)
      t:pump(12)
      t:verify(mode=="too small" and 1 or 6,mode=="other pair" and 1 or 3,
        mode=="idle" and 3 or (mode=="printer" or mode=="bag out") and 1 or 5)
      assert(h.writes==(mode=="other pair" and 2 or mode=="idle" and 0 or 1))
    end)
  end
  for _,side in ipairs({"B","C"})do
    case("registration replaces "..side.." before first poll",function()
      local t,g,h=scene()
      change(g.B,-2);change(g.C,2)
      g.book:add(side,{a=obj(800),inv=obj(801),stock=stock(3)})
      assert(#g.out==0)
      t:pump(18)
      blocked(g)
      assert(h.writes==0 and g.writes==0 and count(h.B)==3 and count(h.C)==3)
    end)
    case("unrelated edit while "..side.." becomes readable",function()
      local t,g,h=scene()
      order(g,"ABC")
      change(g.B,-2);change(g.C,2)
      g[side].bad=true
      t:tick()
      assert(g.book.boxes.B.pair and not g.book:quiet() and #g.out==0)
      g[side].bad=nil;change(g.A,1)
      t:pump(12)
      t:verify(7,1,5)
      assert(h.writes==3)
    end)
  end
  local function mixed(parked,amount,direction)
    local t,g,h=scene()
    for _,x in ipairs({g,h})do
      x.D={inv=obj(204),a=obj(104),stock=stock(4)}
      x.book:add("D",x.D)
      x.book.api.distance=function()return 100 end
    end
    t:pump(8)
    change(g.D,-amount)
    t:tick()
    assert(g.book.boxes.D.pending)
    if parked then g.book:remove("D") end
    order(g,direction..(parked and "" or "D"))
    t:print(function()change(g.A,-2)end)
    change(g.B,-2);change(g.C,2);change(h.B,-3)
    t:tick()
    for _,f in ipairs(g.out) do
      assert(f[2]~="T" and not (f[2]=="E" and f[3]=="C"),"pending D cannot be ignored")
    end
    assert(g.bagWrites==0 and h.writes==0)
    t:flush(g,h);t:flush(h,g)
    if parked then
      t:pump(8)
      assert(count(h.C)==3 and count(g.C)==5 and not g.book:quiet() and h.writes==2)
      g.book:add("D",g.D);order(g,direction.."D")
    end
    t:pump(20)
    t:verify(4,0,3)
    assert(count(g.D)==4-amount and count(h.D)==4-amount and h.writes==2)

  end
  case("printer cannot bypass a parked matching debit",function() mixed(true,2,"ACB");mixed(true,2,"ABC") end)
  case("printer cannot bypass an overlapping debit of another size",function() mixed(false,1,"ACB");mixed(false,1,"ABC") end)
  case("printer cannot bypass a live second matching debit",function() mixed(false,2,"ACB");mixed(false,2,"ABC") end)
  for _,mode in ipairs({"timeout","new change","actor","inventory","unreadable","no matching leg"}) do
    case("no premature credit on "..mode,function()
      local t,g,h=scene()
      order(g,"ACB")
      t:print(function() change(g.A,-2) end)
      t:tick()
      assert(g.book.boxes.A.pending)
      if mode=="timeout" then t.now=t.now+.11
      elseif mode=="new change" then change(g.A,-1)
      elseif mode=="actor" then g.A.a=obj(901)
      elseif mode=="inventory" then g.A.inv=obj(902)
      elseif mode=="unreadable" then g.A.bad=true end
      if mode~="no matching leg" then change(g.B,-2) end
      change(g.C,2)
      t:tick()
      for _,f in ipairs(g.out)do
        assert(f[2]~="T" and not (f[2]=="E" and f[3]=="C"),mode)
      end
      assert(g.bagWrites==0 and h.writes==0)
    end)
  end
end

print(("Atomic transfer %d/%d"):format(n-failed,n))
assert(failed==0)

-- Actual chest protocol and QueueItem priming code. Both inventories and
-- network delivery are controlled stubs. Each test starts with 6 Glass.
local C,Feed,B=require('chests'),require('fabricator_inputs'),require('boxes')
local function stock(n)
  return n>0 and {[0]={path='/Game/Items/Glass.Glass',n=n,flags=1,hex=''}} or {}
end
local function count(t)local n=0;for _,v in pairs(t)do n=n+v.n end;return n end
local function object(id,name)
  return {IsValid=function()return true end,GetAddress=function()return id end,
    GetClass=function()return {GetFName=function()return {ToString=function()return name end}end}end,
    IsActorBeingDestroyed=function()return false end}
end
local function scene()
  local s={time=0}
  local function side(host)
    local r={stock=stock(6),bag={},distance=2200,packets={},writes=0,undos=0,logs={}}
    r.book=C.new{
      now=function()return s.time end,cap=function()return 10 end,
      distance=function()return r.distance end,read=function(h)if not h.bad then return h.stock end end,
      write=function(h,x)r.writes=r.writes+1;h.stock=x;return true end,
      bag=function()return r.bag end,
      undo=function(proof,old,new)
        r.undos=r.undos+1
        if count(old)-count(new)~=count(r.bag)-count(proof) then return false end
        r.bag=proof
        return true
      end,
      send=function(...)
        local f={...}
        for i,x in ipairs(f)do f[i]=tostring(x)end
        r.packets[#r.packets+1]=f
      end,log=function(l)r.logs[#r.logs+1]=l end}
    r.book:reset(host)
    r.book:add("shared",r)
    return r
  end
  local h,g=side(true),side(false)
  s.h,s.g=h,g
  local w,p,c,a,inv=object(1),object(2),object(3,"VoyageFabricatorComponent"),object(4),object(5)
  g.a,g.inv=a,inv
  p.VoyageFabricator=c
  c.GetOwner=function()return p end
  inv.GetOwner=function()return a end
  c.GetWorld,p.GetWorld,inv.GetWorld=function()return w end,function()return w end,function()return w end
  local f=Feed.new(g.book,function(addr)if addr==4 then return "shared" end end)
  function s:prime()
    c.CurrentInventories={{Get=function()return inv end}}
    f:prime(c,p,w,s.time)
    c.CurrentInventories={}
  end
  function s:step(seconds)
    s.time=s.time+(seconds or .26)
    f:tick(s.time,w,p,{})
    g.book:tick(s.time);h.book:tick(s.time)
  end
  function s:flush(from,to)
    while #from.packets>0 do to.book:receive(table.remove(from.packets,1))end
  end
  function s:pump(n)
    for i=1,n do self:step();self:flush(g,h);self:flush(h,g)end
  end
  function s:join()
    g.distance=100
    self:step(1.4);self:flush(g,h);self:flush(h,g);self:pump(2)
    assert(g.book.boxes.shared.base)
  end
  function s:result(n)
    local mine=count(g.stock)
    local theirs=count(h.stock)
    assert(mine==n and theirs==n and g.book:quiet(),
      ('guest=%s host=%s expected=%s quiet=%s %s'):format(mine,theirs,n,tostring(g.book:quiet()),table.concat(g.logs,', ')))
  end
  return s,g,h
end

local errors,total=0,0
local function test(name,run)
  total=total+1
  local ok,err=pcall(run)
  if not ok then errors=errors+1 end
  print((ok and 'PASS ' or 'FAIL ')..name..(ok and '' or ' '..tostring(err)))
end
test('debit before initial reply, source disappears, host unavailable 6 s',function()
  local s,g,h=scene()
  s:prime();g.stock=stock(4)
  for i=1,24 do s:step();g.packets={} end
  g.distance=50;s:pump(12)
  s:result(4)
end)
test('profile checkpoint stays unavailable during unconfirmed initial debit',function()
  local s,g=scene()
  s:prime();g.stock=stock(4);s:step()
  assert(not g.book:quiet())
end)
test('guest reload with pre-craft stock after lost ACK',function()
  local s,g,h=scene();s:join()
  s:prime();g.stock=stock(4);s:step();s:flush(g,h);h.packets={}
  assert(count(h.stock)==4)
  g.book:remove('shared');g.stock=stock(6);g.book:add('shared',g)
  s:pump(20);s:result(4)
  assert(h.writes==1,'guest sent a refund on reload')
end)
test('guest reload after host combined debit and simultaneous deposit',function()
  local s,g,h=scene();s:join()
  s:prime();g.stock=stock(4);h.stock=stock(7);s:step();s:flush(g,h);h.packets={}
  assert(count(h.stock)==5)
  g.book:remove('shared');g.stock=stock(5);g.book:add('shared',g)
  s:pump(20);s:result(5)
  assert(h.writes==1)
end)
test('actual cancellation during pending acknowledgement still refunds',function()
  local s,g,h=scene();s:join()
  s:prime();g.stock=stock(4);s:step();s:flush(g,h)
  g.stock=stock(6);s:step();s:flush(h,g);s:pump(6)
  s:result(6)
end)
test('aliasing private loot must never serve as printer undo proof',function()
  local s,g,h=scene();s:join()
  s:prime();g.stock=stock(4);g.bag=stock(2);h.stock=stock(1)
  s:pump(6)
  assert(g.undos==0 and count(g.bag)==2,'unrelated bag gain was removed')
  assert(g.book.boxes.shared.blocked and count(h.stock)==1)
end)
test('ordinary proven double withdrawal still reversed',function()
  local s,g,h=scene();s:join()
  g.stock=stock(4);g.bag=stock(2);h.stock=stock(1)
  s:pump(6)
  assert(g.undos==1 and count(g.bag)==0)
  s:result(1)
end)
test('both peers print from one shared stack, enough stock',function()
  local s,g,h=scene();s:join()
  s:prime();g.stock=stock(4);h.stock=stock(3);s:pump(10);s:result(1)
end)
test('ordinary edit while base still present at range exit',function()
  local s,g,h=scene();s:join()
  g.stock=stock(4);g.bag=stock(2);g.distance=1700
  s:pump(8);g.distance=0;s:pump(8);s:result(4)
end)
test('prime read failed, later S cannot overwrite potentially debited stock',function()
  local s,g,h=scene();g.bad=true;s:prime();g.bad=nil;g.stock=stock(4)
  s:pump(15)
  assert(count(g.stock)==4 and g.book.boxes.shared.blocked and count(h.stock)==6)
end)
test('untouched unused source leaves the watch and permits checkpoints',function()
  local s,g=scene()
  s:prime()
  for i=1,30 do s:step();g.packets={} end
  assert(g.book:quiet() and g.book.boxes.shared.initial==nil,'no debit should not pin a checkpoint')
  s:pump(10);assert(#g.packets==0)
end)
test('unrelated loaded inventory cannot become a deposit',function()
  local s,g,h=scene();s:join()
  s:prime();g.stock=stock(4);s:step();s:flush(g,h);h.packets={}
  g.book:remove('shared');g.stock=stock(9);g.book:add('shared',g)
  s:pump(20)
  assert(g.book.boxes.shared.blocked and count(h.stock)==4 and count(g.stock)==9)
end)
test('recorded cancellation before unload can still refund exactly once',function()
  local s,g,h=scene();s:join()
  s:prime();g.stock=stock(4);s:step();s:flush(g,h);h.packets={}
  g.stock=stock(6);s:step()
  g.book:remove('shared');g.book:add('shared',g)
  s:pump(20);s:result(6);assert(h.writes==2)
end)
test('overcommitted shared source fails closed without a bag inverse',function()
  local s,g,h=scene();s:join()
  s:prime();g.stock=stock(2);h.stock=stock(3)
  s:pump(10)
  assert(g.book.boxes.shared.blocked and count(h.stock)==3 and count(g.stock)==2)
  assert(g.undos==0 and not g.book:quiet())
end)
print(('material race checks: %d/%d passed'):format(total-errors,total))
assert(errors==0)

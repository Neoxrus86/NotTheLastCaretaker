local player='-2501:BP_Inventory_PlayerBox_Small_C'
local sibling='-2502:BP_Inventory_PlayerBox_C'
local fishing='-2503:BP_Inventory_Container_Fishing_C'
-- One host and one guest, actual chests.lua and boxes.lua. Native inventory
-- movements, distance, time and loss of selected messages are simulated.
local C,B=require('chests'),require('boxes')
local function stock(n)
  return n>0 and {[0]={path='/Game/Items/Glass.Glass',n=n,flags=1,hex=''}} or {}
end
local function count(t)return t[0] and t[0].n or 0 end
local function copy(t)return B.parse(B.format(t))end
local function scene(base,bag,full)
  local s={t=0}
  local function side(host)
    local x={stock=stock(base),bag=stock(host and 0 or bag),distance=host and 2000 or 80,
      a={},inv={},native='700/701',id=101,out={},sent={},written=0,undo=0,notes={}}
    x.c=C.new{
      now=function()return s.t end,cap=function()return 10 end,
      read=function(h)if not h.bad then return copy(h.stock) end end,
      write=function(h,v)
        assert(B.format(h.stock)==h.observed)
        x.written=x.written+1;h.stock=copy(v);return true
      end,
      distance=function(h)return h.distance end,chestId=function(h)return h.native end,
      bag=function()if not x.blind then return copy(x.bag),x.id end end,
      undo=function(proof,old,new,guard)
        assert(guard and guard.id==x.id and guard.final==B.format(x.bag))
        assert(count(old)-count(new)==count(x.bag)-count(proof))
        x.undo=x.undo+1;x.bag=copy(proof);return true
      end,
      send=function(...)
        local f={...}
        for i,v in ipairs(f)do f[i]=tostring(v)end
        assert(f[1]=='c' and (f[3]==player or f[3]==sibling or f[3]==fishing))
        assert(not table.concat(f,' '):find('PrivateBag',1,true))
        x.sent[f[2]]=(x.sent[f[2]] or 0)+1
        x.out[#x.out+1]=f
      end,
      log=function(m)x.notes[#x.notes+1]=m end}
    if full then
      for slot=1,9 do
        x.bag[slot]={path="/Game/Items/PrivateBag.PrivateBag",n=1,flags=1,hex="11"}
        x.stock[slot]=stock(1)[0]
      end
    end
    x.c:reset(host);x.c:add(player,x)
    function x:take(op)
      local f=assert(table.remove(self.out,1),op..' missing')
      assert(f[2]==op,f[2]..' instead of '..op)
      return f
    end
    return x
  end
  local h,g=side(true),side(false)
  function s:step(seconds)
    self.t=self.t+(seconds or .26)
    g.c:tick(self.t);h.c:tick(self.t)
  end
  function s:flush(x,y)
    while #x.out>0 do y.c:receive(table.remove(x.out,1)) end
  end
  function s:pump(n)
    for _=1,n do self:step();self:flush(g,h);self:flush(h,g) end
  end
  function s:join()
    self:pump(8)
    assert(g.c.boxes[player].base and g.c:quiet() and h.written==0 and g.written==0)
  end
  function s:leave(seconds)
    g.distance=2200
    self:pump(5)
    assert(not g.c.boxes[player].base and not g.c.boxes[player].initial and g.c:quiet())
    self.t=self.t+(seconds or 0)
  end
  function s:relink()
    g.c:reset(false);h.c:reset(true)
    g.out,h.out={},{}
  end
  function s:move(delta)
    g.distance=80;g.stock=stock(base+delta);g.bag=stock(bag-delta)
  end
  function s:proof()
    self:step(1.2)
    local q=g:take('Q')
    assert(q[6]=='R' and not g.c:quiet())
    assert(h.c:receive(q))
    local r=h:take('S')
    assert(r[5]==q[5] and r[6]=='refresh')
    return r,q
  end
  function s:balance(want,backpack,writes)
    local a,b,c=count(h.stock),count(g.stock),count(g.bag)
    assert(a==want and b==want and c==backpack and g.c:quiet() and h.c:quiet()
      and (not writes or h.written==writes),
      ('H=%s C=%s bag=%s wanted=%s/%s writes=%s %s'):format(a,b,c,want,backpack,h.written,table.concat(g.notes,',')))
  end
  function s:locked()
    assert(g.c.boxes[player].blocked and not g.c:quiet() and h.written==0 and g.written==0 and g.undo==0,
      ('H=%s C=%s undo=%s %s'):format(h.written,g.written,g.undo,table.concat(g.notes,',')))
  end
  return s,g,h
end
local total,errors=0,0
local function check(name,f)
  total=total+1
  local ok,why=pcall(f)
  if not ok then errors=errors+1;print('FAIL '..name..' '..tostring(why))end
end
for _,d in ipairs{-1,1} do
  for _,mode in ipairs{'near','range','rangeOffline','farOffline','warmup','observeStart','rescan','long','full'} do
    check(mode..d,function()
      local bag=d>0 and 1 or 0
      local base=d<0 and 1 or 0
      local s,g,h=scene(base,bag,mode=="full")
      s:join()
      local initialBag,initialSlots=copy(g.bag),copy(g.stock)
      if mode=='warmup' or mode=='observeStart' then
        g.c:remove(player)
        if mode=='observeStart' then g.c:observeStart(player,g) end
        g.c:add(player,g);s:step(.4)
      elseif mode~='near' then s:leave(mode=='long' and 7200 or 0) end
      if mode=='near' or mode:find('Offline') then s:relink();s.t=s.t+10 end
      g.distance=80
      if mode=='rescan' then s:pump(7) end
      g.stock[0],g.bag[0]=stock(base+d)[0],stock(bag-d)[0]
      if mode=='farOffline' then g.distance=2000 end
      if mode=='near' or mode:find('Offline') then s:relink() end
      s:pump(68)
      s:balance(base+d,bag-d,1)
      initialBag[0],initialSlots[0]=g.bag[0],g.stock[0]
      assert(B.format(initialBag)==B.format(g.bag) and B.format(initialSlots)==B.format(h.stock))
      assert(B.format(g.stock)==B.format(h.stock) and g.undo==0)
    end)
  end
end
for _,d in ipairs{-1,1} do
  for _,mode in ipairs{'droppedQ','droppedRefresh','lostE','lostAck','oldS','lostTwice','badChallenge'} do
    check(mode..d,function()
      local s,g,h=scene(6,3)
      s:join()
      local b=g.c.boxes[player]
      local outdated={'c','S',player,tostring(b.rev),'0','sync',b.base,b.authority,g.c.session}
      s:leave(45);s:move(d)
      if mode=='droppedQ' then
        s:step(1.1);assert(g:take('Q')[6]=='R')
      else
        local r,q=s:proof()
        if mode=='oldS' then
          assert(not g.c:receive(outdated) and #g.out==0 and g.written==0)
        elseif mode=='badChallenge' then
          local x={table.unpack(r)};x[5]=tostring(tonumber(x[5])+1)
          assert(not g.c:receive(x) and #g.out==0 and g.written==0)
        end
        if mode~='droppedRefresh' then
          assert(g.c:receive(r))
          local e=g:take('E')
          assert(e[5]==r[4] and e[4]~=r[5] and not g.c:receive(r))
          if mode~='lostE' then
            assert(h.c:receive(e))
            local ack=h:take('S')
            assert(ack[6]=='ok' and not h.c:receive(e) and h.written==1)
            h.out={}
            if mode=='lostAck' or mode=='lostTwice' then
              s:relink();s.t=s.t+65
              assert(not g.c:receive(ack))
              if mode=='lostTwice' then
                s:step();s:flush(g,h)
                assert(h:take('S')[6]=='ok');s:relink()
              end
            else assert(g.c:receive(ack)) end
          end
        end
      end
      s:pump(80);s:balance(6+d,3-d,1)
      assert(g.undo==0)
    end)
  end
end
for _,mode in ipairs{'otherHost','bothTake','bothAdd','oldBase','otherBag','bagMove','bagData','blindBag',
                      'lateBag','otherComponent','otherAddress','lateNative','lateHost','timedOut','craft','unload'} do
  check(mode,function()
    local s,g,h=scene(6,2)
    s:join();s:leave(12);s:move(mode=='bothAdd' and 1 or -1)
    if mode=='otherHost' then h.c.instance='111-222-333'
    elseif mode=='bothTake' then h.stock=stock(5)
    elseif mode=='bothAdd' then h.stock=stock(7)
    elseif mode=='oldBase' then h.stock=stock(9)
    elseif mode=='otherBag' then g.id=102
    elseif mode=='bagMove' then g.bag[1],g.bag[0]=g.bag[0],nil
    elseif mode=='bagData' then g.bag[0].hex='ff'
    elseif mode=='blindBag' then g.blind=true
    elseif mode=='otherComponent' then g.inv={}
    elseif mode=='otherAddress' then g.native='700/703'
    elseif mode=='craft' then assert(not g.c:source(player,g,s.t,true))
    elseif mode=='unload' then g.c:remove(player);g.c:add(player,g)
    else
      local r=s:proof()
      if mode=='lateBag' then g.bag=stock(8)
      elseif mode=='lateNative' then g.inv={}
      elseif mode=='lateHost' then r[8]='111-222-334'
      elseif mode=='timedOut' then s.t=s.t+20 end
      assert(not g.c:receive(r))
    end
    local lot,purse,authority=B.format(g.stock),B.format(g.bag),B.format(h.stock)
    s:pump(80)
    s:locked()
    assert(not g.sent.E and B.format(g.stock)==lot and B.format(g.bag)==purse and B.format(h.stock)==authority)
  end)
end
for _,mode in ipairs{'accepted','bagChanged','deadLink'} do
  check('post-refresh collision '..mode,function()
    local s,g,h=scene(1,0)
    s:join();s:leave(40);s:move(-1)
    local fresh=s:proof()
    assert(g.c:receive(fresh))
    local e=g:take('E')
    if mode=='deadLink' then
      s:relink();s.t=s.t+120
      assert(not h.c:receive(e))
      s:pump(45);s:balance(1,0,0)
      assert(g.undo==1)
    else
      h.stock={}
      assert(h.c:receive(e))
      local ack=h:take('S')
      assert(ack[6]=='deny')
      if mode=='bagChanged' then g.bag=stock(2) end
      g.c:receive(ack)
      s:pump(30)
      if mode=='bagChanged' then s:locked();assert(count(g.bag)==2)
      else s:balance(0,0,0);assert(g.undo==1) end
    end
  end)
end
for _,same in ipairs{true,false} do
  check('unreadable first state '..tostring(same),function()
    local s,g,h=scene(5,1)
    s:join();g.c:remove(player);g.bad=true;g.c:add(player,g)
    g.bad=nil
    if not same then s:move(-1) end
    s:pump(40)
    if same then s:balance(5,1,0)
    else s:locked();assert(count(g.bag)==2 and count(g.stock)==4) end
  end)
end
check('idle host edit and a clean long wait',function()
  local s,g,h=scene(6,0)
  s:join();s:leave(7200)
  h.stock=stock(3)
  s:pump(120)
  assert(g.c:quiet() and not g.sent.E)
  s:relink();g.distance=80;s:pump(40)
  s:balance(3,0,0)
end)
check('fresh pre-craft read after closing',function()
  local s,g,h=scene(6,0)
  s:join();s:leave(180)
  assert(g.c:source(player,g,s.t,true))
  g.stock=stock(4);s:pump(30)
  s:balance(4,0,1)
end)
check('replacement never inherits a clean active base',function()
  local s,g,h=scene(6,0)
  s:join()
  local fresh={stock=stock(3),distance=200,a={},inv={},native='900/901'}
  g.c:add(player,fresh)
  s:pump(50)
  assert(g.c:quiet() and count(h.stock)==6 and count(fresh.stock)==6 and not g.sent.E and h.written==0,
    ('host=%d fresh=%d sent=%d'):format(count(h.stock),count(fresh.stock),g.sent.E or 0))
end)
for _,d in ipairs{-1,1} do
  check('unobserved peer transfer '..d,function()
    local s,g,h=scene(6,0)
    local from={stock=stock(3),distance=200,a={},inv={},native='900/901'}
    local to={stock=stock(3),distance=200,a={},inv={},native='900/901'}
    g.c:add(sibling,from);h.c:add(sibling,to)
    s:join()
    s:leave()
    assert(g.c.boxes[sibling].base)
    g.distance=80;g.stock=stock(6+d);from.stock=stock(3-d)
    s:pump(70)
    assert(h.written==0 and g.written==0 and count(h.stock)==6 and count(to.stock)==3 and
      not g.c:quiet() and not g.sent.E and not g.sent.T,
      ('host=%d+%d sent=%d'):format(count(h.stock),count(to.stock),g.sent.E or 0))
  end)
end
-- A background fishing container changed on the same pause. It has no
-- private bag transaction with either player and can be outside both ranges.
for _,trigger in ipairs{'farAtLoad','cleanExit','stillFar','nearAfter'} do
  for _,feed in ipairs{true,false} do
    for _,d in ipairs{-1,1} do
      check('fishing '..trigger..' hand='..tostring(feed)..' '..d,function()
        local s,g,h=scene(6,3)
        local distance=trigger=='farAtLoad' and 2300 or 120
        local a={stock=stock(2),distance=distance,a={},inv={},native='812/813'}
        local b={stock=stock(2),distance=2400,a={},inv={},native='812/813'}
        g.c:add(fishing,a);h.c:add(fishing,b)
        s:join()
        a.distance=2300
        g.distance=1860
        for i=1,40 do
          if feed and i%3==1 then assert(g.c:source(player,g,s.t,false)) end
          s:pump(1)
        end
        assert((g.c.boxes[player].base~=nil)==feed)
        s:relink();s.t=s.t+3
        s:move(d)
        -- Two generated loot slots are not a reciprocal backpack edit.
        a.stock[1]=stock(3)[0];a.stock[2]=stock(1)[0]
        if trigger=='nearAfter' then a.distance=180 end
        if trigger=='cleanExit' then a.stock[0]=nil end
        s:relink()
        s:pump(100)
        s:balance(6+d,3-d,1)
        assert(g.undo==0 and not g.c.boxes[fishing].blocked and not g.c.boxes[fishing].rest)
        assert(count(b.stock)==2 and not b.stock[1])
        if trigger~='nearAfter' then assert(a.stock[1] and a.stock[2]) end
      end)
    end
  end
end
print(('reopen checks: %s/%s passed'):format(total-errors,total))
assert(errors==0)

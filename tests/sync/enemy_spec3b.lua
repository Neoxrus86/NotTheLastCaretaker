local E=require('enemy_sync')
local M=require('mobs')
local t=0
local function side(host)
  local o={members={},moves=0,kills=0,lines={}}
  local a={now=function()return t end,log=function()end,send=function(...)
    local f={...};for i,x in ipairs(f)do f[i]=tostring(x)end;o.lines[#o.lines+1]=f
  end}
  function o:scan()
    if self.gap then return end
    local n=0;for _ in pairs(self.members)do n=n+1 end
    return {members=self.members,active=n,groups=2,origin={x=0,y=0,z=0},unknown=0,unloaded=2,free=20}
  end
  function o:move(slot,kind,x,y,z)
    assert(not host and self.members[slot].kind==kind);self.moves=self.moves+1;return true
  end
  function o:remove(slot,kind)
    assert(not host and self.members[slot].kind==kind)
    self.kills=self.kills+1;self.members[slot]=nil;return true
  end
  o.e=E.new(a,o);o.e:reset(host);o.m=M.new(a)
  return o
end
local function unit(x,k,i)return {x=x,y=0,z=0,kind=k or 'Night',main=true,pk=i or 4}end
local function setup()
  t=1;local h,c=side(true),side(false)
  h.members.hostA=unit(100);c.members.guestB=unit(160)
  return h,c
end
local function run(h,c,n)
  for i=1,n do
    t=t+0.25
    h.e:tick(t,nil,nil,nil,h.m)
    for j,f in ipairs(h.lines)do assert(c.e:receive(f),table.concat(f,'/'))end
    h.lines={}
    c.e:tick(t,nil,nil,nil,c.m)
    for j,f in ipairs(c.lines)do assert(h.e:receive(f))end
    c.lines={}
  end
end
local h,c=setup();run(h,c,7);assert(c.moves==5)
assert(not h.e:receive({'j','D',h.e.epoch,'7','1','Night','100','0','0'}))
assert(not c.e:receive({'j','D',h.e.epoch,'6','1','Night','100','0','0'}))
assert(not c.e:receive({'j','S',h.e.epoch,'8','2','Night','nan','0','0'}))
h.e:death('hostA');h.members.hostA=nil;run(h,c,10);assert(c.kills==1 and h.e.declared==1)
h,c=setup();run(h,c,6);h.members.hostA=nil;run(h,c,15);assert(c.kills==0 and not next(c.e.links))
h,c=setup();run(h,c,5);c.members.guestB=nil;run(h,c,6);assert(h.kills==0 and h.members.hostA)
h,c=setup();c.members.guestB.kind='Other';run(h,c,7);assert(c.moves==0)
h,c=setup();c.members.other=unit(170);run(h,c,8);assert(c.moves==0 and not next(c.e.links))
h,c=setup();h.members.other=unit(640,'Night',12);c.members.pair=unit(700,'Night',99)
run(h,c,6);assert(c.moves==8 and c.e.links[1].slot~=c.e.links[2].slot)
h,c=setup();h.m.mine[4]='egg#4';run(h,c,6);assert(c.e.received==0)
h,c=setup();run(h,c,6);h.e:death('hostA');h.gap=true;run(h,c,2)
h.gap=nil;h.members.hostA=nil;run(h,c,6);assert(c.kills==0)
h,c=setup();run(h,c,7);h.e:death('hostA');h.members.hostA=unit(120,'Other')
run(h,c,8);assert(c.kills==0)
h,c=setup();run(h,c,7);c.e:reset(false);assert(not next(c.e.links) and not next(c.e.remote))
h,c=setup();h.members.hostA.x=9000;run(h,c,6);assert(c.e.received==0)
h,c=setup();for i=1,200 do h.members[i]=unit(i*4) end;run(h,c,3);assert(c.e.received==576)
print('PASS: confirmed death once; no remote guest kill; unload/gap/reuse/reconnect; ambiguous, same, different, egg, distant, capped; malformed/stale packets')

-- 200 particles competing at the radius boundary must not get new IDs
-- every time the closest 192 change priority.
local before=h.e.nextId
for i=1,50 do h.members[i].x=1000+i end
run(h,c,2)
for i=1,50 do h.members[i].x=i*4 end
run(h,c,2)
assert(h.e.nextId<=201 and before==192)
h,c=setup();run(h,c,6);c.members.neighbor=unit(162)
h.e:death('hostA');h.members.hostA=nil;run(h,c,2);assert(c.kills==0)
print('PASS 192-slot cap, stable identity on boundary, no ambiguous removal')

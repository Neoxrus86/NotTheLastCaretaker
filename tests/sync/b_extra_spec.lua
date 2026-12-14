local Enemy=require("enemy_sync")
local now=10
local function make(host)
 local a={members={},confirmed={},buf={},moved=0,killed=0}
 local function send(...)
   local f={...};for k,v in ipairs(f)do f[k]=tostring(v) end
   table.insert(a.buf,f)
 end
 local api={now=function()return now end,send=send,log=function()end}
 a.e=Enemy.new(api,a);a.e:reset(host)
 a.members[1]={x=host and 100 or 180,y=2,z=3,kind='Night'}
 function a:scan()
   return {members=self.members,groups=1,origin={x=0,y=0,z=0},active=(self.members[1] and 1 or 0)+(self.members[2] and 1 or 0),free=14,unknown=0,unloaded=3,confirmed=self.confirmed}
 end
 function a:remove(k,kind)
    assert(not host);self.e:death(k,"call");self.killed=self.killed+1
    self.members[k]=nil;return true
 end
 function a:move()assert(not host);self.moved=self.moved+1;return true end
 return a
end
local h,c
local function cycle(n)
 for _=1,n do
   now=now+.23;h.e:tick(now);for _,f in ipairs(h.buf)do assert(c.e:receive(f)) end;h.buf={}
   c.e:tick(now);for _,f in ipairs(c.buf)do assert(h.e:receive(f)) end;c.buf={}
 end
end
local function fresh()
 h,c=make(true),make(false);cycle(8)
 assert(c.moved==6 and h.moved==0 and c.e.links[1])
end
fresh()
c.e:hit(1);c.e:death(1,"call");c.members[1]=nil;cycle(3)
assert(h.e.notices==1 and h.killed==0 and h.members[1] and not c.e.links[1])
fresh()
h.members[1]=nil;h.confirmed[1]=true;cycle(4)
assert(h.e.declared==1 and c.killed==1 and not next(c.e.dead) and h.e.notices==0)
fresh()
c.members[1]=nil;c.confirmed[1]=true;cycle(2)
assert(h.killed==0 and h.e.notices==1)
fresh()
c.e:hit(1);c.members[1]=nil;cycle(2)
assert(h.e.notices==0 and h.killed==0)
fresh()
h.e:hit(1);h.e:death(1,"event");h.members[1]=nil
now=now+1;cycle(3);assert(h.e.declared==0 and c.killed==0)
print('PASS separate guest observation, no death echo, no kill for a hit alone, stale evidence ignored')
-- Reuse a key before the next poll even though the old particle died.
fresh()
c.e:death(1,"event");c.members[1]={x=118,y=2,z=3,kind='Night'};cycle(6)
assert(not c.e.links[1] and h.e.notices==0)
h.e:death(1,"event");h.members[1]=nil;cycle(2)
assert(c.killed==0 and c.members[1])
fresh()
h.members[2]={x=107,y=2,z=3,kind='Night'};cycle(3)
h.e:death(1,"event");h.members[1]=nil;cycle(2)
assert(c.killed==0)
print("PASS no stale link on local key reuse or overlapping remote targets")

-- An early retirement should cancel the link even without sending a notice.
h,c=make(true),make(false);cycle(3)
assert(c.e.links[1] and c.e.links[1].count==3)
c.e:death(1,"call");c.members[1]={x=115,y=2,z=3,kind="Night"};cycle(1)
assert(not c.e.links[1] and h.e.notices==0)
h.e:death(1,"event");h.members[1]=nil;cycle(2);assert(c.killed==0)
fresh()
local seq=c.e.seq
assert(not c.e:receive({"j","D",c.e.epoch,"60","99","Night","10","20","30"}))
assert(c.e.seq==seq)
cycle(2);assert(c.e.seq==seq+2)
print("PASS early slot retirement, refused frame cannot advance guest clock")

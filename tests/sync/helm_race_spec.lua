local Boats=require('boats')
local now=10
local function create(host,driven)
  local v={pilot=driven,x=host and 0 or 4001,sendCount=0,ejected=0,steers=0,jumps=0}
  local a={
   now=function()return now end,
   state=function()
     if not v.absent then return {driven=v.pilot,x=v.x,y=0,z=0,w=0,vx=0,vy=0,turn=0} end
   end,
   lock=function(_,_,on)v.locked=on end,
   eject=function()v.ejected=v.ejected+1;if not v.reject then v.pilot=false;return true end;return false end,
   send=function(...)v.out={...};v.sendCount=v.sendCount+1 end,
   followControls=function(_,r)v.throttle=r and r.throttle or nil end,
   controls=function()return .25,0 end,
   steer=function()v.steers=v.steers+1 end,
   jump=function(_,x)v.x=x;v.jumps=v.jumps+1 end,
  }
  local c=Boats.new(a);c.host=host;c:add('boat',{})
  return c,v
end
local function duel(lag,refuse)
  local h,p=create(true,true)
  local g,q=create(false,true)
  q.reject=refuse
  local messages={}
  for i=0,125 do
    now=10+i*.04
    local m=messages[i]
    if m then
      if m[1] then g:receive(m[1]) end
      if m[2] then h:receive(m[2]) end
    end
    h:tick(now);g:tick(now)
    messages[i+lag]={p.out,q.out}
    p.out=nil;q.out=nil
  end
  return p,q
end
for _,delay in ipairs({2,12,24,26,32,40,65})do
  local p,q=duel(delay,false)
  assert(p.pilot and not q.pilot and q.ejected==1 and q.jumps<=3,delay)
end
local p,q=duel(2,true)
assert(q.pilot and q.jumps==0 and q.steers==0 and q.ejected<=10)
do
 local h,p=create(true,false)
 local g,q=create(false,true)
 for i=0,80 do
   now=70+i*.05
   if i==40 then p.pilot=true end
   h:tick(now);g:tick(now)
   if p.out then g:receive(p.out);p.out=nil end
   if q.out then h:receive(q.out);q.out=nil end
 end
 assert(not p.pilot and q.pilot and p.ejected==1,"earlier guest keeps the helm")
end
do
 local h,p=create(true,true)
 local g,q=create(false,false)
 now=90
 h:tick(now);g:receive(p.out);g:tick(now)
 assert(q.throttle==.25 and q.locked)
 q.absent=true;now=95;g:tick(now)
 assert(not q.locked and not q.throttle)
 g:remove('boat')
 assert(not q.locked and not q.throttle)
end

-- Removal must release an active seat even if no later polling occurs.
local c,v=create(false,false)
c:receive({"b","boat","2","0","0","0","0","0","0","2","0.31","0.1"})
c:tick(now)
assert(v.locked and v.throttle==.31)
c:remove("boat")
assert(not v.locked and not v.throttle)
print("PASS delayed helm conflicts, failed native exit and disappearing boat")

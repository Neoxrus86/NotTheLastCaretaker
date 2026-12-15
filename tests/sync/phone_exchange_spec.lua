-- Matching two independently ringing, locally identified handsets. No game
-- object calls or network sockets. The caller checks the handsets again.
local N=require("phone_exchange")
local checks=0
local function check(v,what)
  checks=checks+1
  assert(v,what)
end
local key="BP_Boat_Barge_C10LevelInstanceBP_Module_Boat_Phone_C_4"
local function endpoint(role,event)
  local h,c="17-550-38.1","42-700-8.1"
  return {n=N.new(),s={role=role,actorKey=key,localSession=role=="H" and h or c,
    peerSession=role=="H" and c or h,event=event,play=1,base="B00003e.15",status="ringing"},
    delivered={},queue={},attempts=0}
end
local function pair(step,dh,dc)
  local h,c=endpoint("H",13),endpoint("C",7)
  local d={h=h,c=c,time=0,step=step or .1,packets={}}
  h.to,h.delay=c,dh or .04
  c.to,c.delay=h,dc or .04
  function d:tick(t)
    local left={}
    for _,q in ipairs(t.queue) do
      if q.at<=self.time then
        t.n:receive(q.message,self.time)
        if self.repeatOnce then t.n:receive(q.message,self.time) end
      else left[#left+1]=q end
    end
    t.queue=left
    if not t.silent then
      if t.after then
        if self.time>=t.after then t.s.status="answered" end
      end
      local word,stamp=t.n:tick(t.s,self.time)
      t.stamp=stamp
      if word then
        local op=word:match("^t7\tN\t([A-Z])\t")
        check(op,"unexpected output format")
        if self.transform then word=self.transform(self,t,word,op) end
        if word then
          t.to.queue[#t.to.queue+1]={at=self.time+t.delay,message=word}
          self.packets[#self.packets+1]={src=t.s.role,op=op,message=word}
        end
      end
      local choice=t.n:take(stamp,t.s,self.time)
      if choice then
        t.attempts=t.attempts+1
        check(choice==2,"wrong next entry")
        check(t.n:take(stamp,t.s,self.time)==nil,"duplicate result")
      end
    end
  end
  function d:jump(delta)
    local ending=self.time+delta-.000001
    repeat
      self.time=self.time+self.step
      self:tick(self.h)
      self:tick(self.c)
    until self.time>=ending
  end
  function d:answer(t,readDelay)
    local result=t.n:answer(t.stamp,self.time)
    if result then t.s.status="pending";t.after=self.time+(readDelay or .36) end
    return result
  end
  return d,h,c
end
for _,step in ipairs({.04,.10,.13}) do
  for _,forward in ipairs({.04,.12,.26}) do
    for _,back in ipairs({.02,.13,.32}) do
      for _,reverse in ipairs({true,false}) do
        local d,h,c=pair(step,forward,back)
        if reverse then h,c=c,h end
        d.repeatOnce=true
        d:jump(4.1)
        check(h.stamp and c.stamp and d:answer(c,.74),"missing reciprocal pair")
        d:jump(7)
        check(h.attempts==1 and c.attempts==0,"missing single permission")
      end
    end
  end
end
for _,tag in ipairs({"input","both","hold","late","change","peer","mix","session","status","restart","split","mask","readback","stalled","stale"}) do
  local d,h,c=pair()
  d:jump(4)
  check(h.stamp and c.stamp,"unpaired")
  local ok=tag=="input" or d:answer(c,tag=="late" and 2.9 or .24)
  check(ok,"answer failed")
  if tag=="input" then c.s.status="answered"
  elseif tag=="both" then d:answer(h)
  elseif tag=="hold" then c.after=d.time+30
  elseif tag=="change" then h.s.event=90
  elseif tag=="mix" then c.s.play=3
  elseif tag=="peer" then h.s.peerSession="3-12-32.1"
  elseif tag=="session" then c.s.localSession="42-700-8.2"
  elseif tag=="restart" then c.n:reset()
  elseif tag=="split" then h.s.actorKey=key.."6"
  elseif tag=="status" then c.s.status="failed"
  elseif tag=="mask" then h.s.base="B00007e.15"
  elseif tag=="readback" then d:jump(.4);c.after=nil;c.s.status="pending"
  elseif tag=="stalled" then d.time=d.time+1
  elseif tag=="stale" then check(not c.n:answer(c.stamp,d.time),"second input accepted") end
  d:jump(7)
  check(h.attempts==0 and c.attempts==0,"refusal "..tag)
end
do
  local d,h,c=pair()
  c.silent=true;d:jump(21)
  c.queue={};c.silent=false;d:jump(4)
  check(h.stamp and c.stamp and d:answer(c),"late contact")
  d:jump(7)
  check(h.attempts==1 and c.attempts==0,"late answer")
end
print("Daily call comparisons "..checks)

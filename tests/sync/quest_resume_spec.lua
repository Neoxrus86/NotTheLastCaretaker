-- Replay a lost final step on two simulated worlds. Quest shape mirrors
-- DA_Quest_Location1_Test2. No UE calls, actual XP or inventory changes.
local Q=require("quests")
local k="DA_Quest_Location1_Test2"
local checks=0
local function check(ok,label)
  checks=checks+1
  assert(ok,label)
end
local function wrap(t)return {get=function()return t end}end
local function object(id)
  return {id=id,IsValid=function()return true end,GetAddress=function(self)return self.id end}
end
local function fixture(id)
  local s={status=4,tx={},ops={},logs={},link=1,world=id.."-2-3",allowed=true}
  local pc,q,x,a=object(id+1),object(id+2),object(id+3),object(id+4)
  s.x,s.q,s.pc,s.a=x,q,pc,a
  x.TasksArray={{bConsumeSource=false}}
  x.QuestLogics,x.OnStartCustomLogic,x.OnEndCustomLogic={},{},{}
  x.RewardExp,x.RewardEnhancerPoints,x.RewardLocations=0,0,{}
  x.Rewards={ForEach=function(_,fn)if s.items then fn() end end}
  x.bAutoCompleteWhenDone=true
  function x:GetFName()return {ToString=function()return k end}end
  q.Quests={ForEach=function(_,fn)fn(nil,wrap(x))end}
  function q:GetQuestStatus(c,t)assert(c==pc and t==x);return s.status end
  function q:GetQuestObject(c,t)
    assert(c==pc and t==x)
    if not s.hidden and (s.status==4 or s.status==5) then return a end
  end
  function a:IsValidTaskIndex(i)return i==0 end
  function a:IsTaskCompleted(i)assert(i==0);return s.done==true end
  function a:CanCompleteTasks(i)return s.allowed and i==0 end
  function q:CanCompleteTask(c,t,i)return i==0 and s.allowed end
  function q:BeginQuest()s.ops[#s.ops+1]="A";s.status=s.delayed and 1 or 4;return true end
  function q:CanAcceptQuest()return s.status==1 end
  function q:CompleteQuest()s.ops[#s.ops+1]="F";s.status=6;return true end
  function q:CompleteTask(c,t,i)
    s.ops[#s.ops+1]="T"..i
    assert(c==pc and t==x and i==0)
    if s.unconfirmed then error("result missing") end
    s.status,s.done=6,true
    return true
  end
  function s:session()return self.world.."."..self.link end
  s.e=Q.new(function(m)s.logs[#s.logs+1]=m end,function(l)s.tx[#s.tx+1]=l end,function()return s:session()end)
  local pre,post
  RegisterHook=function(_,b,f)pre,post=b,f;return 1,2 end
  assert(Q.hook(function()return s.e,s.pc end))
  function s:finish(at,mode)
    local old=os.clock
    os.clock=function()return at end
    if mode~="missing" then pre(wrap(q),wrap(pc),wrap(x),wrap(0)) end
    self.done,self.status=true,6
    if mode~="missing" then post(wrap(q),wrap(mode~="declined")) end
    os.clock=old
  end
  function s:tick(now)
    FindFirstOf=function()return q end
    self.e:tick(now,pc)
  end
  function s:deliver(other,now)
    for _,line in ipairs(self.tx) do assert(other.e:receive(line,now),line) end
    self.tx={}
  end
  function s:reset()
    self.tx={}
    self.link=self.link+1
    self.e:reset()
    self.e:snapshot()
  end
  return s
end
local function scenario(mode)
  local h,c=fixture(100),fixture(200)
  if mode=="reverse" then h,c=c,h end
  if mode=="trigger_begin" then h.status=1 end
  if mode=="async_begin" then c.status,c.delayed=1,true end
  if mode=="async_object" then c.hidden=true end
  if mode=="historical" then h.status=6 end
  h:tick(.1);c:tick(.1)
  if mode~="no_h" then h:deliver(c,.2) end
  if mode~="no_c" then c:deliver(h,.2) end
  h:tick(.4);c:tick(.4)
  if mode=="trigger_begin" then h:deliver(c,.5);c:tick(.7) end
  if mode=="cancelled" then c.status=8;c:tick(.8);c.status=4 end
  if mode=="new_h_actor" then h.a.id=1031 end
  local delay=0
  if mode=="async_begin" or mode=="async_object" then
    delay=4
    c:tick(1.5);c:tick(2.6)
    c.status,c.hidden=4,false -- visibility lags successful BeginQuest by 2.6 seconds
    c:tick(3);c:deliver(h,3.1);h:tick(3.4);c:tick(3.7)
    check(table.concat(c.ops)==(mode=="async_begin" and "A" or ""),"activation replayed")
    c.ops={}
  end
  if mode~="historical" then h:finish(.9+delay,mode) end
  h:tick(1.1+delay)
  -- All previously queued packets, in particular the final T and F, are lost.
  h:reset();c:reset()
  local t=mode=="expired" and 92 or 2+delay
  if mode=="new_c" then c.world="299-4-1" end
  if mode=="new_h" then h.world="199-4-1" end
  if mode=="same_link" then h.link=1 end
  if mode=="old_object" then c.a.id=441 end
  if mode=="old_pc" then c.pc.id=442 end
  if mode=="old_subsystem" then h.q.id=443 end
  if mode=="old_asset" then h.x.id=444 end
  if mode=="paid" then h.x.TasksArray[1].bConsumeSource=true end
  if mode=="unknown_cost" then c.x.TasksArray[1].bConsumeSource=nil end
  if mode=="reward" then h.x.RewardExp=100 end
  if mode=="points" then c.x.RewardEnhancerPoints=1 end
  if mode=="locations" then h.x.RewardLocations={2} end
  if mode=="items" then c.items=true end
  if mode=="logic" then h.x.QuestLogics={true} end
  if mode=="start" then c.x.OnStartCustomLogic={true} end
  if mode=="finish" then h.x.OnEndCustomLogic={true} end
  if mode=="incomplete" then c.x.Rewards=nil end
  if mode=="manual" then c.x.bAutoCompleteWhenDone=false end
  if mode=="two" then h.x.TasksArray[2]={bConsumeSource=false} end
  if mode=="failed" then c.unconfirmed=true end
  if mode=="later" then c.allowed=false end
  if mode=="not_active" then c.status=1 end
  h:tick(t);c:tick(t)
  check(#h.tx==0,"completion backfill "..mode)
  c:deliver(h,t+.1);h:tick(t+.3)
  if mode=="late_reward" then c.x.RewardExp=1 end
  if mode=="stale_request" then c:reset() end
  local when=t+(mode=="late" and 3.7 or .4)
  local response=h.tx[1]
  check(#h.tx<=1 and (not response or response:match("^z\tK\t")),"unexpected recovery packet "..mode)
  if response then
    local accepted=c.e:receive(response,when)
    check(accepted==(mode~="stale_request"),"stale packet "..mode)
    if accepted then c.e:receive(response,when) end
  end
  c:tick(when+.1)
  if mode=="later" then c.allowed=true;c:tick(when+1.2) end
  if mode=="failed" then
    c.e:receive("z\tT\t"..k.."\t0",t+.7)
    c.e:receive(response,t+.7);c:tick(t+1)
  end
  if mode=="repeat" then
    c.e:receive(response,t+.8);c:tick(t+1)
    c:reset();check(not c.e:receive(response,t+2),"reply crossed reset")
  end
  local good=mode=="ok" or mode=="repeat" or mode=="reverse" or mode=="later" or mode=="trigger_begin" or delay>0
  if mode=="ok" then print("quest after lost T/F host="..h.status.." client="..c.status.." native="..#c.ops) end
  check(table.concat(c.ops)==((good or mode=="failed") and "T0" or ""),"native operation "..mode)
  check((c.status==6)==good,"readback "..mode)
end
for _,mode in ipairs({"ok","reverse","repeat","later","trigger_begin","historical","expired","cancelled",
  "no_h","no_c","unknown_cost","paid","reward","points","locations","items","manual","two","logic","start",
  "finish","incomplete","new_c","new_h","same_link","old_object","old_pc","old_subsystem","old_asset",
  "late","missing","declined","failed","stale_request","late_reward","not_active","new_h_actor",
  "async_begin","async_object"})do scenario(mode)end
local s=fixture(300);s:tick(.1)
for _,raw in ipairs({"R\t"..k.."\t1-2-3.1\tbad","K\t"..k.."\t1-2-3.1\t1-2-3.2",
  "R\t"..k.."\t1-2-3\t-","R\t"..k.."\t"..string.rep("5",60).."-2-3.4\t-","K\t"..k.."\t-1\t-"})do
  check(not s.e:receive("z\t"..raw,.2),"malformed "..raw)
end
print("Quest reconnect checks "..checks)

-- Model a verified task that destroys its object during the call and a
-- peer which still has that object active. No state is inferred from the
-- final status alone. Run the delegates installed by the production code.
local Q=require("quests")
local key="DA_Quest_Short"
local function make(fault)
 local function obj(id)
   return {IsValid=function()return true end,GetAddress=function()return id end}
 end
 local function param(x)return {get=function()return x end}end
 local q,pc,x,a=obj(2),obj(3),obj(4),obj(5)
 x.TasksArray={{bConsumeSource=false}}
 function x:GetFName()return {ToString=function()return key end}end
 function a:IsValidTaskIndex(i)return i==0 end
 function a:IsTaskCompleted(i)return false end
 function a:CanCompleteTasks(i)return i==0 end
 q.Quests={ForEach=function(_,f)f(nil,param(x))end}
 local state=1
 function q:GetQuestStatus(c,t)assert(c==pc and t==x);return state end
 function q:GetQuestObject(c,t)assert(c==pc and t==x);return state==4 and a or nil end
 function q:CanAcceptQuest(c,t)assert(c==pc and t==x);return state==1 end
 function q:BeginQuest(c,t)assert(c==pc and t==x and state==1);state=4;return true end
 local tx={}
 local e=Q.new(function()end,function(line)tx[#tx+1]=line end)
 local b,f
 RegisterHook=function(path,u,v)
   assert(path=="/Script/Voyage.VoyageQuestSubsystem:CompleteTask")
   b,f=u,v;return 3,4
 end
 FindFirstOf=function()return q end
 local here=true
 assert(Q.hook(function() if here then return e,pc end end))
 local clock=os.clock
 local now=21
 os.clock=function()return now end
 e:tick(now,pc)
 now=now+.26
 assert(e:receive("z\tA\t"..key.."\t0",now))
 e:tick(now,pc)
 assert(state==4 and e.active[key])
 local function pre()
   local who=pc
   if fault=="foreign" then who=obj(89) end
   if fault=="consume" then x.TasksArray[1].bConsumeSource=true end
   if fault=="unknown" then x.TasksArray[1].bConsumeSource=nil end
   if fault=="loop" then e.applying=true end
   if fault=="gone" then here=false end
   if fault=="historical" then state=6 end
   local other=param(fault=="badsub" and obj(7) or q)
   b(other,param(who),param(x),param(fault=="index" and 1 or 0))
 end
 now=now+.04
 pre()
 if fault=="nested" then
   b(param(q),param(obj(71)),param(x),param(0))
   f(param(q),param(true))
 end
 if fault=="reset" then e:reset() end
 if fault~="still" then state=fault=="abandoned" and 8 or 6 end
 f(param(q),param(fault~="declined"))
 e.applying=false;here=true
 if fault=="stale" then now=now+2 end
 now=now+.27
 e:tick(now,pc)
 now=now+.32
 e:tick(now,pc)
 local n=0
 for _,l in ipairs(tx)do if l=="z\tT\t"..key.."\t0" then n=n+1 end end
 os.clock=clock
 return n
end
assert(make("valid")==1 and make("nested")==1)
for _,t in ipairs({"foreign","consume","unknown","loop","gone","historical","badsub","index","reset",
 "still","abandoned","declined","stale"})do assert(make(t)==0,t)end
print("PASS native step before first poll, removed actor, nesting and 13 rejection cases")

-- Native calls are simulated. Counters are invocations, not actual rewards.
local Q=require("quests")
local k="DA_Quest_FixtureReward"
local checked=0
local function check(v,label)
  checked=checked+1
  assert(v,label)
end
local function run(op,mode)
  local state=({A=1,T=4,F=5})[op]
  local calls,allowed,step,confirmed=0,false,false,false
  local function ok()return true end
  local x={IsValid=ok,TasksArray={{bConsumeSource=false}},RewardExp=120,RewardEnhancerPoints=2}
  function x:GetFName()return {ToString=function()return k end}end
  local pc={IsValid=ok}
  local a={IsValid=ok,IsValidTaskIndex=function(_,i)return i==0 end}
  function a:IsTaskCompleted()return state==5 or step end
  function a:CanCompleteTasks()return allowed end
  function a:IsAllQuestTaskCompleted()return allowed and state==5 end
  local q={IsValid=ok,Quests={ForEach=function(_,fn)fn(nil,{get=function()return x end})end}}
  function q:GetQuestStatus()return state end
  function q:GetQuestObject()return (state==4 or state==5) and a end
  function q:CanAcceptQuest()return allowed end
  function q:CanCompleteTask()return allowed end
  local function native(action)
    assert(action==op and allowed)
    calls=calls+1
    if mode=="throw" then error("native result inaccessible") end
    if mode=="false" then return false end
    if mode=="unknown" then return nil end
    return true -- deliberately no status update until readback
  end
  function q:CompleteQuest(c,t,show)assert(c==pc and t==x and show==false);return native("F")end
  function q:CompleteTask(c,t,i)assert(c==pc and t==x and i==0);return native("T")end
  function q:BeginQuest(c,t)assert(c==pc and t==x);return native("A")end
  FindFirstOf=function()return q end
  local e=Q.new(function()end,function()end)
  local function packet(i)return "z\t"..op.."\t"..k.."\t"..i end
  local function send(now)assert(e:receive(packet(now%2==0 and "000" or "0"),now)) end
  e:tick(.1,pc);send(1)
  for t=1,4 do e:tick(t,pc) end
  check(calls==0,"native guard before "..op)
  allowed=true
  if mode=="consume" then x.TasksArray[1].bConsumeSource=true end
  if mode=="noFlag" then x.TasksArray[1].bConsumeSource=nil end
  e:tick(5,pc)
  local denied=mode=="consume" or mode=="noFlag"
  check(calls==(denied and 0 or 1),"guard retry "..op..mode)
  for t=6,19 do
    if t==12 then e:reset();e:snapshot() end
    if t==8 or t==12 or t==16 then send(t) end
    e:tick(t,pc)
  end
  if not denied and mode=="delayed" then
    if op=="A" then state=4 elseif op=="T" then step=true else state=6 end
    confirmed=true
  end
  send(20);e:tick(20,pc)
  print(("quest duplicate %-1s %-8s native=%d readback=%s"):format(op,mode,calls,tostring(confirmed)))
  return calls==(denied and 0 or 1)
end
local failed={}
for _,op in ipairs({"F","T","A"})do
  for _,mode in ipairs({"throw","unknown","false","delayed"})do
    if not run(op,mode) then failed[#failed+1]=op.."/"..mode end
  end
end
check(run("T","consume"),"paid")
check(run("T","noFlag"),"unknown cost")
check(#failed==0,"native reissued "..table.concat(failed,","))
print("Quest guard checks "..checked)

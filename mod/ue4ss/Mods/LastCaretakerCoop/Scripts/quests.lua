-- Monotone cooperative quest milestones. Each PC keeps its own map, rewards and tracking.
-- z A name index | z T name index | z F name 0. No asset paths or quest state blobs from a peer.
local Q={}
Q.__index=Q
local function valid(o) return o and o:IsValid() end
local function safe(f,...) local good,a,b=pcall(f,...); if good then return a,b end end
local function eligible(k) return type(k)=="string" and #k<129 and k:match("^DA_Quest_[%w_]+$") end
local function catalog(self)
  local q=FindFirstOf("VoyageQuestSubsystem")
  if not valid(q) then return false end
  local by,order={},{}
  q.Quests:ForEach(function(_,v)
    local a=v:get()
    if valid(a) then
      local k=a:GetFName():ToString()
      if eligible(k) then
        if by[k]~=nil then by[k]=false
        elseif #order<2048 then by[k]=a;order[#order+1]=k end
      end
    end
  end)
  if #order<1 then return false end
  table.sort(order)
  self.q,self.list,self.assets,self.idx=q,order,by,1
  self.log("quests catalog="..#order)
  return true
end
function Q.new(log,send)
  local q=setmetatable({log=log,send=send},Q)
  q:reset()
  return q
end
function Q:reset()
  self.q,self.assets,self.list,self.pending,self.sent,self.active,self.seen=nil,{},{},{},{},{},{}
  self.todo,self.tasks={},{}
  self.due,self.catalogDue,self.n,self.wait,self.idx=0,0,0,0,1
end
function Q:snapshot()self.sent={} end
function Q:receive(line,now)
  if #line>160 then return false end
  local op,k,is=line:match("^z\t([ATF])\t([%w_]+)\t(%d+)$")
  if not op or not eligible(k) or #is>3 then return false end
  local i=tonumber(is)
  if i>254 or (op~="T" and i~=0) or (self.q and not self.assets[k]) then return false end
  local key=k..":"..op..":"..i
  if self.pending[key] then return true end
  if self.n>=128 then return false end
  self.pending[key]={key=key,op=op,k=k,i=i,untilAt=now+40,due=now}
  self.todo[#self.todo+1]=key
  self.n=self.n+1
  return true
end
local function emit(self,op,k,i,now)
  local key=k..":"..op..":"..i
  if (self.sent[key] or 0)>now then return end
  self.sent[key]=now+18
  self.send("z\t"..op.."\t"..k.."\t"..i)
end
local function observe(self,pc,k,now)
  local q,x=self.q,self.assets[k]
  if not valid(x) then return end
  local s=q:GetQuestStatus(pc,x)
  local before=self.seen[k]; self.seen[k]=s
  if s==4 or s==5 then
    if before==6 then self.tasks[k]=nil end
    if not self.active[k] then self.log("quests active "..k.." state="..s) end
    self.active[k]=true
    emit(self,"A",k,0,now)
    local a=q:GetQuestObject(pc,x)
    if valid(a) then
      for i=0,math.min(254,#x.TasksArray-1) do
        if a:IsValidTaskIndex(i) and a:IsTaskCompleted(i) then
          self.tasks[k]=self.tasks[k] or {}
          self.tasks[k][i]=true
          emit(self,"T",k,i,now)
        end
      end
    end
  elseif s==6 and self.active[k] then
    -- Only a transition from an observed active mission can be shared.
    if before~=6 then
      self.log("quests finished "..k)
      self.active[k]=now+90
      safe(function()
        local a=q:GetQuestObject(pc,x)
        if not valid(a) then return end
        for i=0,math.min(254,#x.TasksArray-1) do
          if a:IsValidTaskIndex(i) and a:IsTaskCompleted(i) then
            self.tasks[k]=self.tasks[k] or {};self.tasks[k][i]=true
          end
        end
      end)
    end
    if type(self.active[k])=="number" and now>self.active[k] then
      self.active[k],self.tasks[k]=nil,nil
      return
    end
    emit(self,"A",k,0,now)
    for i in pairs(self.tasks[k] or {}) do emit(self,"T",k,i,now) end
    emit(self,"F",k,0,now)
  else self.active[k],self.tasks[k]=nil,nil end
end
local function apply(self,pc,e,now)
  local q,x=self.q,self.assets[e.k]
  if not valid(x) then return false end
  local s=q:GetQuestStatus(pc,x)
  if s==6 or s==7 or s==8 then return true end
  if e.op=="A" then
    if s==3 or s==4 or s==5 then return true end
    if s~=1 or not q:CanAcceptQuest(pc,x,true) then return false end
    -- Never force-start unavailable or aborted quests or ask for their rewards.
    if not q:BeginQuest(pc,x) then return false end
  elseif e.op=="T" then
    if s~=4 then return s==5 end
    local a=q:GetQuestObject(pc,x)
    if not valid(a) or e.i>=#x.TasksArray or not a:IsValidTaskIndex(e.i) then return false end
    if a:IsTaskCompleted(e.i) then return true end
    local task=x.TasksArray[e.i+1]
    if not task or task.bConsumeSource~=false then return false end
    if not q:CanCompleteTask(pc,x,e.i) or not a:CanCompleteTasks(e.i) then return false end
    if not q:CompleteTask(pc,x,e.i) then return false end
  else
    if s~=5 then return false end
    local a=q:GetQuestObject(pc,x)
    if not valid(a) or not a:IsAllQuestTaskCompleted() or not q:CompleteQuest(pc,x,false) then return false end
  end
  self.sent[e.key]=now+18
  self.log("quests applied "..e.key)
  return true
end
function Q:tick(now,pc)
  if now<self.due or not valid(pc) then return end
  self.due=now+0.25
  if not valid(self.q) then
    if now<self.catalogDue then return end
    self.catalogDue=now+5
    if not safe(catalog,self) then return end
  end
  -- Check active entries frequently. Bound work on the long catalogue.
  for k in pairs(self.active) do safe(observe,self,pc,k,now) end
  for i=1,math.min(12,#self.list) do
    local k=self.list[self.idx];self.idx=self.idx%#self.list+1
    if before==6 then self.tasks[k]=nil end
    if not self.active[k] then safe(observe,self,pc,k,now) end
  end
  local budget=4
  for _=1,math.min(16,#self.todo) do
    local key=table.remove(self.todo,1)
    local e=self.pending[key]
    if e.due<=now then
      budget=budget-1;e.due=now+1
      local expired=now>=e.untilAt
      if expired or safe(apply,self,pc,e,now) then
        if expired then self.log("quests unresolved "..key) end
        self.pending[key]=nil;self.n=self.n-1
      end
    end
    if self.pending[key] then self.todo[#self.todo+1]=key end
    if budget<=0 then break end
  end
end
return Q

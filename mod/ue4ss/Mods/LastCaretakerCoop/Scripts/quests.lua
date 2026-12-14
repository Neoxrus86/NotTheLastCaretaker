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
  self.todo,self.tasks,self.observedAt,self.marks={},{},{},{}
  self.applying=false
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
-- Some quests finish in the same game tick as the last step. Their quest
-- object has already gone away at the next poll. Save the exact step only
-- if the native call succeeded, and re-check the owner and state on tick.
-- Never hold a UE4SS parameter wrapper beyond the callback.
local function addr(x)
  if valid(x) then
    local n=x:GetAddress()
    if type(n)=="number" and n>0 then return n end
  end
end
local function capture(current,ctx,owner,quest,index)
  local self,pc=current()
  if not self or self.applying or not valid(pc) or not valid(self.q) or #self.marks>=64 then return end
  local q,p,x,i=ctx:get(),owner:get(),quest:get(),index:get()
  local id,a,b=addr(q),addr(p),addr(x)
  if not id or id~=addr(self.q) or not a or a~=addr(pc) or not b or
      type(i)~="number" or i%1~=0 or i<0 or i>254 then return end
  local k=x:GetFName():ToString()
  if not eligible(k) or addr(self.assets[k])~=b or i>=#x.TasksArray or x.TasksArray[i+1].bConsumeSource~=false then return end
  if q:GetQuestStatus(pc,x)~=4 then return end
  local o=q:GetQuestObject(pc,x)
  if not valid(o) or not o:IsValidTaskIndex(i) or o:IsTaskCompleted(i) then return end
  return {scope=self.marks,controller=a,id=id,asset=b,k=k,i=i,at=os.clock()}
end
local function record(current,entry,ctx,result)
  local self,pc=current()
  if not self or self.applying or self.marks~=entry.scope or #self.marks>=64 or
     result:get()~=true or addr(ctx:get())~=entry.id or addr(pc)~=entry.controller then return end
  entry.scope=nil
  self.marks[#self.marks+1]=entry
end
function Q.hook(current)
  local stack,depth={},0
  local function pre(...)
    depth=depth+1
    if depth<=8 then stack[depth]=safe(capture,current,...) or false end
  end
  local function post(ctx,result)
    if depth<=0 then return end
    local entry=stack[depth]
    stack[depth]=nil
    depth=depth-1
    if entry then safe(record,current,entry,ctx,result) end
  end
  local ok,b,c=pcall(RegisterHook,"/Script/Voyage.VoyageQuestSubsystem:CompleteTask",pre,post)
  return ok and type(b)=="number" and b>0 and type(c)=="number" and c>0
end
local function confirm(self,pc,m,now)
  if now<m.at or now-m.at>1.5 or addr(pc)~=m.controller or addr(self.q)~=m.id then return end
  local k,i=m.k,m.i
  local q,x=self.q,self.assets[k]
  if addr(x)~=m.asset or i>=#x.TasksArray or x.TasksArray[i+1].bConsumeSource~=false then return end
  local s=q:GetQuestStatus(pc,x)
  if s==4 or s==5 then
    local a=q:GetQuestObject(pc,x)
    if not valid(a) or not a:IsValidTaskIndex(i) or not a:IsTaskCompleted(i) then return end
  elseif s~=6 then return end
  if self.seen[k]==6 then self.tasks[k]=nil end
  self.seen[k],self.active[k],self.observedAt[k]=4,true,now
  self.tasks[k]=self.tasks[k] or {}
  self.tasks[k][i]=true
  self.log("quests verified native task "..k.." index="..i.." status="..s)
end
local function observe(self,pc,k,now)
  local q,x=self.q,self.assets[k]
  if not valid(x) then return end
  local s=q:GetQuestStatus(pc,x)
  local before,prevAt=self.seen[k],self.observedAt[k]
  self.seen[k],self.observedAt[k]=s,now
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
  elseif s==6 and not self.active[k] and before==1 and prevAt and now>=prevAt and now-prevAt<=12 then
    -- Instant quests can go from available to finished between two polls.
    -- Repeat only the request to start. The receiving game still has to
    -- accept it and decide whether it completes. Never backfill old saves.
    emit(self,"A",k,0,now)
    self.log("quests instant "..k)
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
    if s==4 or s==5 then
      if not self.active[e.k] then safe(observe,self,pc,e.k,now) end
      return true
    end
    if s==3 then return true end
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
  if e.op=="A" then safe(observe,self,pc,e.k,now) end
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
  if #self.marks>0 then
    local q=self.marks
    self.marks={}
    for _,m in ipairs(q) do safe(confirm,self,pc,m,now) end
  end
  -- Check active entries frequently. Bound work on the long catalogue.
  for k in pairs(self.active) do safe(observe,self,pc,k,now) end
  for i=1,math.min(12,#self.list) do
    local k=self.list[self.idx];self.idx=self.idx%#self.list+1
    if not self.active[k] then safe(observe,self,pc,k,now) end
  end
  local budget=4
  for _=1,math.min(16,#self.todo) do
    local key=table.remove(self.todo,1)
    local e=self.pending[key]
    if e.due<=now then
      budget=budget-1;e.due=now+1
      local expired=now>=e.untilAt
      self.applying=true
      local done=expired or safe(apply,self,pc,e,now)
      self.applying=false
      if done then
        if expired then self.log("quests unresolved "..key) end
        self.pending[key]=nil;self.n=self.n-1
      end
    end
    if self.pending[key] then self.todo[#self.todo+1]=key end
    if budget<=0 then break end
  end
end
return Q

-- Monotone cooperative quest milestones. Each PC keeps its own map, rewards and tracking.
-- z A name index | z T name index | z F name 0. No asset paths or quest state blobs from a peer.
local D=require("coop_diag")
local Q={}
local opCode={A=1,T=2,F=3,R=4,K=5}
local function status(s)
  if type(s)=="number" and s>=0 and s<=255 and s%1==0 then return s end
  return -1
end
-- Aggregate periodic announcements. Report the first opcode/index in
-- each direction only for a known local asset. Unknown peer names are skipped.
local traces=setmetatable({},{__mode="k"})
local function wire(self,sending,op,k,i)
  if sending then
    D.add("quest","tx")
    if op=="A" then D.add("quest","tx_a") elseif op=="T" then D.add("quest","tx_t")
    elseif op=="F" then D.add("quest","tx_f") elseif op=="R" then D.add("quest","tx_r")
    else D.add("quest","tx_k") end
  else
    D.add("quest","rx")
    if op=="A" then D.add("quest","rx_a") elseif op=="T" then D.add("quest","rx_t")
    elseif op=="F" then D.add("quest","rx_f") elseif op=="R" then D.add("quest","rx_r")
    else D.add("quest","rx_k") end
  end
  if not self.assets[k] then D.add("quest","before_catalog");return end
  local t=traces[self]
  if not t or t.count>=512 then return end
  local key=(sending and "s" or "r")..op..":"..i..":"..k
  if t[key] then return end
  t.count,t[key]=t.count+1,true
  D.event("quest","wire",sending and 1 or 2,opCode[op],D.ref(k),i)
end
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
  D.event("quest","catalog",#order)
  self.log("quests catalog="..#order)
  return true
end
function Q.new(log,send,session)
  local q=setmetatable({log=log,send=send,issued={},session=session,paired={}},Q)
  q:reset()
  return q
end
function Q:reset()
  traces[self]={count=0}
  self.ask={}
  self.q,self.assets,self.list,self.pending,self.sent,self.active,self.seen=nil,{},{},{},{},{},{}
  self.todo,self.tasks,self.observedAt,self.marks={},{},{},{}
  self.applying=false
  self.due,self.catalogDue,self.n,self.wait,self.idx=0,0,0,0,1
end
function Q:snapshot()self.sent={} end
local function owner(s)
  if type(s)=="string" and #s<=52 then return s:match("^(%d+%-%d+%-%d+)%.%d+$") end
end
function Q:receive(line,now)
  if #line>240 then return false end
  local op,k,is=line:match("^z\t([ATF])\t([%w_]+)\t(%d+)$")
  local from,to
  if not op and self.session then
    op,k,from,to=line:match("^z\t([RK])\t([%w_]+)\t([%d%.%-]+)\t([%d%.%-]+)$")
    if not owner(from) or (op=="R" and to~="-") or
       (op=="K" and (not owner(to) or to~=self.session() or not self.ask[k])) then return false end
    is="0"
  end
  if not op or not eligible(k) or #is>3 then return false end
  local i=tonumber(is)
  if i>254 or (op~="T" and i~=0) or (self.q and not self.assets[k]) then return false end
  local key=k..":"..op..":"..i
  if self.pending[key] then D.add("quest","pending_duplicate");return true end
  if self.n>=128 then D.add("quest","pending_full");return false end
  local ttl=op=="R" and 6 or op=="K" and 3 or 40
  self.pending[key]={key=key,op=op,k=k,i=i,untilAt=now+ttl,due=now,from=from,to=to}
  self.todo[#self.todo+1]=key
  self.n=self.n+1
  D.sample("quest","pending",self.n)
  wire(self,false,op,k,i)
  return true
end
local function emit(self,op,k,i,now)
  local key=k..":"..op..":"..i
  if (self.sent[key] or 0)>now then return end
  self.sent[key]=now+18
  self.send("z\t"..op.."\t"..k.."\t"..i)
  wire(self,true,op,k,i)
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
-- Optional reconnect exchange, separate from ordinary A/T/F. Both worlds
-- must have observed the same free, unfinished, automatic single step.
-- R advertises an active object, K answers a fresh R with that exact step.
-- Missing properties or UE access errors disable recovery for this quest.
local function free(x)
  if #x.TasksArray~=1 or x.TasksArray[1].bConsumeSource~=false or x.bAutoCompleteWhenDone~=true
    or x.RewardExp~=0 or x.RewardEnhancerPoints~=0 or #x.RewardLocations~=0
    or #x.QuestLogics~=0 or #x.OnStartCustomLogic~=0 or #x.OnEndCustomLogic~=0 then return false end
  local empty=true
  x.Rewards:ForEach(function()empty=false end)
  return empty
end
local function open(a)
  return addr(a) and a:IsValidTaskIndex(0) and a:IsTaskCompleted(0)==false
end
local function ask(self,k,x,a,now)
  local token=self.session()
  if not owner(token) or not free(x) or not open(a) then return end
  self.ask[k]={token=token,at=now,object=addr(a)}
  self.send("z\tR\t"..k.."\t"..token.."\t-")
  wire(self,true,"R",k,0)
end
local function matches(self,p,pc,x)
  return p and p.pc==addr(pc) and p.q==addr(self.q) and p.x==addr(x)
end
local function resume(self,pc,x,s,e,now)
  local me=self.session()
  if not owner(me) or owner(me)==owner(e.from) or not free(x) then return end
  local p=self.paired[e.k]
  if e.op=="R" and s==4 then
    local a=self.q:GetQuestObject(pc,x)
    if open(a) and addr(pc) and addr(x) and addr(self.q) then
      if not p then D.event("quest","reconnect",1,D.ref(e.k)) end
      self.paired[e.k]={pc=addr(pc),q=addr(self.q),x=addr(x),object=addr(a),at=now,me=me,peer=e.from}
    end
    return
  end
  if not matches(self,p,pc,x) or owner(me)~=owner(p.me) or owner(e.from)~=owner(p.peer)
    or me==p.me or e.from==p.peer or now<p.at or now-p.at>120 then return end
  if e.op=="R" then
    if s==6 and p.done and now>=p.done and now-p.done<=90 and (not p.reply or now-p.reply>=3) then
      p.reply=now
      self.send("z\tK\t"..e.k.."\t"..me.."\t"..e.from)
      wire(self,true,"K",e.k,0)
      D.event("quest","reconnect",3,D.ref(e.k))
      self.log("quests offered verified free step "..e.k)
    end
    return
  end
  local ask=self.ask[e.k]
  if s~=4 or p.done or not ask or ask.token~=me or e.to~=me or now<ask.at or now-ask.at>3 then return end
  local a=self.q:GetQuestObject(pc,x)
  return open(a) and addr(a)==ask.object and addr(a)==p.object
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
  return {scope=self.marks,controller=a,id=id,asset=b,k=k,i=i,at=os.clock(),object=safe(addr,o)}
end
local function record(current,entry,ctx,result)
  local self,pc=current()
  if not self or self.applying or self.marks~=entry.scope or #self.marks>=64 or
     result:get()~=true or addr(ctx:get())~=entry.id or addr(pc)~=entry.controller then return end
  entry.scope=nil
  self.marks[#self.marks+1]=entry
  D.event("quest","native",1,D.ref(entry.k),entry.i)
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
  local installed=ok and type(b)=="number" and b>0 and type(c)=="number" and c>0
  D.event("quest","observer",installed and 1 or 0)
  return installed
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
  local pair=self.paired[k]
  if pair and i==0 and pair.object==m.object and pair.at<=m.at then pair.verified=m.at end
  D.event("quest","native",2,D.ref(k),i,status(s))
  self.log("quests verified native task "..k.." index="..i.." status="..s)
end
local function observe(self,pc,k,now)
  local q,x=self.q,self.assets[k]
  if not valid(x) then return end
  local s=q:GetQuestStatus(pc,x)
  local before,prevAt=self.seen[k],self.observedAt[k]
  if before~=s and (self.active[k] or s==4 or s==5 or before==1 and s==6) then
    D.event("quest","state",D.ref(k),status(before),status(s))
  end
  self.seen[k],self.observedAt[k]=s,now
  local pair=self.paired[k]
  if pair and (s~=4 and s~=5 and s~=6 or s==4 and pair.done or now<pair.at or now-pair.at>120) then
    pair=nil;self.paired[k]=nil
  end
  if s==4 or s==5 then
    if before==6 then self.tasks[k]=nil end
    if not self.active[k] then self.log("quests active "..k.." state="..s) end
    self.active[k]=true
    emit(self,"A",k,0,now)
    local a=q:GetQuestObject(pc,x)
    if pair and safe(addr,a)~=pair.object then self.paired[k]=nil end
    if s==4 and self.session and valid(a) and (self.sent[k..":R:0"] or 0)<=now then
      self.sent[k..":R:0"]=now+18
      safe(ask,self,k,x,a,now)
    end
    if valid(a) then
      for i=0,math.min(254,#x.TasksArray-1) do
        if a:IsValidTaskIndex(i) and a:IsTaskCompleted(i) then
          self.tasks[k]=self.tasks[k] or {}
          if not self.tasks[k][i] then D.event("quest","step",D.ref(k),i,status(s)) end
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
    D.event("quest","instant",D.ref(k))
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
      if pair and pair.verified and self.tasks[k] and self.tasks[k][0] and now-pair.at<=30
        and safe(matches,self,pair,pc,x) and pair.me==self.session() and safe(free,x) then
        pair.done=now
        D.event("quest","reconnect",2,D.ref(k))
      end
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
-- Native effects can precede the Lua result or the next status read. Retry
-- preconditions only. Keep this fence on reconnect, discard on world reload.
local function issue(self,key,fn)
  if self.issued[key] then D.add("quest","spent");return false end
  self.issued[key]=true
  local k,op,i=key:match("^([%w_]+):([ATF]):(%d+)$")
  local ref=k and self.assets[k] and D.ref(k) or 0
  D.event("quest","invoke",opCode[op] or 0,ref,tonumber(i) or -1,0)
  local ok,result=pcall(fn)
  D.event("quest","invoke",opCode[op] or 0,ref,tonumber(i) or -1,not ok and 1 or result==true and 2 or 3)
  if not ok or result~=true then
    self.log("quests unconfirmed "..key..", check in game")
    return false
  end
  return true
end
local function apply(self,pc,e,now)
  local q,x=self.q,self.assets[e.k]
  if not valid(x) then D.add("quest","asset_missing");return false end
  local s=q:GetQuestStatus(pc,x)
  local op,key=e.op,e.key
  if e.from then
    -- A may have succeeded several seconds before status 4 or the quest
    -- object is visible. R retries only readiness reads on this connection.
    if op=="R" and (s==1 or s==2 or s==3 or s==4 and not valid(q:GetQuestObject(pc,x))) then return false end
    if not resume(self,pc,x,s,e,now) then return true end
    D.event("quest","reconnect",4,D.ref(e.k))
    op,key="T",e.k..":T:0"
  end
  if s==6 or s==7 or s==8 then D.add("quest","terminal");return true end
  if op=="A" then
    if s==4 or s==5 then
      if not self.active[e.k] then safe(observe,self,pc,e.k,now) end
      return true
    end
    if s==3 then return true end
    if s~=1 or not q:CanAcceptQuest(pc,x,true) then D.add("quest","accept_wait");return false end
    -- Never force-start unavailable or aborted quests or ask for their rewards.
    if not issue(self,key,function()return q:BeginQuest(pc,x)end) then return true end
  elseif op=="T" then
    if s~=4 then D.add("quest","task_state");return s==5 end
    local a=q:GetQuestObject(pc,x)
    if not valid(a) or e.i>=#x.TasksArray or not a:IsValidTaskIndex(e.i) then D.add("quest","task_missing");return false end
    if a:IsTaskCompleted(e.i) then D.add("quest","task_already_done");return true end
    local task=x.TasksArray[e.i+1]
    if not task or task.bConsumeSource~=false then D.add("quest","task_cost");return false end
    if not q:CanCompleteTask(pc,x,e.i) or not a:CanCompleteTasks(e.i) then D.add("quest","task_wait");return false end
    if not issue(self,key,function()return q:CompleteTask(pc,x,e.i)end) then return true end
  else
    if s~=5 then D.add("quest","finish_state");return false end
    local a=q:GetQuestObject(pc,x)
    if not valid(a) or not a:IsAllQuestTaskCompleted() then D.add("quest","finish_wait");return false end
    if not issue(self,key,function()return q:CompleteQuest(pc,x,false)end) then return true end
  end
  self.sent[key]=now+18
  if op=="A" then safe(observe,self,pc,e.k,now) end
  self.log("quests applied "..key..(e.from and " on reconnect" or ""))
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
        if expired then
          D.event("quest","expired",opCode[e.op],self.assets[e.k] and D.ref(e.k) or 0,e.i)
          self.log("quests unresolved "..key)
        end
        self.pending[key]=nil;self.n=self.n-1
      end
    end
    if self.pending[key] then self.todo[#self.todo+1]=key end
    if budget<=0 then break end
  end
end
return Q

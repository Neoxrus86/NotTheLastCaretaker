-- Own only the named overlap timer of a verified guest machine. The
-- manager never starts or clears timers, and cannot borrow a paused one.
local D=require("coop_diag")
local T={}
T.__index=T
local FN="CheckOverlaps"
local function gate(reg,code,x)
  D.event("recycle","gate",type(reg)=="table" and D.ref(reg.mover) or 0,code,
    x.confirmed and 1 or 0,x.attempt and 1 or 0)
end
local function same(x)
  local a=x.actor
  return a and a:IsValid() and a:GetAddress()==x.addr and not a:IsActorBeingDestroyed()
    and a:GetClass():GetFName():ToString()=="BP_Module_Recycler_C"
    and a:GetWorld():IsValid() and a:GetWorld():GetAddress()==x.world
end
local function active(k,a)
  if not k:K2_TimerExists(a,FN) or not k:K2_IsTimerActive(a,FN) or k:K2_IsTimerPaused(a,FN) then return end
  local t=k:K2_GetTimerRemainingTime(a,FN)
  if type(t)=="number" and t>=0 and t<.25 then return t end
end
local function paused(x)
  if not x or not x.attempt or not same(x) or not x.k:IsValid() then return false end
  return x.k:K2_TimerExists(x.actor,FN) and x.k:K2_IsTimerPaused(x.actor,FN)
end
local function resume(x)
  if not x.attempt or not same(x) then return true end
  local k,a=x.k,x.actor
  if not k:IsValid() then return false end
  if not k:K2_TimerExists(a,FN) then return true end
  if k:K2_IsTimerPaused(a,FN) then
    -- A different timer may have replaced ours under the same name.
    if x.frozen and math.abs(k:K2_GetTimerRemainingTime(a,FN)-x.frozen)>.001 then return true end
    k:K2_UnPauseTimer(a,FN)
  end
  return k:K2_IsTimerActive(a,FN) and not k:K2_IsTimerPaused(a,FN)
end
function T.new(log,clock,lookup,schedule)
  return setmetatable({log=log,clock=clock,lookup=lookup,schedule=schedule,held={}},T)
end
function T:release(reg)
  local x=self.held[reg]
  if not x then return true end
  x.retiring=true
  local ok,done=pcall(resume,x)
  if ok and done then
    self.held[reg]=nil
    if x.attempt or x.warn then gate(reg,2,x) end
    if x.confirmed then self.log("recycler7 guest intake watch released") end
    return true
  end
  if not x.warn then x.warn=true;gate(reg,3,x);self.log("recycler7 guest intake restore pending") end
  return false
end
function T:reset()
  for reg in pairs(self.held) do self:release(reg) end
end
local function watch(self)
  local now=self.clock()
  for reg,x in pairs(self.held) do
    if not x.retiring and (now<x.beat or now>x.beat+1) then gate(reg,4,x) end
    if x.retiring or now<x.beat or now>x.beat+1 then self:release(reg) end
  end
  if not next(self.held) then self.running=nil;return true end
  return false
end
local function launch(self)
  if self.running then return true end
  if type(self.schedule)~="function" then return false end
  self.running=true
  local success,handle=pcall(self.schedule,250,function()
    local ok,done=pcall(watch,self)
    if not ok then D.add("recycle","gate_error");pcall(self.reset,self);return false end
    return done
  end)
  if not success or handle==false then self.running=nil;return false end
  return true
end
local function pause(self,reg,a,now)
  local k=self.lookup("/Script/Engine.Default__KismetSystemLibrary")
  local x={k=k,actor=a,addr=a:GetAddress(),world=a:GetWorld():GetAddress(),beat=now}
  if not same(x) or not k or not k:IsValid() or not active(k,a) then return end
  self.held[reg]=x
  if not launch(self) then return end
  x.frozen=active(k,a)
  if not x.frozen then return end
  -- Store ownership before a native call which might raise after changing
  -- the timer. The independent watchdog can finish a failed restoration.
  x.attempt=true
  k:K2_PauseTimer(a,FN)
  if not paused(x) then return end
  local frozen=k:K2_GetTimerRemainingTime(a,FN)
  if type(frozen)~="number" or frozen<0 or frozen>=.25 then return end
  x.frozen=frozen
  x.confirmed=true
  gate(reg,1,x)
  self.log("recycler7 guest CheckOverlaps paused")
  return true
end
function T:owns(reg,a)
  local x=self.held[reg]
  return x and x.confirmed and not x.retiring and rawequal(a,x.actor) and paused(x)
    and math.abs(x.k:K2_GetTimerRemainingTime(a,FN)-x.frozen)<=.001
end
function T:keep(reg,a,now)
  if not a then self:release(reg);return end
  if self.held[reg] then
    local ok,ours=pcall(self.owns,self,reg,a)
    if ok and ours then self.held[reg].beat=now;return true end
    local x=self.held[reg]
    if x and x.confirmed and not x.retiring then gate(reg,5,x) end
    if not self:release(reg) or not ok then return end
  end
  local good,owned=pcall(pause,self,reg,a,now)
  if not good then D.add("recycle","gate_error") end
  if not good or not owned then self:release(reg);return end
  return true
end
return T

local Timer=require("recycler_timer")
local function probe(mode)
  local a,w,k={},{},{}
  local time=0
  local held=mode=="already-paused"
  local attempts,releases=0,0
  local actor="BP_Module_Recycler_C"
  local seconds=.078
  local watcher,logs=nil,{}
  local reg={}
  function a:IsValid()return not self.gone end
  function a:GetAddress()return 913 end
  function a:IsActorBeingDestroyed()return false end
  function a:GetClass()return self end
  function a:GetFName()return self end
  function a:ToString()return actor end
  function a:GetWorld()return w end
  function w:IsValid()return true end
  function w:GetAddress()return 97 end
  function k:IsValid()return true end
  function k:K2_TimerExists(o,fn)
    assert(o==a and fn=="CheckOverlaps")
    return mode~="missing"
  end
  function k:K2_IsTimerActive()return not held and mode~="inactive" end
  function k:K2_IsTimerPaused()return held end
  function k:K2_GetTimerRemainingTime()return mode=="wrong-rate" and 200 or seconds end
  function k:K2_PauseTimer(o,fn)
    assert(o==a and fn=="CheckOverlaps" and not held)
    attempts=attempts+1
    if mode=="refused" then return end
    held=true
    if mode=="native-error" or mode=="double-error" then error("after native mutation") end
  end
  function k:K2_UnPauseTimer(o,fn)
    assert(o==a and fn=="CheckOverlaps" and held)
    releases=releases+1
    if (mode=="restore-error" or mode=="double-error") and releases==1 then error("transient") end
    held=false
    if mode=="unpaused-error" then error("after native restoration") end
  end
  local timer=Timer.new(function(s)logs[#logs+1]=s end,function()return time end,function(path)
    assert(path=="/Script/Engine.Default__KismetSystemLibrary")
    return k
  end,function(ms,fn)
    if mode=="no-watchdog" then error("unavailable") end
    if mode=="refused-watchdog" then return false end
    assert(ms==250)
    watcher=fn
  end)
  if mode=="missing" or mode=="inactive" or mode=="already-paused" or mode=="wrong-rate"
      or mode=="no-watchdog" or mode=="refused-watchdog" then
    assert(not timer:keep(reg,a,time) and not timer:owns(reg,a))
    timer:reset()
    assert(attempts==0 and releases==0 and held==(mode=="already-paused"))
    return
  end
  if mode=="double-error" then
    assert(not timer:keep(reg,a,time) and held and releases==1 and not timer:owns(reg,a))
    assert(watcher() and not held and releases==2 and not next(timer.held))
    return
  end
  if mode=="native-error" or mode=="refused" then
    assert(not timer:keep(reg,a,time) and not held)
    assert(attempts==1 and releases==(mode=="refused" and 0 or 1))
    assert(watcher())
    return
  end
  assert(timer:keep(reg,a,time) and timer:owns(reg,a) and held)
  for _=1,100 do
    time=time+.25
    assert(not watcher() and timer:keep(reg,a,time))
  end
  assert(attempts==1 and releases==0 and held)
  if mode=="watchdog" then time=time+1.25;assert(watcher())
  elseif mode=="disconnect" then timer:keep(reg,nil,time)
  elseif mode=="restore-error" then assert(not timer:release(reg));assert(watcher())
  elseif mode=="unpaused-error" then assert(not timer:release(reg) and not held);assert(watcher())
  elseif mode=="replaced" or mode=="gone" or mode=="foreign" then
    if mode=="replaced" then seconds=.034
    elseif mode=="gone" then a.gone=true
    else actor="BP_Module_Fabricator_C" end
    assert(not timer:owns(reg,a))
    timer:reset()
    assert(releases==0 and held and watcher())
    return
  else timer:reset() end
  timer:reset()
  assert(not held and not next(timer.held) and watcher() and releases==(mode=="restore-error" and 2 or 1))
end
for _,mode in ipairs({"missing","inactive","already-paused","wrong-rate","no-watchdog","native-error","refused",
    "double-error","unpaused-error","refused-watchdog",
    "watchdog","disconnect","restore-error","replaced","gone","foreign","reset"}) do probe(mode) end
print("PASS recycler: named guest intake timer ownership, timeout, protected restoration and replacement")

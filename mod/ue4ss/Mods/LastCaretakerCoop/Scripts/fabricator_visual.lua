-- Sync Test 4. The ship's printer is a VoyageModuleActor, not a VoyageFabricator.
-- Only observe its real ItemQueue. Play the native visual methods on an idle peer.
-- v, sequence, machine, state (run, pause, end), item path, permille, x,y,z
local V={}
V.__index=V
local CLASS="BP_Module_Fabricator_C"
local function safe(f,...)
  local ok,a,b=pcall(f,...)
  if ok then return a,b end
end
local function valid(o) return o and o:IsValid() end
local function position(a)
  local p=a:K2_GetActorLocation()
  local x,y,z=p.X,p.Y,p.Z
  if math.abs(x)<=1e8 and math.abs(y)<=1e8 and math.abs(z)<=1e8 then return {x=x,y=y,z=z} end
end
local function distance(a,b)
  return (a.x-b.x)^2+(a.y-b.y)^2+(a.z-b.z)^2
end
local function path(o) return (o:GetFullName():gsub("^%S+%s+","")) end
local function allowed(p)
  return type(p)=="string" and #p<=320 and p:match("^/Game/[%w_%-/]+%.[%w_%-]+$")~=nil
end
local function live(a,wid)
  if not valid(a) or a:GetClass():GetFName():ToString()~=CLASS then return false end
  local full=a:GetFullName()
  if full:find("Default__",1,true) or full:find("_GEN_VARIABLE",1,true)
     or a:IsActorBeingDestroyed() then return false end
  if a:GetWorld():GetAddress()==wid then return true end
  -- The barge owns a streamed TestBoat level. Its actor can return that
  -- level's outer world even while its registered component is ticking
  -- in VoyageWorld2. Accept only that live, exact owner/component pair.
  if not a:GetFName():ToString():match("^BP_Boat_[%w_]-LevelInstanceBP_Module_Fabricator_C_?%d*$") then return false end
  local c=a.VoyageFabricator
  return valid(c) and c:GetOwner():GetAddress()==a:GetAddress()
     and c:GetClass():GetFName():ToString()=="VoyageFabricatorComponent"
     and valid(c:GetWorld()) and c:GetWorld():GetAddress()==wid
end
local function goodKey(key)
  return type(key)=="string" and #key<=400 and key:match("^[%w_/%-%.:]+$")~=nil
end
local function record(self,a,origin)
  if not live(a,self.world) then return end
  local pos=position(a)
  if not pos or distance(pos,origin)>12000^2 then return end
  local c=a.VoyageFabricator
  if not valid(c) or c:GetOwner():GetAddress()~=a:GetAddress() then return end
  local q=c.ItemQueue
  local n=#q
  if n<0 or n>10000 then return end
  local key=safe(self.key,a)
  if not goodKey(key) then
    local name=a:GetFName():ToString()
    if name:find("^BP_Boat_[%w_]-LevelInstance") and goodKey(name) then key=name
    else key=string.format("loc:%.0f:%.0f:%.0f",pos.x/25,pos.y/25,pos.z/25) end
  end
  local rec={a=a,addr=a:GetAddress(),pos=pos,key=key,busy=n>0 or c:HasWork()~=false}
  if n==0 then return rec end
  -- Native queue index is zero-based. UE4SS indexes TArrays from one and
  -- can resize them on out of range reads, so validate before indexing.
  local idx=safe(function()
    local id=c.CurrentFabricationId
    if type(id)=="number" and id>=0 and id<=2147483647 and id%1==0 then
      return c:GetQueueIndexByFabricationId(id)
    end
  end)
  if type(idx)~="number" or not(idx>=0 and idx<n and idx%1==0) then
    if n~=1 then return rec end
    idx=0
  end
  local it=q[idx+1].Item
  if not valid(it) then return rec end
  local id=path(it)
  if not allowed(id) then return rec end
  local paused=c:IsPaused()
  if type(paused)~="boolean" then return rec end
  local max,left=c.ProgressTimerMax,c.ProgressTimerRemaining
  local p=0
  if type(max)=="number" and max>0 and max<1e7 and type(left)=="number" and left>=0 and left<=max then
    p=math.floor((1-left/max)*1000+.5)
  end
  rec.mode,rec.item,rec.progress=paused and "pause" or "run",id,p
  return rec
end
local function effects(a,on)
  -- Blueprint name contains a space. UE4SS looks up the original name.
  a["Switch Effects"](a,on)
end
local function stop(m)
  if not live(m.a,m.world) then return end
  local c=m.a.VoyageFabricator
  if not valid(c) or #c.ItemQueue~=0 or c:HasWork()~=false then return end
  pcall(effects,m.a,false)
  if m.visual then m.a:StopFabVisualization() end
end
local function mannequin(a,wid,own)
  if not (valid(a) and a:GetAddress()~=own and not a:IsActorBeingDestroyed()
    and a:GetClass():GetFName():ToString()=="BP_FirstPersonCharacter_New_C"
    and a:GetWorld():GetAddress()==wid and not valid(a:GetController())
    and a:GetActorEnableCollision()==false and a.bCanBeDamaged==false) then return false end
  -- A real job, even a paused one, retains its animation and effects.
  local c=a.VoyageFabricator
  return valid(c) and c:GetOwner():GetAddress()==a:GetAddress() and c:HasWork()==false
    and (c.ItemQueue==nil or #c.ItemQueue==0) and a.bCraftingFXActive~=true
end
local function animator(a)
  local anim=a.Mesh:GetAnimInstance()
  if valid(anim) and anim:GetClass():GetFName():ToString()=="ABP_Manny_New_C"
    and type(anim.CraftWeight)=="number" then return anim end
end
local function craftEffect(a)
  local fx=a.CraftingFX
  if valid(fx) and fx:GetClass():GetFName():ToString()=="NiagaraComponent"
    and fx:GetOwner():GetAddress()==a:GetAddress() then return fx end
end
local function stopEffect(h)
  if not h.fxId then return end
  local fx=craftEffect(h.a)
  if fx and fx:GetAddress()==h.fxId and fx:IsActive() then fx:Deactivate() end
  h.fxId=nil
end
local function stopHands(self,own)
  local h=self.playing
  self.playing=nil
  if not h or h.id==own or not safe(mannequin,h.a,h.world,h.own) then return end
  safe(function()
    local anim=animator(h.a)
    if anim and anim:GetAddress()==h.animId then anim.CraftWeight=h.before end
  end)
  safe(stopEffect,h)
end
function V:reset()
  stopHands(self)
  for _,m in pairs(self.shown or {}) do safe(stop,m) end
  self.shown,self.sent,self.incoming,self.actors={},{},{},{}
  self.scan,self.next,self.lastSeq,self.seq,self.lastWarn=0,0,0,0,-100
  self.world=nil
  self.sentHands,self.remoteHands,self.rx=nil,nil,nil
end
function V.new(log,send,key)
  local self=setmetatable({log=log,send=send,key=key},V)
  self:reset()
  return self
end
local function num(v,limit)
  if #v>10 or not v:match("^%-?%d+$") then return end
  local n=tonumber(v)
  if n and n>=-limit and n<=limit then return n end
end
function V:receive(line,now)
  if type(line)~="string" or #line>820 or type(now)~="number" then return false end
  local f={}
  for s in (line.."\t"):gmatch("([^\t]*)\t") do f[#f+1]=s end
  if f[1]~="v" or (#f~=9 and #f~=5) then return false end
  local seq,mode,item=num(f[2],999999999),f[4],f[5]
  if not seq or seq<1 or (seq<=self.lastSeq and self.rx and now-self.rx<=3) then return false end
  if #f==5 then
    local weight=num(item,1000)
    if f[3]~="@hands" or not weight or weight<0 or
      (mode~="run" and (mode~="end" or weight~=0)) then return false end
    self.lastSeq,self.rx=seq,now
    self.remoteHands=mode=="run" and {at=now,weight=weight/1000} or nil
    local h=self.playing
    if h then
      if mode=="run" then h.endAt=nil
      elseif not h.endAt then h.endAt=now end
    end
    return true
  end
  if not goodKey(f[3]) then return false end
  if mode=="end" then
    if item~="-" then return false end
  elseif (mode~="run" and mode~="pause") or not allowed(item) then return false end
  local p,x,y,z=num(f[6],1000),num(f[7],1e8),num(f[8],1e8),num(f[9],1e8)
  if not p or p<0 or not x or not y or not z then return false end
  local key=f[3]
  if not self.incoming[key] then
    local n=0
    for _ in pairs(self.incoming) do n=n+1 end
    if n>=32 then return false end
  end
  self.lastSeq,self.rx=seq,now
  self.incoming[key]={mode=mode,item=item,progress=p,x=x,y=y,z=z,at=now}
  return true
end
local function localHands(pawn)
  local c=pawn.VoyageFabricator
  if not valid(c) or c:GetOwner():GetAddress()~=pawn:GetAddress() or c:HasWork()~=true
     or c:IsPaused()~=false or pawn.bCraftingFXActive~=true then return end
  local anim=safe(animator,pawn)
  local w=anim and anim.CraftWeight
  if type(w)=="number" and w>=0 and w<=1 then return math.floor(w*1000+.5) end
end

-- Only the already verified, controllerless replica. Read before and after
-- writing so native animation changes between frames are distinguishable
-- from a new transmitted weight. Never (re)start a job or FX here.
local function weight(h,target,now)
  local anim=animator(h.a)
  if not anim then return end
  local before=anim.CraftWeight
  if not (before>=0 and before<=1) then return end
  if anim:GetAddress()~=h.animId then
    h.animId,h.before,h.last=anim:GetAddress(),before,nil
    h.graphAt=nil
    h.blend,h.weightAt,h.decays=safe(function() return anim.HasController end)==false,nil,0
  end
  if h.last then
    local drift=math.abs(before-h.last)
    if drift>.001 then
      h.drifts=h.drifts+1
      h.maxDrift=math.max(h.maxDrift,drift)
    end
    if h.last-before>.01 then h.decays=h.decays+1 end
  end
  if h.blend then
    -- A first packet can already be at 80%. Advance from the previous
    -- displayed weight, not the graph's repeated decay towards idle.
    local dt=h.weightAt and math.max(0,math.min(.08,now-h.weightAt)) or .025
    local old=h.last or before
    target=math.max(old-5*dt,math.min(old+3.5*dt,target))
    h.weightAt=now
  end
  h.goal=target
  if math.abs(before-target)>.0001 then
    anim.CraftWeight=target
    h.writes=h.writes+1
  end
  h.last=anim.CraftWeight
  return before,h.last
end

-- The queue is intentionally idle on this PC. BlueprintUpdateAnimation
-- therefore blends the replica back towards idle on every update. Restore
-- just this blend weight after the verified animation event, before the
-- engine evaluates the pose. No character state or queue changes here.
local EVENT="/Game/Characters/Mannequins/Animations/ABP_Manny_New.ABP_Manny_New_C:BlueprintUpdateAnimation"
local function afterGraph(self,ctx)
  local h,r=self.playing,self.remoteHands
  if not h or not r or not h.goal or not h.blend or h.world~=self.world then return end
  local anim=ctx:get()
  if not valid(anim) or anim:GetAddress()~=h.animId or anim.HasController~=false then return end
  local now=os.clock()
  if now<r.at or now-r.at>2 or not mannequin(h.a,h.world,h.own)
    or h.a:GetAddress()~=h.id or anim:TryGetPawnOwner():GetAddress()~=h.id
    or h.a.Mesh:GetAnimInstance():GetAddress()~=h.animId then return end
  local current=anim.CraftWeight
  if not (current>=0 and current<=1) then return end
  h.updates,h.graphAt=h.updates+1,now
  local diff=math.abs(current-h.goal)
  h.nativeMax=math.max(h.nativeMax,diff)
  if diff>.0001 then
    if h.goal-current>.01 then h.decays=h.decays+1 end
    anim.CraftWeight=h.goal
    h.repairs=h.repairs+1
    if math.abs(anim.CraftWeight-h.goal)>.001 then h.missed,h.graphAt=h.missed+1,nil end
  end
end
local function bindGraph(self)
  self.bound=false
  if type(RegisterHook)~="function" then return end
  local ok,pre,post=pcall(RegisterHook,EVENT,function(ctx)
    if self.playing and self.remoteHands then pcall(afterGraph,self,ctx) end
  end)
  self.bound=ok and ((type(pre)=="number" and pre>0) or (type(post)=="number" and post>0))
end

local function applyHands(self,now,h,r)
  local before,after=safe(weight,h,r.weight,now)
  if h.blend and self.bound==nil then bindGraph(self) end
  h.n=h.n+1
  if type(after)~="number" or not (math.abs(after-h.goal)<=.001) then h.missed=h.missed+1 end
  if now>=(self.handReport or 0) then
    self.handReport=now+1.5
    self.log(("fab7 hands target=%.3f before=%.3f after=%.3f goal=%.3f samples=%d writes=%d drift=%d max=%.3f missed=%d bound=%s graph=%d repairs=%d nativeMax=%.3f")
      :format(r.weight,before or -1,after or -1,h.goal or -1,h.n,h.writes,h.drifts,h.maxDrift,h.missed,tostring(self.bound==true),h.updates,h.repairs,h.nativeMax))
    h.n,h.writes,h.drifts,h.maxDrift,h.missed=0,0,0,0,0
    h.updates,h.repairs,h.nativeMax=0,0,0
  end
end

-- The graph normally lowers both hands over about a second. On an
-- explicit end allow that motion only if decay was actually observed.
-- A disconnect, timeout, owner change or reset still stops immediately.
local function finishHands(self,h,own,now)
  if h and h.endAt and now>=h.endAt and now-h.endAt<1 and h.blend
    and h.decays>=3 and h.before<=.001 then
    safe(stopEffect,h)
    local anim=safe(animator,h.a)
    if anim and anim:GetAddress()==h.animId and anim.CraftWeight>.002 then
      h.last,h.weightAt=anim.CraftWeight,now
      return
    end
  end
  stopHands(self,own)
end

function V:frame(now,pawn,a)
  local h,r=self.playing,self.remoteHands
  if not h then return end
  if r and (now<r.at or now-r.at>2) then r=nil self.remoteHands=nil end
  local own=valid(pawn) and pawn:GetAddress()
  -- On a steady plateau the graph just checked the owner and applied
  -- this exact weight. Keep the regular network poll as a second check.
  if r and h.graphAt and h.goal==r.weight and now>=h.graphAt and now-h.graphAt<.04
    and own==h.own and self.world==h.world and valid(a) and a:GetAddress()==h.id then return end
  if own~=h.own or self.world~=h.world or not safe(mannequin,a,h.world,own)
    or a:GetAddress()~=h.id then stopHands(self,own) return end
  if not r then finishHands(self,h,own,now) return end
  applyHands(self,now,h,r)
end

local function hands(self,now,pawn,a)
  if now>=self.next then
    local last=self.sentHands
    local weight=safe(localHands,pawn)
    if (weight and (not last or last.weight~=weight or now-last.at>=.8)) or (last and not weight) then
      self.seq=self.seq+1
      self.send(table.concat({"v",self.seq,"@hands",weight and "run" or "end",weight or 0},"\t"))
      self.sentHands=weight and {weight=weight,at=now} or nil
      if (not last or not weight) and now>=(self.handSendLog or 0) then
        self.handSendLog=now+1
        self.log("fab4 hands send "..(weight and "run" or "end"))
      end
    end
  end
  local r,h=self.remoteHands,self.playing
  local own=pawn:GetAddress()
  if r and (now<r.at or now-r.at>2) then r=nil self.remoteHands=nil end
  if not h and not r then return end
  if not safe(mannequin,a,self.world,own) then stopHands(self,own) return end
  if h and (h.id~=a:GetAddress() or h.own~=own) then stopHands(self,own) h=nil end
  if not r then finishHands(self,h,own,now) return end
  if not h then
    h={a=a,id=a:GetAddress(),world=self.world,own=own,n=0,writes=0,drifts=0,maxDrift=0,missed=0,
      updates=0,repairs=0,nativeMax=0}
    self.playing=h
    if now>=(self.handStartLog or 0) then
      self.handStartLog=now+1
      self.log("fab4 hands remote start")
    end
  end
  applyHands(self,now,h,r)
  safe(function()
    local fx=craftEffect(a)
    if fx and not h.fxId and fx:IsActive()==false then fx:Activate(false) h.fxId=fx:GetAddress() end
  end)
end
local function publish(self,r,now)
  local last=self.sent[r.key]
  local mode=r.mode or "end"
  if mode=="end" and not last then return end
  if last and mode==last.mode and r.item==last.item and now-last.at<.8
      and math.abs(last.progress-r.progress)<3 then return end
  self.seq=self.seq+1
  self.send(table.concat({"v",self.seq,r.key,mode,r.item or "-",r.progress or 0,
    ("%.0f"):format(r.pos.x),("%.0f"):format(r.pos.y),("%.0f"):format(r.pos.z)},"\t"))
  if not last or last.mode~=mode then self.log("fab4 send "..mode) end
  if mode=="end" then self.sent[r.key]=nil
  else self.sent[r.key]={at=now,mode=mode,item=r.item,progress=r.progress} end
end
local function match(rows,k,msg)
  local found
  for _,r in ipairs(rows) do
    if r.key==k or ((k:match("^loc:") or r.key:match("^loc:")) and distance(msg,r.pos)<=60^2) then
      if found then return end
      found=r
    end
  end
  return found
end
local function itemFor(p)
  -- Only a previously loaded VoyageItem. A peer may not request asset loads.
  local cls=StaticFindObject("/Script/Voyage.VoyageItem")
  local item=StaticFindObject(p)
  if valid(cls) and valid(item) and item:IsA(cls) and path(item)==p then return item end
end
local function apply(self,r,msg,now)
  local a=r.a
  local m=self.shown[r.addr]
  if m and m.item~=msg.item then
    safe(stop,m)
    self.shown[r.addr],m=nil,nil
  end
  if not m then
    if a.IsPrinting==true then return end
    m={a=a,world=self.world,item=msg.item}
    self.shown[r.addr]=m
    local item=safe(itemFor,msg.item)
    m.visual=item~=nil and pcall(function() a:StartFabVisualization(item) end)
    self.log("fab4 remote start visualization="..tostring(m.visual))
  end
  if m.mode~=msg.mode then
    local ok=pcall(effects,a,msg.mode=="run")
    if not ok and now-self.lastWarn>10 then
      self.lastWarn=now
      self.log("fab4 Switch Effects unavailable")
    end
    m.mode=msg.mode
  end
  if m.visual and m.progress~=msg.progress then
    local ok=pcall(function() a:UpdateProgress(msg.progress/1000) end)
    m.progress=msg.progress
    if not ok and now-self.lastWarn>10 then self.lastWarn=now self.log("fab4 progress unavailable") end
  end
end
function V:tick(now,world,pawn,connected,avatar)
  if not connected or not valid(world) or not valid(pawn) then
    if self.world or self.remoteHands or next(self.incoming) then self:reset() end
    return
  end
  local wid=world:GetAddress()
  if self.world and self.world~=wid then self:reset() end
  self.world=wid
  if now>=self.next or self.playing or self.remoteHands then safe(hands,self,now,pawn,avatar) end
  if now<self.next then return end
  self.next=now+.15
  if now>=self.scan then
    self.scan=now+2
    self.actors=safe(FindAllOf,CLASS) or {}
  end
  local origin=safe(position,pawn)
  local rows,used,byKey={},{},{}
  if origin then
    for _,a in pairs(self.actors) do
      local r=safe(record,self,a,origin)
      if r then
        rows[#rows+1]=r
        byKey[r.key]=(byKey[r.key] or 0)+1
      end
    end
  end
  for _,r in ipairs(rows) do
    if r.busy then self.shown[r.addr]=nil end -- native job takes priority, do not stop its effects
    if byKey[r.key]==1 then publish(self,r,now) end
  end
  for k in pairs(self.sent) do if not byKey[k] then self.sent[k]=nil end end
  local target={}
  for key,msg in pairs(self.incoming) do
    if msg.mode=="end" or now-msg.at>2 or now<msg.at then self.incoming[key]=nil
    else
      local r=match(rows,key,msg)
      if r and not r.busy then
        if target[r.addr]~=nil then target[r.addr]=false else target[r.addr]=msg end
      end
    end
  end
  for _,r in ipairs(rows) do
    local msg=target[r.addr]
    if msg then used[r.addr]=true safe(apply,self,r,msg,now) end
  end
  for id,m in pairs(self.shown) do
    if not used[id] then safe(stop,m) self.shown[id]=nil self.log("fab4 remote stop") end
  end
end
return V

-- Daily calls use the game's own telephone, not the temporary sound mirror.
-- All object and gameplay checks run here on the game thread. The wire
-- module can agree on one transition, but cannot select an actor or entry.
local D=require("coop_diag")
local Net=require("phone_exchange")
local J=require("phone_journal")
local N={}
local cancelCode={callback=1,["unpaired-input"]=2,["other-fragment"]=3,context=4,
  ["unstable-answer"]=5,answer=6,["unexpected-callback"]=7,call=8,["prior-owner"]=9,
  busy=10,spent=11,controller=12,check=13,peer=14,wire=15,state=16,conflict=17}
N.__index=N
local function id(v)
  if v and v:IsValid() then
    local i=v:GetAddress()
    if type(i)=="number" and i>0 then return i end
  end
end
local function recent(now,t,n)return t and now>=t and now-t<=n end
local function validPlayer(r,pawn,w,pc,session)
  if type(session)~="string" or #session~=32 or not session:match("^[a-f0-9]+$")
    or not id(pc) or not id(pawn) or not id(w) or id(w)~=r.wid
    or id(pc:GetWorld())~=id(w) or pc:IsLocalController()~=true or id(pc.Pawn)~=id(pawn)
    or id(pawn:GetController())~=id(pc) or id(pawn:GetWorld())~=id(w)
    or pawn:IsAlive()~=true or id(r.a["My Character"])~=id(pawn) then D.add("phone","day_player");return end
  local stat=StaticFindObject("/Script/Engine.Default__GameplayStatics")
  if not id(stat) or stat:IsGamePaused(w)~=false then D.add("phone","day_pause");return end
  local save=FindFirstOf("VoyageGameStateSubsystem")
  if not id(save) or save:HasPendingSaveGame()~=false then D.add("phone","day_save");return end
  return id(pc)
end
local function same(a,b)
  return a and b and a.declaration and a.declaration==b.declaration and a.controller==b.controller
    and a.before==b.before and a.after==b.after and a.index==b.index
    and a.prior==b.prior and a.base==b.base and a.proof==b.proof and a.pawn==b.pawn
    and a.data==b.data and a.selector==b.selector and a.source==b.source and a.fragment==b.fragment
end
function N.new(log)
  return setmetatable({log=log,sync=Net.new(),serial=0},N)
end

-- One attempt for the observed local call. Only an observed end and
-- a new call may reopen the entry after local action or ambiguous results.
function N:cancel(why)
  local e=self.e
  if e then D.event("phone","day_cancel",cancelCode[why] or 0,e.report.event,e.j.index,
    e.stamp and 1 or 0,e.action and 1 or 0,e.callback and 1 or 0) end
  if self.e and (self.e.stamp or why=="conflict") then self.log("phone7 daily cancelled reason="..why) end
  self.sync:reset()
  self.e=nil
  self.block=true
end
function N:reset()
  self.sync:reset()
  self.e,self.block,self.audit=nil,nil,nil
end
function N:receive(line,now)
  if not self.e then D.add("phone","n_no_call");return false end
  local accepted=self.sync:receive(line,now)
  if not self.sync.call then self:cancel(self.sync.reason or "wire") end
  return accepted
end
function N:event(r,answer,now,pc,src,d,index)
  -- A callback can run inside the controlled local grant. The observer
  -- and the right to use the entry must already be gone at that point.
  local e=self.e
  if not e or e.actor~=r.aid then return end
  if answer then
    if e.action or not e.stamp or not recent(now,e.readAt,.48)
      or id(r.a["My Character"])~=e.j.pawn or not self.sync:answer(e.stamp,now) then
      self:cancel("unpaired-input")
      return
    end
    e.action=now
    D.event("phone","day_input",1,e.report.event,e.j.index)
    self.log("phone7 daily answer observed index="..e.j.index)
  elseif not pc or id(pc:get())~=e.j.controller or id(src:get())~=e.j.source
    or id(d:get())~=e.j.data or index:get()~=e.j.index or e.callback then
    self:cancel("other-fragment")
  else
    e.callback=now
    D.event("phone","day_input",2,e.report.event,e.j.index)
  end
end
local CLASS="/Game/Blueprints/Modules/Utility/BP_Module_Boat_Phone.BP_Module_Boat_Phone_C"
local function stopDeclaration(r)
  local class=StaticFindObject(CLASS)
  if not id(class) or id(class)~=r.class or id(r.a:GetClass())~=r.class then return end
  local found={}
  local tail="CallFunc_SetTriggerParameter_self_CastInput/InterfaceProperty"
  local expected={StopRinging=tail,StartRinging="CallFunc_K2_SetTimer_ReturnValue/StructProperty,"..tail}
  class:ForEachFunction(function(f)
    local k=f:GetFName():ToString()
    if not expected[k] then return end
    local fields={}
    f:ForEachProperty(function(p)
      fields[#fields+1]=p:GetFName():ToString().."/"..p:GetClass():GetFName():ToString()
    end)
    local value=false
    if found[k]==nil and id(f:GetOuter())==r.class and f:GetFullName()=="Function "..CLASS..":"..k
      and table.concat(fields,",")==expected[k] then value=id(f) end
    found[k]=value
  end)
  if found.StartRinging and found.StopRinging and found.StartRinging~=found.StopRinging then
    return table.concat({r.class,found.StartRinging,found.StopRinging},"/")
  end
end

-- Apply only while the receiver is idle on this barge and outside the
-- handset's interaction radius. Never answer the phone for either player.
local function idle(r,pawn,pc)
  local mesh=r.a.PhoneMesh
  local det=pawn.InteractiveDetectorPointerComponent
  local base=pawn.BasedMovement.MovementBase
  if not id(mesh) or id(mesh:GetOwner())~=r.aid or mesh:GetFName():ToString()~="PhoneMesh"
    or mesh:GetClass():GetFName():ToString()~="StaticMeshComponent" or not id(det)
    or not id(base) or id(base:GetOwner())~=r.bid or pawn.CharacterMovement:IsFalling()~=false
    or pc:HasCameraWidgetFocus()~=false or pc:HasIntroWidgetFocus()~=false or #pc.PendingInputStates~=0
    or id(det:GetOwner())~=id(pawn) or det.MaxReach~=200 or id(det:GetInteractiveReference())
    or id(det:GetInteractiveHoverReference()) then return end
  local focus=det:GetHoverReference()
  if id(focus) and (id(focus)==id(mesh) or id(focus)==r.aid or id(focus:GetOwner())==r.aid) then return end
  local a,b=mesh:K2_GetComponentLocation(),pc.PlayerCameraManager:GetCameraLocation()
  local x,y,z=a.X-b.X,a.Y-b.Y,a.Z-b.Z
  local d=x*x+y*y+z*z
  if d>=250*250 and d<=2000*2000 then return table.concat({id(mesh),id(det),id(base)},"/") end
end

local function begin(self,p,r,s,w,pawn,pc,transfer,now)
  -- Both players need an organically registered call on their own fully
  -- powered handsets. A reflected sound alone has no IsBound transition.
  if not p.inputBound or s.wave or not s.on or not s.ring then D.add("phone","day_state");return end
  if r.a.IsBound~=true then D.add("phone","day_unbound");return end
  if not p.peer or p.peer.role==p.role or not recent(now,p.peer.at,2.8) then D.add("phone","day_peer");return end
  if p.call and (p.call.remote or p.call.j) or p.ready or p.audit or p.ended then D.add("phone","day_occupied");return end
  if type(s.day)~="number" or s.day<1 or s.day>31 or s.day~=tonumber(os.date("%d")) then D.add("phone","day_date");return end
  if not validPlayer(r,pawn,w,pc,transfer) then return end
  local j,why=J.observeNatural(r,pawn,pc)
  if not j or j.prior~="e" or p.spent & (1<<j.index)~=0 or not same(j,J.observeNatural(r,pawn,pc)) then
    D.event("phone","day_denied",J.diagReason(why or "baseline"),j and j.index or -1)
    self.log("phone7 daily unavailable reason="..(why or "baseline"));self.block=true;return
  end
  local mark=stopDeclaration(r)
  if not mark then D.event("phone","day_denied",31,j.index);self.block=true;return end
  self.serial=self.serial+1
  D.event("phone","day_start",self.serial,j.index,s.day,s.play,j.before)
  local report={localSession=p.me,peerSession=p.peer.from,role=p.role,actorKey=r.key,event=self.serial,
    play=s.play,base=j.base,status="ringing"}
  self.e={actor=r.aid,report=report,day=s.day,transfer=transfer,j=j,at=now,mark=mark}
  return self.e
end

local function current(e,p,r,s,w,pawn,pc,transfer,now)
  if not s or not s.on or not p.peer or not recent(now,p.peer.at,2.8) or s.day~=e.day
    or s.day~=tonumber(os.date("%d")) or e.transfer~=transfer
    or e.report.localSession~=p.me or e.report.peerSession~=p.peer.from or p.role~=e.report.role
    or p.peer.role==p.role or r.aid~=e.actor or r.key~=e.report.actorKey or r.a.IsBound~=true
    or id(pawn)~=e.j.pawn or id(r.a.LogFragmentUnlockSource)~=e.j.source
    or validPlayer(r,pawn,w,pc,transfer)~=e.j.controller then return end
  return (e.action or s.play==e.report.play) and (not e.quiet or idle(r,pawn,pc)==e.quiet)
end

-- The game's answer can unlock an entry without running its subtitle
-- path. Both measured outcomes require the same exact journal delta.
-- The receiver never writes the other player's voice or playback counter.
local function outcome(r,e,s,pawn,pc)
  if s.ring or s.audio or not J.checkNatural(r,pawn,pc,e.j,true) then return end
  if s.play==e.report.play and not s.wave then return "entry" end
  local wave=r.a.UnlockedSoundWave
  if s.play==e.report.play+1 and s.wave and s.wave==id(wave)
    and wave:GetClass():GetFName():ToString()=="SoundWave" then return s.wave end
end
local function grant(p,e,r,w,pawn,pc,transfer,read)
  local function confirm(after,wave,stopped)
    local s=read(r)
    if not current(e,p,r,s,w,pawn,pc,transfer,os.clock()) or s.ring==stopped or s.audio
      or not e.mark or stopDeclaration(r)~=e.mark or not J.checkNatural(r,pawn,pc,e.j,after) then return end
    if not after then return not s.wave and same(e.j,J.observeNatural(r,pawn,pc)) end
    local v=r.a.UnlockedSoundWave
    if s.wave and id(v)==s.wave and (not wave or s.wave==wave) and v:GetClass():GetFName():ToString()=="SoundWave" then
      return s.wave
    end
  end
  if not confirm(false,nil,false) or not confirm(false,nil,false) then return "changed" end
  local at=os.clock()
  local accepted,why=J.applyNatural(r,pawn,pc,e.j)
  if accepted~=true then return why or "unconfirmed" end
  local wave=confirm(true,nil,false)
  if not wave or not confirm(true,wave,false) or not recent(os.clock(),at,.20) then return "stop withheld" end
  local result=r.a:StopRinging()
  if result~=nil or not confirm(true,wave,true) then return "stop uncertain" end
  return "recorded and stopped",wave
end
local function audit(self,p,r,pawn,pc,s,now)
  local a=self.audit
  if not a or now<a.due then return end
  local e=a.e
  local ok=e.actor==r.aid and e.j.pawn==id(pawn) and s.play==e.report.play and s.day==e.day
    and not s.ring and not s.audio and s.wave==a.wave and J.checkNatural(r,pawn,pc,e.j,true)
  D.event("phone","day_audit",e.report.event,e.j.index,ok and 1 or 0,now-a.at>=3 and 2 or 1,s.play)
  self.log("phone7 daily readback index="..e.j.index.." matched="..tostring(ok==true))
  if ok and a.receipt and p.me==e.report.localSession and p.peer and p.peer.from==e.report.peerSession
    and p.transfer==e.transfer and recent(now,a.at,1.1) then
    p.send(a.receipt)
    D.event("phone","day_ack",e.report.event,e.j.index,2)
    a.receipt=nil
  end
  if now-a.at>=3 or not ok then self.audit=nil else a.due=a.at+3 end
end
function N:tick(p,now,s,w,pawn,pc,transfer,read)
  local r=p.actor
  -- The engine occasionally binds the delegate to the other avatar first.
  -- Focusing the handset can switch the visible owner. That is enough to
  -- witness a real answer, never to attempt a grant on such a receiver.
  if s.ring and r.a.IsBound==true and id(r.a["My Character"])~=id(pawn) then
    if not self.foreign or self.foreign.wid~=r.wid or self.foreign.aid~=r.aid or self.foreign.day~=s.day then
      D.event("phone","day_not_local",s.play)
    end
    D.add("phone","day_wrong_owner")
    self.foreign={wid=r.wid,aid=r.aid,day=s.day}
  end
  audit(self,p,r,pawn,pc,s,now)
  if not self.e and not s.ring then self.block=nil;return end
  if self.block or self.audit or not transfer and not self.e then return end
  local e=self.e or begin(self,p,r,s,w,pawn,pc,transfer,now)
  if not e then return end
  if not current(e,p,r,s,w,pawn,pc,transfer,now) or p.spent & (1<<e.j.index)~=0 or not e.action and s.wave
    or p.ready or p.audit or p.call and (p.call.remote or p.call.j) then return self:cancel("context") end
  local report=e.report
  if e.action then
    local result=outcome(r,e,s,pawn,pc)
    if result then
      if e.observed and result~=e.observed then return self:cancel("unstable-answer") end
      if not e.observed then
        D.event("phone","day_entry",e.report.event,e.j.index,s.play-e.report.play,s.play,s.wave and 1 or 0)
        self.log("phone7 daily journal index="..e.j.index.." playbackDelta="..(s.play-e.report.play))
        self.closed={wid=r.wid,aid=r.aid,day=s.day}
      end
      e.observed,report.status=result,"answered"
    elseif report.status~="answered" and recent(now,e.action,.48) then report.status="pending"
    else return self:cancel("answer") end
  elseif s.ring and J.checkNatural(r,pawn,pc,e.j,false) then
    if e.callback and not recent(now,e.callback,.36) then return self:cancel("unexpected-callback") end
    report.status="ringing"
  else return self:cancel("call") end
  e.readAt=now
  local line,stamp,done=self.sync:tick(report,now)
  if done then
    self.e,self.block=nil,true
    D.event("phone","day_ack",e.report.event,e.j.index,3)
    if recent(now,e.action,5.2) then D.sample("phone","day_ack_ms",math.floor((now-e.action)*1000+.5)) end
    self.log("phone7 daily receipt index="..e.j.index)
    return
  end
  if line then p.send(line) end
  if not self.sync.call then return self:cancel(self.sync.reason or "state") end
  if stamp and not e.stamp then
    D.event("phone","day_paired",e.report.event,e.j.index,self.sync.call.other or 0)
    self.log("phone7 daily paired index="..e.j.index)
    e.stamp=stamp
  end
  if not stamp or e.callback or e.action then return end
  local state=self.sync.call
  if state.remote then
    local f=self.foreign
    if f and f.wid==r.wid and f.aid==r.aid and f.day==s.day then return self:cancel("prior-owner") end
    e.quiet=e.quiet or idle(r,pawn,pc)
    if not e.quiet then return self:cancel("busy") end
    -- Never spend a grant while native audio is playing. A brief silence
    -- can still be checked within the existing final receipt window.
    if s.audio then D.add("phone","day_wait_audio");return end
  end
  local i,receipt=self.sync:take(stamp,report,now)
  if not i then return end
  if i~=e.j.index or p.spent & (1<<i)~=0 then return self:cancel("spent") end
  -- Consume before calling the game, even on uncertain results. Callbacks
  -- from UnlockLogFragment do not constitute new authority for another call.
  self.e,self.block=nil,true
  p.spent=p.spent | (1<<i)
  self.closed={wid=r.wid,aid=r.aid,day=s.day}
  D.event("phone","day_attempt",e.report.event,i,s.play)
  local ok,result,wave=pcall(grant,p,e,r,w,pawn,pc,transfer,read)
  D.event("phone","day_result",e.report.event,i,ok and J.diagReason(result) or 0,ok and wave and 1 or 0)
  self.log("phone7 daily index="..i.." "..(ok and result or "uncertain").." no retry")
  if ok and wave then
    self.audit={e=e,at=now,due=now+.5,wave=wave,receipt=receipt}
    if receipt then p.send(receipt);D.event("phone","day_ack",e.report.event,i,1) end
  end
end
function N:closedHere(r,s)
  local b=self.closed
  return b and b.wid==r.wid and b.aid==r.aid and b.day==s.day
end
return N

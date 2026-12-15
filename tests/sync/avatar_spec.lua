-- Real main.lua callbacks, pose filter and fabrication receiver, synthetic
-- UE objects. No game, transport, account, saved world or log files.
local dir,mode=...
local Avatar,Boats,Printer=require("avatar"),require("boats"),require("fabricator_visual")
local function near(a,b,eps)
  assert(math.abs(a-b)<(eps or 1e-6),("expected %.5f, got %.5f"):format(b,a))
end
local function fixture()
  local s={now=10,logs={},tx={},rx={},frames=0}
  local id=0
  local function object(name)
    id=id+1
    local o={id=id}
    function o:IsValid() return not self.invalid end
    function o:GetAddress() return self.id end
    function o:GetOwner() return self.owner end
    function o:GetWorld() return s.world end
    function o:GetClass() return self.class end
    function o:GetFName() return {ToString=function()return name end} end
    function o:GetFullName() return name end
    function o:IsActorBeingDestroyed() return self.dying==true end
    return o
  end
  s.world,s.pc=object("world"),object("controller")
  s.ship={x=100,y=250,z=300,w=90,p=2,r=-4,a=object("barge")}
  s.deck="Barge"
  local cls=object("BP_FirstPersonCharacter_New_C")
  function s:anim()
    local a=object("anim")
    a.class,a.CraftWeight=object("ABP_Manny_New_C"),.075
    return a
  end
  local function character()
    local o=object("pawn")
    o.class,o.Mesh,o.CharacterMovement,o.CapsuleComponent=cls,object("mesh"),object("move"),object("cap")
    o.loc,o.rot,o.moves={X=0,Y=0,Z=0},{Pitch=0,Yaw=0,Roll=0},0
    local m,h,mesh=o.CharacterMovement,o.CapsuleComponent,o.Mesh
    m.MaxAcceleration,m.CrouchedHalfHeight,m.tick,m.NavAgentProps=2048,70,true,{}
    m.Velocity={X=0,Y=0,Z=0}
    function m:IsFalling() return self.fall end
    function m:IsCrouching() return self.crouch end
    function m:SetComponentTickEnabled(b) self.tick=b end
    function m:IsComponentTickEnabled() return self.tick end
    function h:GetScaledCapsuleHalfHeight() return self.height or (o.bIsCrouched and 70 or 100) end
    function h:GetUnscaledCapsuleHalfHeight() return self:GetScaledCapsuleHalfHeight() end
    function h:SetCollisionEnabled(v) self.collision=v end
    function h:SetGenerateOverlapEvents(v) self.overlap=v end
    function h:SetCapsuleHalfHeight(height,update)
      assert(o.collision==false and self.collision==0 and update==false)
      self.height=height
    end
    mesh.RelativeLocation={X=0,Y=0,Z=-102}
    function mesh:K2_SetRelativeLocationAndRotation(v) self.RelativeLocation=v end
    function mesh:GetAnimInstance() return self.anim end
    mesh.anim=s:anim()
    function o:GetController() return self.controller end
    function o:K2_GetActorLocation() return self.loc end
    function o:K2_GetActorRotation() return self.rot end
    function o:GetVelocity() return self.CharacterMovement.Velocity end
    function o:K2_TeleportTo(p,r) self.loc,self.rot,self.moves=p,r,self.moves+1 return true end
    function o:K2_DestroyActor() self.invalid=true end
    function o:K2_DetachFromActor() self.parent=nil end
    function o:K2_AttachToActor(a) self.parent=a end
    function o:GetActorEnableCollision() return self.collision end
    function o:SetActorEnableCollision(b) self.collision=b end
    function o:Crouch() self.crouch=true end
    function o:UnCrouch() self.crouch=false end
    local f=object("fx")
    f.class,f.owner,f.on,f.starts,f.stops=object("NiagaraComponent"),o,false,0,0
    function f:Activate() self.starts,self.on=self.starts+1,true end
    function f:Deactivate() self.stops,self.on=self.stops+1,false end
    function f:IsActive() return self.on end
    o.CraftingFX=f
    local q=object("VoyageFabricator")
    q.ItemQueue,q.owner={},o
    function q:HasWork() return self.busy==true end
    function q:IsPaused() return false end
    o.VoyageFabricator,o.bCraftingFXActive=q,false
    return o
  end
  s.own=character()
  s.pc.Pawn,s.own.controller=s.own,s.pc
  function s.pc:IsLocalPlayerController() return true end
  function s.pc:GetControlRotation() return self.Pawn.rot end
  function s.world:SpawnActor(c,v,r)
    assert(c==cls)
    if s.returnOwn then return s.own end
    local a=character()
    a.loc,a.rot=v,r
    s.peer=a
    return a
  end
  local function log(v) s.logs[#s.logs+1]=v end
  local W={deck=Boats}
  s.W=W
  W.fab4=Printer.new(log,function()error("unexpected job")end,function()end)
  function W.start() s.started=true end
  function W.frame() s.frames=s.frames+1 end
  function W.deckOf() return s.deck end
  function W.boatPose() return s.ship end
  function W.send(l) s.tx[#s.tx+1]=l end
  function W.tick(p,w,receive)
    for _,l in ipairs(s.rx) do
      if l:sub(1,2)=="v\t" then W.fab4:receive(l,s.now)
      else receive(l:sub(1,1),l:sub(3)) end
    end
    s.rx={}
    W.fab4:tick(s.now,w,p,true,W.avatar())
  end
  local env=setmetatable({
    require=function(k)
      if k=="world_sync" then return W end
      if k=="UEHelpers" or k=="autoload" then return {} end
      return require(k)
    end,
    os={clock=function()return s.now end,time=function()return math.floor(s.now) end},
    print=log,FName=function(k)return k end,
    FindAllOf=function(k) return k=="PlayerController" and {s.pc} or {} end,
    LoopInGameThreadWithDelay=function(delay,cb) assert(delay==40) s.timer=cb end,
    LoopInGameThreadAfterFrames=function(n,cb) assert(n==1) s.frame=cb end
  },{__index=_G})
  assert(loadfile(dir.."/main.lua","t",env))()
  assert(s.started)
  function s:tick(now,...)
    self.now,self.rx=now,{...}
    assert(self.timer()==false)
  end
  function s:draw(now)
    self.now=now
    assert(self.frame()==false)
  end
  function s:check()
    assert(self.own.moves==0 and self.own.CharacterMovement.tick)
    assert(self.own.Mesh.anim.CraftWeight==.075 and not self.own.CraftingFX.on)
    for _,l in ipairs(self.logs) do assert(not l:find("error",1,true),l) end
  end
  return s
end
if mode=="fixture" then return fixture end

local function wire(x,v,flags,yaw,z)
  return ("P\t10,20,30,40,15,%s,%.2f,Barge,%.2f,0,%.2f,%.2f")
    :format(flags or "0,0",v,x,z or 100,yaw or 0)
end

-- The true capsule contact stays still when both hulls roll, pitch and
-- turn independently, even across the angle wrap and height changes.
do
  local s=fixture()
  local prev=0
  for i=0,150 do
    local ship=s.ship
    ship.x,ship.y,ship.z=1e4+i*10,-2e4+5*i,300+125*math.sin(.28*i)
    ship.w,ship.p,ship.r=Boats.wrap(178+.54*i),7*math.sin(.15*i),11*math.cos(i*.11)
    local crouch=i>=20 and i<45
    s.own.CharacterMovement.bWantsToCrouch=i>=18 and i<43
    s.own.bIsCrouched=crouch
    local h=crouch and 70 or 100
    local x=120+math.max(0,i-80)*12
    local px,py,pz,pw=Boats.toWorld(ship,x,-243,16,42)
    s.own.loc,s.own.rot={X=px,Y=py,Z=pz+h},{Pitch=0,Yaw=pw,Roll=0}
    s.own.CharacterMovement.Velocity={X=900,Y=-10,Z=120}
    local n=#s.tx
    s:tick(10+i*.05)
    assert(#s.tx==n+1)
    local p=assert(Avatar.parsePose(s.tx[#s.tx]:sub(3)))
    assert((p[7]==1)==crouch)
    near(p[10],x) near(p[11],-243) near(p[12],16+h) near(p[13],42)
    near(p[8],i>80 and 240 or 0)
    local other={x=70,y=100,z=250,r=-ship.r,p=-ship.p,w=ship.w+20}
    local a,b,c,d=Avatar.inWorld(other,p[10],p[11],p[12],p[13],h)
    local tx,ty,tz,tw=Boats.toWorld(other,x,-243,16,42)
    near(a,tx) near(b,ty) near(c,tz+h) near(d,tw)
    local rx,ry=Boats.toDeck(ship,px,py,pz+h,pw)
    prev=math.max(prev,math.sqrt((rx-x)^2+(ry+243)^2))
  end
  assert(prev>14)
  s.deck=nil
  s.own.CharacterMovement.Velocity={X=300,Y=400,Z=170}
  s:tick(18)
  local p=Avatar.parsePose(s.tx[#s.tx]:sub(3))
  assert(#p==8 and p[8]==500)
  s:check()
end

-- The capsule shrinks by 30 cm as the player crouches. The mesh origin
-- stays at the foot of the capsule, including the interpolated frames.
do
  local s=fixture()
  local total,mid=0,0
  for i=0,200 do
    local t=i*.01
    local crouch=i>=40 and i<120
    if i%5==0 then s:tick(10+t,wire(0,0,crouch and "0,1" or "0,0",0,crouch and 70 or 100)) end
    s:draw(10+t)
    local a=s.peer
    local h=a.CapsuleComponent:GetScaledCapsuleHalfHeight()
    local p=a.loc
    local x,y,z=Avatar.onDeck(s.ship,p.X,p.Y,p.Z,a.rot.Yaw,h)
    near(x,0) near(y,0) near(z-h,0)
    near(h+a.Mesh.RelativeLocation.Z,-2)
    assert(not a.Mesh.anim.ShouldMove and a.Mesh.anim.IsCrouching==a.bIsCrouched)
    if i>=54 and i<=120 then assert(a.bIsCrouched) near(h,70) end
    if i<=40 or i>=134 then assert(not a.bIsCrouched) near(h,100) end
    if a.bIsCrouched then total=total+1 end
    if h>70.001 and h<99.999 then mid=mid+1 end
  end
  assert(total==80 and mid==8)
  s:check()
end

-- The legacy speed can oscillate even though the steps remain tiny. Aim
-- and jump/crouch states must still reach the graph. A real stride during
-- a craft must also make it through, then back to rest.
do
  local s=fixture()
  local function pose(i,x,v,flags,...)
    local now=10+i*.05
    s:tick(now,wire(x,v,flags,i==15 and 160 or 0),...)
    for f=0,4 do s:draw(now+f*.01) end
  end
  pose(0,0,38)
  local a=s.peer
  local anim,fx,m=a.Mesh.anim,a.CraftingFX,a.CharacterMovement
  assert(a.parent==s.ship.a and not a.collision and not a.bCanBeDamaged)
  assert(not m.tick and not m.bRunPhysicsWithNoController and a.Mesh.RelativeLocation.Z==-102)
  pose(1,3*math.sin(.2),6,nil,"v\t1\t@hands\trun\t420")
  near(anim.CraftWeight,.42)
  assert(fx.on and fx.starts==1)
  for i=2,70 do
    local flags=i==12 and "1,0" or i==20 and "0,1" or nil
    local target=i<8 and 420 or i<20 and 1000 or 850
    anim.CraftWeight=.03 -- another update between frames
    s:draw(10+i*.05-.005)
    near(anim.CraftWeight,i<=8 and .42 or i<=20 and 1 or .85)
    pose(i,3*math.sin(i*.20),i%2==0 and 52 or 9,flags,
      ("v\t%d\t@hands\trun\t%d"):format(i,target))
    near(anim.CraftWeight,target/1000)
    assert(not anim.ShouldMove and m.Velocity.X==0 and m.Velocity.Y==0 and m.Acceleration.X==0)
    if i==13 then assert(anim.IsFalling and m.MovementMode==3) end
    if i==21 then assert(anim.IsCrouching and a.crouch and a.bIsCrouched and m.bWantsToCrouch) end
    if i==16 then assert(math.abs(s.W.aim.yaw)>100) end
  end
  for i=71,84 do pose(i,15*(i-70),300) end
  assert(anim.ShouldMove and not anim.IsFalling and not anim.IsCrouching)
  near(anim.GroundSpeedForward,150,.1) near(anim.GroundSpeedRight,0)
  near(anim.CharacterVelocity.Y,300,.1)
  near(m.Velocity.X,0) near(m.Velocity.Y,300,.1)
  assert(m.Acceleration.Y>0 and m.Acceleration.Y<=2048 and m.Acceleration.Z==0)
  near(anim.CraftWeight,.85)
  for i=85,90 do pose(i,210-15*(i-84),300) end
  assert(anim.ShouldMove and m.Velocity.Y<0 and anim.GroundSpeedForward<0 and fx.starts==1)
  for i=91,94 do pose(i,120,0) end
  assert(not anim.ShouldMove and m.Velocity.Y==0 and anim.CraftWeight==.85)
  pose(95,120,0,nil,"v\t71\t@hands\tend\t0")
  assert(not fx.on and fx.stops==1 and anim.CraftWeight==.075)
  local logs,weights,drift=0,0,false
  for _,l in ipairs(s.logs) do
    if l:find("avatar7 ",1,true) then logs=logs+1 end
    if l:find("fab7 hands ",1,true) then
      weights=weights+1
      if l:find("drift=[1-9]") then drift=true end
    end
  end
  assert(logs>=1 and logs<=2 and weights>=2 and weights<=4 and drift)
  assert(a.moves>440 and s.frames>440)
  s:check()
end

-- The controllerless graph keeps returning towards idle even during
-- playback. Compensate between network arrivals, allow an intentional
-- reduction, then let the graph itself lower the arm on a real end.
do
  local s=fixture()
  s:tick(10,wire(0,0))
  local a=s.peer
  local fx,anim=a.CraftingFX,a.Mesh.anim
  anim.HasController,anim.CraftWeight=false,0
  s:tick(10.1,"v\t1\t@hands\trun\t830")
  assert(fx.on and anim.CraftWeight>0 and anim.CraftWeight<.1)
  local last=anim.CraftWeight
  for i=1,42 do
    local now=10.1+i*.025
    anim.CraftWeight=last*.857
    if i==7 then s:tick(now,"v\t2\t@hands\trun\t1000") end
    if i==29 then s:tick(now,"v\t3\t@hands\trun\t600") end
    s:draw(now)
    local cur=anim.CraftWeight
    assert(cur-last<=.08751 and last-cur<=.12501)
    if i<29 then assert(cur>=last) end
    if i>=13 and i<29 then near(cur,1) end
    if i>=33 then near(cur,.6) end
    last=cur
  end
  s:tick(11.2,"v\t4\t@hands\tend\t0")
  assert(not fx.on and fx.stops==1 and s.W.fab4.playing)
  near(anim.CraftWeight,.6)
  for i=1,12 do
    anim.CraftWeight=.6*.75^i
    s:draw(11.2+i*.05)
    near(anim.CraftWeight,.6*.75^i)
  end
  s:draw(12.21)
  assert(not s.W.fab4.playing and anim.CraftWeight==0 and fx.stops==1)
  s:check()
end

-- Synthetic execution of a confirmed animation callback. Recheck the
-- exact owner, animation instance and live queue inside the callback.
do
  local savedHook,clock=RegisterHook,os.clock
  local scene=fixture()
  local callback,registered=nil,0
  os.clock=function() return scene.now end
  RegisterHook=function(event,cb)
    assert(event=="/Game/Characters/Mannequins/Animations/ABP_Manny_New.ABP_Manny_New_C:BlueprintUpdateAnimation")
    registered,callback=registered+1,cb
    return 5,5
  end
  scene:tick(10,wire(0,0))
  local actor=scene.peer
  local anim=actor.Mesh.anim
  anim.HasController,anim.CraftWeight=false,0
  function anim:TryGetPawnOwner() return actor end
  local function graph(a) callback({get=function()return a end}) end
  scene:tick(10.05,"v\t1\t@hands\trun\t1000")
  assert(registered==1)
  for i=1,50 do
    scene:draw(10.05+i*.02)
    local target=anim.CraftWeight
    anim.CraftWeight=target*.857
    graph(anim)
    near(anim.CraftWeight,target)
    graph(scene.own.Mesh.anim)
    near(scene.own.Mesh.anim.CraftWeight,.075)
  end
  near(anim.CraftWeight,1)
  local h=scene.W.fab4.playing
  assert(h.updates==50 and h.repairs==50 and h.n<25 and h.missed==0)
  near(h.nativeMax,.143)
  -- If the graph stops reporting, return to the frame fallback.
  anim.CraftWeight=.31
  scene:draw(11.1)
  near(anim.CraftWeight,1)
  anim.CraftWeight=.54
  anim.HasController=true
  graph(anim)
  near(anim.CraftWeight,.54)
  anim.HasController=false
  function anim:TryGetPawnOwner() return scene.own end
  graph(anim)
  near(anim.CraftWeight,.54)
  function anim:TryGetPawnOwner() return actor end
  actor.controller=scene.pc
  graph(anim)
  near(anim.CraftWeight,.54)
  actor.controller=nil
  actor.VoyageFabricator.busy=true
  graph(anim)
  near(anim.CraftWeight,.54)
  actor.VoyageFabricator.busy=false
  actor.Mesh.anim=scene:anim()
  graph(anim)
  near(anim.CraftWeight,.54)
  actor.Mesh.anim=anim
  graph(anim)
  near(anim.CraftWeight,1)
  scene:tick(11.2,"v\t2\t@hands\tend\t0")
  anim.CraftWeight=.6
  graph(anim)
  near(anim.CraftWeight,.6)
  scene:draw(12.3)
  near(anim.CraftWeight,0)
  scene:tick(12.35,"v\t3\t@hands\trun\t900")
  assert(registered==1)
  scene.now=14.56
  anim.CraftWeight=.23
  graph(anim)
  near(anim.CraftWeight,.23)
  scene.W.fab4:reset()
  near(anim.CraftWeight,0)
  anim.CraftWeight=.17
  graph(anim)
  near(anim.CraftWeight,.17)
  scene:check()
  RegisterHook,os.clock=savedHook,clock
end

-- Unsupported builds still display the network cue. Never retry
-- registration on every frame or every new confirmation packet.
do
  local saved,calls=RegisterHook,0
  RegisterHook=function() calls=calls+1 error("no hook support") end
  local s=fixture()
  s:tick(10,wire(0,0))
  local anim=s.peer.Mesh.anim
  anim.HasController,anim.CraftWeight=false,0
  s:tick(10.1,"v\t1\t@hands\trun\t900")
  for i=1,40 do
    if i==20 then s:tick(10.5,"v\t2\t@hands\trun\t1000") end
    anim.CraftWeight=anim.CraftWeight*.85
    s:draw(10.1+i*.02)
  end
  assert(calls==1 and s.W.fab4.bound==false and s.peer.CraftingFX.starts==1)
  near(anim.CraftWeight,1)
  s:draw(12.6)
  assert(not s.W.fab4.playing and not s.peer.CraftingFX.on)
  near(anim.CraftWeight,0)
  RegisterHook=saved
  s:check()
end

-- A local task or pre-existing effect must never be taken over, even
-- when a valid remote command is pending for the same mannequin.
do
  local s=fixture()
  s:tick(10,wire(0,0))
  local a=s.peer
  local q,fx,anim=a.VoyageFabricator,a.CraftingFX,a.Mesh.anim
  q.ItemQueue[1]={}
  s:tick(10.1,"v\t1\t@hands\trun\t1000")
  assert(fx.starts==0 and anim.CraftWeight==.075)
  q.ItemQueue[1],q.busy=nil,true
  s:tick(10.2)
  assert(fx.starts==0 and anim.CraftWeight==.075)
  q.busy,q.owner=false,s.own
  s:tick(10.3)
  assert(fx.starts==0 and anim.CraftWeight==.075)
  q.owner,a.bCraftingFXActive=a,true
  s:tick(10.4)
  assert(fx.starts==0 and anim.CraftWeight==.075)
  a.bCraftingFXActive=false
  s:tick(10.5)
  assert(fx.starts==1 and anim.CraftWeight==1 and a.bCraftingFXActive==false and #q.ItemQueue==0)
  q.busy,a.bCraftingFXActive,anim.CraftWeight=true,true,.45
  s:draw(10.55)
  s:tick(10.6,"v\t2\t@hands\tend\t0")
  assert(fx.stops==0 and fx.on and anim.CraftWeight==.45 and a.bCraftingFXActive and q.busy)
  s:check()
end

-- The base equipment class may be present in an unused, visible slot.
-- Compare the actual sender's outgoing layer to the live graph state.
do
  local id=0
  local function object(label)
    id=id+1
    local o={ue=true,id=id}
    function o:IsValid() return true end
    function o:GetAddress() return self.id end
    function o:GetFullName() return "Class "..label end
    function o:GetFName() return {ToString=function()return label end} end
    function o:IsActorBeingDestroyed() return false end
    function o:K2_GetRootComponent() end
    function o:K2_GetComponentsByClass() return {} end
    return o
  end
  local env=setmetatable({type=function(v)
    return type(v)=="table" and v.ue and "userdata" or type(v)
  end,StaticFindObject=function(path)return object(path)end,print=function()end},{__index=_G})
  local gear=assert(loadfile(dir.."/gear.lua","t",env))()
  local path="/Game/Characters/Mannequins/Animations/ABP_Equipment_Base.ABP_Equipment_Base_C"
  local base,other=object(path),object("/Game/Equipment/Tool.Tool_C")
  local pawn,anim=object("Pawn"),object("Animation")
  local slot,holster=object("Slot"),object("Holder")
  local cls=object("ABP_Manny_New_C")
  function anim:GetClass() return cls end
  function anim:GetLinkedAnimLayerInstanceByClass(c,allowSubclasses)
    assert(c==base and allowSubclasses==false)
    if self.unknown then error("missing method") end
    return self.link
  end
  pawn.Mesh,pawn.WeaponHolsterComponent={GetAnimInstance=function()return anim end},holster
  function holster:GetSlotActor(i) if i==0 then return slot end end
  local function scan(t,want)
    local wire
    gear.forget()
    gear.scan(pawn,t,function(msg) if msg:sub(1,2)=="B\t" then wire=msg:sub(3) end end)
    assert(wire==want)
  end
  slot.EquipmentAnimationBlueprint=base
  anim.bHasActiveSlotActor=false
  scan(1,"-")
  anim.link=object("LinkedLayer")
  scan(2,path)
  anim.link,anim.bHasActiveSlotActor=nil,true
  scan(3,path)
  anim.bHasActiveSlotActor,anim.unknown=false,true
  scan(4,path)
  slot.EquipmentAnimationBlueprint=other
  scan(5,"/Game/Equipment/Tool.Tool_C")
end

-- Uneven packet delivery and steady walking at 120 render samples/s.
-- Start, stop, and jump remain bounded by the short playback window.
do
  local track=Avatar.track()
  local n,prev,sq,count,maxStep=0,nil,0,0,0
  for i=0,480 do
    local now=i/120
    while n<=72 and n*.05+({0,.015,-.012,.008,-.010})[n%5+1]<=now do
      local at=n*.05+({0,.015,-.012,.008,-.010})[n%5+1]
      track:push{at=at,x=n*16,y=1,z=0,yaw=179,pitch=0,source=320,frame="A"}
      n=n+1
    end
    local p=track:read(now)
    if now>=.5 and now<=3.6 then
      assert(p.moving)
      local speed=(p.x-prev)*120
      sq,count=sq+(speed-320)^2,count+1
      maxStep=math.max(maxStep,math.abs(speed-320))
    end
    if now>3.90 then assert(not p.moving and p.speed==0) near(p.x,72*16) end
    prev=p.x
  end
  assert(maxStep<1 and math.sqrt(sq/count)<.1,("bad jitter %.2f"):format(maxStep))
  print(("PASS 320 cm/s stride, jittered arrivals, RMS error %.4f cm/s"):format(math.sqrt(sq/count)))
end

-- Two missing updates in each group of eight. Wait at the end of
-- available data, then recover without a one-frame surge.
do
  local track=Avatar.track()
  local prev,peak,target=nil,0,0
  for i=0,480 do
    local now=i/120
    if i%6==0 and i%48~=24 and i%48~=30 then
      target=now*320
      track:push{at=now,x=target,y=0,z=0,yaw=0,pitch=0,source=320,frame="A"}
    end
    local p=track:read(now)
    assert(p.x<=target+1e-6)
    if prev then
      assert(p.x>=prev-1e-6)
      peak=math.max(peak,(p.x-prev)*120)
    end
    prev=p.x
  end
  assert(peak>320 and peak<=416.01)
  near(track:read(4.3).x,target)
  print(("PASS two dropped poses per eight, peak %.1f cm/s at 320 cm/s"):format(peak))
end

-- Four missing poses leave a short period with no fresh animation. On
-- the next update, retain bounded catch-up even after the gait stopped.
do
  local track=Avatar.track()
  local prev,peak,stale=nil,0,false
  for i=0,240 do
    local t=i/120
    if i%6==0 and (i<=60 or i>=90) then
      track:push{at=t,x=t*320,y=1,z=0,yaw=0,pitch=0,source=320,frame="A"}
    end
    local p=track:read(t)
    if prev then peak=math.max(peak,(p.x-prev)*120) end
    if i>86 and i<90 and not p.moving then stale=true end
    prev=p.x
  end
  assert(stale and peak>320 and peak<=416.01)
  near(prev,(2-.110)*320)
end

-- Early delivery puts playback ahead of the arrival clock. Then turn
-- around. Each segment must keep enough playback time to show the turn.
do
  local t=Avatar.track()
  for i,row in ipairs({{0,0},{.05,16},{.09,32},{.13,48},{.17,64},{.21,80},{.25,67.2}}) do
    local prior=t.latest
    t:push{at=row[1],x=row[2],y=1,z=0,yaw=0,pitch=0,source=320,frame="A"}
    if i==7 then
      assert(t.latest.vx<0 and t.latest.at-prior.at>=.02999)
      near(t:read(.36).x,80)
      near(t:read(.39).x,67.2)
    end
  end
end

-- Explicit hysteresis, packet bursts, discontinuities, no stale locomotion.
do
  local track=Avatar.track()
  local function push(t,x,v,deck,yaw)
    track:push{at=t,x=x,y=0,z=0,source=v,frame=deck,yaw=yaw or 0,pitch=3}
    return track.latest
  end
  assert(not push(0,0,200,"A",179).moving)
  assert(push(.05,4,80,"A",-179).moving)
  near(math.abs(track:read(.135).yaw),180)
  assert(push(.10,4.7,14,"A").moving)
  assert(not push(.15,5.1,8,"A").moving)
  assert(not push(.20,5.8,14,"A").moving)
  assert(push(.25,7.3,30,"A").moving)
  assert(not push(.3,100,350,"B").moving)
  assert(not push(.3,110,350,"B").moving)
  assert(push(.35,130,400,"B").moving)
  assert(not push(.4,5000,400,"B").moving)
  near(track:read(.4).x,5000)
  assert(not push(.45,15,300,nil).moving)
  assert(not push(1,115,300,nil).moving)
  assert(not push(.8,116,300,nil).moving)
  for _,v in ipairs({"1,2,3,4,5,0,1,-4","1,2,3,4,5,0,3,1","1,2,3,4,5,0,1,nan",
    "1,2,3,4,5,0,1,1e3","0x1,2,3,4,5,0,1,12",
    "1,2,3,4,5,0,1,5,z,1,2,3","1,2,3,4,5,0,1,3,../../,1,2,3,4","1,2,3,4,5,0,1,3,A,1,2,3,1e900"}) do
    assert(not Avatar.parsePose(v))
  end
end

-- Board a ship, jump, leave its coordinate system while airborne, land
-- and board again. Do not skip the buffered part of a continuous stride.
do
  local s,tx=fixture(),fixture()
  s.ship.p,s.ship.r,s.ship.w=0,0,90
  tx.ship=s.ship
  local prev,seenUp,seenDown=nil,false,false
  for i=0,240 do
    local t=i/100
    if i%5==0 then
      local x,y,z=300*t,80,200
      local jumping=t>=.8 and t<1.6
      if jumping then z=z+500*(t-.8)*(1.6-t) end
      tx.own.loc={X=x,Y=y,Z=z}
      tx.own.CharacterMovement.fall=jumping
      tx.own.CharacterMovement.Velocity={X=300,Y=0,Z=0}
      tx.deck=(t>=.4 and t<1.1 or t>=1.9) and "Barge" or nil
      tx:tick(10+t)
      s:tick(10+t,tx.tx[#tx.tx])
    end
    s:draw(10+t)
    local a=s.peer
    if i>=20 then
      near(a.loc.X,300*(t-.110),.01) near(a.loc.Y,80)
      near(a.CharacterMovement.Velocity.X,300,.01)
      assert(a.Mesh.anim.ShouldMove)
      if prev then near(a.loc.X-prev.X,3,.01) assert(math.abs(a.loc.Z-prev.Z)<=4.01) end
      prev=a.loc
      if a.Mesh.anim.IsFalling then
        near(a.Mesh.anim.GroundSpeedUp,a.CharacterMovement.Velocity.Z*.5)
        if a.CharacterMovement.Velocity.Z>0 then seenUp=true end
        if a.CharacterMovement.Velocity.Z<0 then seenDown=true end
      end
    end
  end
  assert(seenUp and seenDown and not s.peer.Mesh.anim.IsFalling)
  s:check()
  tx:check()
end

-- Same crossing with separate waves. At the barge centre the waterlines
-- differ by 140 cm. At this player's feet the opposite rolls add 38 cm.
do
  local rx,tx=fixture(),fixture()
  local a,b=tx.ship,rx.ship
  a.z,b.z,a.r,b.r,a.p,b.p=370,230,6,-6,0,0
  local originX,originY,originZ=Boats.toWorld(a,0,-180,112,0)
  local prev,peak,vertical=nil,0,0
  for i=0,260 do
    local t=i*.01
    if i%5==0 then
      tx.deck=(i>=40 and i<110 or i>=190) and "Barge" or nil
      local jumping=i>=80 and i<160
      local lift=jumping and 500*(t-.8)*(1.6-t) or 0
      tx.own.loc={X=originX,Y=originY+300*t,Z=originZ+100+lift}
      tx.own.CharacterMovement.Velocity={X=0,Y=300,Z=0}
      tx.own.CharacterMovement.fall=jumping
      tx:tick(10+t)
      rx:tick(10+t,tx.tx[#tx.tx])
    end
    rx:draw(10+t)
    local p=rx.peer.loc
    if prev and i>20 then
      local dx,dy,dz=p.X-prev.X,p.Y-prev.Y,p.Z-prev.Z
      peak=math.max(peak,math.sqrt(dx*dx+dy*dy+dz*dz))
      vertical=math.max(vertical,math.abs(rx.peer.CharacterMovement.Velocity.Z))
      assert(rx.peer.Mesh.anim.ShouldMove)
      near(dy,3,.01)
    end
    prev=p
  end
  assert(peak<13 and vertical>300 and vertical<400)
  local x,y,z=Boats.toWorld(b,300*(2.6-.110),-180,112,0)
  near(prev.X,x,.02) near(prev.Y,y,.02) near(prev.Z,z+100,.02)
  tx:check() rx:check()
  print(("PASS crossing independent waves, largest 10 ms step %.2f cm, jump velocity %.1f cm/s"):format(peak,vertical))
end

-- A vertical jump against gravity projects sideways in deck coordinates.
-- Suppress only the spurious gait, preserving the full rise and fall.
do
  local rx,tx=fixture(),fixture()
  tx.ship.r,tx.ship.p=9,0
  rx.ship=tx.ship
  local x,y,z=Boats.toWorld(tx.ship,10,-80,112,0)
  local top,air=0,0
  for i=0,180 do
    local t=i*.01
    if i%5==0 then
      local jump=i>=40 and i<120
      local lift=jump and 500*(t-.4)*(1.2-t) or 0
      tx.own.CharacterMovement.fall=jump
      tx.own.loc={X=x,Y=y,Z=z+100+lift}
      tx:tick(10+t)
      local raw=tx.tx[#tx.tx]
      local p=assert(Avatar.parsePose(raw:sub(3)))
      near(p[8],0)
      rx:tick(10+t,raw)
    end
    rx:draw(10+t)
    local a=rx.peer
    assert(not a.Mesh.anim.ShouldMove)
    if a.Mesh.anim.IsFalling then air=air+1 end
    near(a.loc.X,x,.02) near(a.loc.Y,y,.02)
    top=math.max(top,a.loc.Z-z-100)
  end
  near(top,80,.02)
  assert(air>65 and not rx.peer.Mesh.anim.IsFalling)
  tx:check() rx:check()
end

-- The angle can change while the player's feet are off the floor. Even
-- when the jump extends a metre above the deck, retain a genuine stride.
for _,speed in ipairs({0,240}) do
  local s=fixture()
  local ship=s.ship
  local rawPeak=0
  local previous
  for i=0,36 do
    local t=i*.05
    local air=i>=8 and i<24
    ship.r,ship.p,ship.z=10*math.sin(6*t),5*math.cos(5*t),300+110*math.sin(2*t)
    local x,y,z=Boats.toWorld(ship,10+speed*t,-80,112,0)
    local lift=air and 625*(t-.4)*(1.2-t) or 0
    s.own.loc={X=x,Y=y,Z=z+100+lift}
    s.own.CharacterMovement.fall=air
    s:tick(10+t)
    local p=assert(Avatar.parsePose(s.tx[#s.tx]:sub(3)))
    if previous then
      near(p[8],speed)
      local distance=math.sqrt((p[10]-previous[10])^2+(p[11]-previous[11])^2)
      rawPeak=math.max(rawPeak,distance/.05)
    end
    previous=p
  end
  assert(rawPeak>50)
  s:check()
end

-- The presence guard uses the same upright projection, keeping original
-- wire time, position, freshness and distance bounds. Legacy adapters may
-- expose only deck.toWorld.
do
  local s=fixture()
  s.ship.r,s.ship.w=20,0
  s:tick(10,wire(0,0))
  local peer=require("peer_presence").new(function()end,s.W)
  local fallback=require("peer_presence").new(function()end,{deck=Boats,boatPose=s.W.boatPose})
  for _,h in ipairs({100,70}) do
    local x,y,z=Avatar.inWorld(s.ship,10,20,h,0,h)
    local raw=("%.6f,%.6f,%.6f,0,0,0,%d,0,Barge,10,20,%d,0"):format(x,y,z,h==70 and 1 or 0,h)
    local ox,oy,oz=Boats.toWorld(s.ship,10,20,h,0)
    local dist=math.sqrt((x-ox)^2+(y-oy)^2+(z-oz)^2)
    local function shift(r)
      return x+(x-ox)*r/dist,y+(y-oy)*r/dist,z+(z-oz)*r/dist
    end
    peer:pose(11,raw)
    fallback:pose(11,raw)
    assert(peer.last.t==11 and peer.last.crouch==(h==70) and peer.last.dz==h)
    assert(peer:aligned(11.1,shift(94)) and not peer:aligned(11.1,shift(96)))
    assert(not peer:aligned(11.61,x,y,z))
    assert(fallback:aligned(11.1,ox,oy,oz) and not fallback:aligned(11.1,shift(94)))
    assert(peer.last.t==11)
  end
end

-- Loss, reset, replacement, controller takeover and a missing frame hook.
do
  local s=fixture()
  s:tick(10,wire(0,0))
  local a=s.peer
  for i=1,10 do s:tick(10+.05*i,wire(i*15,300)) end
  assert(s.frames==0 and a.moves>=10 and a.Mesh.anim.ShouldMove)
  s:tick(10.55,wire(160,200), "v\t1\t@hands\trun\t770")
  assert(a.CraftingFX.on)
  local replacement=s:anim()
  replacement.CraftWeight=.2
  a.Mesh.anim=replacement
  s:draw(10.60)
  near(replacement.CraftWeight,.77)
  s:draw(12.60)
  assert(not a.CraftingFX.on and replacement.CraftWeight==.2 and not replacement.ShouldMove)
  s:tick(12.7,"P\t1,2,3,4,5,0,0,0")
  assert(not a.parent)
  s:draw(12.75)
  near(a.loc.X,1)
  s:tick(12.8,wire(10,0))
  s:draw(12.82)
  assert(a.parent==s.ship.a)
  local moves=a.moves
  a.controller=s.pc
  s:tick(12.9,wire(40,100),"v\t2\t@hands\trun\t550")
  s:draw(12.93)
  assert(not a.CraftingFX.on and a.moves==moves and replacement.CraftWeight==.2)
  a.controller=nil
  s:tick(19)
  assert(a.invalid and not s.W.avatar() and not s.W.aim)
  s:tick(19.1,wire(500,300))
  assert(s.peer~=a and not s.peer.Mesh.anim.ShouldMove)
  s.W.onReset()
  assert(not s.W.avatar())
  s:check()
  s=fixture()
  s.returnOwn=true
  s:tick(10,wire(1,120))
  assert(not s.W.avatar())
  s:check()
end
print("PASS upright deck reference, measured gait, graph fields, craft readback, cleanup and fallback")

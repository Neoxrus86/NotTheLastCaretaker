-- Start with no Night in the guest world's SwarmTemplates. A first native
-- spawn can register a loaded asset. Lua must never edit the list directly.
local E,V = require("enemy_sync"),require("swarm_view")
local kind="DA_SwarmTemplate_Night"
local path="/Game/Data/SwarmTemplates/"..kind.."."..kind
local function obj(id,name)
  local o={}
  function o:IsValid() return not self.invalid end
  function o:GetAddress() return id end
  function o:GetFName() return {ToString=function()return name end} end
  function o:GetFullName() return name end
  function o:IsActorBeingDestroyed() return false end
  return o
end
local function scenario(mode)
  local now,calls,reads,queued=2,0,0
  local w,other,pawn,pc,gi=obj(1),obj(2),obj(3),obj(4),obj(5)
  local asset,copy=obj(6,kind),obj(7,kind)
  local spawner,kismet=obj(8,"BP_Night_Swarm_Spawner_C"),obj(9)
  local cls=obj(10,mode=="class" and "Foreign" or "VoyageSwarmTemplate")
  local h=obj(11,"SwarmHandler")
  local t1,t2=obj(12,"DA_SwarmTemplate_Electricity"),obj(13,"DA_SwarmTemplate_Growth_Light")
  function asset:GetClass()return cls end
  function asset:GetFullName()return "VoyageSwarmTemplate "..(mode=="path" and "/Game/Untrusted/"..kind or path) end
  function h:GetWorld()return w end
  function pc:GetWorld()return w end
  function pc:IsLocalController()return true end
  function pawn:K2_GetActorLocation()return {X=0,Y=0,Z=0} end
  function gi:GetCurrentState()return {ToString=function()return "Playing" end}end
  function spawner:GetWorld()return mode=="world" and other or w end
  function spawner:GetClass()return spawner end
  function kismet:K2_IsTimerPaused(o,fn)
    assert(o==spawner and fn=="SpawnEvent")
    return mode~="timer"
  end
  pc.Pawn=pawn
  local names={t1,t2}
  if mode=="registered" or mode=="duplicate" then names[3]=asset end
  if mode=="duplicate" then names[4]=copy end
  h.SwarmTemplates=setmetatable({},{
    __len=function()return #names end,
    __index=function(_,i)assert(i>=1 and i<=#names);return names[i] end,
    __newindex=function()error("Lua wrote to the native registration list") end,
  })
  h.InstancedMeshComponents={t1,t2}
  h.ActiveParticles,h.FreeParticles,h.UnloadedParticles,h.Particles={0},{1},{},{{SwarmTemplate=mode=="existing" and asset or t1,
      Location={X=-6000,Y=0,Z=0},Velocity={X=0,Y=0,Z=0}}}
  local view=V.new(function()end)
  function FindFirstOf(name)
    if name=="VoyageGameInstance" then return gi end
    if name=="VoyagePlayerController" then return pc end
    error(name)
  end
  function FindAllOf(name)
    if name=="VoyageSwarmHandler" then return {h} end
    if name=="VoyageSwarmTemplate" then
      reads=reads+1
      if mode=="empty" then return {} end
      if mode=="ambiguous" then return {t1,asset,t2,copy} end
      return {t1,t2,asset}
    end
    if name=="BP_Night_Swarm_Spawner_C" then return mode=="no-timer" and {} or {spawner} end
    error(name)
  end
  function StaticFindObject(p)
    if p=="/Script/Engine.Default__KismetSystemLibrary" then return kismet end
    assert(p==path)
    if mode=="not-loaded" then return nil end
    return mode=="foreign" and copy or asset
  end
  function h:SpawnParticle(args)
    calls=calls+1
    assert(args.SwarmTemplate==asset and args.Location.X==1450)
    if mode=="failed" then return -1 end
    local function activate()
      if mode~="no-registration" then names[3]=mode=="wrong-register" and copy or asset end
      self.InstancedMeshComponents[3]=asset
      self.ActiveParticles[2]=1
      self.FreeParticles={}
      self.Particles[2]=args
    end
    if mode=="queued" or mode=="absent" then queued=activate else activate() end
    if mode~="no-hook" then view:spawnEvent("11/1") end
    return 1
  end
  local mate={x=0,y=600,z=0,reported={x=0,y=600,z=0},actor=42,owner=3,blockContact=mode=="misaligned"}
  local receipts={}
  local e=E.new({now=function()return now end,nightSpawn=true,lifetime=true,
    shared=function()return mode~="independent" end,peer=function()return mate end,log=function()end,
    send=function(_,op,epoch,n,id,b,status)
      if op=="R" then assert(id==7 and b==11);receipts[#receipts+1]=status end
    end},view)
  assert(e:receive({"j","B","1-2","10","1","3","3","0","0","2"}))
  assert(e:receive({"j","S","1-2","11","7",kind,"1450","0","0"}))
  assert(e:receive({"j","N","1-2","11","7","11"}))
  e.mate=mate
  now=now+.1
  assert(e:receive({"j","S","1-2","12","7",kind,"1450","0","0"}))
  local s=assert(view:scan(w,pawn,h,now,true))
  e:tryBirth(now,s)
  assert(#receipts==0 or receipts[1]~="bound")
  if queued then
    local pending=assert(e.waiting)
    local mobs={reserved=function() return false end}
    for i=1,3 do
      now=now+.02
      e.nextScan=now
      e:tick(now,w,pawn,h,mobs)
      assert(e.waiting==pending and #receipts==0 and view.birthCount==1 and calls==1)
    end
    if mode=="queued" then queued() end
    now=now+.04
    e:tick(now,w,pawn,h,mobs)
    assert(not e.waiting)
    s=assert(view:scan(w,pawn,h,now+.01,true))
  else
    now=now+.1
    s=assert(view:scan(w,pawn,h,now,true))
    e:checkBirth(now,s)
    e:tryBirth(now,s)
  end
  assert(#receipts==1 and calls<=1)
  if mode=="first" or mode=="registered" or mode=="queued" then
    assert(calls==1 and receipts[1]=="bound" and not e.spawnFault and e.links[7].slot=="11/1")
    assert(e.stamped[7]==s.members["11/1"].life and names[3]==asset)
    assert(reads==(mode=="registered" and 0 or 1))
  elseif mode=="failed" or mode=="no-registration" or mode=="wrong-register" or mode=="no-hook" or mode=="absent" then
    assert(calls==1 and receipts[1]=="fault" and e.spawnFault and not e.links[7],mode)
  else
    assert(calls==0 and receipts[1]=="blocked" and not e.spawnFault and not e.links[7],mode)
  end
end
for _,m in ipairs({"first","registered","queued","absent","duplicate","class","path","world","timer","no-timer","empty","ambiguous",
                    "foreign","not-loaded","existing","independent","misaligned","failed","no-registration","wrong-register","no-hook"}) do
  scenario(m)
end
print("PASS first loaded Night registration, native queue, existing registration and 18 exclusions")

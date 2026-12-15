-- Execute real W.extras and ma.npcPose against controlled getters. Only
-- the rotation read can move. All other calls retain their order.
local dir,baseline=...
local function up(fn,key,...)
  for i=1,100 do
    local k,v=debug.getupvalue(fn,i)
    if not k then break end
    if k==key then
      if select("#",...)>0 then debug.setupvalue(fn,i,...) end
      return v
    end
  end
  error("missing "..key)
end

local t=10
local logs,seen,calls,wire={},{},{},{}
local env=setmetatable({os={clock=function()return t end},print=function(l)logs[#logs+1]=l end},{__index=_G})
local W=assert(loadfile(dir.."/world_sync.lua","t",env))()
local ma=up(W.tick,"ma")
local function note(k)
  calls[#calls+1]=k
  seen[k]=(seen[k] or 0)+1
end
local function noop() end
local net,core={role="H",connected=true},{connected=true}
local pawn={IsValid=function()return true end,
  K2_GetActorLocation=function()note("pawn");return {X=0,Y=0,Z=0}end}
local a={x=100,y=0,z=0,yaw=35}
function a:IsValid() note("valid");return not self.bad end
function a:IsActorBeingDestroyed() note("dying");return self.dying end
function a:K2_GetActorLocation()
  note("pos");assert(not self.bad and not self.dying)
  return {X=self.x,Y=self.y,Z=self.z}
end
function a:K2_GetActorRotation()
  note("rot");assert(not self.bad and not self.dying)
  if self.fail then error("getter",0) end
  return {Pitch=7,Yaw=self.yaw,Roll=-3}
end
local f={a=a,key="float"}
up(W.extras,"core",core)
up(W.extras,"pawn",pawn)
up(W.extras,"Net",net)
up(W.extras,"knocks",noop)
up(W.extras,"skySync",{tick=noop})
up(W.extras,"floatScan",1000)
up(W.extras,"floaters",{f})
W.water5={lead=noop,tick=noop}
W.field5={tick=noop}
W.send=function(line)note("send");wire[#wire+1]=line end
local function extras(at,expected)
  calls={}
  t=at
  W.extras(at)
  local path=table.concat(calls," ")
  if baseline then
    expected=expected:gsub("pos pawn rot send","pos rot pawn send"):gsub("pos pawn$","pos rot pawn")
  end
  assert(path==expected,path.." vs "..expected)
end
local skip="valid dying pos pawn"
local send=skip.." rot send"
extras(10,send)
assert(wire[1]=="f\tfloat\t100.0\t0.0\t0.0\t7.00\t35.00\t-3.00")
a.yaw=60
extras(10.1,"") -- original 200 ms schedule
extras(10.25,skip)
a.x=104
extras(10.5,skip) -- exactly 4 cm is still unchanged
extras(13,skip) -- exactly three seconds
extras(13.25,send)
assert(wire[2]=="f\tfloat\t104.0\t0.0\t0.0\t7.00\t60.00\t-3.00")
a.y,a.z=2,3
extras(13.5,send)
a.x,a.y,a.z=8000,0,0
extras(13.75,skip)
a.x=9000
extras(14,skip)
a.x=7999
extras(14.25,send)
net.role="C";extras(15,"")
net.role="H";core.connected=false;extras(16,"")
core.connected=true;a.bad=true;extras(17,"valid")
a.bad=nil;a.dying=true;extras(18,"valid dying")
a.dying=nil
local first=seen.rot
assert(first==(baseline and 9 or 4))
local old=f.sent
a.fail=true
assert(not pcall(W.extras,19))
assert(f.sent==old and f.t==14.25 and #wire==4)
a.fail=nil
extras(19.25,send)
assert(#wire==5 and f.t==19.25)
if not baseline then
  a.fail=true
  extras(19.5,skip) -- this branch must not depend on a getter that is unnecessary
  a.fail=nil
end

local shark="-41:BP_NPC_Shark_C"
local ordinary="42:BP_NPC_Fish_C"
local remote,approved=1e7,false
local npcRot=seen.rot
up(W.tick,"enemies",{motion={}})
up(ma.npcPose,"avatar",noop)
W.peer4={interest=function()note("interest");return remote end,
  target=function()note("target");return "C" end}
W.shark6={sample=function(_,actor,key,world,motion,now,rot)
  note("sample");assert(actor==a and key==shark and rot.Yaw==a.yaw)
  return approved and "observed" or nil
end}
local answers={}
local function pose(x,key,route,gap)
  a.x=x;t=t+1;calls={}
  local p=ma.npcPose(a,key)
  if baseline and route=="omit" then route="rot" end
  if route=="omit" then route="" end
  local path=table.concat(calls," ")
  assert(path=="valid dying pos pawn interest"..(route~="" and " "..route or ""),path)
  assert((gap and p and p.gap==gap) or (not gap and not p))
  if gap then assert(p.x==x and p.w==a.yaw and p.target=="C") end
  answers[#answers+1]=p and table.concat({p.x,p.w,p.gap,p.shark or "-"},",") or "-"
end
pose(100,ordinary,"rot target",.09)
pose(3500,nil,"rot target",.2)
pose(22000,ordinary,"rot target",.8)
pose(22001,ordinary,"omit")
pose(35000,nil,"omit")
pose(35001,shark,"")
pose(22500,shark,"rot sample")
approved=true
pose(35000,shark,"rot sample target",.18)
pose(26000,ordinary,"omit")
pose(23000,"-41:BP_NPC_Shark_Cx","omit")
remote=1000
pose(36000,ordinary,"rot target",.09)
remote=1e7
core.connected=false
pose(23000,shark,"omit")
core.connected=true
up(W.tick,"enemies",nil)
pose(23000,shark,"omit")
assert(#logs==0 and seen.sample==2)
local n=seen.rot-npcRot
assert(n==(baseline and 12 or 6))
print("PASS deferred rotation getters, NPC interest, shark sample and float refresh")
return table.concat(wire,"\n"),table.concat(answers,";"),first,n

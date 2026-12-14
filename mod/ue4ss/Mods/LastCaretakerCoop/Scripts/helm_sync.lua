-- The barge's two analogue controls are type 0 switches in a streamed
-- sublevel. Their boolean state is not the throttle or steering angle.
-- Only a fresh driving record may move a matching, unoccupied local pair.
local H={}
H.__index=H
local function id(x)if x and x:IsValid()then return x:GetAddress()end end
local function name(x)return x:GetFName():ToString()end
local function cls(x)return name(x:GetClass())end
local function valid(v)return type(v)=="number" and v>=-1 and v<=1 end
local function barge(b)
  return id(b) and not b:IsActorBeingDestroyed() and cls(b)=="BP_Boat_Barge_C"
      and name(b):match("^BP_Boat_Barge_C%d+$") and id(b:GetWorld())
end
local function identify(o,b)
  if not id(o) or o:IsActorBeingDestroyed() or id(o:GetOwner())~=id(b)
      or cls(o)~="BP_Module_Generic_Switch_C" or o.SwitchType~=0 or not o.AllowNegative then return end
  local k=o.OutputDataKey:ToString()
  if k~="Throttle" and k~="Steering" then return end
  local p=o:GetAttachParentActor()
  if not id(p) or p:IsActorBeingDestroyed() or cls(p)~="BP_"..k.."_C"
      or not id(p.Switch) or id(p.Switch.ChildActor)~=id(o) then return end
  if name(o):match("^"..name(b).."LevelInstanceBP_"..k.."_C_%d+BP_Module_Generic_Switch_CSwitch$") then
    return k
  end
end
function H.analogue(o)
  local b=o:GetOwner()
  return barge(b) and identify(o,b)~=nil
end
-- Possess alone hands the camera back but leaves the driver attached.
-- Let the native exit release the seat and its parent in the same action.
function H.exit(b,ctl)
  if not id(b) or not id(ctl) or id(ctl.Pawn)~=id(b) or b:IsActorBeingDestroyed() then return end
  local driver=b.Driver
  if not id(driver) or id(driver)==id(b) or id(driver)~=id(b:GetDriver())
      or not id(b:GetWorld()) or id(driver:GetWorld())~=id(b:GetWorld()) then return end
  b:OnExitVehicle()
  return id(ctl.Pawn)==id(driver) and not id(b.Driver)
end
function H.read(b)
  if not barge(b) or not id(b.Driver) then return end
  local v,r=b:GetThrottleActual(),b:GetSteeringActual()
  if valid(v) and valid(r) then return v,r end
end
local function find(b)
  local pair={}
  for _,s in pairs(FindAllOf("BP_Module_Generic_Switch_C") or {}) do
    local ok,k=pcall(identify,s,b)
    if ok and k then
      if pair[k] then return end
      pair[k]={a=s,id=id(s)}
    end
  end
  if pair.Throttle and pair.Steering then return pair end
end
local function verified(c,b,k)
  local o=c.a
  return id(o)==c.id and identify(o,b)==k and valid(o.Value)
end
local function apply(c,v)
  local o=c.a
  if o.IsLocked or o.GrabbedLast then c.written=nil;return end
  if math.abs(o.Value-v)<.002 then return end
  o:SetValue(v,true)
  if valid(o.Value) and math.abs(o.Value-v)<.01 then
    c.written=o.Value
    o:WakeUp()
  end
end
local function off(c,b,k)
  if c.written and verified(c,b,k) and not c.a.GrabbedLast and not c.a.IsLocked
      and math.abs(c.a.Value-c.written)<.002 and math.abs(c.written)>.001 then
    c.a:SetValue(0,true)
    c.a:WakeUp()
  end
end
function H.new(log)return setmetatable({log=log,due=0},H)end
function H:release(localPilot)
  local b=self.owner
  if not localPilot and self.pair and id(b)==self.bid and not id(b.Driver) then
    for k,c in pairs(self.pair)do pcall(off,c,b,k)end
  end
  self.owner,self.bid,self.pair,self.moving,self.due=nil,nil,nil,nil,0
end
function H:tick(b,r,now,localPilot)
  if not barge(b) then
    if self.owner==b then self:release() end
    return
  end
  if self.bid and self.bid~=id(b) then self:release() end
  if localPilot or id(b.Driver) then self:release(true);return end
  if not r or not valid(r.throttle) or not valid(r.steering) then
    self:release();return
  end
  if not self.pair then
    if now<self.due then return end
    self.due=now+2
    self.pair,self.owner,self.bid=find(b),b,id(b)
    if not self.pair then return end
  end
  local t,s=self.pair.Throttle,self.pair.Steering
  if not verified(t,b,"Throttle") or not verified(s,b,"Steering") then self:release();return end
  local v=b.AnchorsDropped and 0 or r.throttle
  apply(t,v)
  apply(s,r.steering)
  local moving=math.abs(v)>.01 or math.abs(r.steering)>.01
  if moving and not self.moving then self.log("helm6 following remote controls")end
  self.moving=moving
end
return H

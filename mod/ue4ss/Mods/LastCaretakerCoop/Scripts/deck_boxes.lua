-- Slow deck drift of a new player box. Follow the host without taking
-- a hand lease, teleporting, detaching any actor or disabling collision.
-- d6 host chest-session key sequence L|V x y z yaw (millimetres, 0.1 degree).
local D={}
D.__index=D
local BOX="BP_Inventory_PlayerBox_Small_C"
local BOAT="BP_Boat_Barge_C"
local function valid(x,max)
  return type(x)=="number" and x>=-max and x<=max
end
local function eligible(k)
  return type(k)=="string" and #k<=64 and k:match("^new[HC]%-?%d+:"..BOX.."$")
end
local function usable(s,k,now)
  local c=s.c
  local b=s.boxes.boxes[k]
  if not b or not b.h or b.blocked or b.creating or b.resume or b.pending or b.pair or not b.h.a
      or not c.connected or c.modTomb[k] or c.modEndQ[k] or c.modNewQ[k] or c.held==k or c.trail[k]
      or c.cargo.localUntil[k] or c.remoteT and c.remoteT[k] and now-c.remoteT[k]<2
      or not rawequal(c.movers[k],b.h.a) then return end
  return b
end
local function inside(p)
  return p and valid(p.x,1750) and valid(p.y,689) and valid(p.yaw,360) and valid(p.z,360) and p.z>35
end
local function track(a,b)
  local dt=b.t-a.t
  local dx,dy=b.x-a.x,b.y-a.y
  if dt>=.09 and dt<=.44 and math.abs(a.z-b.z)<17 and dx*dx+dy*dy<(53*dt)^2 then
    return dx/dt,dy/dt
  end
end
local function same(a,b)
  -- Chest:add can replace the native handle IN PLACE in an existing box.
  return a and b and a.box==b and rawequal(a.handle,b.h) and rawequal(a.actor,b.h.a)
end
local function turn(p,q)
  return math.abs((p.yaw-q.yaw+180)%360-180)
end
function D.new(core,chests,sample,drive)
  return setmetatable({c=core,boxes=chests,sample=sample,drive=drive,
    senders={},receivers={},serial={},correction={},queue={},next=0},D)
end
function D:reset()
  self.senders,self.receivers,self.serial,self.correction,self.queue,self.next={},{},{},{},{},0
end
local function current(s,k,p,now)
  local b=usable(s,k,now)
  return same(p,b) and b.base and p.owner==b.authority and p.room==s.boxes.session
end
function D:receive(line,now)
  if self.c.tag~="C" or not self.c.connected or #line>235 then return end
  local owner,room,k,n,mode,x,y,z,yaw=line:match("^d6\t([%d%-]+)\t([%d%.%-]+)\t([%w_:%-]+)\t(%d+)\t([LV])\t(%-?%d+)\t(%-?%d+)\t(%-?%d+)\t(%-?%d+)$")
  if not eligible(k) or self.boxes.session~=room or #n>10 or #x>6 or #y>6 or #z>6 or #yaw>6 then return end
  local b=usable(self,k,now)
  if not b or not b.base or b.authority~=owner then return end
  local p={x=tonumber(x)*.1,y=tonumber(y)*.1,z=tonumber(z)*.1,yaw=tonumber(yaw)*.1,
    t=now,seq=tonumber(n),box=b,handle=b.h,actor=b.h.a,fixed=mode=="V",owner=owner,room=room}
  if not inside(p) or p.seq<1 or p.seq>2147483647 or p.seq<=(self.serial[k] or 0) then return end
  local old=self.receivers[k]
  self.serial[k],self.receivers[k]=p.seq,p
  if not same(old,b) or old.owner~=owner or old.room~=room then return end
  -- One missing or coalesced frame may bridge the loose -> attached edge.
  -- It never counts toward the required two fresh measured intervals.
  local dt=now-old.t
  if (p.fixed or not old.fixed) and dt>=0 and dt<.68 and p.seq-old.seq<=2 and math.abs(old.z-p.z)<7
      and (old.x-p.x)^2+(old.y-p.y)^2<(4+53*dt)^2 then
    p.loose=old.loose
    if p.fixed then p.tries,p.at,p.done=old.tries,old.at,old.done end
  end
  if old.seq~=p.seq-1 then return end
  local vx,vy=track(old,p)
  if not vx then return end
  p.vx,p.vy=vx,vy
  if old.vx and (vx-old.vx)^2+(vy-old.vy)^2<32^2 then p.fresh=true end
  if not old.fixed and not p.fixed and p.fresh then p.loose=now end
  p.still=p.fixed and old.fixed and vx*vx+vy*vy<2^2 and math.abs(old.z-p.z)<1
    and turn(old,p)<1.5 and (old.still or 0)+1 or 0
end
local function send(s,k,b,now)
  local a=s.senders[k]
  if not same(a,b) or a.viewer~=b.viewer then
    a={box=b,handle=b.h,actor=b.h.a,viewer=b.viewer}
    s.senders[k]=a
  end
  local p=s.sample(k,a.actor,BOX,BOAT)
  if not inside(p) then s.senders[k]=nil;return end
  local prior=a.last
  p.t,p.body=now,nil
  a.last=p
  if not prior then return end
  local x,y=track(prior,p)
  if not x then a.moving=nil;return end
  if not p.fixed and not prior.fixed and x*x+y*y>=2^2 then a.moving=now end
  if not a.moving or now-a.moving>(p.fixed and 8 or 1.1) then return end
  s.serial[k]=(s.serial[k] or 0)+1
  local function dm(v)return math.floor(v*10+.5) end
  s.c:send("d6",s.boxes.instance,b.viewer,k,s.serial[k],p.fixed and "V" or "L",dm(p.x),dm(p.y),dm(p.z),dm(p.yaw))
end
local function follow(s,k,p,now)
  local first,age=p.fresh,now-p.t
  p.fresh,p.again=nil,nil
  if p.done or age<0 or age>(first and .105 or .215)
      or p.fixed and (not p.loose or now-p.loose>5) then return end
  local a=p.actor
  local l=s.sample(k,a,BOX,BOAT)
  if not inside(l) or l.fixed or math.abs(l.z-p.z)>15 then return end
  -- Re-sample each time. Steer only while the current short target is
  -- still fresh. Velocity never integrates beyond this measurement.
  local lead=p.fixed and 0 or math.min(.18,.055+age)
  local dx,dy=p.x+p.vx*lead-l.x,p.y+p.vy*lead-l.y
  local d=math.sqrt(dx*dx+dy*dy)
  local yaw=(p.yaw-l.yaw+180)%360-180
  if d>85 then return end
  if p.fixed and p.still>=2 and d<3 and math.abs(l.z-p.z)<4 and math.abs(yaw)<5 then
    if (p.tries or 0)<2 and now>=(p.at or 0) then
      p.tries,p.at=(p.tries or 0)+1,now+.7
      p.done=s.c.build.b.transition(a,k,BOAT,true)==true
      s.c.api.log("deck6 settled small box attached="..tostring(p.done))
    end
    return
  end
  local gain=d>(p.fixed and .85 or 3) and math.min(p.fixed and 18 or 10,39/d) or 0
  local turnRate=(not p.fixed or p.still>=1) and math.abs(yaw)>3 and math.min(55,math.max(-55,yaw*9)) or 0
  if p.fixed and d<3 then gain=0 end
  if gain==0 and turnRate==0 then return end
  if s.drive(k,a,l,dx*gain,dy*gain,turnRate) then
    p.again=now+(p.fixed and .014 or .035)
    -- A yaw-only correction did not supply horizontal velocity. Do not
    -- hide a pre-existing impact on this actor or a new one under its key.
    if gain>0 then p.corrected=now;s.correction[k]=p end
  end
end
function D:steering(k,now)
  local p=self.correction[k]
  local b=self.boxes.boxes[k]
  return self.c.tag=="C" and self.c.connected and p and now>=p.corrected and now-p.corrected<.22
    and same(p,b) and p.owner==b.authority and p.room==self.boxes.session and rawequal(self.c.movers[k],p.actor)
end
function D:tick(now)
  if not self.c.connected then return end
  if self.c.tag=="H" then
    local q=self.queue
    if #q==0 then
      if now<self.next then return end
      self.next=now+.185
      for k,b in pairs(self.boxes.boxes) do
        if eligible(k) and b.viewer and b.watch>now and self.c.modOwn[k] then q[#q+1]=k end
      end
      for k,t in pairs(self.senders) do
        if not same(t,usable(self,k,now)) or t.viewer~=t.box.viewer or t.box.watch<=now
            or not self.c.modOwn[k] then self.senders[k]=nil end
      end
    end
    -- Drain every pass before refilling so a ninth box cannot starve.
    for i=#q,math.max(1,#q-7),-1 do
      local k=q[i]
      q[i]=nil
      local b=usable(self,k,now)
      if b and b.viewer and b.watch>now and self.c.modOwn[k] then pcall(send,self,k,b,now) end
    end
  elseif self.c.tag=="C" then
    for k in pairs(self.correction) do if not self:steering(k,now) then self.correction[k]=nil end end
    for k,p in pairs(self.receivers) do
      if not current(self,k,p,now) or now-p.t>.68 then self.receivers[k]=nil
      elseif p.fresh or p.again and now>=p.again then pcall(follow,self,k,p,now) end
    end
  end
end
return D

-- Compare the actual hull and four native water heights at the approximate
-- midpoint of one waterQ/R exchange. All queries use LOCAL coordinates.
-- No engine objects are retained and no input here can move a boat or clock.
local D=require("coop_diag")
local R={}
R.__index=R
local offsets={{-600,-900},{600,-900},{-600,900},{600,900}}
-- The native query returns this exact sentinel inside the barge. It is
-- neither a height nor evidence that two clients see identical water.
local MISSING=-100000
local limits={5e7,5e7,3e6,90,360,360,3e6,3e6,3e6,3e6,3600,1e8,1e8}
local function valid(v,m) return type(v)=="number" and math.abs(v)<=m end
local function wrap(v,n)return (v+n*.5)%n-n*.5 end
local function grid(v)return math.floor(v/2000+.5)*2000 end
-- A frozen simulation can still process network messages. Compare successive
-- local water readings with elapsed time on the same process. Query pause
-- only on a large shortfall. A stall alone cannot identify its cause.
local function clock(self,now,w,t,seq)
  local prev=self.clock
  self.clock={at=now,t=t,seq=seq}
  if not prev or prev.seq+1~=seq or now<self.clockNext then return end
  local elapsed,step=now-prev.at,wrap(t-prev.t,3600)
  if elapsed<.25 or elapsed>60 or step<0 or elapsed-step<.18 then return end
  self.clockNext=now+8
  local ok,paused,dilation=pcall(function()
    local stats=StaticFindObject("/Script/Engine.Default__GameplayStatics")
    if stats and stats:IsValid() then return stats:IsGamePaused(w),stats:GetGlobalTimeDilation(w) end
  end)
  local p=ok and type(paused)=="boolean" and tostring(paused) or "-"
  local d=ok and valid(dilation,100) and ("%.3f"):format(dilation) or "-"
  self.log(("hull7 localClock elapsed=%.3fs waterStep=%.3fs shortfall=%.3fs paused=%s dilation=%s")
      :format(elapsed,step,elapsed-step,p,d))
end
local function totals(a)
  local n,cap=a:GetModuleResourcesAvailable(0),a:GetModuleMaxResources(0)
  if valid(n,1e8) and valid(cap,1e8) and n>=0 and cap>0 and n<=cap then return n,cap end
end
local function snapshot(self,now,w,lib,t,seq)
  local b=self.pose("BP_Boat_Barge_C")
  if not b or not b.a or not b.a:IsValid() or b.a:IsActorBeingDestroyed() then return end
  local owner=b.a:GetWorld()
  if not owner:IsValid() or owner:GetAddress()~=w:GetAddress() then return end
  local x={b.x,b.y,b.z,b.p,b.r,b.w,seq=seq,at=now,actor=b.a:GetAddress()}
  for i=1,6 do if not valid(x[i],limits[i]) then return end end
  local ox,oy=grid(b.x),grid(b.y)
  for i,p in ipairs(offsets) do
    local h=lib:GetWaterHeightAtLocation(w,{X=ox+p[1],Y=oy+p[2],Z=0})
    if not valid(h,limits[6+i]) then return end
    x[6+i]=h
  end
  x[11]=t%3600
  local ok,n,cap=pcall(totals,b.a)
  if ok then x[12],x[13]=n,cap end
  return x
end
function R.new(log,pose)
  local self=setmetatable({log=log,pose=pose},R)
  self:reset()
  return self
end
function R:reset()
  self.sample,self.window,self.next=nil,nil,0
  self.clock,self.clockNext=nil,0
end
function R:begin(now,w,lib,t,seq)
  self.sample=nil
  clock(self,now,w,t,seq)
  self.sample=snapshot(self,now,w,lib,t,seq)
  if not self.sample then D.add("boat","h_no_sample") end
end
function R:finish(now,w,lib,t,seq,rtt,send)
  local a=self.sample
  self.sample=nil
  if not a or seq~=a.seq then D.add("boat","h_no_start");return end
  if rtt<.002 or rtt>.30 then D.add("boat","h_rtt");return end
  local dt=now-a.at
  if dt<rtt-.0001 or dt>rtt+.06 then D.add("boat","h_gap");return end
  local b=snapshot(self,now,w,lib,t,seq)
  if not b or a.actor~=b.actor or grid(a[1])~=grid(b[1]) or grid(a[2])~=grid(b[2])
      or (a[1]-b[1])^2+(a[2]-b[2])^2>500^2 then D.add("boat","h_reject_move");return end
  local advance=wrap(b[11]-a[11],3600)
  if advance<0 or advance>dt+.12 then D.add("boat","h_jump");return end
  local alpha=.5*rtt/dt
  local f={"h","hull7",tostring(seq)}
  local count=a[13] and b[13] and math.abs(a[13]-b[13])<.01 and 13 or 11
  for i=1,count do
    local v=b[i]-a[i]
    if i>=4 and i<=6 then v=wrap(v,360) end
    local z=i==11 and (a[i]+advance*alpha)%3600 or a[i]+v*alpha
    if i>=7 and i<=10 and (a[i]==MISSING or b[i]==MISSING) then z=MISSING end
    if i==6 then z=wrap(z,360) end
    f[#f+1]=("%.4f"):format(z)
  end
  send(table.concat(f,"\t"))
  D.add("boat","h_issued")
end
local function parse(f)
  if #f~=13 and #f~=15 then return end
  local x={}
  for i=1,#f-2 do
    local s=f[i+2]
    if type(s)~="string" or #s>18 or not s:match("^%-?%d+%.?%d*$") then return end
    local v=tonumber(s)
    if not valid(v,limits[i]) then return end
    x[i]=v
  end
  if x[11]<0 or x[13] and (x[13]<=0 or x[12]<0 or x[12]>x[13]) then return end
  return x
end
function R:receive(now,seq,f)
  local h=self.sample
  if not h or h.seq~=seq then D.add("boat","h_no_match");return end
  if now<h.at or now-h.at>.45 then D.add("boat","h_late");return end
  local c=parse(f)
  if not c or grid(h[1])~=grid(c[1]) or grid(h[2])~=grid(c[2])
      or (h[1]-c[1])^2+(h[2]-c[2])^2>150^2 then D.add("boat","h_reject_pair");return end
  self.sample=nil
  local s=self.window or {n=0,phase=0,bias=0,z=0,roll=0,pitch=0,opposite=0,tilted=0,wave=0,peak=0,waveN=0,
                          meters=0,amount=0,capacity=0}
  s.n=s.n+1
  local phase=wrap(c[11]-h[11],3600)
  s.phase,s.bias=s.phase+math.abs(phase),s.bias+phase
  -- Record only deltas obtained in this pair, no world coordinates or new reads.
  local roll=math.abs(wrap(c[5]-h[5],360))
  local tilted=math.abs(c[5])>=.5 and math.abs(h[5])>=.5
  D.sample("boat","h_phase_ms",math.floor(phase*1000+.5))
  D.sample("boat","h_abs_phase_ms",math.floor(math.abs(phase)*1000+.5))
  D.sample("boat","h_roll_mdeg",math.floor(roll*1000+.5))
  D.sample("boat","h_pitch_mdeg",math.floor(math.abs(wrap(c[4]-h[4],360))*1000+.5))
  D.sample("boat","h_z_mm",math.floor(math.abs(c[3]-h[3])*10+.5))
  if tilted then
    D.add("boat","h_tilt")
    if c[5]*h[5]<0 then D.add("boat","h_opposite") end
  end
  s.z=s.z+math.abs(c[3]-h[3])
  s.pitch=s.pitch+math.abs(wrap(c[4]-h[4],360))
  s.roll=s.roll+math.abs(wrap(c[5]-h[5],360))
  if math.abs(c[5])>=.5 and math.abs(h[5])>=.5 then
    s.tilted=s.tilted+1
    if c[5]*h[5]<0 then s.opposite=s.opposite+1 end
  end
  for i=7,10 do
    if c[i]~=MISSING and h[i]~=MISSING then
      local diff=math.abs(c[i]-h[i])
      D.sample("boat","h_wave_mm",math.floor(diff*10+.5))
      s.wave,s.peak,s.waveN=s.wave+diff,math.max(s.peak,diff),s.waveN+1
    end
  end
  if c[13] and h[13] then
    s.meters=s.meters+1
    s.amount=s.amount+math.abs(c[12]-h[12])
    s.capacity=s.capacity+math.abs(c[13]-h[13])
  end
  self.window=s
  if now<self.next then return end
  self.window,self.next=nil,now+10
  local power=s.meters>0 and (" gridPairs=%d amountRawMAE=%.3f capacityRawMAE=%.3f"):format(
    s.meters,s.amount/s.meters,s.capacity/s.meters) or ""
  local wave=s.waveN>0 and "waveMAE=%.2fcm wavePeak=%.2fcm " or "waveMAE=missing wavePeak=missing "
  local values={s.z/s.n,s.pitch/s.n,s.roll/s.n,s.opposite,s.tilted}
  if s.waveN>0 then
    table.insert(values,1,s.peak)
    table.insert(values,1,s.wave/s.waveN)
  end
  D.event("boat","hull",s.n,math.floor(1000*s.bias/s.n+.5),math.floor(1000*s.phase/s.n+.5),
    math.floor(1000*s.roll/s.n+.5),s.tilted,s.opposite,s.waveN,s.waveN>0 and math.floor(10*s.wave/s.waveN+.5) or -1)
  self.log(("hull7 pairs=%d phaseMAE=%.3fs guestMinusHost=%.3fs "..wave.."zMAE=%.2fcm "
    .."pitchMAE=%.3fdeg rollMAE=%.3fdeg opposite=%d/%d"):format(s.n,s.phase/s.n,s.bias/s.n,
    table.unpack(values))..power.." waveSamples="..s.waveN.."/"..(4*s.n))
end
return R

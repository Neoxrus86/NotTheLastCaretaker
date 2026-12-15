-- Passive counters. No objects, transport, IDs, absolute times or output strings.
-- Only differences of the same local clock can enter the loss estimator.
local D=require("coop_diag")
local M={}
M.__index=M
local function number(x,max) return type(x)=="number" and x>=0 and x<=max end
local function us(x) return math.floor(x*1e6+.5) end
local function ms(x) return math.floor(x*1000+.5) end
local function valid(t) return number(t,1e9) end
function M.new() return setmetatable({},M) end

-- A valid observation on BOTH ends is required. Do not interpolate gaps.
function M:cut(why,now)
 if not self.at then return end
 self.at,self.base,self.check=nil,nil,nil
 D.add("water","gaps")
 if why and valid(now) and now>=(self.gapNext or 0) then
  self.gapNext=now+30
  D.event("water","gap",why)
 end
end
function M:rawCut()
 if self.rawAt then D.add("water","sim_gaps") end
 self.rawAt=nil
end

-- A lone frame can be late and the next one can catch up. Require the
-- signed net loss to persist over three later steady local observations.
local function confirm(self,t,level,water,dl,dw)
 local s=self.base
 if not s then self.base={t=t,l=level,w=water,n=0};return end
 s.n=s.n+1
 local span=t-s.t
 local l,w=span-(level-s.l),span-(water-s.w)
 if span>1800 then self.base=nil;self.check=nil;return end
 if s.n<4 or span<2 or l<.15 or w<.15 or math.abs(l-w)>.04 then self.check=nil;return end
 local a=self.check
 if not a or math.abs(dl)>.065 or math.abs(dw)>.065
     or math.abs(a.l-l)>.045 or math.abs(a.w-w)>.045 then
  self.check={t=t,l=l,w=w,n=0}
  return
 end
 a.n=a.n+1
 if a.n>=3 and t-a.t>=1.5 and t>=(self.lossNext or 0) then
  D.event("water","loss",ms(span),ms(l),ms(w),s.n,ms(t-a.t))
  self.lossNext=t+15
  self.base,self.check={t=t,l=level,w=water,n=0},nil
 end
end

-- The level and water were read in this same approved local tick.
-- Round endpoints, not intervals: sums telescope even over long runs.
function M:pair(t,level,water,seq)
 if not valid(t) or not number(level,1e7) or not number(water,1e7)
    or not number(seq,1e9) or math.abs(level-water)>.060 then self:cut(8,t);return end
 local cost=os.clock()-t
 if number(cost,2) then D.sample("water","read_us",us(cost)) end
 if not number(cost,.065) then self:cut(23,t);return end
 if self.at then
  local dt,dl,dw=t-self.at,level-self.level,water-self.water
  -- Count a late frame and its immediate catch-up together. An unexplained
  -- forward jump beyond the outstanding loss starts a new interval.
  local s=self.base
  local ahead=dl>dt+.12 and (level-s.l)>(t-s.t)+.12
      or dw>dt+.12 and (water-s.w)>(t-s.t)+.12
  if seq~=self.seq+1 or dt<.12 or dt>2.5 then self:cut(24,t)
  elseif dl<=0 or dw<=0 or ahead or math.abs(dt-dl)>1.5 or math.abs(dt-dw)>1.5 then
   self:cut(25,t)
  else
   local span=us(t)-us(self.at)
   D.sample("water","span_us",span)
   D.sample("water","level_loss_us",span-(us(level)-us(self.level)))
   D.sample("water","water_loss_us",span-(us(water)-us(self.water)))
   confirm(self,t,level,water,dt-dl,dt-dw)
  end
 end
 if not self.base then self.base={t=t,l=level,w=water,n=0} end
 self.at,self.level,self.water,self.seq=t,level,water,seq
end

-- WorldTime has different update, reset and correction rules. Never
-- splice its samples into a level interval or use them to confirm loss.
function M:sim(t,raw,offset,role)
 if not valid(t) or not number(raw,1e10) or type(offset)~="number"
    or not (math.abs(offset)<=1e10) or (role~="H" and role~="C")
    or not number(os.clock()-t,.065) then self:rawCut();return end
 if self.rawAt then
  local dt,dv=t-self.rawAt,raw-self.raw
  if role~=self.role or offset~=self.offset or dt<.04 or dt>1
     or dv<=0 or math.abs(dt-dv)>.65 or dv>dt+.12 and dv>dt+self.rawLoss+.12 then self:rawCut()
  else
   local span=us(t)-us(self.rawAt)
   D.sample("water","sim_span_us",span)
   D.sample("water","sim_loss_us",span-(us(raw)-us(self.raw)))
   self.rawLoss=self.rawLoss+dt-dv
  end
 end
 if not self.rawAt then self.rawLoss=0 end
 self.rawAt,self.raw,self.offset,self.role=t,raw,offset,role
end

-- Probe bias is always guest minus host. A peer cannot generate local
-- loss events, even if its acknowledgement contains plausible numbers.
function M:phase(bias,rtt)
 if not number(rtt,.65) or rtt<.002 or not (math.abs(bias)<=300) then return end
 D.sample("water","phase_ms",ms(bias))
 D.sample("water","rtt_ms",ms(rtt))
end
function M:reject(t,why,bias,rtt)
 if why<=10 or why==22 then D.add("water","blocked")
 elseif why==19 then D.add("water","ahead")
 elseif why==16 or why==17 then D.add("water","budget")
 else D.add("water","proof") end
 if valid(t) and t>=(self.denyNext or 0) and (why~=self.lastWhy or t>=self.repeatAt) then
  self.denyNext,self.lastWhy,self.repeatAt=t+15,why,t+60
  if bias and math.abs(bias)<=300 and number(rtt,.65) then
   D.event("water","deny",why,ms(bias),ms(rtt))
  else D.event("water","deny",why) end
 end
end
function M:step(t,kind,before,after,ok)
 local diff=ok and type(after)=="number" and after-before
 local accepted=diff and math.abs(diff)<=(kind<=4 and 301 or 1800)
 if accepted then
  if kind<=4 then D.sample("water","level_step_ms",ms(diff))
  else D.sample("water","sim_step_ms",ms(diff)) end
 end
 if valid(t) and t>=(self.stepNext or 0) then
  self.stepNext=t+15
  D.event("water","step",kind,accepted and 1 or 0,accepted and ms(diff) or 0)
 end
end
return M

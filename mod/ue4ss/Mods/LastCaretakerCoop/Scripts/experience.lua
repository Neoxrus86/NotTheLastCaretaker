-- Equal per-event XP for two loaded worlds. A save or a level difference
-- is never a source of XP. Only new, confirmed native rewards can be shared.
local D=require("coop_diag")
local X={}
X.__index=X
local function recent(now,at,ttl)
  return at and now>=at and now-at<=ttl
end
local function whole(x,min,max)
  return type(x)=="number" and x>=min and x<=max and x%1==0
end
local function address(o)
  if o and o:IsValid() then
    local n=o:GetAddress()
    if type(n)=="number" and n>0 then return n end
  end
end
local function safe(f,...)
  local ok,v=pcall(f,...)
  if ok then return v end
end
function X.new(log,send)
  return setmetatable({log=log,send=send,probe=0},X)
end

local INT=2147483647
local MAX_GAIN=2500 -- largest positive quest reward in the observed catalogue
local HOLD=5.6
local VERIFY=6.4 -- allow the peer's last fragment and a checked round trip
local OPEN_LIMIT=8 -- absolute ceiling, even with a pending check
local VERSION="b3"
local UNKNOWN="u" -- verified history delta, no reliable event boundaries
local function keyed(e) return e.key~="-" and e.key~=UNKNOWN end
local types={[0]="Kill","Loot","Exploration","Destroy","Quest",[6]="Recycle",[7]="Scan",[8]="Committee"}
-- Only validated counters and protocol ordinals. Never export a key,
-- a world token, a native pointer or the value thrown by a native call.
local function points(n)
  return n<=INT and math.floor(n) or -2
end
local function evidence(e)
  if e.hand then return 3 end
  if e.key==UNKNOWN then return 0 end
  return keyed(e) and 2 or 1
end
local function level(a,b,stage,id,verified)
  if a and b and a.level~=b.level then
    D.event("xp","level",stage,id,math.floor(a.level),math.floor(b.level),
      math.floor(a.xp),math.floor(b.xp),math.floor(b.bank-a.bank),verified and 1 or 0)
  end
end
local function localDelta(a,b,i,n,count,parent)
  local cap=(b.extra[i] or 0)-(a.extra[i] or 0)
  if cap>0 or count>1 or n>MAX_GAIN then
    D.event("xp","delta",i,math.floor(n-cap),math.floor(cap),count,parent)
  end
  if n>cap then D.add("xp","local_regular",math.floor(n-cap)) end
  if cap>0 then D.add("xp","local_cap",math.floor(cap)) end
end
-- Only call after changes() reconciled two existing reads. A long gap
-- cannot stand in for quiet time, nor can a queued grant awaiting checks.
-- Retain six integers and a timestamp, not either progress table.
local function balance(self,a,b,now)
  if not D.balance then return end
  local c=self.balance
  if not recent(now,self.balanceAt,.8) then
    if c then c.quiet=now end
    return
  end
  if not c then
    c={a.level,a.xp,a.bank,level=a.level,xp=a.xp,bank=a.bank,quiet=now}
    self.balance=c
    D.balance(c[1],c[2],c[3])
  end
  if a.level~=b.level or a.xp~=b.xp or a.bank~=b.bank or self.pair and #self.pair.inbox>0 then
    c.quiet=now
  elseif now-c.quiet>=.6 and (c.level~=b.level or c.xp~=b.xp or c.bank~=b.bank) then
    c.level,c.xp,c.bank=b.level,b.xp,b.bank
    D.balance(c[1],c[2],c[3],c.level,c.xp,c.bank)
  end
end
local stops={
  ["unsupported game API"]=1,["player changed"]=2,["history unavailable"]=3,
  ["lost progress baseline"]=4,["inconsistent local progress"]=5,
  ["inconsistent reconnect progress"]=6,["too many peers"]=7,
  ["too many offline changes"]=8,["unverified native gain"]=9,["award interrupted"]=10
}
local function eligible(e)
  return types[e.source] and whole(e.amount,1,MAX_GAIN) and type(e.key)=="string"
    and (not keyed(e) or #e.key==17 and e.key:match("^[oal][a-f0-9]+$"))
end
local function name(x) return x:GetFName():ToString() end
local function signature(f)
  local t={}
  f:ForEachProperty(function(p)
    local kind=name(p:GetClass())
    if kind=="StructProperty" then kind=name(p:GetStruct()) end
    if kind=="EnumProperty" then kind=name(p:GetEnum()) end
    t[#t+1]=name(p).."/"..kind
  end)
  return table.concat(t,",")
end
local function check(c,n,s)
  local found
  c:ForEachFunction(function(f)
    if name(f)==n then found=signature(f) end
  end)
  return found==s
end
local function lookup(k) return StaticFindObject("/Script/Voyage."..k) end
local function contract()
  local state=lookup("VoyagePlayerState")
  local args=lookup("VoyageExperienceArguments")
  local api=lookup("Default__VoyageGameplayBlueprintFunctionLibrary")
  if not address(state) or not address(args) or not address(api)
    or not check(state,"GainExp","InExpArgument/VoyageExperienceArguments,ReturnValue/BoolProperty")
    or signature(args)~="Source/EVoyageExperienceType,Amount/IntProperty,SourceObject/WeakObjectProperty,SourceLocation/Vector,bUseSourceLocation/BoolProperty"
    or not check(api:GetClass(),"GetLevelCap","ReturnValue/IntProperty")
    or not check(api:GetClass(),"GetMaxLevelExp","Level/IntProperty,ReturnValue/IntProperty") then return end
  local names={}
  args:ForEachProperty(function(p)
    if name(p)=="Source" then
      p:GetEnum():ForEachName(function(k,v) names[v]=k:ToString() end)
    end
  end)
  for i,n in pairs(types) do if names[i]~="EVoyageExperienceType::"..n then return end end
  local cap=api:GetLevelCap()
  if whole(cap,1,1000) then return {state=state,api=api,cap=cap,cost={}} end
end
local function stop(self,why)
  if not self.stopped then D.event("xp","halt",stops[why] or 0) end
  if not self.stopped then self.log("xp7 suspended "..why) end
  self.ready,self.stopped=nil,true
end
local function player(self,pc,world)
  local wid,pid=address(world),address(pc)
  if not wid or not pid or pc:IsActorBeingDestroyed() or pc:IsLocalController()~=true
    or address(pc:GetWorld())~=wid then return end
  local ps=pc.PlayerState
  local id=address(ps)
  if not id or ps:IsActorBeingDestroyed() or not ps:IsA(self.game.state) or address(ps:GetWorld())~=wid then return end
  if self.id and (self.id~=id or self.pc~=pid or self.wid~=wid) then return stop(self,"player changed") end
  self.id,self.pc,self.wid=id,pid,wid
  return ps
end
local function history(map)
  local out={}
  map:ForEach(function(k,v)
    local i,x=k:get(),v:get()
    assert(whole(i,0,9) and whole(x,0,INT) and out[i]==nil)
    out[i]=x
  end)
  return out
end
local function read(self,ps)
  local d=ps.PlayerGameProgress.PlayerData
  local level,xp,bank=d.Level,d.exp,d.LevelCapExp
  if not whole(level,1,self.game.cap) or not whole(xp,0,INT) or not whole(bank,0,INT) then return end
  return {level=level,xp=xp,bank=bank,regular=history(d.ExpHistory),extra=history(d.LevelCapExpHistory)}
end

-- The within-level counter rolls over. Verify a positive source delta against
-- the actual thresholds, not a guessed level curve. Spending banked XP is
-- local, never a negative award. A reset, mismatch or overflow cannot pay.
local function changes(self,a,b)
  if not a or not b or b.level<a.level or b.level-a.level>8 then
    if not a or not b then D.add("xp","no_snapshot") else D.add("xp","bad_level") end
    return
  end
  local gained=b.xp-a.xp
  for i=a.level,b.level-1 do
    local cost=self.game.cost[i]
    if not cost then
      cost=self.game.api:GetMaxLevelExp(i)
      if not whole(cost,1,INT) then D.add("xp","bad_threshold");return end
      self.game.cost[i]=cost
    end
    gained=gained+cost
  end
  local delta,sum,cap={},0,0
  for i=0,9 do
    local d=(b.regular[i] or 0)-(a.regular[i] or 0)
    local c=(b.extra[i] or 0)-(a.extra[i] or 0)
    if d<0 or c<0 then D.add("xp","history_reset");return end
    if d+c>0 then delta[i]=d+c end
    sum,cap=sum+d,cap+c
  end
  if sum~=gained or cap~=math.max(0,b.bank-a.bank) then D.add("xp","history_mismatch");return end
  if delta[5] or delta[9] then D.add("xp","excluded_source") end
  return delta
end

-- Never dereference a network-supplied object or send an object name. A
-- mapped world's actor, a data asset or a source location can distinguish
-- two simultaneous rewards of the same amount. Only a short digest travels.
local function key(kind,s)
  local h=0xcbf29ce484222325
  for i=1,#s do h=(h~s:byte(i))*0x100000001b3 end
  return kind..string.format("%016x",h)
end
local function identify(arg,registry,core,self,pc,now)
  local obj=safe(function() return arg.SourceObject:Get() end)
  local id=address(obj)
  if id then
    -- A finished job in each player's own hand queue can award the
    -- same amount on both PCs. The reward names the local pawn, not
    -- the item. Distinguish two such jobs using the loaded world key.
    if arg.Source==1 and arg.bUseSourceLocation==false and id==self.handPawn
      and recent(now,self.handEnd,.8) and id==address(pc.Pawn) then
      return self.handKey
    end
    local r=registry[id]
    if r then
      local k=r.npc or r.egg or r.mover or r.box
      if r.pid and (core.l2n[r.pid] or core:trusted(r.pid)) then k=core:net(r.pid) end
      if k then return key("o",k) end
    end
    local n=name(obj)
    if n:find("_UAID_",1,true) then return key("o",n) end
    if n:match("^DA_[%w_]+$") then return key("a",n) end
  end
  if arg.bUseSourceLocation==true then
    local l=arg.SourceLocation
    if math.abs(l.X)<1e8 and math.abs(l.Y)<1e8 and math.abs(l.Z)<1e8 then
      return key("l",("%.0f/%.0f/%.0f"):format(l.X/150,l.Y/150,l.Z/150))
    end
  end
  return "-"
end

-- Q and R prove a fresh round trip to this *loaded world*. Neither account
-- IDs nor save names are used. Chests generates a new token on every link,
-- preserving its owner only when both worlds remain loaded.
local function owner(s)
  if type(s)=="string" and #s<=52 then
    return s:match("^(%d+%-%d+%-%d+)%.%d+$")
  end
end
local function uint(s,limit)
  if type(s)~="string" or #s>10 or not s:match("^%d+$") then return end
  local n=tonumber(s)
  if n<=limit and tostring(n)==s then return n end
end
local function linkId(s)
  if owner(s) then
    local n=uint(s:match("%.(%d+)$"),INT)
    if n and n>0 then return n end
  end
end
local function send(self,op,to,id,e,result)
  local line={"x7",op,self.role,self.me,to,id}
  if op=="Q" or op=="R" then line[7]=VERSION end
  if e then
    line[7],line[8],line[9],line[10]=e.source,e.amount,e.key,result
    if op=="E" then line[11],line[12]=e.ref or 0,e.bound.."."..e.home end
  end
  self.send(table.concat(line,"\t"))
end
local function same(a,b) return a.source==b.source and a.amount==b.amount and a.key==b.key end
local function paired(self,now)
  return self.me and self.peer and self.peer==self.hello
    and recent(now,self.pong,6) and recent(now,self.ready,.8)
end
function X:link(role,me)
  if role~="H" and role~="C" or not linkId(me) then me=nil end
  if self.role~=role or owner(me)~=self.world then
    self.pair,self.before,self.prior,self.count=nil,nil,{},0
  end
  self.marks,self.next,self.active={},0,nil
  self.balance,self.balanceAt=nil,nil
  self.me,self.world,self.role=me,owner(me),role
  self.handPawn,self.handLast,self.handEnd=nil,nil,nil
  self.handKey=self.world and key("o","x7/hands/"..self.world)
  self.incompatible=nil
  self.early,self.hello,self.observed,self.waiting,self.retry=nil,nil,nil,{},nil
  self.primed,self.response=nil,nil
  self.ready,self.peer,self.pong,self.ask,self.answer,self.nextAsk=nil,nil,nil,nil,nil,0
end
local function pair(self,from,now)
  local remote=owner(from)
  local p=self.pair
  if not p or p.owner~=remote then
    -- Returning to an earlier peer must never reopen already paid IDs.
    -- Preserve only two sequence numbers, never pending payments, across
    -- peers. Refuse to evict a replay fence to make room for another.
    if p then self.prior[p.owner]={high=p.high,serial=p.serial} end
    local prior=self.prior[remote]
    if not prior then
      if self.count>=16 then return stop(self,"too many peers") end
      self.count=self.count+1
    end
    local floor=prior and prior.high or 0
    p={owner=remote,handKey=key("o","x7/hands/"..remote),serial=prior and prior.serial or 0,out={},floor=floor,high=floor,
      seen={},inbox={},native={},gap={}}
    self.pair=p
    self.active=nil
  end
  if self.peer~=from then
    for _,e in ipairs(p.out) do
      e.next,e.question,e.answerCode,e.witness=now,nil,nil,nil
    end
    for _,e in ipairs(p.inbox) do e.approval,e.question,e.nextCheck=nil,nil,nil end
  end
  self.peer,self.pong,self.ask,self.response=from,now,nil,nil
end

local function older(self,from)
  local p=self.pair
  return p and p.owner==owner(from) and p.lastPeer and linkId(from)<p.lastPeer
    or self.hello and owner(self.hello)==owner(from) and linkId(from)<linkId(self.hello)
end
-- The transport may deliver a fresh Q just before the first game tick.
-- Remember one challenge, but answer only after a successful baseline.
-- Seeing Q alone must never select a player, release XP or revive a receipt.
local function reply(self,from,id,now)
  if self.answer and now<self.answer+.11 then return false end
  if self.hello~=from then
    if older(self,from) then return false end
    if self.peer and self.peer~=from then
      if owner(self.peer)~=owner(from) and paired(self,now) then return false end
      self.peer,self.active,self.pong,self.ask,self.nextAsk=nil,nil,nil,nil,0
      self.observed=nil
    end
    if self.primed~=from then self.primed=nil end
    self.hello=from
  end
  self.answer=now
  send(self,"R",from,id)
  local response=self.response
  if response and response.from==from and recent(now,self.ask,3) then
    pair(self,from,response.at)
  end
  return true
end
-- Link a local notification to an already received offer while that
-- offer is still unpaid. The native notification itself travels with the
-- matching sequence number. The sender can then check the exact receipt
-- even if transport delays differ in the two directions.
-- Two independent local hand queues reserve their own rewards. A single
-- hand cue alone is deliberately inconclusive. Delay its anonymous match
-- until settlement so a simultaneous ordinary Loot event can match first.
-- Preserve BOTH original link numbers on retries. The partners can
-- reconnect independently, and their numbering need not match.
local function sameLink(a,b)
  return a.home==b.bound and a.bound==b.home
end
local function handPair(out,received)
  if sameLink(out,received) and out.hand and received.hand and not out.used and not received.covered and
    math.abs(out.at-received.origin)<=HOLD then
    out.independent,received.independent=true,true
  end
end
local function compatible(a,b)
  if a.hand or b.hand then return false end
  return a.source==b.source and ((keyed(a) and a.key==b.key)
    or ((not keyed(a) or not keyed(b)) and a.amount==b.amount))
end
local function associate(p,e)
  local candidate
  for _,v in ipairs(p.inbox) do
    if not v.covered and v.ref==0 and sameLink(e,v) and v.epoch==e.epoch
      and math.abs(v.origin-e.at)<=OPEN_LIMIT and compatible(v,e)
      and (not candidate or v.amount==e.amount and candidate.amount~=e.amount) then candidate=v end
  end
  if candidate then
    candidate.covered=e.amount
    e.ref,e.used=candidate.id,true
    if e.amount~=candidate.amount then candidate.partial=e.id end
  end
end
local function claim(p,e)
  if e.ref==0 then return true end
  for _,a in ipairs(p.native) do
    if a.id==e.ref and a.sent and sameLink(a,e) and not a.used and compatible(a,e) then
      e.covered,a.used=a.amount,true
      if e.amount~=a.amount then e.partial=a.id end
      return true
    end
  end
  return false
end
local function ack(self,e,now)
  if e.result and (not e.reply or now>=e.reply+.3) then
    e.reply=now
    send(self,"A",self.peer,e.id,e,e.result)
  end
end
-- A high watermark alone is insufficient when an earlier offer is lost.
-- V carries two 64-ID masks for this source, one for the requester's open
-- offers, one for peer offers it has seen. IDs are relative to the largest
-- in that mask. No XP counter, save identity or object path is transmitted.
local function mask(records,source,all,floor)
  local high,bits=floor or 0,0
  for _,r in pairs(records) do if r.source==source then high=math.max(high,r.id) end end
  for _,r in pairs(records) do
    if r.source==source then
      local d=high-r.id
      if d<64 then bits=bits | (1<<d) elseif all then return end
    end
  end
  -- IDs retired when changing peers cannot ever be payable again.
  if floor then
    for d=high-floor,math.min(63,high-1) do bits=bits | (1<<d) end
  end
  return high.."."..("%016x"):format(bits)
end
local function unpackMask(s)
  if type(s)~="string" or #s>27 then return end
  local n,b=s:match("^(%d+)%.([%da-f]+)$")
  local high=uint(n,INT)
  if not high or #b~=16 then return end
  local bits=tonumber(b,16)
  if high==0 and bits~=0 or high>0 and bits&1==0 or high<64 and bits>>high~=0 then return end
  return high,bits
end
local function included(p,source,seen)
  local high,rx=unpackMask(seen)
  if not high then return false end
  for _,a in ipairs(p.out) do
    if a.source==source then
      local d=high-a.id
      if d<0 or d>=64 or rx & (1<<d)==0 then return false end
    end
  end
  return true
end
local function complete(p,source,open,seen)
  local sent,tx=unpackMask(open)
  if not sent or not included(p,source,seen) then return false end
  for d=0,63 do
    if tx & (1<<d)~=0 then
      local id=sent-d
      local r=p.seen[id%128]
      if id>p.floor and (not r or r.id~=id or r.source~=source) then return false end
    end
  end
  return true
end
local function seal(e,from,to,open,seen)
  return key("v",table.concat({from,to,e.id,e.source,e.amount,e.key,e.ref or 0,e.bound,e.home,open,seen},"/"))
end
-- A direct witness can be lost together with its receipt. Repeat a
-- witness on a subsequent checked response in the opposite transaction.
-- An echo can only confirm a reply this sender already made on this link.
local function witness(p,id,source,code,now)
  for _,a in ipairs(p.out) do
    if a.id==id and a.source==source and a.answerCode==code and recent(now,a.at,40) then
      a.witness=true
      return true
    end
  end
  return false
end
local function verification(self,p,op,id,f,now)
  local source=uint(f[7],255)
  if not types[source] then return false end
  if op=="Y" then
    if #f~=8 then return false end
    return witness(p,id,source,f[8],now)
  end
  if op=="V" then
    if #f~=10 or not unpackMask(f[8]) or not unpackMask(f[9]) then return false end
    for _,a in ipairs(p.out) do
      if a.id==id and a.sent and a.source==source and f[10]==seal(a,self.peer,self.me,f[8],f[9]) then
        a.question={open=f[8],seen=f[9],seal=f[10],at=now}
        return true
      end
    end
    return false
  end
  if #f~=9 and #f~=11 or f[9]~="allow" and f[9]~="veto" then return false end
  local echo
  if #f==11 then
    echo=uint(f[10],INT)
    if not echo or echo==0 or #f[11]~=17 or not f[11]:match("^v[%da-f]+$") then return false end
  end
  local e=p.seen[id%128]
  if not e or e.id~=id or e.source~=source or e.result or f[8]~=e.question
      or not recent(now,e.asked,2) then return false end
  -- Do not acknowledge a stale permission. Another fragment may have
  -- appeared in the very frame in which the peer sent its answer.
  if f[9]=="allow" and (e.askedSeen~=mask(p.seen,e.source,false,p.floor)
      or not included(p,e.source,e.askedOpen)) then
    D.add("xp","stale_allow")
    e.question,e.approval,e.nextCheck=nil,nil,nil
    return false
  end
  if e.denied and f[9]=="allow" then return false end
  if f[9]=="veto" then e.denied=true end
  if echo then witness(p,echo,source,f[11],now) end
  e.confirmed,e.confirmedBy=e.question,self.peer
  e.approval,e.approved=f[9],now
  if not e.echo or now>=e.echo+.25 then
    e.echo=now
    self.send(table.concat({"x7","Y",self.role,self.me,self.peer,e.id,e.source,e.question},"\t"))
  end
  return true
end
-- A concurrent award must have reached the partner as well. A missing
-- request or reply in one direction must not leave only one peer paid.
-- Keep the fence after a timeout even if the expired offer leaves p.out.
local function witnessed(p,e)
  if e.approval=="veto" or e.ambiguous or (e.covered or 0)>=e.amount then return true end
  for _,a in ipairs(p.native) do
    if a.source==e.source and sameLink(a,e) and not a.veto and not a.witness and not a.closed
        and math.abs(a.at-e.origin)<=VERIFY then return false end
  end
  return true
end
local function checked(self,p,e,now,queue,snapshots)
  local snap=snapshots[e.source]
  if not snap then
    snap={open=mask(p.out,e.source,true),seen=mask(p.seen,e.source,false,p.floor)}
    snapshots[e.source]=snap
  end
  local open,seen=snap.open,snap.seen
  if not open then
    if not e.span then D.add("xp","mask_span") end
    if not e.span then self.log("xp7 bilateral span "..e.id);e.span=true end
    return false
  end
  -- Closing an already witnessed offer does not invalidate the others.
  -- A new or previously missing offer always requires a fresh exchange.
  if e.approval and e.askedSeen==seen and included(p,e.source,e.askedOpen)
      and recent(now,e.approved,1.5) then return witnessed(p,e) end
  if not e.nextCheck or now>=e.nextCheck then
    queue[#queue+1]={e=e,open=open,seen=seen}
  end
  return false
end
local function sendChecks(self,queue,now)
  table.sort(queue,function(a,b)
    if a.e.nextCheck==b.e.nextCheck then return a.e.id<b.e.id end
    return (a.e.nextCheck or 0)<(b.e.nextCheck or 0)
  end)
  for i=1,math.min(#queue,6) do
    local q=queue[i]
    local e,open,seen=q.e,q.open,q.seen
    local code=seal(e,self.me,self.peer,open,seen)
    e.askedOpen,e.askedSeen=open,seen
    e.asked,e.nextCheck,e.question,e.approval=now,now+.5,code,nil
    self.send(table.concat({"x7","V",self.role,self.me,self.peer,e.id,e.source,open,seen,code},"\t"))
  end
end
function X:receive(line,now)
  if not self.world or self.stopped or type(line)~="string" or #line>200 then return false end
  local f={}
  for v in (line.."\t"):gmatch("([^\t]*)\t") do
    if #f==12 then return false end
    f[#f+1]=v
  end
  local op,role,from,to,id=f[2],f[3],f[4],f[5],uint(f[6],2147483647)
  if f[1]~="x7" or role==self.role or (role~="H" and role~="C")
    or not linkId(from) or owner(from)==self.world or not id or id==0 then return false end
  if op=="Q" then
    if (#f==6 or #f==7 and f[7]~=VERSION) and to=="-" and not self.incompatible then
      self.incompatible=true
      D.add("xp","incompatible")
      self.log("xp7 bilateral unsupported peer")
    end
    if #f~=7 or f[7]~=VERSION or to~="-" then return false end
    if not recent(now,self.ready,.8) then
      self.early={from=from,id=id,at=now}
      return false
    end
    return reply(self,from,id,now)
  end
  if to~=self.me or not recent(now,self.ready,.8) then return false end
  if op=="R" then
    if #f~=7 or f[7]~=VERSION or id~=self.probe or not recent(now,self.ask,3) then return false end
    if older(self,from) then return false end
    if self.hello and self.hello~=from then
      if owner(self.hello)~=owner(from) then return false end
      -- A newer link answered before its own Q arrived.
      self.hello,self.peer,self.active,self.pong,self.observed,self.primed=nil,nil,nil,nil,nil,nil
    end
    if not self.hello then
      -- R may overtake Q. Do not replace the old pair and its replay
      -- fence until both directions prove the same world and link.
      self.response={from=from,at=now}
      return true
    end
    pair(self,from,now)
    return true
  end
  if from~=self.peer or not paired(self,now) then return false end
  local p=self.pair
  if op=="V" or op=="W" or op=="Y" then return verification(self,p,op,id,f,now) end
  local e={id=id,source=uint(f[7],255),amount=uint(f[8],MAX_GAIN),key=f[9]}
  if not eligible(e) then D.add("xp","invalid_reward");return false end
  if op=="A" then
    if #f~=10 or f[10]~="ok" and f[10]~="native" and f[10]~="skip" then return false end
    for i,out in ipairs(p.out) do
      if out.id==id and out.sent and same(out,e) then
        out.paid=f[10]=="ok"
        out.closed,out.ended=f[10]~="skip",true
        table.remove(p.out,i)
        D.event("xp","receipt",id,e.source,e.amount,out.paid and 1 or out.closed and 2 or 3)
        self.log("xp7 receipt "..id.." "..f[10])
        return true
      end
    end
    return false
  end
  -- A bounded receive window accepts reordering. A packet outside the
  -- window cannot displace a pending call or revive an old payment.
  local age=uint(f[10],40000)
  e.hand=e.source==1 and e.key==p.handKey
  if #f~=12 then return false end
  local dst,src=f[12]:match("^(%d+)%.(%d+)$")
  e.ref,e.bound,e.home=uint(f[11],INT),uint(dst,INT),uint(src,INT)
  if op~="E" or not age or not e.ref or not e.bound or e.bound==0 or e.bound>linkId(self.me)
    or not e.home or e.home==0 or e.home>linkId(self.peer)
    or id<=p.floor or id<=p.high-128 or id>p.high+64 then D.add("xp","bad_offer");return false end
  local old=p.seen[id%128]
  if old and old.id==id then
    if not same(old,e) or old.ref~=e.ref or old.bound~=e.bound or old.home~=e.home then
      D.add("xp","conflict")
      return false
    end
    D.add("xp","repeat_offer")
    ack(self,old,now)
    return true
  end
  if old and not old.result or #p.inbox>=64 or not claim(p,e) then
    if old and not old.result or #p.inbox>=64 then D.add("xp","inbox_full")
    else D.add("xp","unmatched_ref") end
    return false
  end
  p.high=math.max(p.high,id)
  p.seen[id%128]=e
  e.epoch=self.epoch
  e.at,e.origin=now,now-age/1000
  if e.hand then for _,a in ipairs(p.native) do handPair(a,e) end end
  p.inbox[#p.inbox+1]=e
  D.event("xp","incoming",id,e.source,e.amount,evidence(e),e.ref,e.home,e.bound)
  D.sample("xp","offer_age_ms",age)
  return true
end

local function transmit(self,p,now)
  for i=#p.out,1,-1 do
    local e=p.out[i]
    if not recent(now,e.at,40) then
      e.ended=true
      table.remove(p.out,i)
      D.event("xp","no_receipt",e.id,math.floor(e.source),math.floor(e.amount),e.sent and 1 or 0)
      self.log("xp7 no receipt "..e.id)
    end
  end
  -- A fresh or overdue offer must not be displaced by the first six
  -- retransmissions forever. Choose the earliest due time without
  -- changing the serial order used by correlation or acknowledgement.
  for _=1,6 do
    local due
    for _,e in ipairs(p.out) do
      if now>=e.next and (not due or e.next<due.next) then due=e end
    end
    if not due then break end
    if due.sent then D.add("xp","retry") end
    due.next,due.sent=now+1.5,true
    send(self,"E",self.peer,due.id,due,math.floor((now-due.at)*1000))
  end
end

-- A HUD callback is only a source hint. The history below must independently
-- confirm every point, including when two widgets report the same gain.
function X.hook(current)
  local function capture(_,state,param)
    local self,pc,registry,core=current()
    local now=os.clock()
    if not self or self.applying or not self.world or not recent(now,self.ready,.8) or #self.marks>=64
      or self.id~=address(state:get()) or self.pc~=address(pc) then return end
    local arg=param:get()
    local e={source=arg.Source,amount=arg.Amount,at=now,key=safe(identify,arg,registry,core,self,pc,now) or "-"}
    if eligible(e) then self.marks[#self.marks+1]=e;D.add("xp","hint") end
  end
  local function hook(n)
    local ok,a,b=pcall(RegisterHook,"/Script/Voyage.VoyageExpEventWidget:"..n,function(...)
      pcall(capture,...)
    end)
    return ok and (type(a)=="number" and a>0 or type(b)=="number" and b>0)
  end
  local normal=hook("OnPlayerExpChanged")
  return normal,hook("OnPlayerLevelCapExpChanged")
end
local function publish(self,p,e,now,parent)
  if not eligible(e) or #p.out>=64 or p.serial>=INT then
    D.event("xp","not_offered",math.floor(e.source),points(e.amount),
      e.amount>MAX_GAIN and 1 or #p.out>=64 and 2 or p.serial>=INT and 3 or 4,parent or 0)
    self.log("xp7 skipped out-of-range or busy reward")
    return
  end
  p.serial=p.serial+1
  e.id,e.next,e.bound=p.serial,now,linkId(self.peer)
  e.home,e.epoch=linkId(self.me),self.epoch
  if e.key==self.handKey then
    if self.handEnd then
      self.handEnd=nil
      e.hand=true
      for _,incoming in ipairs(p.inbox) do handPair(e,incoming) end
      self.log("xp7 hand completion "..e.id)
    else e.key="-" end
  end
  associate(p,e)
  p.out[#p.out+1]=e
  p.native[#p.native+1]=e
  while #p.native>256 or not recent(now,p.native[1].at,45) do table.remove(p.native,1) end
  D.event("xp","offer",e.id,math.floor(e.source),math.floor(e.amount),evidence(e),e.ref or 0,e.home,e.bound,parent or 0)
  self.log(("xp7 local %d source=%d delta=%d keyed=%s"):format(e.id,e.source,e.amount,tostring(keyed(e))))
end

-- Never accept just the first prefix that sums to the history delta.
-- Preserve genuine repeated equal rewards if the whole list balances.
-- Strip duplicate callbacks only when the result accounts for every XP.
local function notifications(marks,source,n,now)
  local rows,total={},0
  for _,m in ipairs(marks) do
    if m.source==source and recent(now,m.at,1) then
      rows[#rows+1],total=m,total+m.amount
    end
  end
  if total==n then return rows end
  if total<n or total>2*n then return end
  local clean,paired,sum={},{},0
  for _,m in ipairs(rows) do
    local twin
    for j=#clean,1,-1 do
      if not paired[j] and same(m,clean[j]) and recent(m.at,clean[j].at,.05) then
        twin=j
        break
      end
    end
    if twin then paired[twin]=true
    else clean[#clean+1],sum=m,sum+m.amount end
  end
  if sum==n then D.add("xp","duplicate_hints",#rows-#clean);return clean end
end
-- During a partial handshake the other peer may already be publishing.
-- Keep evidence only after a new baseline and a valid incoming Q, never
-- the saved profile or a delta accumulated while the link was down.
local function boundary(self,p,marks,old,state,now)
  local previous=self.observed
  local peer=recent(now,previous,.8) and self.hello and recent(now,self.answer,2) and self.hello
  local prior=p and p.lastBound
  if not old or not (previous or prior) then return true end
  local delta=safe(changes,self,old,state)
  level(old,state,2,0,delta)
  if not delta then
    if prior then return stop(self,"inconsistent reconnect progress") end
    self.balance=nil
    return true
  end
  balance(self,old,state,now)
  local gap=prior and (not peer or owner(peer)==p.owner) and p.gap or self.waiting
  for i,n in pairs(delta) do
    if types[i] then
      D.event("xp","boundary",i,points(n),peer and 1 or prior and 2 or 3)
      self.log(("xp7 boundary local source=%d delta=%d unshared"):format(i,n))
    end
    if types[i] and (peer or prior) then
      while #gap>0 and not recent(now,gap[1].at,45) do table.remove(gap,1) end
      local rows=peer and notifications(marks,i,n,now) or nil
      for _,r in ipairs(rows or {{source=i,amount=n,key=UNKNOWN,at=now}}) do
        if #gap>=64 then return stop(self,"too many offline changes") end
        r.through,r.past=prior or 0,p and p.lastPeer
        if peer then
          r.target,r.home,r.bound=peer,linkId(self.me),linkId(peer)
        end
        gap[#gap+1]=r
      end
    end
  end
  return true
end
local function observe(self,now,ps)
  local marks,old=self.marks,self.before
  self.marks,self.before={},nil
  local state=safe(read,self,ps)
  if not state then return stop(self,"history unavailable") end
  self.before=state
  local early=self.early
  self.early=nil
  if early and recent(now,early.at,.8) then reply(self,early.from,early.id,now) end
  local p=self.pair
  if not paired(self,now) or not self.active then
    local live=paired(self,now)
    -- Only the last short polling interval may become payable. The
    -- previous tick must already have seen a valid Q or R from this peer
    -- and sampled the new link twice. No history from the gap is published.
    local fresh=live and self.primed==self.peer and recent(now,self.observed,.4)
    if not fresh and not boundary(self,p,marks,old,state,now) then return end
    self.active=nil
    local r=self.response
    self.primed=recent(now,self.observed,.4) and
      (recent(now,self.answer,.4) and self.hello or r and recent(now,r.at,.4) and r.from)
    self.observed=now
    if not live then return true end
    if not p.lastBound then p.gap=self.waiting end
    self.waiting={}
    self.primed=nil
    self.epoch={}
    self.active,p.lastBound,p.lastPeer=true,linkId(self.me),linkId(self.peer)
    D.event("xp","paired",self.role=="H" and 1 or 2,p.lastBound,p.lastPeer,fresh and 1 or 0)
    self.log("xp7 paired")
    if not fresh then return true end
  end
  self.observed=now
  if not old then return stop(self,"lost progress baseline") end
  local delta=safe(changes,self,old,state)
  level(old,state,1,0,delta)
  if not delta then return stop(self,"inconsistent local progress") end
  balance(self,old,state,now)
  for i=0,8 do
    local n=delta[i]
    if n and types[i] then
      local events=notifications(marks,i,n,now)
      localDelta(old,state,i,n,events and #events or 0,0)
      if events then
        for _,e in ipairs(events) do publish(self,self.pair,e,now) end
      else
        -- HUD hidden or missed a notification. Only the verified delta
        -- for this source in this one observation is eligible.
        publish(self,self.pair,{source=i,amount=n,at=now,key=UNKNOWN},now)
      end
    end
  end
  return true
end

-- For one unknown history sample, look for a unique sum of *whole*,
-- individually identified offers. No authority to invent a partial grant,
-- combine anonymous rows or pick one of several equally possible sets.
-- At most 64 rows and 40 Lua integer words per row (MAX_GAIN = 2500).
local function uniqueParts(rows,goal)
  if #rows>64 or goal<2 or goal>MAX_GAIN then return end
  local previous={[0]={[0]=1}}
  local multiple,keys={},{}
  local words,bit=goal//64,1<<(goal%64)
  for i,r in ipairs(rows) do
    if not keyed(r) or keys[r.key] or r.amount==goal then return end
    keys[r.key]=true
    local offset,shift=r.amount//64,r.amount%64
    local first,nextSet,nextMultiple=previous[i-1],{},{}
    for j=0,words do
      local k=j-offset
      local old=first[j] or 0
      local added=((first[k] or 0)<<shift) | ((first[k-1] or 0)>>(64-shift))
      local repeated=((multiple[k] or 0)<<shift) | ((multiple[k-1] or 0)>>(64-shift))
      nextSet[j]=old | added
      nextMultiple[j]=(multiple[j] or 0) | repeated | (old & added)
    end
    previous[i],multiple=nextSet,nextMultiple
    if multiple[words] & bit~=0 then return end
  end
  if ((previous[#rows][words] or 0) & bit)==0 then return end
  local keep,need={},goal
  for i=#rows,1,-1 do
    if ((previous[i-1][need//64] or 0) & (1<<(need%64)))==0 then
      keep[#keep+1],need=rows[i],need-rows[i].amount
    end
  end
  if need==0 and #keep>=2 then return keep end
end

-- A history sample may cover several rewards observed separately by the
-- peer. Drop an uncertain transfer only for matching totals from the same
-- source. Never search for an arbitrary subset that happens to add up.
local function ambiguous(self,p,e)
  if e.ambiguous then return true end
  if e.hand or e.independent or (e.covered or e.ref~=0) and not e.partial then return false end
  local own,peer,counts={},{e},{[e.amount]=-1}
  local localSum,remoteSum=0,e.amount
  local low,high=e.origin,e.origin
  -- A partial claim for the same object may belong to an ordinary/banked
  -- level-cap split. Keep it live until all its pending offers settle.
  local pending={}
  if e.partial then pending[e.partial]=true end
  -- A fragment can arrive as the check starts. Include it only while
  -- every offer in the comparison is still open and neither direction
  -- has accepted its approval. A completed offer cannot reopen an old group.
  local here,there=linkId(self.me),linkId(self.peer)
  local open=e.bound==here and e.home==there and e.epoch==self.epoch and not e.approved
  local history=e.key==UNKNOWN
  local function nearby(t,r,live)
    local dt=math.abs(t-e.origin)
    if dt>OPEN_LIMIT or dt>VERIFY and not live then return false end
    open,history=open and live and r.epoch==self.epoch,history or r.key==UNKNOWN
    low,high=math.min(low,t),math.max(high,t)
    return true
  end
  for _,v in ipairs(p.inbox) do
    if v~=e and v.source==e.source and v.bound==e.bound and v.home==e.home
        and not v.independent and not v.hand and not v.ambiguous
        and (not v.covered and v.ref==0 or v.partial and e.key==v.key)
        and nearby(v.origin,v,v.bound==here and not v.approved) then
      peer[#peer+1],remoteSum=v,remoteSum+v.amount
      if v.partial then pending[v.partial]=true end
      counts[v.amount]=(counts[v.amount] or 0)-1
    end
  end
  for _,a in ipairs(p.native) do
    if a.source==e.source and sameLink(a,e) and (not a.used or pending[a.id]) and not a.independent and not a.hand
        and a.sent and not a.paid and nearby(a.at,a,a.bound==there and not a.ended and (not a.answered or a.rechecking)) then
      own[#own+1],localSum=a,localSum+a.amount
      counts[a.amount]=(counts[a.amount] or 0)+1
    end
  end
  if localSum<e.amount or high-low>OPEN_LIMIT or high-low>VERIFY and not (open and history) then return false end
  local function uniform(rows,k)
    for _,r in ipairs(rows) do if r.key~=k then return false end end
    return true
  end
  local retained,series,components
  local function skip()
    for _,a in ipairs(own) do a.used,a.veto=true,true end
    for _,v in ipairs(peer) do v.ambiguous,v.covered=true,v.amount end
    if components then
      self.log(("xp7 ambiguous components source=%d matched=%d retained=%d"):format(e.source,components,series))
    elseif series then
      self.log(("xp7 ambiguous series source=%d retained=%d"):format(e.source,series))
    elseif retained then
      self.log(("xp7 ambiguous remainder source=%d retain=%d"):format(e.source,retained))
    end
    D.event("xp","ambiguous",e.source,math.floor(localSum),#own,#peer,components or 0,math.floor(series or retained or 0))
    self.log(("xp7 ambiguous history source=%d total=%d local=%d peer=%d skip")
      :format(e.source,localSum,#own,#peer))
    return e.ambiguous==true
  end
  -- A pending partial claim may already have crossed an equal-sized
  -- counterpart. Resolve the whole object first, without detaching it.
  if localSum==remoteSum and next(pending) and keyed(e)
      and uniform(own,e.key) and uniform(peer,e.key) then return skip() end
  -- Preserve chronological runs first. Non-contiguous parts require a
  -- single possible sum of distinct identified rewards.
  local function consecutive()
    if localSum==remoteSum or not history or next(pending) then return false end
    local small,large=own,peer
    if localSum>remoteSum then small,large=peer,own end
    local goal=math.min(localSum,remoteSum)
    local keep={}
    if #small==1 and small[1].key==UNKNOWN and #large>=4 then
      table.sort(large,function(a,b)return a.id<b.id end)
      local first,sum=1,0
      for j,r in ipairs(large) do
        sum=sum+r.amount
        while sum>goal do sum,first=sum-large[first].amount,first+1 end
        if sum==goal and first<j then
          for k=first,j do keep[#keep+1]=large[k] end
          break
        end
      end
      if #keep==0 then
        -- Rows are in stable serial order. Memoize both outcomes for
        -- this game tick, including an impossible or non-unique sum.
        local ids={large==own and "o" or "p",goal}
        for _,r in ipairs(large) do ids[#ids+1]=r.id end
        local k=table.concat(ids,"/")
        keep=p.sums[k]
        if keep==nil then
          keep=uniqueParts(large,goal) or false
          p.sums[k]=keep
        end
        if not keep then return false end
        components=#keep
      end
    elseif #small>=2 and #large>=3 then
      -- The extra offers may be on the same side as the history sample.
      for _,r in ipairs(large) do
        if r.key==UNKNOWN then
          if r.amount~=goal or #keep~=0 then return false end
          keep[1]=r
        else
          for _,v in ipairs(small) do
            if keyed(r) and r.key==v.key then return false end
          end
        end
      end
    end
    if #keep==0 then return false end
    if large==own then own=keep else peer=keep end
    series,localSum=math.abs(localSum-remoteSum),goal
    return true
  end
  if consecutive() then return skip() end
  -- A single history observation may cover the peer's series, with one
  -- additional whole reward on either side. Keep that reward payable.
  -- An exact object match takes precedence. Equal unidentifiable amounts
  -- of the same source use the highest ID; no partial amount is invented.
  local function remainder()
    if localSum==remoteSum then return false end
    local small,large=own,peer
    if localSum>remoteSum then small,large=peer,own end
    local separate=#small==1 and small[1].key==UNKNOWN and #large>=3
    if not separate and not (#small>=2 and #large==2) then return false end
    local excess,other=math.abs(remoteSum-localSum)
    for j,r in ipairs(large) do
      if r.partial or r.covered or r.used then return false end
      if r.amount==excess and (separate or large[3-j].key==UNKNOWN)
          and (not other or r.id>large[other].id) then other=j end
    end
    if not other then return false end
    local r=large[other]
    for _,v in ipairs(small) do
      if v.partial or v.covered or v.used or keyed(r) and r.key==v.key then return false end
    end
    table.remove(large,other)
    retained,localSum=excess,math.min(localSum,remoteSum)
    return true
  end
  if remainder() then return skip() end
  if counts[e.amount]==0 then return false end
  -- Equal denominations with equal counts keep normal per-event credit.
  -- For example a nearby pair of +7 rewards (mirrored or independent)
  -- cannot hide a +5 versus +2,+3. Preserve exact object matches too.
  -- An award larger than the peer's entire observation cannot be a
  -- constituent of that observation. Do not suppress its normal payment.
  local ceiling=remoteSum
  for i=#peer,1,-1 do
    local n=peer[i].amount
    if counts[n]==0 or n>localSum then
      table.remove(peer,i)
      remoteSum=remoteSum-n
    end
  end
  for i=#own,1,-1 do
    local a=own[i]
    if counts[a.amount]==0 or a.amount>ceiling then
      table.remove(own,i)
      localSum=localSum-a.amount
    elseif keyed(a) then
      for j=#peer,1,-1 do
        if same(a,peer[j]) then
          if peer[j]==e then return false end
          table.remove(own,i)
          table.remove(peer,j)
          localSum=localSum-a.amount
          remoteSum=remoteSum-a.amount
          break
        end
      end
    end
  end
  if localSum~=remoteSum and not remainder() then return false end
  if not (uniform(own,UNKNOWN) or uniform(peer,UNKNOWN)
      or keyed(e) and uniform(own,e.key) and uniform(peer,e.key)) then return false end
  return skip()
end

-- Answer only on the next verified game tick, after observing local income.
-- One veto is enough: a peer may have seen another part of the same reward.
local function echoWitness(self,p,line,source,now)
  local first,after
  for _,e in pairs(p.seen) do
    if e.source==source and e.confirmedBy==self.peer and recent(now,e.approved,40) then
      if not first or e.id<first.id then first=e end
      if e.id>(p.lastEcho or 0) and (not after or e.id<after.id) then after=e end
    end
  end
  local e=after or first
  if e then line[10],line[11],p.lastEcho=e.id,e.confirmed,e.id end
end
local function answerChecks(self,p,now)
  local scanned,sent={},0
  for _,a in ipairs(p.out) do
    local q=a.question
    if q and (not a.answered or now>=a.answered+.3) then
      a.question=nil
      if recent(now,q.at,2) and complete(p,a.source,q.open,q.seen) then
        -- The peer requested this same open ID with a newer set of
        -- records. A lost receipt on its own is not proof it is unpaid.
        a.rechecking=a.answered and q.seal~=a.answerCode and not a.witness
        if not scanned[a.source] or a.rechecking then
          scanned[a.source]=true
          for _,v in ipairs(p.inbox) do
            if v.source==a.source then ambiguous(self,p,v) end
          end
        end
        a.rechecking=nil
        local line={"x7","W",self.role,self.me,self.peer,a.id,a.source,q.seal,
          a.veto and "veto" or "allow"}
        echoWitness(self,p,line,a.source,now)
        self.send(table.concat(line,"\t"))
        sent,a.answered,a.answerCode=sent+1,now,q.seal
        if sent>=6 then return end
      end
    end
  end
end

-- A mirrored death, item removal or mission can award XP natively on both
-- PCs. Cancel one counterpart, never all equal-sized events in a time span.
local function credit(self,p,e)
  -- Secondary returns describe the existing match for diagnostics only.
  if e.covered then return e.covered,1,e.ref end
  if e.independent then return 0,2 end
  local chosen,score
  for _,a in ipairs(p.native) do
    if sameLink(a,e) and not a.used and not a.independent and not (a.hand and e.hand) and a.source==e.source then
      local dt=math.abs(e.origin-a.at)
      local match=keyed(e) and e.key==a.key
      -- The first offer can be lost. A later retry must use the same
      -- window as an in-flight claim in the opposite direction.
      if (match and dt<=(e.source==4 and 8 or HOLD))
        or ((not keyed(e) or not keyed(a) or e.hand or a.hand) and a.amount==e.amount and dt<=HOLD) then
        local cost=dt+(match and 0 or 10)+(a.amount==e.amount and 0 or 5)+((a.hand or e.hand) and 20 or 0)
        if not score or score>cost then chosen,score=a,cost end
      end
    end
  end
  if chosen then
    chosen.used=true
    return chosen.amount,3,chosen.id
  end
  local pending
  for _,v in ipairs(p.gap) do
    if v.target==self.peer and sameLink(v,e) and v.source==e.source and v.amount==e.amount
        and math.abs(v.at-e.origin)<=.6 then
      if keyed(e) and e.key==v.key then
        v.amount=0
        self.log("xp7 boundary matched "..e.id)
        return e.amount,4
      end
      if not keyed(v) or not keyed(e) then pending=v end
    end
  end
  if pending then
    pending.amount=0
    self.log("xp7 boundary ambiguous "..e.id.." skip")
    return nil
  end
  local covered=0
  for _,v in ipairs(p.gap) do
    if v.source==e.source and v.amount>0 and e.bound<=v.through
      and e.home<=v.past
      and (e.bound<p.lastBound or e.origin<=v.at+.6) then
      local n=math.min(e.amount-covered,v.amount)
      covered,v.amount=covered+n,v.amount-n
      if covered==e.amount then break end
    end
  end
  return covered,covered>0 and 5 or 0
end
local function budget(self,now,amount)
  self.paid=self.paid or {}
  local sum=amount
  for i=#self.paid,1,-1 do
    local e=self.paid[i]
    if not recent(now,e.at,10) then table.remove(self.paid,i) else sum=sum+e.amount end
  end
  if sum>5000 or #self.paid>=64 then return false,self.paid[1].at+10.01 end
  self.paid[#self.paid+1]={at=now,amount=amount}
  return true
end
local function settle(self,p,e,ps,now)
  if ambiguous(self,p,e) then D.event("xp","skip",e.id,e.source,e.amount,1);return "skip" end
  if e.denied or e.approval=="veto" then
    D.event("xp","skip",e.id,e.source,e.amount,2)
    self.log("xp7 bilateral veto "..e.id.." skip")
    return "skip"
  end
  local covered,method,match=credit(self,p,e)
  if not covered then D.event("xp","skip",e.id,e.source,e.amount,3);return "skip" end
  local amount=e.amount-covered
  if amount<=0 then
    D.event("xp","covered",e.id,e.source,e.amount,math.floor(covered),method,match or 0)
    return "native"
  end
  local b,i=self.before,e.source
  if not b or b.xp>INT-amount or b.bank>INT-amount or (b.regular[i] or 0)>INT-amount
    or (b.extra[i] or 0)>INT-amount then
    D.event("xp","skip",e.id,i,e.amount,b and 4 or 5)
    return "skip"
  end
  local allowed,retry=budget(self,now,amount)
  if not allowed then
    if not e.delay then D.event("xp","defer",e.id,i,math.floor(amount)) end
    if covered>0 then e.covered=covered end
    e.delay=retry
    return "wait"
  end
  -- No names, locations, native objects, levels, XP totals or skill choices
  -- from the network enter this function call.
  D.event("xp","attempt",e.id,i,math.floor(amount),math.floor(covered),method,match or 0)
  self.applying=true
  local ok,accepted=pcall(function()
    return ps:GainExp({Source=i,Amount=amount,SourceLocation={X=0,Y=0,Z=0},bUseSourceLocation=false})
  end)
  self.applying=false
  local after=safe(function()
    if self.id==address(ps) and not ps:IsActorBeingDestroyed() then return read(self,ps) end
  end)
  self.before=after
  local diff=safe(changes,self,b,after)
  if not ok or accepted~=true or not diff or diff[i]~=amount then
    -- A throw, false return or failed read-back may follow a committed grant.
    D.event("xp","uncertain",e.id,i,math.floor(amount),
      not ok and 1 or accepted==true and 2 or accepted==false and 3 or 4,
      not after and 1 or not diff and 2 or 3,diff and points(diff[i] or 0) or -1)
    level(b,after,3,e.id,false)
    return stop(self,"unverified native gain")
  end
  local cap=(after.extra[i] or 0)-(b.extra[i] or 0)
  D.event("xp","applied",e.id,i,math.floor(amount-cap),math.floor(cap))
  level(b,after,3,e.id,true)
  -- A native grant can itself complete an objective. Only distinct
  -- independently accounted sources can become new offers, never this one.
  for j=0,8 do
    if j~=i and types[j] and diff[j] then
      localDelta(b,after,j,diff[j],0,e.id)
      publish(self,p,{source=j,amount=diff[j],key=UNKNOWN,at=now},now,e.id)
    end
  end
  self.log(("xp7 verified %d source=%d added=%d"):format(e.id,i,amount))
  return "ok"
end

function X:tick(now,pc,world,hands)
  if not self.world or self.stopped then return end
  -- Only the local hand job observed by fabricator_visual, never the
  -- other player's visual effect. Track the end before the slower XP poll.
  if hands and recent(now,hands.at,1.1) then
    if not self.handLast then
      self.handPawn=safe(function()return address(pc.Pawn)end)
      -- Phases of the observed local visual signal only. A pause or a
      -- missing sample can also stop it. No grant is inferred here.
      D.event("xp","hand_fx",1)
    end
    self.handLast,self.handEnd=now,nil
  elseif self.handLast then
    self.handEnd=recent(now,self.handLast,.55) and now or nil
    D.event("xp","hand_fx",self.handEnd and 2 or 3)
    self.handLast=nil
  end
  if now<self.next then return end
  self.next,self.ready=now+.12,nil
  if not self.game then
    self.game=safe(contract)
    if not self.game then return stop(self,"unsupported game API") end
  end
  local ps=safe(player,self,pc,world)
  if not ps then D.add("xp","no_player");self.active,self.primed,self.balanceAt=nil,nil,nil;return end
  self.ready=now
  if not observe(self,now,ps) then return end
  self.balanceAt=now
  if now>=self.nextAsk then
    self.probe=self.probe+1
    self.response=nil
    local live=paired(self,now)
    self.ask,self.nextAsk,self.retry=now,now+(live and 2 or 1),not live
    send(self,"Q","-",self.probe)
  elseif self.retry and self.ask and not paired(self,now) then
    -- Retry once without replacing the challenge. Delayed replies stay valid.
    self.retry=nil
    send(self,"Q","-",self.probe)
  end
  if not paired(self,now) then return end
  local p=self.pair
  transmit(self,p,now)
  p.sums={}
  answerChecks(self,p,now)
  if #p.inbox==0 then return end
  -- New checks must proceed even while one older grant is settling.
  local queue,index,snapshots={},nil,{}
  for i,e in ipairs(p.inbox) do
    if now>=e.at+VERIFY and (not e.delay or now>=e.delay) then
      if not recent(now,e.origin,40) or checked(self,p,e,now,queue,snapshots) then index=index or i end
    end
  end
  if #queue>0 then sendChecks(self,queue,now) end
  if not index then return end
  -- Reserve before native entry, including on a failed read-back.
  local e=table.remove(p.inbox,index)
  e.result="skip"
  if recent(now,e.origin,40) then
    local ok,result=pcall(settle,self,p,e,ps,now)
    if not ok then
      D.event("xp","interrupted",e.id,e.source,e.amount)
      stop(self,"award interrupted")
    elseif result then e.result=result end
  else
    D.event("xp","skip",e.id,e.source,e.amount,6)
    self.log("xp7 bilateral timeout "..e.id.." skip")
  end
  if e.result=="wait" then
    e.result=nil
    p.inbox[#p.inbox+1]=e
    self.log("xp7 deferred "..e.id)
    return
  end
  ack(self,e,now)
  self.log(("xp7 received %d source=%d delta=%d %s"):format(e.id,e.source,e.amount,e.result))
end
return X

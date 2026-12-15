-- Natural phone calls only. Pure Lua 5.4, no engine, file or transport access.
-- One instance per loaded phone observer. The adapter owns all native checks.
-- t7 N op role from to seq ack ownEvent peerEvent actorKey play evidence
local D=require("coop_diag")
local N={}
local stage={O=1,B=2,D=3,K=4,J=5,L=6,V=7,A=8,X=9,pending=10,ready=11,done=12}
local reasonCode={clock=1,expired=2,size=3,fields=4,endpoint=5,refused=6,early=7,
  conflict=8,contradiction=9,replay=10,echo=11,batch=12,input=13,identity=14,
  ["local"]=15,phase=16,state=17,["late-read"]=18,readback=19,answer=20,
  ["no-input"]=21,final=22,spent=23}
-- Do not attach diagnostic state to the protocol or retain a closed call.
local trace=setmetatable({},{__mode="k"})
N.__index=N
local MAX=2147483647
local REFRESH,AGE,GAP=.32,2.8,.8
local serial,stamps=0,0 -- Independent of ordinary t7. Never reused by a new observer.
local function number(x,low,high)
  return type(x)=="number" and x>=low and x<=high and math.tointeger(x)
end
local function uint(x,limit)
  if type(x)~="string" or #x>10 or not (x=="0" or x:match("^[1-9]%d*$")) then return end
  local n=tonumber(x)
  if n<=limit then return n end
end
local function session(x)
  if type(x)~="string" or #x>52 then return end
  local owner,link=x:match("^([1-9]%d*%-%d+%-[1-9]%d*)%.([1-9]%d*)$")
  if owner and #owner<=40 and not owner:find("%-0%d") then
    local k=uint(link,MAX)
    if k then return owner,k end
  end
end
local function fresh(now,t,limit)
  return t and now>=t and now-t<=limit
end
-- Same canonical prefix and successor as phone_journal.labels. The wire
-- supplies neither an index to use nor a reference to a game object.
local function journal(s)
  if type(s)~="string" or #s>15 then return end
  local hex,prior,day=s:match("^B([%da-f]+)([em])%.(%d+)$")
  if not hex or #hex~=5 or not uint(day,9999999) then return end
  local bits=tonumber(hex,16)
  for i=0,19 do
    if bits==(1<<i)-1 and (i>0 or prior=="e") then
      return i,("%s.%05x.%d"):format(s,(1<<(i+1))-1,i)
    end
  end
end
local function same(e,s)
  return type(s)=="table" and not getmetatable(s) and s.role==e.role
    and s.localSession==e.mine and s.peerSession==e.peer and s.actorKey==e.key
    and s.event==e.event and s.base==e.base and s.play==e.play
end
local function reject(self,reason)
  local e=self.call
  if e and reason~="reset" then
    D.event("phone","n_reject",reasonCode[reason] or 0,stage[e.phase] or 0,e.event,e.other or 0,e.index,e.rx,e.ack)
  end
  self.call,self.reason=nil,reason
  return false
end
function N.new()
  return setmetatable({spent=0,known={},owners=0},N)
end
function N:reset()
  -- Drop every authorization, but keep the replay fences and consumed bits.
  reject(self,"reset")
end
local function clock(self,now)
  if type(now)~="number" or not (now>=0 and now<math.huge)
      or self.now and self.now>now then return reject(self,"clock") end
  self.now=now
  return true
end
local function begin(self,s,now)
  if type(s)~="table" or getmetatable(s) or s.status~="ringing"
      or s.role~="H" and s.role~="C" or type(s.actorKey)~="string" or #s.actorKey>90
      or not s.actorKey:match("^BP_Boat_Barge_C%d+LevelInstanceBP_Module_Boat_Phone_C_%d+$") then return end
  local a,al=session(s.localSession)
  local b,bl=session(s.peerSession)
  local event,play=number(s.event,1,MAX),number(s.play,0,1000000)
  local i,proof=journal(s.base)
  if not a or not b or a==b or not event or not play or not i or self.spent & (1<<i)~=0 then return end
  local h,g=self.known[a],self.known[b]
  if h and (al<h.link or event<=h.event or not h.home or h.role~=s.role)
      or g and (bl<g.link or g.home or g.role==s.role) then return end
  -- Do not evict an older replay fence. These identities are local inputs.
  local added=(h and 0 or 1)+(g and 0 or 1)
  if self.owners+added>32 then return end
  self.owners=self.owners+added
  h=h or {home=true,role=s.role}
  g=g or {event=0,seq=0,role=s.role=="H" and "C" or "H"}
  h.link,h.event,g.link=al,event,bl
  self.known[a],self.known[b]=h,g
  local e={mine=s.localSession,peer=s.peerSession,key=s.actorKey,role=s.role,event=event,
    play=play,base=s.base,index=i,proof=proof,phase="O",at=now,due=now,
    peerFence=g,sent={},recent={},batch={},rx=0,ack=0}
  trace[e]={}
  self.call,self.reason=e,nil
  return e
end

-- O offer, B reciprocal baseline. D verified single native answer.
-- K/J and L/V are distinct challenge/response rounds. X is a refusal.
local evidence={D=true,J=true,V=true,A=true}
local replies={B="OB",D="B",K="D",J="K",L="J",V="L",A="V"}
local function send(e,op,now)
  if serial==MAX then return end
  serial=serial+1
  local offer=op=="O"
  local seq=serial
  if op~="X" then
    e.sent[seq%32]={seq=seq,at=now,op=op,other=e.other}
    e.due=now+REFRESH
  end
  -- A is constructed here, and only dispatched after both native checks.
  D.add("phone","n_built")
  local t=trace[e]
  if t and t.tx~=op then
    t.tx=op
    D.event("phone","n_build",stage[op] or 0,e.event,offer and 0 or e.other or 0,seq,offer and 0 or e.rx,e.index)
  end
  return table.concat({"t7","N",op,e.role,e.mine,e.peer,seq,offer and 0 or e.rx,
    e.event,offer and 0 or e.other,e.key,e.play,evidence[op] and e.proof or e.base},"\t")
end
local function expire(self,e,now)
  if not fresh(now,e.at,GAP) or e.peerAt and not fresh(now,e.peerAt,AGE)
      or e.action and not fresh(now,e.action,5.2)
      or e.remote and not fresh(now,e.remote,3.6)
      or e.ready and not fresh(now,e.ready,.35) then
    return reject(self,"expired")
  end
  return true
end
function N:receive(line,now)
  local e=self.call
  if not e or type(line)~="string" or line:sub(1,4)~="t7\tN" then return false end
  if not clock(self,now) or not expire(self,e,now) then return false end
  if #line>320 or line:sub(5,5)~="\t" then return reject(self,"size") end
  local f={}
  for v in (line.."\t"):gmatch("([^\t]*)\t") do
    if #f==13 then return reject(self,"fields") end
    f[#f+1]=v
  end
  if #f~=13 then return reject(self,"fields") end
  -- Ignore unrelated old pairs. A changed endpoint on this very link is
  -- a conflict even if another message in this batch has the right tokens.
  if f[5]~=e.peer and f[6]~=e.mine then return false end
  if f[5]~=e.peer or f[6]~=e.mine then return reject(self,"endpoint") end
  local op,role=f[3],f[4]
  if op=="X" then return reject(self,"refused") end
  if op=="D" and not e.stamp then return reject(self,"early") end
  local seq,ack,id,other=uint(f[7],MAX),uint(f[8],MAX),uint(f[9],MAX),uint(f[10],MAX)
  if role~=(e.role=="H" and "C" or "H") or f[11]~=e.key or uint(f[12],1000000)~=e.play
      or f[13]~=(evidence[op] and e.proof or e.base) or not seq or seq==0 or not ack
      or not id or id==0 or not other or e.other and id~=e.other
      or (op~="O" and (other~=e.event or ack==0 or not replies[op]))
      or (op=="O" and (ack~=0 or other~=0)) then return reject(self,"conflict") end
  if seq<=e.rx then
    if e.recent[seq%32]~=line then return reject(self,"contradiction") end
    D.add("phone","n_duplicate")
    return false
  end
  local fence=e.peerFence
  if seq<=fence.seq or not e.other and id<=fence.event or ack<e.ack then
    return reject(self,"replay")
  end
  local proof=e.sent[ack%32]
  if op~="O" then
    if not proof or proof.seq~=ack or not fresh(now,proof.at,AGE)
        or not replies[op]:find(proof.op,1,true) or proof.op~="O" and proof.other~=id then
      return reject(self,"echo")
    end
  end
  if #e.batch>=12 then return reject(self,"batch") end
  fence.event,fence.seq=id,seq
  e.other,e.rx,e.ack,e.recent[seq%32]=id,seq,ack,line
  e.batch[#e.batch+1]={op=op,proof=proof,at=now}
  D.add("phone","n_received")
  if op~="O" then D.sample("phone","n_echo_ms",math.floor((now-proof.at)*1000+.5)) end
  local t=trace[e]
  if t and t.rx~=op then
    t.rx=op
    D.event("phone","n_rx",stage[op] or 0,e.event,id,seq,ack,e.index)
  end
  return true
end
-- Consume every accepted frame, not just the last frame of an input batch.
-- No challenge can be answered by another frame of that same batch.
local function consume(e,q,now)
  if not fresh(now,q.at,.55) then return false end
  local op,p=q.op,e.phase
  if op=="O" and (p=="O" or p=="B" and not e.stamp) then
    if p=="O" then e.phase,e.due="B",now end
  elseif op=="B" and (p=="O" or p=="B" or p=="pending" or p=="D") then
    if p=="O" then e.phase,e.due="B",now end
    if q.proof.op=="B" then
      if not e.stamp then stamps=stamps+1;e.stamp=stamps end
      e.linked=q.at
    end
  elseif op=="D" and e.stamp and not e.action and (p=="B" or p=="K") then
    if p=="B" then
      if not fresh(now,e.linked,AGE) then return false end
      e.phase,e.remote,e.due="K",now,now
    end
  elseif op=="K" and (p=="D" or p=="J") then
    if p=="D" then e.phase,e.due="J",now end
  elseif op=="J" and (p=="K" or p=="L") then
    if p=="K" then
      e.first,e.phase,e.due=now,"L",now+.15
    end
  elseif op=="L" and (p=="J" or p=="V") then
    if p=="J" then e.phase,e.due="V",now end
  elseif op=="V" and (p=="L" or p=="ready") then
    if not fresh(now,e.first,1.6) or q.proof.at<e.first+.15 or q.at<=q.proof.at then return false end
    e.ready,e.phase=e.ready or now,"ready"
  elseif op=="A" and p=="V" and e.action then
    -- Receipt is diagnostic only. It cannot authorize another journal entry.
    e.phase="done"
  else return false end
  if p~=e.phase then D.event("phone","n_phase",stage[p] or 0,stage[e.phase] or 0,stage[op] or 0,e.event,e.other or 0,e.index) end
  e.peerAt=q.at
  return true
end
function N:answer(stamp,now)
  local e=self.call
  if not e or not clock(self,now) or not expire(self,e,now) then return false end
  if not stamp or stamp~=e.stamp or e.phase~="B" or not fresh(now,e.linked,1.9)
      or not fresh(now,e.at,.5) then return reject(self,"input") end
  e.action,e.phase=now,"pending"
  return true
end
function N:tick(s,now)
  if not clock(self,now) then return end
  local e=self.call or begin(self,s,now)
  if not e or not expire(self,e,now) then return end
  if not same(e,s) then reject(self,"identity");return end
  local function fail(reason)
    reject(self,reason)
    if e.other then return send(e,"X",now) end
  end
  if s.status=="failed" then return fail("local") end
  for _,q in ipairs(e.batch) do
    if not consume(e,q,now) then return fail("phase") end
  end
  e.batch,e.at={},now
  if e.phase=="done" then
    if s.status~="answered" or not e.action then return fail("state") end
    self.call,self.reason=nil,"receipt"
    return nil,e.stamp,true
  end
  if e.action then
    if not e.firstRead and not fresh(now,e.action,1.8) then return fail("late-read") end
    if s.status=="pending" then
      if e.firstRead then return fail("readback") end
      return nil,e.stamp
    end
    if s.status~="answered" then return fail("answer") end
    e.firstRead=e.firstRead or now
    if e.phase=="pending" and now>=e.firstRead+.15 and now>=e.action+.65 then
      e.phase,e.due="D",now
    end
  elseif s.status~="ringing" then return fail("no-input") end
  local wire
  if e.phase~="pending" and e.phase~="ready" and now>=e.due then wire=send(e,e.phase,now) end
  return wire,e.stamp
end
-- Call only after draining the batch and checking the original receiver again.
-- An index is evidence of agreement. It is never a command to stop a call.
function N:take(stamp,s,now)
  local e=self.call
  if not e or not clock(self,now) or not expire(self,e,now) then return end
  if not stamp or stamp~=e.stamp or e.phase~="ready" or #e.batch~=0 then return end
  if not same(e,s) or s.status~="ringing" or e.action or not fresh(now,e.at,.10) then
    reject(self,"final");return
  end
  local bit=1<<e.index
  if self.spent & bit~=0 then reject(self,"spent");return end
  self.spent=self.spent | bit
  self.call,self.reason=nil,"taken"
  -- The caller dispatches this receipt only on a successful native readback.
  return e.index,send(e,"A",now)
end
return N

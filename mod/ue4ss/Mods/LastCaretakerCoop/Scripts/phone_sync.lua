-- The barge phone is a streamed actor. Its level is not the controller's
-- world. Validate the live barge and RingAudio in that world instead.
-- t7 role session seq target echo phone I|X|R|S|P|A|K|J origin event counter evidence
-- I idle, X unavailable, R ringing, S stopped, P input seen on end,
-- A end with a counter increment and one newly observed fragment.
-- R can include the previous ordered journal. K acknowledges the stopped
-- mirror. Two independently acknowledged J reports can authorize one exact
-- entry. Neither an action P nor a diagnostic index A can change a journal.
local D=require("coop_diag")
local Journal=require("phone_journal")
local Early=require("phone_early")
local Daily=require("phone_daily")
local P={}
local side={H=1,C=2}
local opCode={I=1,X=2,R=3,S=4,P=5,A=6,K=7,J=8}
local stopCode={link=1,stale=2,power=3,idle=4,peer=5}
local findCode={["API unavailable"]=1,["ambiguous phone"]=2,["no live barge phone"]=3}
local function flags(s)
  if not s then return -1 end
  return (s.on and 1 or 0)+(s.ring and 2 or 0)+(s.audio and 4 or 0)+(s.wave and 8 or 0)
end
local function day(s)return s.day>=0 and s.day<=9999999 and math.tointeger(s.day) or -1 end
-- Count normal tick samples over a continuous ringing interval, including
-- calls already active at link. No UE references or timestamps leave here.
local windows=setmetatable({},{__mode="k"})
local function ms(t,at)
  if t and t>=at and t-at<2147483 then return math.floor((t-at)*1000+.5) end
  return -1
end
local function closeWindow(self,why,now)
  local v=windows[self]
  if not v then return end
  windows[self]=nil
  D.event("phone","ring_window",v.origin or 0,v.event or 0,why,ms(now or v.last,v.at),
    v.samples,v.playing,v.pulses,ms(v.first,v.at))
end
local function listen(self,e,s,now)
  local v=windows[self]
  if not v then
    v={at=now,samples=0,playing=0,pulses=0}
    windows[self]=v
  end
  if e and not v.origin then v.origin,v.event=side[e.origin],e.event end
  v.last,v.samples=now,v.samples+1
  if s.audio then
    if not v.active then v.pulses=v.pulses+1 end
    v.first,v.playing=v.first or now,v.playing+1
  end
  v.active=s.audio
end
local function skip(q,s,why)
  D.event("phone","mirror_skip",why,side[q.role],q.event,q.seq,s.play,q.play,flags(s))
end
P.__index=P
local PHONE="BP_Module_Boat_Phone_C"
local CLASS="/Game/Blueprints/Modules/Utility/BP_Module_Boat_Phone.BP_Module_Boat_Phone_C"
local DATA=Journal.data
local CALLBACK_WINDOW=.5
local function safe(f,...)
  local ok,a,b=pcall(f,...)
  if ok then return a,b end
end
local function id(x)
  if x and x:IsValid() then
    local n=x:GetAddress()
    if type(n)=="number" and n>0 then return n end
  end
end
local function name(x)return x:GetFName():ToString() end
local function age(now,t,limit)return t and now>=t and now-t<=limit end
local function session(k)
  if type(k)=="string" and #k<=52 then return k:match("^([1-9]%d*%-%d+%-[1-9]%d*)%.[1-9]%d*$") end
end
local function uint(k,max)
  if type(k)=="string" and #k<=10 and (k=="0" or k:match("^[1-9]%d*$")) then
    local n=tonumber(k)
    if n<=max then return n end
  end
end
-- Refuse a changed Blueprint signature. These are local variables, and
-- neither function has an input or output parameter on the tested build.
local function signatures(c)
  local fns={}
  c:ForEachFunction(function(f)
    local k=name(f)
    if k~="StartRinging" and k~="StopRinging" then return end
    local args={}
    f:ForEachProperty(function(p)args[#args+1]=name(p)end)
    fns[k]=table.concat(args,",")
  end)
  return fns.StartRinging=="CallFunc_K2_SetTimer_ReturnValue,CallFunc_SetTriggerParameter_self_CastInput"
    and fns.StopRinging=="CallFunc_SetTriggerParameter_self_CastInput"
end
local function live(r)
  local a,b,c,m=r.a,r.b,r.c,r.m
  return id(a)==r.aid and not a:IsActorBeingDestroyed() and id(a:GetClass())==r.class
    and name(a)==r.key and id(b)==r.bid and not b:IsActorBeingDestroyed()
    and id(b:GetWorld())==r.wid and id(a:GetOwner())==r.bid and id(a:GetAttachParentActor())==r.bid
    and id(c)==r.cid and name(c)=="RingAudio" and name(c.Sound)=="MTS_Boat_Phone"
    and id(c:GetWorld())==r.wid and id(c:GetOwner())==r.aid and id(a.RingAudio)==r.cid
    and id(m)==r.mid and id(m:GetOwner())==r.aid
end
local function locate(c,wid,class,module)
  if not id(c) or name(c)~="RingAudio" or id(c:GetWorld())~=wid or name(c.Sound)~="MTS_Boat_Phone" then return end
  local a=c:GetOwner()
  if not id(a) or id(a:GetClass())~=class then return end
  local b,key=a:GetOwner(),name(a)
  if not id(b) or name(b:GetClass())~="BP_Boat_Barge_C" or not name(b):match("^BP_Boat_Barge_C%d+$")
    or #key>90 or not key:match("^"..name(b).."LevelInstance"..PHONE.."_%d+$") then return end
  local m=a:GetComponentByClass(module)
  if not id(m) then return end
  local r={a=a,b=b,c=c,m=m,aid=id(a),bid=id(b),cid=id(c),mid=id(m),class=class,wid=wid,key=key}
  if live(r) then return r end
end
local function find(wid)
  local cls=StaticFindObject(CLASS)
  local mod=StaticFindObject("/Script/Voyage.VoyageModuleComponent")
  if not id(cls) or not id(mod) or not signatures(cls) then return nil,"API unavailable" end
  local class,result=id(cls),nil
  for _,c in pairs(FindAllOf("AudioComponent") or {}) do
    local r=safe(locate,c,wid,class,mod)
    if r then
      if result then return nil,"ambiguous phone" end
      result=r
    end
  end
  if result then return result end
  return nil,"no live barge phone"
end
local function read(r)
  if not live(r) then return end
  local a,m=r.a,r.m
  local playing=r.c:IsPlaying()
  local ring,day,play=a.IsRinging,a.LastRinged,a.PlayCounter
  if type(ring)~="boolean" or type(playing)~="boolean" or type(day)~="number" or day%1~=0
      or type(play)~="number" or play%1~=0 or play<0 or play>1000000 then return end
  -- Preserve the native short circuit. Count only the first failed condition.
  local active=m:GetModuleState()==2
  local powered=active and m:HasPower()==true
  local intact=powered and m:IsBroken()==false
  local on=intact and m:IsDisabled()==false
  if not active then D.add("phone","module_state")
  elseif not powered then D.add("phone","power_missing")
  elseif not intact then D.add("phone","module_broken")
  elseif not on then D.add("phone","module_disabled") end
  return {ring=ring,play=play,day=day,on=on,wave=id(a.UnlockedSoundWave),audio=playing}
end
local function fragment(e,bits)
  if not e.bits or not bits or (bits & e.bits)~=e.bits then return end
  local delta=bits ~ e.bits
  for i=0,19 do if delta==(1<<i) then return i end end
end
-- These post-hooks only record an interaction and a possible journal event.
-- No hook argument survives the callback. The later readback is authoritative.
local function capture(self,answer,ctx,controller,source,data,index)
  local now,r=os.clock(),self.actor
  if not r or not age(now,self.sampleAt,.8) or id(ctx:get())~=r.aid or not live(r) then return end
  local daily=self.daily
  local observed=self.call or self.ended or self.ready
  D.event("phone","callback",answer and 1 or 2,observed and side[observed.origin] or 0,
    observed and observed.event or 0,daily.e and daily.e.report.event or 0)
  if daily.e and not pcall(daily.event,daily,r,answer,now,controller,source,data,index) then daily:cancel("callback") end
  local e=self.call or self.ended or self.ready
  if not e or e.finish and not age(now,e.finish,CALLBACK_WINDOW) then return end
  if self.ready==e then
    self.ready,self.tx=nil,0
    D.event("phone","entry_drop",1,side[e.origin],e.event)
    self.log("phone7 skipped entry after concurrent local action")
    return
  end
  if answer then
    if e.input then e.j=nil end
    if not e.input then self.log("phone7 local answer action event="..e.event) end
    e.input=true
    if e.j and not e.remote and age(now,e.linked,2.1) and id(r.a["My Character"])==self.pid then
      e.witness=now
    end
    return
  end
  local pc,src,d,i=controller:get(),source:get(),data:get(),index:get()
  if not id(pc) or id(pc.Pawn)~=self.pid or not id(src) or id(src)~=id(r.a.LogFragmentUnlockSource)
    or not id(d) or id(d)~=id(StaticFindObject(DATA)) or type(i)~="number" or i%1~=0 or i<0 or i>=20 then return end
  if e.slot and e.slot~=i then e.conflict=true end
  if not e.slot then self.log("phone7 local fragment callback index="..i.." event="..e.event) end
  D.event("phone","fragment",side[e.origin],e.event,i,e.conflict and 1 or 0)
  e.slot=i
end
local function diagnostics(self)
  if self.hooked or type(RegisterHook)~="function" then return end
  self.hooked=true
  local function bind(k,answer)
    local ok,pre,post=pcall(RegisterHook,CLASS..":"..k,function(...)pcall(capture,self,answer,...)end)
    return ok and (type(pre)=="number" and pre>0 or type(post)=="number" and post>0)
  end
  local a=bind("OnAnswerPhone",true)
  local b=bind("OnCharacterLogFragmentUnlocked_Event",false)
  self.inputBound=a
  D.event("phone","observers",a and 1 or 0,b and 1 or 0)
  self.log("phone7 observers input="..tostring(a).." fragment="..tostring(b))
end
local function stop(self,why)
  local e=self.call
  if not e or not e.remote then return end
  self.call=nil
  local r=self.actor
  local s=safe(read,r)
  -- Never silence a natural call, the next caller or the local answer.
  if not s or not s.ring or s.day~=e.day or s.play~=e.play or s.wave~=e.wave
    or e.unbound and r.a.IsBound~=false or e.source and safe(Early.owned,r,e)~=true then
    D.event("phone","mirror_stop",stopCode[why] or 0,side[e.origin],e.event,-1,flags(s))
    return
  end
  self.block=true
  local ok=pcall(function()r.a:StopRinging()end)
  local after=safe(read,r)
  local confirmed=ok and after~=nil and not after.ring
  D.event("phone","mirror_stop",stopCode[why] or 0,side[e.origin],e.event,confirmed and 1 or 0,flags(after))
  self.log("phone7 mirror stop "..why.." confirmed="..tostring(confirmed))
  return confirmed and after
end
function P:reset()
  closeWindow(self,2)
  if self.me then D.event("phone","reset",side[self.role] or 0,flags(self.last),self.call and self.call.event or 0) end
  self.daily:reset()
  stop(self,"link")
  self.actor,self.wid,self.pid,self.me,self.role,self.sampleAt=nil,nil,nil,nil,nil,nil
  self.transfer=nil
  self.checked,self.preflight,self.early=nil,nil,nil
  self.sent,self.peer,self.pending,self.armed,self.ready,self.audit={},nil,nil,nil,nil,nil
  self.call,self.ended,self.seen,self.block,self.last,self.mirrored=nil,nil,0,nil,nil,nil
  self.due,self.scan,self.tx,self.hold,self.mismatch=0,0,0,nil,nil
end
function P.new(log,send)
  local self=setmetatable({log=log,send=send,seq=0,serial=0,spent=0},P)
  self.daily=Daily.new(log)
  self:reset()
  return self
end
local function publish(self,s,now)
  local peer=self.peer
  if not peer or not age(now,peer.at,3) then peer=nil end
  local e=peer and (self.call or self.ended or self.ready)
  local op=e and e.op or (s.on and not s.ring and "I" or "X")
  if op=="J" and not e.j then op="P" end
  self.seq=self.seq+1
  local detail=e and e.index or "-"
  if e and e.early and op=="R" then detail=e.early
  elseif e and e.j then
    if op=="R" or op=="K" then detail=e.j.base
    elseif op=="J" then detail=e.j.proof end
  end
  local previous=self.sent[(self.seq-1)%12]
  D.add("phone","tx")
  if e and (not previous or previous.op~=op or previous.origin~=e.origin or previous.event~=e.event) then
    D.event("phone","tx_step",opCode[op],side[e.origin],e.event,self.seq,peer.seq,e.play,e.index or -1)
  end
  self.sent[self.seq%12]={at=now,seq=self.seq,op=op,to=peer and peer.from,
    event=e and e.event,origin=e and e.origin,base=e and e.j and e.j.base}
  self.tx=now+(e and ((op=="K" or op=="J") and .3 or .45) or 1)
  self.send(table.concat({"t7",self.role,self.me,self.seq,peer and peer.from or "-",peer and peer.seq or 0,
    self.actor.key,op,e and e.origin or "-",e and e.event or 0,e and e.play or s.play,detail},"\t"))
end
function P:receive(line,now)
  if type(line)=="string" and line:sub(1,4)=="t7\tN" then return self.daily:receive(line,now) end
  if not self.actor or type(line)~="string" or #line>280 then return false end
  local f={}
  for v in (line.."\t"):gmatch("([^\t]*)\t") do
    if #f>=12 then return false end
    f[#f+1]=v
  end
  local role,from,to,op,origin=f[2],f[3],f[5],f[8],f[9]
  if #f~=12 or f[1]~="t7" or (role~="H" and role~="C") or role==self.role
    or not session(from) or session(from)==session(self.me) or f[7]~=self.actor.key then return false end
  local seq,ack=uint(f[4],2147483647),uint(f[6],2147483647)
  local event,play,index=uint(f[10],2147483647),uint(f[11],1000000),uint(f[12],19)
  if not seq or seq==0 or not ack or not event or not play then return false end
  local base,proof,day
  if op=="I" or op=="X" then
    if origin~="-" or event~=0 then return false end
  elseif op=="R" or op=="S" or op=="P" or op=="A" or op=="J" or op=="K" then
    if (origin~="H" and origin~="C") or event==0 or (origin==role and event>seq) then return false end
  else return false end
  if op=="R" and origin==role and f[12]:sub(1,1)=="D" then
    day=Early.decode(f[12]);if not day then return false end
  elseif op=="K" or op=="J" or op=="R" and f[12]~="-" then
    base,index=Journal.parse(f[12],op=="J")
    if not base or op=="K" and origin~=self.role or op=="J" and origin~=role then return false end
  elseif (op=="A" and not index) or (op~="A" and f[12]~="-") then return false end
  local last=self.peer
  if last and (from==last.from and seq<=last.seq or from~=last.from and age(now,last.at,3)) then
    if from~=last.from then D.add("phone","rx_overlap")
    elseif seq==last.seq then D.add("phone","rx_duplicate")
    else D.add("phone","rx_old") end
    return false
  end
  local hello=to=="-" and ack==0
  if hello then
    if event~=0 then return false end
  else
    if last and from==last.from and ack<last.ack then return false end
    proof=self.sent[ack%12]
    if to~=self.me or not proof or proof.seq~=ack or not age(now,proof.at,2.8) then D.add("phone","rx_echo_drop");return false end
    if op=="K" or op=="J" then
      if proof.to~=from or proof.event~=event or proof.origin~=origin or proof.base~=base then return false end
      if op=="K" and proof.op~="P" and proof.op~="J" or op=="J" and proof.op~="K" then return false end
    end
  end
  D.add("phone","rx")
  if proof then D.sample("phone","echo_ms",math.floor((now-proof.at)*1000+.5)) end
  if event>0 and (not last or from~=last.from or op~=last.op or origin~=last.origin or event~=last.event) then
    D.event("phone","rx_step",opCode[op],side[origin],event,seq,ack,play,index or -1)
  end
  if self.daily.e and (hello or not last or from~=last.from) then self.daily:cancel("peer") end
  if not last or from~=last.from then self.seen,self.armed,self.pending,self.mirrored,self.ready=0,nil,nil,nil,nil end
  local q={from=from,seq=seq,ack=ack,role=role,op=op,origin=origin,event=event,play=play,
    index=(op=="J" or op=="A") and index or nil,base=base,echo=proof,at=now,day=day}
  -- A contradictory message in the same receive batch must not be hidden
  -- by a later, valid-looking report before the game-thread tick.
  local r=self.ready
  if r and (r.partner~=from or r.event~=event or r.origin~=origin or r.play~=play
    or op~="J" and (op~="P" or r.first)) then self.ready,self.tx=nil,0 end
  local b=self.early
  if b and (b.peer and (b.peer~=from or hello) or b.probe and
    (not day or b.probe.day~=day or b.probe.event~=event or b.play~=play)) then self.early=nil end
  self.peer=q
  if hello then
    self.tx,self.armed,self.pending,self.ready=0,nil,nil,nil
    if self.call then self.call.j=nil end
    if self.ended then self.ended.j=nil end
    return true
  end
  if self.pending then D.add("phone","rx_replaced") end
  self.pending=q
  return true
end

-- Two fresh readbacks must agree on every local identity as well as the
-- ordered mask. The connection check is independent of native metadata.
local function identical(a,b)
  return a and b and a.declaration and a.declaration==b.declaration and a.before==b.before and a.after==b.after and a.index==b.index
    and a.prior==b.prior and a.base==b.base and a.proof==b.proof and a.pawn==b.pawn
    and a.data==b.data and a.selector==b.selector and a.source==b.source and a.fragment==b.fragment
end
local function baseline(self,s,pawn,q)
  local bits,d=safe(Journal.mask,pawn)
  if not bits then return nil,d or "mask" end
  if not self.inputBound then return nil,"observer",bits end
  if not self.peer or not self.peer.from then return nil,"peer",bits end
  if s.wave then return nil,"wave",bits end
  local first,why=safe(Journal.open,self.actor,pawn,bits,d)
  if not first then return nil,why or "read",bits end
  if q and q.base~=first.base then return nil,"peer-baseline",bits end
  local ok,nextRead,reason,again=pcall(Journal.baseline,self.actor,pawn)
  if not ok or not nextRead then return nil,reason or "read",bits end
  if again~=bits or not identical(first,nextRead) or not safe(Journal.matches,self.actor,pawn,nextRead,false) then
    return nil,"changed",bits
  end
  return nextRead,"ok",bits
end
local function start(self,s,pawn,now,q,early)
  self.ready,self.early=nil,nil
  if q and (s.wave or self.daily:closedHere(self.actor,s)) then
    skip(q,s,1)
    self.log("phone7 skipped repeat sound after local entry")
    return
  end
  local j,why,bits
  if not early then j,why,bits=baseline(self,s,pawn,q) end
  local e={op="R",early=early and not q and early.word,active=early and not q and early,day=s.day,play=s.play,wave=s.wave,bits=bits,partner=self.peer and self.peer.from,j=j}
  if q then
    -- Consume the edge before the call. Neither an exception nor a delayed
    -- readback is permission to retry a native timer or classify it as our own.
    local r=self.actor
    local check=safe(find,r.wid)
    if not check or check.aid~=r.aid or check.cid~=r.cid or check.bid~=r.bid or check.mid~=r.mid then skip(q,s,2);return end
    local current=safe(read,r)
    if not current or not current.on or current.ring or current.play~=s.play
      or current.day~=s.day or current.wave~=s.wave then skip(q,s,3);return end
    e.unbound=r.a.IsBound==false
    if early then
      e.source=early.src
      if not e.unbound or current.audio or current.wave or safe(Early.owned,r,e)~=true then skip(q,s,4);return end
    end
    self.block=true
    D.event("phone","mirror_try",side[q.role],q.event,q.seq,early and 1 or 0)
    local ok=pcall(function()r.a:StartRinging()end)
    local after=safe(read,r)
    if not ok or not after or not after.ring or after.play~=s.play or after.day~=s.day or after.wave~=s.wave then
      -- A late engine change must not appear as a new local call.
      self.hold=now+3
      skip(q,s,ok and 5 or 6)
      self.log("phone7 mirror start unconfirmed")
      return
    end
    e.origin,e.event,e.remote,e.at=q.role,q.event,q.from,now
    self.mirrored=e
    D.event("phone","ring",side[e.origin],e.event,early and 4 or 2,flags(after),day(s),e.play,Journal.diagReason(why),j and j.index or -1)
    self.log("phone7 mirror ring from="..q.role.." event="..q.event.." audio="..tostring(after.audio))
  else
    self.serial=self.serial+1
    e.origin,e.event=self.role,self.serial
    D.event("phone","ring",side[e.origin],e.event,early and 3 or 1,flags(s),day(s),e.play,Journal.diagReason(why),j and j.index or -1)
    self.log("phone7 native ring event="..e.event.." counter="..e.play.." audio="..tostring(s.audio))
  end
  self.call,self.ended,self.tx=e,nil,0
  if early then self.log("phone7 early sound "..(q and "relayed" or "offered"))
  elseif not e.j then self.log("phone7 journal unavailable event="..e.event.." reason="..why) end
end
-- The active R echo must identify this peer, the same call and the same
-- ordered journal on both sides before either participant can authorize J.
local function same(e,q)
  return e and q and e.partner==q.from and e.origin==q.origin and e.event==q.event and e.play==q.play
end
local function current(e,s)
  return s and s.on and s.play==e.play and s.day==e.day and s.wave==e.wave
end
local function echoed(e,q,op,now)
  local z=q and q.echo
  return e.j and same(e,q) and z and z.op==op and z.to==q.from and z.event==e.event
    and z.origin==e.origin and z.base==e.j.base and age(now,z.at,1.9)
end
local function link(self,s,pawn,e,q,now)
  if not e.j then return end
  if not current(e,s) or not s.ring or q.base~=e.j.base then e.j=nil;return end
  if not echoed(e,q,"R",now) then return end
  if not e.input and not safe(Journal.matches,self.actor,pawn,e.j,false) then e.j=nil;return end
  if not e.linked then D.event("phone","entry",1,side[e.origin],e.event,e.j.index) end
  if not e.linked then self.log("phone7 paired baseline event="..e.event.." index="..e.j.index) end
  e.linked=now
end
local function report(self,s,pawn,e,now)
  if not e.j or not e.witness then return end
  local q=self.peer
  if not current(e,s) or s.ring or e.conflict or e.slot and e.slot~=e.j.index
    or math.abs(e.finish-e.witness)>.8 or not same(e,q) or not age(now,q.at,1.9)
    or q.op~="K" and q.op~="R" then
    e.j=nil
  elseif not e.inspect or now>=e.inspect or e.op=="J" and now>=self.tx then
    e.inspect=now+.24
    if not safe(Journal.matches,self.actor,pawn,e.j,true) then e.j=nil
    else e.verified=e.verified or now end
  end
  if not e.j then
    if e.op=="J" then e.op,self.tx="P",0 end
    return
  end
  if e.op=="P" and e.verified and now-e.verified>=.5 and now-e.finish>=.65
    and q.op=="K" and q.base==e.j.base and age(now,e.challenge,1.4) then
    if not safe(Journal.matches,self.actor,pawn,e.j,true) then e.j=nil;return end
    e.op,self.tx="J",0
    D.event("phone","entry",2,side[e.origin],e.event,e.j.index)
    self.log("phone7 confirmed native entry event="..e.event.." index="..e.j.index)
  end
end
-- Only our own still-ringing mirror may enter K, and only as a direct
-- consequence of a paired P. No late P, diagnostic A or standalone J.
local function prepare(self,s,pawn,e,q,now)
  if q.op~="P" or not echoed(e,q,"R",now) or not age(now,e.linked,1.9)
    or e.input or e.slot or e.conflict or not current(e,s) or s.ring or s.audio
    or self.spent & (1<<e.j.index)~=0 or not safe(Journal.matches,self.actor,pawn,e.j,false) then return end
  self.ready,e.op,e.prepared,self.tx=e,"K",now,0
  D.event("phone","entry",3,side[e.origin],e.event,e.j.index)
  self.log("phone7 stopped mirror awaiting journal event="..e.event.." index="..e.j.index)
end
local function eligible(self,s,e,now)
  local q=self.peer
  return not self.call and not self.ended and same(e,q) and current(e,s) and not s.ring and not s.audio
    and age(now,e.prepared,3.6) and age(now,q.at,1.5) and (q.op=="J" or q.op=="P" and not e.first)
end
local function commit(self,s,pawn,q,now)
  local e=self.ready
  if not e then return end
  if not eligible(self,s,e,now) or not echoed(e,q,"K",now) or q.index~=e.j.index
    or q.base~=e.j.base or not safe(Journal.matches,self.actor,pawn,e.j,false) then
    self.ready,self.tx=nil,0
    return
  end
  if not e.first then
    -- Emit a fresh K. A repeated or buffered J cannot answer this challenge.
    D.event("phone","entry",4,side[e.origin],e.event,e.j.index,q.seq,q.ack)
    e.first,e.ack,e.seq,self.tx=now,q.ack,q.seq,0
    return
  end
  if not age(now,e.first,1.6) then self.ready,self.tx=nil,0;return end
  if q.seq<=e.seq or q.ack<=e.ack or q.echo.at<e.first or now-e.first<.15 then return end
  self.ready,self.tx=nil,0
  local seen=1<<e.j.index
  local r=self.actor
  local check=safe(find,r.wid)
  if not check or check.aid~=r.aid or check.cid~=r.cid or check.bid~=r.bid or check.mid~=r.mid
    or self.spent & seen~=0 or not eligible(self,safe(read,r),e,now) then return end
  -- Consume before entering the game, including throws and ambiguous returns.
  -- This bitmap survives disconnects and world changes within the instance.
  self.spent=self.spent | seen
  D.event("phone","entry",5,side[e.origin],e.event,e.j.index,q.seq,q.ack)
  local ok,result,blocked=pcall(Journal.apply,r,pawn,e.j)
  if ok and result==nil and blocked then
    D.event("phone","entry_drop",2,side[e.origin],e.event,Journal.diagReason(blocked))
    self.log("phone7 skipped journal event="..e.event.." reason="..blocked)
    return
  end
  local changed=safe(Journal.matches,r,pawn,e.j,true)==true
  D.event("phone","entry",6,side[e.origin],e.event,e.j.index,ok and 1 or 0,ok and result==true and 1 or 0,changed and 1 or 0)
  self.log("phone7 single journal attempt event="..e.event.." index="..e.j.index
    .." returned="..tostring(ok).." accepted="..tostring(ok and result==true).." matched="..tostring(changed))
  self.audit={e=e,due=now+.6,at=now}
end
local function follow(self,s,pawn,now)
  if self.ready and (not eligible(self,s,self.ready,now)
    or not safe(Journal.matches,self.actor,pawn,self.ready.j,false)) then self.ready,self.tx=nil,0 end
  local a=self.audit
  if not a or now<a.due then return end
  local e=a.e
  local changed=current(e,s) and not s.ring and safe(Journal.matches,self.actor,pawn,e.j,true)==true
  D.event("phone","entry",7,side[e.origin],e.event,e.j.index,changed==true and 1 or 0,now-a.at>=2 and 2 or 1)
  self.log("phone7 journal readback event="..e.event.." index="..e.j.index.." matched="..tostring(changed==true))
  if now-a.at>=2 then self.audit=nil else a.due=a.at+2 end
end
local function observe(self,s,pawn,now)
  local prev,e=self.last,self.call
  D.add("phone","samples")
  if s.ring then
    listen(self,e,s,now)
    if s.audio then D.add("phone","ring_playing") else D.add("phone","ring_no_audio") end
  else
    if prev and prev.ring then closeWindow(self,1,now) end
    if s.audio then D.add("phone","audio_idle") end
  end
  if prev and (prev.ring~=s.ring or prev.on~=s.on or prev.play~=s.play or prev.day~=s.day or prev.wave~=s.wave) then
    D.event("phone","state",e and side[e.origin] or 0,e and e.event or 0,flags(prev),flags(s),s.play,day(s),prev.wave~=s.wave and 1 or 0)
  end
  self.last=s
  if not s.ring and (not self.hold or now>=self.hold) then self.block,self.hold=nil,nil end
  if e then
    if e.j and not current(e,s) then e.j=nil end
    if not s.ring then
      self.call,self.ended,self.tx=nil,e,0
      -- Stop the peer immediately, but let callbacks and journal changes
      -- settle before reporting any inferred fragment index.
      e.op,e.finish,e.check="S",now,now+CALLBACK_WINDOW
      D.event("phone","end_call",1,side[e.origin],e.event,s.play,day(s),flags(s))
      self.log("phone7 local end origin="..e.origin.." event="..e.event.." counter="..s.play)
    elseif e.source and (s.day~=e.day or s.play~=e.play or s.wave~=e.wave or safe(Early.owned,self.actor,e)~=true) then
      self.call,self.mirrored,self.block,self.tx=nil,nil,true,0
      D.event("phone","end_call",2,side[e.origin],e.event,s.play,day(s),flags(s))
      self.log("phone7 released early sound on local change")
    elseif e.remote and e.unbound and self.actor.a.IsBound~=false then
      -- A later natural call may take ownership without a falling edge.
      -- Never retain a remote stop right over the newly bound handset.
      self.call,self.mirrored,self.block,self.tx=nil,nil,true,0
      D.event("phone","end_call",3,side[e.origin],e.event,s.play,day(s),flags(s))
      self.log("phone7 released mirror on local registration")
    elseif e.remote and (not s.on or not age(now,e.at,2.8)) then
      stop(self,s.on and "stale" or "power")
    elseif not s.on then
      D.event("phone","end_call",4,side[e.origin],e.event,s.play,day(s),flags(s))
      self.call,self.tx,self.block=nil,0,true
    elseif s.audio and not e.audio then
      e.audio=true
      D.event("phone","audio_seen",side[e.origin],e.event)
      self.log("phone7 audio playing origin="..e.origin.." event="..e.event)
    end
  elseif s.ring and s.on and prev and not prev.ring and not self.block then
    start(self,s,pawn,now)
  end
  local endCall=self.ended
  if not endCall then return end
  if not age(now,endCall.finish,endCall.witness and 3.6 or 2.4) then self.ended=nil;self.tx=0;return end
  if endCall.op=="S" and endCall.input then endCall.op,self.tx="P",0 end
  report(self,s,pawn,endCall,now)
  if endCall.op~="A" and not endCall.conflict and endCall.bits and s.play==endCall.play+1 and now>endCall.check then
    endCall.check=now+.25
    local i=fragment(endCall,safe(Journal.mask,pawn))
    if i and (not endCall.slot or endCall.slot==i) then
      endCall.op,endCall.index,self.tx="A",i,0
      D.event("phone","entry",8,side[endCall.origin],endCall.event,i,endCall.input and 1 or 0,endCall.slot==i and 1 or 0)
      self.log("phone7 local counter advanced with new fragment="..i.." event="..endCall.event
        .." input="..tostring(endCall.input==true).." callback="..tostring(endCall.slot==i))
    end
  end
end
local function process(self,s,pawn,q,now)
  if not q or not age(now,q.at,.55) then
    if q then D.add("phone","rx_late") end
    return
  end
  local e=self.call
  if q.op=="I" or q.op=="X" then
    if e and e.remote==q.from then stop(self,"idle") end
    if Early.offer(self,q,now) then
      start(self,s,pawn,now,nil,self.early)
      return
    end
    local idle=q.op=="I" and s.on and not s.ring and not (s.wave and s.audio)
    if idle and q.play~=s.play then
      if not self.mismatch then
        D.event("phone","counter_mismatch",s.play,q.play,day(s))
        self.log("phone7 counters differ, mirror skipped")
      end
      self.mismatch=true
    elseif idle then self.mismatch=nil end
    self.armed=idle and q.play==s.play and q or nil
    if self.armed then q.day,q.wave=s.day,s.wave end
    return
  end
  if q.op=="J" then commit(self,s,pawn,q,now);return end
  if q.origin==self.role then
    if q.op=="R" and same(e,q) then link(self,s,pawn,e,q,now) end
    if q.op=="K" then
      local ended=self.ended
      if same(ended,q) and ended.j and ended.witness and ended.j.base==q.base
        and (ended.op=="P" or ended.op=="J") then
        ended.challenge=now
      end
      return
    end
    -- A peer can acknowledge or answer the sound we shared. Its message
    -- never ends our native call or grants its chosen random fragment.
    e=e or self.ended
    if e and not e.remote and e.event==q.event and e.play==q.play and e.report~=q.op then
      e.report=q.op
      self.log("phone7 peer observed event="..q.event.." state="..q.op.." fragment="..tostring(q.index or "-"))
    end
    return
  end
  if q.op~="R" then
    if e and e.remote==q.from and q.event==e.event and q.play==e.play then
      local after=stop(self,"peer")
      if after then prepare(self,after,pawn,e,q,now) end
    end
    local m=self.mirrored
    if m and m.remote==q.from and m.event==q.event and m.play==q.play and age(now,m.at,4) then
      if q.op=="A" and not m.reported then
        self.log("phone7 peer fragment="..q.index.." event="..q.event)
        m.reported=true
      elseif q.op=="P" and not m.interaction then
        self.log("phone7 peer answer action event="..q.event)
        m.interaction=true
      end
    end
    if q.event>self.seen then self.seen,self.armed=q.event,nil end
    return
  end
  if e and e.remote==q.from and q.event==e.event and q.play==e.play then
    e.at=now
    link(self,s,pawn,e,q,now)
    return
  end
  if q.event<=self.seen then D.add("phone","ring_repeated");return end
  if q.day then
    local early=self.early
    if Early.accept(self,q,now) then
      self.armed,self.seen=nil,q.event
      start(self,s,pawn,now,q,early)
    elseif not self.early then self.seen=q.event end
    return
  end
  local baseline=self.armed
  self.armed,self.seen=nil,q.event
  -- Host-native ringing has precedence over a guest offer. The guest
  -- reports a genuine local call too, but never reflects a mirror as new.
  if not baseline or baseline.from~=q.from or baseline.play~=q.play or not age(now,baseline.at,2.8)
    or e or s.ring or not s.on or s.play~=q.play or self.block or s.day~=baseline.day or s.wave~=baseline.wave
    or s.wave and s.audio then
    local reason=not baseline and 7 or baseline.from~=q.from and 8 or baseline.play~=q.play and 9
      or not age(now,baseline.at,2.8) and 10 or e and 11 or s.ring and 12 or not s.on and 13
      or s.play~=q.play and 14 or self.block and 15 or s.day~=baseline.day and 16
      or s.wave~=baseline.wave and 17 or 18
    skip(q,s,reason)
    self.log("phone7 skipped unpaired or busy call")
    return
  end
  start(self,s,pawn,now,q)
end
function P:tick(now,w,pawn,role,me,worldId,pc)
  local wid,pid=id(w),id(pawn)
  if not wid or not pid or id(pawn:GetWorld())~=wid or not session(me) or (role~="H" and role~="C") then
    if self.me then self:reset() end
    return
  end
  if self.me and self.transfer~=worldId then self:reset() end
  if self.me and (self.me~=me or self.role~=role or self.pid~=pid or self.wid~=wid) then self:reset() end
  self.me,self.role,self.pid,self.wid=me,role,pid,wid
  self.transfer=worldId
  if now<self.due then return end
  self.due=now+.10
  if not self.actor then
    if now<self.scan then return end
    self.scan=now+5
    if not self.preflight then
      self.preflight=true
      Journal.prime()
    end
    local actor,reason=safe(find,wid)
    if not actor then
      reason=reason or "phone lookup failed"
      if self.waiting~=reason then
        D.event("phone","lookup",findCode[reason] or 0)
        self.log("phone7 "..reason);self.waiting=reason
      end
      return
    end
    self.actor,self.waiting=actor,nil
    diagnostics(self)
  end
  local s=safe(read,self.actor)
  if not s then D.add("phone","read_lost");self:reset();self.scan=now+2;return end
  if not self.last then
    self.early=safe(Early.first,self,s,now,worldId,pawn)
    D.event("phone","linked",side[role],D.ref(self.actor.key),flags(s),day(s),s.play,self.early and (self.early.ring and 1 or 2) or 0)
    self.log("phone7 linked barge power="..tostring(s.on).." ring="..tostring(s.ring).." counter="..s.play.." day="..s.day)
  end
  -- The game always supplies the verified transfer and possessed
  -- controller. Cancel prepared entries when that local context changes.
  if worldId and (self.ready or self.call and self.call.j or self.ended and self.ended.j or self.pending)
    and not safe(Early.clean,self.actor,pawn,pc) then
    D.add("phone","controller_wait")
    if self.daily.e then self.daily:cancel("controller") end
    self.ready,self.early,self.armed,self.pending=nil,nil,nil,nil
    if self.call then self.call.j=nil end
    if self.ended then self.ended.j=nil end
    return
  end
  self.sampleAt=now
  observe(self,s,pawn,now)
  follow(self,s,pawn,now)
  if self.early then self.early=safe(Early.check,self,s,now,pc,pawn,worldId) end
  local q=self.pending
  self.pending=nil
  process(self,s,pawn,q,now)
  if not self.checked and self.armed and s.on and not s.ring and not self.call and not self.ready and not self.ended then
    self.checked=true
    -- A one-off read-only diagnostic. Never cache or use this result to
    -- approve a call. The actual rising edge always obtains a fresh baseline.
    local b,why=baseline(self,s,pawn)
    D.event("phone","baseline",Journal.diagReason(why),b and b.index or -1)
    self.log("phone7 idle journal reason="..why.." index="..tostring(b and b.index or "-"))
  end
  if now>=self.tx then
    local e=self.call
    if e and e.early and safe(Early.sender,self.actor,e,s,pawn,pc,worldId)~=true then
      self.call,self.block=nil,true
      D.event("phone","end_call",5,side[e.origin],e.event,s.play,day(s),flags(s))
      self.log("phone7 ended early offer on local change")
    end
    publish(self,s,now)
  end
  if not pcall(self.daily.tick,self.daily,self,now,s,w,pawn,pc,worldId,read) then
    D.add("phone","day_exception")
    if not self.daily.block then self.log("phone7 daily unsupported local state") end
    self.daily:cancel("check")
  end
end
return P

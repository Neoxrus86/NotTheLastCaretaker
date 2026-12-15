-- Two simulated worlds. The phone actor lives in a streamed level,
-- but the barge owner and the audio component belong to the play world.
-- No actual UE calls, speakers, quest completions or player rewards here.
local Phone=require("phone_sync")
local CHECKS=0
local function check(v,label)
  CHECKS=CHECKS+1
  assert(v,label)
end
local CLASS="/Game/Blueprints/Modules/Utility/BP_Module_Boat_Phone.BP_Module_Boat_Phone_C"
local MODULE="/Script/Voyage.VoyageModuleComponent"
local LOG="/Game/Data/LogData/DA_Log_Phone_Test.DA_Log_Phone_Test"
local function obj(id,k)
  local o={id=id,k=k}
  function o:IsValid()return not self.gone end
  function o:GetAddress()return self.id end
  function o:GetFName()return {ToString=function()return self.k end} end
  function o:GetClass()return self.cls end
  function o:GetWorld()return self.world end
  function o:IsActorBeingDestroyed()return self.dying==true end
  function o:GetOwner()return self.owner end
  return o
end
local function signature(k,args)
  local f=obj(1,k)
  function f:ForEachProperty(fn) for _,v in ipairs(args)do fn(obj(1,v)) end end
  return f
end
local function player(role)
  local n=role=="H" and 100 or 500
  local t={role=role,token=n.."-2-3.1",output={},all={},notes={},starts=0,stops=0,forbidden=0,bits=7}
  local w,b,sub=obj(n,"play"),obj(n+1,"BP_Boat_Barge_C14"),obj(n+2,"boat-level")
  local p=obj(n+3,"LocalPawn")
  local c,m=obj(n+4,"RingAudio"),obj(n+5,"ModuleComponent")
  local o=obj(n+6,b.k.."LevelInstanceBP_Module_Boat_Phone_C_1")
  local cls=obj(n+7,"BP_Module_Boat_Phone_C")
  local module=obj(n+8,"VoyageModuleComponent")
  local data=obj(n+9,"DA_Log_Phone_Test")
  b.cls=obj(n+10,"BP_Boat_Barge_C")
  p.world,b.world,c.world,o.world=w,w,w,sub
  t.w,t.b,t.sub,t.p,t.c,t.m,t.o,t.cls,t.data=w,b,sub,p,c,m,o,cls,data
  t.list={obj(n+11,"OtherAudio"),c}
  c.Sound=obj(n+12,"MTS_Boat_Phone")
  c.owner,m.owner,o.owner,o.parent=o,o,b,b
  o.cls,o.RingAudio=cls,c
  o.IsRinging,o.PlayCounter,o.LastRinged=false,2,role=="H" and 15 or 14
  function o:GetAttachParentActor()return self.parent end
  function o:GetComponentByClass(x)if x==module then return m end end
  function cls:ForEachFunction(fn)
    local names={"CallFunc_K2_SetTimer_ReturnValue","CallFunc_SetTriggerParameter_self_CastInput"}
    if t.extraParam then names[3]="NewParameter" end
    fn(signature("StartRinging",names))
    fn(signature("StopRinging",{"CallFunc_SetTriggerParameter_self_CastInput"}))
  end
  function m:HasPower()return not t.off end
  function m:IsDisabled()return t.disabled==true end
  function m:IsBroken()return t.broken==true end
  function m:GetModuleState()return t.state or 2 end
  function c:IsPlaying()return t.audio==true end
  function o:StartRinging()
    t.starts=t.starts+1
    if t.reject then return end
    self.IsRinging=true
    if t.throws then error("native side effect before failure") end
  end
  function o:StopRinging()
    t.stops=t.stops+1
    self.IsRinging=false
    if t.stopThrows then error("stop result unknown") end
  end
  data.Fragments={}
  for i=1,20 do data.Fragments[i]=true end
  data.Selector=obj(n+13,"selector")
  data.Selector.cls=obj(n+14,"BP_Log_Selector_Answer_Phone_C")
  function p:IsLogFragmentUnlocked(asset,i)
    assert(asset==data and i>=0 and i<20)
    if t.unreadable then return end
    return t.bits & (1<<i)~=0
  end
  function p:GetNumUnlockedLogFragments(asset)
    assert(asset==data)
    local count=0
    for i=0,19 do if t.bits & (1<<i)~=0 then count=count+1 end end
    return count+(t.inconsistent and 1 or 0)
  end
  local function forbidden()
    t.forbidden=t.forbidden+1
    error("unrequested gameplay action")
  end
  p.UnlockRandomLogFragment,p.UnlockLogFragment,o.OnAnswerPhone=forbidden,forbidden,forbidden
  t.phone=Phone.new(function(s)t.notes[#t.notes+1]=s end,function(s)
    assert(#s<280 and s:match("^t7\t") and not s:find("/Game/",1,true))
    t.output[#t.output+1]=s
    t.all[#t.all+1]=s
  end)
  function t:select()
    RegisterHook=self.track and function(path,fn)
      local key=path:match(":([%w_]+)$")
      assert((key=="OnAnswerPhone" or key=="OnCharacterLogFragmentUnlocked_Event") and path==CLASS..":"..key)
      self.registrations=(self.registrations or 0)+1
      if self.track=="fail" then error("hook unavailable") end
      self.callbacks=self.callbacks or {}
      self.callbacks[key]=fn
      return -1,1
    end or nil
    FindAllOf=function(k)
      assert(k=="AudioComponent")
      return self.list
    end
    StaticFindObject=function(path)
      if path==CLASS then return self.cls end
      if path==MODULE then return module end
      if path==LOG and not self.noData then return self.data end
    end
  end
  function t:tick(now)
    self:select()
    self.phone:tick(now,self.w,self.p,self.role,self.token)
    assert(self.forbidden==0)
  end
  function t:message(op,who)
    for i=#self.all,1,-1 do
      local s=self.all[i]
      if s:find("\t"..op.."\t"..who.."\t",1,true) then return s end
    end
  end
  function t:deliver(other,now)
    for _,s in ipairs(self.output) do other.phone:receive(s,now) end
    self.output={}
  end
  return t
end
local function pair(change)
  local h,c=player("H"),player("C")
  if change then change(h,c) end
  local d={h=h,c=c,now=0}
  function d:run(n)
    for _=1,n or 1 do
      self.now=self.now+.13
      h:deliver(c,self.now)
      c:deliver(h,self.now)
      h:tick(self.now);c:tick(self.now)
    end
  end
  d:run(5)
  return d,h,c
end
local function active(reverse)
  local d,h,c=pair()
  if reverse then h,c=c,h end
  h.o.IsRinging=true
  d:run(5)
  check(h.starts==0 and c.starts==1 and c.o.IsRinging,"shared edge "..h.role)
  check(c:message("R",h.role) and not c:message("R",c.role),"no echo")
  return d,h,c
end
for _,reverse in ipairs({false,true})do
  local d,h,c=active(reverse)
  local day=c.o.LastRinged
  c.audio=true
  d:run(30)
  check(h.starts==0 and c.starts==1 and c.stops==0,"one start")
  check(table.concat(c.notes,"\n"):find("audio playing",1,true),"separate audio report")
  h.o.PlayCounter,h.bits,h.o.IsRinging=3,15,false
  d:run(7)
  check(h:message("A",h.role):match("\t2\t3$"),"one new fragment observed")
  check(c.bits==7 and c.o.LastRinged==day and c.o.PlayCounter==2 and c.stops==1 and not c.o.IsRinging,"peer stops only the mirror")
  d:run(30)
  check(c.stops==1 and c.starts==1 and h.stops==0,"duplicates")
end
do
  local d,h,c=active()
  h.o.IsRinging=false
  d:run(5)
  check(h:message("S","H") and not h:message("A","H") and c.stops==1,"no answer on timeout")
  d:run(25)
  c.o.IsRinging=true
  d:run(4)
  check(h.starts==1 and c.starts==1,"new real call after idle")
end
do
  local d,h,c=active()
  c.o.IsRinging,c.o.PlayCounter,c.bits=false,3,7 | (1<<19)
  d:run(30)
  check(c:message("A","H"):match("\t2\t19$"),"peer evidence on mirrored call")
  check(h.o.IsRinging and h.stops==0 and h.bits==7 and h.o.PlayCounter==2,"preserve native host")
  check(c.starts==1 and not c.o.IsRinging,"no re-ring after answer")
end
for _,mode in ipairs({"noData","unreadable","inconsistent","counter","jump","bits","loss","ambiguous","same","delayed","zero"})do
  local d,h,c=pair()
  if mode=="zero" then h.bits=6 end
  h[mode]=true
  h.o.IsRinging=true
  d:run(4)
  h.o.IsRinging=false
  h.o.PlayCounter=mode=="bits" and 2 or mode=="jump" and 4 or 3
  h.bits=({ambiguous=31,loss=14,counter=7,same=7,delayed=7,zero=7})[mode] or 15
  d:run(3)
  if mode=="delayed" then h.bits=15 end
  d:run(5)
  local a=h:message("A","H")
  check((a~=nil)==(mode=="delayed" or mode=="zero"),"strict evidence "..mode)
  if mode=="zero" then check(a:match("\t0$"),"index zero") end
  check(c.starts==1 and c.stops==1 and c.bits==7,"no peer mutation "..mode)
end
for _,mode in ipairs({"off","disabled","broken","wrongWorld","wrongAudio","wrongClass","wrongName","wrongOwner",
  "wrongBarge","extraParam","duplicate","destroyed","wrongMode","differentCounter","preexisting","wrongKey"}) do
  local d,h,c=pair(function(h,c)
    c[mode]=true
    if mode=="wrongWorld" then c.c.world=c.sub end
    if mode=="wrongAudio" then c.c.Sound.k="other" end
    if mode=="wrongClass" then c.o.cls=obj(87,"BP_Module_Boat_Phone_C") end
    if mode=="wrongName" then c.o.k="BP_Module_Boat_Phone_C_1" end
    if mode=="wrongOwner" then c.o.parent=c.sub end
    if mode=="wrongBarge" then c.b.world=c.sub end
    if mode=="duplicate" then c.list[3]=c.c end
    if mode=="destroyed" then c.o.dying=true end
    if mode=="wrongMode" then c.state=1 end
    if mode=="differentCounter" then c.o.PlayCounter=1 end
    if mode=="preexisting" then h.o.IsRinging=true end
    if mode=="wrongKey" then c.o.k=c.o.k:gsub("_1$","_2") end
  end)
  h.o.IsRinging=true
  d:run(20)
  check(c.starts==0 and c.stops==0,"guard "..mode)
end
do
  local d,h,c=pair()
  c.o.IsRinging,h.o.IsRinging=true,true
  d:run(20)
  check(h.starts+c.starts+h.stops+c.stops==0,"simultaneous native rings")
  c.o.IsRinging=false
  d:run(12)
  check(h.o.IsRinging and h.stops==0 and c.starts==0,"no takeover of natural host call")
end
for _,failure in ipairs({"reject","throws"}) do
  local d,h,c=pair()
  c[failure]=true
  h.o.IsRinging=true
  d:run(25)
  check(c.starts==1 and not c:message("R","C"),"no blind retry or echo "..failure)
end
for _,mode in ipairs({"disconnect","power","stale","newOwner","newWorld","role","newDay","localAnswer","newSlot","stopThrows"})do
  local d,h,c=active()
  if mode=="newOwner" then c.c.owner=c.b end
  if mode=="newWorld" then c.w=c.sub end
  if mode=="newDay" then c.o.LastRinged=16 end
  if mode=="newSlot" then c.o.id=1234 end
  if mode=="localAnswer" then c.o.PlayCounter=3 end
  if mode=="stopThrows" then c.stopThrows=true end
  if mode=="power" then c.off=true end
  if mode=="role" then c.role="H" end
  if mode=="stale" then c:tick(d.now+3.1)
  elseif mode=="role" or mode=="power" or mode=="newWorld" then c:tick(d.now+.14)
  else c.phone:reset() end
  local leave=mode=="newOwner" or mode=="newDay" or mode=="localAnswer" or mode=="newSlot"
  check(c.stops==(leave and 0 or 1),"scoped release "..mode)
  c.phone:reset()
  check(c.stops<=1,"release once "..mode)
end

local function field(s,k,replacement)
  local a={}
  for x in (s.."\t"):gmatch("([^\t]*)\t") do a[#a+1]=x end
  a[k]=replacement
  return table.concat(a,"\t")
end
do
  local d,h,c=pair()
  h.o.IsRinging=true
  d:run(1)
  local msg=assert(h:message("R","H"))
  local t=d.now
  for _,bad in ipairs({
    {"t6",1},{"C",2},{"?",2},{c.token,3},{"",3},{string.rep("1",55).."-1-1.1",3},{"1",4},{"003",4},{"2147483648",4},
    {"1-2-3.999",5},{"-",5},{"0",6},{"30000",6},{h.o.k.."_1",7},{"Z",8},{"A",8},{"x",9},{"-",9},
    {"0",10},{"-1",10},{"2147483648",10},{"-1",11},{"1000001",11},{"1.2",11},{"0",12}}) do
    check(not c.phone:receive(field(msg,bad[2],bad[1]),t),"reject "..bad[2].." "..bad[1])
  end
  check(not c.phone:receive(msg.."\t",t),"trailing field")
  check(not c.phone:receive(string.rep("0",400),t),"oversize")
  check(not c.phone:receive(field(field(msg,8,"A"),12,"20"),t),"bad index")
  check(c.phone:receive(msg,t) and not c.phone:receive(msg,t),"accepted exactly once")
  check(c.starts==0,"network handler cannot touch engine")
  c:tick(t+.14)
  check(c.starts==1,"game-thread action")
  c.phone:reset()
  c.token="500-2-3.2"
  c:tick(t+.28)
  check(not c.phone:receive(msg,t+.3),"old session")
end
do
  local d,h,c=pair()
  h.o.IsRinging=true
  d:run(1)
  local msg=assert(h:message("R","H"))
  check(not c.phone:receive(msg,d.now+3.5),"expired round-trip proof")
  check(c.phone:receive(msg,d.now+.1),"fresh message")
  c:tick(d.now+1.1)
  check(c.starts==0,"delayed game-thread frame")
end
do
  local d,h,c=pair()
  h.o.IsRinging=true
  d:run(1)
  local msg=assert(h:message("R","H"))
  check(c.phone:receive(msg,d.now+.01),"fresh edge")
  c.list[3]=c.c
  c:tick(d.now+.15)
  c.list[3]=nil
  d:run(18)
  check(c.starts==0,"re-check uniqueness immediately before native call")
end

-- Counters and audio have independent meanings. A counter change while
-- the actual bell is still on cannot end it or announce a new fragment.
do
  local d,h,c=active()
  h.o.PlayCounter=3;h.bits=15
  d:run(4)
  check(not h:message("A","H") and c.o.IsRinging,"require real end")
  h.o.IsRinging=false;d:run(7)
  check(h:message("A","H") and c.stops==1,"finish after native edge")
end
do
  local d,h,c=active()
  h.off=true
  d:run(5)
  check(c.stops==1 and h.stops==0 and h.o.IsRinging,"power lost on source")
  h.off=false;d:run(22)
  check(c.starts==1,"no replay when power returns")
end
for _,mode in ipairs({"play","wave","day","power","actor","sound","session","rewind"}) do
  local d,h,c=pair()
  h.o.IsRinging=true
  d:run(1)
  local msg=assert(h:message("R","H"))
  assert(c.phone:receive(msg,d.now))
  if mode=="play" then c.o.PlayCounter=3 end
  if mode=="wave" then c.o.UnlockedSoundWave=obj(123,"voice") end
  if mode=="day" then c.o.LastRinged=16 end
  if mode=="power" then c.off=true end
  if mode=="actor" then c.o.gone=true end
  if mode=="sound" then c.c.Sound=obj(571,"other") end
  if mode=="session" then c.token="500-2-3.2" end
  c:tick(mode=="rewind" and d.now-1 or d.now+.12)
  check(c.starts==0,"changed before apply "..mode)
end
do
  local d,h,c=pair()
  d:run(15)
  h.o.IsRinging=true
  d:run(1)
  local msg=assert(h:message("R","H"))
  assert(c.phone.peer.ack>1)
  check(not c.phone:receive(field(field(msg,5,"-"),6,"0"),d.now),"unaddressed ring")
  check(not c.phone:receive(field(msg,6,"1"),d.now),"old echo after later acknowledged sample")
  check(not c.phone:receive(field(msg,10,"9999"),d.now),"event from future")
  local stop=field(field(msg,8,"A"),12,"6")
  check(c.phone:receive(stop,d.now),"well-formed completion without start")
  c:tick(d.now+.13)
  check(c.starts==0 and c.stops==0 and not table.concat(c.notes):find("peer fragment",1,true),"no old progress copied or credited")
end
-- Ordinary uninterrupted sessions with a range of frame cadences and
-- one-way delays. Deterministic queues exercise the actual t7 parser.
for _,lag in ipairs({.02,.08,.16,.32}) do
  for _,reverse in ipairs({false,true}) do
    local h,c=player("H"),player("C")
    local src,dst=h,c
    if reverse then src,dst=c,h end
    local wire={}
    local function enqueue(t,from,to)
      for _,line in ipairs(from.output) do
        wire[#wire+1]={at=t+(from==h and lag or .07),to=to,line=line}
      end
      from.output={}
    end
    local open,close
    for k=0,180 do
      local t=k*.08
      if k==65 then src.o.IsRinging=true end
      if k==100 then src.o.IsRinging=false end
      for _,v in ipairs(wire) do
        if not v.done and t>=v.at then
          v.done=true
          v.to.phone:receive(v.line,t)
          v.to.phone:receive(v.line,t)
        end
      end
      h:tick(t);c:tick(t)
      if dst.starts==1 and not open then open=t end
      if dst.stops==1 and not close then close=t end
      enqueue(t,h,c);enqueue(t,c,h)
    end
    check(dst.starts==1 and dst.stops==1 and open and close and open<6 and close<8.9,"latency "..lag.." "..src.role)
    check(src.starts==0 and src.stops==0 and #wire<55,"bounded heartbeat and no echo "..lag)
  end
end
do
  local d,h,c=pair()
  c.reject=true
  h.o.IsRinging=true
  d:run(4)
  c.o.IsRinging=true -- delayed side effect following an ambiguous native result
  d:run(8)
  check(c.starts==1 and not c:message("R","C"),"delayed mirror cannot become source")
end
do
  local d,h,c=pair(function(h,c) c.audio=true;c.o.UnlockedSoundWave=obj(121,"conversation") end)
  h.o.IsRinging=true
  d:run(20)
  check(c.starts==0 and c.stops==0,"do not interrupt native conversation")
end
do
  local d,h,c=pair(function(h,c)c.o.PlayCounter=5 end)
  d:run(40)
  local _,n=table.concat(c.notes):gsub("counters differ","")
  check(n==1,"counter mismatch logged once")
  c.o.PlayCounter=2
  d:run(11)
  h.o.IsRinging=true
  d:run(4)
  check(c.starts==1,"fresh matched counter can re-arm")
end

-- Hooks only report actions. A new journal bit still requires later native
-- readback, and a contradictory callback disqualifies the inferred index.
local function tracked(mode)
  local d,h,c=pair(function(h,c)
    h.track=mode or true
    h.pc=obj(800,"PC");h.pc.Pawn=h.p
    h.o.LogFragmentUnlockSource=obj(801,"source")
  end)
  h.o.IsRinging=true
  d:run(4)
  check(h.registrations==2,"one binding attempt for each observer")
  h:select()
  return d,h,c
end
local function fire(at,fn,...)
  local args={}
  local alive=true
  for k,v in ipairs({...}) do args[k]={get=function()assert(alive);return v end} end
  local clock=os.clock
  os.clock=function()return at end
  local result=fn(table.unpack(args))
  os.clock=clock
  alive=false
  assert(result==nil)
end
do
  local d,h,c=tracked()
  fire(d.now,h.callbacks.OnAnswerPhone,h.o)
  d:run(2)
  check(not h:message("P","H") and c.o.IsRinging,"input alone cannot terminate an active call")
  h.o.IsRinging=false
  d:run(6)
  check(h:message("P","H") and not h:message("A","H") and c.stops==1,"observed interaction without inferred credit")
  check(table.concat(c.notes):find("peer answer action",1,true) and c.bits==7,"peer marks action only")
  h.phone:reset()
  fire(d.now,h.callbacks.OnAnswerPhone,h.o)
  h:tick(d.now+.2)
  check(h.registrations==2 and not h.phone.call,"ignore past connection and avoid duplicate hooks")
end
for _,mode in ipairs({"matching","wrong","two","fail"})do
  local d,h,c=tracked(mode)
  if mode~="fail" then
    fire(d.now,h.callbacks.OnAnswerPhone,h.o)
    fire(d.now,h.callbacks.OnCharacterLogFragmentUnlocked_Event,h.o,h.pc,h.o.LogFragmentUnlockSource,h.data,mode=="wrong" and 6 or 3,4)
    if mode=="two" then
      fire(d.now,h.callbacks.OnCharacterLogFragmentUnlocked_Event,h.o,h.pc,h.o.LogFragmentUnlockSource,h.data,5,5)
    end
    for _,v in pairs(h.phone.call) do assert(type(v)~="table" and type(v)~="userdata") end
  end
  h.o.IsRinging,h.o.PlayCounter,h.bits=false,3,15
  d:run(6)
  check((h:message("A","H")~=nil)==(mode=="matching" or mode=="fail"),"callback consistency "..mode)
  if mode=="matching" then check(table.concat(h.notes):find("input=true callback=true",1,true),"independent witness") end
  check(h.forbidden+c.forbidden==0 and c.bits==7 and c.stops==1,"no completion or award "..mode)
end
do
  local d,h,c=tracked()
  local cb=h.callbacks.OnCharacterLogFragmentUnlocked_Event
  local bad=obj(991,"other")
  local src=h.o.LogFragmentUnlockSource
  fire(d.now,h.callbacks.OnAnswerPhone,c.o)
  fire(d.now+1,h.callbacks.OnAnswerPhone,h.o)
  fire(d.now,cb,c.o,h.pc,src,h.data,3,4)
  fire(d.now,cb,h.o,h.pc,src,c.data,3,4)
  fire(d.now,cb,h.o,h.pc,bad,h.data,3,4)
  fire(d.now,cb,h.o,bad,src,h.data,3,4)
  fire(d.now,cb,h.o,h.pc,src,h.data,20,4)
  fire(d.now,cb,h.o,h.pc,src,h.data,-1,4)
  fire(d.now,cb,h.o,h.pc,src,h.data,2.5,4)
  cb(nil)
  check(not h.phone.call.input and not h.phone.call.slot,"wrong actor, player, source, timing, log and bounds")
end
-- The ring should stop promptly even when the game is still dispatching
-- callbacks and the first journal readback would be misleading.
for _,mode in ipairs({"conflict","second","jump","revert","match","silent"}) do
  local d,h,c=tracked()
  fire(d.now,h.callbacks.OnAnswerPhone,h.o)
  h.o.IsRinging,h.o.PlayCounter,h.bits=false,3,15
  d:run(4)
  check(c.stops==1 and h:message("P","H") and not h:message("A","H"),"stop before index "..mode)
  if mode=="conflict" or mode=="match" then
    h:select()
    fire(d.now,h.callbacks.OnCharacterLogFragmentUnlocked_Event,h.o,h.pc,h.o.LogFragmentUnlockSource,h.data,mode=="match" and 3 or 6,4)
  elseif mode=="second" then h.bits=31
  elseif mode=="jump" then h.o.PlayCounter=4
  elseif mode=="revert" then h.bits=7 end
  d:run(20)
  local good=mode=="match" or mode=="silent"
  check((h:message("A","H")~=nil)==good,"settled local evidence "..mode)
  local report=table.concat(c.notes):find("peer fragment=3",1,true)
  check((report~=nil)==good and c.bits==7 and c.stops==1,"settled remote evidence "..mode)
end
-- Ordered journal tests use the real t7 parser with independent local
-- object identities. Simulate the observed native transition, including
-- a steady playback counter and absence of a fragment callback.
local Journal=require("phone_journal")
local function journal(t)
  t.track,t.attempts,t.pc=true,0,obj(800,"PC")
  t.pc.Pawn=t.p
  t.o.LastRinged,t.o.IsBound,t.o["My Character"]=15,false,t.p
  function t.p:IsAlive()return not t.dead end
  t.src=obj(t.o.id+80,"answer")
  t.src.cls=obj(880,"BP_Voyage_Log_Unlock_Source_Answer_Phone_C")
  t.o.LogFragmentUnlockSource=t.src
  t.src.bUnlockInAnyOrder,t.src.UnlockedFragmentIndex=false,-1
  for i=1,20 do
    local f=obj(t.o.id+100+i,"VoyageLogFragment_"..(i-1))
    function f:GetFullName()return "VoyageLogFragment "..LOG..":"..self.k end
    t.data.Fragments[i]=f
  end
  local game=obj(882,"Game")
  function game:HasPendingSaveGame()return t.saving==true end
  local character=obj(883,"VoyageCharacter")
  local classes={VoyageLogData=obj(889,"VoyageLogData"),VoyageLogFragmentUnlockSource=obj(890,"VoyageLogFragmentUnlockSource")}
  for _,cls in pairs(classes) do
    function cls:GetFullName()return "Class /Script/Voyage."..self.k..(t.argPath and "_other" or "") end
  end
  local function indexedMethod(path)
    if t.noMethod or t.ambiguous then return end
    local method=obj(t.movedMethod and 1583 or 884,t.wrongShort and "Other" or "UnlockLogFragment")
    function method:GetOuter()return t.wrongOuter and t.data or character end
    function method:GetFullName()
      return (t.wrongPrefix and "Class " or "Function ")..path..(t.wrongFull and "_other" or "")
    end
    function method:ForEachProperty(callback)
      local function prop(key,kind,typeName)
        local p=obj(885,key)
        p.cls=obj(886,kind)
        function p:type()return t.badWrapper==key and "Property" or kind end
        if not (t.noGetter==key or t.noGetter==true) then
          function p:GetPropertyClass()
            if t.argError==key then error("unavailable reflection") end
            if t.argIdentity==key then return obj(887,typeName) end
            return classes[typeName]
          end
        end
        callback(p)
      end
      prop("LogData","ObjectProperty","VoyageLogData")
      prop("FragmentIndex",t.badType and "FloatProperty" or "IntProperty")
      prop("Source","ObjectProperty",t.badClass and "OtherSource" or "VoyageLogFragmentUnlockSource")
      prop(t.badName and "Force" or "TryUnlock","BoolProperty")
      prop("ReturnValue","BoolProperty")
      if t.extra then prop("Extra","IntProperty") end
    end
    return method
  end
  function character:ForEachFunction()
    t.forbidden=t.forbidden+1
    error("journal must target only the known function")
  end
  local select=t.select
  function t:select()
    select(self)
    local resolve=StaticFindObject
    StaticFindObject=function(path)
      local class=classes[path:match("^/Script/Voyage%.(.+)$")]
      if class then return class end
      if path=="/Script/Voyage.VoyageCharacter" then return character end
      if path=="/Script/Voyage.VoyageCharacter:UnlockLogFragment" then return indexedMethod(path) end
      return resolve(path)
    end
    FindFirstOf=function(key)assert(key=="VoyageGameStateSubsystem");return game end
  end
  function t.p:UnlockLogFragment(d,k,src,flag)
    t.attempts=t.attempts+1
    t.args={d,k,src,flag}
    t.consumed=t.phone.ready==nil and t.phone.spent & (1<<k)~=0
    if t.throwsBefore then error("result unknown before") end
    if t.decline then return false end
    if t.noEffect then return true end
    t.bits=t.bits | (1<<k)
    src.UnlockedLogData,src.UnlockedFragmentIndex=d,k
    if t.throwsAfter then error("result unknown after") end
    return true
  end
end
local function joined(reverse,setup,frames)
  local d,h,c=pair(function(h,c)
    journal(h);journal(c)
    if setup then
      if reverse then setup(c,h) else setup(h,c) end
    end
  end)
  if reverse then h,c=c,h end
  h.o.IsRinging=true
  d:run(frames or 18)
  return d,h,c
end
local function answer(d,t,i)
  i=i or 3
  t:select()
  if t.callbacks then fire(d.now,t.callbacks.OnAnswerPhone,t.o) end
  t.o.IsRinging,t.bits=false,t.bits | (1<<i)
  t.src.UnlockedLogData,t.src.UnlockedFragmentIndex=t.data,i
end
for _,reverse in ipairs({false,true}) do
  local d,h,c=joined(reverse)
  check(h.phone.call.linked and c.phone.call.linked,"paired before answer")
  answer(d,h)
  d:run(4)
  check(c.stops==1 and c.bits==7 and c.attempts==0 and c:message("K",h.role),"wait for proof")
  d:run(35)
  check(h.attempts==0 and c.attempts==1 and c.consumed,"consume before one attempt "..h.role)
  check(h.bits==15 and c.bits==15 and c.src.UnlockedFragmentIndex==3 and c.src.UnlockedLogData==c.data,"matched local readback")
  check(c.args[1]==c.data and c.args[2]==3 and c.args[3]==c.src and c.args[4]==false,"local method arguments")
  check(h:message("J",h.role):match("B00007e%.15%.0000f%.3$") and not h:message("A",h.role),"observed unchanged playback")
  check(h.o.PlayCounter==2 and c.o.PlayCounter==2 and c.o.LastRinged==15 and c.stops==1 and h.stops==0,"no other state changes")
  check(table.concat(c.notes):find("matched=true",1,true),"readback after single attempt")
end
for _,i in ipairs({0,1,2,7,10,18,19})do
  local d,h,c=joined(i%2==0,function(h,c)
    for _,t in ipairs({h,c})do
      t.bits=(1<<i)-1
      if i>0 then t.src.UnlockedLogData,t.src.UnlockedFragmentIndex=t.data,i-1 end
    end
  end)
  answer(d,h,i)
  d:run(40)
  check(c.attempts==1 and c.args[2]==i and h.bits==c.bits and h.attempts==0,"prefix and indexed slot "..i)
end
for _,mode in ipairs({"day","prior","bits","holes","full","bound","otherAsset","noMethod","badName","badType",
  "badClass","ambiguous","extra","unordered","noHook","wrongOwner","sourceType","fragmentName","tooFast"})do
  local d,h,c=joined(false,function(h,c)
    c[mode]=true
    if mode=="day" then c.o.LastRinged=17 end
    if mode=="prior" then c.src.UnlockedLogData,c.src.UnlockedFragmentIndex=c.data,2 end
    if mode=="bits" then c.bits=3 end
    if mode=="holes" then c.bits,h.bits=5,5 end
    if mode=="full" then c.bits,h.bits=0xfffff,0xfffff end
    if mode=="bound" then c.o.IsBound=true end
    if mode=="otherAsset" then c.src.UnlockedLogData=h.data end
    if mode=="unordered" then h.src.bUnlockInAnyOrder=true end
    if mode=="noHook" then c.track="fail" end
    if mode=="wrongOwner" then h.o["My Character"]=c.p end
    if mode=="sourceType" then h.src.cls.k="Unknown" end
    if mode=="fragmentName" then c.data.Fragments[4].k="other" end
  end,mode=="tooFast" and 2 or nil)
  local before=c.bits
  answer(d,h)
  d:run(40)
  check(c.starts==1 and c.stops==1 and c.bits==before and c.attempts+h.attempts==0,"unpaired baseline "..mode)
end
for _,mode in ipairs({"noInput","double","foreign","wrongJournal","wrongSlot","wrongBit","unchanged","multiple",
  "sourceReplaced","sourceLost","callback","counter","power","day","wave","dead","stopThrows","localInput","alreadyEarned",
  "answerOnMirror","simultaneous","saving","changedAPI","lateEnd","noAck","noSource"}) do
  local d,h,c=joined(true)
  if mode=="lateEnd" then
    h:select();fire(d.now,h.callbacks.OnAnswerPhone,h.o)
    d:run(8)
  end
  if mode=="double" or mode=="localInput" then
    local t=mode=="double" and h or c
    t:select();fire(d.now,t.callbacks.OnAnswerPhone,t.o)
  end
  if mode=="answerOnMirror" or mode=="simultaneous" then answer(d,c) end
  if mode=="noInput" or mode=="lateEnd" then
    h.o.IsRinging,h.bits=false,15
    h.src.UnlockedLogData,h.src.UnlockedFragmentIndex=h.data,3
  elseif mode~="answerOnMirror" then answer(d,h) end
  if mode=="foreign" then h.src.UnlockedLogData=c.data end
  if mode=="wrongJournal" then h.src.UnlockedLogData=nil end
  if mode=="wrongSlot" then h.src.UnlockedFragmentIndex=4 end
  if mode=="wrongBit" then h.bits=23 end
  if mode=="unchanged" then h.bits=7 end
  if mode=="multiple" then h.bits=31 end
  if mode=="sourceReplaced" then h.src.id=7343 end
  if mode=="sourceLost" then h.src.gone=true end
  if mode=="callback" then fire(d.now,h.callbacks.OnCharacterLogFragmentUnlocked_Event,h.o,h.pc,h.src,h.data,4,5) end
  if mode=="counter" then h.o.PlayCounter=3 end
  if mode=="power" then c.off=true end
  if mode=="day" then h.o.LastRinged=16 end
  if mode=="wave" then h.o.UnlockedSoundWave=obj(1554,"voice") end
  if mode=="dead" then c.dead=true end
  if mode=="stopThrows" then c.stopThrows=true end
  if mode=="alreadyEarned" then c.bits=15 end
  if mode=="saving" then c.saving=true end
  if mode=="changedAPI" then c.badType=true end
  if mode=="noAck" then c:tick(d.now+4);d.now=d.now+4 end
  if mode=="noSource" then h.phone:reset() end
  d:run(40)
  check(h.attempts+c.attempts==0,"no call after "..mode)
end
local function firstProof()
  local d,h,c=joined(false)
  answer(d,h)
  for i=1,20 do
    d:run(1)
    if c.phone.ready and c.phone.ready.first then break end
  end
  assert(c.phone.ready and c.phone.ready.first and c.attempts==0)
  return d,h,c
end
for _,mode in ipairs({"reset","reconnect","pawn","newRing","reply","day","bound","changed","saved","wrongSource","order",
  "method","audio","ambiguous","bit","lost","replay","revoke","dead","disabled","gameClock","sameActorOtherWorld"}) do
  local d,h,c=firstProof()
  if mode=="reset" then c.phone:reset() end
  if mode=="reconnect" then c.token="500-2-3.2" end
  if mode=="pawn" then c.p.id=35353 end
  if mode=="newRing" then c.o.IsRinging=true end
  if mode=="reply" then c:select();fire(d.now,c.callbacks.OnAnswerPhone,c.o) end
  if mode=="day" then c.o.LastRinged=16 end
  if mode=="bound" then c.o.IsBound=true end
  if mode=="changed" then c.data.Fragments[4].id=888 end
  if mode=="saved" then c.saving=true end
  if mode=="wrongSource" then c.src.id=99999 end
  if mode=="order" then c.src.bUnlockInAnyOrder=true end
  if mode=="method" then c.extra=true end
  if mode=="audio" then c.audio=true end
  if mode=="ambiguous" then c.list[3]=c.c end
  if mode=="bit" then c.bits=15 end
  if mode=="lost" then h.phone:reset() end
  if mode=="replay" then
    local j=assert(h:message("J",h.role))
    check(not c.phone:receive(j,d.now),"exact duplicate proof")
    h.phone:reset()
  end
  if mode=="revoke" then h.bits=31 end
  if mode=="dead" then c.dead=true end
  if mode=="disabled" then c.disabled=true end
  if mode=="gameClock" then d.now=d.now+4 end
  if mode=="sameActorOtherWorld" then c.p.world=c.sub end
  d:run(45)
  check(c.attempts+h.attempts==0,"second challenge cancelled "..mode)
end
for _,mode in ipairs({"throwsBefore","decline","noEffect","throwsAfter"}) do
  local d,h,c=firstProof()
  c[mode]=true
  d:run(35)
  check(c.attempts==1 and c.consumed and (c.bits==15)==(mode=="throwsAfter"),"uncertain native result "..mode)
  local j=h:message("J",h.role)
  d:run(20)
  check(not c.phone:receive(j,d.now) and c.attempts==1,"no replay "..mode)
  c.phone:reset()
  check(c.phone.spent==8,"spent retained across reset")
  for _,t in ipairs({h,c})do
    t.bits,t.src.UnlockedLogData,t.src.UnlockedFragmentIndex=7,nil,-1
  end
  d:run(40)
  h.o.IsRinging=true
  d:run(20)
  answer(d,h)
  d:run(40)
  check(c.starts==2 and c.attempts==1,"no repeat for same index "..mode)
end
do
  local d,h,c=firstProof()
  local j=h:message("J",h.role)
  local msg=field(j,4,"12344")
  for _,bad in ipairs({"-", "3", "B00007e.15", "B00007m.15.0000f.3", "B0000fe.15.0001f.4",
    "B00007e.15.0000f.4","B00007e.15.0001f.3","B00007e.15.0000f.03","B00007e.015.0000f.3",
    "B00007e.14.0000f.3","B00007e.15.0000f.3x","B00007e.15.0000f.3.4","B00007e.15.0000F.3",
    "Bfffffe.15.00000.20","B00000m.15.00001.0","B00007z.15.0000f.3"})do
    check(not c.phone:receive(field(msg,12,bad),d.now),"reject journal "..bad)
  end
  for _,bad in ipairs({{8,"P"},{8,"A"},{8,"K"},{9,"C"},{10,"2"},{6,"0"},{7,"other"}})do
    check(not c.phone:receive(field(msg,bad[1],bad[2]),d.now),"reject unrelated challenge")
  end
  check(c.phone:receive(msg,d.now),"new sequence of earlier response")
  h.phone:reset();h.output={}
  d:run(35)
  check(c.attempts==0,"same challenge cannot count twice")
end
do
  for n=0,19 do
    for _,day in ipairs({0,15,9999999}) do
      for _,kind in ipairs({"e","m"}) do
        local b=("B%05x%s.%d"):format((1<<n)-1,kind,day)
        local j=("%s.%05x.%d"):format(b,(1<<(n+1))-1,n)
        local base,i=Journal.parse(b,false)
        local proof,k=Journal.parse(j,true)
        if n==0 and kind=="m" then check(not base and not proof,"no prior index at zero")
        else
          check(base==b and proof==b and i==n and k==n and not Journal.parse(b,true)
            and not Journal.parse(j,false),"canonical proof and prior "..n)
        end
      end
    end
  end
end
do
  local d,h,c=firstProof()
  local old=h:message("J",h.role)
  local fresh=field(old,6,tostring(c.phone.seq))
  local earlier=field(field(field(fresh,4,"12001"),8,"P"),12,"-")
  local later=field(fresh,4,"12002")
  check(c.phone:receive(earlier,d.now+.21) and c.phone:receive(later,d.now+.21),"two frames before game tick")
  c:tick(d.now+.22)
  check(not c.phone.ready and c.attempts==0,"contradiction in one batch cancels proof")
end
do
  local d,h,c=joined(false)
  answer(d,h)
  d:run(3)
  check(c.phone.ready and c:message("K",h.role),"mirror requested confirmation")
  h.saving=true
  d:run(35)
  check(c.attempts==0 and h.attempts==0,"active save on source")
end
do
  local d,h,c=joined(false)
  answer(d,h)
  d:run(45)
  check(h.bits==15 and c.bits==15 and c.attempts==1,"first ordered journal transfer")
  c.o.IsRinging=true
  d:run(20)
  answer(d,c,4)
  d:run(45)
  check(h.bits==31 and c.bits==31 and h.attempts==1 and h.args[2]==4 and c.attempts==1,
    "reversed direction, next index and previous phone marker")
end
do
local orig=Journal.baseline
for _,mode in ipairs({"throw","selector","bits","asset","marker","source","fragment","shape"})do
 Journal.baseline=function(r,pawn)
    if mode=="throw" then error("read failed") end
    local j,why,n=orig(r,pawn)
    if mode=="bits" then n=5
    elseif mode=="selector" then j.selector=0
    elseif mode=="asset" then j.data=0
    elseif mode=="marker" then j.prior="m"
    elseif mode=="source" then j.source=0
    elseif mode=="fragment" then j.fragment=0
    elseif mode=="shape" then j=nil;why="method" end
    return j,why,n
 end
 local d,h,c=joined(false)
 answer(d,h)
 d:run(40)
 check(c.attempts==0 and c.stops==1 and c.starts==1 and h.attempts==0,mode)
end
Journal.baseline=orig

for _,mode in ipairs({"saving","wrong-method","dead","bound","marker","unreadable"}) do
 local d,h,c=pair(function(h,c)journal(h);journal(c)end)
 assert(table.concat(c.notes):find("idle journal reason=ok",1,true))
 if mode=="saving" then c.saving=true
 elseif mode=="wrong-method" then c.badName=true
 elseif mode=="dead" then c.dead=true
 elseif mode=="bound" then c.o.IsBound=true
 elseif mode=="marker" then c.src.UnlockedFragmentIndex=6
 else c.unreadable=true end
 c.o.IsRinging=true
 d:run(12)
 assert(c.phone.call and not c.phone.call.j)
 assert(h.phone.call and not h.phone.call.j)
 assert(table.concat(h.notes):find("reason=peer-baseline",1,true),mode)
 c.saving=false;c.badName=false;c.dead=false;c.o.IsBound=false;c.src.UnlockedFragmentIndex=-1;c.unreadable=false
 answer(d,c)
 d:run(45)
 check(h.starts==1 and h.stops==1 and h.bits==7 and h.attempts+c.attempts==0,"no stale baseline "..mode)
end

for _,mode in ipairs({"wrongShort","wrongFull","wrongOuter","wrongPrefix","badName","badType","badClass","extra","noMethod","ambiguous"})do
 local d,h,c=joined(false)
 answer(d,h)
 d:run(4)
 assert(c.phone.ready and c.stops==1)
 c[mode]=true
 d:run(45)
 check(c.attempts==0 and c.bits==7 and h.attempts==0,mode)
end
end
do
  for _,mode in ipairs({"noGetter","badWrapper","argIdentity","argError","argPath","movedMethod"}) do
    for _,key in ipairs({"LogData","Source"}) do
      local d,h,c=firstProof()
      c[mode]=key
      d:run(35)
      check(c.attempts==0 and h.attempts==0 and c.bits==7,"fresh API required "..mode.." "..key)
    end
  end
  local d,h,c=pair(function(h,c)journal(h);journal(c)end)
  c:select()
  check(Journal.prime("timer") and Journal.prime("frame"),"startup sees exact object arguments")
  c.noGetter=true
  c.o.IsRinging=true
  d:run(20)
  answer(d,c)
  d:run(40)
  check(h.attempts==0 and h.bits==7 and h.stops==1,"early success cannot authorize a missing getter at the ring")
  check(table.concat(c.notes):find("reason=api-arguments",1,true),"wrapper failure shown")
end
do
  local d,h,c=joined(true,function(h,c)c.noGetter=true end)
  check(not c.phone.call.j and not h.phone.call.j,"unavailable reflection at the receiving mirror")
  c.noGetter=false
  answer(d,h);d:run(45)
  check(c.bits==7 and c.attempts==0,"late getter cannot restore an unpaired event")
end
-- Natural call already under way at the first verified frame. Provide
-- real role-local comparisons but leave every native write except the sound
-- path forbidden. Use a fixed day even across midnight on the test machine.
do
  local olddate,oldfind=os.date,FindFirstOf
  local function boot(reverse,custom)
    return pair(function(h,c)
      for _,t in ipairs({h,c}) do
        local native=(t==h)~=reverse
        t.o.IsBound,t.o.IsRinging,t.o.LastRinged=native,native,native and 15 or 14
        t.track=true
        local src=obj(888,"source")
        src.cls=obj(889,"BP_Voyage_Log_Unlock_Source_Answer_Phone_C")
        src.bUnlockInAnyOrder=false
        src.UnlockedFragmentIndex=-1
        t.o.LogFragmentUnlockSource=src
        t.o["My Character"]=native and t.p or nil
        t.worldKey=string.rep("a",32)
        t.pc=obj(890,"controller")
        t.pc.Pawn,t.pc.world=t.p,t.w
        function t.pc:IsLocalController()return not t.foreign end
        function t.p:GetController()return t.pc end
        function t.p:IsAlive()return not t.dead end
        local stat,save=obj(891,"stats"),obj(892,"save")
        function stat:IsGamePaused(w)assert(w==t.w);return t.paused==true end
        function save:HasPendingSaveGame()return t.saving==true end
        local select=t.select
        function t:select()
          select(self)
          local get=StaticFindObject
          StaticFindObject=function(k)
            if k=="/Script/Engine.Default__GameplayStatics" then return stat end
            return get(k)
          end
          FindFirstOf=function(k)if k=="VoyageGameStateSubsystem" then return save end end
          os.date=function(k)assert(k=="%d");return tostring(t.today or 15)end
        end
        function t:tick(now)
          self:select()
          self.phone:tick(now,self.w,self.p,self.role,self.token,self.worldKey,self.pc)
          assert(self.forbidden==0)
        end
      end
      if custom then custom(h,c) end
    end)
  end
  for _,reverse in ipairs({false,true}) do
    local d,h,c=boot(reverse)
    if reverse then h,c=c,h end
    d:run(36)
    check(h.starts==0 and h.o.IsRinging and c.starts==1 and c.o.IsRinging,"early ring")
    check(c.o.LastRinged==14 and h.bits==7 and c.bits==7 and c.o.PlayCounter==2 and not c.phone.call.j,"no early grant")
    h.o.IsRinging=false
    d:run(40)
    check(c.stops==1 and not c.o.IsRinging and h.stops==0,"natural end stops only relay")
  end
  for _,setup in ipairs({
    function(h,c)c.worldKey=nil end,
    function(h,c)c.dead=true end,
    function(h,c)c.today=14 end,
    function(h,c)c.bits=3 end,
    function(h,c)h.bits=9 end,
    function(h,c)c.o["My Character"]=c.p end,
    function(h,c)h.o["My Character"]=c.p end,
    function(h,c)h.o.LogFragmentUnlockSource.UnlockedFragmentIndex=1 end,
    function(h,c)c.o.IsRinging=true end,
    function(h,c)c.o.IsBound=true end,
    function(h,c)c.o.LastRinged=15 end,
    function(h,c)c.audio=true end,
    function(h,c)c.o.PlayCounter=3 end,
    function(h,c)c.pc.Pawn=h.p end,
    function(h,c)c.foreign=true end,
    function(h,c)c.saving=true end,
    function(h,c)c.paused=true end,
    function(h,c)h.o.IsBound=false end,
    function(h,c)h.o.IsBound=nil end,
    function(h,c)h.worldKey="bad" end,
    function(h,c)h.off=true end,
    function(h,c)h.today=16 end
  }) do
    local d,h,c=boot(false,setup)
    d:run(70)
    check(c.starts==0 and h.starts==0 and c.stops==0,"uncertain early call")
  end
  local d,h,c=boot(false)
  d:run(32)
  c.o.IsBound=true
  h.o.IsRinging=false
  d:run(40)
  check(c.o.IsRinging and c.stops==0 and c.starts==1,"the original can take over the relay")

  local function waiting()
    local d,h,c=boot(false)
    for _=1,50 do
      if c.phone.early and c.phone.early.probe then return d,h,c end
      d:run()
    end
    error("missing early challenge")
  end
  do
    local d,h,c=waiting()
    local probe=h:message("R","H")
    check(probe:match("D15%.00007$"),"explicit early day")
    for _,wrong in ipairs({"D0","D01","D32","D-1","D15.0","D15 ","D1\t"}) do
      check(not c.phone:receive(probe:gsub("D15%.00007$",wrong),d.now),"malformed day refused")
    end
    h.output={}
    for i=1,45 do
      d.now=d.now+.13
      check(not c.phone:receive(probe,d.now),"old challenge replay rejected")
      c:tick(d.now)
    end
    check(c.starts==0,"one offer never enough")
  end
  for _,swap in ipairs({
    function(c)c.o.IsBound=true end,
    function(c)c.o.LastRinged=15 end,
    function(c)c.o.PlayCounter=8 end,
    function(c)c.o.IsRinging=true end,
    function(c)c.paused=true end,
    function(c)c.worldKey=string.rep("b",32) end,
    function(c)c.pc.Pawn=obj(777,"new") end,
    function(c)c.phone:reset() end,
    function(c)c.token="552-2-5.1" end
  }) do
    local d,h,c=waiting()
    swap(c)
    d:run(50)
    check(c.starts==0 and c.stops==0,"local activity during early handoff")
  end
  local d2,h2,c2=boot(false,function(h,c)c.throws=true end)
  d2:run(40)
  check(c2.starts==1 and c2.stops==0 and not c2:message("R","C"),"uncertain early playback spent once")
  h2.phone:reset();c2.phone:reset()
  c2.o.IsRinging=false
  d2:run(60)
  check(c2.starts==1 and c2.stops==0,"no fresh playback on reconnect")
  os.date,FindFirstOf=olddate,oldfind
end

-- Daily call on BOTH local handsets. This time use the real phone adapter,
-- journal guard and wire modules together. No direct calls to the adapter.
do
  local olddate,oldclock=os.date,os.clock
  local today=15
  os.date=function(fmt)assert(fmt=="%d");return tostring(today)end
  local function bind(t,early)
    journal(t)
    t.o.PlayCounter,t.bits=1,3
    t.worldKey=string.rep("c",32)
    t.o.IsBound,t.o.IsRinging=not early,not early
    if early then t.o.LastRinged=14;t.o["My Character"]=nil end
    local p,pc=t.p,t.pc
    pc.world,pc.PendingInputStates=t.w,{}
    function pc:IsLocalController()return not t.foreign end
    function pc:HasCameraWidgetFocus()return not not t.busy end
    function pc:HasIntroWidgetFocus()return false end
    function p:GetController()return pc end
    local stat=obj(904,"statics")
    function stat:IsGamePaused(w)assert(w==t.w);return not not t.paused end
    local choose=t.select
    function t:select()
      choose(self)
      local get=StaticFindObject
      StaticFindObject=function(k)
        if k=="/Script/Engine.Default__GameplayStatics" then return stat end
        return get(k)
      end
    end
    local mesh,base,det,cam=obj(899,"PhoneMesh"),obj(900,"platform"),obj(901,"detector"),obj(902,"cam")
    mesh.cls=obj(903,"StaticMeshComponent")
    mesh.owner,base.owner,det.owner=t.o,t.b,p
    t.o.PhoneMesh,p.BasedMovement,p.InteractiveDetectorPointerComponent=mesh,{MovementBase=base},det
    pc.PlayerCameraManager,p.CharacterMovement=cam,{}
    function mesh:K2_GetComponentLocation()return {X=600,Y=0,Z=0} end
    function cam:GetCameraLocation()return {X=t.near and 435 or 0,Y=0,Z=0} end
    function p.CharacterMovement:IsFalling()return false end
    det.MaxReach=200
    function det:GetInteractiveReference()if t.focus then return mesh end end
    function det:GetInteractiveHoverReference()end
    function det:GetHoverReference()end
    function t.cls:ForEachFunction(fn)
      for i,k in ipairs({"StartRinging","StopRinging"}) do
        local f=obj(905+i,k)
        function f:GetOuter()return t.cls end
        function f:GetFullName()return "Function "..CLASS..":"..k end
        function f:ForEachProperty(prop)
          local function add(n,kind)
            local a=obj(908,n);a.cls=obj(909,kind);prop(a)
          end
          if i==1 then add("CallFunc_K2_SetTimer_ReturnValue","StructProperty") end
          add("CallFunc_SetTriggerParameter_self_CastInput",t.changed and "Other" or "InterfaceProperty")
        end
        fn(f)
      end
    end
    function t:tick(now)
      self:select()
      os.clock=function()return now end
      self.phone:tick(now,self.w,self.p,self.role,self.token,self.worldKey,self.pc)
      os.clock=oldclock
      assert(self.forbidden==0)
    end
    local unlock=p.UnlockLogFragment
    function p:UnlockLogFragment(...)
      assert(t.phone.daily.e==nil and t.phone.daily.block)
      local v=unlock(self,...)
      if v and not t.mute then
        local wave=obj(910,"Intro")
        wave.cls=obj(911,t.wrongKind and "SoundCue" or "SoundWave")
        t.o.UnlockedSoundWave=wave
      end
      if t.after then t.after(t) end
      return v
    end
  end
  local function daily(early,change)
    local d,h,c=pair(function(h,c)
      bind(h,false);bind(c,early)
      if change then change(h,c) end
    end)
    d:run(20)
    if early then
      assert(c.starts==1 and c.o.IsRinging and not c.o.IsBound)
      c.o.LastRinged,c.o.IsBound=15,true
      c.o["My Character"]=h.p
      d:run(6)
      assert(c.stops==0 and not c.phone.daily.e)
      c.o["My Character"]=c.p
      d:run(20)
    end
    return d,h,c
  end
  for _,early in ipairs({false,true}) do
    local d,h,c=daily(early)
    check(h.phone.daily.e and h.phone.daily.e.stamp and c.phone.daily.e and c.phone.daily.e.stamp,
      "both have a matching natural call "..table.concat(h.notes,"|").." // "..table.concat(c.notes,"|"))
    answer(d,c,2);d:run(5)
    check(h.o.IsRinging and h.attempts==0,"do not act on answer alone")
    d:run(50)
    check(h.attempts==1 and c.attempts==0 and h.consumed and h.stops==1 and c.stops==0,
      "only host closes after the transfer "..table.concat(h.notes,"|").." // "..table.concat(c.notes,"|"))
    check(table.concat(c.notes):find("daily receipt index=2",1,true) and not table.concat(c.notes):find("daily cancelled",1,true),"one host receipt")
    check(h.bits==7 and c.bits==7 and h.args[1]==h.data and h.args[2]==2 and h.args[3]==h.src and h.args[4]==false,"real local source")
    check(h.o.PlayCounter==1 and c.o.PlayCounter==1 and not h.o.IsRinging and not c.o.IsRinging,"counter stays")
    check(table.concat(h.notes):find("daily readback index=2 matched=true",1,true),"persistent state")
  end

  for _,x in ipairs({"dead","off","saving","foreign","paused","busy","near","focus","noData","movedMethod",
        "changed","unordered","role","key","play","owner","change","prefix","day","source","answer","concurrent",
        "callback","voice","missed","disconnect","wrong","stale","custom","early","simultaneous","claimed","source-input"}) do
    local d,h,c=daily(false)
    if x=="day" then today=16
    elseif x=="owner" then h.o["My Character"]=c.p
    elseif x=="change" then h.worldKey=string.rep("a",32)
    elseif x=="role" then h.role="C"
    elseif x=="key" then h.o.k=h.o.k.."_other"
    elseif x=="play" then c.o.PlayCounter=2
    elseif x=="source" then h.src.id=h.src.id+1
    elseif x=="source-input" then h.src.UnlockedFragmentIndex=0
    elseif x=="unordered" then h.src.bUnlockInAnyOrder=true
    elseif x=="prefix" then h.bits=2
    elseif x=="answer" then answer(d,h,2)
    elseif x=="concurrent" then fire(d.now,h.callbacks.OnAnswerPhone,h.o)
    elseif x=="callback" then fire(d.now,h.callbacks.OnCharacterLogFragmentUnlocked_Event,h.o,h.pc,h.src,h.data,2)
    elseif x=="early" then h.o.IsRinging=false
    elseif x=="wrong" then c.src.bUnlockInAnyOrder=true
    elseif x=="voice" then c.o.UnlockedSoundWave=obj(807,"wave")
    elseif x=="disconnect" then h.phone:reset()
    elseif x=="stale" then d.now=d.now+1
    elseif x=="missed" then c.callbacks=nil
    elseif x=="simultaneous" then c.o.IsBound=false
    elseif x=="claimed" then h.phone.spent=4
    else h[x]=true end
    answer(d,c,x=="custom" and 4 or 2)
    d:run(50)
    check(h.attempts==0 and h.stops==0 and c.attempts==0 and c.stops==0,"withhold action "..x)
    today=15
  end
  for _,x in ipairs({"throwsBefore","throwsAfter","decline","noEffect","mute","wrongKind",
        "off","paused","changed","busy","focus","voice","late","result"}) do
    local d,h,c=daily(false)
    h[x]=true
    if x=="off" or x=="paused" or x=="changed" or x=="busy" or x=="focus" then
      h[x]=nil;h.after=function(t)t[x]=true end
    elseif x=="voice" then h.after=function(t)t.o.UnlockedSoundWave=nil end
    elseif x=="late" then h.after=function(t)local at=os.clock();os.clock=function()return at+.21 end end
    elseif x=="result" then h.after=function(t)t.bits=15 end end
    answer(d,c,2);d:run(60)
    check(not table.concat(c.notes):find("daily receipt",1,true),"no receipt after uncertain result")
    check(h.attempts==1 and h.stops==0 and c.attempts==0 and c.stops==0 and h.consumed,"stop withheld "..x)
  end
  do
    local d,h,c=daily(true)
    h.stopThrows=true
    answer(d,c,2);d:run(45)
    for _,s in ipairs(c.all) do h.phone:receive(s,d.now) end
    d:run(25)
    check(h.attempts==1 and h.stops==1 and c.attempts==0 and c.stops==0,"no retry after stop failure")
  end
  for _,reverse in ipairs({false,true}) do
    local d,h,c=daily(false)
    if reverse then h,c=c,h end
    answer(d,c,2)
    local wave=obj(992,"Caller")
    wave.cls=obj(993,"SoundWave")
    c.o.PlayCounter,c.o.UnlockedSoundWave=2,wave
    d:run(53)
    check(h.attempts==1 and h.stops==1 and h.bits==7 and h.o.PlayCounter==1,"voiced answer "..h.role)
    check(c.attempts==0 and c.stops==0 and c.bits==7 and c.o.PlayCounter==2 and table.concat(c.notes):find("daily receipt",1,true),"voiced sender")
    c.o.IsRinging=true
    d:run(29)
    check(h.starts==0 and h.stops==1 and h.attempts==1,"no sound replay "..h.role)
  end

  do
    local d,h,c=pair(function(h,c)
      for _,t in ipairs({h,c}) do
        bind(t,true)
        t.o["My Character"]=nil
      end
    end)
    d:run(20)
    c.o.LastRinged,c.o.IsBound,c.o.IsRinging,c.o["My Character"]=15,true,true,c.p
    d:run(18)
    check(h.starts==1 and h.o.IsRinging and h.phone.call and h.phone.call.remote,"regular warmup")
    h.o.LastRinged,h.o.IsBound,h.o["My Character"]=15,true,h.p
    d:run(22)
    check(h.stops==0 and not h.phone.call and h.phone.daily.e and h.phone.daily.e.stamp,"hand off regular sound")
    answer(d,c,2);d:run(55)
    check(h.attempts==1 and h.bits==7 and h.stops==1 and c.attempts==0 and c.bits==7,"both native with regular warmup")
  end

  for _,rev in ipairs({false,true}) do
    local d,h,c=daily(false,function(x,y)
      local t=rev and x or y
      t.o.PlayCounter=2
    end)
    d:run(33)
    for _,t in ipairs({h,c}) do
      local _,n=table.concat(t.notes,"\n"):gsub("daily cancelled reason=conflict","")
      check(n==1 and not t.phone.daily.e,"one trace for different daily counters "..table.concat(t.notes,"\n"))
      check(t.o.IsRinging and t.stops==0 and t.attempts==0 and t.bits==3,"different counters stay local")
    end
  end

  os.date,os.clock=olddate,oldclock
end
print("Barge phone offline checks "..CHECKS)

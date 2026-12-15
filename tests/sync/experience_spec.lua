-- Real x7 module. Game objects, native events, clock and delivery are deterministic doubles.
local X=require("experience")
local now,uid=10,0
os.clock=function() return now end
local function yes() return true end
local function no() return false end
local function ref(x) return {get=function()return x end,Get=function()return x end} end
local function object(n)
  uid=uid+1
  local o={id=uid,IsValid=yes,IsActorBeingDestroyed=no}
  o.GetAddress=function(self)return self.id end
  o.GetFName=function(self)return self end
  o.ToString=function()return n end
  return o
end
local function iter(list,callback)
  for _,v in ipairs(list) do callback(v) end
end
local function record(n,props)
  local r=object(n)
  r.ForEachProperty=function(_,cb)iter(props,cb)end
  return r
end
local function field(k,t,target)
  local prop=object(k)
  prop.GetClass=function()return object(t)end
  prop.GetStruct=function()return target end
  prop.GetEnum=prop.GetStruct
  return prop
end
local enum=object("EVoyageExperienceType")
local types={[0]="Kill","Loot","Exploration","Destroy","Quest","Cheat","Recycle","Scan","Committee","Unknown"}
function enum:ForEachName(cb)
  for i=0,9 do cb(object("EVoyageExperienceType::"..types[i]),i) end
end
local args=record("VoyageExperienceArguments",{
  field("Source","EnumProperty",enum),field("Amount","IntProperty"),field("SourceObject","WeakObjectProperty"),
  field("SourceLocation","StructProperty",object("Vector")),field("bUseSourceLocation","BoolProperty")})
local state=object("VoyagePlayerState")
state.ForEachFunction=function(_,cb)
  cb(record("GainExp",{field("InExpArgument","StructProperty",args),field("ReturnValue","BoolProperty")}))
end
local lib=object("Default__VoyageGameplayBlueprintFunctionLibrary")
lib.GetClass=function(self)return self end
function lib:ForEachFunction(cb)
  cb(record("GetLevelCap",{field("ReturnValue","IntProperty")}))
  cb(record("GetMaxLevelExp",{field("Level","IntProperty"),field("ReturnValue","IntProperty")}))
end
function lib:GetLevelCap()return 50 end
function lib:GetMaxLevelExp(i)
  assert(i>=1 and i<50)
  return i==49 and 16000 or 200+150*(i-1)
end
function StaticFindObject(k)
  return ({["/Script/Voyage.VoyagePlayerState"]=state,["/Script/Voyage.VoyageExperienceArguments"]=args,
    ["/Script/Voyage.Default__VoyageGameplayBlueprintFunctionLibrary"]=lib})[k]
end
local function map()
  return {values={},ForEach=function(self,callback)
    if self.refuse then error("unreadable history")end
    for k,v in pairs(self.values)do callback(ref(k),ref(v)) end
  end}
end
local function add(m,k,n)
  if n>0 then m.values[k]=(m.values[k] or 0)+n end
end
local function side(role,level,xp)
  local s={world=object(),pc=object(),ps=object(),role=role,logs={},out={},tx={},writes={},actors={},link=0}
  s.owner="2000-"..s.world.id.."-1"
  local w,pc,ps=s.world,s.pc,s.ps
  pc.Pawn=object("BP_FirstPersonCharacter_New_C")
  local d={Level=level or 8,exp=xp or 95,LevelCapExp=0,ExpHistory=map(),LevelCapExpHistory=map(),SecurityLevel=1}
  -- Different private histories do not create any payable event.
  d.ExpHistory.values[1]=role=="H" and 3000 or 240
  s.d=d
  pc.PlayerState=ps
  pc.GetWorld=function()return w end
  ps.GetWorld=pc.GetWorld
  ps.IsA=function(_,c)return c==state end
  pc.IsLocalController=yes
  s.skills={role}
  ps.PlayerGameProgress={PlayerData=d,Skills=s.skills}
  s.x=X.new(function(line)s.logs[#s.logs+1]=line end,function(line)
    assert(#line<=200 and not line:find("DA_") and not line:find("profile"))
    s.out[#s.out+1]=line
    s.tx[#s.tx+1]=line
  end)
  function s:connect()
    self.link=self.link+1
    self.token=self.owner.."."..self.link
    self.x:link(self.role,self.token)
    self.out={}
  end
  s:connect()
  local hooks={}
  RegisterHook=function(n,fn)hooks[n:match(":(.*)$")]=fn;return 1,2 end
  local a,b=X.hook(function()
    if s.online~=false then
      return s.x,s.pc,s.actors,{l2n={},trusted=yes,net=function(_,id)return id end}
    end
  end)
  assert(a and b)
  function s:hint(source,n,key,cap)
    local obj=key and object("DA_Fixture_"..tostring(key))
    if type(key)=="number" then self.actors[obj.id]={pid=tostring(key)} end
    local arg={Source=source,Amount=n,SourceObject=ref(obj),bUseSourceLocation=false}
    if key=="own-pawn" then arg.SourceObject=ref(pc.Pawn)
    elseif key=="other-pawn" then arg.SourceObject=ref(object("BP_FirstPersonCharacter_New_C"))
    elseif type(key)=="table" then arg.SourceObject=ref(nil);arg.bUseSourceLocation=true;arg.SourceLocation=key end
    local notify=cap and hooks.OnPlayerLevelCapExpChanged or hooks.OnPlayerExpChanged
    notify(ref(nil),ref(ps),ref(arg))
  end
  function s:gain(source,n,key,mode)
    local left=n
    while d.Level<50 and left>0 do
      local needed=lib:GetMaxLevelExp(d.Level)-d.exp
      assert(needed>0)
      local take=math.min(needed,left)
      d.exp=d.exp+take
      left=left-take
      if take==needed then d.Level,d.exp=d.Level+1,0 end
    end
    add(d.ExpHistory,source,n-left)
    add(d.LevelCapExpHistory,source,left)
    d.LevelCapExp=d.LevelCapExp+left
    if mode~="hidden" then self:hint(source,n,key,left>0) end
    if mode=="double" then self:hint(source,n,key,left>0) end
  end
  function ps:GainExp(e,...)
    assert(select("#",...)==0 and e.bUseSourceLocation==false and not e.SourceObject
      and e.SourceLocation.X==0 and e.SourceLocation.Y==0 and e.SourceLocation.Z==0)
    assert(e.Amount>0 and e.Amount<=2500 and e.Amount%1==0)
    s.writes[#s.writes+1]=e
    if s.mode=="refuse" then return false end
    if s.mode=="unchanged" then return true end
    s:gain(e.Source,e.Amount,nil,"double")
    if s.mode=="throw" then error("return unavailable") end
    if s.mode=="lost" then d.ExpHistory.refuse=true end
    return s.mode~="false"
  end
  function s:send(other,accept)
    local lines=self.out
    self.out={}
    for _,line in ipairs(lines)do if not accept or accept(self,line) then other.x:receive(line,now) end end
  end
  function s:tick()self.x:tick(now,self.pc,self.world,self.hands)end
  function s:find(kind)
    for _,line in ipairs(self.tx) do if line:sub(1,5)=="x7\t"..kind.."\t" then return line end end
  end
  return s
end
local function play(h,g,seconds,accept)
  for i=1,math.ceil(seconds/.05) do
    now=now+.05
    h:tick();g:tick()
    h:send(g,accept);g:send(h,accept);h:send(g,accept)
  end
end
local function pair(h,g)
  h,g=h or side("H",8,95),g or side("C",11,48)
  play(h,g,.6)
  assert(h.x.peer==g.token and g.x.peer==h.token and not h.x.stopped and not g.x.stopped)
  return h,g
end
local function check(h,g,x,y,nh,ng)
  assert(h.d.exp==x and g.d.exp==y,("expected %d/%d got %d/%d"):format(x,y,h.d.exp,g.d.exp))
  assert(#h.writes==nh and #g.writes==ng,("writes %d/%d"):format(#h.writes,#g.writes))
  for _,s in ipairs({h,g}) do
    assert(s.ps.PlayerGameProgress.PlayerData==s.d and s.ps.PlayerGameProgress.Skills==s.skills and s.skills[1]==s.role)
  end
end

-- Hook noise, duplicate HUD notifications, unrelated and side XP sources.
do
  local h,g=pair()
  h:hint(0,200,"phantom")
  g:hint(4,200,"phantom")
  play(h,g,3)
  assert(not h:find("E") and not g:find("E"))
  h:gain(3,3,nil,"double")
  play(h,g,8)
  check(h,g,98,51,0,1)
  assert(not g:find("E") and h.d.Level==8 and g.d.Level==11 and not next(h.x.pair.out))
  local line=assert(h:find("E"))
  for _=1,10 do g.x:receive(line,now);play(h,g,.4) end
  check(h,g,98,51,0,1)
end
for source=0,9 do
  local h,g=pair()
  g:gain(source,8,nil,"hidden")
  play(h,g,8)
  local allowed=source~=5 and source~=9
  check(h,g,allowed and 103 or 95,56,allowed and 1 or 0,0)
  if allowed then assert(h.writes[1].Source==source and h.writes[1].Amount==8) end
end

-- Both simulations award the same event. Delayed native kills, recycling,
-- distinct concurrent actions and two equal consecutive awards.
for _,source in ipairs({0,1,2,3,4,6,7,8})do
  local h,g=pair()
  h:gain(source,11,42)
  play(h,g,1.1)
  g:gain(source,11,42)
  play(h,g,8)
  check(h,g,106,59,0,0)
  h:gain(source,6,"one")
  g:gain(source,6,"two")
  play(h,g,8)
  check(h,g,118,71,1,1)
end
do
  local h,g=pair()
  h:gain(6,10,nil)
  h:gain(6,10,nil)
  play(h,g,.4)
  g:gain(6,10,nil)
  play(h,g,8)
  check(h,g,115,68,0,1)
end
do
  local h,g=pair()
  h:gain(0,14,55)
  g:gain(0,9,55)
  play(h,g,8)
  check(h,g,109,62,0,1)
  assert(g.writes[1].Amount==5)
  h:gain(0,3,{X=5,Y=10,Z=0})
  g:gain(0,3,{X=800,Y=20,Z=0})
  play(h,g,8)
  check(h,g,115,68,1,2)
end
print("PASS x7 both directions, side XP, independent levels, mirrored native rewards and overlapping actions")

-- The same +2 and +3 can occupy one history sample on the host and
-- different samples on the guest. Repeated HUD callbacks must preserve
-- object identity. A sample without boundaries cannot prove identity.
local function counted(s,pattern)
  local n=0
  for _,line in ipairs(s.logs) do if line:find(pattern,1,true) then n=n+1 end end
  return n
end
for _,source in ipairs({1,6}) do
  for _,mode in ipairs({"visible","hidden","oneHidden","double","oneDouble","allSame","allHiddenSame",
      "distinct","distinctDouble","visibleSingle","oneDoubled","reversed","replay","crossType"}) do
    local h,g=pair()
    local hm=(mode=="hidden" or mode=="oneHidden" or mode=="replay" or mode=="reversed"
      or mode=="allHiddenSame" or mode=="crossType") and "hidden"
      or (mode=="double" or mode=="oneDouble" or mode=="distinctDouble") and "double" or nil
    local gm=(mode=="hidden" or mode=="allHiddenSame") and "hidden"
      or (mode=="double" or mode=="distinctDouble") and "double" or nil
    local a,b=h,g
    if mode=="reversed" then a,b=g,h end
    local distinct=mode=="distinct" or mode=="distinctDouble"
    local other=mode=="crossType" and (source==1 and 6 or 1) or source
    if mode=="visibleSingle" then a:gain(source,5)
    else
      a:gain(source,2,101,mode=="oneDoubled" and "double" or hm)
      a:gain(source,3,102,hm)
    end
    b:gain(other,2,distinct and 201 or 101,gm)
    if mode~="allSame" and mode~="allHiddenSame" then play(h,g,.6) end
    b:gain(other,3,distinct and 202 or 102,gm)
    local function loseAck(_,l)return mode~="replay" or not l:match("^x7\tA\t") end
    play(h,g,9,loseAck)
    if mode=="replay" then
      assert(#h.x.pair.out==1 and #g.x.pair.out==2)
      h:connect();g:connect()
      play(h,g,9)
    end
    assert(not next(h.x.pair.out) and not next(g.x.pair.out))
    if distinct then check(h,g,105,58,2,2)
    elseif mode=="visibleSingle" or mode=="crossType" then check(h,g,105,58,2,1)
    else check(h,g,100,53,0,0) end
    local uncertain=mode=="hidden" or mode=="oneHidden" or mode=="replay" or mode=="reversed"
    for _,s in ipairs({h,g}) do
      assert(counted(s,"xp7 ambiguous history")== (uncertain and 1 or 0),mode)
      assert(not s.x.stopped)
    end
    if uncertain then
      assert(counted(a,"xp7 received ")==2 and counted(b,"xp7 received ")==1)
      assert(counted(a,"xp7 receipt ")==1 and counted(b,"xp7 receipt ")==2)
      assert(counted(a," skip")==4 and counted(b," skip")==4)
      assert(a:find("E"):find("\tu\t",1,true))
      a:gain(source,2,800)
      play(h,g,9)
      assert(h.d.exp==102 and g.d.exp==55 and #b.writes==1 and #a.writes==0)
    end
  end
end

-- The same key appears twice on purpose. Do not collapse two real
-- identical rewards if the full list already equals the verified delta.
do
  local h,g=pair()
  h:gain(1,2,111)
  h:gain(1,2,111)
  play(h,g,8)
  check(h,g,99,52,0,2)
  h:gain(1,2,112,"double")
  h:gain(1,2,113,"double")
  g:gain(1,2,112)
  play(h,g,.6)
  g:gain(1,2,113)
  play(h,g,8)
  check(h,g,103,56,0,2)
end
do
  local h,g=pair(side("H",8,1249),side("C",7,1098))
  h:gain(1,2,101,"hidden")
  h:gain(1,3,102,"hidden")
  g:gain(1,2,101)
  play(h,g,.6)
  g:gain(1,3,102)
  play(h,g,8)
  assert(h.d.Level==9 and g.d.Level==8)
  check(h,g,4,3,0,0)
end
do
  local h,g=pair(side("H",49,15999),side("C",50,0))
  h:gain(6,2,nil,"hidden")
  h:gain(6,3,nil,"hidden")
  g:gain(6,2,nil,"hidden")
  play(h,g,.6)
  g:gain(6,3,nil,"hidden")
  play(h,g,8)
  assert(h.d.Level==50 and g.d.Level==50 and h.d.LevelCapExp==4 and g.d.LevelCapExp==5)
  check(h,g,0,0,0,0)
end
print("PASS x7 split observations, duplicate HUD, different actors and sources, replay and rollover")

-- A nearby +7 can be a shared object, two independent actions, a reward
-- on only one peer, or a different source. None belongs to the +2,+3 fold.
for _,mode in ipairs({"paired","mixed","distinct","side","left","right","sameAmount",
    "different","late","opposite","knownOnly"}) do
  local h,g=pair()
  local a,b=h,g
  if mode=="opposite" then a,b=g,h end
  a:gain(1,2,101,"hidden")
  a:gain(1,3,102,"hidden")
  if mode=="late" then play(h,g,7.5) end
  b:gain(1,2,101)
  play(h,g,.6)
  b:gain(1,mode=="different" and 4 or 3,102)
  play(h,g,.6)
  if mode=="left" then h:gain(1,7,411)
  elseif mode=="right" then g:gain(1,7,411)
  elseif mode=="knownOnly" then h:gain(1,7,411);g:gain(1,7,411,"hidden")
  elseif mode=="sameAmount" then h:gain(1,3,411);g:gain(1,3,411)
  elseif mode=="side" then h:gain(6,7,411);g:gain(6,7,511)
  elseif mode=="distinct" then h:gain(1,7,411);g:gain(1,7,511)
  elseif mode=="mixed" then h:gain(1,7,411,"hidden");g:gain(1,7,411,"hidden")
  elseif mode=="paired" or mode=="opposite" then h:gain(1,7,411);g:gain(1,7,411) end
  play(h,g,10)
  if mode=="late" then check(h,g,105,58,2,1)
  elseif mode=="different" then check(h,g,106,59,2,1)
  elseif mode=="left" then check(h,g,107,60,0,1)
  elseif mode=="right" then check(h,g,107,60,1,0)
  elseif mode=="sameAmount" then check(h,g,103,56,0,0)
  elseif mode=="distinct" or mode=="side" then check(h,g,114,67,1,1)
  else check(h,g,107,60,0,0) end
  local ambiguous=mode~="late" and mode~="different"
  for _,s in ipairs({h,g}) do
    assert(counted(s,"xp7 ambiguous history")== (ambiguous and 1 or 0),mode)
    assert(not s.x.stopped and not next(s.x.pair.out))
  end
end

-- A cap crossing can present one object with two components while the
-- other peer sees a single reward. Both histories must agree with +5.
for _,mode in ipairs({"single","equal","different","distinct","delayed","reverse"}) do
  local h,g=pair(side("H",49,15999),side("C",8,95))
  if mode=="reverse" then g:gain(6,5,101);play(h,g,.6) end
  h:gain(6,5,101,"hidden")
  h:hint(6,1,101,false)
  h:hint(6,4,101,true)
  if mode=="delayed" then play(h,g,.6) end
  if mode=="single" or mode=="delayed" then g:gain(6,5,101)
  elseif mode~="reverse" then
    local first=mode=="equal" and 1 or 2
    g:gain(6,first,mode=="distinct" and 201 or 101)
    play(h,g,.6)
    g:gain(6,5-first,mode=="distinct" and 202 or 101)
  end
  play(h,g,11)
  local n=mode=="distinct" and 10 or 5
  local writes=mode=="distinct" and 2 or 0
  assert(h.d.Level==50 and g.d.Level==8 and h.d.LevelCapExp==n-1)
  check(h,g,0,95+n,writes,writes)
  assert(not next(h.x.pair.out) and not next(g.x.pair.out))
end

-- A partial payment with one identified actor is still a single event.
for _,reverse in ipairs({true,false}) do
  local h,g=pair()
  h:gain(0,reverse and 9 or 14,88)
  play(h,g,5.35)
  g:gain(0,reverse and 14 or 9,88)
  play(h,g,9)
  check(h,g,109,62,reverse and 1 or 0,reverse and 0 or 1)
  assert(not h.x.stopped and not g.x.stopped)
end
print("PASS x7 adjacent events, source isolation, cap notifications and partial claims")

-- Each of four gaps can split a five-point native reward. Exercise all
-- 16x16 partitions with and without the original object on either peer.
do
  local function amounts(mask)
    local rows,n={},0
    for i=1,5 do
      n=n+1
      if i==5 or mask & (1<<(i-1))~=0 then rows[#rows+1]=n;n=0 end
    end
    return rows
  end
  local runs=0
  for _,mode in ipairs({"hidden","host","guest","object","stagger"}) do
    for m=0,15 do
      for n=0,15 do
        local h,g=pair()
        local a,b=amounts(m),amounts(n)
        local hm=(mode=="hidden" or mode=="host") and "hidden" or nil
        local gm=(mode=="hidden" or mode=="guest") and "hidden" or nil
        local oneKey=mode=="object" or mode=="stagger"
        for i=1,math.max(#a,#b) do
          local k=oneKey and 101 or 100+i
          if a[i] then h:gain(1,a[i],k,hm) end
          if mode=="stagger" then play(h,g,.3) end
          if b[i] then g:gain(1,b[i],k,gm) end
          play(h,g,.3)
        end
        play(h,g,9)
        check(h,g,100,53,0,0)
        assert(not next(h.x.pair.out) and not next(g.x.pair.out))
        runs=runs+1
      end
    end
  end
  assert(runs==1280)
end
print("PASS x7 all five-point partitions, hidden HUD and crossed partial claims, 1280 cases")

-- One extra whole reward can belong to either player. Its amount may
-- coincide with one of the native components. Preserve the full excess.
do
  local runs=0
  for _,source in ipairs({1,6}) do
    for _,flip in ipairs({false,true}) do
      for _,sameSide in ipairs({false,true}) do
        for extra=1,7 do
          for pos=1,3 do
            local h,g=pair()
            local a,b=h,g
            if flip then a,b=g,h end
            a:gain(source,5,101,"hidden")
            local rows={2,3}
            table.insert(rows,pos,extra)
            for j,n in ipairs(rows) do
              if j==pos and sameSide then play(h,g,.25);a:gain(source,n,200+j)
              else b:gain(source,n,200+j) end
              play(h,g,.6)
            end
            play(h,g,12)
            assert(h.d.exp==100+extra and g.d.exp==53+extra)
            assert(not next(h.x.pair.out) and not next(g.x.pair.out))
            assert(not h.x.stopped and not g.x.stopped)
            runs=runs+1
          end
        end
      end
    end
  end
  assert(runs==168)
end
-- A known match must not turn into an unrelated "extra" just because
-- its amount equals the difference. Two other rewards remain payable.
do
  local h,g=pair()
  h:gain(1,5,101,"hidden")
  play(h,g,.3)
  h:gain(1,2,303)
  g:gain(1,2,303)
  play(h,g,.4)
  g:gain(1,3,404)
  play(h,g,12)
  check(h,g,105,58,1,1)
end
print("PASS x7 mirrored series plus one extra reward on either peer, 168 orders and exact-key control")

-- A correct-looking event without a backing offer cannot reach GainExp.
do
  local h,g=pair()
  local q=h:find("Q")
  assert(q:match("\tb3$"))
  assert(not g.x:receive(q:gsub("\tb3$",""),now))
  assert(not g.x:receive(q:gsub("\tb3$","\tb2"),now))
  local fake=table.concat({"x7","E","H",h.token,g.token,1,3,3,"-",0,0,g.link.."."..h.link},"\t")
  assert(g.x:receive(fake,now))
  play(h,g,43)
  assert(counted(g,"xp7 bilateral timeout")==1 and counted(g,"xp7 bilateral unsupported peer")==1)
  assert(not next(g.x.pair.inbox))
  check(h,g,95,48,0,0)
end
-- Corrupt snapshots, wrong checksums and stale approvals cannot replace
-- a fresh two-sided check. Reconnect and pay exactly once.
do
  local h,g=pair()
  h:gain(6,4,88)
  local v,w
  play(h,g,8,function(_,l)
    if l:match("^x7\tV\t") then v=l end
    if l:match("^x7\tW\t") then w=l;return false end
    return true
  end)
  check(h,g,99,48,0,0)
  assert(v and w and not h.x:receive(v.."\t",now))
  assert(not h.x:receive(v:gsub("0%.0000000000000000","0.0000000000000001"),now))
  assert(not h.x:receive(v:gsub("1%.0000000000000001","1.0000000000000003"),now))
  assert(not g.x:receive(w:gsub("allow$","unknown"),now))
  assert(not g.x:receive(w:gsub("\tv[%da-f]+\t","\tv0000\t"),now))
  h:connect();g:connect()
  play(h,g,1)
  assert(not g.x:receive(w,now) and not h.x:receive(v,now))
  play(h,g,9)
  check(h,g,99,52,0,1)
  assert(not g.x:receive(assert(h:find("W")),now))
  assert(not next(h.x.pair.out))
end
print("PASS x7 version gate, bilateral validation, unbacked and stale messages")

-- With concurrent independent income neither side may pay unilaterally
-- while one entire direction of E, V or W is missing. A lost witness Y
-- can be replaced by the normal receipt. An absent receipt never reopens it.
for _,op in ipairs({"E","V","W","Y","A"}) do
  for _,flip in ipairs({false,true}) do
    for _,lag in ipairs({0,1,4}) do
      local h,g=pair()
      local a,b=h,g
      if flip then a,b=g,h end
      local function block(s,line)
        return s~=a or not line:match("^x7\t"..op.."\t")
      end
      a:gain(1,2,101)
      if lag>0 then play(h,g,lag,block) end
      b:gain(1,2,202)
      play(h,g,48,block)
      if op=="Y" or op=="A" then check(h,g,99,52,1,1)
      else check(h,g,97,50,0,0) end
      assert(not next(h.x.pair.out) and not next(g.x.pair.out))
      assert(not next(h.x.pair.inbox) and not next(g.x.pair.inbox))
    end
  end
end
print("PASS x7 30 unilateral loss cases, bilateral timeout or receipt recovery")

-- The maximum burst must transmit every ID, including bit 63. Repeated
-- packets must not indefinitely displace a missing final offer.
do
  local h,g=pair()
  for i=1,64 do h:gain(1,2,200+i);g:gain(1,2,300+i) end
  local dropped={}
  play(h,g,25,function(s,line)
    local id=tonumber(line:match("^x7\tE\t[HC]\t[^\t]+\t[^\t]+\t(%d+)\t"))
    if s==h and (id==1 or id==50 or id==64) and not dropped[id] then
      dropped[id]=true;return false
    end
    return true
  end)
  assert(dropped[1] and dropped[50] and dropped[64])
  check(h,g,351,304,64,64)
  assert(not next(h.x.pair.out) and not next(g.x.pair.out))
end
print("PASS x7 64 concurrent rewards on each side, missing first, middle and last offers")

-- A witness can be piggybacked on W if direct Y and A are both missing.
for _,flip in ipairs({false,true}) do
  for _,lag in ipairs({0,1,4}) do
    local h,g=pair()
    local a,b=h,g
    if flip then a,b=g,h end
    local echoed=false
    local function block(s,line)
      if s==a and line:match("^x7\tW\t") and select(2,line:gsub("\t",""))==10 then echoed=true end
      return s~=a or not line:match("^x7\t[YA]\t")
    end
    a:gain(1,2,101)
    if lag>0 then play(h,g,lag,block) end
    b:gain(1,2,202)
    play(h,g,48,block)
    check(h,g,99,52,1,1)
    assert(echoed and not next(h.x.pair.out) and not next(g.x.pair.out))
  end
end
print("PASS x7 checked witness echo after joint Y and A loss")

-- A new offer observed before either permission was issued may close a
-- previously incomplete series. Do not reopen the settled late control.
for _,lag in ipairs({5.2,5.7,6.1,6.3,6.4,6.5,6.6}) do
  for phase=0,2 do
    local h,g=pair()
    for i=1,phase do play(h,g,.05) end
    h:gain(1,5,101,"hidden")
    g:gain(1,2,201,"hidden")
    play(h,g,lag)
    g:gain(1,3,202,"hidden")
    play(h,g,12)
    check(h,g,100,53,0,0)
  end
end
for _,op in ipairs({"Y","A","YA"}) do
  local h,g=pair()
  local function lose(s,line)
    local code=line:match("^x7\t([YA])\t")
    return s~=g or not code or not op:find(code,1,true)
  end
  h:gain(1,5,101,"hidden")
  play(h,g,7.5,lose)
  g:gain(1,2,201)
  play(h,g,.6,lose)
  g:gain(1,3,202)
  play(h,g,20,lose)
  check(h,g,105,58,2,1)
end

-- Two extra rewards can surround or separate the two shared components.
-- Test all permutations on both owners, each direction and both sources.
do
  local runs=0
  for _,source in ipairs({1,6}) do
    for _,flip in ipairs({false,true}) do
      for _,sameSide in ipairs({false,true}) do
        for first=1,4 do
          for second=1,4 do
            if first~=second then
              local h,g=pair()
              local a,b=h,g
              if flip then a,b=g,h end
              a:gain(source,5,101,"hidden")
              play(h,g,.35)
              for j=1,4 do
                local n=j==first and 2 or j==second and 3 or 4
                if sameSide and n==4 then a:gain(source,n,200+j)
                else b:gain(source,n,200+j) end
                play(h,g,.4)
              end
              play(h,g,15)
              assert(h.d.exp==108 and g.d.exp==61)
              assert(not next(h.x.pair.out) and not next(g.x.pair.out))
              if sameSide then assert(#a.writes==0 and #b.writes==2)
              else
                assert(#a.writes==2 and #b.writes==0)
                if math.abs(first-second)>1 then
                  assert(counted(a,"xp7 ambiguous components")==1 and counted(b,"xp7 ambiguous components")==1)
                end
              end
              runs=runs+1
            end
          end
        end
      end
    end
  end
  assert(runs==96)
end
do
  -- The same amounts with a known distinct object on both peers are
  -- independent income. No matching on a convenient sum is permitted.
  local h,g=pair()
  h:gain(1,5,101)
  for j,n in ipairs({2,4,3,4}) do g:gain(1,n,200+j);play(h,g,.4) end
  play(h,g,15)
  check(h,g,113,66,4,1)
  assert(counted(h,"xp7 ambiguous")==0 and counted(g,"xp7 ambiguous")==0)
end
print("PASS x7 overlap through verification and 96 multiple-reward orderings")

-- Both worlds stay loaded. The host and guest deliberately start with
-- different link serials. A retransmitted pre-gap offer can be covered
-- by income from the gap, never by a post-reconnect local action.
do
  local runs=0
  local function exercise(reset)
    for _,firstRole in ipairs({"H","C"}) do
      for _,lost in ipairs({true,false}) do
        for _,delay in ipairs(reset=="both" and {8,20,30} or {.2,2.7,4,6,8,20,30}) do
          for resets=1,2 do
            for _,mode in ipairs({"split","equal","anonymous","hidden","distinct","gap","before","solo"}) do
              local h,g=side("H",50,0),side("C",50,0)
              h:connect();h:connect()
              h,g=pair(h,g)
              local a,b=h,g
              if firstRole=="C" then a,b=g,h end
              a:gain(1,5,101,mode=="distinct" and "double" or "hidden")
              if mode=="before" then b:gain(1,5,101) end
              play(h,g,.5,function(s,line)return not (lost and s==a and line:match("^x7\tE\t")) end)
              now=now+delay
              if mode=="gap" then b:gain(1,5,101) end
              for k=1,resets do
                if reset~="C" then h:connect() end
                if reset~="H" then g:connect() end
              end
              play(h,g,reset=="both" and .6 or 2.5)
              assert(h.x.peer==g.token and g.x.peer==h.token)
              local total=10
              if mode=="split" then b:gain(1,2,201);play(h,g,.35);b:gain(1,3,202)
              elseif mode=="gap" or mode=="before" or mode=="solo" then total=5
              elseif mode=="hidden" then b:gain(1,5,201,"hidden")
              elseif mode=="anonymous" then b:gain(1,5)
              else b:gain(1,5,201) end
              play(h,g,44)
              assert(h.d.LevelCapExp==total and g.d.LevelCapExp==total,mode.." "..firstRole.." "..delay)
              assert(not h.x.stopped and not g.x.stopped)
              assert(not next(h.x.pair.out) and not next(g.x.pair.out))
              runs=runs+1
            end
          end
        end
      end
    end
  end
  exercise("both")
  assert(runs==192)
  exercise("H")
  exercise("C")
  assert(runs==1088)
end
print("PASS x7 pre-gap retry cannot hide new local income, 1088 unilateral and bilateral link cases")

-- world_sync delivers packets before the XP tick. With the first Q
-- arriving before the receiver's first read, a lost Q or R must not
-- turn one mirrored award into a remote top-up during the handshake.
do
  local runs=0
  local function exercise(reconnect,reverse,lost,delay,kind)
    local h,g=side("H",50,0),side("C",50,0)
    h:connect();h:connect()
    if reconnect then
      h,g=pair(h,g)
      now=now+2.7
      h:connect();g:connect()
    end
    local first,second=reverse and g or h,reverse and h or g
    local dropped=false
    local function deliver(s,line)
      local op=line:match("^x7\t([QR])\t")
      if not dropped and op and s.role..op==lost then dropped=true;return false end
      return true
    end
    local function advance(seconds)
      for _=1,math.ceil(seconds/.05) do
        now=now+.05
        second:send(first,deliver);first:tick()
        first:send(second,deliver);second:tick()
      end
    end
    advance(delay)
    local mirror=kind=="same" or kind=="hidden"
    local source=mirror and 4 or 1
    local mode=kind=="hidden" and "hidden" or "double"
    h:gain(source,5,101,mode)
    if kind~="solo" then g:gain(kind=="types" and 6 or source,5,mirror and 101 or 202,mode) end
    advance(11)
    local ready=delay>=.25
    local two=ready and not mirror and kind~="solo"
    local hx=two and 10 or 5
    local gx=kind=="solo" and not ready and 0 or hx
    assert(h.d.LevelCapExp==hx and g.d.LevelCapExp==gx,kind.." "..lost.." "..delay)
    assert(#h.writes==(two and 1 or 0) and #g.writes==(ready and not mirror and 1 or 0))
    assert(h.x.peer==g.token and g.x.peer==h.token and not h.x.stopped and not g.x.stopped)
    if not ready then
      assert(not h:find("E") and not g:find("E"))
      assert(counted(h,"xp7 boundary local")==1)
      assert(counted(g,"xp7 boundary local")==(kind=="solo" and 0 or 1))
    end
    if lost~="" then assert(dropped) end
    runs=runs+1
  end
  for _,warm in ipairs({false,true}) do
    for _,reverse in ipairs({false,true}) do
      for _,lost in ipairs({"","HQ","CQ","HR","CR"}) do
        for _,delay in ipairs({.05,.15,.25,.35,.75,1.2}) do
          for _,kind in ipairs({"same","hidden","distinct","solo","types"}) do
            exercise(warm,reverse,lost,delay,kind)
          end
        end
      end
    end
  end
  assert(runs==600)
end
print("PASS x7 receive before tick, join and rejoin, Q/R loss, 600 mirrored and independent cases")

-- A pre-tick challenge is inert until we actually read the local player.
-- Neither a stale Q nor an R for another world can change a live pair.
do
  local h,g=side("H",50,0),side("C",50,0)
  h:tick()
  local q=assert(h:find("Q"))
  assert(not g.x:receive(q:gsub("\tb3$","\tb2"),now) and not g.x.early)
  assert(not g.x:receive(q,now) and not g:find("R"))
  g:tick()
  assert(g:find("R") and not g.x.peer and not g.x.active)
  h:send(g);g:send(h);h:send(g)
  play(h,g,.5)
  assert(g.x.active and h.x.active)
  h:connect();g:connect()
  play(h,g,.5)
  assert(g.x.active and h.x.active and not g.x:receive(q,now))
  local other=side("H",50,0)
  play(h,g,2.2,function(_,line)return not line:match("^x7\tR\t")end)
  local p=g.x.pair
  local foreign=table.concat({"x7","R","H",other.token,g.token,g.x.probe,"b3"},"\t")
  assert(g.x.ask and not g.x:receive(foreign,now))
  assert(g.x.pair==p and g.x.active and g.x.peer==h.token)
  local first=side("C",50,0)
  assert(not first.x:receive(q,now))
  now=now+1
  first:tick()
  assert(not first:find("R"))
  local broken=side("C",50,0)
  assert(not broken.x:receive(q,now))
  broken.d.ExpHistory.refuse=true
  broken:tick()
  assert(broken.x.stopped and not broken:find("R") and not broken:find("Q"))
end

-- R before Q must not replace the pending pair. The old accumulated
-- amount is never eligible for publication after the new handshake.
do
  local h,g=pair(side("H",50,0),side("C",50,0))
  local p=g.x.pair
  h:connect();g:connect()
  g:gain(1,11,77)
  g:tick()
  local other=side("H",50,0)
  local foreign=table.concat({"x7","R","H",other.token,g.token,g.x.probe,"b3"},"\t")
  assert(g.x:receive(foreign,now) and g.x.pair==p and not g.x.peer)
  play(h,g,2)
  assert(g.x.peer==h.token and h.x.peer==g.token and g.x.pair==p)
  assert(not g:find("E") and not h:find("E"))
  h:gain(1,11,77)
  play(h,g,10)
  assert(h.d.LevelCapExp==11 and g.d.LevelCapExp==22)
  assert(#h.writes==0 and #g.writes==1)
end
print("PASS x7 guarded early Q, stale and foreign R, isolated gap income")

do
  for _,mode in ipairs({"same","hidden","distinct"}) do
    local h,g=pair(side("H",50,0),side("C",50,0))
    h:connect();g:connect()
    local function block(s,line)return not (s==h and line:match("^x7\tR\t"))end
    play(h,g,.5,block)
    assert(h.x.active and not g.x.active)
    h:gain(4,5,101)
    g:gain(4,5,mode=="distinct" and 202 or 101,mode)
    play(h,g,1,block)
    assert(not g.x.active and not g:find("E") and counted(g,"xp7 boundary local")==1)
    play(h,g,12)
    assert(h.d.LevelCapExp==5 and g.d.LevelCapExp==(mode=="distinct" and 10 or 5))
    assert(counted(g,"xp7 boundary matched")== (mode=="same" and 1 or 0))
    assert(counted(g,"xp7 boundary ambiguous")== (mode=="hidden" and 1 or 0))
    assert(not g:find("E") and #g.writes==(mode=="distinct" and 1 or 0))
    assert(not next(h.x.pair.out) and not next(g.x.pair.out))
  end
end
print("PASS x7 prolonged one-sided R loss, boundary match, explicit ambiguity and distinct award")

-- The real paired water-cable logs show the local hand job ending 0.10
-- and 0.21 s before two otherwise anonymous Loot +2 notifications.
local function handJobs(h,g,both)
  h.hands={at=now,weight=1000}
  if both then g.hands={at=now,weight=1000} end
  play(h,g,.4)
  g.hands=nil
  play(h,g,.1)
  h.hands=nil
  play(h,g,.15)
end
-- Track requests for local observations independently of the logger's
-- once-per-window queue. No other side can provide a baseline or a tail.
do
  local d=require("coop_diag")
  local function watch(s)
    local run=s.tick
    s.rows={}
    s.tick=function(self)
      local keep=d.balance
      d.balance=function(...)self.rows[#self.rows+1]=table.concat({...},",")end
      run(self)
      d.balance=keep
    end
    return s
  end
  local function expect(s,expected)
    local actual=table.concat(s.rows,"/")
    assert(actual==expected,actual.." vs "..expected)
  end
  local initial,done="8,95,0","8,95,0/8,95,0,8,99,0"
  local h,g=pair(watch(side("H")),watch(side("C")))
  handJobs(h,g,true)
  h:gain(1,2,"own-pawn","double");g:gain(1,2,"own-pawn","double")
  play(h,g,4)
  expect(h,initial);expect(g,initial) -- the two incoming grants are still waiting
  play(h,g,12)
  expect(h,done);expect(g,done);check(h,g,99,99,1,1)
  h:connect();g:connect()
  h:gain(9,7,nil,"hidden")
  play(h,g,2)
  expect(h,done.."/8,106,0");expect(g,done.."/8,99,0")
  h,g=pair(watch(side("H",8,1249)),watch(side("C",49,15999)))
  h:gain(1,2,nil,"hidden")
  play(h,g,10)
  expect(h,"8,1249,0/8,1249,0,9,1,0")
  expect(g,"49,15999,0/49,15999,0,50,0,1")
  g.d.LevelCapExp=0
  play(h,g,2)
  expect(g,"49,15999,0/49,15999,0,50,0,1/49,15999,0,50,0,0")
  assert(not g:find("E"))
  h,g=pair(watch(side("H")),side("C"))
  h:gain(9,2,nil,"hidden");play(h,g,.25)
  now=now+3;play(h,g,.2);expect(h,initial)
  h.pc.PlayerState=nil;play(h,g,.5);h.pc.PlayerState=h.ps
  play(h,g,.25);expect(h,initial)
  play(h,g,2);expect(h,initial.."/8,95,0,8,97,0");assert(not h:find("E"))
  local restart=watch(side("H"))
  restart:tick();expect(restart,"")
  restart.d.ExpHistory.refuse=true;now=now+.2;restart:tick()
  expect(restart,"");assert(restart.x.stopped)
  for _,bad in ipairs({"refuse","unchanged","false","throw","lost"})do
    h,g=pair(watch(side("H")),side("C"))
    h.mode=bad;g:gain(3,5);play(h,g,10)
    expect(h,initial);assert(h.x.stopped and #h.writes==1)
  end
  for _,bad in ipairs({"history","level","points","bank","actor"})do
    h,g=pair(watch(side("H")),side("C"))
    if bad=="history" then h.d.exp=h.d.exp+1
    elseif bad=="level" then h.d.Level=51
    elseif bad=="points" then h.d.exp=2^31
    elseif bad=="bank" then h.d.LevelCapExp=-1
    else h.ps.id=h.ps.id+100000 end
    play(h,g,2);expect(h,initial);assert(h.x.stopped)
  end
  local saved=d.balance
  d.balance=nil
  h,g=pair(side("H"),side("C"))
  g:gain(1,2,nil,"hidden");play(h,g,10)
  check(h,g,97,97,1,0)
  d.balance=saved
end
print("PASS x7 local snapshots, quiet interval, cap, reconnect, stall, invalid history and uncertain grants")
do
  local h,g=pair(side("H",8,95),side("C",8,95))
  local d=require("coop_diag")
  local saves=d.event
  local phases={}
  d.event=function(group,op,value,...)
    if group=="xp" and op=="hand_fx" then phases[#phases+1]=value end
    return saves(group,op,value,...)
  end
  handJobs(h,g,false)
  play(h,g,1)
  assert(table.concat(phases,",")=="1,2")
  assert(#h.writes==0 and #g.writes==0 and not h:find("E") and not g:find("E"))
  h.hands={at=now}
  h:tick()
  now=now+1.2
  h.hands=nil
  h:tick()
  assert(table.concat(phases,",")=="1,2,1,3")
  d.event=saves
end
for _,scenario in ipairs({"both","lost","one","none","other","late","busy","kill","anonymous","second"})do
  local h,g=pair(side("H",8,95),side("C",8,95))
  if scenario~="none" then handJobs(h,g,scenario~="one") end
  if scenario=="late" then play(h,g,1) end
  if scenario=="busy" then h.hands,g.hands={at=now},{at=now};play(h,g,.2) end
  local source=scenario=="kill" and 0 or 1
  local key=scenario=="other" and "other-pawn" or "own-pawn"
  if scenario=="anonymous" then key=nil end
  g:gain(source,2,key,"double")
  h:gain(source,2,key,"double")
  local lost=scenario=="lost" and 2 or 0
  play(h,g,12,function(from,line)
    if from==h and lost>0 and line:match("^x7\tE\t") then lost=lost-1;return false end
    return true
  end)
  local independent=scenario=="both" or scenario=="lost" or scenario=="second"
  local total,n=independent and 99 or 97,independent and 1 or 0
  check(h,g,total,total,n,n)
  if scenario=="second" then
    assert(h:find("E")~=g:find("E"))
    for i=1,4 do h.x:receive(g:find("E"),now);g.x:receive(h:find("E"),now) end
    h:gain(1,2,"own-pawn")
    g:gain(1,2,"own-pawn")
    play(h,g,8)
    check(h,g,101,101,1,1)
  end
end
do
  local h,g=pair(side("H",8,95),side("C",8,95))
  g:gain(3,1154,nil,"double")
  play(h,g,12)
  check(h,g,1249,1249,1,0)
  g.hands={at=now,weight=1000}
  play(h,g,.5)
  g.hands=nil
  play(h,g,.2)
  g:gain(1,2,"own-pawn")
  play(h,g,10)
  assert(h.d.Level==9 and g.d.Level==9)
  check(h,g,1,1,2,0)
  handJobs(h,g,true)
  g:gain(1,2,"own-pawn")
  h:gain(1,2,"own-pawn")
  play(h,g,10)
  check(h,g,5,5,3,1)
end
print("PASS x7 independent local hand rewards, ordinary mirrored controls and 95 + 1154 + 2 rollover")

-- Two local recipes and one ordinary mirrored loot action in the same
-- observation are three events. Verify both orders on each side.
for _,order in ipairs({"hand","loot","opposite","reverse"}) do
  local h,g=pair(side("H",8,95),side("C",8,95))
  handJobs(h,g,true)
  local function both(s,first)
    if first then s:gain(1,2,"own-pawn") end
    s:gain(1,2)
    if not first then s:gain(1,2,"own-pawn") end
  end
  both(h,order=="hand" or order=="opposite")
  both(g,order=="hand" or order=="reverse")
  play(h,g,10)
  check(h,g,101,101,1,1)
end
do
  local h,g=pair(side("H",8,95),side("C",8,95))
  handJobs(h,g,false)
  h:gain(1,2,"own-pawn")
  g:gain(1,2,333)
  play(h,g,9)
  check(h,g,97,97,0,0)
end
print("PASS x7 two hand jobs plus one mirrored loot, independent of order")

-- Partial, duplicated and replayed deliveries across reconnects and worlds.
for _,stage in ipairs({"offer","accepted","receipt"}) do
  local h,g=pair()
  h:gain(3,3)
  local function block(_,line)
    return not (line:match("^x7\tA\t") or stage=="offer" and line:match("^x7\tE\t"))
  end
  play(h,g,stage=="receipt" and 7 or .6,block)
  assert(#h.x.pair.out==1)
  local old=assert(h:find("E"))
  h:connect();g:connect()
  assert(not g.x:receive(old,now))
  play(h,g,8)
  check(h,g,98,51,0,1)
  assert(not g.x:receive(old,now) and not next(h.x.pair.out))
  h:connect()
  local new=side("C",7,101)
  play(h,new,5)
  assert(not new.x:receive(old,now) and not new:find("E"))
  check(h,new,98,101,0,0)
end
do
  local h,g=pair()
  h:gain(1,5)
  play(h,g,.5,function(_,line)return not line:match("^x7\tE\t")end)
  h:connect()
  local other=side("C",1,10)
  play(h,other,6)
  check(h,other,100,10,0,0)
end
do
  local h,g=pair()
  h:gain(3,3)
  h:gain(6,6)
  local queue={}
  play(h,g,.6,function(_,line)
    if line:match("^x7\tE\t") then queue[#queue+1]=line;return false end
    return true
  end)
  assert(#queue==2)
  assert(g.x:receive(queue[2],now) and g.x:receive(queue[1],now))
  assert(g.x:receive(queue[2],now))
  play(h,g,8)
  check(h,g,104,57,0,2)
end
do
  local h,g=pair()
  local saved
  local function lose(_,line)
    if not saved and line:match("^x7\tE\t") then saved=line;return false end
    return true
  end
  g:gain(6,3,3)
  play(h,g,9,lose)
  assert(saved and not next(g.x.pair.out))
  check(h,g,98,51,1,0)
end
-- Reconnect to the original peer after an intervening session. Lost
-- receipts cannot reopen a paid ID or reset the outbound sequence.
do
  local h,g=pair()
  h:gain(3,3)
  g:gain(6,5)
  play(h,g,7,function(_,line)return not line:match("^x7\tA\t") end)
  check(h,g,103,56,1,1)
  local other=side("H")
  g:connect();play(other,g,1)
  assert(not other:find("E") and #other.writes==0 and #g.x.pair.out==0)
  h:connect();g:connect();play(h,g,8)
  check(h,g,103,56,1,1)
  h:gain(3,3)
  g:gain(6,5)
  play(h,g,8)
  check(h,g,111,64,2,2)
end
for _,lost in ipairs({true,false}) do
  local h,g=pair()
  h:gain(3,3)
  play(h,g,1,function(_,line)return not lost or not line:match("^x7\tE\t") end)
  h:connect();g:connect()
  g:gain(3,3)
  play(h,g,8)
  check(h,g,98,51,0,0)
  assert(not g:find("E"))
  h:gain(3,3)
  play(h,g,8)
  check(h,g,101,54,0,1)
end
do
  local h,g=pair()
  h:connect();g:connect()
  g:gain(3,3)
  play(h,g,.9)
  check(h,g,95,51,0,0)
  h:gain(3,3)
  play(h,g,8)
  check(h,g,98,54,0,1)
  assert(not g:find("E"))
end
print("PASS x7 loss, repeats, reordering, lost receipt, offline gains, reconnect and returning peer")

-- A separate native reward triggered inside a verified call is preserved.
for _,both in ipairs({true,false}) do
  local h,g=pair()
  local gain=g.ps.GainExp
  g.ps.GainExp=function(self,e)
    local ok=gain(self,e)
    if e.Source==0 then g:gain(4,7) end
    return ok
  end
  h:gain(0,3)
  if both then h:gain(4,7) end
  play(h,g,16)
  check(h,g,105,58,both and 0 or 1,1)
  assert(not next(h.x.pair.out) and not next(g.x.pair.out))
end

-- A rollover is checked against the threshold, not the difference in the
-- displayed within-level counter. Cap spending is strictly local.
do
  local h,g=pair(side("H",8,1249),side("C",7,1098))
  h:gain(0,7)
  play(h,g,8)
  check(h,g,6,5,0,1)
  assert(h.d.Level==9 and g.d.Level==8 and not h.x.stopped and not g.x.stopped)
end
do
  local h,g=pair(side("H",49,15999),side("C",50,0))
  h:gain(0,4)
  play(h,g,8)
  check(h,g,0,0,0,1)
  assert(h.d.Level==50 and g.d.Level==50 and h.d.LevelCapExp==3 and g.d.LevelCapExp==4)
  g.d.LevelCapExp=1
  play(h,g,1)
  g:gain(6,8)
  play(h,g,8)
  assert(h.d.LevelCapExp==11 and g.d.LevelCapExp==9)
  check(h,g,0,0,1,1)
end
do
  local h,g=pair(side("H",1,1),side("C",1,0))
  g:gain(4,2500)
  play(h,g,8)
  check(h,g,1,0,1,0)
  assert(h.d.Level==6 and g.d.Level==6)
end
do
  local g=side("C",11,48)
  g.d.ExpHistory.values[3]=2147483646
  local h=pair(nil,g)
  h:gain(3,3)
  play(h,g,8)
  check(h,g,98,48,0,0)
end
print("PASS x7 level crossings, level cap history, spending and int32 overflow guards")

-- Refuse a second attempt even when a native call throws after committing.
for _,mode in ipairs({"throw","lost","unchanged","false","refuse"}) do
  local h,g=pair()
  g.mode=mode
  h:gain(3,7)
  play(h,g,8)
  assert(g.x.stopped and #g.writes==1)
  g.x:receive(assert(h:find("E")),now)
  h:connect();g:connect()
  play(h,g,8)
  assert(#g.writes==1 and not g:find("E"))
end
for _,mode in ipairs({"state","controller","world","local","unreadable","wrong level","corrupt"}) do
  local h,g=pair()
  h:gain(0,3,9)
  play(h,g,.7)
  if mode=="state" then g.ps.id=123456
  elseif mode=="controller" then g.pc.id=123456
  elseif mode=="world" then g.world.id=123456
  elseif mode=="local" then g.pc.IsLocalController=no
  elseif mode=="unreadable" then g.d.ExpHistory.refuse=true
  elseif mode=="wrong level" then g.d.Level=51
  else g.d.ExpHistory.values[1]=-1 end
  play(h,g,8)
  assert(#g.writes==0 and not g:find("E"))
end
do
  local old=types[0]
  types[0]="Other"
  local h=side("H")
  h:tick()
  assert(h.x.stopped and not next(h.out))
  types[0]=old
end
print("PASS x7 native uncertainty, wrong owner, bad history and API mismatch")

-- Invalid envelopes cannot invent a source, owner, quantity or operation.
do
  local h,g=pair()
  local f={"x7","E","H",h.token,g.token,1,3,3,"-",0,0,g.link.."."..h.link}
  local bad={
    {"x","X7"},{"P","Q","A"},{"C","X"},{g.token,"-","9-9-9.1"},{h.token,"-","1-2-3.1"},
    {"0","-1","1.0","1e2","65","2147483648"},{"9","5","-1","03","999","0.1"},
    {"0","1e2","-1","3.0","nan","00","2501","2147483648"},
    {"o","00","a\0","x0000000000000000","../somepath","a00000000000000000"},
    {"40001","-1","00","?"},{"-1","00","1","2147483648","-"},
    {"0","00","-1","2","2147483648","?","1","1.0","0.1","01.1","1.01","1.2","2.1","1.1.1","1.2147483648"}}
  local line=table.concat(f,"\t")
  for i,values in ipairs(bad)do
    for _,v in ipairs(values)do
      local test={table.unpack(f)}
      test[i]=v
      assert(not g.x:receive(table.concat(test,"\t"),now),i.." accepted "..v)
    end
  end
  assert(not g.x:receive(line.."\t",now) and not g.x:receive(line.."\n",now))
  assert(not g.x:receive(("x"):rep(201),now) and not g.x:receive({},now))
  assert(not next(g.x.pair.inbox))
  -- A valid wire shape alone cannot authorize a grant. The sender must
  -- actually have observed and published an offer with these fields.
  h:gain(3,3)
  play(h,g,.3,function(_,l)return not l:match("^x7\tE\t")end)
  assert(h:find("E"))
  assert(g.x:receive(line,now))
  f[8]=4
  assert(not g.x:receive(table.concat(f,"\t"),now))
  play(h,g,8)
  check(h,g,98,51,0,1)
end
print("PASS x7 strict envelopes and conflicting duplicates")

-- Once more than a full receive window has passed, a valid old offer
-- still cannot displace a new entry or cause another native call.
do
  local h,g=pair()
  for i=1,3 do
    for j=1,48 do h:gain(0,2,i*100+j) end
    play(h,g,17)
    assert(#g.writes==48*i and not next(h.x.pair.out))
  end
  assert(not g.x:receive(assert(h:find("E")),now))
  play(h,g,8)
  check(h,g,383,336,0,144)
end
print("PASS x7 bounded replay window beyond 128 offers")

-- Three simultaneous maximum rewards exceed the 10-second rolling limit.
-- Preserve the last one while waiting. A retry is not a new entitlement.
do
  local h,g=pair()
  for i=1,3 do h:gain(4,2500,i) end
  play(h,g,8)
  assert(#g.writes==2 and #h.x.pair.out==1 and #g.x.pair.inbox==1)
  play(h,g,10)
  assert(#g.writes==3 and #h.x.pair.out==0 and not h.x.stopped and not g.x.stopped)
  assert(g.d.ExpHistory.values[4]==7500 and h.d.ExpHistory.values[4]==7500)
end
print("PASS x7 bounded deferred grants after a burst")

-- Reproduce the delay study with the module from this checkout. Two
-- mirrored event classes and three controls have the same time grid.
local function study(dt,lat1,lat2,case,lost)
 local h,g=pair()
 local queue={}
 local function send(side,other,latency)
   local lines=side.out
   side.out={}
   for _,line in ipairs(lines) do
     if side==h and lost and lost>0 and line:match("^x7\tE\t") then lost=lost-1
     else queue[#queue+1]={s=other,line=line,at=now+latency} end
   end
 end
 local key=case==2 and 'actor' or case==3 and 'first' or nil
 h:gain(0,3,key)
 for i=1,280 do
  now=now+.05
  if i==math.max(1,math.floor(dt*20+.5)) and case~=4 then g:gain(0,case==5 and 4 or 3,case==3 and "second" or key) end
  local old=queue
  queue={}
  for _,r in ipairs(old) do
    if now>=r.at then r.s.x:receive(r.line,now) else queue[#queue+1]=r end
  end
  h:tick();g:tick()
  send(h,g,lat1);send(g,h,lat2)
 end
 return h.d.exp-95,g.d.exp-48
end

do
  local cases={3,3,6,3,7}
  local offsets={0,.25,.50,.75,1,1.25,1.35,1.45,1.55,1.65,1.75,1.85,1.95,2.05,2.15,2.35,2.5,3,4,5}
  for case,expected in ipairs(cases) do
    for _,dt in ipairs(offsets) do
      for _,lat in ipairs({{.04,.04},{.04,.14},{.14,.04},{.10,.4},{.4,.1}}) do
        local h,g=study(dt,lat[1],lat[2],case)
        assert(h==expected and g==expected,("case %d skew %.2f latency %.2f/%.2f got %d/%d"):format(
          case,dt,lat[1],lat[2],h,g))
      end
    end
  end
end
print("PASS x7 simulated timing sweep, 200 mirrored events and 300 separate controls")

for case=1,2 do
  for lost=0,2 do
    for _,dt in ipairs({0,.1,.35,1,1.25,1.5,1.6,1.75,2,2.5,3,3.5,4,4.5,5}) do
      for _,lat in ipairs({{.05,.4},{.4,.05},{.05,.05},{.4,.4}}) do
        local h,g=study(dt,lat[1],lat[2],case,lost)
        assert(h==3 and g==3,("case %d loss %d skew %.2f latency %.2f/%.2f got %d/%d"):format(
          case,lost,dt,lat[1],lat[2],h,g))
      end
    end
  end
end
print("PASS x7 simulated timing sweep with up to two lost offers, 360 cases")

-- Native bag restore uses the real profile encoder, early world tick and
-- slot adapter. Even if AddToSlot emits a loot notification, x7 cannot
-- forward that callback or pay the new partner from the loaded history.
do
  local Profile,W,Net,Boxes=require("guest_profile"),require("world_sync"),require("network"),require("boxes")
  local host,guest=side("H",8,95),side("C",11,48)
  local function item(n)return {[0]={path="/Game/Items.Fixture",flags=1,n=n,hex=""}} end
  local hbag,gbag=item(2),item(5)
  local user=string.rep("2",17)
  local slot=user.."/"..user.."_4"
  local file=assert(io.open("x7-image","wb"))
  assert(file:write("isolated x7 profile fixture"))
  assert(file:close())
  local rawOpen=io.open
  local path="C:/fixture/"..slot..".sav"
  io.open=function(n,mode)return rawOpen(n==path and "x7-image" or n,mode)end
  local function str(v)return {ToString=function()return v end} end
  local last={IsValid=yes,GetSlotName=function()return str(slot) end,
    GetFullSaveGamePath=function()return str(path)end,UE4SSLastSeenUtc={Ticks=1}}
  local game={IsValid=yes,GetLastSaveSlotName=last.GetSlotName,GetLastSaveGame=function()return last end,
    HasPendingSaveGame=no,GetTimeSinceLastSave=function()return .05 end}
  FindFirstOf=function(n)assert(n=="VoyageGameStateSubsystem");return game end
  local function link(bag)
    local tx={}
    local p=Profile.new{log=function()end,send=function(s)tx[#tx+1]=s end,bag=function()return bag end}
    p:link()
    return p,tx
  end
  local h,ht=link(hbag)
  local g,gt=link(gbag)
  for i=1,26 do
    now=now+.27
    if i==13 then last.UE4SSLastSeenUtc.Ticks=2 end
    h:tick(now,"H",{quiet=yes})
    g:tick(now,"C",{quiet=yes})
    while #ht>0 do assert(g:receive(table.remove(ht,1),"C",now)) end
    while #gt>0 do assert(h:receive(table.remove(gt,1),"H",now)) end
  end
  assert(g.result and g.result.line:match("\tok$"))
  Profile.arm(assert(Profile.incoming("x7-image",slot)))
  io.open=rawOpen

  local oldFind=StaticFindObject
  local asset,cls=object("Fixture"),object("VoyageItem")
  asset.GetFullName=function()return "VoyageItem /Game/Items.Fixture" end
  asset.IsA=function(_,a)return a==cls end
  StaticFindObject=function(k)
    if k=="/Script/Voyage.VoyageItem" then return cls end
    if k=="/Game/Items.Fixture" then return asset end
    return oldFind(k)
  end
  local inv=object()
  inv.Type,inv.Items,inv.count=1,{},2
  function inv.Items:ForEach(cb)
    if inv.count>0 then
      cb(ref(0),ref({Data={ItemCount=inv.count,ItemData={},Flags=1},AssetName=str("Fixture")}))
    end
  end
  inv.GetAllItems=function()return {asset}end
  inv.GetNumOccupiedSlots=function()return inv.count>0 and 1 or 0 end
  inv.IsValidSlotIndex=function(_,i)return i==0 end
  function inv:RemoveSlot(i,n)
    assert(i==0 and n==self.count)
    self.count=0
    return true
  end
  local xpHint
  function inv:AddToSlot(a,i,d,quiet)
    assert(not W.xp7 and a==asset and i==0 and quiet and self.count==0)
    self.count=d.ItemCount
    xpHint(nil,ref(guest.ps),ref({Source=1,Amount=7}))
    guest:gain(1,7,nil,"double")
    return d.ItemCount
  end
  guest.pc.GetInventoryComponent=function(_,k)assert(k==1);return inv end
  W.controller=guest.pc
  -- ST7 exposes the verified local transfer before the first peer snapshot.
  Net.connected,Net.role,Net.worldId,Net.loading,Net.blocked=true,"C",("a"):rep(32),false,false
  Net.update=function()end
  Net.send=function()error("network during warmup")end
  RegisterHook=function(k,fn)
    if k=="/Script/Voyage.VoyageExpEventWidget:OnPlayerExpChanged" then xpHint=fn end
    return 1,2
  end
  RegisterBeginPlayPostHook,RegisterEndPlayPreHook,RegisterLoadMapPreHook=yes,yes,yes
  W.start()
  W.origin6={tick=function() end}
  local pawn=object()
  pawn.GetGrabbedObject=function()return nil end
  for i=1,6 do
    now=now+.2
    W.tick(pawn,guest.world,function()end)
    assert(not W.xp7)
  end
  assert(inv.count==5 and not W.profile6.ticket and guest.d.exp==55)
  assert(Boxes.format(W.profile6.api.bag())==Boxes.format(gbag))
  pair(host,guest)
  play(host,guest,6)
  assert(not host:find("E") and not guest:find("E"))
  check(host,guest,95,55,0,0)
  guest:gain(1,2)
  play(host,guest,8)
  check(host,guest,97,57,1,0)
end
print("PASS x7 guest checkpoint restore and inventory adapter with a synthetic bag, no XP replay on join")

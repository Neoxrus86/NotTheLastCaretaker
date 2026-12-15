-- Two isolated Lua games, real append-only files in the runner's temporary
-- directory. Only Unreal slot queries and byte delivery are substituted.
local dir=...
local Core=require("sync_core")
local Chests=require("chests")
local serial=0
local transfer,image=("a"):rep(32),("b"):rep(32)
local function write(path,data,mode)
  local f=assert(io.open(path,mode or "wb"))
  assert(f:write(data));assert(f:close())
end
local function get(path,pos)
  local f=assert(io.open(path,"rb"));assert(f:seek("set",pos or 0))
  local s=f:read("*a");assert(f:close());return s
end
local function text(x)return {ToString=function()return x end}end
local function valid()return true end
local function bridge(role,digit)
  serial=serial+1
  local b={sid=tostring(100+serial),prefix="pair-"..serial.."-",role=role,
    digit=digit or (role=="H" and "5" or "2"),transfer=transfer,image=image,offset=0,
    link=role=="H" and 3 or 1}
  local user=(role=="H" and "1" or "2"):rep(17)
  b.slot=user.."/"..user.."_"..(b.digit=="A" and "AutoSave_0" or b.digit)
  b.input=b.prefix.."coop_in_"..b.sid..".log"
  b.output=b.prefix.."coop_out_"..b.sid..".log"
  b.status=b.prefix.."coop_session.txt"
  b.report=b.prefix.."coop_world.txt"
  write(b.input,"");write(b.output,"")
  function b:header(up)
    return self.sid.." "..self.role.." "..(up and "1" or "0").."\nPeer\nST7 "..
      self.transfer.." "..self.image.." "..self.digit.."\nL7 "..self.link.."\n"
  end
  function b:online(up)
    if self.offline and up then self.link=self.link+1 end
    self.offline=not up
    write(self.status,self:header(up))
  end
  function b:take()
    local s=get(self.output,self.offset);self.offset=self.offset+#s;return s
  end
  function b:inputBytes(data)write(self.input,data,"ab")end
  function b:forward(other)other:inputBytes(self:take())end
  b:online(true)
  return b
end
local function game(b)
  local a={b=b,wid=31,slot=b.slot,active="Playing",now=0,received={},logs={},snapshots=0,resets=0,reports=0}
  local last={IsValid=valid,GetSlotName=function()return text(a.slot)end}
  local saves={IsValid=valid,HasPendingSaveGame=function()return a.pending end,
    GetLastSaveGame=function()return last end,GetLastSaveSlotName=last.GetSlotName}
  local gi={IsValid=valid,GetCurrentState=function()return text(a.active)end}
  local function log(s)a.logs[#a.logs+1]=s end
  local env=setmetatable({print=log,io={open=function(name,mode)
    assert(name:match("^coop_[%w_]+%.%w+$"),name)
    if name=="coop_session.txt" then a.checks=(a.checks or 0)+1 end
    if name=="coop_world.txt" and mode=="wb" then
      if a.busy then return nil end
      a.reports=a.reports+1
    end
    return io.open(b.prefix..name,mode)
  end},FindFirstOf=function(name)
    if name=="VoyageGameInstance" then return gi end
    assert(name=="VoyageGameStateSubsystem");return saves
  end},{__index=_G})
  env.os=setmetatable({clock=function()return a.now end,time=function()return 1000+math.floor(a.now)end},
    {__index=os})
  env.StaticFindObject=function(path)
    assert(path=="/Script/Voyage.Default__VoyageMiscBlueprintFunctionLibrary")
    return {IsValid=valid,GetWorldTimeSeconds=function()return a.now end}
  end
  local diag=assert(loadfile(dir.."/coop_diag.lua","t",env))()
  env.require=function(k)if k=="coop_diag" then return diag end;return require(k)end
  local n=assert(loadfile(dir.."/network.lua","t",env))()
  local c=Core.new({now=function()return a.now end,send=n.send,log=log},b.role)
  local w={GetAddress=function()return a.wid end}
  a.n,a.c=n,c
  a.chests=Chests.new({now=function()return a.now end,log=log})
  function a:start()
    local token=assert(n.prepare(b.slot))
    local hit=0
    for _,line in ipairs(self.logs)do
      if line:find(" event save selected ",1,true) then
        assert(line:match(" event save selected (%d+)\n$")== (b.digit=="A" and "10" or b.digit))
        assert(not line:find(b.slot,1,true) and not line:find(b.transfer,1,true))
        hit=hit+1
      end
    end
    assert(hit==1)
    assert(token.transfer==b.transfer and token.image==b.image and not n.connected and not n.worldId)
    assert(get(b.report)==b.sid.." "..b.role.." LOADING\n")
    self.token=token
    if b.role=="C" then self.waiting=true;return end
    self:travel()
  end
  function a:travel()
    n.leave() -- the hook can run during TravelToWorldWithSaveGame
    assert(n.arm())
  end
  function a:step(now)
    self.now=now
    if self.waiting then
      if now<(self.probeAt or 0) then return end
      self.probeAt=now+1
      if not n.waitForHost(self.token) then return end
      -- Substitute only the native commit. The startup exchange and
      -- last-moment check use the other real network instance.
      self.token.admitted=assert(n.hostCurrent(self.token))
      self.waiting=nil
      self:travel()
    end
    n.update(now,w)
    n.syncStart(c,now,function()
      self.resets=self.resets+1
      self.chests:reset(b.role=="H")
    end)
    assert(c.connected==n.connected)
    if n.connected then
      n.receive(function(l)
        if l=="err" then error("intentional callback failure") end
        if n.syncLine(c,l,function() self.snapshots=self.snapshots+1 end) then return end
        self.received[#self.received+1]=l
      end)
    end
    n.flush()
  end
  function a:send(l)n.send(l);n.flush()end
  function a:ready()
    return n.connected and c.connected and n.worldId==b.transfer and not c.wantSnapshot
      and self.snapshots>0 and get(b.report)==b.sid.." "..b.role.." READY\n"
  end
  function a:blocked(reason)
    assert(n.blocked and not n.connected and not n.worldId)
    assert(get(b.report)==b.sid.." "..b.role.." "..reason.."\n",get(b.report))
    local bytes=#get(b.output)
    self:send("D\tforbidden")
    assert(bytes==#get(b.output))
  end
  return a
end
local function cycle(h,g,now)
  h:step(now);g:step(now)
  h.b:forward(g.b);g.b:forward(h.b)
end
local function linked(h,g,now)
  for i=0,70 do
    local t=now+i*.1
    cycle(h,g,t)
    if h:ready() and g:ready() then return t end
  end
  error("pair never ready "..tostring(h.n.state).."/"..tostring(g.n.state))
end
local function pair(digit)
  local h,g=game(bridge("H",digit)),game(bridge("C"))
  h:start();g:start()
  return h,g,linked(h,g,0)
end

-- Only the local bridge increments its link, but the validated round pair
-- advances on both sides. No individual game or challenge is logged.
do
  local h,g,t=pair()
  local function check(a,n,x,y)
    local count,ready,found=0,false
    for _,line in ipairs(a.logs) do
      if line:find(" diag7 ",1,true) then
        for _,raw in ipairs({a.token.instance,a.token.peerInstance,a.token.nonce,a.token.echo}) do
          assert(not line:find(raw,1,true))
        end
        if line:match(" event session transition %d 3\n$") then ready=true end
        if line:find(" event session ready_pair ",1,true) then
          local u,v,p,q=line:match(" event session ready_pair (%d+) (%d+) (%d+) (%d+)\n$")
          assert(ready and u and p~=q and tonumber(p)>0 and tonumber(q)>0)
          count,ready=count+1,false
          if count==n then
            assert(tonumber(u)==x and tonumber(v)==y)
            found=p.."/"..q
          end
        end
      end
    end
    assert(found and count==n)
    return found
  end
  local joint=check(h,1,1,1)
  assert(joint==check(g,1,1,1))
  for i,a in ipairs({h,g}) do
    a.b:online(false)
    a.b:online(true)
    for _=1,45 do t=t+.1; cycle(h,g,t) end
    assert(h:ready() and g:ready() and h.b.link==4 and g.b.link==i)
    assert(check(h,i+1,2,i)==joint and check(g,i+1,2,i)==joint)
  end
end

-- The header alone, a truncated record, an unverified slot or a manual
-- world entered without a fresh autoload cannot start gameplay.
for _,role in ipairs({"H","C"})do
  for _,kind in ipairs({"legacy","old","truncated","extra","foreign","oversized","missing",
      "no link","0","01","-1","1000000000","1x"})do
    local b=bridge(role)
    local data=b:header(true)
    if kind=="legacy" then data=b.sid.." "..role.." 1"
    elseif kind=="old" then data=data:match("^(.-\n.-\n)")
    elseif kind=="truncated" then data=data:sub(1,-2)
    elseif kind=="extra" then data=data.."untrusted\n"
    elseif kind=="foreign" then data=data:gsub(" %d\nL7"," 9\nL7")
    elseif kind=="oversized" then data=data..("x"):rep(200)
    elseif kind=="missing" then data=""
    elseif kind=="no link" then data=data:gsub("L7 %d+\n$","")
    else data=data:gsub("L7 %d+\n$","L7 "..kind.."\n") end
    write(b.status,data)
    local a=game(b)
    assert(not a.n.prepare(b.slot),kind)
    assert(a.n.blocked and not a.n.worldId and not a.n.connected)
  end
  local b=bridge(role)
  local a=game(b)
  a:step(0)
  a:blocked("BLOCKED")
end
do
  local b=bridge("C","A")
  assert(not game(b).n.prepare(b.slot))
end

-- An arbitrarily late arrival must not exhaust a bounded snapshot retry,
-- or expose a queue of guest edits while no other game is running.
do
  local h,g=game(bridge("H")),game(bridge("C"))
  h:start()
  h.pending=true
  h:step(0)
  assert(not h.n.worldId)
  h.pending=false
  for t=1,150 do
    h:step(t)
    for _,kind in ipairs({"P","M","H","D","Q","q","c","p6","d6","j","i","i7","u","x","g","z"})do
      h.n.send(kind.."\tstale")
    end
    h.n.flush()
    h.b:forward(g.b)
    assert(h.n.worldId and not h.n.connected and not h.n.blocked and not h.c.wantSnapshot)
  end
  assert(not get(h.b.output):find("stale",1,true))
  for row in get(h.b.output):gmatch("[^\r\n]+")do assert(row:match("^s7\t[BR]\t")) end
  g.b:inputBytes("Q\tH\t100-1\nc\tE\told\nd6\told\n")
  g:start();linked(h,g,151)
  assert(#g.received==0 and #h.received==0 and h.snapshots==1 and g.snapshots==1)
end

-- The real stream parser still isolates callback exceptions, strips CRLF,
-- skips NUL and oversized records and reconstructs a split record.
do
  local h,g,t=pair("A")
  h:send("a")
  local row=h.b:take()
  local suffix=assert(row:match("^a(\t@7[0-9a-f]+)\n$"));assert(#suffix==19)
  local function record(x)return x..suffix.."\n" end
  g.b:inputBytes("a"..suffix.."\r\n"..record("err")..record("b").."partial")
  g:step(t+.1);assert(table.concat(g.received)=="ab")
  g.b:inputBytes(record("42")..record("broken\0msg")..record(("x"):rep(300000))..record("done"))
  g:step(t+.2);g:step(t+.3)
  assert(table.concat(g.received)=="abpartial42done")
  local large=("A"):rep(65516)
  h:send(large);h:send(large.."!");h:send("after")
  h.b:forward(g.b);g:step(t+.4)
  assert(#g.received==6 and g.received[5]==large and g.received[6]=="after")
  g.b:inputBytes("Q\tH\t120-2\nc\tE\tbare\nd6\tbare\ns7\tR\t?\n")
  g:step(t+.5)
  assert(g.snapshots==1 and #g.received==6)
end

-- Stop at the first valid R in each inbox. Both last polled the bridge at
-- 3.0, so the ordinary 0.5 s poll cannot see a header changed at 3.2.
local function confirming(role)
  local h,g=game(bridge("H")),game(bridge("C"))
  h:start();g:start()
  for i=0,31 do cycle(h,g,i*.1) end
  assert(not h.n.connected and not g.n.connected)
  local a,b=h,g
  if role=="C" then a,b=g,h end
  return a,b,assert(get(b.b.output):match("(s7\tR\t[^\n]+\n)$"))
end
for _,role in ipairs({"H","C"})do
  for _,kind in ipairs({"offline","new link","partial","short"})do
    local a,b,old=confirming(role)
    local reads,challenge=a.checks,a.token.nonce
    if kind=="partial" then write(a.b.status,"")
    elseif kind=="short" then write(a.b.status,a.b.sid.." "..role.." 1\nPeer\n")
    else
      a.b:online(false)
      if kind=="new link" then a.b:online(true) end
    end
    a.b:inputBytes(old:rep(30))
    a:step(3.2)
    assert(a.n.state=="PAUSED" and not a.n.connected and not a.n.blocked and not a.token.nonce,kind)
    assert(not a.c.wantSnapshot and a.n.worldId==transfer and not get(a.b.output):find("\nQ\t",1,true))
    assert(a.checks==reads+1)
    a.b:online(true)
    for i=1,5 do a.b:inputBytes(old);a:step(3.2+i*.04) end
    assert(a.checks==reads+1 and not a.n.connected)
    a:step(3.5)
    assert(a.token.nonce and a.token.nonce~=challenge and a.checks==reads+2)
    a.b:inputBytes(old:rep(30));a:step(3.6)
    assert(a.checks==reads+2 and not a.n.connected and not a.c.wantSnapshot)
    linked(a,b,3.7)
  end
end
do
  local a,b,old=confirming("C")
  local before=a.checks
  a.b:inputBytes(old:rep(30))
  cycle(a,b,3.2)
  assert(a.n.connected and b.n.connected and a.checks==before+1)
  for i=1,14 do cycle(a,b,3+i*.5) end
  assert(a:ready() and b:ready() and a.checks==before+1+14)
end
do
  local a,b=confirming("H")
  a.b.image=("c"):rep(32);a.b:online(true)
  a:step(3.2);a:blocked("WORLD_CHANGED")
  a.b:forward(b.b);b:step(3.2);b:blocked("PEER_CHANGED")
end
do
  -- The peer has not noticed the outage. Its newer, never-before-seen
  -- heartbeat and stamped gameplay still answer the discarded challenge.
  local a,b=confirming("C")
  a.b:online(false);a:step(3.2)
  b:step(3.2);b:send("D\told");b:step(4.8)
  local delayed=b.b:take()
  assert(delayed:find("s7\tR\t",1,true) and delayed:find("D\told\t@7",1,true))
  a.b:online(true);a:step(4.9)
  local reads=a.checks
  a.b:inputBytes(delayed);a:step(5)
  assert(not a.n.connected and #a.received==0 and a.checks==reads)
  linked(a,b,5.1)
end
do
  -- A terminal line following a revoked R in the same batch still wins.
  local a,b=confirming("H")
  a.b:online(false)
  b.n.stop("test exit");b.b:forward(a.b)
  a:step(3.2);a:blocked("PEER_CHANGED")
end

-- A dropped TCP connection, missed status read or paused game needs
-- fresh replies and a new snapshot. The same local world stays pinned.
for _,kind in ipairs({"tcp","partial","short header","host pause","guest pause",
    "host offline","guest offline","host sends only","guest sends only"})do
  local h,g,t=pair()
  local guest,hostLink,guestLink=g.chests.instance,h.chests.link,g.chests.link
  h:send("D\tstale")
  local delayed=h.b:take()
  local worldId=h.n.worldId
  if kind=="host sends only" or kind=="guest sends only" then
    local sender=kind=="host sends only" and h or g
    local receiver=sender==h and g or h
    for i=1,15 do
      h:step(t+i);g:step(t+i)
      sender.b:forward(receiver.b)
      receiver.b:take()
    end
    t=t+15
    assert(not h.n.connected and not g.n.connected and not h.n.blocked and not g.n.blocked)
  elseif kind=="tcp" or kind=="partial" or kind=="short header" or kind:find("offline",1,true) then
    if kind=="partial" then write(h.b.status,"");write(g.b.status,"")
    elseif kind=="short header" then write(h.b.status,h.b.sid.." H 1\nPeer\n")
    else
      if kind~="guest offline" then h.b:online(false) end
      if kind~="host offline" then g.b:online(false) end
    end
    cycle(h,g,t+1)
    assert((not h.n.connected or not g.n.connected) and h.n.worldId==worldId and g.n.worldId==worldId)
    h.b:online(true);g.b:online(true)
  else
    local survivor=kind=="host pause" and g or h
    local waiting=survivor==g and h or g
    for i=1,20 do survivor:step(t+i);survivor.b:forward(waiting.b) end
    t=t+20
    assert(not survivor.n.connected and not survivor.n.blocked and survivor.n.worldId==worldId)
  end
  t=linked(h,g,t+2)
  assert(h.snapshots==2 and g.snapshots==2 and h.resets>=3 and g.resets>=3,kind)
  assert(h.chests.link>hostLink and g.chests.link>guestLink and g.chests.instance==guest,kind)
  g.b:inputBytes(delayed)
  h:send("D\tcurrent");cycle(h,g,t+.1);cycle(h,g,t+.2)
  assert(#g.received==1 and g.received[1]=="D\tcurrent",kind)
  h.slot=h.slot:sub(1,-2).."AutoSave_0"
  g.slot=g.slot:sub(1,-2).."9"
  cycle(h,g,t+1)
  assert(h:ready() and g:ready())
end

-- Lua may not tick at all while the bridges report OFFLINE. A resumed
-- stream starts at the outbox end. Request both snapshots even when the
-- same games came back before their nine-second liveness timeout.
for _,kind in ipairs({"neither saw offline","host only","guest only","both saw offline",
    "host reads first","guest reads first","missed two links"}) do
  local h,g,t=pair()
  local hl,gl=h.chests.link,g.chests.link
  local hworld,gworld=h.n.worldId,g.n.worldId
  local hi,gi=h.chests.instance,g.chests.instance
  h:send("D\tbefore-resume")
  local delayed=h.b:take()
  g.b:inputBytes(delayed)
  g:send("D\tnot-forwarded");g.b:take()
  h.b:online(false);g.b:online(false)
  if kind=="host only" or kind=="both saw offline" then h:step(t+1) end
  if kind=="guest only" or kind=="both saw offline" then g:step(t+1) end
  h.b:online(true);g.b:online(true)
  if kind=="missed two links" then
    h.b:online(false);g.b:online(false)
    h.b:online(true);g.b:online(true)
  end
  local first=kind=="guest reads first" and g or h
  local second=first==h and g or h
  first:step(t+2)
  assert(not first.n.connected and not first.c.connected and not first.n.blocked,kind)
  if kind:find("reads first",1,true) then
    for i=1,8 do
      first.b:forward(second.b)
      first:step(t+2+i*.25)
    end
    t=t+2
  end
  t=linked(h,g,t+2.1)
  assert(h.snapshots==2 and g.snapshots==2 and h.chests.link>hl and g.chests.link>gl,kind)
  assert(h.n.worldId==hworld and g.n.worldId==gworld and h.chests.instance==hi and g.chests.instance==gi)
  assert(#g.received==0 and #h.received==0,kind)
  g.b:inputBytes(delayed)
  h:send("D\tcurrent");cycle(h,g,t+.1);cycle(h,g,t+.2)
  assert(#g.received==1 and g.received[1]=="D\tcurrent",kind)
end
do
  local h,g,t=pair()
  h.b.link=h.b.link-1;h.b:online(true)
  h:step(t+1);h:blocked("WORLD_CHANGED")
  h.b:forward(g.b);g:step(t+1);g:blocked("PEER_CHANGED")
end

-- Crash either game, preserve both bridge identities and restart only
-- that game. Neither queued chest edits nor a different process may cross.
for _,role in ipairs({"H","C"})do
  local h,g,t=pair()
  local gone=role=="H" and h or g
  local live=gone==h and g or h
  live:send("c\tE\tunconfirmed")
  live:send("d6\tproposal")
  live.b:forward(gone.b)
  gone:send("Q\t"..role.."\t999-1")
  gone:send("D\tpending")
  local restarted=game(gone.b)
  assert(not restarted.n.prepare(gone.b.slot))
  restarted:step(t+1);restarted:blocked("REUSED")
  gone.b:forward(live.b);live:step(t+1)
  live:blocked("PEER_CHANGED")
  assert(#restarted.received==0 and #live.received==0 and live.snapshots==1)
end
for _,kind in ipairs({"prehook","new address","new transfer","other image","new bridge"})do
  local h,g,t=pair()
  if kind=="prehook" then h.n.leave()
  elseif kind=="new address" then h.wid=h.wid+1
  elseif kind=="new bridge" then
    write(h.b.status,(h.b:header(true):gsub("^%d+","900")))
  else
    if kind=="new transfer" then h.b.transfer=("c"):rep(32) else h.b.image=("d"):rep(32) end
    h.b:online(true)
  end
  h:step(t+1);h:blocked("WORLD_CHANGED")
  h.b:forward(g.b);g:step(t+1);g:blocked("PEER_CHANGED")
  assert(not h.n.prepare(h.b.slot))
end
do
  local a=game(bridge("H"))
  a:start();a.slot=a.slot:sub(1,-2).."9";a:step(0);a:blocked("BAD_SAVE")
end
for _,field in ipairs({"transfer","image"})do
  local h,g=game(bridge("H")),game(bridge("C"))
  g.b[field]=("c"):rep(32);g.b:online(true)
  h:start();g:start()
  -- A foreign G cannot authorize import. A foreign R in an active pair
  -- still ends the connection immediately on both sides.
  for i=0,12 do cycle(h,g,i) end
  assert(g.waiting and not g.n.worldId and not g.n.connected and not h.n.connected)
  assert(not get(h.b.output):find("s7\tH\t",1,true))
  local h,g,t=pair()
  for _,a in ipairs({h,g}) do
    local marker=("c"):rep(32)
    local line=table.concat({"s7","R",a.b.role=="H" and "C" or "H",
      field=="transfer" and marker or transfer,field=="image" and marker or image,
      a.token.peerInstance,"1",("1"):rep(16),"-","1","0"},"\t")
    a.b:inputBytes(line.."\n")
    a:step(t+.1)
  end
  h:blocked("PEER_CHANGED");g:blocked("PEER_CHANGED")
end

-- A fresh outbox alone cannot replace the already pinned game process,
-- even with an identical transfer ID and image copied from the bridge.
do
  local h,g,t=pair()
  local fake=game(bridge("H"))
  fake:start();fake:step(t+1)
  fake.b:forward(g.b);g:step(t+1)
  g:blocked("PEER_CHANGED")
  assert(not fake.n.connected)
end
-- Refresh READY for the launcher, without logging each repeated proof.
do
  local h,g,t=pair()
  local before=h.reports
  for i=1,35 do cycle(h,g,t+.1*i) end
  assert(h.reports==before)
  h.busy=true
  for i=36,51 do cycle(h,g,t+.1*i) end
  assert(h.reports==before)
  h.busy=false
  for i=52,61 do cycle(h,g,t+.1*i) end
  assert(h.reports==before+1)
  for i=62,110 do cycle(h,g,t+.1*i) end
  assert(h.reports==before+2 and h:ready())
  local changes=0
  for _,line in ipairs(h.logs)do if line:find("session7 READY",1,true) then changes=changes+1 end end
  assert(changes==1)
end
-- Repeating an old authenticated reply cannot impersonate a live process.
-- A terminal X arriving during load is still seen after the initial seek.
do
  local h,g,t=pair()
  local last
  for line in get(h.b.output):gmatch("[^\n]+")do
    if line:sub(1,5)=="s7\tR\t" then last=line end
  end
  for i=1,14 do g.b:inputBytes(assert(last).."\n");g:step(t+i) end
  assert(not g.n.connected and g.n.state=="PAUSED" and g.n.worldId==transfer)
  linked(h,g,t+16)
end
do
  local h,g=game(bridge("H")),game(bridge("C"))
  h:start();h.n.stop("test failure","BAD_SAVE")
  h.b:forward(g.b)
  g:start();g:step(200)
  g:blocked("PEER_CHANGED")
end
do
  local h,g,t=pair()
  local restart=game(h.b)
  restart:step(t+1);restart:blocked("BLOCKED")
  h.b:forward(g.b);g:step(t+1);g:blocked("PEER_CHANGED")
end
do
  local h,g,t=pair()
  write(g.b.status,g.b.sid.." C 1\nPeer\n")
  g:step(t+1)
  assert(not g.n.connected and not g.n.blocked)
  g:step(t+2);g:blocked("WORLD_CHANGED")
end

-- Run both production world callbacks with the actual network and core.
-- Count actor writes at the Unreal boundary, including a deferred actor
-- registration and frame effects after the pawn tick has stopped.
do
  local h,g=game(bridge("H")),game(bridge("C"))
  h:start();g:start()
  for i=0,60 do
    cycle(h,g,i*.1)
    if not g.waiting then break end
  end
  assert(g.n.worldId and not g.n.connected)
  local W=require("world_sync")
  -- The adapter catches callback failures so the game can keep running.
  -- A broken fixture must still fail this test, even if its counters pass.
  local output,callbackError=print
  print=function(message,...)
    if type(message)=="string" and message:find("[Coop] error:",1,true)==1 then
      callbackError=callbackError or debug.traceback(message,2)
    end
    return output(message,...)
  end
  local function set(name,value)
    for i=1,120 do
      local k=debug.getupvalue(W.tick,i)
      if k==name then debug.setupvalue(W.tick,i,value);return end
    end
    error("missing world callback field "..name)
  end
  local now,physics,registered,frames,offline=20,0,0,0,0
  local clock=os.clock
  os.clock=function() return now end
  local function noop()end
  local function effect()physics=physics+1 end
  local w={IsValid=valid,GetAddress=function()return g.wid end}
  local actor={IsValid=valid,GetAddress=function()return 55 end,HasAnyFlags=valid}
  g.c.tick=effect
  g.c.tickPlats=function()frames=frames+1 end
  g.c.build={reset=noop,tick=effect}
  set("Net",g.n);set("core",g.c);set("since",0);set("scanned",true)
  set("mobs",{tick=effect});set("boats",{reset=noop,tick=effect})
  set("boxes",{tick=effect});set("power",{tick=effect,reset=noop})
  set("queue",{{actor,now}})
  set("register",function()registered=registered+1 end)
  set("enemies",{reset=noop,history={offline=function() offline=offline+1 end}})
  W.profile6={early=noop,link=noop,receive=effect}
  W.xp7={link=noop,receive=effect,tick=effect}
  W.recycler7={reset=noop,tick=effect,receive=effect}
  W.chests={reset=noop,receive=effect}
  W.quests,W.deckBoxes6={reset=noop,receive=effect},{reset=noop,receive=effect}
  local function idle()
    g.now=now
    W.tick(actor,w,effect)
    W.frame()
    assert(physics==0 and registered==0 and not g.n.connected and not g.c.connected)
  end
  idle()
  assert(offline==1 and frames==0)
  now=linked(h,g,now+1)
  W.frame()
  assert(frames==1)
  local gone=0
  W.onPeerGone=function()gone=gone+1 end
  now=now+11
  W.frame();W.frame()
  assert(not g.n.connected and not g.c.connected and frames==1 and gone==1)
  idle()
  assert(gone==2) -- the full link reset still fired after the pawn returned
  now=linked(h,g,now+1)
  g.b:online(false)
  for i=1,6 do now=now+10;idle() end
  assert(offline==8 and frames==1)
  g.b:online(true)
  now=linked(h,g,now+1)
  h:send("p6\tstale");h.n.leave();h.b:forward(g.b)
  now=now+1;idle();g:blocked("PEER_CHANGED")
  assert(frames==1)
  -- A receive handler may fail while writing a reply. Stop the active
  -- tick too, before its deferred build/physics callbacks get to run.
  h,g,now=pair()
  g.c.tick=effect
  g.c.build={reset=noop,tick=effect}
  set("Net",g.n);set("core",g.c);set("since",now-12);set("scanned",true)
  set("mobs",{});set("boats",{});set("boxes",{});set("power",{})
  set("queue",{})
  W.profile6={early=noop,receive=function()g.n.stop("reply failed")end}
  h:send("p6\trequest");h:send("P\tignored");h.b:forward(g.b)
  now=now+.1;idle();g:blocked("BLOCKED")
  os.clock=clock
  print=output
  assert(not callbackError,callbackError)
end
-- The same verified ticket may go temporarily offline. Only an exact,
-- complete END7 on an offline ticket denotes a permanent stop.
for _,which in ipairs({"H","C"}) do
  for _,suffix in ipairs({"", "END7", "END7\nextra\n", "END7\n", "END7\r\n"}) do
    local h,c,t=pair()
    local a=which=="H" and h or c
    local b=a.b
    local body=b:header(false)
    if suffix=="END7\r\n" then body=body:gsub("\n","\r\n") end
    write(b.status,body..suffix)
    a:step(t+.65)
    if suffix=="END7\n" or suffix=="END7\r\n" then
      a:blocked("BLOCKED")
      b:online(true)
      a:step(t+1.3)
      a:blocked("BLOCKED")
    else
      assert(not a.n.blocked and not a.n.connected and a.n.state=="PAUSED")
    end
  end
  local b=bridge(which)
  local a=game(b)
  write(b.status,b:header(false).."END7\n")
  assert(not a.n.preflight())
  a:blocked("BLOCKED")
  local b2=bridge(which)
  local a2=game(b2)
  write(b2.status,b2:header(true).."END7\n")
  assert(not a2.n.prepare(b2.slot) and not a2.n.worldId)
end
do
  local b=bridge("C")
  local a=game(b)
  a:start()
  write(b.status,b:header(false).."END7\n")
  a:step(2)
  a:blocked("BLOCKED")
end
do
  local b=bridge("H")
  local a=game(b)
  assert(a.n.prepare(b.slot))
  write(b.status,b:header(false).."END7\n")
  assert(not a.n.arm())
  a:blocked("BLOCKED")
end
-- The input reader has flushed X before OFFLINE, but the game did not
-- get a tick between the final message and the change of bridge status.
for _,who in ipairs({"H","C"}) do
  local h,c,t=pair()
  local a,b=h,c
  if who=="C" then a,b=c,h end
  a:send("P\tunused")
  a.n.leave()
  a.b:forward(b.b)
  b.b:online(false)
  b:step(t+1)
  b:blocked("PEER_CHANGED")
  b.b:online(true)
  b:step(t+2)
  b:blocked("PEER_CHANGED")
end

-- No inference from a partial, unrelated or non-final marker. Never run
-- a stale payload while inspecting a pause.
for _,line in ipairs({
  "s7\tX\tH\t"..transfer, "s7\tX\tC\t"..transfer.."\n",
  "s7\tX\tH\t"..image.."\n", "xxs7\tX\tH\t"..transfer.."\n",
  "s7\tX\tH\t"..transfer.."\nother\n", "END7\n", ""
}) do
  local h,c,t=pair()
  local n=#c.received
  h:send("P\tunused")
  h.b:forward(c.b)
  c.b:inputBytes("\n"..line)
  c.b:online(false)
  for _,dt in ipairs({1,2,20}) do
    c:step(t+dt)
    assert(not c.n.blocked and not c.n.connected and c.n.state=="PAUSED")
    assert(#c.received==n)
  end
  h.b:online(false)
  h.b:online(true)
  c.b:online(true)
  linked(h,c,t+21)
  assert(#c.received==n)
end

print("PASS ST7 verified load, delayed peer, stream limits, pause, reconnect, stale data and unilateral restarts")

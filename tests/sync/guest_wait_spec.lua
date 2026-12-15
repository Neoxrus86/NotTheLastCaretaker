-- Actual menu, native publication checks, profile reader and s7 handshake.
-- Substitute only Unreal objects, save codec and bridge byte delivery.
local dir=... or 'candidate'
local Core=require("sync_core")
local serial,transfer=0,("a"):rep(32)
local function str(x)return {ToString=function()return x end}end
local function valid()return true end
local function game(role)
  serial=serial+1
  local g={role=role,id=tostring(serial),now=0,instance=1,state="MainMenu",logs={},offset=0,
    travel=0,native=0,loads=0,clock=0,delivered={},player=false}
  local user=(role=="C" and "1" or "2"):rep(17)
  local digit=role=="C" and "4" or "A"
  local slot=user.."/"..user.."_"..(digit=="A" and "AutoSave_0" or digit)
  local incoming=user.."/coop_incoming_"..transfer
  local function key(name)return g.id.."-"..name:gsub("[:/]","_")end
  local function save(s)return (role=="H" and "C:/fixture/SaveGames/" or "C:/fixture/")..s..".sav"end
  local function write(name,data,how)
    local f=assert(io.open(key(name),how or "wb"));assert(f:write(data));assert(f:close())
  end
  local function read(name)
    local f=io.open(key(name),"rb")
    if not f then return end
    local data=f:read("*a")
    f:close()
    return data
  end
  local input="coop_in_"..g.id..".log"
  local output="coop_out_"..g.id..".log"
  local request="slot="..slot.."\ntime=1000\n"
  local pending="version=1\nreceipt=1\nroot=C:/fixture\nslot="..slot.."\nsource="..incoming..
    "\ntransfer="..transfer.."\nbackup=C:/fixture/backup.sav\n"
  write(input,"");write(output,"");write("coop_autoload.txt",request)
  if role=="C" then
    write("coop_import.txt",pending)
    write(save(slot),"previous")
    write("C:/fixture/backup.sav","previous")
    write(save(incoming),"host-image")
  else write(save(slot),"host-image") end

  local gi={IsValid=valid,GetCurrentState=function()return str(g.state)end,GetAddress=function()return g.instance end,
    WorldMap={ToString=function()return g.noMap and "" or "fixture" end}}
  function gi:TravelToWorldWithSaveGame(_,sg,s)
    assert(slot==s and sg.data==(role=="H" and "host-image" or "converted"))
    g.travel=g.travel+1;g.state="Loading";g.net.leave();return true
  end
  local function slotName()return str(g.otherSlot or slot)end
  local saved={IsValid=valid,GetLastSaveSlotName=slotName,HasPendingSaveGame=function()return g.pending end,
    GetLastSaveGame=function()return {IsValid=valid,GetSlotName=slotName,UE4SSLastSeenUtc={Ticks=1}}end,
    GetTimeSinceLastSave=function()return .1 end}
  local gs={IsValid=valid,DoesSaveGameExist=function(_,s)return read(save(s))~=nil end}
  function gs:LoadGameFromSlot(s)
    g.loads=g.loads+1
    if g.beforeStage and s==incoming then g.beforeStage(g) end
    if g.afterPublish and s==slot then g.afterPublish(g) end
    local payload=assert(read(save(s)))
    if g.afterRead then g.afterRead() end
    return {IsValid=valid,GetSlotName=slotName,SetSlotName=function(_,s)assert(slot==s)end,
        GetFullSaveGamePath=function(_,k)return str(g.redirect or save(k))end,data=payload}
  end
  function gs:SaveGameToSlot(_,s)
    g.native=g.native+1
    assert(s:find("/coop_native_",1,true))
    write(save(s),"converted")
    if g.staging then g.staging(g) end
    return true
  end
  local function seconds()
    if g.unreadable then error("missing game clock") end
    return g.clock
  end
  local lib={IsValid=valid,GetWorldTimeSeconds=seconds}
  local env=setmetatable({
    os={time=function()return 1000+math.floor(g.now)end,clock=function()return g.now end,
      remove=function(a)return os.remove(key(a))end,rename=function(a,b)return os.rename(key(a),key(b))end},
    io={open=function(a,m)return io.open(key(a),m)end},print=function(s)g.logs[#g.logs+1]=s end,
    FindFirstOf=function(k)
      if k=="VoyageGameInstance" and not g.noGI then return gi end
      if k=="VoyageGameStateSubsystem" then return saved end
    end,
    StaticFindObject=function(k)
      if k=="/Script/Engine.Default__GameplayStatics" then return gs end
      if k=="/Script/Engine.Default__KismetSystemLibrary" and not g.noRoot then
        return {IsValid=valid,GetProjectSavedDirectory=function()return str(g.root or "C:\\fixture\\")end}
      end
      if k=="/Script/Voyage.Default__VoyageMiscBlueprintFunctionLibrary" then return lib end
    end,
    LoopInGameThreadWithDelay=function(_,f)g.callback=f end
  },{__index=_G})
  local function module(k)return assert(loadfile(dir.."/"..k..".lua","t",env))()end
  local profile=module("guest_profile")
  local arm=profile.arm
  profile.arm=function(ticket)g.armed=ticket or true;arm(ticket)end
  local net=module("network")
  local importer=module("save_import")
  g.net=net
  env.require=function(k)return assert(({network=net,save_import=importer,guest_profile=profile})[k])end
  module("autoload")
  g.core=Core.new({now=function()return g.now end,send=net.send,log=env.print},role)
  local world={GetAddress=function()return g.wid or 9 end}
  g.image=assert(profile.incoming(save(role=="C" and incoming or slot),slot,role=="H")).save
  function g:header(up,t)
    self.link=self.link or (self.role=="H" and 3 or 1)
    if up and self.offline then self.link=self.link+1 end
    self.offline=not up
    write("coop_session.txt",g.id.." "..role.." "..(up and "1" or "0").."\npeer\nST7 "..
      (t or transfer).." "..g.image.." "..digit.."\nL7 "..self.link.."\n")
  end
  function g:alter(k)
    if k=="autoload" then write("coop_autoload.txt",(request:gsub("1000","1001")))
    elseif k=="pending" then write("coop_import.txt",pending.."\n")
    elseif k=="target" then write(save(slot),"from-cloud")
    elseif k=="source" then write(save(incoming),"other-image") end
  end
  function g:hostConflict(kind)
    assert(role=="H")
    if kind=="restored" then
      write(save(slot),"stale-image")
      self.afterRead=function()write(save(slot),"host-image")end
    elseif kind=="changed" then self.afterRead=function()write(save(slot),"stale-image")end
    elseif kind=="redirected" then
      self.redirect="C:/other/SaveGames/"..slot..".sav"
      write(self.redirect,"host-image")
    elseif kind=="missing" then self.noRoot=true
    elseif kind=="relative" then self.root="fixture"
    elseif kind=="parent" then self.root="C:/other/../fixture"
    else error(kind) end
  end
  function g:feed(data)write(input,data,"ab")end
  function g:bytes()return read(output)end
  function g:sendTo(peer)
    local data=self:bytes()
    peer:feed(data:sub(self.offset+1))
    self.offset=#data
  end
  function g:menu(now)self.now=now;self.callback()end
  function g:play()self.state="Playing" end
  function g:step(now,clock)
    self.now,self.clock=now,clock or now
    net.update(now,world)
    if net.worldId then self.start=self.start or now end
    if self.start and now>=self.start+10 then
      net.syncStart(self.core,now)
      if net.connected then net.receive(function(l)
        if net.syncLine(self.core,l,function()end) then return end
        self.delivered[#self.delivered+1]=l
      end) end
    end
    net.flush()
  end
  function g:intact(foreign)
    assert(self.travel==0 and not self.armed and not net.connected)
    assert(read(save(slot))==(foreign and "from-cloud" or "previous"))
    assert(read("C:/fixture/backup.sav")=="previous" and read("coop_import.txt") and read(save(incoming)))
  end
  function g:waiting()
    self:intact()
    assert(self.loads==0 and self.native==0 and read("coop_autoload.txt")==request)
    assert(not self.net.blocked,table.concat(self.logs," "))
  end
  function g:imported()
    assert(self.travel==1 and self.native==1 and read(save(slot))=="converted")
    assert(not read("coop_autoload.txt") and not read("coop_import.txt") and not read(save(incoming)))
    assert(read("C:/fixture/backup.sav")=="previous")
  end
  function g:moveImportedAfterReady(h)
    assert(role=="C" and net.connected)
    local receipt,reads=assert(read("coop_native_receipt.txt")),self.loads
    local warnings,changes=0,0
    local function unexpected()changes=changes+1 end
    local p=profile.new({bag=function()return {} end,replace=unexpected,send=unexpected,
      log=function(s)
        if s:match("^slot7 warning") then warnings=warnings+1;assert(not s:find(user,1,true)) end
      end})
    local t=self.now
    p:early(t,role,true)
    p:link()
    local function pulse(i)
      local now=t+i*.5
      h:step(now);self:step(now);h:sendTo(self);self:sendTo(h)
      assert(net.connected and h.net.connected and net.state=="READY")
      p:tick(now,role,{quiet=valid})
    end
    for i=0,10 do pulse(i) end
    self.otherSlot=user.."/"..user.."_AutoSave_0"
    write(save(self.otherSlot),"auto")
    assert(os.rename(key(save(slot)),key("moved.sav")))
    for i=11,39 do pulse(i);assert(warnings==0) end
    for i=40,60 do pulse(i);assert(warnings==1) end
    assert(self.native==1 and self.loads==reads and changes==0)
    assert(not read(save(slot)) and read("moved.sav")=="converted" and read(save(self.otherSlot))=="auto")
    assert(read("coop_native_receipt.txt")==receipt and read("C:/fixture/backup.sav")=="previous")
  end
  g:header(true)
  return g
end

local function pair()
  local h,c=game("H"),game("C")
  h:menu(0);c:menu(0)
  c:menu(3);c:sendTo(h);c:waiting()
  h:menu(3)
  assert(h.travel==1 and h.state=="Loading")
  return h,c
end

local function answer(h,c,first)
  h:play()
  for i=0,4 do
    local now=first+i*.5
    if i%2==0 then c:menu(now);c:waiting();c:sendTo(h) end
    h:step(now)
    if i<4 then assert(not h:bytes():find("s7\tH\t",1,true)) end
    h:sendTo(c)
  end
  assert(h:bytes():find("s7\tH\t",1,true),"no H at two advancing seconds")
end

local function connect(h,c,first)
  c:play()
  for i=0,180 do
    local now=first+i*.1
    h:step(now);c:step(now)
    h:sendTo(c);c:sendTo(h)
    if h.net.connected and c.net.connected and not h.core.wantSnapshot and not c.core.wantSnapshot then
      assert(c.armed.save==h.image and c.net.worldId==h.net.worldId)
      h.net.send("p6\tok");h.net.flush();h:sendTo(c);c:step(now+.1)
      assert(#c.delivered==1 and c.delivered[1]=="p6\tok")
      return
    end
  end
  error("no READY "..tostring(c.net.blocked).."/"..tostring(h.net.blocked))
end

-- Reject stale bytes restored by another writer during a native read,
-- changes after the read, and path mismatches even for identical images.
-- The real terminal X must stop the waiting guest before staging anything.
for _,kind in ipairs({"restored","changed","redirected","missing","relative","parent"}) do
  local h,c=game("H"),game("C")
  h:menu(0);c:menu(0);c:menu(3);c:sendTo(h);c:waiting()
  h:hostConflict(kind);h:menu(3)
  assert(h.net.state=="BAD_SAVE" and h.net.blocked and h.travel==0 and not h.armed,kind)
  assert(h.loads==((kind=="changed" or kind=="redirected") and 1 or 0),kind)
  assert(h.native==0 and not h:bytes():find("s7\tH\t",1,true),kind)
  h:sendTo(c);c:menu(4);c:intact()
  assert(c.net.state=="PEER_CHANGED" and c.net.blocked and c.loads==0 and c.native==0,kind)
end
-- A menu with a pending local save is not a ready client. No claim,
-- native reads or guest imports are permitted until the menu settles.
do
  local c=game("C")
  c.pending=true
  c:menu(0);c:menu(80);c:waiting()
  assert(c.net.state=="LOADING" and c:bytes()=="")
  c.pending=false
  c:menu(81);c:menu(83);c:waiting();assert(c:bytes()=="")
  c:menu(84);c:waiting()
  assert(c.net.state=="WAITING" and c:bytes():find("s7\tG\t",1,true))
  c.net.leave();c:menu(85);c:intact();assert(c.net.state=="WORLD_CHANGED")
end

-- A slow host still replies during the ten-second gameplay warmup.
do
  local h,c=pair()
  for i=4,154 do
    c:menu(i);c:sendTo(h);h:step(i);h:sendTo(c);c:waiting()
  end
  assert(not h:bytes():find("s7\tH\t",1,true))
  answer(h,c,155)
  c:menu(158);c:imported()
  assert(not h.net.connected and not c.net.connected and not h:bytes():find("s7\tR\t",1,true))
  connect(h,c,159)
  c:moveImportedAfterReady(h)
end
-- Non-advancing, jumping or unreadable time cannot admit a guest.
-- G must also work after the host has entered its normal R loop.
for _,kind in ipairs({"paused","jump","unavailable","pending"}) do
  local h,c=pair()
  h:play()
  h.unreadable=kind=="unavailable"
  h.pending=kind=="pending"
  for i=4,25 do
    c:menu(i);c:sendTo(h)
    h:step(i,kind=="paused" and 3 or kind=="jump" and i*10 or i)
    h:sendTo(c);c:waiting()
  end
  h.unreadable,h.pending=false,false
  assert(not h:bytes():find("s7\tH\t",1,true))
  for i=26,31 do
    c:menu(i);c:sendTo(h);h:step(i);h:sendTo(c)
    if c.travel==1 then break end
  end
  c:imported()
  connect(h,c,32)
end
-- Expired or revoked proof, stale bytes and a local busy menu.
for _,kind in ipairs({"expired","offline","busy","map","no-instance"})do
  local h,c=pair()
  answer(h,c,4)
  if kind=="offline" then c:header(false)
  elseif kind=="busy" then c.pending=true
  elseif kind=="map" then c.noMap=true
  elseif kind=="no-instance" then c.noGI=true end
  c:menu(kind=="expired" and 14 or 7);c:waiting()
  c:header(true);c.pending,c.noMap,c.noGI=false,false,false
  for i=15,19 do c:menu(i);c:waiting() end
  c:sendTo(h)
  for i=20,27 do
    h:step(i);h:sendTo(c);c:menu(i);c:sendTo(h)
    if c.travel==1 then break end
  end
  c:imported()
end
do
  local h,c=pair()
  local g,q=c:bytes():match("s7\tG\t%x+\t%x+\t(%x+)\t(%x+)")
  for _,tokens in ipairs({
    {transfer,c.image,("1"):rep(16),g,("2"):rep(16)},
    {transfer,c.image,("1"):rep(16),("3"):rep(16),q},
    {transfer,("4"):rep(32),("1"):rep(16),g,q},
    {("5"):rep(32),c.image,("1"):rep(16),g,q}}) do
    c:feed("s7\tH\t"..table.concat(tokens,"\t").."\n")
  end
  c:feed("p6\told\ns7\tR\tstale\n")
  c:menu(4);c:waiting()
  c:menu(601);c:intact();assert(c.net.blocked)
end
-- An H from the previous TCP connection may still be within three
-- seconds of its challenge. It must not authorize a new import.
do
  local h,c=pair()
  answer(h,c,4)
  h:header(false);c:header(false)
  h:header(true);c:header(true)
  c:menu(7);c:waiting()
  for i=7,14 do
    c:sendTo(h);h:step(i);h:sendTo(c)
    c:menu(i+1)
    if c.travel==1 then break end
  end
  c:imported();connect(h,c,16)
end
do
  local h,c=pair()
  c:header(false);c:header(true);c:menu(4);c:waiting()
  c.link=c.link-1;c:header(true)
  c:menu(5);c:intact()
  assert(c.net.blocked and c.net.state=="WORLD_CHANGED")
end

-- The menu and the selected host must remain the same through import.
for _,kind in ipairs({"end","guest request","bridge","instance","slot","source","different loaded"})do
  local h,c=pair()
  if kind=="different loaded" then
    h:play();h.otherSlot="wrong";h:step(4);h:sendTo(c);assert(h.net.blocked)
  else answer(h,c,4) end
  if kind=="end" then h.net.stop("host ended");h:sendTo(c)
  elseif kind=="guest request" then c:alter("autoload")
  elseif kind=="bridge" then c:header(true,("b"):rep(32))
  elseif kind=="instance" then c.instance=2
  elseif kind=="slot" then c:alter("target")
  elseif kind=="source" then c:alter("source") end
  c:menu(7);c:intact(kind=="slot");assert(c.net.blocked,kind)
end
for _,kind in ipairs({"before","timeout","offline","reconnected","pending","map","stop"})do
  local h,c=pair()
  answer(h,c,4)
  if kind=="before" then c.beforeStage=function(g)g.pending=true end
  else
    c.staging=function(g)
      if kind=="timeout" then g.now=g.now+6
      elseif kind=="offline" then g:header(false)
      elseif kind=="reconnected" then g:header(false);g:header(true)
      elseif kind=="pending" then g:alter("pending")
      elseif kind=="map" then g.noMap=true
      else h.net.stop("stopped during staging");h:sendTo(c) end
    end
  end
  c:menu(7);c:intact();assert(c.net.blocked,kind)
  if kind=="before" then assert(c.native==0) end
end
-- An initially valid H is too old by the end of a slow import. Replies
-- received in each stage renew it without any waiting inside the importer.
do
  local h,c=pair()
  answer(h,c,4)
  local function slow(g)
    g:sendTo(h)
    for i=0,5 do
      h:step(g.now+i*.5)
      h:sendTo(g)
    end
    g.now=g.now+2.5
  end
  c.beforeStage,c.staging,c.afterPublish=slow,slow,slow
  c:menu(7);c:imported();assert(c.now==14.5)
  connect(h,c,15)
end
-- H pins the host instance, so a later R from a different game is terminal.
do
  local h,c=pair()
  answer(h,c,4);c:menu(7);c:imported()
  c:play();c:step(8);c:step(18)
  c:feed(table.concat({"s7","R","H",transfer,c.image,("f"):rep(16),"1",("a"):rep(16),"-","1","0"},"\t").."\n")
  c:step(19);assert(c.net.blocked and not c.net.connected)
end
print("PASS host game clock, independent warmup, live challenge, guest menu, commit guard and normal READY")

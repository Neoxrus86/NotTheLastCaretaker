-- Two isolated Lua games, real append-only files in the runner's temporary
-- directory. Only Unreal slot queries and byte delivery are substituted.
-- The two network instances follow the same setup as world_session_spec.
-- Unlike calling setConnected directly, syncStart can invoke cargo:offline
-- multiple times per real link. A failed send must survive exactly one.
local dir=...
local Runtime=require("runtime_actor")
local iron="/Game/Data/Assets/Materials/DA_Material_Iron.DA_Material_Iron"
local mesh="/Game/Blueprints/BP_DynamicMeshActor.BP_DynamicMeshActor_C"
local function pid(i)return tostring(math.mininteger+i) end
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
  local n=assert(loadfile(dir.."/network.lua","t",env))()
  local c=Core.new({now=function()return a.now end,send=n.send,log=log},b.role)
  local w={GetAddress=function()return a.wid end}
  a.n,a.c=n,c
  a.dead=0
  function a:add(k,new)
    local item={pid=k}
    if not new then c:note(k) end
    c.cargo:stamp(c,k,"718")
    c:itemBegin(k,item,new)
  end
  c.api.cargoWorld=function()if c.connected and n.connected then return n.worldId end end
  c.api.hand=function()end
  c.api.grabbed=function()end
  c.api.label=function()return iron end
  c.api.itemCurrent=function(it,k)return it.pid==k and not it.done end
  c.api.describe=function()return {class=mesh,x=1,y=1,z=1,p=0,w=0,r=0,items=iron.."=1"} end
  c.api.cargoAllowed=Runtime.cargo
  c.api.canSpawn=function()return true end
  c.api.spawn=function()
    local k=pid(b.role=="C" and 399 or 799)
    c.cargo:stamp(c,k,"819")
    return k,{pid=k}
  end
  c.api.destroy=function(it)
    assert(not it.done)
    a.dead=a.dead+1
    it.done=true
    c:itemEnd(it.pid,0,iron)
  end
  a.chests=Chests.new({now=function()return a.now end,log=log})
  function a:start()
    local token=assert(n.prepare(b.slot))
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
        if n.syncLine(c,l,function() self.snapshots=self.snapshots+1;if c.tag=="H" then c:snapshot() end end) then return end
        self.received[#self.received+1]=l
        c:receive(l)
      end)
      c:tick()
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

local function count(rows,fragment)
  local n=0
  for _,s in ipairs(rows)do if s:find(fragment,1,true) then n=n+1 end end
  return n
end
local total,fail=0,{}
for _,kind in ipairs({"saved","H","C"})do
  for _,mode in ipairs({"delivered","lost","delayed","offline","unload"})do
    for _,read in ipairs({"none","H","C","both"})do
      if mode~="offline" or read=="both" or read=="C" then
        local h,g,t=pair()
        local k=pid(21)
        local id=kind=="saved" and k or kind..k
        if kind=="saved" then h:add(k);g:add(k) else (kind=="C" and g or h):add(k,true) end
        local function step(n)
          for _=1,n do t=t+.1;cycle(h,g,t) end
        end
        step(20)
        local a=assert(h.c.items[h.c:loc(id)])
        local item=assert(g.c.items[g.c:loc(id)])
        local function gone()
          item.done=true
          g.c:itemEnd(item.pid,mode=="unload" and 3 or 0,iron)
        end
        local seen=g.c.cargo.connection
        if mode~="offline" then gone() end
        local delayed
        if mode=="lost" then
          t=t+.6
          g:step(t)
          delayed=g.b:take()
          assert(delayed:find("D\t"..id.."\t",1,true))
        elseif mode=="delivered" then step(9) end
        h.b:online(false);g.b:online(false)
        if read=="H" or read=="both" then h:step(t+1) end
        if read=="C" or read=="both" then g:step(t+1) end
        if mode=="offline" then assert(not g.c.connected);gone() end
        h.b:online(true);g.b:online(true)
        t=linked(h,g,t+6)
        if delayed then h.b:inputBytes(delayed) end
        step(20)
        local d=count(h.received,"D\t"..id.."\t")
        local x=count(h.received,"m7\tX\t")
        local hw=count(h.logs,"cargo7 delete unconfirmed")
        local gw=count(g.logs,"cargo7 delete unconfirmed")
        local uncertain=mode=="lost" or mode=="delayed"
        local ok=h.dead==(mode=="delivered" and 1 or 0) and d==h.dead and g.dead==0
          and (mode=="delivered" and a.done or h.c.items[a.pid]==a and not a.done)
          and hw==(uncertain and 1 or 0) and gw==(mode=="offline" and 1 or 0)
          and x==((uncertain or mode=="delivered") and 1 or 0)
        total=total+1
        if not ok then
          fail[#fail+1]=("%s/%s/%s D=%d X=%d H=%d C=%d resets=%d"):format(
            kind,mode,read,d,x,hw,gw,g.c.cargo.connection-seen)
        end
      end
    end
  end
end
print("cargo7 soft reconnect with two file transports",total-#fail,total)
assert(#fail==0,table.concat(fail,"\n",1,math.min(9,#fail)))

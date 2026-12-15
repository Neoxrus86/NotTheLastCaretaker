-- Real diagnostic formatter and profile state machines. Native saves, time,
-- storage and the wire are isolated in memory. No global overrides.
local dir=(...) or "candidate"
local boxes=assert(loadfile(dir.."/boxes.lua","t"))()
local owner,other=("1"):rep(17),("2"):rep(17)
local base=owner.."/"..owner.."_"
local room=("b"):rep(32)
local now=0
local function text(s)return {ToString=function()return s end}end
local function side(role,slot)
  local x={slot=slot,lines={},sent={},stamp=1,age=.05,files={},opens=0}
  local function name()return "X:/fake/"..x.slot..".sav"end
  local function open(path,mode)
    x.opens=x.opens+1
    local s=x.files[path]
    if path==name() then assert(role=="H" and mode=="rb");s="synthetic"..x.stamp end
    if mode=="rb" and not s then return nil,nil,2 end
    local pos=0
    return {
      seek=function(_,how,n)
        if how=="end" then pos=#s else assert(how=="set");pos=n end
        return pos
      end,
      read=function(_,n)local data=s:sub(pos+1,pos+n);pos=pos+#data;return data end,
      write=function(_,data)assert(role=="C" and mode=="wb");x.files[path]=data;return true end,
      close=function()return true end
    }
  end
  local function rename(a,b)
    assert(role=="C" and x.files[a] and not x.files[b])
    x.files[b],x.files[a]=x.files[a],nil
    return true
  end
  local last={IsValid=function()return true end,UE4SSLastSeenUtc={Ticks=x.stamp},
    GetSlotName=function()return text(x.slot)end,
    GetFullSaveGamePath=function(_,k)assert(k==x.slot);return text(name())end}
  local game={IsValid=last.IsValid,HasPendingSaveGame=function()return false end,
    GetLastSaveGame=function()return last end,GetLastSaveSlotName=last.GetSlotName,
    GetTimeSinceLastSave=function()return x.age end}
  local env=setmetatable({os={clock=function()return now end,rename=rename},io={open=open},
    print=function(line)x.lines[#x.lines+1]=line end,
    FindFirstOf=function(k)assert(k=="VoyageGameStateSubsystem");return game end},{__index=_G})
  local D=assert(loadfile(dir.."/coop_diag.lua","t",env))()
  env.require=function(k)
    if k=="boxes" then return boxes end
    assert(k=="coop_diag")
    return D
  end
  local P=assert(loadfile(dir.."/guest_profile.lua","t",env))()
  D.bind(role,room,1)
  x.p=P.new({bag=function()return {}end,log=function()end,
    send=function(packet)x.sent[#x.sent+1]=packet end})
  x.p:link()
  function x:set(nextSlot)
    self.slot=nextSlot
    self.stamp=self.stamp+1
    last.UE4SSLastSeenUtc.Ticks=self.stamp
  end
  function x:tick()
    self.p:tick(now,role,{quiet=function()return true end})
    D.pump()
  end
  function x:rows(op)
    local result={}
    for _,line in ipairs(self.lines) do
      local fields=line:match(" event save "..op.." ([%d%- ]+)\n$")
      if fields then
        local row={}
        for n in fields:gmatch("%-?%d+")do row[#row+1]=tonumber(n) end
        result[#result+1]=row
      end
    end
    return result
  end
  function x:finish()
    D.finish()
    assert(#self.lines>=2 and self.lines[#self.lines]:find("skipped=0 invalid=0 failed=0",1,true))
    for _,line in ipairs(self.lines) do
      assert(line:match("^%[Coop%] diag7 v=1 role="..role.." run=%x+ link=%d+ n=%d+ t=%d+ "))
      assert(not line:find(("%d"):rep(17)) and not line:find(room,1,true)
        and not line:find("AutoSave",1,true) and not line:find("X:/",1,true))
    end
  end
  return x
end
local function advance(n,...)
  for i=1,n do
    now=now+.3
    for _,peer in ipairs({...})do peer:tick()end
  end
end
local bad=owner.."/"..other.."_AutoSave_0"
for _,case in ipairs({{"0",1},{"9",1},{"AutoSave_0",2},{"AutoSave_1",3},{"AutoSave_9",3},
    {"AutoSave_10",0},{"Foo_0",0},{"10",0},{"0",0,bad},{"1",0,"1/1_1"}})do
  local h=side("H",case[3] or base..case[1])
  advance(3,h)
  assert(#h:rows("h_base")==1 and h:rows("h_base")[1][1]==case[2])
  assert(#h.sent==0 and #h:rows("h_check")==0)
  h:finish()
end
local h,c=side("H",base.."8"),side("C",base.."0")
advance(12,h,c)
local function checkpoint(slot,kind,first)
  local ih,ic=#h.sent,#c.sent
  h:set(slot)
  advance(3,h,c)
  assert(#h.sent==ih+1)
  local msg=h.sent[ih+1]
  assert(c.p:receive(msg,"C",now))
  if first then c:set(base.."AutoSave_0") end
  advance(2,h,c)
  assert(#c.sent==ic+1 and h.p:receive(c.sent[ic+1],"H",now))
  local check,reply=h:rows("h_check")[ih+1],h:rows("h_reply")[ih+1]
  assert(check[2]==kind and check[3]==1 and reply[4]==kind and reply[3]==1)
  assert(check[1]==reply[1] and reply[2]==h:rows("h_send")[ih+1][2])
  for _,op in ipairs({"c_wait","c_store","c_reply"}) do
    assert(c:rows(op)[ic+1][1]==reply[2])
  end
  assert(c:rows("c_reply")[ic+1][2]==1)
  advance(6,h,c)
end
checkpoint(base.."AutoSave_0",2,true)
checkpoint(base.."8",1,false)
local reads=h.opens
for _,case in ipairs({{base.."AutoSave_1",3},{bad,0},{base.."AutoSave_10",0},{base.."Foo_0",0}}) do
  local i=#h:rows("h_check")
  h:set(case[1]);advance(5,h,c)
  local rows=h:rows("h_check")
  assert(#rows==i+1 and rows[i+1][2]==case[2] and rows[i+1][3]==2)
  assert(not h.p:receive(c.sent[2],"H",now))
  assert(#h.sent==2 and h.opens==reads and #h:rows("h_reply")==2)
end
assert(#c:rows("c_auto")==1)
c:set(base.."AutoSave_0");advance(3,c)
c:set(base.."AutoSave_1");advance(3,c)
c.p:link();advance(3,c)
local auto=c:rows("c_auto")
assert(#auto==4 and auto[1][1]==1 and auto[1][2]==0)
assert(auto[2][1]==1 and auto[2][2]==1 and auto[3][1]==1 and auto[3][2]==2)
assert(auto[4][1]==0 and auto[4][2]==0)
for _,invalid in ipairs({bad,other.."/"..other.."_AutoSave_0",base.."Foo_1"})do
  c:set(invalid);advance(3,c)
  assert(not c.p.user and #c:rows("c_auto")==4)
end
assert(#c.sent==2 and #c:rows("c_reply")==2 and #c:rows("h_reply")==0 and #h:rows("c_auto")==0)
local slots=h:rows("h_slot")
assert(#slots==2 and slots[1][1]==1 and slots[1][2]==10 and slots[2][1]==2 and slots[2][2]==8)
assert(#c:rows("h_slot")==0)
h:finish();c:finish()
local unknown=side("C",base.."AutoSave_0")
advance(5,unknown)
assert(not unknown.p.user and #unknown:rows("c_auto")==0 and #unknown.sent==0)
unknown:finish()
print("PASS diag7 manual, automatic, rotating and untrusted profile events, local auto distinct from p6")

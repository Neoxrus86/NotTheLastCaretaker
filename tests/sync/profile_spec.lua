-- Real profile codec and protocol, with an isolated file and synthetic game state.
local Profile=require("guest_profile")
local B=require("boxes")
local id=string.rep("1",17)
local slot=id.."/"..id.."_4"
local src="fixture.dat"
local function put(s)
  local f=assert(io.open(src,"wb"));assert(f:write(s));assert(f:close())
end
local function bag(name,slot,n)
  return {[slot]={path="/Game/Items."..name,n=n,flags=1,hex="caffee"}}
end
local function text(v)return {ToString=function()return v end} end
local state={stamp=1,slot=slot,valid=true,age=.05}
local function valid()return state.valid end
local last={IsValid=valid,GetSlotName=function()return text(state.slot)end,
  UE4SSLastSeenUtc={Ticks=1},
  GetFullSaveGamePath=function(_,k)return text("C:/fixture/"..k..".sav")end}
local game={IsValid=valid, GetLastSaveGame=function()return last end,HasPendingSaveGame=function()return false end,
  GetLastSaveSlotName=last.GetSlotName,GetTimeSinceLastSave=function()return state.age end}
function FindFirstOf(k)assert(k=="VoyageGameStateSubsystem");return game end
local open=io.open
io.open=function(name,how)
  if name=="C:/fixture/"..slot..".sav" or name=="C:/fixture/"..id.."/"..id.."_AutoSave_0.sav" then name=src end
  return open(name,how)
end
local function side(items)
  local a={items=items,tx={},changes=0,logs={}}
  a.p=Profile.new({
    send=function(s)assert(not s:find("/Game/",1,true));a.tx[#a.tx+1]=s end,
    log=function(s)a.logs[#a.logs+1]=s end,
    bag=function()return a.items end,
    replace=function(expected,new)
      assert(expected==B.format(a.items))
      a.changes=a.changes+1
      a.items=new;return true
    end})
  a.p:link()
  return a
end
local t=0
local host,personal=bag("Fabric",94,1),bag("Glass",92,2)
local h,c=side(host),side(personal)
local boxes={quiet=function()return true end}
local function run(steps)
  for i=1,steps do
    t=t+.27
    h.p:tick(t,"H",boxes);c.p:tick(t,"C",boxes)
    while #h.tx>0 do assert(c.p:receive(table.remove(h.tx,1),"C",t)) end
    while #c.tx>0 do assert(h.p:receive(table.remove(c.tx,1),"H",t)) end
  end
end
local function attempt(data,slotName,starting,role)
  Profile.arm(Profile.incoming(src,slotName or slot))
  local g=side(starting or host)
  for i=0,3 do g.p:early(t+i*.2,role or "C",true) end
  assert(g.changes==(data and 1 or 0))
  assert(B.format(g.items)==B.format(data or starting or host))
  g.p:link();g.p:early(t+1,"C",true)
  assert(g.changes==(data and 1 or 0))
  return g.logs[#g.logs]
end
local first=string.rep("!ABCD",60001)
put(first)
run(12)
assert(#c.logs==0)
last.UE4SSLastSeenUtc.Ticks=2
run(15)
assert(h.logs[#h.logs]:find("confirmed"))
attempt(personal)
attempt(nil,nil,bag("Else",3,1))
attempt(nil,nil,host,"H")
local id2=string.rep("2",17)
state.slot=id2.."/"..id2.."_5"
attempt(nil,state.slot)
state.slot=slot
put(first:sub(1,-2).."X")
attempt(nil)
put(first)
c.items=bag("After",3,1)
-- Ask from a new transport, without the cached successful ACK.
c.p:link()
run(10)
last.UE4SSLastSeenUtc.Ticks=3
run(12)
assert(h.logs[#h.logs]:find("skipped"))
attempt(personal)
put("new")
last.UE4SSLastSeenUtc.Ticks=4
run(12)
attempt(c.items)
put("busy")
boxes.quiet=function()return false end
last.UE4SSLastSeenUtc.Ticks=5
run(14)
attempt(nil)
assert(not c.p:receive("p6\tS\t../path\t0\t2","C",t))
assert(not c.p:receive("p6\tS\t"..string.rep("a",32).."\t"..string.rep("b",32).."\t1","H",t))
assert(not Profile.incoming(src,"../other"))
-- Only the guest advances to a native autosave slot. Keep the host on
-- its separate normal slot and simulate a transport restart in the middle.
boxes.quiet=function()return true end
local auto=id.."/"..id.."_AutoSave_0"
local function autoRun(n,guestSlot)
 for i=1,n do
  t=t+.27
  state.slot=slot;h.p:tick(t,"H",boxes)
  state.slot=guestSlot;c.p:tick(t,"C",boxes)
  while #h.tx>0 do assert(c.p:receive(table.remove(h.tx,1),"C",t)) end
  while #c.tx>0 do assert(h.p:receive(table.remove(c.tx,1),"H",t)) end
 end
 state.slot=slot
end
assert(not Profile.incoming(src,auto))
assert(Profile.incoming(src,auto,true).save==Profile.incoming(src,slot).save)
assert(not Profile.incoming(src,auto:sub(1,-2).."1",true))
local unknown=side(personal)
state.slot=auto
unknown.p:tick(t,"C",boxes)
assert(not unknown.p.user)
state.slot=slot
run(9)
c.p:link()
autoRun(12,auto)
put("after-auto")
last.UE4SSLastSeenUtc.Ticks=6
autoRun(18,auto)
assert(h.logs[#h.logs]:find("confirmed"))
attempt(c.items)
for _,name in ipairs({auto.."_1",id.."/"..id2.."_AutoSave_0",id2.."/"..id2.."_AutoSave_0",auto.."/.."})do
 state.slot=name
 t=t+.4
 c.p:tick(t,"C",boxes)
 assert(not c.p.user and not c.p.result)
end
state.slot=slot
run(8)
local prior=#h.logs
put("unsupported rotating slot")
last.UE4SSLastSeenUtc.Ticks=7
state.slot=auto:sub(1,-2).."1"
run(10)
assert(#h.logs==prior and not h.p.offer and not h.p.job)
put("selectable rotating host save")
state.slot=auto
run(12)
assert(h.logs[#h.logs]:find("confirmed for slot AutoSave_0",1,true))
state.slot=slot
assert(attempt(c.items):find("restored verified guest bag",1,true))
put("rotated without matching checkpoint")
assert(attempt(nil):find("cannot restore guest bag",1,true))
put("selectable rotating host save")
attempt(c.items)
state.slot=slot
put("manual host save after two autosaves")
last.UE4SSLastSeenUtc.Ticks=8
autoRun(18,auto)
assert(h.logs[#h.logs]:find("confirmed for slot 4"))
attempt(c.items)
-- Identical host bytes after a second save are a new event. The previous
-- ACK is stale, even if both the host image and host bag are unchanged.
local ack=c.p.result.line
local saved=c.items
c.items=bag("NewItem",4,1)
run(12)
last.UE4SSLastSeenUtc.Ticks=9
for i=1,12 do
  t=t+.27
  h.p:tick(t,"H",boxes);c.p:tick(t,"C",boxes)
  while #h.tx>0 do
    assert(not h.p:receive(ack,"H",t))
    assert(c.p:receive(table.remove(h.tx,1),"C",t))
  end
  while #c.tx>0 do assert(h.p:receive(table.remove(c.tx,1),"H",t)) end
end
assert(h.logs[#h.logs]:find("skipped for slot 4"))
attempt(saved)
-- A fresh event with the original bag may reuse the immutable profile.
c.items=saved
run(12)
last.UE4SSLastSeenUtc.Ticks=10
run(12)
assert(h.logs[#h.logs]:find("confirmed for slot 4"))

-- Read a full-size virtual file through the actual digest code without
-- allocating 64 MiB, waiting in real time, or retaining a real game file.
local full=64*1024*1024
local block=("G"):rep(32768)
local real,size,hands,reads=io.open,full,0,0
io.open=function(name,mode)
  if name~="C:/fixture/"..slot..".sav" and name~="virtual-image" then return real(name,mode) end
  assert(mode=="rb")
  hands=hands+1
  local pos=0
  return {
    seek=function(_,op,n)
      if op=="end" then pos=size else assert(op=="set");pos=n end
      return pos
    end,
    read=function(_,n)
      assert(n<=#block and pos+n<=size)
      pos=pos+n
      reads=reads+n
      return block:sub(1,n)
    end,
    close=function()hands=hands-1;return true end
  }
end
local function pulse(step)
  t=t+step
  reads=0
  h.p:tick(t,"H",boxes);c.p:tick(t,"C",boxes)
  assert(hands==0 and reads<=131072)
end
local function begin()
  last.UE4SSLastSeenUtc.Ticks=last.UE4SSLastSeenUtc.Ticks+1
  for i=1,12 do pulse(.08);if reads>0 then return end end
  error("no image scan")
end
begin()
-- Cancel mid-scan on a reconnect.
h.p:link();c.p:link()
for i=1,40 do pulse(.08) end
assert(not h.p.job and not h.p.offer and #h.tx==0)
begin()
size=full-1
pulse(.08)
assert(not h.p.job and h.logs[#h.logs]:find("image unavailable"))
size=full+1
last.UE4SSLastSeenUtc.Ticks=last.UE4SSLastSeenUtc.Ticks+1
for i=1,12 do pulse(.08) end
assert(not h.p.job and h.logs[#h.logs]:find("image unavailable") and #h.tx==0)
size=full
begin()
pulse(55)
assert(not h.p.job and h.logs[#h.logs]:find("image timed out") and #h.tx==0)
begin()
pulse(.08)
h.items=bag("NewHostBag",22,1)
for i=1,4 do pulse(.08) end
assert(not h.p.job and h.logs[#h.logs]:find("host changed") and #h.tx==0)
h.items=host
for i=1,40 do pulse(.08) end
begin()
for i=2,512 do pulse(.08) end
assert(#h.tx==1 and h.p.offer and h.p.offer.save==Profile.incoming("virtual-image",slot).save)
assert(hands==0)
local firstOffer=table.remove(h.tx,1)
local wrong=firstOffer:gsub("\t%d+\t(%x+)$","\t50001\t%1")
assert(wrong~=firstOffer and not c.p:receive(wrong,"C",t))
assert(c.p:receive(firstOffer,"C",t))
for i=1,12 do pulse(.08) end
assert(#c.tx==1)
local reply=table.remove(c.tx,1)
-- Simulate a lost ACK. Retransmission carries the original operation token.
for i=1,10 do pulse(.08) end
assert(#h.tx==1 and c.p:receive(table.remove(h.tx,1),"C",t))
assert(#c.tx==1 and table.remove(c.tx,1)==reply and h.p:receive(reply,"H",t))
assert(h.logs[#h.logs]:find("confirmed for slot 4"))
print("PASS 64 MiB checkpoint, bounded reads, cancellation, stable inventory, fresh and repeated ACKs")
io.open=open
print("PASS local guest checkpoints, exact-file rollback, transitions, busy and foreign save guards")

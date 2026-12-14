-- Read-only regression harness for the current ST4 candidate. Only fake UE
-- objects are used. The production adapter and codec are loaded from disk.
local root=(...) or debug.getinfo(1,"S").source:sub(2):match("^(.*)[/\\]").."/../st4"
local function read(file)
  local f=assert(io.open(root.."/"..file,"rb"))
  local s=f:read("*a"):gsub("\r\n","\n")
  f:close()
  return s
end
local function module(name,env)
  return assert(load(read("candidate/"..name..".lua"),"@"..name,"t",env or _G))()
end
local B=module("boxes")
local C=module("chests",setmetatable({require=function(n) assert(n=="boxes") return B end},{__index=_G}))
local world=read("candidate/world_sync.lua")
local code=read("containers.lua"):gsub("%s+$","")
local _,initial=assert(world:find("local xa = {",1,true))
local stop=assert(world:find("-- Stage every changed asset",initial,true))
local begin=assert(world:find("local itemPath = {}",initial,true))
local tests,failed=0,{}
local function test(name,f)
  tests=tests+1
  local ok,e=pcall(f)
  if not ok then failed[#failed+1]=name.." -> "..tostring(e) end
end
local function check(a,b)
  local s,t=B.format(a),B.format(b)
  assert(s==t,"observed "..s.." expected "..t)
end
local function item(n,k,flags,hex)
  k=k or "A"
  return {path="/Game/Items/"..k.."."..k,n=n,flags=flags or 0,hex=hex or ""}
end
local function slot(...) return {[0]=item(...)} end
local function copy(t) return assert(B.parse(B.format(t))) end
local function ident(e)return e.path.."|"..e.hex.."|"..e.flags end
local function conservation(base,mine,theirs,out,cap)
  local counts={}
  local function add(t,q)
    for k,v in pairs(t) do
      assert(k>=0 and k<cap and v.n>0 and v.n<=1000000)
      local id=ident(v)
      counts[id]=(counts[id] or 0)+v.n*q
    end
  end
  add(mine,1) add(theirs,1) add(base,-1) add(out,-1)
  for k,n in pairs(counts) do assert(n==0,"lost or duplicated "..k.." count="..n) end
end
test("production adapter embedded",function() assert(world:find(code,1,true),"rerun integrate.py") end)
test("paint unregister",function()
  assert(world:find("boxes:add(reg.box",1,true) and world:find("boxes:remove(reg.box)",1,true))
end)
test("two concurrent withdrawals beyond count",function()
  assert(not C.merge(slot(5),slot(2),slot(2),4))
  assert(not C.merge(slot(1),{}, {},4))
  check(C.merge(slot(5),slot(4),slot(1),4),{})
end)
test("split competing additions without stack inflation",function()
  check(C.merge(slot(1),slot(3),slot(4),2),{[0]=item(3),[1]=item(3)})
  assert(not C.merge(slot(1),slot(3),slot(4),1))
  check(C.merge({},slot(1),slot(1,"B"),2),{[0]=item(1),[1]=item(1,"B")})
  assert(not C.merge({},slot(1),slot(1,"B"),1))
end)
test("conflicting metadata",function()
  assert(not C.merge(slot(1),slot(1,"A",5),slot(1,"A",0,"12"),3))
end)
test("exhaustive two-slot conservation",function()
  local vals={false,item(1),item(2),item(1,"A",1,"ab"),item(1,"B")}
  local states={}
  for _,x in ipairs(vals) do for _,y in ipairs(vals) do
    local t={}
    if x then t[0]=x end
    if y then t[1]=y end
    states[#states+1]=t
  end end
  local accepted,total=0,0
  for _,base in ipairs(states) do for _,mine in ipairs(states) do for _,theirs in ipairs(states) do
    for cap=2,3 do
      local out=C.merge(base,mine,theirs,cap)
      total=total+1
      if out then
        conservation(base,mine,theirs,out,cap)
        accepted=accepted+1
      end
    end
  end end end
  print(("slot conservation: %d valid merges / %d combinations, remainder rejected"):format(accepted,total))
end)
local blobs={}
for _,k in ipairs({"A","B","C","Fabric","Glass"}) do
  local a={name=k,path=item(1,k).path,MaxStackCount=k=="Fabric" and 20 or 10}
  function a:GetFName() return {ToString=function()return self.name end} end
  function a:IsA(cls) return cls=="VoyageItem" end
  blobs[a.path]=a
end
local function wrap(x) return {get=function()return x end} end
local function inventory(t)
  local o={slots=copy(t),Items={},Type=1,read=0,add=0,remove=0}
  function o.Items:ForEach(f)
    o.read=o.read+1
    if o.failRead and o.failRead(o.read) then error("engine transient read") end
    for k,v in pairs(o.slots) do
      if o.truncated then return end
      local bytes={}
      for i=1,#v.hex,2 do bytes[#bytes+1]=tonumber(v.hex:sub(i,i+1),16) end
      local e={Data={ItemCount=v.n,Flags=v.flags,ItemData=bytes},AssetName=blobs[v.path]:GetFName()}
      f(wrap(k),wrap(e))
    end
  end
  function o:GetAllItems() return blobs end
  function o:GetNumOccupiedSlots() local n=0 for _ in pairs(self.slots)do n=n+1 end return n end
  function o:GetTotalNumItems() local n=0 for _,s in pairs(self.slots)do n=n+s.n end return n end
  function o:GetTotalNumSlots() return 4 end
  function o:IsValidSlotIndex(k) return k>=0 and k<4 and k%1==0 end
  function o:RemoveSlot(k,n)
    self.remove=self.remove+1
    if self.failRemove and self.failRemove(self.remove,k) then return false end
    local s=self.slots[k]
    if not s or s.n~=n then return false end
    self.slots[k]=nil
    return true
  end
  function o:AddToSlot(a,k,d)
    self.add=self.add+1
    if self.failAdd and self.failAdd(self.add,k,a,d) then return 0 end
    if not self:IsValidSlotIndex(k) or self.slots[k] then return 0 end
    local hex=""
    for _,b in ipairs(d.ItemData or {}) do hex=hex..("%02x"):format(b) end
    self.slots[k]={path=a.path,n=d.ItemCount,flags=d.Flags,hex=hex}
    if self.partial and self.add==1 then self.slots[k].n=1 return 1 end
    return d.ItemCount
  end
  return o
end
local function fixture(chest,bag)
  local inv,private=inventory(chest),inventory(bag or {})
  local h={a={InitialLootSpawned=false},inv=inv}
  local W={controller={GetInventoryComponent=function(_,typ)assert(typ==1)return private end}}
  local logs={}
  local function log(msg) logs[#logs+1]=msg end
  local function try(f,...)
    local ok,v,w=pcall(f,...)
    if ok then return v,w end
    log("caught "..tostring(v))
  end
  local xa={now=function()return 1 end,log=log,send=function()end,distance=function()return 0 end}
  local env=setmetatable({xa=xa,try=try,W=W,Boxes=B,log=log,ok=function(x)return x~=nil end,
    dying=function() return false end,asset=function(p) return blobs[p] end,
    StaticFindObject=function(p) if p=="/Script/Voyage.VoyageItem" then return "VoyageItem" end end,
    path=function(a)return a.path end},{__index=_G})
  assert(load(world:sub(begin,stop-1)..code,"@adapter","t",env))()
  return xa,h,private,logs
end
local A={[0]=item(2,"A",1,"00ff"),[2]=item(4,"B",2,"1234"),[3]=item(1,"C")}
local T={[0]=item(3,"B",1,"01"),[2]=item(5,"A",3,"ab"),[3]=item(1,"C")}
test("verified happy path",function()
  local xa,h=fixture(A)
  assert(xa.write(h,T))
  check(h.inv.slots,T)
  assert(h.a.InitialLootSpawned==true and h.inv.remove==2 and h.inv.add==2)
  assert(xa.write(h,T) and h.inv.remove==2)
end)
test("reject invalid destination before mutation",function()
  local xa,h=fixture(A)
  for _,dest in ipairs({slot(90),slot(1,"notloaded"),{[4]=item(1)}}) do
    assert(not xa.write(h,dest) and h.inv.remove==0)
    check(h.inv.slots,A)
  end
end)
test("incomplete map must not report an empty chest",function()
  local xa,h=fixture(A)
  h.inv.truncated=true
  assert(not xa.read(h),"read accepted inconsistent slot count")
end)
for name,setup in pairs({
  remove1=function(v)v.failRemove=function(n)return n==1 end end,
  remove2=function(v)v.failRemove=function(n)return n==2 end end,
  add1=function(v)v.failAdd=function(n)return n==1 end end,
  add2=function(v)v.failAdd=function(n)return n==2 end end,
  partial=function(v)v.partial=true end,
  exception=function(v)v.failAdd=function(n)if n==2 then error("rejected")end end end,
  readOnce=function(v)v.failRead=function(n)return n==4 end v.failAdd=function(n)return n==2 end end,
  rollbackAdd=function(v)v.failAdd=function(n)return n==2 or n==3 end end,
}) do
  test("restore on "..name,function()
    local xa,h=fixture(A)
    setup(h.inv)
    assert(not xa.write(h,T))
    check(h.inv.slots,A)
    assert(h.a.InitialLootSpawned==false)
  end)
end
test("isolated recovery after permanent slot rejection",function()
  local xa,h,_,logs=fixture(A)
  h.inv.failAdd=function(n,k)return k==0 end
  assert(not xa.write(h,T))
  assert(h.inv.slots[3] and h.inv.slots[2],"a second unaffected slot was lost")
  check({[2]=h.inv.slots[2],[3]=h.inv.slots[3]},{[2]=A[2],[3]=A[3]})
  assert(table.concat(logs," "):find("restored=false",1,true))
end)
test("undo must conserve flags",function()
  local xa,h,p=fixture({},slot(2,"A",2))
  assert(not xa.undo(slot(1,"A",2),slot(1,"A",3),{}))
  check(p.slots,slot(2,"A",2))
end)
test("reject repacking during proof window",function()
  local now={[0]=item(1),[2]=item(1,"A",1,"ab")}
  local xa,h,p=fixture({},now)
  assert(not xa.undo({[1]=item(1,"A",1,"ab")},slot(1),{}))
  check(p.slots,now)
end)
test("reject unrelated same-item rearrangement",function()
  local now={[0]=item(2),[2]=item(1)}
  local xa,h,p=fixture({},now)
  assert(not xa.undo({[1]=item(2)},slot(1),{}))
  check(p.slots,now)
end)
local function deny(old,new,proof,now,snapshot,setup)
  local xa,h,p,logs=fixture(new,now)
  local c=C.new(xa)
  c:add("k",h)
  local b=c.boxes.k
  b.base,b.initial,b.rev=B.format(old),B.format(old),1
  b.pending={seq=4,cur=B.format(new),prev=B.format(old),proof=proof}
  if setup then setup(h.inv,p) end
  b.authority="123-456-1"
  local result=c:receive({"c","S","k","2","4","deny",B.format(snapshot),b.authority,c.session})
  return result,h.inv.slots,p.slots,b.blocked,logs
end
for name,direction in pairs({deposit={{},slot(2),slot(2),{}},withdraw={slot(2),{}, {},slot(2)}})do
  local old,new,proof,now=table.unpack(direction)
  local alt=slot(1,"B")
  test("explicit "..name.." denial",function()
    local ok,chest,bag=deny(old,new,proof,now,alt)
    assert(ok)
    check(chest,alt)
    check(bag,proof)
  end)
  test("denied "..name.." chest fails",function()
    local ok,chest,bag,blocked=deny(old,new,proof,now,alt,function(v)
      v.failAdd=function(n)return n==1 end
    end)
    assert(not ok and blocked)
    check(chest,new)
    check(bag,now)
  end)
  test("denied "..name.." bag fails",function()
    local ok,chest,bag,blocked=deny(old,new,proof,now,alt,function(v,p)
      p.failAdd=function(n)return n==1 end
      p.failRemove=function(n)return n==1 end
    end)
    assert(not ok and blocked)
    check(chest,new)
    check(bag,now)
  end)
end
test("reloading the same host chest cannot replay an acknowledged edit",function()
  local xa,h=fixture({})
  local host=C.new(xa)
  host:reset(true)
  host:add("k",h)
  local requests={}
  xa.send=function(...)requests[#requests+1]={...}end
  assert(host:receive({"c","Q","k","123-456-1.1","0"}))
  local rev=requests[#requests][4]
  local edit={"c","E","k","10",tostring(rev),B.format(slot(2)),host.instance,"123-456-1.1"}
  assert(host:receive(edit))
  check(h.inv.slots,slot(2))
  local last=host.boxes.k.rev
  host:remove("k")
  local v={a={},inv=inventory(slot(3,"C"))}
  host:add("k",v)
  host:receive(edit)
  check(v.inv.slots,slot(3,"C"))
  assert(host:receive({"c","Q","k","123-456-1.1","0"}))
  assert(host.boxes.k.rev>last,"revision rolled back on load")
end)
print(("ST4 simulated chest adapter: %d passed / %d, %d failed"):format(tests-#failed,tests,#failed))
for _,msg in ipairs(failed)do print("FAIL "..msg) end
assert(#failed==0)

-- Guard the two-inventory transfer against an intervening native change.
local oldTests=tests
test("pair refuses alias handles",function()
  local xa,h=fixture(slot(4))
  h.inv.GetAddress=function()return 12 end
  h.a.GetAddress=function()return 13 end
  local y={inv={GetAddress=function()return 12 end},a={GetAddress=function()return 14 end}}
  assert(not xa.distinct(h,y))
  y.inv.GetAddress=function()return 15 end
  assert(xa.distinct(h,y))
  y.a=h.a
  assert(not xa.distinct(h,y))
end)
test("pair cannot write with stale initial snapshot",function()
  local xa,h=fixture(slot(4))
  assert(not xa.write(h,slot(2),B.format(slot(3))))
  assert(not xa.write(h,{[2]=item(2)},B.format(slot(4))))
  h.personal=true
  assert(not xa.write(h,slot(2),B.format(slot(4))))
  assert(h.inv.remove==0 and h.inv.add==0)
  check(h.inv.slots,slot(4))
end)
test("pair restores an empty slot on native rejection",function()
  local xa,h=fixture(slot(4))
  h.inv.failAdd=function(n)return n==1 end
  assert(not xa.write(h,slot(2),B.format(slot(4))))
  check(h.inv.slots,slot(4))
  assert(h.inv.remove==1 and h.inv.add==2)
end)
test("pair preserves external edits between RemoveSlot and AddToSlot",function()
  local xa,h=fixture(slot(4))
  local remove=h.inv.RemoveSlot
  h.inv.RemoveSlot=function(self,...)
    assert(self.remove==0 and remove(self,...))
    self.slots=slot(5,"B");return true
  end
  assert(not xa.write(h,slot(2),B.format(slot(4))))
  check(h.inv.slots,slot(5,"B"))
  assert(h.inv.remove==1 and h.inv.add==0)
end)
test("pair preserves replaced slot on failed AddToSlot",function()
  local xa,h=fixture(slot(4))
  h.inv.failAdd=function()h.inv.slots=slot(6,"C");return true end
  assert(not xa.write(h,slot(2),B.format(slot(4))))
  check(h.inv.slots,slot(6,"C"))
  assert(h.inv.remove==1 and h.inv.add==1)
end)
for _,mode in ipairs({"steady","restore","changed","unreadable"})do
  test("pair over production adapter "..mode,function()
    local xa,h=fixture(slot(4))
    local d={a={},inv=inventory(slot(3))}
    for i,o in ipairs({h.a,h.inv,d.a,d.inv})do o.GetAddress=function()return i end end
    local host=C.new(xa)
    host:reset(true)
    host:add("A",h);host:add("B",d)
    local reply
    xa.send=function(...)reply={...}end
    local peer="123-456-1.1"
    for _,k in ipairs({"A","B"})do assert(host:receive({"c","Q",k,peer,"0"}))end
    if mode=="restore" then d.inv.failAdd=function(n)return n==1 end
    elseif mode=="changed" then d.inv.failAdd=function()d.inv.slots=slot(7,"B");return true end
    elseif mode=="unreadable" then d.inv.failRead=function()return d.inv.add>0 end end
    local req={"c","T","A","B","10","1,1,0,0,2",host.instance,peer}
    assert(host:receive(req))
    local expected=mode=="steady" and "ok" or mode=="restore" and "deny" or "fault"
    assert(reply[6]==expected,tostring(reply[6]))
    check(h.inv.slots,slot(mode=="restore" and 4 or 2))
    check(d.inv.slots,mode=="restore" and slot(3) or mode=="changed" and slot(7,"B") or slot(5))
    local writes=h.inv.add+d.inv.add
    assert(not host:receive(req) and reply[6]==expected and h.inv.add+d.inv.add==writes)
  end)
end
for _,msg in ipairs(failed)do print("FAIL "..msg) end
print(("Pair adapter %d/%d"):format(tests-oldTests-#failed,tests-oldTests))
assert(#failed==0)

-- The guest makes a second native move before the first receipt arrives.
-- Only engine storage/time and packet delivery are simulated. Both ends
-- run the real chest protocol, adapter, inverse and inventory readback.
local beforeFollow=tests
local function stack(n)return n>0 and slot(n,"A",2,"a1") or {}end
local function followScene(chest,bag,other)
  local now=0
  local function side(host,private)
    local xa,h,p,logs=fixture(chest,private)
    local x={a=h.a,inv=h.inv,bag=p,out={},logs=logs,api=xa}
    p.address=host and 7 or 8
    function p:GetAddress()return self.address end
    function p:GetTotalNumSlots()return 100 end
    function p:IsValidSlotIndex(k)return k>=0 and k<100 end
    xa.now=function()return now end
    xa.send=function(...)
      local f={...};for i,v in ipairs(f)do f[i]=tostring(v) end
      x.out[#x.out+1]=f
    end
    x.book=C.new(xa)
    x.book:reset(host)
    x.book:add("A",x)
    x.box=x.book.boxes.A
    function x:take(msg)
      local f=assert(table.remove(self.out,1))
      assert(f[2]==msg)
      return f
    end
    function x:poll(dt)
      now=now+dt
      self.book:tick(now)
    end
    function x:move(shared,personal)
      self.inv.slots,self.bag.slots=stack(shared),stack(personal)
    end
    return x
  end
  local g,h=side(false,bag),side(true,other)
  g:poll(5.1)
  assert(h.book:receive(g:take("Q")))
  assert(g.book:receive(h:take("S")))
  assert(g.box.bag and g.box.base and g.book:quiet())
  return g,h
end
local function nextAck(g,h,status)
  local req=g:take("E")
  assert(h.book:receive(req))
  local ack=h:take("S")
  assert(ack[6]==status)
  return ack
end
local function report(g,h,label)
  local n=0
  for _,t in ipairs({g.bag.slots,h.bag.slots,h.inv.slots})do
    for _,v in pairs(t) do if v.path==item(1).path then n=n+v.n end end
  end
  print(("Chest follow %s total=%s suspended=%s"):format(label,n,tostring(not not g.box.blocked)))
  assert(g.book:quiet() and not g.box.blocked and #g.out==0,table.concat(g.logs," / "))
  check(g.inv.slots,h.inv.slots)
  return n
end
for _,when in ipairs({"before","after","denied first","returned"})do
  test("withdraw twice, host takes last unit "..when,function()
    local total=when=="returned" and 1 or 2
    local g,h=followScene(stack(total),{},{})
    g:move(total-1,1);g:poll(.18)
    if when=="before" then h:move(1,1)
    elseif when~="after" then h:move(0,total) end
    local ack=nextAck(g,h,(when=="before" or when=="after") and "ok" or "deny")
    if when=="after" then h:move(0,1) end
    if when=="returned" then g:move(1,0) else g:move(0,2) end
    g:poll(.18)
    g.book:receive(ack)
    if when=="after" then
      local deny=nextAck(g,h,"deny")
      g.book:receive(deny)
      local adds,removes=g.bag.add,g.bag.remove
      assert(not g.book:receive(deny) and adds==g.bag.add and removes==g.bag.remove)
    end
    assert(report(g,h,when)==total)
    assert(not next(h.inv.slots))
    if when=="returned" then assert(g.bag.add==0 and g.bag.remove==0) end
  end)
end
for _,when in ipairs({"before","after"})do
  test("deposit twice into contested slot "..when,function()
    local g,h=followScene({},stack(2),slot(1,"B"))
    g:move(1,1);g:poll(.18)
    if when=="before" then h.inv.slots,h.bag.slots=slot(1,"B"),{} end
    local ack=nextAck(g,h,"ok")
    g:move(2,0)
    if when=="after" then h.inv.slots,h.bag.slots=slot(1,"B"),stack(1) end
    g.book:receive(ack)
    if when=="after" then g.book:receive(nextAck(g,h,"deny")) end
    assert(report(g,h,"put "..when)==2)
    check(g.bag.slots,stack(1))
    assert(h.inv.slots[0].path==item(1,"B").path)
  end)
end
for _,first in ipairs({"ok","deny"})do
  test("separate bag slots 95+96, host 94, first "..first,function()
    local g,h=followScene(stack(3),{},{})
    local function at(s,n)return {[s]=item(n,"A",2,"a1")}end
    g.inv.slots,g.bag.slots=stack(2),at(95,1)
    g:poll(.18)
    if first=="deny" then
      h.inv.slots,h.bag.slots={},at(94,3)
      h:poll(.08)
      local sync=h:take("S")
      assert(sync[4]=="2" and sync[6]=="sync" and sync[7]=="-" and not g.book:receive(sync))
    end
    local ack=nextAck(g,h,first)
    g.inv.slots,g.bag.slots[96]={},item(2,"A",2,"a1")
    g:poll(.18)
    if first=="ok" then h.inv.slots,h.bag.slots={},at(94,2) end
    g:poll(.32)
    g.book:receive(ack)
    if first=="ok" then
      h:poll(.08)
      local sync=h:take("S")
      assert(sync[4]=="3" and sync[6]=="sync" and sync[7]=="-" and not g.book:receive(sync))
      local deny=nextAck(g,h,"deny")
      g:poll(.61)
      g.book:receive(deny)
    end
    assert(report(g,h,"95+96 first "..first)==3)
    check(g.bag.slots,first=="ok" and at(95,1) or {})
    assert(not next(h.inv.slots) and g.bag.add==0 and g.bag.remove==(first=="ok" and 1 or 2))
  end)
end
test("guest puts Fabric 1+2 from 81 while host puts Glass from 93",function()
  local function fabric(n)return item(n,"Fabric",2,"a1")end
  local function glass()return item(1,"Glass",1,"")end
  local g,h=followScene({},{[81]=fabric(12)},{[93]=glass()})
  g.inv.slots,g.bag.slots={[0]=fabric(1)},{[81]=fabric(11)}
  g:poll(.18)
  assert(g.out[1][2]=="E" and g.out[1][5]=="1")
  g.inv.slots,g.bag.slots={[0]=fabric(3)},{[81]=fabric(9)}
  g:poll(.18)
  h.inv.slots,h.bag.slots={[0]=glass()},{}
  h:poll(.08)
  local sync=h:take("S")
  assert(sync[4]=="2" and sync[6]=="sync" and sync[7]==B.format({[0]=glass()}))
  assert(not g.book:receive(sync))
  g:poll(.18)
  local ack=nextAck(g,h,"ok")
  local target={[0]=glass(),[1]=fabric(1)}
  assert(ack[4]=="3" and ack[7]==B.format(target))
  local ok=g.book:receive(ack)
  print(("Chest follow 81+93 Fabric=%d confirmed=%s"):format(
    g.bag.slots[81].n+h.inv.slots[1].n,tostring(ok)))
  assert(ok and g.book:quiet() and #g.out==0 and not g.book:receive(ack))
  check(g.inv.slots,target);check(h.inv.slots,target)
  check(g.bag.slots,{[81]=fabric(11)});check(h.bag.slots,{})
  assert(g.bag.add==1 and g.bag.remove==1)
end)
for _,when in ipairs({"first","second"})do
  for _,mode in ipairs({"new bag","recipe","changed stack","third chest","repack","lost identity",
      "extra item","new handle","expired","unreadable","flags","refused"})do
    test("no blind inverse on "..when.." denial: "..mode,function()
      local g,h=followScene(stack(2),{},{})
      g:move(1,1);g:poll(.18)
      if when=="first" then h:move(0,2) end
      local ack=nextAck(g,h,when=="first" and "deny" or "ok")
      g:move(0,2)
      if when=="second" then
        h:move(0,1)
        assert(g.book:receive(ack))
        ack=nextAck(g,h,"deny")
      end
      if mode=="new bag" then g.bag.address=21
      elseif mode=="lost identity" then g.bag.address=nil
      elseif mode=="recipe" then assert(g.book:source("A",g,g.api.now(),true))
      elseif mode=="changed stack" then g.bag.slots=stack(3)
      elseif mode=="third chest" then
        local other={a={},inv=inventory(stack(1))}
        g.book:add("B",other)
        g.book.boxes.B.base="-"
      elseif mode=="repack" then g.bag.slots={[1]=item(2,"A",2,"a1")}
      elseif mode=="extra item" then g.bag.slots[1]=item(1,"B")
      elseif mode=="flags" then g.bag.slots[0].flags=3
      elseif mode=="new handle" then g.box.h={a=g.a,inv=g.inv}
      elseif mode=="expired" then g:poll(4)
      elseif mode=="unreadable" then g.bag.truncated=true
      elseif mode=="refused" then g.bag.failRemove=function()return true end end
      local bag,chest=copy(g.bag.slots),copy(g.inv.slots)
      assert(not g.book:receive(ack) and g.box.blocked and not g.book:quiet())
      check(g.bag.slots,bag)
      check(g.inv.slots,chest)
      assert(g.bag.add==0 and g.bag.remove==(mode=="refused" and 1 or 0))
    end)
  end
end
test("cannot observe a second bag gesture in a new session",function()
  local g,h=followScene(stack(2),{},{})
  g:move(1,1);g:poll(.18)
  h:move(0,2)
  local ack=nextAck(g,h,"deny")
  g:move(0,2)
  g.book:reset(false);h.book:reset(true)
  assert(not g.book:receive(ack))
  g:poll(.2)
  assert(h.book:receive(g:take("Q")))
  assert(not g.book:receive(h:take("S")) and g.box.blocked)
  assert(g.bag.add==0 and g.bag.remove==0)
  check(g.bag.slots,stack(2))
end)
test("receipt after a failed bag reversal restores only this guest chest",function()
  local g,h=followScene({},stack(2),slot(1,"B"))
  g:move(1,1);g:poll(.18)
  local ack=nextAck(g,h,"ok")
  g:move(2,0)
  h.inv.slots,h.bag.slots=slot(1,"B"),stack(1)
  assert(g.book:receive(ack))
  local deny=nextAck(g,h,"deny")
  g.bag.failAdd=function()return true end
  assert(not g.book:receive(deny) and g.box.blocked)
  check(g.inv.slots,stack(2));check(g.bag.slots,{})
  check(h.inv.slots,slot(1,"B"));check(h.bag.slots,stack(1))
end)
test("duplicate snapshots and missing first receipt cannot replay a move",function()
  local g,h=followScene(stack(2),{},{})
  g:move(1,1);g:poll(.18)
  local lost=nextAck(g,h,"ok")
  h:move(0,1)
  g:move(0,2)
  g:poll(1.31)
  assert(not h.book:receive(g:take("E")))
  local resent=h:take("S")
  assert(resent[6]=="ok" and resent[7]=="-")
  assert(g.book:receive(resent))
  assert(not g.book:receive(lost) and not g.book:receive(resent))
  assert(report(g,h,"retry")==2 and g.bag.remove==1)
end)
test("asset changes during receipt cannot erase a different bag slot",function()
  local g,h=followScene(stack(2),{},{})
  g:move(1,1);g:poll(.18)
  local ack=nextAck(g,h,"ok")
  g:move(0,2);h:move(0,1)
  assert(g.book:receive(ack))
  local deny=nextAck(g,h,"deny")
  local write=g.api.write
  g.api.write=function(handle,...)
    if handle.personal then g.bag.slots[1]=item(1,"B") end
    return write(handle,...)
  end
  assert(not g.book:receive(deny) and g.box.blocked)
  assert(g.bag.remove==0 and g.bag.add==0 and g.bag.slots[1].path==item(1,"B").path)
end)
for _,e in ipairs(failed)do print("FAIL "..e)end
print(("Chest follow %d/%d passed"):format(tests-beforeFollow-#failed,tests-beforeFollow))
assert(#failed==0)

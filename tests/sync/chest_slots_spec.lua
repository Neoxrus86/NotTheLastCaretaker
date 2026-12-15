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
local C=module("chests",setmetatable({require=function(n)
  if n=="coop_diag" then return require(n) end
  assert(n=="boxes")
  return B
end},{__index=_G}))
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
test("personal bag changes between replace check and write",function()
  local xa,_,bag=fixture({},slot(4))
  local before=B.format(slot(4))
  local read=xa.read
  local calls=0
  xa.read=function(h)
    assert(h.inv==bag and h.personal)
    local result=read(h)
    calls=calls+1
    if calls==1 then bag.slots=slot(3,"C",1,"aa") end
    return result
  end
  assert(not xa.replace(before,slot(2)))
  assert(bag.add==0 and bag.remove==0)
  check(bag.slots,slot(3,"C",1,"aa"))
end)
test("personal bag with the expected contents remains writable",function()
  local xa,_,bag=fixture({},slot(4))
  assert(xa.replace(B.format(slot(4)),slot(2)))
  check(bag.slots,slot(2))
end)

for _,mode in ipairs({"other asset","same asset different data","unexpected count","rejected removal","other slot","partial change","during recovery"}) do
  test("preserve intervening native change on "..mode,function()
    local initial,target=slot(4),slot(2,"B",1,"ff")
    if mode=="other slot" then initial[2],target[2]=item(3),item(1,"B") end
    local xa,h=fixture(initial)
    local inv=h.inv
    local replacement=item(3,"C")
    if mode=="same asset different data" then replacement=item(2,"B",1,"ee")
    elseif mode=="unexpected count" then replacement=item(1,"B",1,"ff") end
    local foreign=0
    if mode=="rejected removal" then
      inv.failRemove=function(n,k)
        if n==1 then inv.slots[k]=replacement;return true end
      end
    elseif mode=="partial change" or mode=="during recovery" then
      local add,remove=inv.AddToSlot,inv.RemoveSlot
      inv.AddToSlot=function(self,a,k,d)
        if self.add==0 then
          self.add=1
          self.slots[k]=mode=="partial change" and replacement or item(1,"B",1,"ff")
          return 1
        end
        return add(self,a,k,d)
      end
      inv.RemoveSlot=function(self,k,n)
        local ok=remove(self,k,n)
        if mode=="during recovery" and self.remove==2 then self.slots[k]=replacement end
        return ok
      end
    else
      inv.failAdd=function(n,k)
        if n==1 then
          foreign=mode=="other slot" and 2-k or k
          inv.slots[foreign]=replacement
          return true
        end
      end
    end
    assert(not xa.write(h,target))
    initial[foreign]=replacement
    check(inv.slots,initial)
    assert(inv.remove==((mode=="during recovery" or mode=="other slot") and 2 or 1))
    if mode=="during recovery" then assert(inv.add==1) end
  end)
end

-- A successful RemoveSlot may replace a later slot before it is removed.
-- Selecting the second key at runtime keeps the test independent of pairs().
for _,personal in ipairs({false,true})do
  for _,mode in ipairs({"asset","flags","data","vacated","unreadable"})do
    test("verify next removal "..mode.." personal="..tostring(personal),function()
      local initial={[0]=item(3,"A",1,"ab"),[2]=item(3,"A",1,"ab")}
      local target={[0]=item(1,"B"),[2]=item(1,"B")}
      local xa,h,bag=fixture(initial,initial)
      local inv=personal and bag or h.inv
      local remove=inv.RemoveSlot
      local expected=copy(initial)
      function inv:RemoveSlot(k,n)
        local ok=remove(self,k,n)
        if ok and self.remove==1 then
          local other=2-k
          if mode=="unreadable" then
            local once=self.read+1
            self.failRead=function(i)return i==once end
          else
            local replacement
            if mode=="asset" then replacement=item(n,"C",1,"ab")
            elseif mode=="flags" then replacement=item(n,"A",2,"ab")
            elseif mode=="data" then replacement=item(n,"A",1,"cd") end
            self.slots[other]=replacement
            expected[other]=replacement
          end
        end
        return ok
      end
      local result
      if personal then result=xa.replace(B.format(initial),target)
      else result=xa.write(h,target) end
      assert(not result and inv.remove==1 and inv.add==1,"overwrote or touched a replaced slot")
      check(inv.slots,expected)
    end)
  end
end
test("long bag series only rechecks subsequent removals",function()
  local first,second={},{}
  for i=0,99 do first[i]=item(2,"A",1,"ab");second[i]=item(i<2 and 1 or 2,"A",1,"ab") end
  local xa,_,bag=fixture({},first)
  function bag:GetTotalNumSlots()return 100 end
  function bag:IsValidSlotIndex(i)return i>=0 and i<100 end
  assert(xa.bag())
  local full,focused,read=0,0,xa.read
  function xa.read(h,index)
    local result=read(h,index)
    if index~=nil then
      assert(result and result[index] and next(result)==index and not next(result,index))
      focused=focused+1
    else full=full+1 end
    return result
  end
  local a,b=B.format(first),B.format(second)
  for _=1,10 do
    assert(xa.replace(a,second))
    assert(xa.replace(b,first))
  end
  assert(full==80 and focused==20 and bag.remove==40 and bag.add==40)
  check(bag.slots,first)
end)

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

local beforeChain=tests
local function checkTriple(total,scenario,split)
  local g,h=followScene(stack(total),{},{})
  local function take(i)
    g.inv.slots=stack(total-i)
    if split then g.bag.slots[94+i]=item(1,"A",2,"a1")
    else g.bag.slots=stack(i) end
    g:poll(.21)
  end
  take(1)
  local paid=0
  if scenario=="first" then
    for i=2,total do take(i) end
    h:move(0,total)
    g.book:receive(nextAck(g,h,"deny"))
  elseif scenario=="second" or scenario=="busy" then
    if scenario=="busy" then h:move(1,total-1) end
    local ack=nextAck(g,h,"ok")
    paid=1
    for i=2,total do take(i) end
    if scenario=="second" then h:move(0,total-1) end
    g.book:receive(ack)
    if scenario=="second" then g.book:receive(nextAck(g,h,"deny")) end
  elseif scenario=="middle" then
    local ack=nextAck(g,h,"ok")
    take(2)
    assert(g.book:receive(ack))
    h:move(0,total-1)
    paid=1
    for i=3,total do take(i) end
    g.book:receive(nextAck(g,h,"deny"))
  else
    for i=2,total do
      local ack=nextAck(g,h,"ok")
      take(i)
      assert(g.book:receive(ack))
    end
    if scenario=="last" then
      h:move(0,1);paid=total-1
      g.book:receive(nextAck(g,h,"deny"))
    else
      paid=total
      assert(g.book:receive(nextAck(g,h,"ok")))
    end
  end
  local n=0
  for _,t in ipairs({g.bag.slots,h.bag.slots,h.inv.slots})do
    for _,v in pairs(t)do n=n+v.n end
  end
  if n~=total or not g.book:quiet() then
    error(("total=%d expected=%d %s"):format(n,total,table.concat(g.logs," / ")))
  end
  assert(not next(h.inv.slots) and not next(g.inv.slots) and #g.out==0)
  check(h.bag.slots,stack(total-paid))
  local want=stack(paid)
  if split then
    want={}
    for i=1,paid do want[94+i]=item(1,"A",2,"a1") end
  end
  check(g.bag.slots,want)
end
for _,n in ipairs({3,5})do
  for _,split in ipairs({true,false})do
    for _,mode in ipairs({"first","second","busy","middle","last","all"})do
      test(("chain %d %s %s"):format(n,split and "split" or "stack",mode),function()
        checkTriple(n,mode,split)
      end)
    end
  end
end
for _,n in ipairs({3,5})do
  test("fast deposits while host inserts different item "..n,function()
    local function fabric(x)return item(x,"Fabric",2,"a1")end
    local g,h=followScene({},{[81]=fabric(12)},slot(1,"Glass"))
    for i=1,n do
      g.inv.slots,g.bag.slots={[0]=fabric(i)},{[81]=fabric(12-i)}
      g:poll(.21)
    end
    h.inv.slots,h.bag.slots=slot(1,"Glass"),{}
    g.book:receive(nextAck(g,h,"ok"))
    local x=h.inv.slots[1].n+g.bag.slots[81].n
    assert(x==12 and g.book:quiet(),"expected 12 Fabric, got "..x)
    check(h.inv.slots,{[0]=item(1,"Glass"),[1]=fabric(1)})
    check(g.inv.slots,h.inv.slots)
    check(g.bag.slots,{[81]=fabric(11)})
  end)
end
for _,mode in ipairs({"expired","switched bag","recipe","reversal","unreadable bag","unreadable chest",
                       "different shared item","same item different flags","same item repacked",
                       "other slot","missing sample","reconnect","over limit","bag repack"})do
  test("do not infer an inverse across "..mode,function()
    local n=mode=="over limit" and 9 or 3
    local g,h=followScene(stack(n),{},{})
    g:move(n-1,1);g:poll(.18)
    h:move(0,n)
    local deny=nextAck(g,h,"deny")
    g:move(n-2,2)
    if mode=="reversal" then g:move(0,3)
    elseif mode=="unreadable bag" then g.bag.truncated=true
    elseif mode=="unreadable chest" then g.inv.truncated=true
    elseif mode=="switched bag" then g.bag.address=9
    elseif mode=="recipe" then assert(g.book:source("A",g,g.api.now(),true))
    elseif mode=="different shared item" then g.inv.slots=slot(1,"B")
    elseif mode=="same item different flags" then g.inv.slots[0].flags=3
    elseif mode=="same item repacked" then g.inv.slots={[2]=g.inv.slots[0]}
    elseif mode=="other slot" then g.bag.slots[1]=item(1,"Glass") end
    if mode~="missing sample" then g:poll(.18) end
    g.bag.address,g.bag.truncated,g.inv.truncated=8,false,false
    for i=3,n do
      g:move(n-i,i)
      if mode=="reversal" then g:move(1,2)
      elseif mode=="bag repack" then g.bag.slots={[3]=g.bag.slots[0]}
      elseif mode=="missing sample" then
        g.bag.slots=stack(1)
        g.bag.slots[96],g.bag.slots[97]=item(1,"A",2,"a1"),item(1,"A",2,"a1")
      end
      g:poll(.18)
    end
    if mode=="expired" then g:poll(3.01)
    elseif mode=="reconnect" then
      g.book:reset(false);h.book:reset(true)
      assert(not g.book:receive(deny))
      g:poll(.18)
      assert(h.book:receive(g:take("Q")))
      deny=h:take("S")
    end
    local chest,bag=copy(g.inv.slots),copy(g.bag.slots)
    assert(not g.book:receive(deny) and g.box.blocked and not g.book:quiet())
    assert(g.bag.add==0 and g.bag.remove==0)
    check(chest,g.inv.slots);check(bag,g.bag.slots)
  end)
end
test("eighth observed withdrawal is within the bounded window",function()
  local g,h=followScene(stack(8),{},{})
  g:move(7,1);g:poll(.161)
  h:move(0,8)
  local deny=nextAck(g,h,"deny")
  for i=2,8 do g:move(8-i,i);g:poll(.161) end
  assert(g.book:receive(deny) and g.book:quiet() and #g.out==0)
  check(g.bag.slots,{});check(h.bag.slots,stack(8))
end)
test("three split withdrawals, rejected second request retried exactly once",function()
  local g,h=followScene(stack(3),{},{})
  for i=1,3 do
    g.inv.slots=stack(3-i)
    g.bag.slots[94+i]=item(1,"A",2,"a1")
    g:poll(.18)
  end
  local ack=nextAck(g,h,"ok")
  h:move(0,2)
  assert(g.book:receive(ack) and not g.book:receive(ack))
  local lost=nextAck(g,h,"deny")
  local reads=g.bag.read
  for i=1,7 do g:poll(.18) end
  assert(g.bag.read==reads,"idle polls must not recapture a pending bag")
  assert(not h.book:receive(g:take("E")))
  assert(g.book:receive(h:take("S")) and not g.book:receive(lost))
  assert(g.book:quiet() and g.bag.remove==2 and g.bag.add==0)
  check(g.bag.slots,{[95]=item(1,"A",2,"a1")});check(h.bag.slots,stack(2))
end)
local function twoBoxes(contents)
  local g,h=followScene(stack(3),{},{})
  for _,x in ipairs({g,h})do
    x.other={a={},inv=inventory(contents)}
    x.a.GetAddress=function()return 10 end
    x.inv.GetAddress=function()return 11 end
    x.other.a.GetAddress=function()return 12 end
    x.other.inv.GetAddress=function()return 13 end
    x.book:add("B",x.other)
  end
  g:poll(1.1)
  assert(h.book:receive(g:take("Q")) and g.book:receive(h:take("S")))
  return g,h
end
test("an unchanged second chest does not block a verified reversal",function()
  local g,h=twoBoxes(slot(2,"Glass"))
  for i=1,3 do g:move(3-i,i);g:poll(.18) end
  h:move(0,3)
  assert(g.book:receive(nextAck(g,h,"deny")) and g.book:quiet())
  check(g.bag.slots,{});check(h.bag.slots,stack(3))
  check(g.other.inv.slots,slot(2,"Glass"));check(h.other.inv.slots,slot(2,"Glass"))
end)
test("independent edits to two chests with interleaved acknowledgements",function()
  local g,h=twoBoxes(slot(2,"Glass"))
  g:move(2,1);g:poll(.18)
  local ack=nextAck(g,h,"ok")
  g.other.inv.slots,g.bag.slots[1]=slot(1,"Glass"),item(1,"Glass")
  g:poll(.18)
  h.other.inv.slots,h.bag.slots={},slot(2,"Glass")
  local deny=nextAck(g,h,"deny")
  assert(g.book:receive(deny) and g.book:receive(ack))
  g:move(1,2);g:poll(.18)
  assert(g.book:receive(nextAck(g,h,"ok")) and g.book:quiet())
  check(g.other.inv.slots,{});check(h.other.inv.slots,{})
  check(g.inv.slots,stack(1));check(h.inv.slots,stack(1))
  check(g.bag.slots,stack(2));check(h.bag.slots,slot(2,"Glass"))
end)
for _,order in ipairs({"AB","BA"}) do
  for _,mode in ipairs({"deny","ok","deny2","reconnect","lost","parked","busy","full","paidFull","lostCredit"}) do
    test("two debits via backpack then third deposit "..order..mode,function()
      local g,h=twoBoxes({})
      setmetatable(g.book.boxes,{__pairs=function(tab)
        local i=0
        return function()
          i=i+1
          if i<=2 then local k=order:sub(i,i);if tab[k] then return k,tab[k] end
            if i==1 then i=2;k=order:sub(i,i);return k,tab[k] end
          end
        end
      end})
      g:move(2,1);g:poll(.18)
      g:move(1,2);g:poll(.18)
      if mode=="parked" then g.book:remove("A") end
      g.bag.slots,g.other.inv.slots={},stack(2)
      g:poll(.18)
      local full=mode=="full" or mode=="paidFull"
      local valid=mode=="ok" or mode=="deny2" or mode=="busy" or mode=="lostCredit" or full
      if mode=="busy" then h:move(1,2) end
      if not valid then h:move(0,3) end
      local ack=nextAck(g,h,valid and "ok" or "deny")
      if mode=="deny2" or mode=="paidFull" then h:move(0,2) end
      if full then
        h.other.inv.slots={[0]=item(1,"B"),item(1,"Glass"),item(1,"B"),item(1,"C")}
      end
      if mode=="reconnect" then
        g.book:reset(false);h.book:reset(true)
        assert(not g.book:receive(ack));g.out={}
      elseif mode=="lost" then g:poll(1.3)
      else g.book:receive(ack) end
      local dropped
      for i=1,13 do
        while #g.out>0 do
          local m=table.remove(g.out,1)
          h.book:receive(m)
          if mode=="lostCredit" and not dropped and m[2]=="E" and m[3]=="B" then
            dropped=table.remove(h.out,1)
          end
        end
        while #h.out>0 do g.book:receive(table.remove(h.out,1)) end
        g:poll(.18)
      end
      if mode=="lostCredit" then assert(dropped and not g.book:receive(dropped)) end
      local total=0
      for _,x in ipairs({g.bag,h.bag,h.inv,h.other.inv}) do
        for _,e in pairs(x.slots)do if ident(e)==ident(item(1,"A",2,"a1")) then total=total+e.n end end
      end
      assert(total<=3,("funded duplicate deposit: total=%d, %s"):format(total,table.concat(g.logs," / ")))
      assert(g.bag.add==(full and 1 or 0) and g.bag.remove==0)
      if mode=="parked" or mode=="reconnect" then
        assert(not g.book:quiet())
        check(h.other.inv.slots,{})
        check(g.other.inv.slots,stack(2))
      else
        local left=(mode=="ok" or mode=="lostCredit" or mode=="full") and 1 or 0
        local paid=valid and (left==1 and 2 or 1) or 0
        assert(total==3 and g.book:quiet(),table.concat(g.logs," / "))
        check(g.inv.slots,stack(left));check(h.inv.slots,stack(left))
        if not full then check(h.other.inv.slots,stack(paid)) end
        check(g.other.inv.slots,h.other.inv.slots)
        check(g.bag.slots,stack(full and paid or 0))
        check(h.bag.slots,stack(3-left-paid))
      end
    end)
  end
end
for _,mode in ipairs({"changed bag","bag address","source actor","sink actor","same inventory",
                       "receipt expired","source unreadable","sink unreadable","printer","new item",
                       "switch back","refused source","refused sink","third chest","metadata","streamed sink"}) do
  test("withhold an unproven credit via backpack: "..mode,function()
    local g,h=twoBoxes({})
    g:move(2,1);g:poll(.18)
    g:move(1,2);g:poll(.18)
    g.bag.slots,g.other.inv.slots={},stack(2)
    g:poll(.18)
    h:move(0,3)
    local deny=nextAck(g,h,"deny")
    assert(#g.out==0)
    if mode=="changed bag" then g.bag.slots[9]=item(1,"B")
    elseif mode=="bag address" then g.bag.address=23
    elseif mode=="source actor" then g.a={}
    elseif mode=="sink actor" then g.other.a={}
    elseif mode=="same inventory" then g.other.inv.GetAddress=function()return 11 end
    elseif mode=="receipt expired" then g:poll(3.2)
    elseif mode=="source unreadable" then g.inv.truncated=true;g:poll(.18);g.inv.truncated=false
    elseif mode=="sink unreadable" then g.other.inv.truncated=true;g:poll(.18);g.other.inv.truncated=false
    elseif mode=="printer" then assert(g.book:source("B",g.other,g.api.now(),true))
    elseif mode=="new item" then g.other.inv.slots=slot(1,"Glass")
    elseif mode=="switch back" then g.other.inv.slots={};g:poll(.18);g.other.inv.slots=stack(2)
    elseif mode=="refused source" then g.inv.failRemove=function()return true end
    elseif mode=="refused sink" then g.other.inv.failRemove=function()return true end
    elseif mode=="metadata" then g.other.inv.slots[0].flags=3
    elseif mode=="third chest" then
      g.book:add("D",{inv=inventory(stack(1)),a={}})
      g.book.boxes.D.base="-"
    elseif mode=="streamed sink" then
      g.book:remove("B")
      g.book:add("B",{inv=inventory(stack(2)),a={}})
    end
    local a,b,p=copy(g.inv.slots),copy(g.other.inv.slots),copy(g.bag.slots)
    assert(not g.book:receive(deny) and not g.book:quiet() and g.box.blocked)
    assert(g.bag.add==0 and g.bag.remove==0)
    check(g.inv.slots,a);check(g.other.inv.slots,b);check(g.bag.slots,p)
    for _,m in ipairs(g.out)do assert(m[2]~="E" or m[3]~="B") end
  end)
end
for _,e in ipairs(failed)do print("FAIL "..e)end
print(("Chest follow series %d/%d passed"):format(tests-beforeChain-#failed,tests-beforeChain))
assert(#failed==0)

-- Four gestures. Both paths withdraw into separate private slots.
-- same/split are sampled during each deposit. coalesced/combined
-- sample once after both deposits into one/two destination slots.
local beforeRelaySlots=tests
for _,style in ipairs({"same","split","combined","coalesced"})do
  for _,order in ipairs({"after","between","before"})do
    for _,status in ipairs({"deny","accept","deny2","busy"})do
      test("relay 95+96 "..style.." "..order.." "..status,function()
        local g,h=twoBoxes({})
        local function piece()return item(1,"A",2,"a1") end
        g.inv.slots,g.bag.slots[95]=stack(2),piece();g:poll(.18)
        g.inv.slots,g.bag.slots[96]=stack(1),piece();g:poll(.18)
        if status=="deny" then h:move(0,3) elseif status=="busy" then h:move(1,2) end
        local ack=nextAck(g,h,status=="deny" and "deny" or "ok")
        if status=="deny2" then h:move(0,2) end
        if order=="before" then g.book:receive(ack) end
        if g.bag.slots[95] then
          g.other.inv.slots[0],g.bag.slots[95]=g.bag.slots[95],nil
          if style=="split" or style=="same" then g:poll(.18) end
        end
        if order=="between" then g.book:receive(ack) end
        if g.bag.slots[96] then
          g.bag.slots[96]=nil
          if style=="split" or style=="combined" then g.other.inv.slots[1]=piece()
          else g.other.inv.slots=stack(2) end
          g:poll(.18)
        end
        if order=="after" then g.book:receive(ack) end
        for i=1,12 do
          while #g.out>0 do
            local m=table.remove(g.out,1)
            assert(m[2]~="T","observed bag move became a direct pair")
            h.book:receive(m)
          end
          while #h.out>0 do g.book:receive(table.remove(h.out,1)) end
          g:poll(.18)
        end
        local total=0
        for _,x in ipairs({h.bag,g.bag,h.inv,h.other.inv})do total=total+x:GetTotalNumItems() end
        assert(total<=3,"unfunded credit in host world")
        local one=style=="same" or style=="coalesced"
        local partial=(status=="deny2" or status=="busy") and order~="before" and (style=="same" or style=="split")
        if status=="accept" or order=="after" and one or partial or order=="before" and (status=="busy" or status=="deny") then
          local left=status=="accept" and 1 or 0
          local paid=status=="accept" and 2 or status=="deny" and 0 or 1
          assert(total==3 and g.book:quiet(),table.concat(g.logs," / "))
          check(g.inv.slots,stack(left));check(g.inv.slots,h.inv.slots)
          check(g.other.inv.slots,h.other.inv.slots)
          check(h.other.inv.slots,not one and paid==2 and {[0]=piece(),piece()} or stack(paid))
          check(g.bag.slots,{});check(h.bag.slots,stack(3-paid-left))
        else
          -- The full destination was not a single proven receipt. The
          -- guest may still show unpaid items. No speculative host credit.
          check(h.other.inv.slots,{})
          assert(not g.book:quiet() and g.bag.remove==0 and g.bag.add==0)
        end
      end)
    end
  end
end
for _,mode in ipairs({"two same","with glass","with mixed debits","independent"})do
  test("hold mixed credit "..mode,function()
    local g,h=twoBoxes({})
    local function piece()return item(1,"A",2,"a1") end
    local function glass()return item(1,"Glass") end
    g.bag.slots[81]=glass()
    g:poll(.18)
    g.inv.slots,g.bag.slots[95]=stack(2),piece();g:poll(.18)
    g.inv.slots,g.bag.slots[96]=stack(1),piece();g:poll(.18)
    if mode=="independent" then
      g.bag.slots[81]=nil
      g.other.inv.slots={[0]=glass()}
    else
      g.bag.slots[95],g.bag.slots[96]=nil,nil
      if mode=="two same" then g.other.inv.slots={[0]=piece(),piece()}
      elseif mode=="with glass" then
        g.bag.slots[81]=nil;g.other.inv.slots={[0]=stack(2)[0],glass()}
      elseif mode=="with mixed debits" then
        g.other.inv.slots=stack(2)
        g.other.inv.slots[2]=glass()
        g.bag.slots[81]=nil
      end
    end
    local reads={g.inv.read,g.other.inv.read,g.bag.read}
    g:poll(.18)
    if mode~="independent" then
      assert(g.inv.read==reads[1]+1 and g.other.inv.read==reads[2]+1 and g.bag.read==reads[3])
    end
    h:move(0,3)
    local deny=nextAck(g,h,"deny")
    g.book:receive(deny)
    for i=1,9 do
      while #g.out>0 do h.book:receive(table.remove(g.out,1)) end
      while #h.out>0 do g.book:receive(table.remove(h.out,1)) end
      g:poll(.18)
    end
    local total=3
    for _,v in pairs(h.other.inv.slots)do
      if v.path==piece().path then total=total+v.n end
    end
    if mode=="independent" then check(h.other.inv.slots,slot(1,"Glass")) end
    assert(total==3,"guest's deposit came from unpaid withdrawals")
  end)
end

for _,status in ipairs({"ok","deny"})do
  test("unrelated third receipt stays independent "..status,function()
    local g,h=twoBoxes({})
    for _,x in ipairs({g,h})do
      x.third={a={},inv=inventory(slot(1,"Glass"))}
      x.book:add("D",x.third)
    end
    g:poll(1.1)
    assert(h.book:receive(g:take("Q")) and g.book:receive(h:take("S")))
    g.third.inv.slots,g.bag.slots[81]={},item(1,"Glass")
    g:poll(.18)
    local third=nextAck(g,h,"ok")
    for i=1,2 do
      g.inv.slots,g.bag.slots[94+i]=stack(3-i),item(1,"A",2,"a1")
      g:poll(.18)
    end
    g.bag.slots[95],g.bag.slots[96]=nil,nil
    g.other.inv.slots=stack(2)
    g:poll(.18)
    if status=="deny" then h:move(0,3) end
    g.book:receive(nextAck(g,h,status))
    assert(g.book:receive(third))
    for i=1,6 do
      while #g.out>0 do h.book:receive(table.remove(g.out,1)) end
      while #h.out>0 do g.book:receive(table.remove(h.out,1)) end
      g:poll(.18)
    end
    check(g.third.inv.slots,{});check(h.third.inv.slots,{})
    check(g.bag.slots,{[81]=item(1,"Glass")})
    check(h.other.inv.slots,stack(status=="deny" and 0 or 2))
    assert(g.book:quiet()==(status=="ok"))
  end)
end
for _,paid in ipairs({1,2})do
  test("full destination restores only confirmed bag slots "..paid,function()
    local g,h=twoBoxes({})
    local function piece()return item(1,"A",2,"a1") end
    for i=1,2 do g.inv.slots,g.bag.slots[94+i]=stack(3-i),piece();g:poll(.18) end
    local first=nextAck(g,h,"ok")
    g.bag.slots[95],g.other.inv.slots=nil,stack(1);g:poll(.18)
    g.bag.slots[96],g.other.inv.slots=nil,stack(2);g:poll(.18)
    if paid==1 then h:move(0,2) end
    assert(g.book:receive(first))
    assert(g.book:receive(nextAck(g,h,paid==1 and "deny" or "ok")))
    h.other.inv.slots={[0]=item(1,"B"),item(1,"Glass"),item(1,"B"),item(1,"C")}
    local refusal=nextAck(g,h,"deny")
    assert(g.book:receive(refusal) and not g.book:receive(refusal))
    assert(g.book:quiet() and g.bag.add==paid and g.bag.remove==0)
    check(g.bag.slots,{[95]=piece(),[96]=paid==2 and piece() or nil})
    check(g.inv.slots,stack(paid-1));check(g.inv.slots,h.inv.slots)
    check(g.other.inv.slots,h.other.inv.slots)
  end)
end
for _,paid in ipairs({1,2})do
  for _,reverse in ipairs({false,true})do
    for _,mode in ipairs({"normal","lost deny","full"})do
      test(("partial pay %s reverse=%s %s"):format(paid,tostring(reverse),mode),function()
        local function piece(n)return item(n,"A",2,"a1") end
        local base=mode=="full" and {} or {[0]=piece(2),piece(3),item(1,"Glass")}
        local g,h=twoBoxes(base)
        g.inv.slots,g.bag.slots[95]=stack(3-paid),piece(paid);g:poll(.18)
        g.inv.slots,g.bag.slots[96]={},piece(3-paid);g:poll(.18)
        local ack=nextAck(g,h,"ok")
        h:move(0,3-paid)
        local function put(k,slot)
          local old=g.other.inv.slots[k]
          g.other.inv.slots[k]=piece((old and old.n or 0)+g.bag.slots[slot].n)
          g.bag.slots[slot]=nil
          g:poll(.18)
        end
        put(0,reverse and 96 or 95)
        assert(g.book:receive(ack) and not g.book:receive(ack) and #g.out==0)
        put(1,reverse and 95 or 96)
        local deny=nextAck(g,h,"deny")
        if mode=="lost deny" then
          g:poll(1.31)
          assert(not h.book:receive(g:take("E")))
          assert(g.book:receive(h:take("S")) and not g.book:receive(deny))
        else assert(g.book:receive(deny)) end
        if mode=="full" then
          h.other.inv.slots={[0]=item(1,"B"),item(1,"Glass"),item(1,"B"),item(1,"C")}
          assert(g.book:receive(nextAck(g,h,"deny")))
          check(g.bag.slots,{[95]=piece(paid)})
          assert(g.bag.add==1 and g.bag.remove==0)
        else
          assert(g.book:receive(nextAck(g,h,"ok")))
          local which=reverse and 1 or 0
          base[which].n=base[which].n+paid
          check(g.other.inv.slots,base)
          assert(g.bag.add==0 and g.bag.remove==0)
        end
        assert(g.book:quiet() and #g.out==0)
        check(g.other.inv.slots,h.other.inv.slots)
        check(g.inv.slots,{});check(h.inv.slots,{});check(h.bag.slots,stack(3-paid))
      end)
    end
  end
end
for _,mode in ipairs({"timeout","reconnect","new actor","new bag","changed flags","changed private","printer"})do
  test("delayed receipt "..mode,function()
    local g,h=twoBoxes({})
    for i=1,2 do g.inv.slots,g.bag.slots[94+i]=stack(3-i),item(1,"A",2,"a1");g:poll(.18) end
    local ack=nextAck(g,h,"ok")
    g.other.inv.slots[0],g.bag.slots[95]=g.bag.slots[95],nil
    g:poll(.18)
    assert(g.book:receive(ack) and #g.out==0)
    if mode=="timeout" then g:poll(.55)
    else
      h:move(0,2)
      if mode=="reconnect" then
        g.book:reset(false);h.book:reset(true)
        assert(not g.book:receive(ack))
      elseif mode=="new actor" then g.other.a={}
      elseif mode=="new bag" then g.bag.address=18
      elseif mode=="changed flags" then g.bag.slots[96].flags=3
      elseif mode=="changed private" then g.bag.slots[18]=item(1,"Glass")
      elseif mode=="printer" then assert(g.book:source("B",g.other,g.api.now(),true)) end
      g.other.inv.slots[1],g.bag.slots[96]=g.bag.slots[96],nil
      g:poll(.18)
    end
    for i=1,14 do
      while #g.out>0 do h.book:receive(table.remove(g.out,1)) end
      while #h.out>0 do g.book:receive(table.remove(h.out,1)) end
      g:poll(.18)
    end
    assert(g.bag.add==0 and g.bag.remove==0 and not g.book:receive(ack))
    if mode=="timeout" then
      check(g.bag.slots,{[96]=item(1,"A",2,"a1")})
      check(h.inv.slots,stack(1));check(h.other.inv.slots,stack(1));assert(g.book:quiet())
    else
      check(h.other.inv.slots,{});assert(not g.book:quiet())
    end
  end)
end
for _,e in ipairs(failed)do print("FAIL "..e)end
print(("Chest follow multiple slots %d/%d passed"):format(tests-beforeRelaySlots-#failed,tests-beforeRelaySlots))
assert(#failed==0)

-- Two source slots (or an item swap) can look like one change at 160 ms.
local beforeMultipleSources=tests
for _,mode in ipairs({"two source slots","two targets","swap","accepted","unrelated"})do
  test("hold deposit from "..mode,function()
    local g,h=twoBoxes({})
    local function piece(n)return item(n,"A",2,"a1") end
    if mode=="swap" or mode=="unrelated" then g.bag.slots[81]=item(1,"Glass") end
    if mode~="swap" then
      h.inv.slots={[0]=piece(1),piece(2)}
      h:poll(.18)
      assert(g.book:receive(h:take("S")))
    end
    g:poll(.18)
    if mode=="swap" then
      g.bag.slots[81]=nil;g.bag.slots[95]=piece(3)
      g.inv.slots=slot(1,"Glass")
    else
      g.inv.slots,g.bag.slots[95],g.bag.slots[96]={},piece(1),piece(2)
    end
    g:poll(.18)
    if mode=="unrelated" then
      g.other.inv.slots,g.bag.slots[81]=slot(1,"Glass"),nil
    else
      g.other.inv.slots=mode=="two targets" and {[0]=piece(1),piece(2)} or stack(3)
      g.bag.slots[95],g.bag.slots[96]=nil,nil
    end
    g:poll(.18)
    if mode~="accepted" then h:move(0,3) end
    g.book:receive(nextAck(g,h,mode=="accepted" and "ok" or "deny"))
    for i=1,7 do
      while #g.out>0 do h.book:receive(table.remove(g.out,1)) end
      while #h.out>0 do g.book:receive(table.remove(h.out,1)) end
      g:poll(.18)
    end
    local n=0
    for _,x in ipairs({h.bag,h.inv,h.other.inv})do
      for _,v in pairs(x.slots)do if v.path==piece(1).path then n=n+v.n end end
    end
    assert(n==3,"unpaid credit")
    if mode=="unrelated" then check(h.other.inv.slots,slot(1,"Glass"))
    elseif mode=="accepted" then check(h.other.inv.slots,stack(3));assert(g.book:quiet())
    else assert(not g.book:quiet());check(h.other.inv.slots,{}) end
  end)
end

test("a rearrangement with no net debit does not hold a new deposit",function()
  local g,h=twoBoxes({})
  g.bag.slots=stack(1);g:poll(.18)
  g.inv.slots={[1]=stack(3)[0]};g:poll(.18)
  g.other.inv.slots,g.bag.slots=stack(1),{};g:poll(.18)
  local first,second=g:take("E"),g:take("E")
  assert(first[3]=="A" and second[3]=="B")
  assert(h.book:receive(first) and h.book:receive(second))
  assert(g.book:receive(h:take("S")) and g.book:receive(h:take("S")))
  assert(g.book:quiet());check(h.other.inv.slots,stack(1))
end)
for _,e in ipairs(failed)do print("FAIL "..e)end
print(("Chest follow multiple sources %d/%d passed"):format(tests-beforeMultipleSources-#failed,tests-beforeMultipleSources))
assert(#failed==0)

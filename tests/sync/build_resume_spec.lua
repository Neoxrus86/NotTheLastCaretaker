-- Real Core, Build, Chest, Network and j B handlers. Actor creation and
-- inventory components are simulated. No process, file or socket is opened.
local Core,Build,Chests=require("sync_core"),require("build_sync"),require("chests")
local Net,Enemy=require("network"),require("enemy_sync")
local cls="BP_Inventory_PlayerBox_Small_C"
local asset="/Game/Blueprints/Interactives/Containers/BP_Inventory_PlayerBox_Small."..cls
local key="newC-91:"..cls
local function stock(n)
 return n>0 and {[0]={path="/Game/Items/Glass.Glass",n=n,flags=1,hex=""}} or {}
end
local function sum(t)
 local n=0
 for _,v in pairs(t)do n=n+v.n end
 return n
end
local function fields(s)
 local out={}
 for v in (s.."\t"):gmatch("([^\t]*)\t")do out[#out+1]=v end
 return out
end
local function scene(noFirst)
 local s={time=0,bag=5,born=0,proposals=0,edits=0,pairs=0}
 local function now()return s.time end
 local function log()end
 local function peer(role)
  local p={host=role=="H",wire={},writes=0}
  local function emit(...)p.wire[#p.wire+1]=table.concat({...},"\t")end
  p.book=Chests.new({
   now=now,log=log,send=emit,cap=function()return 30 end,distance=function()return s.far and 2000 or 50 end,
   read=function(o)if not o.blind then return o.stock end end,
   write=function(o,v)
    p.writes=p.writes+1
    o.stock=v
    return true
   end,
   bag=function()return stock(s.bag)end,undo=function()error("no backpack writes")end,
  })
  p.e=Enemy.new({continuity=true,now=now,send=emit,log=log},{})
  p.c=Core.new({
   now=now,log=log,send=emit,canSpawn=function()return true end,
   hand=function()end,grabbed=function()end,
   destroy=function()error("no local deletion")end,
   modDescribe=function(a)
    if s.defer then return end
    return {class=asset,x=a.x,y=15,z=35,p=0,w=0,r=0,source=a.id}
   end,
  },role)
  local function room()
   local h=p.e.history
   if h and h.host==(p.c.tag=="H")then return h.host and h.arena or h.peer end
  end
  local function register(k,a)
   p.c:moverAdd(k,a)
   p.box=a
   p.book:add(k,a,p.b.guest and p.b.guest[k])
  end
  p.b=Build.attach(p.c,{
   matches=function(a,k,name)return a and not a.invalid and a==p.c.movers[k] and name==cls end,
   prepare=function()if not s.paused then return true end end,
   create=function(k,r)
    s.born=s.born+1
    if not p.host then s.wrongSide=true end
    if s.uncertain then return end
    local a={id="-777",stock=stock(0),x=r.x}
    a.a=a;register(k,a)
    return a
   end,
  },room)
  function p:link(on)
   Net.role,Net.connected=role,on
   Net.syncStart(self.c,now(),function()
    self.b:reset();self.e:reset(self.host);self.book:reset(self.host)
   end)
  end
  function p:recv(line)
   if Net.syncLine(self.c,line,function()
     if self.host then self.book:snapshot();self.c:snapshot() end
    end) then return end
   if self.b:receive(line) then return end
   local f=fields(line)
   if f[1]=="j" then return self.e:receive(f) end
   if f[1]=="c" then return self.book:receive(f) end
   return self.c:receive(line)
  end
  function p:flush(to)
   local lines=self.wire;self.wire={}
   for _,l in ipairs(lines)do
    local skip=false
    if l:sub(1,4)=="c\tE\t" then s.edits=s.edits+1 end
    if l:sub(1,4)=="c\tT\t" then s.pairs=s.pairs+1 end
    if not self.host and l:sub(1,2)=="u\t" then
     s.proposals=s.proposals+1;s.last=l
     skip=s.dropU
    end
    if l:sub(1,4)=="g\tA\t" and self.host and s.dropAck then skip=true end
    if l:sub(1,4)=="c\tS\t" and self.host and s.dropSync then skip=true end
    if l:sub(1,4)=="c\tR\t" and self.host and s.dropPair then s.reply=l;skip=true end
    if not skip then to:recv(l) end
   end
  end
  function p:step()
   self.b:tick(now());self.c:tick()
   if self.c.connected then self.book:tick(now()) end
  end
  function p:create(n,blind)
   local a={id="-91",stock=stock(n or 0),x=10,blind=blind};a.a=a
   if self.b.begin then
    if not self.b:begin(key,a)then return end
   else self.c:modNew(key)end
   register(key,a)
  end
  p:link(true)
  return p
 end
 s.h,s.g=peer("H"),peer("C")
 function s:reload() self.h=peer("H");self:beat() end
 function s:beat()
  self.h.e:publish(now(),{groups=1,active=0,unknown=0,unloaded=0,free=20,members={}}, {},{})
  self.h:flush(self.g)
 end
 function s:step(dt)
  self.time=self.time+(dt or .21)
  self.g:step();self.g:flush(self.h);self.h:step();self.h:flush(self.g)
 end
 function s:go(n)for i=1,n do self:step()end end
 function s:off()
  self.g:link(false);self.h:link(false);self.g.wire={};self.h.wire={}
 end
 function s:on(new,noB)
  if new then self.h=peer("H")else self.h:link(true) end
  self.g:link(true)
  if not noB then self:beat() end
 end
 function s:put(n)
  self.g.box.stock=stock(n);self.bag=5-n
 end
 function s:check(n)
  self:go(45)
  local a,b=self.h.box and sum(self.h.box.stock),sum(self.g.box.stock)
  local report=("u=%d created=%d h=%s c=%s bag=%d confirmed=%s"):format(
    self.proposals,self.born,tostring(a),tostring(b),self.bag,tostring(self.g.b.confirmed[key]))
  assert(self.born==1 and not self.wrongSide and a==n and b==n and self.bag+n==5,report)
  assert(self.g.book:quiet() and self.g.b.confirmed[key] and self.g.writes==0,report)
  assert(self.h.writes==(n>0 and 1 or 0),report)
 end
 if not noFirst then
  s:beat()
  assert(s.g.e.history.peer==s.h.e.history.arena)
 end
 return s
end
local cases,fails=0,{}
local function test(label,f)
 cases=cases+1
 local ok,why=pcall(f)
 if not ok then fails[#fails+1]=label.." "..tostring(why)end
end
for _,lost in ipairs({false,true}) do
 test("streamed out guest build must not be recreated, lost ack="..tostring(lost),function()
  local s=scene()
  s.dropAck=lost
  s.g:create()
  s:go(6)
  local g=s.g
  assert(s.born==1 and g.c.modOwn[key] and not s.wrongSide)
  assert((g.b.confirmed[key]==true)~=lost)
  g.book:remove(key)
  g.c:moverRemove(key)
  g.c:modEnd(key,3)
  assert(not g.c.modTomb[key] and not g.c.movers[key])
  s:off()
  s:on(false)
  s:go(12)
  assert(s.born==1 and not s.wrongSide and not g.c.movers[key],
      "host snapshot recreated the unloaded original, created="..s.born)
  assert(not g.b.inbox[key] and not g.c.modTomb[key])
 end)
end
test("a fresh guest may still receive an earlier guest's build",function()
 local s=scene()
 local offer=table.concat({"u",key,asset,10,15,35,0,0,0,"","","-777"},"\t")
 s.g:recv(offer)
 s:go(2)
 s.g:recv(offer)
 s:go(2)
 assert(s.born==1 and s.g.c.movers[key])
end)

for _,count in ipairs({0,2})do
 for _,case in ipairs({"steady","cut","brief","during","late-B","lost-u","lost-ack","repeat","delayed-description","first-B"})do
  test(case.."-"..count,function()
   local s=scene(case=="first-B");s.g:create()
   if case~="during" then s:put(count) end
   if case=="steady" then s:check(count);return end
   if case=="first-B" then s:go(5);s:beat();s:check(count);return end
   s.dropU=case=="lost-u";s.dropAck=case=="lost-ack";s.defer=case=="delayed-description"
   s:step((s.dropU or s.dropAck or s.defer) and .6 or .4)
   s:off()
   if case=="during" then s:put(count)end
   if case~="brief" then s:go(8) end
   s.dropU,s.dropAck,s.defer=false,false,false
   s.g.box.x=77
   s:on(false,case=="late-B")
   if case=="late-B" then s:go(14);assert(s.proposals==0);s:beat() end
   if case=="repeat" then s:off();s:go(5);s:on() end
   s:check(count)
   if case~="lost-ack" then assert(s.h.box.x==77) end
   local old=s.born;s.h:recv(s.last);s:go(10);assert(s.born==old)
  end)
 end
end
for _,case in ipairs({"unknown-before","unknown-after","different","reload-same-link","expired","replaced",
  "id-change","class-check","removed","destroying","prefilled","unreadable","later-nonempty"})do
 test(case,function()
  local s=scene(case=="unknown-before")
  s.g:create(case=="prefilled" and 2 or 0,case=="unreadable" or case=="later-nonempty")
  s:put(2);s:step(.3)
  if case=="reload-same-link" then
   s:reload()
  else
   s:off();s:go(5)
   if case=="expired" then s:step(80) end
   if case=="replaced" then s.g.c.movers[key]={id="-91",x=10} end
   if case=="id-change" then s.g.box.id="-92" end
   if case=="class-check" then s.g.box.invalid=true end
   if case=="removed" then s.g.c.modTomb[key]=true end
   if case=="destroying" then s.g.c.modEndQ[key]=s.time+40 end
   if case=="later-nonempty" then s.g.box.blind=false end
   s:on(case=="different",case=="unknown-after")
  end
  s:go(32)
  assert(s.born==0 and s.proposals==0 and s.g.writes==0 and sum(s.g.box.stock)==2 and s.bag==3)
 end)
end
test("late readable, still empty",function()
 local s=scene();s.g:create(0,true);s:step(.7);assert(not s.last)
 s.g.box.blind=false;s:step(.21);s:put(2);s:check(2)
end)
-- If the first deposit came from an existing shared chest, the first
-- ordinary poll must not split it into a debit and an unconditional credit.
for _,deny in ipairs({true,false})do
 for _,cut in ipairs({true,false})do
  test("existing source to fresh box, denied="..tostring(deny).." cut="..tostring(cut),function()
   local s=scene()
   local g,h={a={},stock=stock(2)},{a={},stock=stock(2)}
   s.g.book:add("source",g);s.h.book:add("source",h)
   s:go(12)
   assert(s.g.book.boxes.source.base)
   s.g:create();g.stock=stock(0);s.g.box.stock=stock(2)
   if deny then h.stock=stock(0) end
   s:step(.3)
   if cut then s:off();s:go(6);s:on() end
   s:go(48)
   local report=("edits=%d pairs=%d host=%d+%d guest=%d+%d"):format(
     s.edits,s.pairs,sum(h.stock),sum(s.h.box.stock),sum(g.stock),sum(s.g.box.stock))
   assert(s.edits==0 and s.pairs==1 and s.born==1 and s.g.book:quiet(),report)
   assert(sum(h.stock)==0 and sum(g.stock)==0 and s.bag==5,report)
   assert(sum(s.h.box.stock)==(deny and 0 or 2) and sum(s.g.box.stock)==sum(s.h.box.stock),report)
  end)
 end
end
test("generation checked by H even after an in-flight u",function()
 local s=scene();s.g:create();s.dropU=true;s:step(.65)
 local u=assert(s.last)
 local k,r=Build.parse(u,"H")
 assert(k==key and r.room==s.h.e.history.arena and r.source=="")
 assert(not Build.parse(u,"C"))
 local fresh=scene()
 for _,line in ipairs({u,u:gsub("\tw[^\t]+$","\t"),u:gsub("\tw[^\t]+$","\tw0-0-0"),
    u:gsub("\tw[^\t]+$","\t-888"),u.."\t"})do fresh.h:recv(line) end
 fresh:go(10);assert(fresh.born==0 and not fresh.h.b.inbox[key])
end)
test("inbox cannot move to another arena",function()
 local s=scene();s.paused=true;s.g:create();s:step(.62);assert(s.h.b.inbox[key])
 s.h.e=scene().h.e;s.paused=false;s:go(20);assert(s.born==0)
end)
test("native creation uncertain is never retried",function()
 local s=scene();s.g:create();s.uncertain=true;s:step(.6);s:off();s:go(4)
 s.uncertain=false;s:on();s:go(70);assert(s.born==1 and not s.h.box and s.g.writes==0)
end)
test("lost ack never creates in a different world",function()
 local s=scene();s.g:create();s:put(2);s.dropAck=true;s:step(.6);assert(s.born==1)
 s:off();s:go(5);s.dropAck=false;s:on(true);s:go(45)
 assert(not s.h.box and s.born==1 and s.proposals==1 and sum(s.g.box.stock)==2 and s.bag==3)
end)
for _,different in ipairs({false,true})do
 test("ack before disconnect without first c S, changed world="..tostring(different),function()
  local s=scene();s.g:create();s:put(2);s.dropSync=true;s:go(8)
  assert(s.g.b.confirmed[key] and not s.g.book.boxes[key].authority)
  s:off();s:go(5);s.dropSync=false;s:on(different)
  if different then
   local other={a={},stock=stock(1)}
   s.h.book:add(key,other);s:go(32)
   assert(s.g.book.boxes[key].blocked and sum(other.stock)==1 and s.h.writes==0)
   assert(sum(s.g.box.stock)==2 and s.bag==3 and s.g.writes==0)
  else s:check(2) end
 end)
end
test("two actual deposits before the first reply",function()
 local s=scene();s.g:create();s:put(2);s:step(.6)
 assert(s.h.box);s.h.box.stock=stock(1);s:go(32)
 assert(s.born==1 and s.g.book:quiet() and s.bag==3 and sum(s.g.box.stock)==3 and sum(s.h.box.stock)==3)
end)
test("carried out of the radius before first reply",function()
 local s=scene();s.g:create();s:put(2);s.far=true;s:check(2)
end)
test("proof arrives only after expiry",function()
 local s=scene();s.g:create();s:put(2);s:off();s:on(false,true)
 s:step(80);s:beat();s:go(15)
 assert(not s.last and s.born==0 and s.g.writes==0 and sum(s.g.box.stock)==2)
end)
test("direct H builds keep native source even without heartbeat",function()
 local s=scene(true)
 local k="newH-777:"..cls
 local a={id="-777",x=61}
 if s.h.b.begin then assert(s.h.b:begin(k,a))else s.h.c:modNew(k)end
 s.h.c:moverAdd(k,a);s.time=.7;s.h:step()
 local id,r=Build.parse(s.h.wire[#s.h.wire],"C")
 assert(id==k and r.source==a.id and not r.room)
end)
for _,mode in ipairs({"replacement","actor","inventory","reload"})do
 test("before first chest response, reject "..mode,function()
  local s=scene();s.g:create();s:put(2);s.dropSync=true;s:go(8)
  assert(s.g.b.confirmed[key] and not s.g.book.boxes[key].authority)
  local o=s.g.box
  if mode=="replacement" then s.g.book:add(key,{a=o,stock=stock(3)})
  elseif mode=="actor" then o.a={}
  elseif mode=="inventory" then o.inv={}
  else s.g.book:remove(key);s.g.book:add(key,o) end
  s.dropSync=false;s:go(25)
  assert(s.born==1 and s.g.book.boxes[key].blocked and s.edits==0 and s.g.writes==0 and s.h.writes==0)
  assert(sum(o.stock)==2 and sum(s.h.box.stock)==0 and s.bag==3)
 end)
end
for _,deny in ipairs({true,false})do
 test("no third-chest credit from unsettled pair, denied="..tostring(deny),function()
  local s=scene()
  local a,b,x,y={a={},stock=stock(2)},{a={},stock={}},{a={},stock=stock(2)},{a={},stock={}}
  s.g.book:add("a",a);s.g.book:add("b",b);s.h.book:add("a",x);s.h.book:add("b",y);s:go(10)
  s.dropPair=true;a.stock=stock(0);b.stock=stock(2)
  if deny then x.stock=stock(0) end
  s:step(.21);assert(s.reply and s.pairs==1 and s.edits==0)
  s.g:create();b.stock=stock(0);s.g.box.stock=stock(2)
  s:step(.21);s.g:recv(s.reply);s.dropPair=false;s:go(32)
  local report=("new=%d original=%d+%d edits=%d"):format(sum(s.h.box.stock),sum(x.stock),sum(y.stock),s.edits)
  assert(not s.g.book:quiet() and s.g.book.boxes.a.blocked and s.g.book.boxes.b.blocked,report)
  assert(s.edits==0 and sum(s.h.box.stock)==0 and sum(y.stock)==(deny and 0 or 2),report)
 end)
end
print("Build resume "..(cases-#fails).."/"..cases)
assert(#fails==0,table.concat(fails,"\n"))

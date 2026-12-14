local B,C=require"boxes",require"chests"
local function item(n,p)return {path="/Game/I."..(p or "A"),hex="af01",flags=0,n=n} end
local time
local function side(host,data)
 local h={data=data or {},tx={},bag={},writes=0,undo=0}
 local api={now=function()return time end,distance=function()return h.far and 2000 or 100 end,read=function()return h.data end,
  cap=function()return h.cap or 8 end,write=function(_,d) h.writes=h.writes+1;if h.refuse then return false end;h.data=d;return true end,
  send=function(...)local t={...};for k,v in ipairs(t) do t[k]=tostring(v) end; table.insert(h.tx,t)end,
  log=function(msg)h.last=msg end,bag=function()return h.bag end,undo=function(b) h.undo=h.undo+1;if h.noProof then return false end;h.bag=b;return true end}
 h.obj=C.new(api);h.obj:add("box",h);h.obj:reset(host)
 function h:pop()return assert(table.remove(self.tx,1))end
 function h:receive(other)return self.obj:receive(other:pop())end
 function h:tick(dt)time=time+(dt or 0.3);self.obj:tick(time)end
 return h
end
local function start(initial)
 time=0;local H,G=side(true,initial),side(false)
 G:tick(2);assert(H:receive(G));assert(G:receive(H));assert(B.format(H.data)==B.format(G.data))
 return H,G
end
local function pair(h,g)assert(h:receive(g));assert(g:receive(h));assert(B.format(h.data)==B.format(g.data))end
local total=0
local function run(name,f) f();total=total+1 end
for i=1,3 do run("concurrent deposit",function()
 local h,g=start()
 h.data[0]=item(2);g.data[i==1 and 1 or 0]=item(3,i~=3 and "B" or "A")
 g:tick();pair(h,g)
 assert(h.data[0].n==2 and h.data[1].n==3)
end)end
run("concurrent withdrawal",function()
 local h,g=start({[1]=item(5)})
 h.data[1]=item(3);g.data[1]=item(4);g:tick();pair(h,g);assert(g.data[1].n==2)
end)
run("duplicate last",function()
 local h,g=start({[0]=item(1)});h.data={};g.data={};g.bag={[0]=item(1)}
 g:tick();pair(h,g);assert(g.undo==1 and not next(g.bag))
end)
run("failed inverse",function()
 local h,g=start({[0]=item(1)});h.data={[0]=item(2,"B")};g.data={};g.noProof=true
 g:tick();assert(h:receive(g));assert(not g:receive(h));assert(g.obj.boxes.box.blocked and not next(g.data))
end)
run("no bag rollback if chest refused",function()
 local h,g=start({[0]=item(1)});h.data={[0]=item(2,"B")};g.data={};g.refuse=true
 g:tick();assert(h:receive(g));assert(not g:receive(h));assert(g.obj.boxes.box.blocked and g.undo==0)
end)
run("full",function()
 local h,g=start();h.cap=1;h.data[0]=item(1);g.data[0]=item(1,"B");g:tick();pair(h,g);assert(g.undo==1 and h.data[0].n==1)
end)
run("dirty arrival",function()
 local h,g=start();g.data[1]=item(3);h.data[0]=item(2);h:tick()
 assert(g:receive(h));pair(h,g);assert(g.data[0] and g.data[1])
end)
run("lost ack + duplicate",function()
 local h,g=start();g.data[0]=item(3);g:tick()
 assert(h:receive(g));local old=h:pop()
 g:tick(2);assert(not h:receive(g));assert(g:receive(h));assert(not g.obj:receive(old) and h.writes==1 and not g.obj.boxes.box.pending)
end)
run("queued second edit",function()
 local h,g=start();g.data[0]=item(3);g:tick();g.data[1]=item(2);h.data[2]=item(1)
 assert(h:receive(g));assert(g:receive(h));pair(h,g);assert(h.data[0] and h.data[1] and h.data[2])
end)
run("malformed input",function()
 local h,g=start();for _,s in ipairs({"", "0,/Game/A,1,0,a","0,/Game/A,1,0,;", "0,/Game/../A,1,0,","0,/Game/A,1,0,"..("aa"):rep(4097)})do
 assert(not B.parse(s));assert(not h.obj:receive({"c","E","box","55","1",s}))
 end
 assert(not g.obj:receive({"c","S","box","1","0","sync",B.format({[0]=item(100)})}))
 assert(h.writes==0 and g.writes==0)
end)
run("new session",function()
 local h,g=start();h.data[2]=item(3);h:tick();local stale=h:pop()
 h.obj:reset(true);g.obj:reset(false);assert(not g.obj:receive(stale));g:tick(2);pair(h,g)
end)
run("host streams out after write",function()
 local h,g=start()
 g.data[0]=item(3);g:tick();assert(h:receive(g));h:pop()
 h.obj:remove("box");h.obj:add("box",h);g:tick(2);assert(not h:receive(g));assert(g:receive(h))
 assert(h.writes==1 and g.obj.boxes.box.rev==3 and g.data[0].n==3)
 h.obj:remove("box");h.obj:add("box",h);h.data[1]=item(5);g:tick(9);pair(h,g)
end)
print("PASS chest pairs",total)
local function put(path,s,mode)local f=assert(io.open(path,mode or "wb"));assert(f:write(s));f:close()end
local inp="coop_in_37.log"
put("coop_session.txt","37 C 1\r\nLocal\n");put(inp,"a\r\nerr\nb\npartial")
local N=require"network";N.update(1);assert(N.connected and N.role=="C")
local rec={}
local function cb(s)if s=="err" then error("intentional")end;rec[#rec+1]=s end
N.receive(cb);assert(table.concat(rec)=="ab")
put(inp,"42\nbroken\0msg\r\n"..("x"):rep(300000).."\ndone\n","ab");N.receive(cb);N.receive(cb)
assert(table.concat(rec)=="abpartial42done")
put("coop_session.txt","");N.update(2);assert(N.connected);N.update(3);assert(not N.connected)
put("coop_session.txt","38 H 1X");N.update(4);assert(not N.connected)
put("coop_session.txt","38 H 1");put("coop_in_38.log","fresh\n");N.update(5);N.receive(cb);assert(N.connected and rec[#rec]=="fresh")
print("PASS network stream, partial/oversize/callback/invalid session/reconnect")

local box={};local n=0
local bx=B.new({now=function()return 0 end,read=function()return box end,quick=function()return 1 end,write=function(h,d)n=n+1;if n==1 then return false end;box=d;return true end})
bx:add("paint",{});local event={"i","paint","1",B.format({[0]=item(1)})}
bx:receive(event);assert(not bx.rev.paint and not next(box));bx:receive(event);assert(bx.rev.paint==1 and box[0].n==1)
print("PASS repeated legacy update after refused write")
local gear,rot,boat,name,avatar=require"gear",require"rot",require"boats",require"nametag",require"avatar"
for n=-180,180 do
 local t={x=333300,y=17,z=-50,p=n/5,w=n,r=n/4}
 local x,y,z,a=boat.toWorld(t,boat.toDeck(t,332800,150,280,179))
 assert(math.abs(x-332800)+math.abs(y-150)+math.abs(z-280)+math.abs(a-179)<1e-6)
 local r=gear.relative(t,t)
 for k,v in pairs(r)do assert(math.abs(v)<1e-6) end
end
assert(rot.r({ROLL=2})==2 and rot.w({Yaw=11})==11 and rot.p({pitch=34})==34)
assert(#gear.parse("a,b||a,b,c|")==2 and #gear.parse("-")==0)
local a,w=name.layout(("Игрок"):rep(50));assert(w==119 and #a>0 and #a<=420)
local _,w2=name.layout("");assert(w2==0)
assert(avatar.mayRebuild(0) and not avatar.mayRebuild(4) and avatar.mayRebuild(5) and avatar.mayRebuild(10) and avatar.mayRebuild(15) and not avatar.mayRebuild(25) and avatar.mayRebuild(45))
local boats=boat.new{now=function()return 1 end};boats:add("b",{})
for _,flag in ipairs({"-","inf","3"})do boats:receive({"b","b","0","1","2","3","4","5","6",flag});assert(not boats.boats.b.r)end
boats:receive({"b","b","0","1","2","3","4","5","6","2"});assert(boats.boats.b.r.helm)
local power=require"power";local level=5
local r=power.new({amounts=function()return {[0]={n=level,max=10}}end,set=function(h,t,delta)level=level+delta end})
r:add("test",{})
for _,bad in ipairs({{"r","test","0","2","0","4"},{"r","test","0","8","1"},{"r","test","0","1e300"},{"r","test","19","1"}})do r:receive(bad);assert(level==5)end
r:receive({"r","test","0","18"});assert(level==10);r.host=true;r:receive({"r","test","0","0"});assert(level==10)
print("PASS gear, rot, nametag, avatar, boats, power")

-- Non-authoritative transport messages must not move inventory across worlds.
local B,C=require("boxes"),require("chests")
local now=0
local function glass(n)
  if n==0 then return {} end
  return {[0]={path="/Game/I.Glass",hex="",flags=1,n=n}}
end
local function side(host,n)
  local a={items=glass(n),out={},writes=0}
  a.m=C.new{
    now=function() return now end,distance=function()return 50 end,cap=function()return 4 end,
    read=function(h)return h.items end,bag=function()return {} end,
    write=function(h,t)h.items=t;h.writes=h.writes+1;return true end,
    send=function(...)local t={...};for i,v in ipairs(t)do t[i]=tostring(v)end;a.out[#a.out+1]=t end,
    log=function(s)a.last=s end}
  a.m:reset(host);a.m:add("box",a)
  function a:pop()return assert(table.remove(self.out,1))end
  function a:pull(other)return self.m:receive(other:pop())end
  function a:tick()now=now+1.4;self.m:tick(now)end
  return a
end
local function joined(n)
  local g,h=side(false,n),side(true,n)
  g:tick();assert(h:pull(g));assert(g:pull(h))
  return h,g
end
for _,polled in ipairs({true,false})do
  local h,g=joined(1)
  g.items={}
  if polled then g:tick();g:pop() end
  g.m:reset(false)
  local other=side(true,3)
  g:tick();assert(other:pull(g));assert(not g:pull(other))
  assert(g.m.boxes.box.blocked and not next(g.items) and other.items[0].n==3 and other.writes==0)
end
do
  local h,g=joined(4)
  g.items=glass(2);g:tick()
  local req=g:pop();assert(h.m:receive(req));assert(h.items[0].n==2)
  local a=h:pop()
  local altered={table.unpack(req)};altered[6]="-"
  assert(not h.m:receive(altered) and not next(h.out))
  h.m:reset(true);g.m:reset(false)
  assert(not g.m:receive(a) and not h.m:receive(req))
  g:tick();assert(h:pull(g));assert(g:pull(h))
  assert(not h.m:receive(req) and h.writes==1 and g.items[0].n==2)
  local new=side(false,0)
  new:tick();assert(h:pull(new));assert(new:pull(h))
  new.items=glass(1);new.m.serial=tonumber(req[4])-1;new:tick()
  assert(h:pull(new));assert(new:pull(h));assert(h.items[0].n==1 and h.writes==2)
end
do
  local h,g=joined(4)
  g.items=glass(3);g:tick();local req=g:pop()
  for _,i in ipairs({4,5,6,7,8})do
    local bad={table.unpack(req)};bad[i]="?"
    assert(not h.m:receive(bad))
  end
  assert(h.writes==0 and h.m:receive(req))
  local resp=h:pop()
  for _,i in ipairs({4,5,6,7,8,9})do
    local bad={table.unpack(resp)};bad[i]="?"
    assert(not g.m:receive(bad))
  end
  assert(g.m:receive(resp))
end
print("PASS session identity, reconnect, stale data, new guest, conflicting edits")

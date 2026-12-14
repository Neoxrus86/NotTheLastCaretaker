-- Two worlds may independently allocate the same native slot number.
-- Never use an old raw delete for a new, differently named network body.
local Core=require("sync_core")
local Runtime=require("runtime_actor")
local Net=require("network")
local pid=tostring(math.mininteger+95)
local class="/Game/Blueprints/BP_DynamicMeshActor.BP_DynamicMeshActor_C"
local asset="/Game/Data/Assets/Materials/DA_Prop_Beam.DA_Prop_Beam"
local function side(tag)
  local s={t=0,deleted=0,born=0,events={}}
  local c=Core.new({
    now=function()return s.t end, log=function()end,
    send=function(line)s.events[#s.events+1]=line end,
    describe=function()return {class=class,x=1,y=2,z=3,p=0,w=0,r=0,items=asset.."=1"} end,
    label=function()return asset end,
    cargoAllowed=Runtime.cargo,
    hand=function()end, grabbed=function()end,
    canSpawn=function()return true end,
    spawn=function()s.born=s.born+1;return pid,{} end,
    destroy=function()s.deleted=s.deleted+1 end
  },tag)
  s.c=c
  c.connected=true
  function s:tick(t)self.t=t;c:tick()end
  function s:receive(line)
    if Net.syncLine(c,line,function()if tag=="H" then c:snapshot() end end) then return end
    c:receive(line)
  end
  function s:send(to)
    for _,v in ipairs(self.events) do to:receive(v) end
    self.events={}
  end
  return s
end
local cases,fail=0,{}
local function test(label,fn)
  cases=cases+1
  local ok,e=pcall(fn)
  if not ok then fail[#fail+1]=label.." "..tostring(e) end
end
for _,when in ipairs({"pending","published","replica"}) do
  for _,label in ipairs({asset,""}) do
    test("raw delete "..when.." label="..tostring(label~=""),function()
      local h,g=side("H"),side("C")
      -- Replay the tombstone of a saved item after the other side created
      -- a fresh one with an independently allocated local runtime ID.
      h.c:note(pid);h.c:itemBegin(pid,{},false);h.c:itemEnd(pid,0,label);h:tick(1)
      h.events={}
      h:receive("Q\tC\t93-2")
      if when=="replica" then
        local source=side("H")
        source.c:itemBegin(tostring(math.mininteger+24),{},true)
        source:tick(1);source:send(g);g:tick(1)
        assert(g.born==1)
      else
        g.c:itemBegin(pid,{},true)
        if when=="published" then g:tick(1) end
      end
      assert(g.c:trusted(pid))
      h:send(g)
      assert(g.deleted==0 and not g.c.tomb[pid],"raw ID removed unrelated item")
      g:tick(2)
      local key=g.c:net(pid)
      assert(key~=pid and g.c.spawned[key]==pid)
      g:receive("D\t"..key.."\t"..asset)
      assert(g.deleted==1 and g.c.tomb[key]==asset)
    end)
  end
end
test("raw saved item delete remains valid",function()
  local g=side("C")
  g.c:note(pid);g.c:itemBegin(pid,{},false)
  g:receive("D\t"..pid.."\t"..asset)
  assert(g.deleted==1 and g.c.tomb[pid]==asset)
end)
test("remote delete preceding a saved actor still applies",function()
  local g=side("C")
  g.c:note(pid)
  g:receive("D\t"..pid.."\t"..asset)
  g.c:itemBegin(pid,{},false)
  assert(g.deleted==1)
end)
print("item deletion tests",cases-#fail,cases)
assert(#fail==0,table.concat(fail,"\n"))

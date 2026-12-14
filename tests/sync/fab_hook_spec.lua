-- Exercise the production event hooks without creating a native fabricator.
local dir=...
local file=assert(io.open(dir.."/world_sync.lua","rb"))
local code=file:read("a");file:close()
local first=assert(code:find("local fabEcho, fabLog",1,true))
local last=assert(code:find('  if k == "h" then',first,true))
local function handle(id)return {GetAddress=function()return id end}end
local actors,sent,handled,notices={},0,0,0
local world=handle(10)
local W={send=function()sent=sent+1 end,buildNotice=function()notices=notices+1 end}
local core={connected=true}
local env=setmetatable({
  W=W,core=core,world=world,pawn=handle(11),try=pcall,log=function()end,
  dist=function()return 1 end,dying=function(a)return a.dying end,
  ok=function(a)return a~=nil and not a.invalid end,path=function(a)return a.path end,
  FindAllOf=function(name)assert(name=="VoyageFabricator");return actors end
},{__index=_G})
assert(load(code:sub(first,last-1).."end","@fabricator-hooks","t",env))()
local fn="OnFabricationFinished"
local function machine(i)
  local a=handle(100+i)
  a.world,a.path,a.name=world,"dynamic_"..i,"BP_Fabricator_C"
  function a:GetClass()return self end
  function a:GetFName()return self end
  function a:ToString()return self.name end
  function a:GetWorld()return self.world end
  function a:K2_GetActorLocation()return {X=100+i,Y=200,Z=300} end
  a[fn]=function(self)
    handled=handled+1
    if self.fail then error("native refusal") end
    W.fabEvent(self,fn)
  end
  return a
end
local key="fab/2,4,6"
local cases,failed=0,{}
local function test(label,f)
  cases=cases+1
  actors,sent,handled,notices={machine(1),machine(2)},0,0,0
  local ok,e=pcall(f)
  if not ok then failed[#failed+1]=label.." "..tostring(e) end
end
for _,why in ipairs({"dying","invalid","other world","location","different key"}) do
  test("unique "..why,function()
    local b=actors[2]
    if why=="dying" then b.dying=true
    elseif why=="invalid" then b.invalid=true
    elseif why=="other world" then b.world=handle(12)
    elseif why=="location" then b.name="BP_Location_Fabricator_C"
    else b.path="Blueprint_UAID_unique" end
    W.extraReceive("a",{key,fn})
    assert(handled==1 and sent==0 and notices==0)
    W.fabEvent(actors[1],fn)
    assert(sent==1 and notices==1)
  end)
end
test("ambiguous receiver",function()
  W.extraReceive("a",{key,fn})
  assert(handled==0)
end)
test("ambiguous sender",function()
  W.fabEvent(actors[1],fn)
  assert(sent==0 and notices==1)
end)
test("location placement remains local",function()
  actors[1].name="BP_Location_Fabricator_C"
  W.fabEvent(actors[1],fn)
  assert(sent==0 and notices==1)
end)
test("static identities separate crowded machines",function()
  actors[1].path="Machine_UAID_unique"
  W.extraReceive("a",{actors[1].path,fn})
  assert(handled==1 and sent==0)
end)
test("no invocation for unrecognised payload",function()
  actors[2]=nil
  W.extraReceive("a",{key,fn,"extra"})
  W.extraReceive("a",{key,"UnknownEvent"})
  assert(handled==0)
end)
test("native refusal leaves echo guard clear",function()
  actors[2]=nil
  actors[1].fail=true
  W.extraReceive("a",{key,fn})
  W.fabEvent(actors[1],fn)
  assert(handled==1 and sent==1 and notices==1)
end)
print("legacy fabricator event tests",cases-#failed,cases)
assert(#failed==0,table.concat(failed,"\n"))

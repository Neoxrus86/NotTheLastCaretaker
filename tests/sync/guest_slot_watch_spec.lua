-- Real profile code. Model only the engine's save queries and a source image.
-- No local save directory, writable handle, inventory write or send is needed.
local P=require("guest_profile")
local owner=("1"):rep(17)
local base=owner.."/"..owner.."_"
local manual,auto=base.."0",base.."AutoSave_0"
local other=("2"):rep(17)
local foreign=other.."/"..other.."_0"
local image="GVAS imported example"
local state
local queries,writes,reads,sends,changes={},{},0,0,0
local function write(path)writes[#writes+1]=path or "write";return nil end
io.open=function(path,mode)
  if mode~="rb" then return write(path) end
  if path=="source" then
    return {read=function()return image end,close=function()return true end,
      seek=function(_,op,n)return op=="end" and #image or n end}
  end
  if path:match("^coop_profile6_") then return nil end
  reads=reads+1
end
os.rename,os.remove=write,write
local function str(v)return {ToString=function()return v end}end
local function slotName()return str(state.slot)end
local function valid()return true end
local last={IsValid=valid,GetSlotName=slotName,UE4SSLastSeenUtc={Ticks=1}}
local saves={IsValid=valid,GetLastSaveGame=function()return last end,GetLastSaveSlotName=slotName,
  HasPendingSaveGame=function()return state.busy end,GetTimeSinceLastSave=function()return .1 end}
local gs={IsValid=function()return state.answer~="invalid" end}
function gs:DoesSaveGameExist(slot,index)
  queries[#queries+1]={slot=slot,index=index,at=state.now}
  if state.answer=="error" then error("fake private data "..owner) end
  if state.answer=="nil" then return nil end
  return state.answer
end
function FindFirstOf(k)assert(k=="VoyageGameStateSubsystem");return saves end
function StaticFindObject(k)
  if k=="/Script/Engine.Default__GameplayStatics" then return gs end
end
local chests={quiet=valid}
local function setup(requested,role)
  queries={}
  state={slot=requested or manual,logs={},now=0,role=role or "C",answer=false}
  if requested then P.arm(assert(P.incoming("source",requested,requested==auto and true or nil))) end
  state.p=P.new({
    log=function(line)state.logs[#state.logs+1]=line end,
    send=function()sends=sends+1 end,
    replace=function()changes=changes+1 end,
    bag=function()return {} end})
  state.p:early(0,state.role,true)
  state.logs={}
  state.p:link()
end
local function tick(now)
  state.now=now
  state.p:tick(now,state.role,chests)
end
local function span(a,b)for i=a,b do tick(i)end end
local function warned()
  assert(#state.logs==1 and state.logs[1]:match("^slot7 warning"))
  assert(not state.logs[1]:find(owner,1,true) and not state.logs[1]:find("profile6",1,true))
  assert(not state.logs[1]:find("session7",1,true) and not state.logs[1]:find("/",1,true))
  for _,q in ipairs(queries)do assert(q.slot==manual and q.index==0)end
end

-- A missing import is reported once, without an attempted repair. Rejoining
-- the same world after the warning must not emit it again.
setup(manual)
span(0,14)
assert(#state.logs==0 and #queries==2 and queries[1].at==5 and queries[2].at==10)
tick(15)
warned()
state.p:link()
span(16,65)
assert(#queries==3);warned()

-- Auto rotation, other manual saves and a briefly absent slot. Always query
-- the original manual name, never the current autosave or a guessed path.
setup(manual)
state.answer=true
tick(0)
for n=1,6 do
  state.slot=n%3==0 and base.."8" or base.."AutoSave_"..(n%2)
  state.answer=n%3==0
  span(n*5-4,n*5)
end
assert(#queries==6 and #state.logs==0)
state.slot=auto;state.answer=false
span(31,44);assert(#state.logs==0)
tick(45);warned()

-- A pending save, opaque engine response, invalid handle, thrown error,
-- another owner and a disconnected link each break the sequence.
for _,kind in ipairs({"busy","nil","error","invalid","different","link","gap"}) do
  setup(manual)
  span(0,10)
  assert(#queries==2 and #state.logs==0)
  if kind=="link" then state.p:link()
  elseif kind=="busy" then state.busy=true
  elseif kind=="different" then state.slot=foreign
  elseif kind~="gap" then state.answer=kind end
  local t=kind=="gap" and 30 or 15
  tick(t)
  assert(#state.logs==0,kind)
  state.busy,state.answer,state.slot=false,false,manual
  span(t+1,t+9);assert(#state.logs==0,kind)
  span(t+10,t+20);warned()
end

-- No verified import, host role, or a ticket for an autosave cannot arm it.
for _,entry in ipairs({{nil,"C"},{manual,"H"},{auto,"C"}})do
  setup(entry[1],entry[2])
  span(0,30)
  assert(#queries==0 and #state.logs==0)
end
assert(#writes==0 and reads==0 and sends==0 and changes==0)
print("PASS guest manual slot availability, rotation, relink, private warning and zero writes")

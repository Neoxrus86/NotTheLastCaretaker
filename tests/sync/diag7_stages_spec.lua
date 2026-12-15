-- Observe the real core tick on a controlled clock, no engine or files written.
local dir=...
local t,fail,logs,D,C,reads
local function at(ms)t=ms;return ms/1000 end
local function setup()
  t,fail,logs,reads=0,false,{},0
  local env=setmetatable({
    os={clock=function()
      reads=reads+1
      if fail then error("synthetic") end
      return t/1000
    end},
    print=function(s)assert(#s<512 and not s:find("synthetic",1,true));logs[#logs+1]=s end
  },{__index=_G})
  D=assert(loadfile(dir.."/coop_diag.lua","t",env))()
  env.require=function(name)if name=="coop_diag" then return D end;return require(name)end
  C=assert(loadfile(dir.."/sync_core.lua","t",env))()
  D.bind("C",("ab"):rep(16),1)
  D.mark(true)
end
local function frame(ms)
  local p=D.beginFrame(at(ms))
  at(ms+1);D.endFrame(p,true)
end
local function complete(offset,case)
  local p=assert(D.beginLoop(at(offset)))
  D.sample("perf","play_loop_us",160000)
  for i=1,3 do at(t+1);D.phase(i) end
  at(t+1);D.stage(1)
  at(t+2);if case~="missing" then D.stage(2) end
  if case=="repeat" then D.stage(2) end
  at(t+3);D.stage(3)
  local order={}
  local function step(i,delta)
    return function()
      order[#order+1]=i
      at(t+delta)
    end
  end
  local c={
    api={now=function()return t/1000 end},
    flushItems=step(1,4),poll=step(2,5),tickDoors=step(3,6),
    tickPlats=step(4,0),tickDeferred=step(5,0),tickLevers=step(6,0),pollHand=step(7,0),
    pollSocks=step(8,7),tickMooring=step(9,8),doLinks=step(10,0),tickShapes=step(11,0),
    moves=step(12,9),tickMods=step(13,10),nextSpawnTry=1e5,cargo={retry=step(14,11)}
  }
  C.tick(c)
  for i=1,14 do assert(order[i]==i) end
  assert(#order==14)
  local before=t
  at(case=="cross" and before-1 or before+1);D.phase(4)
  at(before+2);D.phase(5)
  for i=12,17 do
    at(t+i)
    if case=="fault" and i==14 then D.fault(2,"synthetic") end
    if case=="reentry" and i==13 then assert(not D.beginFrame(t/1000)) end
    if case=="pause" and i==14 then D.mark(false);D.mark(true) end
    fail=case=="clock" and i==13
    if not (case=="short" and i==17) then D.stage(i) end
    fail=false
    if case=="rollback" and i==13 then at(t-30) end
    if case=="rollback" and i==14 then at(t+30) end
  end
  D.endLoop(p,at(offset+160),true,offset/1000,(offset+159)/1000)
end
local expected={a_build=12,a_cargo=25,a_poll=5,a_device=6,a_sockets=7,a_links=8,a_machines=4,
  t_extras=12,t_chests=13,t_profile=14,t_boxes=15,t_ship=16,t_gear=17,t_finish=1}
local function exists(key,n,v)
  local s=("%s=%d/%d/%d/%d"):format(key,n,n*v,v,v)
  assert(table.concat(logs):find(s,1,true),key)
end
setup()
for _,k in ipairs({"loop_us","gap_ms","play_gap_ms","world_us"})do D.sample("perf",k,1) end
D.add("perf","adapter_error");D.add("perf","loop_error")
D.endLoop(D.beginLoop(0),at(1),true)
frame(2)
complete(10)
frame(180)
complete(320)
frame(500)
D.finish()
local a,b=0,0
for k,v in pairs(expected)do
  exists(k.."_us",2,v*1000)
  if k:sub(1,1)=="a" then a=a+v else b=b+v end
end
exists("actors_us",2,a*1000)
exists("tail_us",2,b*1000)
assert(a==67 and b==88)
local text=table.concat(logs)
assert(not text:find("limit perf",1,true))
assert(text:find("skipped=0 invalid=0 failed=0",1,true))
assert(text:find("event perf parts 160000 159000 1000 1000 1000 67000 1000 88000",1,true))
-- Nine public fields here. The extra 14 do not consume any of the other 15.
setup()
complete(10)
for i=1,16 do D.sample("perf","misc"..i,1,true) end
D.finish()
text=table.concat(logs)
assert(text:find("limit perf skipped=1 metrics=1",1,true))
assert(text:find("misc15=",1,true) and not text:find("misc16=",1,true))
-- A bad intermediate stage invalidates only this refinement. On a fault,
-- pause or nested entry, the old timing guard also cuts the coarse result.
for _,why in ipairs({"missing","repeat","clock","cross","rollback","short","fault","pause","reentry"})do
  setup()
  complete(10)
  complete(210,why)
  complete(410)
  D.finish()
  for k,v in pairs(expected)do exists(k.."_us",2,v*1000) end
  local n=(why=="fault" or why=="pause" or why=="reentry") and 2 or 3
  exists("full_us",n,160000)
end
setup()
local n=reads
for i=1,17 do D.stage(i) end
assert(n==reads)
D.mark(false)
for i=1,17 do D.stage(i) end
assert(n==reads)
D.finish()
print("PASS complete actor and tail subspans, bounded metrics, independent failures")

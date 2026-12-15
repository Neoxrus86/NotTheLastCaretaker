-- Synthetic local clocks in milliseconds. No engine, I/O, network or global state.
local dir=...
local t,steps,logs,sinkBad,clockBad,D
local function use(ms) t=ms/1000;return t end
local function now()
  steps=steps+1
  if clockBad then error("private") end
  return t
end
local function trace(s)
  if sinkBad then error("private") end
  assert(not s:find("private",1,true) and #s<512)
  logs[#logs+1]=s
end
local id=("3a"):rep(16)
local function start()
  t,steps,logs,sinkBad,clockBad=0,0,{},false,false
  local env=setmetatable({os={clock=now},print=trace,io={},require=false},{__index=_G})
  D=assert(loadfile(dir.."/coop_diag.lua","t",env))()
  assert(not D.beginFrame(0))
  D.bind("H",id,1)
  assert(not D.beginLoop(0))
  D.mark(true)
  return D
end
local function hits(s)
  local n=0
  for _,l in ipairs(logs)do if l:find(s,1,true)then n=n+1 end end
  return n
end
local function one(s)assert(hits(s)==1,s)end
local function frame(at,cost)
  local p=assert(D.beginFrame(use(at)))
  use(at+cost)
  D.endFrame(p,true)
end
local function loop(at,cost)
  local p=assert(D.beginLoop(use(at)))
  local ready=at+3
  for i,ms in ipairs({2,3,8,16,22}) do use(ready+ms);D.phase(i) end
  D.endLoop(p,use(at+cost),true,ready/1000,(ready+30)/1000)
end

start()
frame(0,2)
loop(5,40)
frame(90,2)
loop(265,40)
frame(310,1)
D.finish()
one("event perf parts 40000 30000 2000 1000 5000 8000 6000 8000\n")
one("event perf frame 90000 2000 40000 48000 1\n")
one("event perf timer 260000 40000 220000\n")
one("fr_span_us=2/310000/90000/220000")
one("fr_out_us=2/226000/48000/178000")
one("fr_late=2")
one("tm_wait_us=1/220000/220000/220000")
one("extra_us=2/20000/10000/10000")
one("rx_us=2/10000/5000/5000")
one("swarm_us=2/12000/6000/6000")
one("events=3 skipped=0 invalid=0 failed=0")

-- A timer can contain a W.frame fallback. It never starts another observed frame.
-- A frame interval may contain zero or several complete timer calls.
start()
frame(0,0);frame(10,0)
loop(15,35);loop(90,36)
frame(135,1)
D.finish()
one("event perf frame 125000 0 71000 54000 2\n")
one("fr_cb_us=2/0/0/0")
one("tm_span_us=1/75000/75000/75000")

-- Use the full bounded metric set. Repeated slow callbacks must not emit per-frame rows.
start()
for _,name in ipairs({"gap_ms","play_gap_ms","loop_us","play_loop_us","world_us"}) do D.sample("perf",name,1) end
D.add("perf","adapter_error")
D.add("perf","loop_error")
D.endLoop(D.beginLoop(0),use(1),true) -- no controller, no W.tick
for i=1,95 do
  local at=i*300
  frame(at,2);loop(at+5,40)
end
D.finish()
assert(hits("event perf frame ")<=3 and hits("event perf parts ")<=3 and hits("event perf timer ")<=3)
one("fr_late=94")
one("split_drop=1")
one("full_us=95/3800000/40000/40000")
assert(hits("limit perf")==0 and hits("skipped=0 invalid=0 failed=0")==1)

-- Never bridge a pause, link change, failed callback or backwards clock.
for _,kind in ipairs({"pause","link","fault","failed","reenter","rollback","absent","clock"}) do
  start()
  frame(1,2)
  if kind=="pause" then D.mark(false);D.mark(true)
  elseif kind=="link" then use(4);D.bind("H",id,2)
  elseif kind=="fault" then
    local p=D.beginLoop(use(5));D.fault(2,"private")
    D.endLoop(p,use(70),true)
  elseif kind=="failed" then
    local p=D.beginLoop(use(5));D.endLoop(p,use(70),false)
  elseif kind=="reenter" then
    local p=D.beginLoop(use(5));assert(not D.beginFrame(use(6)));D.endLoop(p,use(70),true)
  elseif kind=="rollback" then assert(not D.beginLoop(use(2)))
  elseif kind=="absent" then D.beginFrame(use(5));assert(not D.beginLoop(use(12)))
  else
    local p=D.beginFrame(use(5));clockBad=true;D.endFrame(p,true);clockBad=false
    assert(not D.beginLoop(use(70)))
  end
  frame(500,3);frame(510,1)
  D.finish()
  one("fr_span_us=1/10000/10000/10000")
  assert(hits("event perf frame ")==0 and hits("full_us=")==0,kind)
end

-- Partial W.tick, missing or misplaced probes and corrupted stamps must not fabricate work.
for _,kind in ipairs({"early","incomplete","repeat","bad","fail","negative","oversize"}) do
  start()
  local p=D.beginLoop(use(2))
  if kind~="early" then
    for i=1,5 do
      if kind=="bad" and i==3 then t=0/0 else use(4+i) end
      clockBad=kind=="fail" and i==4
      if i~=5 or kind~="incomplete" then D.phase(i) end
      if i==4 and kind=="repeat" then D.phase(4) end
    end
  end
  clockBad=false
  D.endLoop(p,use(kind=="oversize" and 20000 or 25),true,kind=="negative" and -.1 or .004,.020)
  D.finish()
  one("split_drop=1")
  assert(hits("full_us=")==0 and hits("event perf parts")==0,kind)
end
start()
frame(0,1);sinkBad=true;frame(120,3);sinkBad=false;frame(130,2)
D.finish()
one("failed=1")
one("fr_span_us=2/130000/10000/120000")
print("PASS perf callbacks, disjoint spans, coverage, cuts and bounded output")

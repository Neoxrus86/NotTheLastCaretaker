-- Bounded co-op diagnostics. Local UE4SS log only. No reads from the game,
-- files, transport, wall clock or RNG. Callers supply already observed data.
local D={}
local V=1
local LIMIT=2147483647
local NAMES={phone=40,quest=40,chest=40,build=72,boat=48,save=40,water=32,night=36}
local INTERVAL=30000
local BURST=320
local permit={
  session=32, save=48, chest=120, cargo=120, recycle=96, xp=64,
  night=44, water=36, boat=32, cable=48, build=80, net=32,
  avatar=32, phone=44, quest=32, perf=24,
}
local printLine,clock=print,os.clock
local function protected(f,...)
  local ok,value=pcall(f,...)
  if ok then return value end
end
local function int(x)
  if type(x)=="number" and x>=-LIMIT and x<=LIMIT then return math.tointeger(x) end
end
local function key(k)
  return type(k)=="string" and #k<=20 and k:find("^[a-z][a-z0-9_]*$")
end
-- A short correlation label, not an identity, receipt or integrity check.
-- Do not pass player IDs, names, paths from disk or object addresses.
local function hash(s)
  if type(s)=="number" then
    if not math.tointeger(s) then return 0 end
    s=tostring(math.tointeger(s))
  end
  if type(s)~="string" or #s==0 or #s>512 then return 0 end
  local h=2166136261
  for i=1,#s do h=((h ~ s:byte(i))*16777619)&0xffffffff end
  return h%LIMIT+1
end
function D.ref(s)return protected(hash,s) or 0 end
local function item(s)
  if type(s)~="string" or #s>1024 then return 0 end
  local raw=s:match("^[^=|,\t]*")
  return raw and hash(raw:match("([^./\\]+)$")) or 0
end
function D.item(s)return protected(item,s) or 0 end
local active,writing
local function millis()
  local t=clock()
  if type(t)=="number" and t>=0 and t<1e9 then return math.floor(t*1000+.5) end
end
local function count(s,name)
  local group=s.stats[name]
  if not group then
    group={sent=0,dropped=0,metrics=0,values={},order={}}
    s.stats[name]=group
    s.order[#s.order+1]=name
  end
  return group
end
local function emit(s,now,body)
  s.seq=s.seq+1
  local line=("[Coop] diag7 v=%d role=%s run=%s link=%d n=%d t=%d %s\n"):format(
    V,s.role,s.id,s.link,s.seq,math.max(s.ms,now-s.start,0),body)
  s.ms=math.max(s.ms,now-s.start,0)
  -- A failing sink must not interrupt the simulation or recurse into itself.
  writing=true
  local ok=pcall(printLine,line)
  writing=false
  if not ok then s.failed=s.failed+1 end
end
local function closeWindow(s,now,reason)
  local span=math.max(0,now-s.begin)
  for _,name in ipairs(s.order) do
    local g=s.stats[name]
    local prefix=("stats %s span=%d"):format(name,span)
    local text=prefix
    local function put(field)
      if #text+#field>345 then emit(s,now,text);text=prefix end
      text=text.." "..field
    end
    for _,k in ipairs(g.order) do
      local v=g.values[k]
      if v.min then
        put(("%s=%d/%d/%d/%d"):format(k,v.n,v.sum,v.min,v.max))
      else
        put(k.."="..v.sum)
      end
    end
    if #text>#prefix then emit(s,now,text) end
    if g.dropped>0 then emit(s,now,("limit %s skipped=%d metrics=%d"):format(name,g.dropped,g.metrics)) end
  end
  local missed=s.failed
  emit(s,now,("window %s span=%d events=%d skipped=%d invalid=%d failed=%d"):format(
    reason,span,s.sent,s.dropped,s.invalid,missed))
  s.failed=s.failed-missed
  s.sent,s.dropped,s.invalid=0,0,0
  s.stats,s.order,s.begin={},{},now
end
local function bind(role,transfer,link)
  if writing or (role~="H" and role~="C") or not int(link) or link<=0 or link>999999999 then return end
  if type(transfer)~="string" or #transfer~=32 or not transfer:find("^[a-f0-9]+$") then return end
  local now=millis()
  if not now then return end
  local id=("%08x"):format(hash("coop-report-v1/"..transfer))
  local s=active
  if s and s.id==id and s.role==role then
    if link>s.link then
      closeWindow(s,now,"link")
      s.link=link
      emit(s,now,"open resume")
    end
    return
  end
  if s then closeWindow(s,now,"change") end
  active={role=role,id=id,link=link,seq=0,start=now,begin=now,ms=0,
    sent=0,dropped=0,failed=0,invalid=0,order={},stats={}}
  emit(active,now,"open start")
end
function D.bind(...)protected(bind,...) end
local function pump(stop)
  local s=active
  if writing or not s then return end
  local t=millis()
  if not t then return end
  if stop then
    closeWindow(s,t,"stop")
    active=nil
  elseif t<s.begin then
    closeWindow(s,t,"clock")
  elseif t-s.begin>=INTERVAL then
    closeWindow(s,t,"period")
  end
end
function D.pump()protected(pump,false)end
function D.finish()protected(pump,true)end
local function reject(s)
  s.invalid=s.invalid+1
end
local function drop(s,g,metric)
  if metric then g.metrics=g.metrics+1 end
  s.dropped=s.dropped+1
  g.dropped=g.dropped+1
end
local function event(name,op,...)
  local s=active
  if not s or writing then return end
  local cap=permit[name]
  local n=select("#",...)
  if not cap or not key(op) or n>8 then return reject(s) end
  local g=count(s,name)
  if g.sent>=cap or (s.sent>=BURST and name~="session" and name~="save") then return drop(s,g) end
  local vals={"event",name,op}
  for i=1,n do
    local v=int(select(i,...))
    if not v then return reject(s) end
    vals[#vals+1]=v
  end
  local now=millis()
  if not now then return reject(s) end
  g.sent,s.sent=g.sent+1,s.sent+1
  emit(s,now,table.concat(vals," "))
end
function D.event(...)protected(event,...) end
local function metric(measure,name,k,x)
  local s=active
  if not s or writing then return end
  if not measure and x==nil then x=1 end
  x=int(x)
  if not x or (not measure and x<0) or not permit[name] or not key(k) or k=="span" then return reject(s) end
  local g=count(s,name)
  local v=g.values[k]
  if not v then
    if #g.order>=(NAMES[name] or 24) then return drop(s,g,true) end
    g.order[#g.order+1]=k
    v={sum=0,n=0,measure=measure}
    g.values[k]=v
  elseif measure~=v.measure then
    return reject(s)
  end
  if v.n>=10000000 or math.abs(v.sum+x)>9999999999999999 then return drop(s,g,true) end
  v.sum,v.n=v.sum+x,v.n+1
  if measure then
    if not v.min or x<v.min then v.min=x end
    if not v.max or x>v.max then v.max=x end
  end
end
function D.add(...)protected(metric,false,...)end
function D.sample(...)protected(metric,true,...)end
-- Never pass through exception text, filenames from the machine or line content.
-- Keep this list append-only. The reference is an ordinal within this list.
local names = [[
autoload avatar boats boxes build_sync build_view
cargo cargo_deck chests coop_diag deck_boxes deck_finish
enemy_sync experience fabricator_inputs fabricator_visual gear guest_profile
helm_sync main mobs mooring_length mooring_recovery nametag
network night_claim night_contact night_diag night_light night_recheck
night_watch peer_presence phone_daily phone_early phone_exchange phone_journal
phone_sync power printer_mount quests recycler recycler_intake
recycler_output recycler_timer restore_ids rot runtime_actor save_import
shark_health shark_sync ship_readback swarm_history swarm_match swarm_motion
swarm_origin swarm_view sync_core water_debt water_diag wave_clock
weather_field weather_sync world_clock world_sync power_meter
]]
local sourceByName={}
local number=0
for key in names:gmatch("%S+") do
  number=number+1
  sourceByName[key]=number
end
local function fault(area,why)
  local s=active
  if not s or writing or not int(area) or area<1 or area>4 then return end
  local name,line
  if type(why)=="string" then
    local head=why:sub(1,240)
    name,line=head:match("([a-z0-9_]+)%.lua:(%d%d?%d?%d?%d?%d?):")
  end
  local origin=sourceByName[name]
  local now=millis()
  if not now then return end
  -- Count all errors at the call site. Limit the corresponding examples.
  s.examples=s.examples or {}
  local last=s.examples[area]
  if not last or now<last or now-last>=5000 then
    s.examples[area]=now
    event("perf","fault",area,origin or 0,origin and tonumber(line) or 0)
  end
end
function D.fault(...)protected(fault,...)end

function D.mark(ready)
  if active and not writing then active.playing=ready==true end
end
function D.playing()return active~=nil and active.playing==true end
return D

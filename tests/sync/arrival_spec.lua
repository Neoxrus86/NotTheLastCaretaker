-- A native spawn callback can trigger a clean scan just before the next
-- allowed birth. Exercise scheduling with the real receiver and lifecycle.
local Enemy=require("enemy_sync")
local NIGHT="DA_SwarmTemplate_Night"
local function at(x) return {x=x,y=0,z=0,kind=NIGHT} end
local function batch(mode,dt)
  local t=10
  local start=t
  local e
  local member,created,bound={}, {}, {}
  local verified={}
  local scans=0
  local v={}
  local peer=at(-800)
  local shared=true
  local stop=false
  local function send(_,op,ep,seq,id,birth,status)
    if op=="R" and status=="bound" then
      bound[#bound+1]=t
      assert(#bound==#created and t>created[#created])
    end
  end
  function v:scan()
    scans=scans+1
    local obs={active=#created,unknown=0,groups=1,clean=true,unloaded=0,free=21,members=member,origin=at(0)}
    if mode=="busy" then obs.active=120 end
    if stop and mode=="unknown" then obs.unknown=1;obs.clean=false end
    return obs
  end
  function v:spawnNight(p,permit)
    assert(not stop and shared and permit and p.x>=135)
    assert(#bound==#created and not e.waiting)
    if #created>0 then assert(t-created[#created]>=.065-1e-8) end
    local k="k"..(#created+1)
    created[#created+1]=t
    local m=at(p.x)
    m.life,m.born={},true
    member[k]=m
    e:spawnEvent(k)
    return {slot=k,initial=false}
  end
  function v:birthMatches(candidate,p)
    if mode=="uncertain" then return false end
    verified[candidate.slot]=p.life
    return p and p.born
  end
  function v:sameLife(k,token) return token and verified[k]==token end
  function v:move() return false end
  function v:remove() error("No removal allowed") end
  e=Enemy.new({now=function()return t end,nightSpawn=true,lifetime=true,log=function()end,send=send,
    peer=function()return peer end,shared=function()return shared end},v)
  local function packet(op,seq,...)
    local f={"j",op,"5-9",tostring(seq)}
    for _,x in ipairs{...}do f[#f+1]=tostring(x) end
    return e:receive(f)
  end
  assert(packet("B",1,1,5,5,0,0,5))
  local seq=1
  local nextPacket=t
  for n=0,math.ceil(1.45/dt)do
    t=start+n*dt
    if #created==1 and #bound==1 and mode~="group" and mode~="busy" then
      stop=true
      if mode=="nopeer" then peer=nil end
      if mode=="noshare" then shared=false end
      if mode=="disabled" then e.a.nightSpawn=false end
      if mode=="budget" then for k=2,132 do e.calls[k]=t end end
    end
    if stop and mode~="busy" and t-created[1]>.34 then break end
    if t>=nextPacket and (not stop or mode~="nopeer") then
      seq=seq+1
      nextPacket=t+dt*2
      for id=1,5 do
        if not(stop and mode=="ended" and id>1) then
          local x=400+id*24
          if stop and mode=="range" and id>1 then
            x=110
            e.births[id].approach=nil
          end
          assert(packet("S",seq,id,NIGHT,x,0,0))
          if seq==2 then assert(packet("N",seq,id,seq)) end
        elseif not e.remote[id].ended then assert(packet("D",seq,id,NIGHT,400+id*24,0,0)) end
      end
    end
    e:tick(t)
    if mode=="uncertain" and e.spawnFault then break end
    if #bound==5 then break end
  end
  if mode=="group" or mode=="busy" then
    assert(#created==5 and #bound==5 and e.totalCalls==5 and e.newCount==5)
    local span=created[5]-created[1]
    if OBSERVE then
      print("sample",mode,dt,"span ms",math.floor(span*1000+.5),"scans",scans)
    elseif mode=="group" and dt==.056 then
      assert(span<=.449 and span>=.447)
    elseif mode=="busy" then
      assert(span>.66)
    end
  elseif mode=="uncertain" then
    assert(e.spawnFault and #created==1 and #bound==0)
  else assert(#created==1 and #bound==1,mode) end
end
for _,dt in ipairs({.040,.050,.056,.060,.072,.08}) do batch("group",dt) end
batch("busy",.056)
for _,mode in ipairs({"nopeer","noshare","disabled","unknown","uncertain","ended","budget","range"}) do batch(mode,.056) end
if not OBSERVE then print("PASS arrival cadence, single clean readback, budget, stale and refused cases") end

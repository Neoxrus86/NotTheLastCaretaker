-- Read-only observations of existing Lua samples, no native or transport calls.
-- Epoch is hashed once. The only individual key is the protocol's serial.
local D = require("coop_diag")
local N = {}
local NIGHT = "DA_SwarmTemplate_Night"
local streams = setmetatable({}, {__mode="k"})
local reasons = setmetatable({}, {__mode="k"})
local localLamp,remoteLamp = {},{}
local function number(n)
  if type(n)~="number" or n~=n or n<0 or n>2147483647 then return 0 end
  return math.floor(n+.5)
end
local function distance(a,b)
  if not a or not b then return math.huge end
  return (a.x-b.x)^2+(a.y-b.y)^2+(a.z-b.z)^2
end
local function cm(d)
  return d<math.huge and number(math.sqrt(d)) or -1
end
local function stream(e)
  local t=streams[e]
  if not t or t.epoch~=e.epoch then
    t={epoch=e.epoch,ref=D.ref(e.epoch),now=0}
    streams[e]=t
  end
  return t
end
-- Per-class quotas keep a sunrise burst from hiding a contact decision.
local skipped={life="cut_life",gaps="cut_gap",damage="cut_damage",
               claims="cut_claim",changes="cut_lamp",focus="cut_focus"}
local function allowed(t,key,limit)
  local q=t[key]
  if not q or t.now<q.at or t.now-q.at>=30 then
    q={at=t.now,n=0}
    t[key]=q
  end
  if q.n>=limit then
    -- Count refused attempts, including retries. Nothing is queued or sent.
    D.add("night","suppressed")
    D.add("night",skipped[key])
    return false
  end
  q.n=q.n+1
  return true
end
local function watched(t,id)
  return id and (t.id==id or (id==t.prior and t.now-t.changed<6)
    or id==t.warning and t.now<t.untilTime)
end
local status={bound=4,blocked=5,lost=6,removed=7,reported=8,fault=9}
local why={
 ["old or existing local candidate"]=1,["birth overtaken by lifecycle change"]=2,
 ["incomplete scan"]=3,budget=4,["no active peer"]=5,range=6,
 ["recent natural Night"]=7,["conflicting local Night"]=8,
 ["unconfirmed result, further spawns disabled"]=9,["scan failed after spawn"]=10,
 ["expired"]=11,["not local"]=12,["type"]=13,["late host"]=14,["late scan"]=15,
 ["reused"]=16,["uncertain"]=17,["separation"]=18,["local jump"]=19,
 ["death guard"]=20,["removal unconfirmed"]=21,["sparse death unconfirmed"]=22,
 ["descent unconfirmed"]=23,["local death via=touch"]=24,["local death via=player"]=25,
 ["local death via=event"]=26,["local death via=counter"]=27,["local death via=call"]=28
}
local evidence={event=1,call=2,counter=3,player=4,touch=5}
local function life(e,id,birth,code,reason,extra,seq)
  local t=stream(e)
  if watched(t,id) and allowed(t,"life",10) then
    D.event("night","life",t.ref,number(seq or e.seq),number(id),number(birth),code,number(reason),number(extra))
  end
end
function N.offer(e,id,birth,late,resume)
  D.add("night","offer")
  life(e,id,birth,resume and 10 or late and 3 or 2)
end
-- The receipt and the clean scan can land in different summary windows.
-- Count a terminal observation once. Never infer a living copy from silence.
local priorNotice=setmetatable({},{__mode="k"})
-- The same epoch text can be observed after a transport reset. Birth
-- tables are recreated on every reset even if local history survives it.
local cohorts=setmetatable({},{__mode="k"})
local function cohort(e)
  local t=cohorts[e.births]
  if not t or t.epoch~=e.epoch then
    t={epoch=e.epoch}
    cohorts[e.births]=t
  end
  return t
end
local function outcome(key)
  D.add("night",key)
  D.add("night","d_end")
end
local function finish(t,id,key)
  if not t.open or not t.open[id] then return end
  t.open[id]=nil
  t.count=t.count-1
  if t.count==0 then t.open,t.check=nil,nil end
  outcome(key)
end
local function expire(e,now)
  local t=cohorts[e.births]
  if not t or t.epoch~=e.epoch or not t.check or now<t.check then return end
  -- Only unresolved stamped receipts survive. The 75 s continuity window
  -- and the final clean scan have time to complete before this cutoff.
  t.check=now+80
  for id,q in pairs(t.open) do
    if now-q.at>=80 then finish(t,id,"d_unknown")
    else t.check=math.min(t.check,math.max(now+1,q.at+80)) end
  end
end
local function guestNotice(e,id,birth,kind,hit)
  if e.host~=false or kind~="event" or hit then return end
  local b,a,r=e.births[id],e.links[id],e.remote[id]
  if b and b.seq==birth and b.status=="bound" and r and not r.ended and not r.notified
      and a and a.stamp and a.life==a.stamp and e.stamped[id]==a.stamp then
    priorNotice[b]={epoch=e.epoch,id=id,birth=birth,seq=e.seq,life=a.stamp}
  end
end
local function guestReply(e,id,birth,code,reason)
  if e.host~=false or code~="lost" or reason~="local death via=event" then return end
  local t,b=cohort(e),e.births[id]
  if not b or b.seq~=birth then return end
  local g=priorNotice[b]
  if g and g.epoch==e.epoch and g.id==id and g.birth==birth and g.life==e.stamped[id]
      and g.seq==e.seq then g.lost=true end
  local q=t.open and t.open[id]
  if q and q.birth==birth and q.life==e.stamped[id] then
    -- This local status followed receipt of D. Its callback could predate D.
    finish(t,id,"d_overlap")
  end
end
local function guestDeath(e,id,birth)
  if e.host~=false then return end
  local t,b,r=cohort(e),e.births[id],e.remote[id]
  local a,stamp=e.links[id],e.stamped[id]
  local h=e.history and e.history.ids[id]
  if t.open and t.open[id] then
    finish(t,id,"d_unknown")
    return outcome("d_unknown")
  end
  if not r or not r.ended or r.seq~=e.seq or e.removing[id] or e.waiting and e.waiting.id==id then
    return outcome("d_unknown")
  end
  if not a and not stamp and not h and not r.notified
      and (not b and not e.closed[id] or b and b.status=="blocked") then
    return outcome("d_no_pair")
  end
  if not b or b.seq~=birth or not stamp then return outcome("d_unknown") end
  local g=priorNotice[b]
  if g and g.epoch==e.epoch and g.id==id and g.birth==birth and g.life==stamp and g.seq<=e.seq and g.lost
      and r.notified and b.status=="lost" and not a then return outcome("d_first") end
  local same=a and a.stamp==stamp and a.life==stamp and e.reserved[a.slot]==stamp
  local paused=not a and h and h.epoch==e.epoch and h.birth==birth and h.life==stamp
      and e.reserved[h.slot]==stamp
  if b.status~="bound" or r.notified or not (same or paused) or (t.count or 0)>=256 then
    return outcome("d_unknown")
  end
  if not t.open then t.open,t.count,t.check={},0,r.ended+80 end
  t.open[id]={birth=birth,life=stamp,at=r.ended}
  t.count=t.count+1
  D.add("night","d_watch")
end
function N.absent(e,id,d,now)
  if e.host~=false then return end
  local t=cohort(e)
  local q=t.open and t.open[id]
  if not q then return end
  local b,stamp=e.births[id],e.stamped[id]
  -- A delayed receipt can outlive the ordinary birth record. It still
  -- has to refer to the same opaque local generation as the original D.
  if e.removing[id]~=d or d.verify or q.life~=d.life or now<q.at or now-q.at>=80
      or stamp and stamp~=q.life or b and b.seq~=q.birth
      or not d.recovered and (not b or not stamp or b.status~="bound") then
    finish(t,id,"d_unknown")
  else finish(t,id,d.recovered and "d_late" or "d_clear") end
end
function N.rejectedDeath(recent)
  -- Counts attempts only, not unique deaths or transport losses.
  D.add("night",recent and "d_far" or "d_stale")
end
function N.reply(e,id,birth,code,reason,seq)
  if code=="bound" then D.add("night","bound")
  elseif code=="blocked" or code=="fault" then D.add("night","refusal")
  elseif code=="lost" then D.add("night","lost")
  elseif code=="removed" then D.add("night","removed") end
  life(e,id,birth,status[code],why[reason] or (code=="blocked" and 29 or 0),0,seq)
  guestReply(e,id,birth,code,reason)
end
function N.death(e,id,birth,kind,replaced)
  D.add("night","death")
  life(e,id,birth,11,evidence[kind],replaced and 1 or 0)
  guestDeath(e,id,birth)
end
function N.pause(e,id,birth,reason)
  D.add("night","pause")
  life(e,id,birth,12,why[reason])
end
function N.unavailable(e,now)
  if e.frameNote then
    D.sample("night","step_skip",e.frameNote.interrupted and 1 or 0)
    e.frameNote=nil
  end
  local t=stream(e)
  expire(e,now)
  if t.id then
    t.now=now
    D.add("night","pause")
    life(e,t.id,nil,12,30)
    t.id,t.at=nil,nil
  end
end
function N.notice(e,id,birth,kind,hit,seq)
  life(e,id,birth,16,evidence[kind],hit and 1 or 0,seq)
  guestNotice(e,id,birth,kind,hit)
end
function N.defer(e,id,birth,reason)
  local t=stream(e)
  if not watched(t,id) then return end
  local code=why[reason] or reason
  if t.deferred==id and t.reason==code and t.birth==birth then return end
  t.deferred,t.reason,t.birth=id,code,birth
  life(e,id,birth,17,code)
end
function N.resume(e,id,birth,reassigned)
  D.add("night","resume")
  life(e,id,birth,reassigned and 14 or 13,0,reassigned)
  local t=stream(e)
  if reassigned and id==t.warning then t.warning=reassigned end
end
function N.gap(e,id,birth,seconds,target)
  local t=stream(e)
  if allowed(t,"gaps",2) then
    t.warning,t.untilTime=id,t.now+100
    D.event("night","life",t.ref,number(e.seq),number(id),number(birth),15,number(seconds*1000),number(target))
  end
end
local function damage(e,id,amount,count,ticket,age)
  local t=stream(e)
  if ticket==1 then D.sample("night","hurt",number(amount*100)) end
  if ticket==0 and not t.id then return end
  if allowed(t,"damage",8) then
    D.event("night","damage",t.ref,number(e.seq),number(id),number(amount and amount*100),number(count),
      ticket,number(age and age*1000))
  end
end
N.damage=damage
function N.hurt(e,list,amount,ticket)
  local n,id=0
  for k in pairs(list) do n,id=n+1,k end
  damage(e,n==1 and id or 0,amount,n,ticket)
end
local function claim(e,id,kind,stage,reason,seq,delay)
  if stage==1 or stage==2 then D.add("night","claim")
  elseif stage==3 or stage==6 or stage==8 then D.add("night","deny") end
  local t=stream(e)
  -- Before validation never repeat an untrusted number from a request.
  if stage==3 and not watched(t,id) then id=0 end
  if allowed(t,"claims",12) then
    D.event("night","claim",t.ref,number(seq or e.seq),number(id),kind=="T" and 2 or 1,stage,
      number(reason),number(delay and delay*1000))
  end
end
N.claim=claim
function N.reason(q,code) reasons[q]=code end
function N.declined(e,id,q,now)
  local why=reasons[q] or 20
  if now-q.t>=(q.touch and 4.15 or .45) then why=21 end
  claim(e,id,q.touch and "T" or "K",6,why,q.seq,now-q.t)
end
function N.incomplete(e,work,now)
  for id,q in pairs(work) do claim(e,id,q.touch and "T" or "K",6,10,q.seq,now-q.t) end
end
function N.light(now,side,code,p,r)
  local q=side==1 and localLamp or remoteLamp
  q.now=now or q.now or 0
  -- p and r are the plain tables returned by Light.pose, never components.
  q.p,q.r=p,r
  if q.code==code then return end
  local prior=q.code
  q.code=code
  if not prior and code==0 then return end
  D.add("night","lamp")
  -- All transitions into on, before the event quota. Remote=1, own=0.
  if code==1 then D.sample("night","lamp_on_peer",side==2 and 1 or 0) end
  if allowed(q,"changes",6) then D.event("night","lamp",side,code,prior or -1) end
end
local function cone(p)
  local l=remoteLamp
  if l.code~=1 then return 0 end
  if not l.p or not l.r or not p then return 1 end
  local a,b=math.rad(l.r.Pitch),math.rad(l.r.Yaw)
  local x,y,z=p.x-l.p.X,p.y-l.p.Y,p.z-l.p.Z
  local d=math.sqrt(x*x+y*y+z*z)
  if d<.01 then return 1 end
  local dot=((x*math.cos(b)+y*math.sin(b))*math.cos(a)+z*math.sin(a))/d
  if d>1600 or dot<math.cos(math.rad(35)) then return 2 end
  return dot>=math.cos(math.rad(20)) and 4 or 3
end
local function state(e,id,a,p,b,link)
  if e.host then
    if a.missing then return 11 end
    if e.receipts[id] and e.receipts[id].done then return 15 end
    return status[a.reply] or (a.birth and (a.late and 3 or 2) or 1)
  end
  if b and b.status=="bound" and not link then return 12 end
  if e.spawnFault and not link then return 9 end
  if link and not link.stamp then return 13 end
  if link and not p then return 14 end
  if b then return status[b.status] or (b.resume and 10 or b.late and 3 or 2) end
  return 1
end
-- Passive comparison of the two positions of a *single* verified life.
-- Keep the distance to the nearest local neighbour as a separate observation.
-- No engine getters, writes, requests or changes to the motion limits.
local OffsetMotion=require("swarm_motion")
function N.offset(e,now,id,decision)
  local t=stream(e)
  if t.next and now<t.next then return end
  if t.movesAt~=now then t.movesAt,t.moves=now,{} end
  t.moves[id]=decision
end
local function minDistance(a,b,o,length)
  local x,y,z=b.x-a.x,b.y-a.y,b.z-a.z
  local u,v,w=o.x-a.x,o.y-a.y,o.z-a.z
  local f=math.min(1,math.max(0,(u*x+v*y+w*z)/length))
  return (u-f*x)^2+(v-f*y)^2+(w-f*z)^2
end
local function offsetWindow(now)
  return {start=now,n=0,eligible=0,big=0,both=0,same=0,other=0,max=0,growing=0,
          moves={0,0,0,0},directBlocked=0,pathBlocked=0,old=0}
end
local function offsetFlush(q)
  if q.n==0 then return end
  D.event("night","offset_sum",q.n,q.eligible,q.big,q.both,q.same,q.other,q.max,q.growing)
  if q.big>0 then
    D.event("night","offset_gate",q.big,q.moves[1],q.moves[2],q.moves[3],q.moves[4],
        q.directBlocked,q.pathBlocked,q.old)
  end
end
local function comparable(e,obs,now,id,a,r,p,b,dup)
  return obs.clean and obs.groups==1 and obs.unknown==0 and e.stats and e.stats.groups==1 and e.stats.unknown==0
      and e.mate and e.mate.actor and e.mate.owner and e.mate.reported and not e.mate.blockContact
      and not e.spawnFault and not e.damage[a.slot] and not e.dead[a.slot] and not e.removing[id]
      and a.stamp and not dup[a.slot] and a.stamp==a.life and a.stamp==e.stamped[id]
      and a.stamp==e.reserved[a.slot] and p and p.kind==NIGHT and a.stamp==p.life
      and b and b.seq and b.seq>0 and b.status=="bound" and not r.notified
      and a.count>=5 and a.at==now and a.seq==r.seq and r.t<=now and now-r.t<=.36
end
local function offsetScan(t,e,now,obs,focus,nearest,localCm)
  if not obs.origin or not e.epoch then return end
  if not t.offset or now<t.offset.start then
    t.offset,t.previous,t.watch=offsetWindow(now),{},nil
  end
  local q=t.offset
  if now-q.start>=30 then
    offsetFlush(q)
    q=offsetWindow(now)
    t.offset=q
  end
  local used,dup={},{}
  for _,a in pairs(e.links) do
    if used[a.slot] then dup[a.slot]=true end
    used[a.slot]=true
  end
  local current,best,witness={},nil,nil
  for id,a in pairs(e.links) do
    local r=e.remote[id]
    if r and not r.ended and r.p.kind==NIGHT and distance(r.p,obs.origin)<=1000^2 then
      q.n=q.n+1
      local b,p=e.births[id],obs.members[a.slot]
      if comparable(e,obs,now,id,a,r,p,b,dup) then
        local gap=distance(p,r.p)
        local outcome=t.movesAt==now and t.moves[id]
        if gap<=720^2 or outcome then
          local d=cm(gap)
          q.eligible=q.eligible+1
          q.max=math.max(q.max,d)
          local prior=t.previous[id]
          local same=prior and prior.life==a.stamp and prior.birth==b.seq and now>prior.at
              and now-prior.at<=.90 and r.seq>prior.seq
          local x={id=id,birth=b.seq,life=a.stamp,seq=r.seq,d=d,at=now}
          current[id]=x
          if gap>720^2 then
            local dg,dl=distance(r.p,obs.origin),distance(p,obs.origin)
            local mate=e.mate
            local path=math.min(minDistance(p,r.p,obs.origin,gap),minDistance(p,r.p,mate,gap),
                                minDistance(p,r.p,mate.reported,gap))
            x.host,x.copy,x.clear,x.decision=cm(dg),cm(dl),cm(path),outcome
            x.timed=e.motion and OffsetMotion.age(e.motion,now,r) and 1 or 0
            x.growing=same and d-prior.d>=90 or false
            q.big=q.big+1
            q.moves[outcome]=q.moves[outcome]+1
            if dl<=1000^2 then q.both=q.both+1 end
            if nearest==id then q.same=q.same+1 elseif nearest>0 then q.other=q.other+1 end
            if path<=650^2 then q.directBlocked=q.directBlocked+1 end
            if path<=(gap>=1400^2 and 650 or 450)^2 then q.pathBlocked=q.pathBlocked+1 end
            if x.timed==0 then q.old=q.old+1 end
            if x.growing then q.growing=q.growing+1 end
            -- Keep at most two small samples per link. Never retain a chain.
            if dl<=1000^2 then
              local flags=1<<(outcome-1)
              if x.timed==0 then flags=flags|16 end
              if path<=(gap>=1400^2 and 650 or 450)^2 then flags=flags|32 end
              if gap>=1400^2 then flags=flags|64 end
              if path<=650^2 then flags=flags|128 end
              x.sample={at=now,d=d,clear=math.floor(math.sqrt(path)),flags=flags}
              if same and prior.sample then
                x.earlier=prior.sample
                local first=prior.earlier
                if first and now-first.at>=1 and (not t.lastRun or now-t.lastRun>=30) then
                  local delta=d-first.d
                  -- A rising example takes precedence over a level one.
                  local rank=x.host+(delta>=90 and 0 or 1001)
                  if not witness or rank<witness.rank or rank==witness.rank and id<witness.id then
                    witness={rank=rank,id=id,birth=b.seq,seq=r.seq,span=number((now-first.at)*1000),
                        clear=math.min(first.clear,x.earlier.clear,x.sample.clear),
                        delta=delta,flags=first.flags|x.earlier.flags|flags}
                  end
                end
              end
            end
            -- Prefer a repeated observation. Break ties by range then serial.
            if same and (not best or x.host<best.host or x.host==best.host and id<best.id) then best=x end
          end
        end
      end
    end
  end
  t.previous=current
  if witness then
    t.lastRun=now
    D.event("night","offset_run",t.ref,witness.seq,witness.id,witness.birth,witness.span,
            witness.clear,witness.delta,witness.flags)
  end
  local w=t.watch
  if w then
    local x=current[w.id]
    local r=e.remote[w.id]
    local reason
    if not x then
      reason=r and not r.ended and distance(r.p,obs.origin)>1000^2 and 3 or 2
    elseif x.life~=w.life or x.birth~=w.birth then
      reason=5
    else
      w.last,w.peak=x.d,math.max(x.d,w.peak)
      if x.d<180 then reason=1 elseif now-w.at>=12 then reason=4 end
    end
    if reason then
      D.event("night","offset_end",t.ref,number(e.seq),w.id,w.birth,number((now-w.at)*1000),
              w.peak,w.last,reason)
      t.watch=nil
    end
  elseif best and not q.detail and (not t.lastDetail or now-t.lastDetail>=30) then
    q.detail,t.lastDetail=true,now
    t.watch={id=best.id,life=best.life,birth=best.birth,peak=best.d,last=best.d,at=now}
    D.event("night","offset_case",t.ref,best.seq,best.id,best.birth,best.host,best.copy,best.d,best.decision)
    D.event("night","offset_view",t.ref,best.seq,best.id,nearest,localCm,best.clear,best.timed,
            focus==best.id and 1 or 0)
  end
end

-- One sampled guest command. Reuse ordinary poses, never reread a native
-- object. A changed active index invalidates the sample even if the adapter
-- can still prove the particle's identity and safely carry out the command.
local function fitStep(e,id,a,r,b,p,m)
  return a and a.stamp and a.life==a.stamp and not a.frameReach and a.frameStep
      and e.links[id]==a and e.stamped[id]==a.stamp and e.reserved[a.slot]==a.stamp
      and not e.dead[a.slot] and not e.damage[a.slot] and not e.removing[id]
      and not e.spawnFault and b and b.status=="bound" and b.seq and b.seq>0
      and p and p.life==a.stamp and p.kind==NIGHT
      and r and not r.notified and not r.ended and r.p and r.p.kind==NIGHT
      and m and type(m.actor)=="number" and type(m.owner)=="number" and m.reported and not m.blockContact
end
local function armStep(t,e,now,obs)
  if not e.play or not e.v.refs or not obs.clean or obs.groups~=1 or obs.unknown~=0
      or not e.stats or e.stats.groups~=1 or e.stats.unknown~=0 or e.readyAt~=now
      or not obs.origin or not e.epoch then return end
  t.stepAt=now+.25
  local m=e.mate
  for id,a in pairs(e.play) do
    local r,b,p=e.remote[id],e.births[id],obs.members[a.slot]
    local ref=e.v.refs[a.slot]
    if a.at==now and a.count>=12 and ref and ref.life==a.stamp and ref.idx and not ref.lost
        and fitStep(e,id,a,r,b,p,m) and r.seq==a.seq and now>=r.t and now-r.t<=.17
        and not (t.lastStep==a.stamp and now-t.lastStepAt<1) then
      local gap=distance(p,r.p)
      local age=OffsetMotion.age(e.motion,now,r)
      if age and age<=.190 and gap>=90^2 and gap<=400^2 and distance(p,obs.origin)<=1000^2
          and distance(r.p,obs.origin)<=1000^2 and math.abs(p.z-r.p.z)<80
          and minDistance(p,r.p,obs.origin,gap)>450^2 and minDistance(p,r.p,m,gap)>450^2
          and minDistance(p,r.p,m.reported,gap)>450^2 then
        -- Keep plain numbers and the existing opaque Lua lifetime only.
        local q={id=id,life=a.stamp,birth=b.seq,seq=a.seq,at=now,index=ref.idx,
                 owner=m.owner,actor=m.actor,frame=0,epoch=e.epoch,
                 peer={x=m.x,y=m.y,z=m.z},
                 raw={x=m.reported.x,y=m.reported.y,z=m.reported.z},
                 target={x=r.p.x,y=r.p.y,z=r.p.z}}
        e.frameNote,ref.frameNote=q,q
        t.lastStep,t.lastStepAt,t.stepAt=a.stamp,now,now+.5
        return
      end
    end
  end
end

local function stepFrame(e,q,now,dt)
  local m,b=e.mate,e.births[q.id]
  if not b or b.seq~=q.birth or b.status~="bound" or e.epoch~=q.epoch
      or not e.stats or e.stats.groups~=1 or e.stats.unknown~=0 or not m or m.blockContact
      or m.actor~=q.actor or m.owner~=q.owner or distance(m,q.peer)>0
      or distance(m.reported,q.raw)>0 then q.bad=true;return end
  q.frame=q.frame+1
  if q.frame==1 then
    q.time=now
    if dt<.0125 or dt>.085 or now<q.at or now-q.at>.085 then q.bad=true end
  elseif q.frame~=2 or not q.output or dt<.001 or dt>.085 or math.abs(now-q.time-dt)>.0001 then
    q.bad=true
  end
end

function N.stepFrame(e,q,now,dt)
  if not pcall(stepFrame,e,q,now,dt) then
    q.bad=true
    D.add("night","diag_guard")
  end
end

local function finishStep(q,e,now,obs)
  if q.bad or q.writing or not q.second or not q.input or not q.output or not q.origin or not obs.clean or e.epoch~=q.epoch
      or obs.groups~=1 or obs.unknown~=0 or now<=q.at or now-q.at>.36 then return false end
  local id,m=q.id,e.mate
  local a,b,r=e.links[id],e.births[id],e.remote[id]
  local p=a and obs.members[a.slot]
  if not fitStep(e,id,a,r,b,p,m) or not e.play or e.play[id]~=a
      or a.stamp~=q.life or a.seq~=q.seq or a.at~=q.at or b.seq~=q.birth
      or m.actor~=q.actor or m.owner~=q.owner or r.seq<=q.seq or r.seq-q.seq>4
      or now<r.t or now-r.t>.36 then return false end
  local ref=e.v.refs[a.slot]
  if not ref or ref.life~=q.life or ref.lost or ref.idx~=q.index then return false end
  local step=distance(q.input,q.output)
  if step<12^2 or step>26.001^2 or minDistance(q.input,q.output,q.origin,step)<=450^2
      or minDistance(q.input,q.output,q.peer,step)<=450^2
      or minDistance(q.input,q.output,q.raw,step)<=450^2 then return false end
  local d0,d1=distance(q.second,q.input),distance(q.second,q.output)
  if math.max(d0,d1)>250^2 or distance(p,q.second)>250^2 then return false end
  local state=d0<=3^2 and "step_back" or d1<=3^2 and "step_kept" or "step_other"
  -- Following the older target and reducing the new gap must both hold.
  -- This is a scan result, not an attribution to a particular writer.
  local initial=math.sqrt(distance(q.input,q.target))
  if initial<90 or initial>400 then return false end
  local limit=(initial-10)^2
  local gain=(distance(p,q.target)<limit and distance(p,r.p)<limit) and 1 or 0
  D.sample("night","step_trial",q.retry and 1 or 0)
  D.sample("night",state,gain)
  D.sample("night",q.wrote and "step_repeat" or "step_alone",gain)
  return true
end

function N.finishStep(e,now,obs)
  local q=e.frameNote
  e.frameNote=nil
  local ok,done=pcall(finishStep,q,e,now,obs)
  if not ok then D.add("night","diag_guard") end
  if not ok or not done then D.sample("night","step_skip",q.interrupted and 1 or 0) end
end

function N.scan(e,now,obs,rows)
  local t=stream(e)
  if not e.host and e.play and not e.frameNote and (not t.stepAt or now>=t.stepAt)
      and not pcall(armStep,t,e,now,obs) then D.add("night","diag_guard") end
  t.now=now
  if t.next and now<t.next then return end
  t.next=now+.5
  expire(e,now)
  local host,guest
  if e.host then host,guest=obs.origin,e.mate else host,guest=e.mate,obs.origin end
  if e.mate and e.mate.reported then
    if e.host then guest=e.mate.reported else host=e.mate.reported end
  end
  local id,row,best=nil,nil,math.huge
  -- Prioritise the guest encounter in both worlds. Use the host side
  -- only when no advertised Night is within 15 m of the guest.
  local nearby,unmatched=0,0
  for k,a in pairs(e.host and e.localIds or e.remote) do
    if a.p.kind==NIGHT and not a.ended and now>=a.t and now-a.t<=.65 and (not e.host or a.seen>0) then
      local n=e.host and a.id or k
      local dg=distance(a.p,guest)
      local d=dg<=1500^2 and dg or distance(a.p,host)+1500^2
      if dg<=1000^2 then
        nearby=nearby+1
        local linked
        if e.host then linked=a.reply=="bound" and not a.missing and not (e.receipts[n] and e.receipts[n].done)
        else linked=e.links[n] and e.links[n].stamp and e.births[n] and e.births[n].status=="bound" end
        if not linked then unmatched=unmatched+1 end
      end
      if d<=2*1500^2 and (d<best or d==best and n<id) then id,row,best=n,a,d end
    end
  end
  -- A local-only guest particle is a relevant observation too. Its slot
  -- must never be sent to the logger, even when the link is ambiguous.
  local localCm,localId=-1,0
  if not e.host then
    for _,v in ipairs(rows) do
      if v.d>1500^2 then break end
      if v.p.kind==NIGHT then
        localCm=cm(v.d)
        for n,a in pairs(e.links) do
          if a.slot==v.slot and a.stamp and a.stamp==v.p.life and a.stamp==e.stamped[n]
              and e.births[n] and e.births[n].status=="bound" then
            localId=n
            break
          end
        end
        break
      end
    end
  end
  if not e.host and not pcall(offsetScan,t,e,now,obs,id,localId,localCm) then
    D.add("night","diag_guard")
  end
  if not id and not t.id and localCm<0 and not t.localOnly then return end
  local b=id and e.births[id]
  local link=id and e.links[id]
  local p=link and obs.members[link.slot]
  if p and (p.kind~=NIGHT or not link.life or p.life~=link.life) then p=nil end
  local code=id and state(e,id,row,p,b,link) or (localCm>=0 and 16 or 0)
  local dg=id and cm(distance(row.p,guest)) or -1
  local dh=id and cm(distance(row.p,host)) or -1
  local err=p and cm(distance(p,row.p)) or -1
  if dg>=0 then D.sample("night","near_cm",dg) end
  if err>=0 then D.sample("night","gap_cm",err) end
  local beam=e.host and cone(row and row.p) or (localLamp.code==1 and 1 or 0)
  local target=e.host and row and row.contact==now and 1 or 0
  if t.at and now-t.at<2 then return end
  if t.at and id==t.id and code==t.code and beam==t.beam and target==t.target and localId==t.localId and now-t.at<10 then return end
  if not allowed(t,"focus",8) then return end
  if id~=t.id then t.prior,t.changed=t.id,now end
  t.at,t.id,t.code,t.beam,t.target=now,id,code,beam,target
  t.localId,t.localOnly=localId,code==16
  local birth=e.host and row and row.birth or b and b.seq
  D.event("night","focus",t.ref,e.host and 1 or 2,number(e.seq),number(id),number(birth),dg,e.host and dh or localCm,code)
  D.event("night","scope",t.ref,number(e.seq),number(id),err,nearby,unmatched,beam,e.host and target or number(localId))
end
-- The observer cannot take down the current scan, claim or cleanup.
for key,f in pairs(N) do
  N[key]=function(...)
    if not pcall(f,...) then D.add("night","diag_guard") end
  end
end
return N

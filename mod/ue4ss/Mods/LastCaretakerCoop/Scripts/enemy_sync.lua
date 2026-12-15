-- Ambient swarms. "j" messages use per-session serials, never
-- engine addresses. No implicit kill on timeout, missing slot or missing peer.
-- B = host telemetry, S = host sample, D = explicit native death, A = diagnostics.
-- G = independent guest observation. K = guest's attributed Night death.
-- K cannot select a local slot. Only an existing unambiguous, nearby
-- match is eligible. Check again from fresh engine data on the next tick.
-- N epoch seq id birthSeq: repeated for 8 updates after a verified native
-- birth only. R epoch seq id birthSeq status: bounded guest readback.
-- M = host has confirmed a sustained close encounter on a late join.
-- An M ending in "r" is only for a continuously tracked pair after a
-- transport reset. It can never authorize creation or a natural match.
-- T = linked guest particle died in an independently observed contact.
-- Optional Y/Z echo and four extra S fields on tracked Night paths.
-- A fifth field is allowed only on proven, initially distant saved lives.
local Motion = require("swarm_motion")
local Recheck = require("night_recheck")
local Claim = require("night_claim")
local History = require("swarm_history")
local Match = require("swarm_match")
local Diag = require("night_diag")
local E = {}
E.__index = E
local RADIUS, LIMIT = 8000, 192
local NIGHT = "DA_SwarmTemplate_Night"
local function flag(v)
  if type(v)=="function" then local ok,on=pcall(v);return ok and on==true end
  return v==true
end
local function enabled(self) return flag(self.a.nightSpawn) and flag(self.a.lifetime) end
local function dist(a,b)
  return (a.x-b.x)^2+(a.y-b.y)^2+(a.z-b.z)^2
end
local function uint(x,max)
  if type(x)=="string" and #x<=10 and x:match("^%d+$") then
    local n=tonumber(x);if n<=max then return n end
  end
end
local function coord(x)
  if type(x)=="string" and #x<=10 and x:match("^%-?%d+$") then
    local n=tonumber(x);if math.abs(n)<1e8 then return n end
  end
end
local function name(x)
  return type(x)=="string" and #x<=96 and x:match("^[%w_%-]+$")
end
local function pos(p)
  return p and type(p.x)=="number" and math.abs(p.x)<1e8 and type(p.y)=="number"
    and math.abs(p.y)<1e8 and type(p.z)=="number" and math.abs(p.z)<1e8
end
local function size(t) local n=0; for _ in pairs(t) do n=n+1 end;return n end
local function point(p)
  return {x=p.x,y=p.y,z=p.z,kind=p.kind}
end
local function newError()
  return {n=0,total=0,max=0,near=0,large=0}
end
local function sampleError(b,d)
  b.n,b.total,b.max=b.n+1,b.total+d,math.max(b.max,d)
  if d<=50 then b.near=b.near+1 end
  if d>720 then b.large=b.large+1 end
end
-- Never pull a divergent replica across either player. Project the player
-- onto the finite correction path, not its infinite supporting line.
local function passesClear(p,t,x,len2,r)
  local dx,dy,dz=t.x-p.x,t.y-p.y,t.z-p.z
  local ax,ay,az=x.x-p.x,x.y-p.y,x.z-p.z
  local u=math.max(0,math.min(1,(dx*ax+dy*ay+dz*az)/len2))
  return (ax-u*dx)^2+(ay-u*dy)^2+(az-u*dz)^2>r*r
end
local function steer(self,now,obs,a,p,r,gap)
  local peer,origin=self.mate,obs.origin
  if not origin or not peer or peer.blockContact or not obs.clean or now<r.t or now-r.t>.36
      or self.damage[a.slot] or self.spawnFault or gap>=6400^2 then return false end
  -- Large, sustained errors can happen on opposite sides of a quay. Only
  -- attempt a long approach when the nearby players share one spawn source.
  local long=gap>=1400^2
  if long and (not flag(self.a.shared) or now-a.drift<.45 or a.count<8 or (r.seen or 0)<6) then return false end
  local margin=long and 650 or 450
  return passesClear(p,r.p,peer,gap,margin) and passesClear(p,r.p,origin,gap,margin)
      and (not peer.reported or passesClear(p,r.p,peer.reported,gap,margin))
end
-- A lagging replica may be pinned to a surface even with its velocity
-- pointed toward the host. Require multiple clean, timed observations of
-- the same clear path before adding one bounded displacement per sample.
local function approach(self,now,obs,a,p,r,step,gap)
  local mate,track=self.mate,a.approach
  a.approach=nil
  if not self.v.approach or self.spawnFault or self.damage[a.slot] or not mate or not mate.actor or not mate.owner
      or not self.stats or self.stats.groups~=1 or self.stats.unknown~=0 or obs.groups~=1 or obs.unknown~=0
      or not self.atB or now<self.atB or now-self.atB>3.15 or not flag(self.a.shared)
      or a.count<8 or (r.seen or 0)<6 or step<.035 or step>.48 or r.seq-a.seq>5
      or not Motion.age(self.motion,now,r) or not Motion.corridor(p,r.p,obs.origin,mate) then return false end
  if not track or track.actor~=mate.actor or track.owner~=mate.owner
      or dist(track.host,r.p)>math.min(390,40+1200*step)^2 or dist(a.prev,p)>math.min(430,90+1200*step)^2 then
    track={actor=mate.actor,owner=mate.owner,count=0,start=now}
  end
  track.host,track.count=r.p,track.count+1
  a.approach=track
  if track.count<3 or now-track.start<(gap>=1400^2 and .45 or .17) then return false end
  return self.v:approach(a.slot,a.stamp,p,r.p,step,mate)
end
-- The ordinary solver must not push a Night across either player when
-- exact playback declined. For a verified close encounter on the guest's
-- own side of the body only velocity steering can resume.
local function fallbackClear(p,x,y,z,origin,mate,stamped)
  if p.kind~=NIGHT then return true end
  local t={x=x,y=y,z=z}
  local d=dist(p,t)
  if not origin or d==0 or mate and not passesClear(p,t,mate,d,140) then return false end
  if passesClear(p,t,origin,d,140) then return true end
  if not stamped or not mate or d>260^2 or math.min(dist(p,origin),dist(t,origin))>=140^2 then return false end
  local ax,ay,bx,by=p.x-origin.x,p.y-origin.y,x-origin.x,y-origin.y
  return ax*bx+ay*by>0 and dist(t,origin)>54^2
end
local serial=0
function E.new(api,view)
  local e=setmetatable({a=api,v=view},E)
  e:reset(false)
  return e
end
function E:reset(host)
  -- Never destroy anything on disconnect. Preserve local reservations and
  -- the once-only ledger for this world, including failed native calls.
  self.spent,self.reserved,self.epochs=self.spent or {},self.reserved or {},self.epochs or {}
  self.totalCalls=self.totalCalls or 0
  self.calls=self.calls or {}
  self.contacts,self.mate,self.fastUntil,self.contactKills,self.origin={},nil,0,0,nil
  self.drops=nil
  self.replacements={seen=0,exact=0,sent=0}
  self.queuedNight={}
  self.queuedCount={seen=0,held=0,active=0,returned=0,sent=0}
  self.descents={}
  self.heldTouch={}
  self.motion,self.driven,self.lastMotionScan,self.approaches={},0,nil,0
  self.advanceFrames,self.slowUntil=0,nil
  self.frameNote=nil
  self.play,self.playAt,self.frameMoves,self.frameCount,self.frameCost=nil,nil,0,0,0
  self.readyAt,self.atB,self.postKill,self.confirmed=nil,nil,{},0
  self.residual,self.closeError,self.farError=newError(),newError(),newError()
  if self.waiting then self.spawnFault=true end
  self.waiting,self.firstSeq,self.nextCreate=nil,nil,0
  self.births,self.stamped,self.closed,self.receipts,self.recent,self.removing={},{},{},{},{},{}
  self.newCount,self.taggedKills,self.birthSent,self.skipped,self.separationNotes=0,0,0,0,0
  self.lastReady,self.firstGuestFrame,self.lastShared=nil,nil,nil
  serial=serial+1
  local keep=self.a.continuity and self.host==host and self.history
  if self.a.continuity then
    self.history=keep or History.new(host,serial)
    self.history:reset()
  end
  self.match=self.a.initial and self.history and Match.new(self.a.initial) or nil
  self.host=host
  self.epoch=host and (tostring(os.time()).."-"..serial) or nil
  self.seq,self.nextId,self.beat,self.nextScan,self.nextLog,self.lastB=0,keep and self.nextId or 0,0,0,0,0
  self.localIds,self.remote,self.links,self.pending,self.dead,self.retired={},{},{},{},{},{}
  self.moved,self.removed,self.expired,self.received,self.deaths,self.declared,self.reject=0,0,0,0,0,0,0
  self.claims,self.accepted,self.bpDeaths,self.byPlayer={},0,0,0
  self.stats,self.nextPeer,self.damage,self.notices,self.applying=nil,0,{},0,false
end
function E:observing()
  return self.history and (self:trackingInitial(self.a.now()) or self.history:observing(self.a.now()))
end
function E:trackingInitial(now)
  local o=self.a.initial
  return o and o.raw and (next(o.bySlot) or o.recheck or not o.arena and now-o.start<75) and now>=o.at and now-o.at<.6
end
-- A spawn without a readable result is normally ignored outside initial
-- tracking. Veto only the new replacement proof for this observation.
function E:uncertainSpawn()
  if self.host then self.replacements.blind=self.seq end
end
function E:spawnEvent(slot)
  if self.host then
    if not slot then self:uncertainSpawn() end
    if slot then self.queuedNight[slot]=nil end
    local a=slot and self.localIds[slot]
    if a and a.transition then a.transition.births=a.transition.births+1 end
  end
  if self.v.spawnEvent then self.v:spawnEvent(slot) end
  if self.a.peer then
    local now=self.a.now()
    self.nextScan=math.min(self.nextScan,now+.02)
    self.fastUntil=now+.65
  end
end
-- Hook payloads are reduced to two numbers. Never invoke engine methods on
-- particles from the callback and never transmit a key supplied by the peer.
function E:hit(slot)
  if not self.applying then
    self.queuedNight[slot]=nil
    self.damage[slot]=self.a.now()
    if self.a.initial then self.a.initial:hit(slot) end
  end
end
function E:death(slot,evidence)
  if self.applying then return end
  local q=self.host and self.queuedNight[slot]
  if q then
    -- A second physical return is allowed only with a single BP
    -- strictly after the scan that observed the reserved key.
    if (evidence=="event" or evidence=="player") and not q.after then
      q.after=self.a.now()
    else self.queuedNight[slot]=nil end
  end
  if self.history then self.history:event(self.v,slot,self.a.now(),evidence) end
  local sound=true
  if evidence=="player" or evidence=="event" then
    if self.a.initial then self.a.initial:death(slot,self.a.now()) end
    self.bpDeaths=self.bpDeaths+1
    if evidence=="player" then self.byPlayer=self.byPlayer+1 end
    if self.bpDeaths<=3 or self.bpDeaths%20==0 or evidence=="player" then
      self.a.log("enemy3 BP deaths="..self.bpDeaths.." attributed="..self.byPlayer)
    end
  end
  local now=self.a.now()
  local id,shadow
  if self.host then
    local a=self.localIds[slot]
    if a and a.life and evidence~="counter" and self.v.sameLife and not self.v:sameLife(slot,a.life,self.dead[slot]~=nil) then sound=false end
    if a and a.life and a.id<=Match.base and a.p.kind==NIGHT then
      -- Record the original generation only at an actual BP event before
      -- its first keyed replacement. A second event invalidates the pair.
      local prior=a.transition
      if evidence=="event" or evidence=="player" then
        if prior then prior.bad=true
        elseif sound and self.v.sameLife and self.v:sameLife(slot,a.life,true) and self.history
            and now>=a.t and now-a.t<.50 then
          a.transition={life=a.life,id=a.id,seq=self.seq,epoch=self.epoch,birth=a.birth,
            at=now,births=0,arena=self.history.arena,record=self.history.ids[a.id],
            notice=self.receipts[a.id],evidence=evidence}
        end
      elseif prior and prior.births>0 then prior.bad=true end
    end
    if a and now-a.t<0.55 and a.seen>=2 then id=a.id end
  else
    for key,link in pairs(self.links) do
      if slot==link.slot then
        id=key
        if evidence~="counter" and link.life and self.v.sameLife and
          not self.v:sameLife(slot,link.life,self.dead[slot]~=nil) then sound=false end
        break
      end
    end
  end
  if not id and not self.host and self.history and evidence=="event" then
    local r=self.history.slots[slot]
    shadow=self.history:shadow(self,r,now,true)
    if shadow then id=r.id end
  end
  if self.v.lost then self.v:lost(slot) end
  if not self.host then
    for key,link in pairs(self.pending) do
      if slot==link.slot then self.pending[key]=nil end
    end
  end
  local impact
  if id and sound and evidence=="event" and not self.host and self.a.contact then
    local hit,where=self.a.contact(self,id,shadow or self.links[id],now)
    if hit then
      evidence="touch"
      if pos(where) then impact=point(where);impact.kind=NIGHT end
    end
  end
  if shadow and evidence~="touch" then return end
  local trusted
  if id and self.history and not self.host and sound and impact and evidence=="touch" then
    local h=self.history.slots[slot]
    local link=shadow or self.links[id]
    if h and h.id==id and h.epoch==self.epoch and h.firm==self.epoch and link and h.life==link.stamp
        and self.reserved[slot]==h.life and now>=h.at and now-h.at<.32 and now>=h.live and now-h.live<4.2
        and self.v:sameLife(slot,h.life,true) and dist(impact,link.prev)<165^2 then trusted=h.birth end
  end
  if id and sound and (not self.dead[slot] or evidence=="player" or evidence=="touch") then
    if self.a.localLoot and not self.dead[slot] then
      local last=self.host and self.localIds[slot].p or (shadow or self.links[id]).prev
      if last and last.kind==NIGHT then self.a.localLoot(last,now) end
    end
    self.dead[slot]={id=id,at=now,impact=impact,proof=trusted,evidence=evidence or "event",hit=self.damage[slot] and now-self.damage[slot]<0.6}
    -- Scan verified contacts and attributed deaths at the next game tick.
    -- Movement is queued after W.tick. Waiting for the 10 Hz timer could put
    -- a subsequent large step in front of this death on the ordered stream.
    -- Coalesce a swarm into one scan. Never send or remove inside the hook.
    if not self.host and (evidence=="touch" and impact or evidence=="player" and self.stamped[id]) then
      self.nextScan=math.min(self.nextScan,now)
    end
  end
end
function E:emit(op,a,v)
  local p=a.p
  if v and op=="S" and p.kind==NIGHT and (a.reply=="bound"
      or a.id>Match.base and a.late and a.birth and self.seq-a.birth<65 and Match.ready(self,a.id,a.t)) then
    local ms,x,y,z=Motion.encode(self.motion,a.t,v)
    if ms then
      if a.id>Match.base and not a.reply and self.v.water then
        local row=self.a.initial.rows[a.id-Match.base]
        local area=row and row.startedFar and self.v:water(row.slot,row.life)
        if area then
          self.a.send("j",op,self.epoch,self.seq,a.id,p.kind,string.format("%.0f",p.x),
            string.format("%.0f",p.y),string.format("%.0f",p.z),ms,x,y,z,area)
          return
        end
      end
      self.a.send("j",op,self.epoch,self.seq,a.id,p.kind,string.format("%.0f",p.x),
        string.format("%.0f",p.y),string.format("%.0f",p.z),ms,x,y,z)
      return
    end
  end
  self.a.send("j",op,self.epoch,op=="K" and a.frame or self.seq,a.id,p.kind,string.format("%.0f",p.x),
    string.format("%.0f",p.y),string.format("%.0f",p.z))
    if op=="K" or op=="T" then Diag.claim(self,a.id,op,1,0,a.frame) end
end
-- Record two successive observations of the exact guest attractor.
-- A jumping nematode can already be moving away by the time the hit
-- arrives. Retain only a short, continuous, clean track of the same life.
local function witness(self,a,p,obs,now,seen)
  local mate=self.mate
  if not (obs.clean and mate and obs.origin and a.reply=="bound" and a.life and a.life==p.life
     and a.birth and a.seen>=4 and dist(obs.origin,p)>265^2 and dist(obs.origin,mate)>360^2
     and dist(mate,p)<440^2) then
    a.proof,a.firstTouch=nil,nil
    return
  end
  local last=a.previousTick
  if not last or now<last or now-last>.28 or not a.prevPos or dist(p,a.prevPos)>155^2 then
    a.proof,a.firstTouch=nil,nil
  end
  a.previousTick,a.prevPos=now,a.p
  local prev=a.firstTouch
  a.firstTouch=nil
  if seen and dist(mate,p)<150^2 then
    a.firstTouch=self.seq
    if prev==self.seq-1 then
      -- The closest frame of a pass need not be its final frame. Keep
      -- only successive targeting samples and discard the whole trace
      -- if the peer moves away, the scan breaks or the slot changes.
      local q=a.proof or {}
      -- Keep the quoted orbit plus up to four newer wire frames.
      if #q==16 then table.remove(q,1) end
      q[#q+1]={at=now,pos=a.p,peer=point(mate),life=a.life}
      q.at,q.peer=now,q[#q].peer
      a.proof=q
    end
  end
  if a.proof and (now-a.proof.at>1.25 or dist(a.proof.peer,mate)>95^2) then a.proof=nil end
end
local function rebound(self,now,a,impact,p,home)
  local q=a.proof
  if not (q and a.life and a.reply=="bound" and a.seen>=6 and enabled(self)
      and a.previousTick and now>=a.previousTick and now-a.previousTick<.28
      and self.mate and home and dist(a.p,p)<155^2 and dist(home,self.mate)>360^2
      and dist(home,p)>265^2 and dist(p,self.mate)<440^2 and dist(self.mate,impact)<165^2
      and dist(p,impact)<435^2) then return false end
  for i=#q,1,-1 do
    local x=q[i]
    if now-x.at>1.25 then break end
    if now>=x.at and x.life==a.life and dist(x.peer,self.mate)<95^2
        and dist(x.peer,impact)<160^2 and dist(x.pos,impact)<160^2 then return true end
  end
  return false
end
-- K is stamped with the last host sample processed by the peer. A moving
-- target can leave the normal 2m gate before K arrives. Only use that exact
-- sample for a confirmed copy, away from the host and next to a steady peer.
-- A gap, a new occupant or a dirty scan invalidates the short history.
local function trackFrame(self,a,obs,now,slot)
  if not (obs.clean and self.mate and obs.origin and enabled(self) and a.life and a.birth
      and a.reply=="bound" and a.p.kind==NIGHT and dist(self.mate,a.p)<500^2
      and dist(obs.origin,self.mate)>360^2 and dist(obs.origin,a.p)>265^2) then
    a.frames=nil
    return
  end
  local last=a.frames and a.frames[(self.seq-1)%5]
  if not last or last.seq~=self.seq-1 or now<last.at or now-last.at>.28
      or last.life~=a.life or dist(last.p,a.p)>=155^2 or dist(last.peer,self.mate)>=95^2 then
    a.frames={}
  end
  local alone=not self.mate.blockContact and a.contact==now and a.proof and Recheck.clear(obs,slot,a.p,nil,300)
  a.frames[self.seq%5]={seq=self.seq,p=a.p,peer=point(self.mate),at=now,life=a.life,alone=alone,
    actor=self.mate.actor,owner=self.mate.owner,poseEpoch=self.mate.poseEpoch}
  local sample=alone and a.proof[#a.proof]
  if sample and sample.pos==a.p and sample.at==now then
    sample.seq,sample.actor,sample.owner=self.seq,self.mate.actor,self.mate.owner
    sample.poseEpoch=self.mate.poseEpoch
  end
end
local function fromFrame(self,a,seq,impact,now,p,home,applying)
  local w=a.frames and a.frames[seq%5]
  if not (w and w.seq==seq and seq<self.seq and self.seq-seq<=4
      and now>=w.at and now-w.at<.50 and a.life and a.life==w.life
      and a.seen>=6 and a.reply=="bound" and enabled(self) and self.mate and home
      and now>=a.t and now-a.t<.30 and dist(w.p,impact)<200^2
      and dist(p,impact)<(applying and 325 or 290)^2 and dist(w.p,p)<155^2
      and dist(self.mate,impact)<245^2 and dist(w.peer,self.mate)<95^2
      and dist(w.peer,impact)<245^2 and dist(home,self.mate)>360^2
      and dist(home,p)>265^2) then return false end
  return true
end
-- A previously bound Night can drift outside the 23 m late-join radius
-- while the transport is down. Renew the old ID only within the normal
-- 32 m tracking envelope. This offer cannot spend a guest spawn slot.
local function resumeOffer(self,a,slot,obs,now)
  local m=self.mate
  local h=a.reused and self.history and self.history.ids[a.id]
  return h and h.slot==slot and h.life==a.life and h.epoch==self.epoch and not h.event
      and h.at==now and now>=h.live and now-h.live<=15 and obs.groups==1 and obs.unknown==0
      and m and m.actor and m.owner and not m.blockContact and pos(m.reported)
      and dist(m,a.p)<3200^2 and dist(m.reported,a.p)<3200^2 and self.v:sameLife(slot,a.life)
end
-- Recycled indices never prove a death on their own. The view sets
-- replaces only on one clean BP -> keyed spawn -> new Night generation.
-- Count that evidence even without a guest. Authorize only the original
-- acknowledged binding and never the occupant now using the same index.
local function replacementProof(self,now,obs,a,d,steps)
  if not a or a.id>Match.base or a.p.kind~=NIGHT or a.id~=d.id then return end
  local stats,proof=self.replacements,a.transition
  if not proof or proof.bad or stats.blind==proof.seq or proof.births~=1 or not proof.life or proof.life~=a.life or proof.id~=a.id
      or proof.epoch~=self.epoch or proof.seq+steps~=self.seq or now<proof.at or now-proof.at>=.50
      or now<a.t or now-a.t>=.60 or now<d.at or now-d.at>=.56
      or not obs.clean or obs.unknown~=0 or obs.groups~=1 then return end
  return proof
end
local function previousBinding(self,k,a,proof)
  local h,r,t=self.history,proof.record,proof.notice
  -- The timer watch is guest-only. The host must be in an active H link.
  if not h or not h.host or not h.arena or proof.arena~=h.arena or not enabled(self) or not flag(self.a.hostOnline)
      or not r or not t or not a.birth or proof.birth~=a.birth or a.reply~="bound" or a.seen<6
      or r.epoch~=self.epoch or r.life~=a.life or r.id~=a.id or r.slot~=k or r.birth~=a.birth
      or not r.event or r.event>proof.at or proof.at-r.event>.05 or r.event<r.at or r.event-r.at>=.50
      or self.receipts[a.id]~=t or t.done or t.birth~=a.birth or h.ids[a.id] or h.slots[k] or h.dead[a.id]
      or self.claims[a.id] or a.claimed or a.missing or self.postKill[k] then return end
  return proof.evidence
end
local function changedLife(self,k,p,current,proof)
  return p and p.kind==NIGHT and p.replaces==proof.life and p.life and p.life~=proof.life
      and self.v:sameLife(k,p.life) and (not current or current.life==p.life and current.id~=proof.id)
end
local function replacedNight(self,now,obs,k,a,d,p,current)
  if not p or not a or a.id>Match.base or a.p.kind~=NIGHT or a.id~=d.id then return end
  local stats=self.replacements
  stats.seen=stats.seen+1
  local proof=replacementProof(self,now,obs,a,d,1)
  if not proof or obs.disputed and obs.disputed[k] or not p.born
      or not changedLife(self,k,p,current,proof) then return end
  stats.exact=stats.exact+1
  return previousBinding(self,k,a,proof)
end
-- No message, receipt or change to the active list at the disputed read.
-- Keep exactly one follow-up, including for evidence counts without a peer.
local function holdQueued(self,now,obs,k,a,d)
  local stats=self.queuedCount
  stats.seen=stats.seen+1
  local q=obs.queued and obs.queued[k]
  local proof=q and replacementProof(self,now,obs,a,d,1)
  if not proof or not q.reserved or q.life~=proof.life or not q.tid or not self.history
      or proof.arena~=self.history.arena or not flag(self.a.hostOnline) or not enabled(self)
      or self.v:sameLife(k,a.life,true) or dist(obs.origin,a.p)>=RADIUS^2 then return end
  self.queuedNight[k]={a=a,d=d,proof=proof,seq=self.seq,at=now,bound=previousBinding(self,k,a,proof)}
  stats.held=stats.held+1
end
local function verifyQueued(self,now,obs,k,q,current)
  local a,d=q.a,q.d
  local proof=replacementProof(self,now,obs,a,d,2)
  if not proof or proof~=q.proof or q.seq+1~=self.seq or self.replacements.blind==q.seq
      or now<=q.at or now-q.at>=.36 or self.dead[k] or self.localIds[k] or self.damage[k]
      or obs.disputed and obs.disputed[k] or self.v:sameLife(k,proof.life,true)
      or dist(obs.origin,a.p)>=RADIUS^2 or not self.history or proof.arena~=self.history.arena then return end
  local p,kind=obs.members[k]
  if p then
    if q.after or p.born or not obs.activated or obs.activated[k]~=proof.life
        or not changedLife(self,k,p,current,proof) then return end
    kind="active"
  else
    if current or not q.after or q.after<=q.at or q.after>now or not obs.returned
        or obs.returned[k]~=proof.life then return end
    kind="returned"
  end
  local stats=self.queuedCount
  stats[kind]=stats[kind]+1
  if q.bound and previousBinding(self,k,a,proof)==q.bound then return kind end
end
-- Diagnostic only. liveLoss already requires a paired G event 0 and R lost
-- on a bound life, renewed by the host's normal identity and continuity checks.
-- Count actual observations, never infer damage, removal or a new target here.
local function nightGap(self,a,now,slot,ending)
  local loss,m,h=a.liveLoss,self.mate,self.history
  if not loss or loss.finished then return end
  local q=loss.watch
  local r=h and h.ids[a.id]
  if not ending and not (r and r==h.slots[slot] and r.slot==slot and r.life==loss.life
      and r.epoch==loss.epoch and r.birth==loss.birth and not r.event and r.at==now and r.live==now
      and loss.t==now and a.notice and a.notice==a.lostEvent and a.reply=="bound"
      and a.p.kind==NIGHT and not self.damage[slot] and not self.dead[slot]
      and m and m.actor and m.owner and pos(m.reported) and not m.blockContact
      and (not q or q.actor==m.actor and q.owner==m.owner and now>q.last and now-q.last<=.4)) then
    ending="unverified"
  end
  if ending then
    loss.finished,loss.watch=true,nil
    if q and q.warned then
      self.a.log(("enemy7 Night gap end id=%d birth=%d observed=%.2f reason=%s"):format(
        loss.id,loss.birth,q.last-q.start,ending))
    end
    return
  end
  if not q then
    q={actor=m.actor,owner=m.owner,start=now}
    loss.watch=q
  end
  q.last=now
  if q.warned then return end
  if dist(a.p,m)>320^2 or dist(a.p,m.reported)>320^2 then
    q.start,q.frames,q.target=nil,nil,nil
    return
  end
  q.start=q.start or now
  q.frames=(q.frames or 0)+1
  q.target=(q.target or 0)+(a.contact==now and 1 or 0)
  if now-q.start>=5.2 and q.frames>=14 then
    q.warned=true
    Diag.gap(self,loss.id,loss.birth,now-q.start,q.target)
    self.a.log(("enemy7 confirmed Night gap id=%d birth=%d seconds=%.2f frames=%d target=%d"):format(
      loss.id,loss.birth,now-q.start,q.frames,q.target))
  end
end

local function emitDeath(self,now,a,d,prior,delay)
  self:emit("D",a)
  if a.p.kind==NIGHT then Diag.death(self,a.id,a.birth,d.evidence,prior) end
  if a.liveLoss then pcall(nightGap,self,a,now,nil,"death") end
  if prior then
    self.history:receipt(a.id,now)
    local stats=delay and self.queuedCount or self.replacements
    stats.sent=stats.sent+1
    self.a.log("enemy7 replaced Night old id="..a.id..(delay and " queued="..delay or ""))
  end
  self.declared=self.declared+1
  self.a.log("enemy3 host native death id="..a.id.." type="..a.p.kind.." via="..(prior or d.evidence).." damageEvent="..tostring(not not d.hit))
end
function E:publish(now,obs,rows,types)
  self.seq=self.seq+1
  local alive,old={},self.localIds
  local count=math.min(#rows,LIMIT)
  if now>=self.beat then
    self.beat,self.lastB=now+2,self.seq
    if self.a.motion then Motion.beat(self.motion,self.seq,now) end
    if self.history then
      self.a.send("j","B",self.epoch,self.seq,obs.groups,obs.active,count,obs.unknown,obs.unloaded,obs.free,self.history.arena)
    else
      self.a.send("j","B",self.epoch,self.seq,obs.groups,obs.active,count,obs.unknown,obs.unloaded,obs.free)
    end
  end
  for i=1,count do
    local r=rows[i]
    local a=old[r.slot]
    local replaced=a and a.life and a.life~=r.p.life
    if not a or replaced or a.p.kind~=r.p.kind or now-a.t>0.65 or dist(a.p,r.p)>1000^2 or self.dead[r.slot] then
      local rank=Match.id(self,r.slot,r.p)
      local prior=self.history and self.history:reuse(r.slot,r.p.life,self.epoch)
      if rank then prior=rank elseif prior and prior>Match.base then prior=nil end
      if not prior then
        if self.nextId>=Match.base then return end
        self.nextId=self.nextId+1
      end
      a={id=prior or self.nextId,seen=0,life=r.p.life,reused=prior and prior<=Match.base}
      if a.id<=Match.base and self.seq>=4 and enabled(self) and obs.clean and r.p.kind==NIGHT and r.p.born and r.p.life
          and (not self.a.peer or (self.mate and dist(self.mate,r.p)<3200^2)) then
        a.birth=self.seq
        self.birthSent=self.birthSent+1
        Diag.offer(self,a.id,a.birth)
        self.a.log("enemy4 host birth epoch="..self.epoch.." id="..a.id.." seq="..self.seq)
      end
    end
    -- When the other engine killed its own verified copy (for example
    -- at sunrise) the host may still have a real survivor. Only a clean
    -- disappearance can request a new identity, once in this lifetime.
    -- Wait out all claims. Never recreate a dropped or unverified link.
    local ext=a.liveLoss
    if ext then
      if not (ext.id==a.id and ext.life==a.life and ext.birth==a.birth and ext.epoch==self.epoch
          and not a.claimed and not self.claims[a.id] and not a.repaired and self.mate and not self.mate.blockContact
          and r.p.life==a.life and enabled(self) and obs.clean and obs.unknown==0 and obs.groups==1
          and now>=ext.t and now-ext.t<=.4 and a.missing and now-a.missing<100
          and self.v.sameLife and self.v:sameLife(r.slot,a.life) and dist(self.mate,r.p)<2250^2) then
        if ext.watch then
          pcall(nightGap,self,a,now,nil,a.missing and now-a.missing>=100 and "limit" or "interrupted")
        end
        a.liveLoss,ext=nil,nil
      else
        local clear=dist(self.mate,r.p)>320^2
        ext.t=now
        ext.since=clear and (ext.since or now) or nil
      end
    end
    if a.id<=Match.base and self.nextId<Match.base and a.missing and now-a.missing>5.2 and (now-a.missing<19 or ext and ext.since and now-ext.since>=.24) and not a.repaired
       and not a.claimed and not self.claims[a.id] and a.life and a.life==r.p.life
       and a.seen>=12 and a.reply=="bound" and self.mate and obs.clean and enabled(self)
       and r.p.kind==NIGHT and dist(self.mate,r.p)>320^2 and dist(self.mate,r.p)<2250^2 then
      self.nextId=self.nextId+1
      self.a.log("enemy5 survivor reoffer prior="..a.id.." new="..self.nextId)
      Diag.resume(self,a.id,a.birth,self.nextId)
      if ext then pcall(nightGap,self,a,now,nil,"offer") end
      a={id=self.nextId,seen=0,life=r.p.life,repaired=true}
    end
    a.t,a.p,a.seen=now,point(r.p),a.seen+1
    alive[r.slot]=a
    local oldLife=self.history and self.history.ids[a.id]
    if oldLife and oldLife.life==a.life and a.reply=="bound" then oldLife.live=now end
    local near=self.mate and r.p.kind==NIGHT and dist(self.mate,r.p)<2300^2
    if r.p.kind==NIGHT and (not self.mate or self.mate.blockContact) then
      a.contact,a.firstTouch,a.proof=nil,nil,nil
    end
    if near and obs.clean and enabled(self) and a.life then
      local seen
      if self.a.target and not self.mate.blockContact and dist(self.mate,r.p)<175^2 then
        local ok,on=pcall(self.a.target,now,r.p)
        if ok and on then a.contact,seen=now,true end
        if not ok then a.firstTouch,a.proof=nil,nil end
      end
      if seen or a.firstTouch or a.proof then witness(self,a,r.p,obs,now,seen) end
    else
      a.firstTouch,a.proof=nil,nil
    end
    if a.liveLoss then pcall(nightGap,self,a,now,r.slot) end
    -- The TCP link may open several seconds before the guest processes B.
    -- An A for this epoch proves that the guest has begun following the
    -- stream. Let it collect a full history before offering an existing life.
    if not a.birth and (near or a.reused) and r.p.kind==NIGHT and obs.clean and a.life
        and a.seen>=6 and self.seq>=7 and self.firstGuestFrame and self.seq-self.firstGuestFrame>=5
        and enabled(self) and Match.ready(self,a.id,now) and (near or resumeOffer(self,a,r.slot,obs,now)) then
      a.birth,a.late,a.resumeOnly=self.seq,true,not near
      self.birthSent=self.birthSent+1
      Diag.offer(self,a.id,a.birth,true,a.resumeOnly)
    end
    -- Sub-second steps close to a player. Stagger the rest during combat.
    local announce=a.birth and self.seq-a.birth<8 and not a.reply
    if not self.a.peer or not a.wire or near or announce or now-a.wire>=.33
       or r.d<1400^2 or self.mate and dist(self.mate,r.p)<3200^2 then
      -- Keep the existing wire cadence at distance. A previously bound
      -- Night still needs a host timestamp for guarded drift recovery.
      local timed=near or a.reply=="bound" and self.mate and not self.mate.blockContact
          and r.p.kind==NIGHT and dist(self.mate,r.p)<6400^2
      self:emit("S",a,self.a.motion and timed and obs.clean and a.life and r.p.velocity)
      trackFrame(self,a,obs,now,r.slot)
      if self.a.peer and a.p.kind==NIGHT then Claim.record(self,a,obs,r.slot,now) end
      a.wire=now
    else
      a.frames=nil
    end
    if a.birth and self.seq-a.birth<8 and not a.reply and enabled(self) and Match.ready(self,a.id,now) then
      if a.resumeOnly then self.a.send("j","M",self.epoch,self.seq,a.id,a.birth,"r")
      else self.a.send("j",a.late and "M" or "N",self.epoch,self.seq,a.id,a.birth) end
    end
  end
  -- Keep identity of a still observed slot when a denser group takes
  -- priority. A real absence, a changed type, or a damaged read retires it.
  for k,a in pairs(old) do
    local p=obs.members[k]
    if not alive[k] and not self.dead[k] and p and p.kind==a.p.kind and now-a.t<0.65 and a.life==p.life
        and dist(p,a.p)<1000^2 and dist(obs.origin,p)<(RADIUS+500)^2 then
      a.t,a.p,a.seen=now,point(p),0
      alive[k]=a
    end
  end
  local queued=self.queuedNight
  if next(queued) then
    self.queuedNight={}
    for k,q in pairs(queued) do
      local kind=verifyQueued(self,now,obs,k,q,alive[k])
      if kind then emitDeath(self,now,q.a,q.d,q.bound,kind) end
    end
  end
  for k,d in pairs(self.dead) do
    local a=old[k]
    local p=obs.members[k]
    local prior=replacedNight(self,now,obs,k,a,d,p,alive[k])
    -- A queued spawn may have a key before it has an active particle.
    -- Match the history guard on this exact ordinary Night slot.
    local disputed=a and a.id<=Match.base and a.p.kind==NIGHT and obs.disputed and obs.disputed[k]
    if disputed and not p then holdQueued(self,now,obs,k,a,d)
    elseif a and a.id==d.id and now-d.at<0.65 and now-a.t<0.65 and (prior or not p) and obs.unknown==0
        and dist(obs.origin,a.p)<RADIUS^2 and Match.dead(self,a.id,now,k,a.life,.65) then
      emitDeath(self,now,a,d,prior)
    end
  end
  self.dead,self.localIds={},alive
  self.stats={active=obs.active,near=count,groups=obs.groups,unknown=obs.unknown,unloaded=obs.unloaded}
end
function E:receive(f)
  if f[1]=="o6" then return self.match and self.match:receive(self,f,self.a.now()) or false end
  if f[1]~="j" then return false end
  local op,epoch,seq=f[2],f[3],uint(f[4],2147483647)
  if not seq or seq<1 or type(epoch)~="string" or #epoch>24 or not epoch:match("^%d+%-%d+$") then return false end
  local now=self.a.now()
  if self.history and (op=="q" or op=="x") then
    local id=uint(f[6],2147483647)
    return #f==6 and id and Match.ready(self,id,now) and (op~="q" or Match.dead(self,id,now))
      and self.history:receive(self,op,epoch,seq,f[5],id,now) or false
  end
  if self.a.motion and epoch==self.epoch then
    if self.host and op=="Y" and #f==4 then
      local ms=Motion.echo(self.motion,seq,now)
      if not ms then return false end
      self.a.send("j","Z",epoch,seq,ms)
      return true
    elseif not self.host and op=="Z" and #f==5 then
      return Motion.reply(self.motion,seq,now,uint(f[5],460))
    end
  end
  if self.host then
    if op=="R" then
      local id,birth=uint(f[5],2147483647),uint(f[6],2147483647)
      local status=f[7]
      if #f~=7 or epoch~=self.epoch or seq>self.seq or self.seq-seq>24 or not id or not birth or not Match.ready(self,id,now) or
        not ({bound=true,blocked=true,fault=true,removed=true,lost=true,reported=true})[status] then return false end
      local notice=self.receipts[id]
      -- A K or T and the matching R are adjacent, but can span two reads.
      -- Replaying a held T also needs its own fresh R. The single-use birth
      -- notice below still controls whether a missing copy can be reoffered.
      local q=self.claims[id]
      if q and q.requireReceipt and status=="reported" and q.seq==seq
          and q.birth==birth and now>=q.t and now-q.t<=.30 and not q.received
          and (q.touch or notice and not notice.done and notice==q.notice) then
        q.received=true
        -- Scan after this receive batch and before the avatar interpolates.
        -- Multiple contact reports still share a single game-thread scan.
        self.nextScan=math.min(self.nextScan,now)
        if not notice or notice.done then return true end
      end
      if notice and notice.birth==birth and not notice.done and (status=="removed" or status=="lost" or status=="reported") then
        notice.done=true
        if status=="lost" or status=="reported" then
          for _,a in pairs(self.localIds) do
            if a.id==id and a.reply=="bound" and a.birth==birth and a.life and not a.repaired
               and ((status=="reported" and notice.claimSeq==seq) or (status=="lost" and a.notice==seq)) then
              local q=self.claims[id]
              if status=="reported" and q and q.touch and not q.requireReceipt and q.before and q.before.seq==seq and q.life==a.life then
                q.received=true
              end
              a.missing=now
              if status=="lost" and a.lostEvent==seq then a.liveLoss={t=now,life=a.life,epoch=self.epoch,id=a.id,birth=birth} end
              break
            end
          end
        end
      else
        local found
        for slot,a in pairs(self.localIds) do
          if a.id==id and a.birth==birth and not a.reply and status~="removed" and status~="lost" and status~="reported"
              and (id<=Match.base or a.late and a.life and self.v:sameLife(slot,a.life)
                   and self.a.initial.bySlot[slot]==id-Match.base) then
            a.reply=status;found=true
            if status=="bound" then
              self.receipts[id]={birth=birth,at=now}
              if self.history and a.p.kind==NIGHT and a.life then
                self.history:bind(slot,a.life,id,epoch,now,birth,a.late)
              end
            end
            break
          end
        end
        if not found then return false end
      end
      self.a.log("enemy4 guest ack epoch="..epoch.." id="..id.." birth="..birth.." status="..status)
      Diag.reply(self,id,birth,status,nil,seq)
      return true
    end
    if op=="K" or op=="T" then
      local id=uint(f[5],2147483647)
      local p={kind=f[6],x=coord(f[7]),y=coord(f[8]),z=coord(f[9])}
      if #f~=9 or epoch~=self.epoch or seq>self.seq or self.seq-seq>4 or not id or
          p.kind~="DA_SwarmTemplate_Night" or not pos(p) or not Match.ready(self,id,now) or self.claims[id] or size(self.claims)>=16 then Diag.claim(self,nil,op,3,1);return false end
      -- R must accompany a real loss notice or a well-formed event for this
      -- identity in the same frame. No recovery from a stray receipt alone.
      local receipt=self.receipts[id]
      if receipt and not receipt.done then receipt.claimSeq=seq end
      for slot,a in pairs(self.localIds) do
        if a.id==id and not a.claimed and a.seen>=4 and now-a.t<0.55 and a.p.kind==p.kind then
          if id>Match.base and (a.reply~="bound" or not a.life or not self.v:sameLife(slot,a.life)
              or self.a.initial.bySlot[slot]~=id-Match.base) then Diag.claim(self,id,op,3,2,seq);return false end
          local peer,pass
          if op=="K" and (a.reply=="bound" or self.a.peer or enabled(self)) then
            -- A guessed ID, a natural neighbour or a bare K must never
            -- authorize a death in a session with verified Night lives.
            if a.reply~="bound" or not a.life or not a.birth or a.missing or not enabled(self)
                or not receipt or receipt.done or receipt.birth~=a.birth or not self.v:sameLife(slot,a.life) then Diag.claim(self,id,op,3,3,seq);return false end
            if self.a.peer then
              local ok,m=pcall(self.a.peer,now)
              if not ok or not Claim.current(a,seq,p,now,m) then Diag.claim(self,id,op,3,4,seq);return false end
              peer=m
              pass=dist(a.p,p)<290^2 and Claim.pass(self,a,seq,p,now,m,a.p,self.origin)
            end
          end
          local normal=dist(a.p,p)<200^2
          local prior=op=="K" and receipt and not receipt.done and receipt.birth==a.birth
            and fromFrame(self,a,seq,p,now,a.p,self.origin,false)
          if not (normal or prior or pass or op=="T" and rebound(self,now,a,p,a.p,self.origin)) then Diag.claim(self,id,op,3,5,seq);return false end
          if op=="T" and (not self.a.contact or not self.a.target or a.reply~="bound" or not a.life
              or not self.mate or dist(self.mate,p)>220^2) then Diag.claim(self,id,op,3,6,seq);return false end
          local before=op=="T" and normal and id<=Match.base and Recheck.before(self.a,a,seq,p,now,self.seq)
          local q={t=now,p=p,touch=op=="T",life=a.life,frame=prior and seq,needFrame=not normal and op=="K",before=before}
          if op=="K" and a.reply=="bound" then
            q.requireReceipt,q.birth,q.seq,q.notice=true,a.birth,seq,receipt
            if peer then q.actor,q.owner,q.pass=peer.actor,peer.owner,pass end
          end
          if q.touch and self.a.assignment then
            local ok,m=pcall(self.a.peer,now)
            if not ok or not m or not m.actor or not m.owner or not a.birth then Diag.claim(self,id,op,3,7,seq);return false end
            q.requireReceipt,q.birth,q.seq=true,a.birth,seq
            q.actor,q.owner,q.poseEpoch,q.foot=m.actor,m.owner,m.poseEpoch,m.foot
            local frame=a.frames and a.frames[seq%5]
            q.blocked=m.blockContact or frame and frame.seq==seq and frame.life==a.life and
              (frame.actor and frame.actor~=m.actor or frame.owner and frame.owner~=m.owner
                or frame.poseEpoch and (m.poseEpoch and frame.poseEpoch~=m.poseEpoch
                    or not m.poseEpoch and (not m.reported or dist(frame.peer,m.reported)>=95^2)))
          end
          self.claims[id]=q
          Diag.claim(self,id,op,2,q.blocked and 8 or 0,seq)
          return true
        end
      end
      Diag.claim(self,nil,op,3,9,seq);return false
    end
    if op=="G" then
      local id=uint(f[5],2147483647)
      if #f~=8 or epoch~=self.epoch or seq>self.seq or self.seq-seq>8 or not id or not name(f[6])
        or not ({event=true,call=true,counter=true})[f[7]] or (f[8]~="0" and f[8]~="1") then return false end
      for _,a in pairs(self.localIds) do
        if a.id==id and a.p.kind==f[6] and not a.notice then
          a.notice=seq
          if a.p.kind==NIGHT then Diag.notice(self,id,a.birth,f[7],f[8]=="1",seq) end
          if f[7]=="event" and f[8]=="0" and a.reply=="bound" and not a.repaired then a.lostEvent=seq end
          self.notices=self.notices+1
          self.a.log("enemy3 guest loss while host active id="..id.." type="..a.p.kind.." via="..f[7].." damageEvent="..f[8])
          return true
        end
      end
      return false
    end
    if op~="A" or epoch~=self.epoch or #f~=9 or seq>self.seq or now<(self.nextPeer or 0) then return false end
    for i=5,9 do if not uint(f[i],999999999) then return false end end
    if not self.firstGuestFrame then self.firstGuestFrame=self.seq end
    self.nextPeer=now+3
    self.a.log("enemy3 peer seq="..seq.." active="..f[5].." linked="..f[6].." remote="..f[7].." moved="..f[8].." removed="..f[9])
    return true
  end
  if op=="B" then
    if self.history then
      if #f~=11 or type(f[11])~="string" or #f[11]>44 or not f[11]:match("^%x+%-%x+%-%x+$") then return false end
    elseif #f~=10 then return false end
    for i=5,10 do if not uint(f[i],10000000) then return false end end
    if tonumber(f[7])>LIMIT or tonumber(f[7])>tonumber(f[6]) then return false end
    if self.epoch~=epoch then
      if self.epochs[epoch] and (self.epoch or seq<=self.epochs[epoch]) then return false end
      self:reset(false);self.epoch=epoch
      self.firstSeq=seq
    elseif seq<=self.lastB or seq<self.seq then return false end
    if self.history and not self.history:room(f[11]) then return false end
    self.epochs[epoch]=seq
    self.lastB,self.seq,self.atB=seq,seq,now
    if self.a.motion then
      Motion.beat(self.motion,seq,now)
      self.a.send("j","Y",epoch,seq)
    end
    self.stats={groups=tonumber(f[5]),active=tonumber(f[6]),near=tonumber(f[7]),unknown=tonumber(f[8]),unloaded=tonumber(f[9])}
    return true
  end
  if op=="N" or op=="M" then
    local id,birth=uint(f[5],2147483647),uint(f[6],2147483647)
    local r=id and self.remote[id]
    local only=#f==7 and op=="M" and f[7]=="r"
    if epoch~=self.epoch or (#f~=6 and not only) or not r or r.ended or r.p.kind~=NIGHT or seq~=r.seq
      or seq~=self.seq or not birth or birth<=self.firstSeq or birth>seq or seq-birth>=8
      or not id or id==0 or birth<1 or now-r.t>.45 then return false end
    if id>Match.base and (op~="M" or not Match.ready(self,id,now)) then return false end
    if op=="M" then
      if not self.a.peer or not self.mate or r.seen<4 or r.first+3>birth or r.notified then
        Diag.defer(self,id,birth,31);return false
      end
    elseif r.first<birth or r.first-birth>2 then Diag.defer(self,id,birth,32);return false end
    local b=self.births[id]
    if b then return b.seq==birth and b.late==(op=="M") and (not not b.resumeOnly)==only end
    local prior=self.history and self.history.ids[id]
    local resume=op=="M" and id<=Match.base and prior and prior.epoch~=epoch
    if only and not (resume and prior.firm==prior.epoch and self.reserved[prior.slot]==prior.life) then
      Diag.defer(self,id,birth,33);return false
    end
    local key=epoch.."/"..id
    if self.spent[key] or self.closed[id] or not enabled(self) or self.spawnFault then
      Diag.defer(self,id,birth,34);return true
    end
    if size(self.births)>=256 then Diag.defer(self,id,birth,35);return false end
    b={seq=birth,at=now,key=key,late=op=="M",resume=resume,resumeOnly=only}
    self.births[id]=b
    Diag.offer(self,id,birth,b.late,resume)
    if self.mate and self.origin and dist(r.p,self.origin)>=160^2 and dist(r.p,self.origin)<3200^2 then
      b.approach,b.safeAt=point(r.p),now
    end
    if self.a.peer then self.nextScan=math.min(self.nextScan,now);self.fastUntil=now+2.5 end
    return true
  end
  if epoch~=self.epoch or seq<self.seq or seq-self.lastB>64 or (op~="S" and op~="D") then return false end
  local motion,area
  if #f~=9 then
    if #f==14 then
      area=uint(f[14],1000000)
      local id=uint(f[5],2147483647)
      if not area or not id or id<=Match.base or not Match.ready(self,id,now) then return false end
    elseif #f~=13 then return false end
    if op~="S" or f[6]~=NIGHT or not self.a.motion then return false end
    motion=Motion.decode(self.motion,now,uint(f[10],2900),
        {x=coord(f[11]),y=coord(f[12]),z=coord(f[13])})
    if not motion then return false end
  end
  local id=uint(f[5],2147483647)
  local p={kind=f[6],x=coord(f[7]),y=coord(f[8]),z=coord(f[9])}
  if id and id>Match.base and (p.kind~=NIGHT or op=="D" and not Match.ready(self,id,now)) then return false end
  if not id or id==0 or not name(p.kind) or not pos(p) or self.retired[id] then return false end
  local before=self.remote[id]
  if before and (before.seq>=seq or before.p.kind~=p.kind or before.ended) then return false end
  if op=="D" then
    if not before or now-before.t>0.85 or dist(before.p,p)>125^2 then
      if p.kind==NIGHT then Diag.rejectedDeath(before and now-before.t<=.85) end
      return false
    end
    self.seq=seq
    before.ended,before.seq=now,seq
    self.deaths=self.deaths+1
    if p.kind==NIGHT then Diag.death(self,id,self.births[id] and self.births[id].seq) end
    if self.births[id] then self.closed[id]=true end
    return true
  end
  if not before and size(self.remote)>=2*LIMIT then self:prune(now);if size(self.remote)>=2*LIMIT then return false end end
  if self.spent[epoch.."/"..id] then self.closed[id]=true end
  self.seq=seq
  if motion and self.stamped[id] and self.links[id] and self.lastMotionScan
      and (not self.origin or dist(self.origin,p)<2400^2) then
    local period=self.stats and self.stats.active>115 and .115 or .078
    self.nextScan=math.min(self.nextScan,math.max(now,self.lastMotionScan+period))
  end
  self.remote[id]={p=p,t=now,seq=seq,motion=motion,area=area,notified=before and before.notified,
    priorArea=before and before.area,
    first=before and before.first or seq,seen=before and (before.seen or 0)+1 or 1,
    previous=before and seq==before.seq+1 and now-before.t<.4 and now-before.t>.05 and before.p or nil}
  self.received=self.received+1
  return true
end
function E:prune(now)
  for id,t in pairs(self.retired) do if now>t then self.retired[id]=nil end end
  for id,b in pairs(self.births) do
    if not self.remote[id] and now-b.at>4 and not self.removing[id] and not (self.waiting and self.waiting.id==id) then
      self.births[id],self.stamped[id],self.closed[id]=nil,nil,nil
    end
  end
  for id,r in pairs(self.remote) do
    if now-r.t>1.2 or (r.ended and now-r.ended>0.5) then
      if not r.ended and self.links[id] and self.links[id].stamp then
        Diag.pause(self,id,self.births[id] and self.births[id].seq,"expired")
      end
      self.links[id],self.remote[id],self.pending[id]=nil,nil,nil
      self.expired=self.expired+1
    end
  end
end
local function status(self,id,code,detail,frame)
  local b=self.births[id]
  if not b or b.status==code then return end
  b.status=code
  self.a.send("j","R",self.epoch,frame or self.seq,id,b.seq,code)
  Diag.reply(self,id,b.seq,code,detail,frame)
  self.a.log("enemy4 guest epoch="..self.epoch.." id="..id.." birth="..b.seq.." status="..code
    .." "..(detail or ""))
end
local function verified(self,slot,life)
  return life and enabled(self) and self.v.sameLife and self.v:sameLife(slot,life)
end
-- Reserve the result before exposing it to ordinary matching, even when
-- the first read of the particle still shows the previous occupant.
function E:checkBirth(now,obs)
  local wait=self.waiting
  if not wait then return end
  self.waiting=nil
  local id,c=wait.id,wait.c
  local p=obs.members[c.slot]
  local r=self.remote[id]
  if not (enabled(self) and obs.clean and now-wait.at<.65 and self.v:birthMatches(c,p)
      and dist(wait.target,p)<=220^2) then
    self.spawnFault=true
    self.closed[id]=true
    status(self,id,"fault","unconfirmed result, further spawns disabled")
    return
  end
  -- A native spawn returned a fresh key, then D overtook the scheduled
  -- readback. A proven birth still needs a link to process this exact D.
  local short=r and r.ended and now>=r.ended and now-r.ended<.23 and obs.unknown==0
      and self.closed[id] and self.epoch and self.spent[self.epoch.."/"..id]
      and (r.seen or 0)>=2 and r.p.kind==NIGHT and dist(p,r.p)<=150^2
  if not r or now-r.t>.45 or (r.ended and not short) or dist(p,r.p)>350^2 or self.dead[c.slot] then
    self.closed[id]=true
    status(self,id,"blocked","birth overtaken by lifecycle change")
    return
  end
  self.stamped[id]=p.life
  self.reserved[c.slot]=p.life
  self.links[id]={slot=c.slot,prev=point(p),at=now,boundAt=now,count=1,seq=r.seq,stamp=p.life,life=p.life}
  self.pending[id]=nil
  self.newCount=self.newCount+1
  if self.history then
    local b=self.births[id]
    if b then
      self.history:bind(c.slot,p.life,id,self.epoch,now,b.seq,b.late)
      if not b.late and self.mate and self.history.peer then
        self.links[id].young={source=b,birth=b.seq,host=r.p,epoch=self.epoch,room=self.history.peer,
          actor=self.mate.actor,owner=self.mate.owner}
      end
    end
  end
  if c.first then self.a.log(("enemy7 first Night registered id=%d dt=%.3f"):format(id,now-wait.at)) end
  status(self,id,"bound","immediate="..tostring(c.initial).." verified=next-scan")
end
-- Always give the existing local population first refusal. If the guest
-- arrived after a swarm, M authorizes a single missing counterpart only
-- after multiple live, consistent samples, never from a saved index.
-- Never insert directly at a player's feet. When the particle has reached
-- the guest during queuing, use its last safe approach position instead.
local function capacity(self,now)
  local q=self.calls
  for i=#q,1,-1 do if now-q[i]>=60 then table.remove(q,i) end end
  -- This budget is per rolling minute, not the entire play session.
  local shared=self.a.shared and self.a.shared()
  return #q<(shared and 132 or 32) and size(self.reserved)<(shared and 112 or 24)
end
local function pick(self,b,r,obs,now)
  local p=r.p
  if not self.mate then return p end
  if dist(p,obs.origin)>3200^2 then return end
  if dist(p,obs.origin)>=135^2 then return p end
  local q=b.approach
  if not b.late and q and now-b.safeAt<=1.1 and dist(q,p)<320^2
      and dist(q,obs.origin)>=135^2 and dist(q,obs.origin)<3200^2 then return q end
end
function E:tryBirth(now,obs)
  if not enabled(self) or self.spawnFault or self.waiting or not self.v.spawnNight then return end
  local shared=self.mate and flag(self.a.shared)
  -- A sudden peer movement can invalidate one avatar sample, then the
  -- suspended-spawner flag for one more tick. Don't consume a pending
  -- offer on either tick. Resume only via the usual checks, without
  -- changing the freshness window, initial position or creation budget.
  if shared then self.lastShared=now
  elseif self.a.peer and self.lastShared and now>=self.lastShared and now-self.lastShared<.55 then
    return
  end
  local chosen,score,pointToUse
  for id,b in pairs(self.births) do
    if id<=Match.base and not b.status and not b.resume and not self.spent[b.key] and not (self.history and self.history.ids[id]) then
      local r=self.remote[id]
      if self.closed[id] or not r or r.ended or now-b.at>(b.late and (shared and 7 or 5) or shared and 3.6 or 1.75) or self.links[id] or r.notified then
        self.skipped=self.skipped+1
        status(self,id,"blocked","old or existing local candidate")
      else
        local d=dist(r.p,obs.origin)
        if self.mate and d>=160^2 and d<3200^2 then b.approach,b.safeAt=point(r.p),now end
        local age=self.mate and (b.late and .58 or .085) or .18
        if not self.pending[id] and now>=(b.retry or 0) and now-b.at>=age and now-r.t<.35
            and r.seen>=(b.late and 5 or 2) and r.seq-b.seq<(b.late and (shared and 70 or 48) or shared and 36 or self.mate and 17 or 9) then
          local q=pick(self,b,r,obs,now)
          local priority=self.mate and (d+(b.late and 3200^2 or 0)) or id
          -- A clean readback can finish one tick before the next permitted
          -- birth. Revisit a ready, recent N at the same deadline instead of
          -- waiting a full scan interval. All checks run again at that time.
          if q and now<self.nextCreate then
            if shared and not b.late and now-b.at<.9 and obs.clean and obs.unknown==0
                and obs.groups==1 and obs.active<=115 then
              self.nextScan=math.min(self.nextScan,self.nextCreate)
            end
          elseif q and (not chosen or priority<score or (priority==score and id<chosen)) then
            chosen,score,pointToUse=id,priority,q
          end
        end
      end
    end
  end
  if not chosen then return end
  local id,b,p=chosen,self.births[chosen],pointToUse
  local r=self.remote[id]
  local linked={}
  for other,link in pairs(self.links) do
    if other~=id and verified(self,link.slot,link.stamp) then linked[link.slot]=link.stamp end
  end
  local permit=self.mate and {bound=linked,first=not self.host and shared and not self.mate.blockContact
      and self.mate.actor and self.mate.owner and self.mate.reported~=nil} or nil
  -- A verified, paused guest spawner leaves only pre-existing or
  -- already matched neighbours. Keep the native 190 cm exclusion zone
  -- and avoid treating a different storey as the same encounter.
  local exclusion=(shared and 220 or 700)^2
  local recentRange=(shared and 290 or 1000)^2
  local reason
  if not obs.clean or obs.groups~=1 or obs.unknown~=0 or obs.active>=180 then reason="incomplete scan"
  elseif not capacity(self,now) then reason="budget"
  elseif self.a.peer and not permit then reason="no active peer"
  elseif dist(p,obs.origin)<(permit and 135 or 300)^2 or dist(p,obs.origin)>3200^2 then reason="range" end
  if not reason then
    for _,recent in pairs(self.recent) do
      if now-recent.at<2.5 and (dist(recent.p,p)<recentRange or dist(recent.p,r.p)<recentRange) then
        reason="recent natural Night";break
      end
    end
  end
  if not reason then
    for slot,q in pairs(obs.members) do
      if q.kind==NIGHT and (dist(q,p)<exclusion or dist(q,r.p)<exclusion)
          and (not linked[slot] or (not permit and dist(q,p)<=190^2)) then
        reason="conflicting local Night";break
      end
    end
  end
  if reason then
    if shared and (reason=="recent natural Night" or reason=="conflicting local Night" or reason=="budget")
        and now-b.at<(b.late and 5.2 or 2.6) then
      b.retry=now+.33
      Diag.defer(self,id,b.seq,reason)
      return
    end
    self.skipped=self.skipped+1
    status(self,id,"blocked",reason)
    return
  end
  self.spent[b.key],self.closed[id]=true,true
  self.nextCreate=now+(shared and .065 or permit and .085 or .21)
  self.calls[#self.calls+1]=now
  self.totalCalls=self.totalCalls+1
  local ok,c,why=pcall(self.v.spawnNight,self.v,p,permit)
  if not ok or not c then
    if not ok or why=="uncertain" then self.spawnFault=true end
    status(self,id,self.spawnFault and "fault" or "blocked",ok and why or "native call failed")
    return
  end
  self.reserved[c.slot]=true
  self.waiting={id=id,c=c,target=point(p),at=now}
  if c.first then self.a.log("enemy7 first Night awaiting registration id="..id) end
  self.a.log("enemy5 guest created id="..id.." initial="..tostring(c.initial).." checking next scan")
end
local function closeTwo(prev,d,key)
  if not prev then return {d=d,key=key} end
  if d<prev.d then prev.second,prev.d,prev.key=prev.d,d,key
  elseif not prev.second or d<prev.second then prev.second=d end
  return prev
end
-- Refuse ambiguous dense groups. A very small advantage in an almost
-- overlapping crowd is not sufficient evidence to bind an actor.
local function clearBest(t) return t and (not t.second or (t.second>135^2 and math.sqrt(t.second)-math.sqrt(t.d)>40)) end
local function isolated(localMap,slot,p,target,remote,id,now)
  for key,r in pairs(localMap) do
    if key~=slot and r.kind==p.kind and (dist(r,p)<135^2 or dist(r,target)<135^2) then return false end
  end
  for key,r in pairs(remote) do
    if key~=id and now-r.t<0.8 and r.p.kind==p.kind and
      (dist(r.p,p)<135^2 or dist(r.p,target)<135^2) then return false end
  end
  return true
end
-- A host death may arrive during the first four observations of a new
-- replica. No further S frames will follow D. Finish the four checks
-- from fresh engine scans, without moving, re-creating or re-matching it.
local function finishYoung(self,id,a,p,r,now,obs)
  if not a.stamp or a.stamp~=a.life or p.life~=a.life or self.stamped[id]~=a.life
      or self.reserved[a.slot]~=a.life or not self.epoch or not self.spent[self.epoch.."/"..id]
      or not self.closed[id] or not self.births[id] or self.births[id].status~="bound"
      or not a.boundAt or now<a.boundAt or now-a.boundAt>.90 or not obs.clean or obs.unknown~=0
      or p.kind~=NIGHT or (r.seen or 0)<2 or now<r.ended or now-r.ended>=.45
      or now<a.at or now-a.at>.32 or dist(p,a.prev)>145^2 or dist(p,r.p)>205^2 then return end
  if now-a.at>=.045 then
    a.count=a.count+1
    a.at,a.prev=now,point(p)
  end
  if a.count>=4 then
    self.a.log("enemy5 early death verified id="..id)
    return "ready"
  end
  self.nextScan=math.min(self.nextScan,now+.052)
  return "waiting"
end
-- Refresh only the nearest few verified tracks between full scans. Keep
-- no UE particle pointer across frames. All array accesses are checked again
-- by the adapter, including changes made by native spawn and death hooks.
function E:frame(now,world,pawn)
  local play=self.play
  local dt=now-(self.playAt or now-.016)
  self.playAt=now
  local note=self.frameNote
  if note and not note.second and not note.bad then Diag.stepFrame(self,note,now,dt) end
  -- When rendering misses the playback window, let the ordinary scan
  -- correct motion for a short period. Do not skip both paths.
  if play and dt>.085 then self.slowUntil=now+.65 end
  if not play or self.host or dt<.001 or dt>.085 or self.spawnFault or not enabled(self)
      or not flag(self.a.shared) or not self.readyAt or now-self.readyAt>.19 or now<self.readyAt
      or not self.atB or now-self.atB>3.15 or not self.stats or self.stats.unknown~=0 then return end
  local origin=self.v:frameOrigin(world,pawn)
  if not pos(origin) or not self.origin or dist(origin,self.origin)>145^2 then return end
  local mate=self.mate
  if not mate then return end
  local fresh
  for id,a in pairs(play) do
    local r=self.remote[id]
    if self.links[id]==a and r and not r.ended and r.seq==a.seq and r.motion and a.frameStep
        and self.stamped[id]==a.stamp and self.reserved[a.slot]==a.stamp
        and not self.dead[a.slot] and not self.damage[a.slot] and verified(self,a.slot,a.stamp) then
      local track=a.frameReach
      if track then
        if fresh==nil then
          local ok,m=pcall(self.a.peer,now)
          fresh=ok and type(m)=="table" and pos(m) and not m.blockContact
              and type(m.reported)=="table" and pos(m.reported)
              and m.actor==mate.actor and m.owner==mate.owner and m or false
        end
        local slice=math.min(dt,now-(track.last or a.at))
        if fresh and a.approach==track and fresh.actor==track.actor and fresh.owner==track.owner
            and self.stats.groups==1 and now>=a.at and now-a.at<.17 and slice>=.001 and Motion.age(self.motion,now,r)
            and self.v:shortfall(a.slot,a.stamp,a.prev,r.p,a.frameStep,now-a.at,slice,fresh,origin) then
          track.last,self.advanceFrames=now,self.advanceFrames+1
        end
      else
        local dest,velocity=Motion.target(self.motion,now,a.frameStep,a.prev,r,origin,mate)
        if dest and self.v:drive(a.slot,a.stamp,dest,dt,velocity,mate,origin,note and note.id==id and note) then
          self.frameMoves=self.frameMoves+1
        end
      end
    end
  end
  self.frameCount=self.frameCount+1
  self.frameCost=self.frameCost+math.max(0,self.a.now()-now)
end

-- Rebuild four fresh observations before a previously mature pair is
-- exposed to movement or contact again. During the wait neither player
-- can use the old binding to report a kill. A break restarts the count.
local function resumed(self,now,obs,b,p,wire)
  local m,q=self.mate,b.check
  if not m or not m.actor or not m.owner or m.blockContact or not pos(m.reported)
      or obs.groups~=1 or obs.unknown~=0 or not obs.origin or now<b.at or now-b.at>4
      or now<wire.t or now-wire.t>.28 or self.seq-wire.seq>1 or wire.seen<4
      or dist(wire.previous,wire.p)>260^2 or dist(p,wire.p)>=3200^2
      or dist(wire.p,obs.origin)>=3200^2 or dist(p,obs.origin)>=3200^2 then
    b.check=nil
    return false
  end
  if q and q.actor==m.actor and q.owner==m.owner and q.seq==wire.seq then return false end
  local count=1
  if q and q.actor==m.actor and q.owner==m.owner and wire.seq>q.seq and wire.seq-q.seq<=2
      and now-q.at>=.035 and now-q.at<=.40 then
    local bound=math.min(380,70+1200*(now-q.at))^2
    if dist(q.guest,p)<bound and dist(q.host,wire.p)<bound then count=q.count+1 end
  end
  b.check={actor=m.actor,owner=m.owner,at=now,seq=wire.seq,guest=point(p),host=wire.p,count=count}
  return count>=4
end
-- A distant S can be deliberately staggered every 2--4 host ticks. It
-- cannot set wire.previous. Re-establish only a suspended link to the
-- original generation. Never synthesize an adjacent trajectory sample.
local function sparseResume(self,now,obs,r,p,wire,b)
  local m,q,id=self.mate,r.sparse,r.id
  r.sparse=nil
  if id>Match.base or not b or b.seq~=r.birth or b.status~="bound"
      or b.key~=self.epoch.."/"..id or not self.spent[b.key] or not self.closed[id]
      or not r.life or self.stamped[id]~=r.life or self.history.slots[r.slot]~=r
      or self.damage[r.slot] or not flag(self.a.shared) or not m.actor or not m.owner
      or m.blockContact or type(m.reported)~="table" or not pos(m.reported) or not obs.origin or obs.groups~=1 or obs.unknown~=0
      or now<r.live or now-r.live>15 or dist(p,wire.p)>=360^2
      or math.min(dist(p,obs.origin),dist(p,m),dist(p,m.reported),
          dist(wire.p,obs.origin),dist(wire.p,m),dist(wire.p,m.reported))<1500^2 then return false end
  if q and q.seq==wire.seq then
    if q.actor==m.actor and q.owner==m.owner then r.sparse=q end
    return false
  end
  if self.seq<wire.seq or self.seq-wire.seq>2 or now-wire.t>.28 or not Motion.age(self.motion,wire.t,wire) then return false end
  local count=1
  if q and q.actor==m.actor and q.owner==m.owner and wire.seq-q.seq>=2 and wire.seq-q.seq<=4
      and now-q.at>=.08 and now-q.at<=.72 then
    local max=math.min(390,50+1200*(now-q.at))^2
    if dist(q.guest,p)<max and dist(q.host,wire.p)<max then count=q.count+1 end
  end
  r.sparse={actor=m.actor,owner=m.owner,seq=wire.seq,at=now,guest=point(p),host=wire.p,count=count}
  return count>=4
end
function E:resolve(now,obs)
  self.history:resolve(self,obs,now,function(id,r,p,wire,same,continuing,close)
    local b=self.births[id]
    if id>Match.base then
      local row=self.a.initial.rows[id-Match.base]
      if row.attempted==self.epoch and wire.seq<=row.frame then return false end
    end
    if not same and (not b or b.status or self.spent[b.key]) then return false end
    if same and b and (b.status~="bound" or b.seq~=r.birth or b.key~=self.epoch.."/"..id
        or self.stamped[id] and self.stamped[id]~=r.life) then return false end
    local count=1
    if continuing and flag(self.a.shared) then
      if self.damage[r.slot] or not resumed(self,now,obs,b,p,wire) then return false end
      b.check,count=nil,4
    elseif not close or not same and b.resumeOnly then return false end
    if not b then
      b={seq=r.birth,late=r.late,at=now,key=self.epoch.."/"..id,status="bound"}
      self.births[id]=b
    end
    self.spent[b.key],self.stamped[id],self.closed[id]=true,r.life,true
    self.links[id]={slot=r.slot,prev=point(p),at=now,boundAt=now,count=count,seq=wire.seq,stamp=r.life,life=r.life,
      sparse=not wire.previous}
    self.pending[id]=nil
    if not same then status(self,id,"bound",count==4 and "restored after four fresh pairs" or "restored from continuous observations") end
    Diag.resume(self,id,r.birth)
    if not wire.previous then self.a.log("enemy7 resumed sparse Night id="..id) end
    self.a.log("enemy6 resumed verified Night id="..id)
    return true
  end,function(id,r,p)
    self.applying=true
    local ok,removed=pcall(self.v.remove,self.v,r.slot,NIGHT,r.life)
    self.applying=false
    self.closed[id],self.remote[id],self.pending[id],self.retired[id]=true,nil,nil,now+4
    if ok and removed then
      self.removing[id]={slot=r.slot,life=r.life,at=now,recovered=true}
      self.removed=self.removed+1
      if self.a.loot then self.a.loot(p) end
    end
  end,sparseResume)
end
-- A verified contact can occur while the TCP stream pauses or in the
-- first three scans after it returns. Hold only the consumed native ticket.
-- Two fresh frames, the same stationary guest and an absent, unrecycled
-- local slot are required. T still goes through normal host adjudication.
local function hold(self,k,d,now,obs,sent)
  if not d.proof or not d.impact or d.evidence~="touch" or self.heldTouch[d.id]
      or not enabled(self) or self.spawnFault or not obs.clean or obs.groups~=1 or obs.unknown~=0
      or obs.members[k] or not obs.origin or now<d.at or now-d.at>.32
      or dist(obs.origin,d.impact)>=155^2 or size(self.heldTouch)>=12 then return end
  self.heldTouch[d.id]={at=d.at,p=d.impact,from=point(obs.origin),slot=k,start=self.seq,birth=d.proof}
  if sent then self.heldTouch[d.id].sent=now
  else self.a.log("enemy6 holding verified contact id="..d.id) end
  return true
end
local function deliver(self,now,obs)
  for id,d in pairs(self.heldTouch) do
    local r=self.remote[id]
    local cancel=not obs.clean or obs.groups~=1 or obs.unknown~=0 or not enabled(self)
        or now<d.at or now-d.at>4.2 or self.spawnFault or not obs.origin or dist(d.from,obs.origin)>=95^2
        or obs.members[d.slot] or self.links[id] or self.removing[id] or self.retired[id]
        or r and (r.ended or r.p.kind~=NIGHT)
    -- Reverse stall: a T sent while the guest's output is blocked
    -- expires at the host. Only retry while new host positions still
    -- put this ID here. Never resend damage, a K or a motion sample.
    if not cancel and (not d.sent or now-d.sent>=.62)
        and self.mate and dist(self.mate,obs.origin)>360^2 and dist(self.mate,d.p)>265^2
        and self.stats and self.stats.groups==1 and self.stats.unknown==0
        and r and r.previous and r.seq>d.start+1 and self.seq-r.seq<=1 and now>=r.t and now-r.t<.27
        and dist(r.p,r.previous)<155^2 and dist(r.p,obs.origin)<185^2 and dist(r.p,d.p)<185^2 then
      self:emit("T",{id=id,p=d.p})
      self.a.send("j","R",self.epoch,self.seq,id,d.birth,"reported")
      if not d.sent then
        self.a.log("enemy6 submitted held contact id="..id)
      else
        self.a.log("enemy6 rechecked live contact id="..id)
      end
      d.sent=now
    elseif cancel or (d.sent and not r and now-d.sent>1.4) then
      self.heldTouch[id]=nil
      if not d.sent then self.a.log("enemy6 dropped held contact id="..id) end
    end
  end
end
-- Preserve the nearest players' tracks first. Among the remaining slots
-- allow up to four sustained, unobstructed returns. Never exceed 16.
local function frameSlots(self,now,obs,rows)
  if not self.a.playback or not obs.clean or not self.v.frameOrigin or not self.mate or not flag(self.a.shared)
      or self.slowUntil and now<self.slowUntil then return end
  local budget,eligible={},{}
  for id,a in pairs(self.links) do
    local r=self.remote[id]
    if a.stamp and r and r.motion and not r.ended and not self.damage[a.slot] and Motion.age(self.motion,now,r) then
      eligible[a.slot]={link=a,r=r}
    end
  end
  local free,returns=16,0
  for priority=1,3 do
    local radius=priority==1 and 650 or priority==2 and 3200 or 1350
    for _,row in ipairs(rows) do
      if free==0 or row.d>radius^2 or priority==2 and returns==4 then break end
      local k=row.slot
      local e=eligible[k]
      local a=e and e.link
      if a and not budget[k] and (priority~=2 or self.v.shortfall and self.a.peer
          and a.approach and a.approach.count>=2 and dist(row.p,e.r.p)>600^2) then
        budget[k]=priority==2 and "return" or true
        free=free-1
        if priority==2 then returns=returns+1 end
      end
    end
  end
  return budget
end
-- A newly verified replica can start falling a fraction of a second after
-- its host. At 32 m the next host sample may cover three falling frames.
-- Keep only a read-only watch on that exact birth, outside both the active
-- links and the death / contact history. Never find a substitute by range.
local function descentSafe(self,now,obs,id,q,p,r)
  local b,m,h=self.births[id],self.mate,self.history
  return q and b and q.source==b and b.seq==q.birth and b.status=="bound" and not b.late
      and self.epoch==q.epoch and b.key==self.epoch.."/"..id and self.spent[b.key] and self.closed[id]
      and h and h.peer==q.room and enabled(self) and flag(self.a.shared) and not self.spawnFault
      and m and m.actor and m.owner and m.actor==q.actor and m.owner==q.owner and not m.blockContact
      and pos(m.reported) and obs.origin and obs.clean and obs.groups==1 and obs.unknown==0
      and self.stats and self.stats.groups==1 and self.stats.unknown==0
      and self.atB and now>=self.atB and now-self.atB<=3.15
      and p and not p.born and p.kind==NIGHT and p.life==q.life and self.stamped[id]==q.life
      and self.reserved[q.slot]==q.life and not self.damage[q.slot] and not self.dead[q.slot]
      and not self.removing[id] and not self.retired[id] and verified(self,q.slot,q.life)
      and r and not r.ended and not r.notified and r.p.kind==NIGHT and r.first==q.birth
      and now>=r.t and now-r.t<=.58 and r.seq<=self.seq
      and math.max(p.z,r.p.z)<math.min(obs.origin.z,m.z,m.reported.z)-1500
end
local function watchDescent(self,now,obs,id,a,p,r,record)
  local q=a.young
  if not q or not record or id>Match.base or a.count<2 or a.count>=4 or a.life~=a.stamp
      or record.epoch~=self.epoch or record.birth~=q.birth or record.firm or record.slot~=a.slot
      or record.life~=a.stamp or self.history.slots[a.slot]~=record or now~=record.at
      or now<a.boundAt or now-a.boundAt>.90 or now<a.at or now-a.at>.58 or size(self.descents)>=4
      or not r or r.seq-a.seq<2 or r.seq-a.seq>4 or self.seq-r.seq>2
      or not p or p.z>a.prev.z+60 or dist(p,a.prev)>=620^2
      or q.host.z-r.p.z<600 or dist(q.host,r.p)>1200^2
      or p.z-r.p.z<=720 or p.z-r.p.z>1350 or (p.x-r.p.x)^2+(p.y-r.p.y)^2>=130^2
      or not Motion.age(self.motion,now,r) then return false end
  q.life,q.slot=a.life,a.slot
  if not descentSafe(self,now,obs,id,q,p,r) then return false end
  self.history:forget(record)
  q.start,q.at,q.check,q.seq,q.count=now,now,now,r.seq,0
  q.host,q.guest,q.prev=r.p,point(p),point(p)
  self.descents[id]=q
  self.a.log("enemy7 observing Night descent id="..id)
  return true
end
local function observeDescent(self,now,obs,id,q)
  local p,r=obs.members[q.slot],self.remote[id]
  local dt=now-q.check
  if now-q.start>5.2 or dt<0 or dt>.45 or not descentSafe(self,now,obs,id,q,p,r)
      or self.links[id] or self.history.ids[id] or self.history.slots[q.slot]
      or dist(p,q.prev)>math.min(620,75+3600*dt)^2
      or dist(p,r.p)>2500^2 or (p.x-r.p.x)^2+(p.y-r.p.y)^2>=800^2 then return false end
  q.check,q.prev=now,point(p)
  if r.seq==q.seq then return true end
  local step=now-q.at
  if r.seq<q.seq or r.seq-q.seq>4 or self.seq-r.seq>2 or step<.035 or step>.65
      or dist(q.host,r.p)>1000^2 or not Motion.age(self.motion,now,r) then return false end
  local cap=math.min(390,50+1200*step)^2
  if dist(p,r.p)<360^2 and dist(q.host,r.p)<cap and dist(q.guest,p)<cap then
    q.count=q.count+1
  else q.count=0 end
  q.host,q.guest,q.at,q.seq=r.p,point(p),now,r.seq
  if q.count<4 then return true end
  -- Restart maturity at one. Three more live observations are required
  -- before a guest report or an identity-based removal can use the link.
  self.history:bind(q.slot,q.life,id,q.epoch,now,q.birth,false)
  self.links[id]={slot=q.slot,prev=point(p),at=now,count=1,seq=r.seq,stamp=q.life,life=q.life,
      sparse=not r.previous}
  self.pending[id],self.descents[id]=nil,nil
  self.a.log("enemy7 resumed Night descent id="..id)
  return true
end
function E:follow(now,obs,rows)
  if self.frameNote then Diag.finishStep(self,now,obs) end
  local budget=frameSlots(self,now,obs,rows)
  self.play=nil
  self:prune(now)
  self:checkBirth(now,obs)
  -- KillParticle can return void. Only confirm after a fresh, clean scan
  -- observes the exact key absent. A changed occupant is never retried.
  for id,d in pairs(self.removing) do
    local p=obs.members[d.slot]
    if d.verify then
      -- The original D was too late for direct removal. Keep the receipt
      -- open for a fresh host x, without treating a disappearance as proof.
      local r,b=d.verify,self.births[id]
      local same=b and b==d.source and b.status=="bound" and b.seq==d.birth and r.birth==d.birth
          and r.epoch==self.epoch and self.history.peer==d.peer
      if now<d.at or now-d.at>1.8 or self.spawnFault or not enabled(self) or not flag(self.a.shared)
          or not same or self.history.ids[id]~=r or self.history.slots[d.slot]~=r
          or not self.mate or self.mate.actor~=d.actor or self.mate.owner~=d.owner
          or self.stamped[id]~=r.life or r.life~=d.life
          or not obs.clean or not p or p.life~=r.life or self.reserved[d.slot]~=r.life
          or self.damage[d.slot] or self.dead[d.slot] or not verified(self,d.slot,r.life) then
        self.history:forget(r)
        r.ask,r.confirm,self.removing[id]=nil,nil,nil
        if same then status(self,id,"lost","sparse death unconfirmed") end
      end
    elseif obs.clean and now-d.at<.65 and not p then
      self.taggedKills=self.taggedKills+1
      if d.recovered then self.a.log("enemy6 recovered host death verified absent id="..id) end
      Diag.absent(self,id,d,now)
      status(self,id,"removed","confirmed absent")
      self.removing[id]=nil
    elseif not obs.clean or now-d.at>=.45 or not p or p.life~=d.life then
      status(self,id,"lost","removal unconfirmed")
      self.removing[id]=nil
    end
  end
  for id,q in pairs(self.descents) do
    if not observeDescent(self,now,obs,id,q) then
      self.descents[id]=nil
      if q.epoch==self.epoch and self.births[id]==q.source and q.source.seq==q.birth
          and q.source.status=="bound" and not self.links[id] and not self.history.ids[id]
          and not self.history.slots[q.slot] then
        status(self,id,"lost","descent unconfirmed")
      end
    end
  end
  if self.history and enabled(self) then self:resolve(now,obs) end
  for slot,entry in pairs(self.recent) do if now-entry.at>=2.5 then self.recent[slot]=nil end end
  for slot,p in pairs(obs.members) do
    if p.kind==NIGHT and p.born and not self.reserved[slot] then
      self.recent[slot]={p=point(p),at=now}
    end
  end
  for slot in pairs(self.reserved) do
    local stamp=self.reserved[slot]
    if obs.clean and (not obs.members[slot] or (stamp~=true and stamp~=obs.members[slot].life)) then
      self.reserved[slot]=nil
    end
  end
  for k,d in pairs(self.dead) do
    local r=self.remote[d.id]
    local link=self.links[d.id]
    local reported,frame=false,nil
    if link and link.slot==k and link.count>=4 and now-link.at<0.6 and r and not r.ended and now-r.t<0.65 and now-d.at<0.65
        and not obs.members[k] and obs.unknown==0 and not r.notified then
      -- For a delayed jump use the hit location recorded in the same
      -- one-use damage ticket. The host must independently verify its target.
      local impact=d.impact
      local precise=impact and obs.clean and obs.origin and link.life==link.stamp
          and now-d.at<.32 and now-r.t<.32 and dist(obs.origin,impact)<155^2
          and dist(link.prev,impact)<165^2 and dist(r.p,impact)<415^2
      if d.evidence=="touch" and link.stamp and link.stamp==self.stamped[d.id] and enabled(self)
          and r.p.kind==NIGHT and (precise or dist(link.prev,r.p)<180^2) and now-link.at<.4 then
        reported=true
        self:emit("T",{id=d.id,p=precise and impact or link.prev})
        self.a.log("enemy5 guest contact death id="..d.id)
      elseif d.evidence=="player" and r.p.kind==NIGHT and r.seq and r.seq<=self.seq and self.seq-r.seq<=4
          and dist(link.prev,r.p)<200^2
          and now-link.at<0.45 and ((obs.clean and link.stamp and link.life==link.stamp and link.stamp==self.stamped[d.id]
              and enabled(self) and self.births[d.id] and self.births[d.id].status=="bound")
            or (not self.a.peer and not enabled(self) and not link.stamp and isolated(obs.members,k,link.prev,r.p,self.remote,d.id,now))) then
        reported=true
        -- A large swarm is staggered. The latest global counter can refer
        -- to a different particle or a later, partially received batch.
        frame=r.seq
        self:emit("K",{id=d.id,p=link.prev,frame=frame})
        self.a.log("enemy3 attributed Night claim id="..d.id)
      else
        self.a.send("j","G",self.epoch,self.seq,d.id,r.p.kind,(d.evidence=="player" or d.evidence=="touch") and "event" or d.evidence,d.hit and "1" or "0")
        if r.p.kind==NIGHT then Diag.notice(self,d.id,self.births[d.id] and self.births[d.id].seq,d.evidence,d.hit) end
      end
      self.a.log("enemy3 guest native death id="..d.id.." type="..r.p.kind.." via="..d.evidence)
    end
    local held=not (r and r.ended) and hold(self,k,d,now,obs,reported)
    -- Even if a just retired slot is already reused by the same template,
    -- never forward an old host removal to the new occupant.
    if link and link.slot==k then
      self.links[d.id],self.pending[d.id]=nil,nil
      if link.stamp and (reported or not held) then status(self,d.id,reported and "reported" or "lost","local death via="..d.evidence,frame) end
      if r then r.notified=true end
    end
  end
  self.dead={}
  deliver(self,now,obs)
  local localMap,taken,choices,back,nextP={},{},{},{},{}
  for i=1,math.min(#rows,LIMIT+32) do local r=rows[i];localMap[r.slot]=r.p end
  for id,a in pairs(self.links) do
    local r,p=self.remote[id],localMap[a.slot]
    -- A replica spawned by us for exactly this still live birth has a
    -- local lifetime token, unlike a naturally paired neighbour. Preserve
    -- that identity through spatial drift without warping it to the host.
    local exact=a.stamp and a.life==a.stamp and self.stamped[id]==a.stamp
        and self.reserved[a.slot]==a.stamp and self.births[id] and self.births[id].status=="bound"
        and p and p.life==a.stamp and p.kind==NIGHT and obs.clean and a.count>=4
    if not r or not p or p.kind~=r.p.kind or now-r.t>0.7 or now-a.at>0.65
        or (a.life and a.life~=p.life)
        or (a.stamp and not verified(self,a.slot,a.stamp))
        or (not exact and dist(p,r.p)>720^2) or dist(p,a.prev)>620^2 then
      self.links[id]=nil
      if a.stamp then
        local why=not r and "expired" or not p and "not local" or p.kind~=r.p.kind and "type"
          or now-r.t>.7 and "late host" or now-a.at>.65 and "late scan" or a.life~=p.life and "reused"
          or not verified(self,a.slot,a.stamp) and "uncertain" or dist(p,r.p)>720^2 and "separation" or "local jump"
        if why=="separation" and p and r and self.separationNotes<8 then
          self.separationNotes=self.separationNotes+1
          self.a.log(("enemy5 separation id=%d delta=%.0f,%.0f,%.0f cm"):format(id,p.x-r.p.x,p.y-r.p.y,p.z-r.p.z))
        end
        local remembered=self.history and self.history.ids[id]
        if why=="separation" and watchDescent(self,now,obs,id,a,p,r,remembered) then
          taken[a.slot]=true
        elseif remembered and remembered.life==a.stamp and (why=="expired" or why=="late host" or why=="late scan") then
          self.a.log("enemy6 suspended Night id="..id)
          Diag.pause(self,id,remembered.birth,why)
        else
          status(self,id,"lost",why)
        end
      end
    else
      taken[a.slot]=true
      local early=r.ended and a.count<4 and finishYoung(self,id,a,p,r,now,obs)
      if r.ended and early~="waiting" then
        -- D is explicit. Only the same continuously verified replica may
        -- be retired by identity. Natural pairs still require proximity.
        if a.count>=4 and now-r.ended<0.45 and (exact or early=="ready" or (not a.stamp and dist(p,r.p)<200^2)) and obs.unknown==0
            and now-a.at<0.4 and dist(p,a.prev)<250^2
            and (a.stamp or isolated(obs.members,a.slot,p,r.p,self.remote,id,now)) then
          self.applying=true
          local ok,removed=pcall(self.v.remove,self.v,a.slot,p.kind,a.stamp)
          self.applying=false
          if ok and removed then
            self.removed=self.removed+1
            if a.stamp then
              self.removing[id]={slot=a.slot,life=a.stamp,at=now}
              if exact and dist(p,r.p)>=200^2 then self.a.log("enemy5 stamped retirement id="..id) end
            end
            if self.a.loot then self.a.loot(p) end
          end
        end
        if exact and a.sparse and self.mate and self.history.peer and now-a.at>=.4 and now-r.ended>=0 and now-r.ended<.25
            and r.seq>a.seq and r.seq-a.seq<=4 and not self.damage[a.slot] and dist(p,a.prev)<250^2 then
          local record=self.history.ids[id]
          if record and record.life==a.stamp and record.firm==self.epoch and record.slot==a.slot
              and record.epoch==self.epoch and record.birth==self.births[id].seq then
            record.ask,record.confirm=nil,nil
            self.removing[id]={slot=a.slot,life=a.stamp,at=now,verify=record,peer=self.history.peer,
              actor=self.mate.actor,owner=self.mate.owner,birth=record.birth,source=self.births[id]}
            self.a.log("enemy7 seeking sparse death receipt id="..id)
          end
        end
        if a.stamp and not self.removing[id] then status(self,id,"lost","death guard") end
        self.links[id],self.remote[id],self.retired[id]=nil,nil,now+4
      elseif not r.ended and r.seq>a.seq then
        local step=now-a.at
        if a.stamp and a.count>=3 then
          local d=math.sqrt(dist(p,r.p))
          sampleError(self.residual,d)
          local close=obs.origin and (dist(p,obs.origin)<1000^2 or dist(r.p,obs.origin)<1000^2)
               or self.mate and (dist(p,self.mate)<1000^2 or dist(r.p,self.mate)<1000^2)
          sampleError(close and self.closeError or self.farError,d)
        end
        local dest,velocity
        if exact and r.motion and r.seq==a.seq+1 and not self.spawnFault and self.v.drive
            and self.stats and self.stats.groups==1 and self.stats.unknown==0 and flag(self.a.shared) then
          dest,velocity=Motion.target(self.motion,now,step,p,r,obs.origin,self.mate)
        end
        local gap=dist(p,r.p)
        if exact and gap>720^2 and not a.drift then
          a.drift=now
          self.a.log(("enemy5 large drift id=%d gap=%.0fcm height=%.0fcm"):format(id,math.sqrt(gap),math.abs(p.z-r.p.z)))
        elseif a.drift and gap<180^2 then
          -- Count recovery even when close playback takes over immediately.
          self.a.log(("enemy5 drift recovered id=%d delay=%.2f"):format(id,now-a.drift))
          a.drift=nil
        end
        local catching,steering
        local movedBefore=self.moved
        if exact and gap>600^2 then catching=approach(self,now,obs,a,p,r,step,gap)
        else a.approach=nil end
        a.at,a.prev,a.count,a.seq=now,point(p),a.count+1,r.seq
        if a.young then
          if a.count>=4 then a.young=nil else a.young.host=r.p end
        end
        local x,y,z=r.p.x,r.p.y,r.p.z
        if a.stamp and r.previous and step<.4 and dist(r.previous,r.p)<145^2 then
          -- Predict less than one update. Discard speed on gaps or jumps.
          x,y,z=x+.65*(x-r.previous.x),y+.65*(y-r.previous.y),z+.65*(z-r.previous.z)
        end
        a.frameStep,a.frameReach=nil,nil
        -- A verified Night can stall just beyond the playback boundary
        -- after the player moves away. During that short return approach
        -- use the usual velocity update instead of a sleeping frame.
        if exact and obs.origin and dist(p,obs.origin)<195^2 then a.recentClose=now end
        local returning=dest and a.recentClose and now>=a.recentClose and now-a.recentClose<2.4
            and dist(p,obs.origin)<430^2 and dist(dest,obs.origin)<430^2
        if dest and budget and budget[a.slot]==true and not self.damage[a.slot] and not returning then
          a.frameStep=step
        elseif dest then
          if self.v:drive(a.slot,a.stamp,dest,step,velocity,self.mate) then
            self.moved,self.driven=self.moved+1,self.driven+1
          end
        elseif catching then
          self.moved,self.approaches=self.moved+1,self.approaches+1
          if budget and budget[a.slot]=="return" then
            a.approach.last=now
            a.frameStep,a.frameReach=step,a.approach
          end
        elseif exact and gap>720^2 then
          -- Existing velocity-only fallback for incomplete approach tracks.
          steering=steer(self,now,obs,a,p,r,gap)
          if steering and self.v:move(a.slot,p.kind,r.p.x,r.p.y,r.p.z,a.stamp,nil) then self.moved=self.moved+1 end
        else
          if gap>(a.stamp and 14^2 or 35^2) and fallbackClear(p,x,y,z,obs.origin,self.mate,a.stamp and obs.clean and now-r.t<.22)
              and self.v:move(a.slot,p.kind,x,y,z,a.stamp,step) then self.moved=self.moved+1 end
        end
        if exact and gap>720^2 and obs.origin and dist(r.p,obs.origin)<=1000^2 then
          Diag.offset(self,now,id,catching and 1 or self.moved>movedBefore and 2 or steering and 3 or 4)
        end
      end
    end
  end
  if budget then
    for id,a in pairs(self.links) do
      if budget[a.slot] and a.frameStep and a.stamp and now-a.at<.18
          and (a.frameReach and budget[a.slot]=="return" or not a.frameReach and budget[a.slot]==true) then
        self.play=self.play or {}
        self.play[id]=a
      end
    end
  end
  if not self.play then self.playAt=nil end
  -- Require a mutual nearest neighbour of the same template, unambiguous on
  -- both sides and stable over two distinct host frames. No slot sharing.
  for id,r in pairs(self.remote) do
    if id<=Match.base and not self.closed[id] and not self.links[id] and not (self.history and self.history.ids[id])
       and not (self.births[id] and self.births[id].resume) and not r.ended and not r.notified and now-r.t<0.5
       and not (self.spawnFault and r.p.kind==NIGHT) then
      for k,p in pairs(localMap) do
        if not self.reserved[k] and not taken[k] and r.p.kind==p.kind then
          local d=dist(p,r.p)
          if d<=520^2 then
            choices[id]=closeTwo(choices[id],d,k);back[k]=closeTwo(back[k],d,id)
          end
        end
      end
    end
  end
  for id,b in pairs(choices) do
    local k=b.key
    if b.d<=350^2 and clearBest(b) and clearBest(back[k]) and back[k].key==id then
      local last,r=self.pending[id],self.remote[id]
      if last and last.slot==k and r.seq>last.seq and now-last.at<0.6 and last.life==localMap[k].life then
        self.links[id]={slot=k,prev=point(localMap[k]),at=now,count=2,seq=r.seq,life=localMap[k].life}
      else nextP[id]={slot=k,at=now,seq=r.seq,life=localMap[k].life} end
    end
  end
  self.pending=nextP
  if self.epoch and now>=self.beat and now-self.atB<5 then
    self.beat=now+5
    self.a.send("j","A",self.epoch,self.seq,obs.active,size(self.links),size(self.remote),self.moved,self.removed)
  end
  self:tryBirth(now,obs)
end
-- The host attractor may drop a key for a frame as a particle jumps.
-- A guest report alone must never decide a death. Wait for the same local
-- life to acquire the guest again, close to the actual contact, or expire.
local CONTACT_LIMIT=4.15
local function confirmContact(self,now,obs,slot,a,q,p)
  if not q.touch then return true end
  if not obs.clean or not self.mate or not a.life or a.reply~="bound"
      or dist(self.mate,p)>220^2 or dist(self.mate,q.p)>265^2 or not verified(self,slot,a.life) then return false end
  local elapsed=now-q.t
  -- A delayed confirmation needs continuous close observations on both
  -- sides and the exact guest attractor. Do not use history near the host.
  if elapsed>CONTACT_LIMIT or (q.last and now-q.last>.38) then return false end
  if elapsed>.60 and (not obs.origin or dist(obs.origin,p)<235^2
      or dist(self.mate,p)>185^2 or dist(self.mate,q.p)>210^2) then return false end
  if elapsed<=.60 and a.contact and now>=a.contact and now-a.contact<.7 then return true end
  local ok,seen=pcall(self.a.target,now,p)
  if not ok then return false end
  if seen then
    a.contact=now
    if elapsed>.60 then
      self.a.log(("enemy5 delayed contact id=%d confirmed in %.2fs"):format(a.id,elapsed))
    end
    return true
  end
  q.last=now
  self.claims[a.id]=q
  return false
end
local function recheck(self,now,obs,slot,a,q,p)
  if not obs.clean or not q.before or not q.received or a.reply~="bound"
      or not verified(self,slot,a.life) or not Match.ready(self,a.id,now) then return false end
  local ok,on=pcall(Recheck.check,self.a,a,q,p,self.mate,obs,slot,now)
  if not ok then return false end
  if on==nil then
    if not q.waiting then self.a.log("enemy6 awaiting fresh target id="..a.id) end
    q.waiting=true
    self.claims[a.id]=q
    return false
  end
  if on then self.a.log("enemy6 target reacquired id="..a.id) end
  return on
end
local function checkClaim(self,now,obs,slot,a,q,p)
  if not q.touch and q.requireReceipt then
    if not obs.clean or not enabled(self) or a.reply~="bound" or a.birth~=q.birth or not verified(self,slot,a.life)
        or q.actor and (not Claim.current(a,q.seq,q.p,now,self.mate)
          or self.mate.actor~=q.actor or self.mate.owner~=q.owner) then Diag.reason(q,11);return false end
    if not q.received then
      if now-q.t<.30 and not q.notice.done then self.claims[a.id]=q end
      Diag.reason(q,12);return false
    end
    if (q.needFrame or dist(q.p,p)>=220^2) and q.pass and now-q.t<.27
        and Claim.pass(self,a,q.seq,q.p,now,self.mate,p,obs.origin) then
      q.frame,q.passed=q.seq,true
      return true
    end
  end
  -- A late P cannot reuse a pre-movement hit, even through a cached
  -- contact or a rebound. A deferred request cannot switch paths.
  if q.touch then
    if not self.mate then Diag.reason(q,13);return false end
    local m=self.mate
    if q.requireReceipt then
      if not obs.clean or q.actor~=m.actor or q.owner~=m.owner or q.birth~=a.birth or q.blocked then Diag.reason(q,13);return false end
      -- A player starting to walk can lose the stationary epoch. Compare
      -- the raw position rather than an avatar still halfway to a new P.
      if q.poseEpoch and not m.poseEpoch and (not q.foot or not m.reported or dist(q.foot,m.reported)>=95^2) then Diag.reason(q,14);return false end
      if not q.received then
        -- An incomplete contact can wait for its receipt without spending
        -- the old target evidence or accepting a later change of pose.
        if now-q.t<.30 and not m.blockContact and m.poseEpoch==q.poseEpoch then self.claims[a.id]=q end
        Diag.reason(q,12);return false
      end
    end
    if q.waiting or m.blockContact or q.poseEpoch and m.poseEpoch and q.poseEpoch~=m.poseEpoch then
      Diag.reason(q,15)
      return recheck(self,now,obs,slot,a,q,p)
    end
    if q.requireReceipt then
      -- false is an observed release during a jump. nil means a competing
      -- target or an unreadable list. Neither an old lock nor a rebound can
      -- overrule a conflict in the current scan.
      local ok,selected=pcall(self.a.assignment,now,p)
      if not ok or type(selected)~="boolean" then Diag.reason(q,16);return false end
    end
  end
  Diag.reason(q,17)
  return (not q.needFrame and dist(q.p,p)<220^2 and confirmContact(self,now,obs,slot,a,q,p))
    or (q.frame and obs.clean and now-q.t<.27 and verified(self,slot,a.life)
      and fromFrame(self,a,q.frame,q.p,now,p,obs.origin,true))
    or (q.touch and now-q.t<.30 and obs.clean and self.a.target and self.a.contact
      and rebound(self,now,a,q.p,p,obs.origin) and verified(self,slot,a.life))
end
function E:applyClaims(now,obs)
  local work=self.claims
  self.claims={}
  if not next(work) then return end
  if obs.unknown~=0 then Diag.incomplete(self,work,now);self.a.log("enemy5 skipped claims: incomplete scan");return end
  for slot,a in pairs(self.localIds) do
    local q,p=work[a.id],obs.members[slot]
    if q and not a.claimed and not self.dead[slot] and now>=q.t and now-q.t<(q.touch and CONTACT_LIMIT or .45) and q.life==a.life and now-a.t<0.55 and a.seen>=4
        and p and p.kind=="DA_SwarmTemplate_Night" and dist(a.p,p)<225^2
        and dist(obs.origin,p)<RADIUS^2 and (not a.life or a.life==p.life)
        and checkClaim(self,now,obs,slot,a,q,p)
        and ((a.reply=="bound" and verified(self,slot,a.life) and Match.ready(self,a.id,now)
              and (a.id<=Match.base or Match.id(self,slot,p)==a.id))
          or (a.id<=Match.base and isolated(obs.members,slot,p,q.p,{},a.id,now))) then
      self.claims[a.id]=nil
      a.claimed=true
      self.applying=true
      local ok,removed=pcall(self.v.remove,self.v,slot,p.kind,a.reply=="bound" and a.life or nil)
      self.applying=false
      Diag.reason(q,18)
      if ok and removed then
        self.accepted=self.accepted+1
        Diag.claim(self,a.id,q.touch and "T" or "K",4,0,q.seq,now-q.t)
        self.postKill[slot]={at=now,life=p.life,id=a.id,kind=q.touch and "contact" or "kill"}
        if q.touch then
          if dist(q.p,p)>=220^2 or self.mate and dist(self.mate,p)>220^2 then
            self.a.log("enemy5 rebound matched id="..a.id)
          end
          self.contactKills=self.contactKills+1
          self.a.log("enemy5 accepted contact death id="..a.id)
        else
          if q.passed then
            self.a.log("enemy7 verified earlier Night pass id="..a.id.." seq="..q.frame)
          elseif q.needFrame or dist(q.p,p)>=220^2 then
            self.a.log("enemy5 guest frame matched id="..a.id.." seq="..q.frame)
          end
          self.a.log("enemy3 accepted guest Night kill id="..a.id)
        end
        if self.a.loot then self.a.loot(p) end
        -- No death echo is needed. The guest already lost this actor.
        self.localIds[slot]=nil
        obs.members[slot]=nil
        work[a.id]=nil
      end
    end
  end
  for id,q in pairs(work) do
    if not self.claims[id] then
      Diag.declined(self,id,q,now)
      self.a.log(("enemy5 unconfirmed %s id=%d age=%.2fs"):format(q.touch and "contact" or "kill",id,now-q.t))
    end
  end
end
function E:tick(now,world,pawn,primary,mobs)
  if now<self.nextScan then return end
  -- A first native spawn can return its key while the registration and
  -- active list are still queued. Preserve the single-use birth callback
  -- through that frame, even if a burst of N packets requests a scan.
  local pending=self.waiting
  if pending and pending.c.first and now>=pending.at and now-pending.at<.075 then
    self.nextScan=pending.at+.075
    return
  end
  self.nextScan=now+0.2
  self.lastMotionScan=now
  local obs,err=self.v:scan(world,pawn,primary,now,self.host and self.a.motion)
  if self.match then self.a.initial:observe(obs,now) end
  if not obs or not pos(obs.origin) then
    Diag.unavailable(self,now)
    self.play,self.playAt,self.heldTouch=nil,nil,{}
    if self.history then self.history:observe(nil,now,true) end
    self.links,self.pending,self.localIds,self.dead,self.claims,self.descents,self.queuedNight={},{},{},{},{},{},{}
    if self.waiting then
      self.spawnFault=true
      status(self,self.waiting.id,"fault","scan failed after spawn")
      self.waiting=nil
    end
    self:prune(now)
    if now>=self.nextLog then self.nextLog=now+5;self.a.log("enemy3 scan unavailable "..tostring(err)) end
    return
  end
  self.origin=obs.origin
  self.readyAt=(obs.clean and enabled(self)) and now or nil
  self.mate=nil
  if self.a.peer then
    local ok,p=pcall(self.a.peer,now)
    if ok and pos(p) then self.mate=p end
  end
  if self.history then
    -- Detect an intervening binding before observe drops a mismatched
    -- record. A later empty history cannot retroactively prove continuity.
    if self.host then
      for k,q in pairs(self.queuedNight) do
        if self.history.ids[q.a.id] or self.history.slots[k] then self.queuedNight[k]=nil end
      end
    end
    self.history:observe(obs,now,true)
  end
  if self.match then self.match:tick(self,obs,now) end
  for slot in pairs(obs.confirmed or {}) do self:death(slot,"counter") end
  for slot,t in pairs(self.damage) do if now-t>0.65 or not obs.members[slot] then self.damage[slot]=nil end end
  if self.host then
    for slot,x in pairs(self.postKill) do
      local m=obs.members[slot]
      if obs.clean and not m and now-x.at<.65 then
        self.confirmed=self.confirmed+1
        Diag.claim(self,x.id,x.kind=="contact" and "T" or "K",5,0,nil,now-x.at)
        self.a.log("enemy5 verified guest "..x.kind.." id="..x.id.." absent on host")
        self.postKill[slot]=nil
      elseif not obs.clean or now-x.at>=.5 or not m or m.life~=x.life then
        Diag.claim(self,x.id,x.kind=="contact" and "T" or "K",8,19,nil,now-x.at)
        self.a.log("enemy5 host removal not verified id="..x.id)
        self.postKill[slot]=nil
      end
    end
    self:applyClaims(now,obs)
  end
  local rows,types={},{}
  for slot,p in pairs(obs.members) do
    local o=self.a.initial
    if o and o.hold and o.hold[slot] and p.kind==NIGHT then
      if not self.host then self.reserved[slot]=p.life end
    elseif name(p.kind) and pos(p) and not (p.main and mobs:reserved(p.pk,p,now)) then
      local d=dist(obs.origin,p)
      if self.mate and p.kind==NIGHT and (d<1600^2 or dist(p,self.mate)<1600^2) then self.fastUntil=now+.75 end
      if d<=RADIUS^2 then
        rows[#rows+1]={slot=slot,p=p,d=d}
        types[p.kind]=(types[p.kind] or 0)+1
      end
    end
  end
  if self.a.peer and now<self.fastUntil then self.nextScan=now+(obs.active>115 and .135 or .098) end
  table.sort(rows,function(a,b) if a.d==b.d then return tostring(a.slot)<tostring(b.slot) end;return a.d<b.d end)
  if self.host then self:publish(now,obs,rows,types) else self:follow(now,obs,rows) end
  Diag.scan(self,now,obs,rows)
  if now>=self.nextLog then
    self.nextLog=now+10
    if self.host then
      local r=self.replacements
      self.a.log(("enemy7 Night replacements seen=%d exact=%d sent=%d"):format(r.seen,r.exact,r.sent))
      local q=self.queuedCount
      self.a.log(("enemy7 Night queued seen=%d held=%d active=%d returned=%d sent=%d"):format(q.seen,q.held,q.active,q.returned,q.sent))
    end
    for id,r in pairs(self.receipts) do if now-r.at>600 or r.done then self.receipts[id]=nil end end
    if not self.host and self.a.motion and self.motion.ready then
      self.a.log(("enemy6 host trajectory drives=%d lead=%.0fms frameMoves=%d frames=%d avg=%.3fms"):format(
          self.driven,1000*self.motion.lead,self.frameMoves,self.frameCount,1000*self.frameCost/math.max(1,self.frameCount)))
      self.driven,self.frameMoves,self.frameCount,self.frameCost=0,0,0,0
    end
    if self.approaches>0 then
      self.a.log("enemy7 Night distant approach steps="..self.approaches)
      self.approaches=0
    end
    if self.advanceFrames>0 then
      self.a.log("enemy7 Night return frames="..self.advanceFrames)
      self.advanceFrames=0
    end
    local b=self.residual
    if not self.host and b.n>0 then
      self.a.log(("enemy5 guest pre-correction samples=%d mean=%.1fcm within50=%d max=%.1fcm"):format(b.n,b.total/b.n,b.near,b.max))
      for label,err in pairs({nearby=self.closeError,distant=self.farError}) do
        if err.n>0 then self.a.log(("enemy5 guest %s samples=%d mean=%.1fcm within50=%d max=%.1fcm over720=%d")
          :format(label,err.n,err.total/err.n,err.near,err.max,err.large)) end
      end
      self.residual,self.closeError,self.farError=newError(),newError(),newError()
    end
    self.a.log(string.format("enemy4 %s enabled=%s epoch=%s native=%d attempts=%d bound=%d guarded=%d boundDeaths=%d fault=%s",
      self.host and "H" or "C",tostring(enabled(self)),tostring(self.epoch),self.birthSent,self.totalCalls,
      self.newCount,self.skipped,self.taggedKills,tostring(not not self.spawnFault)))
    local t={}
    for k,v in pairs(types) do if #t<8 then t[#t+1]=k.."="..v end end
    self.a.log(string.format("enemy3 %s handlers=%d active=%d near=%d unknown=%d unloaded=%d remote=%d linked=%d moves=%d native=%d removed=%d types=%s",
      self.host and "H" or "C",obs.groups,obs.active,#rows,obs.unknown,obs.unloaded,size(self.remote),size(self.links),self.moved,self.declared,self.removed,table.concat(t,",")))
  end
end
return E


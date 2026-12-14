-- Sync Test 4: ambient swarms. "j" messages use per-session serials, never
-- engine addresses. No implicit kill on timeout, missing slot or missing peer.
-- B = host telemetry, S = host sample, D = explicit native death, A = diagnostics.
-- G = independent guest observation. K = guest's attributed Night death.
-- K cannot select a local slot. Only an existing unambiguous, nearby
-- match is eligible. Check again from fresh engine data on the next tick.
-- N epoch seq id birthSeq: repeated for 8 updates after a verified native
-- birth only. R epoch seq id birthSeq status: bounded guest readback.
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
  if self.waiting then self.spawnFault=true end
  self.waiting,self.firstSeq,self.nextCreate=nil,nil,0
  self.births,self.stamped,self.closed,self.receipts,self.recent,self.removing={},{},{},{},{},{}
  self.newCount,self.taggedKills,self.birthSent,self.skipped=0,0,0,0
  self.lastReady=nil
  serial=serial+1
  self.host=host
  self.epoch=host and (tostring(os.time()).."-"..serial) or nil
  self.seq,self.nextId,self.beat,self.nextScan,self.nextLog,self.lastB=0,0,0,0,0,0
  self.localIds,self.remote,self.links,self.pending,self.dead,self.retired={},{},{},{},{},{}
  self.moved,self.removed,self.expired,self.received,self.deaths,self.declared,self.reject=0,0,0,0,0,0,0
  self.claims,self.accepted,self.bpDeaths,self.byPlayer={},0,0,0
  self.stats,self.nextPeer,self.damage,self.notices,self.applying=nil,0,{},0,false
end
function E:spawnEvent(slot)
  if self.v.spawnEvent then self.v:spawnEvent(slot) end
end
-- Hook payloads are reduced to two numbers. Never invoke engine methods on
-- particles from the callback and never transmit a key supplied by the peer.
function E:hit(slot)
  if not self.applying then self.damage[slot]=self.a.now() end
end
function E:death(slot,evidence)
  if self.applying then return end
  local sound=true
  if evidence=="player" or evidence=="event" then
    self.bpDeaths=self.bpDeaths+1
    if evidence=="player" then self.byPlayer=self.byPlayer+1 end
    if self.bpDeaths<=3 or self.bpDeaths%20==0 or evidence=="player" then
      self.a.log("enemy3 BP deaths="..self.bpDeaths.." attributed="..self.byPlayer)
    end
  end
  local now=self.a.now()
  local id
  if self.host then
    local a=self.localIds[slot]
    if a and a.life and evidence~="counter" and self.v.sameLife and not self.v:sameLife(slot,a.life,self.dead[slot]~=nil) then sound=false end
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
  if self.v.lost then self.v:lost(slot) end
  if not self.host then
    for key,link in pairs(self.pending) do
      if slot==link.slot then self.pending[key]=nil end
    end
  end
  if id and sound and (not self.dead[slot] or evidence=="player") then
    self.dead[slot]={id=id,at=now,evidence=evidence or "event",hit=self.damage[slot] and now-self.damage[slot]<0.6}
  end
end
function E:emit(op,a)
  local p=a.p
  self.a.send("j",op,self.epoch,self.seq,a.id,p.kind,string.format("%.0f",p.x),
    string.format("%.0f",p.y),string.format("%.0f",p.z))
end
function E:publish(now,obs,rows,types)
  self.seq=self.seq+1
  local alive,old={},self.localIds
  local count=math.min(#rows,LIMIT)
  if now>=self.beat then
    self.beat=now+2
    self.a.send("j","B",self.epoch,self.seq,obs.groups,obs.active,count,obs.unknown,obs.unloaded,obs.free)
  end
  for i=1,count do
    local r=rows[i]
    local a=old[r.slot]
    local replaced=a and a.life and a.life~=r.p.life
    if not a or replaced or a.p.kind~=r.p.kind or now-a.t>0.65 or dist(a.p,r.p)>1000^2 or self.dead[r.slot] then
      self.nextId=self.nextId+1
      a={id=self.nextId,seen=0,life=r.p.life}
      if self.seq>=4 and enabled(self) and obs.clean and r.p.kind==NIGHT and r.p.born and r.p.life then
        a.birth=self.seq
        self.birthSent=self.birthSent+1
        self.a.log("enemy4 host birth epoch="..self.epoch.." id="..a.id.." seq="..self.seq)
      end
    end
    a.t,a.p,a.seen=now,point(r.p),a.seen+1
    alive[r.slot]=a
    self:emit("S",a)
    if a.birth and self.seq-a.birth<8 and not a.reply and enabled(self) then
      self.a.send("j","N",self.epoch,self.seq,a.id,a.birth)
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
  for k,d in pairs(self.dead) do
    local a=old[k]
    -- If the same slot is already occupied again, don't issue a kill.
    if a and a.id==d.id and now-d.at<0.65 and now-a.t<0.65 and not obs.members[k] and obs.unknown==0
        and dist(obs.origin,a.p)<RADIUS^2 then
      self:emit("D",a)
      self.declared=self.declared+1
      self.a.log("enemy3 host native death id="..a.id.." type="..a.p.kind.." via="..d.evidence.." damageEvent="..tostring(not not d.hit))
    end
  end
  self.dead,self.localIds={},alive
  self.stats={active=obs.active,near=count,groups=obs.groups,unknown=obs.unknown,unloaded=obs.unloaded}
end
function E:receive(f)
  if f[1]~="j" then return false end
  local op,epoch,seq=f[2],f[3],uint(f[4],2147483647)
  if not seq or seq<1 or type(epoch)~="string" or #epoch>24 or not epoch:match("^%d+%-%d+$") then return false end
  local now=self.a.now()
  if self.host then
    if op=="R" then
      local id,birth=uint(f[5],2147483647),uint(f[6],2147483647)
      local status=f[7]
      if #f~=7 or epoch~=self.epoch or seq>self.seq or self.seq-seq>24 or not id or not birth or
        not ({bound=true,blocked=true,fault=true,removed=true,lost=true})[status] then return false end
      local notice=self.receipts[id]
      if notice and notice.birth==birth and not notice.done and (status=="removed" or status=="lost") then
        notice.done=true
      else
        local found
        for _,a in pairs(self.localIds) do
          if a.id==id and a.birth==birth and not a.reply and status~="removed" and status~="lost" then
            a.reply=status;found=true
            if status=="bound" then self.receipts[id]={birth=birth,at=now} end
            break
          end
        end
        if not found then return false end
      end
      self.a.log("enemy4 guest ack epoch="..epoch.." id="..id.." birth="..birth.." status="..status)
      return true
    end
    if op=="K" then
      local id=uint(f[5],2147483647)
      local p={kind=f[6],x=coord(f[7]),y=coord(f[8]),z=coord(f[9])}
      if #f~=9 or epoch~=self.epoch or seq>self.seq or self.seq-seq>4 or not id or
          p.kind~="DA_SwarmTemplate_Night" or not pos(p) or self.claims[id] or size(self.claims)>=8 then return false end
      for _,a in pairs(self.localIds) do
        if a.id==id and not a.claimed and a.seen>=4 and now-a.t<0.55 and a.p.kind==p.kind and dist(a.p,p)<200^2 then
          self.claims[id]={t=now,p=p}
          return true
        end
      end
      return false
    end
    if op=="G" then
      local id=uint(f[5],2147483647)
      if #f~=8 or epoch~=self.epoch or seq>self.seq or self.seq-seq>8 or not id or not name(f[6])
        or not ({event=true,call=true,counter=true})[f[7]] or (f[8]~="0" and f[8]~="1") then return false end
      for _,a in pairs(self.localIds) do
        if a.id==id and a.p.kind==f[6] and not a.notice then
          a.notice=true
          self.notices=self.notices+1
          self.a.log("enemy3 guest loss while host active id="..id.." type="..a.p.kind.." via="..f[7].." damageEvent="..f[8])
          return true
        end
      end
      return false
    end
    if op~="A" or epoch~=self.epoch or #f~=9 or seq>self.seq or now<(self.nextPeer or 0) then return false end
    for i=5,9 do if not uint(f[i],999999999) then return false end end
    self.nextPeer=now+3
    self.a.log("enemy3 peer seq="..seq.." active="..f[5].." linked="..f[6].." remote="..f[7].." moved="..f[8].." removed="..f[9])
    return true
  end
  if op=="B" then
    if #f~=10 then return false end
    for i=5,10 do if not uint(f[i],10000000) then return false end end
    if tonumber(f[7])>LIMIT or tonumber(f[7])>tonumber(f[6]) then return false end
    if self.epoch~=epoch then
      if self.epochs[epoch] and (self.epoch or seq<=self.epochs[epoch]) then return false end
      self:reset(false);self.epoch=epoch
      self.firstSeq=seq
    elseif seq<=self.lastB or seq<self.seq then return false end
    self.epochs[epoch]=seq
    self.lastB,self.seq,self.atB=seq,seq,now
    self.stats={groups=tonumber(f[5]),active=tonumber(f[6]),near=tonumber(f[7]),unknown=tonumber(f[8]),unloaded=tonumber(f[9])}
    return true
  end
  if op=="N" then
    local id,birth=uint(f[5],2147483647),uint(f[6],2147483647)
    local r=id and self.remote[id]
    if epoch~=self.epoch or #f~=6 or not r or r.ended or r.p.kind~=NIGHT or seq~=r.seq
      or seq~=self.seq or not birth or birth<=self.firstSeq or birth>seq or seq-birth>=8
      or r.first<birth or r.first-birth>2 or now-r.t>.45 then return false end
    if self.births[id] then return self.births[id].seq==birth end
    local key=epoch.."/"..id
    if self.spent[key] or self.closed[id] or not enabled(self) or self.spawnFault then return true end
    if size(self.births)>=256 then return false end
    self.births[id]={seq=birth,at=now,key=key}
    return true
  end
  if epoch~=self.epoch or seq<self.seq or seq-self.lastB>64 or #f~=9 or (op~="S" and op~="D") then return false end
  local id=uint(f[5],2147483647)
  local p={kind=f[6],x=coord(f[7]),y=coord(f[8]),z=coord(f[9])}
  if not id or id==0 or not name(p.kind) or not pos(p) or self.retired[id] then return false end
  local before=self.remote[id]
  if before and (before.seq>=seq or before.p.kind~=p.kind or before.ended) then return false end
  if op=="D" then
    if not before or now-before.t>0.85 or dist(before.p,p)>125^2 then return false end
    self.seq=seq
    before.ended,before.seq=now,seq
    self.deaths=self.deaths+1
    if self.births[id] then self.closed[id]=true end
    return true
  end
  if not before and size(self.remote)>=2*LIMIT then self:prune(now);if size(self.remote)>=2*LIMIT then return false end end
  if self.spent[epoch.."/"..id] then self.closed[id]=true end
  self.seq=seq
  self.remote[id]={p=p,t=now,seq=seq,notified=before and before.notified,
    first=before and before.first or seq,seen=before and (before.seen or 0)+1 or 1,
    previous=before and seq==before.seq+1 and now-before.t<.4 and now-before.t>.05 and before.p or nil}
  self.received=self.received+1
  return true
end
function E:prune(now)
  for id,t in pairs(self.retired) do if now>t then self.retired[id]=nil end end
  for id,r in pairs(self.remote) do
    if now-r.t>1.2 or (r.ended and now-r.ended>0.5) then
      self.links[id],self.remote[id],self.pending[id]=nil,nil,nil
      self.expired=self.expired+1
    end
  end
end
local function status(self,id,code,detail)
  local b=self.births[id]
  if not b or b.status==code then return end
  b.status=code
  self.a.send("j","R",self.epoch,self.seq,id,b.seq,code)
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
  if not r or now-r.t>.45 or r.ended or dist(p,r.p)>350^2 or self.dead[c.slot] then
    self.closed[id]=true
    status(self,id,"blocked","birth overtaken by lifecycle change")
    return
  end
  self.stamped[id]=p.life
  self.links[id]={slot=c.slot,prev=point(p),at=now,count=1,seq=r.seq,stamp=p.life,life=p.life}
  self.pending[id]=nil
  self.newCount=self.newCount+1
  status(self,id,"bound","immediate="..tostring(c.initial).." verified=next-scan")
end
-- Run at the end of the tick. A native spawn may reallocate both arrays.
function E:tryBirth(now,obs)
  if not enabled(self) or self.spawnFault or self.waiting or not self.v.spawnNight then return end
  local chosen
  for id,b in pairs(self.births) do
    if not b.status and not self.spent[b.key] then
      local r=self.remote[id]
      if self.closed[id] or not r or r.ended or now-b.at>1.65 or self.links[id] or self.pending[id] then
        self.skipped=self.skipped+1
        status(self,id,"blocked","old or existing local candidate")
      elseif now>=self.nextCreate and now-b.at>=.18 and now-r.t<.35 and r.seen>=2
          and r.seq-b.seq<9 and (not chosen or id<chosen) then
        chosen=id
      end
    end
  end
  if not chosen then return end
  local id,b,p=chosen,self.births[chosen],self.remote[chosen].p
  local reason
  if not obs.clean or obs.groups~=1 or obs.unknown~=0 or obs.active>=180 then reason="incomplete scan"
  elseif self.totalCalls>=32 or size(self.reserved)>=12 then reason="budget"
  elseif dist(p,obs.origin)<300^2 or dist(p,obs.origin)>3200^2 then reason="range" end
  if not reason then
    -- A natural spawn on this peer may already have moved away by the
    -- time the host announces its counterpart. Do not mirror it a second time.
    for _,recent in pairs(self.recent) do
      if now-recent.at<2.5 and dist(recent.p,p)<1000^2 then reason="recent natural Night";break end
    end
  end
  if not reason then
    for slot,q in pairs(obs.members) do
      if q.kind==NIGHT and dist(q,p)<700^2 then
        local owned
        for other,link in pairs(self.links) do
          if other~=id and link.slot==slot and verified(self,slot,link.stamp) then owned=true;break end
        end
        if not owned or dist(q,p)<=190^2 then reason="conflicting local Night";break end
      end
    end
  end
  if reason then
    self.skipped=self.skipped+1
    status(self,id,"blocked",reason)
    return
  end
  self.spent[b.key],self.closed[id]=true,true
  self.nextCreate=now+.21
  self.totalCalls=self.totalCalls+1
  local ok,c,why=pcall(self.v.spawnNight,self.v,p)
  if not ok or not c then
    if not ok or why=="uncertain" then self.spawnFault=true end
    status(self,id,self.spawnFault and "fault" or "blocked",ok and why or "native call failed")
    return
  end
  self.reserved[c.slot]=true
  self.waiting={id=id,c=c,target=point(p),at=now}
  self.a.log("enemy4 guest created id="..id.." initial="..tostring(c.initial).." checking next scan")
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
function E:follow(now,obs,rows)
  self:prune(now)
  self:checkBirth(now,obs)
  -- KillParticle can return void. Only confirm after a fresh, clean scan
  -- observes the exact key absent. A changed occupant is never retried.
  for id,d in pairs(self.removing) do
    local p=obs.members[d.slot]
    if obs.clean and now-d.at<.65 and not p then
      self.taggedKills=self.taggedKills+1
      status(self,id,"removed","confirmed absent")
      self.removing[id]=nil
    elseif not obs.clean or now-d.at>=.45 or not p or p.life~=d.life then
      status(self,id,"lost","removal unconfirmed")
      self.removing[id]=nil
    end
  end
  for slot,entry in pairs(self.recent) do if now-entry.at>=2.5 then self.recent[slot]=nil end end
  for slot,p in pairs(obs.members) do
    if p.kind==NIGHT and p.born and not self.reserved[slot] then
      self.recent[slot]={p=point(p),at=now}
    end
  end
  for slot in pairs(self.reserved) do
    if obs.clean and not obs.members[slot] then self.reserved[slot]=nil end
  end
  for k,d in pairs(self.dead) do
    local r=self.remote[d.id]
    local link=self.links[d.id]
    if link and link.slot==k and link.count>=4 and now-link.at<0.6 and r and not r.ended and now-r.t<0.65 and now-d.at<0.65
        and not obs.members[k] and obs.unknown==0 and not r.notified then
      if d.evidence=="player" and r.p.kind=="DA_SwarmTemplate_Night" and dist(link.prev,r.p)<200^2
          and now-link.at<0.45 and ((link.stamp and link.stamp==self.stamped[d.id] and enabled(self))
            or (not link.stamp and isolated(obs.members,k,link.prev,r.p,self.remote,d.id,now))) then
        self:emit("K",{id=d.id,p=link.prev})
        self.a.log("enemy3 attributed Night claim id="..d.id)
      else
        self.a.send("j","G",self.epoch,self.seq,d.id,r.p.kind,d.evidence=="player" and "event" or d.evidence,d.hit and "1" or "0")
      end
      self.a.log("enemy3 guest native death id="..d.id.." type="..r.p.kind.." via="..d.evidence)
    end
    -- Even if a just retired slot is already reused by the same template,
    -- never forward an old host removal to the new occupant.
    if link and link.slot==k then
      self.links[d.id],self.pending[d.id]=nil,nil
      if link.stamp then status(self,d.id,"lost","local death via="..d.evidence) end
      if r then r.notified=true end
    end
  end
  self.dead={}
  local localMap,taken,choices,back,nextP={},{},{},{},{}
  for i=1,math.min(#rows,LIMIT+32) do local r=rows[i];localMap[r.slot]=r.p end
  for id,a in pairs(self.links) do
    local r,p=self.remote[id],localMap[a.slot]
    if not r or not p or p.kind~=r.p.kind or now-r.t>0.7 or now-a.at>0.65
        or (a.life and a.life~=p.life)
        or (a.stamp and not verified(self,a.slot,a.stamp))
        or dist(p,r.p)>720^2 or dist(p,a.prev)>620^2 then
      self.links[id]=nil
      if a.stamp then status(self,id,"lost","continuity or distance") end
    else
      taken[a.slot]=true
      if r.ended then
        -- Only a long-lived, nearby, continuously observed pairing can be
        -- removed. A late packet, unload or discontinuity only forgets a link.
        if a.count>=4 and now-r.ended<0.45 and dist(p,r.p)<200^2 and obs.unknown==0
            and now-a.at<0.4 and dist(p,a.prev)<250^2
            and (a.stamp or isolated(obs.members,a.slot,p,r.p,self.remote,id,now)) then
          self.applying=true
          local ok,removed=pcall(self.v.remove,self.v,a.slot,p.kind,a.stamp)
          self.applying=false
          if ok and removed then
            self.removed=self.removed+1
            if a.stamp then self.removing[id]={slot=a.slot,life=a.stamp,at=now} end
            if self.a.loot then self.a.loot(p) end
          end
        end
        if a.stamp and not self.removing[id] then status(self,id,"lost","death guard") end
        self.links[id],self.remote[id],self.retired[id]=nil,nil,now+4
      elseif r.seq>a.seq then
        local step=now-a.at
        a.at,a.prev,a.count,a.seq=now,point(p),a.count+1,r.seq
        local x,y,z=r.p.x,r.p.y,r.p.z
        if a.stamp and r.previous and step<.4 and dist(r.previous,r.p)<145^2 then
          -- Predict less than one update. Discard speed on gaps or jumps.
          x,y,z=x+.65*(x-r.previous.x),y+.65*(y-r.previous.y),z+.65*(z-r.previous.z)
        end
        if dist(p,r.p)>(a.stamp and 14^2 or 35^2) and self.v:move(a.slot,p.kind,x,y,z,a.stamp,step) then self.moved=self.moved+1 end
      end
    end
  end
  -- Require a mutual nearest neighbour of the same template, unambiguous on
  -- both sides and stable over two distinct host frames. No slot sharing.
  for id,r in pairs(self.remote) do
    if not self.closed[id] and not self.links[id] and not r.ended and not r.notified and now-r.t<0.5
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
function E:applyClaims(now,obs)
  local work=self.claims
  self.claims={}
  if obs.unknown~=0 or not next(work) then return end
  for slot,a in pairs(self.localIds) do
    local q,p=work[a.id],obs.members[slot]
    if q and not a.claimed and not self.dead[slot] and now-q.t<0.45 and now-a.t<0.55 and a.seen>=4
        and p and p.kind=="DA_SwarmTemplate_Night" and dist(a.p,p)<225^2 and dist(q.p,p)<220^2
        and dist(obs.origin,p)<RADIUS^2 and (not a.life or a.life==p.life)
        and ((a.reply=="bound" and verified(self,slot,a.life))
          or isolated(obs.members,slot,p,q.p,{},a.id,now)) then
      a.claimed=true
      self.applying=true
      local ok,removed=pcall(self.v.remove,self.v,slot,p.kind,a.reply=="bound" and a.life or nil)
      self.applying=false
      if ok and removed then
        self.accepted=self.accepted+1
        self.a.log("enemy3 accepted guest Night kill id="..a.id)
        if self.a.loot then self.a.loot(p) end
        -- No death echo is needed. The guest already lost this actor.
        self.localIds[slot]=nil
        obs.members[slot]=nil
      end
    end
  end
end
function E:tick(now,world,pawn,primary,mobs)
  if now<self.nextScan then return end
  self.nextScan=now+0.2
  local obs,err=self.v:scan(world,pawn,primary,now)
  if not obs or not pos(obs.origin) then
    self.links,self.pending,self.localIds,self.dead,self.claims={},{},{},{},{}
    if self.waiting then
      self.spawnFault=true
      status(self,self.waiting.id,"fault","scan failed after spawn")
      self.waiting=nil
    end
    self:prune(now)
    if now>=self.nextLog then self.nextLog=now+5;self.a.log("enemy3 scan unavailable "..tostring(err)) end
    return
  end
  for slot in pairs(obs.confirmed or {}) do self:death(slot,"counter") end
  for slot,t in pairs(self.damage) do if now-t>0.65 or not obs.members[slot] then self.damage[slot]=nil end end
  if self.host then self:applyClaims(now,obs) end
  local rows,types={},{}
  for slot,p in pairs(obs.members) do
    if name(p.kind) and pos(p) and not (p.main and mobs:reserved(p.pk,p,now)) then
      local d=dist(obs.origin,p)
      if d<=RADIUS^2 then
        rows[#rows+1]={slot=slot,p=p,d=d}
        types[p.kind]=(types[p.kind] or 0)+1
      end
    end
  end
  table.sort(rows,function(a,b) if a.d==b.d then return tostring(a.slot)<tostring(b.slot) end;return a.d<b.d end)
  if self.host then self:publish(now,obs,rows,types) else self:follow(now,obs,rows) end
  if now>=self.nextLog then
    self.nextLog=now+10
    for id,r in pairs(self.receipts) do if now-r.at>600 or r.done then self.receipts[id]=nil end end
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


-- A damage event can be immediately followed by a sharp player movement.
-- It is never enough to accept a hit near the old avatar. Keep one narrowly
-- attested request while the host checks for release and fresh engagement.
local R={}
local function d(a,b)
  return (a.x-b.x)^2+(a.y-b.y)^2+(a.z-b.z)^2
end
local function plausible(origin,p,q)
  local x,y=p.x-origin.x,p.y-origin.y
  local u,v=q.x-origin.x,q.y-origin.y
  local dot=x*u+y*v
  local a,b=x*x+y*y,u*u+v*v
  if dot<=0 or b<30^2 then return false end
  if a>=30^2 and 2*dot*dot>=a*b and d(p,q)<100^2 then return true end
  -- An overhead jump can put the host sample almost directly above the
  -- old pose. The guest may report the last linked position, not the hit.
  -- Keep a tighter cone and separate vertical and horizontal limits.
  return a>=18^2 and 4*dot*dot>=3*a*b and d(p,q)<135^2
      and (x-u)^2+(y-v)^2<90^2 and math.abs(p.z-q.z)<105
      and d(p,origin)<100^2 and d(q,origin)<130^2
end

-- The exceptional path has no right to resolve a crowd by proximity.
function R.clear(obs,slot,p,other,radius)
  for k,m in pairs(obs.members) do
    if k~=slot and m.kind=="DA_SwarmTemplate_Night" and
        (d(m,p)<radius^2 or other and d(m,other)<radius^2) then return false end
  end
  return true
end

-- Native orbits around the same avatar run at different phases. Avoid
-- imposing an instantaneous bearing near the feet. This alternative needs
-- a sustained lock on a *single* life and two corroborating earlier points
-- on that pass. Every tick, including the one quoted by T, must be clean.
local function crossing(w,q,index,impact,m)
  if index<5 or d(w.p,impact)>=180^2 or d(w.peer,impact)>=135^2 then return false end
  local near,adjacent=false,0
  local u,v=impact.x-w.peer.x,impact.y-w.peer.y
  for i=index,1,-1 do
    local s=q[i]
    if not s.seq or s.seq~=w.seq-(index-i) or s.actor~=m.actor or s.owner~=m.owner or s.poseEpoch~=m.poseEpoch
        or s.life~=w.life or w.at-s.at>1.25 or d(w.peer,s.peer)>=35^2
        or d(s.pos,s.peer)>=130^2 or (i<index and d(s.pos,q[i+1].pos)>=65^2) then break end
    local x,y=s.pos.x-w.peer.x,s.pos.y-w.peer.y
    if x*x+y*y<45^2 then near=true end
    -- The same life approached the reported side before passing close.
    -- Ignore a bearing with a vanishing radius at either endpoint.
    local dot,a,b=x*u+y*v,x*x+y*y,u*u+v*v
    if i<index and near and d(s.pos,impact)<110^2 and
        dot>0 and 2*dot*dot>=a*b and a>=18^2 and b>=18^2 then
      adjacent=adjacent+1
    elseif adjacent<2 then adjacent=0 end
    if adjacent>=2 and index-i>=4 and w.at-s.at>=.35 then return true end
  end
  return false
end

-- A particle can turn across the reported ray between two near-vertical
-- samples. Require an uninterrupted, isolated lock for eight observations,
-- and two consecutive directions that bracket the ray. The passage is only
-- evidence to start a recheck. No damage or death follows from it alone.
local function sweep(w,q,index,impact,m)
  if index<8 or w.at-q[index-7].at<.5 or w.at-q[index-7].at>1.25
      or d(w.peer,impact)>=125^2 then return false end
  local u,v=impact.x-w.peer.x,impact.y-w.peer.y
  local size=u*u+v*v
  if size<30^2 then return false end
  local last,turn,near
  for i=index-7,index do
    local s=q[i]
    if s.seq~=w.seq-(index-i) or s.actor~=m.actor or s.owner~=m.owner or s.poseEpoch~=m.poseEpoch
        or s.life~=w.life or d(s.peer,w.peer)>=20^2 or d(s.pos,s.peer)>=110^2
        or i<index and (q[i+1].at<=s.at or q[i+1].at-s.at>.2 or d(s.pos,q[i+1].pos)>=45^2) then return false end
    if i>=index-2 then
      local x,y=s.pos.x-w.peer.x,s.pos.y-w.peer.y
      local dot,r,side=x*u+y*v,x*x+y*y,x*v-y*u
      if r<10^2 or r>40^2 or dot<=0 or 4*dot*dot<r*size or d(s.pos,impact)>=130^2
          or (x-u)^2+(y-v)^2>=100^2 or math.abs(s.pos.z-impact.z)>=95 then return false end
      if last and side*last<0 then turn=true end
      if 16*side*side<=r*size then near=true end
      last=side
    end
  end
  return turn and near or false
end

-- Read the latest pose at T, before dispatching later P lines in this batch.
-- Require the precise frame referenced by T and the second of two native
-- target observations. A later packet cannot retroactively supply this.
function R.before(api,a,seq,impact,now,latest)
  local w=a.frames and a.frames[seq%5]
  if not api.assignment or not api.peer or not w or not w.alone or w.seq~=seq or not a.proof
      or not a.life or w.life~=a.life or now<w.at or now-w.at>.4 or not a.birth
      or a.repaired or a.missing or a.seen<6
      or d(w.peer,impact)>=145^2 then return end
  local ok,m=pcall(api.peer,now)
  if not ok or not m or m.blockContact or not m.foot or not m.actor or not m.owner
      or d(w.peer,m)>=65^2 or d(w.peer,m.foot)>=65^2 then return end
  -- There may be newer host samples in flight. A crowded frame, a
  -- change of target or a replaced peer invalidates the earlier lock.
  for n=seq,latest do
    local f=a.frames[n%5]
    if not f or f.seq~=n or not f.alone or f.life~=a.life or f.actor~=m.actor
        or f.owner~=m.owner or f.poseEpoch~=m.poseEpoch then return end
  end
  for i,x in ipairs(a.proof) do
    if x.at==w.at and x.life==a.life and x.pos==w.p and x.actor==m.actor and x.owner==m.owner and x.poseEpoch==m.poseEpoch then
      local pass=crossing(w,a.proof,i,impact,m) or sweep(w,a.proof,i,impact,m)
      -- If the quoted observation is the middle of the turn, the adjacent
      -- host observation may already be in flight. It must be in this same
      -- clean history at receipt, before any change to the guest's pose.
      local after=a.proof[i+1]
      if not pass and after and after.seq==seq+1 and seq<latest then
        local follow=a.frames[(seq+1)%5]
        pass=after.pos==follow.p and after.at==follow.at and sweep(follow,a.proof,i+1,impact,m)
      end
      if not pass and not plausible(w.peer,w.p,impact) then return end
      return {at=now,seq=seq,pose=w.peer,actor=m.actor,owner=m.owner,poseEpoch=m.poseEpoch,pass=pass}
    end
  end
end

-- Return true only after a real new target on two distinct ticks. A nil
-- result asks the caller to keep the original request until its deadline.
-- An unreadable list, a second displacement or any loss of custody ends it.
function R.check(api,a,q,p,m,obs,slot,now)
  local x,host=q.before,obs.origin
  if not x or not q.received or not m or not m.foot or not host or m.actor~=x.actor
      or m.owner~=x.owner or not a.life or a.life~=p.life or q.life~=a.life
      or now<x.at or now-x.at>(x.pass and 2.65 or 2.15) or d(host,m.foot)<=360^2 or d(host,p)<=265^2
      or d(p,m.foot)>460^2 or d(p,q.p)>450^2 or d(a.p,p)>155^2 or not R.clear(obs,slot,p,x.to or q.p,200) then return false end
  if x.poseEpoch and m.poseEpoch~=x.poseEpoch+1 then return false end
  if not x.to then
    if not m.blockContact or now-x.at>.23 or d(x.pose,m.foot)<185^2
        or d(x.pose,m.foot)>360^2 or d(p,q.p)>(x.pass and 185^2 or 155^2) or d(x.pose,m)>125^2 then return false end
    x.to=m.foot
  elseif now<=x.last or now-x.last>.28 or d(x.to,m.foot)>48^2 then return false end
  x.last=now
  local ok,selected=pcall(api.assignment,now,p)
  if not ok or type(selected)~="boolean" then return false end
  if m.blockContact then
    if x.aligned or now-x.at>.42 then return false end
    return nil
  end
  x.aligned=true
  if not x.released then
    -- Only a confirmed release earns extra time for the return flight.
    if now-x.at>1.45 then return false end
    if not selected and d(p,m)>180^2 and d(p,m.foot)>180^2 then x.released=true end
    return nil
  end
  if selected and d(p,m)<135^2 and d(p,m.foot)<135^2 and d(m,m.foot)<60^2 then
    if x.first and now-x.first>=.035 then return true end
    x.first=now
  else
    x.first=nil
  end
  return nil
end
return R

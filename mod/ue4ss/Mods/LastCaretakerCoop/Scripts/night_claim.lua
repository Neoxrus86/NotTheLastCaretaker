-- Host evidence for player-attributed Night deaths. Guest K quotes one
-- host frame, but its position is the last *local* observation of the
-- particle. A fast pass can put that observation several frames behind.
-- Never look up an ID by position or substitute a nearby particle.
local Recheck=require("night_recheck")
local C={}
local function near(a,b,r)
  return a and b and (a.x-b.x)^2+(a.y-b.y)^2+(a.z-b.z)^2<r*r
end
local function usable(m)
  return m and m.actor and m.owner and m.reported and not m.blockContact
end
local function sample(a,n)
  local f=a.trace and a.trace[n%10]
  if f and f.n==n and f.life==a.life and f.birth==a.birth then return f end
end
-- Ten entries cover the five preceding samples, the quoted sample and
-- up to four in-flight updates. All positions are immutable Lua copies.
function C.record(e,a,obs,slot,now)
  local m=e.mate
  if not usable(m) or not obs.clean or obs.groups~=1 or obs.unknown~=0 or not obs.origin
      or not a.life or not a.birth or a.reply~="bound" then
    a.trace=nil
    return
  end
  local prev=sample(a,e.seq-1)
  if not prev or now<=prev.t or now-prev.t>.28 or prev.actor~=m.actor or prev.owner~=m.owner
      or not near(prev.p,a.p,155) or not near(prev.peer,m.reported,135) then
    a.trace={}
  end
  local close=near(m.reported,a.p,550) and not near(obs.origin,a.p,265) and not near(obs.origin,m,360)
  a.trace[e.seq%10]={n=e.seq,t=now,life=a.life,birth=a.birth,p=a.p,actor=m.actor,owner=m.owner,
    peer={x=m.reported.x,y=m.reported.y,z=m.reported.z},close=close,alone=close and Recheck.clear(obs,slot,a.p,nil,135)}
end
function C.current(a,seq,impact,now,m)
  local f=sample(a,seq)
  return usable(m) and f and now>=f.t and now-f.t<.50 and f.actor==m.actor and f.owner==m.owner
      and near(f.peer,m.reported,185) and near(impact,f.p,200)
end
-- The impact has to lie *between* two separated, isolated observations.
-- A stationary cluster, a ray past the endpoint, or the nearest particle
-- in a later crowd cannot establish this history.
local function crossed(a,b,p)
  local x,y,z=b.x-a.x,b.y-a.y,b.z-a.z
  local l=x*x+y*y+z*z
  if l<20^2 or l>130^2 or not near(a,p,105) or not near(b,p,105) then return false end
  local u,v,w=p.x-a.x,p.y-a.y,p.z-a.z
  local t=(u*x+v*y+w*z)/l
  return t>=0 and t<=1 and (u-t*x)^2+(v-t*y)^2+(w-t*z)^2<25^2
end
-- Invoked at reception and again on the fresh host scan. The caller
-- separately checks the single-use receipt, current slot and lifetime.
function C.pass(e,a,seq,impact,now,m,p,home)
  if a.repaired or a.seen<10 or not C.current(a,seq,impact,now,m)
      or not home or near(home,m,360) or near(home,p,265) or near(home,impact,265)
      or not near(m.reported,impact,400) or not near(m,impact,400)
      or not near(p,impact,325) or not near(p,a.p,155) then return false end
  local after
  for n=e.seq,seq-5,-1 do
    local f=sample(a,n)
    if not f or not f.close or now<f.t or now-f.t>.9 or not near(f.peer,m.reported,95) then return false end
    if n<=seq-2 and f.alone and after.alone and after.t-f.t>=.035
        and crossed(f.p,after.p,impact) then return true end
    after=f
  end
  return false
end
return C

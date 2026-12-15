-- Night trajectory samples, in cm and cm/s. The host uses its own simulation.
-- No slot, memory address, machine clock or guest-computed vector goes upstream.
local M = {}
local function valid(v)
  return type(v)=="table" and type(v.x)=="number" and type(v.y)=="number"
    and type(v.z)=="number" and v.x*v.x+v.y*v.y+v.z*v.z<=1200^2
end
local function length2(a,b)
  return (a.x-b.x)^2+(a.y-b.y)^2+(a.z-b.z)^2
end
-- Closest point on the segment, including both endpoints.
local function clear(a,b,p,radius)
  if not p then return false end
  local x,y,z=b.x-a.x,b.y-a.y,b.z-a.z
  local u,v,w=p.x-a.x,p.y-a.y,p.z-a.z
  local d=x*x+y*y+z*z
  local f=d>0 and math.max(0,math.min(1,(x*u+y*v+z*w)/d)) or 0
  return (u-f*x)^2+(v-f*y)^2+(w-f*z)^2>radius^2
end

-- Guard one initial handover in open water. The guest has never
-- approached this swimmer, and the entire segment clears both players.
function M.arrival(l,dest,v,origin,mate)
  if not (valid(v) and l and dest and origin and mate) then return false end
  local gap=length2(l,dest)
  return gap>5600^2 and gap<21000^2 and length2(mate,origin)<800^2
      and l.z<0 and l.z> -950 and dest.z< -5 and dest.z> -950
      and length2(l,origin)>8000^2 and length2(l,mate)>8000^2
      and length2(dest,origin)<2300^2 and length2(dest,mate)<2300^2
      and clear(l,dest,origin,1000) and clear(l,dest,mate,1000)
end

-- B -> Y -> Z measures round trip once per heartbeat. Times attached to S
-- count milliseconds since B on the host; no synchronized wall clocks needed.
function M.beat(s,seq,now)
  s.seq,s.start,s.answered=seq,now,false
end
function M.echo(s,seq,now)
  if seq~=s.seq or s.answered or now<s.start or now-s.start>.8 then return end
  s.answered=true
  local dt=now-s.start
  if dt>.46 then return end
  s.ready=now
  return math.floor(dt*1000+.5)
end
function M.reply(s,seq,now,ms)
  if seq~=s.seq or s.answered or not ms or ms>460 or ms<0 or now<s.start or now-s.start>.46 then return false end
  s.answered=true
  local rtt=now-s.start
  if math.abs(ms/1000-rtt)>.15 then s.ready=nil;return false end
  local one=(ms/1000+rtt)/4
  s.lead=s.lead and (.55*s.lead+.45*one) or one
  s.ready=now
  return true
end
function M.encode(s,now,v)
  if not valid(v) or not s.ready or now<s.ready or now-s.ready>3.2
      or now<s.start or now-s.start>2.9 then return end
  local x,y,z=math.floor(v.x+.5),math.floor(v.y+.5),math.floor(v.z+.5)
  if x*x+y*y+z*z>1200^2 then return end
  return math.floor((now-s.start)*1000+.5),x,y,z
end
function M.decode(s,now,ms,v)
  if not valid(v) or not ms or ms<0 or ms>2900 or not s.start or now<s.start then return end
  return {v=v,base=s.start,ms=ms}
end
function M.age(s,now,r)
  local f=r.motion
  if not f or not s.ready or not s.lead or now<s.ready or now-s.ready>3.2
      or now<r.t or now-r.t>.17 or not valid(f.v) then return end
  local age=now-f.base-f.ms*.001+s.lead
  if age>=-.04 and age<=.24 then return age end
end

-- Derive a short, bounded projection from the host sample. Never drive a
-- particle through either player's capsule, across a discontinuity or on
-- the strength of a template/proximity match. Keep native close combat.
function M.target(s,now,dt,localPos,r,origin,mate)
  local f,prior=r.motion,r.previous
  if not prior or not origin or not mate or dt<.035 or dt>.31 then return end
  local age=M.age(s,now,r)
  if not age then return end
  local p,v=r.p,f.v
  if length2(prior,p)>155^2 or length2(localPos,p)>520^2 or math.abs(localPos.z-p.z)>148
      or length2(p,origin)>2400^2 then return end
  local t=math.min(.11,math.max(0,age))
  local dx,dy,dz=p.x-prior.x,p.y-prior.y,p.z-prior.z
  if dx*v.x+dy*v.y<0 then t=t*.3 end
  local speed=math.sqrt(v.x*v.x+v.y*v.y)
  if speed*t>46 then t=46/speed end
  local height=dz*v.z>=0 and math.max(-14,math.min(14,math.min(t,.055)*v.z)) or 0
  local dest={x=p.x+t*v.x,y=p.y+t*v.y,z=p.z+height}
  if not clear(localPos,dest,origin,232) or not clear(localPos,dest,mate,192)
      or length2(origin,p)<225^2 or length2(mate,p)<185^2 then return end
  return dest,v
end

-- Velocity alone can be cancelled by the native collision response on a
-- ledge. Only a distant, continuously observed pair can take these small
-- steps. Check the entire route against both the displayed and raw peer.
function M.corridor(p,dest,origin,mate)
  if not origin or not mate or mate.blockContact or not mate.reported then return false end
  local d=length2(p,dest)
  return d>600^2 and d<6400^2 and clear(p,dest,origin,650)
      and clear(p,dest,mate,650) and clear(p,dest,mate.reported,650)
end
function M.approach(p,dest,dt,origin,mate)
  if type(dt)~="number" or not (dt>=.035 and dt<=.48) or not M.corridor(p,dest,origin,mate) then return end
  local length=math.sqrt(length2(p,dest))
  local dx,dy,dz=dest.x-p.x,dest.y-p.y,dest.z-p.z
  local f=math.min(70,600*dt)/length
  local k=600/length
  return {x=p.x+dx*f,y=p.y+dy*f,z=p.z+dz*f},{x=dx*k,y=dy*k,z=dz*k}
end

-- A native collision can cancel part of the preceding 600 cm/s approach.
-- Fill only the measured shortfall on the same path. If native velocity
-- did its job, write nothing. Never suppress collision or add velocity.
function M.shortfall(l,dest,dt,origin,mate,from,step,elapsed)
  if not (type(dt)=="number" and dt>=.001 and dt<=.085
      and type(step)=="number" and step>=.035 and step<=.48
      and type(elapsed)=="number" and elapsed>=.001 and elapsed<.17
      and from and l and dest and M.corridor(from,dest,origin,mate)
      and M.corridor(l,dest,origin,mate)) then return end
  local x,y,z=dest.x-from.x,dest.y-from.y,dest.z-from.z
  local length=math.sqrt(x*x+y*y+z*z)
  x,y,z=x/length,y/length,z/length
  local a,b,c=l.x-from.x,l.y-from.y,l.z-from.z
  local done=a*x+b*y+c*z
  local initial=math.min(70,600*step)
  local missing=initial+600*elapsed-done
  if missing<10 or done<initial-25 or a*a+b*b+c*c-done*done>85^2 then return end
  local f=math.min(missing,26,600*math.min(dt,elapsed))/math.sqrt(length2(l,dest))
  return {x=l.x+f*(dest.x-l.x),y=l.y+f*(dest.y-l.y),z=l.z+f*(dest.z-l.z)}
end

-- Called only while a freshly re-read, lifetime-checked native reference
-- is held. Enforce the displacement and speed caps again at the write site.
function M.step(l,dest,dt,v,origin,mate,frame)
  if not valid(v) or not dt or dt<(frame and .001 or .035) or dt>(frame and .085 or .31) or not clear(l,dest,origin,232)
      or not clear(l,dest,mate,192) or math.abs(l.z-dest.z)>165 then return end
  local d=math.sqrt(length2(l,dest))
  if not (d<=570) then return end
  local limit=frame and math.min(26,960*dt) or math.min(76,680*dt)
  local f=d>0 and math.min(1,limit/d) or 1
  local dx,dy,dz=dest.x-l.x,dest.y-l.y,dest.z-l.z
  local at={x=l.x+f*dx,y=l.y+f*dy,z=l.z+f*dz}
  if frame then return at,{x=0,y=0,z=0} end
  local k=(1-f)*5
  local x,y,z=v.x+dx*k,v.y+dy*k,v.z+dz*k
  local speed=math.sqrt(x*x+y*y+z*z)
  local scale=speed>600 and 600/speed or 1
  return at,{x=x*scale,y=y*scale,z=z*scale}
end
return M

-- Sample the actual headlamp in the player's frame. No swarm state,
-- template, damage or reaction is inferred from the shape of a cone.
local Rot = require("rot")
local L = {}
local rad, deg, sin, cos, atan = math.rad, math.deg, math.sin, math.cos, math.atan

local function plausible(v)
  return v and v[1]^2 + v[2]^2 + v[3]^2 <= 140^2 and math.abs(v[4]) <= 60 and math.abs(v[5]) <= 60
end

-- Position follows yaw. Direction uses the full view frame, so looking
-- straight up or down does not turn a small aim offset into a yaw flip.
function L.sample(c, pawn, axes)
  local origin, view = pawn:K2_GetActorLocation(), pawn:GetController():GetControlRotation()
  local where, rot = c:K2_GetComponentLocation(), c:K2_GetComponentRotation()
  local yaw, pitch = Rot.w(view), Rot.p(view)
  local cy, sy = cos(rad(yaw)), sin(rad(yaw))
  local dx, dy = where.X - origin.X, where.Y - origin.Y
  local forward, right, up = axes(pitch, yaw, 0)
  local ray = axes(Rot.p(rot), Rot.w(rot), 0)
  local function projection(v) return ray[1]*v[1] + ray[2]*v[2] + ray[3]*v[3] end
  local x,y,z = projection(forward), projection(right), projection(up)
  local v = {dx*cy + dy*sy, dy*cy - dx*sy, where.Z - origin.Z, deg(atan(z, math.sqrt(x*x+y*y))), deg(atan(y,x))}
  if plausible(v) then return string.format(",h,%.1f,%.1f,%.1f,%.1f,%.1f",table.unpack(v)) end
end

function L.decode(data, parse, numbers)
  if type(data) ~= "string" or #data > 640 or data == "-" or data:match("^|") or data:match("|$") or data:find("||",1,true) then return end
  local list, keys, head = {}, {}, false
  for i,f in ipairs(parse(data)) do
    if i > 4 or (f[1] ~= "spot" and f[1] ~= "point") then return end
    local v = numbers(f,2,9)
    if not v or v[1] <= 0 or v[2]%1 ~= 0 or v[2] < 0 or v[2] > 4 or v[3] <= 0 or v[3] > 20000
        or v[4] < 0 or v[4] > v[5] or v[5] > 90 then return end
    for n = 6,8 do if v[n]%1 ~= 0 or v[n] < 0 or v[n] > 255 then return end end
    local spot, offset = f[1] == "spot"
    if #f ~= 9 then
      if #f ~= 15 or f[10] ~= "h" or head or not spot then return end
      offset = numbers(f,11,15)
      if not plausible(offset) or v[1] > 12000 or v[2] ~= 0 or v[3] ~= 1600 or v[4] ~= 20 or v[5] ~= 35 then return end
      head = true
    end
    list[i] = {spot=spot, v=v, offset=offset}
    -- Motion alone must never respawn the light.
    keys[i] = table.concat(f,",",1,offset and 10 or 9)
  end
  if #list > 0 then return table.concat(keys,"|"), list end
end

function L.fresh(now, last, loc)
  if not last or now < last.t or last.speed < 0 or math.abs(last.pitch) > 90 or math.abs(last.yaw) > 720 then return false end
  local moving = last.deck or last.jump or last.speed >= 4
  return now-last.t <= (moving and .6 or 1.8)
      and (last.x-loc.X)^2 + (last.y-loc.Y)^2 + (last.z-loc.Z)^2 < (last.deck and 320 or 180)^2
end

function L.pose(offset, loc, last, aim, axes)
  local yaw = last.deck and aim and aim.yaw or last.yaw
  local pitch = last.pitch
  local forward, right, up = axes(pitch,yaw,0)
  if not offset then
    return {X=loc.X + 45*forward[1], Y=loc.Y + 45*forward[2], Z=loc.Z + 65 + 45*forward[3]}, Rot.make(pitch,yaw,0)
  end
  local x,y,z = loc.X,loc.Y,loc.Z
  if not last.deck then x,y,z = last.x,last.y,last.z end
  local cy,sy = cos(rad(yaw)),sin(rad(yaw))
  local p = {X=x+cy*offset[1]-sy*offset[2], Y=y+sy*offset[1]+cy*offset[2], Z=z+offset[3]}
  local ray = axes(offset[4],offset[5],0)
  local function at(i) return ray[1]*forward[i] + ray[2]*right[i] + ray[3]*up[i] end
  local a,b,c = at(1),at(2),at(3)
  return p, Rot.make(deg(atan(c,math.sqrt(a*a+b*b))),deg(atan(b,a)),0)
end

function L.linear(x)
  x = x / 255
  return x <= .04045 and x/12.92 or ((x+.055)/1.055)^2.4
end

return L

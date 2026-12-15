-- The Last Caretaker Co-op - unofficial multiplayer mod, MIT license
-- Rotations. Field names come from the engine's name table, which ignores upper and lower case: on some versions
-- "Pitch" arrives as "pitch". Reading tries every spelling, writing provides them all.
local R = {}
local function field(name)
  local low, up = name:lower(), name:upper()
  return function(t)
    local v = t[name]
    if type(v) ~= "number" then v = t[low] end
    if type(v) ~= "number" then v = t[up] end
    if type(v) ~= "number" then error("rotation without " .. name, 2) end
    return v
  end
end
R.p, R.w, R.r = field("Pitch"), field("Yaw"), field("Roll")
function R.make(p, w, r)
  return { Pitch = p, Yaw = w, Roll = r, pitch = p, yaw = w, roll = r, PITCH = p, YAW = w, ROLL = r }
end
-- Near a vertical beam a small physical tilt can change yaw and roll
-- by almost 180 degrees. Compare orientations, including the q/-q pair.
local function orientation(v)
  local k=math.pi/360
  local p,y,r=v.p*k,v.w*k,v.r*k
  local sp,sy,sr=math.sin(p),math.sin(y),math.sin(r)
  local cp,cy,cr=math.cos(p),math.cos(y),math.cos(r)
  return cr*sp*sy-sr*cp*cy, -cr*sp*cy-sr*cp*sy, cr*cp*sy-sr*sp*cy, cr*cp*cy+sr*sp*sy
end
local limit=math.cos(math.pi/360)
local function dot(a,b)
  local x,y,z,w=orientation(a)
  local i,j,k,t=orientation(b)
  return math.abs(x*i+y*j+z*k+w*t)
end
function R.same(a,b)
  return dot(a,b)>limit
end
-- Degrees between the two full orientations, independent of representation.
function R.angle(a,b)
  return math.deg(2*math.acos(math.min(1,dot(a,b))))
end
return R

local E=require("enemy_sync")
local now=0
local night="DA_SwarmTemplate_Night"
local function node(host)
  local v={members={a={x=host and 50 or 100,y=0,z=0,kind=night}},killed=0,lines={}}
  function v:scan()
     local n=0;for _ in pairs(self.members)do n=n+1 end
     return {members=self.members,groups=1,origin={x=0,y=0,z=0},active=n,unknown=0,free=0,unloaded=0}
  end
  function v:move()return true end
  function v:remove(k,kind)
     assert(k=="a" and kind==night)
     self.e:death("a","player")
     self.killed=self.killed+1
     self.members[k]=nil
     return true
  end
  v.e=E.new({now=function()return now end,log=function()end,send=function(...)
    local f={...};for i,x in ipairs(f) do f[i]=tostring(x) end
    v.lines[#v.lines+1]=f
  end},v);v.e:reset(host)
  return v
end
local function match()
  local h,g=node(true),node(false)
  for i=1,7 do
    now=now+0.25;h.e:tick(now)
    for _,f in ipairs(h.lines)do assert(g.e:receive(f)) end
    h.lines={};g.e:tick(now);g.lines={}
  end
  assert(g.e.links[1].count>=4)
  return h,g
end
local function death(v,src)
  v.e:death("a","call")
  v.e:death("a",src)
  v.members.a=nil;now=now+0.23;v.e:tick(now);return v.lines[1]
end
for _,mode in ipairs({"event","player","far","crowd","late","recycled","wrong-type"})do
  local h,g=match()
  local f=death(g,mode=="event" and "event" or "player")
  assert(f[2]==(mode=="event" and "G" or "K"))
  if mode=="far" then f[7]="7000" end
  if mode=="wrong-type" then f[6]="Other" end
  local ok=h.e:receive(f)
  assert(ok==(mode~="far" and mode~="wrong-type"))
  if mode=="crowd" then h.members.b={kind=night,x=112,y=0,z=0} end
  if mode=="recycled" then h.e:death("a","event") end
  if mode=="late" then now=now+1 end
  h.e:tick(now)
  assert(h.killed==(mode=="player" and 1 or 0),mode)
  if mode=="player" then assert(not h.e:receive(f) and h.e.accepted==1) end
end
print("PASS 7 guest-attribution cases: confirmed Night once, sun not forwarded, stale/crowd/changed slot/far/other ignored")

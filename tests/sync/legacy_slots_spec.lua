-- Paint and machine inventory retry paths only. The 'c' protocol has its own suite.
local root=(...) or debug.getinfo(1,"S").source:sub(2):match("^(.*)[/\\]").."/../st4"
local B=assert(loadfile(root.."/candidate/boxes.lua"))()
local calls=0
local target="0,/Game/Items/A.A,5,0,01ff"
local old="0,/Game/Items/B.B,2,1,043b"
local api={
  read=function(h)return B.parse(h.text) end,
  write=function(h,t)
    calls=calls+1
    if calls==1 then return false end
    h.text=B.format(t)
    return true
  end,
  now=function()return 1 end,
  quick=function(h)return h.text end,
  distance=function()return 2 end,
  log=function()end,send=function()end,
}
local box=B.new(api)
local handle={text=old}
local key="boat#paint"
local packet={"i",key,"8",target}
box:add(key,handle)
box.shared[key],box.rev[key]=old,7
box:receive(packet)
assert(handle.text==old and calls==1,"initial refusal should leave local slots alone")
box:receive(packet)
assert(handle.text==target and calls==2,"a rejected write consumed this revision, retry ignored")
box:receive(packet)
assert(handle.text==target and calls==2,"a successful revision should not be written twice")
assert(box.rev[key]==8 and box.shared[key]==target)
box:receive({"i",key,"7",old})
assert(handle.text==target and calls==2)
print("ST4 legacy simulated inventory retry, duplicate and stale packet OK")

-- Simulates engine readback and transport. Mode 'original' characterizes B4F3BA2E.
local Power=require("power")
local baseline=(...)=="original"
local station="BP_Boat_Barge_C3LevelInstanceBP_Module_Battery_C_1"
local function endpoint(host)
  local api={sent={},changes={}}
  function api.now()return 1 end
  function api.send(...)api.sent[#api.sent+1]={...}end
  function api.amounts(h)return h end
  function api.battery(h,key)assert(key==station);return h[0]end
  function api.set(h,t,d,key)
    assert(not host and (not key or key==station))
    api.changes[#api.changes+1]={t=t,d=d,key=key}
    h[t].n=h[t].n+d
  end
  local p=Power.new(api)
  p.host=host
  return p,api
end
local classes={"BP_Module_Rotator_Solar_Panel_Level2_New_C","BP_Module_Solar_Panel_C","BP_Module_WindTurbine_Small_C","BP_Module_DieselGenerator_C"}
for _,cls in ipairs(classes)do
  for _,prefix in ipairs({"newH-17:","newC-17:","17:","_UAID_fixture_"})do
    local key=prefix..cls
    local h,api=endpoint(true)
    local g,guest=endpoint(false)
    local source={[0]={n=1.01983,max=1.01983}}
    local target={[0]={n=1.85854,max=.01}}
    h:add(key,source,cls)
    g:add(key,target,cls)
    h:tick(1)
    assert(#api.sent==(baseline and 1 or 0))
    g:receive({"r",key,"0","1.02"})
    if baseline then
      assert(math.abs(target[0].n-.01)<1e-6 and #guest.changes==1)
    else
      assert(target[0].n==1.85854 and #guest.changes==0 and not g.shared[key])
    end
    local c=endpoint(false)
    local fresh={[0]={n=0,max=2},[16]={n=0,max=300}}
    c:receive({"r",key,"0","1.02","16","75"})
    c:add(key,fresh,cls)
    assert(fresh[16].n==75 and fresh[0].n==(baseline and 1.02 or 0))
    source[16]={n=30,max=300}
    source[0]={n=.6,max=.65}
    h:tick(2)
    local sent=api.sent[#api.sent]
    assert(#sent==(baseline and 6 or 4))
    if not baseline then
      assert(sent[3]=="16" and sent[4]=="30.00")
      c:receive(sent)
      assert(fresh[16].n==30 and fresh[0].n==0 and not c.shared[key][0])
      c:receive({"r",key,"0","999","@battery7","1","6000","0"})
      c:tick(3)
      assert(fresh[0].n==0)
      h:resend();h:tick(5)
      assert(api.sent[#api.sent][3]=="16")
      c:remove(key);c:reset()
      assert(not c.shared[key])
    end
  end
end
for _,cls in ipairs({"BP_Module_Battery_C","BP_Module_WindTurbine_Small_C2","BP_Module_DieselTank_C"})do
  local key="newH-41:"..cls
  local h,api=endpoint(true)
  local g,guest=endpoint(false)
  local resource={[0]={n=0,max=300}}
  h:add(key,{[0]={n=199,max=300}},cls)
  g:add(key,resource,cls)
  h:tick(1)
  assert(#api.sent==1 and #api.sent[1]==4)
  g:receive(api.sent[1])
  assert(resource[0].n==199 and #guest.changes==1)
end
do
  local h,api=endpoint(true)
  local g,guest=endpoint(false)
  local resource={[0]={n=120,max=6000}}
  h:add(station,{[0]={n=5900,max=6000}},"BP_Module_Battery_C")
  g:add(station,resource,"BP_Module_Battery_C")
  h:tick(1)
  assert(#api.sent==1 and api.sent[1][5]=="@battery7")
  g:receive(api.sent[1]);g:tick(1)
  assert(resource[0].n==5900 and #guest.changes==1)
  g:receive({"r",station,"0","1"});g:tick(1.5)
  assert(resource[0].n==5900 and #guest.changes==1)
end
print("generator check "..(baseline and "old clamp reproduced" or "4 classes x 4 identities excluded, fuel and real storage preserved"))

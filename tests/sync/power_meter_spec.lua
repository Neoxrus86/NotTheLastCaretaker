-- Synthetic registrations only. Exercise the shipped meter, diagnostic sink and
-- power logic. No Unreal process, log files, network or save data required.
local root=...
package.path=root.."/?.lua"
local oldClock,oldPrint=os.clock,print
local time,lines
os.clock=function()return time end
print=function(s)lines[#lines+1]=s end
local D=require("coop_diag")
local Meter=require("power_meter")
local Power=require("power")
os.clock,print=oldClock,oldPrint

local function run(tag,role,enabled,labels)
  time,lines=0,{}
  role=role or "H"
  enabled=enabled~=false
  D.bind(role,string.rep("c",32),1)
  local mon=enabled and Meter.new() or nil
  local rows,byAddr={},{}
  local count,uid,excess,readTexts=0,0,0,0
  local state={}
  local known={GetResourceAmount=true,GetMaxResourceAmount=true,GetResourceDeltaPerSecond=true,
    GetResourceConsumption=true}
  local function obj(name,t)
    uid=uid+1
    local addr=uid
    t=t or {}
    t.label=name
    t.IsValid=function(self)return not self.dead end
    t.GetAddress=function()return addr end
    t.GetFName=function()return {ToString=function()return name end}end
    return t
  end
  local function prop(name,typ)
    local p=obj(name)
    p.GetClass=function()return obj(typ)end
    p.GetEnum=function()return obj("EModuleResourceType")end
    p.GetInner=function()return prop("i","ObjectProperty")end
    return p
  end
  local function cl(name,base,fields)
    local c=obj(name)
    c.GetSuperStruct=function()return base end
    c.ForEachProperty=function(_,fn)
      for nm,ty in pairs(fields or {})do fn(prop(nm,ty))end
    end
    c.ForEachFunction=function() end
    return c
  end
  local base=cl("VoyageModuleComponent")
  local child=cl("VoyageCustomModuleComponent",base)
  local function method(name,wrong)
    local f=obj(name)
    f.ForEachProperty=function(_,fn)
      fn(prop("Type","EnumProperty"))
      fn(prop("ReturnValue",wrong and "StringProperty" or "DoubleProperty"))
    end
    return f
  end
  local mode=""
  base.ForEachFunction=function(_,fn)
    for name in pairs(known)do
      fn(method(name,mode=="badmethod"))
    end
  end
  child.ForEachFunction=function(_,fn)
    if mode=="override" then fn(method("GetResourceConsumption")) end
  end
  local world,other=obj("w"),obj("other")
  local boat=obj("BP_Boat_Barge_C1234",{GetClass=function()return obj("BP_Boat_Barge_C")end,
    IsActorBeingDestroyed=function()return false end,GetWorld=function()return world end})
  local wc=cl("WBP_InfoConsole_Vehicle_ResourceElectricity_C",cl("WBP_InfoConsole_VehicleResourceDIesel_C",nil,
    {Modules="ArrayProperty",ResourceType="EnumProperty",MainModule="ObjectProperty",ValueText="ObjectProperty",DeltaText="ObjectProperty"}))
  wc.GetClass=function()return obj("WidgetBlueprintGeneratedClass")end
  local compClass=cl("VoyageModuleWidgetComponent",cl("WidgetComponent",nil,{Widget="ObjectProperty"}))
  local textClass=cl("TextBlock",nil,{Text="TextProperty"})
  local function caption(key)
    return obj("Label",{GetClass=function()return textClass end, Text={ToString=function()
      readTexts=readTexts+1
      if mode=="textthrow" then error("private")end
      return state[key]
    end}})
  end
  local hostKey
  local output={}
  local function trace(...)
    local t={}
    for i=1,select("#",...)do t[i]=tostring(select(i,...))end
    output[#output+1]=table.concat(t," ")
  end
  local api={
    amounts=function(m)
      if m.name=="Stab" then return {[0]={n=state.stab,max=10000}} end
      return {}
    end,
    battery=function()
      return {n=state.charge,max=6000,rate=state.rate}
    end,
    send=trace,set=function(_,t,d)trace("set",t,d);state.charge=state.charge+d end,
    now=function()return time end,log=function()end,
  }
  local sync=Power.new(api)
  sync.host=role=="H"
  local function remember(row)
    if mon then mon:track(row.addr,row.kind) end
  end
  local function add(name,kind,schema)
    local k="BP_Boat_Barge_C1234LevelInstance"..kind.."_"..tostring(#rows+1)
    local a=obj(k,{GetClass=function()return obj(kind)end})
    local addr=a:GetAddress()
    local row={kind=kind,key=k,a=a,addr=addr,parent=boat}
    a.GetOwner=function()return boat end
    a.GetAttachParentActor=function()return row.parent end
    a.IsActorBeingDestroyed=function()return row.dying==true end
    local m=obj("ModuleComponent",{name=name,GetClass=function()return schema or child end,
      GetOwner=function()return a end,GetWorld=function()return row.world or world end})
    row.m=m
    for fn in pairs(known)do
      m[fn]=function(self,t,...)
        count=count+1
        assert(t==0 and select("#",...)==0)
        if row.world or row.parent~=boat or row.dying or row.dead or not row.expect then
          excess=excess+1;error("invalid invocation")
        end
        if name=="Battery" then
          if fn=="GetResourceAmount" then return state.charge end
          if fn=="GetMaxResourceAmount" then return 6000 end
          if fn=="GetResourceDeltaPerSecond" then return state.rate end
        elseif fn=="GetResourceConsumption" then
          if row.fail then error("private") end
          if name=="Stab" then return state.stab end
          if name=="Printer" then return state.printer end
          if name=="Upper" then return state.upper end
          if name=="Lower" then return state.lower end
        end
        excess=excess+1;error("unused getter")
      end
    end
    if name=="Battery" then hostKey=k end
    if kind=="BP_Module_BaseInfoPECO_C" then
      local cls=name=="S10" or name=="S11"
      a["In Widget Class"]=cls and wc or obj("OtherPanel")
      local widget=obj("Widget",{GetClass=function()return wc end,ResourceType=0,MainModule=m,
        Modules=setmetatable({},{__len=function()return row.n end,__index=function()error("no enumeration")end}),
        ValueText=caption("value"),DeltaText=caption("delta")})
      row.n=name=="S10" and 88 or 0
      row.widget=widget
      a.VoyageModuleWidget=obj("View",{GetWorld=function()return world end,GetOwner=function()return a end,
        GetClass=function()return compClass end,Widget=widget})
    end
    rows[#rows+1]=row
    rows[name]=row
    byAddr[addr]={power=k}
    sync:add(k,m,kind)
    remember(row)
    return row
  end
  add("Stab","BP_Module_Boat_Stabilizer_C").expect=true
  add("Printer","BP_Module_Fabricator_C").expect=true
  add("Upper","BP_Module_Recycler_C").expect=true
  add("Lower","BP_Module_Recycler_C").expect=true
  add("Battery","BP_Module_Battery_C",base).expect=true
  for i=1,12 do add("S"..i,"BP_Module_BaseInfoPECO_C")end
  add("Elsewhere","BP_Module_Recycler_C").parent=other
  add("Ignore","Unrelated_C")
  local function observe(ts)
    if mon then mon:tick(ts,world,base,{h=boat},byAddr,sync.mods) end
  end
  observe(0)
  D.mark(true)
  observe(0);observe(9.999)
  assert(count==0 and readTexts==0)
  local function advance(ts,t)
    state=t
    time=ts
    D.pump()
    if role=="C" then
      sync:receive({"r",hostKey,"0",string.format("%.4f",state.target or state.charge),"@battery7",tostring(t.seq),"6000","0"})
    end
    sync:tick(ts)
    local current=state.charge
    observe(ts);observe(ts+.01)
    assert(state.charge==current)
  end
  local function mutate(tag)
    local u,v=rows.S10,rows.S11
    local row=rows.Stab
    if tag=="cross" then row.world=other
    elseif tag=="destroy" then row.dying=true
    elseif tag=="detach" then row.parent=other
    elseif tag=="drop" then byAddr[row.addr]=nil
    elseif tag=="rekey" then
      local newkey="opaque"
      sync.mods[newkey],sync.mods[row.key]=sync.mods[row.key],nil
      byAddr[row.addr].power=newkey
    elseif tag=="alias" then sync.mods[rows.Lower.key]=sync.mods[rows.Upper.key]
    elseif tag=="battery" then rows.Battery.parent=nil
    elseif tag=="repeated" then for _,r in ipairs(rows)do remember(r)end
    elseif tag=="stale" then u.widget.MainModule=other
    elseif tag=="mismatch" then u.widget.ResourceType=1
    elseif tag=="badtext" then u.widget.ValueText=u.widget.DeltaText
    elseif tag=="foreign" then u.a.VoyageModuleWidget.GetWorld=function()return other end
    elseif tag=="empty" then u.n=0
    elseif tag=="double" then v.n=88
    elseif tag=="long" then u.n=257
    elseif tag=="badload" then rows.Upper.fail=true
    elseif tag=="flood" then for i=1,42 do mon:track(-i,row.kind) end;assert(mon.size==32)
    elseif tag=="droplink" then D.mark(false)
    elseif tag=="deadboat" then boat.dead=true
    elseif tag=="wrong" then
      rows.Stab.m.GetClass=function()return cl("Unknown",base)end
    elseif tag=="field" then textClass.ForEachProperty=function(_,fn)fn(prop("Text","StringProperty"))end
    elseif tag=="excess" then base.ForEachFunction=function(_,fn) for i=1,513 do fn(method("Ignore"))end end
    else mode=tag end
  end
  mutate(tag)
  local values={seq=1,charge=5999.75,target=5970.25,rate=-.125,
    stab=8000,upper=200,printer=100,lower=0,
    value="6,0 / 6,0 (99,8%)\u{A0}кВт\u{22C5}ч",delta="-1,8\u{A0}кВт"}
  if tag=="off" then values.stab=0;values.delta="-12\u{A0}Вт"
  elseif tag=="idle" then values.stab=0;values.delta="0\u{A0}Вт"
  elseif tag=="nan" then values.stab=0/0
  elseif tag=="charge" then values.charge=-1
  elseif tag=="invalid" then values.value="private 6 / 6"
  elseif tag=="suffix" then values.delta="15\u{A0}Вт private"
  elseif tag=="unbounded" then values.delta=string.rep("1",120)
  elseif tag=="precision" then values.delta="0,00001\u{A0}кВт" end
  if labels then values.value,values.delta=labels[1],labels[2] end
  advance(10,values)
  if tag=="wait" then
    assert(count==7 and readTexts==2)
    observe(19.99)
    assert(count==7 and readTexts==2)
    time=90
    D.pump()
    observe(90)
    assert(count==14 and readTexts==4)
  end
  local before=count
  D.mark(false)
  observe(time+30)
  D.finish()
  assert(count==before and excess==0)
  local out={calls=count,labels=readTexts,wire=table.concat(output,"\n"),samples=0}
  for _,s in ipairs(lines) do
    assert(not s:find("private",1,true) and not s:find("ModuleComponent",1,true))
    assert(not s:find(values.value,1,true) and not s:find(values.delta,1,true))
    if s:find(" window ",1,true) then assert(s:find(" skipped=0 invalid=0 failed=0",1,true)) end
    local name,data=s:match(" event build ([a-z_]+) ([%d %-]+)\n$")
    if name then
      if name=="load_read" then out.samples=out.samples+1 end
      out[name]=data
    end
  end
  return out
end

local missing="-2147483647"
local full="1 1 1 2 80000000 1000000 2000000 0"
for _,role in ipairs({"H","C"}) do
  local bare=run("",role,false)
  local x=run("",role)
  assert(bare.wire==x.wire and #x.wire>0 and bare.samples==0)
  assert(x.calls==7 and x.labels==2 and x.samples==1 and x.load_read==full)
  local expected=role=="C" and "59702500" or "59997500"
  assert(x.meter_read=="1 "..expected.." 60000000 -1250 1 1 88")
  assert(x.meter_value=="1 6000 6000 998 -1800 2")
  assert(run("wait",role).samples==2)
end

-- The observer role does not determine the interface language. Amount and
-- delta must match one complete format, with literal separators throughout.
local ru="6,0 / 6,0 (99,8%)\u{A0}кВт\u{22C5}ч"
local en="6.0 / 6.0 (99.8%) kWh"
for _,role in ipairs({"H","C"}) do
  local prior=run("",role)
  for _,pair in ipairs({
    {"-1.8 kW","-1800 2"},{"-12 W","-12 1"},
    {"1.8 kW","1800 2"},{"12 W","12 1"},{"0 W","0 1"},
  }) do
    local x=run("",role,true,{en,pair[1]})
    assert(x.meter_value=="1 6000 6000 998 "..pair[2])
    assert(x.calls==7 and x.labels==2 and x.load_read==prior.load_read)
    assert(x.wire==prior.wire and x.meter_read==prior.meter_read)
  end
end
assert(run("", "C",true,{ru,"0,7\u{A0}кВт"}).meter_value=="1 6000 6000 998 700 2")
assert(run("", "C",true,{ru,"43\u{A0}Вт"}).meter_value=="1 6000 6000 998 43 1")
for _,pair in ipairs({
  {ru,"-12 W"},{ru,"-1.8 kW"},{en,"-12\u{A0}Вт"},{en,"-1,8\u{A0}кВт"},
  {en,"-1,8 kW"},{en,"-1.8\u{A0}kW"},{en,"-1.8  kW"},{en,"-1.8 W"},
  {en,"-12 kW"},{en,"-12 w"},{en,"-12W"},{en,"+12 W"},{en,"+1.8 kW"},
  {en,"12 Wh"},{en,"1.8 kWh"},{en,"1.8 MW"},{en,"12 V"},{en,"12\u{A0}W"},
  {en,"1,8 kW"},{en,"1.8 W"},{en,"12 kW"},{en,"1x8 kW"},{en,"12 W private"},
  {ru,"12 W"},{ru,"1.8 kW"},{en,"12\u{A0}Вт"},{en,"1,8\u{A0}кВт"},
  {en,"-12 W\n"},{en,"-12 W private"},{en,"-12 W\0"},{en,"-12345678 W"},
  {en,"-0.0001 kW"},{en,"-1x8 kW"},{"private "..en,"-12 W"},
  {"6.0 / 6.0 (99,8%) kWh","-12 W"},{"6.0 / 6.0 (99.8%)\u{A0}kWh","-12 W"},
  {"6,0 / 6.0 (99.8%) kWh","-12 W"},{"6x0 / 6.0 (99.8%) kWh","-12 W"},
  {"6.0/6.0 (99.8%) kWh","-12 W"},{"6.0 / 6.0 (99.8%) kW","-12 W"},
  {"6.0 / 6.0 (101.0%) kWh","-12 W"},{"6.1 / 6.0 (99.8%) kWh","-12 W"},
  {"6.0 / 6.0 (99.8%) kWh private","-12 W"},{"6.0 / 6.0 (99.8%) kWh","-12 W private"},
}) do
  local x=run("","C",true,pair)
  assert(x.calls==7 and x.load_read==full and x.meter_read:match(" 1 4 88$"))
  assert(not x.meter_value)
end

local off=run("off")
assert(off.load_read=="1 1 1 2 0 1000000 2000000 0")
assert(off.meter_value=="1 6000 6000 998 -12 1")
assert(run("idle").meter_value=="1 6000 6000 998 0 1")
for _,tag in ipairs({"repeated","rekey"}) do assert(run(tag).load_read==full) end
for _,tag in ipairs({"cross","destroy","detach","drop","wrong"}) do
  local x=run(tag)
  assert(x.calls==6 and x.load_read:find(missing,1,true),tag)
end
for _,tag in ipairs({"alias","badload","nan"}) do assert(run(tag).load_read:find(missing,1,true),tag) end
for _,tag in ipairs({"badmethod","excess"}) do assert(run(tag).calls==0,tag) end
assert(run("override").calls==3)
for _,tag in ipairs({"battery","charge"}) do assert(run(tag).meter_read:find(missing,1,true),tag) end
for _,tag in ipairs({"empty","double","stale","mismatch","long","foreign","field",
    "badtext","textthrow","invalid","suffix","unbounded","precision"}) do
  local x=run(tag)
  assert(x.samples==1 and not x.meter_value,tag)
  local status=tonumber(x.meter_read:match(" (%d+) %-?%d+$"))
  local expected=tag=="empty" and 0 or tag=="double" and 2
    or (tag=="stale" or tag=="mismatch" or tag=="long" or tag=="foreign") and 3 or 4
  assert(status==expected,tag)
  if expected~=4 then assert(x.labels==0,tag) end
end
local paused=run("droplink")
assert(paused.samples==0 and paused.calls==0 and paused.labels==0)
for tag,code in pairs({flood="1",deadboat="3"}) do
  local x=run(tag)
  assert(x.meter_guard==code and x.samples==0 and x.calls==0 and x.labels==0)
end
print("PASS passive demand, reserve and panel readings with bounded references, identity guards and original wire behavior")

-- The Last Caretaker Co-op - unofficial multiplayer mod, MIT license
-- Read-only sample of registered modules, never a source for game decisions.
-- No world discovery, socket traversal, Widget getters, writes, IDs or raw strings.
local D=require("coop_diag")
local M={}
M.__index=M
local kind={
  BP_Module_Boat_Stabilizer_C=1,BP_Module_Fabricator_C=2,BP_Module_Recycler_C=3,
  BP_Module_Battery_C=4,BP_Module_BaseInfoPECO_C=5,
}
local missing=-2147483647
local function numeric(x,low,high)
  return type(x)=="number" and x>=low and x<=high
end
local function fixed(x)
  if not numeric(x,-214748.3646,214748.3646) then return missing end
  return x<0 and math.ceil(x*10000-.5) or math.floor(x*10000+.5)
end
local function valid(o)return o and o:IsValid() end
local function id(o)
  if valid(o) then
    local a=o:GetAddress()
    if type(a)=="number" and a~=0 then return a end
  end
end
local function same(o,p)
  local a=id(o)
  return a and a==id(p)
end
local function label(o)return o:GetFName():ToString() end
local function class(o)return label(o:GetClass()) end
function M.new()
  return setmetatable({keys={},size=0,seq=0,checked={}},M)
end
-- Only addresses already supplied to the world's byAddr registry are retained.
-- Resolve the registration and current power key again on every sample. This
-- also handles an in-place rekey from restore_ids without holding UE objects.
function M:track(addr,cls)
  if type(addr)~="number" or addr==0 then return end
  if self.keys[addr] then self.keys[addr]=nil;self.size=self.size-1 end
  if not kind[cls] then return end
  if self.size>=32 then self.overflow=true;return end
  self.size=self.size+1
  self.keys[addr]=cls
end
local function signature(f)
  local count=0
  f:ForEachProperty(function(p)
    count=count+1
    if count==1 then
      assert(label(p)=="Type" and label(p:GetClass())=="EnumProperty" and label(p:GetEnum())=="EModuleResourceType")
    else
      assert(count==2 and label(p)=="ReturnValue" and label(p:GetClass())=="DoubleProperty")
    end
  end)
  assert(count==2)
end
-- Validate the fixed native signatures once per observed native class in this
-- world. Do not dispatch on a blueprint override or inspect unknown descendants.
local calls={GetResourceAmount=true,GetMaxResourceAmount=true,GetResourceDeltaPerSecond=true,
  GetResourceConsumption=true}
local function approved(self,m,base)
  local cl=m:GetClass()
  local child=not same(cl,base)
  if child and (label(cl)~="VoyageCustomModuleComponent" or not same(cl:GetSuperStruct(),base)) then return end
  local slot=child and 2 or 1
  local cid=id(cl)
  local old=self.checked[slot]
  if old and old.id==cid and old.base==id(base) then return old.ok end
  assert(cid and label(base)=="VoyageModuleComponent")
  local cache={id=cid,base=id(base),ok=false}
  self.checked[slot]=cache
  local seen,count={},0
  local function scan(c,primary)
    c:ForEachFunction(function(f)
      count=count+1
      assert(count<=512)
      local name=label(f)
      if calls[name] then
        assert(primary and not seen[name])
        signature(f)
        seen[name]=true
      end
    end)
  end
  if child then scan(cl,false) end
  scan(base,true)
  for k in pairs(calls) do assert(seen[k]) end
  cache.ok=true
  return true
end
local function attached(c,addr,cls)
  local reg=c.byAddr[addr]
  local key=reg and reg.power
  local p=key and c.mods[key]
  if not p or not valid(p.h) then return end
  local m=p.h
  local a=m:GetOwner()
  if id(a)~=addr or class(a)~=cls or a:IsActorBeingDestroyed() or not same(m:GetWorld(),c.world)
      or label(m)~="ModuleComponent" then return end
  local parent=a:GetAttachParentActor()
  if not same(parent,c.boat) then return false end
  if kind[cls]==4 and (not p.battery or label(a)~=key or not same(a:GetOwner(),c.boat)
      or key:sub(1,#c.prefix)~=c.prefix) then return false end
  return m,a
end
-- Accept the entire label or nothing. No text, unsupported fragments, user
-- identifiers or exception details leave this function.
local function text(o)
  local s=o.Text:ToString()
  assert(type(s)=="string" and #s>0 and #s<=110 and not s:find("%d%d%d%d%d%d%d%d"))
  return s
end
local function scaled(s,scale)
  assert(s)
  local num=s:gsub(",",".")
  local x=tonumber(num)*scale
  assert(numeric(x,0,100000000) and math.abs(math.floor(x+.5)-x)<.00001)
  return math.floor(x+.5)
end
-- Both full labels must match one observed format. Russian uses NBSP and
-- U+22C5. English uses ASCII spaces, decimal points and the unit kWh.
local function numbers(value,change)
  local shown=text(value)
  local a,b,p=shown:match("^(%d+,%d+) / (%d+,%d+) %((%d+,%d+)%%%) кВт⋅ч$")
  local english=not a
  if english then a,b,p=shown:match("^(%d+%.%d+) / (%d+%.%d+) %((%d+%.%d+)%%%) kWh$") end
  local amount,cap,pct=scaled(a,1000),scaled(b,1000),scaled(p,10)
  assert(cap>0 and amount<=cap and pct<=1000)
  local s=text(change)
  local sign,n=s:match(english and "^(%-?)(%d+%.%d+) kW$" or "^(%-?)(%d+,%d+) кВт$")
  local unit=2
  if not n then
    sign,n=s:match(english and "^(%-?)(%d+) W$" or "^(%-?)(%d+) Вт$")
    unit=1
  end
  local w=scaled(n,unit==2 and 1000 or 1)
  return amount,cap,pct,sign=="-" and -w or w,unit
end
local function fields(cl,owner,schema)
  local n,seen=0,{}
  for _=1,6 do
    assert(valid(cl))
    local main=label(cl)==owner
    cl:ForEachProperty(function(p)
      n=n+1
      assert(n<=256)
      local k=label(p)
      if schema[k] then
        assert(main and not seen[k] and label(p:GetClass())==schema[k])
        if k=="ResourceType" then assert(label(p:GetEnum())=="EModuleResourceType") end
        if k=="Modules" then assert(label(p:GetInner():GetClass())=="ObjectProperty") end
        seen[k]=true
      end
    end)
    if main then
      for k in pairs(schema) do assert(seen[k]) end
      return
    end
    cl=cl:GetSuperStruct()
  end
  error("schema")
end
local electric="WBP_InfoConsole_Vehicle_ResourceElectricity_C"
local function panel(c,m,a)
  local wc=a["In Widget Class"]
  if not valid(wc) or label(wc)~=electric then return false end
  local comp=a.VoyageModuleWidget
  assert(class(wc)=="WidgetBlueprintGeneratedClass" and valid(comp)
    and class(comp)=="VoyageModuleWidgetComponent" and same(comp:GetOwner(),a) and same(comp:GetWorld(),c.world))
  if not c.verified then
    fields(comp:GetClass(),"WidgetComponent",{Widget="ObjectProperty"})
    fields(wc,"WBP_InfoConsole_VehicleResourceDIesel_C",{MainModule="ObjectProperty",Modules="ArrayProperty",
      ResourceType="EnumProperty",ValueText="ObjectProperty",DeltaText="ObjectProperty"})
    c.verified={id(comp:GetClass()),id(wc)}
  end
  assert(c.verified[1]==id(comp:GetClass()) and c.verified[2]==id(wc))
  local o=comp.Widget
  if not valid(o) then return false end
  assert(same(o:GetClass(),wc) and o.ResourceType==0)
  local n=#o.Modules
  if n==0 then return false end
  assert(n>0 and n<=256 and same(o.MainModule,m))
  return o,n
end
local function reading(o)
  local a,b=o.ValueText,o.DeltaText
  assert(valid(a) and valid(b) and id(a)~=id(b) and class(a)=="TextBlock" and same(a:GetClass(),b:GetClass()))
  fields(a:GetClass(),"TextBlock",{Text="TextProperty"})
  return numbers(a,b)
end
local function one(self,c,addr,cls)
  local k=kind[cls]
  local m,a=attached(c,addr,cls)
  if m==false then return end
  assert(m and not c.seen[id(m)])
  c.seen[id(m)]=true
  if k==5 then
    local o,n=panel(c,m,a)
    if o then c.n[5]=c.n[5]+1;c.widget,c.modules=o,n end
    return
  end
  assert(approved(self,m,c.base))
  c.n[k]=c.n[k]+1
  if k==4 then
    assert(c.n[k]==1)
    local amt,cap,rate=m:GetResourceAmount(0),m:GetMaxResourceAmount(0),m:GetResourceDeltaPerSecond(0)
    assert(numeric(cap,0,214748.3646) and cap>0 and numeric(amt,0,cap))
    c.charge,c.capacity,c.rate=fixed(amt),fixed(cap),fixed(rate)
  else
    local v=m:GetResourceConsumption(0)
    assert(numeric(v,0,214748.3646))
    c.total[k]=c.total[k]+v
  end
end
local function sample(self,world,base,boat,byAddr,mods)
  assert(valid(world) and valid(base) and valid(boat) and class(boat)=="BP_Boat_Barge_C" and
    not boat:IsActorBeingDestroyed() and same(boat:GetWorld(),world))
  local c={world=world,base=base,boat=boat,prefix=label(boat).."LevelInstance",byAddr=byAddr,mods=mods,
    n={0,0,0,0,0},total={0,0,0},seen={}}
  local flags=0
  for addr,cls in pairs(self.keys) do
    if not byAddr[addr] then
      self:track(addr,nil)
    elseif not pcall(one,self,c,addr,cls) then
      flags=flags|(1<<(kind[cls]-1))
    end
  end
  local n=c.n
  local function demand(k)
    if n[k]==0 or (flags&(1<<(k-1)))~=0 then return missing end
    return fixed(c.total[k])
  end
  if n[4]~=1 or flags&8~=0 then c.charge,c.capacity,c.rate=missing,missing,missing end
  local status=flags&16~=0 and 3 or n[5]==0 and 0 or n[5]>1 and 2 or 1
  local ok,x,y,p,w,u
  if status==1 then
    ok,x,y,p,w,u=pcall(reading,c.widget)
    if not ok then status=4 end
  end
  self.seq=self.seq%2147483647+1
  D.event("build","load_read",self.seq,n[1],n[2],n[3],demand(1),demand(2),demand(3),flags)
  D.event("build","meter_read",self.seq,c.charge,c.capacity,c.rate,n[5],status,
    n[5]==1 and c.modules or missing)
  if ok then D.event("build","meter_value",self.seq,x,y,p,w,u) end
end
function M:tick(now,world,base,barge,byAddr,mods)
  if not D.playing() or not numeric(now,0,1e9) then return end
  if not self.due then self.due=now+10;return end
  if now<self.due then return end
  self.due=now+10
  if self.overflow then D.event("build","meter_guard",1);return end
  if not (barge and barge.h) then D.event("build","meter_guard",2);return end
  if not pcall(sample,self,world,base,barge.h,byAddr,mods) then D.event("build","meter_guard",3) end
end
return M

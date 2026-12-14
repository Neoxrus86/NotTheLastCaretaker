local Core,R=require("sync_core"),require("runtime_actor")
local mesh="/Game/Blueprints/BP_DynamicMeshActor.BP_DynamicMeshActor_C"
local box="/Game/Blueprints/Props/BP_PartsBox.BP_PartsBox_C"
local iron="/Game/Data/Assets/Loot/New/Metal/DA_Prop_Iron_Beam_Long.DA_Prop_Iron_Beam_Long"
local chip="/Game/Data/Assets/Parts/DA_Part_LogicChip.DA_Part_LogicChip"
local wire
local function create(tag)
 local core=Core.new({now=function()return 20 end,send=function(s)wire=s end,cargoAllowed=R.cargo},tag)
 core.connected=true
 return core
end
local function offer(tag,kind,path,flag,n,source)
 local k=tag.."-87"
 local a=create(tag)
 a:sendSpawn(k,{class=kind,x=1,y=2,z=3,p=4,w=5,r=6,items=path.."="..(n or 1),flags=flag},source)
 local b=create(tag=="H" and "C" or "H")
 b:receive(wire)
 return b.remoteQ[k]
end
for _,p in ipairs({{mesh,iron},{box,chip}})do
 local kind,path=p[1],p[2]
 for _,tag in ipairs({"C","H"})do
  local old=assert(offer(tag,kind,path))
  assert(old.flags==nil)
  for i=0,3 do
   local r=assert(offer(tag,kind,path,i))
   assert(r.flags==i and not r.source and r.items[1].path==path)
   assert(R.flags(kind,{n=1,flags=i,hex="",path=path})==i)
  end
  assert(not R.flags(kind,{n=1,flags=1,hex="ff",path=path}))
  assert(not offer(tag,kind,path,3,2))
  assert(not offer(tag,kind,path,3,1,"-88"))
  for _,bad in ipairs({"4","-1","9","03","2.0","nan","","1\t2"})do assert(not offer(tag,kind,path,bad))end
 end
 local r=assert(offer("H",kind,path,3,nil,"-87"))
 assert(r.source=="-87" and r.flags==3)
 assert(not offer("C",kind,path,3,nil,"-87"))
end
assert(not offer("H",box,iron,1))
assert(not offer("C",mesh,chip,3))
assert(not offer("H",mesh,iron.."=1;"..chip,1))
print("PASS simple output flags, replay identity and strict bounds")

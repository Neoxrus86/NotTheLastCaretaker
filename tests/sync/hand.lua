local W,Core=require("world_sync"),require("sync_core")
local function up(f,name,arg)
 for i=1,120 do
  local k,v=debug.getupvalue(f,i)
  if k==name then if arg~=nil then debug.setupvalue(f,i,arg) end;return v end
 end
 error("missing upvalue "..name)
end
local api=up(W.tick,'api')
local reg,now,messages={},50,{}
local c=Core.new(api,"C")
up(W.tick,'core',c);up(W.tick,'byAddr',reg);up(up(W.tick,'register'),'scanned2',true)
local name='BP_SUModule_Petrol_C'
local function fn()return true end
local owner={IsValid=fn,IsActorBeingDestroyed=function()return false end,GetAddress=function()return 78 end,
 GetFName=function()return {ToString=function()return 'Loose_1'end}end,
 GetClass=function()return {GetFName=function()return {ToString=function()return name end}end}end,
 K2_GetActorLocation=function()return {X=28,Y=42,Z=63}end,
 K2_GetActorRotation=function()return {Pitch=0,Yaw=0,Roll=0}end}
local attached,phys=nil,false
owner.GetAttachParentActor=function()return attached end
local primitive={IsValid=fn,GetOwner=function()return owner end,IsA=fn,IsSimulatingPhysics=function()return phys end}
up(W.tick,'pawn',{GetGrabbedObject=function()return primitive end})
StaticFindObject=fn;FName=fn;os.clock=function()return now end
api.now=os.clock;api.send=function(l)messages[#messages+1]=l end
local key='9000:'..name
reg[78]={mover=key}; c:moverAdd(key,owner);c.connected=true
c:moves(now)
if not c.cargo then assert(not c.held); print("baseline: no hand when module physics off"); return end
assert(c.held==key and #messages==1 and messages[1]:match("\t1\t\tL$"))
attached={IsValid=fn};assert(not api.grabbed())
attached=nil; name='BP_Building_C';assert(not api.grabbed())
phys=true;assert(api.grabbed()==key);phys=false
name='BP_SUModule_Diesel_C';assert(api.grabbed()==key)
c.movers[key]={IsValid=fn,GetAddress=function()return 79 end};assert(not api.grabbed())
c.movers[key]=nil;reg[78]=nil
-- Only model the reflection boundary. Keep real register(), queues and trust checks.
local retry=up(api.grabbed,'retryGrab')
up(retry,'kindOf',function()return {item=true} end)
local id='-9223372036854775807'
up(retry,'pidOf',function()return id end)
name='BP_DynamicMeshActor_C'
now=60;assert(not api.grabbed())
c:note(id);c.tomb[id]=true;now=61;assert(not api.grabbed())
c.tomb[id]=nil;c.items[id]={IsValid=fn,GetAddress=function()return 99 end};now=62;assert(not api.grabbed())
c.items[id]=nil;now=63; assert(api.grabbed()==id and c.items[id]==owner and not next(c.newQ) and not next(c.modNewQ))
print("PASS loose module only, mounted guard, duplicate ID, existing item late registration, tomb")

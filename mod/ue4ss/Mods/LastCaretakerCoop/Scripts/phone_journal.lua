-- The one ordered telephone journal. All identities are local to this game
-- instance. No remote path, actor, quest or inventory object is accepted.
local D=require("coop_diag")
local J={}
-- Only bounded enum values cross the diagnostic API. Unknown failures and
-- engine exceptions must never be serialized, even as hashed strings.
local reasons={
  ok=1,mask=2,observer=3,peer=4,wave=5,read=6,["peer-baseline"]=7,changed=8,selector=9,
  flag=10,count=11,data=12,["unordered-or-complete"]=13,["save-subsystem"]=14,
  ["pending-save"]=15,world=16,pawn=17,bound=18,voice=19,source=20,["fragment-path"]=21,
  ["source-marker"]=22,day=23,["api-character"]=24,["api-method"]=25,["api-name"]=26,
  ["api-path"]=27,["api-outer"]=28,["api-arguments"]=29,["api-shape"]=30,
  declaration=31,baseline=32,state=33,unconfirmed=34,["stop withheld"]=35,
  ["stop uncertain"]=36,["recorded and stopped"]=37
}
function J.diagReason(why)return reasons[why] or 0 end
J.data="/Game/Data/LogData/DA_Log_Phone_Test.DA_Log_Phone_Test"
local function id(x)
  if x and x:IsValid() then
    local a=x:GetAddress()
    if type(a)=="number" and a>0 then return a end
  end
end
local function name(x)return x:GetFName():ToString() end
local CLASS="/Script/Voyage.VoyageCharacter"
local METHOD=CLASS..":UnlockLogFragment"
local EXPECTED="LogData/VoyageLogData,FragmentIndex/IntProperty,Source/VoyageLogFragmentUnlockSource,TryUnlock/BoolProperty,ReturnValue/BoolProperty"
local targets={LogData="VoyageLogData",Source="VoyageLogFragmentUnlockSource"}
local function guarded(fn)
  local ok,v=pcall(fn)
  if ok then return v end
end
-- Collect only values within the reflection callback. Never retain a native
-- property reference. Both object arguments must resolve to the exact class
-- object by its script path every time, including the final method check.
local function signature()
  local class=StaticFindObject(CLASS)
  if not id(class) then return nil,"character" end
  local f=StaticFindObject(METHOD)
  if not id(f) then return nil,"method" end
  if f:GetFName():ToString()~="UnlockLogFragment" then return nil,"name" end
  if f:GetFullName()~="Function "..METHOD then return nil,"path" end
  if id(f:GetOuter())~=id(class) then return nil,"outer" end
  local fields={}
  local ids={id(class),id(f)}
  local valid=true
  f:ForEachProperty(function(p)
    local key=p:GetFName():ToString()
    local kind=p:GetClass():GetFName():ToString()
    if kind=="ObjectProperty" then
      local target=targets[key]
      local wrapper=guarded(function()return p:type()end)
      local api=guarded(function()return type(p.GetPropertyClass)end)
      local arg=guarded(function()return p:GetPropertyClass()end)
      local expected=target and StaticFindObject("/Script/Voyage."..target)
      local exact=wrapper=="ObjectProperty" and api=="function" and target
        and id(arg) and id(arg)==id(expected)
        and arg:GetFName():ToString()==target and arg:GetFullName()=="Class /Script/Voyage."..target or false
      if not exact then valid=false else ids[#ids+1]=id(arg) end
      kind=exact and target or "?"
    end
    fields[#fields+1]=key.."/"..kind
  end)
  if not valid or #ids~=4 then return nil,"arguments" end
  if table.concat(fields,",")~=EXPECTED then return nil,"shape" end
  return table.concat(ids,"/"),"ok"
end
-- Inspect object properties early in each existing game-thread callback.
-- This never caches an authorization or a reference to an engine object.
function J.prime(phase)
  local ok,mark,why=pcall(signature)
  if not ok or not mark then
    D.event("phone","api_fail",ok and J.diagReason("api-"..why) or 6)
    if phase then print("[Coop] phone7 early API check "..phase.." failed "..(ok and why or "read").."\n") end
    return false
  end
  return true
end
function J.mask(pawn)
  local d=StaticFindObject(J.data)
  if not id(d) or #d.Fragments~=20 or not id(pawn) or not id(d.Selector)
    or name(d.Selector:GetClass())~="BP_Log_Selector_Answer_Phone_C" then return nil,"selector" end
  local bits,n=0,0
  for i=0,19 do
    local yes=pawn:IsLogFragmentUnlocked(d,i)
    if type(yes)~="boolean" then return nil,"flag" end
    if yes then bits=bits | (1<<i);n=n+1 end
  end
  if n==pawn:GetNumUnlockedLogFragments(d) then return bits,d,n end
  return nil,"count"
end
-- The index is derived independently from the local contiguous prefix.
-- Only a transition to its immediate successor can ever be proposed.
local function labels(n,prior,day)
  local base=("B%05x%s.%d"):format((1<<n)-1,prior,day)
  return base,("%s.%05x.%d"):format(base,(1<<(n+1))-1,n)
end
function J.parse(word,final)
  if type(word)~="string" or #word>24 then return end
  local hex,kind,day=word:match("^B([%da-f][%da-f][%da-f][%da-f][%da-f])([em])%.(%d+)")
  if not hex or #day>7 then return end
  local bits=tonumber(hex,16)
  for i=0,19 do
    if bits==(1<<i)-1 and (i>0 or kind=="e") then
      local base,proof=labels(i,kind,tonumber(day))
      if word==(final and proof or base) then return base,i end
      return
    end
  end
end
local function inspect(r,pawn,d,index,natural,after)
  local game=FindFirstOf("VoyageGameStateSubsystem")
  if not id(game) then return nil,"save-subsystem" end
  if game:HasPendingSaveGame()~=false then return nil,"pending-save" end
  if not id(d) or id(pawn:GetWorld())~=r.wid then return nil,"world" end
  if pawn:IsAlive()~=true then return nil,"pawn" end
  if r.a.IsBound~=(natural==true) then return nil,"bound" end
  if id(r.a.UnlockedSoundWave) and not (natural and after) then return nil,"voice" end
  local src=r.a.LogFragmentUnlockSource
  if not id(src) or name(src:GetClass())~="BP_Voyage_Log_Unlock_Source_Answer_Phone_C"
    or src.bUnlockInAnyOrder~=false then return nil,"source" end
  local f=d.Fragments[index+1]
  if type(f)=="userdata" and (f:type()=="RemoteUnrealParam" or f:type()=="LocalUnrealParam") then f=f:get() end
  if not id(f) or f:GetFullName()~="VoyageLogFragment "..J.data..":VoyageLogFragment_"..index then return nil,"fragment-path" end
  return src,id(f)
end
local function mark(src,d,n)
  local got,i=id(src.UnlockedLogData),src.UnlockedFragmentIndex
  if not got and i==-1 then return "e" end
  if n>0 and got==id(d) and i==n-1 then return "m" end
end
local function open(r,pawn,bits,d,natural)
  if not bits or not id(d) then return nil,"data" end
  local n=0
  while n<20 and (bits & (1<<n))~=0 do n=n+1 end
  if n==20 or bits~=(1<<n)-1 then return nil,"unordered-or-complete" end
  local src,fragment=inspect(r,pawn,d,n,natural,false)
  if not src then return nil,fragment end
  local prior=mark(src,d,n)
  if not prior then return nil,"source-marker" end
  local declaration,method=signature()
  if not declaration then return nil,"api-"..method end
  local day=r.a.LastRinged
  if type(day)~="number" or day<0 or day>9999999 or day%1~=0 then return nil,"day" end
  local base,proof=labels(n,prior,day)
  return {declaration=declaration,before=bits,after=bits | (1<<n),index=n,prior=prior,base=base,proof=proof,
    pawn=id(pawn),data=id(d),selector=id(d.Selector),source=id(src),fragment=fragment}
end
function J.open(r,pawn,bits,d)
  return open(r,pawn,bits,d,false)
end
-- Keep native return values in one read scope. Only scalar identities
-- and masks leave it, even for an unavailable or ambiguous baseline.
function J.baseline(r,pawn)
  local bits,d=J.mask(pawn)
  if not bits then return nil,d end
  local entry,reason=J.open(r,pawn,bits,d)
  return entry,reason,bits
end
-- UnlockedFragmentIndex is evidence only with the exact source, log object
-- and all 20 journal flags. The playback counter can stay unchanged on answer.
local function read(r,pawn,b,after,natural)
  local bits,d=J.mask(pawn)
  if bits~=(after and b.after or b.before) or id(pawn)~=b.pawn or id(d)~=b.data
    or id(d.Selector)~=b.selector then return end
  local src,fragment=inspect(r,pawn,d,b.index,natural,after)
  if id(src)~=b.source or fragment~=b.fragment then return end
  if after then
    if mark(src,d,b.index+1)~="m" then return end
  elseif mark(src,d,b.index)~=b.prior then return end
  return d,src
end
function J.matches(r,pawn,b,after)
  return read(r,pawn,b,after)~=nil
end
-- Called on the game thread after the receiver has consumed this index.
-- The third argument to the native call is always THIS barge's source.
-- The isolated true-flag experiment returned true without adding an entry.
function J.apply(r,pawn,b)
  local declaration,why=signature()
  if not declaration then return nil,"api-"..why end
  if declaration~=b.declaration then return nil,"declaration" end
  local d,src=read(r,pawn,b,false)
  if not d or r.a.IsRinging~=false or r.c:IsPlaying()~=false then return nil,"changed" end
  D.event("phone","entry_call",1,b.index)
  return pawn:UnlockLogFragment(d,b.index,src,false)
end

-- Natural calls already have the game's fragment event attached. Keep the
-- checks for artificial mirrors separate. A live read is required even for
-- the sender. Bind the proof to the current local player and the same
-- telephone throughout. A proxy cannot stand in for a possessed pawn.
local function naturalOwner(r,pawn,controller)
  local pid,wid=id(pawn),id(controller)
  if not pid or not wid or not r or not id(r.a) or r.a.IsBound~=true then return end
  if id(r.a["My Character"])~=pid or id(pawn:GetController())~=wid or id(controller.Pawn)~=pid
    or controller:IsLocalController()~=true or id(controller:GetWorld())~=r.wid then return end
  return wid
end
local function naturalData(r,pawn,controller)
  if not naturalOwner(r,pawn,controller) or r.a.IsRinging~=true
    or id(r.a.UnlockedSoundWave) then return nil,"state" end
  local bits,d=J.mask(pawn)
  if not bits then return nil,d end
  return open(r,pawn,bits,d,true)
end
function J.observeNatural(r,pawn,controller)
  local b,why=naturalData(r,pawn,controller)
  if not b then return nil,why end
  b.controller=id(controller)
  return b
end
local function snapshot(r,pawn,controller,b,after)
  if not b or not b.controller or b.controller~=naturalOwner(r,pawn,controller) then return end
  return read(r,pawn,b,after,true)
end
function J.checkNatural(r,pawn,controller,b,after)
  return snapshot(r,pawn,controller,b,after)~=nil
end

-- A remote packet can only confirm a transition already selected and
-- consumed by the local observer. Reacquire the controller and native
-- method here, without carrying a reference across frames.
function J.applyNatural(r,pawn,controller,b)
  local declaration,why=signature()
  if not declaration then return nil,"api-"..why end
  if declaration~=b.declaration then return nil,"declaration" end
  local d,src=snapshot(r,pawn,controller,b,false)
  if not d or r.a.IsRinging~=true or r.c:IsPlaying()~=false then return nil,"changed" end
  D.event("phone","entry_call",2,b.index)
  return pawn:UnlockLogFragment(d,b.index,src,false)
end
return J

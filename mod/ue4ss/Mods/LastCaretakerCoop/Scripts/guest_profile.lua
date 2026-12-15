-- Checkpoints belong to one imported save image and the local user who
-- received it. The host never receives item names, counts or slot contents.
-- Files are local, immutable and outside SaveGames. This is a continuity
-- check for trusted peers, not a password, a MAC or an anti-cheat system.
local Boxes=require("boxes")
local P={}
P.__index=P
local queued
local MAX=64*1024*1024
-- Main loop runs every 40 ms at best. Keep the original 128 KiB per tick,
-- allowing 80 ms per slice plus startup slack. A 64 MiB image takes 512 ticks.
local SLICE=128*1024
local OFFER_MS=50000

-- Two integer accumulators over the exact bytes sent by the bridge.
-- Use 8-byte words for large saves. Include length and the partial tail.
local function fold(a,b,s,n)
  for i=1,n-7,8 do
    local x=string.unpack("<i8",s,i)
    a=(a~x)*0x100000001b3
    b=((b<<17)|(b>>47))+x
    b=b*0x9e3779b185ebca87
  end
  for i=n-n%8+1,n do
    local x=s:byte(i)
    a=(a~x)*0x100000001b3
    b=(((b<<17)|(b>>47))+x)*0x9e3779b185ebca87
  end
  return a,b
end
local function seal(a,b,n)return string.format("%016x%016x",a~n,b+n)end
local function digest(s)
  local a,b=fold(0xcbf29ce484222325,0x243f6a8885a308d3,s,#s)
  return seal(a,b,#s)
end
local function key(s)return type(s)=="string" and #s==32 and s:match("^%x+$") and s:lower()==s end
local function scan(file,job)
  local size=file:seek("end")
  local a,b,n=0xcbf29ce484222325,0x243f6a8885a308d3,0
  if job and job.size then
    if size~=job.size then return end
    a,b,n=job.a,job.b,job.n
  end
  if not size or size<1 or size>MAX or file:seek("set",n)~=n then return end
  while n<size do
    local want=math.min(size-n,32768)
    local data=file:read(want)
    if not data or #data~=want then return end
    a,b=fold(a,b,data,#data)
    n=n+want
    if job and n<size and n%SLICE==0 then
      job.size,job.a,job.b,job.n=size,a,b,n
      return false -- unfinished, no file handle retained between ticks
    end
  end
  if file:seek("end")==size then return seal(a,b,n) end
end
local function image(path,job)
  local file=io.open(path,"rb")
  if not file then return end
  local ok,value=pcall(scan,file,job)
  local closed=file:close()
  if ok and closed then return value end
end
local function encode(t)
  if not t then return end
  local data=Boxes.format(t)
  local parsed=Boxes.parse(data)
  if parsed and Boxes.format(parsed)==data then return data end
end
local function profile(slot,auto)
  local id,other=slot:match("^(%d+)/(%d+)_%d$")
  if not id and auto then id,other=slot:match("^(%d+)/(%d+)_AutoSave_%d$") end
  if id and #id==17 and id==other then return digest(id) end
end
local function location(user,save)
  assert(key(user) and key(save))
  return "coop_profile6_"..user.."_"..save..".txt"
end
local function read(name)
  local f=io.open(name,"rb")
  if not f then return end
  local s=f:read(60401)
  f:close()
  return s or ""
end
local function body(user,save,expected,bag)
  local v=table.concat({"NTLC6",user,save,expected,bag},"\n")
  return v.."\n"..digest(v).."\n"
end
local function decode(data,user,save)
  local u,k,h,b=data:match("^NTLC6\n(%x+)\n(%x+)\n(%x+)\n([^\r\n]+)\n%x+\n$")
  if u~=user or k~=save or not key(h) or body(user,save,h,b)~=data then return end
  local items=Boxes.parse(b)
  if items and encode(items)==b then return items,h end
end
local function write(user,save,expected,bag)
  local name=location(user,save)
  local v=body(user,save,expected,bag)
  local prior=read(name)
  if prior then return prior==v end
  local tmp=name..".tmp"
  if read(tmp) then return false end
  local f=io.open(tmp,"wb")
  if not f then return false end
  local ok=f:write(v)
  local closed=f:close()
  if not ok or not closed or read(tmp)~=v or read(name) then return false end
  return os.rename(tmp,name) and read(name)==v or false
end

-- On a Russian Windows installation Unreal can return a UTF-8 FString
-- while the Lua CRT opens narrow paths in Windows-1251. Only use the
-- system-provided spelling of this exact local root, never search for a
-- different profile or accept a second readable spelling of the file.
local cyrillic={
  [0x402]=0x80,[0x403]=0x81,[0x453]=0x83,[0x409]=0x8a,[0x40a]=0x8c,[0x40c]=0x8d,
  [0x40b]=0x8e,[0x40f]=0x8f,[0x452]=0x90,[0x459]=0x9a,[0x45a]=0x9c,[0x45c]=0x9d,
  [0x45b]=0x9e,[0x45f]=0x9f,[0x40e]=0xa1,[0x45e]=0xa2,[0x408]=0xa3,[0x490]=0xa5,
  [0x401]=0xa8,[0x404]=0xaa,[0x407]=0xaf,[0x406]=0xb2,[0x456]=0xb3,[0x491]=0xb4,
  [0x451]=0xb8,[0x454]=0xba,[0x458]=0xbc,[0x405]=0xbd,[0x455]=0xbe,[0x457]=0xbf
}
local function hostPath(path,slot)
  if not path:find("[\128-\255]") then return path end
  local tail="/Voyage/Saved/SaveGames/"..slot..".sav"
  if path:sub(-#tail)~=tail or not os.getenv then return path end
  local root=path:sub(1,-#tail-1)
  local localRoot=os.getenv("LOCALAPPDATA")
  if not localRoot then return path end
  localRoot=localRoot:gsub("\\","/"):gsub("/+$","")
  if root==localRoot then return path end
  if not root:match("^%a:/") or root:find("..",1,true) or utf8.len(root)~=#localRoot then return end
  local i=0
  for _,u in utf8.codes(root) do
    i=i+1
    local byte=u<128 and u or u>=0x410 and u<=0x44f and u-0x350 or cyrillic[u]
    if not byte or localRoot:byte(i)~=byte then return end
  end
  local other,_,code=io.open(path,"rb")
  if other then other:close();return end
  if code==2 then return localRoot..tail end
end

function P.incoming(source,slot,hostAuto)
  local user=profile(slot,hostAuto==true and slot:match("_AutoSave_0$"))
  if not user then return end
  -- Guest import callers supply a path already validated by save_import.
  -- Only the host passes an explicit manual / automatic selection.
  if hostAuto~=nil then source=hostPath(source,slot) end
  if not source then return end
  local save=image(source)
  if save then return {slot=slot,user=user,save=save} end
end
function P.arm(ticket)
  queued=ticket
  if queued then queued.time=os.time() end
end
local function valid(o)return o and o:IsValid()end
local function game(self)
  if not valid(self.game) then self.game=FindFirstOf("VoyageGameStateSubsystem") end
  if valid(self.game) then return self.game end
end
local function state(self)
  local g=game(self)
  if not g or g:HasPendingSaveGame() then return end
  local last=g:GetLastSaveGame()
  if not valid(last) then return end
  local slot=g:GetLastSaveSlotName():ToString()
  if slot=="" or not slot:match("^[%w_/]+$") or last:GetSlotName():ToString()~=slot then return end
  local stamp=last.UE4SSLastSeenUtc.Ticks
  if type(stamp)~="number" or stamp<=0 then return end
  return slot,tostring(stamp),last,g:GetTimeSinceLastSave()
end
function P.new(api)
  local t=queued
  queued=nil
  local watch
  if t and t.user and type(t.slot)=="string" and profile(t.slot)==t.user then
    watch={slot=t.slot,user=t.user,misses=0}
  end
  return setmetatable({api=api,ticket=t,next=0,earlyAt=0,watch=watch},P)
end
local function note(self,s)self.api.log("profile6 "..s)end

-- Only the native import code can arm a restoration. A network packet
-- cannot select a local file or trigger any inventory write.
function P:early(now,role,connected)
  local t=self.ticket
  if not t or now<self.earlyAt then return end
  self.earlyAt=now+.15
  self.first=self.first or now
  if now-self.first>7 or os.time()-t.time>120 then
    self.ticket=nil;note(self,"restore window expired");return
  end
  if not connected then return end
  if role~="C" then self.ticket=nil;return end
  local slot=state(self)
  if not slot then return end
  if t.slot~=slot then self.ticket=nil;note(self,"different imported slot");return end
  if not t.data then
    t.data=read(location(t.user,t.save))
    if not t.data then
      self.ticket=nil;note(self,"no checkpoint for this image, cannot restore guest bag, kept imported contents");return
    end
    t.items,t.expected=decode(t.data,t.user,t.save)
    if not t.items then self.ticket=nil;note(self,"invalid checkpoint");return end
  end
  local current=encode(self.api.bag())
  if not current then return end
  if t.current and t.current~=current then
    self.ticket=nil;note(self,"inventory changed during load");return
  end
  if not t.current then t.current=current;return end
  self.ticket=nil
  if digest(current)~=t.expected then note(self,"imported bag differs, left intact");return end
  local good,ok=pcall(self.api.replace,current,t.items)
  if good and ok and encode(self.api.bag())==encode(t.items) then note(self,"restored verified guest bag")
  else note(self,"restore failed, inspect the local checkpoint") end
end

function P:link()
  self.slot,self.stamp,self.job,self.pending,self.offer=nil,nil,nil,nil,nil
  self.stable,self.bag,self.next,self.user,self.result=nil,nil,0,nil,nil
  if self.watch then self.watch.due,self.watch.misses=nil,0 end
end
-- Only the connected guest tick observes the original imported manual slot.
-- Never follow autosave rotation, search for a replacement or reopen the save.
local function slotExists(slot)
  local gs=StaticFindObject("/Script/Engine.Default__GameplayStatics")
  if valid(gs) then return gs:DoesSaveGameExist(slot,0) end
end
local function observeSlot(self,now,role,slot)
  local w=self.watch
  if role~="C" or not slot or self.ticket then
    w.due,w.misses=nil,0
    return
  end
  if not w.due then w.due=now+5;return end
  if now<w.due then return end
  if now-w.due>5 then w.misses=0 end
  w.due=now+5
  if slot~=w.slot and profile(slot,true)~=w.user then w.misses=0;return end
  local ok,present=pcall(slotExists,w.slot)
  w.misses=ok and present==false and w.misses+1 or 0
  if w.misses>=3 then
    self.watch=nil
    self.api.log("slot7 warning, imported guest slot unavailable. Keep backups and check the slot after closing both games.")
  end
end
local function settled(self,now,span)
  return self.bag and self.stable and now>=self.stable+span
end
local function offer(self,o,now)
  local age=math.ceil(1000*(now-o.at))
  if age<0 or age>OFFER_MS then self.offer=nil;return end
  self.api.send("p6\tS\t"..o.save.."\t"..o.expected.."\t"..age.."\t"..o.token)
  o.due=now+1.5
end
function P:receive(line,role,now)
  if type(line)~="string" or #line>95 then return false end
  if role=="H" then
    local id,token,answer=line:match("^p6\tA\t(%x+)\t(%x+)\t([a-z]+)$")
    if not self.offer or id~=self.offer.save or token~=self.offer.token
        or (answer~="ok" and answer~="skip") then return false end
    self.offer=nil
    local slot=self.slot and (self.slot:match("^%d+/%d+_(%d)$") or self.slot:match("^%d+/%d+_(AutoSave_0)$"))
    local suffix=slot and " for slot "..slot or ""
    note(self,(answer=="ok" and "guest checkpoint confirmed" or "guest checkpoint skipped")..suffix)
    return true
  end
  local id,expected,age,token=line:match("^p6\tS\t(%x+)\t(%x+)\t(%d+)\t([a-f0-9]+)$")
  if role~="C" or not self.user or not key(id) or not key(expected) or #token~=16
      or #age>5 or tonumber(age)>OFFER_MS then return false end
  if self.result and self.result.save==id and self.result.token==token then
    if self.result.expected~=expected then return false end
    self.api.send(self.result.line);return true
  end
  if self.pending or now<(self.acceptAt or 0) then return false end
  self.pending={user=self.user,save=id,token=token,expected=expected,at=now,need=1.25+tonumber(age)/1000,bag=self.bag}
  self.acceptAt=now+1.5
  return true
end
local function guest(self,now,slot)
  -- After the first automatic save, the running game changes its last
  -- slot. A matching autosave can continue an already observed identity.
  -- It cannot establish one or arm a restoration.
  local user=profile(slot)
  if user then
    self.identity=user
  elseif self.identity and profile(slot,true)==self.identity then
    user=self.identity
  end
  if self.user~=user then
    self.pending,self.result,self.bag,self.stable=nil,nil,nil,nil
  end
  self.user=user
  local r=self.pending
  if not user or not r or now<r.at+.55 then return end
  self.pending=nil
  local ok=r.user==user and now-r.at<2 and r.bag==self.bag and settled(self,r.at,r.need)
    and not self.ticket and write(user,r.save,r.expected,self.bag)
  local line="p6\tA\t"..r.save.."\t"..r.token.."\t"..(ok and "ok" or "skip")
  self.result={save=r.save,token=r.token,expected=r.expected,line=line}
  self.api.send(line)
  note(self,ok and "saved local checkpoint" or "skipped unstable or conflicting checkpoint")
end
local function host(self,now,slot,stamp,last,age)
  if not self.stamp then self.stamp,self.slot=stamp,slot;return end
  if self.stamp~=stamp or self.slot~=slot then
    self.stamp,self.slot,self.job,self.offer=stamp,slot,nil,nil
    -- Only the launcher's selectable host saves can produce receipts.
    -- Rotation never reuses a receipt by slot: the exact image must match.
    if not profile(slot,slot:match("_AutoSave_0$")) then return end
    if type(age)~="number" or not (age>=0 and age<=2) or not settled(self,now,age+1.25) then
      note(self,"skipped busy save");return
    end
    local path=last:GetFullSaveGamePath(slot):ToString():gsub("\\","/")
    local ending="/"..slot..".sav"
    if not path:match("^%a:/") or path:sub(-#ending)~=ending or path:find("..",1,true) then
      note(self,"unavailable save path");return
    end
    path=hostPath(path,slot)
    if not path then note(self,"ambiguous save path");return end
    self.job={at=now-age,bag=self.bag,due=now+.35,path=path}
  end
  local o=self.offer
  if o and now>=o.due then offer(self,o,now) end
end
local function work(self,now)
  local job=self.job
  if not job or now<job.due then return end
  if now-job.at>7+.08*math.ceil((job.size or 0)/SLICE) then
    self.job=nil;note(self,"save image timed out");return
  end
  if job.bag~=self.bag or not settled(self,job.at,1) then
    self.job=nil;note(self,"host changed during save");return
  end
  local id=image(job.path,job)
  if id==false then return end
  self.job=nil
  local slot,stamp=state(self)
  if not key(id) or stamp~=self.stamp or slot~=self.slot then
    note(self,"save image unavailable");return
  end
  -- Identical bytes can recur. Only retry an ACK for the same save event.
  self.offer={save=id,expected=digest(job.bag),at=job.at,token=digest(slot..":"..stamp):sub(1,16)}
  offer(self,self.offer,now)
  note(self,"checkpoint offered")
end
function P:tick(now,role,chests)
  if now>=self.next then
    self.next=now+.25
    local slot,stamp,last,age=state(self)
    if self.watch then observeSlot(self,now,role,slot) end
    if not slot then return end
    local bag=not self.ticket and chests:quiet() and encode(self.api.bag()) or nil
    if bag~=self.bag then self.stable,self.bag=now,bag end
    if role=="H" then self.identity=nil;host(self,now,slot,stamp,last,age)
    elseif role=="C" then guest(self,now,slot) end
  end
  if role=="H" then work(self,now) end
end
return P

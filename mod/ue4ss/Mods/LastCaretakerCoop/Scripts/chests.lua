-- Both PCs can have a chest open. Host serialises edits against a limited
-- revision history. The private inventory never goes onto the wire.
local Boxes=require("boxes")
local C={};C.__index=C
local function equal(a,b) return a==b or a and b and a.path==b.path and a.hex==b.hex and a.flags==b.flags and a.n==b.n end
local function like(a,b) return not a or not b or a.path==b.path and a.hex==b.hex and a.flags==b.flags end
local function count(e)return e and e.n or 0 end
local function canon(s)
  local parsed=Boxes.parse(s)
  if parsed and Boxes.format(parsed)==s then return parsed end
end
local function unsigned(n)
  return type(n)=="string" and #n<=15 and n:match("^%d+$") and tonumber(n)
end
local function format(t)
  if not t then return end
  local s=Boxes.format(t)
  if #s<=60000 and canon(s) then return s end
end
-- Diff is computed against the exact base version sent by the host.
function C.merge(base,mine,theirs,cap)
  local out,slots,order,extra={},{},{},{}
  for k,v in pairs(mine) do out[k]=v end
  for _,t in ipairs({base,theirs})do
    for k in pairs(t)do if not slots[k] then slots[k]=true;order[#order+1]=k end end
  end
  table.sort(order)
  for _,k in ipairs(order)do
    local a,m,b=base[k],mine[k],theirs[k]
    if not equal(a,b) then
      if equal(a,m) then out[k]=b
      elseif not a and b and m and not like(m,b) then extra[#extra+1]=b
      elseif like(a,b) and like(a,m) and like(m,b) then
        local n=count(m)+count(b)-count(a)
        if n<0 then return nil,"double withdrawal" end
        if n==0 then out[k]=nil
        elseif not a and m and b then
          -- Do not exceed stack limits or coalesce two unique items.
          extra[#extra+1]=b
        else
          local e=m or b
          if n>1000000 then return nil,"stack" end
          if n>math.max(count(m),count(b)) then
            extra[#extra+1]={path=e.path,n=n-count(m),hex=e.hex,flags=e.flags}
          else out[k]={path=e.path,n=n,hex=e.hex,flags=e.flags} end
        end
      else return nil,"overlap" end
    end
  end
  local index=0
  for _,v in ipairs(extra)do
    while index<cap and out[index] do index=index+1 end
    if index>=cap then return nil,"full" end
    out[index]=v
  end
  return out
end
local function data(self,h)return format(self.api.read(h)) end
local function save(self,h,s)
  if data(self,h)==s then return true end
  local want=canon(s)
  return want and self.api.write(h,want)==true and data(self,h)==s
end
function C.new(api)
  return setmetatable({api=api,boxes={},parked={},host=false,serial=os.time()*1000,due=0},C)
end
function C:add(k,h)
  local b=self.boxes[k] or self.parked[k] or {rev=0,history={},lastSeq=0,watch=0}
  b.h,b.at,b.query=h,self.api.now()+1,0
  self.parked[k],self.boxes[k]=nil,b
end
function C:remove(k)
  local b=self.boxes[k]
  if not b then return end
  if self.host then
    self.parked[k]={rev=b.rev,lastSeq=b.lastSeq,lastResult=b.lastResult,watch=0,history={},blocked=b.blocked}
  elseif b.pending or b.blocked then
    b.h=nil;self.parked[k]=b
  end
  self.boxes[k]=nil
end
function C:reset(host)
  self.host=host;self.due=0;self.parked={}
  local prev=self.boxes;self.boxes={}
  for k,b in pairs(prev)do self:add(k,b.h) end
end
local function send(self,k,b,n,outcome)
  if b.current then self.api.send("c","S",k,b.rev,n or 0,outcome or "sync",b.current) end
end
local function current(self,k,b,d)
  if b.current==d then return false end
  b.current=d;b.rev=b.rev+1;b.history[b.rev]=d;b.history[b.rev-12]=nil
  return true
end
local function sendEdit(self,k,b,prev,cur,now,proof)
  if b.pending then return end
  self.serial=self.serial+1
  local p={seq=self.serial,revision=b.rev,prev=prev,cur=cur,proof=proof,at=now+1.2}
  b.pending=p
  self.api.send("c","E",k,p.seq,p.revision,p.cur)
end
local function client(self,k,b,d,now)
  local p=b.pending
  if p then
    if now>p.at then
      p.at=now+2
      self.api.send("c","E",k,p.seq,p.revision,p.cur)
    end
    return
  end
  if not b.base then
    b.initial=b.initial or d
    if now>=b.query then self.api.send("c","Q",k);b.query=now+1.3 end
  elseif b.base~=d then
    sendEdit(self,k,b,b.base,d,now,b.bag)
  else
    if now>=b.query then self.api.send("c","Q",k);b.query=now+8 end
    if not self.bagRead then
      self.bagRead=true
      self.proof=self.api.bag and self.api.bag() or nil
    end
    b.bag=self.proof
  end
end
function C:tick(now)
  if now<self.due then return end
  self.due=now+.16; self.bagRead=false
  for k,b in pairs(self.boxes)do
    if now>=b.at and not b.blocked then
      local near=(self.api.distance(b.h) or 1e9)<1600
      local open=near or b.pending or b.watch>now
      b.at=now+(open and .15 or 1)
      if open then
        local d=data(self,b.h)
        if d then
          if self.host then
            if current(self,k,b,d) and b.watch>now then send(self,k,b) end
          else client(self,k,b,d,now) end
        end
      elseif not self.host then b.base,b.initial,b.bag=nil,nil,nil;b.query=0 end
    end
  end
end
function C:snapshot()
  for k,b in pairs(self.boxes)do
    if self.host and b.watch>self.api.now() then
      local d=data(self,b.h);if d then current(self,k,b,d);send(self,k,b) end
    end
  end
end
local function fail(self,k,b,reason)
  b.blocked=true;self.api.log("chest4 suspended "..k.." "..reason)
  return false
end
function C:receive(f)
  local k,op=f[3],f[2]
  local b=k and self.boxes[k]
  if not b or b.blocked or #k>400 then return false end
  local now=self.api.now()
  if self.host then
    if op~="Q" and op~="E" then return false end
    local d=data(self,b.h)
    if not d then return false end
    current(self,k,b,d)
    if op=="Q" and #f==3 then
      b.watch=now+14; b.at=now
      send(self,k,b);return true
    end
    if op~="E" or #f~=6 then return false end
    local seq,rev,change=unsigned(f[4]),unsigned(f[5]),canon(f[6])
    if not seq or seq==0 or not rev or not change then return false end
    if seq<=b.lastSeq then
      if seq==b.lastSeq and b.lastResult then send(self,k,b,seq,b.lastResult) end
      return false
    end
    b.watch=now+14
    local base=b.history[rev] and canon(b.history[rev])
    local desired=base and C.merge(base,canon(d),change,self.api.cap(b.h))
    local combined=format(desired)
    local status="deny"
    if combined and save(self,b.h,combined) then current(self,k,b,combined);status="ok"
    elseif data(self,b.h)~=d then return fail(self,k,b,"write verification") end
    b.lastSeq,b.lastResult=seq,status
    self.api.log("chest4 "..status.." seq="..seq.." rev="..b.rev)
    send(self,k,b,seq,status);return true
  end
  if op~="S" or #f~=7 then return false end
  local rev,ack,status,d=unsigned(f[4]),unsigned(f[5]),f[6],f[7]
  if not rev or rev<1 or not ack or rev<b.rev or (rev==b.rev and b.base and b.base~=d) or not canon(d) then return false end
  local p=b.pending
  if p then
    if ack~=p.seq or (status~="ok" and status~="deny") then return false end
  elseif ack~=0 or status~="sync" or not b.initial then return false end
  local before=data(self,b.h); if not before then return false end
  local anchor=p and p.cur or b.base or b.initial
  local target=d
  if p and status=="deny" then
    -- Revert only a proven, exact local transfer. Never infer a player's
    -- backpack from remote quantities or touch unrelated or changed slots.
    if before~=p.cur or not self.api.undo or not p.proof then
      return fail(self,k,b,"conflict without transfer proof")
    end
    -- The inventory is never changed until the authoritative chest has
    -- been applied. Compensate the chest if the local inverse fails.
    if not save(self,b.h,d) then return fail(self,k,b,"conflict chest write") end
    local pass,undone=pcall(self.api.undo,p.proof,canon(p.prev),canon(p.cur))
    if not pass or not undone then
      local restored=save(self,b.h,before)
      return fail(self,k,b,"unconfirmed inverse, chest restored="..tostring(restored))
    end
    self.api.log("chest4 conflict reversed "..ack)
  end
  if before~=anchor then
    if not p and b.base then
      -- A new host update arrived before the UI edit could be polled.
      sendEdit(self,k,b,anchor,before,now,b.bag);return true
    end
    local rebased=C.merge(canon(anchor),canon(d),canon(before),self.api.cap(b.h))
    target=format(rebased)
    if not target then return fail(self,k,b,"edits while waiting") end
  end
  if not (p and status=="deny") and not save(self,b.h,target) then return fail(self,k,b,"client write verification") end
  b.pending,b.base,b.rev,b.initial,b.query=nil,d,rev,d,now+8
  if target~=d then sendEdit(self,k,b,d,target,now,nil)
  else b.bag=self.api.bag and self.api.bag() or nil end
  return true
end
return C

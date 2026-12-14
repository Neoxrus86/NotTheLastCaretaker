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
local function fail(self,k,b,reason)
  b.blocked=true;self.api.log("chest4 suspended "..k.." "..reason)
  return false
end
local function save(self,h,s)
  if data(self,h)==s then return true end
  local want=canon(s)
  return want and self.api.write(h,want)==true and data(self,h)==s
end
-- A transport can reconnect while both game worlds stay alive. Give the
-- loaded world an identity independent of the TCP session and the save slot.
-- These ephemeral IDs fence stale messages. They are not player identities.
local generation=0
local function newId()
  generation=generation+1
  return string.format("%d-%d-%d",os.time(),math.floor(os.clock()*1000000)%1000000000,generation)
end
local function validId(v)
  return type(v)=="string" and #v<=40 and v:match("^%d+%-%d+%-%d+$") and v
end
local function sessionOwner(v)
  return type(v)=="string" and #v<=52 and validId(v:match("^([%d%-]+)%.%d+$"))
end
function C.new(api)
  local id=newId()
  return setmetatable({api=api,boxes={},parked={},host=false,serial=os.time()*1000,due=0,
    instance=id,link=0,session=id..".0"},C)
end
function C:add(k,h)
  local b=self.boxes[k] or self.parked[k] or {rev=0,history={},lastSeq=0,watch=0}
  b.check=nil
  if not self.host and b.h~=h and (b.pending or b.unsent or b.primeCheck) then
    -- Streaming can recreate the old native inventory before the receipt
    -- arrives. Its contents are not a second player edit or a cancellation.
    b.reloaded=data(self,h) or false
    b.resume=true
  end
  b.h,b.at,b.query,b.supply=h,self.api.now()+1,0,nil
  self.parked[k],self.boxes[k]=nil,b
end
function C:remove(k)
  local b=self.boxes[k]
  if not b then return end
  if self.host then
    self.parked[k]={rev=b.rev,lastSeq=b.lastSeq,lastResult=b.lastResult,watch=0,
      history={},blocked=b.blocked,viewer=b.viewer,receipts=b.receipts,owners=b.owners}
  elseif b.pending or b.blocked or b.unsent or b.primeCheck then
    b.h=nil;self.parked[k]=b
  end
  self.boxes[k]=nil
end
function C:reset(host)
  self.link=self.link+1
  if self.host~=host then
    -- Switching roles is not a continuation of the old session.
    self.instance=newId()
    self.parked={}
    local prev=self.boxes;self.boxes={}
    for k,b in pairs(prev)do self:add(k,b.h) end
  end
  self.host,self.due,self.session=host,0,self.instance.."."..self.link
  self.proof,self.bagRead=nil,false
  for _,list in ipairs({self.boxes,self.parked}) do
    for _,b in pairs(list)do
      b.viewer,b.watch,b.query=nil,0,0
      if not host and (b.pending or b.base or b.initial) then
        -- Keep the *previous* base even when the item moved just before the
        -- 160 ms poll. The first snapshot must not overwrite an unseen edit.
        b.resume=true
        b.at=self.api.now()
      end
    end
  end
end
local function send(self,k,b,n,outcome)
  if b.current and b.viewer then
    self.api.send("c","S",k,b.rev,n or 0,outcome or "sync",b.current,self.instance,b.viewer)
  end
end
local function current(self,k,b,d)
  if b.current==d then return false end
  b.current=d;b.rev=b.rev+1;b.history[b.rev]=d;b.history[b.rev-12]=nil
  return true
end
local function query(self,k,b)
  self.api.send("c","Q",k,self.session,b.pending and b.pending.seq or 0)
end
local function transmit(self,k,b,p)
  self.api.send("c","E",k,p.seq,p.revision,p.cur,b.authority,self.session)
end
local function sendEdit(self,k,b,prev,cur,now,proof)
  if b.pending then return end
  -- A recipe can debit the same item that the backpack just received
  -- from another source. Matching counts alone cannot prove a transfer.
  if b.primeCheck or (b.craftUntil and now<=b.craftUntil) then proof=nil end
  b.primeCheck,b.unsent=nil,nil
  self.serial=self.serial+1
  local p={seq=self.serial,revision=b.rev,prev=prev,cur=cur,proof=proof,at=now+1.2}
  b.pending=p
  transmit(self,k,b,p)
end
local function client(self,k,b,d,now)
  local p=b.pending
  if p and b.reloaded==nil then p.followup=(d~=p.cur and d or nil) end
  if b.resume then
    if now>=b.query then query(self,k,b);b.query=now+1.3 end
    return
  end
  if p then
    if now>p.at then
      p.at=now+2
      transmit(self,k,b,p)
    end
    return
  end
  if not b.base then
    b.initial=b.initial or d
    b.unsent=d~=b.initial and d or nil
    -- CurrentInventories can also list untouched, out-of-range chests.
    -- Release their checkpoint interlock after a full observation window.
    if not b.unsent and b.craftUntil and now>b.craftUntil then b.primeCheck=nil end
    if now>=b.query then query(self,k,b);b.query=now+1.3 end
  elseif b.base~=d then
    sendEdit(self,k,b,b.base,d,now,b.bag)
  else
    b.primeCheck,b.unsent=nil,nil
    if now>=b.query then query(self,k,b);b.query=now+8 end
    if not self.bagRead then
      self.bagRead=true
      self.proof=self.api.bag and self.api.bag() or nil
    end
    b.bag=self.proof
  end
end
-- The normal proximity watch is insufficient for automatic crafting.
-- An explicit pre-queue hook also captures the original base if a job
-- starts before the first host reply. Ordinary changes still use C.merge.
function C:source(k,h,now,prime,paired)
  local b=self.boxes[k]
  if self.host or not b or b.blocked or not h or b.h~=h then return false end
  local active=b.supply and b.supply>now
  b.supply=now+4
  if not active or prime then b.at=now end
  if prime then
    -- Guard first. A missed callback or an unreadable inventory cannot prove
    -- that a matching change in the backpack was an ordinary transfer.
    local last,prior,p=b.craftUntil,b.primeCheck,b.pending
    local oldGuard=p and p.recipe
    b.check=nil
    b.craftUntil,b.primeCheck=b.supply,true
    if p then p.recipe=true end
    local cold=not p and not b.base and not b.initial and not b.resume
    local before=(cold or paired) and data(self,h)
    if cold then
      b.initial=before
      if not b.initial then return fail(self,k,b,"cannot verify pre-craft inventory") end
      b.query=0
    end
    if paired and before then
      b.check={}
      return true,{check=b.check,session=self.session,before=before,at=now,
        last=last,prior=prior,seq=p and p.seq,oldGuard=oldGuard}
    end
  end
  return true
end
-- Disarm only this call's guard after a full, unchanged read of the SAME
-- chest. Never restore a proof, invoke undo or modify any inventory here.
function C:readback(k,h,now,token)
  local b=self.boxes[k]
  if self.host or not token or not b or b.blocked or b.h~=h or not b.check
     or b.check~=token.check or self.session~=token.session
     or now<token.at or now-token.at>.4 then return false end
  b.check=nil
  local p=b.pending
  if (p and p.seq)~=token.seq or data(self,h)~=token.before then return false end
  b.craftUntil,b.primeCheck=token.last,token.prior
  if p then p.recipe=token.oldGuard end
  return true
end
function C:tick(now)
  if now<self.due then return end
  self.due=now+.16; self.bagRead=false
  for k,b in pairs(self.boxes)do
    if now>=b.at and not b.blocked then
      local near=(self.api.distance(b.h) or 1e9)<1600
      local open=near or b.pending or b.resume or b.unsent or b.primeCheck or b.watch>now or (b.supply and b.supply>now)
      b.at=now+(open and .15 or 1)
      if open then
        local d=data(self,b.h)
        if d then
          if self.host then
            if current(self,k,b,d) and b.watch>now then send(self,k,b) end
          else client(self,k,b,d,now) end
        end
      elseif not self.host and (b.base or b.initial) then
        -- Leaving range can happen between two polls. Drop the base only
        -- after a final clean read. Preserve an unconfirmed first debit.
        local d=data(self,b.h)
        if d and d==(b.base or b.initial) then
          b.base,b.initial,b.bag=nil,nil,nil;b.query=0
        elseif d then client(self,k,b,d,now) end
      end
    end
  end
end
function C:quiet()
  for _,list in ipairs({self.boxes,self.parked})do
    for _,b in pairs(list)do
      if b.pending or b.blocked or b.resume or b.unsent or b.primeCheck then return false end
    end
  end
  return true
end
function C:snapshot()
  for k,b in pairs(self.boxes)do
    if self.host and b.watch>self.api.now() then
      local d=data(self,b.h);if d then current(self,k,b,d);send(self,k,b) end
    end
  end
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
    if op=="Q" and #f==5 then
      local owner,want=sessionOwner(f[4]),unsigned(f[5])
      if not owner or not want then return false end
      b.viewer,b.watch,b.at=f[4],now+14,now
      local receipt=b.receipts and b.receipts[owner]
      if receipt and want>0 and receipt.seq==want then
        send(self,k,b,want,receipt.result)
      else send(self,k,b) end
      return true
    end
    local owner=sessionOwner(f[8])
    if op~="E" or #f~=8 or not owner or f[7]~=self.instance or f[8]~=b.viewer then return false end
    local seq,rev,change=unsigned(f[4]),unsigned(f[5]),canon(f[6])
    if not seq or seq==0 or not rev or not change then return false end
    local receipt=b.receipts and b.receipts[owner]
    if receipt and seq<=receipt.seq then
      if seq==receipt.seq and rev==receipt.rev and f[6]==receipt.body then
        send(self,k,b,seq,receipt.result)
      end
      return false
    end
    b.watch=now+14
    local base=b.history[rev] and canon(b.history[rev])
    local desired=base and C.merge(base,canon(d),change,self.api.cap(b.h))
    local combined=format(desired)
    local status="deny"
    if combined and save(self,b.h,combined) then current(self,k,b,combined);status="ok"
    elseif data(self,b.h)~=d then return fail(self,k,b,"write verification") end
    if not b.receipts then b.receipts,b.owners={},{} end
    if not receipt then
      b.owners[#b.owners+1]=owner
      if #b.owners>8 then b.receipts[table.remove(b.owners,1)]=nil end
    end
    b.receipts[owner]={seq=seq,rev=rev,result=status,body=f[6]}
    b.lastSeq,b.lastResult=seq,status
    self.api.log("chest4 "..status.." seq="..seq.." rev="..b.rev)
    send(self,k,b,seq,status);return true
  end
  if op~="S" or #f~=9 or f[9]~=self.session or not validId(f[8]) then return false end
  local rev,ack,status,d=unsigned(f[4]),unsigned(f[5]),f[6],f[7]
  if not rev or rev<1 or not ack or not canon(d) then return false end
  local p=b.pending
  local sync=ack==0 and status=="sync"
  if p then
    if not (b.resume and sync) and
        (ack~=p.seq or (status~="ok" and status~="deny")) then return false end
  elseif not sync or not b.initial then return false end
  local before=data(self,b.h); if not before then return false end
  if b.authority and b.authority~=f[8] then
    if not sync then return false end
    if p or before~=(b.base or b.initial) then
      return fail(self,k,b,"different host world with unconfirmed changes")
    end
    b.rev,b.base,b.initial,b.bag=0,nil,before,nil
  end
  if rev<b.rev or (rev==b.rev and b.base and b.base~=d) then return false end
  b.authority,b.resume=f[8],nil
  if p and sync then
    -- Same running host, no receipt. Retry the original operation ID and
    -- original base revision. A coincident local change is not an ACK.
    p.at=now+1.2
    transmit(self,k,b,p)
    return true
  end
  local anchor=p and p.cur or b.base or b.initial
  if b.reloaded~=nil then
    if p and status=="ok" then
      if p.followup then
        if before~=p.followup then return fail(self,k,b,"post-edit inventory changed during reload") end
      elseif before==p.cur or before==d or (before==b.reloaded and before==p.prev) then
        -- The paid edit is in d. A stale clone of p.prev must never be
        -- merged as a positive delta against the already debited p.cur.
        anchor=before
      else return fail(self,k,b,"unknown inventory after reload") end
    elseif not p and (not b.unsent or b.unsent~=before) then
      return fail(self,k,b,"unconfirmed craft during reload")
    end
  end
  local target=d
  if p and status=="deny" then
    -- Revert only a proven, exact local transfer. Never infer a player's
    -- backpack from remote quantities or touch unrelated or changed slots.
    if before~=p.cur or p.recipe or not self.api.undo or not p.proof then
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
  b.unsent,b.primeCheck,b.reloaded=nil,nil,nil
  if target~=d then sendEdit(self,k,b,d,target,now,nil)
  else b.bag=self.api.bag and self.api.bag() or nil end
  return true
end
return C

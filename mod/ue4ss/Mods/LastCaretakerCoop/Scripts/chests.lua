-- Both PCs can have a chest open. Host serialises edits against a limited
-- revision history. The private inventory never goes onto the wire.
local Boxes=require("boxes")
local D=require("coop_diag")
local C={};C.__index=C
local WATCH,MAX_SENDS=14,8
local function equal(a,b) return a==b or a and b and a.path==b.path and a.hex==b.hex and a.flags==b.flags and a.n==b.n end
local function like(a,b) return not a or not b or a.path==b.path and a.hex==b.hex and a.flags==b.flags end
local function count(e)return e and e.n or 0 end

-- No native calls in the trace. Keys and sequence numbers are the shared
-- protocol primitives; never derive a reference from a native address.
local function ref(n)return n and n~=0 and D.ref(n) or 0 end
local function num(n)return type(n)=="number" and n>=0 and n<=2147483647 and math.floor(n) or -1 end
local function item(e)
  local path=type(e)=="table" and rawget(e,"path")
  local name=type(path)=="string" and path:match("([^./]+)$")
  return name and D.item(name) or 0
end
local resultCode={ok=1,deny=2,fault=3}
local stopped={
  ["unconfirmed local build"]=1,
  ["unverified initial contents"]=2,
  ["different build host"]=3,
  ["unsubmitted edit on replaced chest"]=4,
  ["unverified transfer on reopen"]=5,
  ["peer transfer before reopen"]=6,
  ["ambiguous unavailable transfer peer"]=7,
  ["unverified edit at idle unload"]=8,
  ["unverified queued transfer"]=9,
  ["unverified transfer after read gap"]=10,
  ["changed queued transfer"]=11,
  ["uncertain transfer readback"]=12,
  ["transfer unsettled"]=13,
  ["transfer reversal failed"]=14,
  ["unconfirmed initial withdrawal"]=15,
  ["deposit from unsettled withdrawal"]=16,
  ["deposit from unsettled transfer"]=17,
  ["unsettled deposit via backpack"]=18,
  ["reopen changed or expired"]=19,
  ["unverified pre-craft inventory on reopen"]=20,
  ["cannot verify pre-craft inventory"]=21,
  ["unconfirmed transfer during initial sync"]=22,
  ["write verification"]=23,
  ["host write unconfirmed"]=24,
  ["different host world with unconfirmed changes"]=25,
  ["different host world"]=26,
  ["changed chest on reopen"]=27,
  ["changed transfer on reopen"]=28,
  ["replaced chest during pending edit"]=29,
  ["post-edit inventory changed during reload"]=30,
  ["unknown inventory after reload"]=31,
  ["unconfirmed craft during reload"]=32,
  ["conflict without transfer proof"]=33,
  ["backpack changed during pending edit"]=34,
  ["edits while waiting"]=35,
  ["unverified return"]=36,
  ["client write verification"]=37,
  ["unconfirmed inverse, chest restored=false"]=38,
  ["unconfirmed inverse, chest restored=true"]=39,
}
local function waitMs(p,now)
  if type(now)~="number" or type(p.expires)~="number" then return -1 end
  return num((now+WATCH-p.expires)*1000+.5)
end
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
local function fail(self,k,b,reason,seq)
  if not b.blocked then
    local p=b.pending or b.pair or b.rest
    D.event("chest","blocked",ref(k),ref(seq or type(p)=="table" and p.seq),stopped[reason] or 0,num(b.rev))
  end
  b.blocked=true;self.api.log("chest4 suspended "..k.." "..reason)
  return false
end
local function save(self,h,s,expected)
  local before=data(self,h)
  if not before or expected and before~=expected then return false end
  if before==s then return true end
  local want=canon(s)
  if not want then return false end
  -- xa.write rechecks this preimage before its first native mutation.
  local prior=h.observed
  if prior and prior~=before then return false end
  h.observed=before
  local ok,written=pcall(self.api.write,h,want)
  h.observed=prior
  return ok and written==true and data(self,h)==s
end
local function sameNative(t,h)
  return h and rawequal(t.h,h) and rawequal(t.inv,h.inv) and rawequal(t.a,h.a)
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
  if type(v)~="string" or #v>52 then return end
  local owner,link=v:match("^([%d%-]+)%.(%d+)$")
  local n=unsigned(link)
  if validId(owner) and n and tostring(n)==link then return owner,n end
end
-- There is one remote player for the entire world. A delayed Q must never
-- reopen an older link, including on a chest the current peer has not seen.
local function watch(self,session)
  local owner,link=sessionOwner(session)
  if not owner or self.retired[owner] then return end
  if self.viewer==session then return owner end
  if self.owner==owner and link<=self.lastLink then return end
  if self.owner and self.owner~=owner then self.retired[self.owner]=true end
  self.owner,self.lastLink,self.viewer=owner,link,session
  for _,list in ipairs({self.boxes,self.parked})do
    for _,b in pairs(list)do b.viewer,b.watch=nil,0 end
  end
  return owner
end
function C.new(api)
  local id=newId()
  return setmetatable({api=api,boxes={},parked={},host=false,serial=os.time()*1000,due=0,
    instance=id,link=0,session=id..".0",retired={}},C)
end
-- A locally built, empty player box can be filled before the one-second
-- inventory warmup (or while disconnected). Observe the empty preimage
-- once. Never infer emptiness or overwrite an unverified first deposit.
local function observeNew(self,k,b)
  local p=b.creating
  if p.failed or not rawequal(p.handle,b.h) or not rawequal(p.inv,b.h.inv) or not rawequal(p.actor,b.h.a) then
    p.failed=true
    return fail(self,k,b,"unconfirmed local build")
  end
  if p.waitEmpty then
    local d=data(self,b.h)
    if not d then return end
    if d~="-" then p.failed=true;return fail(self,k,b,"unverified initial contents") end
    b.initial,p.waitEmpty=d,nil
  end
  -- g A can be the last packet before another disconnect. Until the first
  -- authoritative state, the box has no chest generation of its own yet.
  if p.confirmed then
    local room=p.current()
    if not room then return end
    if p.room~=room then return fail(self,k,b,"different build host") end
    b.at=0
    return true
  end
end
-- During guest warmup the profile can be ready before the shared world.
-- Retain plain snapshots only. The normal scanner must still recognize
-- the exact same component and public key before any snapshot is used.
function C:observeStart(k,h)
  if self.host or self.boxes[k] or self.parked[k] or self.start and self.start.items[k] then return end
  local id=self.api.chestId(h)
  local state=id and data(self,h)
  if not state then return end
  if not self.start then
    local bag,address=self.api.bag(true)
    local stamp=format(bag)
    if not address or not stamp then return end
    self.start={bag=stamp,id=address,items={},n=0}
  end
  local r=self.start
  if r.n<32 then r.items[k]={id=id,stock=state};r.n=r.n+1 end
end
-- The last clean image is local evidence, never a revision an edit can
-- spend. A guest can return while disconnected or open a streamed-in
-- chest before the first poll. Keep native identity and a *private* bag
-- image so the first changed sample cannot pass for a clean starting point.
-- Only player-built storage has a private, reversible bag transfer.
-- Fishing containers and generated loot can change while nobody is present.
local function playerStorage(k,h)
  local kind=k:match(":(BP_[%w_]+_C)$")
  if not kind then
    local ok,n=pcall(function()return h.a:GetClass():GetFName():ToString()end)
    if not ok then return false end
    kind=n
  end
  return type(kind)=="string" and kind:match("^BP_Inventory_PlayerBox[%w_]*_C$")~=nil
end
local function rest(self,b,d)
  local h=b.h
  local bag,id
  if self.api.bag then bag,id=self.api.bag(true) end
  b.rest={h=h,a=h.a,inv=h.inv,id=self.api.chestId and self.api.chestId(h),
          stock=d,bag=format(bag),bagId=id}
end
local function unchanged(self,b,r)
  return sameNative(r,b.h) and (not self.api.chestId or r.id and r.id==self.api.chestId(b.h))
end
local beforeRemoval
function C:add(k,h,proposal)
  local b=self.boxes[k] or self.parked[k] or {rev=0,history={},lastSeq=0,watch=0}
  if self.boxes[k] and not rawequal(b.h,h) then
    beforeRemoval(self,k,b,self.api.now())
    -- A new native inventory cannot inherit the previous preimages. Keep
    -- the receipt ledger so an already committed operation stays idempotent.
    if self.host then b.current,b.history=nil,{}
    elseif not b.pending and not b.pair and not b.blocked and not b.unsent and not b.primeCheck and not b.creating then
      -- A newly loaded clone may contain the pre-save stock. Its contents
      -- are not a player edit against the previous component's revision.
      b.base,b.initial,b.resume,b.bag,b.bagId,b.closeRead=nil,nil,nil,nil,nil,nil
      b.bagH,b.bagInv,b.bagActor=nil,nil,nil
    end
  end
  if b.closed and not sameNative(b.closed,h) then fail(self,k,b,"unsubmitted edit on replaced chest") end
  b.closed,b.check=nil,nil
  if self.start and not proposal and not b.h then
    local r=self.start.items[k]
    if r then
      r.bag,r.bagId=self.start.bag,self.start.id
      b.early=r
      self.start.items[k]=nil
    end
  end
  if b.pair then
    local t=b.pair
    local original=t.wait and (k==t.src and t.lh or t.rh) or b.h
    if not rawequal(original,h) then t.streamed=true end
  end
  if not self.host and b.h~=h and (b.pending or b.unsent or b.primeCheck) then
    -- Streaming can recreate the old native inventory before the receipt
    -- arrives. Its contents are not a second player edit or a cancellation.
    b.reloaded=data(self,h) or false
    b.resume=true
  end
  b.h,b.at,b.query,b.supply=h,self.api.now()+1,0,nil
  self.parked[k],self.boxes[k]=nil,b
  if not self.host and not proposal and self.api.chestId and not b.early and not b.creating
     and playerStorage(k,h)
     and not b.base and not b.initial and not b.pending and not b.pair and not b.blocked
     and not b.unsent and not b.rest then
    rest(self,b,data(self,h))
  end
  if proposal and not self.host and k:match("^newC%-?%d+:BP_Inventory_PlayerBox[%w_]*_C$") then
    b.creating,proposal.waitEmpty,proposal.handle,proposal.inv,proposal.box=proposal,true,h,h.inv,b
    if b.base or b.initial or b.pending or b.pair or b.blocked or b.reloaded~=nil then
      proposal.failed=true
    end
    observeNew(self,k,b)
  end
end
function C:remove(k)
  local b=self.boxes[k]
  if not b then return end
  beforeRemoval(self,k,b,self.api.now())
  if self.host then
    self.parked[k]={rev=b.rev,lastSeq=b.lastSeq,lastResult=b.lastResult,watch=0,
      history={},blocked=b.blocked,viewer=b.viewer,receipts=b.receipts,owners=b.owners,cut=b.cut}
  elseif b.pending or b.pair or b.blocked or b.unsent or b.primeCheck or b.creating then
    if b.creating then b.creating.failed=true end
    b.h=nil;self.parked[k]=b
  end
  self.boxes[k]=nil
end
function C:reset(host)
  self.relayReceipt,self.start,self.viewer=nil,nil,nil
  self.link=self.link+1
  D.event("chest","link",host and 1 or 2,num(self.link))
  if self.host~=host then
    -- Switching roles is not a continuation of the old session.
    self.instance=newId()
    self.owner,self.lastLink,self.retired,self.authority=nil,nil,{},nil
    self.parked={}
    self.host=host
    local prev=self.boxes;self.boxes={}
    for k,b in pairs(prev)do self:add(k,b.h) end
  end
  self.host,self.due,self.session=host,0,self.instance.."."..self.link
  self.proof,self.bagRead=nil,false
  for _,list in ipairs({self.boxes,self.parked}) do
    for _,b in pairs(list)do
      b.viewer,b.watch,b.query=nil,0,0
      if not host and b.rest and b.rest.stock then
        -- The player could have returned, used this box and gone away
        -- again while there were no polling ticks. Check once even far away.
        b.rest.probe=true
        b.at=self.api.now()
      end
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
  if not b.viewer or b.viewer~=self.viewer then return end
  if outcome=="fault" then
    D.add("chest","reply_fault")
    -- No authoritative postimage exists. The placeholder is never applied.
    self.api.send("c","S",k,b.rev,n,"fault","-",self.instance,b.viewer)
  elseif b.current and not b.blocked then
    if n and n>0 then D.add("chest","reply") end
    self.api.send("c","S",k,b.rev,n or 0,outcome or "sync",b.current,self.instance,b.viewer)
  end
end
-- Pair exactly one withdrawal with one matching deposit. No ambiguous
-- identities, repacks, multi-slot recipes or private inventory inference.
local function single(prev,cur)
  if prev==cur then return end
  local a,b=canon(prev),canon(cur)
  local slot
  for k,v in pairs(a)do
    if not equal(v,b[k]) then
      if slot or not like(v,b[k]) then return end
      slot=k
    end
  end
  for k in pairs(b)do if not a[k] then if slot then return end;slot=k end end
  if slot then
    local before=count(a[slot])
    return {slot=slot,n=count(b[slot])-before,e=a[slot] or b[slot],before=before}
  end
end
-- Only plain public deltas reach this helper. A missing or complex change
-- has no verified stack counts. Never try to parse the same delta twice.
local function counts(d)
  if type(d)~="table" then return -1,-1 end
  local before,n=rawget(d,"before"),rawget(d,"n")
  if math.type(before)~="integer" or math.type(n)~="integer" or before<0 or before>1000000
    or n==0 or n < -before or n>1000000-before then return -1,-1 end
  return before,before+n
end
local function amounts(d)
  local before,after=counts(d)
  local id=before>=0 and item(rawget(d,"e")) or 0
  if id==0 then return 0,-1,-1 end
  return id,before,after
end
local function observed(previous,current)
  if previous==current or type(previous)~="string" or type(current)~="string" then return 0,-1,-1 end
  local ok,d=pcall(single,previous,current)
  return amounts(ok and d)
end
local function current(self,k,b,d,commit)
  if b.current==d then return false end
  if b.current and not commit then
    D.event("chest","h_change",ref(k),num(b.rev+1),observed(b.current,d))
  end
  b.current=d;b.rev=b.rev+1;b.history[b.rev]=d;b.history[b.rev-12]=nil
  return true
end
local function query(self,k,b,pair)
  local p=pair or b.pending
  if not p and b.rest and b.rest.seq then
    self.api.send("c","Q",k,self.session,b.rest.seq,"R")
    return
  end
  if p and p.closed then
    -- A delayed original could arrive between Q and E? / T?. Revoke
    -- permission to commit this sequence with the first such query.
    self.api.send("c","Q",k,self.session,p.seq,"?")
  else
    self.api.send("c","Q",k,self.session,b.pending and b.pending.seq or 0)
  end
end
local function revoked(b,owner,seq)
  return b.cut and b.cut.owner==owner and seq<=b.cut.seq
end
-- E? / T? request a final decision without permission to write. If a
-- matching receipt exists, replay it. Otherwise remember a denial under
-- exactly this sequence and payload so an overtaken E / T cannot commit.
local function expire(self,p,op,now,stale)
  if not p.closed and (stale or now>=p.expires or (p.sent or 0)>=MAX_SENDS) then
    p.closed=true
    D.event("chest","receipt_only",ref(p.seq),op=="E" and 1 or 2,
      stale and 1 or now>=p.expires and 2 or 3,p.sent or 0,waitMs(p,now))
    self.api.log("chest7 receipt only "..op.." seq="..p.seq)
  end
end
local function recheck(self,k,b,now)
  local p=b.pending
  local delay=1.3
  if p then
    expire(self,p,"E",now,not sameNative(p,b.h))
    if not p.delay then D.event("chest","e_recheck",ref(p.seq),ref(k),p.sent or 0,waitMs(p,now)) end
    D.add("chest","e_query")
    if not p.delay then self.api.log("chest7 checking receipt seq="..p.seq) end
    delay=p.delay or delay
    p.delay=math.min(8,delay*2)
  end
  b.resume,b.query=true,now+delay
  query(self,k,b)
end
local function request(self,p,op,now,stale)
  expire(self,p,op,now,stale)
  if p.closed then return op.."?" end
  p.sent=(p.sent or 0)+1
  return op
end
local function transmit(self,k,b,p)
  local op=request(self,p,"E",self.api.now(),not sameNative(p,b.h))
  if op=="E?" then D.add("chest","e_probe")
  elseif p.sent>1 then D.add("chest","e_retry") end
  self.api.send("c",op,k,p.seq,p.revision,p.cur,b.authority,self.session)
end
local function remember(b,owner,r)
  if not b.receipts then b.receipts,b.owners={},{} end
  if not b.receipts[owner] then
    b.owners[#b.owners+1]=owner
    if #b.owners>8 then b.receipts[table.remove(b.owners,1)]=nil end
  end
  b.receipts[owner]=r
end
local function paired(self,t,now)
  local a,b=self.boxes[t.src],self.boxes[t.dst]
  if not a or not b or a.blocked or b.blocked or a.pair~=t or b.pair~=t then return end
  if t.wait or t.link==self.session and now<t.due then return end
  if not t.seq then
    self.serial=self.serial+1;t.seq=self.serial
    D.event("chest","t_begin",ref(t.seq),ref(t.src),ref(t.dst),item(t.item),
      t.diagUnits or -1,t.diagLeft or -1,t.diagRight or -1)
  end
  local stale=t.streamed or not rawequal(t.lh,a.h) or not rawequal(t.rh,b.h)
    or not rawequal(t.li,a.h.inv) or not rawequal(t.ri,b.h.inv)
    or not rawequal(t.la,a.h.a) or not rawequal(t.ra,b.h.a)
  if t.link and not stale and not t.unsafe then
    -- Either box may be the first polled. Never resend a debit based on
    -- just the unchanged half. A transient read gap keeps the old deadline.
    local ok,l,r=pcall(function()return data(self,a.h),data(self,b.h)end)
    if not ok or not l or not r then t.unreadable=true;return end
    if l~=(t.nextL or t.left) or r~=(t.nextR or t.right) then t.unsafe=true end
  end
  local op=request(self,t,"T",now,stale or t.unsafe)
  if op=="T?" then D.add("chest","t_probe")
  elseif t.sent>1 then D.add("chest","t_retry") end
  if t.link or a.resume or b.resume or t.closed then
    query(self,t.src,a,t);query(self,t.dst,b,t)
  end
  t.link,t.due=self.session,now+(t.closed and 8 or 1.25)
  self.api.send("c",op,t.src,t.dst,t.seq,t.spec,t.host,self.session)
end
local function pairAmounts(t,d,x)
  local prior,left=counts(d)
  local _,right=counts(x)
  t.diagUnits,t.diagLeft,t.diagRight=left>=0 and prior-left or -1,left,right
end
local function beginPair(self,k,b,d,cur,key,other,x,otherCur,now,wait)
  -- A missing observation reserves the two identities, never a slot or a
  -- wire request. Fill the absent delta only from a later complete read.
  local missing=not x
  if missing then x={e=d.e,n=-d.n} end
  if d.n>0 then k,key,b,other,d,x,cur,otherCur=key,k,other,b,x,d,otherCur,cur end
  local t={src=k,dst=key,host=b.authority,left=cur,right=otherCur,expires=now+WATCH,
    ls=d.slot,rs=x.slot,item=d.e,lh=b.h,rh=other.h,li=b.h.inv,ri=other.h.inv,la=b.h.a,ra=other.h.a,
    spec=not missing and table.concat({b.rev,other.rev,d.slot,x.slot,-d.n},",")}
  if not missing then pairAmounts(t,d,x) end
  -- A pending withdrawal can temporarily prevent a T. Reserve both
  -- observations now, before either one can become an independent E.
  if wait then
    t.wait={left=b.base,right=other.base,i=b.rev,j=other.rev,session=self.session,missing=missing}
    D.event("chest","t_wait",ref(k),ref(key),item(d.e),missing and 1 or 0)
  end
  b.pair,other.pair,b.unsent,other.unsent=t,t,nil,nil
  paired(self,t,now)
  return true
end
-- An observed debit from inside a printer call can coexist with a
-- transfer between two other chests. Match the same tick and body.
local function matchesPrint(self,b,p,now)
  local r=p.printed
  return r and r.sent==now and not b.resume and not b.blocked and not p.recipe
    and rawequal(r.h,b.h) and rawequal(r.inv,b.h.inv) and rawequal(r.a,b.h.a)
    and b.base==r.before and p.prev==r.before and p.cur==r.after and data(self,b.h)==r.after
end
local function pendingCost(self,src,dst,item,now)
  for _,list in ipairs({self.boxes,self.parked})do
    for _,box in pairs(list)do
      local p=box.pending
      if p and box~=src and box~=dst and not (list==self.boxes and matchesPrint(self,box,p,now)) then
        local sum=0
        for _,v in pairs(canon(p.prev))do if like(item,v) then sum=sum+v.n end end
        for _,v in pairs(canon(p.cur))do if like(item,v) then sum=sum-v.n end end
        if sum>0 then return true end
      end
    end
  end
end
local function sample(self,b)
  local ok,d=pcall(data,self,b.h)
  if ok then return d end
end
local function readPair(self,b)
  return sample(self,b) or sample(self,b)
end
local function readBag(self)
  if self.api.bag then return self.api.bag(true) end
end
local function transfer(left,right,from,to)
  local d=single(left,right)
  local x=d and from and to and single(from,to)
  if x and d.n==-x.n and like(d.e,x.e) then return d end
end
-- Only an exact, fresh, opposite private move rules out a missing
-- public counterpart. A mere change in backpack weight is insufficient.
local function fromBag(self,b,cur,now)
  if not b.bagId or b.bagSession~=self.session or now-b.bagAt>.6
    or not rawequal(b.h,b.bagH) or not rawequal(b.h.inv,b.bagInv) or not rawequal(b.h.a,b.bagActor) then return end
  local bag,id=readBag(self)
  return id==b.bagId and transfer(b.base,cur,format(b.bag),format(bag))
end
local function possible(o,d)
  local occupied=0
  for _,item in pairs(canon(o.base))do
    occupied=occupied+1
    if like(item,d.e) and (d.n<0 or item.n>=d.n) then return true end
  end
  -- Never query a dying inventory for capacity. An empty slot can
  -- receive any item. Unknown capacity cannot rule out a transfer.
  return d.n<0 and (not o.capacity or o.capacity==0 or occupied<o.capacity)
end
local function pairStart(self,k,b,prev,cur,now,leaving)
  local function watched(o)
    -- Replies to two Qs arrive one at a time. The peer chest can still be
    -- waiting for its S after a receipt or reconnect. Its acknowledged base
    -- remains usable: the host compares both original revisions together.
    return o.base and o.authority==b.authority and not o.blocked
      and (not o.resume or o.initial==o.base and o.reloaded==nil and not o.unsent)
      and not o.pair and not o.hold and not o.deferred and not o.primeCheck and (o.craftUntil or 0)<now
  end
  if not watched(b) or b.resume and not leaving or b.pending or b.base~=prev or not b.authority then return end
  local d=single(prev,cur)
  -- If the other half has no live revision yet, a single E would settle
  -- only the watched half. A temporarily unreadable peer can be retried.
  for name,o in pairs(self.boxes) do
    local r=o~=b and o.rest
    if r and (r.seq or r.probe or (self.api.distance(o.h) or 1e9)<1600) then
      local seen=readPair(self,o)
      if not seen or not r.stock then
        b.unsent,b.deferred=cur,true
        return true
      elseif seen~=r.stock then
        local x=single(r.stock,seen)
        if not d or not x or d.n*x.n<0 and like(d.e,x.e) then
          if not o.blocked then fail(self,name,o,"unverified transfer on reopen") end
          fail(self,k,b,"peer transfer before reopen")
          return true
        end
      end
    end
  end
  if not d then return end
  -- A guest may fill a newly built box from an existing one before the
  -- host has assigned a revision. Wait for the first authoritative state
  -- of that exact deposit instead of sending an independent withdrawal.
  -- The regular pair checks below still have to pass on both inventories.
  if d.n<0 then
    for _,o in pairs(self.boxes) do
      if o.creating and o.initial=="-" and not o.blocked then
        local after=data(self,o.h)
        local add=after and single(o.initial,after)
        if not after or add and add.n==-d.n and like(d.e,add.e) then return true end
      end
    end
  end
  local key,other,x,otherCur
  local missing,peer,ambiguous
  for name,o in pairs(self.boxes)do
    if o~=b and watched(o) then
      -- Include a delta already sent by this poll as a possible ambiguity.
      -- The traversal order must not resolve two indistinguishable deposits.
      local state=o.pending and o.pending.cur or readPair(self,o)
      if not state and possible(o,d) then
        if peer then ambiguous=true end
        missing,peer=name,o
      end
      local delta=state and single(o.base,state)
      -- Pending debits are already spoken for. They delay this pair via
      -- pendingCost, but can never stand in for its unsent source.
      if delta and not (o.pending and delta.n<0) and like(d.e,delta.e) and math.abs(d.n)==math.abs(delta.n) then
        if o.pending or other or d.n==delta.n then return end
        key,other,x,otherCur=name,o,delta,state
      end
    end
  end
  if other then
    if leaving and leaving~=b and leaving~=other then return end
    return beginPair(self,k,b,d,cur,key,other,x,otherCur,now,leaving or pendingCost(self,b,other,d.e,now))
  end
  if not peer or leaving and leaving~=b and leaving~=peer or fromBag(self,b,cur,now) then return end
  if ambiguous then
    fail(self,k,b,"ambiguous unavailable transfer peer")
    return true
  end
  return beginPair(self,k,b,d,cur,missing,peer,nil,nil,now,true)
end
-- EndPlay may run before the next 160 ms poll, even between Q and the
-- first S. Keep only an observed delta. Never write or send in this hook.
beforeRemoval=function(self,k,b,now)
  if b.rest and not b.blocked then
    local d=readPair(self,b)
    if b.rest.seq or d and d~=b.rest.stock then
      return fail(self,k,b,"unverified edit at idle unload")
    end
    b.rest=nil
  end
  if self.host or not (b.base or b.initial) or b.pair or b.pending or b.blocked or b.creating then return end
  local last=readPair(self,b)
  if last then
    if last~=(b.base or b.initial) then
      if b.base and b.authority then pairStart(self,k,b,b.base,last,now,b) end
      if not b.pair then
        b.unsent,b.closed=last,{h=b.h,inv=b.h.inv,a=b.h.a}
      end
    end
    return
  end
  if not b.base or not b.authority then return end
  for name,o in pairs(self.boxes)do
    if o~=b and o.base and o.authority==b.authority and not o.pair and not o.pending and not o.blocked then
      local cur=readPair(self,o)
      if cur and cur~=o.base then
        pairStart(self,name,o,o.base,cur,now,b)
        if b.pair then return end
      end
    end
  end
end
local function samePair(self,t,a,b)
  return a and b and a.pair==t and b.pair==t and a.authority==t.host and b.authority==t.host
    and rawequal(a.h,t.lh) and rawequal(b.h,t.rh) and rawequal(a.h.inv,t.li)
    and rawequal(b.h.inv,t.ri) and rawequal(a.h.a,t.la) and rawequal(b.h.a,t.ra)
    and (not self.api.distinct or self.api.distinct(a.h,b.h))
end
local function othersQuiet(self,a,b)
  for _,o in pairs(self.boxes)do
    if o~=a and o~=b and (o.base or o.initial) then
      if o.pending or o.unsent or o.pair or o.primeCheck or o.blocked
        or readPair(self,o)~=(o.base or o.initial) then return end
    end
  end
  for _,o in pairs(self.parked)do
    if o.pending or o.unsent or o.pair or o.primeCheck then return end
  end
  return true
end
-- Accept at most one observed follow-up on exactly the two original slots.
-- A one-sided sample, a third candidate or a different native lifetime
-- taints the entire pair, even if a later snapshot happens to add up again.
local function follow(self,t,a,b,l,r,now)
  if not l or not r or t.streamed or t.unsafe or t.unreadable or not samePair(self,t,a,b)
    or t.nextL and (t.nextL~=l or t.nextR~=r) then return end
  for _,o in ipairs({a,b})do
    if o.primeCheck or (o.craftUntil or 0)>=now or o.pending or o.unsent or o.reloaded~=nil then return end
  end
  local d,x=single(t.left,l),single(t.right,r)
  if not d or not x or d.slot~=t.ls or x.slot~=t.rs or d.n~=-x.n
    or not like(d.e,t.item) or not like(x.e,t.item)
    or d.slot>=self.api.cap(a.h) or x.slot>=self.api.cap(b.h) then return end
  if not othersQuiet(self,a,b) then return end
  if readPair(self,a)~=l or readPair(self,b)~=r then return end
  t.nextL,t.nextR=l,r
  return d,x
end
-- A guarded two-inventory commit. Never retry a native write. Compensate
-- only the exact local post-image. Missing or foreign data stops writes.
local function commit(self,a,b,x,y,u,v,guard)
  local function put(o,before,after)
    if readPair(self,o)~=before or guard and not guard() then return nil end
    local ok,done=pcall(self.api.write,o.h,canon(after),before)
    return ok and done==true
  end
  local function restore(o,after,before)
    return put(o,after,before) and readPair(self,o)==before
  end
  if self.api.distinct and not self.api.distinct(a.h,b.h) then return "fault" end
  if readPair(self,b)~=y then return "deny" end
  local debit=put(a,x,u)
  if debit==nil then return "deny" end
  local l,r=readPair(self,a),readPair(self,b)
  if debit and l==u and r==y then
    local credit=put(b,y,v)
    l,r=readPair(self,a),readPair(self,b)
    if credit then return l==u and r==v and "ok" or "fault" end
    if credit~=nil and r~=y then return "fault" end
  end
  D.add("chest","pair_recheck")
  if l==x or (l==u and restore(a,u,x)) then return "deny" end
  return "fault"
end
local function stopPair(self,k,l,a,b,why,seq)
  fail(self,k,a,why,seq);fail(self,l,b,why,seq)
  return false
end
-- No request was sent in this state. Never infer success, reverse a
-- missing inventory or release just the visible half after a timeout.
local function resumePair(self,t,now)
  local w=t.wait
  if w.poll==now then return end
  w.poll=now
  local a,b=self.boxes[t.src],self.boxes[t.dst]
  local left,right=a and readPair(self,a),b and readPair(self,b)
  if not left or not right then
    -- A changed visible half is not proof of a return. Preserve that
    -- observation even if it changes back before the other side reloads.
    if left and t.left and left~=t.left or right and t.right and right~=t.right then t.unsafe=true end
    return
  end
  if a.resume or b.resume or w.session~=self.session then
    if not w.query or w.session~=self.session or now>=w.query then
      w.session,w.query=self.session,now+1.3
      query(self,t.src,a);query(self,t.dst,b)
    end
    return
  end
  if t.unsafe or t.streamed or not samePair(self,t,a,b) or a.blocked or b.blocked
    or w.i~=a.rev or w.j~=b.rev or w.left~=a.base or w.right~=b.base
    or a.primeCheck or b.primeCheck or (a.craftUntil or 0)>=now or (b.craftUntil or 0)>=now
    or a.pending or b.pending then
    return stopPair(self,t.src,t.dst,a,b,"unverified queued transfer")
  end
  if left==a.base and right==b.base then
    -- A complete local return before submission has no remote effect.
    D.event("chest","t_return",ref(t.src),ref(t.dst),item(t.item))
    a.pair,b.pair,a.resume,b.resume,a.query,b.query=nil,nil,true,true,0,0
    return
  end
  if w.missing then
    local d,x=single(w.left,left),single(w.right,right)
    if not d or not x or d.n>=0 or d.n~=-x.n or not like(d.e,t.item) or not like(x.e,t.item)
      or t.left and left~=t.left or t.right and right~=t.right then
      return stopPair(self,t.src,t.dst,a,b,"unverified transfer after read gap")
    end
    t.left,t.right,t.ls,t.rs=left,right,d.slot,x.slot
    t.spec=table.concat({w.i,w.j,d.slot,x.slot,-d.n},",")
    pairAmounts(t,d,x)
    w.missing=nil
  end
  if left~=t.left or right~=t.right or t.ls>=self.api.cap(a.h) or t.rs>=self.api.cap(b.h) then
    return stopPair(self,t.src,t.dst,a,b,"changed queued transfer")
  end
  if pendingCost(self,a,b,t.item,now) then return end
  t.wait,t.unreadable=nil,nil
  paired(self,t,now)
end
local function receivePair(self,f,now)
  local k,l,seq=f[3],f[4],unsigned(f[5])
  local a,b=self.boxes[k],self.boxes[l]
  if not a or not b or a==b or a.h==b.h or #k>400 or #l>400 or not seq or seq==0 then return false end
  if self.host then
    local owner=sessionOwner(f[8])
    if (f[2]~="T" and f[2]~="T?") or #f~=8 or not owner or f[7]~=self.instance
        or f[8]~=self.viewer or a.viewer~=f[8] or b.viewer~=f[8] then return false end
    local function reply(r)
      self.api.send("c","R",k,l,seq,r.result,r.revs,self.instance,f[8])
      D.add("chest","t_send_reply")
    end
    local ra,rb=a.receipts and a.receipts[owner],b.receipts and b.receipts[owner]
    if (ra and seq<=ra.seq) or (rb and seq<=rb.seq) then
      if ra and ra==rb and ra.seq==seq and ra.src==k and ra.dst==l and ra.spec==f[6] then
        D.add("chest","t_replay");reply(ra)
      else D.add("chest","t_stale") end
      return false
    end
    if a.blocked or b.blocked or #f[6]>56 then return false end
    local i,j,s,d,n=f[6]:match("^(%d+),(%d+),(%d+),(%d+),(%d+)$")
    i,j,s,d,n=unsigned(i),unsigned(j),unsigned(s),unsigned(d),unsigned(n)
    if not i or not j or not s or not d or not n or i==0 or j==0 or s>100000 or d>100000 or n<1 or n>1000000 then return false end
    local x,y=readPair(self,a),readPair(self,b)
    if not x or not y then D.add("chest","t_read_gap");return false end
    current(self,k,a,x);current(self,l,b,y)
    local result="deny"
    local reason=f[2]=="T?" and 1 or (now>=a.watch or now>=b.watch) and 2
      or (i~=a.rev or j~=b.rev) and 3 or 4
    local left,right=-1,-1
    if f[2]=="T" and now<a.watch and now<b.watch
        and not revoked(a,owner,seq) and not revoked(b,owner,seq)
        and i==a.rev and j==b.rev and s<self.api.cap(a.h) and d<self.api.cap(b.h) then
      a.watch,b.watch=now+WATCH,now+WATCH
      local u,v=canon(x),canon(y)
      local e=u[s]
      reason,left,right=5,count(e),count(v[d])
      if e and e.n>=n and like(e,v[d]) and count(v[d])+n<=1000000 then
        v[d]={path=e.path,hex=e.hex,flags=e.flags,n=count(v[d])+n}
        e.n=e.n-n;if e.n==0 then u[s]=nil end
        u,v=format(u),format(v)
        if u and v then
          result=commit(self,a,b,x,y,u,v)
          reason=result=="ok" and 0 or 6
          if result=="ok" then current(self,k,a,u,true);current(self,l,b,v,true)end
        end
      end
    end
    local r={src=k,dst=l,seq=seq,spec=f[6],result=result,revs=a.rev..","..b.rev}
    remember(a,owner,r);remember(b,owner,r)
    D.event("chest","t_host",ref(seq),ref(k),ref(l),resultCode[result],reason,left,right,n)
    if result=="fault" then stopPair(self,k,l,a,b,"uncertain transfer readback",seq) end
    self.api.log("chest pair "..result.." seq="..seq)
    reply(r)
    return true
  end
  local t=a.pair
  if f[2]~="R" or #f~=9 or not t or b.pair~=t or t.seq~=seq or k~=t.src or l~=t.dst
    or f[8]~=t.host or f[9]~=self.session or a.blocked or b.blocked then return false end
  local i,j=f[7]:match("^(%d+),(%d+)$")
  i,j=unsigned(i),unsigned(j)
  if not i or not j or i<a.rev or j<b.rev or (f[6]~="fault" and f[6]~="ok" and f[6]~="deny") then return false end
  if f[6]=="ok" and (i~=a.rev+1 or j~=b.rev+1) then return false end
  D.event("chest","t_reply",ref(seq),resultCode[f[6]],num(i),num(j),waitMs(t,now))
  if f[6]=="fault" or t.unsafe or not samePair(self,t,a,b) or t.streamed and f[6]=="deny" then
    return stopPair(self,k,l,a,b,"transfer unsettled")
  end
  local left,right=readPair(self,a),readPair(self,b)
  local changed=left~=t.left or right~=t.right
  local d,x,reversed
  if changed then d,x=follow(self,t,a,b,left,right,now) end
  if changed and not d or not changed and t.nextL or not samePair(self,t,a,b) then
    return stopPair(self,k,l,a,b,"transfer unsettled")
  elseif f[6]=="ok" then
    a.base,b.base,a.rev,b.rev=t.left,t.right,i,j
    if d then
      D.event("chest","t_done",ref(seq),1,2)
      return beginPair(self,k,a,d,left,l,b,x,right,now)
    end
  elseif left~=a.base or right~=b.base then
    -- The first debit was refused. Undo only the exact combined delta.
    -- Debit the surplus side first, even if the return exceeded the debit.
    local net=single(a.base,left)
    local function guard()return self.session==f[9] and not t.streamed and samePair(self,t,a,b)end
    local result
    if net and net.n>0 then result=commit(self,a,b,left,right,a.base,b.base,guard)
    elseif net then result=commit(self,b,a,right,left,b.base,a.base,guard) end
    if result~="ok" or not guard() then
      return stopPair(self,k,l,a,b,"transfer reversal failed")
    end
    reversed=true
  end
  D.event("chest","t_done",ref(seq),resultCode[f[6]],reversed and 1 or 0)
  for _,o in ipairs({a,b}) do
    o.pair,o.initial,o.bag,o.resume,o.query,o.at,o.supply=nil,o.base,nil,true,0,now,now+4
  end
  return true
end
-- Keep a local midpoint and the latest exact one-slot observation. A burst
-- may use several bag slots, but only one public slot and one item type.
local function midpoint(self,b,p,now)
  if not p.proof or not b.bagId or b.bagSession~=self.session or now-b.bagAt>.6 then return end
  local bag,id=readBag(self)
  if id~=b.bagId then return end
  local mid=format(bag)
  local d=transfer(p.prev,p.cur,format(p.proof),mid)
  if d then
    return {mid=mid,id=id,slot=d.slot,item=d.e,expires=now+3,link=self.session,h=b.h,inv=b.h.inv,a=b.h.a,
            last=p.cur,moves=1,direction=d.n}
  end
end
local function sameWindow(self,b,p,q,now)
  return q and q.link==self.session and now<q.expires and not p.recipe and not b.primeCheck
    and (b.craftUntil or 0)<now and b.reloaded==nil and rawequal(q.h,b.h)
    and rawequal(q.inv,b.h.inv) and rawequal(q.a,b.h.a)
end
local function observeMove(self,b,p,before,now)
  local q=p.midpoint
  if not sameWindow(self,b,p,q,now) or not othersQuiet(self,b) then return end
  local bag,id=readBag(self)
  if id~=q.id then return end
  local stamp=format(bag)
  if before==q.last then
    if stamp and stamp==q.final then return q end
    return
  end
  if q.moves>=8 or q.reversed then return end
  local d=transfer(q.last,before,q.final or q.mid,stamp)
  if not d or q.slot~=d.slot or not like(q.item,d.e) then return end
  -- Keep the two-move return path. A longer series must be monotone.
  q.reversed=d.n*q.direction<0
  if q.reversed and q.moves>1 then return end
  q.last,q.final,q.moves=before,stamp,q.moves+1
  return q
end
local function rememberBag(self,b,now,bag,id)
  b.bag,b.bagId,b.bagSession,b.bagAt=bag,id,self.session,now
  b.bagH,b.bagInv,b.bagActor=b.h,b.h.inv,b.h.a
end
-- The two observed debits may occupy separate bag slots. Only coalesce
-- them if both gains are exact and the entire bag returned to its origin.
local function returnedBag(prev,cur,orig,final,q,add)
  if transfer(prev,cur,final,orig) then return true end
  if q.moves~=2 then return end
  local u,v=single(orig,q.mid),single(q.mid,final)
  return u and v and u.n>0 and v.n>0 and u.n+v.n==add.n
    and like(u.e,add.e) and like(v.e,add.e)
end
-- Two observed, distinct private gains. Match the first deposit to
-- its exact private source and retain the public state after that move.
local function splitReceipt(p,b,prev,cur,orig,final,stamp,now)
  local q,r=p.midpoint,p.split
  if q.moves~=2 or not q.final or not stamp then return end
  if not r then
    local u,v=single(orig,q.mid),single(q.mid,final)
    local put,take=single(prev,cur),single(final,stamp)
    if not u or not v or u.slot==v.slot or u.n<1 or v.n<1 or not put or not take
      or put.n~=-take.n or not like(put.e,q.item) or not like(take.e,q.item)
      or not like(u.e,q.item) or not like(v.e,q.item) then return end
    local first=take.slot==u.slot and put.n==u.n
    if first or take.slot==v.slot and put.n==v.n then
      p.split={box=b,base=prev,cur=cur,bag=stamp,slot=put.slot,first=first,untilAt=now+.42}
    end
    return
  end
  if r.box~=b or r.base~=prev or r.bad or r.cur==cur and r.bag==stamp then return end
  local put=stamp==orig and transfer(r.cur,cur,r.bag,orig)
  if not put or put.n<=0 or not like(put.e,q.item) then r.bad=true;return end
  if put.slot==r.slot then return end -- original one-slot path
  if r.first then return r.cur end
  local keep=canon(prev)
  keep[put.slot]=canon(cur)[put.slot]
  return format(keep)
end
-- Never publish a deposit while a withdrawal of the same item is
-- outstanding. Link them only after observing the complete round trip
-- and proving there are no other participants.
local function changes(prev,cur)
  local delta={}
  local function add(s,sign)
    for _,e in pairs(canon(s))do
      local id=e.path.."|"..e.hex.."|"..e.flags
      delta[id]=(delta[id] or 0)+sign*e.n
    end
  end
  add(prev,-1);add(cur,1)
  return delta
end
local function deferDeposit(self,k,b,prev,cur,now,add)
  if b.hold then return true end
  local gains,printed
  local function overlaps(p,first)
    if first and first.n>=0 then return end
    if first and add then return like(first.e,add.e) end
    gains=gains or changes(prev,cur)
    for id,n in pairs(changes(p.prev,p.cur))do
      if n<0 and (gains[id] or 0)>0 then return true end
    end
  end
  for _,list in ipairs({self.boxes,self.parked})do
    for key,a in pairs(list)do
      local p=a.pending
      local first=p and single(p.prev,p.cur)
      if a~=b and not p and a.early and a.early.seen and
        overlaps({prev=a.early.stock,cur=a.early.seen}) then
        b.unsent,b.deferred=cur,true
        if a.blocked then fail(self,k,b,"unconfirmed initial withdrawal") end
        return true
      end
      if p and add and list==self.boxes and matchesPrint(self,a,p,now) and overlaps(p,first) then
        printed=true
      elseif p and overlaps(p,first) then
        b.unsent,b.deferred=cur,true
        if a.blocked then fail(self,k,b,"deposit from unsettled withdrawal");return true end
        -- A multi-slot credit can be withheld but never reversed by inference.
        if not first or not add and not p.split then return true end
        local q=p.midpoint
        if list~=self.boxes or not q or q.reversed or p.forward or a.resume or b.resume
          or b.base~=prev or b.authority~=a.authority or b.primeCheck or (b.craftUntil or 0)>=now
          or b.reloaded~=nil or b.bagSession~=self.session or now-b.bagAt>.6 or b.bagId~=q.id
          or not rawequal(b.h,b.bagH) or not rawequal(b.h.inv,b.bagInv) or not rawequal(b.h.a,b.bagActor)
          or not sameWindow(self,a,p,q,now) or not othersQuiet(self,a,b) then return true end
        local gross=single(p.prev,q.last)
        local final=q.final or q.mid
        local orig=format(p.proof)
        local bag,id=readBag(self)
        if not gross or gross.n>=0 or not like(gross.e,first.e) or gross.slot~=first.slot
          or not orig or id~=q.id or format(b.bag)~=final or readPair(self,a)~=q.last
          or readPair(self,b)~=cur or not self.api.distinct or not self.api.distinct(a.h,b.h) then return true end
        local stamp,keep=format(bag)
        if not add or gross.n~=-add.n then
          keep=splitReceipt(p,b,prev,cur,orig,final,stamp,now)
          if not keep then return true end
        elseif stamp~=orig or not returnedBag(prev,cur,orig,final,q,add) then return true end
        local x={src=key,dst=k,left=q.last,right=cur,base=prev,slot=add and add.slot,item=first.e,
          a=a,b=b,q=q,orig=orig,total=-gross.n,paid=0,h=b.h,inv=b.h.inv,actor=b.h.a,keep=keep}
        b.hold,p.forward=x,x
        D.event("chest","relay_wait",ref(p.seq),ref(key),ref(k),item(first.e),x.total)
        return true
      end
    end
  end
  if printed then
    -- The other transfer still needs two matching, unchanged inputs.
    -- Do not let a single deposit use the printer as its source.
    b.unsent=cur
    return true
  end
end
local function sendEdit(self,k,b,prev,cur,now,proof,guard,linked)
  if b.pending then return end
  local add=single(prev,cur)
  if not linked then
    -- Resolve direct pairs before a deposit can enter the backpack path.
    if pairStart(self,k,b,prev,cur,now) then return end
    if (not add or add.n>0) and deferDeposit(self,k,b,prev,cur,now,add) then return end
  end
  -- Do not credit a third chest for a matching withdrawal from either
  -- side of an unsettled pair. Neither a receipt nor a failed reversal
  -- proves that a subsequent deposit was independently funded.
  if add and add.n>0 then
    for name,o in pairs(self.boxes) do
      local t=o.pair
      if t and like(t.item,add.e) then
        local expected=name==t.src and (t.nextL or t.left or o.base) or (t.nextR or t.right or o.base)
        local seen=readPair(self,o)
        local debit=seen and single(expected,seen)
        if not seen or debit and debit.n==-add.n and like(debit.e,add.e) then
          return fail(self,k,b,"deposit from unsettled transfer")
        end
      end
    end
  end
  -- A recipe can debit the same item that the backpack just received
  -- from another source. Matching counts alone cannot prove a transfer.
  if b.primeCheck or (b.craftUntil and now<=b.craftUntil) then proof=nil end
  b.primeCheck,b.unsent,b.deferred=nil,nil,nil
  self.serial=self.serial+1
  local p={seq=self.serial,revision=b.rev,prev=prev,cur=cur,proof=proof,at=now+1.2,
    h=b.h,inv=b.h.inv,a=b.h.a,expires=now+WATCH,proofId=proof and b.bagId}
  local debit=b.printDebit
  b.printDebit=nil
  if debit and rawequal(debit.h,b.h) and debit.session==self.session and now>=debit.t
      and now-debit.t<.60 and debit.before==prev and debit.after==cur then
    debit.sent,p.printed=now,debit
  end
  if guard then
    p.guard=guard
    -- On a rolling ACK, the final observation is the next midpoint.
    -- Never refresh the original time budget or retain older snapshots.
    if not guard.reversed and guard.moves<8 then
      local q={}
      for key,v in pairs(guard)do q[key]=v end
      q.mid,q.final,q.last=guard.final,nil,cur
      p.midpoint=q
    end
  else p.midpoint=midpoint(self,b,p,now) end
  b.pending=p
  local flags=(p.midpoint and 1 or 0)+(p.printed and 2 or 0)+(linked and 4 or 0)+(guard and 8 or 0)
  D.event("chest","e_begin",ref(p.seq),ref(k),num(b.rev),flags,amounts(add))
  transmit(self,k,b,p)
end
-- A -> bag -> B. No private write here. The credit in B can only cover
-- debits already accepted by the host. Keep the exact paid bag image for
-- the ordinary guarded inverse if the destination itself is refused.
local function settleForward(self,p,before,d,rev,status,now)
  local x=p.forward
  local a,b,q=x.a,x.b,x.q
  local function stop()
    return stopPair(self,x.src,x.dst,a,b,"unsettled deposit via backpack")
  end
  local function valid()
    if x.bad or a.blocked or b.blocked or a.pending~=p or b.hold~=x or b.pending or a.pair or b.pair
      or self.boxes[x.src]~=a or self.boxes[x.dst]~=b or a.authority~=b.authority
      or b.base~=x.base or b.resume or b.reloaded~=nil or b.primeCheck or (b.craftUntil or 0)>=now
      or not rawequal(b.h,x.h) or not rawequal(b.h.inv,x.inv) or not rawequal(b.h.a,x.actor)
      or not sameWindow(self,a,p,q,now) or not self.api.distinct(a.h,b.h) then return false end
    local bag,id=readBag(self)
    return id==q.id and format(bag)==x.orig
  end
  if before~=x.left or not valid() or not othersQuiet(self,a,b) or readPair(self,b)~=x.right then return stop() end
  local debit=single(p.prev,p.cur)
  if not debit or debit.n>=0 or debit.slot~=q.slot or not like(debit.e,x.item) then return stop() end
  local paid=x.paid+(status=="ok" and -debit.n or 0)
  if paid>x.total then return stop() end
  local target=d
  if status=="ok" and paid<x.total then
    local desired=C.merge(canon(p.cur),canon(d),canon(before),self.api.cap(a.h))
    target=format(desired) or d
    local nextDebit=single(d,target)
    if target~=d and (not nextDebit or nextDebit.slot~=q.slot or nextDebit.n~=paid-x.total
       or not like(nextDebit.e,x.item)) then return stop() end
  end
  local right=x.right
  if target==d and paid<x.total and x.keep then
    -- Refuse a two-slot correction. A partial receipt has one provable
    -- unpaid destination slot and uses the original guarded commit.
    local funded=single(x.base,x.keep)
    local unpaid=single(x.keep,x.right)
    if paid==0 or not funded or not unpaid or funded.n~=paid or unpaid.n~=x.total-paid
      or not like(funded.e,x.item) or not like(unpaid.e,x.item) then return stop() end
    right=x.keep
  elseif target==d and paid<x.total then
    local contents=canon(x.base)
    if paid>0 then
      contents[x.slot]={n=count(contents[x.slot])+paid,path=x.item.path,hex=x.item.hex,flags=x.item.flags}
    end
    right=format(contents)
  end
  if not right then return stop() end
  if x.right~=right or before~=target then
    if commit(self,b,a,x.right,before,right,target,valid)~="ok" or not valid() then return stop() end
  end
  D.event("chest","relay",ref(p.seq),ref(x.src),ref(x.dst),paid,x.total,resultCode[status])
  self.api.log("chest4 relay paid="..paid.."/"..x.total.." seq="..p.seq)
  a.pending,a.base,a.rev,a.initial,a.query=nil,d,rev,d,now+8
  if target~=d then
    x.paid,x.left=paid,target
    sendEdit(self,x.src,a,d,target,now,nil,nil,true)
    if not a.pending then return stop() end
    a.pending.forward=x
  else
    b.hold,b.unsent,b.deferred=nil,nil,nil
    rememberBag(self,a,now,readBag(self))
    if paid==0 then rememberBag(self,b,now,readBag(self))
    else
      local guard={id=q.id,link=q.link,expires=q.expires,h=b.h,inv=b.h.inv,a=b.h.a,final=x.orig,moves=8}
      local proof=paid==x.total and (q.final or q.mid) or q.mid
      sendEdit(self,x.dst,b,x.base,right,now,canon(proof),guard,true)
    end
  end
  return true
end
-- A delayed S from the previous watch may have the same revision. Ask
-- for a fresh, read-only echo before committing a previously unseen move.
local function reopen(self,k,b,d,now)
  local r=b.rest
  if not r.seq and d==r.stock and unchanged(self,b,r) then b.rest=nil;return true end
  if not r.seq then
    self.serial=self.serial+1
    r.seq,r.seen,r.expires=self.serial,d,now+WATCH
    D.event("chest","reopen",ref(r.seq),ref(k),r.stock and 1 or 0)
    b.initial,b.unsent,b.query=r.stock or d,d,0
    if r.stock then
      local bag,id=readBag(self)
      r.after=format(bag)
      if not unchanged(self,b,r) or not id or id~=r.bagId or not transfer(r.stock,d,r.bag,r.after) then
        return fail(self,k,b,"unverified transfer on reopen")
      end
    end
  end
  if now>=r.expires or d~=r.seen then return fail(self,k,b,"reopen changed or expired") end
  if now>=b.query then query(self,k,b);b.query=now+1.3 end
end
local function client(self,k,b,d,now)
  if b.rest and not reopen(self,k,b,d,now) then return end
  if b.hold then
    if b.hold.right~=d then b.hold.bad=true end
    return
  end
  if b.pending and b.pending.forward and b.pending.forward.left~=d then b.pending.forward.bad=true end
  if b.pair then
    local t=b.pair
    local expected=k==t.src and (t.nextL or t.left) or (t.nextR or t.right)
    if not t.unsafe and d~=expected then
      local src,dst=self.boxes[t.src],self.boxes[t.dst]
      local l=src and (b==src and d or readPair(self,src))
      local r=dst and (b==dst and d or readPair(self,dst))
      if not follow(self,t,src,dst,l,r,now) then
        t.unsafe=true
      end
    end
    paired(self,t,now);return
  end
  local p=b.pending
  if p and b.reloaded==nil then
    if p.midpoint and p.midpoint.last~=d then p.midpoint=observeMove(self,b,p,d,now) end
    p.followup=(d~=p.cur and d or nil)
  end
  if b.resume then
    if now>=b.query then recheck(self,k,b,now) end
    return
  end
  if p then
    if now>p.at then
      if (p.sent or 0)>=2 or p.closed then
        -- A lost viewer or a restarted host will not answer E. Recheck
        -- this exact sequence before issuing another mutating request.
        recheck(self,k,b,now)
      else
        p.at=now+2
        transmit(self,k,b,p)
      end
    end
    return
  end
  if not b.base then
    b.initial=b.initial or d
    if b.early and b.early.stock~=d then b.early.seen=d end
    b.unsent=(d~=b.initial or b.early and b.early.seen) and d or nil
    -- CurrentInventories can also list untouched, out-of-range chests.
    -- Release their checkpoint interlock after a full observation window.
    if not b.unsent and b.craftUntil and now>b.craftUntil then b.primeCheck=nil end
    if now>=b.query then query(self,k,b);b.query=now+1.3 end
  elseif b.base~=d then
    sendEdit(self,k,b,b.base,d,now,b.bag)
  else
    b.primeCheck,b.unsent,b.deferred=nil,nil,nil
    if now>=b.query then query(self,k,b);b.query=now+8 end
    if not self.bagRead then
      self.bagRead=true
      self.proof,self.proofId=readBag(self)
    end
    rememberBag(self,b,now,self.proof,self.proofId)
  end
end
-- The normal proximity watch is insufficient for automatic crafting.
-- An explicit pre-queue hook also captures the original base if a job
-- starts before the first host reply. Ordinary changes still use C.merge.
function C:source(k,h,now,prime,paired)
  local b=self.boxes[k]
  if self.host or not b or b.blocked or b.creating or not h or b.h~=h then return false end
  local active=b.supply and b.supply>now
  b.supply=now+4
  if not active or prime then b.at=now end
  if prime then
    -- Guard first. A missed callback or an unreadable inventory cannot prove
    -- that a matching change in the backpack was an ordinary transfer.
    local last,prior,p=b.craftUntil,b.primeCheck,b.pending
    b.printDebit=nil
    local oldGuard=p and p.recipe
    b.check=nil
    b.craftUntil,b.primeCheck=b.supply,true
    if p then p.recipe=true end
    local cold=not p and not b.base and not b.initial and not b.resume
    local before=(cold or paired) and data(self,h)
    if b.rest then
      if b.rest.seq or not before or b.rest.stock~=before or not unchanged(self,b,b.rest) then
        return fail(self,k,b,"unverified pre-craft inventory on reopen")
      end
      b.rest=nil
    end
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
  if (p and p.seq)~=token.seq then return false end
  local cur=data(self,h)
  if cur~=token.before then
    -- Keep the exact synchronous debit apart from withdrawals through
    -- the bag. This is only evidence for a separate two-chest pair.
    local d=not p and cur and token.before==b.base and single(token.before,cur)
    if d and d.n<0 and not b.resume and not b.pair and not b.unsent then
      b.printDebit={session=self.session,h=h,a=h.a,inv=h.inv,before=token.before,after=cur,t=now}
      D.event("chest","print",ref(k),item(d.e),d.n)
    end
    return false
  end
  b.craftUntil,b.primeCheck=token.last,token.prior
  if p then p.recipe=token.oldGuard end
  return true
end
function C:tick(now)
  if now<self.due then return end
  self.due=now+.16; self.bagRead=false
  for k,b in pairs(self.boxes)do
    local ready=not b.creating or not b.blocked and observeNew(self,k,b)
    if ready and now>=b.at and not b.blocked then
      local near=(self.api.distance(b.h) or 1e9)<1600
      local open=near or b.creating or b.pair or b.pending or b.resume or b.unsent or b.primeCheck or b.watch>now or (b.supply and b.supply>now)
      b.at=now+(open and .15 or 1)
      if b.pair and b.pair.wait then
        resumePair(self,b.pair,now)
      elseif open then
        local d=sample(self,b)
        if d then
          b.closeRead=nil
          if self.host then
            if current(self,k,b,d) and b.watch>now then send(self,k,b) end
          else client(self,k,b,d,now) end
        elseif b.pair then b.pair.unreadable=true
        elseif b.hold then b.hold.bad=true
        elseif b.pending then
          b.pending.midpoint=nil
          if b.pending.forward then b.pending.forward.bad=true end
        end
      elseif b.rest and b.rest.probe then
        local d=sample(self,b)
        if d then
          b.rest.probe=nil
          if d~=b.rest.stock then client(self,k,b,d,now) end
        end
      elseif not self.host and (b.base or b.initial) then
        -- Leaving range can happen between two polls. Drop the base only
        -- after a final clean read. Preserve an unconfirmed first debit.
        local d=sample(self,b)
        b.closeRead=not d or nil
        if d and d==(b.base or b.initial) then
          if not b.early and playerStorage(k,b.h) then rest(self,b,d) end
          b.base,b.initial,b.bag=nil,nil,nil;b.query=0
        elseif d then client(self,k,b,d,now)
        else b.at=now+.16 end
      end
    end
  end
  local receipt=self.relayReceipt
  if receipt and (receipt.p.forward or now>=receipt.untilAt) then
    self.relayReceipt=nil
    self:receive(receipt.message)
  end
end
function C:quiet()
  for _,list in ipairs({self.boxes,self.parked})do
    for _,b in pairs(list)do
      if b.pending or b.pair or b.blocked or b.resume or b.unsent or b.primeCheck or b.creating or b.closeRead then
        if b.blocked then D.add("chest","wait_blocked")
        elseif b.pending or b.pair then D.add("chest","wait_receipt")
        else D.add("chest","wait_pending") end
        return false
      end
      if b.rest and (b.rest.probe or (self.api.distance(b.h) or 1e9)<1600) then
        D.add("chest","wait_reopen");return false
      end
    end
  end
  return true
end
function C:snapshot()
  for k,b in pairs(self.boxes)do
    if self.host and not b.blocked and b.watch>self.api.now() then
      local d=data(self,b.h);if d then current(self,k,b,d);send(self,k,b) end
    end
  end
end
-- A guest may have finished both withdrawals before the first scan.
-- A later deposit must not be the only edit that reaches the host.
-- Recognize only a one-slot debit and one or two matching increases.
local function earlyCredit(prev,cur,d)
  local old,new=canon(prev),canon(cur)
  local n,slots=0,0
  for slot in pairs(old)do if not new[slot] then return end end
  for slot,e in pairs(new)do
    local v=old[slot]
    if not equal(v,e) then
      if not like(d.e,e) or not like(v,e) or count(v)>=e.n then return end
      n,slots=n+e.n-count(v),slots+1
    end
  end
  return slots<=2 and n==-d.n
end
local function firstSnapshot(self,k,b,before,d,now,host)
  local r=b.early
  local function stop()
    return fail(self,k,b,"unconfirmed transfer during initial sync")
  end
  if r.id~=self.api.chestId(b.h) or r.session and r.session~=self.session or r.host and r.host~=host then return stop() end
  if not r.returned and before==r.stock then
    -- An unsubmitted withdrawal can still be in the backpack. Give it
    -- one more observation before discarding a possible destination's
    -- starting image. A quiet load takes the ordinary first reply.
    if not r.deferred then
      for _,o in pairs(self.boxes)do
        local q=o.early
        local debit=q and q.seen and single(q.stock,q.seen)
        if o~=b and debit and debit.n<0 and not o.blocked then
          r.deferred,r.session,r.host=true,self.session,host
          b.resume,b.query=true,now+.45
          return false
        end
      end
    end
    if r.seen then b.initial=before end
    b.early=nil
    return true
  end
  r.seen=before
  local function wait()
    if not r.expires then D.event("chest","early_wait",ref(k)) end
    r.expires=r.expires or now+1.5
    if now>=r.expires then return stop() end
    r.host,r.session=host,self.session
    b.resume,b.query,b.unsent=true,now+.2,before
    return false
  end
  local bag,id=readBag(self)
  local stamp=format(bag)
  if id~=r.bagId or not stamp or b.primeCheck or b.reloaded~=nil then return stop() end
  if r.returned then
    local x=r.destination
    if before~=r.returned or stamp~=r.bag or self.boxes[r.key]~=x or x.blocked or x.authority~=host
      or x.base~=r.target or readPair(self,x)~=r.target then return stop() end
    b.initial,b.early=before,nil
    return true
  end
  -- A single, fully observed backpack edit can use ordinary reconciliation.
  local private=d==r.stock and transfer(r.stock,before,r.bag,stamp)
  if private then
    if private.n<0 and not r.expires then
      wait()
      b.query=now+.65
      return false
    end
    b.initial,b.early=r.stock,nil
    return true
  end
  if stamp~=r.bag then return wait() end
  local peer,other,state
  for name,o in pairs(self.boxes)do
    if o~=b and o.early and not o.base then
      local seen=readPair(self,o)
      if seen and seen~=o.early.stock then
        if other then return stop() end
        peer,other,state=name,o,seen
      end
    end
  end
  local q=other and other.early
  if not q or q.id~=self.api.chestId(other.h) or q.bag~=r.bag or q.bagId~=id
    or q.session and q.session~=self.session or q.host and q.host~=host
    or other.pending or other.pair or other.blocked or other.primeCheck or other.reloaded~=nil
    or not self.api.distinct(b.h,other.h) then return stop() end
  local debit=single(r.stock,before)
  if debit and debit.n<0 and earlyCredit(q.stock,state,debit) then
    -- Never restore a source before its provisional credit has gone.
    return wait()
  end
  debit=single(q.stock,state)
  if not debit or debit.n>=0 or not earlyCredit(r.stock,before,debit) or d~=r.stock
    or readPair(self,b)~=before or readPair(self,other)~=state then return stop() end
  -- Neither side has ever issued a request. Adopt the host's unchanged
  -- destination through the normal verified S path, then refresh the source.
  q.returned,q.destination,q.target,q.key,q.host,q.session=state,b,d,k,host,self.session
  other.resume,other.query,other.at,other.unsent=true,0,now,state
  b.initial,b.early=before,nil
  D.event("chest","early_cancel",ref(peer),ref(k),item(debit.e),-debit.n)
  self.api.log("chest4 cancelling unsubmitted transfer during initial sync")
  return true
end
function C:receive(f)
  local k,op=f[3],f[2]
  if op=="T" or op=="T?" or op=="R" then return receivePair(self,f,self.api.now()) end
  local b=k and self.boxes[k]
  if not b or #k>400 or b.blocked and not self.host then return false end
  if b.creating and (not b.creating.confirmed or not observeNew(self,k,b)) then return false end
  local now=self.api.now()
  if self.host then
    local refresh=#f==6 and f[6]=="R"
    if op=="Q" and (#f==5 or #f==6 and f[6]=="?" or refresh) then
      local want=unsigned(f[5])
      if not want or #f==6 and want==0 then return false end
      local owner=watch(self,f[4])
      if not owner then return false end
      if #f==6 and not refresh and not revoked(b,owner,want) then b.cut={owner=owner,seq=want} end
      local receipt=b.receipts and b.receipts[owner]
      local match=receipt and not receipt.src and want>0 and receipt.seq==want
      if b.blocked then
        -- A lost fault is still replayable even when the native inventory
        -- cannot be read again. A pair waits for its matching T / T?.
        if not receipt or receipt.result~="fault" then return false end
        b.viewer=f[4]
        if match then send(self,k,b,want,"fault") end
        return true
      end
      local d=sample(self,b)
      if not d then return false end
      -- Reopening after an idle watch must not re-authorize requests
      -- anchored to the old snapshot, even if the inventory looks equal.
      if b.watch>0 and now>=b.watch then b.current,b.history=nil,{} end
      current(self,k,b,d)
      b.viewer,b.watch,b.at=f[4],now+WATCH,now
      if refresh then send(self,k,b,want,"refresh")
      elseif match then D.add("chest","e_replay");send(self,k,b,want,receipt.result) else send(self,k,b) end
      return true
    end
    local owner=sessionOwner(f[8])
    if (op~="E" and op~="E?") or #f~=8 or not owner or f[7]~=self.instance
        or f[8]~=self.viewer or f[8]~=b.viewer then return false end
    local seq,rev,change=unsigned(f[4]),unsigned(f[5]),canon(f[6])
    if not seq or seq==0 or not rev or rev==0 or not change then return false end
    local receipt=b.receipts and b.receipts[owner]
    local duplicate=receipt and seq<=receipt.seq
    if duplicate and (seq~=receipt.seq or rev~=receipt.rev or f[6]~=receipt.body) then
      D.add("chest","e_stale");return false
    end
    if b.blocked then
      if duplicate and receipt.result=="fault" then send(self,k,b,seq,"fault") end
      return false
    end
    local d=sample(self,b)
    if not d then D.add("chest","e_read_gap");return false end
    current(self,k,b,d)
    if duplicate then D.add("chest","e_replay");send(self,k,b,seq,receipt.result);return false end
    local base=op=="E" and now<b.watch and not revoked(b,owner,seq)
      and b.history[rev] and canon(b.history[rev])
    local desired=base and C.merge(base,canon(d),change,self.api.cap(b.h))
    local combined=format(desired)
    local status="deny"
    if combined then
      b.watch=now+WATCH
      local ok,written=pcall(save,self,b.h,combined,d)
      if ok and written then current(self,k,b,combined,true);status="ok"
      elseif sample(self,b)~=d then status="fault" end
    end
    remember(b,owner,{seq=seq,rev=rev,result=status,body=f[6]})
    b.lastSeq,b.lastResult=seq,status
    local reason=status=="ok" and 0 or op=="E?" and 1 or now>=b.watch and 2 or not base and 3
      or not combined and 4 or 5
    D.event("chest","e_host",ref(seq),ref(k),resultCode[status],reason,num(b.rev),
      observed(d,status=="ok" and combined or d))
    if status=="fault" then fail(self,k,b,"write verification",seq) end
    self.api.log("chest4 "..status.." seq="..seq.." rev="..b.rev)
    send(self,k,b,seq,status);return true
  end
  if op~="S" or #f~=9 or f[9]~=self.session or not validId(f[8]) then return false end
  if b.hold then
    if b.authority~=f[8] then b.hold.bad=true end
    return false
  end
  if b.pair then
    local p=b.pair
    if p.host~=f[8] then
      return stopPair(self,p.src,p.dst,self.boxes[p.src] or self.parked[p.src],
        self.boxes[p.dst] or self.parked[p.dst],"different transfer host")
    end
    if p.wait and b.resume and f[6]=="sync" and unsigned(f[5])==0 then
      local rev=unsigned(f[4])
      if not rev or rev<b.rev or rev==b.rev and f[7]~=b.base or not canon(f[7]) then return false end
      -- Q has re-established this viewer. Keep both original revisions:
      -- only T can decide whether a concurrent host edit wins.
      b.resume=nil
      return true
    end
    return false
  end
  local rev,ack,status,d=unsigned(f[4]),unsigned(f[5]),f[6],f[7]
  if not rev or rev<1 or not ack or not canon(d) then return false end
  local p=b.pending
  local sync=ack==0 and status=="sync"
  local r=b.rest
  if r then
    if not r.seq or p or status~="refresh" or ack~=r.seq then return false end
    sync=true
  end
  if p then
    if status=="fault" and p.seq==ack and b.authority==f[8] and rev>=b.rev and d=="-" then
      return fail(self,k,b,"host write unconfirmed")
    end
    if not (b.resume and sync) and
        (ack~=p.seq or (status~="ok" and status~="deny")
          or status=="ok" and rev<=(p.revision or b.rev)) then return false end
  elseif not sync or not b.initial then return false end
  local before=data(self,b.h)
  if not before then
    if p and p.forward then p.forward.bad=true end
    return false
  end
  -- All chests belong to the one loaded host. A fresh-looking snapshot
  -- from another process cannot rebase even a currently clean inventory.
  if b.authority and b.authority~=f[8] or self.authority and self.authority~=f[8] then
    if not sync then return false end
    local changed=p or before~=(b.base or b.initial)
    return fail(self,k,b,changed and "different host world with unconfirmed changes" or "different host world")
  end
  if rev<b.rev or (rev==b.rev and b.base and b.base~=d) then return false end
  if r then
    -- An unreadable registration cannot prove a transfer. Only an
    -- already equal image may settle it, with no write at either end.
    if now>=r.expires or before~=r.seen or not sameNative(r,b.h) or d~=(r.stock or before) then
      return fail(self,k,b,"changed chest on reopen")
    end
    if r.stock then
      local bag,id=readBag(self)
      if not unchanged(self,b,r) or id~=r.bagId or format(bag)~=r.after
        or b.primeCheck or not othersQuiet(self,b) then
        return fail(self,k,b,"changed transfer on reopen")
      end
    end
    b.rest=nil
  end
  if not p and not b.base and b.early and not firstSnapshot(self,k,b,before,d,now,f[8]) then return false end
  self.authority,b.authority,b.resume,b.creating=f[8],f[8],nil,nil
  if p and sync then
    -- Same running host, no receipt. Retry the original operation ID and
    -- original base revision. A coincident local change is not an ACK.
    D.add("chest","e_unanswered")
    transmit(self,k,b,p)
    p.at=now+(p.closed and 8 or 1.2)
    return true
  end
  if p then D.event("chest","e_reply",ref(ack),ref(k),resultCode[status],num(rev),
    waitMs(p,now),before==d and 1 or 0) end
  if p and p.h and not sameNative(p,b.h) and not (status=="ok" and before==d and not p.followup) then
    return fail(self,k,b,"replaced chest during pending edit")
  end
  if p and p.forward then return settleForward(self,p,before,d,rev,status,now) end
  -- A positive receipt may arrive between two observed deposits. Keep a
  -- single local copy briefly. A retry still has the same operation ID.
  if p and p.split and not p.split.bad and status=="ok" and now<p.split.untilAt
    and sameWindow(self,b,p,p.midpoint,now) and before==p.midpoint.last then
    if self.relayReceipt then return false end
    self.relayReceipt={p=p,untilAt=p.split.untilAt,message={table.unpack(f)}}
    D.add("chest","e_buffered")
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
  local target,undo,prev,guard=d
  local step=p and before~=anchor and observeMove(self,b,p,before,now)
  if p and status=="deny" then
    -- Revert only a proven, exact local transfer. Never infer a player's
    -- backpack from remote quantities or touch unrelated or changed slots.
    if before~=p.cur and not step or p.recipe or not self.api.undo or not p.proof
      or p.guard and not step and (not sameWindow(self,b,p,p.guard,now) or not othersQuiet(self,b)) then
      return fail(self,k,b,"conflict without transfer proof")
    end
    undo,prev,guard=p.proof,p.prev,step or p.guard
    if p.proofId then
      local bag,id=readBag(self)
      local final=format(bag)
      if id~=p.proofId or not final or p.reopened and final~=p.reopened then
        return fail(self,k,b,"backpack changed during pending edit")
      end
      guard=guard or {id=id,final=final}
    end
  elseif before~=anchor then
    if not p and b.base then
      -- A new host update arrived before the UI edit could be polled.
      sendEdit(self,k,b,anchor,before,now,b.bag);return true
    end
    local rebased=C.merge(canon(anchor),canon(d),canon(before),self.api.cap(b.h))
    target=format(rebased)
    if not target then
      if not step or not self.api.undo then return fail(self,k,b,"edits while waiting") end
      -- The first request settled. The remaining moves were never sent.
      undo,prev,guard,target=canon(step.mid),anchor,step,d
    end
  end
  if undo and before==prev and (not guard or guard.final~=format(undo)) then
    return fail(self,k,b,"unverified return")
  end
  if not save(self,b.h,target,before) then return fail(self,k,b,"client write verification") end
  if undo and before~=prev then
    local pass,undone=pcall(self.api.undo,undo,canon(prev),canon(before),guard)
    if not pass or not undone then
      local restored=data(self,b.h)==d and save(self,b.h,before,d)
      D.event("chest","undo_failed",ref(ack),ref(k),pass and 1 or 0,restored and 1 or 0)
      return fail(self,k,b,"unconfirmed inverse, chest restored="..tostring(restored))
    end
    self.api.log("chest4 conflict reversed "..ack)
  end
  if p then
    D.event("chest","e_done",ref(ack),ref(k),resultCode[status],num(rev),
      undo and (before~=prev and 1 or 2) or 0,target==d and 1 or 0,before~=target and 1 or 0)
  elseif before~=target then
    D.event("chest","c_change",ref(k),num(rev),target==d and 1 or 0,observed(before,target))
  end
  if not b.base and self.api.cap then b.capacity=self.api.cap(b.h) end
  b.pending,b.base,b.rev,b.initial,b.query=nil,d,rev,d,now+8
  b.unsent,b.primeCheck,b.reloaded=nil,nil,nil
  if target~=d then
    if step then
      local x,y=single(anchor,before),single(d,target)
      if not x or not y or x.n~=y.n or y.slot~=step.slot or not like(x.e,y.e) then step=nil end
    end
    -- A receipt can land between an observed bag withdrawal and the next
    -- destination poll. Do not misclassify the funded leg as a direct T.
    local q=p and p.midpoint
    local viaBag=q and q.moves>1 and q.direction<0 and not q.reversed and q.last==before
    if r then
      local proof=canon(r.bag)
      rememberBag(self,b,now,proof,r.bagId)
      sendEdit(self,k,b,d,target,now,proof,nil,true)
      if b.pending then b.pending.reopened=r.after end
    else sendEdit(self,k,b,d,target,now,step and canon(step.mid) or nil,step,viaBag) end
  else
    rememberBag(self,b,now,readBag(self))
  end
  return true
end
return C

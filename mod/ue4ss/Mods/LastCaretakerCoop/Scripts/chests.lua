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
function C:add(k,h,proposal)
  local b=self.boxes[k] or self.parked[k] or {rev=0,history={},lastSeq=0,watch=0}
  b.check=nil
  if b.pair and not rawequal(b.h,h) then b.pair.streamed=true end
  if not self.host and b.h~=h and (b.pending or b.unsent or b.primeCheck) then
    -- Streaming can recreate the old native inventory before the receipt
    -- arrives. Its contents are not a second player edit or a cancellation.
    b.reloaded=data(self,h) or false
    b.resume=true
  end
  b.h,b.at,b.query,b.supply=h,self.api.now()+1,0,nil
  self.parked[k],self.boxes[k]=nil,b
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
  if self.host then
    self.parked[k]={rev=b.rev,lastSeq=b.lastSeq,lastResult=b.lastResult,watch=0,
      history={},blocked=b.blocked,viewer=b.viewer,receipts=b.receipts,owners=b.owners}
  elseif b.pending or b.pair or b.blocked or b.unsent or b.primeCheck or b.creating then
    if b.creating then b.creating.failed=true end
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
local function remember(b,owner,r)
  if not b.receipts then b.receipts,b.owners={},{} end
  if not b.receipts[owner] then
    b.owners[#b.owners+1]=owner
    if #b.owners>8 then b.receipts[table.remove(b.owners,1)]=nil end
  end
  b.receipts[owner]=r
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
  if slot then return {slot=slot,n=count(b[slot])-count(a[slot]),e=a[slot] or b[slot]} end
end
local function paired(self,t,now)
  local a,b=self.boxes[t.src],self.boxes[t.dst]
  if not a or not b or a.blocked or b.blocked or a.pair~=t or b.pair~=t then return end
  if t.link==self.session and now<t.due then return end
  if t.link or a.resume or b.resume then query(self,t.src,a);query(self,t.dst,b)end
  t.link,t.due=self.session,now+1.25
  self.api.send("c","T",t.src,t.dst,t.seq,t.spec,t.host,self.session)
end
local function beginPair(self,k,b,d,cur,key,other,x,otherCur,now)
  if d.n>0 then k,key,b,other,d,x,cur,otherCur=key,k,other,b,x,d,otherCur,cur end
  self.serial=self.serial+1
  local t={src=k,dst=key,seq=self.serial,host=b.authority,left=cur,right=otherCur,
    ls=d.slot,rs=x.slot,item=d.e,lh=b.h,rh=other.h,li=b.h.inv,ri=other.h.inv,la=b.h.a,ra=other.h.a,
    spec=table.concat({b.rev,other.rev,d.slot,x.slot,-d.n},",")}
  b.pair,other.pair=t,t
  paired(self,t,now)
  return true
end
local function pairStart(self,k,b,prev,cur,now)
  local function watched(o)
    -- Replies to two Qs arrive one at a time. The peer chest can still be
    -- waiting for its S after a receipt or reconnect. Its acknowledged base
    -- remains usable: the host compares both original revisions together.
    return o.base and o.authority==b.authority and not o.blocked
      and (not o.resume or o.initial==o.base and o.reloaded==nil and not o.unsent)
      and not o.pair and not o.primeCheck and (o.craftUntil or 0)<now
  end
  if not watched(b) or b.resume or b.pending or b.base~=prev or not b.authority then return end
  local d=single(prev,cur)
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
  for name,o in pairs(self.boxes)do
    if o~=b and watched(o) then
      -- Include a delta already sent by this poll as a possible ambiguity.
      -- The traversal order must not resolve two indistinguishable deposits.
      local state=o.pending and o.pending.cur or data(self,o.h)
      local delta=state and single(o.base,state)
      if delta and like(d.e,delta.e) and math.abs(d.n)==math.abs(delta.n) then
        if o.pending or other or d.n==delta.n then return end
        key,other,x,otherCur=name,o,delta,state
      end
    end
  end
  if not other then return end
  return beginPair(self,k,b,d,cur,key,other,x,otherCur,now)
end
local function readPair(self,b)
  for _=1,2 do
    local ok,d=pcall(data,self,b.h)
    if ok and d then return d end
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
  if l==x or (l==u and restore(a,u,x)) then return "deny" end
  return "fault"
end
local function stopPair(self,k,l,a,b,why)
  fail(self,k,a,why);fail(self,l,b,why)
  return false
end
local function receivePair(self,f,now)
  local k,l,seq=f[3],f[4],unsigned(f[5])
  local a,b=self.boxes[k],self.boxes[l]
  if not a or not b or a==b or a.h==b.h or #k>400 or #l>400 or not seq or seq==0 then return false end
  if self.host then
    local owner=sessionOwner(f[8])
    if f[2]~="T" or #f~=8 or not owner or f[7]~=self.instance then return false end
    local live=a.viewer==f[8] and b.viewer==f[8]
    local function reply(r) self.api.send("c","R",k,l,seq,r.result,r.revs,self.instance,f[8]) end
    local ra,rb=a.receipts and a.receipts[owner],b.receipts and b.receipts[owner]
    if (ra and seq<=ra.seq) or (rb and seq<=rb.seq) then
      if ra and ra==rb and ra.seq==seq and ra.src==k and ra.dst==l and ra.spec==f[6]
        and (live or ra.result=="fault") then reply(ra) end
      return false
    end
    if not live or a.blocked or b.blocked or #f[6]>56 then return false end
    local i,j,s,d,n=f[6]:match("^(%d+),(%d+),(%d+),(%d+),(%d+)$")
    i,j,s,d,n=unsigned(i),unsigned(j),unsigned(s),unsigned(d),unsigned(n)
    if not i or not j or not s or not d or not n or i==0 or j==0 or s>100000 or d>100000 or n<1 or n>1000000 then return false end
    local x,y=readPair(self,a),readPair(self,b)
    if not x or not y then return false end
    current(self,k,a,x);current(self,l,b,y)
    local result="deny"
    if i==a.rev and j==b.rev and s<self.api.cap(a.h) and d<self.api.cap(b.h) then
      local u,v=canon(x),canon(y)
      local e=u[s]
      if e and e.n>=n and like(e,v[d]) and count(v[d])+n<=1000000 then
        v[d]={path=e.path,hex=e.hex,flags=e.flags,n=count(v[d])+n}
        e.n=e.n-n;if e.n==0 then u[s]=nil end
        u,v=format(u),format(v)
        if u and v then
          result=commit(self,a,b,x,y,u,v)
          if result=="ok" then current(self,k,a,u);current(self,l,b,v)end
        end
      end
    end
    local r={src=k,dst=l,seq=seq,spec=f[6],result=result,revs=a.rev..","..b.rev}
    remember(a,owner,r);remember(b,owner,r)
    if result=="fault" then stopPair(self,k,l,a,b,"uncertain transfer readback") end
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
  if f[6]=="fault" or t.unsafe or not samePair(self,t,a,b) or t.streamed and f[6]=="deny" then
    return stopPair(self,k,l,a,b,"transfer unsettled")
  end
  local left,right=readPair(self,a),readPair(self,b)
  local changed=left~=t.left or right~=t.right
  local d,x
  if changed then d,x=follow(self,t,a,b,left,right,now) end
  if changed and not d or not changed and t.nextL or not samePair(self,t,a,b) then
    return stopPair(self,k,l,a,b,"transfer unsettled")
  elseif f[6]=="ok" then
    a.base,b.base,a.rev,b.rev=t.left,t.right,i,j
    if d then return beginPair(self,k,a,d,left,l,b,x,right,now) end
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
  end
  for _,o in ipairs({a,b}) do
    o.pair,o.initial,o.bag,o.resume,o.query,o.at,o.supply=nil,o.base,nil,true,0,now,now+4
  end
  return true
end
-- A second move may precede the first receipt. Keep one local midpoint
-- only for exact, opposite one-slot changes in this chest and private bag.
-- A bag slot may differ on the second move. The public slot may not.
local function readBag(self)
  if self.api.bag then return self.api.bag(true) end
end
local function transfer(left,right,from,to)
  local d=single(left,right)
  local x=d and from and to and single(from,to)
  if x and d.n==-x.n and like(d.e,x.e) then return d end
end
local function midpoint(self,b,p,now)
  if not p.proof or not b.bagId or b.bagSession~=self.session or now-b.bagAt>.6 then return end
  local bag,id=readBag(self)
  if id~=b.bagId then return end
  local mid=format(bag)
  local d=transfer(p.prev,p.cur,format(p.proof),mid)
  if d then
    return {mid=mid,id=id,slot=d.slot,item=d.e,expires=now+3,link=self.session,h=b.h,inv=b.h.inv,a=b.h.a}
  end
end
local function sameWindow(self,b,p,q,now)
  return q and q.link==self.session and now<q.expires and not p.recipe and not b.primeCheck
    and (b.craftUntil or 0)<now and b.reloaded==nil and rawequal(q.h,b.h)
    and rawequal(q.inv,b.h.inv) and rawequal(q.a,b.h.a) and othersQuiet(self,b)
end
local function secondMove(self,b,p,before,now)
  local q=p.midpoint
  if not sameWindow(self,b,p,q,now) or p.followup and p.followup~=before then return end
  local bag,id=readBag(self)
  if id~=q.id then return end
  q.final=format(bag)
  local d=transfer(p.cur,before,q.mid,q.final)
  if d and q.slot==d.slot and like(q.item,d.e) then return q end
end
local function sendEdit(self,k,b,prev,cur,now,proof,guard)
  if b.pending then return end
  if pairStart(self,k,b,prev,cur,now) then return end
  -- Do not credit a third chest for a matching withdrawal from either
  -- side of an unsettled pair. Neither a receipt nor a failed reversal
  -- proves that a subsequent deposit was independently funded.
  local add=single(prev,cur)
  if add and add.n>0 then
    for name,o in pairs(self.boxes) do
      local t=o.pair
      if t and like(t.item,add.e) then
        local expected=name==t.src and (t.nextL or t.left) or (t.nextR or t.right)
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
  b.primeCheck,b.unsent=nil,nil
  self.serial=self.serial+1
  local p={seq=self.serial,revision=b.rev,prev=prev,cur=cur,proof=proof,at=now+1.2}
  if guard then p.guard=guard else p.midpoint=midpoint(self,b,p,now) end
  b.pending=p
  transmit(self,k,b,p)
end
local function client(self,k,b,d,now)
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
    if p.followup and p.followup~=d then p.midpoint=nil end
    p.followup=(d~=p.cur and d or nil)
  end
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
      self.proof,self.proofId=readBag(self)
    end
    b.bag,b.bagId,b.bagSession,b.bagAt=self.proof,self.proofId,self.session,now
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
    local ready=not b.creating or not b.blocked and observeNew(self,k,b)
    if ready and now>=b.at and not b.blocked then
      local near=(self.api.distance(b.h) or 1e9)<1600
      local open=near or b.creating or b.pair or b.pending or b.resume or b.unsent or b.primeCheck or b.watch>now or (b.supply and b.supply>now)
      b.at=now+(open and .15 or 1)
      if open then
        local d=data(self,b.h)
        if d then
          if self.host then
            if current(self,k,b,d) and b.watch>now then send(self,k,b) end
          else client(self,k,b,d,now) end
        elseif b.pair then b.pair.unreadable=true end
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
      if b.pending or b.pair or b.blocked or b.resume or b.unsent or b.primeCheck or b.creating then return false end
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
  if op=="T" or op=="R" then return receivePair(self,f,self.api.now()) end
  local b=k and self.boxes[k]
  if not b or b.blocked or #k>400 then return false end
  if b.creating and (not b.creating.confirmed or not observeNew(self,k,b)) then return false end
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
      if receipt and not receipt.src and want>0 and receipt.seq==want then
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
    remember(b,owner,{seq=seq,rev=rev,result=status,body=f[6]})
    b.lastSeq,b.lastResult=seq,status
    self.api.log("chest4 "..status.." seq="..seq.." rev="..b.rev)
    send(self,k,b,seq,status);return true
  end
  if op~="S" or #f~=9 or f[9]~=self.session or not validId(f[8]) then return false end
  if b.pair then
    local p=b.pair
    if p.host~=f[8] then
      return stopPair(self,p.src,p.dst,self.boxes[p.src] or self.parked[p.src],
        self.boxes[p.dst] or self.parked[p.dst],"different transfer host")
    end
    return false
  end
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
  b.authority,b.resume,b.creating=f[8],nil,nil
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
  local target,undo,prev,guard=d
  local step=p and before~=anchor and secondMove(self,b,p,before,now)
  if p and status=="deny" then
    -- Revert only a proven, exact local transfer. Never infer a player's
    -- backpack from remote quantities or touch unrelated or changed slots.
    if before~=p.cur and not step or p.recipe or not self.api.undo or not p.proof
      or p.guard and not sameWindow(self,b,p,p.guard,now) then
      return fail(self,k,b,"conflict without transfer proof")
    end
    undo,prev,guard=p.proof,p.prev,p.guard or step
  elseif before~=anchor then
    if not p and b.base then
      -- A new host update arrived before the UI edit could be polled.
      sendEdit(self,k,b,anchor,before,now,b.bag);return true
    end
    local rebased=C.merge(canon(anchor),canon(d),canon(before),self.api.cap(b.h))
    target=format(rebased)
    if not target then
      if not step or not self.api.undo then return fail(self,k,b,"edits while waiting") end
      -- The first move settled. The second cannot merge and was never sent.
      undo,prev,guard,target=canon(step.mid),anchor,step,d
    end
  end
  if undo and before==prev and (not guard or guard.final~=format(undo)) then
    return fail(self,k,b,"unverified return")
  end
  if not save(self,b.h,target) then return fail(self,k,b,"client write verification") end
  if undo and before~=prev then
    local pass,undone=pcall(self.api.undo,undo,canon(prev),canon(before),guard)
    if not pass or not undone then
      local restored=data(self,b.h)==d and save(self,b.h,before)
      return fail(self,k,b,"unconfirmed inverse, chest restored="..tostring(restored))
    end
    self.api.log("chest4 conflict reversed "..ack)
  end
  b.pending,b.base,b.rev,b.initial,b.query=nil,d,rev,d,now+8
  b.unsent,b.primeCheck,b.reloaded=nil,nil,nil
  if target~=d then
    if step and not transfer(d,target,step.mid,step.final) then step=nil end
    sendEdit(self,k,b,d,target,now,step and canon(step.mid) or nil,step)
  else
    b.bag,b.bagId=readBag(self)
    b.bagAt,b.bagSession=now,self.session
  end
  return true
end
return C

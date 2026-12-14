-- A guest may have loaded a copy of a newer host save. The actor in that
-- archive already exists. Bind its original native ID to the host session
-- key only after confirming the actor. Never create, move or delete it here.
local R={}
function R.runtime(s)
 if type(s)~="string" or #s>20 or not s:match("^%-%d+$") then return false end
 local v=math.tointeger(tonumber(s))
 return v and v<0 and tostring(v)==s
end
function R.source(tag,key,source)
 return tag=="C" and R.runtime(source) and (key:sub(1,1)=="C" or key=="H"..source)
end
local function sameItems(raw,list)
 if type(raw)~="string" or #raw>60000 or not list or #list<1 then return false end
 local a,b={},{}
 for s in (raw..";"):gmatch("([^;]*);") do a[#a+1]=s end
 for i,it in ipairs(list) do b[i]=it.path.."="..it.n end
 if #a~=#b then return false end
 table.sort(a);table.sort(b)
 return table.concat(a,";")==table.concat(b,";")
end
-- Return nil when the source was not in this loaded world. Return false
-- while it is loading or true to consume an offer (matched or refused).
function R.item(c,n,r)
 local pid=r.source
 if not pid or not c.seen[pid] then return end
 local function decline(reason)
  c.api.log("cargo5 refused saved identity: "..reason)
  c.uncertainSpawn[n]=true
  return true
 end
 -- A saved, single printer output may already be in the guest's hand when
 -- the host snapshot arrives. Link only the verified existing actor. The
 -- native ID, hand, motion trail and world object do not change here.
 local held=c.held==pid
 if not R.source(c.tag,n,pid) or not c:trusted(pid) or c.tomb[pid] or c.endQ[pid]
    or c.newQ[pid] or c.l2n[pid] or c.n2l[n]
    or held and (r.flags==nil or not c.connected or not c.trail[pid]) then return decline("busy") end
 local a=c.items[pid]
 if not a then
  r.resolveUntil=r.resolveUntil or c.api.now()+6
  if c.api.now()<r.resolveUntil then return false end
  return decline("not registered")
 end
 local d=c.api.describe(a)
 if not d or d.class~=r.class or (r.flags~=nil and r.flags~=d.flags) or not sameItems(d.items,r.items)
    or not c.api.savedItem or not c.api.savedItem(a,pid,r) or c.items[pid]~=a then return decline("mismatch") end
 -- An unlinked local grip was never accepted under this network key.
 -- Only a subsequent real held packet can start a paired grip for f6.
 local grips=c.cargo and c.cargo.grips
 if r.flags~=nil and grips and grips[pid] and grips[pid].who==c.tag then grips[pid]=nil end
 c.n2l[n],c.l2n[pid],c.spawned[n]=pid,n,pid
 c.api.log("cargo5 linked saved item")
 return true
end

-- Rekey the already registered Lua handles in one non-yielding operation.
-- No UE calls during the commit. Never transfer a pending chest transaction.
function R.module(c,reg,a,old,key,chests,boxes,power,sockKey,modKey,addr)
 if not reg or reg.mover~=old or c.tag~="C" or not c.connected
     or c.movers[old]~=a or c.movers[key] or modKey[addr] or c.held==old or c.trail[old]
     or c.modTomb[old] or c.modEndQ[old] or c.modTomb[key] or c.modEndQ[key]
     or c.modOwn[old] or c.modNewQ[old] or reg.npc or reg.boat or reg.pid
     or reg.plat or reg.door or reg.lever or not (reg.box or reg.power) then return end
 local function fresh(k)
  if k and k:sub(1,#old)==old then return key..k:sub(#old+1) end
 end
 local chest
 if reg.box then
  chest=chests.boxes[old]
  if reg.box~=old or not chest or chest.pending or chest.pair or chest.blocked or chest.creating
     or chest.reloaded~=nil or not chest.h
     or chest.h.a~=a or chests.boxes[key] or chests.parked[key] then return end
 end
 if reg.power and (reg.power~=old or not power.mods[old] or power.mods[key]) then return end
 for _,s in ipairs(reg.keys) do
  if not fresh(s) or not c.states[s] or c.states[fresh(s)] or c.inOrder[fresh(s)] then return end
 end
 for _,s in ipairs(reg.machine or {}) do
  if not fresh(s) or not boxes.boxes[s] or boxes.boxes[fresh(s)] then return end
 end
 for _,s in ipairs(reg.socks or {}) do
  if not fresh(s[1]) or sockKey[s[2]]~=s[1] or not c.socks[s[1]] or c.socks[fresh(s[1])] then return end
 end
 local function rename(t,k,new) t[new],t[k]=t[k],nil end
 local function replace(t,k,new)
  for i,s in ipairs(t) do if s==k then t[i]=new end end
 end
 c.movers[old],c.movers[key],modKey[addr],reg.mover=nil,a,key,key
 if chest then
  reg.box=key
  chests.boxes[old]=nil
  -- The native inventory is unchanged. Keep the observed pre-edit image
  -- even if its original Q never found a matching key on the host. Starting
  -- from the current contents would forget a withdrawal or deposit. Only
  -- the new identity's first S may supply a revision, never the old one.
  chests.boxes[key]={h=chest.h,at=0,query=0,rev=0,history={},lastSeq=0,watch=0,
    initial=chest.base or chest.initial,unsent=chest.unsent,supply=chest.supply,
    authority=chest.authority,
    primeCheck=chest.primeCheck,craftUntil=chest.craftUntil}
 end
 if reg.power then
  reg.power=key
  rename(power.mods,old,key);replace(power.order,old,key)
  power.mods[key].at=0
 end
 for i,s in ipairs(reg.keys) do
  local k=fresh(s)
  reg.keys[i]=k
  rename(c.states,s,k);rename(c.inOrder,s,k);replace(c.order,s,k)
  if c.shared[k]~=nil then c.deferred[k]=0 end
 end
 for i,s in ipairs(reg.machine or {}) do
  local k=fresh(s)
  reg.machine[i]=k
  rename(boxes.boxes,s,k)
  if boxes.shared[k] then boxes.boxes[k].fix=0 end
 end
 for _,entry in ipairs(reg.socks or {}) do
  local s=entry[1]
  local k=fresh(s)
  entry[1],sockKey[entry[2]]=k,k
  rename(c.socks,s,k);replace(c.sockOrder,s,k)
  if c.links[s] and not c.links[k] then c.links[k]=c.links[s] end
  c.links[s],c.linkTry[s]=nil,nil
  if c.links[k] then c.linkTry[k]=0 end
  for p,v in pairs(c.links) do if v==s then c.links[p]=k end end
  for _,t in pairs(c.socks) do if t.last==s then t.last=k end end
 end
 return true
end
return R

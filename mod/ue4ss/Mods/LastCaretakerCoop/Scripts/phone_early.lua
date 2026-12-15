-- A naturally ringing phone can already be active when the two games
-- finish loading. Offer that sound once, only on the first verified link.
-- A receipt for sound never permits a journal or counter change.
local D=require("coop_diag")
local J=require("phone_journal")
local E={}
local function id(v)
  if v and v:IsValid() then
    local i=v:GetAddress()
    if type(i)=="number" and i>0 then return i end
  end
end
local function age(t,start,n)return start and t>=start and t-start<=n end
local function clockDay()return tonumber(os.date("%d")) end
local function day(v)return type(v)=="number" and v>=1 and v<=31 and v%1==0 end
local function label(d,bits)
  if day(d) and type(bits)=="number" and bits>=0 and bits<0xfffff and bits%1==0 and (bits&(bits+1))==0 then
    return ("D%d.%05x"):format(d,bits)
  end
end
function E.decode(word)
  local d,h=word:match("^D([1-9]%d?)%.([%da-f][%da-f][%da-f][%da-f][%da-f])$")
  if d and label(tonumber(d),tonumber(h,16))==word then return word end
end
local function idleSource(r)
  local src=r.a.LogFragmentUnlockSource
  if id(src) and src:GetClass():GetFName():ToString()=="BP_Voyage_Log_Unlock_Source_Answer_Phone_C"
    and src.bUnlockInAnyOrder==false and not id(src.UnlockedLogData) and src.UnlockedFragmentIndex==-1 then return id(src) end
end
local function clean(r,pawn,pc)
  if not id(pc) or not id(pawn) or pc:IsLocalController()~=true or id(pc.Pawn)~=id(pawn)
    or id(pawn:GetController())~=id(pc) or id(pc:GetWorld())~=r.wid or pawn:IsAlive()~=true then return end
  local stat=StaticFindObject("/Script/Engine.Default__GameplayStatics")
  if not id(stat) or stat:IsGamePaused(pawn:GetWorld())~=false then return end
  local svc=FindFirstOf("VoyageGameStateSubsystem")
  return id(svc) and svc:HasPendingSaveGame()==false
end
E.clean=clean
function E.sender(r,e,s,pawn,pc,transfer)
  local b=e.active
  return b and transfer==b.world and s.ring and s.on and s.day==b.day and s.play==b.play
    and not s.wave and not e.input and not e.slot and not e.conflict
    and r.a.IsBound==true and id(r.a["My Character"])==b.who and b.who==id(pawn)
    and idleSource(r)==b.src and clean(r,pawn,pc) and label(clockDay(),J.mask(pawn))==b.word
end
function E.owned(r,e)
  if e.input or e.slot or e.conflict or id(r.a["My Character"]) or r.a.IsBound~=false then return false end
  return idleSource(r)==e.source
end
function E.first(p,s,now,worldId,pawn)
  if type(worldId)~="string" or #worldId~=32 or not worldId:match("^[a-f0-9]+$") or p.firstWorld==worldId then D.add("phone","early_ineligible");return end
  p.firstWorld=worldId
  if not p.inputBound or not s.on or s.wave or not day(s.day) then D.event("phone","early",1);return end
  local early=s.ring and p.actor.a.IsBound==true and s.day==clockDay()
  if not early and (s.ring or s.audio or p.actor.a.IsBound~=false or s.day==clockDay()) then D.event("phone","early",2);return end
  local who=id(p.actor.a["My Character"])
  local src=idleSource(p.actor)
  if not src or early and who~=id(pawn) or not early and who then D.event("phone","early",src and 4 or 3);return end
  local word=label(clockDay(),J.mask(pawn))
  if not word then D.event("phone","early",5);return end
  D.event("phone","early",early and 6 or 7)
  return {at=now,ring=early,play=s.play,day=s.day,actor=p.actor.aid,world=worldId,word=word,src=src,who=who}
end
function E.check(p,s,now,pc,pawn,worldId)
  local b=p.early
  if not b or not age(now,b.at,14) or b.world~=worldId or p.call or p.mirrored or p.ended
    or p.block or p.ready or s.wave or not s.on or s.play~=b.play or s.day~=b.day or s.ring~=b.ring
    or p.actor.aid~=b.actor or p.actor.a.IsBound~=b.ring or not b.ring and s.audio
    or b.peer and (not p.peer or p.peer.from~=b.peer) then
    D.event("phone","early",b and now-b.at>14 and 8 or 9)
    return
  end
  if p.peer then b.peer=p.peer.from end
  -- Do not poll the save subsystem at frame rate. Both confirmation
  -- messages still require a current unobstructed player and save check.
  if id(p.actor.a["My Character"])~=b.who or idleSource(p.actor)~=b.src then D.event("phone","early",10);return end
  if p.pending and (not clean(p.actor,pawn,pc) or label(clockDay(),J.mask(pawn))~=b.word) then D.event("phone","early",11);return end
  return b
end
local function mutual(p,q,now,op)
  local b,z=p.early,q.echo
  return b and q.play==b.play and age(now,q.at,.55) and b.peer==q.from and z and z.to==q.from
    and z.op==op and z.seq==q.ack and age(now,z.at,2.8) and z.at>=b.at
end
function E.offer(p,q,now)
  return p.early and p.early.ring and q.op=="I" and mutual(p,q,now,"X")
end
function E.accept(p,q,now)
  local b=p.early
  if not b or b.ring or not mutual(p,q,now,"I") or q.day~=b.word then
    D.event("phone","early_rx",1,q.event,q.seq,q.ack)
    p.early=nil
    return false
  end
  if not b.probe then
    D.event("phone","early_rx",2,q.event,q.seq,q.ack)
    b.probe={at=now,seq=q.seq,event=q.event,ack=q.ack,day=q.day}
    p.tx=0
    return false
  end
  local v=b.probe
  if not age(now,v.at,2.8) or v.day~=q.day or v.event~=q.event then D.event("phone","early_rx",3,q.event,q.seq,q.ack);p.early=nil;return false end
  if q.seq<=v.seq or q.ack<=v.ack or q.echo.at<v.at or now-v.at<.15 then D.add("phone","early_repeat");return false end
  D.event("phone","early_rx",4,q.event,q.seq,q.ack)
  p.early=nil
  return true
end
return E

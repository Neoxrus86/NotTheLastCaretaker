-- A ship printer or the hand crafting component can debit a chest the
-- player cannot currently reach. Only watch an inventory the engine lists
-- AND the existing chest registry identifies. No inventory writes here.
local D=require("coop_diag")
local M={}
local notes=setmetatable({},{__mode="k"})
local sequence=0
M.__index=M
local function id(x) if x and x:IsValid() then return x:GetAddress() end end
local function name(x)return x:GetClass():GetFName():ToString()end
local function source(self,z,wid,now,prime,job)
  if type(z)=="userdata" and z:type()=="RemoteUnrealParam" then z=z:get() end
  -- Resolve the FWeakObjectPtr now. No wrappers outlive this callback.
  local inv=z:Get()
  if not id(inv) or id(inv:GetWorld())~=wid then return end
  local a=inv:GetOwner()
  if not id(a) or a:IsActorBeingDestroyed() then return end
  local key=self.lookup(id(a))
  local b=key and self.chests.boxes[key]
  if not b or not b.h or id(b.h.inv)~=id(inv) or id(b.h.a)~=id(a) then return end
  if job and job.post then
    local r=job.inputs[key]
    if r and r.actor==id(a) and r.inv==id(inv) then
      job.inputs[key]=nil
      local prior=b.printDebit
      local clean=self.chests:readback(key,b.h,now,r.token)
      local trace,d=notes[job],b.printDebit
      if trace then
        trace.read=trace.read+1
        if clean then trace.clean=trace.clean+1
        elseif d and d~=prior and d.t==now and rawequal(d.h,b.h)
            and d.session==r.token.session and d.before==r.token.before then
          trace.debit=trace.debit+1
          D.event("build","source_debit",trace.n,D.ref(key))
        end
      end
      return clean
    end
    return
  end
  if job and job.inputs[key] then return end
  local paired=job and job.count<64 and job.bytes<1000000
  local watched,token=self.chests:source(key,b.h,now,prime,paired)
  if paired and token then
    job.inputs[key]={actor=id(a),inv=id(inv),token=token}
    job.count=job.count+1
    job.bytes=job.bytes+#token.before
  end
  return watched
end
local function observe(self,c,pawn,world,now,prime,job)
  local wid=id(world)
  if not wid or not id(c) or id(c:GetWorld())~=wid or not id(pawn) or id(pawn:GetWorld())~=wid
      or name(c)~="VoyageFabricatorComponent" then return end
  local a=c:GetOwner()
  if not id(a) or a:IsActorBeingDestroyed() or (id(a)~=id(pawn) and name(a)~="BP_Module_Fabricator_C")
      or id(a.VoyageFabricator)~=id(c) then return end
  local machine=id(a)~=id(pawn)
  if machine then
    local p,l=pawn:K2_GetActorLocation(),a:K2_GetActorLocation()
    if (p.X-l.X)^2+(p.Y-l.Y)^2+(p.Z-l.Z)^2>5000^2 then return end
  end
  local list=c.CurrentInventories
  if not list or #list>512 then return end
  if job then
    if job.post then
      if job.wid~=wid or job.c~=id(c) or job.pawn~=id(pawn) or job.owner~=id(a) then return end
    else
      job.wid,job.c,job.pawn,job.owner=wid,id(c),id(pawn),id(a)
      notes[job].kind=machine and 2 or 1
    end
  end
  for i=1,#list do
    if i>#list then break end
    local ok,watched=pcall(source,self,list[i],wid,now,prime,job)
    if not ok and job then D.add("build","source_error") end
    if ok and watched and not (job and job.post) then self.total=self.total+1 end
  end
end
function M.new(chests,lookup)
  return setmetatable({chests=chests,lookup=lookup,due=0,total=0},M)
end
function M:prime(c,pawn,world,now,fn)
  if self.chests.host then return end
  local previous=self.job
  self.job=nil
  -- Nested invocations cannot be paired safely. Keep both broad guards.
  local job
  if not previous or now-previous.at>.4 then job={at=now,inputs={},count=0,bytes=0} end
  if job then
    sequence=sequence%2147483647+1
    notes[job]={n=sequence,kind=0,read=0,clean=0,debit=0}
  else D.add("build","source_nested") end
  observe(self,c,pawn,world,now,true,job)
  self.job=job
  if job then
    local z=notes[job]
    D.event("build","source_begin",z.n,fn=="QueueItem" and 1 or fn=="CancelCurrentItem" and 2 or 0,z.kind,job.count)
  end
end
function M:finish(c,pawn,world,now)
  local job=self.job
  self.job=nil
  if self.chests.host or not job or now<job.at or now-job.at>.4 then D.add("build","source_unpaired");return end
  job.post=true
  observe(self,c,pawn,world,now,false,job)
  local z=notes[job]
  if z then D.event("build","source_end",z.n,job.count,z.read,z.clean,z.debit) end
end
function M:tick(now,world,pawn,printers)
  if self.job and now-self.job.at>.4 then D.add("build","source_expired");self.job=nil end
  if self.chests.host or now<self.due or not id(pawn) or not id(world) then return end
  self.due=now+.85
  self.total=0
  pcall(observe,self,pawn.VoyageFabricator,pawn,world,now,false)
  local count=0
  for _,a in pairs(printers or {})do
    if count>=16 then break end
    if id(a) then
      count=count+1
      pcall(function()observe(self,a.VoyageFabricator,pawn,world,now,false)end)
    end
  end
end
return M

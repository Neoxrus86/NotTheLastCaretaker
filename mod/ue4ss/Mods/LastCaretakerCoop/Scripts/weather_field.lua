-- The engine queries VoyageWeatherVolume at the point of use (visibility,
-- instruments, wind forces, water). CurrentClimate is a short-lived result.
-- Match the host with guest-only native volumes. Nothing is added to a preset,
-- persistent actor or a map object. All owned volumes are dropped on stale data.
local D=require("coop_diag")
local Z={}
Z.__index=Z
local function valid(v)return v and v:IsValid()end
local function id(a)if valid(a)then return a:GetAddress()end end
local function name(a)return a:GetFName():ToString()end
local function belongs(a,wid)
 return valid(a) and id(a:GetWorld())==wid and not a:GetFullName():find("Default__",1,true)
end
local function finite(v,lo,hi)return type(v)=="number" and v>=lo and v<=hi end
local function sane(v)
 return v and finite(v[1],-150,200) and finite(v[2],-150,200) and finite(v[3],-150,200)
  and finite(v[4],0,500) and finite(v[5],0,20) and finite(v[6],0,15) and finite(v[7],0,20)
  and finite(v[8],-720,720) and finite(v[9],0,450)
end
local function presetKey(k)
 return type(k)=="string" and #k<=64 and k:match("^DA_WeatherPreset_[%w_]+$") and not k:lower():find("cheat",1,true)
end
local function owned(o,wid)
 return o and belongs(o.a,wid) and not o.a:IsActorBeingDestroyed()
    and id(o.a)==o.id and name(o.a:GetClass())=="VoyageWeatherVolumeActor"
    and id(o.a.Volume)==o.component and id(o.a.Volume:GetOwner())==o.id
end
local function remove(o,wid)
 if owned(o,wid) then
  local v=o.a.Volume
  v.Multiplier=0;v.WeatherMask=0;v.Modified=true
  o.a:K2_DestroyActor()
 end
end
function Z.new(log)
 local self=setmetatable({log=log},Z)
 self:reset()
 return self
end
local function endHold(self,how)
 local h=self.interrupted
 self.interrupted=nil
 if h and h.since then
  local ms=math.max(0,math.floor((os.clock()-h.since)*1000+.5))
  pcall(self.log,"weather7 hold end result="..how.." ms="..ms)
 end
end
function Z:clear()
 self.wx=nil
 endHold(self,"released")
 self:restore()
 self.lastCount,self.gain,self.command,self.still=nil,nil,nil,nil
 for _,o in pairs(self.created or {})do pcall(remove,o,self.wid)end
 if self.created and next(self.created) then pcall(self.log,"weather5 guest local weather restored")end
 self.created={}
end
function Z:reset()
 self:clear()
 self.wid,self.role,self.info,self.preset,self.lastSeq=nil,nil,nil,nil,0
 self.noWaves,self.refreshAt,self.assetDue=nil,0,0
 self.ocean,self.oceanNext,self.windLog=nil,0,0
 self.next,self.report,self.retry,self.failed,self.seq=0,0,0,0,0
end
-- Sampling the current wind does not reproduce the ocean. The game remembers
-- two bearings and blends them. Read the one ocean in the active world, then
-- only the four runtime scalars of its currently running Voyage generator.
local function bearings(a,b,c,d)
 return finite(a,-720,720) and finite(b,-720,720) and finite(c,0,1) and (d==1 or d==-1)
end
local function parseWind(f)
 local t={}
 for i=5,8 do
  local s=f[i]
  if type(s)~="string" or #s>16 or not s:match("^%-?%d+%.?%d*$") then return end
  t[i-4]=tonumber(s)
 end
 if bearings(t[1],t[2],t[3],t[4]) then return t end
end
local function ocean(self,now)
 local b=self.ocean
 if not belongs(b,self.wid) then
  if now<self.oceanNext then return end
  self.oceanNext=now+4
  b=nil
  for _,a in pairs(FindAllOf("WaterBodyOceanComponent") or {}) do
   if belongs(a,self.wid) then
    if b then return end
    b=a
   end
  end
  if not b then return end
  self.ocean=b
 end
 local ref=b:GetWaterWaves()
 if not valid(ref) or name(ref:GetClass())~="WaterWavesAssetReference" then return end
 local asset=ref.WaterWavesAsset
 if not valid(asset) then return end
 local waves=asset.WaterWaves
 if not valid(waves) then return end
 local g=waves.GerstnerWaveGenerator
 if not valid(g) or name(g:GetClass())~="VoyageGerstnerWaterWaveGenerator"
    or id(g:GetOuter())~=id(waves) or not g:GetFullName():find("/Game/Data/WW_GerstnerWaves_Ocean.WW_GerstnerWaves_Ocean:WaterWaves.",1,true) then return end
 if bearings(g.WindAnglePrev,g.WindAngleNext,g.WindLerp,g.WindLerpDir) then return g end
end
local function reportWind(self,now)
 local g=ocean(self,now)
 if not g then return end
 return ("\t%.8f\t%.8f\t%.6f\t%.0f"):format(g.WindAnglePrev,g.WindAngleNext,g.WindLerp,g.WindLerpDir)
end
local function alignWind(self,now)
 local f=self.info
 if not f or not f.wind or f.used or now<f.at or now-f.at>.55 or not self.created.base then return end
 f.used=true
 local g=ocean(self,now)
 if not g then return end
 local a,b,c,d=table.unpack(f.wind)
 local da,db=math.abs(g.WindAnglePrev-a),math.abs(g.WindAngleNext-b)
 if da<.00001 and db<.00001 and math.abs(g.WindLerp-c)<.04 and g.WindLerpDir==d then return end
 -- Leave amplitude, wave count, seed, arrays, component and asset bindings
 -- untouched. The weather subsystem performs the normal frame update.
 g.WindAnglePrev=a
 g.WindAngleNext=b
 g.WindLerp=c
 g.WindLerpDir=d
 if now>=self.windLog then
  self.windLog=now+25
  self.log(("weather5 ocean alignment delta=%.5f,%.5f current=%.5f,%.5f blend=%.4f"):format(
    da,db,g.WindAnglePrev,g.WindAngleNext,g.WindLerp))
 end
end
-- A moving weather front has both an area and a priority. The cloud mask
-- generator renders these shapes independently of GetWeather(player). Copy
-- their geometry in descending priority. Never accept a class or asset path.
local MAX=6
local FLAGS=4|8|32|128
local DEFAULT="DA_WeatherPreset_Default"
local function geometry(k,flag,m,x,y,z,r,h,edge)
 return presetKey(k) and k~=DEFAULT and finite(flag,1,255) and flag&FLAGS==flag
   and flag&(4|32)~=0 and finite(m,0,10000) and finite(x,-50000000,50000000)
   and finite(y,-50000000,50000000) and finite(z,-3000000,3000000)
   and finite(r,1000,3000000) and finite(h,1000,3000000) and finite(edge,0,3000000)
end
local function unpackLayers(text,count)
 if type(text)~="string" or #text>1050 or type(count)~="string" or not count:match("^[0-6]$") then return end
 if count=="0" then if text=="-" then return {} end;return end
 local out={}
 for row in (text..":"):gmatch("([^:]*):")do
  if #out>=MAX or #row>165 then return end
  local k,a,b,c,d,e,f,g,l=row:match("^([%w_]+),(%d+),(%d+),(%-?%d+),(%-?%d+),(%-?%d+),(%d+),(%d+),(%d+)$")
  if not k then return end
  local flag,m,x,y,z,r,h,edge=tonumber(a),tonumber(b),tonumber(c),tonumber(d),tonumber(e),tonumber(f),tonumber(g),tonumber(l)
  if not geometry(k,flag,m,x,y,z,r,h,edge) then return end
  out[#out+1]={key=k,flag=flag,m=m/10000,X=x,Y=y,Z=z,r=r,h=h,edge=edge}
 end
 if #out==tonumber(count) then return out end
end
function Z:receive(f,role,now)
 if f[1]~="field" then return false end
 if role~="C" or (#f~=4 and #f~=8) or type(f[2])~="string" or #f[2]>10 or not f[2]:match("^[1-9]%d*$") then return true end
 local seq=tonumber(f[2])
 if seq<=self.lastSeq and (not self.info or now-self.info.at<3.5) or seq>2147483647 then return true end
 local layers=unpackLayers(f[3],f[4])
 if not layers then return true end
 local wind
 if #f==8 then wind=parseWind(f);if not wind then return true end end
 self.info,self.lastSeq={at=now,layers=layers,wind=wind},seq
 return true
end
local function dynamic(v,wid,includeTransient)
 if not belongs(v,wid) or not valid(v.WeatherPreset) then return end
 local a=v:GetOwner()
 if not belongs(a,wid) or a:IsActorBeingDestroyed() or id(a.Volume)~=id(v) then return end
 local cls=name(a:GetClass())
 if (cls=="WeatherVolumeActor_C" and a.Dynamic==true) or (includeTransient and cls=="VoyageWeatherVolumeActor") then return a end
end
local function dist2(a,b)return (a.X-b.X)^2+(a.Y-b.Y)^2+(a.Z-b.Z)^2 end
local function scan(ws,where,wid)
 local picked={}
 local volumes=ws.WeatherVolumes
 if #volumes>512 then return end
 volumes:ForEach(function(_,value)
  local v=value:get()
  if not dynamic(v,wid,true) or v.WeatherMask & (4|32)==0
     or not finite(v.Multiplier,0,1.001) or not finite(v.Priority,-10,10) then return end
  local p=v:K2_GetComponentLocation()
  if dist2(p,where)>(v.Radius+v.InterpolationRange+1800000)^2 then return end
  local flag=v.WeatherMask & FLAGS
  local m=math.min(10000,math.floor(v.Multiplier*10000+.5))
  local k=name(v.WeatherPreset)
  if not geometry(k,flag,m,p.X,p.Y,p.Z,v.Radius,v.Height,v.InterpolationRange) then return end
  local row=("%s,%d,%d,%.0f,%.0f,%.0f,%.0f,%.0f,%.0f"):format(k,flag,m,p.X,p.Y,p.Z,v.Radius,v.Height,v.InterpolationRange)
  picked[#picked+1]={priority=v.Priority,row=row,order=#picked+1}
 end)
 if #picked>MAX then return end
 table.sort(picked,function(a,b)return a.priority>b.priority or a.priority==b.priority and a.order<b.order end)
 local rows={}
 for i,x in ipairs(picked)do rows[i]=x.row end
 return #rows==0 and "-" or table.concat(rows,":"),#rows
end
-- Play native cloud maps from the host. A second, unrelated local storm
-- otherwise darkens the sky even when the instruments and sun angle match.
-- Save only the single bit we changed and relinquish it on ownership loss.
local function still(self,o)
 local v=o.v
 local a=dynamic(v,self.wid,false)
 return a and id(a)==o.actor and id(v)==o.component and id(v.WeatherPreset)==o.preset
    and v.WeatherMask==o.mask
end
local function restore(self,o)
 if still(self,o) then o.v.WeatherMask=o.mask|4;o.v.Modified=true end
end
local function localClouds(self,ws,now)
 if now<self.cloudDue then return end
 self.cloudDue=now+.55
 for key,o in pairs(self.muted)do
  local good,held=pcall(still,self,o)
  if not good or not held then self.muted[key]=nil end
 end
 local volumes=ws.WeatherVolumes
 if #volumes>512 then error("weather volume limit")end
 volumes:ForEach(function(_,value)
  local v=value:get()
  local a=dynamic(v,self.wid,false)
  if not a or v.WeatherMask&4==0 then return end
  local mask=v.WeatherMask & 251
  self.muted[id(v)]={v=v,actor=id(a),component=id(v),preset=id(v.WeatherPreset),mask=mask}
  v.WeatherMask=mask;v.Modified=true
 end)
end
function Z:restore()
 local n,failed=0,0
 for _,o in pairs(self.muted or {})do
  if pcall(restore,self,o) then n=n+1 else failed=failed+1 end
 end
 if n+failed>0 then self.log("weather5 local cloud flags released="..n.." errors="..failed) end
 self.muted={};self.cloudDue=0
end
local function layer(self,w,where,slot)
 local o=self.created[slot]
 if owned(o,self.wid) then
  local p=o.a:K2_GetActorLocation()
  if type(slot)=="number" or slot=="host" then
   if dist2(p,where)>10^2 then
    local moved=o.a:K2_TeleportTo({X=where.X,Y=where.Y,Z=where.Z},{Pitch=0,Yaw=0,Roll=0})
    if not moved and dist2(o.a:K2_GetActorLocation(),where)>200^2 then error("front move")end
   end
   return o.a.Volume
  end
  if dist2(p,where)<7500^2 then return o.a.Volume end
  remove(o,self.wid)
 end
 self.created[slot]=nil
 local cls=StaticFindObject("/Script/Voyage.VoyageWeatherVolumeActor")
 if not valid(cls) then return end
 local loc={X=where.X,Y=where.Y,Z=where.Z}
 local a=w:SpawnActor(cls,loc,{Pitch=0,Yaw=0,Roll=0})
 if not valid(a) then return end
 o={a=a,id=id(a),component=id(a.Volume)}
 if not owned(o,self.wid) then
  if id(a:GetClass())==id(cls) then a:K2_DestroyActor() end
  return
 end
 self.created[slot]=o
 local v=a.Volume
 v.WeatherMask=0;v.Multiplier=0
 v.Radius=20000;v.Height=50000;v.InterpolationRange=1000;v.Priority=slot=="air" and 28 or slot=="host" and 29 or slot=="base" and 19 or (26-slot)
 return v
end
local fields={"MaxTemp","MinTemp","Temperature","Precipitation","Thunder","CloudCoverage","FogDensity"}
local function climate(self,w,where,data)
 local v=assert(layer(self,w,where,"air"),"local volume unavailable")
 local cl,wind=v.Climate,v.Wind
 for i,k in ipairs(fields)do cl[k]=data[i] end
 wind.Direction=data[8]
 self.command=math.min(450,data[9]*(self.gain or 1))
 wind.SpeedInKm=self.command
 v.Multiplier=1
 v.WeatherMask=223 -- climate and wind; the waves are blended separately
 v.Modified=true
end
-- The strong local climate layer covers the deck. At a weather boundary
-- preserve a distinct reading around the host, leaving the guest clear.
local function homeClimate(self,w,where,r,peer,now)
 local o=self.created.host
 local h,g=r.home,r.v
 local active=sane(h) and peer and finite(peer.t,now-1.65,now)
   and finite(peer.x,-1e7,1e7) and finite(peer.y,-1e7,1e7) and finite(peer.z,-1e7,1e7)
   and (math.abs(h[3]-g[3])>.25 or math.abs(h[4]-g[4])>.25 or math.abs(h[6]-g[6])>.05
     or math.abs(h[7]-g[7])>.02 or math.abs((h[8]-g[8]+180)%360-180)>5 or math.abs(h[9]-g[9])>1)
 local pos=active and {X=peer.x,Y=peer.y,Z=peer.z}
 local d=pos and math.sqrt((pos.X-where.X)^2+(pos.Y-where.Y)^2) or 0
 if d<280 or d>50000 then
  if owned(o,self.wid) and o.a.Volume.WeatherMask~=0 then
   o.a.Volume.WeatherMask=0;o.a.Volume.Multiplier=0;o.a.Volume.Modified=true
  end
  return
 end
 local v=assert(layer(self,w,pos,"host"),"host volume unavailable")
 local at=v:K2_GetComponentLocation()
 if dist2(at,pos)>40^2 then v.WeatherMask=0;v.Modified=true;return end
 local c,wind=v.Climate,v.Wind
 for i,k in ipairs(fields) do c[k]=h[i] end
 wind.Direction=h[8];wind.SpeedInKm=math.min(450,h[9]*(self.gain or 1))
 v.Radius=math.min(15000,d*.37);v.Height=math.max(1200,v.Radius)
 v.InterpolationRange=math.min(650,d*.08)
 v.Multiplier=1;v.WeatherMask=223;v.Modified=true
end
local function preset(self,k,now)
 if not presetKey(k) then return end
 local obj=self.preset and self.preset[k]
 if obj and valid(obj) and name(obj)==k then return obj end
 if now<(self.refreshAt or 0) then return end
 self.refreshAt=now+3
 local t={}
 for _,a in pairs(FindAllOf("VoyageWeatherPreset") or {})do
  if valid(a) then
   local key=name(a)
   if presetKey(key) and #a.WaveProperties<=8 then
    if t[key]~=nil then t[key]=false else t[key]=a end
   end
  end
 end
 self.preset=t
 return t[k]
end
local function release(self,key)
 local o=self.created[key]
 if o then pcall(remove,o,self.wid);self.created[key]=nil end
end
local function releaseLayers(self)
 for i=1,MAX do release(self,i) end
 release(self,"base")
 self:restore()
end
local function wave(self,w,where,slot,src,f)
 local v=assert(layer(self,w,where,slot),"wave layer unavailable")
 local o=self.created[slot]
 local mask=f and f.flag or 32
 if o.source~=id(src) or o.flag~=mask then
  v.WeatherMask=0
  if mask&32~=0 then
   v.WaveProperties=src.WaveProperties
   if #v.WaveProperties~=#src.WaveProperties then error("wave count")end
  end
  if f then
   v.WeatherPreset=src
   v.Climate=src.Climate
  end
  o.source=id(src);o.flag=mask
 end
 if f then
  v.Radius=f.r;v.Height=f.h;v.InterpolationRange=f.edge
 end
 v.Multiplier=f and f.m or 1;v.WeatherMask=mask;v.Modified=true
end
local function waves(self,w,ws,where,now)
 local f=self.info
 local default=f and now-f.at>=0 and now-f.at<=2.5 and preset(self,DEFAULT,now)
 if not default or #default.WaveProperties<1 then releaseLayers(self);return end
 local list=f.layers
 local assets={}
 for i,x in ipairs(list)do
  local asset=preset(self,x.key,now)
  if not asset or asset.WeatherMask & x.flag~=x.flag or x.flag&32~=0 and #asset.WaveProperties<1
     or dist2(x,where)>(x.r+x.edge+2300000)^2 then
   if now>=(self.assetDue or 0) then
    self.assetDue=now+12;self.log("weather5 native fallback for "..x.key)
   end
   releaseLayers(self);return
  end
  assets[i]=asset
 end
 wave(self,w,where,"base",default)
 for i=1,MAX do
  local x=list[i]
  if x then wave(self,w,x,i,assets[i],x) else release(self,i) end
 end
 localClouds(self,ws,now)
 if self.lastCount~=#list then
  self.lastCount=#list
  self.log("weather5 active fronts="..#list)
 end
end
-- The guest's native wind includes a slowly changing gust coefficient.
-- Measure before changing the command. A transient cannot amplify the target
-- by more than 30 percent, and stale data never carries a correction over.
local function gain(self,ws,where)
 local cmd=self.command
 if not cmd or cmd<1 or not self.created.air then return 1 end
 local c,v,t={},{},{}
 if not ws:GetWeather(where,c,v,t) or not finite(v.SpeedInKm,.65*cmd,1.5*cmd) then return 1 end
 local g=math.max(.76,math.min(1.30,cmd/v.SpeedInKm))
 return .32*(self.gain or 1)+.68*g
end
-- Compare the existing native read with the preceding successful air-layer
-- target, not with a new packet waiting for this tick. Keep primitives only.
local function milli(v)return math.floor(v*1000+.5)end
local function inspect(self,ws,where,data,now)
 local c,v,waves={},{},{}
 if ws:GetWeather(where,c,v,waves) and finite(c.Temperature,-150,200) and finite(c.Precipitation,0,500)
     and finite(v.Direction,-720,720) and finite(v.SpeedInKm,0,450) then
  local temp,rain,dir,speed=c.Temperature,c.Precipitation,v.Direction,v.SpeedInKm
  self.log(("weather5 guest native query temp=%.2f rain=%.2f direction=%.2f speed=%.2f layers=%d host=%.2f/%.2f/%.2f/%.2f"):format(
   temp,rain,dir,speed,#waves,data[3],data[4],data[8],data[9]))
  local a=self.wx
  if self.interrupted or not a or not finite(now-a.received,0,.75)
     or now<=a.applied or a.applied<a.received or not finite(a.seq,1,2147483647) or a.seq%1~=0 then
   D.add("water","wx_stale")
   return true
  end
  local dt,dr,dv=milli(temp-a.temp),milli(rain-a.rain),milli(speed-a.speed)
  local bearing=math.min(speed,a.speed)>=1 and milli((dir-a.dir+180)%360-180)
  D.sample("water","wx_temp_milli",math.abs(dt))
  D.sample("water","wx_rain_milli",math.abs(dr))
  D.sample("water","wx_speed_milli",math.abs(dv))
  if bearing then D.sample("water","wx_dir_mdeg",math.abs(bearing)) end
  D.sample("water","wx_tagged",a.tagged)
  D.event("water","wx_native",a.seq,a.tagged,milli(now-a.received),dt,dr,bearing or 360001,dv,milli(now-a.applied))
  return true
 end
end
-- Hold a complete pair of native layers during a brief pause in BOTH feeds.
-- Never refresh a deadline from a frozen snapshot or move it with the player.
local function pairedOrResuming(self,a,f,r,now)
 if r and not sane(r.v) then return false end
 local wave=f.at~=a.wave
 local air=r~=nil and r.at~=a.air
 if not wave and not air then return true end
 -- One stream may resume a single host poll before the other. Only bridge
 -- an already held pair with a strictly newer, numbered sample. Repeated
 -- messages on the same stream cannot extend this wait or the 5.2s limit.
 if wave==air or not a.held or not a.airSeq or a.waveSeq==0 then return false end
 local at=wave and f.at or r.at
 if wave then
  if self.lastSeq<=a.waveSeq or at<=a.wave then return false end
 elseif not r.seq or r.seq<=a.airSeq or at<=a.air then return false end
 a.resumed=a.resumed or at
 return finite(now-at,0,.30) and finite(now-a.resumed,0,.30)
end
local function stable(self,w,p,ws,where,r,now)
 local a,f=self.still,self.info
 if not (a and f and pairedOrResuming(self,a,f,r,now)
     and a.ws==id(ws) and a.pawn==id(p) and a.wid==id(w)
     and finite(now-a.air,0,5.2) and finite(now-a.wave,0,5.2)
     and dist2(where,a)<1000^2 and owned(self.created.air,self.wid)
     and owned(self.created.base,self.wid)) then return false end
 for _,o in pairs(self.created) do if not owned(o,self.wid) then return false end end
 return true
end
-- For an admitted guest in a brief PAUSED interval only. Hold the already
-- owned pair in place, without replaying inputs, applying wind or sending.
-- The 5.2 s and 10 m limits are measured from the last complete pair.
function Z:keepsLink(now,w,p,net,full)
 local h=self.interrupted
 if not (h and net and net.role=="C" and self.role=="C"
     and not net.blocked and not net.loading and net.worldId==h.pair.key
     and (net.state=="PAUSED" and net.connected==false or net.state=="READY" and net.connected==true)
     and finite(now-h.pair.wave,0,5.2) and finite(now-h.pair.air,0,5.2)) then return false end
 if not full and now<h.check then return true end
 local a=h.pair
 if not (a.wid==self.wid and id(w)==a.wid and id(p)==a.pawn and id(p:GetWorld())==a.wid
     and p:IsActorBeingDestroyed()==false and a.ws and a.ws~=0
     and dist2(p:K2_GetActorLocation(),a)<1000^2
     and owned(self.created.air,a.wid) and owned(self.created.base,a.wid)) then return false end
 for _,o in pairs(self.created) do if not owned(o,a.wid) then return false end end
 h.check=now+.13
 return true
end
function Z:linkChange(now,w,p,net,sky)
 if not (net and net.role=="C" and self.role=="C" and type(net.worldId)=="string" and net.worldId~="" and self.wid) then return false end
 local h=self.interrupted
 if not h then
  local a=self.still
  if not (net.state=="PAUSED" and not net.connected and a and a.key==net.worldId
      and a.waveSeq>0 and a.airSeq and a.airSeq>0
      and finite(now-a.air,0,1) and finite(now-a.wave,0,1)) then return false end
  -- Only the identity of the source subsystem survives the pause.
  if not (a.wid and a.wid~=0 and a.pawn and a.pawn~=0 and a.ws and a.ws~=0
      and id(sky.ws)==a.ws and belongs(sky.ws,a.wid)) then return false end
  h={pair=a}
  self.interrupted=h
 end
 if not self:keepsLink(now,w,p,net,true) then return false end
 -- Air and water packet sequences restart on the new connection.
 -- A repeated interruption never renews the retained pair's deadlines.
 self.wx=nil
 self.still,self.info,self.lastSeq,self.next=nil,nil,0,0
 self.command,self.gain=nil,nil
 self.preset,self.ocean,self.refreshAt,self.oceanNext=nil,nil,0,0
 h.ready,h.first=net.connected and now or nil,nil
 if not h.since then
  h.since=now
  pcall(self.log,"weather7 hold begin")
 end
 return true
end
local function rejoined(self,now,w,p,net,sky)
 local h=self.interrupted
 if not h.ready or not net or not net.connected or not self:keepsLink(now,w,p,net,true)
    or id(sky.ws)~=h.pair.ws or not belongs(sky.ws,h.pair.wid) then return false end
 local f,r=self.info,sky.last
 if f and (f.at<h.ready or self.lastSeq<1) or r and (r.at<h.ready or not sane(r.v) or not r.seq) then
  return false
 end
 if f or r then
  h.first=h.first or math.min(f and f.at or now,r and r.at or now)
  if not finite(now-h.first,0,.30) then return false end
 end
 if f and r then return true end
end
local function updateField(self,now,w,p,role,online,send,sky,peer,net)
 if not online or not valid(w) or not valid(p) or id(p:GetWorld())~=id(w) then
  if self.role or self.info then self:reset()end
  return
 end
 if self.role and (self.role~=role or self.wid~=id(w)) then self:reset()end
 self.role,self.wid=role,id(w)
 if now<self.next then return end
 self.next=now+(role=="H" and .23 or .13)
 if self.interrupted then
  local ok,res=pcall(rejoined,self,now,w,p,net,sky)
  if not ok or res==false then self:reset();return end
  if not res then return end
 end
 local ws=sky.ws
 if not belongs(ws,self.wid) then self:clear();return end
 local where=p:K2_GetActorLocation()
 if role=="H" then
  local ok,key,amount=pcall(scan,ws,where,self.wid)
  if ok and key then
   self.seq=self.seq+1
   local have,wind=pcall(reportWind,self,now)
   send(table.concat({"h","field",self.seq,key,amount},"\t")..(have and wind or ""))
  elseif now>=self.report then
   self.report=now+20;self.log("weather5 waves unavailable "..tostring(key))
  end
  return
 end
 local r=sky.last
 local a=self.still
 if a and role=="C" and now>=a.air+1 and now>=a.wave+1 then
  local ok,hold=pcall(stable,self,w,p,ws,where,r,now)
  if ok and hold then
   self.wx=nil
   if not a.held then a.held=true;self.log("weather6 retaining last complete field") end
   return
  end
  self.still=nil
 end
 if role~="C" or not r or now<r.at or now-r.at>2.5 or not sane(r.v) or now<self.retry or self.failed>=4 then
  self:clear();return
 end
 if now>=self.report and self.created.air then
  self.report=now+12
  local ok,observed=pcall(inspect,self,ws,where,r.v,now)
  if not ok or not observed then D.add("water","wx_missing") end
 end
 local measured,g=pcall(gain,self,ws,where)
 self.gain=measured and g or 1
 local ok,err=pcall(climate,self,w,where,r.v)
 if not ok then
  self:clear();self.retry=now+10;self.failed=self.failed+1
  self.log("weather5 guest fallback "..tostring(err))
  return
 end
 local a0=self.wx or {}
 a0.applied,a0.received,a0.seq,a0.tagged=now,r.at,r.seq,r.home and 1 or 0
 a0.temp,a0.rain,a0.dir,a0.speed=r.v[3],r.v[4],r.v[8],r.v[9]
 self.wx=a0
 if not pcall(homeClimate,self,w,where,r,peer,now) then release(self,"host") end
 if not self.noWaves then
  local done,why=pcall(waves,self,w,ws,where,now)
  if done then pcall(alignWind,self,now) else
   releaseLayers(self)
   self.noWaves=true;self.log("weather5 wave preset fallback "..tostring(why))
  end
 end
 local f=self.info
 if not self.noWaves and self.created.base and f and finite(now-f.at,0,.75)
     and finite(now-r.at,0,.75) and (not a or a.air~=r.at or a.wave~=f.at) then
  self.still={key=net and net.worldId,air=r.at,wave=f.at,airSeq=r.seq,waveSeq=self.lastSeq,
     wid=self.wid,pawn=id(p),ws=id(ws),X=where.X,Y=where.Y,Z=where.Z}
  if self.interrupted then endHold(self,"paired") end
 end
 if self.interrupted then self:reset() end
end
function Z:tick(...)
 if not self.interrupted then return updateField(self,...) end
 -- An invalid native reference must not leave a deferred pair active.
 if not pcall(updateField,self,...) then self:reset() end
end
return Z

-- Late motion after a cold guest loaded an existing box, plus bounded
-- test variations. All points are deck-local. There is no engine here.
local Core=require("sync_core")
local key="box";local frame="BP_Boat_Barge_C"
local function run(kind,dt)
 local now,held,pose=0,true,nil
 local sent,weld,after,tail,c=0,0,nil,0
 local s=0
 c=Core.new({grabbed=function()if held then return key,{}end end,
  now=function()return now end,pose=function(a)return pose end,
  world=function(r)return r end,move=function()s=s+1 end,
  send=function(line)
   if line:sub(1,2)=="M\t" then
    sent=sent+1;tail=now
    if line:match("release\tV$") then weld=weld+1 end
   end
  end},"C")
 c.connected=true;c.movers[key]={};c.n2l.id=key;c.l2n[key]="id"
 for i=1,math.floor(210/dt) do
   now=i*dt;held=i<3
   local t=math.min(106,now)
   local x,y=-105.5-t*2.06,208.4+t*3.64
   local b=now<106 and "L" or "V"
   if kind=="slow" then x=-100-t*1.2;y=-20 end
   if kind=="static" then x,y,b=5,8,"L" end
   if kind=="jitter" then x,y,b=5+math.sin(now),8+1.1*math.cos(now),"L" end
   if kind=="infinite" then x,y,b=-700+now*5,5,"L" end
   if kind=="jump" then x,y,b=now<37 and 1 or 250,8,"L" end
   if kind=="deck" and now>37 then b="L";frame="BP_Boat_Else_C" end
   pose={x=tostring(x),y=tostring(y),z=110+math.cos(now)*12,w=3*math.sin(now),p=0,r=0,f=frame,binding=b}
   if not after and now>=61 then
     if kind=="disconnect" then c.cargo:offline();c.trail={};after=sent
     elseif kind=="other" then
       c.cargo:receive(c,"id",{x=30,y=8,z=20,p=0,w=15,r=0,binding="L",held=true,f=frame},"")
       after=sent;assert(s==1 and not c.trail[key] and not c.cargo.follow[key])
     elseif kind=="forget" then c:moverRemove(key);after=sent end
   end
   c:moves(now)
 end
 frame="BP_Boat_Barge_C"
 assert(not c.trail[key] and not c.cargo.follow[key])
 if after then assert(sent==after and tail>59,kind)
 elseif kind=="infinite" then assert(tail>170 and tail<189 and sent<940)
 elseif kind=="slide" or kind=="slow" then assert(weld>=3 and tail>106 and tail<108 and sent<660,kind.." "..tail)
 else assert(tail<48 and sent<360,kind) end
end
for _,dt in ipairs({.05,.071,.12}) do
 for _,f in ipairs({"slide","slow","static","jitter","jump","deck","infinite","disconnect","other","forget"}) do run(f,dt) end
end
print("PASS long slide until native weld, quiet expiry, cap, hand-off, disconnect and removal at 3 rates")

-- Exercise the actual debounce, movement, delete and snapshot paths.
local Core=require("sync_core")
local pid,other=tostring(math.mininteger+51),tostring(math.mininteger+92)
local asset="/Game/Data/Assets/Materials/DA_Prop_Beam.DA_Prop_Beam"
local function fixture(role)
  local s={time=0,destroyed=0,spawns=0,wire={},actor={},moved=0}
  local c=Core.new({
    now=function()return s.time end,log=function()end,
    send=function(line)
      if line:sub(1,2)=="N\t" then s.spawns=s.spawns+1 end
      s.wire[#s.wire+1]=line
    end,
    label=function()return asset end,
    describe=function()return {class="/Game/Blueprints/BP_DynamicMeshActor.BP_DynamicMeshActor_C",
       x=5,y=6,z=7,p=0,w=0,r=0,items=asset.."=1"} end,
    privateLoot=function()return s.private end,
    destroy=function(h)assert(h==s.actor);s.destroyed=s.destroyed+1 end,
    move=function(h,r)assert(h==s.actor);s.moved=s.moved+1 end
  },role)
  c.connected=true
  s.c=c
  function s:receive(kind,key,v)
    c:receive(kind.."\t"..(key or pid).."\t"..(v or asset))
  end
  function s:flush(t)self.time=t;c:flushItems(t) end
  return s,c
end
local n,errors=0,{}
local function check(name,fn)
  n=n+1
  local ok,why=pcall(fn)
  if not ok then errors[#errors+1]=name.." "..tostring(why) end
end
for _,role in ipairs({"H","C"}) do
  for _,flags in ipairs({false,true}) do
    for _,at in ipairs({0,.39,.41,1}) do
      check(role.." saved reload "..tostring(flags).." "..at,function()
        local s,c=fixture(role)
        c:note(pid);c:itemBegin(pid,s.actor,false)
        c:itemEnd(pid,3,asset);c:itemBegin(pid,s.actor,flags)
        s:flush(at)
        s:receive("D");s:receive("D");s:flush(2)
        assert(s.destroyed==1 and s.spawns==0 and c:net(pid)==pid and c.tomb[pid]==asset,
          ("destroy=%d N=%d"):format(s.destroyed,s.spawns))
        c:itemEnd(pid,3,asset)
        assert(not c.quietDestroy[pid])
        c:itemBegin(pid,s.actor,true)
        assert(s.destroyed==2)
        c:itemEnd(pid,0,asset);s:flush(4)
        assert(#s.wire==0)
      end)
    end
    for _,label in ipairs({asset,""}) do
      check(role.." early tomb "..tostring(flags)..label,function()
        local s,c=fixture(role)
        s.private=flags
        s:receive("D",pid,label)
        c:itemBegin(pid,s.actor,true)
        s:receive("D",pid,label)
        s:flush(1)
        assert(s.destroyed==0 and s.spawns==(s.private and 0 or 1))
        if not s.private then
          local id=role..pid
          assert(c.spawned[id]==pid)
          s:receive("D",pid,label)
          assert(s.destroyed==0)
          s:receive("D",id,label);s:receive("D",id,label)
          assert(s.destroyed==1)
        end
      end)
    end
  end
  check(role.." saved tomb before actor",function()
    local s,c=fixture(role);c:note(pid)
    s:receive("D");c:itemBegin(pid,s.actor,true);s:flush(1)
    assert(s.destroyed==1 and s.spawns==0)
  end)
  check(role.." restored actor stays mapped across raw delete",function()
    local s,c=fixture(role)
    c:note(pid);c:itemBegin(pid,s.actor,false)
    local id=(role=="C" and "H" or "C")..other
    c.n2l[id],c.l2n[pid],c.spawned[id]=pid,id,pid
    s:receive("D");s:receive("D",pid,"")
    assert(s.destroyed==0 and not c.tomb[pid])
    s:receive("M",id,"1\t2\t3\t4\t5\t6\t\t1\t\tL")
    assert(s.moved==1 and c.trail[pid]==nil)
    s:receive("D",id);s:receive("D",id)
    assert(s.destroyed==1 and c.tomb[id]==asset)
    c:itemEnd(pid,0,asset);s:flush(2)
    assert(#s.wire==0 and not c.spawned[id])
  end)
  check(role.." duplicate pre-hook and conflicting label",function()
    local s,c=fixture(role);c:note(pid);c:itemBegin(pid,s.actor,false)
    s:receive("D",pid,asset.."Other")
    assert(s.destroyed==0 and not c.tomb[pid])
    s:receive("D");s:receive("D",pid,"")
    assert(s.destroyed==1 and c.tomb[pid]==asset)
    c:itemEnd(pid,0,asset);s:flush(1)
    assert(#s.wire==0)
  end)
end
print(("PROBE raw D passed=%d total=%d"):format(n-#errors,n))
assert(#errors==0,table.concat(errors,"\n"))

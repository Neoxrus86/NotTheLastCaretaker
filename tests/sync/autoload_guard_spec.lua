-- Load the actual menu callback with in-memory slots. No filesystem write.
local dir,baseline=...
local id=("1"):rep(17)
local slot=id.."/"..id.."_4"
local root="C:/fixture/"
local transfer=("a"):rep(32)
local incoming=id.."/coop_incoming_"..transfer
local staged=id.."/coop_native_"..transfer
local original="GVAS previous"
local replacement="GVAS new unrelated save"
local request="slot="..slot.."\ntime=1000\n"
local function path(k)return root..k..".sav"end
local record="version=1\nreceipt=1\nroot=C:/fixture\nslot="..slot.."\nsource="..incoming..
    "\ntransfer="..transfer.."\nbackup=C:/fixture/old.sav\n"
local function check(name,role,pending,expect)
    local files={["coop_autoload.txt"]=request,["coop_session.txt"]="123 "..role.."\npeer\n",
        [path(slot)]=original,[path(incoming)]="GVAS host",[root.."old.sav"]=original}
    if pending then files["coop_import.txt"]=record end
    local callback,now,travel=nil,1000,nil
    local env=setmetatable({io={},os={},print=function()end},{__index=_G})
    env.os.time=function()return now end
    env.os.remove=function(k)files[k]=nil;return true end
    env.os.rename=function(a,b)
        if not files[a] or files[b] then return nil end
        files[b],files[a]=files[a],nil
        return true
    end
    env.io.open=function(key)
        if key=="coop_import.txt" and name=="locked" then return nil,"locked",13 end
        if not files[key] then return nil,"missing",2 end
        return {read=function(_,n)return type(n)=="number" and files[key]:sub(1,n) or files[key]end,
                close=function()end}
    end
    local function valid()return true end
    local game={IsValid=valid,GetCurrentState=function()return {ToString=function()return "MainMenu" end}end}
    game.WorldMap={ToString=function()return "fixture" end}
    function game:TravelToWorldWithSaveGame(_,sg)travel=sg.payload;return true end
    local gs={DoesSaveGameExist=function(_,s)return files[path(s)]~=nil end}
    function gs:LoadGameFromSlot(s)
        if s==slot and name=="foreign readback" then files[path(s)]=replacement;return nil end
        if s==slot and name=="foreign valid" then files[path(s)]=replacement end
        if s==slot and name=="own failed readback" then return nil end
        assert(files[path(s)])
        return {IsValid=valid,GetSlotName=function()return slot end,SetSlotName=function()end,payload=files[path(s)]}
    end
    function gs:SaveGameToSlot(_,s)files[path(s)]="GVAS converted";return true end
    env.FindFirstOf=function()return game end
    env.StaticFindObject=function()return gs end
    env.LoopInGameThreadWithDelay=function(_,f)callback=f end
    local importer=assert(loadfile(dir.."/save_import.lua","t",env))()
    local profile={incoming=function(p,s)
        return {slot=s,save=(files[p]=="GVAS converted" and "a" or "b"):rep(32)}
    end,arm=function()end}
    env.require=function(k)return k=="save_import" and importer or profile end
    assert(loadfile(dir.."/autoload.lua","t",env))()
    callback();now=1004;callback()
    local got=(travel or "none").." / "..(files[path(slot)] or "empty")
    local before={missing=original.." / "..original,locked=original.." / "..original,
        offline=original.." / "..original,["host with pending"]="GVAS converted / GVAS converted",
        ["foreign readback"]="none / "..original,["foreign valid"]=replacement.." / "..replacement}
    local wanted=baseline and before[name] or expect
    assert(got==wanted,name.." expected "..wanted.." got "..got)
    print(name,got)
end
check("ordinary host","H 1",false,original.." / "..original)
check("ordinary guest","C 1",true,"GVAS converted / GVAS converted")
check("missing","C 1",false,"none / "..original)
check("locked","C 1",true,"none / "..original)
check("offline","C 0",false,"none / "..original)
check("host with pending","H 1",true,"none / "..original)
check("own failed readback","C 1",true,"none / "..original)
check("foreign readback","C 1",true,"none / "..replacement)
check("foreign valid","C 1",true,"none / "..replacement)

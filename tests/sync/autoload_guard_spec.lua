-- Load the actual menu callback with in-memory slots. No filesystem write.
local dir,baseline=...
local id=("1"):rep(17)
local slot=id.."/"..id.."_4"
local root="C:/fixture/SaveGames/"
local transfer=("a"):rep(32)
local incoming=id.."/coop_incoming_"..transfer
local staged=id.."/coop_native_"..transfer
local rollback=id.."/coop_rollback_"..transfer
local original="GVAS previous"
local replacement="GVAS new unrelated save"
local request="slot="..slot.."\ntime=1000\n"
local function path(k)return root..k..".sav"end
local record="version=1\nreceipt=1\nroot=C:/fixture/SaveGames\nslot="..slot.."\nsource="..incoming..
    "\ntransfer="..transfer.."\nbackup="..root.."old.sav\n"
local function check(name,role,pending,expect)
    local auto=name=="host auto"
    local slot=auto and id.."/"..id.."_AutoSave_0" or slot
    local request=auto and "slot="..slot.."\ntime=1000\n" or request
    local transferId=name=="wrong transfer" and ("c"):rep(32) or transfer
    local image=name=="wrong image" and ("e"):rep(32) or ("b"):rep(32)
    local proof="ST7 "..transferId.." "..image.." "..(auto and "A" or "4").."\nL7 1\n"
    if name=="no link" then proof=proof:gsub("L7 1\n","") end
    if name=="legacy" then proof="" end
    local files={["coop_autoload.txt"]=request,["coop_session.txt"]="123 "..role.."\npeer\n"..proof,
        ["coop_in_123.log"]="",["coop_out_123.log"]=name=="second game" and "prior session\n" or "",
        [path(slot)]=original,[path(incoming)]="GVAS host",[root.."old.sav"]=original}
    if pending then files["coop_import.txt"]=record end
    if name=="source restored" then files[path(incoming)]=replacement end
    local callback,now,travel=nil,1000,nil
    local env=setmetatable({io={},os={},print=function()end},{__index=_G})
    env.os.time=function()return now end
    env.os.clock=env.os.time
    env.os.remove=function(k)files[k]=nil;return true end
    env.os.rename=function(a,b)
        if not files[a] or files[b] then return nil end
        files[b],files[a]=files[a],nil
        if a==path(staged) and b==path(slot) then
            if name=="backup changed" then files[root.."old.sav"]=replacement end
            if name=="pending replaced" then files["coop_import.txt"]=record.."\n" end
        end
        return true
    end
    env.io.open=function(key,how)
        if key=="coop_import.txt" and name=="locked" then return nil,"locked",13 end
        if key==path(rollback) and name=="locked rollback" then return nil,"locked",13 end
        if key==path(staged) and name=="locked stage" then return nil,"locked",13 end
        if how=="wb" then files[key]="" end
        if not files[key] then return nil,"missing",2 end
        local pos=0
        return {read=function(_,n)
                    local data=files[key]:sub(pos+1,type(n)=="number" and pos+n or -1)
                    pos=pos+#data
                    return data
                end,
                seek=function(_,mode,offset)
                    pos=(mode=="end" and #files[key] or mode=="cur" and pos or 0)+(offset or 0)
                    return pos
                end,
                write=function(_,...)files[key]=files[key]..table.concat({...});return true end,
                flush=function()return true end,close=function()return true end}
    end
    local function valid()return true end
    local state="MainMenu"
    local game={IsValid=valid,GetCurrentState=function()return {ToString=function()return state end}end}
    game.GetAddress=function()return 1 end
    game.WorldMap={ToString=function()return "fixture" end}
    function game:TravelToWorldWithSaveGame(_,sg)travel=sg.payload;return name~="failed travel" end
    local gs={IsValid=valid,DoesSaveGameExist=function(_,s)return files[path(s)]~=nil end}
    function gs:LoadGameFromSlot(s)
        if s==incoming and name=="source changed" then files[path(s)]=replacement end
        if s==incoming and name=="source restored" then files[path(s)]="GVAS host" end
        if s==slot and name=="foreign readback" then files[path(s)]=replacement;return nil end
        if s==slot and name=="foreign valid" then files[path(s)]=replacement end
        if s==slot and name=="own failed readback" then return nil end
        assert(files[path(s)])
        return {IsValid=valid,GetSlotName=function()return slot end,SetSlotName=function()end,
            GetFullSaveGamePath=function(_,k)return {ToString=function()return path(k)end}end,payload=files[path(s)]}
    end
    function gs:SaveGameToSlot(_,s)
        files[path(s)]="GVAS converted"
        if name=="new pending" then files["coop_import.txt"]=record.."\n" end
        return true
    end
    local function slotName()return {ToString=function()return slot end}end
    local subsystem={IsValid=valid,HasPendingSaveGame=function()return false end,
        GetLastSaveGame=function()return {IsValid=valid,GetSlotName=slotName}end,GetLastSaveSlotName=slotName}
    env.FindFirstOf=function(k)return k=="VoyageGameStateSubsystem" and subsystem or game end
    env.StaticFindObject=function(k)
        if k=="/Script/Engine.Default__KismetSystemLibrary" then
            return {IsValid=valid,GetProjectSavedDirectory=function()return {ToString=function()return "C:/fixture/" end}end}
        end
        return gs
    end
    env.LoopInGameThreadWithDelay=function(_,f)callback=f end
    local importer=assert(loadfile(dir.."/save_import.lua","t",env))()
    local net=assert(loadfile(dir.."/network.lua","t",env))()
    local armed=false
    local profile={incoming=function(p,s,hostAuto)
        if auto then assert(hostAuto and s==slot) end
        if name=="unreadable native" and p==path(staged) then return nil end
        if p==path(incoming) and files[p]==replacement then return {slot=s,save=("f"):rep(32)} end
        return {slot=s,save=(files[p]=="GVAS converted" and "a" or "b"):rep(32)}
    end,arm=function(t)armed=t or "host" end}
    env.require=function(k)return ({save_import=importer,guest_profile=profile,network=net})[k] end
    assert(loadfile(dir.."/autoload.lua","t",env))()
    callback();now=1004;callback()
    if not baseline and (name=="resumed" or name=="switched" or name=="expired") then
        assert(net.state=="PAUSED" and files["coop_autoload.txt"]==request and not travel)
        assert(files[path(slot)]==original and files["coop_import.txt"]==record)
        now=name=="expired" and 1601 or 1140
        if name=="switched" then transferId=("c"):rep(32) end
        files["coop_session.txt"]="123 C 1\npeer\nST7 "..transferId.." "..image.." 4\nL7 2\n"
        callback()
        if name=="resumed" then now=now+4;callback() end
    end
    -- This suite isolates the native codec. Simulate the host reply to
    -- the actual guest challenge. guest_wait_spec runs both game loops.
    if not baseline and net.state=="WAITING" then
        assert(not travel and files[path(slot)]==original and files["coop_autoload.txt"]==request)
        local a,b,g,q=files["coop_out_123.log"]:match("s7\tG\t(%x+)\t(%x+)\t(%x+)\t(%x+)\n$")
        assert(a==transferId and b==image and #g==16 and #q==16)
        files["coop_in_123.log"]=table.concat({"s7","H",a,b,("d"):rep(16),g,q},"\t").."\n"
        now=now+1
        callback()
    end
    local got=(travel or "none").." / "..(files[path(slot)] or "empty")
    local before={missing=original.." / "..original,locked=original.." / "..original,
        offline=original.." / "..original,["host with pending"]="GVAS converted / GVAS converted",
        ["foreign readback"]="none / "..original,["foreign valid"]=replacement.." / "..replacement}
    local wanted=baseline and before[name] or expect
    assert(got==wanted,name.." expected "..wanted.." got "..got)
    if not baseline then
        assert(not net.connected and not net.worldId and not armed)
        if name=="backup changed" or name=="pending replaced" then
            assert(files[path(rollback)]==original and files[path(incoming)] and files["coop_import.txt"])
        elseif name=="locked rollback" or name=="locked stage" or name=="source changed" or name=="source restored" then
            assert(not files[path(staged)] and files["coop_import.txt"]==record)
        elseif name=="new pending" then assert(files["coop_import.txt"]==record.."\n") end
        if name=="ordinary guest" or name=="ordinary host" or auto or name=="resumed" then
            assert(net.state=="LOADING")
            now=now+180
            state="Playing"
            net.update(now,{GetAddress=function()return 5 end})
            if name=="ordinary guest" or name=="resumed" then assert(armed.save==image and armed.slot==slot)
            else assert(armed=="host") end
            assert(net.worldId==transfer and not net.connected and net.state=="WAITING")
        elseif name=="offline" then assert(net.state=="PAUSED")
        else assert(net.blocked) end
    end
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
if not baseline then
    check("host auto","H 1",false,original.." / "..original)
    check("resumed","C 0",true,"GVAS converted / GVAS converted")
    check("switched","C 0",true,"none / "..original)
    check("expired","C 0",true,"none / "..original)
    check("wrong transfer","C 1",true,"none / "..original)
    check("wrong image","C 1",true,"none / "..original)
    check("wrong image","H 1",false,"none / "..original)
    check("locked","H 1",true,"none / "..original)
    check("unreadable native","C 1",true,"none / "..original)
    for _,kind in ipairs({"locked rollback","locked stage","source changed","source restored","new pending"}) do
        check(kind,"C 1",true,"none / "..original)
    end
    check("pending replaced","C 1",true,"none / GVAS converted")
    check("backup changed","C 1",true,"none / GVAS converted")
    check("failed travel","H 1",false,original.." / "..original)
    for _,role in ipairs({"H 1","C 1"}) do
        check("legacy",role,role=="C 1","none / "..original)
        check("no link",role,role=="C 1","none / "..original)
        check("second game",role,role=="C 1","none / "..original)
    end
end

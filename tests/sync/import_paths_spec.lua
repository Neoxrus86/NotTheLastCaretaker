-- The game addresses save slots by name. Lua sees only file paths as bytes.
-- Reproduce both narrow file APIs, including conflicting or damaged records.
local M=require("save_import")
local function hex(s)
    return (s:gsub(".",function(b)return ("%02x"):format(b:byte())end))
end
local id,transfer=("1"):rep(17),("a"):rep(32)
local slot=id.."/"..id.."_1"
local incoming=id.."/coop_incoming_"..transfer
local tail="/coop_backups/"..transfer.."_slot1.sav"
local R,A="C:/Мир","C:/\xcc\xe8\xf0"
local B,D="D:/Игра"..tail,"D:/\xc8\xe3\xf0\xe0"..tail
local count=0
local function check(mode,want)
    local r,b=R,B
    local alt,copy=hex(A),hex(D)
    local src,backup=A,D
    if mode=="utf8" then src,backup=R,B
    elseif mode=="plain root" then r,alt,src="C:/Plain",nil,"C:/Plain"
    elseif mode=="plain backup" then b,copy,backup="D:/Game"..tail,nil,"D:/Game"..tail
    elseif mode=="mixed" then backup=B
    elseif mode=="odd" then alt=alt.."0"
    elseif mode=="nonhex" then alt=alt:sub(1,-3).."zz"
    elseif mode=="short" then alt=alt:sub(1,-3)
    elseif mode=="wrong drive" then alt=hex("D:"..A:sub(3))
    elseif mode=="dot" then r="C:/../Мир";alt=hex("C:/../"..A:sub(4))
    elseif mode=="NUL" then alt=hex(A:sub(1,-2).."\0")
    elseif mode=="slash" then alt=hex(A:sub(1,-2).."/")
    elseif mode=="backslash" then alt=hex(A:sub(1,-2).."\\")
    elseif mode=="colon" then alt=hex(A:sub(1,-2)..":")
    elseif mode=="no alternate" then alt=nil
    elseif mode=="wrong backup slot" then b=b:gsub("slot1","slot2")
    elseif mode=="unknown backup" then b=""
    elseif mode=="wrong backup folder" then copy=hex(D:gsub("coop_backups","coop_othersx"))
    end
    local rec="version=1\nreceipt=1\nsource="..incoming.."\nslot="..slot.."\nroot="..r
        .."\ntransfer="..transfer.."\nbackup="..b.."\n"
    if alt then rec=rec.."rootansi="..alt.."\n" end
    if copy then rec=rec.."backupansi="..copy.."\n" end
    if mode=="duplicate" then rec=rec.."rootansi="..alt.."\n" end
    if mode=="no receipt" then rec=rec:gsub("receipt=1\n","") end
    local function file(k)return src.."/"..k..".sav"end
    local original="GVAS private"
    local files={["coop_import.txt"]=rec,[file(incoming)]="GVAS incoming",
        [file(slot)]=original,[backup]=original}
    if mode=="missing" then files[file(incoming)]=nil end
    if mode=="empty" then files[file(incoming)]="" end
    if mode=="both" then files[R.."/"..incoming..".sav"]="GVAS incoming" end
    if mode=="both backups" then files[B]=original end
    if mode=="stale" then files[backup]="GVAS earlier" end
    if mode=="missing backup" then files[backup]=nil end
    local oldIO,oldOS=io,os
    io={open=function(path)
        local value=files[path]
        if not value then return nil end
        return {read=function(_,n)return n==1 and value:sub(1,1) or value end,close=function()end}
    end}
    local writes,renames=0,0
    os={remove=function(path)files[path]=nil;return true end,rename=function(a,b)
        renames=renames+1
        assert(files[a] and not files[b])
        files[b],files[a]=files[a],nil
        return true
    end}
    local gs={DoesSaveGameExist=function(_,k)return files[file(k)]~=nil end,
        LoadGameFromSlot=function(_,k)
            assert(files[file(k)])
            return {IsValid=function()return true end,GetSlotName=function()return slot end,
                    SetSlotName=function(_,s)assert(s==slot)end}
        end,
        SaveGameToSlot=function(_,_,k)writes=writes+1;files[file(k)]="GVAS new";return true end}
    local ok,err=M.complete(slot,gs)
    io,os=oldIO,oldOS
    assert(ok==want,mode.." "..tostring(err))
    if want then
        assert(files[file(slot)]=="GVAS new" and files[backup]==original and not files["coop_import.txt"])
    else
        assert(files[file(slot)]==original and files["coop_import.txt"]==rec and renames==0,mode)
        assert(writes==(mode=="stale" and 1 or 0),mode)
    end
    count=count+1
end
for _,k in ipairs({"utf8","ansi","plain root","plain backup"})do check(k,true)end
for _,k in ipairs({"both","mixed","empty","missing","odd","nonhex","short","wrong drive","dot",
    "NUL","slash","backslash","colon","no alternate","duplicate","no receipt","wrong backup slot",
    "both backups","unknown backup","wrong backup folder","stale","missing backup"})do check(k,false)end
print("Guest import path cases",count)

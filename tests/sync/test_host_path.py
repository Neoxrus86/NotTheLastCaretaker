"""Windows host startup and checkpoint paths on an isolated synthetic profile."""
import ctypes
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from lupa.lua54 import LuaRuntime

SCRIPTS = Path(__file__).resolve().parents[2] / "mod/ue4ss/Mods/LastCaretakerCoop/Scripts"
IMAGE = b"GVAS synthetic host image"

HOST = r"""
local path,slot,auto,allowed=...
local p=require('guest_profile')
local expected=assert(p.incoming('source.bin',slot,auto))
local function put(k,s)
    local f=assert(io.open(k,'wb'))
    assert(f:write(s));assert(f:close())
end
put('coop_session.txt','123 H 1\npeer\nST7 '..('a'):rep(32)..' '..expected.save..' '..(auto and 'A' or '4')..'\nL7 1\n')
put('coop_autoload.txt','slot='..slot..'\ntime=1000\n')
put('coop_out_123.log','')
put('coop_in_123.log','')
local function valid()return true end
local function str(s)return {ToString=function()return s end}end
local function name()return str(slot)end
local last={IsValid=valid,GetSlotName=name,UE4SSLastSeenUtc={Ticks=1},
    GetFullSaveGamePath=function(_,k)assert(k==slot);return str(path:gsub('/','\\'))end}
local subsystem={IsValid=valid,HasPendingSaveGame=function()return false end,
    GetLastSaveSlotName=name,GetLastSaveGame=function()return last end,GetTimeSinceLastSave=function()return .05 end}
local gs={IsValid=valid,DoesSaveGameExist=valid,LoadGameFromSlot=function()return last end}
local tick,now,travel=nil,1000,0
local gi={IsValid=valid,WorldMap=str("fixture"),
    GetCurrentState=function()return str(travel==0 and "MainMenu" or "Playing")end,
    TravelToWorldWithSaveGame=function(_,_,save,k)
        assert(save==last and k==slot);travel=travel+1;return true
    end}
os.time=function()return now end
os.clock=function()return now end
FindFirstOf=function(k)return k=="VoyageGameStateSubsystem" and subsystem or gi end
StaticFindObject=function(k)
    if k=="/Script/Engine.Default__GameplayStatics" then return gs end
    if k=="/Script/Engine.Default__KismetSystemLibrary" then
        return {IsValid=valid,GetProjectSavedDirectory=function()
            return str(assert(path:match("^(.*)/SaveGames/")).."/")
        end}
    end
    return {IsValid=valid,GetWorldTimeSeconds=function()return now end}
end
LoopInGameThreadWithDelay=function(_,f)tick=f end
print=function()end
require('autoload')
local n=require('network')
tick();now=1004;tick()
if not allowed then
    assert(travel==0 and n.blocked and n.state=="BAD_SAVE")
    return
end
assert(travel==1 and not n.blocked)
n.update(now,{GetAddress=function()return 9 end})
assert(n.worldId and n.state=="WAITING")
local offered=0
local profile=p.new({
    send=function()offered=offered+1 end,log=function()end,
    bag=function()return {[4]={path='/Game/Items.Test',n=1,flags=1,hex='cafe'}}end})
local chest={quiet=valid}
profile:link()
for i=1,16 do
    now=now+.3
    if i==10 then last.UE4SSLastSeenUtc.Ticks=2 end
    profile:tick(now,'H',chest)
end
assert(offered>0 and profile.offer and profile.offer.save==expected.save)
"""


@unittest.skipUnless(os.name == "nt", "Requires Windows filename conversion")
class HostPathTests(unittest.TestCase):
    def run_case(self, *, auto=False, label="Мои миры Ёжик", other=False, ambiguity=False, allowed=True):
        acp = ctypes.windll.kernel32.GetACP()
        if acp not in (1251, 65001):
            self.skipTest("The Cyrillic fixture needs Windows-1251 or UTF-8")
        if ambiguity and acp != 1251:
            self.skipTest("A distinct ANSI spelling only exists on Windows-1251")
        user = "1" * 17
        slot = f"{user}/{user}_" + ("AutoSave_0" if auto else "4")
        suffix = Path("Voyage/Saved/SaveGames") / (slot + ".sav")
        with tempfile.TemporaryDirectory(prefix="ntlc-host-path-") as tmp:
            folder = Path(tmp).absolute()  # retain an ASCII short path for the second-spelling test
            if label.isascii() and not str(folder).isascii():
                self.skipTest("This fixture requires an ASCII temporary path")
            root = folder / label
            env = folder / "Мои миры Белка" if other else root
            image = root / suffix
            image.parent.mkdir(parents=True)
            image.write_bytes(IMAGE)
            if other or ambiguity:
                if ambiguity and not str(folder).isascii():
                    self.skipTest("No safe local second spelling under this temporary root")
                alternate = folder / label.encode("utf8").decode("cp1251") if ambiguity else env
                second = alternate / suffix
                second.parent.mkdir(parents=True)
                second.write_bytes(b"GVAS unrelated" if label.isascii() else IMAGE)
            (folder / "source.bin").write_bytes(IMAGE)
            prior = Path.cwd()
            try:
                os.chdir(folder)
                with patch.dict(os.environ, {"LOCALAPPDATA": str(env)}):
                    lua = LuaRuntime(register_builtins=False, register_eval=False, unpack_returned_tuples=True)
                    lua.execute("package.path='';package.cpath='';os.execute=nil;io.popen=nil;"
                                "package.loadlib=nil;python=nil")
                    for name in ("network", "autoload", "save_import", "guest_profile", "boxes", "coop_diag"):
                        lua.execute("local k,src=...;package.preload[k]=assert(load(src,k,'t'))",
                                    name, (SCRIPTS / (name + ".lua")).read_text("utf-8-sig"))
                    result = lua.execute(
                        "local function run(data,...)return xpcall(assert(load(data,'host','t')),debug.traceback,...) end;"
                        "return run(...)", HOST, image.as_posix(), slot, auto, allowed)
                    lua.execute("package.loaded.network=nil;package.loaded.autoload=nil;"
                                "LoopInGameThreadWithDelay=nil;collectgarbage('collect')")
                    del lua
            finally:
                os.chdir(prior)
            self.assertIs(result, True, result)
            self.assertEqual(image.read_bytes(), IMAGE)

    def test_manual_and_checkpoint(self):
        self.run_case()

    def test_auto_and_checkpoint(self):
        self.run_case(auto=True)

    def test_userdir_uses_game_root_even_if_localappdata_has_another_world(self):
        self.run_case(label="PrivateUserDir", other=True)

    def test_reject_other_local_root_with_same_letter_count(self):
        self.run_case(other=True, allowed=False)

    def test_reject_ambiguous_readable_names(self):
        self.run_case(ambiguity=True, allowed=False)

    def test_unsupported_codepoint_cannot_be_guessed(self):
        self.run_case(label="Миры \U0001f4c1", allowed=ctypes.windll.kernel32.GetACP() == 65001)


if __name__ == "__main__":
    unittest.main()

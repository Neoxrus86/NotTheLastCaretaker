"""Private, disposable fixtures for Check-Coop.ps1. Inherit the chosen shell's execution policy."""
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime
from hashlib import sha256
from pathlib import Path
import argparse
import os
import shutil
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parent
SCRIPT = ROOT.parents[1] / "tools" / "Check-Coop.ps1"
UID = "1"*17
SECRET = "private_fixture_8123"
SID = "7"*18
TRANSFER = "e"*32
IMAGE = "f"*32
SESSION = f"{SID} H 1\n{SECRET}\nST7 {TRANSFER} {IMAGE} 5\nL7 1\n".encode("ascii")
READY = f"{SID} H READY\n".encode("ascii")
CLAIM = f"s7\tB\tH\t{TRANSFER}\t{'d'*16}\n".encode("ascii")
MODULES = "main world_sync guest_profile network autoload save_import swarm_match".split()
EVENTS = {"a":"checkpoint offered","b":"guest checkpoint confirmed for slot 3",
          "t":"guest checkpoint confirmed for slot AutoSave_0",
          "z":"guest checkpoint confirmed for slot 0","w":"guest checkpoint confirmed for slot 4",
          "d":"guest checkpoint skipped for slot 3","g":"restored verified guest bag",
          "s":"skipped busy save","u":"guest checkpoint confirmed"}


def event(letter, fresh=True):
    clock = datetime.now().strftime("%Y-%m-%d %H:%M:%S.%f")+"0" if fresh else "2001-05-12 11:13:45.0123456"
    return f"[{clock}] [Lua] [Coop] profile6 {EVENTS[letter]}\n".encode("ascii")


def choose_text(raw):
    for enc in ("utf8","oem","mbcs"):
        try:
            s=raw.decode(enc)
        except UnicodeDecodeError:
            continue
        if any(key in s for key in ("Локальные","Не удалось","Укажите","Журнал","Хост","Ново","Гость")):
            return s
    return raw.decode("utf8","replace")


def state(root):
    return {p.relative_to(root):sha256(p.read_bytes()).hexdigest() for p in root.rglob("*") if p.is_file()}


def fixture(name,engine):
    with tempfile.TemporaryDirectory(prefix="sync-case-") as td:
        base=Path(td)
        update=base/"Обновление"
        win=base/"Игра с пробелом"/"Win64"
        mod=win/"ue4ss/Mods/LastCaretakerCoop"
        scripts=mod/"Scripts"
        scripts.mkdir(parents=True)
        (update/"Scripts").mkdir(parents=True)
        files={"Scripts/"+k+".lua":(k+" lua").encode() for k in MODULES}
        files.update({k:k.encode() for k in ("LICENSE","INSTALL-RU.txt","CODEX-RU.txt","CoopBridge.ps1")})
        files[SCRIPT.name]=SCRIPT.read_bytes()
        manifest=update/"SHA256SUMS"
        rows=[]
        for entry,data in sorted(files.items()):
            (update/entry).write_bytes(data)
            rows.append(sha256(data).hexdigest()+"  "+entry+"\n")
            if entry.startswith("Scripts/"):(mod/entry).write_bytes(data)
        (win/"CoopBridge.ps1").write_bytes(files["CoopBridge.ps1"])
        marker=mod/"enabled.txt";marker.write_bytes(b"")
        log=win/"ue4ss/UE4SS.log"
        secret=(UID+" "+SECRET+"\n").encode()
        original=event("a",False)+event("b",False)+secret
        if name=="large":original=secret*170000+original
        log.write_bytes(original)
        session=win/"coop_session.txt"
        world=win/"coop_world.txt"
        claim=win/f"coop_out_{SID}.log"
        if name not in ("match","guest"):
            session.write_bytes(SESSION)
            world.write_bytes(READY)
            claim.write_bytes(CLAIM+secret)
        args=[engine,"-NoProfile","-NonInteractive","-File",str(update/SCRIPT.name),"-Win64",str(win)]
        want=1
        watch=False
        if name=="match":want=0
        elif name=="guest":args.extend(["-Role","Guest"]);want=0
        elif name=="guest_slot":args.extend(["-Role","Guest","-Slot","3"])
        elif name=="invalid_slot":args.extend(["-Slot","10"])
        elif name=="invalid_auto":args.extend(["-Slot","AutoSave_1"])
        elif name=="guest_auto":args.extend(["-Role","Guest","-Slot","A"])
        elif name=="extra":(scripts/"old.lua").write_bytes(secret)
        elif name=="nested":(scripts/"Scripts").mkdir()
        elif name=="mismatch":(scripts/"guest_profile.lua").write_bytes(secret)
        elif name=="missing":(scripts/"world_sync.lua").rename(base/"removed")
        elif name=="bridge":(win/"CoopBridge.ps1").write_bytes(secret)
        elif name=="marker":marker.rename(base/"disabled")
        elif name=="incomplete":rows=rows[:-1]
        elif name=="duplicated":rows.append(rows[0])
        elif name=="self_hash":rows=[("0"*64+s[64:] if s.endswith("  Check-Coop.ps1\n") else s) for s in rows]
        elif name=="self_absent":rows=[s for s in rows if not s.endswith("  Check-Coop.ps1\n")]
        elif name=="docs":(update/"INSTALL-RU.txt").write_bytes(secret)
        elif name=="traversal":rows.append("a"*64+"  Scripts/../wrong.lua\n")
        elif name=="package":(update/"Scripts/autoload.lua").write_bytes(secret)
        elif name=="no_log":log.rename(base/"gone");args.extend(["-Slot","3"]);want=2
        elif name=="partial_start":log.write_bytes(original[:-1]);args.extend(["-Slot","3"]);want=2
        elif name.startswith("guard_"):
            args.extend(["-Role","Host","-Slot","A","-Seconds","1"])
            want=2
            if name=="guard_legacy":session.write_bytes(SESSION.split(b"ST7")[0])
            elif name=="guard_missing_link":session.write_bytes(SESSION.split(b"L7")[0])
            elif name=="guard_zero_link":session.write_bytes(SESSION.replace(b"L7 1",b"L7 0"))
            elif name=="guard_guest":session.write_bytes(SESSION.replace(b" H 1",b" C 1"))
            elif name=="guard_cut":session.write_bytes(SESSION[:-1])
            elif name=="guard_offline":session.write_bytes(SESSION.replace(b" H 1",b" H 0"))
            elif name=="guard_extra":session.write_bytes(SESSION+secret)
            elif name=="guard_wait":world.write_bytes(READY.replace(b"READY",b"WAITING"))
            elif name=="guard_sid":world.write_bytes(READY.replace(b"7",b"8"))
            elif name=="guard_old":world.rename(base/"old-world")
            elif name=="guard_old_link":
                session.write_bytes(SESSION.replace(b"L7 1", b"L7 2"))
                stamp=session.stat().st_mtime-5
                os.utime(world,(stamp,stamp))
            elif name=="guard_stale":os.utime(world,(1,1))
            elif name=="guard_instance":claim.write_bytes(CLAIM.replace(b"e",b"f"))
            else:raise AssertionError(name)
        else:
            watch=True
            slot={"zero":"0","auto":"A","auto_full":"AutoSave_0","auto_wrong":"A"}.get(name,"3")
            if name=="auto_source":
                session.write_bytes(SESSION.replace(b" 5\n",b" A\n"))
                world.write_bytes(READY)
            args.extend(["-Role","Host","-Slot",slot,"-Seconds","3"])
            want=0 if name in ("valid","large","zero","crlf","auto","auto_full","auto_source") else 2
        manifest.write_bytes("".join(rows).encode())
        before=state(base)
        proc=subprocess.Popen(args,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,cwd=base)
        out=b""
        if watch:
            prompt="Хост, дождитесь" if slot in ("A","AutoSave_0") else "Хост, сохраните"
            for _ in range(4):
                line=proc.stdout.readline()
                out+=line
                if not line or prompt in choose_text(line):
                    break
            if prompt not in choose_text(out):
                out+=proc.communicate(timeout=15)[0]
                raise AssertionError((name,"readiness marker missing",proc.returncode))
            # The checker samples the .NET clock before printing this prompt.
            # Leave a clock tick before Python timestamps the fake game event.
            time.sleep(.05)
            if name=="rotated":
                log.rename(base/"previous")
                log.write_bytes(original)
            if name=="truncated":log.write_bytes(b"x"*(len(original)-1)+b"\n")
            if name=="link_changed":session.write_bytes(SESSION.replace(b"L7 1",b"L7 2"))
            if name=="pair_changed":session.write_bytes(SESSION.replace(IMAGE.encode("ascii"),b"c"*32))
            if name=="paused":world.write_bytes(READY.replace(b"READY",b"PAUSED"))
            if name=="restarted":claim.write_bytes(CLAIM.replace(b"d"*16,b"c"*16))
            spec={"old":"","old_ack":"b","wrong_slot":"aw","guest_line":"ag","no_number":"au",
                  "auto":"at","auto_full":"at","manual_wrong":"at",
                  "zero":"az","denied":"ad","later_failure":"abd","busy":"abs","duplicate":"abab",
                  "failure_first":"sab","reversed":"ba"}.get(name,"ab")
            tail=b"".join(event(letter,name!="stale") for letter in spec)
            if name=="partial":tail+=event("s")[:-1]
            if name=="fake":tail=tail.replace(b"[Coop]",b"[Other]")
            if name=="binary":tail+=b"\xff\xfe\n"
            if name=="nul":tail=tail.replace(b"confirmed",b"con\x00firmed")
            if name=="state":tail+=b"[Lua] [Coop] state: inactive\n"
            if name=="reconnected":tail+=b"[Lua] [Coop] session7 PAUSED reconnect\n"
            if name=="crlf":tail=tail.replace(b"\n",b"\r\n")
            with log.open("ab") as f:f.write(secret+tail)
            before=state(base)
        out+=proc.communicate(timeout=30)[0]
        assert proc.returncode==want,(name,want,proc.returncode)
        assert state(base)==before,name
        s=choose_text(out)
        assert all(k not in s for k in (UID,SECRET,SID,TRANSFER,IMAGE,str(base),"profile6","\\Win64",os.sep + "Users" + os.sep)),name
        if name.startswith("guard_"):assert "Хост," not in s,name
        assert ("Журнал хоста подтвердил" in s)==(watch and want==0),name
        assert ("Гость, подтверждение" in s)==(name=="guest"),name
        return name


if __name__=="__main__":
    cli=argparse.ArgumentParser()
    cli.add_argument("--engine",choices=("powershell.exe","pwsh.exe"),default="powershell.exe")
    cli.add_argument("--only",nargs="*")
    options=cli.parse_args()
    assert SCRIPT.read_bytes().startswith(b"\xef\xbb\xbf")
    cases=options.only or ("match guest guest_slot invalid_slot extra nested mismatch missing bridge marker "
        "incomplete duplicated self_hash self_absent docs traversal package no_log partial_start valid large zero crlf old old_ack wrong_slot "
        "guest_line no_number denied later_failure busy duplicate failure_first reversed rotated truncated "
        "partial fake stale state binary nul invalid_auto guest_auto auto auto_full auto_wrong manual_wrong auto_source "
        "guard_legacy guard_missing_link guard_zero_link guard_guest guard_cut guard_offline guard_extra guard_wait guard_sid guard_old guard_old_link guard_stale guard_instance "
        "reconnected pair_changed link_changed paused restarted").split()
    with ThreadPoolExecutor(max_workers=4) as pool:
        results=list(pool.map(lambda k:fixture(k,options.engine),cases))
    print("PASS",len(results),"read-only fixtures on",options.engine)

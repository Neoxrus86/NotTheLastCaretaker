"""Run the actual patched C# bridge in two Windows PowerShell processes on loopback."""
import argparse
import hashlib
import json
import socket
import subprocess
import time
import struct
import zlib
import uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / 'mod/CoopBridge.ps1'
FIXTURE = Path(__file__).with_name('BridgeFixture.ps1')
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--oodle-save', type=Path)
parser.add_argument('--mixed-save', type=Path)
parser.add_argument('--synthetic', action='store_true', help='Test framing and transport without any game files')
args = parser.parse_args()
if args.synthetic:
    if args.oodle_save or args.mixed_save:
        parser.error('Use --synthetic alone')
elif not (args.oodle_save and args.mixed_save):
    parser.error('Pass --synthetic or supply both save copies')
if not __debug__:
    raise RuntimeError('Run without -O to enable test assertions')
WORK = ROOT / 'test-results' / uuid.uuid4().hex[:8]
WORK.mkdir(parents=True)

def case(name, save, expected_online, full_slots=False, game_open=False,
         error=None, guest_build=None, guest_game=None, mismatch=False):
    folder = WORK / name
    host, guest, saves = (folder / p for p in ('host', 'guest', 'saves/11111111111111111'))
    for p in (host, guest, saves): p.mkdir(parents=True)
    unrelated = host / 'coop_other_notes.log'
    unrelated.write_bytes(b'personal')
    if name == 'envelope':
        for i in "123":
            for kind in ('in', 'out'):
                (host / ('coop_' + kind + '_' + i*18 + '.log')).write_bytes(b'' if i=='3' else b'traffic')
    original = saves / '11111111111111111_0.sav'
    original.write_bytes(b'original guest save must not change')
    if full_slots:
        for n in range(1, 10): (saves / f'11111111111111111_{n}.sav').write_bytes(b'existing save')
    existing = {p.name: p.read_bytes() for p in saves.iterdir()}
    with socket.socket() as s:
        s.bind(('127.0.0.1', 0)); port = s.getsockname()[1]
    processes, handles = [], []
    before = hashlib.sha256(save.read_bytes()).hexdigest()
    try:
        for role, directory in [('H', host), ('C', guest)]:
            log = open(directory / 'console.log', 'wb'); handles.append(log)
            cmd = ['powershell.exe', '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'RemoteSigned',
                   '-File', str(FIXTURE), '-Source', str(SOURCE),
                   '-Role', role, '-Dir', str(directory), '-SavePath', str(save) if role == 'H' else '',
                   '-SaveDir', str(saves) if role == 'C' else '', '-Port', str(port)]
            if mismatch and role == 'H': cmd.append('-Mismatch')
            if game_open and role == 'C': cmd.append('-Playing')
            if guest_build and role == 'C': cmd.extend(['-Build', guest_build])
            if guest_game and role == 'C': cmd.extend(['-GameBuild', guest_game])
            processes.append(subprocess.Popen(cmd, stdout=log, stderr=subprocess.STDOUT,
                                              creationflags=subprocess.CREATE_NO_WINDOW))
        deadline = time.monotonic() + 25
        while time.monotonic() < deadline:
            logs = [(p / 'console.log').read_text(errors='replace') for p in (host, guest)]
            if any(p.poll() is not None for p in processes):
                raise RuntimeError('Fixture exited early', name, logs)
            if expected_online and all('[ONLINE]' in x for x in logs): break
            if not expected_online and any('[OFFLINE]' in x for x in logs) and any(error in x for x in logs):
                break
            time.sleep(.1)
        logs = [(p / 'console.log').read_text(errors='replace') for p in (host, guest)]
        for log in logs:
            assert ('[ONLINE]' in log) == expected_online, (name, logs)
        if not expected_online:
            assert any(error in log for log in logs), (name, logs)
            assert any('[OFFLINE]' in log for log in logs), (name, logs)
            assert not (guest / 'coop_import.txt').exists()
            assert not (guest / 'coop_autoload.txt').exists()
        assert unrelated.read_bytes() == b'personal'
        if name == 'envelope':
            for kind in ('in', 'out'):
                for i in "123":
                    prev = host / ('coop_' + kind + '_' + i*18 + '.log')
                    assert prev.exists() == (i == '2')
        actual = {p.name: p.read_bytes() for p in saves.iterdir()}
        if expected_online and not game_open:
            record = dict(line.split('=', 1) for line in (guest / 'coop_import.txt').read_text().splitlines())
            stage_name = 'coop_incoming_' + uuid.UUID(hex=record['transfer']).hex
            assert record['source'] == saves.name + '/' + stage_name
            assert actual.pop(stage_name + '.sav') == save.read_bytes()
        assert actual == existing
        assert original.read_bytes() == b'original guest save must not change'
        assert hashlib.sha256(save.read_bytes()).hexdigest() == before
        if game_open:
            assert not expected_online
            assert not (guest / 'coop_backups').exists()
            session=(host/'coop_session.txt').read_text().split()[0]
            with (host/f'coop_out_{session}.log').open('ab') as stream:
                stream.write(b'P\tstale-world\n')
            time.sleep(.25)
            for side in (host,guest):
                assert (side/'coop_session.txt').read_text().splitlines()[0].endswith(' 0')
                assert all(not f.stat().st_size for f in side.glob('coop_in_*.log'))
        elif expected_online:
            assert record['slot'] == '11111111111111111/11111111111111111_1'
            assert not (saves / '11111111111111111_1.sav').exists(), 'native import must happen before publishing'
            h, c = [(d/'coop_session.txt').read_text().splitlines()[2].split() for d in (host,guest)]
            assert all((d/'coop_session.txt').read_text().splitlines()[3] == 'L7 1' for d in (host,guest))
            assert h[:3] == c[:3] and h[0] == 'ST7' and h[1] == record['transfer']
            assert len(h[2]) == 32 and h[3] == '5' and c[3] == '1'
        return {'case': name, 'online': expected_online, 'originals_unchanged': True}
    finally:
        for p in processes:
            p.terminate()
        for p in processes:
            p.wait(timeout=10)
        for h in handles: h.close()

if args.synthetic:
    # The bridge treats payloads as opaque bytes. These exercise the envelope
    # and can never be imported into a game. They contain no Oodle data.
    def frame(codec, body, size):
        return struct.pack('<QQBQQQQ', 0x222222229E2A83C1, 131072, codec,
                           len(body), size, len(body), size) + body
    data = b'Test framing only' * 300
    real_oodle = WORK / 'envelope.bin'
    zlib_copy = WORK / 'mixed.bin'
    first = frame(2, data, len(data))
    real_oodle.write_bytes(first)
    zlib_copy.write_bytes(frame(1, zlib.compress(data), len(data)) + first)
else:
    real_oodle = args.oodle_save.resolve()
    zlib_copy = args.mixed_save.resolve()
bad = WORK / 'damaged.sav'; bad.write_bytes(real_oodle.read_bytes()[:-10])
wrong = WORK / 'invalid-header.sav'
wrong.write_bytes(b'not a framed save' * 16)
results = [case('envelope' if args.synthetic else 'real_oodle', real_oodle, True),
           case('mixed_envelope' if args.synthetic else 'mixed_zlib_oodle', zlib_copy, True),
           case('truncated_save', bad, False, error='invalid save chunk'),
           case('all_guest_slots_full', real_oodle, False, True, error='all 10 save slots are in use'),
           case('updated_image', real_oodle, False, mismatch=True, error='save changed after selection'),
           case('invalid_header', wrong, False, error='unknown save format'),
           case('build_mismatch', real_oodle, False, guest_build='old', error='DIFFERENT MOD VERSIONS'),
           case('game_mismatch', real_oodle, False, guest_game='1235', error='DIFFERENT GAME VERSIONS'),
           case('running_guest_refused', real_oodle, False, game_open=True, error='game already open'),
           case('running_guest_full_refused', real_oodle, False, full_slots=True, game_open=True, error='game already open')]
(WORK / 'results.json').write_text(json.dumps(results, indent=2))
print(json.dumps({'work': str(WORK), 'results': results}))

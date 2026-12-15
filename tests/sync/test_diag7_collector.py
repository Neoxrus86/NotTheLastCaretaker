"""Offline Windows collector checks. Build the local sources, use synthetic logs only."""
from pathlib import Path
import os
from tempfile import TemporaryDirectory
import subprocess

HERE=Path(__file__).resolve().parent
ROOT=HERE.parents[1]
F=Path(os.environ['SystemRoot'])/'Microsoft.NET/Framework64/v4.0.30319'
REFS=['System.Xaml.dll','WPF/WindowsBase.dll','WPF/PresentationFramework.dll',
      'WPF/PresentationCore.dll','System.IO.Compression.dll','System.IO.Compression.FileSystem.dll']
def run(folder,args):
    child=subprocess.run(args,cwd=folder,env=dict(os.environ,TMP=str(folder),TEMP=str(folder)),
        timeout=90,stdin=subprocess.DEVNULL,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,
        creationflags=subprocess.CREATE_NO_WINDOW)
    print(child.stdout.decode("mbcs","replace").strip(),flush=True)
    child.check_returncode()
def compile_probe(home):
    src=ROOT/'launcher/Launcher.cs'
    code=src.read_text("utf-8-sig")
    assert "File.Delete(" not in code
    assert 'Open(Site + "/blob/codex/sync-test-7/docs/sync/README.md")' in code
    assert code.index('SaveDiagnostics(false);',code.index('void SaveLogs()')) < code.index('CollectLogs(',code.index('void SaveLogs()'))
    assert 'SaveDiagnostics(false);\n            try\n            {\n                PrepareAutoload();\n                Process.Start(' in code
    assert code.index('SaveDiagnostics(false);')>code.index('The game is already open.')
    assert 'F<Hyperlink>("DiagLink").Click' in code and 'F<Hyperlink>("LogsLink").Click' in code
    run(home,[F/'csc.exe','-nologo','-optimize+','-target:exe','-main:Diag7CollectorProbe','-out:Probe.exe',
        *['-r:'+str(F/k)for k in REFS],src,src.with_name("Ui.cs"),HERE/'diag7_collector_probe.cs'])
if __name__=='__main__':
    with TemporaryDirectory(prefix='ntlc-diag7-') as tmp:
        home=Path(tmp)
        (home/'only.synthetic').write_text('test','ascii')
        compile_probe(home)
        run(home,[home/'Probe.exe'])

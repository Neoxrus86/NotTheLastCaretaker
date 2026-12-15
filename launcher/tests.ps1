# quick checks of the launcher's pure functions (run: powershell -File tests.ps1 <game Win64 folder>)
param([string]$GameDir)
$ErrorActionPreference = 'Stop'
$a = [Reflection.Assembly]::LoadFile((Join-Path $PSScriptRoot 'NotTheLastCaretaker.exe'))
$L = $a.GetType('NotTheLastCaretaker.Launcher')
$bad = 0
function Check($name, $got, $want) { if ("$got" -ceq "$want") { "ok   $name" } else { "FAIL $name : got '$got' want '$want'"; $script:bad++ } }

# same fingerprint as the bridge
$scriptRoot = Join-Path $GameDir 'ue4ss\Mods\LastCaretakerCoop\Scripts'
[string[]]$files = [IO.Directory]::GetFiles($scriptRoot, '*.lua')
[Array]::Sort($files, [StringComparer]::OrdinalIgnoreCase)
$t = foreach ($path in $files) { [IO.Path]::GetFileName($path) + ([IO.File]::ReadAllText($path) -replace "`r", '') }
$h = [Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes(($t -join "`n")))
Check 'fingerprint = bridge' ($L::ModFingerprint($GameDir)) ([BitConverter]::ToString($h, 0, 4).Replace('-', ''))
Check 'fingerprint, no mod' ($L::ModFingerprint($env:TEMP)) 'none'

$ip = $null; $port = 0
Check 'code' ($L::ParseAddress('NTLC-19010203', [ref]$ip, [ref]$port)) 'True'; Check 'code ip' $ip '25.1.2.3'; Check 'code port' $port 27015
Check 'ip' ($L::ParseAddress(' 10.0.0.5 ', [ref]$ip, [ref]$port)) 'True'; Check 'ip value' $ip '10.0.0.5'
Check 'ip:port' ($L::ParseAddress('10.0.0.2:29000', [ref]$ip, [ref]$port)) 'True'; Check 'port' $port 29000
Check 'bad' ($L::ParseAddress('hello', [ref]$ip, [ref]$port)) 'False'
Check 'bad ip' ($L::ParseAddress('999.1.1.1', [ref]$ip, [ref]$port)) 'False'
Check 'bad code' ($L::ParseAddress('NTLC-12', [ref]$ip, [ref]$port)) 'False'

Check 'newer patch' ($L::Newer('v0.3.1-beta', 'v0.3.0-beta')) 'True'
Check 'same' ($L::Newer('v0.3.0-beta', 'v0.3.0-beta')) 'False'
Check 'older' ($L::Newer('v0.2.0-beta', 'v0.3.0-beta')) 'False'
Check 'minor beats patch' ($L::Newer('v0.10.0', 'v0.9.9')) 'True'
Check 'no local version' ($L::Newer('v0.3.0-beta', '')) 'True'
Check 'game names' ($L::GameName('198655048') + '|' + $L::GameName('189165352') + '|' + $L::GameName('5')) '0.8.5.651027|0.8.0.612251|build 5'
$out = Join-Path $env:TEMP ('ntlc_logs_' + [guid]::NewGuid().ToString('N')); New-Item $out -ItemType Directory | Out-Null
$zip = $L::CollectLogs($GameDir, "hello 10.0.0.7 world", $out)
Add-Type -AssemblyName System.IO.Compression.FileSystem
$z = [IO.Compression.ZipFile]::OpenRead($zip); $names = ($z.Entries | ForEach-Object Name | Sort-Object) -join ','
$lt = (New-Object IO.StreamReader(($z.Entries | Where-Object Name -eq 'launcher.txt').Open())).ReadToEnd(); $z.Dispose()
Check 'logs zip has the game log' ($names -match 'UE4SS.log') 'True'
Check 'logs zip has no settings' ($names -match 'settings|launcher.txt.*password') 'False'
Check 'ip hidden' $lt 'hello x.x.x.x world'
# Only the newly created archive and its now-empty temporary directory.
if ([IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($zip)) -ne [IO.Path]::GetFullPath($out)) { throw 'Unexpected output directory' }
[IO.File]::Delete($zip)
[IO.Directory]::Delete($out, $false)
if ($bad) { "ERRORS $bad"; exit 1 } else { 'ALL OK' }

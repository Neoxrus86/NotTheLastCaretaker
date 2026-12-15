param([string]$Source,[string]$Role,[string]$Dir,[string]$SavePath,[string]$SaveDir,[int]$Port,[switch]$Playing,[switch]$Mismatch,[string]$Build="fixture",[string]$GameBuild="1234")
$ErrorActionPreference='Stop'
$text=[IO.File]::ReadAllText($Source)
$match=[regex]::Match($text,'(?s)Add-Type -TypeDefinition @"\r?\n(.*?)\r?\n"@')
if (-not $match.Success) { throw 'Embedded source missing' }
# This harness handles private fixture copies. Never listen on a LAN adapter.
$transport = $match.Groups[1].Value
$listener = 'new TcpListener(IPAddress.Any, port)'
if ([regex]::Matches($transport,[regex]::Escape($listener)).Count -ne 1) { throw 'Unexpected listener' }
Add-Type -TypeDefinition $transport.Replace($listener,'new TcpListener(IPAddress.Loopback, port)')
[CoopBridge]::Nick=$Role
[CoopBridge]::Mod=$Build
[CoopBridge]::Game=$GameBuild
[CoopBridge]::GameProcess='__coop_fixture_no_real_game__'
if ($Playing) { [CoopBridge]::GameProcess=(Get-Process -Id $PID).ProcessName }
[CoopBridge]::Strict=$true
[CoopBridge]::SavePath=$SavePath
if ($Role -eq 'H' -and $SavePath) { [CoopBridge]::SaveSlot='5'; [CoopBridge]::ExpectedSave=[CoopSave]::Hash([IO.File]::ReadAllBytes($SavePath)); $SaveDir=[IO.Path]::GetDirectoryName($SavePath) }
if ($Mismatch -and $Role -eq 'H') { [CoopBridge]::ExpectedSave='0' * 64 }
[CoopBridge]::SaveDir=$SaveDir
[CoopBridge]::Run($Role,'127.0.0.1',$Port,'local-test-password',$Dir)

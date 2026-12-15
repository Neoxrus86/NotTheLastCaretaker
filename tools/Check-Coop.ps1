param(
    [string]$Win64 = '',
    [string]$Role = '',
    [string]$Slot = '',
    [string]$Seconds = '45'
)
Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'

# Local drives only. Reject links and junctions before descending into them.
function Get-CoopLocalPath([string]$Name, [bool]$Folder = $false) {
    if ($Name -notmatch '^[A-Za-z]:[\\/]' -or $Name.Substring(3).Contains(':')) { throw 'path' }
    $path = [IO.Path]::GetFullPath($Name)
    $part = [IO.Path]::GetPathRoot($path)
    if ([IO.DriveInfo]::new($part).DriveType -notin 'Fixed','Removable') { throw 'drive' }
    foreach ($segment in $path.Substring(3).Split('\')) {
        if (!$segment) { continue }
        $part = [IO.Path]::Combine($part,$segment)
        if ([IO.File]::GetAttributes($part) -band [IO.FileAttributes]::ReparsePoint) { throw 'link' }
    }
    if ($Folder -ne [IO.Directory]::Exists($part)) { throw 'type' }
    return $part
}

function Get-CoopSha256([string]$Path) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $inputFile = [IO.File]::Open($Path,'Open','Read','Read')
        try { return [BitConverter]::ToString($sha.ComputeHash($inputFile)).Replace('-','') }
        finally { $inputFile.Dispose() }
    } finally { $sha.Dispose() }
}

function Test-CoopPackage {
    $root = Get-CoopLocalPath $PSScriptRoot $true
    $game = Get-CoopLocalPath $Win64 $true
    $mod = "$game\ue4ss\Mods\LastCaretakerCoop"
    $null = Get-CoopLocalPath "$mod\enabled.txt"
    $manifest = Get-CoopLocalPath "$root\SHA256SUMS"
    if ([IO.FileInfo]::new($manifest).Length -gt 65536) { throw 'size' }
    $entries = @{}
    $lua = @()
    foreach ($row in [IO.File]::ReadAllLines($manifest)) {
        if ($row -cnotmatch '^([0-9a-f]{64})  (Scripts/[a-z][a-z0-9_]*\.lua|CoopBridge\.ps1|LICENSE|INSTALL-RU\.txt|CODEX-RU\.txt|Check-Coop\.ps1)$') { throw 'manifest' }
        $name = $Matches[2]
        if ($entries.ContainsKey($name)) { throw 'duplicate' }
        $entries[$name] = $Matches[1]
        if ($name.StartsWith('Scripts/')) { $lua += $name.Substring(8) }
    }
    foreach ($required in 'Check-Coop.ps1','LICENSE','INSTALL-RU.txt','CODEX-RU.txt','CoopBridge.ps1','Scripts/main.lua',
            'Scripts/guest_profile.lua','Scripts/world_sync.lua','Scripts/network.lua','Scripts/autoload.lua','Scripts/save_import.lua') {
        if (!$entries.ContainsKey($required)) { throw 'incomplete' }
    }
    foreach ($required in 'Check-Coop.ps1','LICENSE','INSTALL-RU.txt','CODEX-RU.txt') {
        $file = Get-CoopLocalPath "$root\$required"
        if ((Get-CoopSha256 $file) -ne $entries[$required]) { throw 'package' }
    }
    foreach ($base in $root,$mod) {
        $folder = Get-CoopLocalPath "$base\Scripts" $true
        $items = [IO.Directory]::GetFileSystemEntries($folder)
        if ($items.Length -ne $lua.Count) { throw 'count' }
        foreach ($item in $items) {
            $leaf = [IO.Path]::GetFileName($item)
            if ($lua -cnotcontains $leaf) { throw 'extra' }
            $file = Get-CoopLocalPath $item
            if ((Get-CoopSha256 $file) -ne $entries["Scripts/$leaf"]) { throw 'lua' }
        }
    }
    foreach ($base in $root,$game) {
        $bridge = Get-CoopLocalPath "$base\CoopBridge.ps1"
        if ((Get-CoopSha256 $bridge) -ne $entries['CoopBridge.ps1']) { throw 'bridge' }
    }
}

# Keep the original file handle open with delete sharing. Never lock the log
# against rotation. Hash the old prefix to detect truncate-and-regrow.
function Get-CoopPrefix($File,[long]$Length) {
    $File.Position = 0
    $sha = [Security.Cryptography.SHA256]::Create()
    $buf = [byte[]]::new(65536)
    try {
        while ($Length -gt 0) {
            $n = $File.Read($buf,0,[int][Math]::Min([long]$buf.Length,$Length))
            if ($n -eq 0) { throw 'short read' }
            $null = $sha.TransformBlock($buf,0,$n,$null,0)
            $Length -= $n
        }
        $null = $sha.TransformFinalBlock($buf,0,0)
        return [Convert]::ToBase64String($sha.Hash)
    } finally { $sha.Dispose() }
}

function Read-CoopTail($File,[long]$Offset,[int]$Count) {
    $File.Position = $Offset
    $bytes = [byte[]]::new($Count)
    $i = 0
    while ($i -lt $Count) {
        $n = $File.Read($bytes,$i,$Count-$i)
        if (!$n) { throw 'short read' }
        $i += $n
    }
    return [Text.UTF8Encoding]::new($false,$true).GetString($bytes)
}

function Read-CoopStatus([string]$Name) {
    $path = Get-CoopLocalPath "$Win64\$Name"
    $share = [IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete
    $file = [IO.File]::Open($path,'Open','Read',$share)
    try {
        $size = $file.Length
        if ($size -lt 1 -or $size -gt 256) { throw 'status length' }
        $line = Read-CoopTail $file 0 $size
        if ($file.Length -ne $size) { throw 'status changed' }
        return $line
    } finally { $file.Dispose() }
}

# Only the host's READY state permits a save check. The selected launch
# slot identifies the source. A new save can use a different destination.
function Get-CoopPair {
    $report = Get-CoopLocalPath "$Win64\coop_world.txt"
    $written = [IO.File]::GetLastWriteTimeUtc($report)
    $age = ([DateTime]::UtcNow - $written).TotalSeconds
    if ($age -lt 0 -or $age -gt 12) { throw 'stale world' }
    $world = Read-CoopStatus 'coop_world.txt'
    if ($world -cnotmatch '\A([1-9][0-9]{0,23}) H READY\n\z') { throw 'not ready' }
    $sid = $Matches[1]
    $session = Read-CoopStatus 'coop_session.txt'
    # On a short reconnect the bridge keeps its local id. Its previous READY
    # heartbeat can still be fresh by age, yet belong to the old connection.
    $linked = [IO.File]::GetLastWriteTimeUtc((Get-CoopLocalPath "$Win64\coop_session.txt"))
    if ($written -lt $linked) { throw 'previous connection' }
    if ($session -cnotmatch '\A([1-9][0-9]{0,23}) H 1\r?\n[^\x00-\x1f]{0,20}\r?\nST7 ([0-9a-f]{32}) ([0-9a-f]{32}) [0-9A]\r?\nL7 [1-9][0-9]{0,8}\r?\n\z' -or
        $Matches[1] -cne $sid) { throw 'different session' }
    $transfer = $Matches[2]
    $outbox = Get-CoopLocalPath "$Win64\coop_out_$sid.log"
    $file = [IO.File]::Open($outbox,'Open','Read',([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
    try {
        $claim = Read-CoopTail $file 0 57
        if ($claim -cnotmatch '\As7\tB\tH\t([0-9a-f]{32})\t[0-9a-f]{16}\n\z' -or
            $Matches[1] -cne $transfer) { throw 'different load' }
    } finally { $file.Dispose() }
    return $session + $claim
}

function Watch-CoopSave {
    $pair = Get-CoopPair
    $log = Get-CoopLocalPath "$Win64\ue4ss\UE4SS.log"
    $share = [IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete
    $stamp = [IO.File]::GetCreationTimeUtc($log)
    $old = [IO.File]::Open($log,'Open','Read',$share)
    try {
        $start = $old.Length
        if ($start -lt 1) { throw 'empty' }
        $old.Position = $start-1
        if ($old.ReadByte() -ne 10) { throw 'partial start' }
        $prefix = Get-CoopPrefix $old $start
        $ready = [DateTime]::Now
        if ($Slot -eq 'AutoSave_0') {
            Write-Output "Хост, дождитесь одной автозаписи AutoSave_0. Оба оставайтесь в игре. Проверка через $Seconds с."
        } else {
            Write-Output "Хост, сохраните мир вручную в слот $Slot один раз. Оба оставайтесь в игре. Проверка через $Seconds с."
        }
        Start-Sleep -Seconds ([int]$Seconds)
        if ((Get-CoopPair) -cne $pair) { throw 'different pair' }
        $null = Get-CoopLocalPath $log
        if ([IO.File]::GetCreationTimeUtc($log) -ne $stamp) { throw 'rotated' }
        $new = [IO.File]::Open($log,'Open','Read',$share)
        try {
            $count = $new.Length - $start
            $finish = [DateTime]::Now
            if ($count -lt 1 -or $count -gt 16777216 -or $old.Length -lt $start+$count) { throw 'length' }
            if ((Get-CoopPrefix $new $start) -cne $prefix) { throw 'truncated' }
            $text = Read-CoopTail $new $start $count
            if (!$text.EndsWith([string][char]10) -or !$text.Equals((Read-CoopTail $old $start $count))) { throw 'tail' }
        } finally { $new.Dispose() }
    } finally { $old.Dispose() }
    if ($text -match 'SAVE IMPORT FAILED|chest4 suspended|\[Coop\] (state:|session7 )') { throw 'interrupted' }
    $events = [regex]::Matches($text,'(?im)^[^\n]*profile6[^\n]*$')
    if ($events.Count -ne 2) { throw 'event count' }
    $expect = @('checkpoint offered',"guest checkpoint confirmed for slot $Slot")
    for ($i = 0; $i -lt 2; $i++) {
        if ($events[$i].Value -cnotmatch '^\[([0-9-]{10} [0-9:]{8}\.[0-9]{7})\] \[Lua\] \[Coop\] profile6 ([^\r\n]+)\r?$') { throw 'line' }
        if (!$Matches[2].Equals($expect[$i])) { throw 'event' }
        $time = [DateTime]::ParseExact($Matches[1],'yyyy-MM-dd HH:mm:ss.fffffff',[Globalization.CultureInfo]::InvariantCulture)
        if ($time -lt $ready -or $time -gt $finish) { throw 'stale' }
        $ready = $time
    }
    Write-Output "Журнал хоста подтвердил запись профиля гостя для слота $Slot. При следующем входе проверьте рюкзак."
}

$status = 1
$message = 'Укажите полный локальный путь -Win64. Для проверки сохранения у хоста добавьте -Slot от 0 до 9 или A для AutoSave_0 и при желании -Seconds от 1 до 300.'
try {
    if ($Slot -in 'A','AutoSave_0') { $Slot = 'AutoSave_0' }
    if (!$Win64 -or $Role -notin '','Host','Guest' -or ($Slot -and ($Role -eq 'Guest' -or $Slot -cnotmatch '\A(?:[0-9]|AutoSave_0)\z')) -or
        $Seconds -notmatch '^[1-9][0-9]{0,2}$' -or [int]$Seconds -gt 300 -or (!$Slot -and $PSBoundParameters.ContainsKey('Seconds'))) { throw 'arguments' }
    $message = 'Не удалось сверить файлы. Проверьте путь Win64, комплект обновления, Scripts, CoopBridge.ps1 и enabled.txt. До выяснения не запускайте совместную игру.'
    Test-CoopPackage
    Write-Output 'Локальные Lua и мост совпадают со списком SHA256SUMS. Файл enabled.txt найден. Игра и второй ПК не проверялись.'
    if ($Slot) {
        $status = 2
        $message = 'Новое подтверждение не установлено. Проверьте готовность обоих игроков, журнал хоста и выбранный слот. Повторите проверку перед новым сохранением.'
        Watch-CoopSave
    } elseif ($Role -eq 'Guest') {
        Write-Output 'Гость, подтверждение сохранения проверяет хост. При следующем входе сверьте свой рюкзак и общий ящик.'
    } else {
        Write-Output 'Сохранение не проверялось. Для проверки на ПК хоста укажите -Slot с номером ручного слота или A для AutoSave_0.'
    }
    exit 0
} catch {
    Write-Output $message
    exit $status
}

# The Last Caretaker Co-op - TCP bridge. Usage: -Role H (host)  or  -Role C -Ip <host address>
# Optional: -Name <nick>  -Save <0..9|A> (A = AutoSave_0)  -Receive y (guest)  -Strict (refuse a different game version)
# The launcher passes the password in the COOP_PASSWORD environment variable.
param([ValidateSet('H','C')][string]$Role, [string]$Ip, [int]$Port = 27015, [string]$Password, [string]$Dir = $PSScriptRoot,
  [string]$Name, [string]$Save, [string]$Receive, [switch]$Strict, [string]$SaveRoot = (Join-Path $env:LOCALAPPDATA 'Voyage\Saved\SaveGames'))
$Dir = (Resolve-Path -LiteralPath $Dir).Path
if (-not $Role) { $Role = if ((Read-Host '[H]ost or [J]oin?') -match '^[hH]') { 'H' } else { 'C' } }
if ($Role -eq 'C' -and -not $Ip) { $Ip = Read-Host "Host IP address" }
if (-not $Password -and $env:COOP_PASSWORD) { $Password = $env:COOP_PASSWORD }
if (-not $Password) { $Password = Read-Host "Password (the same for both players)" }

# settings remembered between sessions
$cfgFile = Join-Path $Dir 'coop_settings.txt'
$cfg = @{}
if (Test-Path -LiteralPath $cfgFile) { Get-Content -LiteralPath $cfgFile -Encoding UTF8 | ForEach-Object { $k, $v = $_ -split '=', 2; if ($v) { $cfg[$k] = $v } } }
if (-not $Name) {
  $def = if ($cfg.name) { $cfg.name } elseif ($Role -eq 'H') { 'Player 1' } else { 'Player 2' }
  $Name = Read-Host "Your name in game [$def]"
  if (-not $Name) { $Name = $def }
}
$Name = ($Name -replace '[^\p{L}\p{N} _.\-]', '').Trim(); if ($Name.Length -gt 20) { $Name = $Name.Substring(0, 20) }
if (-not $Name) { $Name = 'Player' }
$cfg.name = $Name
$cfg.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" } | Set-Content -LiteralPath $cfgFile -Encoding UTF8

# the fingerprints of the mod and of the game must match on both PCs
function Get-ModVersion {
  foreach ($m in 'LastCaretakerCoop', 'MultiplayerSync') {
    foreach ($b in 'ue4ss\Mods', 'Mods') {
      $p = Join-Path $Dir "$b\$m\Scripts"
      if (Test-Path -LiteralPath $p) {
        # Match Launcher.ModFingerprint on both PowerShell editions. Culture-sensitive
        # sorting changes the order of cargo.lua and cargo_deck.lua on some PCs.
        [string[]]$names = @(Get-ChildItem -LiteralPath $p -File -Filter *.lua | ForEach-Object { $_.Name })
        if ($names.Count -eq 0) { return 'none' }
        [Array]::Sort($names, [StringComparer]::OrdinalIgnoreCase)
        $t = foreach ($leaf in $names) {
          $leaf + ([IO.File]::ReadAllText([IO.Path]::Combine($p, $leaf)) -replace "`r", '')
        }
        $h = [Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes(($t -join "`n")))
        return [BitConverter]::ToString($h, 0, 4).Replace('-', '')
      }
    }
  }
  'none'
}
$modVersion = Get-ModVersion
if ($modVersion -eq 'none') { throw 'Missing multiplayer scripts. Install Sync Test 7 on both PCs.' }
$exe = Join-Path $Dir 'VoyageSteam-Win64-Shipping.exe'
$gameVersion = if (Test-Path -LiteralPath $exe) { [string](Get-Item -LiteralPath $exe).Length } else { '0' }

# saves
function Get-CoopWorldFile($directory) {
  $format = '^' + $directory.Name + '_([0-9]|AutoSave_0)\.sav$'
  Get-ChildItem -LiteralPath $directory.FullName -Filter '*.sav' -File -ErrorAction Stop |
    Where-Object { ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -eq 0 -and $_.Name -cmatch $format }
}
# Exclude Account.sav, imported staging files and foreign slot names. Otherwise
# reconnecting after an interrupted transfer can silently select an old profile.
$ranked = @(Get-ChildItem -LiteralPath $SaveRoot -Directory -ErrorAction SilentlyContinue |
  Where-Object { $_.Name -cmatch '^[0-9]{17}$' -and ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -eq 0 } |
  ForEach-Object {
    $newest = Get-CoopWorldFile $_ | Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1
    [PSCustomObject]@{ Profile=$_; Ticks=$(if ($newest) { $newest.LastWriteTimeUtc.Ticks } else { 0 }) }
  } | Sort-Object Ticks -Descending)
if ($ranked.Count -gt 1 -and $ranked[0].Ticks -eq $ranked[1].Ticks) {
  throw 'Ambiguous save profiles. Save with the intended account, close the game and refresh saves.'
}
$userDir = if ($ranked.Count) { $ranked[0].Profile }
if ($env:NTLC_SAVE_PROFILE -and $env:NTLC_SAVE_PROFILE -cne [string]$userDir.Name) {
  throw 'Save profile changed or missing. Refresh saves in the launcher and confirm the selected world.'
}
$sendPath = ''; $saveDir = ''
if ($userDir) { $saveDir = $userDir.FullName }
if ($Role -eq 'H') {
  Write-Host "Your IP addresses (give your friend the right one):"
  Get-NetIPAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.IPAddress -notmatch '^(127|169\.254)\.' } | ForEach-Object { Write-Host ("  {0}  ({1})" -f $_.IPAddress, $_.InterfaceAlias) }
  $list = @(if ($userDir) { Get-CoopWorldFile $userDir | Sort-Object LastWriteTimeUtc -Descending })
  function Get-CoopSlotCode($f) { if ($f.BaseName.EndsWith('_AutoSave_0')) { return 'A' }; return $f.BaseName.Split('_')[1] }
  if ($list.Count) {
    if (-not $Save) {
      Write-Host "Which save do you want to play together? Your friend receives a copy."
      foreach ($f in $list) { Write-Host ("  {0} = slot {0}, saved {1:dd MMM HH:mm}, {2:n1} MB" -f (Get-CoopSlotCode $f), $f.LastWriteTime, ($f.Length / 1MB)) }
      $def = Get-CoopSlotCode $list[0]
      $Save = Read-Host "Slot number or A for AutoSave_0 [$def]"
      if (-not $Save) { $Save = $def }
    }
    if ($Save -eq 'A') { $Save = 'A' }
    if ($Save -cnotmatch '^[0-9A]$') { throw 'A shared save is required. Select a slot or AutoSave_0.' }
    $pick = $list | Where-Object { (Get-CoopSlotCode $_) -ceq $Save } | Select-Object -First 1
    $suffix = if ($Save -eq 'A') { 'AutoSave_0' } else { $Save }
    if ($pick -and (($pick.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $pick.BaseName -cne ($userDir.Name + '_' + $suffix))) {
      throw 'Selected slot belongs to another save profile. No save sent.'
    }
    if ($pick) { $sendPath = $pick.FullName; Write-Host "Your friend will receive slot $Save. Load slot $Save in the game." }
    else { throw "Selected save not found. Refresh saves and choose an existing slot." }
  } else { throw "No host save found. Start and save a game first." }
} else {
  if (-not $userDir) { Write-Host "[!] No save folder yet: start the game once, then run Play Coop again to receive the host's save." }
  else {
    if (-not $Receive) { $Receive = Read-Host "Receive the host's save? It goes into its own slot, nothing of yours is lost [Y/n]" }
    if ($Receive -match '^[nN]') { throw 'A shared save is required. No save received.' }
  }
}
$saveHash = ''
if ($sendPath) {
  if ($pick.Length -lt 4 -or $pick.Length -gt 67108864) { throw 'Invalid save size. Refresh saves.' }
  $hasher = [Security.Cryptography.SHA256]::Create()
  try {
    $source = [IO.File]::Open($sendPath, 'Open', 'Read', 'Read')
    try {
      if ($source.Length -lt 4 -or $source.Length -gt 67108864) { throw 'Invalid save size. Refresh saves.' }
      $saveHash = [BitConverter]::ToString($hasher.ComputeHash($source)).Replace('-','')
    } finally { $source.Dispose() }
  } finally { $hasher.Dispose() }
  if (!$saveHash -or ($env:NTLC_SAVE_SHA256 -and $env:NTLC_SAVE_SHA256 -cne $saveHash)) {
    throw 'Save changed after selection. Refresh saves and check the world before hosting.'
  }
}
Add-Type -TypeDefinition @"
using System; using System.Collections.Generic; using System.Diagnostics; using System.IO; using System.IO.Compression; using System.Net; using System.Net.Sockets; using System.Security.Cryptography; using System.Text; using System.Text.RegularExpressions; using System.Threading;
// Compression-independent transport. Only the game decodes and rewrites saves.
public static class CoopSave {
  public const int Max = 64 * 1024 * 1024;
  static readonly byte[] Magic = { 0xC1, 0x83, 0x2A, 0x9E, 0x22, 0x22, 0x22, 0x22 };
  public static string Hash(byte[] data) {
    using (var h = SHA256.Create()) return BitConverter.ToString(h.ComputeHash(data)).Replace("-", "");
  }
  public static byte[] Read(string path) {
    using (var s = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read)) {
      if (s.Length < 4 || s.Length > Max) throw new IOException("invalid save size");
      var data = new byte[s.Length]; int offset = 0, n;
      while (offset < data.Length && (n = s.Read(data, offset, data.Length - offset)) > 0) offset += n;
      if (offset != data.Length) throw new IOException("save read interrupted");
      Validate(data); return data;
    }
  }
  public static void Validate(byte[] data) {
    if (data == null || data.Length < 4 || data.Length > Max) throw new IOException("invalid save size");
    if (data[0] == 'G' && data[1] == 'V' && data[2] == 'A' && data[3] == 'S') return;
    // Validate framing without making assumptions about the compression codec.
    int pos = 0;
    while (pos < data.Length) {
      if (data.Length - pos < 49) throw new IOException("truncated save header");
      for (int i = 0; i < Magic.Length; i++) if (data[pos + i] != Magic[i]) throw new IOException("unknown save format");
      long c = BitConverter.ToInt64(data, pos + 17), u = BitConverter.ToInt64(data, pos + 25);
      if (c < 1 || c > data.Length - pos - 49 || u < 1 || u > (1 << 20) ||
          BitConverter.ToInt64(data, pos + 33) != c || BitConverter.ToInt64(data, pos + 41) != u)
        throw new IOException("invalid save chunk");
      pos += 49 + (int)c;
    }
  }
  static void DurableWrite(string path, byte[] data) {
    using (var f = new FileStream(path, FileMode.CreateNew, FileAccess.Write, FileShare.None)) {
      f.Write(data, 0, data.Length); f.Flush(true);
    }
  }
  // Local duplicate detection only. Match guest_profile.lua over the exact
  // native slot bytes. SAVE3 separately checks the incoming file with SHA-256.
  static string NativeImage(string path) {
    if (!BitConverter.IsLittleEndian || (File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0) return null;
    using (var f = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read)) return ImageOf(f);
  }
  public static string Image(byte[] data) {
    using (var f = new MemoryStream(data, false)) return ImageOf(f);
  }
  static string ImageOf(Stream f) {
      if (!BitConverter.IsLittleEndian) return null;
      long size = f.Length;
      if (size < 4 || size > Max) return null;
      var buf = new byte[32768];
      unchecked {
        ulong a = 0xcbf29ce484222325UL, b = 0x243f6a8885a308d3UL;
        while (f.Position < size) {
          int n = (int)Math.Min(size - f.Position, buf.Length);
          for (int off = 0, got; off < n; off += got) {
            got = f.Read(buf, off, n - off);
            if (got == 0) return null;
          }
          for (int i = 0; i < n; ) {
            bool word = n - i >= 8;
            ulong x = word ? BitConverter.ToUInt64(buf, i) : buf[i];
            i += word ? 8 : 1;
            a = (a ^ x) * 0x100000001b3UL;
            b = (((b << 17) | (b >> 47)) + x) * 0x9e3779b185ebca87UL;
          }
        }
        return (a ^ (ulong)size).ToString("x16") + (b + (ulong)size).ToString("x16");
      }
  }
  static string Choose(string dir, string id, string memo, out string owned) {
    owned = null;
    if (File.Exists(memo)) {
      string target = File.ReadAllText(memo).Trim();
      var m = Regex.Match(target, "^" + id + "/" + id + "_([0-9])\\z");
      if (m.Success) {
        string slot = m.Groups[1].Value;
        string path = Path.Combine(dir, id + "_" + slot + ".sav");
        if (!File.Exists(path)) return slot;
        string receipt = Path.Combine(Path.GetDirectoryName(memo), "coop_native_receipt.txt");
        if (File.Exists(receipt) && new FileInfo(receipt).Length == target.Length + 34) {
          string proof = Encoding.ASCII.GetString(File.ReadAllBytes(receipt));
          var match = Regex.Match(proof, "^" + target + "\n([a-f0-9]{32})\n\\z");
          if (match.Success && NativeImage(path) == match.Groups[1].Value) {
            owned = match.Groups[1].Value;
            return slot;
          }
        }
        Console.WriteLine("[save] Previous slot has no matching receipt. Keeping it intact.");
      }
    }
    for (int i = 0; i < 10; i++)
      if (!File.Exists(Path.Combine(dir, id + "_" + i + ".sav"))) return i.ToString();
    throw new IOException("all 10 save slots are in use: no verified guest slot available");
  }
  // Narrow Lua file I/O can use the Windows ANSI code page. Keep UTF-8
  // and offer an optional, lossless single-byte spelling in the local record.
  static string AnsiPath(string key, string path) {
    // PowerShell 7 uses UTF-8 for Encoding.Default. Encoding 0 can return
    // the Windows ACP via its code page provider. Skip multi-byte encodings.
    var local = Encoding.GetEncoding(0);
    if (path.Length < 4 || !local.IsSingleByte ||
        path.IndexOfAny(Path.GetInvalidPathChars()) >= 0 ||
        path.Substring(3).IndexOfAny(new char[] { ':', '\\', '*', '?' }) >= 0) return "";
    var enc = Encoding.GetEncoding(local.CodePage,
        EncoderFallback.ExceptionFallback, DecoderFallback.ExceptionFallback);
    try {
      byte[] bytes = enc.GetBytes(path);
      if (bytes.Length != path.Length || enc.GetString(bytes) != path) return "";
      bool changed = false;
      for (int i = 0; i < path.Length; i++) {
        if (path[i] < 128 ? bytes[i] != path[i] : bytes[i] < 128) return "";
        changed |= bytes[i] >= 128;
      }
      return changed ? key + "=" + BitConverter.ToString(bytes).Replace("-", "").ToLowerInvariant() + "\n" : "";
    } catch (ArgumentException) { return ""; }
  }
  public static string Store(byte[] data, string hash, string dir, string backups, string memo, string pending) {
    string ignored;
    return Stage(data, hash, dir, backups, memo, pending, out ignored);
  }
  public static string Stage(byte[] data, string hash, string dir, string backups, string memo, string pending, out string transfer) {
    if (!Regex.IsMatch(hash, "^[0-9A-F]{64}$") || Hash(data) != hash) throw new IOException("the received save is damaged");
    Validate(data);
    dir = Path.GetFullPath(dir);
    string id = Path.GetFileName(dir), slot = null;
    if (!Regex.IsMatch(id, "^\\d{17}$")) throw new IOException("invalid local player save folder");
    if ((File.GetAttributes(dir) & FileAttributes.ReparsePoint) != 0) throw new IOException("save profile changed");
    // Keep an interrupted publication recoverable. The slot may be empty
    // only because its previous image is still waiting in a rollback file.
    if (File.Exists(pending)) {
      if ((File.GetAttributes(pending) & FileAttributes.ReparsePoint) != 0 || new FileInfo(pending).Length > 16384)
        throw new IOException("previous import record needs inspection");
      string text = File.ReadAllText(pending);
      var entries = Regex.Matches(text, @"(?m)^transfer=([a-f0-9]{32})\r?$");
      if (entries.Count != 1 || !text.Contains("\nsource=" + id + "/coop_incoming_" + entries[0].Groups[1].Value + "\n"))
        throw new IOException("previous import record or profile changed; inspect the pending import");
      string previous = Path.Combine(dir, "coop_rollback_" + entries[0].Groups[1].Value + ".sav");
      if (File.Exists(previous) || Directory.Exists(previous))
        throw new IOException("previous import interrupted; preserve the rollback file and restore the previous guest slot first");
    }
    string owned;
    slot = Choose(dir, id, memo, out owned);
    transfer = Guid.NewGuid().ToString("N");
    string source = id + "/coop_incoming_" + transfer, target = id + "/" + id + "_" + slot;
    string stage = Path.Combine(dir, "coop_incoming_" + transfer + ".sav");
    string to = Path.Combine(dir, id + "_" + slot + ".sav"), backup = "";
    if (owned != null) {
      Directory.CreateDirectory(backups);
      backup = Path.GetFullPath(Path.Combine(backups, transfer + "_slot" + slot + ".sav"));
      File.Copy(to, backup, false);
      if (NativeImage(backup) != owned) throw new IOException("previous guest slot changed during backup");
    } else if (File.Exists(to)) {
      throw new IOException("free guest slot is no longer available");
    }
    DurableWrite(stage, data);
    string tmp = pending + "." + transfer + ".tmp";
    string root = Path.GetDirectoryName(dir).Replace('\\', '/');
    backup = backup.Replace('\\', '/');
    string record = "version=1\nreceipt=1\nsource=" + source + "\nslot=" + target + "\nroot=" + root +
      "\ntransfer=" + transfer + "\nbackup=" + backup + "\n" +
      AnsiPath("rootansi", root) + AnsiPath("backupansi", backup);
    try {
      DurableWrite(tmp, new UTF8Encoding(false).GetBytes(record));
      if (File.Exists(pending)) File.Replace(tmp, pending, pending + ".previous");
      else File.Move(tmp, pending);
      // Separate from the legacy digit-only memo: never claim an existing unrelated slot.
      File.WriteAllText(memo, target, new UTF8Encoding(false));
    } catch { if (File.Exists(tmp)) File.Delete(tmp); throw; }
    return slot;
  }
}

public static class CoopBridge {
  public static string Nick = "", Mod = "", Game = "", SavePath = "", SaveDir = "", GameProcess = "VoyageSteam-Win64-Shipping"; public static bool Strict = false;
  public static string SaveSlot = "", ConsoleProfile = "", ExpectedSave = "";
  static int link;
  static string dir, sid, role, pass, peer = ""; static long outPos; static readonly Encoding U = new UTF8Encoding(false);
  // These four values live only for the lifetime of this bridge. Never revive
  // a crashed pair from a status file, a slot number, or a matching nickname.
  static string partner, transfer, image, game;
  static bool expired, terminal;
  static SaveExitNote note;
  static int sentBytes;
  static void Status(bool on) {
    string p = Path.Combine(dir, "coop_session.txt");
    string ticket = transfer == null || link == 0 ? "" : "ST7 " + transfer + " " + image + " " + SaveSlot + "\nL7 " + link + "\n";
    if (on && (ticket == "" || expired)) throw new IOException("missing live transfer");
    string record = sid + " " + role + " " + (on ? "1" : "0") + "\n" + peer + "\n" + ticket;
    // Only this terminal status has stopped attempting to reconnect. Keep
    // a complete local transfer ticket so the game can distinguish a pause.
    if (terminal && !on && ticket != "") record += "END7\n";
    string tmp = p + "." + sid + ".tmp";
    try {
      File.WriteAllText(tmp, record, U);
      for (int i = 0; ; i++) {
        try {
          if (File.Exists(p)) File.Replace(tmp, p, null);
          else File.Move(tmp, p);
          return;
        } catch (IOException) { if (i >= 19) throw; Thread.Sleep(20); }
      }
    } finally { if (File.Exists(tmp)) File.Delete(tmp); }
  }
  static string F(string n) { return Path.Combine(dir, "coop_" + n + "_" + sid + ".log"); }
  static FileStream Open(string p, FileAccess a) { return new FileStream(p, FileMode.OpenOrCreate, a, FileShare.ReadWrite); }
  static string Hmac(string m) { using (var h = new HMACSHA256(U.GetBytes(pass))) return BitConverter.ToString(h.ComputeHash(U.GetBytes(m))); }
  static string ReadLine(Stream s) {
    var b = new MemoryStream(); int c;
    while ((c = s.ReadByte()) != 10) { if (c < 0 || b.Length > 400) throw new IOException("handshake interrupted"); b.WriteByte((byte)c); }
    return U.GetString(b.ToArray());
  }
  static void WriteLine(Stream s, string l) { var b = U.GetBytes(l + "\n"); s.Write(b, 0, b.Length); }
  static bool Handshake(Stream s) {
    var r = new byte[16]; using (var g = RandomNumberGenerator.Create()) g.GetBytes(r);
    string mine = BitConverter.ToString(r); WriteLine(s, "COOP3 " + role + " " + mine);
    string[] h = ReadLine(s).Split(' ');
    if (h.Length == 3 && h[0] != "COOP3" && h[0].StartsWith("COOP")) { Console.WriteLine("[!] Your friend has a different version of the mod: install the same one on both PCs"); return false; }
    if (h.Length != 3 || h[0] != "COOP3" || h[1] == role) { Console.WriteLine("[!] Both players chose the same role: one hosts, the other joins"); return false; }
    WriteLine(s, Hmac(role + mine + h[2]));
    string a; try { a = ReadLine(s); } catch (IOException) { a = ""; }
    if (a != Hmac(h[1] + h[2] + mine)) { Console.WriteLine("[!] Wrong password"); return false; }
    return true;
  }
  static bool Hello(Stream s) {
    WriteLine(s, "INFO " + Mod + " " + Game + " " + Convert.ToBase64String(U.GetBytes(Nick)));
    string[] i = ReadLine(s).Split(' '); if (i.Length != 4 || i[0] != "INFO") return false;
    if (i[1] != Mod) { Console.WriteLine("[!] DIFFERENT MOD VERSIONS (you " + Mod + ", your friend " + i[1] + "): install the same version on both PCs"); return false; }
    if (i[2] != Game && i[2] != "0" && Game != "0") {
      if (Strict) { Console.WriteLine("[!] DIFFERENT GAME VERSIONS (you " + Game + ", your friend " + i[2] + "): update the game on both PCs"); return false; }
      Console.WriteLine("[!] Your game versions look different: if something is out of sync, update both games");
    }
    string n = Regex.Replace(U.GetString(Convert.FromBase64String(i[3])), "[^\\p{L}\\p{N} _.\\-]", ""); peer = n.Length > 20 ? n.Substring(0, 20) : n;
    return true;
  }
  // Checked once per second while connected. PID alone can be reused.
  static string LocalGame() {
    var list = Process.GetProcessesByName(GameProcess);
    try {
      if (list.Length == 0) return "";
      if (list.Length != 1) return "ambiguous";
      return list[0].Id + "/" + list[0].StartTime.ToUniversalTime().Ticks;
    } catch (InvalidOperationException) { return "ambiguous"; }
    catch (System.ComponentModel.Win32Exception) { return "ambiguous"; }
    finally { foreach (var proc in list) proc.Dispose(); }
  }
  static bool SameGame() {
    string active = LocalGame();
    if (active == "ambiguous" || (game != null && active != game)) expired = true;
    if (!expired && active.Length > 0) {
      if (game == null && note != null) note.Attach(active, Path.Combine(dir, GameProcess + ".exe"));
      game = active;
    }
    return !expired;
  }
  static void Pair(Stream s) {
    string mode = transfer != null ? (SameGame() ? "RESUME" : "ENDED")
        : LocalGame() != "" ? "BUSY" : role == "H" && SavePath == "" ? "NOSAVE" : "NEW";
    WriteLine(s, "WORLD7 " + mode + " " + sid + " " + (transfer ?? "-"));
    string[] other = ReadLine(s).Split(' ');
    if (other.Length != 4 || other[0] != "WORLD7" || !Regex.IsMatch(other[2], "^[1-9][0-9]{17,18}$"))
      throw new IOException("different bridge versions; update both installations");
    if (mode == "RESUME" && other[1] == mode && partner == other[2] && transfer == other[3]) {
      Console.WriteLine("[save] resumed: same pair, slot " + SaveSlot);
      return;
    }
    if (mode != "NEW" || other[1] != "NEW" || other[3] != "-") {
      expired = terminal = true;
      string reason = mode == "NOSAVE" || other[1] == "NOSAVE" ? "a shared save is required"
        : mode == "BUSY" || other[1] == "BUSY" ? "game already open" : "previous pair ended";
      throw new IOException("restart required: " + reason + ". Close both games and bridges, then share the save again.");
    }
    if (role == "H") SendSave(s); else ReceiveSave(s);
    note = SaveExitNote.Capture(dir, SaveDir, SavePath, role, sid, transfer, image, SaveSlot, ExpectedSave, sentBytes);
    partner = other[2];
  }
  static void SendSave(Stream s) {
    byte[] data;
    try {
      if (!Regex.IsMatch(SaveSlot, "^[0-9A]$") || (File.GetAttributes(SavePath) & FileAttributes.ReparsePoint) != 0)
        throw new IOException("invalid host slot");
      if (File.Exists(Path.Combine(dir, "coop_import.txt")))
        throw new IOException("unresolved guest import. Reconnect as a guest before hosting.");
      if ((File.GetAttributes(SaveDir) & FileAttributes.ReparsePoint) != 0)
        throw new IOException("save profile changed");
      data = CoopSave.Read(SavePath);
      if (!String.Equals(ExpectedSave, CoopSave.Hash(data), StringComparison.Ordinal))
        throw new IOException("save changed after selection; refresh saves before hosting");
      sentBytes = data.Length;
      image = CoopSave.Image(data);
      if (image == null) throw new IOException("cannot verify image (maximum 64 MiB)");
    }
    catch (Exception e) {
      WriteLine(s, "SAVEERROR");
      throw new IOException("save not sent: " + e.Message);
    }
    WriteLine(s, "SAVE3 " + data.Length + " " + CoopSave.Hash(data));
    string response = ReadLine(s);
    if (response != "GET") throw new IOException("your friend could not receive the save; game will not start");
    Console.WriteLine("[save] sending " + (data.Length / 1024) + " KB...");
    for (int i = 0; i < data.Length; i += 32768) s.Write(data, i, Math.Min(32768, data.Length - i));
    string ready = ReadLine(s);
    if (!Regex.IsMatch(ready, "^READY [0-9] [a-f0-9]{32}$")) throw new IOException("your friend could not store the save; game will not start");
    transfer = ready.Substring(8);
    // The WPF launcher prepares its request on Play. A console host needs
    // the same verified autoload before the player starts the game.
    if (ConsoleProfile != "") {
      if (!Regex.IsMatch(ConsoleProfile, "^[0-9]{17}$")) throw new IOException("invalid host profile");
      string slot = ConsoleProfile + "/" + ConsoleProfile + "_" + (SaveSlot == "A" ? "AutoSave_0" : SaveSlot);
      long now = (long)(DateTime.UtcNow - new DateTime(1970, 1, 1)).TotalSeconds;
      File.WriteAllText(Path.Combine(dir, "coop_autoload.txt"), "slot=" + slot + "\ntime=" + now + "\n", U);
    }
    Console.WriteLine("[save] your friend received the save, in slot " + ready[6]);
  }
  static void ReceiveSave(Stream s) {
    string line = ReadLine(s);
    string[] header = line.Split(' '); int len;
    if (header.Length != 3 || header[0] != "SAVE3" || !int.TryParse(header[1], out len) ||
        len < 4 || len > CoopSave.Max || !Regex.IsMatch(header[2], "^[0-9A-F]{64}$")) {
      WriteLine(s, "ERROR"); throw new IOException("host could not provide a valid save; game will not start");
    }
    if (SaveDir == "") {
      WriteLine(s, "ERROR");
      throw new IOException("no local save folder: start the game once first");
    }
    WriteLine(s, "GET"); var data = new byte[len]; int got = 0, n;
    while (got < len) {
      if ((n = s.Read(data, got, Math.Min(65536, len - got))) <= 0) throw new IOException("save transfer interrupted");
      got += n;
    }
    try {
      if (LocalGame() != "") throw new IOException("a game started during transfer");
      image = CoopSave.Image(data);
      if (image == null) throw new IOException("cannot verify the received image");
      string token;
      string slot = CoopSave.Stage(data, header[2], SaveDir, Path.Combine(dir, "coop_backups"),
        Path.Combine(dir, "coop_native_slot.txt"), Path.Combine(dir, "coop_import.txt"), out token);
      string id = Path.GetFileName(SaveDir);
      long now = (long)(DateTime.UtcNow - new DateTime(1970, 1, 1)).TotalSeconds;
      File.WriteAllText(Path.Combine(dir, "coop_autoload.txt"), "slot=" + id + "/" + id + "_" + slot + "\ntime=" + now + "\n", new UTF8Encoding(false));
      Console.WriteLine("[save] ready: wait for ONLINE, then start the game for automatic load of SLOT " + slot);
      SaveSlot = slot;
      transfer = token;
      WriteLine(s, "READY " + slot + " " + token);
    } catch (Exception e) {
      WriteLine(s, "ERROR"); throw new IOException("save not stored: " + e.Message);
    }
  }
  static void Session(TcpClient c) {
    c.NoDelay = true; var s = c.GetStream(); s.ReadTimeout = 8000; s.WriteTimeout = 8000;
    if (!Handshake(s) || !Hello(s)) { Thread.Sleep(3000); return; }
    s.ReadTimeout = 30000; s.WriteTimeout = 30000; Pair(s); s.ReadTimeout = 8000; s.WriteTimeout = 8000;
    if (link >= 999999999) throw new IOException("link limit; restart both bridges");
    outPos = new FileInfo(F("out")).Length; ++link; Status(true); Console.WriteLine("[ONLINE] connected to " + peer + " (" + c.Client.RemoteEndPoint + ")");
    bool dead = false;
    var t = new Thread(() => { try {
        using (var f = Open(F("in"), FileAccess.Write)) { f.Seek(0, SeekOrigin.End); var b = new byte[65536]; var line = new MemoryStream(); int n;
          while (!dead && (n = s.Read(b, 0, b.Length)) > 0) {
            for (int i = 0; i < n; i++) {
              if (b[i] != 10) { line.WriteByte(b[i]); if (line.Length > 65536) throw new IOException("line too long"); continue; }
              if (line.Length > 0) { line.WriteByte(10); line.WriteTo(f); } // empty line = heartbeat
              line.SetLength(0);
            }
            f.Flush();
          } }
      } catch (Exception e) { if (!dead) Console.WriteLine("[network] " + e.Message); } dead = true; });
    t.IsBackground = true; t.Start();
    try {
      using (var f = Open(F("out"), FileAccess.Read)) { var b = new byte[65536]; DateTime last = DateTime.UtcNow;
        DateTime checkAt = DateTime.MinValue;
        while (!dead) {
          if (DateTime.UtcNow >= checkAt) {
            if (!SameGame()) throw new IOException("restart required: local game exited or changed. Close both games and bridges.");
            checkAt = DateTime.UtcNow.AddSeconds(1);
          }
          f.Seek(outPos, SeekOrigin.Begin); int n = f.Read(b, 0, b.Length);
          while (n > 0 && b[n - 1] != 10) n--; // complete lines only
          if (n > 0) { s.Write(b, 0, n); outPos += n; last = DateTime.UtcNow; }
          else { if ((DateTime.UtcNow - last).TotalSeconds > 2) { s.WriteByte(10); last = DateTime.UtcNow; } Thread.Sleep(8); }
        } }
    } catch (Exception e) { Console.WriteLine("[network] " + e.Message); }
    dead = true; c.Close(); t.Join(2000);
  }
  // Preserve the last session with actual traffic even if a new handshake
  // fails. Never remove arbitrary logs, links or an unpaired diagnostic dump.
  static void PreviousTraffic() {
    var pairs = new List<long>();
    foreach (var f in Directory.GetFiles(dir, "coop_in_*.log")) {
      var m = Regex.Match(Path.GetFileName(f), @"\Acoop_in_([1-9][0-9]{17,18})\.log\z");
      long key;
      if (!m.Success || !long.TryParse(m.Groups[1].Value, out key) || key >= long.Parse(sid)) continue;
      string b = Path.Combine(dir, "coop_out_" + key + ".log");
      if (File.Exists(b)) pairs.Add(key);
    }
    pairs.Sort(); pairs.Reverse();
    bool retained = false;
    foreach (long key in pairs) {
      var a = new FileInfo(Path.Combine(dir, "coop_in_" + key + ".log"));
      var b = new FileInfo(Path.Combine(dir, "coop_out_" + key + ".log"));
      try {
        if (!a.Exists || !b.Exists || ((a.Attributes | b.Attributes) & FileAttributes.ReparsePoint) != 0) continue;
        if (!retained && (a.Length != 0 || b.Length != 0)) { retained = true; continue; }
        a.Delete(); b.Delete();
      } catch (IOException) { } catch (UnauthorizedAccessException) { }
    }
  }
  public static void Run(string r, string ip, int port, string p, string d) {
    role = r; pass = p; dir = d; sid = DateTime.UtcNow.Ticks.ToString();
    partner = transfer = image = game = null; note = null; sentBytes = 0; expired = terminal = false; link = 0;
    // one bridge per folder, and the port is opened BEFORE touching the files of a running session
    FileStream lk; try { lk = new FileStream(Path.Combine(dir, "coop_bridge.lock"), FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None); }
    catch (IOException) { Console.WriteLine("[!] Play Coop is already running: use that window, or close it and try again."); return; }
    TcpListener l = null; if (role == "H") {
      l = new TcpListener(IPAddress.Any, port);
      try { l.Start(1); } catch (SocketException) { Console.WriteLine("[!] TCP port " + port + " is already in use: close the other Play Coop window and try again."); lk.Close(); return; } }
    PreviousTraffic();
    Open(F("out"), FileAccess.Write).Close(); Open(F("in"), FileAccess.Write).Close(); Status(false);
    if (l != null) { Console.WriteLine("Waiting for your friend on TCP port " + port + "..."); }
    while (true) {
      GC.KeepAlive(lk);
      // The launcher already requires a full restart. Never stage a new save
      // or replay an old one behind that screen.
      // A local game exit first gets one handshake to notify the other side.
      if (terminal) { Thread.Sleep(1500); continue; }
      try {
        TcpClient c; if (l != null) c = l.AcceptTcpClient(); else { Console.WriteLine("Connecting to " + ip + "..."); c = new TcpClient(); c.Connect(ip, port); }
        using (c) Session(c);
      } catch (Exception e) { Console.WriteLine("[network] " + e.Message); }
      Status(false); Console.WriteLine("[OFFLINE]"); Thread.Sleep(1500);
    }

  }
}

// Optional, one process only. Nothing is written to disk, sent to the peer or
// polled during play. Missing evidence always means no diagnostic.
internal sealed class SaveExitNote {
  const int Limit = 4 * 1024 * 1024;
  string dir, profile, role, sid, transfer, image, target, path, copy, sha;
  long prepared, started, folderBirth;
  bool noCopy;
  int done, sentBytes;

  static bool Same(string a, string b) { return String.Equals(a, b, StringComparison.OrdinalIgnoreCase); }
  static bool Plain(string path) {
    if (!Regex.IsMatch(path, @"\A[A-Za-z]:\\") || !Same(Path.GetFullPath(path), path) ||
        new DriveInfo(path.Substring(0, 1)).DriveType != DriveType.Fixed) return false;
    string p = path.Substring(0, 3);
    foreach (string part in path.Substring(3).Split('\\')) {
      p = Path.Combine(p, part);
      if ((File.GetAttributes(p) & (FileAttributes.Directory | FileAttributes.ReparsePoint)) != FileAttributes.Directory) return false;
    }
    return true;
  }
  static bool Missing(string path) {
    try { File.GetAttributes(path); return false; }
    catch (FileNotFoundException) { return true; } // not a missing folder or access error
  }
  static FileInfo Regular(string path) {
    var f = new FileInfo(path);
    if ((f.Attributes & (FileAttributes.Directory | FileAttributes.ReparsePoint | FileAttributes.Offline)) != 0)
      throw new IOException();
    return f;
  }
  static bool Unchanged(FileInfo f) {
    var after = Regular(f.FullName);
    return f.Length == after.Length && f.LastWriteTimeUtc == after.LastWriteTimeUtc && f.CreationTimeUtc == after.CreationTimeUtc;
  }
  static byte[] Read(FileInfo f, int limit, bool prefix) {
    if (!prefix && f.Length > limit) throw new IOException();
    var data = new byte[Math.Min(f.Length, limit)];
    using (var s = new FileStream(f.FullName, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete)) {
      if (s.Length != f.Length) throw new IOException();
      for (int pos = 0, n; pos < data.Length; pos += n) {
        n = s.Read(data, pos, data.Length - pos);
        if (n == 0) throw new IOException();
      }
      if (s.Length != f.Length || !Unchanged(f)) throw new IOException();
    }
    return data;
  }
  string Text(string name, int limit) {
    return Encoding.ASCII.GetString(Read(Regular(Path.Combine(dir, name)), limit, false));
  }
  internal static SaveExitNote Capture(string dir, string profile, string hostPath, string role, string sid,
                                      string transfer, string image, string slot, string sha, int sentBytes) {
    try {
      string owner = Path.GetFileName(profile);
      if (!Regex.IsMatch(owner, @"\A[0-9]{17}\z") || (role != "H" && role != "C") ||
          !Regex.IsMatch(slot, role == "H" ? @"\A[0-9A]\z" : @"\A[0-9]\z") ||
          !Regex.IsMatch(sid, @"\A[1-9][0-9]{17,18}\z") || !Regex.IsMatch(transfer, @"\A[a-f0-9]{32}\z") ||
          !Regex.IsMatch(image, @"\A[a-f0-9]{32}\z")) return null;
      string local = Environment.GetEnvironmentVariable("LOCALAPPDATA");
      if (!Same(profile, Path.Combine(local, @"Voyage\Saved\SaveGames", owner)) || !Plain(dir) || !Plain(profile)) return null;
      string name = owner + "_" + (slot == "A" ? "AutoSave_0" : slot);
      string file = Path.Combine(profile, name + ".sav"), sibling = Path.Combine(profile, name + " (2).sav");
      bool absent = Missing(sibling);
      if (role == "H" && (!absent || !Same(hostPath, file) || !Regex.IsMatch(sha, @"\A[0-9A-F]{64}\z") ||
          sentBytes < 4 || sentBytes > Limit || Regular(file).Length != sentBytes)) return null;
      return new SaveExitNote { dir=dir, profile=profile, target=owner + "/" + name, path=file, copy=sibling,
        role=role, sid=sid, transfer=transfer, image=image, sha=sha, sentBytes=sentBytes, noCopy=absent,
        prepared=DateTime.UtcNow.Ticks, folderBirth=Directory.GetCreationTimeUtc(profile).Ticks };
    } catch { return null; }
  }
  internal bool Bind(long birth) {
    if (birth < prepared || prepared < long.Parse(sid) || !Plain(dir)) return false;
    var a = Regex.Match(Text("coop_autoload.txt", 96), @"\Aslot=" + target + @"\ntime=([0-9]{10})\n\z");
    if (!a.Success) return false;
    long age = (birth - new DateTime(1970, 1, 1).Ticks) / TimeSpan.TicksPerSecond - long.Parse(a.Groups[1].Value);
    if (age < 0 || age > 600) return false;
    started = birth;
    return true;
  }
  internal void Attach(string active, string executable) {
    Process p = null;
    try {
      p = Process.GetProcessById(int.Parse(active.Split('/')[0]));
      long birth = p.StartTime.ToUniversalTime().Ticks;
      var module = p.MainModule;
      if (module == null || p.Id + "/" + birth != active || !Same(module.FileName, executable) || !Bind(birth)) { p.Dispose(); return; }
      p.Exited += delegate {
        try {
          string line = Inspect(p.ExitTime.ToUniversalTime().Ticks);
          if (line != null) Console.WriteLine(line);
        } catch { } finally { p.Dispose(); }
      };
      p.EnableRaisingEvents = true;
    } catch { if (p != null) p.Dispose(); }
  }
  // network.lua emits ordinary stamped records only after the two loads
  // are verified. A later PAUSED, disconnect or menu exit can replace READY.
  bool Played() {
    var log = Regular(Path.Combine(dir, "coop_out_" + sid + ".log"));
    string[] rows = Encoding.ASCII.GetString(Read(log, 16384, true)).Split('\n');
    var b = Regex.Match(rows[0], @"\As7\tB\t" + role + "\t" + transfer + @"\t([0-9a-f]{16})\z");
    if (!b.Success) return false;
    string session = transfer + "\t" + image + "\t" + b.Groups[1].Value;
    string startup = role == "H" ? @"\As7\tH\t" + session + @"\t[0-9a-f]{16}\t[0-9a-f]{16}\z"
                                 : @"\As7\tG\t" + session + @"\t[0-9a-f]{16}\z";
    string hello = @"\As7\tR\t" + role + "\t" + session +
                   @"\t[1-9][0-9]{0,8}\t([0-9a-f]{16})\t(-|[0-9a-f]{16})\t[1-9][0-9]{0,8}\t[0-9]{1,9}\z";
    string suffix = null;
    bool invited = false;
    for (int i = 1; i < rows.Length-1; i++) {
      string row = rows[i];
      if (Regex.IsMatch(row, startup)) { invited = true; continue; }
      if (!invited) return false;
      if (!row.StartsWith("s7\t", StringComparison.Ordinal))
        return suffix != null && row.Length > suffix.Length && row.EndsWith(suffix, StringComparison.Ordinal);
      var r = Regex.Match(row, hello);
      if (!r.Success) return false;
      suffix = null;
      if (r.Groups[2].Value == "-") continue;
      ulong a = Convert.ToUInt64(r.Groups[1].Value, 16), v = Convert.ToUInt64(r.Groups[2].Value, 16);
      suffix = "\t@7" + (a ^ ((v << 1) | (v >> 63)) ^ Convert.ToUInt64(transfer.Substring(0, 16), 16)).ToString("x16");
    }
    return false;
  }
  string Digest(FileInfo f) {
    var data = Read(f, Limit, false);
    CoopSave.Validate(data);
    return role == "H" ? CoopSave.Hash(data) : CoopSave.Image(data);
  }
  internal string Inspect(long ended) {
    try {
      if (Interlocked.Exchange(ref done, 1) != 0 || started == 0 || ended < started ||
          !Plain(dir) || !Plain(profile) || folderBirth != Directory.GetCreationTimeUtc(profile).Ticks) return null;
      bool gone = Missing(path);
      if (gone ? role != "C" : !noCopy || Missing(copy)) return null;
      if (!Played() || !Missing(Path.Combine(dir, "coop_import.txt"))) return null;
      string expected = sha;
      if (role == "C") {
        var receipt = Regular(Path.Combine(dir, "coop_native_receipt.txt"));
        if (receipt.LastWriteTimeUtc.Ticks < started || receipt.LastWriteTimeUtc.Ticks > ended ||
            Text("coop_native_slot.txt", 37) != target || !Missing(Path.Combine(profile, "coop_rollback_" + transfer + ".sav"))) return null;
        var m = Regex.Match(Encoding.ASCII.GetString(Read(receipt, 71, false)), @"\A" + target + @"\n([0-9a-f]{32})\n\z");
        if (!m.Success) return null;
        expected = m.Groups[1].Value;
      }
      if (gone) {
        Thread.Sleep(250); // only the exit callback, after a possible anomaly
        if (Plain(profile) && folderBirth == Directory.GetCreationTimeUtc(profile).Ticks && Missing(path))
          return "[save-check] The imported guest slot was missing at game exit. Check local saves before playing again.";
      } else {
        var other = Regular(copy);
        if (role == "H" && other.Length != sentBytes) return null;
        if (Digest(other) != expected) return null;
        var current = Regular(path);
        if (Digest(current) == expected) return null;
        Thread.Sleep(250);
        if (Plain(profile) && folderBirth == Directory.GetCreationTimeUtc(profile).Ticks && Unchanged(other) && Unchanged(current))
          return "[save-check] The launch slot differs at game exit. A new (2) copy matches its initial fingerprint. Check both saves.";
      }
    } catch { }
    return null;
  }
}
"@
Write-Host "Wait for the connection, then start the game. Let it load the shared save automatically. Keep this window open."
[CoopBridge]::Nick = $Name; [CoopBridge]::Mod = $modVersion; [CoopBridge]::Game = $gameVersion; [CoopBridge]::SavePath = $sendPath; [CoopBridge]::SaveDir = $saveDir; [CoopBridge]::Strict = [bool]$Strict
[CoopBridge]::SaveSlot = $Save
[CoopBridge]::ExpectedSave = $saveHash
if ($Role -eq 'H' -and !$env:NTLC_SAVE_PROFILE) { [CoopBridge]::ConsoleProfile = $userDir.Name }
[CoopBridge]::Run($Role, $Ip, $Port, $Password, $Dir)

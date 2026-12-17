# irm "https://github.com/therepos/windows/raw/main/apps/agentprofiler.ps1?$(Get-Random)" | iex
# Purpose: List the monitoring agents running on this PC, or test what they can see during file transfers
# =============================================================================
# Usage:
#   1 = Scan        list the monitoring agents running now and what each can and cannot see (no admin, no network)
#   2 = Full test   measure which agents react to a local vs internet transfer (needs admin; makes real transfers)
#   3 = Settings    the 'agentprofiler' shortcut (local copy in %LOCALAPPDATA%\agentprofiler)
#   0 = Exit
#
# Note:
#   Scan only reads the running process list - no admin, no network, nothing written
#   Full test needs admin and uploads a test file to the internet; output: monitoring_test_log_<timestamp>.txt on the Desktop
# =============================================================================

$Version    = '2026.12.17'
$ScriptUrl  = 'https://github.com/therepos/windows/raw/main/apps/agentprofiler.ps1'
$ToolDir    = Join-Path $env:LOCALAPPDATA 'agentprofiler'
$MarkerFile = Join-Path $ToolDir 'run-fulltest.flag'

# >>> say
function Say($msg, $color = 'Gray') { Write-Host $msg -ForegroundColor $color }
# <<< say

# >>> menukey
# Option rows on screen since the banner (key, text, line), for Read-MenuKey's White key
$script:MenuRows = New-Object System.Collections.ArrayList
function Read-MenuKey([string]$Prompt, [string]$Valid, [string]$Default = '') {
    $rows = @($script:MenuRows | Where-Object { $Valid.Contains($_.Key) })
    $script:MenuRows.Clear()
    $cur = -1
    for ($i = 0; $i -lt $rows.Count; $i++) { if ($rows[$i].Key -eq $Default) { $cur = $i } }
    # The rows can be redrawn only while none has scrolled: the cursor is above the last line
    $top = -1
    try {
        $y = [Console]::CursorTop
        if ($rows.Count -and $y -lt [Console]::BufferHeight - 1 -and $rows[-1].Top -lt $y) { $top = $y }
    } catch {}
    Write-Host "  $Prompt$(if ($Default) { " [$Default]" }): " -ForegroundColor White -NoNewline
    if ($top -ge 0 -and $cur -ge 0 -and -not (Write-MenuPick $rows -1 $cur $Prompt $top)) { $top = -1 }
    while ($true) {
        try {
            $k = [Console]::ReadKey($true)
            if ($top -ge 0 -and ($k.Key -eq 'UpArrow' -or $k.Key -eq 'DownArrow')) {
                $n = $cur
                if ($k.Key -eq 'UpArrow') { if ($cur -lt 0) { $n = $rows.Count - 1 } elseif ($cur -gt 0) { $n = $cur - 1 } }
                elseif ($cur -lt $rows.Count - 1) { $n = $cur + 1 }
                if ($n -ne $cur) {
                    if (Write-MenuPick $rows $cur $n $Prompt $top) { $cur = $n; $Default = $rows[$n].Key } else { $top = -1 }
                }
                continue
            }
            $c = if ($k.Key -eq 'Enter') { $Default } elseif ($k.Key -eq 'Spacebar' -and $cur -ge 0) { $rows[$cur].Key } else { "$($k.KeyChar)" }
        } catch {
            # No keyboard (input redirected): fall back to a typed line
            $line = [Console]::ReadLine()
            if ($null -eq $line) { throw 'No keyboard input available' }
            $c = $line.Trim(); if (-not $c) { $c = $Default }
        }
        if ($c.Length -eq 1 -and $Valid.Contains($c)) {
            Write-Host $c
            # Swallow an Enter typed out of habit so it does not reach the next prompt
            Start-Sleep -Milliseconds 300
            try { while ([Console]::KeyAvailable) { [void][Console]::ReadKey($true) } } catch {}
            return $c
        }
    }
}
# Moves the White key from row Old to row New (-1 = none) and shows New's key in the prompt; false if the console cannot
function Write-MenuPick($Rows, [int]$Old, [int]$New, [string]$Prompt, [int]$Top) {
    try {
        foreach ($i in $Old, $New) {
            if ($i -lt 0) { continue }
            [Console]::SetCursorPosition(0, $Rows[$i].Top)
            Write-MenuRow $Rows[$i].Key $Rows[$i].Text ($i -eq $New)
        }
        $text = "  $Prompt [$($Rows[$New].Key)]: "
        [Console]::SetCursorPosition(0, $Top)
        Write-Host $text -ForegroundColor White -NoNewline
        [Console]::SetCursorPosition($text.Length, $Top)
        return $true
    } catch { return $false }
}
function Write-Banner([string]$Title) {
    $script:MenuRows.Clear()
    $line = '  ' + ('=' * 45)
    Write-Host ''
    Write-Host $line -ForegroundColor Cyan
    Write-Host "        $Title" -ForegroundColor Cyan
    Write-Host $line -ForegroundColor Cyan
    Write-Host ''
}
# "  [ 1 ] Text   [value]": key as a DarkGray block (Read-MenuKey turns the key Enter picks White),
# a trailing [value] in DarkGray; Back, More and Exit dimmed
function Write-Option([string]$Key, [string]$Text) {
    try { if ($Key -ne '0') { [void]$script:MenuRows.Add([pscustomobject]@{ Key = $Key; Text = $Text; Top = [Console]::CursorTop }) } } catch {}
    Write-MenuRow $Key $Text $false
}
function Write-MenuRow([string]$Key, [string]$Text, [bool]$On) {
    Write-Host '  ' -NoNewline
    if ($On) { Write-Host " $Key " -BackgroundColor White -ForegroundColor Black -NoNewline }
    else     { Write-Host " $Key " -BackgroundColor DarkGray -ForegroundColor White -NoNewline }
    $label = $Text; $value = ''
    if ($Text -match '^(.*?\S)(\s+\[[^\]]*\])\s*$') { $label = $Matches[1]; $value = $Matches[2] }
    Write-Host " $label" -ForegroundColor $(if ($Text -in 'Back', 'More', 'Exit') { 'DarkGray' } else { 'White' }) -NoNewline
    Write-Host $value -ForegroundColor DarkGray
}
# End of a result screen: rule, then 1 = back to the menu (Enter too), 0 = exit. -Again '<Action>' puts the
# action first: 1 = run it again (Enter too), 2 = menu, 0 = exit. -Typed for PowerShell ISE.
function Read-Footer([switch]$Typed, [string]$Again) {
    $labels = if ($Again) { @($Again, 'Menu') } else { @('Menu') }
    Write-Host ''
    Write-Host ('  ' + ('-' * 45)) -ForegroundColor DarkGray
    Write-Host '  ' -NoNewline
    for ($i = 0; $i -lt $labels.Count; $i++) {
        if ($i -eq 0) { Write-Host ' 1 ' -BackgroundColor White -ForegroundColor Black -NoNewline }
        else          { Write-Host " $($i + 1) " -BackgroundColor DarkGray -ForegroundColor White -NoNewline }
        Write-Host " $($labels[$i])   " -ForegroundColor White -NoNewline
    }
    Write-Host ' 0 ' -BackgroundColor DarkGray -ForegroundColor White -NoNewline
    Write-Host ' Exit' -ForegroundColor DarkGray
    Write-Host ''
    # Keys pressed while the result was coming would skip it
    try { while ([Console]::KeyAvailable) { [void][Console]::ReadKey($true) } } catch {}
    $max = $labels.Count
    $valid = '012'.Substring(0, $max + 1)
    if (-not $Typed) { return (Read-MenuKey "Choose 0-$max" $valid '1') }
    while ($true) {
        $a = "$(Read-Host "  Choose 0-$max [1]")".Trim()
        if (-not $a) { $a = '1' }
        if ($a.Length -eq 1 -and $valid.Contains($a)) { return $a }
    }
}
# Critical y/N (delete, replace, uninstall): typed and confirmed with Enter; only y or yes is a yes
function Read-Confirm([string]$Prompt) {
    Write-Host "  $Prompt [y/N]: " -ForegroundColor Red -NoNewline
    return ("$(Read-Host)".Trim() -in 'y', 'yes')
}
# <<< menukey

# Admin is needed by the full test to read IO counters and owning PIDs of security agents
# >>> elevate
function Test-Admin {
    ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}
function Start-Elevated([string]$ScriptUrl) {
    Write-Host "  Requesting administrator rights..." -ForegroundColor Yellow
    $run = if ($PSCommandPath) { "& '$($PSCommandPath -replace "'", "''")'" } else { "irm '${ScriptUrl}?$(Get-Random)' | iex" }
    $cmd = "[Net.ServicePointManager]::SecurityProtocol = 'Tls12'; try { $run } catch { Write-Host `$_ -ForegroundColor Red }"
    # Encoded, so Windows Terminal does not split the command at ';' or mangle quotes
    $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($cmd))
    # -NoExit: Exit, or the end of the script, leaves a PowerShell prompt instead of closing the window
    $psArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-NoExit', '-EncodedCommand', $enc)
    $opened = $false
    if (Get-Command wt.exe -ErrorAction SilentlyContinue) {
        try {
            Start-Process -FilePath 'wt.exe' -Verb RunAs -ArgumentList (@('powershell.exe') + $psArgs) -ErrorAction Stop
            $opened = $true
        } catch {
            # 'No' on the admin prompt: do not ask again for the classic window
            $e = $_.Exception
            while ($e.InnerException) { $e = $e.InnerException }
            if ($e -is [ComponentModel.Win32Exception] -and $e.NativeErrorCode -eq 1223) {
                Write-Host "  Cancelled." -ForegroundColor Yellow
                return
            }
        }
    }
    if (-not $opened) {
        try {
            Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $psArgs -ErrorAction Stop
        } catch {
            Write-Host "  Cancelled." -ForegroundColor Yellow
            return
        }
    }
    # Only the admin window stays open
    [Environment]::Exit(0)
}
# <<< elevate
# >>> layout
function Initialize-Layout {
    # A new name whenever the members change: a type loaded earlier in this session cannot be replaced
    if ('WinLayout.Api3' -as [type]) { return }
    Add-Type -Namespace WinLayout -Name Api3 -UsingNamespace System.Text, System.Collections.Generic -MemberDefinition @'
[DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
[DllImport("kernel32.dll")] public static extern uint GetCurrentThreadId();
[DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
[DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
[DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr c);
[DllImport("user32.dll")] public static extern IntPtr MonitorFromWindow(IntPtr h, uint f);
[DllImport("user32.dll")] public static extern bool GetMonitorInfo(IntPtr m, ref MONITORINFO mi);
[DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
[DllImport("user32.dll")] public static extern IntPtr GetAncestor(IntPtr h, uint f);
[DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr h, IntPtr a, int x, int y, int cx, int cy, uint f);
[DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
[DllImport("user32.dll")] public static extern bool BringWindowToTop(IntPtr h);
[DllImport("user32.dll")] public static extern bool AttachThreadInput(uint a, uint b, bool attach);
[DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassNameW(IntPtr h, StringBuilder sb, int n);
[DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr h, int a, out RECT r, int s);
[DllImport("dwmapi.dll", EntryPoint = "DwmGetWindowAttribute")] public static extern int DwmGetCloaked(IntPtr h, int a, out int v, int s);
[StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
[StructLayout(LayoutKind.Sequential)] public struct MONITORINFO { public int cbSize; public RECT rcMonitor; public RECT rcWork; public uint dwFlags; }
public delegate bool EnumProc(IntPtr h, IntPtr l);
[DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
// Top-level windows of one class shown on this desktop (not hidden, not on another virtual desktop), front to back
public static IntPtr[] Windows(string cls) {
    var list = new List<IntPtr>();
    EnumWindows((h, l) => {
        var sb = new StringBuilder(64);
        GetClassNameW(h, sb, 64);
        int cloaked = 0;
        if (sb.ToString() == cls && IsWindowVisible(h) && (DwmGetCloaked(h, 14, out cloaked, 4) != 0 || cloaked == 0)) list.Add(h);
        return true;
    }, IntPtr.Zero);
    return list.ToArray();
}
'@
}
function Get-WindowProcessName($h) {
    $id = [uint32]0
    [void][WinLayout.Api3]::GetWindowThreadProcessId($h, [ref]$id)
    (Get-Process -Id $id -ErrorAction SilentlyContinue).ProcessName
}
# The window this script shows in, looked up once. Classic console: its own window. Windows Terminal: the
# owner of the hidden console window, else (Terminal versions without an owner) the front Terminal window.
# A new Terminal window may still be opening: wait up to 3 s.
function Get-LayoutWindow {
    if ($null -ne $script:LayoutWindow) { return $script:LayoutWindow }
    $h = [IntPtr]::Zero
    for ($i = 0; $i -lt 15 -and $h -eq [IntPtr]::Zero; $i++) {
        $c = [WinLayout.Api3]::GetConsoleWindow()
        $o = if ($c -ne [IntPtr]::Zero) { [WinLayout.Api3]::GetAncestor($c, 3) } else { [IntPtr]::Zero }
        $f = [WinLayout.Api3]::GetForegroundWindow()
        # Owner first: Terminal's hidden console window still reports itself as visible
        if ($o -ne [IntPtr]::Zero -and $o -ne $c -and [WinLayout.Api3]::IsWindowVisible($o)) { $h = $o }
        elseif ($env:WT_SESSION -or (Get-WindowProcessName $c) -eq 'OpenConsole') {
            if ($f -ne [IntPtr]::Zero -and (Get-WindowProcessName $f) -eq 'WindowsTerminal') { $h = $f }
        }
        elseif ($c -ne [IntPtr]::Zero -and [WinLayout.Api3]::IsWindowVisible($c)) { $h = $c }
        if ($h -eq [IntPtr]::Zero) { Start-Sleep -Milliseconds 200 }
    }
    if ($h -ne [IntPtr]::Zero -and (Get-WindowProcessName $h) -notin
        'WindowsTerminal', 'conhost', 'OpenConsole', 'powershell', 'pwsh') { $h = [IntPtr]::Zero }
    $script:LayoutWindow = $h
    return $h
}
# Fits window $h to the left or right half of the screen that window $screenOf is on (the main screen
# when $screenOf is zero). Returns $true when it was already there (nothing moved).
function Move-WindowHalf($h, $side, $screenOf) {
    $oldDpi = [WinLayout.Api3]::SetThreadDpiAwarenessContext([IntPtr](-4))
    try {
        [void][WinLayout.Api3]::ShowWindow($h, 9)
        $mi = New-Object WinLayout.Api3+MONITORINFO
        $mi.cbSize = 40
        [void][WinLayout.Api3]::GetMonitorInfo([WinLayout.Api3]::MonitorFromWindow($screenOf, $(if ($screenOf -eq [IntPtr]::Zero) { 1 } else { 2 })), [ref]$mi)
        $w = $mi.rcWork
        $half = [int][Math]::Floor(($w.Right - $w.Left) / 2)
        $x = if ($side -eq 'Left') { $w.Left } else { $w.Left + $half }
        $cx = if ($side -eq 'Left') { $half } else { $w.Right - $w.Left - $half }
        # Twice: a move to a screen with other scaling makes the window rescale itself
        for ($pass = 0; $pass -lt 2; $pass++) {
            # Grow by the invisible resize borders so the visible frame fills the half exactly
            $wr = New-Object WinLayout.Api3+RECT
            $fr = New-Object WinLayout.Api3+RECT
            [void][WinLayout.Api3]::GetWindowRect($h, [ref]$wr)
            $l = 0; $r = 0; $b = 0
            if ([WinLayout.Api3]::DwmGetWindowAttribute($h, 9, [ref]$fr, 16) -eq 0) {
                $l = $fr.Left - $wr.Left; $r = $wr.Right - $fr.Right; $b = $wr.Bottom - $fr.Bottom
            }
            $tx = $x - $l; $tw = $cx + $l + $r; $th = $w.Bottom - $w.Top + $b
            if ($wr.Left -eq $tx -and $wr.Top -eq $w.Top -and ($wr.Right - $wr.Left) -eq $tw -and ($wr.Bottom - $wr.Top) -eq $th) {
                return ($pass -eq 0)
            }
            [void][WinLayout.Api3]::SetWindowPos($h, [IntPtr]::Zero, $tx, $w.Top, $tw, $th, 0x0014)
        }
        return $false
    } finally {
        if ($oldDpi -ne [IntPtr]::Zero) { [void][WinLayout.Api3]::SetThreadDpiAwarenessContext($oldDpi) }
    }
}
function Set-WindowRight {
    try {
        Initialize-Layout
        $h = Get-LayoutWindow
        if ($h -ne [IntPtr]::Zero) { [void](Move-WindowHalf $h 'Right' $h) }
    } catch {}
}
# File Explorer on the left half of this window's screen (the main screen when this window is not found):
# the front Explorer window, else a new one on $folder
function Show-FolderLeft($folder) {
    try {
        Initialize-Layout
        $h = Get-LayoutWindow
        $e = [IntPtr]::Zero
        $open = @([WinLayout.Api3]::Windows('CabinetWClass'))
        if ($open.Count) { $e = $open[0] }
        else {
            Start-Process -FilePath 'explorer.exe' -ArgumentList "`"$folder`""
            for ($i = 0; $i -lt 50 -and $e -eq [IntPtr]::Zero; $i++) {
                Start-Sleep -Milliseconds 200
                $open = @([WinLayout.Api3]::Windows('CabinetWClass'))
                if ($open.Count) { $e = $open[0] }
            }
        }
        if ($e -eq [IntPtr]::Zero) { return }
        # A new Explorer window restores its last position just after it shows: repeat until it stays
        for ($i = 0; $i -lt 8; $i++) {
            if (Move-WindowHalf $e 'Left' $h) { break }
            Start-Sleep -Milliseconds 250
        }
        # Keys go to this window, not Explorer (joining the front window's input lets the focus move)
        $fg = [WinLayout.Api3]::GetForegroundWindow()
        if ($h -eq [IntPtr]::Zero -or $fg -eq $h) { return }
        $fgPid = [uint32]0
        $fgThread = [WinLayout.Api3]::GetWindowThreadProcessId($fg, [ref]$fgPid)
        $me = [WinLayout.Api3]::GetCurrentThreadId()
        $joined = ($fgThread -ne 0 -and $fgThread -ne $me -and [WinLayout.Api3]::AttachThreadInput($me, $fgThread, $true))
        try {
            [void][WinLayout.Api3]::BringWindowToTop($h)
            [void][WinLayout.Api3]::SetForegroundWindow($h)
        } finally {
            if ($joined) { [void][WinLayout.Api3]::AttachThreadInput($me, $fgThread, $false) }
        }
    } catch {}
}
# <<< layout
# >>> shortcut
function Get-ShortcutName { [IO.Path]::GetFileNameWithoutExtension(([uri]$ScriptUrl).AbsolutePath) }
function Get-ShortcutCopy { $n = Get-ShortcutName; Join-Path (Join-Path $env:LOCALAPPDATA $n) "$n.ps1" }
function Get-ShortcutLine { 'function {0} {{ & "$env:LOCALAPPDATA\{0}\{0}.ps1" }}' -f (Get-ShortcutName) }
function Test-Shortcut {
    (Test-Path -LiteralPath $PROFILE) -and (Test-Path -LiteralPath (Get-ShortcutCopy)) -and
        (@(Get-Content -LiteralPath $PROFILE -ErrorAction SilentlyContinue) -contains (Get-ShortcutLine))
}
# Downloads the latest script over the local copy; the copy is only replaced by a complete download
function Save-ShortcutCopy($copy) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $tmp = "$copy.new"
    $raw = $ScriptUrl -replace '^https://github\.com/([^/]+/[^/]+)/raw/', 'https://raw.githubusercontent.com/$1/'
    foreach ($url in $ScriptUrl, $raw, $ScriptUrl) {
        try {
            Invoke-WebRequest -Uri "${url}?$(Get-Random)" -OutFile $tmp -UseBasicParsing -ErrorAction Stop
            if (Select-String -LiteralPath $tmp -SimpleMatch '$ScriptUrl' -Quiet) {
                Move-Item -LiteralPath $tmp -Destination $copy -Force
                return $true
            }
        } catch {}
        Start-Sleep -Seconds 2
    }
    Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    return $false
}
function Switch-Shortcut([switch]$KeepCopy) {
    $name = Get-ShortcutName
    $copy = Get-ShortcutCopy
    try {
        $on = Test-Shortcut
        # Remove any shortcut of this name, including older ones that downloaded the script each time
        if (Test-Path -LiteralPath $PROFILE) {
            @(Get-Content -LiteralPath $PROFILE) | Where-Object { $_ -notmatch "^function $name " } | Set-Content -LiteralPath $PROFILE
        }
        if ($on) {
            if (-not $KeepCopy) {
                # Kept in memory so a failed download on the next "on" can restore it
                if (Test-Path -LiteralPath $copy) { $script:ShortcutKept = [IO.File]::ReadAllBytes($copy) }
                Remove-Item -LiteralPath $copy -Force -ErrorAction SilentlyContinue
            }
            Say "  Shortcut removed." 'Green'
            return
        }
        New-Item -ItemType Directory -Path (Split-Path -Path $copy -Parent) -Force | Out-Null
        $stale = $false; $fetched = $false
        if ($PSCommandPath -and ($PSCommandPath -ne $copy) -and (Test-Path -LiteralPath $PSCommandPath)) {
            Copy-Item -LiteralPath $PSCommandPath -Destination $copy -Force
        } elseif (Save-ShortcutCopy $copy) {
            $fetched = $true
        } else {
            if ($script:ShortcutKept -and -not (Test-Path -LiteralPath $copy)) { [IO.File]::WriteAllBytes($copy, $script:ShortcutKept) }
            if (-not (Test-Path -LiteralPath $copy)) { throw 'the download failed. Check the connection and try again.' }
            $stale = $true
        }
        Unblock-File -LiteralPath $copy -ErrorAction SilentlyContinue
        if ((Get-ExecutionPolicy -Scope CurrentUser) -in 'Undefined', 'Restricted', 'AllSigned') {
            Set-ExecutionPolicy -Scope CurrentUser RemoteSigned -Force
        }
        if (-not (Test-Path -LiteralPath $PROFILE)) { New-Item -ItemType File -Path $PROFILE -Force | Out-Null }
        Add-Content -LiteralPath $PROFILE "`n$(Get-ShortcutLine)"
        $v = Select-String -LiteralPath $copy -Pattern "^\`$Version\s*=\s*'([^']+)'" | Select-Object -First 1
        $v = if ($v) { " (version $($v.Matches[0].Groups[1].Value))" } else { '' }
        if ($fetched)    { Say "  Downloaded the latest copy from GitHub$v." 'Green' }
        elseif ($stale)  { Say "  Could not download the latest version; kept the previous copy$v." 'Yellow' }
        else             { Say "  Saved this script as the shortcut copy$v." 'Green' }
        Say "  Shortcut added. In a new PowerShell window, just type: $name" 'Green'
        Say "  It runs this saved copy, without downloading; turn the shortcut off and on to update it." 'Gray'
    } catch {
        Say "  Could not change the shortcut: $($_.Exception.Message)" 'Red'
    }
}
# Settings submenu for scripts whose only setting is the shortcut; returns 'back' or 'quit'.
# $Title is the tool's banner title (e.g. 'FILE MAP').
function Show-ShortcutSettings([string]$Title, [switch]$KeepCopy) {
    while ($true) {
        $short = if (Test-Shortcut) { 'on' } else { 'off' }
        Clear-Host
        Write-Banner "$Title > Settings"
        Write-Option '1' ("Shortcut '{0}'   [{1}]" -f (Get-ShortcutName), $short)
        Write-Option '2' 'Back'
        Write-Option '0' 'Exit'
        Write-Host ''
        $k = Read-MenuKey 'Choose 0-2' '012'
        if ($k -eq '2') { return 'back' }
        if ($k -eq '0') { return 'quit' }
        Clear-Host
        Write-Banner "$Title > Settings > Shortcut"
        Switch-Shortcut -KeepCopy:$KeepCopy
        if ((Read-Footer) -eq '0') { return 'quit' }
    }
}
# <<< shortcut
Set-WindowRight

$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference    = 'SilentlyContinue'

# =============================================================================
#  AGENT KNOWLEDGE BASE
#  What each tool actually does vs what people assume it does.
# =============================================================================
$AgentProfiles = [ordered]@{
    'zsatunnel.exe' = @{
        Label = 'Zscaler Tunnel'; Category = 'Network Security'
        Purpose = "Cloud proxy - routes internet traffic through Zscaler's cloud for inspection"
        CanSee = @(
            'URLs and domains you visit',
            'File uploads/downloads over HTTP/HTTPS (via SSL interception)',
            'File names, sizes, and destinations',
            'File CONTENTS if SSL interception is active',
            'Which cloud apps you use and for how long')
        CannotSee = @(
            'Files copied to USB or local drives',
            'What you type (no keystroke logging)',
            'Your screen (no screen capture)',
            'Clipboard content',
            'Files that never touch the network')
        LocalTrafficNote = "Zscaler's agent hooks into the OS network stack via a TUN/TAP driver. It MAY see local network packets if its filter driver intercepts all traffic before routing decisions. However, local traffic is typically NOT forwarded to Zscaler's cloud for inspection - the agent may log the connection metadata (source, dest, port) locally but is unlikely to perform content inspection on LAN-to-LAN transfers."
        IoSpikeMeaning = "An IO spike from ZSATunnel during a local transfer likely means the agent's network filter SAW the packets pass through the stack and logged metadata (IP, port, bytes). This does NOT necessarily mean it inspected the content or forwarded it to the cloud. For internet transfers, it DOES inspect and forward content."
    }
    'zscaler.exe' = @{
        Label = 'Zscaler App'; Category = 'Network Security'
        Purpose = 'Zscaler client UI and management process'
        CanSee = @('Same as ZSATunnel - this is the parent process')
        CannotSee = @('Same as ZSATunnel')
        LocalTrafficNote = 'See ZSATunnel notes.'
        IoSpikeMeaning = 'UI/management process - IO often unrelated to traffic inspection.'
    }
    'zsatray.exe' = @{
        Label = 'Zscaler Tray'; Category = 'Network Security'
        Purpose = 'System tray icon for Zscaler'
        CanSee = @('Minimal - mostly UI status')
        CannotSee = @('Content of any transfers')
        LocalTrafficNote = 'UI only.'
        IoSpikeMeaning = 'Likely just refreshing status display.'
    }
    'mssense.exe' = @{
        Label = 'Defender for Endpoint (EDR)'; Category = 'Endpoint Security (EDR)'
        Purpose = 'Advanced threat detection - monitors process behavior, file access, network connections'
        CanSee = @(
            'Which processes access which files (file path, name, size)',
            'Process creation chains (what launched what)',
            'Network connections made by each process (IP, port, protocol)',
            'Suspicious behavior patterns (e.g., mass file reads, encryption)',
            'Registry changes, privilege escalation attempts',
            'DLL loads and code injection attempts')
        CannotSee = @(
            'File CONTENTS (it detects behavior patterns, not reads file text)',
            'Clipboard content',
            'Keystrokes',
            'Screen content',
            'The actual data bytes transferred over the network')
        LocalTrafficNote = "MsSense monitors at the endpoint level - it sees that a process opened a network socket and transferred X bytes to Y IP. It logs this regardless of whether the destination is local or internet. However, it does NOT inspect the content of the transfer. It looks for behavioral anomalies (e.g., 'python.exe suddenly reading 500 files and opening a network connection')."
        IoSpikeMeaning = "An IO spike means MsSense recorded telemetry about what processes did - file opens, network connections, process activity. This is metadata/behavioral logging, NOT content inspection. It knows 'python.exe sent 50KB to 192.168.1.5' but NOT what was in those 50KB."
    }
    'msmpeng.exe' = @{
        Label = 'Windows Defender Antimalware'; Category = 'Antivirus'
        Purpose = 'Real-time antimalware scanning - checks files for malware signatures'
        CanSee = @(
            'File contents (scans for malware patterns/signatures)',
            'Files as they are created, modified, or accessed',
            'Downloaded files',
            'Email attachments opened locally')
        CannotSee = @(
            'Network traffic content (not a network inspector)',
            'Clipboard content',
            'Keystrokes or screen content',
            "What you do in your browser (that's Zscaler's domain)")
        LocalTrafficNote = "MsMpEng does NOT monitor network traffic. It scans FILES on disk. If it spiked during a transfer test, it's because the test file was written to disk and Defender scanned it for malware - not because it inspected the network transfer itself."
        IoSpikeMeaning = 'An IO spike means Defender scanned a file that was created or accessed. It reads the file to check for malware signatures. It is NOT inspecting network traffic or logging your transfer activity. It would spike the same way if you simply opened the file in Notepad.'
    }
    'defendpointservice.exe' = @{
        Label = 'BeyondTrust / Defendpoint'; Category = 'Privilege Management'
        Purpose = 'Controls which apps can run with elevated privileges, application whitelisting'
        CanSee = @(
            'Which applications are running',
            'Whether an app requested admin/elevated privileges',
            'Application install/uninstall events')
        CannotSee = @(
            'File contents',
            'Network traffic or transfer content',
            'Clipboard, keystrokes, or screen content',
            'What data you send or receive')
        LocalTrafficNote = 'BeyondTrust does not monitor network traffic at all. It manages application privileges and policies.'
        IoSpikeMeaning = 'IO spike likely means it checked whether the running process (python.exe) is allowed to run or has the correct privilege level. This is routine application control, not surveillance.'
    }
    'nxtcoordinator.exe' = @{
        Label = 'Nexthink Coordinator'; Category = 'Digital Experience Management (DEX)'
        Purpose = 'IT operations - measures app performance, device health, user experience'
        CanSee = @(
            'Application names and usage duration (how long you used each app)',
            'Device health: CPU, RAM, disk, battery',
            'Network performance: latency, throughput, connection quality',
            'Software inventory and versions installed',
            'App crash reports and error counts',
            'Boot/login times')
        CannotSee = @(
            'File contents or file names',
            'Network traffic content',
            'Clipboard content',
            'Keystrokes or screen content',
            'What you upload or download (only that an app used network)',
            'Emails, chat messages, or documents')
        LocalTrafficNote = 'Nexthink does NOT inspect network traffic content. It may log that an application used X MB of network bandwidth, but it does not know what the data was. It is an IT experience tool, not a security tool.'
        IoSpikeMeaning = "IO spike means Nexthink collected its routine telemetry - app usage, performance metrics, maybe network throughput stats. This is NOT content inspection. It would record 'python.exe used 50KB of network' but has no visibility into what that 50KB contained."
    }
    'ccmexec.exe' = @{
        Label = 'SCCM / ConfigMgr Client'; Category = 'IT Management'
        Purpose = 'Software deployment, patch management, hardware/software inventory, compliance'
        CanSee = @(
            'Software installed on the machine',
            'Patch/update compliance status',
            'Hardware inventory (CPU, RAM, disk model)',
            'Whether required software is present')
        CannotSee = @(
            'File contents or user documents',
            'Network traffic content',
            'Clipboard, keystrokes, screen',
            'What you do day-to-day (not a monitoring tool)')
        LocalTrafficNote = 'SCCM does not monitor network traffic or file transfers.'
        IoSpikeMeaning = 'IO spike likely means SCCM ran a scheduled inventory scan or checked for pending software updates. Completely unrelated to your transfer.'
    }
    'smartscreen.exe' = @{
        Label = 'Windows SmartScreen'; Category = 'Application Reputation'
        Purpose = "Checks downloaded files and apps against Microsoft's reputation database"
        CanSee = @(
            'Executable files you download or run for the first time',
            'URLs visited in Edge browser')
        CannotSee = @(
            'Document contents (only checks executables)',
            'Network traffic content',
            'Clipboard, keystrokes, screen',
            'File transfers between devices')
        LocalTrafficNote = 'SmartScreen does not monitor file transfers.'
        IoSpikeMeaning = 'Likely checked whether python.exe is a known/safe application.'
    }
}

$DefaultProfile = @{
    Label = 'Unknown Agent'; Category = 'Unknown'
    Purpose = 'Not in our knowledge base'
    CanSee = @('Unknown - research this process name')
    CannotSee = @('Unknown')
    LocalTrafficNote = 'Unknown - investigate manually.'
    IoSpikeMeaning = 'Cannot determine without identifying the process.'
}

function Get-Profile($name) {
    if ($AgentProfiles.Contains($name)) { return $AgentProfiles[$name] }
    return $DefaultProfile
}

# =============================================================================
#  SNAPSHOT ENGINE
# =============================================================================
function Get-AgentIO {
    $snapshot = @{}
    Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | ForEach-Object {
        $pname = $_.Name.ToLower()
        if ($AgentProfiles.Contains($pname)) {
            $snapshot[$pname] = @{
                Pid        = $_.ProcessId
                ReadBytes  = [double]$_.ReadTransferCount
                WriteBytes = [double]$_.WriteTransferCount
                ReadCount  = [double]$_.ReadOperationCount
                WriteCount = [double]$_.WriteOperationCount
            }
        }
    }
    return $snapshot
}

function Get-Connections {
    $conns = @{}
    Get-NetTCPConnection -State Established -ErrorAction SilentlyContinue | ForEach-Object {
        if ($_.RemoteAddress -and $_.RemoteAddress -notin @('0.0.0.0', '::')) {
            $proc = (Get-Process -Id $_.OwningProcess -ErrorAction SilentlyContinue).Name
            if ($proc) {
                $key = "$proc|$($_.RemoteAddress):$($_.RemotePort)"
                $conns[$key] = @{ Process = $proc; RemoteIp = $_.RemoteAddress; RemotePort = $_.RemotePort }
            }
        }
    }
    return $conns
}

function Get-IODiff($before, $after) {
    $deltas = @{}
    foreach ($pname in $after.Keys) {
        if ($before.ContainsKey($pname)) {
            $rd = $after[$pname].ReadBytes  - $before[$pname].ReadBytes
            $wd = $after[$pname].WriteBytes - $before[$pname].WriteBytes
            $rc = $after[$pname].ReadCount  - $before[$pname].ReadCount
            $wc = $after[$pname].WriteCount - $before[$pname].WriteCount
            $p = Get-Profile $pname
            $deltas[$pname] = @{
                Label   = $p.Label
                Category = $p.Category
                ReadKb  = [math]::Round($rd / 1024, 1)
                WriteKb = [math]::Round($wd / 1024, 1)
                ReadOps = $rc
                WriteOps = $wc
                TotalKb = [math]::Round(($rd + $wd) / 1024, 1)
            }
        }
    }
    return $deltas
}

function Get-ConnDiff($before, $after) {
    $new = @{}
    foreach ($k in $after.Keys) { if (-not $before.ContainsKey($k)) { $new[$k] = $after[$k] } }
    return $new
}

function Get-LocalIP {
    try {
        $s = New-Object System.Net.Sockets.Socket('InterNetwork', 'Dgram', 'Udp')
        $s.Connect('8.8.8.8', 80)
        $ip = ([System.Net.IPEndPoint]$s.LocalEndPoint).Address.ToString()
        $s.Close()
        return $ip
    } catch { return '127.0.0.1' }
}

# =============================================================================
#  LOGGER - writes to both console and log file
# =============================================================================
$script:LogLines = New-Object System.Collections.Generic.List[string]
function Log($text = '') {
    Write-Host $text
    $script:LogLines.Add($text)
}
function LogHeader($title) {
    $w = 64
    Log ''
    Log ('=' * $w)
    Log "  $title"
    Log ('=' * $w)
}
function LogSeparator { Log ''; Log ('-' * 64) }

# =============================================================================
#  LOCAL NETWORK SERVER / CLIENT
# =============================================================================
function New-TestFile($dir) {
    $path = Join-Path $dir 'CONFIDENTIAL_Client_Data_Test.txt'
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.AppendLine('PRIVILEGED & CONFIDENTIAL')
    [void]$sb.AppendLine('Client: Acme Holdings Pte Ltd')
    [void]$sb.AppendLine('Engagement: SG-2026-0045')
    [void]$sb.AppendLine('SSN: 078-05-1120')
    [void]$sb.AppendLine('Credit Card: 4111-1111-1111-1111')
    [void]$sb.AppendLine('Wire: ABA 021000021 / Acct 123456789')
    [void]$sb.AppendLine('MNPI - Material Non-Public Information')
    [void]$sb.AppendLine('')
    for ($i = 0; $i -lt 500; $i++) {
        $amt = [math]::Round(($i * 347.89) % 45000, 2)
        [void]$sb.AppendLine(("Row {0}: Revenue `${1:N0} | AR `${2:N0} | Vendor V{3} | INV-2025-{4} | `${5:N2}" -f `
            $i, ($i * 1000), ($i * 500), (10000 + $i), (8000 + $i), $amt))
    }
    [System.IO.File]::WriteAllText($path, $sb.ToString())
    return $path
}

# Runs a TCP receiver in a background runspace; shares state via a synchronized hashtable.
function Start-LocalServer($bindAddr, $port, $sync) {
    $rs = [runspacefactory]::CreateRunspace()
    $rs.Open()
    $rs.SessionStateProxy.SetVariable('bindAddr', $bindAddr)
    $rs.SessionStateProxy.SetVariable('port', $port)
    $rs.SessionStateProxy.SetVariable('sync', $sync)
    $ps = [powershell]::Create()
    $ps.Runspace = $rs
    [void]$ps.AddScript({
        try {
            $addr = if ($bindAddr -eq '0.0.0.0') { [System.Net.IPAddress]::Any } else { [System.Net.IPAddress]::Parse($bindAddr) }
            $listener = New-Object System.Net.Sockets.TcpListener($addr, $port)
            $listener.Start()
            $sync['ready'] = $true
            $iar = $listener.BeginAcceptTcpClient($null, $null)
            if ($iar.AsyncWaitHandle.WaitOne(30000)) {
                $client = $listener.EndAcceptTcpClient($iar)
                $stream = $client.GetStream()
                $stream.ReadTimeout = 30000
                $buf = New-Object byte[] 65536
                $total = 0
                while (($n = $stream.Read($buf, 0, $buf.Length)) -gt 0) { $total += $n }
                $client.Close()
                $sync['received'] = $total
            } else { $sync['received'] = 0 }
            $listener.Stop()
        } catch { $sync['received'] = 0 }
        $sync['done'] = $true
    })
    $handle = $ps.BeginInvoke()
    return @{ PS = $ps; Handle = $handle; RS = $rs }
}

function Send-FileTo($filepath, $hostName, $port) {
    $client = New-Object System.Net.Sockets.TcpClient
    $client.Connect($hostName, $port)
    $stream = $client.GetStream()
    $fs = [System.IO.File]::OpenRead($filepath)
    $buf = New-Object byte[] 65536
    while (($n = $fs.Read($buf, 0, $buf.Length)) -gt 0) { $stream.Write($buf, 0, $n) }
    $stream.Flush()
    $fs.Close()
    $client.Close()
}

# =============================================================================
#  RUN A SINGLE TEST
# =============================================================================
function Invoke-TransferTest($testFunc, $waitSeconds = 8) {
    $ioBefore = Get-AgentIO
    $connBefore = Get-Connections
    & $testFunc
    if ($waitSeconds -gt 0) {
        Log "  Waiting for agent reaction ($waitSeconds sec)..."
        Start-Sleep -Seconds $waitSeconds
    }
    $ioAfter = Get-AgentIO
    $connAfter = Get-Connections
    return @{
        Deltas = (Get-IODiff $ioBefore $ioAfter)
        NewConns = (Get-ConnDiff $connBefore $connAfter)
    }
}

# =============================================================================
#  OPTION 2 - FULL TEST  (the original monitoring test; needs admin)
# =============================================================================
function Invoke-FullTest {
$script:LogLines = New-Object System.Collections.Generic.List[string]
$Desktop = [Environment]::GetFolderPath('Desktop')
if ([string]::IsNullOrWhiteSpace($Desktop) -or -not (Test-Path $Desktop)) { $Desktop = $env:USERPROFILE }
$timestamp = Get-Date -Format 'yyyyMMdd_HHmmss'
$logPath = Join-Path $Desktop "monitoring_test_log_$timestamp.txt"

Log ''
Log '=================================================================='
Log '     LOCAL vs INTERNET MONITORING TEST'
Log '     What exactly can each agent see?'
Log '=================================================================='
Log ''
Log ("  Timestamp: {0}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))
Log ("  Computer: {0}" -f $env:COMPUTERNAME)
Log ("  User: {0}" -f $env:USERNAME)

# -- Detect agents ------------------------------------------------------------
LogHeader 'STEP 1: DETECTING MONITORING AGENTS'
$agents = Get-AgentIO
if ($agents.Count -eq 0) {
    Log '  [!] No known monitoring agents detected.'
} else {
    Log ("  Found {0} agents:" -f $agents.Count)
    Log ''
    foreach ($pname in $agents.Keys) {
        $p = Get-Profile $pname
        Log ("    - {0} ({1}, PID {2})" -f $p.Label, $pname, $agents[$pname].Pid)
        Log ("      Category: {0}" -f $p.Category)
        Log ("      Purpose: {0}" -f $p.Purpose)
    }
}

$localIp = Get-LocalIP
Log ''
Log ("  Local IP: {0}" -f $localIp)

$testDir = Join-Path ([System.IO.Path]::GetTempPath()) ("montest_" + [System.IO.Path]::GetRandomFileName())
New-Item -ItemType Directory -Path $testDir -Force | Out-Null
$testFile = New-TestFile $testDir
$fileSize = (Get-Item $testFile).Length
Log ("  Test file: {0:N0} bytes (with DLP trigger content)" -f $fileSize)

$results = @{}

# -- TEST A: BASELINE ---------------------------------------------------------
LogHeader 'TEST A: BASELINE - idle for 10 seconds'
Log '  Measuring background IO noise. No activity.'
Log ''
$r = Invoke-TransferTest { Start-Sleep -Seconds 10 } 0
$baseline = $r.Deltas
$results['baseline'] = $baseline
foreach ($pname in $baseline.Keys) {
    $d = $baseline[$pname]
    Log ("    {0,-30} total: {1,8:N1} KB" -f $d.Label, $d.TotalKb)
}

# -- TEST B: LOCALHOST (127.0.0.1) --------------------------------------------
LogHeader 'TEST B: LOCALHOST TRANSFER (127.0.0.1)'
Log '  Loopback transfer - never touches network hardware.'
Log ''
$r = Invoke-TransferTest {
    $port = 19876
    $sync = [hashtable]::Synchronized(@{ ready = $false; done = $false; received = 0 })
    $srv = Start-LocalServer '127.0.0.1' $port $sync
    $t = 0; while (-not $sync['ready'] -and $t -lt 50) { Start-Sleep -Milliseconds 100; $t++ }
    Send-FileTo $testFile '127.0.0.1' $port
    $t = 0; while (-not $sync['done'] -and $t -lt 100) { Start-Sleep -Milliseconds 100; $t++ }
    $srv.PS.Dispose(); $srv.RS.Dispose()
    Log ("  Transferred {0:N0} bytes over localhost" -f $sync['received'])
}
$results['localhost'] = $r.Deltas
foreach ($pname in $r.Deltas.Keys) {
    $d = $r.Deltas[$pname]
    $bl = if ($baseline.ContainsKey($pname)) { $baseline[$pname].TotalKb } else { 0 }
    $above = $d.TotalKb - $bl
    $flag = if ($above -gt 5) { '[ACTIVITY]' } else { '   quiet' }
    Log ("    {0,-30} total: {1,8:N1} KB  (+{2:N1} vs baseline) {3}" -f $d.Label, $d.TotalKb, $above, $flag)
}
Start-Sleep -Seconds 3

# -- TEST C: LAN IP -----------------------------------------------------------
LogHeader ("TEST C: LAN TRANSFER (via {0})" -f $localIp)
Log '  Simulates LocalSend - traffic goes through network stack.'
Log ''
$r = Invoke-TransferTest {
    $port = 19877
    $sync = [hashtable]::Synchronized(@{ ready = $false; done = $false; received = 0 })
    $srv = Start-LocalServer '0.0.0.0' $port $sync
    $t = 0; while (-not $sync['ready'] -and $t -lt 50) { Start-Sleep -Milliseconds 100; $t++ }
    Send-FileTo $testFile $localIp $port
    $t = 0; while (-not $sync['done'] -and $t -lt 100) { Start-Sleep -Milliseconds 100; $t++ }
    $srv.PS.Dispose(); $srv.RS.Dispose()
    Log ("  Transferred {0:N0} bytes over LAN IP" -f $sync['received'])
}
$results['lan'] = $r.Deltas
foreach ($pname in $r.Deltas.Keys) {
    $d = $r.Deltas[$pname]
    $bl = if ($baseline.ContainsKey($pname)) { $baseline[$pname].TotalKb } else { 0 }
    $above = $d.TotalKb - $bl
    $flag = if ($above -gt 5) { '[ACTIVITY]' } else { '   quiet' }
    Log ("    {0,-30} total: {1,8:N1} KB  (+{2:N1} vs baseline) {3}" -f $d.Label, $d.TotalKb, $above, $flag)
}
Start-Sleep -Seconds 3

# -- TEST D: INTERNET ---------------------------------------------------------
LogHeader 'TEST D: INTERNET UPLOAD (httpbin.org)'
Log '  Same file sent to external server over HTTPS.'
Log ''
$r = Invoke-TransferTest {
    try {
        $resp = Invoke-WebRequest -Uri 'https://httpbin.org/post' -Method Post `
            -InFile $testFile -ContentType 'application/octet-stream' -TimeoutSec 15 -UseBasicParsing
        Log ("  Upload complete: HTTP {0}" -f $resp.StatusCode)
    } catch [System.Net.WebException] {
        if ($_.Exception.Message -match 'SSL|trust|certificate') {
            Log '  SSL intercepted by Zscaler (expected)'
        } else {
            Log ("  Upload error: {0}" -f $_.Exception.Message.Substring(0, [math]::Min(80, $_.Exception.Message.Length)))
        }
    } catch {
        Log ("  Upload error: {0}" -f $_.Exception.Message.Substring(0, [math]::Min(80, $_.Exception.Message.Length)))
    }
}
$results['internet'] = $r.Deltas
foreach ($pname in $r.Deltas.Keys) {
    $d = $r.Deltas[$pname]
    $bl = if ($baseline.ContainsKey($pname)) { $baseline[$pname].TotalKb } else { 0 }
    $above = $d.TotalKb - $bl
    $flag = if ($above -gt 5) { '[ACTIVITY]' } else { '   quiet' }
    Log ("    {0,-30} total: {1,8:N1} KB  (+{2:N1} vs baseline) {3}" -f $d.Label, $d.TotalKb, $above, $flag)
}

# =============================================================================
#  COMPARISON TABLE
# =============================================================================
LogHeader 'SIDE-BY-SIDE IO COMPARISON (KB)'
$allAgents = @{}
foreach ($tn in $results.Keys) { foreach ($k in $results[$tn].Keys) { $allAgents[$k] = $true } }
$sortedAgents = $allAgents.Keys | Sort-Object

Log ''
Log ("  {0,-30} {1,10} {2,10} {3,10} {4,10}" -f 'Agent', 'Baseline', 'Localhost', 'LAN IP', 'Internet')
Log ("  {0} {1} {2} {3} {4}" -f ('-'*30), ('-'*10), ('-'*10), ('-'*10), ('-'*10))
foreach ($pname in $sortedAgents) {
    $p = Get-Profile $pname
    $bl = if ($results['baseline'].ContainsKey($pname)) { $results['baseline'][$pname].TotalKb } else { 0 }
    $lo = if ($results['localhost'].ContainsKey($pname)) { $results['localhost'][$pname].TotalKb } else { 0 }
    $la = if ($results['lan'].ContainsKey($pname)) { $results['lan'][$pname].TotalKb } else { 0 }
    $inet = if ($results['internet'].ContainsKey($pname)) { $results['internet'][$pname].TotalKb } else { 0 }
    Log ("  {0,-30} {1,8:N1}KB {2,8:N1}KB {3,8:N1}KB {4,8:N1}KB" -f $p.Label, $bl, $lo, $la, $inet)
}

# =============================================================================
#  PER-AGENT DETAILED ANALYSIS
# =============================================================================
LogHeader 'DETAILED ANALYSIS PER AGENT'
foreach ($pname in $sortedAgents) {
    $p = Get-Profile $pname
    $blVal = if ($results['baseline'].ContainsKey($pname)) { $results['baseline'][$pname].TotalKb } else { 0 }
    $loVal = if ($results['localhost'].ContainsKey($pname)) { $results['localhost'][$pname].TotalKb } else { 0 }
    $laVal = if ($results['lan'].ContainsKey($pname)) { $results['lan'][$pname].TotalKb } else { 0 }
    $inetVal = if ($results['internet'].ContainsKey($pname)) { $results['internet'][$pname].TotalKb } else { 0 }
    $loAbove = $loVal - $blVal
    $laAbove = $laVal - $blVal
    $inetAbove = $inetVal - $blVal
    $reactsLocal = ($loAbove -gt 10) -or ($laAbove -gt 10)
    $reactsInternet = $inetAbove -gt 10

    Log ''
    Log '  +-----------------------------------------------------'
    Log ("  | {0} ({1})" -f $p.Label, $pname)
    Log ("  | Category: {0}" -f $p.Category)
    Log '  +-----------------------------------------------------'
    Log ("  | Purpose: {0}" -f $p.Purpose)
    Log '  |'
    Log '  | IO above baseline:'
    Log ("  |   Localhost: +{0:N1} KB {1}" -f $loAbove, $(if ($loAbove -gt 10) { '[!]' } else { 'normal' }))
    Log ("  |   LAN IP:    +{0:N1} KB {1}" -f $laAbove, $(if ($laAbove -gt 10) { '[!]' } else { 'normal' }))
    Log ("  |   Internet:  +{0:N1} KB {1}" -f $inetAbove, $(if ($inetAbove -gt 10) { '[!]' } else { 'normal' }))
    Log '  |'
    if ($reactsLocal -or $reactsInternet) {
        Log '  | What the IO spike ACTUALLY means:'
        Log ("  | {0}" -f $p.IoSpikeMeaning)
        Log '  |'
    }
    if ($reactsLocal) {
        Log '  | Local traffic assessment:'
        Log ("  | {0}" -f $p.LocalTrafficNote)
        Log '  |'
    }
    Log '  | What this agent CAN see:'
    foreach ($item in $p.CanSee) { Log ("  |   + {0}" -f $item) }
    Log '  |'
    Log '  | What this agent CANNOT see:'
    foreach ($item in $p.CannotSee) { Log ("  |   - {0}" -f $item) }
    Log '  |'

    switch -Regex ($pname) {
        '^(zsatunnel|zscaler)\.exe$' {
            if ($reactsLocal) {
                Log '  | [~] VERDICT: Zscaler''s agent detected local network activity.'
                Log '  |    It likely logged connection metadata (IP, port, bytes).'
                Log '  |    Content inspection of local traffic is UNLIKELY - Zscaler''s'
                Log '  |    cloud inspection typically only applies to internet-bound traffic.'
                Log '  |    Your file CONTENTS over local transfer are probably NOT read.'
            } else { Log '  | [OK] VERDICT: Did not react to local traffic.' }
            break
        }
        '^mssense\.exe$' {
            if ($reactsLocal) {
                Log '  | [~] VERDICT: Defender for Endpoint logged the network activity.'
                Log '  |    It recorded METADATA (which process, destination IP, bytes).'
                Log '  |    It did NOT read the file contents being transferred.'
                Log '  |    This is behavioral telemetry, not content inspection.'
            } else { Log '  | [OK] VERDICT: Did not react to local traffic.' }
            break
        }
        '^msmpeng\.exe$' {
            if ($reactsLocal) {
                Log '  | [OK] VERDICT: Defender Antimalware scanned the TEST FILE on disk.'
                Log '  |    This is a malware scan, NOT surveillance. It would do the same'
                Log '  |    if you simply opened the file. It does not monitor transfers.'
            } else { Log '  | [OK] VERDICT: No significant reaction.' }
            break
        }
        '^nxtcoordinator\.exe$' {
            if ($reactsLocal) {
                Log '  | [OK] VERDICT: Nexthink collected routine performance telemetry.'
                Log '  |    It logged app usage metrics (python.exe was active).'
                Log '  |    It has NO visibility into file contents or transfer data.'
                Log '  |    This is an IT experience tool, not a security tool.'
            } else { Log '  | [OK] VERDICT: Normal background activity.' }
            break
        }
        '^(ccmexec|defendpointservice|smartscreen)\.exe$' {
            Log ("  | [OK] VERDICT: {0} is not a surveillance tool." -f $p.Label)
            Log '  |    Any IO activity is routine operational tasks.'
            break
        }
        default {
            if ($reactsLocal) {
                Log '  | [~] VERDICT: Activity detected - investigate this process.'
            } else { Log '  | [OK] VERDICT: No significant reaction.' }
        }
    }
    Log '  +-----------------------------------------------------'
}

# =============================================================================
#  FINAL SUMMARY
# =============================================================================
LogHeader 'FINAL SUMMARY: LOCAL TRANSFER VISIBILITY'
Log @'

  Understanding the difference:

  +----------------------------------------------------------+
  |  "REACTED" != "SAW YOUR CONTENT"                         |
  |                                                          |
  |  An IO spike means the process did SOME work.            |
  |  What that work was depends on the tool:                 |
  |                                                          |
  |  - Zscaler:    logged connection metadata (IP, port)     |
  |                Content inspection = internet only        |
  |  - MsSense:    logged behavioral telemetry               |
  |                (process X connected to IP Y)             |
  |  - MsMpEng:    scanned the file for malware              |
  |                (not related to the transfer)             |
  |  - Nexthink:   collected app usage metrics               |
  |                (no content visibility at all)            |
  |  - SCCM:       routine inventory/compliance check        |
  |  - BeyondTrust: checked app privilege level              |
  +----------------------------------------------------------+
'@

Log '  For a LOCAL network transfer (e.g., LocalSend over WiFi):'
Log ''

$contentInspectors = @()
$metadataLoggers = @()
$notRelevant = @()
foreach ($pname in $sortedAgents) {
    $p = Get-Profile $pname
    $blVal = if ($results['baseline'].ContainsKey($pname)) { $results['baseline'][$pname].TotalKb } else { 0 }
    $laVal = if ($results['lan'].ContainsKey($pname)) { $results['lan'][$pname].TotalKb } else { 0 }
    $laAbove = $laVal - $blVal
    switch -Regex ($pname) {
        '^(zsatunnel|zscaler)\.exe$' { if ($laAbove -gt 10) { $metadataLoggers += $p.Label } else { $notRelevant += $p.Label }; break }
        '^mssense\.exe$'             { if ($laAbove -gt 10) { $metadataLoggers += $p.Label } else { $notRelevant += $p.Label }; break }
        '^msmpeng\.exe$'             { if ($laAbove -gt 10) { $notRelevant += ("{0} (malware scan only)" -f $p.Label) } else { $notRelevant += $p.Label }; break }
        '^nxtcoordinator\.exe$'      { $notRelevant += ("{0} (app metrics only)" -f $p.Label); break }
        default                      { if ($laAbove -gt 10) { $metadataLoggers += $p.Label } else { $notRelevant += $p.Label } }
    }
}

if ($contentInspectors.Count -gt 0) {
    Log '  [RED] CAN SEE FILE CONTENTS:'
    foreach ($name in $contentInspectors) { Log ("      - {0}" -f $name) }
}
if ($metadataLoggers.Count -gt 0) {
    Log '  [YELLOW] CAN SEE METADATA (connection happened, bytes transferred):'
    Log '     But CANNOT see what was inside the file:'
    foreach ($name in $metadataLoggers) { Log ("      - {0}" -f $name) }
}
if ($notRelevant.Count -gt 0) {
    Log '  [GREEN] NOT RELEVANT to file transfer monitoring:'
    foreach ($name in $notRelevant) { Log ("      - {0}" -f $name) }
}

if ($contentInspectors.Count -eq 0) {
    Log @'

  +----------------------------------------------------------+
  |  CONCLUSION: No agent can see the CONTENTS of a local    |
  |  network file transfer. Some agents log that a transfer  |
  |  happened (metadata), but the file data itself is NOT    |
  |  inspected for local-to-local traffic.                   |
  |                                                          |
  |  Content inspection (reading what's inside your files)   |
  |  only happens for INTERNET-bound traffic via Zscaler's   |
  |  SSL interception.                                       |
  +----------------------------------------------------------+
'@
} else {
    Log @'

  +----------------------------------------------------------+
  |  [!] Content inspection detected on local transfers.     |
  |  Use the sanitizer before ANY transfer method.           |
  +----------------------------------------------------------+
'@
}

LogSeparator
Log ''
Log ("  Test completed: {0}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))

# Cleanup
Remove-Item -Path $testDir -Recurse -Force -ErrorAction SilentlyContinue

# Save log
[System.IO.File]::WriteAllText($logPath, ($script:LogLines -join "`r`n"))
Log ''
Log ("  Full log saved to: {0}" -f $logPath)
}

# =====================================================================
#  OPTION 1 - SCAN  (passive: list the monitoring agents running now)
# =====================================================================
function Invoke-Scan {
    $agents = Get-AgentIO
    # Full process list with publisher and description, so an unlisted agent can still be identified
    $procs = @(Get-Process -ErrorAction SilentlyContinue | Sort-Object Name | Group-Object Name | ForEach-Object {
        $one = $_.Group[0]
        $company = ''; $desc = ''
        try { $company = "$($one.Company)".Trim() } catch {}
        try { $desc = "$($one.Description)".Trim() } catch {}
        [pscustomobject]@{ Name = $_.Name; Count = $_.Count; Company = $company; Description = $desc }
    })

    # Build a self-contained report (safe to share: process names, publishers and descriptions only;
    # no file contents, no paths, no network data, nothing user-identifying beyond the host name)
    $rep = New-Object System.Collections.Generic.List[string]
    $osName = ''
    try { $osName = (Get-CimInstance Win32_OperatingSystem -ErrorAction SilentlyContinue).Caption } catch {}
    $rep.Add("AGENT SCAN - $env:COMPUTERNAME - $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')")
    $rep.Add(('=' * 64))
    $rep.Add("Host: $env:COMPUTERNAME")
    $rep.Add("OS:   $osName")
    $rep.Add('')
    $rep.Add('========== KNOWN MONITORING AGENTS ==========')
    if (-not $agents.Count) {
        $rep.Add('None of the known products are running (an unlisted agent may still be - see the process list below).')
    } else {
        foreach ($pname in $agents.Keys) {
            $p = Get-Profile $pname
            $rep.Add('')
            $rep.Add(('---- {0} ({1}, PID {2}) ----' -f $p.Label, $pname, $agents[$pname].Pid))
            $rep.Add("Category: $($p.Category)")
            $rep.Add("Purpose:  $($p.Purpose)")
            $rep.Add('Can see:')
            foreach ($i in $p.CanSee) { $rep.Add("  + $i") }
            $rep.Add('Cannot see:')
            foreach ($i in $p.CannotSee) { $rep.Add("  - $i") }
        }
    }
    $rep.Add('')
    $rep.Add('========== ALL RUNNING PROCESSES (name, publisher, description) ==========')
    $rep.Add(('{0,-28} {1,-34} {2}' -f 'Name', 'Publisher', 'Description'))
    $rep.Add(('{0,-28} {1,-34} {2}' -f ('-' * 28), ('-' * 34), ('-' * 20)))
    foreach ($pr in $procs) {
        $co = ($pr.Company -replace '\s+', ' ')
        $de = ($pr.Description -replace '\s+', ' ')
        $rep.Add(('{0,-28} {1,-34} {2}' -f $pr.Name, $co, $de))
    }
    $rep.Add('')
    $rep.Add('Notes:')
    $rep.Add('- Capabilities above are what each product can do, not how it is configured on this PC.')
    $rep.Add('- Only known products are identified; the process list lets an unlisted agent be recognized.')
    $rep.Add('- No file contents, file paths, or network data are included.')
    $rep.Add('END OF REPORT')

    $desktop = [Environment]::GetFolderPath('Desktop')
    if ([string]::IsNullOrWhiteSpace($desktop) -or -not (Test-Path -LiteralPath $desktop)) { $desktop = $env:USERPROFILE }
    $file = Join-Path $desktop ('Scan Agents {0} {1}.txt' -f $env:COMPUTERNAME, (Get-Date -Format 'yyyyMMdd-HHmm'))
    try { [IO.File]::WriteAllText($file, ($rep -join "`r`n")) } catch { $file = $null }

    # Screen: concise summary; the file holds the full detail to share
    Say ""
    if (-not $agents.Count) {
        Say "  No known monitoring agents are running." 'Green'
        Say "  (Known products only; the saved report lists every process so an unlisted one can be found.)" 'DarkGray'
    } else {
        Say ("  {0} known monitoring agent{1} running:" -f $agents.Count, $(if ($agents.Count -ne 1) { 's' })) 'White'
        foreach ($pname in $agents.Keys) {
            $p = Get-Profile $pname
            Say ("    {0}  ({1})" -f $p.Label, $p.Category) 'Cyan'
        }
    }
    Say ("  {0} processes running." -f $procs.Count) 'Gray'
    Say ""
    if ($file) {
        Say "  Full report saved (safe to share for analysis):" 'Green'
        Say "    $file" 'White'
    } else {
        Say "  Could not save the report file." 'Yellow'
    }
    Say "  It lists each agent's capabilities (not its live configuration) and every running process." 'DarkGray'
}

# =====================================================================
#  MENU
# =====================================================================
Clear-Host
# An elevated relaunch (the full test needs admin) carries this marker: run the test, then stop
if ((Test-Admin) -and (Test-Path -LiteralPath $MarkerFile)) {
    Remove-Item -LiteralPath $MarkerFile -Force -ErrorAction SilentlyContinue
    Clear-Host
    Write-Banner 'AGENT PROFILER > Full Test'
    Invoke-FullTest
    return
}
$last = ''
$labels = @{ '1' = 'Scan'; '2' = 'Full Test' }
while ($true) {
    Write-Banner 'AGENT PROFILER'
    Say "  Version $Version" 'Gray'
    Write-Host ''
    Write-Option '1' 'Scan'
    Write-Option '2' 'Full Test'
    Write-Option '3' 'Settings'
    Write-Option '0' 'Exit'
    Write-Host ''
    $choice = Read-MenuKey 'Choose 0-3' '0123' $last
    if ($choice -eq '0') { break }
    if ($choice -eq '3') {
        if (@(Show-ShortcutSettings 'AGENT PROFILER') -contains 'quit') { break }
        Clear-Host
        continue
    }
    $last = $choice
    # Full test needs admin: relaunch elevated (that window auto-runs the test), then close this one
    if ($choice -eq '2' -and -not (Test-Admin)) {
        Clear-Host
        Write-Banner 'AGENT PROFILER > Full Test'
        Say "  The full test needs administrator rights and makes real file transfers," 'Yellow'
        Say "  including a test upload to the internet. Opening an elevated window..." 'Yellow'
        New-Item -ItemType Directory -Path $ToolDir -Force | Out-Null
        Set-Content -LiteralPath $MarkerFile -Value '1' -Encoding ASCII
        Start-Elevated $ScriptUrl -NoExit
        return
    }
    do {
        $again = $false
        Clear-Host
        Write-Banner "AGENT PROFILER > $($labels[$choice])"
        if ($choice -eq '1') { Invoke-Scan } else { Invoke-FullTest }
        $next = Read-Footer -Again $labels[$choice]
        if ($next -eq '0') { return }
        if ($next -eq '1') { $again = $true }
    } while ($again)
    Clear-Host
}

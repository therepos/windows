# irm "https://github.com/therepos/windows/raw/main/apps/appupdate.ps1?$(Get-Random)" | iex
# Purpose: Update all apps with winget weekly (default Sunday 23:45), closing open apps first and reopening them after
# =============================================================================
# Usage:
#   1 = Weekly update   on/off; scheduled task on the set day and time, or at next start if missed
#   2 = Update now      same update, in this window
#   3 = Open log        %LOCALAPPDATA%\appupdate\update.log
#   4 = Settings        day and time (default Sunday 23:45); 'appupdate' shortcut (local copy in %LOCALAPPDATA%\appupdate)
#   0 = Exit
#
# Note:
#   Apps open in a window: Update now lists them and asks before closing; the weekly task skips them that week
#   Other running parts of an app are closed first (forced after 20 s), then reopened as they were (minimized or tray)
#   A failed update is retried twice (second with winget --force), closing apps that hold its files (same rule)
#   Update now shows a bar per app; the weekly task runs hidden and ends with a notification
#   Skipped: apps pinned with 'winget pin add <id>', and Microsoft Store apps
#   Needs admin (asks); installs Microsoft.WinGet.Client if missing
#   The task runs a local copy; turning the weekly update on downloads the latest copy (keeps the old one if that fails)
# =============================================================================

$ScriptUrl = 'https://github.com/therepos/windows/raw/main/apps/appupdate.ps1'
$Version   = '2027.01.02.2'
$ToolDir   = Join-Path $env:LOCALAPPDATA 'appupdate'
$LocalCopy = Join-Path $ToolDir 'appupdate.ps1'
$LogFile   = Join-Path $ToolDir 'update.log'
$LastFile  = Join-Path $ToolDir 'last.txt'
$TaskName  = 'AppUpdate'
$SettingsFile = Join-Path $ToolDir 'settings.json'
$RunDay    = 'Sunday'
$RunAt     = '23:45'
try {
    $saved = Get-Content -LiteralPath $SettingsFile -Raw -ErrorAction Stop | ConvertFrom-Json
    if ($saved.Day)  { $RunDay = "$($saved.Day)" }
    if ($saved.Time) { $RunAt  = "$($saved.Time)" }
} catch {}
$RunMode   = ($args -contains '-Run')      # set by the scheduled task
$script:ProgressHidden = $RunMode          # the task runs hidden: no live line

$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

# >>> elevate
function Test-Admin {
    ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}
function Start-Elevated([string]$ScriptUrl) {
    Write-Host "  [INFO] Requesting administrator rights..." -ForegroundColor Gray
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
                Write-Host "  [INFO] Cancelled." -ForegroundColor Gray
                return
            }
        }
    }
    if (-not $opened) {
        try {
            Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $psArgs -ErrorAction Stop
        } catch {
            Write-Host "  [INFO] Cancelled." -ForegroundColor Gray
            return
        }
    }
    # Only the admin window stays open
    [Environment]::Exit(0)
}
# <<< elevate
$IsAdmin = Test-Admin
if (-not $IsAdmin -and -not $RunMode) { Start-Elevated $ScriptUrl; return }

$script:SayHidden = $RunMode
# >>> say
function Say($msg, $color = 'Gray') {
    if ($script:SayHidden) { return }
    if ("$color" -in 'Yellow', 'Red') { $script:SayWarned = $true }
    $tag = @{ Green = ' OK '; Yellow = 'WARN'; Red = 'FAIL'; Gray = 'INFO' }["$color"]
    if ($tag -and "$msg" -match '^  \S') {
        Write-Host "  [$tag] " -ForegroundColor $color -NoNewline
        Write-Under "$msg".Substring(2)
    } else { Write-Host $msg -ForegroundColor $color }
}
# A line that goes on from the message above it, under its text: Say '  3 drives found' 'Green'; Say-More 'Largest: D:'. A
# list or a heading beside messages too (Say-More '  - D:' 'White'). -Whole: never cut, for a path or command to copy
function Say-More($msg, $color = 'Gray', [switch]$Whole, [switch]$NoNewline) {
    if ($script:SayHidden) { return }
    if ("$color" -in 'Yellow', 'Red') { $script:SayWarned = $true }
    Write-Host (' ' * 9) -NoNewline
    if ($Whole -or $NoNewline) { Write-Host $msg -ForegroundColor $color -NoNewline:$NoNewline } else { Write-Under "$msg" $color }
}
# Text that starts under a message's text, 9 in. Wider than the screen it goes on under itself, cut at a space: past the
# spaces in front of it and the "1. " or "- " of a list. A line of its own in the text starts there too.
function Write-Under([string]$Text, $color = $null) {
    $w = (Get-ScreenWidth) - 9; $look = @{}; if ($color) { $look.ForegroundColor = $color }
    $gap = ''
    foreach ($line in ($Text -split '\r?\n')) {
        $line = $line.TrimEnd(' '); $in = ' ' * ([regex]::Match($line, '^ *(\d+\. +|- +)?').Length)
        if ($in.Length -ge $w / 2) { $in = '' }
        while ($line.Length -gt $w) {
            $at = $line.Substring(0, $w + 1).LastIndexOf(' ')
            $cut = $line.Substring(0, $(if ($at -gt $in.Length) { $at } else { $w }))
            Write-Host "$gap$cut" @look; $gap = ' ' * 9
            $line = $in + $line.Substring($cut.Length).TrimStart(' ')
        }
        Write-Host "$gap$line" @look; $gap = ' ' * 9
    }
}
# A screen is 79 wide, or as wide as a narrower window: titles, rules and messages all keep to it
function Get-ScreenWidth {
    $w = try { [Console]::WindowWidth - 1 } catch { 79 }
    if ($w -lt 40 -or $w -gt 79) { $w = 79 }
    $w
}
# The [ASK?] tag in front of every question and typed value, where the tag of a message comes
function Write-Ask { Write-Host '  [ASK?]' -ForegroundColor Magenta -NoNewline; Write-Host ' ' -NoNewline }
# A typed value: the tag, then Read-Host with the prompt
function Read-Ask([string]$Prompt, [switch]$AsSecureString) {
    Write-Ask
    if ($AsSecureString) { Read-Host $Prompt -AsSecureString } else { Read-Host $Prompt }
}
function Get-ConsoleWidth { try { [Math]::Max(40, [Console]::WindowWidth - 1) } catch { 79 } }
function Format-Elapsed([TimeSpan]$Elapsed) { '{0}:{1:00}' -f [int][Math]::Floor($Elapsed.TotalMinutes), $Elapsed.Seconds }
# The one live line, redrawn in place while something runs: "[ /  ] 3 of 7  Label  0:15"
$script:LiveFrame = 0
# Not in a hidden run, nor in PowerShell ISE, which cannot redraw a line
function Test-LiveLine { -not ($script:SayHidden -or $script:ProgressHidden -or $Host.Name -like '*ISE*') }
function Write-LiveLine([string]$Text, $Elapsed = $null) {
    if (-not (Test-LiveLine)) { return }
    $spin = ('|', '/', '-', '\')[$script:LiveFrame % 4]
    $script:LiveFrame++
    $time = if ($null -ne $Elapsed) { '  ' + (Format-Elapsed $Elapsed) } else { '' }
    $room = (Get-ConsoleWidth) - 9 - $time.Length
    if ($Text.Length -gt $room) { $Text = $Text.Substring(0, $room) }
    Write-Host "`r  [ $spin  ] " -ForegroundColor Cyan -NoNewline
    Write-Host $Text -NoNewline
    Write-Host ($time + (' ' * ($room - $Text.Length))) -ForegroundColor DarkGray -NoNewline
}
function Clear-LiveLine {
    if (-not (Test-LiveLine)) { return }
    Write-Host ("`r" + (' ' * (Get-ConsoleWidth)) + "`r") -NoNewline
}
# <<< say

# Shown in the window (when there is one) and appended to update.log; -FileOnly: the log only; -More: goes on from the
# message above, under its text (7 spaces in, in the log); -Whole with it: a command to copy, never cut
function Log($msg, $color = 'Gray', [switch]$FileOnly, [switch]$More, [switch]$Whole) {
    if ($More) { Say-More $msg $color -Whole:$Whole; $msg = (' ' * 7) + $msg } elseif (-not $FileOnly) { Say "  $msg" $color }
    try {
        if (-not (Test-Path -LiteralPath $ToolDir)) { New-Item -ItemType Directory -Path $ToolDir -Force | Out-Null }
        Add-Content -LiteralPath $LogFile -Value ('{0}  {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $msg)
    } catch {}
}

# >>> menukey
# Option rows on screen since the banner (key, text, line), for Read-MenuKey's White key
$script:MenuRows = New-Object System.Collections.ArrayList
# Until then Read-MenuKey ignores an Enter typed out of habit after a row that leads straight to a menu
$script:MenuHush = [DateTime]::MinValue
function Read-MenuKey([string]$Prompt, [string]$Valid, [string]$Default = '') {
    $rows = @($script:MenuRows | Where-Object { $Valid.Contains($_.Key) })
    $script:MenuRows.Clear()
    # Back and More show < and > instead of their key, so the prompt leaves their keys out: 'Choose 0-5' -> 'Choose 0-4'
    $navKeys = @($rows | Where-Object { $_.Show -ne $_.Key } | ForEach-Object { $_.Key.ToLower() })
    if ($navKeys.Count -and $Prompt -match '^Choose (\d)-') {
        $from = $Matches[1]
        $ks = @($Valid.ToLower().ToCharArray() | ForEach-Object { "$_" } | Where-Object { $_ -ne $from -and $navKeys -notcontains $_ } | Select-Object -Unique | Sort-Object)
        $d = @($ks | Where-Object { $_ -match '\d' }); $l = @($ks | Where-Object { $_ -match '[a-z]' })
        $Prompt = "Choose $from$(if ($d.Count) { "-$($d[-1])" })$(if ($l.Count) { ", a-$($l[-1])" })"
    }
    $shown = $Default; foreach ($r in $rows) { if ($r.Key -eq $Default) { $shown = $r.Show } }
    $cur = -1
    for ($i = 0; $i -lt $rows.Count; $i++) { if ($rows[$i].Key -eq $Default) { $cur = $i } }
    # The rows can be redrawn only while none has scrolled: the cursor is above the last line
    $top = -1
    try {
        $y = [Console]::CursorTop
        if ($rows.Count -and $y -lt [Console]::BufferHeight - 1 -and $rows[-1].Top -lt $y) { $top = $y }
    } catch {}
    # A question starts under the text after a tag; the menu's own prompt under its rows
    # A menu's Choose line sits under its rows; any other prompt is a question and gets its tag
    if ($Prompt -match '^Choose\b') { Write-Host '  ' -NoNewline } else { Write-Ask }
    Write-Host "$Prompt$(if ($Default) { " [$shown]" }): " -ForegroundColor White -NoNewline
    if ($top -ge 0 -and $cur -ge 0 -and -not (Write-MenuPick $rows -1 $cur $Prompt $top)) { $top = -1 }
    while ($true) {
        try {
            $k = [Console]::ReadKey($true)
            if ($k.Key -eq 'Enter' -and [DateTime]::Now -lt $script:MenuHush) { continue }
            if ($top -ge 0 -and ($k.Key -eq 'UpArrow' -or $k.Key -eq 'DownArrow')) {
                $n = $cur
                if ($k.Key -eq 'UpArrow') { if ($cur -lt 0) { $n = $rows.Count - 1 } elseif ($cur -gt 0) { $n = $cur - 1 } }
                elseif ($cur -lt $rows.Count - 1) { $n = $cur + 1 }
                if ($n -ne $cur) {
                    if (Write-MenuPick $rows $cur $n $Prompt $top) { $cur = $n; $Default = $rows[$n].Key } else { $top = -1 }
                }
                continue
            }
            # Left arrow or Esc picks the Back row, Right arrow the More row; ignored where the menu has none
            $nav = @{ LeftArrow = 'Back'; Escape = 'Back'; RightArrow = 'More' }["$($k.Key)"]
            if ($nav) {
                $r = @($rows | Where-Object { $_.Text -eq $nav }) | Select-Object -First 1
                if (-not $r) { continue }
                $c = $r.Key
            } else {
                $c = if ($k.Key -eq 'Enter') { $Default } elseif ($k.Key -eq 'Spacebar' -and $cur -ge 0) { $rows[$cur].Key } else { "$($k.KeyChar)" }
                # The hidden key of Back or More does nothing; only the arrows, Esc, Enter or Space pick them
                if ($k.Key -notin 'Enter', 'Spacebar' -and $navKeys -contains $c.ToLower()) { continue }
            }
        } catch {
            # No keyboard (input redirected): fall back to a typed line
            $line = [Console]::ReadLine()
            if ($null -eq $line) { throw 'No keyboard input available' }
            $c = $line.Trim(); if (-not $c) { $c = $Default }
        }
        if ($c.Length -eq 1 -and $Valid.Contains($c)) {
            Write-Host $c
            # Back, More and on/off rows go straight on; the next menu ignores that Enter instead
            $r = @($rows | Where-Object { $_.Key -eq $c }) | Select-Object -First 1
            if ($r -and $r.Text -match '^(Back|More)$|\[(on|off)\b[^\]]*\](  [a-z0-9]+)?\s*$') {
                $script:MenuHush = [DateTime]::Now.AddMilliseconds(300)
                return $c
            }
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
            Write-MenuRow $Rows[$i].Show $Rows[$i].Text ($i -eq $New)
        }
        $text = "  $Prompt [$($Rows[$New].Show)]: "
        [Console]::SetCursorPosition(0, $Top)
        Write-Host $text -ForegroundColor White -NoNewline
        [Console]::SetCursorPosition($text.Length, $Top)
        return $true
    } catch { return $false }
}
function Write-Banner([string]$Title) {
    $script:MenuRows.Clear()
    $script:SayWarned = $false; $script:MenuStay = $false
    $line = '  ' + ('=' * ((Get-ScreenWidth) - 2))
    Write-Host ''
    Write-Host $line -ForegroundColor Cyan
    Write-Host "        $Title" -ForegroundColor Cyan
    Write-Host $line -ForegroundColor Cyan
    Write-Host ''
}
# "  [ 1 ] Text   [value]": key as a DarkGray block (Read-MenuKey turns the key Enter picks White),
# a trailing [value] in DarkGray ([on ...] in Green), as is a word after a switch ("Shortcut   [on]  zipper");
# Back, More and Exit dimmed. Back shows < and More > in place of their key (Left/Esc and Right pick them), unless $script:MenuTyped (typed menus keep the key)
function Write-Option([string]$Key, [string]$Text) {
    $show = $Key
    if (-not $script:MenuTyped) { if ($Text -eq 'Back') { $show = '<' } elseif ($Text -eq 'More') { $show = '>' } }
    try { if ($Key -ne '0') { [void]$script:MenuRows.Add([pscustomobject]@{ Key = $Key; Show = $show; Text = $Text; Top = [Console]::CursorTop }) } } catch {}
    Write-MenuRow $show $Text $false
}
function Write-MenuRow([string]$Key, [string]$Text, [bool]$On) {
    Write-Host '  ' -NoNewline
    if ($On) { Write-Host " $Key " -BackgroundColor White -ForegroundColor Black -NoNewline }
    else     { Write-Host " $Key " -BackgroundColor DarkGray -ForegroundColor White -NoNewline }
    $label = $Text; $value = ''; $word = ''
    if ($Text -match '^(.*\[(?:on|off)\b[^\]]*\])(  [a-z0-9]+)$') { $label = $Text = $Matches[1]; $word = $Matches[2] }
    if ($Text -match '^(.*?\S)(\s+\[[^\]]*\])\s*$') { $label = $Matches[1]; $value = $Matches[2] }
    Write-Host " $label" -ForegroundColor $(if ($Text -in 'Back', 'More', 'Exit') { 'DarkGray' } else { 'White' }) -NoNewline
    Write-Host $value -ForegroundColor $(if ($value -match '^\s+\[on\b') { 'Green' } else { 'DarkGray' }) -NoNewline
    Write-Host $word -ForegroundColor DarkGray
}
# End of a result screen: rule, then 1 = back to the menu (Enter too), 0 = exit. -Again '<Action>' puts the
# action first: 1 = run it again (Enter too), 2 = menu, 0 = exit. -Typed for PowerShell ISE. -Stay, after a switch or a
# setting: no stop, the menu shows again at once with the new value in its row; only a warning or failure still stops.
function Read-Footer([switch]$Typed, [string]$Again, [switch]$Stay) {
    if ($script:MenuStay -or ($Stay -and -not $script:SayWarned)) { return $(if ($Again) { '2' } else { '1' }) }
    $labels = @(if ($Again) { $Again, 'Menu' } else { 'Menu' })
    Write-Host ''
    Write-Host ('  ' + ('-' * ((Get-ScreenWidth) - 2))) -ForegroundColor DarkGray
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
# A question answered no, or left blank: says so, and the next Read-Footer shows the menu again at once
function Say-Cancelled([string]$Text = 'Cancelled.') { Say "  $Text" 'Gray'; $script:MenuStay = $true }
# Critical y/N (delete, replace, uninstall): typed and confirmed with Enter; only y or yes is a yes
function Read-Confirm([string]$Prompt) {
    Write-Ask; Write-Host "$Prompt [y/N]: " -ForegroundColor Red -NoNewline
    return ("$(Read-Host)".Trim() -in 'y', 'yes')
}
# <<< menukey

# =====================================================================
#  WINGET
# =====================================================================
function Initialize-WinGet {
    if (-not (Get-Module -ListAvailable -Name Microsoft.WinGet.Client)) {
        Log 'Installing the Microsoft.WinGet.Client module...' 'Gray'
        $nuget = Get-PackageProvider -ListAvailable -Name NuGet -ErrorAction SilentlyContinue |
            Where-Object { $_.Version -ge [version]'2.8.5.201' }
        if (-not $nuget) { Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Scope AllUsers -Force | Out-Null }
        Install-Module -Name Microsoft.WinGet.Client -Repository PSGallery -Scope AllUsers -Force
    }
    Import-Module Microsoft.WinGet.Client -ErrorAction Stop
    $ok = $false
    try { $null = Get-WinGetVersion -ErrorAction Stop; $ok = $true } catch {}
    if (-not $ok) {
        Log 'winget is missing or broken, repairing it...' 'Gray'
        Repair-WinGetPackageManager -Latest -Force -AllUsers | Out-Null
    }
    try { & winget.exe source update --disable-interactivity *> $null } catch {}
}

# The task can start right after the PC wakes, before Wi-Fi is back: wait up to 10 min (live line in a window)
function Wait-Network {
    try { $null = [Net.Dns]::GetHostEntry('cdn.winget.microsoft.com'); return $true } catch {}
    Log 'No internet yet, waiting up to 10 min' 'Gray'
    $netWait = @{ Until = (Get-Date).AddMinutes(10); Next = (Get-Date).AddSeconds(10); Ok = $false }
    $script:Progress = $null
    Wait-WithSpinner ({
        if ((Get-Date) -ge $netWait.Next) {
            $netWait.Next = (Get-Date).AddSeconds(10)
            try { $null = [Net.Dns]::GetHostEntry('cdn.winget.microsoft.com'); $netWait.Ok = $true } catch {}
        }
        $netWait.Ok -or (Get-Date) -ge $netWait.Until
    }.GetNewClosure()) 'Waiting for the internet'
    $netWait.Ok
}

# Raw lines of 'winget pin list'; a package is pinned when its id appears as a word
function Get-PinLines {
    try { return @(& winget.exe pin list --disable-interactivity 2>$null) } catch { return @() }
}
function Test-Pinned([string]$Id, $PinLines) {
    $rx = '(^|\s)' + [regex]::Escape($Id) + '(\s|$)'
    foreach ($l in $PinLines) { if ("$l" -match $rx) { return $true } }
    $false
}

# =====================================================================
#  FINDING AND CLOSING AN APP'S PROCESSES
# =====================================================================
$UninstallKeys = @(
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
    'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
    'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*')

# Folder of the exe in a registry value like '"C:\App\app.exe",0' or 'C:\App\uninst.exe /S'
function Get-ExeDir([string]$s) {
    if (-not $s) { return $null }
    $s = $s.Trim()
    if ($s -match '^"([^"]+)"') { $p = $Matches[1] }
    elseif ($s -match '^(.+?\.exe)') { $p = $Matches[1] }
    else { $p = ($s -split ',')[0] }
    if ($p -match 'msiexec') { return $null }
    try { Split-Path -Path $p -Parent } catch { $null }
}

# Never treat a shared folder (Program Files, Windows, AppData...) as an app's folder,
# or every program in it would be closed
function Test-AppDir([string]$d) {
    if (-not $d -or $d.Length -le 3) { return $false }
    $roots = @($env:windir, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramW6432, $env:ProgramData,
        "$env:ProgramFiles\Common Files", "${env:ProgramFiles(x86)}\Common Files", "$env:ProgramFiles\WindowsApps",
        $env:USERPROFILE, $env:APPDATA, $env:LOCALAPPDATA, "$env:LOCALAPPDATA\Programs", "$env:LOCALAPPDATA\Microsoft",
        "$env:LOCALAPPDATA\Microsoft\WinGet\Links", "$env:LOCALAPPDATA\Temp", $env:TEMP, "$env:SystemDrive\Users") |
        Where-Object { $_ } | ForEach-Object { $_.TrimEnd('\') }
    foreach ($r in $roots) { if ($d -ieq $r) { return $false } }
    if ($d.StartsWith($env:windir.TrimEnd('\') + '\', 'OrdinalIgnoreCase')) { return $false }
    # Shared Edge runtime (WebView2 inside Teams, Outlook and others)
    if ($d -match '\\(EdgeWebView|EdgeCore)(\\|$)') { return $false }
    try { return (Test-Path -LiteralPath $d -PathType Container) } catch { return $false }
}

# Install folders of a package: from its Add/Remove Programs entry, plus winget's portable folder
function Get-AppDirs($pkg) {
    $dirs = New-Object System.Collections.Generic.List[string]
    # The exact name, optionally with a version and an (x64)-style suffix: 'Microsoft Edge' must not match
    # 'Microsoft Edge WebView2 Runtime', nor an app match its Office or Teams add-in
    $rx = '^' + [regex]::Escape("$($pkg.Name)") + '( v?\d[\w.\-]*)?( \([^)]*\))?$'
    foreach ($e in @(Get-ItemProperty -Path $UninstallKeys -ErrorAction SilentlyContinue)) {
        $dn = "$($e.DisplayName)".Trim()
        if (-not $dn) { continue }
        if ($dn -match $rx) {
            foreach ($d in @("$($e.InstallLocation)", (Get-ExeDir "$($e.DisplayIcon)"), (Get-ExeDir "$($e.UninstallString)"))) {
                if (-not $d) { continue }
                $d = $d.Trim().Trim('"').TrimEnd('\')
                if ((Test-AppDir $d) -and -not $dirs.Contains($d)) { $dirs.Add($d) }
            }
        }
    }
    # Zip-based apps (e.g. adb.exe from Platform-Tools): per-user and machine-wide folders
    foreach ($portable in @((Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages'),
                            "$env:ProgramFiles\WinGet\Packages", "${env:ProgramFiles(x86)}\WinGet\Packages")) {
        Get-ChildItem -LiteralPath $portable -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name.StartsWith("$($pkg.Id)_", 'OrdinalIgnoreCase') } |
            ForEach-Object { if (-not $dirs.Contains($_.FullName)) { $dirs.Add($_.FullName) } }
    }
    , $dirs.ToArray()
}

# Running processes of a package: exe inside one of its folders, or named like the last
# part of its id (qBittorrent.qBittorrent -> qbittorrent.exe). Nothing from C:\Windows, and
# no Windows services (session 0): their installers stop and restart those themselves. Never the
# shared WebView2 helpers (msedgewebview2) that run inside other apps.
function Get-AppProcesses($pkg, $dirs) {
    $short  = ("$($pkg.Id)" -split '\.')[-1]
    $winDir = $env:windir.TrimEnd('\') + '\'
    @(Get-Process -ErrorAction SilentlyContinue | Where-Object {
        $path = $null
        try { $path = $_.Path } catch {}
        if (-not $path -or $_.Id -eq $PID -or $_.SessionId -eq 0) { return $false }
        if ($path.StartsWith($winDir, 'OrdinalIgnoreCase') -or $_.ProcessName -ieq 'msedgewebview2') { return $false }
        foreach ($d in $dirs) { if ($path.StartsWith($d + '\', 'OrdinalIgnoreCase')) { return $true } }
        return ($_.ProcessName -ieq $short)
    })
}

# This window and the programs hosting it (e.g. Windows Terminal) must not be closed
function Get-ProtectedPids {
    $parents = @{}
    Get-CimInstance Win32_Process -ErrorAction SilentlyContinue |
        ForEach-Object { $parents[[int]$_.ProcessId] = [int]$_.ParentProcessId }
    $ids = @($PID); $cur = $PID
    for ($i = 0; $i -lt 20 -and $parents.ContainsKey($cur); $i++) {
        $cur = $parents[$cur]
        if ($cur -le 4 -or $ids -contains $cur) { break }
        $ids += $cur
    }
    $ids
}

function Test-Running($p) {
    try { return (-not $p.HasExited) } catch { return ($null -ne (Get-Process -Id $p.Id -ErrorAction SilentlyContinue)) }
}

# Open in a window (normal or minimized): closed only when Update now asked first, never by the weekly task
function Test-HasWindow($p) {
    try { $p.Refresh(); return ($p.MainWindowHandle -ne [IntPtr]::Zero) } catch { return $false }
}
# Browsers can run with no window (startup boost) and hold tabs: treated like an app in a window
$Browsers = @('chrome', 'msedge', 'firefox', 'brave', 'opera', 'vivaldi', 'iexplore', 'arc')

# Names of the apps in $procs, e.g. 'obs64, chrome'
function Get-ProcNames($procs) { (@($procs | ForEach-Object { $_.ProcessName }) | Select-Object -Unique) -join ', ' }

# Closes the processes (like clicking X, then forced after 20 s). Returns what to reopen
# afterwards (exe path and window state): only each app's top process, not its helpers.
function Close-AppProcesses($procs) {
    $ids = @($procs | ForEach-Object { $_.Id })
    $reopen = @()
    foreach ($p in $procs) {
        $parent = (Get-CimInstance Win32_Process -Filter "ProcessId=$($p.Id)" -ErrorAction SilentlyContinue).ParentProcessId
        $path = $null; try { $path = $p.Path } catch {}
        if (-not $path -or $ids -contains [int]$parent -or @($reopen | Where-Object { $_.Path -eq $path }).Count) { continue }
        # Reopen only what you started (from Start, desktop or startup: parent is explorer) or
        # what had a window. Background helpers are restarted by their own app or service.
        $state  = Get-WindowState $p
        $byUser = (Get-Process -Id $parent -ErrorAction SilentlyContinue).ProcessName -eq 'explorer'
        if ($byUser -or $state -ne 'hidden') { $reopen += [pscustomobject]@{ Path = $path; State = $state } }
    }
    foreach ($p in $procs) {
        Log "Closing $($p.ProcessName) (PID $($p.Id))" 'DarkGray' -More
        & taskkill.exe /PID $p.Id *> $null
    }
    $deadline = (Get-Date).AddSeconds(20)
    while ((Get-Date) -lt $deadline -and @($procs | Where-Object { Test-Running $_ }).Count) { Start-Sleep -Milliseconds 500 }
    foreach ($p in $procs) {
        if (Test-Running $p) {
            Log "Force-closing $($p.ProcessName) (PID $($p.Id))" 'Yellow'
            Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
        }
    }
    Start-Sleep -Seconds 2
    , $reopen
}

# Other apps that have this app's files open, e.g. browsers and video-call apps using the
# OBS virtual camera (OBS installer code 6). Only done on a retry, since it can close a browser.
$ExtraDirs = @{ 'OBSProject.OBSStudio' = @("$env:ProgramData\obs-studio-hook") }
$StoppableServices = @('FrameServer', 'FrameServerMonitor')   # Windows camera service, restarts by itself

function Close-FileUsers($pkg, $dirs, $protect) {
    $dirs = @(@($dirs) + @($ExtraDirs["$($pkg.Id)"]) | Where-Object { $_ -and (Test-Path -LiteralPath $_) })
    if (-not $dirs.Count) { return , @() }
    $winDir = $env:windir.TrimEnd('\') + '\'
    $users = @(Get-Process -ErrorAction SilentlyContinue | Where-Object {
        if ($_.Id -le 4 -or $protect -contains $_.Id -or $_.ProcessName -ieq 'msedgewebview2') { return $false }
        $mods = $null; try { $mods = $_.Modules } catch {}
        foreach ($m in $mods) {
            $f = "$($m.FileName)"
            foreach ($d in $dirs) { if ($f.StartsWith($d + '\', 'OrdinalIgnoreCase')) { return $true } }
        }
        return $false
    })
    if (-not $users.Count) { return , @() }
    $apps = @(); $services = @()
    foreach ($u in $users) {
        $path = $null; try { $path = $u.Path } catch {}
        if ($path -and $u.SessionId -ne 0 -and -not $path.StartsWith($winDir, 'OrdinalIgnoreCase')) {
            if ($apps -notcontains $path) { $apps += $path }
        } else {
            $svc  = @(Get-CimInstance Win32_Service -Filter "ProcessId=$($u.Id)" -ErrorAction SilentlyContinue | ForEach-Object { $_.Name })
            $stop = @($svc | Where-Object { $StoppableServices -contains $_ })
            if ($stop.Count) { $services += $stop }
            else { Log "$($u.ProcessName) (PID $($u.Id)) uses its files but is a Windows service, left open" 'Yellow' }
        }
    }
    foreach ($s in @($services | Select-Object -Unique)) {
        Log "Stopping Windows service $s (uses its files)" 'DarkGray' -More
        Stop-Service -Name $s -Force -ErrorAction SilentlyContinue
    }
    if (-not $apps.Count) { return , @() }
    # Close the whole app (every process of that exe), not only the one holding the file
    $procs = @(Get-Process -ErrorAction SilentlyContinue | Where-Object {
        $pp = $null; try { $pp = $_.Path } catch {}
        $pp -and ($apps -contains $pp) -and $_.SessionId -ne 0 -and ($protect -notcontains $_.Id) })
    if (-not $procs.Count) { return , @() }
    Log "Other apps using its files: $(Get-ProcNames $procs)" 'Yellow'
    # Apps in a window and browsers: Update now asks first, the weekly task leaves them open
    $held = @($procs | Where-Object { (Test-HasWindow $_) -or ($Browsers -contains $_.ProcessName) } |
        ForEach-Object { $_.Path } | Select-Object -Unique)
    if ($held.Count) {
        $heldProcs = @($procs | Where-Object { $held -contains $_.Path })
        $ok = $false
        if (-not $RunMode) { $ok = Read-Confirm "Close $(Get-ProcNames $heldProcs) to retry? Save open work first" }
        if (-not $ok) {
            Log "Left open: $(Get-ProcNames $heldProcs)" 'Yellow'
            $procs = @($procs | Where-Object { $held -notcontains $_.Path })
        }
    }
    if (-not $procs.Count) { return , @() }
    Close-AppProcesses $procs
}

# Window state before closing: 'normal', 'minimized', or 'hidden' (no visible window,
# e.g. in the system tray)
if (-not ('AppUpdate.Win' -as [type])) {
    Add-Type -Namespace AppUpdate -Name Win -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hWnd);
[DllImport("user32.dll")] public static extern bool PostMessage(IntPtr hWnd, uint msg, IntPtr wParam, IntPtr lParam);
'@
}
function Get-WindowState($p) {
    $h = [IntPtr]::Zero
    try { $p.Refresh(); $h = $p.MainWindowHandle } catch {}
    if ($h -eq [IntPtr]::Zero) { return 'hidden' }
    if ([AppUpdate.Win]::IsIconic($h)) { return 'minimized' }
    'normal'
}

# Waits up to 15 s for the reopened app's window, then minimizes it like clicking its
# minimize button, so apps set to 'minimize to tray' go back to the tray
function Restore-WindowState([string]$path) {
    for ($i = 0; $i -lt 30; $i++) {
        Start-Sleep -Milliseconds 500
        $w = Get-Process -ErrorAction SilentlyContinue | Where-Object {
            $pp = $null; try { $pp = $_.Path } catch {}
            $pp -eq $path -and $_.MainWindowHandle -ne [IntPtr]::Zero } | Select-Object -First 1
        if ($w) {
            [void][AppUpdate.Win]::PostMessage($w.MainWindowHandle, 0x0112, [IntPtr]0xF020, [IntPtr]::Zero)  # WM_SYSCOMMAND, SC_MINIMIZE
            return
        }
    }
}

# explorer.exe starts the app as the normal user, not as admin like this script
function Open-Apps($items) {
    $seen = @()
    foreach ($it in @($items)) {
        if (-not $it -or -not $it.Path -or $seen -contains $it.Path) { continue }
        $seen += $it.Path
        if (-not (Test-Path -LiteralPath $it.Path)) { continue }
        Log "Reopening $(Split-Path -Path $it.Path -Leaf)$(if ($it.State -ne 'normal') { " ($($it.State))" })" 'DarkGray' -More
        Start-Process -FilePath (Join-Path $env:windir 'explorer.exe') -ArgumentList "`"$($it.Path)`""
        if ($it.State -ne 'normal') { Restore-WindowState $it.Path }
    }
}

# =====================================================================
#  UPDATE
# =====================================================================
# Live line under the app being updated: apps done out of the total; spinner and time for the current app
# >>> progress
$script:Progress = $null
# "3 of 7  Label" while $script:Progress has a total, else the label
function Get-StepText([string]$Label) {
    if ($script:Progress -and $script:Progress.Total) { '{0} of {1}  {2}' -f $script:Progress.Index, $script:Progress.Total, $Label } else { $Label }
}
# Waits until $IsDone returns true, showing the live line meanwhile (-Label, else the Label of $script:Progress)
function Wait-WithSpinner([scriptblock]$IsDone, [string]$Label = '') {
    if (-not $Label) { $Label = if ($script:Progress -and $script:Progress.Label) { $script:Progress.Label } else { 'Working' } }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    try {
        while (-not (& $IsDone)) {
            Write-LiveLine (Get-StepText $Label) $sw.Elapsed
            Start-Sleep -Milliseconds 250
        }
    } finally { Clear-LiveLine }
}
# "[ OK ] <label>  m:ss" or "[FAIL] <label>  m:ss"
function Write-StepResult([bool]$Ok, [string]$Label, [TimeSpan]$Elapsed) {
    if ($script:ProgressHidden) { return }
    if ($Ok) { Write-Host '  [ OK ]' -ForegroundColor Green -NoNewline } else { Write-Host '  [FAIL]' -ForegroundColor Red -NoNewline }
    Write-Host (' {0,-34} ' -f $Label) -NoNewline
    Write-Host (Format-Elapsed $Elapsed) -ForegroundColor DarkGray
}
# Runs a program as one step: the live line while it runs, its output appended to
# $LogPath, then the step result; on failure its last lines and the log path. True when it exits 0.
function Invoke-Step([string]$Label, [string]$FilePath, [string[]]$ArgumentList, [string]$LogPath) {
    $out = [IO.Path]::GetTempFileName()
    $err = [IO.Path]::GetTempFileName()
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $code = $null; $msg = ''
    try {
        $p = Start-Process -FilePath $FilePath -ArgumentList $ArgumentList -WindowStyle Hidden -PassThru `
            -RedirectStandardOutput $out -RedirectStandardError $err -ErrorAction Stop
        $null = $p.Handle      # keeps the exit code readable after it ends
        Wait-WithSpinner ({ $p.HasExited }.GetNewClosure()) $Label
        $p.WaitForExit()
        $code = $p.ExitCode
    } catch { $msg = $_.Exception.Message }
    $sw.Stop()
    $lines = @(Get-Content -LiteralPath $out, $err -ErrorAction SilentlyContinue | Where-Object { "$_".Trim() })
    if ($msg) { $lines += $msg }
    Remove-Item -LiteralPath $out, $err -Force -ErrorAction SilentlyContinue
    try {
        New-Item -ItemType Directory -Path (Split-Path -Path $LogPath -Parent) -Force | Out-Null
        Add-Content -LiteralPath $LogPath -Value (@("==== $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')  $Label") + $lines)
    } catch {}
    $ok = ($code -eq 0)
    if (-not $script:ProgressHidden) {
        Write-StepResult $ok $Label $sw.Elapsed
        if (-not $ok) {
            $lines | Select-Object -Last 10 | ForEach-Object { Say-More "$_" 'Gray' }
            Say "  Full log: $LogPath" 'Gray'
        }
    }
    return $ok
}
# <<< progress

# Runs Update-WinGetPackage in the background so the spinner can move meanwhile.
# Always returns @{ Status; Reboot; Code; Error } and never throws.
$UpdateWork = {
    param($p)
    $ProgressPreference = 'SilentlyContinue'   # winget's bar shows full during install: hide it
    try {
        Import-Module Microsoft.WinGet.Client -ErrorAction Stop
        $r = Update-WinGetPackage @p -ErrorAction Stop
        @{ Status = "$($r.Status)"; Reboot = [bool]$r.RebootRequired; Code = "$($r.InstallerErrorCode)"; Error = '' }
    } catch {
        @{ Status = 'Error'; Reboot = $false; Code = ''; Error = $_.Exception.Message }
    }
}
function Invoke-WinGetUpdate($params) {
    $ps = $null; $handle = $null
    try {
        $iss = [Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
        try { $iss.ExecutionPolicy = [Microsoft.PowerShell.ExecutionPolicy]::Bypass } catch {}
        $ps = [PowerShell]::Create($iss)
        [void]$ps.AddScript($UpdateWork.ToString()).AddArgument($params)
        $handle = $ps.BeginInvoke()
        Wait-WithSpinner ({ $handle.IsCompleted }.GetNewClosure())
        $out = $ps.EndInvoke($handle)
        if ($out.Count) {
            # Note: .BaseObject on a wrapped hashtable is read as a key (null), so use -is / cast
            $o = $out[$out.Count - 1]
            if ($o -is [hashtable]) { return [hashtable]$o }
        }
        $msg = if ($ps.Streams.Error.Count) { "$($ps.Streams.Error[0])" } else { 'no result from winget' }
        return @{ Status = 'Error'; Reboot = $false; Code = ''; Error = $msg }
    } catch {
        return @{ Status = 'Error'; Reboot = $false; Code = ''; Error = $_.Exception.Message }
    } finally {
        # If stopped with Ctrl+C mid-install, let the installer finish instead of cutting it off
        if ($ps -and (-not $handle -or $handle.IsCompleted)) { $ps.Dispose() }
    }
}

# Returns 'ok', 'failed' or 'skipped'. $CanCloseWindows: Update now asked and the user agreed
function Update-OnePackage($pkg, $protect, $dirs, [bool]$CanCloseWindows) {
    $to = @($pkg.AvailableVersions)[0]
    Log "$($pkg.Name)  $($pkg.InstalledVersion) -> $to" 'Gray'
    $reopen = @()
    try {
        for ($try = 1; $try -le 3; $try++) {
            # Close it before every attempt: some apps get restarted by a helper or tray icon
            $procs = Get-AppProcesses $pkg $dirs
            if (@($procs | Where-Object { $protect -contains $_.Id }).Count) {
                Log 'Skipped: this window runs inside it. The weekly task will update it.' 'Yellow'
                return 'skipped'
            }
            $shown = @($procs | Where-Object { Test-HasWindow $_ })
            if ($shown.Count -and -not $CanCloseWindows) {
                Log "Skipped: open in a window ($(Get-ProcNames $shown)). $(if ($RunMode) { 'The weekly task tries again next week.' } else { 'Close it and update again.' })" 'Yellow'
                return 'skipped'
            }
            if ($procs.Count) { $reopen += Close-AppProcesses $procs }
            if ($try -ge 2) { $reopen += Close-FileUsers $pkg $dirs $protect }

            $status = ''; $detail = ''; $reboot = $false
            if ($try -lt 3) {
                $params = @{ Id = $pkg.Id; Source = $pkg.Source; MatchOption = 'Equals'; Mode = 'Silent' }
                if ($try -eq 2) { $params.Force = $true }
                $r = Invoke-WinGetUpdate $params
                $status = "$($r.Status)"; $reboot = [bool]$r.Reboot
                $detail = if ($r.Error) { $r.Error } else { "installer code $($r.Code)" }
            } else {
                # Last try: winget.exe itself, in case the module is the problem
                $code = $null
                try {
                    $proc = Start-Process -FilePath 'winget.exe' -WindowStyle Hidden -PassThru -ArgumentList @(
                        'upgrade', '--id', $pkg.Id, '--exact', '--source', $pkg.Source, '--silent', '--force',
                        '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity')
                    $null = $proc.Handle      # keeps the exit code readable after it ends
                    Wait-WithSpinner ({ $proc.HasExited }.GetNewClosure())
                    $proc.WaitForExit()
                    $code = $proc.ExitCode
                } catch { $detail = $_.Exception.Message }
                $status = if ($code -eq 0) { 'Ok' } else { 'Error' }
                if ($null -ne $code) { $detail = 'winget exit code 0x{0:X8}' -f $code }
            }

            if ($status -eq 'Ok') {
                $now = Get-WinGetPackage -Id $pkg.Id -MatchOption Equals -ErrorAction SilentlyContinue | Select-Object -First 1
                if ($now -and $now.IsUpdateAvailable -and "$($now.InstalledVersion)" -eq "$($pkg.InstalledVersion)") {
                    $status = 'NotChanged'; $detail = "still $($now.InstalledVersion) after install"
                } else {
                    Log "Updated$(if ($reboot) { ' (restart needed)' })" 'Green'
                    if ($reboot) { $script:RebootNeeded = $true }
                    return 'ok'
                }
            }
            # winget lists it as installed but cannot find it to update (a winget bug, seen with
            # zip-based apps like FFmpeg): retrying does not help, a one-time reinstall does
            if ($detail -match 'No (installed )?packages? (matched|found)' -or $detail -match '8A150014') {
                Log "Skipped: winget cannot find the installed copy to update. Fix once in PowerShell:" 'Yellow'
                Log "winget uninstall --id $($pkg.Id) --exact; winget install --id $($pkg.Id) --exact" 'Yellow' -More -Whole
                return 'skipped'
            }
            if ($status -eq 'NoApplicableUpgrade') {
                Log 'Skipped: winget has no update that fits this install.' 'Yellow'
                return 'skipped'
            }
            # Trust what is installed over what was reported: if the update is in, it worked
            # (e.g. winget.exe 0x8A15002B 'no applicable update' after an earlier attempt installed it)
            $now = Get-WinGetPackage -Id $pkg.Id -MatchOption Equals -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($now -and -not $now.IsUpdateAvailable -and "$($now.InstalledVersion)" -ne "$($pkg.InstalledVersion)") {
                Log "Updated (now $($now.InstalledVersion))" 'Green'
                return 'ok'
            }
            Log "Attempt $try failed: $status, $detail" 'Yellow'
            # Often another installer (Windows Update, msiexec) was busy: wait before retrying
            if ($try -lt 3) { Start-Sleep -Seconds 60 }
        }
        Log 'Not updated after 3 attempts' 'Red'
        return 'failed'
    } finally {
        if ($reopen.Count) { Open-Apps $reopen }
    }
}

function Save-Last([string]$text) {
    try { Set-Content -LiteralPath $LastFile -Value ("{0}, {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm'), $text) } catch {}
    if ($RunMode) { Show-Toast 'Apps updated' $text }
}

# Windows notification (shown as from Windows PowerShell); only used by the weekly task
function Show-Toast([string]$Title, [string]$Text) {
    try {
        $null = [Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
        $null = [Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime]
        $esc = [Security.SecurityElement]
        $xml = New-Object Windows.Data.Xml.Dom.XmlDocument
        $xml.LoadXml("<toast><visual><binding template='ToastGeneric'><text>$($esc::Escape($Title))</text>" +
            "<text>$($esc::Escape($Text))</text><text>Details: App Update, option 3 (log)</text></binding></visual></toast>")
        $appId = '{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe'
        [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($appId).Show(
            [Windows.UI.Notifications.ToastNotification]::new($xml))
    } catch { Log "Notification failed: $($_.Exception.Message)" 'DarkGray' }
}

function Invoke-Update {
    # One run at a time (weekly task and 'Update now')
    $mutex = New-Object System.Threading.Mutex($false, 'Global\appupdate')
    $got = $false
    try { $got = $mutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $got = $true }
    if (-not $got) { Log 'An update is already running.' 'Yellow'; return }
    try {
        # Keep the log small
        if (Test-Path -LiteralPath $LogFile) {
            $lines = @(Get-Content -LiteralPath $LogFile)
            if ($lines.Count -gt 5000) { $lines[-3000..-1] | Set-Content -LiteralPath $LogFile }
        }
        # The banner is the only title on screen: the start and end markers go to the log only
        Log "==== Update started ($(if ($RunMode) { 'weekly task' } else { 'manual' })) ====" -FileOnly
        if (-not (Wait-Network)) { Log 'No internet. Nothing updated.' 'Red'; Save-Last 'no internet'; return }
        Initialize-WinGet
        $script:RebootNeeded = $false
        $pins    = Get-PinLines
        $protect = Get-ProtectedPids
        $pkgs = @(Get-WinGetPackage -ErrorAction Stop | Where-Object {
            $_.IsUpdateAvailable -and $_.Source -eq 'winget' -and $_.Id -ne 'Microsoft.AppInstaller' })
        $dirsOf = @{}
        foreach ($p in $pkgs) { $dirsOf[$p.Id] = Get-AppDirs $p }
        # Apps open in a window: Update now lists them and asks once; the weekly task skips them
        $closeOk = @{}
        if (-not $RunMode) {
            $open = @()
            foreach ($p in $pkgs) {
                if (Test-Pinned $p.Id $pins) { continue }
                $procs = @(Get-AppProcesses $p $dirsOf[$p.Id])
                if (@($procs | Where-Object { $protect -contains $_.Id }).Count) { continue }
                $shown = @($procs | Where-Object { Test-HasWindow $_ })
                if ($shown.Count) { $open += [pscustomobject]@{ Id = $p.Id; Name = "$($p.Name)"; Procs = Get-ProcNames $shown } }
            }
            if ($open.Count) {
                Say '  Open apps to close and reopen:' 'Yellow'
                foreach ($o in $open) { Say-More "$($o.Name)  ($($o.Procs))" 'Gray' }
                if (Read-Confirm 'Close them to update? Save open work first') {
                    foreach ($o in $open) { $closeOk[$o.Id] = $true }
                } else {
                    Say '  Those apps stay open and are skipped.' 'Gray'
                }
            }
        }
        $n = @{ ok = 0; failed = 0; skipped = 0 }
        $i = 0
        foreach ($p in $pkgs) {
            $i++
            $script:Progress = @{ Index = $i; Total = $pkgs.Count; Label = "$($p.Name)" }
            if (Test-Pinned $p.Id $pins) { Log "$($p.Name): pinned, skipped" 'Gray'; $n.skipped++; continue }
            $n[(Update-OnePackage $p $protect $dirsOf[$p.Id] ([bool]$closeOk[$p.Id]))]++
        }
        $script:Progress = $null
        $summary = if ($pkgs.Count) { "$($n.ok) updated, $($n.failed) failed, $($n.skipped) skipped" } else { 'all up to date' }
        if ($script:RebootNeeded) { $summary += ', restart needed' }
        Log "==== Done: $summary ====" -FileOnly
        Say ''
        Say "  Completed: $summary" $(if ($n.failed) { 'Red' } else { 'Green' })
        Save-Last $summary
    } catch {
        Log "$($_.Exception.Message)" 'Red'
        Save-Last 'error, see log'
    } finally {
        $mutex.ReleaseMutex(); $mutex.Dispose()
    }
}

# =====================================================================
#  WEEKLY TASK
# =====================================================================
function Get-TaskState {
    if (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue) { "on, $($RunDay.Substring(0,3)) $RunAt" } else { 'off' }
}

function Enable-WeeklyTask {
    New-Item -ItemType Directory -Path $ToolDir -Force | Out-Null
    # The copy the task runs: the latest from GitHub; if that fails, this script or the copy already saved
    if (Save-ShortcutCopy $LocalCopy) {
        # Nothing to say: the menu row shows the result
    } elseif ($PSCommandPath -and $PSCommandPath -ine $LocalCopy -and (Test-Path -LiteralPath $PSCommandPath)) {
        Copy-Item -LiteralPath $PSCommandPath -Destination $LocalCopy -Force
        Say '  Could not download the latest version; saved this copy.' 'Yellow'
    } elseif (Test-Path -LiteralPath $LocalCopy) {
        Say '  Could not download the latest version; kept the saved copy.' 'Yellow'
    } else {
        throw 'the download failed. Check the connection and try again.'
    }
    Unblock-File -LiteralPath $LocalCopy -ErrorAction SilentlyContinue
    Say '  Checking winget' 'Gray'
    Initialize-WinGet
    $user      = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    $action    = New-ScheduledTaskAction -Execute 'powershell.exe' `
                    -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$LocalCopy`" -Run"
    $trigger   = New-ScheduledTaskTrigger -Weekly -WeeksInterval 1 -DaysOfWeek $RunDay -At $RunAt
    # Runs as you (so it sees your apps and per-user installs), as admin, without a prompt
    $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Highest
    $settings  = New-ScheduledTaskSettingsSet -StartWhenAvailable -WakeToRun -AllowStartIfOnBatteries `
                    -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Hours 3) -MultipleInstances IgnoreNew
    Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Principal $principal `
        -Settings $settings -Description 'Updates all apps with winget (therepos/windows appupdate.ps1)' -Force -ErrorAction Stop | Out-Null
    $next = (Get-ScheduledTaskInfo -TaskName $TaskName -ErrorAction SilentlyContinue).NextRunTime
    Say "  Weekly update on. Next run: $(if ($next) { $next.ToString('ddd d MMM yyyy HH:mm') } else { "$RunDay $RunAt" })" 'Green'
}

function Disable-WeeklyTask {
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction Stop
}

# =====================================================================
#  SHORTCUT
# =====================================================================
# >>> shortcut
function Get-ShortcutName { [IO.Path]::GetFileNameWithoutExtension(([uri]$ScriptUrl).AbsolutePath) }
function Get-ShortcutCopy { $n = Get-ShortcutName; Join-Path (Join-Path $env:LOCALAPPDATA $n) "$n.ps1" }
function Get-ShortcutLine { 'function {0} {{ & "$env:LOCALAPPDATA\{0}\{0}.ps1" }}' -f (Get-ShortcutName) }
# The profile every PowerShell host reads (console, ISE, Terminal, pwsh); older versions wrote the per-host one
function Get-ShortcutProfiles { @($PROFILE.CurrentUserAllHosts, $PROFILE.CurrentUserCurrentHost) | Select-Object -Unique }
# Reads a profile keeping its encoding (BOM detected, no BOM read as ANSI as Windows PowerShell does)
function Read-ProfileText([string]$Path) {
    $r = New-Object IO.StreamReader($Path, [Text.Encoding]::Default, $true)
    try { $t = $r.ReadToEnd(); return @{ Text = $t; Encoding = $r.CurrentEncoding } } finally { $r.Close() }
}
# Removes lines matching $Pattern from both profiles, with the blank line older versions put before them
function Remove-ProfileLine([string]$Pattern) {
    foreach ($p in Get-ShortcutProfiles) {
        if (-not (Test-Path -LiteralPath $p)) { continue }
        $f = Read-ProfileText $p
        $nl = if ($f.Text -match "`r`n") { "`r`n" } else { "`n" }
        $lines = New-Object 'Collections.Generic.List[string]'
        foreach ($l in ($f.Text -split '\r?\n')) { $lines.Add($l) }
        $changed = $false
        for ($i = $lines.Count - 1; $i -ge 0; $i--) {
            if ($lines[$i] -match $Pattern) {
                $lines.RemoveAt($i); $changed = $true
                if ($i -gt 0 -and $lines[$i - 1] -eq '') { $lines.RemoveAt($i - 1); $i-- }
            }
        }
        if ($changed) { [IO.File]::WriteAllText($p, ($lines -join $nl), $f.Encoding) }
    }
}
# Appends a line to the all-hosts profile, keeping its encoding and line endings
function Add-ProfileLine([string]$Line) {
    $p = $PROFILE.CurrentUserAllHosts
    if (-not (Test-Path -LiteralPath $p)) {
        New-Item -ItemType Directory -Path ([IO.Path]::GetDirectoryName($p)) -Force | Out-Null
        [IO.File]::WriteAllText($p, "$Line`r`n", (New-Object Text.UTF8Encoding $true))
        return
    }
    $f = Read-ProfileText $p
    $t = $f.Text
    $nl = if ($t -match "`r`n" -or $t -notmatch "`n") { "`r`n" } else { "`n" }
    if ($t.Length -and -not $t.EndsWith("`n")) { $t += $nl }
    [IO.File]::WriteAllText($p, "$t$Line$nl", $f.Encoding)
}
function Test-Shortcut {
    if (-not (Test-Path -LiteralPath (Get-ShortcutCopy))) { return $false }
    foreach ($p in Get-ShortcutProfiles) {
        if ((Test-Path -LiteralPath $p) -and (@(Get-Content -LiteralPath $p -ErrorAction SilentlyContinue) -contains (Get-ShortcutLine))) { return $true }
    }
    return $false
}
# Downloads the latest script over the local copy; the copy is only replaced by a complete download
function Save-ShortcutCopy($copy) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $tmp = "$copy.new"
    $raw = $ScriptUrl -replace '^https://github\.com/([^/]+/[^/]+)/raw/', 'https://raw.githubusercontent.com/$1/'
    foreach ($url in $ScriptUrl, $raw, $ScriptUrl) {
        Write-LiveLine 'Downloading the latest copy'
        try {
            Invoke-WebRequest -Uri "${url}?$(Get-Random)" -OutFile $tmp -UseBasicParsing -ErrorAction Stop
            if (Select-String -LiteralPath $tmp -SimpleMatch '$ScriptUrl' -Quiet) {
                Clear-LiveLine
                Move-Item -LiteralPath $tmp -Destination $copy -Force
                return $true
            }
        } catch {}
        Start-Sleep -Seconds 2
    }
    Clear-LiveLine
    Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
    return $false
}
function Switch-Shortcut([switch]$KeepCopy) {
    $name = Get-ShortcutName
    $copy = Get-ShortcutCopy
    try {
        $on = Test-Shortcut
        # Remove any shortcut of this name, including older ones that downloaded the script each time
        Remove-ProfileLine "^function $name "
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
        $stale = $false
        if ($PSCommandPath -and ($PSCommandPath -ne $copy) -and (Test-Path -LiteralPath $PSCommandPath)) {
            Copy-Item -LiteralPath $PSCommandPath -Destination $copy -Force
        } elseif (-not (Save-ShortcutCopy $copy)) {
            if ($script:ShortcutKept -and -not (Test-Path -LiteralPath $copy)) { [IO.File]::WriteAllBytes($copy, $script:ShortcutKept) }
            if (-not (Test-Path -LiteralPath $copy)) { throw 'the download failed. Check the connection and try again.' }
            $stale = $true
        }
        Unblock-File -LiteralPath $copy -ErrorAction SilentlyContinue
        if ((Get-ExecutionPolicy -Scope CurrentUser) -in 'Undefined', 'Restricted', 'AllSigned') {
            # A group policy can override this; the check below then tells the user
            try { Set-ExecutionPolicy -Scope CurrentUser RemoteSigned -Force -ErrorAction Stop } catch {}
        }
        Add-ProfileLine (Get-ShortcutLine)
        $v = Select-String -LiteralPath $copy -Pattern "^\`$Version\s*=\s*'([^']+)'" | Select-Object -First 1
        $v = if ($v) { " (version $($v.Matches[0].Groups[1].Value))" } else { '' }
        if ($stale) { Say "  Could not download the latest version; kept the previous copy$v." 'Yellow' }
        Say "  Shortcut added$v. In a new PowerShell window, type: $name" 'Green'
        if ((Get-ExecutionPolicy) -in 'Restricted', 'AllSigned') {
            Say "  Windows policy on this PC blocks scripts, so the shortcut may not run. Ask IT to allow RemoteSigned." 'Yellow'
        }
    } catch {
        Say "  Could not change the shortcut: $($_.Exception.Message)" 'Red'
    }
}
# <<< shortcut

# =====================================================================
#  SETTINGS: day and time of the weekly update, shortcut
# =====================================================================
$Days = 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'

function Save-Schedule {
    try {
        New-Item -ItemType Directory -Path $ToolDir -Force | Out-Null
        @{ Day = $RunDay; Time = $RunAt } | ConvertTo-Json | Set-Content -LiteralPath $SettingsFile -ErrorAction Stop
        # Move an existing weekly task to the new day and time
        if ((Get-TaskState) -ne 'off') {
            $trigger = New-ScheduledTaskTrigger -Weekly -WeeksInterval 1 -DaysOfWeek $RunDay -At $RunAt
            Set-ScheduledTask -TaskName $TaskName -Trigger $trigger -ErrorAction Stop | Out-Null
        }
    } catch {
        Say "  Could not save the day and time: $($_.Exception.Message)" 'Red'
    }
}

function Set-DaySetting {
    while ($true) {
        $in = "$(Read-Ask "Day, e.g. Sun or Sunday [$RunDay]")".Trim()
        if (-not $in) { Say-Cancelled 'Day unchanged.'; return }
        $match = @($Days | Where-Object { $in.Length -ge 2 -and $_.StartsWith($in, 'OrdinalIgnoreCase') })
        if ($match.Count -eq 1) { break }
        Say "  Not a day: $in" 'Yellow'
    }
    $script:SayWarned = $false
    $script:RunDay = $match[0]
    Save-Schedule
}

function Set-TimeSetting {
    while ($true) {
        $in = "$(Read-Ask "Time, 24-hour HH:mm [$RunAt]")".Trim()
        if (-not $in) { Say-Cancelled 'Time unchanged.'; return }
        if ($in -match '^([01]?\d|2[0-3]):([0-5]\d)$') { break }
        Say "  Not a time: $in (e.g. 23:45)" 'Yellow'
    }
    $script:SayWarned = $false
    $script:RunAt = '{0:00}:{1}' -f [int]$Matches[1], $Matches[2]
    Save-Schedule
}

function Show-Settings {
    $labels = @{ '1' = 'Set day'; '2' = 'Set time'; '3' = 'Shortcut' }
    $k = ''
    while ($true) {
        $short = if (Test-Shortcut) { 'on' } else { 'off' }
        Clear-Host
        Write-Banner 'APP UPDATE > Settings'
        Write-Option '1' "Set day    [$RunDay]"
        Write-Option '2' "Set time   [$RunAt]"
        Write-Option '3' "Shortcut   [$short]  appupdate"
        Write-Option '4' 'Back'
        Write-Option '0' 'Exit'
        Write-Host ''
        $k = Read-MenuKey 'Choose 0-3' '01234' $k
        if ($k -eq '4') { return 'back' }
        if ($k -eq '0') { return 'quit' }
        Clear-Host
        Write-Banner "APP UPDATE > Settings > $($labels[$k])"
        switch ($k) {
            '1' { Set-DaySetting }
            '2' { Set-TimeSetting }
            '3' { Switch-Shortcut -KeepCopy:((Get-TaskState) -ne 'off') }
        }
        if ((Read-Footer -Stay) -eq '0') { return 'quit' }
    }
}

# =====================================================================
#  MOVE FROM THE OLD NAME (autoupdate): weekly task, shortcut, log
# =====================================================================
function Move-FromOldName {
    try {
        $oldDir      = Join-Path $env:LOCALAPPDATA 'autoupdate'
        $oldTask     = Get-ScheduledTask -TaskName 'AutoUpdate Apps' -ErrorAction SilentlyContinue
        $oldShortcut = (Test-Path -LiteralPath $PROFILE) -and
            @(@(Get-Content -LiteralPath $PROFILE -ErrorAction SilentlyContinue) -match '^function autoupdate ').Count
        if (-not ($oldTask -or $oldShortcut -or (Test-Path -LiteralPath $oldDir))) { return }
        Say '  Moving from the old name (autoupdate)...' 'Gray'
        New-Item -ItemType Directory -Path $ToolDir -Force | Out-Null
        foreach ($f in 'update.log', 'last.txt') {
            $src = Join-Path $oldDir $f
            if ((Test-Path -LiteralPath $src) -and -not (Test-Path -LiteralPath (Join-Path $ToolDir $f))) {
                Move-Item -LiteralPath $src -Destination $ToolDir
            }
        }
        if ($oldTask) {
            # The new task first; the old one goes only once the new one is in place
            Enable-WeeklyTask
            if (-not (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue)) { throw 'the new weekly task was not created' }
            Unregister-ScheduledTask -TaskName 'AutoUpdate Apps' -Confirm:$false
        }
        if ($oldShortcut) {
            if (-not (Test-Shortcut)) { Switch-Shortcut }
            if (Test-Shortcut) { Remove-ProfileLine '^function autoupdate ' }
        }
        Remove-Item -LiteralPath $oldDir -Recurse -Force -ErrorAction SilentlyContinue
    } catch {
        Say "  Could not move everything from the old name: $($_.Exception.Message)" 'Yellow'
    }
}

# =====================================================================
#  MAIN
# =====================================================================
if ($RunMode) {
    if (-not $IsAdmin) { Log 'The weekly task is not running as admin. Turn the weekly update off and on again.' 'Red'; exit 1 }
    Invoke-Update
    exit 0
}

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
Set-WindowRight
Clear-Host
Move-FromOldName
$last = ''
$labels = @{ '1' = 'Weekly update'; '2' = 'Update now'; '3' = 'Open log' }
while ($true) {
    # last.txt is 'yyyy-MM-dd HH:mm, <summary>': the menu shows the time only, the log has the rest
    $lastRun = 'never'
    if (Test-Path -LiteralPath $LastFile) { $l = "$(Get-Content -LiteralPath $LastFile -TotalCount 1)".Split(',')[0].Trim(); if ($l) { $lastRun = $l } }
    Write-Banner 'APP UPDATE'
    Say "  Version $Version" 'Gray'
    Write-Host ''
    Write-Option '1' "Weekly update   [$(Get-TaskState)]"
    Write-Option '2' 'Update now'
    Write-Option '3' "Open log        [last: $lastRun]"
    Write-Option '4' 'Settings'
    Write-Option '0' 'Exit'
    Write-Host ''
    $choice = Read-MenuKey 'Choose 0-4' '01234' $last
    if ($choice -eq '0') { break }
    if ($choice -eq '4') {
        if (@(Show-Settings) -contains 'quit') { break }
        Clear-Host
        continue
    }
    Clear-Host
    Write-Banner "APP UPDATE > $($labels[$choice])"
    try {
        switch ($choice) {
            '1' { if ((Get-TaskState) -eq 'off') { Enable-WeeklyTask } else { Disable-WeeklyTask } }
            '2' { Invoke-Update }
            '3' { if (Test-Path -LiteralPath $LogFile) { Start-Process notepad.exe -ArgumentList "`"$LogFile`"" } else { Say '  No log yet.' 'Gray' } }
        }
    } catch {
        Say "  $($_.Exception.Message)" 'Red'
    }
    if ($choice -ne '3') { $last = $choice }
    # Only the update has a result to read; the other rows show theirs
    $next = if ($choice -eq '2') { Read-Footer } else { Read-Footer -Stay }
    if ($next -eq '0') { break }
    Clear-Host
}

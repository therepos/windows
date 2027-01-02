# irm "https://github.com/therepos/windows/raw/main/apps/addinsetup.ps1?$(Get-Random)" | iex
# Purpose: Install or remove Office add-ins (.xlam, .ppam, .dotm) from a folder, default Downloads
# =============================================================================
# Usage:
#   1 = Install    add-in files in the folder; a key installs that one, All installs every one
#   2 = Remove     installed add-ins (files and registry entries); a key removes that one, after asking
#   3 = Settings   add-in folder, and the 'addinsetup' shortcut (local copy in %LOCALAPPDATA%\addinsetup)
#   0 = Exit
#
# Note:
#   No admin. Excel and PowerPoint add-ins are copied to the AddIns folder and set to load at start
#   (Excel: Options OPEN values; PowerPoint: its AddIns key); Word templates go to Word's STARTUP folder.
#   The Office app must be closed: Excel rewrites its add-in list on closing. Restart it afterwards
# =============================================================================

$Version   = '2027.01.02.2'
$ScriptUrl = 'https://github.com/therepos/windows/raw/main/apps/addinsetup.ps1'
$ToolDir   = Join-Path $env:LOCALAPPDATA 'addinsetup'
$SettingsFile = Join-Path $ToolDir 'settings.json'
$PageSize  = 20
$Keys      = '123456789abcdefghijklmnopqrstuvwxyz'   # row keys: 1-9, then a, b, c ...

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

# >>> downloads
function Get-DownloadsFolder {
    $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders'
    $raw = (Get-ItemProperty -Path $key -ErrorAction SilentlyContinue).'{374DE290-123F-4565-9164-39C4925E467B}'
    if ($raw) {
        $path = [Environment]::ExpandEnvironmentVariables($raw)
        if (Test-Path -LiteralPath $path) { return $path }
    }
    return (Join-Path $env:USERPROFILE 'Downloads')
}
# <<< downloads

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
#  WHERE OFFICE KEEPS ADD-INS
# =====================================================================
$InstallTargets = @{
    '.xlam' = "$env:APPDATA\Microsoft\AddIns"
    '.xla'  = "$env:APPDATA\Microsoft\AddIns"
    '.ppam' = "$env:APPDATA\Microsoft\AddIns"
    '.ppa'  = "$env:APPDATA\Microsoft\AddIns"
    '.dotm' = "$env:APPDATA\Microsoft\Word\STARTUP"
    '.dot'  = "$env:APPDATA\Microsoft\Word\STARTUP"
}
$ScanPaths = @(
    @{ Folder = "$env:APPDATA\Microsoft\AddIns";            Exts = @('.xlam', '.xla', '.ppam', '.ppa') }
    @{ Folder = "$env:APPDATA\Microsoft\Word\STARTUP";      Exts = @('.dotm', '.dot') }
    # Earlier versions of this script copied PowerPoint add-ins here
    @{ Folder = "$env:APPDATA\Microsoft\PowerPoint\AddIns"; Exts = @('.ppam', '.ppa') }
    @{ Folder = "$env:APPDATA\Microsoft\Excel\XLSTART";     Exts = @('.xlam', '.xla', '.xls', '.xlsx') }
)
$AppLabels = @{
    '.xlam' = 'Excel'; '.xla' = 'Excel'; '.xls' = 'Excel'; '.xlsx' = 'Excel'
    '.dotm' = 'Word'; '.dot' = 'Word'
    '.ppam' = 'PowerPoint'; '.ppa' = 'PowerPoint'
}
# COM add-in subkeys; the Options keys whose OPEN, OPEN1, ... values load an Excel add-in at start; and
# PowerPoint's AddIns keys, one subkey per add-in with Path and AutoLoad = 1
$RegKeys = @(
    @{ Path = 'HKCU:\Software\Microsoft\Office\Excel\Addins';            App = 'Excel';      Type = 'subkey' }
    @{ Path = 'HKCU:\Software\Microsoft\Office\Word\Addins';             App = 'Word';       Type = 'subkey' }
    @{ Path = 'HKCU:\Software\Microsoft\Office\PowerPoint\Addins';       App = 'PowerPoint'; Type = 'subkey' }
    @{ Path = 'HKCU:\Software\Microsoft\Office\16.0\Excel\Options';      App = 'Excel';      Type = 'open' }
    @{ Path = 'HKCU:\Software\Microsoft\Office\15.0\Excel\Options';      App = 'Excel';      Type = 'open' }
    @{ Path = 'HKCU:\Software\Microsoft\Office\14.0\Excel\Options';      App = 'Excel';      Type = 'open' }
    @{ Path = 'HKCU:\Software\Microsoft\Office\16.0\Word\Options';       App = 'Word';       Type = 'open' }
    @{ Path = 'HKCU:\Software\Microsoft\Office\15.0\Word\Options';       App = 'Word';       Type = 'open' }
    @{ Path = 'HKCU:\Software\Microsoft\Office\16.0\PowerPoint\AddIns';  App = 'PowerPoint'; Type = 'ppt' }
    @{ Path = 'HKCU:\Software\Microsoft\Office\15.0\PowerPoint\AddIns';  App = 'PowerPoint'; Type = 'ppt' }
    # Written by earlier versions of this script (PowerPoint ignores them): listed so Remove can clear them
    @{ Path = 'HKCU:\Software\Microsoft\Office\16.0\PowerPoint\Options'; App = 'PowerPoint'; Type = 'open' }
    @{ Path = 'HKCU:\Software\Microsoft\Office\15.0\PowerPoint\Options'; App = 'PowerPoint'; Type = 'open' }
)
# Process of each Office app: Excel rewrites its add-in list when it closes, and a running app locks its add-ins
$AppProcess = @{ Excel = 'EXCEL'; PowerPoint = 'POWERPNT'; Word = 'WINWORD' }

# =====================================================================
#  SETTINGS  (%LOCALAPPDATA%\addinsetup\settings.json)
# =====================================================================
function Import-Settings {
    $s = [pscustomobject]@{ Folder = $null }
    try {
        $saved = Get-Content -LiteralPath $SettingsFile -Raw -ErrorAction Stop | ConvertFrom-Json
        if ($saved.Folder) { $s.Folder = [string]$saved.Folder }
    } catch {}
    return $s
}
function Save-Settings {
    try {
        New-Item -ItemType Directory -Path $ToolDir -Force | Out-Null
        $Settings | ConvertTo-Json | Set-Content -LiteralPath $SettingsFile -Encoding UTF8
    } catch { Say "  Could not save settings: $($_.Exception.Message)" 'Red' }
}
function Get-AddinFolder { if ($Settings.Folder) { $Settings.Folder } else { Get-DownloadsFolder } }
function Test-Folder([string]$path) {
    if (-not $path) { return $false }
    try { Test-Path -LiteralPath $path -PathType Container -ErrorAction Stop } catch { $false }
}
function Set-FolderSetting {
    Say ''
    while ($true) {
        $answer = "$(Read-Ask 'Add-in folder (blank = keep, d = Downloads)')".Trim().Trim('"').Trim("'")
        if (-not $answer) { Say-Cancelled 'Add-in folder unchanged.'; return }
        if ($answer -eq 'd') { $Settings.Folder = $null; break }
        if (Test-Folder $answer) { $Settings.Folder = $answer; break }
        Say "  Cannot open '$answer'. Try again." 'Yellow'
    }
    # A wrong entry corrected since does not stop the menu; a failed save does
    $script:SayWarned = $false
    Save-Settings
}
function Show-Settings {
    $k = ''
    while ($true) {
        $short = if (Test-Shortcut) { 'on' } else { 'off' }
        Clear-Host
        Write-Banner 'ADD-IN SETUP > Settings'
        Write-Option '1' "Set add-in folder   [$(Get-AddinFolder)]"
        Write-Option '2' "Shortcut            [$short]  addinsetup"
        Write-Option '3' 'Back'
        Write-Option '0' 'Exit'
        Write-Host ''
        $k = Read-MenuKey 'Choose 0-3' '0123' $k
        if ($k -eq '3') { return 'back' }
        if ($k -eq '0') { return 'quit' }
        Clear-Host
        if ($k -eq '1') { Write-Banner 'ADD-IN SETUP > Settings > Add-in folder'; Set-FolderSetting }
        else            { Write-Banner 'ADD-IN SETUP > Settings > Shortcut'; Switch-Shortcut }
        if ((Read-Footer -Stay) -eq '0') { return 'quit' }
    }
}

# =====================================================================
#  LIST PICKER: one page of rows, a key picks a row. Returns its index, 'all', 'back' or 'quit'
#  $At: the row picked last (its page, highlighted; -1 = none). $Done: what that pick did, shown above the list
# =====================================================================
function Read-ListPick([string]$Title, [string]$Hint, [string[]]$Rows, [switch]$All, [int]$At = -1, [string]$Done) {
    $pages = [Math]::Max(1, [int][Math]::Ceiling($Rows.Count / $PageSize))
    $At = [Math]::Min($At, $Rows.Count - 1)
    $page = if ($At -ge 0) { [int][Math]::Floor($At / $PageSize) } else { 0 }
    $default = if ($At -ge 0) { "$($Keys[$At % $PageSize])" } else { '' }
    while ($true) {
        Clear-Host
        Write-Banner $Title
        if ($Done) { Say "  $Done" 'Green'; $Done = '' }
        Say "  $Hint$(if ($pages -gt 1) { "  Page $($page + 1) of $pages" })" 'Gray'
        Write-Host ''
        $first = $page * $PageSize
        $n = 0
        for (; $n -lt $PageSize -and ($first + $n) -lt $Rows.Count; $n++) { Write-Option "$($Keys[$n])" $Rows[$first + $n] }
        $allKey = ''; $more = ''
        if ($All -and $Rows.Count -gt 1) { $allKey = "$($Keys[$n])"; Write-Option $allKey 'All'; $n++ }
        if ($page -lt $pages - 1) { $more = "$($Keys[$n])"; Write-Option $more 'More'; $n++ }
        $back = "$($Keys[$n])"; Write-Option $back 'Back'; $n++
        Write-Option '0' 'Exit'
        Write-Host ''
        $valid = '0' + $Keys.Substring(0, $n) + $Keys.Substring(0, $n).ToUpper()
        $range = if ($n -gt 9) { "0-9, a-$($Keys[$n - 1])" } else { "0-$n" }
        $k = (Read-MenuKey "Choose $range" $valid $default).ToLower()
        $default = ''
        if ($k -eq '0') { return 'quit' }
        if ($k -eq $allKey) { return 'all' }
        if ($k -eq $more) { $page++; continue }
        if ($k -eq $back) { if ($page -eq 0) { return 'back' }; $page--; continue }
        return ($first + $Keys.IndexOf($k))
    }
}

# =====================================================================
#  INSTALL
# =====================================================================
function Get-OpenValues([string]$RegPath) {
    $props = Get-ItemProperty -Path $RegPath -ErrorAction SilentlyContinue
    if (-not $props) { return }
    foreach ($pn in $props.PSObject.Properties.Name) {
        if ($pn -match '^OPEN\d*$') { [pscustomobject]@{ Name = $pn; Data = "$($props.$pn)" } }
    }
}
# File name in a registry value: OPEN's '/R "C:\...\x.xlam"', a quoted or bare path, a manifest with '|vstolocal'
function Get-FileLeaf([string]$Data) {
    $file = (($Data.Trim() -replace '^(/[A-Za-z]+\s*)+', '') -replace '\|.*$', '').Trim().Trim('"').Trim()
    if (-not $file) { return '' }
    try { return [IO.Path]::GetFileName($file) } catch { return '' }
}
# True when the add-in is set to load at start: an OPEN value (Excel) or an AutoLoad key (PowerPoint) with this file name
function Test-Registered([string]$FileName, [string]$App, $RegItems = @(Get-RegItems)) {
    foreach ($ri in $RegItems) {
        if ($ri.App -ne $App -or $ri.Leaf -ne $FileName) { continue }
        if ($App -eq 'PowerPoint') { if ($ri.Kind -eq 'pptkey' -and $ri.AutoLoad) { return $true } }
        elseif ($ri.Kind -eq 'value') { return $true }
    }
    return $false
}
# The key of the newest Office version on this PC where the app loads add-ins at start (16.0 when none is found):
# Excel's Options key, PowerPoint's AddIns key
function Get-LoadKey([string]$App) {
    $type = if ($App -eq 'PowerPoint') { 'ppt' } else { 'open' }
    $candidates = @($RegKeys | Where-Object { $_.App -eq $App -and $_.Type -eq $type } | ForEach-Object { $_.Path })
    foreach ($c in $candidates) {
        if (Test-Path -Path ($c -replace '\\[^\\]+$', '')) { return $c }
    }
    return $candidates[0]
}
# Creates a registry key and any missing parent keys
function New-RegKey([string]$Path) {
    if (Test-Path -LiteralPath $Path) { return }
    New-RegKey ($Path -replace '\\[^\\]+$', '')
    New-Item -Path $Path -ErrorAction Stop | Out-Null
}
# First free name of OPEN, OPEN1, OPEN2, ...
function Get-NextOpenName([string]$RegPath) {
    $used = @(Get-OpenValues $RegPath | ForEach-Object { $_.Name })
    if ($used -notcontains 'OPEN') { return 'OPEN' }
    $n = 1
    while ($used -contains "OPEN$n") { $n++ }
    return "OPEN$n"
}
# Renames the OPEN values in order to OPEN, OPEN1, OPEN2, ... with no gap: Excel stops reading at the first gap
function Update-OpenNumbers([string]$RegPath) {
    $vals = @(Get-OpenValues $RegPath | Sort-Object { if ($_.Name -eq 'OPEN') { 0 } else { [int]$_.Name.Substring(4) } })
    for ($i = 0; $i -lt $vals.Count; $i++) {
        $want = if ($i -eq 0) { 'OPEN' } else { "OPEN$i" }
        if ($vals[$i].Name -eq $want) { continue }
        Set-ItemProperty -LiteralPath $RegPath -Name $want -Value $vals[$i].Data -ErrorAction Stop
        Remove-ItemProperty -LiteralPath $RegPath -Name $vals[$i].Name -Force -ErrorAction Stop
    }
}
# PowerPoint loads an add-in at start from AddIns\<name>: Path (full path) and AutoLoad = 1
function Register-PptAddin([string]$Path) {
    $leaf = [IO.Path]::GetFileName($Path)
    $root = Get-LoadKey 'PowerPoint'
    $old = @(Get-RegItems | Where-Object { $_.Kind -eq 'pptkey' -and $_.RegPath -eq $root -and $_.Leaf -eq $leaf }) | Select-Object -First 1
    $name = if ($old) { $old.RegName } else { [IO.Path]::GetFileNameWithoutExtension($Path) }
    $key = Join-Path $root $name
    New-RegKey $key
    New-ItemProperty -LiteralPath $key -Name 'Path' -Value $Path -PropertyType String -Force -ErrorAction Stop | Out-Null
    New-ItemProperty -LiteralPath $key -Name 'AutoLoad' -Value 1 -PropertyType DWord -Force -ErrorAction Stop | Out-Null
}
# Waits while an Office app that the change touches is running; returns 'ok', 'back' or 'quit'
function Wait-AppsClosed([string]$Title, [string[]]$Apps) {
    while ($true) {
        $open = @($Apps | Where-Object { $_ } | Select-Object -Unique |
            Where-Object { $AppProcess[$_] -and (Get-Process -Name $AppProcess[$_] -ErrorAction SilentlyContinue) })
        if (-not $open.Count) { return 'ok' }
        Clear-Host
        Write-Banner $Title
        Say "  Close $($open -join ' and ') first." 'Yellow'
        Say '  A change made while it runs is undone when it closes, or fails.' 'Gray'
        Write-Host ''
        Write-Option '1' 'Retry'
        Write-Option '2' 'Back'
        Write-Option '0' 'Exit'
        Write-Host ''
        $k = Read-MenuKey 'Choose 0-2' '012' '1'
        if ($k -eq '2') { return 'back' }
        if ($k -eq '0') { return 'quit' }
    }
}
function Get-LocalAddins {
    $folder = Get-AddinFolder
    if (-not (Test-Folder $folder)) { return }
    $regItems = @(Get-RegItems)
    Get-ChildItem -LiteralPath $folder -File -ErrorAction SilentlyContinue |
        Where-Object { $InstallTargets.ContainsKey($_.Extension.ToLower()) } |
        ForEach-Object {
            $ext = $_.Extension.ToLower()
            $app = $AppLabels[$ext]
            $there = Test-Path -LiteralPath (Join-Path $InstallTargets[$ext] $_.Name)
            $state = if (-not $there) { 'not installed' }
                     elseif ($app -eq 'Word' -or (Test-Registered $_.Name $app $regItems)) { 'installed' }
                     else { 'copied, not loading' }
            [pscustomobject]@{ Name = $_.Name; Path = $_.FullName; App = $app; Target = $InstallTargets[$ext]; State = $state }
        } | Sort-Object App, Name
}
# True when the add-in is in place and set to load
function Install-Addin($Addin) {
    try {
        New-Item -ItemType Directory -Path $Addin.Target -Force -ErrorAction Stop | Out-Null
        $dest = Join-Path $Addin.Target $Addin.Name
        Copy-Item -LiteralPath $Addin.Path -Destination $dest -Force -ErrorAction Stop
        if ($Addin.App -eq 'PowerPoint') { Register-PptAddin $dest }
        elseif ($Addin.App -eq 'Excel' -and -not (Test-Registered $Addin.Name 'Excel')) {
            $key = Get-LoadKey 'Excel'
            New-RegKey $key
            # The full path in quotes, as Excel writes it
            Set-ItemProperty -LiteralPath $key -Name (Get-NextOpenName $key) -Value "`"$dest`"" -ErrorAction Stop
        }
        Say "  $($Addin.Name)  ($($Addin.App))" 'Green'
        return $true
    } catch {
        Say "  $($Addin.Name): $($_.Exception.Message)" 'Red'
        return $false
    }
}
# Returns 'quit' when Exit was chosen
function Invoke-Install {
    $at = -1; $done = ''
    while ($true) {
        $addins = @(Get-LocalAddins)
        if (-not $addins.Count) {
            Clear-Host
            Write-Banner 'ADD-IN SETUP > Install'
            Say "  No add-in files (.xlam, .ppam, .dotm) in $(Get-AddinFolder)" 'Yellow'
            Say '  Put them there, or choose another folder in Settings.' 'Gray'
            if ((Read-Footer) -eq '0') { return 'quit' }
            return
        }
        $rows = @($addins | ForEach-Object { "$($_.Name)  ($($_.App))   [$($_.State)]" })
        $pick = Read-ListPick 'ADD-IN SETUP > Install' "A key installs an add-in from $(Get-AddinFolder)" $rows -All -At $at -Done $done
        $done = ''
        if ("$pick" -eq 'quit') { return 'quit' }
        if ("$pick" -eq 'back') { return }
        $at = if ("$pick" -eq 'all') { -1 } else { [int]$pick }
        $chosen = @(if ("$pick" -eq 'all') { $addins } else { $addins[$at] })
        $wait = Wait-AppsClosed 'ADD-IN SETUP > Install' @($chosen | ForEach-Object { $_.App })
        if ($wait -eq 'quit') { return 'quit' }
        if ($wait -eq 'back') { continue }
        Clear-Host
        Write-Banner 'ADD-IN SETUP > Install'
        $ok = 0
        foreach ($a in $chosen) { if (Install-Addin $a) { $ok++ } }
        # All went well: straight back to the list, whose rows now say installed
        if ($ok -eq $chosen.Count) {
            $done = if ($ok -eq 1) { "$($chosen[0].Name) installed. It loads when $($chosen[0].App) opens." }
                    else { "Completed: $ok add-ins installed. They load when the Office app opens." }
            continue
        }
        Say ''
        $sum = if ($chosen.Count -gt 1) { "Completed: $ok installed, $($chosen.Count - $ok) failed. " } else { '' }
        Say "  ${sum}Close the Office apps and try again." 'Yellow'
        $next = Read-Footer -Again 'Install'
        if ($next -eq '0') { return 'quit' }
        if ($next -eq '2') { return }
    }
}

# =====================================================================
#  REMOVE
# =====================================================================
# Registry entries that point at add-ins: COM subkeys, OPEN values and PowerPoint AddIns subkeys
function Get-RegItems {
    foreach ($rk in $RegKeys) {
        if (-not (Test-Path -Path $rk.Path)) { continue }
        if ($rk.Type -eq 'open') {
            foreach ($v in @(Get-OpenValues $rk.Path)) {
                $leaf = Get-FileLeaf $v.Data
                [pscustomobject]@{ Name = $(if ($leaf) { $leaf } else { $v.Data }); App = $rk.App; Kind = 'value'; RegPath = $rk.Path
                                   RegName = $v.Name; Data = $v.Data; Leaf = $leaf; AutoLoad = $true; Tag = "$($rk.App), registry only" }
            }
            continue
        }
        foreach ($sub in @(Get-ChildItem -Path $rk.Path -ErrorAction SilentlyContinue)) {
            $p = Get-ItemProperty -LiteralPath $sub.PSPath -ErrorAction SilentlyContinue
            if ($rk.Type -eq 'ppt') {
                $target = "$($p.Path)"; $leaf = Get-FileLeaf $target
                [pscustomobject]@{ Name = $(if ($leaf) { $leaf } else { $sub.PSChildName }); App = $rk.App; Kind = 'pptkey'; RegPath = $rk.Path
                                   RegName = $sub.PSChildName; Data = $target; Leaf = $leaf; AutoLoad = ("$($p.AutoLoad)" -eq '1')
                                   Tag = "$($rk.App), registry only" }
            } else {
                $target = if ($p.Manifest) { "$($p.Manifest)" } elseif ($p.Path) { "$($p.Path)" } else { '' }
                [pscustomobject]@{ Name = $sub.PSChildName; App = $rk.App; Kind = 'subkey'; RegPath = $rk.Path
                                   RegName = $sub.PSChildName; Data = $target; Leaf = (Get-FileLeaf $target); AutoLoad = $true
                                   Tag = "$($rk.App), COM add-in" }
            }
        }
    }
}
# True when the registry entry points at this file name (the whole name, not part of it)
function Test-RegMatch($RegItem, [string]$FileName) {
    if ($RegItem.Leaf) { return ($RegItem.Leaf -eq $FileName) }
    if ($RegItem.Kind -eq 'pptkey') {
        return ($AppLabels[[IO.Path]::GetExtension($FileName).ToLower()] -eq 'PowerPoint' -and
                $RegItem.RegName -eq [IO.Path]::GetFileNameWithoutExtension($FileName))
    }
    return ($RegItem.Name -eq $FileName)
}
# Add-in files on disk, then registry entries with no file (one row per add-in, whatever the Office version)
function Get-InstalledAddins($RegItems) {
    $items = @()
    foreach ($sp in $ScanPaths) {
        if (-not (Test-Folder $sp.Folder)) { continue }
        foreach ($f in @(Get-ChildItem -LiteralPath $sp.Folder -File -ErrorAction SilentlyContinue)) {
            if ($sp.Exts -notcontains $f.Extension.ToLower()) { continue }
            if ($items | Where-Object { $_.Path -eq $f.FullName }) { continue }
            $items += [pscustomobject]@{ Name = $f.Name; Path = $f.FullName; App = $AppLabels[$f.Extension.ToLower()]
                                         Kind = 'file'; Tag = $AppLabels[$f.Extension.ToLower()] }
        }
    }
    $seen = @{}
    foreach ($ri in $RegItems) {
        if ($items | Where-Object { $_.Kind -eq 'file' -and (Test-RegMatch $ri $_.Name) }) { continue }
        $key = "$($ri.App)|$($ri.Kind)|$($ri.Name.ToLower())"
        if ($seen[$key]) { continue }
        $seen[$key] = $true
        $items += $ri
    }
    return $items
}
function Remove-RegItem($RegItem) {
    if ($RegItem.Kind -eq 'value') {
        Remove-ItemProperty -LiteralPath $RegItem.RegPath -Name $RegItem.RegName -Force -ErrorAction Stop
    } else {
        Remove-Item -LiteralPath (Join-Path $RegItem.RegPath $RegItem.RegName) -Recurse -Force -ErrorAction Stop
    }
}
# Deletes the file and every registry entry for it, in every Office version; true when it worked
function Remove-Addin($Item, $RegItems) {
    try {
        if ($Item.Kind -eq 'file') {
            $hits = @($RegItems | Where-Object { Test-RegMatch $_ $Item.Name })
            Remove-Item -LiteralPath $Item.Path -Force -ErrorAction Stop
        } else {
            $hits = @($RegItems | Where-Object { $_.Kind -eq $Item.Kind -and $_.App -eq $Item.App -and $_.Name -eq $Item.Name })
        }
        foreach ($ri in $hits) { Remove-RegItem $ri }
        foreach ($rp in @($hits | Where-Object { $_.Kind -eq 'value' } | ForEach-Object { $_.RegPath } | Select-Object -Unique)) {
            Update-OpenNumbers $rp
        }
        return $true
    } catch {
        Say "  $($Item.Name): $($_.Exception.Message)" 'Red'
        Say '  Close the Office apps and try again.' 'Yellow'
        return $false
    }
}
function Invoke-Remove {
    $at = -1; $done = ''
    while ($true) {
        $regItems = @(Get-RegItems)
        $items = @(Get-InstalledAddins $regItems)
        # The main menu shows [0 installed]
        if (-not $items.Count) { return }
        $rows = @($items | ForEach-Object { "$($_.Name)  ($($_.Tag))" })
        $pick = Read-ListPick 'ADD-IN SETUP > Remove' 'A key removes an add-in, after asking' $rows -At $at -Done $done
        $done = ''
        if ("$pick" -eq 'quit') { return 'quit' }
        if ("$pick" -eq 'back') { return }
        $at = [int]$pick
        $item = $items[$at]
        $wait = Wait-AppsClosed 'ADD-IN SETUP > Remove' @($item.App)
        if ($wait -eq 'quit') { return 'quit' }
        if ($wait -eq 'back') { continue }
        # Read again: an app closed while waiting may have rewritten its entries
        $regItems = @(Get-RegItems)
        Clear-Host
        Write-Banner 'ADD-IN SETUP > Remove'
        Say-More "$($item.Name)  ($($item.Tag))" 'White'
        if ($item.Kind -eq 'file') { Say "  $($item.Path)" 'Gray' } else { Say "  $(Join-Path $item.RegPath $item.RegName)" 'Gray' }
        Say ''
        # Kept or removed: straight back to the list. Only a failure stops
        if (-not (Read-Confirm "Remove $($item.Name)?")) { Say-Cancelled 'Nothing removed.'; continue }
        if (Remove-Addin $item $regItems) { $done = "$($item.Name) removed"; continue }
        $next = Read-Footer -Again 'Remove'
        if ($next -eq '0') { return 'quit' }
        if ($next -eq '2') { return }
    }
}

# =====================================================================
#  MENU
# =====================================================================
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
$Settings = Import-Settings
$last = ''
while ($true) {
    $found = @(Get-LocalAddins).Count
    $installed = @(Get-InstalledAddins @(Get-RegItems)).Count
    Write-Banner 'ADD-IN SETUP'
    Say "  Version $Version" 'Gray'
    Write-Host ''
    Write-Option '1' "Install   [$found in $([IO.Path]::GetFileName((Get-AddinFolder).TrimEnd('\')))]"
    Write-Option '2' "Remove    [$installed installed]"
    Write-Option '3' 'Settings'
    Write-Option '0' 'Exit'
    Write-Host ''
    $choice = Read-MenuKey 'Choose 0-3' '0123' $last
    if ($choice -eq '0') { break }
    $result = switch ($choice) {
        '1' { Invoke-Install }
        '2' { Invoke-Remove }
        '3' { Show-Settings }
    }
    if (@($result) -contains 'quit') { break }
    if ($choice -ne '3') { $last = $choice }
    Clear-Host
}

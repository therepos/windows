# irm "https://github.com/therepos/windows/raw/main/apps/zipper.ps1?$(Get-Random)" | iex
# Purpose: Zip files into a password-protected 7z (auto-split over 500 MB) or unzip one, split sets included
# =============================================================================
# Usage:
#   1 = Zip        files or folders -> YYYYMMDD-HHMMSS (no extension); over the split size -> .001, .002, ...
#   2 = Unzip      an archive or any part of a split set -> <name>-extracted (a new <name>-extracted (2) when it exists)
#   3 = Settings   password, save-to folder, split size, and the 'zipper' shortcut (local copy in %LOCALAPPDATA%\zipper)
#   0 = Exit
#
# Note:
#   Password asked once, saved encrypted for this Windows user. Defaults: saved next to the file, split at 500 MB
#   Uses an installed 7-Zip, else downloads 7za.exe into %LOCALAPPDATA%\zipper (no admin)
# =============================================================================

$Version         = '2027.01.02.2'
$DefaultSplitMB  = 500
$ScriptUrl = 'https://github.com/therepos/windows/raw/main/apps/zipper.ps1'
$ToolDir         = Join-Path $env:LOCALAPPDATA 'zipper'
$ExtraUrl        = 'https://www.7-zip.org/a/7z2409-extra.7z'
$SevenZrUrl      = 'https://www.7-zip.org/a/7zr.exe'

$ProgressPreference = 'SilentlyContinue'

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

function Format-Size([double]$bytes) {
    if ($bytes -ge 1GB) { return '{0:N1} GB' -f ($bytes / 1GB) }
    if ($bytes -ge 1MB) { return '{0:N0} MB' -f ($bytes / 1MB) }
    return '{0:N0} KB' -f [Math]::Ceiling($bytes / 1KB)
}

# =====================================================================
#  7-ZIP: installed copy, else standalone 7za.exe in %LOCALAPPDATA%
# =====================================================================
function Find-SevenZip {
    foreach ($p in "$env:ProgramFiles\7-Zip\7z.exe", "${env:ProgramFiles(x86)}\7-Zip\7z.exe") {
        if ($p -and (Test-Path -LiteralPath $p)) { return $p }
    }
    foreach ($name in '7z', '7za', '7zz') {
        $cmd = Get-Command $name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($cmd) { return $cmd.Path }
    }
    foreach ($p in (Join-Path $ToolDir 'x64\7za.exe'), (Join-Path $ToolDir '7za.exe')) {
        if (Test-Path -LiteralPath $p) { return $p }
    }
    return $null
}

function Get-SevenZip {
    $found = Find-SevenZip
    if ($found) { return $found }

    Say ""
    Say "  7-Zip not found. Downloading the standalone version (about 2 MB, no admin)..." 'Gray'
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        New-Item -ItemType Directory -Path $ToolDir -Force | Out-Null
        $sevenZr = Join-Path $ToolDir '7zr.exe'
        $extra   = Join-Path $ToolDir 'extra.7z'
        Invoke-WebRequest -Uri $SevenZrUrl -OutFile $sevenZr -UseBasicParsing
        Invoke-WebRequest -Uri $ExtraUrl   -OutFile $extra   -UseBasicParsing
        & $sevenZr x $extra "-o$ToolDir" -y | Out-Null
        Remove-Item -LiteralPath $extra, $sevenZr -Force -ErrorAction SilentlyContinue
    } catch {
        Say "  7-Zip not downloaded: $($_.Exception.Message)" 'Red'
    }
    $exe = if ([Environment]::Is64BitOperatingSystem) { Join-Path $ToolDir 'x64\7za.exe' } else { Join-Path $ToolDir '7za.exe' }
    if (-not (Test-Path -LiteralPath $exe)) { $exe = Join-Path $ToolDir '7za.exe' }
    if (Test-Path -LiteralPath $exe) { Say "  7-Zip ready." 'Green'; return $exe }
    Say "  Could not get 7-Zip. Install it from https://www.7-zip.org and run this again." 'Red'
    return $null
}

# Quote one argument for a Windows command line (CommandLineToArgvW rules)
function ConvertTo-Arg([string]$s) {
    if ($s -and $s -notmatch '[\s"]') { return $s }
    $s = $s -replace '(\\*)"', '$1$1\"'
    $s = $s -replace '(\\+)$', '$1$1'
    return '"' + $s + '"'
}

# Run 7-Zip with its progress shown live; return exit code, the most useful error line and the log
# Exit 1 is a warning (some files skipped or in use), 2 and up a failure
$SevenZipLog = Join-Path $ToolDir '7zip.log'
function Invoke-SevenZip([string[]]$Arguments) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName  = $SevenZip
    $all = @($Arguments[0], '-bso0', '-bsp1') + @($Arguments | Select-Object -Skip 1)
    $psi.Arguments = ($all | ForEach-Object { ConvertTo-Arg $_ }) -join ' '
    $psi.UseShellExecute       = $false
    $psi.RedirectStandardError = $true
    $p = [Diagnostics.Process]::Start($psi)
    $errTask = $p.StandardError.ReadToEndAsync()
    $p.WaitForExit()
    $lines = @($errTask.Result -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $err = ($lines | Where-Object { $_ -match 'password' } | Select-Object -First 1)
    if (-not $err) { $err = $lines | Where-Object { $_ -match 'missing volume|unexpected end' } | Select-Object -First 1 }
    if (-not $err) { $err = $lines | Where-Object { $_ -match 'cannot|can not|^ERROR' } | Select-Object -First 1 }
    if (-not $err -and $lines) { $err = $lines[-1] }
    try {
        New-Item -ItemType Directory -Path $ToolDir -Force -ErrorAction Stop | Out-Null
        [IO.File]::WriteAllLines($SevenZipLog, [string[]]$lines)
    } catch {}
    [pscustomobject]@{ Code = $p.ExitCode; Error = "$err" }
}

# =====================================================================
#  INPUT HELPERS
# =====================================================================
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

# Test-Path that never prints an error, e.g. for text that is not one path ("a" "b")
function Test-PathQuiet([string]$path, [string]$type = 'Any') {
    if (-not $path) { return $false }
    try { Test-Path -LiteralPath $path -PathType $type -ErrorAction Stop } catch { $false }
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

function ConvertFrom-Secure($secure) {
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try { [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
}

# =====================================================================
#  SETTINGS  (%LOCALAPPDATA%\zipper\settings.json)
# =====================================================================
$SettingsFile = Join-Path $ToolDir 'settings.json'

function Import-Settings {
    $s = [pscustomobject]@{ Password = $null; OutDir = $null; SplitMB = $DefaultSplitMB }
    try {
        $saved = Get-Content -LiteralPath $SettingsFile -Raw -ErrorAction Stop | ConvertFrom-Json
        if ($saved.Password) { $s.Password = [string]$saved.Password }
        if ($saved.OutDir)   { $s.OutDir   = [string]$saved.OutDir }
        if ($null -ne $saved.SplitMB) { $s.SplitMB = [int]$saved.SplitMB }
    } catch {}
    return $s
}

function Export-Settings {
    try {
        New-Item -ItemType Directory -Path $ToolDir -Force | Out-Null
        $Settings | ConvertTo-Json | Set-Content -LiteralPath $SettingsFile -Encoding UTF8 -ErrorAction Stop
    } catch { Say "  Could not save settings: $($_.Exception.Message)" 'Red' }
}

# Saved password is DPAPI-encrypted: only this Windows user on this PC can read it
function Get-Password([switch]$Confirm) {
    if ($Settings.Password) {
        try { return ConvertFrom-Secure ($Settings.Password | ConvertTo-SecureString) } catch {}
    }
    # First use: ask once, save it (encrypted) for next time
    Say ""
    Say-More "Zip password needed once, then remembered." 'Cyan'
    while ($true) {
        $s = Read-Ask 'Zip password (blank = menu)' -AsSecureString
        if ($s.Length -eq 0) { return $null }
        if ($Confirm -and (ConvertFrom-Secure (Read-Ask 'Confirm password' -AsSecureString)) -cne (ConvertFrom-Secure $s)) {
            Say "  Passwords differ, try again." 'Yellow'
            continue
        }
        $Settings.Password = $s | ConvertFrom-SecureString
        Export-Settings
        return (ConvertFrom-Secure $s)
    }
}

function Test-Writable([string]$dir) {
    try {
        $probe = Join-Path $dir ([IO.Path]::GetRandomFileName())
        [IO.File]::WriteAllText($probe, '')
        Remove-Item -LiteralPath $probe -Force -ErrorAction SilentlyContinue
        return $true
    } catch { return $false }
}

# The set folder, else the folder holding the dropped item (a drive root itself); Downloads when that cannot be written
function Get-OutputDir([string]$source) {
    $dir = if ($Settings.OutDir) { $Settings.OutDir } else { [IO.Path]::GetDirectoryName($source) }
    if (-not $dir) { $dir = $source }
    if ($dir) {
        New-Item -ItemType Directory -Path $dir -Force -ErrorAction SilentlyContinue | Out-Null
        if ((Test-Path -LiteralPath $dir -PathType Container) -and (Test-Writable $dir)) { return $dir }
    }
    Say "  Cannot use '$dir' - saving to Downloads instead." 'Yellow'
    return (Get-DownloadsFolder)
}

function Set-PasswordSetting {
    Say ""
    while ($true) {
        $s = Read-Ask 'New password (blank = keep current)' -AsSecureString
        if ($s.Length -eq 0) { Say-Cancelled 'Password unchanged.'; return }
        $c = Read-Ask 'Confirm password' -AsSecureString
        if ((ConvertFrom-Secure $c) -ceq (ConvertFrom-Secure $s)) {
            $Settings.Password = $s | ConvertFrom-SecureString
            $script:SayWarned = $false
            return
        }
        Say "  Passwords differ, try again." 'Yellow'
    }
}

function Set-OutDirSetting {
    Say ""
    while ($true) {
        $answer = Read-Ask "Save to folder (blank = same folder as the file)"
        if ([string]::IsNullOrWhiteSpace($answer)) { $Settings.OutDir = $null; $script:SayWarned = $false; return }
        $path = [Environment]::ExpandEnvironmentVariables($answer.Trim().Trim('"').Trim("'"))
        New-Item -ItemType Directory -Path $path -Force -ErrorAction SilentlyContinue | Out-Null
        if (Test-PathQuiet $path 'Container') {
            $Settings.OutDir = (Resolve-Path -LiteralPath $path).ProviderPath
            $script:SayWarned = $false
            return
        }
        Say "  Cannot use '$path'. Try another folder." 'Yellow'
    }
}

function Set-SplitSetting {
    Say ""
    while ($true) {
        $answer = "$(Read-Ask "Split into parts of how many MB? (0 = never split, blank = $DefaultSplitMB)")".Trim()
        if (-not $answer) { $answer = "$DefaultSplitMB" }
        $mb = 0
        if ([int]::TryParse($answer, [ref]$mb) -and $mb -ge 0) {
            $Settings.SplitMB = $mb
            $script:SayWarned = $false
            return
        }
        Say "  Type a whole number, e.g. 500." 'Yellow'
    }
}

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

function Show-Settings {
    $labels = @{ '1' = 'Set password'; '2' = 'Set output location'; '3' = 'Set split size'; '4' = 'Shortcut' }
    $k = ''
    while ($true) {
        $pw    = if ($Settings.Password) { 'saved' } else { 'not set' }
        $out   = if ($Settings.OutDir) { $Settings.OutDir } else { 'same as file' }
        $split = if ($Settings.SplitMB -gt 0) { "$($Settings.SplitMB) MB" } else { 'never' }
        $short = if (Test-Shortcut) { 'on' } else { 'off' }
        Clear-Host
        Write-Banner 'ZIPPER > Settings'
        Write-Option '1' "Set password          [$pw]"
        Write-Option '2' "Set output location   [$out]"
        Write-Option '3' "Set split size        [$split]"
        Write-Option '4' "Shortcut              [$short]  zipper"
        Write-Option '5' 'Back'
        Write-Option '0' 'Exit'
        Write-Host ''
        $k = Read-MenuKey 'Choose 0-4' '012345' $k
        if ($k -eq '5') { return 'back' }
        if ($k -eq '0') { return 'quit' }
        Clear-Host
        Write-Banner "ZIPPER > Settings > $($labels[$k])"
        switch ($k) {
            '1' { Set-PasswordSetting; Export-Settings }
            '2' { Set-OutDirSetting;   Export-Settings }
            '3' { Set-SplitSetting;    Export-Settings }
            '4' { Switch-Shortcut }
        }
        if ((Read-Footer -Stay) -eq '0') { return 'quit' }
    }
}

# Dropping files into the console pastes them on one line, quoted when they contain spaces
function Split-Dropped([string]$line) {
    $line = $line.Trim()
    $whole = $line.Trim('"').Trim("'")
    if ($whole -notmatch '["'']' -and (Test-PathQuiet $whole)) { return , $whole }
    [regex]::Matches($line, '"([^"]+)"|''([^'']+)''|(\S+)') | ForEach-Object {
        $_.Groups[1].Value + $_.Groups[2].Value + $_.Groups[3].Value
    }
}

function Read-DroppedPaths([string]$What, [scriptblock]$Resolve) {
    $items = New-Object System.Collections.Generic.List[string]
    Say ""
    Say-More "Drop $What here, one or many, then a blank line (blank = menu):" 'Cyan'
    while ($true) {
        Write-Ask; Write-Host '> ' -NoNewline
        $line = [Console]::ReadLine()
        # Blank with nothing dropped returns an empty list: back to the menu
        if ([string]::IsNullOrWhiteSpace($line)) { return $items.ToArray() }
        foreach ($raw in Split-Dropped $line) {
            $p = & $Resolve $raw
            if (-not $p) { Say-More "  not found: $raw" 'Red' }
            elseif ($items -notcontains $p) { $items.Add($p); Say-More "  + $(Split-Path $p -Leaf)" 'Green' }
        }
    }
}

# =====================================================================
#  OPTION 1 - ZIP
# =====================================================================
function Invoke-Zip {
    # @(): one dropped item would come back as a string, and [0] its first letter
    $targets = @(Read-DroppedPaths 'files or folders' {
        param($raw)
        $p = [Environment]::ExpandEnvironmentVariables($raw)
        if (Test-PathQuiet $p) { (Resolve-Path -LiteralPath $p).ProviderPath }
    })
    if (-not $targets.Count) { return 'back' }
    $password = Get-Password -Confirm
    if (-not $password) { return 'back' }
    $outDir   = Get-OutputDir $targets[0]
    $SplitMB  = $Settings.SplitMB

    $total = 0
    foreach ($t in $targets) {
        if (Test-Path -LiteralPath $t -PathType Container) {
            $total += (Get-ChildItem -LiteralPath $t -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum
        } else {
            $total += (Get-Item -LiteralPath $t -Force).Length
        }
    }
    $split = $SplitMB -gt 0 -and $total -gt ($SplitMB * 1MB)

    # Unique name: 7-Zip would otherwise add to an archive made in the same second
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $base  = Join-Path $outDir $stamp
    for ($n = 2; Get-ChildItem -LiteralPath $outDir -Filter "$(Split-Path $base -Leaf)*" -ErrorAction SilentlyContinue; $n++) {
        $base = Join-Path $outDir "$stamp-$n"
    }
    $args7z = @('a', '-t7z', "-p$password", '-mhe=on', '-mx=5')
    if ($split) { $args7z += "-v${SplitMB}m" }
    $args7z += "$base.7z"
    $args7z += $targets

    Say ""
    Say "  $($targets.Count) item(s), $(Format-Size $total) before compression." 'Gray'
    if ($split) { Say "  Over $SplitMB MB - will split into $SplitMB MB parts." 'Gray' }
    Say "  Zipping..." 'Gray'
    $r = Invoke-SevenZip $args7z
    if ($r.Code -ge 2) {
        Get-ChildItem -LiteralPath $outDir -Filter "$(Split-Path $base -Leaf).7z*" | Remove-Item -Force -ErrorAction SilentlyContinue
        Say "  Not zipped: $($r.Error)" 'Red'
        return
    }

    # Name the result: one file -> no extension; several parts -> .001, .002, ...
    $leaf  = Split-Path $base -Leaf
    $parts = @(Get-ChildItem -LiteralPath $outDir -Filter "$leaf.7z.*" | Where-Object { $_.Name -match '\.\d{3}$' } | Sort-Object Name)
    if ($parts.Count -gt 1) {
        foreach ($f in $parts) { Rename-Item -LiteralPath $f.FullName -NewName ($leaf + $f.Extension) }
        $saved = @(Get-ChildItem -LiteralPath $outDir -Filter "$leaf.*" | Where-Object { $_.Name -match '\.\d{3}$' } | Sort-Object Name)
    } else {
        $single = if ($parts.Count -eq 1) { $parts[0].FullName } else { "$base.7z" }
        Rename-Item -LiteralPath $single -NewName $leaf
        $saved = @(Get-Item -LiteralPath $base)
    }

    Say ""
    Say "  Completed: $($saved.Count) file(s) saved" 'Green'
    foreach ($f in $saved) { Say-More ("{0}  ({1})" -f $f.FullName, (Format-Size $f.Length)) 'Gray' -Whole }
    if ($r.Code -eq 1) { Say "  Some files were skipped. Details: $SevenZipLog" 'Yellow' }
    if ($saved.Count -gt 1) { Say "  Keep all parts together in one folder to unzip." 'Gray' }
}

# =====================================================================
#  OPTION 2 - UNZIP
# =====================================================================

# A dropped item -> the file to hand to 7-Zip (part .001 for split sets)
function Resolve-Archive([string]$raw) {
    $p = [Environment]::ExpandEnvironmentVariables($raw)
    foreach ($c in $p, "$p.7z", "$p.001") {
        if (Test-PathQuiet $c 'Leaf') { $p = (Resolve-Path -LiteralPath $c).ProviderPath; break }
    }
    if (-not (Test-PathQuiet $p 'Leaf')) { return $null }
    if ($p -match '^(.*)\.(\d{3})$') { return "$($Matches[1]).001" }
    return $p
}

# For a .001 path: check the set has no gaps; return a problem message or $null
function Test-SplitSet([string]$first) {
    $base = $first.Substring(0, $first.Length - 4)
    $dir  = Split-Path $base -Parent
    $leaf = Split-Path $base -Leaf
    $nums = @(Get-ChildItem -LiteralPath $dir -File |
        Where-Object { $_.Name.Length -eq $leaf.Length + 4 -and $_.Name.StartsWith("$leaf.", [StringComparison]::OrdinalIgnoreCase) -and $_.Name -match '\.(\d{3})$' } |
        ForEach-Object { [int]$_.Name.Substring($_.Name.Length - 3) } | Sort-Object)
    if (-not $nums -or $nums[0] -ne 1) { return "part 001 is missing" }
    $missing = @(1..$nums[-1] | Where-Object { $nums -notcontains $_ } | ForEach-Object { '{0:D3}' -f $_ })
    if ($missing) { return "part(s) $($missing -join ', ') missing (found up to $('{0:D3}' -f $nums[-1]))" }
    Say "  $leaf - split set of $($nums.Count) part(s)" 'Gray'
    return $null
}

function Invoke-Unzip {
    $archives = @(Read-DroppedPaths 'archives' { param($raw) Resolve-Archive $raw })
    if (-not $archives.Count) { return 'back' }
    $password = Get-Password
    if (-not $password) { return 'back' }
    Say ""

    $ok = 0
    $skipped = 0
    foreach ($arc in $archives) {
        $name = Split-Path $arc -Leaf
        $stem = $name -replace '\.001$', '' -replace '\.7z$', ''
        if ($arc -match '\.001$') {
            $problem = Test-SplitSet $arc
            if ($problem) { Say "  $stem not extracted: $problem" 'Red'; continue }
        }
        # A new folder each time, so files edited after an earlier unzip are never overwritten
        $destBase = Join-Path (Get-OutputDir $arc) "$stem-extracted"
        $dest = $destBase
        for ($n = 2; Test-PathQuiet $dest; $n++) { $dest = "$destBase ($n)" }
        New-Item -ItemType Directory -Path $dest -Force | Out-Null

        for ($attempt = 1; $attempt -le 4; $attempt++) {
            Say "  Extracting $stem..." 'Gray'
            $r = Invoke-SevenZip @('x', "-p$password", '-y', "-o$dest", $arc)
            if ($r.Code -eq 0) { $ok++; Say "  $stem -> $dest" 'Green'; break }
            if ($r.Code -eq 1) {
                $ok++
                Say "  $stem -> $dest" 'Green'
                Say "  Some files were skipped. Details: $SevenZipLog" 'Yellow'
                break
            }
            if ($r.Error -notmatch 'password' -or $attempt -eq 4) { Say "  $stem not extracted: $($r.Error)" 'Red'; break }
            $s = Read-Ask "Wrong password, try again ($attempt/3, blank = skip)" -AsSecureString
            if ($s.Length -eq 0) { $skipped++; Say "  Skipped $stem" 'Gray'; break }
            $password = ConvertFrom-Secure $s
        }
        if (-not (Get-ChildItem -LiteralPath $dest -Force -ErrorAction SilentlyContinue)) {
            Remove-Item -LiteralPath $dest -Force -ErrorAction SilentlyContinue
        }
    }
    if ($skipped -eq $archives.Count) { Say-Cancelled 'Nothing extracted.'; return }
    Say ""
    Say "  Completed: $ok extracted$(if ($ok -lt $archives.Count) { ", $($archives.Count - $ok) not extracted" })" $(if ($ok -eq $archives.Count) { 'Green' } else { 'Yellow' })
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
$Settings = Import-Settings
Show-FolderLeft $(if ($Settings.OutDir -and (Test-PathQuiet $Settings.OutDir 'Container')) { $Settings.OutDir } else { Get-DownloadsFolder })
Clear-Host
$SevenZip = $null
$last     = ''
$labels = @{ '1' = 'Zip'; '2' = 'Unzip' }
while ($true) {
    Write-Banner 'ZIPPER'
    Say "  Version $Version" 'Gray'
    Write-Host ''
    Write-Option '1' 'Zip'
    Write-Option '2' 'Unzip'
    Write-Option '3' 'Settings'
    Write-Option '0' 'Exit'
    Write-Host ''
    $choice = Read-MenuKey 'Choose 0-3' '0123' $last
    if ($choice -eq '0') { break }
    if ($choice -eq '3') {
        if (@(Show-Settings) -contains 'quit') { break }
        Clear-Host
        continue
    }
    $last = $choice
    # The footer offers the same action again: 1 = again, 2 = menu, 0 = exit
    do {
        Clear-Host
        Write-Banner "ZIPPER > $($labels[$choice])"
        if (-not $SevenZip) { $SevenZip = Get-SevenZip }
        if ($SevenZip) {
            $nav = if ($choice -eq '1') { @(Invoke-Zip) } else { @(Invoke-Unzip) }
            # Blank at the first prompt goes back to the menu, with no footer
            if ($nav -contains 'back') { $next = '2'; break }
        }
        $next = Read-Footer -Again $labels[$choice]
    } while ($next -eq '1')
    if ($next -eq '0') { break }
    Clear-Host
}

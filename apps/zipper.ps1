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

$Version         = '2027.01.03.2'
$DefaultSplitMB  = 500
$ScriptUrl = 'https://github.com/therepos/windows/raw/main/apps/zipper.ps1'
$ToolDir         = Join-Path $env:LOCALAPPDATA 'zipper'
$ExtraUrl        = 'https://www.7-zip.org/a/7z2409-extra.7z'
$SevenZrUrl      = 'https://www.7-zip.org/a/7zr.exe'

$ProgressPreference = 'SilentlyContinue'

# >>> say
function Say($msg, $color = 'Gray', [int]$In = 0) {
    if ($script:SayHidden) { return }
    if ($script:LiveOn) { Clear-LiveLine }
    # A result starts right under its title, with no blank line between them
    if ("$msg" -eq '' -and $script:TitleEnd) { try { if ([Console]::CursorTop -eq $script:TitleEnd) { return } } catch {} }
    if ("$color" -in 'Yellow', 'Red') { $script:SayWarned = $true }
    $tag = @{ Green = ' OK '; Yellow = 'WARN'; Red = 'FAIL'; Gray = 'INFO' }["$color"]
    if ($tag -and "$msg" -match '^  \S') {
        Write-Host "[$tag] " -ForegroundColor $color -NoNewline
        Write-Under "$msg".Substring(2) $In
    } else { Write-Host $msg -ForegroundColor $color }
}
# A line that goes on from the message above it, under its text: Say '  3 drives found' 'Green'; Say-More 'Largest: D:'. A
# list or a heading beside messages too (Say-More '  - D:'). -Whole: never cut, for a path or command to copy
function Say-More($msg, [switch]$Whole, [switch]$NoNewline, [int]$In = 0) {
    if ($script:SayHidden) { return }
    if ($script:LiveOn) { Clear-LiveLine }
    Write-Host (' ' * 7) -NoNewline
    if ($Whole -or $NoNewline) { Write-Host $msg -NoNewline:$NoNewline } else { Write-Under "$msg" $In }
}
# A message whose result is a list: its first item beside the heading, the rest lined up under it, one to a line:
# Say-List 'Skills:' $names 'Green'. Without a colour it has no tag. -Width lines up the lists of several headings
function Say-List([string]$Head, [string[]]$Items, [string]$Color = '', [int]$Width = 0) {
    $head = $Head.PadRight($Width) + ' '
    $text = $head + (@($Items) -join ("`n" + ' ' * $head.Length))
    if ($Color) { Say "  $text" $Color $head.Length } else { Say-More $text -In $head.Length }
}
# Text that starts under a message's text, 7 in. Wider than the screen it goes on under itself, cut at a space: past the
# spaces in front of it and the "1. " or "- " of a list, or In for the first line. A line of its own in the text starts there too.
function Write-Under([string]$Text, [int]$In = 0) {
    $w = (Get-ScreenWidth) - 7
    $gap = ''
    foreach ($line in ($Text -split '\r?\n')) {
        $line = $line.TrimEnd(' ')
        $left = ' ' * $(if ($In) { $In } else { [regex]::Match($line, '^ *(\d+\. +|- +)?').Length })
        $In = 0
        if ($left.Length -ge $w / 2) { $left = '' }
        while ($line.Length -gt $w) {
            $at = $line.Substring(0, $w + 1).LastIndexOf(' ')
            $cut = $line.Substring(0, $(if ($at -gt $left.Length) { $at } else { $w }))
            Write-Host "$gap$cut"; $gap = ' ' * 7
            $line = $left + $line.Substring($cut.Length).TrimStart(' ')
        }
        Write-Host "$gap$line"; $gap = ' ' * 7
    }
}
# A screen is 79 wide, or as wide as a narrower window: titles, rules and messages all keep to it
function Get-ScreenWidth {
    $w = try { [Console]::WindowWidth - 1 } catch { 79 }
    if ($w -lt 40 -or $w -gt 79) { $w = 79 }
    $w
}
# The [ASK?] tag in front of every question and typed value, where the tag of a message comes (Read-Ask, menukey block)
function Write-Ask { if ($script:LiveOn) { Clear-LiveLine }; Write-Host '[ASK?]' -ForegroundColor Magenta -NoNewline; Write-Host ' ' -NoNewline }
function Get-ConsoleWidth { try { [Math]::Max(40, [Console]::WindowWidth - 1) } catch { 79 } }
function Format-Elapsed([TimeSpan]$Elapsed) { '{0}:{1:00}' -f [int][Math]::Floor($Elapsed.TotalMinutes), $Elapsed.Seconds }
# The one live line, redrawn in place while something runs: "[ /  ] 3 of 7  Label  0:15". The next message clears it
$script:LiveFrame = 0; $script:LiveOn = $false
# Not in a hidden run, nor in PowerShell ISE, which cannot redraw a line
function Test-LiveLine { -not ($script:SayHidden -or $script:ProgressHidden -or $Host.Name -like '*ISE*') }
function Write-LiveLine([string]$Text, $Elapsed = $null) {
    if (-not (Test-LiveLine)) { return }
    $spin = ('|', '/', '-', '\')[$script:LiveFrame % 4]
    $script:LiveFrame++; $script:LiveOn = $true
    $time = if ($null -ne $Elapsed) { '  ' + (Format-Elapsed $Elapsed) } else { '' }
    $room = (Get-ConsoleWidth) - 7 - $time.Length
    if ($Text.Length -gt $room) { $Text = $Text.Substring(0, $room) }
    Write-Host "`r[ $spin  ] " -ForegroundColor Cyan -NoNewline
    Write-Host $Text -NoNewline
    Write-Host ($time + (' ' * ($room - $Text.Length))) -ForegroundColor DarkGray -NoNewline
}
function Clear-LiveLine {
    $script:LiveOn = $false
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

    Say '  7-Zip not found, so its standalone version (about 2 MB) is downloaded' 'Gray'
    Write-LiveLine 'Downloading 7-Zip'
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
    if (Test-Path -LiteralPath $exe) { Say "  7-Zip ready" 'Green'; return $exe }
    Say "  Could not get 7-Zip. Install it from https://www.7-zip.org first." 'Red'
    return $null
}

# Quote one argument for a Windows command line (CommandLineToArgvW rules)
function ConvertTo-Arg([string]$s) {
    if ($s -and $s -notmatch '[\s"]') { return $s }
    $s = $s -replace '(\\*)"', '$1$1\"'
    $s = $s -replace '(\\+)$', '$1$1'
    return '"' + $s + '"'
}

# 7-Zip redraws one line, such as ' 45% 12 + a.docx': its last whole one stands beside the label, as '45%  a.docx'
function Show-SevenZipProgress([string]$Label, $Reader, $Watch) {
    $buf = New-Object char[] 4096
    $rest = ''; $at = ''; $next = 250
    $read = $Reader.ReadAsync($buf, 0, $buf.Length)
    try {
        while ($true) {
            if ($read.Wait(250)) {
                if (-not $read.Result) { break }
                $parts = @(($rest + [string]::new($buf, 0, $read.Result)) -split '[\b\r\n]+')
                $rest = $parts[-1]
                foreach ($part in ($parts | Select-Object -SkipLast 1)) {
                    if ($part -match '^ *(\d+%)(?: +\d+)?(?: +[^ \d] +(.+?))? *$') { $at = "  $($Matches[1])$(if ($Matches[2]) { "  $($Matches[2])" })" }
                }
                $read = $Reader.ReadAsync($buf, 0, $buf.Length)
            }
            if ($Watch.ElapsedMilliseconds -ge $next) { Write-LiveLine "$Label$at" $Watch.Elapsed; $next = $Watch.ElapsedMilliseconds + 250 }
        }
    } finally { Clear-LiveLine }
}

# Run 7-Zip, its progress in the live line; return exit code, the most useful error line and the log
# Exit 1 is a warning (some files skipped or in use), 2 and up a failure
$SevenZipLog = Join-Path $ToolDir '7zip.log'
function Invoke-SevenZip([string]$Label, [string[]]$Arguments) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName  = $SevenZip
    $all = @($Arguments[0], '-bso0', '-bsp1') + @($Arguments | Select-Object -Skip 1)
    $psi.Arguments = ($all | ForEach-Object { ConvertTo-Arg $_ }) -join ' '
    $psi.UseShellExecute       = $false
    $psi.RedirectStandardError  = $true
    $psi.RedirectStandardOutput = $true
    $sw = [Diagnostics.Stopwatch]::StartNew()
    Write-LiveLine $Label $sw.Elapsed
    $p = [Diagnostics.Process]::Start($psi)
    $errTask = $p.StandardError.ReadToEndAsync()
    Show-SevenZipProgress $Label $p.StandardOutput $sw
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
# The path to write an output file to: a second file in the same minute gets ' (2)' instead of replacing the first
function Get-FreeFile([string]$Path) {
    $base = Join-Path ([IO.Path]::GetDirectoryName($Path)) ([IO.Path]::GetFileNameWithoutExtension($Path))
    $free = $Path
    for ($n = 2; [IO.File]::Exists($free) -or [IO.Directory]::Exists($free); $n++) { $free = "$base ($n)$([IO.Path]::GetExtension($Path))" }
    return $free
}
# <<< downloads

# Test-Path that never prints an error, e.g. for text that is not one path ("a" "b")
function Test-PathQuiet([string]$path, [string]$type = 'Any') {
    if (-not $path) { return $false }
    try { Test-Path -LiteralPath $path -PathType $type -ErrorAction Stop } catch { $false }
}

# >>> menukey
# The menu being built by Write-Option; Read-Menu draws it
$script:MenuRows = New-Object System.Collections.ArrayList
$script:MenuHead = $null
# Until then a menu ignores an Enter typed out of habit after a row that leads straight to it
$script:MenuHush = [DateTime]::MinValue
# PowerShell ISE reads no single key: answers are typed there, and Back is < and Enter
$script:MenuTyped = $Host.Name -like '*ISE*'
# The key that shows beside Back
$script:BackKey = if ($script:MenuTyped) { '<' } else { 'Esc' }
# The last question was left with Esc
$script:AskBack = $false
# A fact that the row of a switch does not show: under the title of the next menu, once
$script:MenuNote = ''
function Say-Above([string]$Text) { $script:MenuNote = $Text }
# The title of a screen. The main menu's (the one without ' > ') shows the version after it
function Write-Banner([string]$Title) {
    $script:MenuRows.Clear(); $script:MenuHead = $null
    $script:SayWarned = $false; $script:MenuStay = $false; $script:AskBack = $false
    $line = '=' * (Get-ScreenWidth)
    Write-Host ''
    Write-Host $line -ForegroundColor Cyan
    Write-Host "  $Title" -ForegroundColor Cyan -NoNewline
    Write-Host $(if ($Version -and $Title -notmatch ' > ') { "  v$Version" }) -ForegroundColor DarkGray
    Write-Host $line -ForegroundColor Cyan
    $script:TitleEnd = try { [Console]::CursorTop } catch { 0 }
}
# One row of a menu: 'Update', or 'label|value' ('Port|8080', 'Shortcut|[on]  zipper'). Key '--' is a heading for the
# rows after it, which are keyed a, b, c ...; with no row before it, it is not drawn
function Write-Option([string]$Key, [string]$Text) {
    if ($Key -eq '--') { $script:MenuHead = $Text; return }
    $label, $value = $Text.Split([char[]]'|', 2)
    $show = switch ($label) { 'Back' { $script:BackKey } 'More' { '>' } default { $Key } }
    [void]$script:MenuRows.Add([pscustomobject]@{ Key = $Key; Show = $show; Text = $label; Value = "$value"; Head = $script:MenuHead; Up = 0 })
    $script:MenuHead = $null
}
# The keys a menu takes, as its prompt says them: 0-4, 0-9, a-c, and 0-2 or a-f with lettered rows under a heading
function Get-MenuRange($Rows) {
    $keys = @($Rows | Where-Object { $_.Show -eq $_.Key } | ForEach-Object { $_.Key })
    $num = @($keys | Where-Object { $_ -match '\d' }); $abc = @($keys | Where-Object { $_ -match '[a-z]' })
    $range = if ($num.Count) { "0-$($num[-1])" } else { '0' }
    if ($abc.Count) {
        $range += if (@($Rows | Where-Object { $null -ne $_.Head }).Count) { ' or a' } else { ', a' }
        if ($abc.Count -gt 1) { $range += "-$($abc[-1])" }
    }
    $range
}
# How many rows of a long list fit on one page beside that many other rows: 5 to 26, one letter each
function Get-MenuPage([int]$Others) {
    $h = try { [Console]::WindowHeight } catch { 0 }
    if ($h -le 0) { return 26 }
    [Math]::Max(5, [Math]::Min(26, $h - 10 - $Others))
}
# Key as a block 5 wide (White on the row that Enter picks, else DarkGray), label, then the value: [on] Green, the rest dimmed
function Write-MenuRow([string]$Show, [string]$Text, [string]$Value = '', [bool]$On = $false) {
    $key = if ($Show.Length -gt 1) { " $Show " } else { "  $Show  " }
    if ($On) { Write-Host $key -BackgroundColor White -ForegroundColor Black -NoNewline }
    else     { Write-Host $key -BackgroundColor DarkGray -ForegroundColor White -NoNewline }
    $label = if ($Value) { $Text.PadRight($script:MenuWidth) } else { $Text }
    Write-Host " $label" -ForegroundColor $(if ($Text -in 'Back', 'More', 'Exit') { 'DarkGray' } else { 'White' }) -NoNewline
    if ($Value) { Write-Host '  ' -NoNewline }
    if ($Value.StartsWith('[on]')) { Write-Host '[on]' -ForegroundColor Green -NoNewline; $Value = $Value.Substring(4) }
    Write-Host $Value -ForegroundColor DarkGray
}
# Draws the rows, then 0; a line sets Back apart from the rows of a list. Up: how far above the prompt a row starts, to redraw it in place
function Show-Menu($Rows, [int]$Cur) {
    $script:MenuWidth = ($Rows | ForEach-Object { $_.Text.Length } | Measure-Object -Maximum).Maximum
    $wide = try { [Math]::Max(1, [Console]::BufferWidth) } catch { 79 }
    $n = 0; $gap = $false
    for ($i = 0; $i -lt $Rows.Count; $i++) {
        $r = $Rows[$i]
        if ($null -ne $r.Head) {
            $gap = $true
            if ($i) {
                Write-Host ''; Write-Host "  $($r.Head)" -ForegroundColor Cyan; Write-Host ('-' * (Get-ScreenWidth)) -ForegroundColor DarkGray
                $n += 3
            }
        } elseif ($gap -and $r.Text -in 'Back', 'More') {
            Write-Host ('-' * (Get-ScreenWidth)) -ForegroundColor DarkGray; $n++; $gap = $false
        }
        $r.Up = $n
        Write-MenuRow $r.Show $r.Text $r.Value ($i -eq $Cur)
        $len = 6 + $(if ($r.Value) { $script:MenuWidth + 2 + $r.Value.Length } else { $r.Text.Length })
        $n += [Math]::Floor(($len - 1) / $wide) + 1
    }
    Write-MenuRow '0' 'Exit'
    Write-Host ''
    foreach ($r in $Rows) { $r.Up = $n + 2 - $r.Up }
}
# Moves the White key from row Old to row New (-1 = none) and shows New's key in the prompt; false if the console cannot
function Move-MenuPick($Rows, [int]$Old, [int]$New, [string]$Prompt) {
    try {
        $y = [Console]::CursorTop
        if ($y -lt $Rows[$New].Up) { return $false }
        foreach ($i in $Old, $New) {
            if ($i -lt 0 -or $y -lt $Rows[$i].Up) { continue }
            [Console]::SetCursorPosition(0, $y - $Rows[$i].Up)
            Write-MenuRow $Rows[$i].Show $Rows[$i].Text $Rows[$i].Value ($i -eq $New)
        }
        [Console]::SetCursorPosition(0, $y)
        Write-Host "  $Prompt [$($Rows[$New].Show)]: " -ForegroundColor White -NoNewline
        return $true
    } catch { return $false }
}
# Draws the menu that Write-Option built and returns the key of the row picked, '0' for Exit. $Default: the key Enter picks
function Read-Menu([string]$Default = '', [switch]$Footer) {
    $rows = @($script:MenuRows)
    $script:MenuRows.Clear(); $script:MenuHead = $null
    $back = @($rows | Where-Object { $_.Text -eq 'Back' }) | Select-Object -First 1
    $more = @($rows | Where-Object { $_.Text -eq 'More' }) | Select-Object -First 1
    $cur = -1
    for ($i = 0; $i -lt $rows.Count; $i++) { if ($rows[$i].Key -eq $Default) { $cur = $i } }
    # A result's rows follow its rule; a menu's rows follow a blank line
    if (-not $Footer) {
        if ($script:MenuNote) {
            # A menu has one status line: under another one the note goes on from it
            $top = try { [Console]::CursorTop } catch { 0 }
            if ($top -eq $script:TitleEnd) { Say "  $script:MenuNote" 'Gray' } else { Say-More $script:MenuNote }
            $script:MenuNote = ''
        }
        Write-Host ''
    }
    Show-Menu $rows $cur
    $prompt = "Choose $(Get-MenuRange $rows)"
    $typed = $script:MenuTyped
    if (-not $typed) { Write-Host "  $prompt$(if ($cur -ge 0) { " [$($rows[$cur].Show)]" }): " -ForegroundColor White -NoNewline }
    while ($true) {
        $pick = $null; $quick = $false
        if (-not $typed) {
            try { $k = [Console]::ReadKey($true) } catch { $typed = $true }   # no keyboard (input redirected)
        }
        if ($typed) {
            $line = if ($script:MenuTyped) { Read-Host "  $prompt$(if ($cur -ge 0) { " [$($rows[$cur].Show)]" })" } else { [Console]::ReadLine() }
            if ($null -eq $line) { throw 'No keyboard input available' }
            $line = $line.Trim()
            if ($line -eq '0') { return '0' }
            $pick = if (-not $line) { if ($cur -ge 0) { $rows[$cur] } } else { @($rows | Where-Object { $line -in $_.Show, $_.Key }) | Select-Object -First 1 }
            if ($pick) { return $pick.Key }
            continue
        }
        $ch = "$($k.KeyChar)".ToLower()
        if ($k.Key -in 'UpArrow', 'DownArrow') {
            $n = if ($k.Key -eq 'UpArrow') { if ($cur -lt 0) { $rows.Count - 1 } else { [Math]::Max(0, $cur - 1) } }
                 else { [Math]::Min($rows.Count - 1, $cur + 1) }
            if ($n -ne $cur -and (Move-MenuPick $rows $cur $n $prompt)) { $cur = $n }
            continue
        }
        if ($ch -eq '0') { $show = '0' }
        elseif ($k.Key -eq 'Enter') {
            if ([DateTime]::Now -lt $script:MenuHush -or $cur -lt 0) { continue }
            $pick = $rows[$cur]
        }
        elseif ($k.Key -eq 'Spacebar') { if ($cur -lt 0) { continue }; $pick = $rows[$cur]; $quick = $true }
        elseif ($k.Key -in 'LeftArrow', 'Escape' -or $ch -eq '<') {
            if (-not $back) { continue }
            $pick = $back
        }
        elseif ($k.Key -eq 'RightArrow' -or $ch -eq '>') { $pick = $more }
        # Back and More have no key of their own, but on a result the number typed out of habit is Back
        else { $pick = @($rows | Where-Object { $_.Key -eq $ch -and ($Footer -or $_.Show -eq $_.Key) }) | Select-Object -First 1 }
        if (-not $pick -and $ch -ne '0') { continue }
        if ($pick) { $show = $pick.Show }
        Write-Host $show
        if (-not $pick) { return '0' }
        # Back, More, Space and on/off rows go straight on; the next menu ignores an Enter typed out of habit instead
        if ($quick -or $pick.Text -in 'Back', 'More' -or $pick.Value -match '^\[(on|off)\]') { $script:MenuHush = [DateTime]::Now.AddMilliseconds(300) }
        else { Clear-TypedKeys }
        return $pick.Key
    }
}
# Drops an Enter typed out of habit, so it does not reach the next prompt
function Clear-TypedKeys([int]$Wait = 300) {
    Start-Sleep -Milliseconds $Wait
    try { while ([Console]::KeyAvailable) { [void][Console]::ReadKey($true) } } catch {}
}
# Esc at a question. An Enter typed after it out of habit picks nothing in the menu that shows next
function Set-AskBack { $script:AskBack = $true; $script:MenuHush = [DateTime]::Now.AddMilliseconds(300) }
# Draws a question, what is typed and Esc Back under it, over what it drew before. -End: without that row, cursor below.
# The last column stays free: consoles differ in where the cursor goes after it
function Show-Ask($Ask, [switch]$End) {
    $w = [Math]::Max(20, [Math]::Min([Console]::BufferWidth, [Console]::WindowWidth) - 1)
    $typed = if ($Ask.Hidden) { '*' * $Ask.Text.Length } else { $Ask.Text }
    $at = $Ask.At
    # Longer than the window: the part that ends at the cursor
    $max = [Math]::Max(10, $w * [Math]::Max(1, [Console]::WindowHeight - 6) - 8 - $Ask.Prompt.Length)
    if ($typed.Length -gt $max) {
        $from = [Math]::Max(0, $at - $max); $at -= $from
        $typed = $typed.Substring($from, [Math]::Min($max, $typed.Length - $from))
    }
    $all = $Ask.Prompt + $typed; $mark = $Ask.Prompt.Length + $at
    $lines = New-Object System.Collections.Generic.List[string]
    $line = New-Object Text.StringBuilder
    $col = 7; $row = 0; $left = 7
    for ($i = 0; $i -le $all.Length; $i++) {
        # Letters such as Chinese ones take two columns
        $n = if ($i -lt $all.Length -and [int]$all[$i] -gt 0x10FF) { $Host.UI.RawUI.LengthInBufferCells("$($all[$i])") } else { 1 }
        if ($col + $n -gt $w) { $lines.Add("$line" + ' ' * ($w - $col)); [void]$line.Clear(); $col = 0 }
        if ($i -eq $mark) { $row = $lines.Count; $left = $col }
        if ($i -lt $all.Length) { [void]$line.Append($all[$i]); $col += $n }
    }
    $lines.Add("$line" + ' ' * ($w - $col))
    try { [Console]::CursorVisible = $false } catch {}
    $fresh = $End -or $lines.Count -ne $Ask.Lines
    [Console]::SetCursorPosition(0, [Math]::Max(0, [Console]::CursorTop - $Ask.Row))
    if ($fresh) {
        if ($Ask.Drawn) {
            for ($i = 1; $i -le $Ask.Drawn; $i++) { [Console]::Write(' ' * $w); if ($i -lt $Ask.Drawn) { [Console]::WriteLine() } }
            [Console]::SetCursorPosition(0, [Math]::Max(0, [Console]::CursorTop - $Ask.Drawn + 1))
        }
        Write-Ask
    } else { [Console]::SetCursorPosition(7, [Console]::CursorTop) }
    $down = $lines.Count - 1
    for ($i = 0; $i -le $down; $i++) { [Console]::Write($lines[$i]); if ($i -lt $down) { [Console]::WriteLine() } }
    if ($End) { [Console]::WriteLine(); return }
    if ($fresh) {
        [Console]::WriteLine(); [Console]::WriteLine()
        Write-MenuRow 'Esc' 'Back'
        $down += 3
        $Ask.Lines = $lines.Count; $Ask.Drawn = $down + 1
    }
    [Console]::SetCursorPosition($left, [Math]::Max(0, [Console]::CursorTop - $down + $row))
    $Ask.Row = $row
    try { [Console]::CursorVisible = $true } catch {}
}
# A question left by Ctrl+C: its row goes, so the prompt does not land on it
function Hide-AskRow($Ask) {
    try {
        if ($Ask.Drawn) {
            [Console]::SetCursorPosition(0, [Console]::CursorTop - $Ask.Row + $Ask.Lines - 1); [Console]::WriteLine()
            $n = $Ask.Drawn - $Ask.Lines
            for ($i = 0; $i -lt $n; $i++) { [Console]::WriteLine(' ' * 15) }
            [Console]::SetCursorPosition(0, [Console]::CursorTop - $n)
        }
    } catch {}
    try { [Console]::CursorVisible = $true } catch {}
}
# Is there a keyboard whose keys can be read one by one
function Test-Keys {
    if ($script:MenuTyped) { return $false }
    try { [void][Console]::KeyAvailable; [void][Console]::CursorTop; $true } catch { $false }
}
# One typed line where no single key can be read; $null is Back: < in PowerShell ISE, or no input left
function Read-Line([string]$Prompt, [string]$Text, [bool]$Secret) {
    if (-not $script:MenuTyped) { Write-Ask; Write-Host $Text -NoNewline; return [Console]::ReadLine() }
    Write-MenuRow '<' 'Back'
    Write-Ask
    $line = if ($Secret) { (New-Object Net.NetworkCredential '', (Read-Host $Prompt -AsSecureString)).Password } else { Read-Host $Prompt }
    if ("$line".Trim() -ne '<') { return "$line" }
}
# A typed value (see the top of this block). -AsSecureString for a password: shows * and returns a SecureString
function Read-Ask([string]$Prompt, [switch]$AsSecureString, [switch]$Blank) {
    $script:AskBack = $false
    if ($script:LiveOn) { Clear-LiveLine }
    $keeps = $Blank -or $Prompt -match '\[.+\]|\bblank = '
    $ask = @{ Prompt = $(if ($Prompt -eq '>') { '> ' } else { "${Prompt}: " }); Text = ''; At = 0; Hidden = [bool]$AsSecureString; Row = 0; Lines = 0; Drawn = 0 }
    $how = ''
    if (-not (Test-Keys)) {
        $line = Read-Line $Prompt $ask.Prompt $ask.Hidden
        $how = if ($null -eq $line) { 'back' } else { 'enter' }
        $ask.Text = "$line"
    } else {
        try {
            if ([Console]::CursorLeft) { [Console]::WriteLine() }
            Show-Ask $ask
            while (-not $how) {
                $k = [Console]::ReadKey($true)
                $add = ''; $text = $ask.Text; $at = $ask.At; $c = $k.KeyChar
                if ($k.Key -eq 'Enter') { $how = 'enter' }
                elseif ($k.Key -eq 'Escape') { $how = 'back' }
                elseif ($k.Key -eq 'LeftArrow') { $ask.At = [Math]::Max(0, $at - 1) }
                elseif ($k.Key -eq 'RightArrow') { $ask.At = [Math]::Min($text.Length, $at + 1) }
                elseif ($k.Key -eq 'Home') { $ask.At = 0 }
                elseif ($k.Key -eq 'End') { $ask.At = $text.Length }
                elseif ($k.Key -eq 'Delete') { if ($at -lt $text.Length) { $ask.Text = $text.Remove($at, 1) } }
                elseif ($k.Key -eq 'Backspace') { if ($at) { $ask.Text = $text.Remove($at - 1, 1); $ask.At = $at - 1 } }
                # Ctrl+V, where the window does not paste by itself
                elseif ([int]$c -eq 22) { try { $add = "$(Get-Clipboard -Raw)".Split([char[]]"`r`n")[0] } catch {} }
                elseif ([int]$c -eq 9) { $add = ' ' }
                elseif (-not [char]::IsControl($c)) { $add = "$c" }
                if ($add) { $ask.Text = $text.Insert($at, $add); $ask.At = $at + $add.Length }
                # Drawn once every key at hand is in: pasted text comes as many
                if (-not $how -and -not [Console]::KeyAvailable) { Show-Ask $ask }
            }
            Show-Ask $ask -End
            $ask.Drawn = 0
        } finally { Hide-AskRow $ask }
    }
    if ($how -eq 'enter' -and -not $ask.Text.Trim() -and -not $keeps) { $how = 'back' }
    if ($how -eq 'back') { Set-AskBack; return }
    if (-not $AsSecureString) { return $ask.Text }
    $s = New-Object Security.SecureString
    foreach ($c in $ask.Text.ToCharArray()) { $s.AppendChar($c) }
    return $s
}
# A question answered with one key: Read-Key 'Continue anyway? [y/N]' 'yn' 'n'. Returns it in lower case; Enter is $Default,
# and Esc is n, with $script:AskBack set
function Read-Key([string]$Prompt, [string]$Valid, [string]$Default = '') {
    $script:AskBack = $false
    if ($script:LiveOn) { Clear-LiveLine }
    $no = if ($Valid.Contains('n')) { 'n' } else { $Default }
    $ask = @{ Prompt = "${Prompt}: "; Text = ''; At = 0; Hidden = $false; Row = 0; Lines = 0; Drawn = 0 }
    if (-not (Test-Keys)) {
        while ($true) {
            $line = Read-Line $Prompt $ask.Prompt $false
            if ($null -eq $line) { Set-AskBack; return $no }
            $c = $line.Trim().ToLower(); if (-not $c) { $c = $Default }
            if ($c.Length -eq 1 -and $Valid.Contains($c)) { return $c }
        }
    }
    try {
        if ([Console]::CursorLeft) { [Console]::WriteLine() }
        Show-Ask $ask
        while ($true) {
            $k = [Console]::ReadKey($true)
            $c = if ($k.Key -eq 'Enter') { $Default } elseif ($k.Key -eq 'Escape') { '' } else { "$($k.KeyChar)".ToLower() }
            if ($k.Key -eq 'Escape' -or ($c.Length -eq 1 -and $Valid.Contains($c))) { break }
        }
        $ask.Text = $c
        Show-Ask $ask -End
        $ask.Drawn = 0
    } finally { Hide-AskRow $ask }
    if (-not $c) { Set-AskBack; return $no }
    Clear-TypedKeys
    return $c
}
# End of a result: a rule, then Esc Back (Enter too) and 0 Exit, so the result stays on screen. Returns '0'
# for Exit. -Again '<Action>' puts the action first: '1' runs it again (Enter too), '2' is Back. -Stay, after a switch or
# a setting: no stop, the menu shows again at once with the new value in its row; only a warning or failure still stops.
function Read-Footer([string]$Again, [switch]$Stay) {
    $back = if ($Again) { '2' } else { '1' }
    if ($script:MenuStay -or ($Stay -and -not $script:SayWarned)) { return $back }
    Write-Host ('-' * (Get-ScreenWidth)) -ForegroundColor DarkGray
    $script:MenuRows.Clear()
    if ($Again) { Write-Option '1' $Again }
    Write-Option $back 'Back'
    # Keys pressed while the result was coming would skip it
    Clear-TypedKeys 0
    Read-Menu '1' -Footer
}
# A question answered no, or left blank: says so, and the next Read-Footer shows the menu again at once
function Say-Cancelled([string]$Text = 'Cancelled') { Say "  $Text" 'Gray'; $script:MenuStay = $true }
# Critical y/N (delete, replace, uninstall): typed and confirmed with Enter; only y or yes is a yes
function Read-Confirm([string]$Prompt) { return ("$(Read-Ask "$Prompt [y/N]")".Trim() -in 'y', 'yes') }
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
    Say-More "Zip password needed once, then remembered"
    while ($true) {
        $s = Read-Ask 'Zip password' -AsSecureString
        if ($s.Length -eq 0) { return $null }
        if ($Confirm) {
            $again = Read-Ask 'Confirm password' -AsSecureString
            if ($script:AskBack) { return $null }
            if ((ConvertFrom-Secure $again) -cne (ConvertFrom-Secure $s)) { Say "  Passwords differ, try again" 'Yellow'; continue }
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
    Say '  Cannot use the output location. Saving to Downloads instead.' 'Yellow'
    Say-More $dir -Whole
    return (Get-DownloadsFolder)
}

function Set-PasswordSetting {
    while ($true) {
        $s = Read-Ask 'New password (blank = keep current)' -AsSecureString
        if ($s.Length -eq 0) { Say-Cancelled 'Password unchanged'; return }
        $c = Read-Ask 'Confirm password' -AsSecureString
        if ($script:AskBack) { Say-Cancelled 'Password unchanged'; return }
        if ((ConvertFrom-Secure $c) -ceq (ConvertFrom-Secure $s)) {
            $Settings.Password = $s | ConvertFrom-SecureString
            $script:SayWarned = $false
            return
        }
        Say "  Passwords differ, try again" 'Yellow'
    }
}

function Set-OutDirSetting {
    while ($true) {
        $answer = Read-Ask "Save to folder (blank = same folder as the file)"
        if ($script:AskBack) { Say-Cancelled 'Folder unchanged'; return }
        if ([string]::IsNullOrWhiteSpace($answer)) { $Settings.OutDir = $null; $script:SayWarned = $false; return }
        $path = [Environment]::ExpandEnvironmentVariables($answer.Trim().Trim('"').Trim("'"))
        New-Item -ItemType Directory -Path $path -Force -ErrorAction SilentlyContinue | Out-Null
        if (Test-PathQuiet $path 'Container') {
            $Settings.OutDir = (Resolve-Path -LiteralPath $path).ProviderPath
            $script:SayWarned = $false
            return
        }
        Say '  Cannot use this folder. Try another folder.' 'Yellow'
        Say-More $path -Whole
    }
}

function Set-SplitSetting {
    while ($true) {
        $answer = "$(Read-Ask "Split into parts of how many MB? (0 = never) [$DefaultSplitMB]")".Trim()
        if ($script:AskBack) { Say-Cancelled 'Split size unchanged'; return }
        if (-not $answer) { $answer = "$DefaultSplitMB" }
        $mb = 0
        if ([int]::TryParse($answer, [ref]$mb) -and $mb -ge 0) {
            $Settings.SplitMB = $mb
            $script:SayWarned = $false
            return
        }
        Say "  Type a whole number, e.g. 500" 'Yellow'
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
        if ($stale) {
            $v = Select-String -LiteralPath $copy -Pattern "^\`$Version\s*=\s*'([^']+)'" | Select-Object -First 1
            $v = if ($v) { " (version $($v.Matches[0].Groups[1].Value))" } else { '' }
            Say "  Could not download the latest version; kept the previous copy$v" 'Yellow'
        }
        if ((Get-ExecutionPolicy) -in 'Restricted', 'AllSigned') {
            Say "  Windows policy blocks scripts here. Ask IT to allow RemoteSigned." 'Yellow'
        } else { Say-Above "In a new PowerShell window, type: $name" }
    } catch {
        Say "  Could not change the shortcut: $($_.Exception.Message)" 'Red'
    }
}
# <<< shortcut

function Show-Settings {
    $labels = @{ '1' = 'Password'; '2' = 'Output location'; '3' = 'Split size'; '4' = 'Shortcut' }
    $k = ''
    while ($true) {
        $pw    = if ($Settings.Password) { 'saved' } else { 'not set' }
        $out   = if ($Settings.OutDir) { $Settings.OutDir } else { 'same as file' }
        $split = if ($Settings.SplitMB -gt 0) { "$($Settings.SplitMB) MB" } else { 'never' }
        $short = if (Test-Shortcut) { 'on' } else { 'off' }
        Clear-Host
        Write-Banner 'Zipper > Settings'
        Write-Option '1' "Password|$pw"
        Write-Option '2' "Output location|$out"
        Write-Option '3' "Split size|$split"
        Write-Option '4' "Shortcut|[$short]  zipper"
        Write-Option '5' 'Back'
        $k = Read-Menu $k
        if ($k -eq '5') { return 'back' }
        if ($k -eq '0') { return 'quit' }
        Clear-Host
        Write-Banner "Zipper > Settings > $($labels[$k])"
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
    Say-More "Drop $What here, one or many, then a blank line:"
    while ($true) {
        $line = Read-Ask '>' -Blank:($items.Count -gt 0)
        # Back, or blank with nothing dropped, returns an empty list: back to the menu
        if ($script:AskBack) { return }
        if ([string]::IsNullOrWhiteSpace($line)) { return $items.ToArray() }
        foreach ($raw in Split-Dropped $line) {
            $p = & $Resolve $raw
            if (-not $p) { Say '  Not found:' 'Yellow'; Say-More $raw -Whole }
            elseif ($items -notcontains $p) { $items.Add($p); Say-More "  + $(Split-Path $p -Leaf)" }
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
    Write-LiveLine 'Reading the files'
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
    Say "  $($targets.Count) item(s), $(Format-Size $total) before compression" 'Gray'
    if ($split) { Say "  Over $SplitMB MB - will split into $SplitMB MB parts" 'Gray' }
    $r = Invoke-SevenZip 'Zipping' $args7z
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
    foreach ($f in $saved) { Say-More ("{0}  ({1})" -f $f.FullName, (Format-Size $f.Length)) -Whole }
    if ($r.Code -eq 1) { Say '  Some files were skipped' 'Yellow'; Say-More "Details: $SevenZipLog" -Whole }
    if ($saved.Count -gt 1) { Say "  Keep all parts together in one folder to unzip" 'Gray' }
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
            $r = Invoke-SevenZip "Extracting $stem" @('x', "-p$password", '-y', "-o$dest", $arc)
            if ($r.Code -eq 0) { $ok++; Say "  $stem extracted to:" 'Green'; Say-More $dest -Whole; break }
            if ($r.Code -eq 1) {
                $ok++
                Say "  $stem extracted to:" 'Green'
                Say-More $dest -Whole
                Say '  Some files were skipped' 'Yellow'
                Say-More "Details: $SevenZipLog" -Whole
                break
            }
            if ($r.Error -notmatch 'password' -or $attempt -eq 4) { Say "  $stem not extracted: $($r.Error)" 'Red'; break }
            $s = Read-Ask "Wrong password, try again ($attempt/3, blank = skip)" -AsSecureString
            if ($s.Length -eq 0) { $skipped++; Say "  Skipped $stem" 'Gray'; break }   # Back: the archives after it too
            $password = ConvertFrom-Secure $s
        }
        if (-not (Get-ChildItem -LiteralPath $dest -Force -ErrorAction SilentlyContinue)) {
            Remove-Item -LiteralPath $dest -Force -ErrorAction SilentlyContinue
        }
        if ($script:AskBack) { break }
    }
    if ($skipped -eq $archives.Count -or ($script:AskBack -and -not $ok)) { Say-Cancelled 'Nothing extracted'; return }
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
    Write-Banner 'Zipper'
    Write-Option '1' 'Zip'
    Write-Option '2' 'Unzip'
    Write-Option '3' 'Settings'
    $choice = Read-Menu $last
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
        Write-Banner "Zipper > $($labels[$choice])"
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

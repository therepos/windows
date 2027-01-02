# irm "https://github.com/therepos/windows/raw/main/apps/filemap.ps1?$(Get-Random)" | iex
# Purpose: List every file in a folder and its subfolders, as a text list or a clickable Excel index, find files by name, or copy files into a new folder layout from a plan
# =============================================================================
# Usage:
#   1 = List      every file (path, size, modified), one per line -> List Files <PC> yyyyMMdd-HHmm.txt (a second run that minute adds (2))
#                 optional fingerprint column (SHA-256): the same fingerprint means the same content
#   2 = Index     every file with clickable file and folder links -> List Files <PC> yyyyMMdd-HHmm.csv
#   3 = Find      files whose name has a keyword, per top folder, with file, folder and SharePoint links -> Find Files <PC> yyyyMMdd-HHmm.csv
#   4 = Arrange   copy files into a new folder layout from a plan (CSV: From, To, optional Hash) -> Arrange Files <PC> yyyyMMdd-HHmm.csv
#   5 = Settings  Find keywords and file types, and the 'filemap' shortcut (local copy in %LOCALAPPDATA%\filemap)
#   0 = Exit
#
# Note:
#   Output: Downloads. Read-only, no admin (Arrange only adds copies). Hidden and system files included; unreadable folders listed last
#   Fingerprints read every file, so cloud-only files (OneDrive, SharePoint) are downloaded first
#   Arrange checks the whole plan before copying and stops on any problem; it never replaces, moves or deletes a file
#   Find lists a top folder with no matching file as "Not found" (hidden system folders such as $RECYCLE.BIN left out);
#   keywords and file types are kept in Settings
#   Index writes mapped drives as \\server\share so links work for others; over ~1M files it splits (-a, -b, ...)
#   GitHub blocked: save this file as filemap.ps1, then: powershell -ExecutionPolicy Bypass -File .\filemap.ps1
#   Or paste it into PowerShell ISE and press F5 (not a normal PowerShell window: later lines become answers)
#   No PowerShell: chcp 65001, then dir "C:\Folder" /s /b /a-d > "%USERPROFILE%\Downloads\filelist.txt"
# =============================================================================

$Version   = '2027.01.03.2'
$ScriptUrl = 'https://github.com/therepos/windows/raw/main/apps/filemap.ps1'
$SettingsFile = Join-Path (Join-Path $env:LOCALAPPDATA 'filemap') 'settings.json'

$ErrorActionPreference = 'Continue'
$ProgressPreference    = 'SilentlyContinue'

$Stamp   = Get-Date -Format 'yyyyMMdd-HHmm'
$MaxRows = 1048000                      # Excel limit is 1,048,576 rows per sheet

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

# Test-Path on typed text, never an error on screen (bad characters, no access)
function Test-PathQuiet([string]$path, [string]$type = 'Any') {
    if (-not $path) { return $false }
    try { Test-Path -LiteralPath $path -PathType $type -ErrorAction Stop } catch { $false }
}

function Read-TargetFolder {
    $default = Get-DownloadsFolder
    Say-More "Folder: type or drag it here (a drive like Z:\ works too)"
    while ($true) {
        $answer = Read-Ask "Folder [$default]"
        if ($script:AskBack) { return }
        $path = if ([string]::IsNullOrWhiteSpace($answer)) { $default } else { [Environment]::ExpandEnvironmentVariables($answer.Trim().Trim('"').Trim("'")) }
        if ($path -match '^[A-Za-z]:$') { $path += '\' }
        if (Test-PathQuiet $path 'Container') {
            $p = (Resolve-Path -LiteralPath $path).ProviderPath
            if ($p.Length -gt 3) { $p = $p.TrimEnd('\') }
            return $p
        }
        Say '  Cannot open this folder. Try again.' 'Yellow'
        Say-More $path -Whole
    }
}

# Z:\Old\Files -> \\server\share\Old\Files when Z: is a mapped network drive
function Get-DisplayRoot([string]$path) {
    if ($path -match '^([A-Za-z]):') {
        $disk = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$($Matches[1].ToUpper()):'" -ErrorAction SilentlyContinue
        if ($disk -and $disk.DriveType -eq 4 -and $disk.ProviderName) {
            return ($disk.ProviderName.TrimEnd('\') + $path.Substring(2)).TrimEnd('\')
        }
    }
    return $path.TrimEnd('\')
}

# Use the \\?\ form when this PC allows it, so paths over 260 characters are read quickly
# (where it is not allowed, Get-AllFiles falls back to Get-ChildItem for those folders)
function Get-WalkRoot([string]$path) {
    $long = if ($path.StartsWith('\\')) { '\\?\UNC\' + $path.Substring(2) } else { '\\?\' + $path }
    try {
        $e = (New-Object IO.DirectoryInfo $long).EnumerateFileSystemInfos().GetEnumerator()
        [void]$e.MoveNext()
        return $long
    } catch { return $path }
}

# A reparse-point folder by its tag (FindFirstFile): 1 = junction, symbolic link or mount point, 2 = another
# kind (OneDrive and other cloud folders), 0 = tag not readable. Compiled once per run, where allowed.
$ReparseCode = @'
using System;
using System.Runtime.InteropServices;
public static class FileMapReparse1 {
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct FindData {
        public uint Attributes;
        public System.Runtime.InteropServices.ComTypes.FILETIME Created, Accessed, Written;
        public uint SizeHigh, SizeLow, Reserved0, Reserved1;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string Name;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 14)] public string ShortName;
    }
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern IntPtr FindFirstFileW(string name, out FindData data);
    [DllImport("kernel32.dll")]
    static extern bool FindClose(IntPtr handle);
    public static int Kind(string path) {
        FindData d;
        IntPtr h = FindFirstFileW(path, out d);
        if (h == new IntPtr(-1)) return 0;
        FindClose(h);
        if ((d.Attributes & 0x400) == 0) return 0;
        if (d.Reserved0 == 0xA0000003u || d.Reserved0 == 0xA000000Cu) return 1;
        return 2;
    }
}
'@
$ReparseTags = $false
try { Add-Type -TypeDefinition $ReparseCode -ErrorAction Stop; $ReparseTags = $true } catch {}

# True for a junction, symbolic link or mount point (never followed: they can loop). OneDrive and
# other cloud folders are reparse points too but are followed. Without the tag, the attributes decide.
function Test-LinkFolder($e, [int]$a) {
    if (-not ($a -band 0x400)) { return $false }
    if ($ReparseTags) {
        $kind = [FileMapReparse1]::Kind($e.FullName)
        if ($kind -eq 1) { return $true }
        if ($kind -eq 2) { return $false }
    }
    return (-not ($a -band 0x1C0000))
}

# Walk the tree folder by folder; a folder that cannot be opened is noted, not fatal.
# Outputs files (FileInfo) and empty folders (DirectoryInfo).
function Get-AllFiles([string]$Root) {
    $stack = New-Object System.Collections.Generic.Stack[string]
    $stack.Push($Root)
    while ($stack.Count) {
        $dir = $stack.Pop()
        $count = 0
        try {
            # .NET refuses paths over 260 characters on most PCs; Get-ChildItem reads them fine
            try { $items = (New-Object IO.DirectoryInfo $dir).GetFileSystemInfos() }
            catch [IO.PathTooLongException] { $items = @(Get-ChildItem -LiteralPath $dir -Force -ErrorAction Stop) }
            foreach ($e in $items) {
                $count++
                $a = [int]$e.Attributes
                if ($a -band 0x10) {
                    # Junctions/links are not followed (avoids loops); OneDrive/cloud folders are
                    if (Test-LinkFolder $e $a) { $script:Links.Add($e.FullName); continue }
                    $stack.Push($e.FullName)
                } else {
                    $e
                }
            }
            if ($count -eq 0 -and $dir -ne $Root) { New-Object IO.DirectoryInfo $dir }
        } catch {
            $script:Errors.Add([pscustomobject]@{ Path = $dir; Reason = $_.Exception.GetBaseException().Message })
        }
    }
}

function Get-Relative([string]$full) {
    if ($full.Length -le $WalkRoot.Length) { return '' }
    $full.Substring($WalkRoot.Length).TrimStart('\')
}

# Plain string split (Split-Path treats [ ] as wildcards; .NET Path fails on long paths)
function Get-Parent([string]$p) { $i = $p.LastIndexOf('\'); if ($i -lt 0) { '' } elseif ($i -eq 2 -and $p[1] -eq ':') { $p.Substring(0, 3) } else { $p.Substring(0, $i) } }

function Join-Display([string]$rel) { if ($rel) { "$DisplayRoot\$rel" } else { $DisplayRoot } }

function Show-Progress([int]$n) {
    if ($Clock.ElapsedMilliseconds -ge 250) {
        Write-LiveLine ('Reading  {0:N0} files' -f $n)
        $Clock.Restart()
    }
}

function New-Writer([string]$path) {
    New-Object IO.StreamWriter($path, $false, (New-Object Text.UTF8Encoding($true)))
}

# SHA-256 of a file as hex; $NoHash when it cannot be read (in use, no access, offline)
$NoHash = '[unreadable]'
function Get-HashText([string]$path) {
    try {
        $s = [IO.File]::Open($path, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
        try {
            $sha = [Security.Cryptography.SHA256]::Create()
            try { return ([BitConverter]::ToString($sha.ComputeHash($s)) -replace '-', '') } finally { $sha.Dispose() }
        } finally { $s.Close() }
    } catch { return $NoHash }
}

# =====================================================================
#  OPTION 1 - TEXT LIST
# =====================================================================
function New-FileList {
    $lines = New-Object System.Collections.Generic.List[string]
    $bytes = [long]0
    $empty = 0
    $unread = 0
    Get-AllFiles $WalkRoot | ForEach-Object {
        $rel = Get-Relative $_.FullName
        if ($_ -is [IO.DirectoryInfo]) {
            $lines.Add("$rel\`t[empty folder]`t")
            $empty++
        } else {
            $line = "$rel`t$($_.Length)`t$($_.LastWriteTime.ToString('yyyy-MM-dd HH:mm'))"
            if ($WithHash) {
                $h = Get-HashText $_.FullName
                if ($h -eq $NoHash) { $unread++ }
                $line += "`t$h"
            }
            $lines.Add($line)
            $bytes += $_.Length
        }
        Show-Progress $lines.Count
    }
    $lines.Sort([StringComparer]::OrdinalIgnoreCase)
    $files = $lines.Count - $empty

    $out = "$OutBase.txt"
    $w = New-Writer $out
    try {
        $w.WriteLine("# File list of: $DisplayRoot")
        $w.WriteLine("# Computer:     $env:COMPUTERNAME")
        $w.WriteLine("# Created:      $(Get-Date -Format 'yyyy-MM-dd HH:mm')")
        $w.WriteLine(("# Files:        {0:N0}  ({1}, {2:N0} bytes)" -f $files, (Format-Size $bytes), $bytes))
        $w.WriteLine(("# Empty folders: {0:N0}   Folders not readable: {1:N0}   Links not followed: {2:N0}" -f $empty, $Errors.Count, $Links.Count))
        if ($WithHash) {
            $w.WriteLine("# Columns (tab-separated): relative path, size in bytes, last modified, fingerprint (SHA-256)")
            $w.WriteLine("# The same fingerprint means the same content, whatever the name or folder.")
            $w.WriteLine(("# Files not readable (no fingerprint): {0:N0}" -f $unread))
        } else {
            $w.WriteLine("# Columns (tab-separated): relative path, size in bytes, last modified")
            $w.WriteLine("# To compare machines, match on relative path; same size means same content is likely.")
        }
        $w.WriteLine("")
        foreach ($l in $lines) { $w.WriteLine($l) }
        if ($Errors.Count) {
            $w.WriteLine("")
            $w.WriteLine("# FOLDERS NOT READABLE (contents missing from this list)")
            foreach ($e in $Errors) { $w.WriteLine("$(Get-Relative $e.Path)\`t$($e.Reason)") }
        }
        if ($Links.Count) {
            $w.WriteLine("")
            $w.WriteLine("# LINKED FOLDERS NOT FOLLOWED")
            foreach ($l in $Links) { $w.WriteLine("$(Get-Relative $l)\") }
        }
    } finally { $w.Close() }

    Clear-LiveLine
    Finish -Paths @($out) -Files $files -Bytes $bytes
    if ($unread) { Say ("  {0:N0} file(s) could not be read - marked $NoHash" -f $unread) 'Yellow' }
}

# =====================================================================
#  OPTION 2 - CSV INDEX WITH LINKS
# =====================================================================
# Excel opens a CSV with the PC's list separator (comma, or semicolon in many countries)
$Sep = (Get-Culture).TextInfo.ListSeparator
if (-not $Sep) { $Sep = ',' }

function ConvertTo-Cell([string]$s) {
    if ($s.IndexOfAny([char[]]"$Sep`"`r`n") -ge 0) { return '"' + $s.Replace('"', '""') + '"' }
    return $s
}

# Stop Excel turning names like 2024-01, 007 or =x into dates, numbers or formulas
function ConvertTo-TextCell([string]$s) {
    if ($s -match '^[=+\-@]' -or $s -match '^[\d\s.,:/%()+\-]+$' -or $s -match '^\d+[eE][+\-]?\d+$') {
        if ($s.Length -le 250) { $s = '="' + $s + '"' } else { $s = "'" + $s }
    }
    ConvertTo-Cell $s
}

# Excel links stop at 255 characters and break on '#'; those rows keep the full path only
function ConvertTo-LinkCell([string]$target, [string]$label) {
    if (-not $target -or $target.Length -gt 255 -or $target.Contains('#')) { return '' }
    ConvertTo-Cell "=HYPERLINK(`"$target`"$Sep`"$label`")"
}

function New-FileIndex {
    $base   = $OutBase
    $header = (('Name', 'Type', 'Folder', 'Size KB', 'Modified', 'Open file', 'Open folder', 'Full path') -join $Sep)
    $paths  = New-Object System.Collections.Generic.List[string]
    $state  = @{ W = $null; Rows = 0; Part = 0 }
    $newPart = {
        if ($state.W) { $state.W.Close() }
        $state.Part++
        # One file: <base>.csv. Once a second is needed, the first becomes -a, then -b, -c, ...
        if ($state.Part -eq 2) {
            Rename-Item -LiteralPath "$base.csv" -NewName (Split-Path "$base-a.csv" -Leaf)
            $paths[0] = "$base-a.csv"
        }
        $p = if ($state.Part -eq 1) { "$base.csv" } else { "$base-$([char](96 + $state.Part)).csv" }
        $paths.Add($p)
        $state.W = New-Writer $p
        $state.W.WriteLine($header)
        $state.Rows = 0
    }
    $writeRow = {
        param([string[]]$cells)
        if ($state.Rows -ge $MaxRows) { & $newPart }
        $state.W.WriteLine($cells -join $Sep)
        $state.Rows++
    }

    $files = 0
    $bytes = [long]0
    & $newPart
    try {
        Get-AllFiles $WalkRoot | ForEach-Object {
            $rel    = Get-Relative $_.FullName
            $full   = Join-Display $rel
            $folder = Get-Parent $full
            if ($_ -is [IO.DirectoryInfo]) {
                & $writeRow @('(empty folder)', '', (ConvertTo-TextCell $rel), '', '', '',
                    (ConvertTo-LinkCell $full 'Open folder'), (ConvertTo-Cell $full))
                return
            }
            if ($full.StartsWith($OutBase, [StringComparison]::OrdinalIgnoreCase)) { return }
            $files++
            $bytes += $_.Length
            $relFolder = Get-Parent $rel
            if (-not $relFolder) { $relFolder = '.' }
            & $writeRow @(
                (ConvertTo-TextCell $_.Name),
                (ConvertTo-TextCell $_.Extension.TrimStart('.').ToLower()),
                (ConvertTo-TextCell $relFolder),
                [string][long][Math]::Ceiling($_.Length / 1KB),
                $_.LastWriteTime.ToString('yyyy-MM-dd HH:mm'),
                (ConvertTo-LinkCell $full 'Open'),
                (ConvertTo-LinkCell $folder 'Open folder'),
                (ConvertTo-Cell $full))
            Show-Progress $files
        }
        foreach ($e in $Errors) {
            $full = Join-Display (Get-Relative $e.Path)
            & $writeRow @('(cannot open folder)', '', (ConvertTo-TextCell (Get-Relative $e.Path)), '', '', '',
                (ConvertTo-LinkCell $full 'Open folder'), (ConvertTo-Cell "$full  -  $($e.Reason)"))
        }
        foreach ($l in $Links) {
            $full = Join-Display (Get-Relative $l)
            & $writeRow @('(linked folder, not followed)', '', (ConvertTo-TextCell (Get-Relative $l)), '', '', '',
                (ConvertTo-LinkCell $full 'Open folder'), (ConvertTo-Cell $full))
        }
    } finally { if ($state.W) { $state.W.Close() } }

    Clear-LiveLine
    Finish -Paths $paths.ToArray() -Files $files -Bytes $bytes
}

# =====================================================================
#  OPTION 3 - FIND BY NAME
# =====================================================================
# "PDF, .pptx; docx" -> pdf, pptx, docx
function ConvertTo-Words([string]$text) {
    @("$text" -split '[,;]' | ForEach-Object { $_.Trim().TrimStart('*').TrimStart('.').ToLower() } | Where-Object { $_ })
}

# From the address of a folder directly inside the target, opened in SharePoint: the part before ?id=,
# and the id up to that folder's parent. Empty when the address has no usable id.
function Read-SharePointBase {
    Say ""
    Say-More "SharePoint links (optional): open any folder directly inside this one in SharePoint and paste its address"
    $url = "$(Read-Ask 'SharePoint address (blank = no links)')".Trim()
    if ($script:AskBack -or -not $url) { return '' }
    if ($url -match '^(?<base>[^?]+)\?id=(?<id>[^&]+)' -and $Matches['id'].Contains('%2F')) {
        return $Matches['base'] + '?id=' + $Matches['id'].Substring(0, $Matches['id'].LastIndexOf('%2F') + 3)
    }
    Say "  No folder id in that address: no SharePoint links" 'Yellow'
    return ''
}

function New-FindIndex([string]$SpBase) {
    $words = @(ConvertTo-Words $Settings.Keywords)
    $types = @(ConvertTo-Words $Settings.Types)
    $today = Get-Date
    $byTop = @{}
    # Hidden system folders at the top ($RECYCLE.BIN, System Volume Information) are left out
    $skipTop = @{}
    try {
        foreach ($d in (New-Object IO.DirectoryInfo $WalkRoot).GetDirectories()) {
            if (([int]$d.Attributes -band 6) -eq 6) { $skipTop[$d.Name] = $true; continue }
            $byTop[$d.Name] = New-Object System.Collections.Generic.List[string]
        }
    } catch {}
    $spCell = {
        param([string]$rel)
        if (-not $SpBase) { return @() }
        $u = $SpBase + [uri]::EscapeDataString($rel.Replace('\', '/'))
        $link = ConvertTo-LinkCell $u 'Open'
        if ($link) { return @($link) }
        return @(ConvertTo-Cell $u)
    }
    $files = 0
    $bytes = [long]0
    $seen = 0
    Get-AllFiles $WalkRoot | ForEach-Object {
        $rel = Get-Relative $_.FullName
        $i = $rel.IndexOf('\')
        $top = if ($i -lt 0) { '' } else { $rel.Substring(0, $i) }
        if ($top -and $skipTop.ContainsKey($top)) { return }
        if ($top -and -not $byTop.ContainsKey($top)) { $byTop[$top] = New-Object System.Collections.Generic.List[string] }
        if ($_ -is [IO.DirectoryInfo]) { return }
        $seen++
        Show-Progress $seen
        if ($types.Count -and $types -notcontains $_.Extension.TrimStart('.').ToLower()) { return }
        $name = $_.Name.ToLower()
        if ($words.Count -and -not @($words | Where-Object { $name.Contains($_) }).Count) { return }
        $full   = Join-Display $rel
        if ($full.StartsWith($OutBase, [StringComparison]::OrdinalIgnoreCase)) { return }
        $relFolder = Get-Parent $rel
        $sub = if (-not $top) { '' } elseif ($relFolder.Length -gt $top.Length) { $relFolder.Substring($top.Length + 1) } else { '' }
        if (-not $top) { $top = '(top level)'; if (-not $byTop.ContainsKey($top)) { $byTop[$top] = New-Object System.Collections.Generic.List[string] } }
        $files++
        $bytes += $_.Length
        $cells = @(
            (ConvertTo-TextCell $_.Name),
            (ConvertTo-LinkCell $full 'Open'),
            (ConvertTo-TextCell $top),
            (ConvertTo-TextCell $sub),
            (ConvertTo-LinkCell (Get-Parent $full) 'Open folder')) + @(& $spCell $relFolder) + @(
            $_.LastWriteTime.ToString('yyyy-MM-dd HH:mm'),
            $_.CreationTime.ToString('yyyy-MM-dd HH:mm'),
            [string][int][Math]::Floor(($today - $_.LastWriteTime).TotalDays),
            [string][long][Math]::Ceiling($_.Length / 1KB),
            (ConvertTo-Cell $full))
        $byTop[$top].Add($cells -join $Sep)
    }

    $head = @('Name', 'Open file', 'Folder', 'Subfolder', 'Open folder') + @(if ($SpBase) { 'SharePoint' }) +
            @('Modified', 'Created', 'Age (days)', 'Size KB', 'Full path')
    $out = "$OutBase.csv"
    $none = 0
    $w = New-Writer $out
    try {
        $w.WriteLine($head -join $Sep)
        foreach ($top in @($byTop.Keys | Sort-Object)) {
            if ($byTop[$top].Count) {
                $byTop[$top].Sort([StringComparer]::OrdinalIgnoreCase)
                foreach ($l in $byTop[$top]) { $w.WriteLine($l) }
                continue
            }
            $none++
            $full = Join-Display $top
            $w.WriteLine((@('Not found', '', (ConvertTo-TextCell $top), '', (ConvertTo-LinkCell $full 'Open folder')) +
                @(& $spCell $top) + @('', '', '', '', (ConvertTo-Cell $full))) -join $Sep)
        }
        foreach ($e in $Errors) {
            $erel = Get-Relative $e.Path
            if ($skipTop.ContainsKey(($erel -split '\\')[0])) { continue }
            $full = Join-Display $erel
            $w.WriteLine((@('(cannot open folder)', '', (ConvertTo-TextCell (Get-Relative $e.Path)), '', (ConvertTo-LinkCell $full 'Open folder')) +
                @(if ($SpBase) { '' }) + @('', '', '', '', (ConvertTo-Cell "$full  -  $($e.Reason)"))) -join $Sep)
        }
    } finally { $w.Close() }

    Clear-LiveLine
    Finish -Paths @($out) -Files $files -Bytes $bytes
    if ($none) { Say ("  {0:N0} of {1:N0} top folders have no matching file (Not found)" -f $none, $byTop.Count) 'Yellow'; Say "" }
}

# =====================================================================
#  OPTION 4 - ARRANGE (COPY BY PLAN)
# =====================================================================
# Root plus a relative path written with \ or /
function Join-Rel([string]$root, [string]$rel) {
    $p = $root
    foreach ($part in ($rel -split '[\\/]+')) { if ($part) { $p = [IO.Path]::Combine($p, $part) } }
    return $p
}

# A relative path that stays inside its root: not rooted, no '..', no characters Windows refuses
function Test-RelPath([string]$rel) {
    if (-not $rel -or $rel -match '^[\\/]' -or $rel -match '^[A-Za-z]:' -or $rel -match '[<>:"|?*]') { return $false }
    foreach ($part in ($rel -split '[\\/]+')) {
        if ($part -eq '..' -or $part -eq '.' -or $part -match '[. ]$') { return $false }
    }
    return $true
}

function Read-PlanFile {
    Say ""
    Say-More "Plan file: a CSV with columns From and To (paths inside the two folders). Type or drag it here."
    while ($true) {
        $answer = "$(Read-Ask 'Plan')".Trim().Trim('"').Trim("'")
        if (-not $answer) { return '' }
        $path = [Environment]::ExpandEnvironmentVariables($answer)
        if (Test-PathQuiet $path 'Leaf') { return (Resolve-Path -LiteralPath $path).ProviderPath }
        Say '  Cannot open this file. Try again.' 'Yellow'
        Say-More $path -Whole
    }
}

# Plan rows as objects (From, To, Hash, Status, Note); throws when From or To is missing from the header
function Import-Plan([string]$path) {
    $first = @(Get-Content -LiteralPath $path -TotalCount 1 -Encoding UTF8)
    if (-not $first.Count) { throw 'the plan is empty' }
    $delim = ','
    foreach ($d in ',', ';', "`t") { if (@($first[0].Split($d)).Count -gt @($first[0].Split($delim)).Count) { $delim = $d } }
    $raw = @(Import-Csv -LiteralPath $path -Delimiter $delim -Encoding UTF8)
    if (-not $raw.Count) { throw 'the plan has no rows' }
    $cols = @($raw[0].PSObject.Properties | ForEach-Object { $_.Name })
    foreach ($need in 'From', 'To') { if ($cols -notcontains $need) { throw "the plan has no '$need' column" } }
    $hasHash = $cols -contains 'Hash'
    $rows = New-Object System.Collections.Generic.List[object]
    foreach ($r in $raw) {
        $from = "$($r.From)".Trim(); $to = "$($r.To)".Trim()
        if (-not $from -and -not $to) { continue }
        $rows.Add([pscustomobject]@{
            From = $from; To = $to
            Hash = if ($hasHash) { "$($r.Hash)".Trim().ToUpper() } else { '' }
            Status = ''; Note = ''
        })
    }
    return $rows
}

# Checks every row without copying. Status: Ready, Already there, Not placed, or a problem
$ArrangeProblems = 'Missing', 'Bad path', 'Clash', 'Different file there'
function Test-Plan($rows, [string]$src, [string]$dst) {
    $seenTo = @{}
    $n = 0
    foreach ($r in $rows) {
        $n++
        if ($Clock.ElapsedMilliseconds -ge 250) { Write-LiveLine ('{0:N0} of {1:N0}  Checking the plan, nothing is copied yet' -f $n, $rows.Count); $Clock.Restart() }
        if (-not $r.To)   { $r.Status = 'Not placed'; $r.Note = 'No destination in the plan'; continue }
        if (-not (Test-RelPath $r.From) -or -not (Test-RelPath $r.To)) {
            $r.Status = 'Bad path'; $r.Note = 'Paths must stay inside the folders and use valid names'; continue
        }
        $key = (($r.To -split '[\\/]+') -join '\').ToLowerInvariant()
        if ($seenTo.ContainsKey($key)) { $r.Status = 'Clash'; $r.Note = "Same destination as: $($seenTo[$key])"; continue }
        $seenTo[$key] = $r.From
        $from = Join-Rel $src $r.From
        if (-not (Test-PathQuiet $from 'Leaf')) { $r.Status = 'Missing'; $r.Note = 'Source file not found'; continue }
        $to = Join-Rel $dst $r.To
        if (Test-PathQuiet $to 'Leaf') {
            $same = $false
            try { $same = ((Get-Item -LiteralPath $from -Force).Length -eq (Get-Item -LiteralPath $to -Force).Length) -and ((Get-HashText $from) -eq (Get-HashText $to)) } catch {}
            if ($same) { $r.Status = 'Already there' } else { $r.Status = 'Different file there'; $r.Note = 'A different file has this name in the destination' }
            continue
        }
        $r.Status = 'Ready'
        if ($to.Length -gt 255) { $r.Note = 'Long path: Office may not open it' }
    }
}

function Save-PlanLog($rows, [string]$path) {
    $w = New-Writer $path
    try {
        $w.WriteLine((('From', 'To', 'Status', 'Note') -join $Sep))
        foreach ($r in $rows) {
            $w.WriteLine(((ConvertTo-TextCell $r.From), (ConvertTo-TextCell $r.To), (ConvertTo-Cell $r.Status), (ConvertTo-Cell $r.Note)) -join $Sep)
        }
    } finally { $w.Close() }
}

function Show-PlanCounts($rows) {
    $groups = @($rows | Group-Object Status | Sort-Object Name)
    $wide = ($groups | ForEach-Object { ('{0:N0}' -f $_.Count).Length } | Measure-Object -Maximum).Maximum
    foreach ($g in $groups) {
        Say-More ("{0,${wide}:N0}  {1}" -f $g.Count, $g.Name)
    }
}

# Copies the Ready rows; each copy is checked by fingerprint. Nothing is replaced, moved or deleted
function Copy-Plan($rows, [string]$src, [string]$dst) {
    $todo = @($rows | Where-Object { $_.Status -eq 'Ready' })
    $n = 0
    foreach ($r in $todo) {
        $n++
        if ($Clock.ElapsedMilliseconds -ge 250) {
            Write-LiveLine ('{0:N0} of {1:N0}  Copying' -f $n, $todo.Count)
            $Clock.Restart()
        }
        $from = Join-Rel $src $r.From
        $to   = Join-Rel $dst $r.To
        try {
            $h = Get-HashText $from
            if ($h -eq $NoHash) { $r.Status = 'Failed'; $r.Note = 'Source could not be read'; continue }
            if ($r.Hash -and $r.Hash -ne $h) { $r.Status = 'Changed since plan'; $r.Note = 'The file is not the one that was listed; not copied'; continue }
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($to))
            [IO.File]::Copy($from, $to, $false)
            if ((Get-HashText $to) -eq $h) { $r.Status = 'Copied' } else { $r.Status = 'Copy differs'; $r.Note = 'The copy does not match its source; check this file' }
        } catch {
            $r.Status = 'Failed'; $r.Note = $_.Exception.GetBaseException().Message
        }
    }
    Clear-LiveLine
}

function Start-Arrange {
    $plan = Read-PlanFile
    if (-not $plan) { Say-Cancelled; return }
    try { $rows = Import-Plan $plan } catch { Say "  Cannot use this plan: $($_.Exception.Message)" 'Red'; return }

    Say ""
    Say "  Source: the folder the From paths start in" 'Gray'
    $src = Read-TargetFolder
    if (-not $src) { Say-Cancelled; return }
    Say ""
    Say-More "Destination: a new or empty folder for the copies. Type its full path."
    while ($true) {
        $dst = [Environment]::ExpandEnvironmentVariables("$(Read-Ask 'Destination')".Trim().Trim('"').Trim("'"))
        if (-not $dst) { Say-Cancelled; return }
        if (-not [IO.Path]::IsPathRooted($dst)) { Say "  Type the full path, such as C:\Work\Arranged" 'Yellow'; continue }
        $dst = $dst.TrimEnd('\')
        if ($dst -eq $src -or $dst.StartsWith("$src\", [StringComparison]::OrdinalIgnoreCase) -or $src.StartsWith("$dst\", [StringComparison]::OrdinalIgnoreCase)) {
            Say "  The destination cannot be inside the source, or contain it" 'Yellow'; continue
        }
        break
    }

    $OutDir  = Get-DownloadsFolder
    $OutName = "Arrange Files $env:COMPUTERNAME $Stamp"
    $log     = Join-Path $OutDir "$OutName.csv"
    for ($n = 2; Test-PathQuiet $log; $n++) { $log = Join-Path $OutDir "$OutName ($n).csv" }

    Say ""
    Write-LiveLine 'Checking the plan, nothing is copied yet'
    Test-Plan $rows $src $dst
    Save-PlanLog $rows $log
    Show-PlanCounts $rows
    $bad   = @($rows | Where-Object { $ArrangeProblems -contains $_.Status }).Count
    $ready = @($rows | Where-Object { $_.Status -eq 'Ready' }).Count
    if ($bad) {
        Say ""
        Say ("  {0:N0} row(s) have a problem, so nothing was copied. Fix the plan first." -f $bad) 'Red'
        Say-More "Details: $log" -Whole
        return
    }
    if (-not $ready) {
        Say ""
        Say "  Nothing to copy" 'Gray'
        Say-More "Details: $log" -Whole
        return
    }
    Say-More "Details: $log" -Whole
    Say ""
    if ((Read-Key "Copy $('{0:N0}' -f $ready) file(s) to ${dst}? [y/N]" 'yn' 'n') -ne 'y') { Say-Cancelled 'Nothing was copied'; return }
    Copy-Plan $rows $src $dst
    Save-PlanLog $rows $log
    Say ""
    Show-PlanCounts $rows
    $failed = @($rows | Where-Object { $_.Status -like 'Failed*' -or $_.Status -in 'Changed since plan', 'Copy differs' }).Count
    Say ""
    if ($failed) { Say ("  Completed: {0:N0} copied and checked, {1:N0} failed (see the log)" -f ($ready - $failed), $failed) 'Yellow' }
    else         { Say ("  Completed: {0:N0} file(s) copied and checked, originals untouched" -f $ready) 'Green' }
    Say-More "Saved to: $dst" -Whole
    Say-More "Log:      $log" -Whole
    Say ""
}

# =====================================================================
#  SETTINGS  (%LOCALAPPDATA%\filemap\settings.json)
# =====================================================================
function Import-Settings {
    $s = [pscustomobject]@{ Keywords = 'proposal, ett, rfq, itt, bq'; Types = 'pdf, pptx' }
    try {
        $saved = Get-Content -LiteralPath $SettingsFile -Raw -ErrorAction Stop | ConvertFrom-Json
        if ($null -ne $saved.Keywords) { $s.Keywords = [string]$saved.Keywords }
        if ($null -ne $saved.Types)    { $s.Types    = [string]$saved.Types }
    } catch {}
    return $s
}
function Save-Settings {
    try {
        New-Item -ItemType Directory -Path ([IO.Path]::GetDirectoryName($SettingsFile)) -Force | Out-Null
        $Settings | ConvertTo-Json | Set-Content -LiteralPath $SettingsFile -Encoding UTF8 -ErrorAction Stop
    } catch { Say "  Could not save settings: $($_.Exception.Message)" 'Red' }
}
function Format-Words([string]$text, [string]$none) {
    $w = @(ConvertTo-Words $text)
    if ($w.Count) { $w -join ', ' } else { $none }
}
function Set-WordSetting([string]$Field, [string]$What, [string]$None) {
    $answer = "$(Read-Ask "$What, comma-separated (blank = keep, - = $None)")".Trim()
    if (-not $answer) { Say-Cancelled "$What unchanged"; return }
    $Settings.$Field = if ($answer -eq '-') { '' } else { @(ConvertTo-Words $answer) -join ', ' }
    Save-Settings
}
# Returns 'back' or 'quit'
function Show-Settings {
    $k = ''
    while ($true) {
        $short = if (Test-Shortcut) { 'on' } else { 'off' }
        Clear-Host
        Write-Banner 'File Map > Settings'
        Write-Option '1' "Find keywords|$(Format-Words $Settings.Keywords 'any name')"
        Write-Option '2' "Find file types|$(Format-Words $Settings.Types 'any type')"
        Write-Option '3' "Shortcut|[$short]  filemap"
        Write-Option '4' 'Back'
        $k = Read-Menu $k
        if ($k -eq '4') { return 'back' }
        if ($k -eq '0') { return 'quit' }
        Clear-Host
        switch ($k) {
            '1' { Write-Banner 'File Map > Settings > Find keywords';   Set-WordSetting 'Keywords' 'Keywords' 'any name' }
            '2' { Write-Banner 'File Map > Settings > Find file types'; Set-WordSetting 'Types' 'File types' 'any type' }
            '3' { Write-Banner 'File Map > Settings > Shortcut';        Switch-Shortcut }
        }
        if ((Read-Footer -Stay) -eq '0') { return 'quit' }
    }
}

function Finish([string[]]$Paths, [int]$Files, [long]$Bytes) {
    Say ""
    Say ("  {0:N0} files listed, {1}" -f $Files, (Format-Size $Bytes)) 'Green'
    foreach ($p in $Paths) { Say-More "Saved to: $p" -Whole }
    if ($Errors.Count) { Say ("  {0:N0} folder(s) could not be opened - listed at the end of the file" -f $Errors.Count) 'Yellow' }
    if ($Links.Count)  { Say ("  {0:N0} linked folder(s) not followed - listed at the end of the file" -f $Links.Count) 'Yellow' }
    Say ""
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
# PowerShell ISE has no console window to move
if (-not $psISE) {
Set-WindowRight
}
Clear-Host
$Settings = Import-Settings
$labels = @{ '1' = 'List (text)'; '2' = 'Index with links (Excel)'; '3' = 'Find by name'; '4' = 'Arrange (copy by plan)' }
$last = ''
while ($true) {
    Write-Banner 'File Map'
    Write-Option '1' 'List (text)'
    Write-Option '2' 'Index with links (Excel)'
    Write-Option '3' 'Find by name'
    Write-Option '4' 'Arrange (copy by plan)'
    Write-Option '5' 'Settings'
    $choice = Read-Menu $last
    if ($choice -eq '0') { return }
    $last = $choice
    if ($choice -eq '4') {
        Clear-Host
        Write-Banner "File Map > $($labels[$choice])"
        $Clock = [Diagnostics.Stopwatch]::StartNew()
        Start-Arrange
        # A cancelled question shows the menu again; a result ends the script, as the other options do
        if (-not $script:MenuStay) { return }
        Clear-Host
        continue
    }
    if ($choice -ne '5') {
        # Every question comes before the work, so Esc at one shows this menu again
        Clear-Host
        Write-Banner "File Map > $($labels[$choice])"
        if ($choice -eq '3') {
            Say "  Keywords:   $(Format-Words $Settings.Keywords 'any name')" 'Gray'
            Say "  File types: $(Format-Words $Settings.Types 'any type')   (change both in Settings)" 'Gray'
        }
        $Target   = Read-TargetFolder
        $WithHash = $false
        if ($Target -and $choice -eq '1') {
            Say ""
            Say '  Fingerprints show which files have the same content' 'Gray'
            Say-More 'Slower: every file is read, and cloud-only files are downloaded first'
            $WithHash = (Read-Key 'Add fingerprints? [y/N]' 'yn' 'n') -eq 'y'
        }
        $SpBase = if ($Target -and $choice -eq '3') { Read-SharePointBase } else { '' }
        if (-not $script:AskBack) { break }
        Clear-Host
        continue
    }
    try {
        if (@(Show-Settings) -contains 'quit') { return }
    } catch {
        Say '  Settings stopped. Try again.' 'Red'
        Say-More $_.Exception.Message
        if ((Read-Footer) -eq '0') { return }
    }
    Clear-Host
}

$DisplayRoot = Get-DisplayRoot $Target
$WalkRoot    = Get-WalkRoot $Target
$OutDir      = Get-DownloadsFolder
$OutName     = "$(if ($choice -eq '3') { 'Find Files' } else { 'List Files' }) $env:COMPUTERNAME $Stamp"
$OutExt      = if ($choice -eq '1') { '.txt' } else { '.csv' }
$OutBase     = Join-Path $OutDir $OutName
# A second run in the same minute gets ' (2)', ' (3)' ... instead of replacing the first file
for ($n = 2; (Test-PathQuiet "$OutBase$OutExt") -or (Test-PathQuiet "$OutBase-a$OutExt"); $n++) { $OutBase = Join-Path $OutDir "$OutName ($n)" }
$Errors      = New-Object System.Collections.Generic.List[object]
$Links       = New-Object System.Collections.Generic.List[string]
$Clock       = [Diagnostics.Stopwatch]::StartNew()

Say ""
Say-More "Folder: $DisplayRoot" -Whole
Say-More "Large or network folders can take a while"
Write-LiveLine 'Reading'
switch ($choice) {
    '1' { New-FileList }
    '2' { New-FileIndex }
    '3' { New-FindIndex $SpBase }
}

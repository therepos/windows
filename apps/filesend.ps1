# irm "https://github.com/therepos/windows/raw/main/apps/filesend.ps1?$(Get-Random)" | iex
# Purpose: Send files and folders straight to another Windows PC on the same network, encrypted with a shared code
# =============================================================================
# Usage:
#   1 = Send       push files or folders -> a PC that has Receive open (found on the network, or by name or address)
#   2 = Fetch      pull the files a PC has Receive open and shared; both Send and Fetch only connect out (no open port)
#   3 = Receive    wait; take pushed files, and optionally share files for the other PC to Fetch; saves to Downloads
#   4 = Settings   transfer code, save-to folder, and the 'filesend' shortcut (local copy in %LOCALAPPDATA%\filesend)
#   0 = Exit
#
# Note:
#   Same transfer code on both PCs: asked once, saved encrypted for this Windows user
#   Only the PC on Receive needs the firewall rule 'filesend' (admin once, port 53318, local subnet, Private and Domain
#   networks only, so Receive does not work on a network set to Public); the other
#   PC only connects out, so a locked-down PC can Send and Fetch even when it cannot open a port
# =============================================================================

$Version   = '2027.01.03.2'
$ScriptUrl = 'https://github.com/therepos/windows/raw/main/apps/filesend.ps1'
$ToolDir   = Join-Path $env:LOCALAPPDATA 'filesend'
$Port      = 53318
$RuleName  = 'filesend'
$Chunk     = 1MB
$Magic     = 'FSND1'
$BadCode   = 'Transfer code differs on the two PCs'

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
    if ($script:LiveOn) { Clear-LiveLine }
    if ($Ok) { Write-Host '[ OK ]' -ForegroundColor Green -NoNewline } else { Write-Host '[FAIL]' -ForegroundColor Red -NoNewline }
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
            $lines | Select-Object -Last 8 | ForEach-Object { Say-More "$_" }
            Say-More "Full log: $LogPath" -Whole
        }
    }
    return $ok
}
# <<< progress

function ConvertFrom-Secure($secure) {
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try { [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
}

# =====================================================================
#  SETTINGS  (%LOCALAPPDATA%\filesend\settings.json)
# =====================================================================
$SettingsFile = Join-Path $ToolDir 'settings.json'

function Import-Settings {
    $s = [pscustomobject]@{ Code = $null; SaveDir = $null; Peers = @() }
    try {
        $saved = Get-Content -LiteralPath $SettingsFile -Raw -ErrorAction Stop | ConvertFrom-Json
        if ($saved.Code)    { $s.Code    = [string]$saved.Code }
        if ($saved.SaveDir) { $s.SaveDir = [string]$saved.SaveDir }
        if ($saved.Peers)   { $s.Peers   = @($saved.Peers | ForEach-Object { [string]$_ }) }
    } catch {}
    return $s
}

function Export-Settings {
    try {
        New-Item -ItemType Directory -Path $ToolDir -Force -ErrorAction Stop | Out-Null
        $Settings | ConvertTo-Json | Set-Content -LiteralPath $SettingsFile -Encoding UTF8 -ErrorAction Stop
    } catch { Say "  Could not save settings: $($_.Exception.Message)" 'Red' }
}

function Read-NewCode([string]$Prompt) {
    while ($true) {
        $s = Read-Ask "$Prompt" -AsSecureString
        if ($s.Length -eq 0) { return $null }
        if ($s.Length -lt 10) { Say "  Too short: 10 characters or more" 'Yellow'; continue }
        $again = Read-Ask 'Confirm code' -AsSecureString
        if ($script:AskBack) { return $null }
        if ((ConvertFrom-Secure $again) -cne (ConvertFrom-Secure $s)) {
            Say "  Codes differ, try again" 'Yellow'
            continue
        }
        return $s
    }
}

# Saved code is DPAPI-encrypted: only this Windows user on this PC can read it
function Get-Code {
    if ($Settings.Code) {
        try { return ConvertFrom-Secure ($Settings.Code | ConvertTo-SecureString) } catch {}
    }
    Say-More "A transfer code is needed once. Use the same code on both PCs."
    $s = Read-NewCode 'Transfer code (10 or more characters)'
    if (-not $s) { return $null }
    $Settings.Code = $s | ConvertFrom-SecureString
    Export-Settings
    return (ConvertFrom-Secure $s)
}

function Set-CodeSetting {
    Say "  Use the same code on both PCs" 'Gray'
    $s = Read-NewCode 'New code (blank = keep current)'
    $script:SayWarned = $false
    if (-not $s) { Say-Cancelled 'Code unchanged'; return }
    $Settings.Code = $s | ConvertFrom-SecureString
}

# -Quiet: no warning (at start, before the first banner; each action warns under its own)
function Get-SaveDir([switch]$Quiet) {
    $dir = $Settings.SaveDir
    if ($dir) {
        New-Item -ItemType Directory -Path $dir -Force -ErrorAction SilentlyContinue | Out-Null
        if (Test-PathQuiet $dir 'Container') { return $dir }
        if (-not $Quiet) { Say '  Cannot use the save location. Saving to Downloads instead.' 'Yellow'; Say-More $dir -Whole }
    }
    return (Get-DownloadsFolder)
}

function Set-SaveDirSetting {
    while ($true) {
        $answer = Read-Ask "Save received files to (blank = Downloads)"
        if ($script:AskBack) { Say-Cancelled 'Folder unchanged'; return }
        if ([string]::IsNullOrWhiteSpace($answer)) { $Settings.SaveDir = $null; $script:SayWarned = $false; return }
        $path = [Environment]::ExpandEnvironmentVariables($answer.Trim().Trim('"').Trim("'"))
        New-Item -ItemType Directory -Path $path -Force -ErrorAction SilentlyContinue | Out-Null
        if (Test-PathQuiet $path 'Container') {
            $Settings.SaveDir = (Resolve-Path -LiteralPath $path).ProviderPath
            $script:SayWarned = $false
            return
        }
        Say '  Cannot use this folder. Try another folder.' 'Yellow'
        Say-More $path -Whole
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
    $labels = @{ '1' = 'Code'; '2' = 'Save location'; '3' = 'Shortcut' }
    $before = $Settings.Code
    $k = ''
    while ($true) {
        $code  = if (-not $Settings.Code) { 'not set' } elseif ($Settings.Code -ne $before) { 'new code saved' } else { 'saved' }
        $save  = if ($Settings.SaveDir) { $Settings.SaveDir } else { 'Downloads' }
        $short = if (Test-Shortcut) { 'on' } else { 'off' }
        Clear-Host
        Write-Banner 'Filesend > Settings'
        Write-Option '1' "Code|$code"
        Write-Option '2' "Save location|$save"
        Write-Option '3' "Shortcut|[$short]  filesend"
        Write-Option '4' 'Back'
        $k = Read-Menu $k
        if ($k -eq '4') { return 'back' }
        if ($k -eq '0') { return 'quit' }
        Clear-Host
        Write-Banner "Filesend > Settings > $($labels[$k])"
        switch ($k) {
            '1' { Set-CodeSetting;    Export-Settings }
            '2' { Set-SaveDirSetting; Export-Settings }
            '3' { Switch-Shortcut }
        }
        if ((Read-Footer -Stay) -eq '0') { return 'quit' }
    }
}

# =====================================================================
#  INPUT HELPERS
# =====================================================================
# Dropping files into the console pastes them on one line, quoted when they contain spaces
function Split-Dropped([string]$line) {
    $line = $line.Trim()
    $whole = $line.Trim('"').Trim("'")
    if ($whole -notmatch '["'']' -and (Test-PathQuiet $whole)) { return , $whole }
    [regex]::Matches($line, '"([^"]+)"|''([^'']+)''|(\S+)') | ForEach-Object {
        $_.Groups[1].Value + $_.Groups[2].Value + $_.Groups[3].Value
    }
}

function Read-DroppedPaths([string]$What, [switch]$AllowEmpty) {
    $items = New-Object System.Collections.Generic.List[string]
    Say-More "Drop $What here, one or many, then a blank line:"
    while ($true) {
        $line = Read-Ask '>' -Blank:($AllowEmpty -or $items.Count)
        # Back drops what was listed. An empty list: back to the menu, or (-AllowEmpty, blank) Receive without sharing
        if ($script:AskBack) { return }
        if ([string]::IsNullOrWhiteSpace($line)) { return $items.ToArray() }
        foreach ($raw in Split-Dropped $line) {
            $p = [Environment]::ExpandEnvironmentVariables($raw)
            $p = if (Test-PathQuiet $p) { (Resolve-Path -LiteralPath $p).ProviderPath } else { $null }
            if (-not $p) { Say '  Not found:' 'Yellow'; Say-More $raw -Whole }
            elseif ($items -notcontains $p) { $items.Add($p); Say-More "  + $([IO.Path]::GetFileName($p.TrimEnd('\', '/')))" }
        }
    }
}

# Every file under the dropped items, with the name the receiver saves it as ('/' between folders)
function Get-SendItems([string[]]$Paths) {
    Write-LiveLine 'Reading the files'
    $items = New-Object System.Collections.ArrayList
    foreach ($p in $Paths) {
        $base = $p.TrimEnd('\', '/')
        $name = [IO.Path]::GetFileName($base)
        if (-not $name) { $name = ($base -replace '[^A-Za-z0-9]', '') }
        if (Test-Path -LiteralPath $p -PathType Container) {
            foreach ($f in @(Get-ChildItem -LiteralPath $p -Recurse -File -Force -ErrorAction SilentlyContinue)) {
                $rel = $f.FullName.Substring($base.Length).TrimStart('\', '/') -replace '\\', '/'
                [void]$items.Add([pscustomobject]@{ Full = $f.FullName; Rel = "$name/$rel"; Size = [long]$f.Length })
            }
        } else {
            $f = Get-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue
            if ($f) { [void]$items.Add([pscustomobject]@{ Full = $f.FullName; Rel = $name; Size = [long]$f.Length }) }
        }
    }
    Clear-LiveLine
    return , $items.ToArray()
}

# =====================================================================
#  NETWORK: who is on it, and the firewall rule for receiving
# =====================================================================
# Printable name of a PC as told by the network (never trusted as-is)
function Format-PeerName([string]$name) {
    $n = ($name -replace '[^\x20-\x7E]', '').Trim()
    if ($n.Length -gt 40) { $n = $n.Substring(0, 40) }
    if (-not $n) { $n = 'unknown' }
    return $n
}

function Get-LocalAddresses {
    $list = New-Object System.Collections.ArrayList
    foreach ($nic in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
        if ("$($nic.OperationalStatus)" -ne 'Up' -or "$($nic.NetworkInterfaceType)" -eq 'Loopback') { continue }
        foreach ($u in $nic.GetIPProperties().UnicastAddresses) {
            if ("$($u.Address.AddressFamily)" -ne 'InterNetwork') { continue }
            $ip = $u.Address.GetAddressBytes()
            if ($ip[0] -eq 169 -and $ip[1] -eq 254) { continue }
            $bc = $null
            try {
                $m = $u.IPv4Mask.GetAddressBytes()
                $b = [byte[]](0..3 | ForEach-Object { $ip[$_] -bor ((-bnot $m[$_]) -band 0xFF) })
                $bc = (New-Object Net.IPAddress (, $b)).ToString()
            } catch {}
            [void]$list.Add([pscustomobject]@{ Address = $u.Address.ToString(); Broadcast = $bc })
        }
    }
    return , $list.ToArray()
}

# Ask the network (and the PCs sent to before) who has Receive open
function Find-Receivers([string[]]$Known, [int]$WaitMs = 1500) {
    $found = [ordered]@{}
    $udp = New-Object Net.Sockets.UdpClient
    try {
        $udp.EnableBroadcast = $true
        $udp.Client.Bind((New-Object Net.IPEndPoint ([Net.IPAddress]::Any, 0)))
        $ask = [Text.Encoding]::ASCII.GetBytes("${Magic}?")
        $targets = @('255.255.255.255') + @(Get-LocalAddresses | ForEach-Object { $_.Broadcast }) + @($Known)
        foreach ($t in @($targets | Where-Object { $_ } | Select-Object -Unique)) {
            try { [void]$udp.Send($ask, $ask.Length, $t, $Port) } catch {}
        }
        $sw = [Diagnostics.Stopwatch]::StartNew()
        while ($sw.ElapsedMilliseconds -lt $WaitMs) {
            if ($udp.Available -le 0) { Start-Sleep -Milliseconds 50; continue }
            $ep = New-Object Net.IPEndPoint ([Net.IPAddress]::Any, 0)
            try { $data = $udp.Receive([ref]$ep) } catch { continue }
            $text = [Text.Encoding]::UTF8.GetString($data)
            if (-not $text.StartsWith("${Magic}!")) { continue }
            # Reply is "<Magic>!<name>|<sharedCount>"; the name itself never holds '|' (not valid in a PC name)
            $rest = $text.Substring($Magic.Length + 1)
            $bar = $rest.LastIndexOf('|')
            $shared = 0
            if ($bar -ge 0) { [void][int]::TryParse($rest.Substring($bar + 1), [ref]$shared); $rest = $rest.Substring(0, $bar) }
            # One row per PC, even when it answers on two addresses (cable and Wi-Fi)
            $name = Format-PeerName $rest
            if (-not $found.Contains($name)) { $found[$name] = [pscustomobject]@{ Name = $name; Address = $ep.Address.ToString(); Shared = $shared } }
        }
    } catch {} finally { $udp.Close() }
    return , @($found.Values)
}

function Send-DiscoveryReply($Udp, [int]$SharedCount) {
    $ep = New-Object Net.IPEndPoint ([Net.IPAddress]::Any, 0)
    try {
        $data = $Udp.Receive([ref]$ep)
        if ([Text.Encoding]::ASCII.GetString($data) -ne "${Magic}?") { return }
        $reply = [Text.Encoding]::UTF8.GetBytes("${Magic}!" + [Environment]::MachineName + '|' + $SharedCount)
        [void]$Udp.Send($reply, $reply.Length, $ep)
    } catch {}
}

# A rule open on Public networks (made by an older version) does not count, so it is replaced
function Test-Firewall {
    try {
        [bool]@(Get-NetFirewallRule -DisplayName $RuleName -ErrorAction Stop |
            Where-Object { "$($_.Enabled)" -eq 'True' -and "$($_.Action)" -eq 'Allow' -and "$($_.Profile)" -notmatch 'Any|Public' }).Count
    } catch { $false }
}

# Receive is allowed on Private and Domain networks only
function Test-PublicNetwork {
    try {
        [bool]@(Get-NetConnectionProfile -ErrorAction Stop | Where-Object { "$($_.NetworkCategory)" -eq 'Public' }).Count
    } catch { $false }
}

# Adds the inbound rule from a hidden admin PowerShell, so this window stays a normal one (files can be dropped on it)
function Enable-Firewall {
    if (Test-Firewall) { return }
    Say '  Receiving needs a firewall rule, added once' 'Gray'
    Write-LiveLine 'Waiting for administrator rights'
    $cmd = "Remove-NetFirewallRule -DisplayName '$RuleName' -ErrorAction SilentlyContinue; " +
           "foreach (`$p in 'TCP', 'UDP') { New-NetFirewallRule -DisplayName '$RuleName' -Direction Inbound -Action Allow " +
           "-Protocol `$p -LocalPort $Port -RemoteAddress LocalSubnet -Profile Private,Domain | Out-Null }"
    $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($cmd))
    try {
        Start-Process -FilePath 'powershell.exe' -Verb RunAs -WindowStyle Hidden -Wait -ErrorAction Stop `
            -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-EncodedCommand', $enc)
    } catch {}
    if (Test-Firewall) { Say "  Firewall rule added" 'Green' }
    else { Say "  No firewall rule: the other PC may not reach this one" 'Yellow' }
}

# =====================================================================
#  CHANNEL: every message is AES-256 encrypted and signed with keys made from the transfer code
# =====================================================================
function Read-Exact($Stream, [int]$Count) {
    $buf = New-Object byte[] $Count
    $got = 0
    while ($got -lt $Count) {
        $n = $Stream.Read($buf, $got, $Count - $got)
        if ($n -le 0) { throw 'Connection closed by the other PC' }
        $got += $n
    }
    return , $buf
}

# Both sides add a random half to the salt, so a recorded transfer cannot be replayed
function Open-Channel($Net, [string]$Code, [bool]$IsSender) {
    $tag  = [Text.Encoding]::ASCII.GetBytes($Magic)
    $mine = New-Object byte[] 16
    $rng  = [Security.Cryptography.RandomNumberGenerator]::Create()
    $rng.GetBytes($mine)
    $rng.Dispose()
    if ($IsSender) { $Net.Write($tag, 0, $tag.Length); $Net.Write($mine, 0, 16) }
    $head = Read-Exact $Net ($tag.Length + 16)
    if ([Text.Encoding]::ASCII.GetString($head, 0, $tag.Length) -ne $Magic) { throw 'Not a filesend connection' }
    if (-not $IsSender) { $Net.Write($tag, 0, $tag.Length); $Net.Write($mine, 0, 16) }
    $theirs = New-Object byte[] 16
    [Array]::Copy($head, $tag.Length, $theirs, 0, 16)
    $salt = if ($IsSender) { $mine + $theirs } else { $theirs + $mine }
    $kdf = New-Object Security.Cryptography.Rfc2898DeriveBytes ($Code, [byte[]]$salt, 50000)
    $master = $kdf.GetBytes(32)
    $kdf.Dispose()
    $h = New-Object Security.Cryptography.HMACSHA256 (, $master)
    $encKey = $h.ComputeHash([Text.Encoding]::ASCII.GetBytes('enc'))
    $macKey = $h.ComputeHash([Text.Encoding]::ASCII.GetBytes('mac'))
    $h.Dispose()
    $aes = [Security.Cryptography.Aes]::Create()
    $aes.Mode = 'CBC'
    $aes.Padding = 'PKCS7'
    return @{
        Net    = $Net
        Out    = New-Object IO.BufferedStream ($Net, 65536)
        Aes    = $aes
        EncKey = $encKey
        Hmac   = New-Object Security.Cryptography.HMACSHA256 (, $macKey)
        Sent   = [long]0
        Got    = [long]0
        OutDir = [byte]$(if ($IsSender) { 1 } else { 2 })
        InDir  = [byte]$(if ($IsSender) { 2 } else { 1 })
    }
}

# Signature over direction, message number, IV and ciphertext: a message cannot be changed, replayed or reordered
function Get-FrameMac($Ch, [byte]$Dir, [long]$Seq, [byte[]]$Iv, [byte[]]$Buf, [int]$Offset, [int]$Count) {
    $pre = New-Object byte[] 25
    $pre[0] = $Dir
    [BitConverter]::GetBytes($Seq).CopyTo($pre, 1)
    $Iv.CopyTo($pre, 9)
    [void]$Ch.Hmac.TransformBlock($pre, 0, 25, $null, 0)
    [void]$Ch.Hmac.TransformFinalBlock($Buf, $Offset, $Count)
    $mac = $Ch.Hmac.Hash
    $Ch.Hmac.Initialize()
    return , $mac
}

# $Buf[0] is the message kind: 0 = control (JSON), 1 = file data
function Write-Frame($Ch, [byte[]]$Buf, [int]$Count) {
    $Ch.Aes.GenerateIV()
    $iv  = $Ch.Aes.IV
    $enc = $Ch.Aes.CreateEncryptor($Ch.EncKey, $iv)
    $ct  = $enc.TransformFinalBlock($Buf, 0, $Count)
    $enc.Dispose()
    $mac = Get-FrameMac $Ch $Ch.OutDir $Ch.Sent $iv $ct 0 $ct.Length
    $Ch.Sent = $Ch.Sent + 1
    $Ch.Out.Write([BitConverter]::GetBytes([int](48 + $ct.Length)), 0, 4)
    $Ch.Out.Write($iv, 0, 16)
    $Ch.Out.Write($ct, 0, $ct.Length)
    $Ch.Out.Write($mac, 0, 32)
    $Ch.Out.Flush()
}

function Read-Frame($Ch) {
    $len = [BitConverter]::ToInt32((Read-Exact $Ch.Net 4), 0)
    if ($len -eq -1) { throw $BadCode }
    if ($len -lt 64 -or $len -gt ($Chunk + 128)) { throw 'Unexpected data from the other PC' }
    $body = Read-Exact $Ch.Net $len
    $iv = New-Object byte[] 16
    [Array]::Copy($body, 0, $iv, 0, 16)
    $mac = Get-FrameMac $Ch $Ch.InDir $Ch.Got $iv $body 16 ($len - 48)
    $diff = 0
    for ($i = 0; $i -lt 32; $i++) { $diff = $diff -bor ($mac[$i] -bxor $body[$len - 32 + $i]) }
    if ($diff -ne 0) {
        if ($Ch.Got -eq 0) { throw $BadCode }
        throw 'Data was damaged on the way'
    }
    $Ch.Got = $Ch.Got + 1
    $dec = $Ch.Aes.CreateDecryptor($Ch.EncKey, $iv)
    $plain = $dec.TransformFinalBlock($body, 16, $len - 48)
    $dec.Dispose()
    if ($plain.Length -lt 1) { throw 'Unexpected data from the other PC' }
    return , $plain
}

function Write-Control($Ch, $Message) {
    $json = [Text.Encoding]::UTF8.GetBytes(($Message | ConvertTo-Json -Compress))
    $buf = New-Object byte[] ($json.Length + 1)
    $json.CopyTo($buf, 1)
    Write-Frame $Ch $buf $buf.Length
}

function Read-Control($Ch) {
    $p = Read-Frame $Ch
    if ($p[0] -ne 0) { throw 'Unexpected data from the other PC' }
    return ([Text.Encoding]::UTF8.GetString($p, 1, $p.Length - 1) | ConvertFrom-Json)
}

# Why a transfer failed: a text of this script (throw) as it is, else what to do, then the reason Windows gives. Only a
# network error blames the network
function Get-FailText($err) {
    $text = $err.Exception.Message
    if ("$($err.FullyQualifiedErrorId)" -eq $text) { return $text }
    $why = $err.Exception.GetBaseException()
    if ($why -is [Net.Sockets.SocketException]) { 'The transfer stopped. Check both PCs and the network, then try again.' } else { 'The transfer stopped. Try again.' }
    $why.Message
}

function Close-Channel($Ch) {
    if (-not $Ch) { return }
    try { $Ch.Aes.Dispose(); $Ch.Hmac.Dispose() } catch {}
}

# Live line: [ /  ] 45%  120 MB of 300 MB  12 MB/s  0:10
$script:LastDraw = [long]0
function Write-Transfer([long]$Done, [long]$Total, $Watch) {
    if ($script:ProgressHidden) { return }
    $now = $Watch.ElapsedMilliseconds
    if ($Done -lt $Total -and $now -ge $script:LastDraw -and ($now - $script:LastDraw) -lt 200) { return }
    $script:LastDraw = $now
    $frac = if ($Total -gt 0) { [Math]::Min(1.0, $Done / $Total) } else { 1.0 }
    $rate = if ($now -gt 0) { $Done * 1000.0 / $now } else { 0 }
    Write-LiveLine ('{0}%  {1} of {2}  {3}/s' -f [int][Math]::Floor($frac * 100), (Format-Size $Done), (Format-Size $Total), (Format-Size $rate)) $Watch.Elapsed
}

# =====================================================================
#  TRANSFER: connect, and the two stream halves (push data out / pull data in).
#  The PC that connects is always the TCP client; files flow whichever way the
#  hello message asks, so only the PC on Receive ever needs an open port.
# =====================================================================
function Connect-Host([string]$Address) {
    $client = New-Object Net.Sockets.TcpClient
    try {
        $ar = $client.BeginConnect($Address, $Port, $null, $null)
        if (-not $ar.AsyncWaitHandle.WaitOne(5000)) { throw 'timeout' }
        $client.EndConnect($ar)
    } catch {
        $client.Close()
        throw "No answer from ${Address}: open Receive on that PC, on the same network"
    }
    $client.ReceiveTimeout = 30000
    $client.SendTimeout    = 30000
    return $client
}

# Streams $Items out over an open channel, then waits for the far side to confirm.
# Returns Count, Bytes and Skipped (files that could not be opened, or shrank while sent).
# A file that shrinks is ended with a 'skip' message; 'done' lists the skipped files for the far side.
function Write-Items($Ch, $Items) {
    $total = [long]0
    foreach ($it in $Items) { $total += $it.Size }
    $buf = New-Object byte[] ($Chunk + 1)
    $buf[0] = 1
    $done = [long]0
    $count = 0
    $skipped = New-Object System.Collections.ArrayList
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $script:LastDraw = [long]0
    foreach ($it in $Items) {
        $fs = $null
        try { $fs = [IO.File]::Open($it.Full, 'Open', 'Read', 'ReadWrite') }
        catch { [void]$skipped.Add($it.Rel); $total -= $it.Size; continue }
        $left = [long]0
        try {
            $size = [long]$fs.Length
            $total += $size - $it.Size
            Write-Control $Ch @{ t = 'file'; path = $it.Rel; size = $size }
            $left = $size
            while ($left -gt 0) {
                $n = $fs.Read($buf, 1, [int][Math]::Min([long]$Chunk, $left))
                if ($n -le 0) { break }
                Write-Frame $Ch $buf ($n + 1)
                $left -= $n
                $done += $n
                Write-Transfer $done $total $sw
            }
        } finally { $fs.Dispose() }
        if ($left -gt 0) {
            Write-Control $Ch @{ t = 'skip' }
            [void]$skipped.Add($it.Rel)
            $total -= $left
            continue
        }
        $count++
    }
    Write-Control $Ch @{ t = 'done'; skipped = @($skipped | Select-Object -First 50); skippedCount = $skipped.Count }
    $end = Read-Control $Ch
    if ($end.t -ne 'done' -or [int]$end.count -ne $count) { throw 'The other PC did not confirm every file' }
    return [pscustomobject]@{ Count = $count; Bytes = $done; Skipped = $skipped.ToArray() }
}

# Saves files coming in over an open channel until 'done', then confirms.
# Returns Count, Bytes, Saved (top-level names), and Skipped / SkippedCount as the sender reports them.
# (Resolve-Target is defined below.)
function Read-Items($Ch, [string]$SaveDir, [long]$Total) {
    $tops  = @{}
    $saved = New-Object System.Collections.ArrayList
    $skippedNames = @()
    $skippedCount = 0
    $bytes = [long]0
    $count = 0
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $script:LastDraw = [long]0
    while ($true) {
        $msg = Read-Control $Ch
        if ($msg.t -eq 'done') {
            # Names come from the other PC: control characters removed before they are shown
            $skippedNames = @($msg.skipped | Where-Object { $_ } | ForEach-Object { ([string]$_) -replace '[\x00-\x1F\x7F]', '' })
            $skippedCount = [Math]::Max([int]$msg.skippedCount, $skippedNames.Count)
            break
        }
        if ($msg.t -ne 'file') { throw 'Unexpected data from the other PC' }
        $target = Resolve-Target $SaveDir ([string]$msg.path) $tops
        $left = [long]$msg.size
        if ($left -lt 0) { throw 'Unexpected data from the other PC' }
        # A free .part name: an existing file of that name is never replaced
        $part = "$target.part"
        for ($i = 2; Test-PathQuiet $part; $i++) { $part = "$target.$i.part" }
        $fs = [IO.File]::Open($part, 'CreateNew', 'Write', 'None')
        $ok = $false
        $skip = $false
        try {
            while ($left -gt 0) {
                $p = Read-Frame $Ch
                # A control message here is the sender's 'skip': the file shrank while it was sent
                if ($p[0] -eq 0) {
                    $c = [Text.Encoding]::UTF8.GetString($p, 1, $p.Length - 1) | ConvertFrom-Json
                    if ($c.t -ne 'skip') { throw 'Unexpected data from the other PC' }
                    $skip = $true
                    break
                }
                $n = $p.Length - 1
                if ($p[0] -ne 1 -or $n -lt 1 -or $n -gt $left) { throw 'Unexpected data from the other PC' }
                $fs.Write($p, 1, $n)
                $left -= $n
                $bytes += $n
                Write-Transfer $bytes ([Math]::Max($Total, $bytes)) $sw
            }
            $ok = -not $skip
        } finally {
            $fs.Dispose()
            if (-not $ok) { Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue }
        }
        if ($skip) { continue }
        [IO.File]::Move($part, $target)
        $count++
        $top = $target.Substring([IO.Path]::GetFullPath($SaveDir).TrimEnd('\', '/').Length + 1) -split '[\\/]' | Select-Object -First 1
        if ($saved -notcontains $top) { [void]$saved.Add($top) }
    }
    Write-Control $Ch @{ t = 'done'; count = $count }
    return [pscustomobject]@{ Count = $count; Bytes = $bytes; Saved = $saved.ToArray(); Skipped = $skippedNames; SkippedCount = $skippedCount }
}

# Pick the PC to connect to; returns the chosen row (Name, Address, Shared) or 'back' / 'quit'.
# -Pull lists how many files each PC is sharing instead of its address.
function Select-Host([string]$Action, [string]$Summary, [switch]$Pull) {
    $search = $true
    while ($true) {
        if ($search) {
            Clear-Host
            Write-Banner "Filesend > $Action"
            Say "  $Summary" 'Gray'
            Write-LiveLine 'Searching'
            $found = @(Find-Receivers $Settings.Peers | Select-Object -First 6)
        }
        Clear-Host
        Write-Banner "Filesend > $Action"
        if (-not $found.Count) {
            Say "  No PC found. Open Receive on the other PC." 'Yellow'
            Say-More $Summary
        } elseif ($Pull -and -not @($found | Where-Object { $_.Shared -gt 0 }).Count) {
            Say "  No PC is sharing files. Choose Receive there and drop files to share." 'Yellow'
            Say-More $Summary
        } else { Say "  $Summary" 'Gray' }
        $keys = 'abcdef'
        Write-Option '1' 'Type address'
        Write-Option '2' 'Search again'
        Write-Option '--' 'PCs'
        for ($n = 0; $n -lt $found.Count; $n++) {
            $f = $found[$n]
            $tag = if ($Pull) {
                if ($f.Shared -gt 0) { '{0} file{1}' -f $f.Shared, $(if ($f.Shared -ne 1) { 's' }) } else { 'nothing shared' }
            } else { $f.Address }
            Write-Option "$($keys[$n])" "$($f.Name)|$tag"
        }
        Write-Option '<' 'Back'
        $default = if (-not $search) { '1' } elseif ($n) { 'a' } else { '2' }
        $search = $true
        $k = Read-Menu $default
        if ($k -eq '0') { return 'quit' }
        if ($k -eq '<') { return 'back' }
        if ($k -eq '2') { continue }
        if ($k -ne '1') { return $found[$keys.IndexOf($k)] }
        Clear-Host
        Write-Banner "Filesend > $Action > Type address"
        $a = "$(Read-Ask 'PC name or address')".Trim()
        if ($a) { return [pscustomobject]@{ Name = $a; Address = $a; Shared = 0 } }
        # Blank: the same list again at once, without another search
        $search = $false
    }
}

# Files the sending PC skipped (in use, no access, or changed while sent), as it reported them
function Write-Skipped($r) {
    foreach ($s in @($r.Skipped | Select-Object -First 10)) { Say-More "skipped (in use or no access): $s" }
    if ($r.SkippedCount -gt 10) { Say-More "and $($r.SkippedCount - 10) more skipped" }
}

function Save-Peer([string]$Address) {
    $Settings.Peers = @(@($Address) + @($Settings.Peers | Where-Object { $_ -ne $Address }) | Select-Object -First 5)
    Export-Settings
}

# =====================================================================
#  OPTION 1 - SEND  (push files to a PC that has Receive open)
# =====================================================================
function Invoke-Send {
    $code  = Get-Code
    if (-not $code) { return 'back' }
    while ($true) {
        $paths = @(Read-DroppedPaths 'files or folders')
        if (-not $paths.Count) { return 'back' }
        $items = @(Get-SendItems $paths)
        if ($items.Count) { break }
        Say "  No files in there. Drop something else." 'Yellow'
    }
    $total = [long]0
    foreach ($it in $items) { $total += $it.Size }
    $summary = '{0} file{1}, {2}' -f $items.Count, $(if ($items.Count -ne 1) { 's' }), (Format-Size $total)
    $to = Select-Host 'Send' $summary
    if ($to -is [string]) { return $to }
    Clear-Host
    Write-Banner 'Filesend > Send'
    Say "  $summary -> $($to.Name)" 'Gray'
    Write-Host ''
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $client = $null
    $ch = $null
    try {
        Write-LiveLine "Connecting to $($to.Name)" $sw.Elapsed
        $client = Connect-Host $to.Address
        $ch = Open-Channel $client.GetStream() $code $true
        Write-Control $ch @{ t = 'hello'; mode = 'push'; name = [Environment]::MachineName; count = $items.Count; total = $total }
        $reply = Read-Control $ch
        if ($reply.t -ne 'ok') { throw 'Unexpected data from the other PC' }
        $r = Write-Items $ch $items
        $name = Format-PeerName ([string]$reply.name)
        Write-StepResult $true ('{0} file{1} to {2}, {3}' -f $r.Count, $(if ($r.Count -ne 1) { 's' }), $name, (Format-Size $r.Bytes)) $sw.Elapsed
        foreach ($s in $r.Skipped) { Say-More "skipped (in use or no access): $s" }
        Save-Peer $to.Address
    } catch {
        Write-StepResult $false "Not sent to $($to.Name)" $sw.Elapsed
        $why = @(Get-FailText $_)
        Say "  $($why[0])" 'Red'
        if ($why[1]) { Say-More $why[1] }
    } finally {
        if (-not $script:ProgressHidden) { Clear-LiveLine }
        Close-Channel $ch
        if ($client) { $client.Close() }
    }
}

# =====================================================================
#  OPTION 2 - FETCH  (pull files a PC has Receive open and shared)
# =====================================================================
function Invoke-Fetch {
    $code = Get-Code
    if (-not $code) { return 'back' }
    $dir  = Get-SaveDir
    $from = Select-Host 'Fetch' 'Pull files from a PC that has Receive open and shared' -Pull
    if ($from -is [string]) { return $from }
    Clear-Host
    Write-Banner 'Filesend > Fetch'
    Say "  From $($from.Name)" 'Gray'
    Say-More "Save to $dir" -Whole
    Write-Host ''
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $client = $null
    $ch = $null
    try {
        Write-LiveLine "Connecting to $($from.Name)" $sw.Elapsed
        $client = Connect-Host $from.Address
        $ch = Open-Channel $client.GetStream() $code $true
        Write-Control $ch @{ t = 'hello'; mode = 'pull'; name = [Environment]::MachineName }
        $reply = Read-Control $ch
        if ($reply.t -eq 'no') { Say "  $($reply.reason)" 'Yellow'; return }
        if ($reply.t -ne 'ok') { throw 'Unexpected data from the other PC' }
        $r = Read-Items $ch $dir ([long]$reply.total)
        $name = Format-PeerName ([string]$reply.name)
        Write-StepResult $true ('{0} file{1} from {2}, {3}' -f $r.Count, $(if ($r.Count -ne 1) { 's' }), $name, (Format-Size $r.Bytes)) $sw.Elapsed
        foreach ($s in @($r.Saved | Select-Object -First 10)) { Say-More $s }
        if ($r.Saved.Count -gt 10) { Say-More "and $($r.Saved.Count - 10) more" }
        Write-Skipped $r
        Save-Peer $from.Address
    } catch {
        Write-StepResult $false "Not fetched from $($from.Name)" $sw.Elapsed
        $why = @(Get-FailText $_)
        Say "  $($why[0])" 'Red'
        if ($why[1]) { Say-More $why[1] }
    } finally {
        if (-not $script:ProgressHidden) { Clear-LiveLine }
        Close-Channel $ch
        if ($client) { $client.Close() }
    }
}

# =====================================================================
#  OPTION 3 - RECEIVE  (wait; take pushed files, serve shared files to a Fetch)
# =====================================================================
function ConvertTo-SafeName([string]$name) {
    $n = $name
    foreach ($c in [IO.Path]::GetInvalidFileNameChars()) { $n = $n.Replace([string]$c, '_') }
    $n = $n.Trim().TrimEnd('.')
    if (-not $n -or $n.Length -gt 200) { throw 'File name not allowed' }
    if ($n -match '^(CON|PRN|AUX|NUL|COM\d|LPT\d)(\..*)?$') { $n = "_$n" }
    return $n
}

# 'name.ext', else 'name (2).ext', 'name (3).ext': nothing already there is replaced
function Get-FreeName([string]$dir, [string]$name, [bool]$IsFolder) {
    if (-not (Test-PathQuiet (Join-Path $dir $name))) { return $name }
    $stem = if ($IsFolder) { $name } else { [IO.Path]::GetFileNameWithoutExtension($name) }
    $ext  = if ($IsFolder) { '' } else { [IO.Path]::GetExtension($name) }
    for ($i = 2; ; $i++) {
        $try = "$stem ($i)$ext"
        if (-not (Test-PathQuiet (Join-Path $dir $try))) { return $try }
    }
}

# Where a received file goes: always inside $Root, whatever the sender says its path is.
# $Tops maps each sent top folder to the free name it got in this transfer.
function Resolve-Target([string]$Root, [string]$Rel, [hashtable]$Tops) {
    $segs = @($Rel -split '[\\/]' | ForEach-Object { ConvertTo-SafeName $_ })
    if ($segs.Count -lt 1 -or $segs.Count -gt 64) { throw 'File name not allowed' }
    $dir = $Root
    if ($segs.Count -gt 1) {
        if (-not $Tops.ContainsKey($segs[0])) {
            $Tops[$segs[0]] = Get-FreeName $Root $segs[0] $true
            New-Item -ItemType Directory -Path (Join-Path $Root $Tops[$segs[0]]) -Force | Out-Null
        }
        $dir = Join-Path $Root $Tops[$segs[0]]
        for ($i = 1; $i -lt $segs.Count - 1; $i++) { $dir = Join-Path $dir $segs[$i] }
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    $full = [IO.Path]::GetFullPath((Join-Path $dir (Get-FreeName $dir $segs[-1] $false)))
    $rootFull = [IO.Path]::GetFullPath($Root).TrimEnd('\', '/') + [IO.Path]::DirectorySeparatorChar
    if (-not $full.StartsWith($rootFull, [StringComparison]::OrdinalIgnoreCase)) { throw 'File name not allowed' }
    return $full
}

# One connection. A 'push' sender streams files in; a 'pull' fetcher receives $ShareItems.
# Returns a result tagged Kind = recv | sent | rejected.
function Serve-Connection($Client, [string]$Code, [string]$SaveDir, $ShareItems) {
    $Client.ReceiveTimeout = 30000
    $Client.SendTimeout    = 30000
    $net = $Client.GetStream()
    $ch = $null
    try {
        $ch = Open-Channel $net $Code $false
        try { $hello = Read-Control $ch }
        catch {
            # Tell the other PC why, in the one message that needs no key
            if ($_.Exception.Message -eq $BadCode) { try { $net.Write([BitConverter]::GetBytes([int]-1), 0, 4) } catch {} }
            throw
        }
        if ($hello.t -ne 'hello') { throw 'Unexpected data from the other PC' }
        $peer = Format-PeerName ([string]$hello.name)
        # An empty list can arrive as $null, and @($null).Count is 1: normalize before counting
        $share = @(); if ($ShareItems) { $share = @($ShareItems) }
        if ("$($hello.mode)" -eq 'pull') {
            if (-not $share.Count) {
                Write-Control $ch @{ t = 'no'; reason = 'This PC is not sharing any files for Fetch' }
                return [pscustomobject]@{ Kind = 'rejected'; Peer = $peer }
            }
            $total = [long]0
            foreach ($it in $share) { $total += $it.Size }
            Write-Control $ch @{ t = 'ok'; name = [Environment]::MachineName; count = $share.Count; total = $total }
            $r = Write-Items $ch $share
            return [pscustomobject]@{ Kind = 'sent'; Peer = $peer; Count = $r.Count; Bytes = $r.Bytes; Skipped = $r.Skipped }
        }
        Write-Control $ch @{ t = 'ok'; name = [Environment]::MachineName }
        $r = Read-Items $ch $SaveDir ([long]$hello.total)
        return [pscustomobject]@{ Kind = 'recv'; Peer = $peer; Count = $r.Count; Bytes = $r.Bytes; Saved = $r.Saved; Skipped = $r.Skipped; SkippedCount = $r.SkippedCount }
    } finally {
        if (-not $script:ProgressHidden) { Clear-LiveLine }
        Close-Channel $ch
    }
}

function Invoke-Receive {
    $code = Get-Code
    if (-not $code) { return 'back' }
    $dir  = Get-SaveDir
    Say ""
    Say-More "Files for the other PC to Fetch: drop them here, or a blank line to only receive"
    $dropped = @(Read-DroppedPaths 'files to share' -AllowEmpty)
    if ($script:AskBack) { return 'back' }
    $shareItems = @(); if ($dropped.Count) { $shareItems = @(Get-SendItems $dropped) }
    Enable-Firewall
    if (Test-PublicNetwork) { Say "  Receive works on a Private network only, and this one is Public" 'Yellow'; Say-More "Change it in Settings > Network & internet > network name" }
    $listener = New-Object Net.Sockets.TcpListener ([Net.IPAddress]::Any, $Port)
    try { $listener.Start() }
    catch { Say "  Port $Port is busy: Receive is already open in another window" 'Red'; return }
    $udp = $null
    try { $udp = New-Object Net.Sockets.UdpClient $Port } catch {}
    $addresses = (@(Get-LocalAddresses | ForEach-Object { $_.Address }) -join ', ')
    Say ""
    Say-More "This PC   $([Environment]::MachineName)   $addresses"
    Say-More "Save to   $dir" -Whole
    if (@($shareItems).Count) {
        $st = [long]0; foreach ($it in $shareItems) { $st += $it.Size }
        Say ("  Sharing   {0} file{1}, {2} for Fetch" -f @($shareItems).Count, $(if (@($shareItems).Count -ne 1) { 's' }), (Format-Size $st)) 'Gray'
    }
    Say ""
    try { while ([Console]::KeyAvailable) { [void][Console]::ReadKey($true) } } catch {}
    $seen = $false
    $open = [Diagnostics.Stopwatch]::StartNew(); $next = 0
    try {
        while ($true) {
            if ($open.ElapsedMilliseconds -ge $next) { Write-LiveLine 'Waiting, any key stops' $open.Elapsed; $next = $open.ElapsedMilliseconds + 250 }
            $key = $false
            try { $key = [Console]::KeyAvailable } catch {}
            if ($key) { [void][Console]::ReadKey($true); break }
            if ($udp -and $udp.Available -gt 0) { Send-DiscoveryReply $udp (@($shareItems).Count); continue }
            if (-not $listener.Pending()) { Start-Sleep -Milliseconds 100; continue }
            $client = $listener.AcceptTcpClient()
            $who = "$($client.Client.RemoteEndPoint.Address)"
            # The PC that connects speaks first: wait up to 10 s for it, a key still stops the wait
            $wait = [Diagnostics.Stopwatch]::StartNew()
            $stop = $false
            while ($client.Available -lt 1 -and $wait.ElapsedMilliseconds -lt 10000) {
                $key = $false
                try { $key = [Console]::KeyAvailable } catch {}
                if ($key) { [void][Console]::ReadKey($true); $stop = $true; break }
                Start-Sleep -Milliseconds 100
            }
            if ($stop) { $client.Close(); break }
            $seen = $true
            if ($client.Available -lt 1) { $client.Close(); Say "  $who connected but sent nothing; dropped" 'Gray'; continue }
            $sw = [Diagnostics.Stopwatch]::StartNew()
            try {
                $r = Serve-Connection $client $code $dir $shareItems
                if ($r.Kind -eq 'rejected') {
                    Say "  $($r.Peer) tried to Fetch, but nothing is shared" 'Yellow'
                } elseif ($r.Kind -eq 'sent') {
                    Write-StepResult $true ('{0} file{1} to {2} (fetched), {3}' -f $r.Count, $(if ($r.Count -ne 1) { 's' }), $r.Peer, (Format-Size $r.Bytes)) $sw.Elapsed
                    foreach ($s in $r.Skipped) { Say-More "skipped (in use or no access): $s" }
                } else {
                    Write-StepResult $true ('{0} file{1} from {2}, {3}' -f $r.Count, $(if ($r.Count -ne 1) { 's' }), $r.Peer, (Format-Size $r.Bytes)) $sw.Elapsed
                    foreach ($s in @($r.Saved | Select-Object -First 10)) { Say-More $s }
                    if ($r.Saved.Count -gt 10) { Say-More "and $($r.Saved.Count - 10) more" }
                    Write-Skipped $r
                }
            } catch {
                Write-StepResult $false "From $who" $sw.Elapsed
                foreach ($line in @(Get-FailText $_)) { Say-More $line }
            } finally { $client.Close() }
            # Keys pressed during the transfer would stop the wait
            try { while ([Console]::KeyAvailable) { [void][Console]::ReadKey($true) } } catch {}
        }
    } finally {
        Clear-LiveLine
        $listener.Stop()
        if ($udp) { $udp.Close() }
    }
    # The key that stopped it is enough when no PC connected: nothing to read
    if ($seen) { Say "  Stopped" 'Gray' } else { Say-Cancelled 'Stopped' }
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
$last     = ''
$Settings = Import-Settings
Show-FolderLeft (Get-SaveDir -Quiet)
$labels = @{ '1' = 'Send'; '2' = 'Fetch'; '3' = 'Receive' }
while ($true) {
    Write-Banner 'Filesend'
    Write-Option '1' 'Send'
    Write-Option '2' 'Fetch'
    Write-Option '3' 'Receive'
    Write-Option '4' 'Settings'
    $choice = Read-Menu $last
    if ($choice -eq '0') { break }
    if ($choice -eq '4') {
        if (@(Show-Settings) -contains 'quit') { break }
        Clear-Host
        continue
    }
    $last = $choice
    # The footer offers the same action again: 1 = again, 2 = menu, 0 = exit
    do {
        $again = $false
        Clear-Host
        Write-Banner "Filesend > $($labels[$choice])"
        $nav = switch ($choice) { '1' { @(Invoke-Send) } '2' { @(Invoke-Fetch) } '3' { @(Invoke-Receive) } }
        if ($nav -contains 'quit') { return }
        if ($nav -contains 'back') { break }
        $next = Read-Footer -Again $labels[$choice]
        if ($next -eq '0') { return }
        if ($next -eq '1') { $again = $true }
    } while ($again)
    Clear-Host
}

# irm "https://github.com/therepos/windows/raw/main/apps/filesync.ps1?$(Get-Random)" | iex
# Purpose: Compare two folders by file content, copy what is missing, replace older versions, remove duplicates
# =============================================================================
# Usage:
#   1 = Compare A and B   count files in A and B; view a page at a time or save a report to Downloads
#   2 = Add: A -> B       copy files B does not have
#   3 = Add: B -> A       copy files A does not have
#   4 = Add: A <> B       2 and 3 together; never replaces a file
#   5 = Replace: A -> B   newer in A, same name and place: replace B's copy (the old copy to the Recycle Bin)
#   6 = Replace: B -> A   newer in B, same name and place: replace A's copy (the old copy to the Recycle Bin)
#   7 = Sync              add both ways, then replace every older copy (same date, different content: left alone)
#   8 = Duplicates        identical files inside A or B: keep the oldest, the rest to the Recycle Bin
#   9 = Settings          Folder A, Folder B, and the 'filesync' shortcut (local copy in %LOCALAPPDATA%\filesync)
#   0 = Exit
#
# Note:
#   Same file = same name, size and SHA-256 in any folder; contents are read only for name and size matches
#   Only Replace, Sync and Duplicates change existing files, always after listing them and asking
#   Replace and Duplicates use the Recycle Bin; network, mapped and removable (USB, SD card) drives have none, so
#   there Duplicates asks you to type yes and Replace overwrites for good
#   A path too long for the Recycle Bin is moved to <folder>\~filesync-bin first, then recycled (moved back if that fails)
#   Works with OneDrive and SharePoint (online-only files download), network drives, paths over 260 chars
#   Before a change the first 10 files are shown; v at the y/n/v prompt shows all
#   Folders are kept only while the window is open (fine on a shared PC). No admin, no downloads
# =============================================================================

$Version      = '2027.01.03.2'
$ToolDir      = Join-Path $env:LOCALAPPDATA 'filesync'
$ScriptUrl    = 'https://github.com/therepos/windows/raw/main/apps/filesync.ps1'
$Preview      = 10                      # lines shown before "... and N more"
$PageSize     = 40                      # lines per page when viewing a full list

# Restored when the menu ends: run via irm | iex, this script shares the user's session
$OldErrorAction        = $ErrorActionPreference
$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'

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

# =====================================================================
#  INPUT HELPERS
# =====================================================================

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

# Typed or dragged folder -> full path without a trailing slash, or $null (reason shown)
function Resolve-Folder([string]$answer) {
    $path = [Environment]::ExpandEnvironmentVariables($answer.Trim().Trim('"').Trim("'"))
    if ($path -match '^[A-Za-z]:$') { $path += '\' }
    if (-not (Test-PathQuiet $path 'Container')) {
        Say '  Cannot open this folder. Check the path, or that OneDrive is signed in.' 'Yellow'
        Say-More $path -Whole
        return $null
    }
    try { Get-ChildItem -LiteralPath $path -Force -ErrorAction Stop | Select-Object -First 1 | Out-Null }
    catch { Say '  Cannot read this folder. Try another folder.' 'Red'; Say-More $path -Whole; Say-More $_.Exception.Message; return $null }
    $p = (Resolve-Path -LiteralPath $path).ProviderPath
    if ($p.Length -gt 3) { $p = $p.TrimEnd('\') }
    return $p
}

# True when the two folders are the same or one is inside the other
function Test-Overlap([string]$a, [string]$b) {
    if (-not $a -or -not $b) { return $false }
    $a = $a.TrimEnd('\') + '\'
    $b = $b.TrimEnd('\') + '\'
    $a.StartsWith($b, [StringComparison]::OrdinalIgnoreCase) -or $b.StartsWith($a, [StringComparison]::OrdinalIgnoreCase)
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

function Format-Size([long]$bytes) {
    if ($bytes -ge 1GB) { return '{0:N1} GB' -f ($bytes / 1GB) }
    if ($bytes -ge 1MB) { return '{0:N0} MB' -f ($bytes / 1MB) }
    return '{0:N0} KB' -f [Math]::Max(1, $bytes / 1KB)
}

# =====================================================================
#  FOLDERS  (asked on first use in each run; nothing is saved to disk)
# =====================================================================
$Settings = [pscustomobject]@{ FolderA = $null; FolderB = $null }

# Blank keeps the folder as it is (not set stays not set)
function Set-FolderSetting([string]$Which) {
    $current = $Settings."Folder$Which"
    $other   = if ($Which -eq 'A') { $Settings.FolderB } else { $Settings.FolderA }
    Say-More "Folder ${Which}: type or drag it here (a drive like Z:\ works too)"
    while ($true) {
        $answer = Read-Ask "Folder $Which$(if ($current) { " [$current]" })"
        if ($script:AskBack -or [string]::IsNullOrWhiteSpace($answer)) { $script:SayWarned = $false; return }
        $p = Resolve-Folder $answer
        if (-not $p) { continue }
        if (Test-Overlap $p $other) {
            Say "  Folder A and Folder B cannot be the same, or one inside the other" 'Yellow'
            continue
        }
        $Settings."Folder$Which" = $p
        $script:SayWarned = $false
        return
    }
}

# The named folders must be set (asked on first use) and reachable right now; false = back to the menu
function Confirm-Folders([string[]]$Which = @('A', 'B')) {
    foreach ($w in $Which) {
        $cur = $Settings."Folder$w"
        if ($cur -and (Test-PathQuiet $cur 'Container')) { continue }
        if ($cur) { Say "  Folder $w is not available right now" 'Yellow'; Say-More $cur -Whole }
        Set-FolderSetting $w
        if (-not (Test-PathQuiet $Settings."Folder$w" 'Container')) { Say-Cancelled; return $false }
    }
    return $true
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
    $labels = @{ '1' = 'Folder A'; '2' = 'Folder B'; '3' = 'Shortcut' }
    $k = ''
    while ($true) {
        $a     = if ($Settings.FolderA) { $Settings.FolderA } else { 'not set' }
        $b     = if ($Settings.FolderB) { $Settings.FolderB } else { 'not set' }
        $short = if (Test-Shortcut) { 'on' } else { 'off' }
        Clear-Host
        Write-Banner 'File Sync > Settings'
        Write-Option '1' "Folder A|$a"
        Write-Option '2' "Folder B|$b"
        Write-Option '3' "Shortcut|[$short]  filesync"
        Write-Option '4' 'Back'
        $k = Read-Menu $k
        if ($k -eq '4') { return 'back' }
        if ($k -eq '0') { return 'quit' }
        Clear-Host
        Write-Banner "File Sync > Settings > $($labels[$k])"
        switch ($k) {
            '1' { Set-FolderSetting 'A' }
            '2' { Set-FolderSetting 'B' }
            '3' { Switch-Shortcut }
        }
        if ((Read-Footer -Stay) -eq '0') { return 'quit' }
    }
}

# =====================================================================
#  SCAN
# =====================================================================

# Every file under $Root keyed by relative path (case-insensitive); unreadable items go to Errors. $Name: A or B, for the live line
function Get-FileMap([string]$Root, [string]$Name) {
    $map    = [System.Collections.Generic.Dictionary[string,object]]::new([StringComparer]::OrdinalIgnoreCase)
    $errors = New-Object System.Collections.Generic.List[string]
    $scanErrors = @()
    $sw = [Diagnostics.Stopwatch]::StartNew(); $next = 250; $n = 0
    Write-LiveLine "Reading $Name" $sw.Elapsed
    $items = @(Get-ChildItem -LiteralPath $Root -File -Recurse -Force -ErrorAction SilentlyContinue -ErrorVariable scanErrors | ForEach-Object {
        $n++
        if ($sw.ElapsedMilliseconds -ge $next) { Write-LiveLine ('Reading {0}  {1:N0} files' -f $Name, $n) $sw.Elapsed; $next = $sw.ElapsedMilliseconds + 250 }
        $_
    })
    Clear-LiveLine
    foreach ($f in $items) {
        $rel = $f.FullName.Substring($Root.Length).TrimStart('\')
        if (-not $map.ContainsKey($rel)) { $map.Add($rel, $f.PSObject.BaseObject) }
    }
    foreach ($e in $scanErrors) { $errors.Add("$($e.TargetObject): $($e.Exception.Message)") }
    [pscustomobject]@{ Map = $map; Errors = $errors }
}

# "name|size" -> list of relative paths with that name and size. Only files that share
# a name and size with another file can be the same file, so only those get read.
function Get-NameSizeIndex($map) {
    $ix = @{}                                   # hashtable keys are case-insensitive
    foreach ($rel in $map.Keys) {
        $f = $map[$rel]
        $k = "$($f.Name)|$($f.Length)"
        if (-not $ix.ContainsKey($k)) { $ix[$k] = New-Object System.Collections.Generic.List[string] }
        $ix[$k].Add($rel)
    }
    $ix
}


# =====================================================================
#  LONG PATHS  (over 260 characters: Windows PowerShell can list them but not open them)
# =====================================================================
# A few Windows calls with the \\?\ prefix, which has no length limit. Compiled once per run.
$LongPathCode = @'
using System;
using System.IO;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
public static class LongPath {
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern SafeFileHandle CreateFileW(string name, uint access, uint share, IntPtr sa, uint disposition, uint flags, IntPtr template);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern bool CopyFileW(string src, string dst, bool failIfExists);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern bool CreateDirectoryW(string path, IntPtr sa);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern uint GetFileAttributesW(string path);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern bool DeleteFileW(string path);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern bool RemoveDirectoryW(string path);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern bool MoveFileExW(string src, string dst, uint flags);
    static string P(string path) {
        if (path.StartsWith(@"\\?\")) return path;
        if (path.StartsWith(@"\\")) return @"\\?\UNC\" + path.Substring(2);
        return @"\\?\" + path;
    }
    static Exception Err() { return new IOException(new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error()).Message); }
    public static FileStream OpenRead(string path) {
        SafeFileHandle h = CreateFileW(P(path), 0x80000000u, 7u, IntPtr.Zero, 3u, 0x08000080u, IntPtr.Zero);
        if (h.IsInvalid) throw Err();
        return new FileStream(h, FileAccess.Read, 1 << 20);
    }
    public static bool FileExists(string path) { uint a = GetFileAttributesW(P(path)); return a != 0xFFFFFFFFu && (a & 0x10u) == 0; }
    public static bool DirExists(string path)  { uint a = GetFileAttributesW(P(path)); return a != 0xFFFFFFFFu && (a & 0x10u) != 0; }
    public static void Copy(string src, string dst, bool overwrite) { if (!CopyFileW(P(src), P(dst), !overwrite)) throw Err(); }
    public static void Delete(string path) { if (!DeleteFileW(P(path))) throw Err(); }
    public static void RemoveDirectory(string path) { if (!RemoveDirectoryW(P(path))) throw Err(); }
    public static void Move(string src, string dst) { if (!MoveFileExW(P(src), P(dst), 0)) throw Err(); }
    public static void CreateDirectory(string path) {
        path = path.TrimEnd('\\');
        if (path.Length <= 3 || DirExists(path)) return;
        int i = path.LastIndexOf('\\');
        if (i > 0) CreateDirectory(path.Substring(0, i));
        if (!CreateDirectoryW(P(path), IntPtr.Zero) && !DirExists(path)) throw Err();
    }
}
'@
$LongPaths = $false
try { Add-Type -TypeDefinition $LongPathCode -ErrorAction Stop; $LongPaths = $true } catch {}

function Open-FileRead([string]$path) {
    if ($LongPaths) { [LongPath]::OpenRead($path) } else { [IO.File]::OpenRead($path) }
}
function Test-File([string]$path) {
    if ($LongPaths) { [LongPath]::FileExists($path) } else { [IO.File]::Exists($path) }
}
function New-Folder([string]$path) {
    if ($LongPaths) { [LongPath]::CreateDirectory($path) } else { [IO.Directory]::CreateDirectory($path) | Out-Null }
}
function Copy-File([string]$src, [string]$dst, [bool]$overwrite) {
    if ($LongPaths) { [LongPath]::Copy($src, $dst, $overwrite) } else { [IO.File]::Copy($src, $dst, $overwrite) }
}
function Remove-File([string]$path) {
    if ($LongPaths) { [LongPath]::Delete($path) } else { [IO.File]::Delete($path) }
}
function Remove-Folder([string]$path) {
    if ($LongPaths) { [LongPath]::RemoveDirectory($path) } else { [IO.Directory]::Delete($path) }
}
function Move-File([string]$src, [string]$dst) {
    if ($LongPaths) { [LongPath]::Move($src, $dst) } else { [IO.File]::Move($src, $dst) }
}
# Folder part of a path without the .NET length check
function Get-ParentPath([string]$path) { $path.Substring(0, $path.LastIndexOf('\')) }

$Sha256 = [System.Security.Cryptography.SHA256]::Create()

# Content key "name|size|sha256" (lower case), or $null when the file cannot be read
function Get-ContentKey($f, $errors) {
    try {
        $s = Open-FileRead $f.FullName
        try { $h = [BitConverter]::ToString($Sha256.ComputeHash($s)).Replace('-', '') } finally { $s.Dispose() }
        return "$($f.Name)|$($f.Length)|$h".ToLowerInvariant()
    } catch {
        $msg = if ($_.Exception.InnerException) { $_.Exception.InnerException.Message } else { $_.Exception.Message }
        $errors.Add("$($f.FullName): $msg$(if ($f.FullName.Length -gt 259) { " (path is $($f.FullName.Length) characters long)" })")
        return $null
    }
}

# Read the contents of the given files, with a one-line progress counter
function Read-Contents([object[]]$list, $errors) {
    $keys = @{}
    $total = $list.Count
    $sw = [Diagnostics.Stopwatch]::StartNew(); $next = 0
    for ($i = 0; $i -lt $total; $i++) {
        if (-not $i -or $sw.ElapsedMilliseconds -ge $next) { Write-LiveLine "$($i + 1) of $total  Checking contents" $sw.Elapsed; $next = $sw.ElapsedMilliseconds + 250 }
        $item = $list[$i]
        $keys[$item.FullName] = Get-ContentKey $item $errors
    }
    if ($total) { Clear-LiveLine; Say "  Contents checked: $total file(s)" 'Gray' }
    $keys
}

# Key per file: the content key when read, "name|size" when nothing on the other side
# could match it, $null when it could not be read (then it is left out of every action)
function Get-Keys($map, $hashes) {
    $keys = @{}
    foreach ($rel in $map.Keys) {
        $f = $map[$rel]
        if ($hashes.ContainsKey($f.FullName)) { $keys[$rel] = $hashes[$f.FullName] }
        else { $keys[$rel] = "$($f.Name)|$($f.Length)".ToLowerInvariant() }
    }
    $keys
}

# Content key -> relative paths holding it
function Get-ByKey($keys) {
    $by = @{}
    foreach ($rel in $keys.Keys) {
        $k = $keys[$rel]
        if (-not $k) { continue }
        if (-not $by.ContainsKey($k)) { $by[$k] = New-Object System.Collections.Generic.List[string] }
        $by[$k].Add($rel)
    }
    $by
}

# =====================================================================
#  COMPARE
# =====================================================================

function Get-Comparison {
    Say ""
    Say-More "A: $($Settings.FolderA)" -Whole
    Say-More "B: $($Settings.FolderB)" -Whole
    $a = Get-FileMap $Settings.FolderA 'A'
    $b = Get-FileMap $Settings.FolderB 'B'
    $errors = New-Object System.Collections.Generic.List[string]
    foreach ($e in $a.Errors) { $errors.Add($e) }
    foreach ($e in $b.Errors) { $errors.Add($e) }

    # Files whose name and size appear on the other side are read; the rest cannot match
    $ixA = Get-NameSizeIndex $a.Map
    $ixB = Get-NameSizeIndex $b.Map
    $toRead = New-Object System.Collections.ArrayList
    foreach ($k in $ixA.Keys) {
        if (-not $ixB.ContainsKey($k)) { continue }
        foreach ($rel in $ixA[$k]) { [void]$toRead.Add($a.Map[$rel]) }
        foreach ($rel in $ixB[$k]) { [void]$toRead.Add($b.Map[$rel]) }
    }
    $hashes = Read-Contents $toRead $errors
    $keysA = Get-Keys $a.Map $hashes
    $keysB = Get-Keys $b.Map $hashes
    $byA = Get-ByKey $keysA
    $byB = Get-ByKey $keysB

    $missingB  = New-Object System.Collections.Generic.List[string]
    $missingA  = New-Object System.Collections.Generic.List[string]
    $different = New-Object System.Collections.ArrayList
    $elsewhere = New-Object System.Collections.Generic.List[string]
    $shown     = @{}

    foreach ($rel in $a.Map.Keys) {
        $k = $keysA[$rel]
        if (-not $k) { continue }
        if ($b.Map.ContainsKey($rel)) {
            $kb = $keysB[$rel]
            if (-not $kb) { continue }
            if ($kb -eq $k) { continue }                                      # same file, same place
            # Same place, different content: an edited version. Newer = 'A' or 'B', '' when dates match
            $gap = ($a.Map[$rel].LastWriteTimeUtc - $b.Map[$rel].LastWriteTimeUtc).TotalSeconds
            $newer = if ([Math]::Abs($gap) -le 2) { '' } elseif ($gap -gt 0) { 'A' } else { 'B' }
            [void]$different.Add([pscustomobject]@{ Path = $rel; Newer = $newer })
        } elseif ($byB.ContainsKey($k)) {
            $elsewhere.Add("A: $rel`n        = B: $($byB[$k][0])")            # same file, kept elsewhere in B
            $shown[$k] = $true
        } else {
            $missingB.Add($rel)
        }
    }
    foreach ($rel in $b.Map.Keys) {
        $k = $keysB[$rel]
        if (-not $k -or $a.Map.ContainsKey($rel)) { continue }
        if ($byA.ContainsKey($k)) {
            if (-not $shown.ContainsKey($k)) { $elsewhere.Add("B: $rel`n        = A: $($byA[$k][0])") }
        } else {
            $missingA.Add($rel)
        }
    }

    [pscustomobject]@{
        A         = $a
        B         = $b
        MissingB  = @($missingB | Sort-Object)
        MissingA  = @($missingA | Sort-Object)
        Different = @($different | Sort-Object Path)
        Elsewhere = @($elsewhere | Sort-Object)
        Errors    = @($errors)
    }
}

# One line of a list, under its title; the second line of a pair ("= other copy") 2 further in
function Show-Item([string]$item) { Say-More ('  ' + ($item -replace '\n *', "`n    ")) }

# Title, count and the first few lines; the rest is a count ("v" on the next prompt views all). -Warn: the title is a [WARN]
function Show-List([string]$title, [string[]]$items, [switch]$Warn) {
    $head = "$title ($($items.Count))"
    if ($Warn) { Say "  $head" 'Yellow' } else { Say-More $head }
    if (-not $items.Count) { Say-More '  none'; return }
    $items | Select-Object -First $Preview | ForEach-Object { Show-Item $_ }
    if ($items.Count -gt $Preview) { Say-More "  ... and $($items.Count - $Preview) more" }
}

# The whole list, a page at a time. -Banner: each page on its own screen under that title, ending
# with the footer (returns its key; n returns '1', the menu); without it the pages follow on the current screen.
function Show-Page([string]$title, [string[]]$items, [string]$Banner = '') {
    for ($i = 0; $i -lt $items.Count; $i += $PageSize) {
        $end = [Math]::Min($i + $PageSize, $items.Count)
        if ($Banner) { Clear-Host; Write-Banner $Banner } else { Say "" }
        Say-More "$title  $($i + 1)-$end of $($items.Count)"
        for ($j = $i; $j -lt $end; $j++) { Show-Item $items[$j] }
        if ($end -ge $items.Count) { break }
        Say ""
        if ((Read-Key "Next $([Math]::Min($PageSize, $items.Count - $end))? [Y/n]" 'yn' 'y') -ne 'y') {
            if ($Banner) { return '1' }
            break
        }
    }
    if ($Banner) { return (Read-Footer) }
}

# y/n question that also accepts v to view the full list first.
# -Critical (replaces or removes files): typed and confirmed with Enter; blank is no.
function Confirm-Action([string]$Prompt, [string]$Title, [string[]]$Items, [switch]$Critical) {
    while ($true) {
        if ($Critical) {
            $k = "$(Read-Ask "$Prompt [y/N, v = view list]")".Trim().ToLower()
            if ($k -eq 'yes') { $k = 'y' }
        } else {
            $k = Read-Key "$Prompt [y/N, v = view list]" 'ynv' 'n'
        }
        if ($k -eq 'v') { Show-Page $Title $Items; Say ""; continue }
        return ($k -eq 'y')
    }
}

# Files in both but different, as "path  (A newer)" lines
function Format-Different($items) {
    @($items | ForEach-Object {
        $tag = if ($_.Newer) { "$($_.Newer) newer" } else { 'same date, different content' }
        "$($_.Path)  ($tag)"
    })
}

# Files the scan could not read. -Failed after a job: every file that did not copy or delete, as the live line named none
function Show-Errors([string[]]$errors, [switch]$Failed) {
    if (-not $errors.Count) { return }
    Say ""
    $show = @($errors | Select-Object -First $(if ($Failed) { $errors.Count } else { 10 }))
    if ($errors.Count -gt $show.Count) { $show += "... and $($errors.Count - 10) more" }
    Say-List "$(if ($Failed) { 'Failed' } else { 'Not read' }) ($($errors.Count)):" $show 'Yellow'
    Say-More "Usual fixes: close the file if it is open, check the folder opens in File Explorer, or for OneDrive files choose 'Always keep on this device'"
}

# Everything Compare found, as one text file in Downloads; returns its path
function Save-Report($c, $sections) {
    $name = "Report FileSync $(Get-Date -Format 'yyyyMMdd-HHmm').txt"
    $path = Get-FreeFile (Join-Path (Get-DownloadsFolder) $name)
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add("File Sync report  $(Get-Date -Format 'yyyy-MM-dd HH:mm')")
    $lines.Add("A: $($Settings.FolderA)  ($($c.A.Map.Count) files)")
    $lines.Add("B: $($Settings.FolderB)  ($($c.B.Map.Count) files)")
    foreach ($sec in $sections) {
        $lines.Add(''); $lines.Add("$($sec.Title) ($($sec.Items.Count))")
        if (-not $sec.Items.Count) { $lines.Add('  none') }
        foreach ($i in $sec.Items) { $lines.Add("  $($i.Replace("`n", "`n  "))") }
    }
    if ($c.Errors.Count) {
        $lines.Add(''); $lines.Add("COULD NOT BE READ ($($c.Errors.Count))")
        foreach ($e in $c.Errors) { $lines.Add("  $e") }
    }
    $lines | Out-File -LiteralPath $path -Encoding UTF8
    return $path
}

# Counts first; each list can be viewed a page at a time or saved as a report
function Invoke-Compare {
    $c = Get-Comparison
    $sections = @(
        @{ Title = 'MISSING FROM B (ONLY IN A)';                              Items = $c.MissingB },
        @{ Title = 'MISSING FROM A (ONLY IN B)';                              Items = $c.MissingA },
        @{ Title = 'SAME FILE, DIFFERENT PLACE - NOT COPIED, THE OTHER SIDE HAS IT'; Items = $c.Elsewhere },
        @{ Title = 'IN BOTH BUT DIFFERENT (SAME PLACE, DIFFERENT CONTENT)';  Items = (Format-Different $c.Different) }
    )
    Show-Errors $c.Errors
    $top = 'File Sync > Compare A and B'
    $views = @{ '1' = 'Missing from B'; '2' = 'Missing from A'; '3' = 'Same file, different place'; '4' = 'In both but different' }
    $first = $true
    $saved = ''
    $k = ''
    while ($true) {
        # The first menu follows the scan on its screen; after a view it gets a fresh one
        if ($first) { Say "" } else { Clear-Host; Write-Banner $top }
        $first = $false
        if (-not $c.MissingA.Count -and -not $c.MissingB.Count -and -not $c.Different.Count) { Say "  A and B have the same files" 'Green' }
        Say-More "A: $($c.A.Map.Count) file(s)    B: $($c.B.Map.Count) file(s)"
        Write-Option '1' "Missing from B (only in A)|$($c.MissingB.Count)"
        Write-Option '2' "Missing from A (only in B)|$($c.MissingA.Count)"
        Write-Option '3' "Same file, different place|$($c.Elsewhere.Count)"
        Write-Option '4' "In both but different|$($c.Different.Count)"
        if ($saved) { Say-More 'Report saved to:'; Say-More $saved -Whole }
        Write-Option '5' "Save report to Downloads$(if ($saved) { "|$([IO.Path]::GetFileName($saved))" })"
        Write-Option '6' 'Back'
        $k = Read-Menu $k
        if ($k -eq '6') { return 'back' }
        if ($k -eq '0') { return 'quit' }
        # The screen shows the saved file, and 0 on an empty list: no screen of their own
        if ($k -eq '5') { $saved = Save-Report $c $sections; continue }
        $sec = $sections[[int]$k - 1]
        if (-not $sec.Items.Count) { continue }
        if ((Show-Page $sec.Title $sec.Items "$top > $($views[$k])") -eq '0') { return 'quit' }
    }
}

# =====================================================================
#  COPY
# =====================================================================

# The live line of a job names no file, so every file done is listed once it ends, by Ctrl+C too, with the file it stopped at
function Show-Done([string]$Head, [string[]]$Done, [string]$Current) {
    Clear-LiveLine
    if ($Done.Count) { Say-List $Head $Done 'Green' }
    if ($Current) { Say-List 'Stopped at:' $Current 'Yellow' }
}

# Each step of a job returns 'done' (or has a note to read), 'none' (nothing to do) or 'no' (declined). When a
# question was answered no and no step did anything, there is no result to read: back to the menu at once
function Close-Job([string[]]$Steps) {
    if ($Steps -contains 'no' -and $Steps -notcontains 'done') { Say-Cancelled 'Nothing changed' }
}

# Copy the files in $Missing from $Source into Folder $ToName; nothing there is ever replaced
function Copy-Missing([string]$FromName, [string]$ToName, $Source, [string[]]$Missing) {
    $to = $Settings."Folder$ToName"
    Say ""
    if (-not $Missing.Count) { Say "  $FromName -> ${ToName}: nothing to copy, $ToName already has every file in $FromName" 'Gray'; return 'none' }
    $title = "$FromName -> ${ToName}: FILES TO COPY"
    Show-List $title $Missing
    Say ""
    if (-not (Confirm-Action "Copy $($Missing.Count) file(s) into Folder ${ToName}?" $title $Missing)) { Say "  Skipped" 'Gray'; return 'no' }

    $n = 0; $current = ''
    $copied = New-Object System.Collections.Generic.List[string]
    $failed = New-Object System.Collections.Generic.List[string]
    $sw = [Diagnostics.Stopwatch]::StartNew(); $next = 0
    try {
        foreach ($rel in $Missing) {
            $n++
            if ($sw.ElapsedMilliseconds -ge $next) { Write-LiveLine "$n of $($Missing.Count)  Copying" $sw.Elapsed; $next = $sw.ElapsedMilliseconds + 250 }
            try {
                $dst = $to.TrimEnd('\') + '\' + $rel
                New-Folder (Get-ParentPath $dst)
                if (Test-File $dst) { continue }                 # appeared meanwhile: never replace
                $current = $rel
                Copy-File $Source[$rel].FullName $dst $false
                $copied.Add($rel)
            } catch {
                $msg = if ($_.Exception.InnerException) { $_.Exception.InnerException.Message } else { $_.Exception.Message }
                $failed.Add("${rel}: $msg")
            }
            $current = ''
        }
    } finally { Show-Done 'Copied:' $copied $current }
    Say "  Completed: $($copied.Count) copied into Folder $ToName$(if ($failed.Count) { ", $($failed.Count) failed" })" $(if ($failed.Count) { 'Yellow' } else { 'Green' })
    Show-Errors $failed -Failed
    return 'done'
}

# Scan errors mean the comparison may be incomplete: say so and let the user decide
function Confirm-Scan($c) {
    if (-not $c.Errors.Count) { return $true }
    Show-Errors $c.Errors
    Say "  Some items could not be read and are left alone. Others may be missed." 'Yellow'
    if ((Read-Key 'Continue anyway? [y/N]' 'yn' 'n') -eq 'y') { return $true }
    Say-Cancelled
    return $false
}

function Invoke-Sync([bool]$AtoB, [bool]$BtoA) {
    $c = Get-Comparison
    if (-not (Confirm-Scan $c)) { return }
    if ($c.Elsewhere.Count) { Say "  $($c.Elsewhere.Count) file(s) not copied: the other side has them in another folder" 'Yellow' }
    Close-Job @(
        if ($AtoB) { Copy-Missing 'A' 'B' $c.A.Map $c.MissingB }
        # Back at a question ends the job; what was copied before it stays
        if ($BtoA -and -not $script:AskBack) { Copy-Missing 'B' 'A' $c.B.Map $c.MissingA }
    )
}

# =====================================================================
#  UPDATE: replace the older of two differing copies with the newer one
# =====================================================================
# $AtoB: replace B's copy where A is newer; $BtoA: replace A's copy where B is newer
function Invoke-Update([bool]$AtoB, [bool]$BtoA, $c = $null) {
    if (-not $c) {
        $c = Get-Comparison
        if (-not (Confirm-Scan $c)) { return }
    }
    $todo = @($c.Different | Where-Object { ($AtoB -and $_.Newer -eq 'A') -or ($BtoA -and $_.Newer -eq 'B') })
    $tied = @($c.Different | Where-Object { -not $_.Newer })
    $other = @($c.Different | Where-Object { (-not $AtoB -and $_.Newer -eq 'A') -or (-not $BtoA -and $_.Newer -eq 'B') })
    Say ""
    if ($tied.Count) {
        Show-List 'SAME DATE, DIFFERENT CONTENT - LEFT ALONE, CHECK THESE BY HAND' @($tied | ForEach-Object { $_.Path }) -Warn
        Say ""
    }
    if ($other.Count) {
        $side = if ($AtoB) { 'B' } else { 'A' }
        Say "  $($other.Count) file(s) newer in $side left alone (use $(if ($AtoB) { '6' } else { '5' }) or 7 for those)" 'Yellow'
        Say ""
    }
    if (-not $todo.Count) {
        Say "  Nothing to replace" 'Gray'
        $miss = $null
        if ($AtoB -and -not $BtoA) { $miss = @{ To = 'B'; N = $c.MissingB.Count; Key = '2 (Add: A -> B)' } }
        if ($BtoA -and -not $AtoB) { $miss = @{ To = 'A'; N = $c.MissingA.Count; Key = '3 (Add: B -> A)' } }
        if ($miss -and $miss.N) { Say "  $($miss.N) file(s) are missing from $($miss.To); use $($miss.Key) to copy them" 'Yellow' }
        return $(if ($tied.Count) { 'done' } else { 'none' })
    }
    $title = 'OLDER COPIES TO REPLACE WITH THE NEWER VERSION'
    $lines = Format-Different $todo
    Show-List $title $lines
    Say ""
    # The older copy goes to the Recycle Bin where its drive has one; elsewhere it is overwritten
    $bin = @{ A = (Test-RecycleBin $Settings.FolderA); B = (Test-RecycleBin $Settings.FolderB) }
    foreach ($side in @($todo | ForEach-Object { if ($_.Newer -eq 'A') { 'B' } else { 'A' } } | Select-Object -Unique)) {
        if ($bin[$side]) { Say "  Older copies in $side go to the Recycle Bin" 'Gray' }
        else { Say "  No Recycle Bin on Folder ${side}'s drive: older copies there are gone for good" 'Yellow' }
    }
    if (-not (Confirm-Action "Replace $($todo.Count) older file(s)?" $title $lines -Critical)) { Say "  Skipped" 'Gray'; return 'no' }

    Add-Type -AssemblyName Microsoft.VisualBasic
    $script:HoldingN = 0
    $holdings = @{}
    $n = 0; $current = ''
    $done = New-Object System.Collections.Generic.List[string]
    $failed = New-Object System.Collections.Generic.List[string]
    $sw = [Diagnostics.Stopwatch]::StartNew(); $next = 0
    try {
        foreach ($d in $todo) {
            $n++
            if ($sw.ElapsedMilliseconds -ge $next) { Write-LiveLine "$n of $($todo.Count)  Replacing" $sw.Elapsed; $next = $sw.ElapsedMilliseconds + 250 }
            try {
                $src = $(if ($d.Newer -eq 'A') { $c.A.Map } else { $c.B.Map })[$d.Path].FullName
                $dst = $(if ($d.Newer -eq 'A') { $c.B.Map } else { $c.A.Map })[$d.Path].FullName
                $to  = if ($d.Newer -eq 'A') { 'B' } else { 'A' }
                $current = "$($d.Path)  ($($d.Newer) -> $to)"
                if ($bin[$to]) {
                    # Copy beside it first, so a failed copy leaves the older file where it was
                    $tmp = "$dst.~filesync"
                    Copy-File $src $tmp $true
                    $holding = $Settings."Folder$to".TrimEnd('\') + '\~filesync-bin'
                    $holdings[$holding] = $true
                    try { Remove-ToBin $dst $true $false $holding }
                    catch { $e = $_; try { Remove-File $tmp } catch {}; throw $e }
                    Move-File $tmp $dst
                } else {
                    Copy-File $src $dst $true
                }
                $done.Add($current)
            } catch {
                $msg = if ($_.Exception.InnerException) { $_.Exception.InnerException.Message } else { $_.Exception.Message }
                $failed.Add("${current}: $msg")
            }
            $current = ''
        }
    } finally { Show-Done 'Replaced:' $done $current }
    foreach ($h in @($holdings.Keys)) { Clear-Holding $h }
    Say "  Completed: $($done.Count) updated$(if ($failed.Count) { ", $($failed.Count) failed" })" $(if ($failed.Count) { 'Yellow' } else { 'Green' })
    if ($script:HoldingN) { Say "  $script:HoldingN older file(s) had paths too long for the Recycle Bin" 'Yellow'; Say-More "They went in through ~filesync-bin; restoring puts them back there" }
    Show-Errors $failed -Failed
    return 'done'
}

# Sync: copy the missing files both ways, then replace older copies with newer ones.
# One scan is enough: copying only adds files that were missing, so the list of
# files in both but different is still right.
function Invoke-FullSync {
    $c = Get-Comparison
    if (-not (Confirm-Scan $c)) { return }
    if ($c.Elsewhere.Count) { Say "  $($c.Elsewhere.Count) file(s) not copied: the other side has them in another folder" 'Yellow' }
    Close-Job @(
        Copy-Missing 'A' 'B' $c.A.Map $c.MissingB
        if (-not $script:AskBack) { Copy-Missing 'B' 'A' $c.B.Map $c.MissingA }
        if (-not $script:AskBack) { Invoke-Update $true $true $c }
    )
}

# =====================================================================
#  DUPLICATES: identical files inside one folder; keep the oldest copy
# =====================================================================

# Local drives (OneDrive included) have a Recycle Bin; network, mapped and removable (USB, SD card) drives do not
function Test-RecycleBin([string]$folder) {
    $root = [IO.Path]::GetPathRoot($folder)
    if ($root.StartsWith('\\')) { return $false }
    try {
        $type = "$((New-Object IO.DriveInfo $root).DriveType)"
        return ($type -ne 'Network' -and $type -ne 'Removable')
    } catch { return $false }
}

# Delete through the Windows shell: the only route that behaves on OneDrive folders.
# The shell cannot take paths over 260 characters, so such a file is first moved (same
# drive, so instant) to a short name under $Holding and recycled from there; an empty
# folder that long is simply removed. $Holding is $null when deleting permanently.
function Remove-ToBin([string]$path, [bool]$bin, [bool]$folder = $false, [string]$Holding = $null) {
    if (-not $bin) {
        if ($folder) { Remove-Folder $path } else { Remove-File $path }
        return
    }
    if ($folder) {
        if ($path.Length -gt 247) { Remove-Folder $path }
        else { [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($path, 'OnlyErrorDialogs', 'SendToRecycleBin') }
        return
    }
    $orig = $null
    if ($path.Length -gt 259 -and $Holding) {
        New-Folder $Holding
        $leaf = $path.Substring($path.LastIndexOf('\') + 1)
        $n = $script:HoldingN + 1
        $short = "$Holding\$n-$leaf"
        if ($short.Length -gt 259) {
            # Shorten the name, never the extension
            $ext  = [IO.Path]::GetExtension($leaf)
            $stem = [IO.Path]::GetFileNameWithoutExtension($leaf)
            $room = 259 - "$Holding\$n-".Length - $ext.Length
            $short = if ($room -ge 1) { "$Holding\$n-" + $stem.Substring(0, [Math]::Min($room, $stem.Length)) + $ext } else { "$Holding\$n$ext" }
        }
        if ($short.Length -gt 259) { throw "path too long for the Recycle Bin ($($path.Length) characters)" }
        Move-File $path $short
        $script:HoldingN = $n
        $orig = $path
        $path = $short
    }
    try {
        [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($path, 'OnlyErrorDialogs', 'SendToRecycleBin')
    } catch {
        $why = $_.Exception.Message
        if (-not $orig) { throw $why }
        # Not recycled: put the file back where it was
        try { Move-File $path $orig } catch { throw "$why (left in $path)" }
        $script:HoldingN--
        throw "$why (left in place)"
    }
}

# Remove the long-path holding folder once it is empty
function Clear-Holding([string]$Holding) {
    if ($Holding -and (Test-PathQuiet $Holding 'Container')) {
        try { if (-not @(Get-ChildItem -LiteralPath $Holding -Force -ErrorAction Stop).Count) { Remove-Folder $Holding } } catch {}
    }
}

function Invoke-Duplicates([string]$Which) {
    if (-not (Confirm-Folders @($Which))) { return }
    $root = $Settings."Folder$Which"
    Say ""
    Say-More "${Which}: $root" -Whole
    $m = Get-FileMap $root $Which
    $errors = New-Object System.Collections.Generic.List[string]
    foreach ($e in $m.Errors) { $errors.Add($e) }

    # Only files that share a name and size with another file in the folder are read
    $ix = Get-NameSizeIndex $m.Map
    $toRead = New-Object System.Collections.ArrayList
    foreach ($k in $ix.Keys) {
        if ($ix[$k].Count -lt 2) { continue }
        foreach ($rel in $ix[$k]) { [void]$toRead.Add($m.Map[$rel]) }
    }
    $hashes = Read-Contents $toRead $errors

    $groups = @{}
    foreach ($f in @($toRead)) {
        $k = $hashes[$f.FullName]
        if (-not $k) { continue }
        if (-not $groups.ContainsKey($k)) { $groups[$k] = New-Object System.Collections.ArrayList }
        [void]$groups[$k].Add($f)
    }
    # In each group keep the copy that was there first (creation date), then the shortest path
    $todo = New-Object System.Collections.ArrayList
    $bytes = [long]0
    foreach ($k in $groups.Keys) {
        if ($groups[$k].Count -lt 2) { continue }
        $sorted = @($groups[$k] | Sort-Object CreationTimeUtc, { $_.FullName.Length }, FullName)
        $keep = $sorted[0]
        foreach ($f in $sorted[1..($sorted.Count - 1)]) {
            [void]$todo.Add([pscustomobject]@{ File = $f; Keep = $keep; Rel = $f.FullName.Substring($root.Length).TrimStart('\'); KeepRel = $keep.FullName.Substring($root.Length).TrimStart('\') })
            $bytes += $f.Length
        }
    }
    $todo = @($todo | Sort-Object Rel)
    $groupCount = @($groups.Keys | Where-Object { $groups[$_].Count -gt 1 }).Count
    Show-Errors $errors
    Say ""
    Say-More "$Which has $($m.Map.Count) file(s)"
    if (-not $todo.Count) { Say "  No duplicates in $Which" 'Green'; return }

    Say ""
    Say-More "DUPLICATES IN $Which ($groupCount file(s) exist more than once, $($todo.Count) extra cop$(if ($todo.Count -eq 1) { 'y' } else { 'ies' }), $(Format-Size $bytes))"
    $title = 'TO DELETE   (the copy being kept is shown after =)'
    $lines = @($todo | ForEach-Object { "$($_.Rel)`n      = $($_.KeepRel)" })
    Show-List $title $lines
    Say ""

    $bin = Test-RecycleBin $root
    if ($bin) {
        if (-not (Confirm-Action "Send $($todo.Count) file(s) to the Recycle Bin?" $title $lines -Critical)) { Say-Cancelled 'Nothing deleted'; return }
    } else {
        if ($lines.Count -gt $Preview) {
            $view = Read-Key 'View the full list first? [y/N]' 'yn' 'n'
            if ($script:AskBack) { Say-Cancelled 'Nothing deleted'; return }
            if ($view -eq 'y') { Show-Page $title $lines; Say "" }
        }
        Say "  No Recycle Bin on this drive: deleted files cannot be restored" 'Yellow'
        if ("$(Read-Ask "Type yes to delete $($todo.Count) file(s) for good")".Trim() -ne 'yes') { Say-Cancelled 'Nothing deleted'; return }
    }

    Add-Type -AssemblyName Microsoft.VisualBasic
    $holding = if ($bin) { "$root\~filesync-bin" } else { $null }
    $script:HoldingN = 0
    $n = 0; $current = ''
    $done = New-Object System.Collections.Generic.List[string]
    $failed = New-Object System.Collections.Generic.List[string]
    $dirs = @{}
    $sw = [Diagnostics.Stopwatch]::StartNew(); $next = 0
    try {
        foreach ($d in $todo) {
            $n++
            if ($sw.ElapsedMilliseconds -ge $next) { Write-LiveLine "$n of $($todo.Count)  Deleting" $sw.Elapsed; $next = $sw.ElapsedMilliseconds + 250 }
            try {
                $current = $d.Rel
                Remove-ToBin $d.File.FullName $bin $false $holding
                $dirs[(Get-ParentPath $d.File.FullName)] = $true
                $done.Add($d.Rel)
            } catch {
                $failed.Add("$($d.Rel): $($_.Exception.Message)")
            }
            $current = ''
        }
    } finally { Show-Done 'Deleted:' $done $current }
    # Folders left empty by the deletes go too, walking up but never past the folder itself
    $removed = 0
    foreach ($dir in @($dirs.Keys | Sort-Object { $_.Length } -Descending)) {
        $cur = $dir
        while ($cur.Length -gt $root.Length -and $cur.StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) {
            try {
                if (-not (Test-PathQuiet $cur 'Container')) { break }
                if (@(Get-ChildItem -LiteralPath $cur -Force -ErrorAction Stop).Count) { break }
                Remove-ToBin $cur $bin $true
                $removed++
            } catch { break }
            $cur = Get-ParentPath $cur
        }
    }
    Clear-Holding $holding
    $where = if ($bin) { 'sent to the Recycle Bin' } else { 'deleted' }
    Say "  Completed: $($done.Count) $where$(if ($removed) { ", $removed empty folder(s) removed" })$(if ($failed.Count) { ", $($failed.Count) failed" })" $(if ($failed.Count) { 'Yellow' } else { 'Green' })
    if ($script:HoldingN) { Say "  $script:HoldingN file(s) had paths too long for the Recycle Bin" 'Yellow'; Say-More "They went in through $holding; restoring puts them back there" }
    Show-Errors $failed -Failed
}

# A job that stopped: what to do and the reason on screen, the technical part in a log. No folder or file name goes in
# the log: folders are kept for the session only
function Show-Failure([string]$Job, $err) {
    $detail = @("$($err.Exception.GetType().FullName)  (line $($err.InvocationInfo.ScriptLineNumber))") + @("$($err.ScriptStackTrace)" -split '\r?\n')
    $log = Join-Path $ToolDir 'error.log'
    Say "  $Job stopped. Try again." 'Red'
    Say-More $err.Exception.Message
    try {
        New-Item -ItemType Directory -Path $ToolDir -Force | Out-Null
        Add-Content -LiteralPath $log -Value (@("==== $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')  $Job, version $Version") + $detail)
        Say-More "Details: $log" -Whole
    } catch { foreach ($line in $detail) { Say-More $line } }
}

function Show-Duplicates {
    $k = ''
    while ($true) {
        $a = if ($Settings.FolderA) { $Settings.FolderA } else { 'not set' }
        $b = if ($Settings.FolderB) { $Settings.FolderB } else { 'not set' }
        Clear-Host
        Write-Banner 'File Sync > Duplicates'
        Write-Option '1' "Find in A|$a"
        Write-Option '2' "Find in B|$b"
        Write-Option '3' 'Back'
        $k = Read-Menu $k
        if ($k -eq '3') { return 'back' }
        if ($k -eq '0') { return 'quit' }
        $which = if ($k -eq '1') { 'A' } else { 'B' }
        Clear-Host
        Write-Banner "File Sync > Duplicates > Find in $which"
        Invoke-Duplicates $which
        if ((Read-Footer) -eq '0') { return 'quit' }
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
try {
    Clear-Host
    $last = ''
    $labels = @{ '1' = 'Compare A and B'; '2' = 'Add: A -> B'; '3' = 'Add: B -> A'; '4' = 'Add: A <> B'
                 '5' = 'Replace: A -> B'; '6' = 'Replace: B -> A'; '7' = 'Sync'; '8' = 'Duplicates' }
    while ($true) {
        Write-Banner 'File Sync'
        Write-Option '1' 'Compare A and B'
        Write-Option '2' 'Add: A -> B'
        Write-Option '3' 'Add: B -> A'
        Write-Option '4' 'Add: A <> B'
        Write-Option '5' 'Replace: A -> B'
        Write-Option '6' 'Replace: B -> A'
        Write-Option '7' 'Sync'
        Write-Option '8' 'Duplicates'
        Write-Option '9' 'Settings'
        $choice = Read-Menu $last
        if ($choice -eq '0') { break }
        if ($choice -eq '9') {
            if (@(Show-Settings) -contains 'quit') { break }
            Clear-Host
            continue
        }
        Clear-Host
        Write-Banner "File Sync > $($labels[$choice])"
        $nav = @()
        try {
            switch ($choice) {
                '1' { if (Confirm-Folders) { $nav = @(Invoke-Compare) } }
                '2' { if (Confirm-Folders) { Invoke-Sync $true  $false } }
                '3' { if (Confirm-Folders) { Invoke-Sync $false $true } }
                '4' { if (Confirm-Folders) { Invoke-Sync $true  $true } }
                '5' { if (Confirm-Folders) { Close-Job @(Invoke-Update $true  $false) } }
                '6' { if (Confirm-Folders) { Close-Job @(Invoke-Update $false $true) } }
                '7' { if (Confirm-Folders) { Invoke-FullSync } }
                '8' { $nav = @(Show-Duplicates) }
            }
        } catch {
            Show-Failure $labels[$choice] $_
        }
        if ($nav -contains 'quit') { break }
        $last = $choice
        # Back from a submenu returns straight to this menu; any other result ends with the footer
        if ($nav -notcontains 'back' -and (Read-Footer) -eq '0') { break }
        Clear-Host
    }
} finally {
    $ErrorActionPreference = $OldErrorAction
}

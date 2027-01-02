#!/usr/bin/env bash
# Purpose: Copy the shared blocks (say, menukey, downloads, elevate, layout, shortcut, progress, agents, report) into every PowerShell script
# =============================================================================
# Usage:
#   scripts/sync-codes.sh           copy each block into every script that has its markers
#   scripts/sync-codes.sh --check   report scripts out of sync, change nothing
#
# Markers:
#   # >>> <name>  …  # <<< <name>
# =============================================================================
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

# --- Blocks ------------------------------------------------------------------
BLOCK_NAMES=(say menukey downloads elevate layout shortcut progress agents report)

# say: status messages and the live line, the same as the admonition block in therepos/proxmox. A Green, Yellow,
# Red or Gray line written with 2 spaces in front is a status line: its tag takes their place. Other lines (headings,
# lists) are printed as they are. $script:SayHidden (a hidden run) prints nothing. $script:SayWarned is set once a
# Yellow or Red line shows, until the next banner (Read-Footer -Stay).
# shellcheck disable=SC2034  # read via ${!var} below
BLOCK_say=$(cat <<'BLOCK'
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
BLOCK
)

# menukey: menu look and input, the same as the menu block in therepos/proxmox. One keypress picks an option; keys are
# DarkGray blocks, and the key Enter picks is White: Up/Down move it, Space or Enter picks it. Esc is Back, one screen at a
# time, and 0 exits; < and Left go back too, > or Right is More. Back, 0 and the prompt are drawn by the helper. Read-Footer
# ends a result screen (-Stay: a switch or a setting, whose row shows the result, so the menu comes back at once);
# Say-Cancelled: a question answered no; Read-Key: a one-key question; Read-Confirm needs Enter (critical y/N only)
# Read-Ask: a typed value, the same as the question block in therepos/proxmox. Under every question, until it is answered,
# stands Esc Back: it goes back to the screen the question came from. It returns nothing and sets $script:AskBack. Enter
# alone returns '' where the prompt says what that keeps ([8080], (blank = none)) or with -Blank, and is Back elsewhere
#   Write-Banner 'Zipper > Settings'; Write-Option '1' 'Password|saved'; Write-Option '2' 'Back'; $k = Read-Menu $k
#   $port = Read-Ask "Port [$port]"; if ($script:AskBack) { Say-Cancelled 'Port unchanged'; return }
# shellcheck disable=SC2034  # read via ${!var} below
BLOCK_menukey=$(cat <<'BLOCK'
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
BLOCK
)

# downloads: the user's real Downloads folder (registry Shell Folders), and a free name for an output file
# shellcheck disable=SC2034  # read via ${!var} below
BLOCK_downloads=$(cat <<'BLOCK'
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
BLOCK
)

# elevate: re-run this script as admin, in Windows Terminal when installed (Windows ignores
# the default-terminal setting for admin windows). From GitHub it re-runs the bootstrap, from a
# file (shortcut) that file, then closes this window. The admin window stays open at a prompt when the script ends,
# where the shortcut names work. Needs the say and menukey blocks above the line that calls Start-Elevated.
# shellcheck disable=SC2034  # read via ${!var} below
BLOCK_elevate=$(cat <<'BLOCK'
function Test-Admin {
    ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}
function Start-Elevated([string]$ScriptUrl) {
    Write-LiveLine 'Waiting for administrator rights'
    $run = if ($PSCommandPath) { "& '$($PSCommandPath -replace "'", "''")'" } else { "irm '${ScriptUrl}?$(Get-Random)' | iex" }
    # The window starts without the profile, which can be slow or fail. Once the script ends, by Ctrl+C too, only its
    # shortcut lines are run, so their names work at the prompt
    $names = 'Get-Content -LiteralPath $PROFILE.CurrentUserAllHosts, $PROFILE.CurrentUserCurrentHost -ErrorAction SilentlyContinue | ' +
        'Where-Object { $_ -match ''^function ([a-z0-9]+) \{ & "\$env:LOCALAPPDATA\\\1\\\1\.ps1" \}$'' } | Invoke-Expression'
    $cmd = "[Net.ServicePointManager]::SecurityProtocol = 'Tls12'; try { $run } catch { Write-Host `$_ -ForegroundColor Red } finally { $names }"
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
                Say-Cancelled
                return
            }
        }
    }
    if (-not $opened) {
        try {
            Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $psArgs -ErrorAction Stop
        } catch {
            Say-Cancelled
            return
        }
    }
    # Only the admin window stays open
    [Environment]::Exit(0)
}
BLOCK
)

# layout: put the script's window on the right half of its screen (Windows Terminal or the
# classic console), in physical pixels so it is exact at any display scaling. Show-FolderLeft
# puts File Explorer on the left half of the same screen.
# shellcheck disable=SC2034  # read via ${!var} below
BLOCK_layout=$(cat <<'BLOCK'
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
BLOCK
)

# shortcut: Settings > Shortcut   [on]  <name>. Saves a local copy in %LOCALAPPDATA%\<name> and adds
# `function <name>` to the all-hosts profile, so typing the name runs it with nothing fetched. Name from $ScriptUrl.
# Needs Say and the menukey block. -KeepCopy: another feature (e.g. a scheduled task) still runs the copy.
# shellcheck disable=SC2034  # read via ${!var} below
BLOCK_shortcut=$(cat <<'BLOCK'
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
BLOCK
)

# progress: live line under the current step, like winget's own bar (windows only, never hidden runs):
#   [solid blocks for steps done][shaded for steps left]  4 of 7   /  1:23   (no total: spinner and time)
# Set $script:Progress = @{ Index; Total } per step ($null when the total is unknown) and
# $script:ProgressHidden = $true in hidden or scheduled runs. Invoke-Step runs a program as one step
# (Start-Process joins its arguments with spaces: quote any argument that has one).
# shellcheck disable=SC2034  # read via ${!var} below
BLOCK_progress=$(cat <<'BLOCK'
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
BLOCK
)

# agents: known monitoring agents and what each kind typically sees, the process/service/driver inventory,
# and the agent report (title, SYSTEM MAP, HEALTH SUMMARY, sections; Save-AgentReport writes
# "<Kind> Agents <pc> yyyyMMdd-HHmm.txt"). Needs the downloads block.
# shellcheck disable=SC2034  # read via ${!var} below
BLOCK_agents=$(cat <<'BLOCK'
# =============================================================================
#  KNOWLEDGE BASE
#  What a product of each kind typically does. The configuration on this PC decides what it really does.
# =============================================================================
$Categories = [ordered]@{
    DLP = @{
        Name = 'Data loss prevention (DLP)'; Content = 'files and text leaving the PC'
        Purpose = 'Checks data leaving the PC against company rules, reports matches and may block them'
        Sees = @(
            'Contents of files and text sent out: uploads, email attachments, USB copies, network shares, printing, clipboard (as the policy says)',
            'Patterns such as card numbers, ID numbers, keywords and sensitivity labels',
            'File name, destination, application and user of each match')
        NotSees = @(
            'Depends on the policy: content that matches no rule is usually not reported',
            'Channels the policy does not cover')
        React = 'Activity during a transfer is consistent with the content being checked against policy.'
    }
    Proxy = @{
        Name = 'Web gateway / zero trust'; Content = 'internet traffic'
        Purpose = 'Sends internet traffic through the vendor cloud for filtering and inspection'
        Sees = @(
            'Sites and addresses visited, cloud apps used',
            'Contents of HTTPS uploads and downloads when TLS inspection is on (the usual setup)',
            'File names, sizes and destinations of web transfers')
        NotSees = @(
            'Traffic that stays on the local network is usually not sent to the cloud (configuration decides)',
            'Files that never touch the network',
            'Keystrokes and the screen')
        React = 'Its driver sees packets on their way through the network stack. For internet traffic the content is typically inspected in the cloud; for local traffic usually only the connection is noted.'
    }
    EDR = @{
        Name = 'Endpoint detection (EDR)'; Content = ''
        Purpose = 'Records what programs do, to detect and investigate attacks'
        Sees = @(
            'Program starts with their command lines',
            'Names and paths of files that programs create, read or change',
            'Network connections of each program (address, port, amount)',
            'Logons, registry changes, loaded modules',
            'An analyst can usually fetch a file or run commands on the PC during an investigation')
        NotSees = @(
            'Typically not the content of every file or transfer',
            'Typically not keystrokes or the screen')
        React = 'Activity means telemetry was recorded: which program, which file, which address. The counters cannot show whether content was read.'
    }
    AV = @{
        Name = 'Antivirus'; Content = 'files on disk'
        Purpose = 'Scans files for malware as they are created, opened or downloaded'
        Sees = @(
            'Contents of files it scans',
            'Suspicious files may be uploaded to the vendor for analysis',
            'Network protection modules check the addresses programs connect to')
        NotSees = @(
            'Typically keeps no record of activity on clean files',
            'Keystrokes and the screen')
        React = 'Usually a malware scan of the test file when it was written or read, not monitoring of the transfer.'
    }
    VPN = @{
        Name = 'VPN'; Content = ''
        Purpose = 'Carries traffic to the company network'
        Sees = @(
            'Traffic inside the tunnel reaches company firewalls and proxies, which can log and inspect it',
            'Device checks before connecting (posture)')
        NotSees = @(
            'The client itself does not read files',
            'Local traffic outside the tunnel (split tunnelling)')
        React = 'Its driver handles packets on the way through the network stack.'
    }
    DEX = @{
        Name = 'Digital experience monitoring'; Content = ''
        Purpose = 'Measures application performance and device health for IT'
        Sees = @(
            'Which applications run and for how long',
            'Device health, crashes, start and logon times',
            'Network performance and amount per application',
            'Some products record window titles or web domains')
        NotSees = @(
            'File contents',
            'Content of network traffic',
            'Keystrokes and the screen')
        React = 'Routine collection of performance figures.'
    }
    Mgmt = @{
        Name = 'IT management'; Content = ''
        Purpose = 'Installs software and updates, keeps inventory, checks compliance'
        Sees = @(
            'Installed software, updates, hardware',
            'Compliance settings',
            'IT can run scripts or install software remotely; some include remote control')
        NotSees = @(
            'Typically not day-to-day files or traffic',
            'Keystrokes and the screen outside a remote-control session')
        React = 'Usually a scheduled inventory or update check, unrelated to the transfer.'
    }
    PAM = @{
        Name = 'Privilege management'; Content = ''
        Purpose = 'Decides which programs may run and which get admin rights'
        Sees = @(
            'Programs started and requests for admin rights',
            'Installs and uninstalls')
        NotSees = @(
            'File contents',
            'Network traffic')
        React = 'Usually a check of the program that just started.'
    }
    Log = @{
        Name = 'Activity logging'; Content = ''
        Purpose = 'Collects event logs and sends them to a central system'
        Sees = @(
            'Windows events: logons, program starts, PowerShell commands (as auditing is set)',
            'Sysmon adds network connections per program and created files with their hashes')
        NotSees = @(
            'File contents',
            'Content of network traffic')
        React = 'New events were read and forwarded.'
    }
    Vuln = @{
        Name = 'Vulnerability scanner'; Content = ''
        Purpose = 'Reports software versions and missing patches'
        Sees = @('Installed software, versions and settings')
        NotSees = @('User activity, file contents, network traffic')
        React = 'Usually a scheduled scan, unrelated to the transfer.'
    }
    Remote = @{
        Name = 'Remote support'; Content = 'the screen during a session'
        Purpose = 'Lets a technician view and control this PC'
        Sees = @(
            'The screen, keyboard and mouse while a session is active',
            'Files sent through the session',
            'Unattended access is possible when set up')
        NotSees = @('Typically nothing while no session is active')
        React = 'Background service activity; check whether a session is open.'
    }
    Track = @{
        Name = 'Device tracking'; Content = ''
        Purpose = 'Locates, locks or wipes a lost device'
        Sees = @('Device location, hardware and software inventory')
        NotSees = @('File contents, network traffic')
        React = 'Routine check-in.'
    }
    Rep = @{
        Name = 'Reputation check'; Content = ''
        Purpose = 'Checks programs and downloads against a reputation service'
        Sees = @('Programs and downloads on first run, web addresses in Edge')
        NotSees = @('Document contents, network traffic, transfers between devices')
        React = 'A check of a program that just started.'
    }
}

# Process names without .exe; names, services and drivers comma-separated, compared without case
$Agents = New-Object System.Collections.ArrayList
function Add-Agent([string]$Label, [string]$Cat, [string]$Proc, [string]$Svc = '', [string]$Drv = '', [string]$Note = '') {
    $split = { param($s) @($s.ToLower().Split(',') | ForEach-Object { $_.Trim() } | Where-Object { $_ }) }
    [void]$Agents.Add(@{ Label = $Label; Cat = $Cat; Proc = (& $split $Proc); Svc = (& $split $Svc); Drv = (& $split $Drv); Note = $Note })
}
Add-Agent 'Zscaler Client Connector' 'Proxy' 'zsatunnel,zsatray,zsaservice,zscaler,zsatraymanager' 'zsaservice,zsatunnel,zsatraymanager' '' 'With the Endpoint DLP module it also checks USB copies, printing and network shares.'
Add-Agent 'Netskope Client' 'Proxy' 'stagentsvc,stagentui' 'stagentsvc' '' 'Often combined with Netskope DLP for cloud uploads.'
Add-Agent 'Cisco Umbrella' 'Proxy' 'acumbrellaagent,ercservice' 'umbrella_rc,acumbrellaagent'
Add-Agent 'Microsoft Purview Endpoint DLP' 'DLP' 'mpdlpservice,mpdlpcmd'
Add-Agent 'Forcepoint DLP Endpoint' 'DLP' 'fppsvc,wepsvc,dserui,fpdiag'
Add-Agent 'Symantec DLP Agent' 'DLP' 'edpa,wdp' 'edpa,wdp'
Add-Agent 'Trellix / McAfee DLP Endpoint' 'DLP' 'fcags,fcag,fcagswd'
Add-Agent 'Digital Guardian' 'DLP' 'dgagent,dgservice'
Add-Agent 'Code42 Incydr' 'DLP' 'code42service' 'code42service' '' 'Watches files moved to USB, cloud folders and web uploads.'
Add-Agent 'Microsoft Defender for Endpoint' 'EDR' 'mssense,sensecncproxy,sensendr,senseir,sensetvm' 'sense'
Add-Agent 'CrowdStrike Falcon' 'EDR' 'csfalconservice,csfalconcontainer' 'csfalconservice' 'csagent'
Add-Agent 'SentinelOne' 'EDR' 'sentinelagent,sentinelservicehost,sentinelstaticengine,sentinelui' 'sentinelagent'
Add-Agent 'Carbon Black' 'EDR' 'repmgr,repux,cb' 'cbdefense,carbonblack'
Add-Agent 'Cortex XDR' 'EDR' 'cyserver,cytray,cyveraservice' 'cyserver,cyveraservice'
Add-Agent 'Cisco Secure Endpoint' 'EDR' 'iptray' 'ciscoamp'
Add-Agent 'Trellix Endpoint (HX)' 'EDR' 'xagt' 'xagt'
Add-Agent 'Cybereason' 'EDR' 'minionhost,crssvc' 'cybereasonactiveprobe'
Add-Agent 'Elastic Agent' 'EDR' 'elastic-agent,elastic-endpoint,winlogbeat,filebeat' 'elastic agent,elasticendpoint'
Add-Agent 'Huntress' 'EDR' 'huntressagent,rio' 'huntressagent'
Add-Agent 'Rapid7 Insight Agent' 'EDR' 'ir_agent' 'ir_agent'
Add-Agent 'Sophos Endpoint' 'EDR' 'sedservice,sophosfilescanner,sophoshealth,mcsagent,sspservice,sophosui' 'sedservice,sophos mcs agent'
Add-Agent 'Microsoft Defender Antivirus' 'AV' 'msmpeng,nissrv,mpdefendercoreservice' 'windefend,wdnissvc' '' 'Also runs Microsoft Purview Endpoint DLP when the organisation turns it on: then content copied to USB, network shares, cloud sites, the clipboard and printers is checked too.'
Add-Agent 'Trellix / McAfee Endpoint Security' 'AV' 'mfemms,mfeesp,mcshield,masvc,macmnsvc,mfetp' 'mfemms,masvc'
Add-Agent 'Symantec Endpoint Protection' 'AV' 'ccsvchst,smc,smcgui' 'sepmasterservice'
Add-Agent 'Trend Micro Apex One' 'AV' 'ntrtscan,tmlisten,pccntmon,coreserviceshell' 'ntrtscan,tmlisten'
Add-Agent 'ESET' 'AV' 'ekrn,egui' 'ekrn'
Add-Agent 'Kaspersky' 'AV' 'avp,avpui'
Add-Agent 'Bitdefender' 'AV' 'bdservicehost,epsecurityservice,epprotectedservice' 'epsecurityservice'
Add-Agent 'Cylance' 'AV' 'cylancesvc,cylanceui' 'cylancesvc'
Add-Agent 'Malwarebytes' 'AV' 'mbamservice' 'mbamservice'
Add-Agent 'Cisco Secure Client (AnyConnect)' 'VPN' 'vpnagent,vpnui,csc_ui,acnamagent' 'vpnagent,csc_vpnagent'
Add-Agent 'GlobalProtect' 'VPN' 'pangps,pangpa' 'pangps'
Add-Agent 'FortiClient' 'VPN' 'fortitray,fortisslvpndaemon,fortiesnac,fcdblog' 'fa_scheduler'
Add-Agent 'Ivanti / Pulse Secure' 'VPN' 'pulsesecureservice' 'pulsesecureservice'
Add-Agent 'Nexthink' 'DEX' 'nxtcoordinator,nxtsvc,nxtusm,nxtcod' 'nexthink coordinator,nexthink service'
Add-Agent 'Lakeside SysTrack' 'DEX' 'lsiagent' 'lsiagent'
Add-Agent 'Configuration Manager (SCCM)' 'Mgmt' 'ccmexec,cmrcservice' 'ccmexec,cmrcservice' '' 'Includes a remote-control service (cmrcservice) on some PCs.'
Add-Agent 'Microsoft Intune' 'Mgmt' 'microsoft.management.services.intunewindowsagent,agentexecutor' 'intunemanagementextension'
Add-Agent 'Tanium' 'Mgmt' 'taniumclient,taniumcx' 'tanium client'
Add-Agent 'BigFix' 'Mgmt' 'besclient' 'besclient'
Add-Agent 'BeyondTrust Privilege Management' 'PAM' 'defendpointservice,pgmessagehost' 'avecto defendpoint service'
Add-Agent 'CyberArk Endpoint Privilege Manager' 'PAM' 'vf_agent'
Add-Agent 'Sysmon' 'Log' 'sysmon,sysmon64' 'sysmon,sysmon64' 'sysmondrv'
Add-Agent 'Splunk Universal Forwarder' 'Log' 'splunkd' 'splunkforwarder'
Add-Agent 'Wazuh' 'Log' 'wazuh-agent' 'wazuhsvc'
Add-Agent 'Microsoft Monitoring Agent' 'Log' 'monitoringhost,healthservice,azuremonitoragent' 'healthservice,azuremonitoragent'
Add-Agent 'Qualys Cloud Agent' 'Vuln' 'qualysagent' 'qualysagent'
Add-Agent 'Tenable Nessus Agent' 'Vuln' 'nessusd,nessus-service' 'tenable nessus agent'
Add-Agent 'TeamViewer' 'Remote' 'teamviewer,teamviewer_service' 'teamviewer'
Add-Agent 'AnyDesk' 'Remote' 'anydesk' 'anydesk'
Add-Agent 'ScreenConnect' 'Remote' 'screenconnect.clientservice,screenconnect.windowsclient'
Add-Agent 'BeyondTrust Remote Support' 'Remote' 'bomgar-scc'
Add-Agent 'LogMeIn' 'Remote' 'logmein,lmiguardiansvc' 'logmein'
Add-Agent 'Splashtop' 'Remote' 'srservice,sragent,srmanager' 'splashtopremoteservice'
Add-Agent 'VNC' 'Remote' 'winvnc,winvnc4,vncserver,tvnserver' 'vncserver,tvnserver,uvnc_service'
Add-Agent 'Absolute' 'Track' 'rpcnet,rpcnetp' 'rpcnet'
Add-Agent 'Windows SmartScreen' 'Rep' 'smartscreen'

$ProcToAgent = @{}
foreach ($a in $Agents) { foreach ($n in $a.Proc) { $ProcToAgent[$n] = $a } }

function Get-ErrorText($err) {
    $e = $err.Exception
    while ($e.InnerException) { $e = $e.InnerException }
    $t = "$($e.Message)".Trim() -replace '\s+', ' '
    if ($t.Length -gt 160) { $t = $t.Substring(0, 160) }
    return $t
}

# =============================================================================
#  INVENTORY  (processes, services, drivers; no admin)
# =============================================================================
$script:FileInfoCache = @{}
# "C:\x\y.exe" -arg, \SystemRoot\system32\drivers\x.sys, \??\C:\x.sys -> a plain path
function Resolve-ImagePath([string]$Raw) {
    $p = "$Raw".Trim()
    if (-not $p) { return '' }
    if ($p -match '^"([^"]+)"') { $p = $Matches[1] }
    elseif ($p -match '^(.+?\.(exe|sys|dll))(\s|$)') { $p = $Matches[1] }
    $p = $p -replace '^\\\?\?\\', ''
    if ($p -match '^\\SystemRoot\\(.*)$') { $p = Join-Path $env:SystemRoot $Matches[1] }
    elseif ($p -match '^system32\\') { $p = Join-Path $env:SystemRoot $p }
    return [Environment]::ExpandEnvironmentVariables($p)
}
# Publisher and description from the file's version information ('' when unreadable)
function Get-FileInfoText([string]$Path) {
    if (-not $Path) { return @{ Company = ''; Description = '' } }
    $key = $Path.ToLower()
    if (-not $script:FileInfoCache.ContainsKey($key)) {
        $info = @{ Company = ''; Description = '' }
        try {
            $v = [Diagnostics.FileVersionInfo]::GetVersionInfo($Path)
            $info.Company = ("$($v.CompanyName)" -replace '\s+', ' ').Trim()
            $info.Description = ("$($v.FileDescription)" -replace '\s+', ' ').Trim()
        } catch {}
        $script:FileInfoCache[$key] = $info
    }
    return $script:FileInfoCache[$key]
}
function Get-Inventory {
    $inv = @{ Procs = @(); Svcs = @(); Drvs = @(); Os = '' }
    $inv.Procs = @(Get-CimInstance Win32_Process -Property ProcessId, Name, ExecutablePath -OperationTimeoutSec 30 -ErrorAction Stop)
    try { $inv.Svcs = @(Get-CimInstance Win32_Service -Property Name, DisplayName, State, PathName, ProcessId -OperationTimeoutSec 30 -ErrorAction Stop) } catch {}
    try { $inv.Drvs = @(Get-CimInstance Win32_SystemDriver -Property Name, DisplayName, State, PathName -OperationTimeoutSec 30 -ErrorAction Stop) } catch {}
    try {
        $os = Get-CimInstance Win32_OperatingSystem -OperationTimeoutSec 15 -ErrorAction Stop
        $inv.Os = "$($os.Caption) $($os.Version)".Trim()
    } catch {}
    return $inv
}
# One entry per known product found: @{ Agent; Running; Found = evidence lines }
function Find-Agents($inv) {
    $out = @()
    foreach ($a in $Agents) {
        $found = @(); $running = $false
        $hits = @($inv.Procs | Where-Object { $a.Proc -contains (("$($_.Name)".ToLower()) -replace '\.exe$', '') })
        # Short names (cb, rio) are common: count them only when the program's folder names the product
        $vendor = ($a.Label -split ' ')[0]
        $hits = @($hits | Where-Object {
            ("$($_.Name)" -replace '\.exe$', '').Length -gt 3 -or -not $_.ExecutablePath -or $_.ExecutablePath -match [regex]::Escape($vendor) -or
                ($vendor -eq 'Carbon' -and $_.ExecutablePath -match 'Confer|CarbonBlack')
        })
        foreach ($g in @($hits | Group-Object Name)) {
            $running = $true
            $found += 'process {0} (PID {1})' -f $g.Name, ((@($g.Group | ForEach-Object { $_.ProcessId }) | Select-Object -First 4) -join ', ')
        }
        foreach ($s in @($inv.Svcs | Where-Object { $a.Svc -contains "$($_.Name)".ToLower() })) {
            if ($s.State -eq 'Running') { $running = $true }
            $found += 'service {0} ({1})' -f $s.Name, "$($s.State)".ToLower()
        }
        foreach ($d in @($inv.Drvs | Where-Object { $a.Drv -contains "$($_.Name)".ToLower() })) {
            if ($d.State -eq 'Running') { $running = $true }
            $found += 'driver {0} ({1})' -f $d.Name, "$($d.State)".ToLower()
        }
        if ($found.Count) { $out += @{ Agent = $a; Running = $running; HasProc = [bool]$hits.Count; Found = $found } }
    }
    return $out
}

# =============================================================================
#  REPORT  (title, SYSTEM MAP, HEALTH SUMMARY, sections, END OF REPORT)
# =============================================================================
$script:AgentOut   = New-Object System.Collections.Generic.List[string]
$script:AgentFlags = New-Object System.Collections.Generic.List[string]
$script:AgentFlagLists = @{}
$script:AgentOutDir = ''
function Reset-AgentReport { $script:AgentOut.Clear(); $script:AgentFlags.Clear(); $script:AgentFlagLists.Clear() }
function Add-AgentLine([string]$Text = '') { $script:AgentOut.Add($Text) }
function Add-AgentSection([string]$Title) { Add-AgentLine ''; Add-AgentLine "========== $Title ==========" }
function Add-AgentSub([string]$Title) { Add-AgentLine ''; Add-AgentLine "---- $Title ----" }
# -Items: names after the text, one to a line on screen. -Short, -More: what the screen says of a text over 72 characters, and the lines under it
function Add-AgentFlag([string]$Text, [string[]]$Items, [string]$Short, [string[]]$More) {
    $flag = if ($Items) { "$Text $($Items -join ', ')." } else { $Text }
    if ($script:AgentFlags.Contains($flag)) { return }
    $script:AgentFlags.Add($flag)
    if ($Items -or $Short) { $script:AgentFlagLists[$flag] = @{ Head = $Text; Items = $Items; Short = $Short; More = $More } }
}
function Show-AgentFlags {
    foreach ($flag in $script:AgentFlags) {
        $list = $script:AgentFlagLists[$flag]
        if ($list.Short -and $flag.Length -gt 72) { Say "  $($list.Short)" 'Yellow'; foreach ($m in $list.More) { Say-More $m } }
        elseif (-not $list.Items) { Say "  $($flag.TrimEnd('.'))" 'Yellow' }
        elseif ($list.Head.Length -le 30) { Say-List $list.Head $list.Items 'Yellow' }
        else {
            # A heading too long to share a line with: its list stands 2 in under it
            Say "  $($list.Head)" 'Yellow'
            foreach ($i in $list.Items) { Say-More "  $i" }
        }
    }
}
# Runs one report section; a failure is noted in the report and does not stop the rest
function Invoke-AgentSection([string]$Name, [scriptblock]$Body) {
    $ok = $true
    Write-LiveLine $Name
    try { & $Body } catch { $ok = $false; Add-AgentLine "(section failed: $(Get-ErrorText $_))" }
    Say "  $Name" $(if ($ok) { 'Green' } else { 'Yellow' })
}
# Title, SYSTEM MAP (found products by kind) and HEALTH SUMMARY with the [[CHECKS]] placeholder
function Add-AgentReportHead([string]$Title, $inv, $found) {
    Add-AgentLine ("{0}  {1}  {2}" -f $Title, $env:COMPUTERNAME, (Get-Date -Format 'yyyy-MM-dd HH:mm'))
    Add-AgentLine ''
    Add-AgentLine 'SYSTEM MAP'
    Add-AgentLine ("{0}  {1}" -f $env:COMPUTERNAME, $inv.Os).TrimEnd()
    $cats = @($Categories.Keys | Where-Object { $c = $_; @($found | Where-Object { $_.Agent.Cat -eq $c }).Count })
    if (-not $cats.Count) { Add-AgentLine '`- no known monitoring product found' }
    for ($i = 0; $i -lt $cats.Count; $i++) {
        $lastCat = ($i -eq $cats.Count - 1)
        Add-AgentLine ("{0} {1}" -f $(if ($lastCat) { '`-' } else { '|-' }), $Categories[$cats[$i]].Name)
        $items = @($found | Where-Object { $_.Agent.Cat -eq $cats[$i] })
        for ($j = 0; $j -lt $items.Count; $j++) {
            $state = if ($items[$j].Running) { 'running' } else { 'installed, not running' }
            Add-AgentLine ("{0}  {1} {2}  [{3}]" -f $(if ($lastCat) { ' ' } else { '|' }), $(if ($j -eq $items.Count - 1) { '`-' } else { '|-' }), $items[$j].Agent.Label, $state)
        }
    }
    Add-AgentLine ''
    Add-AgentLine 'HEALTH SUMMARY'
    Add-AgentLine '[[CHECKS]]'
}
# Fills in the checks and writes the report to $script:AgentOutDir (Downloads when not set); returns the path, or '' when it cannot be written
function Save-AgentReport([string]$Kind, [string]$NoIssues) {
    $at = $script:AgentOut.IndexOf('[[CHECKS]]')
    if ($at -ge 0) {
        $script:AgentOut.RemoveAt($at)
        $lines = @($script:AgentFlags | ForEach-Object { "!! $_" })
        if (-not $lines.Count) { $lines = @($NoIssues) }
        $script:AgentOut.InsertRange($at, [string[]]$lines)
    }
    # Subject: the device model as one word (Lenovo keeps the readable name in Version), else the PC name
    $model = ''
    try {
        $cs = Get-CimInstance Win32_ComputerSystem -ErrorAction Stop
        $model = "$($cs.Model)".Trim()
        if ($cs.Manufacturer -match 'LENOVO') { $v = "$((Get-CimInstance Win32_ComputerSystemProduct -ErrorAction Stop).Version)".Trim(); if ($v) { $model = $v } }
    } catch {}
    if (-not $model) { $model = $env:COMPUTERNAME }
    $subject = ($model -replace '[\\/:*?"<>|]', '').Trim() -replace '\s+', '-'
    $name = '{0} Agents {1} {2}.txt' -f $Kind, $subject, (Get-Date -Format 'yyyyMMdd-HHmm')
    foreach ($dir in @($script:AgentOutDir, (Get-DownloadsFolder), $env:USERPROFILE, [IO.Path]::GetTempPath())) {
        try {
            if (-not $dir -or -not (Test-Path -LiteralPath $dir -ErrorAction SilentlyContinue)) { continue }
            $file = Get-FreeFile (Join-Path $dir $name)
            [IO.File]::WriteAllText($file, ($script:AgentOut -join "`r`n") + "`r`n")
            if ($script:AgentOutDir -and $dir -ne $script:AgentOutDir) {
                Say '  Could not save in the chosen folder. Saved in another one instead.' 'Yellow'
                Say-More "Chosen:   $($script:AgentOutDir)" -Whole
                Say-More "Saved in: $dir" -Whole
            }
            return $file
        } catch {}
    }
    return ''
}
function Add-AgentDetails($found) {
    foreach ($f in $found) {
        $a = $f.Agent; $c = $Categories[$a.Cat]
        Add-AgentSub ("{0}  [{1}]" -f $a.Label, $(if ($f.Running) { 'running' } else { 'installed, not running' }))
        Add-AgentLine "Kind:     $($c.Name)"
        Add-AgentLine "Purpose:  $($c.Purpose)"
        Add-AgentLine "Found by: $($f.Found -join '; ')"
        Add-AgentLine 'Typically sees:'
        foreach ($i in $c.Sees) { Add-AgentLine "  + $i" }
        Add-AgentLine 'Typically does not see:'
        foreach ($i in $c.NotSees) { Add-AgentLine "  - $i" }
        if ($a.Note) { Add-AgentLine "Note:     $($a.Note)" }
    }
}
function Add-ContentFlags($found) {
    $readers = @($found | Where-Object { $_.Running -and $Categories[$_.Agent.Cat].Content } |
        ForEach-Object { '{0} ({1})' -f $_.Agent.Label, $Categories[$_.Agent.Cat].Content })
    if ($readers.Count) { Add-AgentFlag 'Can typically read content:' $readers }
    $edr = @($found | Where-Object { $_.Running -and $_.Agent.Cat -eq 'EDR' } | ForEach-Object { $_.Agent.Label })
    if ($edr.Count) { Add-AgentFlag 'Records program, file-name and connection activity:' $edr }
}
BLOCK
)

# report: the report engine (apps/report-pve.sh layout). Write-Report runs sections (label, scriptblock, ...)
# in a background runspace loaded from $RsInit, time-boxed; Add-Flag findings replace the [[CHECKS]] line.
# Also ConvertTo-OneWord, Get-LaptopModelName, Select-OutputFolder and $SystemMapSection.
# A script adds its own section helpers with $RsInit += "`n" + @'...'@. Needs the say and downloads blocks
# (and the progress block for Write-Report -Quiet).
# shellcheck disable=SC2034  # read via ${!var} below
BLOCK_report=$(cat <<'BLOCK'
# Model as one word for file names: spaces -> dashes, characters Windows forbids removed
function ConvertTo-OneWord([string]$s) {
    $s = ($s -replace '[\\/:*?"<>|]', '').Trim() -replace '\s+', '-'
    if ($s) { $s } else { 'Unknown' }
}
# Readable model name; Lenovo reports a part code (e.g. 21CB0020US) as Model and the name in Version
function Get-LaptopModelName {
    $cs = Get-CimInstance Win32_ComputerSystem
    $model = $cs.Model
    if ($cs.Manufacturer -match 'LENOVO') {
        $friendly = (Get-CimInstance Win32_ComputerSystemProduct).Version
        if ($friendly) { $model = $friendly }
    }
    "$model".Trim()
}

function Select-OutputFolder {
    $default = Get-DownloadsFolder
    while ($true) {
        Say-More 'Where should the report be saved?'
        $answer = Read-Ask "Folder [$default]"
        if ($script:AskBack) { return }
        $path = if ([string]::IsNullOrWhiteSpace($answer)) { $default } else { [Environment]::ExpandEnvironmentVariables($answer.Trim().Trim('"')) }
        # A bare name is a folder in Downloads, not in the admin window's start folder (System32)
        try { if (-not [IO.Path]::IsPathRooted($path)) { $path = Join-Path $default $path } } catch {}
        New-Item -ItemType Directory -Path $path -Force -ErrorAction SilentlyContinue | Out-Null
        if (Test-Path -LiteralPath $path -PathType Container) {
            return (Resolve-Path -LiteralPath $path).ProviderPath
        }
        Say '  Cannot use this folder. Try another folder.' 'Yellow'
        Say-More $path -Whole
    }
}

# Report engine: sections run in a background runspace, time-boxed and tolerant
$script:Out     = New-Object System.Collections.Generic.List[string]
$script:OutPath = $null
$script:Rs      = $null

# Loaded once into the runspace that runs the sections
$RsInit = @'
$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference    = 'SilentlyContinue'
$T = "$([char]0x251C)$([char]0x2500)$([char]0x2500) "
$L = "$([char]0x2514)$([char]0x2500)$([char]0x2500) "
function Sub([string]$t) { ''; "---- $t ----" }
function Row([string]$k, $v) { '{0,-24} {1}' -f $k, $v }
function Tree([string[]]$rows) { for ($i = 0; $i -lt $rows.Count; $i++) { $(if ($i -eq $rows.Count - 1) { $L } else { $T }) + $rows[$i] } }
function OrNone($v, [string]$text = '(none)') { if (@($v | Where-Object { $null -ne $_ -and "$_" -ne '' }).Count) { $v } else { $text } }
function Short([string]$s, [int]$n = 160) {
    if (-not $s) { return '' }
    $s = ($s -replace '\s+', ' ').Trim()
    if ($s.Length -gt $n) { $s.Substring(0, $n) + '...' } else { $s }
}
function Norm([string]$s) { $s -replace '\{[0-9A-Fa-f-]{36}\}', '{GUID}' -replace '0x[0-9A-Fa-f]+', '0xN' -replace '\b\d+\b', 'N' }
function Chars($a) { -join ($a | Where-Object { $_ } | ForEach-Object { [char]$_ }) }

# --- Windows ---
$DevCodes = @{ 1 = 'not configured'; 3 = 'driver corrupt'; 10 = 'cannot start'; 12 = 'not enough resources'; 14 = 'needs restart'
    18 = 'reinstall driver'; 19 = 'registry problem'; 22 = 'disabled'; 24 = 'not present'; 28 = 'no driver'; 31 = 'driver failed to load'
    32 = 'driver disabled'; 37 = 'driver failed to start'; 39 = 'driver missing'; 43 = 'stopped after a problem'; 48 = 'driver blocked'; 52 = 'unsigned driver' }
function Get-ProblemDevices { @(Get-CimInstance Win32_PnPEntity -Filter 'ConfigManagerErrorCode <> 0') }
function Get-FixedVolumes { @(Get-Volume | Where-Object { $_.DriveLetter -and $_.DriveType -eq 'Fixed' -and $_.Size } | Sort-Object DriveLetter) }
function Get-PendingReboot {
    $r = @()
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') { $r += 'component servicing' }
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') { $r += 'Windows Update' }
    $r -join ', '
}
function Get-LastUpdate { @(Get-HotFix | Where-Object InstalledOn | Sort-Object InstalledOn -Descending) | Select-Object -First 1 }
function Get-SecureBoot { try { if (Confirm-SecureBootUEFI -ErrorAction Stop) { 'on' } else { 'off' } } catch { 'not supported (legacy BIOS)' } }
# powercfg's battery report, read once per run
function Get-Battery {
    if (-not $global:BatDone) {
        $global:BatDone = $true
        $global:Bat = @()
        $x = Join-Path $env:TEMP "report-battery-$PID.xml"
        powercfg /batteryreport /xml /output $x | Out-Null
        if (Test-Path -LiteralPath $x) {
            $global:BatXml = [xml](Get-Content -LiteralPath $x -Raw)
            Remove-Item -LiteralPath $x -Force
            $global:Bat = @(foreach ($b in @($global:BatXml.BatteryReport.Batteries.Battery)) {
                if (-not $b) { continue }
                $design = [double]$b.DesignCapacity
                $full   = [double]$b.FullChargeCapacity
                [pscustomobject]@{
                    Id           = $b.Id
                    Manufacturer = $b.Manufacturer
                    Chemistry    = $b.Chemistry
                    Design_mWh   = $design
                    Full_mWh     = $full
                    HealthPct    = if ($design -gt 0) { [math]::Round($full / $design * 100, 1) } else { $null }
                    Cycles       = $b.CycleCount
                }
            })
        }
    }
    $global:Bat
}
# Findings made while sections run; they replace the [[CHECKS]] line. $Key and $Detail (optional) let the
# script group findings for its own screen result: $script:ReportFindings holds "key<tab>detail" per flag
function Add-Flag([string]$text, [string]$Key = '', [string]$Detail = '') {
    if (-not $Flags.Contains($text)) { [void]$Flags.Add($text); [void]$Findings.Add("$Key`t$Detail") }
}
'@

function Save-Report { if ($script:OutPath) { [IO.File]::WriteAllLines($script:OutPath, [string[]]$script:Out) } }

function Get-SectionRunspace([hashtable]$Vars) {
    if (-not $script:Rs -or $script:Rs.RunspaceStateInfo.State -ne 'Opened') {
        $script:Rs = [runspacefactory]::CreateRunspace()
        # STA for the Shell.Application and Search COM objects the lag check times
        $script:Rs.ApartmentState = 'STA'
        $script:Rs.ThreadOptions = 'ReuseThread'
        $script:Rs.Open()
        $ps = [PowerShell]::Create()
        $ps.Runspace = $script:Rs
        [void]$ps.AddScript($RsInit).Invoke()
        $ps.Dispose()
    }
    foreach ($k in $Vars.Keys) { $script:Rs.SessionStateProxy.SetVariable($k, $Vars[$k]) }
    $script:Rs
}

# Runs one section in the background runspace: a failing command is noted, not fatal,
# and a section that hangs (a stuck driver query, an adb call to a phone that went away) is abandoned
function Invoke-Collect([string]$Label, [scriptblock]$Body, [hashtable]$Vars, [int]$Timeout) {
    $script:Out.Add('')
    $script:Out.Add("========== $Label ==========")
    $quiet = [bool]$script:ReportQuiet
    if (-not $quiet) { Write-LiveLine $Label }
    $ps = [PowerShell]::Create()
    $ps.Runspace = Get-SectionRunspace $Vars
    [void]$ps.AddScript("& {`n$Body`n} | Out-String -Width 220")
    $state = 'ok'
    $text = ''
    $h = $ps.BeginInvoke()
    if ($quiet) {
        # One live line for the whole run instead of a line per section
        $sw = [Diagnostics.Stopwatch]::StartNew()
        while (-not $h.IsCompleted -and $sw.Elapsed.TotalSeconds -lt $Timeout) {
            Write-LiveLine (Get-StepText 'Checking') $script:ReportClock.Elapsed
            [void]$h.AsyncWaitHandle.WaitOne(250)
        }
    }
    if ($h.AsyncWaitHandle.WaitOne($(if ($quiet) { 0 } else { $Timeout * 1000 }))) {
        try { $text = (@($ps.EndInvoke($h)) | ForEach-Object { "$_" }) -join "`n" } catch { $state = 'failed' }
        $ps.Dispose()
    } else {
        [void]$ps.BeginStop($null, $null)
        $script:Rs = $null
        $state = 'timeout'
    }
    # Trailing spaces off, runs of blank lines collapsed to one
    $lines = New-Object System.Collections.Generic.List[string]
    foreach ($l in ($text -split '\r?\n')) {
        $l = $l.TrimEnd()
        if ($l -or ($lines.Count -and $lines[$lines.Count - 1])) { $lines.Add($l) }
    }
    while ($lines.Count -and -not $lines[$lines.Count - 1]) { $lines.RemoveAt($lines.Count - 1) }
    if (-not $lines.Count -and $state -eq 'ok') { $lines.Add('(none)') }
    $script:Out.AddRange($lines)
    if (-not $quiet) { Clear-LiveLine }
    switch ($state) {
        'ok'      { if (-not $quiet) { Say "  $Label" 'Green' } }
        'timeout' {
            $script:Out.Add("(timed out after ${Timeout}s - skipped)")
            if ($quiet) { [void]$script:ReportSkipped.Add($Label) } else { Say "  $Label - timed out after ${Timeout}s" 'Yellow' }
        }
        default   {
            $script:Out.Add('(unavailable or command failed)')
            if ($quiet) { [void]$script:ReportSkipped.Add($Label) } else { Say "  $Label - unavailable, skipped" 'Yellow' }
        }
    }
    Save-Report
}

# $Sections: label, scriptblock, label, scriptblock, ...
# A '[[CHECKS]]' line in the output is replaced by the issues sections add with Add-Flag
# -Quiet (needs the progress block): one live line while it runs and nothing after it; the script then calls
# Show-ReportResult, which reads $script:ReportFindings and $script:ReportSkipped (sections that did not finish)
function Write-Report([string]$Path, [string]$Title, [string]$Subject, [string]$Hint, [string]$Privacy,
                      [hashtable]$Vars, [object[]]$Sections, [int]$Timeout = 90, [switch]$Quiet) {
    $script:Out.Clear()
    $script:OutPath = $Path
    $flags = New-Object System.Collections.Generic.List[string]
    $findings = New-Object System.Collections.Generic.List[string]
    $Vars['Flags'] = $flags
    $Vars['Findings'] = $findings
    $script:ReportFlags = $flags
    $script:ReportFindings = $findings
    $script:ReportSkipped = New-Object System.Collections.Generic.List[string]
    $script:ReportQuiet = [bool]$Quiet
    $script:ReportClock = [Diagnostics.Stopwatch]::StartNew()
    $script:Out.Add("==================== $Title REPORT: $(Get-Date -Format 'yyyy-MM-dd HH:mm') ====================")
    $script:Out.Add($Subject)
    Save-Report
    if (-not $Quiet) {
        Say ""
        Say "  Writing $($Title.ToLower()) report to:" 'Gray'
        Say-More $Path -Whole
        Say "  $Hint" 'Gray'
    }
    for ($i = 0; $i -lt $Sections.Count; $i += 2) {
        if ($Quiet) { $script:Progress = @{ Index = [int]($i / 2) + 1; Total = [int]($Sections.Count / 2) } }
        Invoke-Collect $Sections[$i] $Sections[$i + 1] $Vars $Timeout
    }
    if ($Quiet) { Clear-LiveLine; $script:Progress = $null }
    $at = $script:Out.IndexOf('[[CHECKS]]')
    if ($at -ge 0) {
        $script:Out.RemoveAt($at)
        if ($flags.Count) { $script:Out.InsertRange($at, [string[]]@($flags | ForEach-Object { "!! $_" })) }
        else { $script:Out.Insert($at, 'No issues detected by the automated checks.') }
    }
    $script:Out.Add('')
    $script:Out.Add('==================== END OF REPORT ====================')
    Save-Report
    if ($Quiet) { return }
    Say '  Report complete:' 'Green'
    Say-More $Path -Whole
    if ($at -ge 0) {
        if ($flags.Count) { Say "  $($flags.Count) issue(s) flagged - listed at the top of the report" 'Yellow' }
        else { Say "  No issues flagged" 'Green' }
    }
    Say "  $Privacy" 'Gray'
}

# Screen result of a quiet report, for a non-technical user: findings grouped by key through $Advice
# (key -> Rank 1 worst | 2, Say, Do), worst first, details then one Fix each; flags whose key is not in
# $Advice are notes, only counted. $Many takes the count as {0}; $None is the Green line and Gray lines after it
function Show-ReportResult([string]$Path, [hashtable]$Advice, [string]$One, [string]$Many, [string[]]$None) {
    $groups = [ordered]@{}
    $notes = 0
    foreach ($f in $script:ReportFindings) {
        $key, $detail = "$f" -split "`t", 2
        if (-not $key -or -not $Advice[$key]) { $notes++; continue }
        if (-not $groups.Contains($key)) { $groups[$key] = New-Object System.Collections.Generic.List[string] }
        if ($detail -and -not $groups[$key].Contains($detail) -and $groups[$key].Count -lt 3) { $groups[$key].Add($detail) }
    }
    $keys = @(foreach ($r in 1, 2) { $groups.Keys | Where-Object { $Advice[$_].Rank -eq $r } })
    if (-not $keys.Count) {
        Say "  $($None[0])" 'Green'
        foreach ($l in @($None | Select-Object -Skip 1)) { Say "  $l" 'Gray' }
    } else {
        Say-More "$(if ($keys.Count -eq 1) { $One } else { $Many -f $keys.Count })"
        $n = 0
        foreach ($k in $keys) {
            $n++
            $a = $Advice[$k]
            Write-Host ''
            Say-More ('{0}. {1}' -f $n, $a.Say)
            foreach ($d in $groups[$k]) { Say-More "   $d" }
            Say-More "   Fix: $($a.Do)"
        }
    }
    Write-Host ''
    if ($notes) { Say "  $notes smaller note$(if ($notes -ne 1) { 's' }) in the report" 'Gray' }
    if ($script:ReportSkipped.Count) { Say "  $($script:ReportSkipped.Count) check$(if ($script:ReportSkipped.Count -ne 1) { 's' }) did not finish (named in the report)" 'Yellow' }
    Say '  Report saved:' 'Green'
    Say-More $Path -Whole
}

# First section of every Windows report
$SystemMapSection = {
    $cs = Get-CimInstance Win32_ComputerSystem
    $os = Get-CimInstance Win32_OperatingSystem
    $nt = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    "$env:COMPUTERNAME  $($cs.Manufacturer) $ModelName  $($os.Caption) $($nt.DisplayVersion) build $($os.BuildNumber).$($nt.UBR)"
    $rows = New-Object System.Collections.Generic.List[string]
    foreach ($c in @(Get-CimInstance Win32_Processor)) {
        $rows.Add(('cpu      {0}  {1}c/{2}t' -f (Short $c.Name 60), $c.NumberOfCores, $c.NumberOfLogicalProcessors))
    }
    $mem = @(Get-CimInstance Win32_PhysicalMemory)
    $slots = (@(Get-CimInstance Win32_PhysicalMemoryArray) | Measure-Object MemoryDevices -Sum).Sum
    $rows.Add(('memory   {0}G  {1} of {2} slots  {3} MT/s' -f [math]::Round(($mem | Measure-Object Capacity -Sum).Sum / 1GB), $mem.Count, $slots, $mem[0].ConfiguredClockSpeed))
    foreach ($g in @(Get-CimInstance Win32_VideoController)) {
        $res = if ($g.CurrentHorizontalResolution) { "$($g.CurrentHorizontalResolution)x$($g.CurrentVerticalResolution) @ $($g.CurrentRefreshRate)Hz" } else { 'no display' }
        $rows.Add(('gpu      {0}  {1}' -f $g.Name, $res))
    }
    foreach ($d in @(Get-PhysicalDisk | Sort-Object DeviceId)) {
        $rows.Add(('disk     {0}  {1} {2}  {3}G  {4}' -f $d.FriendlyName, $d.BusType, $d.MediaType, [math]::Round($d.Size / 1GB), $d.HealthStatus))
    }
    foreach ($v in Get-FixedVolumes) {
        $u = $v.Size - $v.SizeRemaining
        $rows.Add(('volume   {0}:  {1}  {2:n0}G/{3:n0}G ({4:n0}%)' -f $v.DriveLetter, $v.FileSystem, ($u / 1GB), ($v.Size / 1GB), ($u / $v.Size * 100)))
    }
    foreach ($n in @(Get-NetAdapter -Physical | Where-Object Status -eq 'Up')) {
        $ip = (@(Get-NetIPAddress -InterfaceIndex $n.ifIndex -AddressFamily IPv4) | Select-Object -First 1).IPAddress
        $rows.Add(('network  {0}  {1}  {2}' -f $n.Name, $n.LinkSpeed, $(if ($ip) { $ip } else { '-' })))
    }
    foreach ($b in @(Get-Battery)) { $rows.Add(('battery  {0}% of design capacity  {1} cycles' -f $b.HealthPct, $b.Cycles)) }
    $tpm = Get-Tpm
    $bl = (Get-BitLockerVolume -MountPoint $env:SystemDrive).ProtectionStatus
    $rows.Add(('security BitLocker {0} {1}  Secure Boot {2}  TPM {3}' -f $env:SystemDrive, $(if ($bl) { "$bl".ToLower() } else { 'n/a' }), (Get-SecureBoot),
        $(if ($tpm.TpmReady) { 'ready' } elseif ($tpm.TpmPresent) { 'not ready' } else { 'none' })))
    Tree $rows
}
BLOCK
)

# --- Sync --------------------------------------------------------------------
CHECK=0
[[ "${1:-}" == "--check" ]] && CHECK=1

TMP_BLOCK=$(mktemp)
trap 'rm -f "$TMP_BLOCK"' EXIT

drift=0
changed=0
for f in "$ROOT"/apps/*.ps1; do
    [[ -f "$f" ]] || continue
    cp "$f" "$f.new"
    for b in "${BLOCK_NAMES[@]}"; do
        grep -qE "^# >>> $b( |$)" "$f.new" || continue
        var="BLOCK_$b"
        printf '%s\n' "${!var}" > "$TMP_BLOCK"
        awk -v blockfile="$TMP_BLOCK" -v b="$b" '
            BEGIN { n=0; while ((getline l < blockfile) > 0) blk[n++]=l; close(blockfile) }
            $0 ~ "^# >>> " b "( |$)" { print; for (i=0;i<n;i++) print blk[i]; skip=1; next }
            $0 ~ "^# <<< " b "( |$)" { skip=0; print; next }
            !skip { print }
        ' "$f.new" > "$f.tmp" && mv "$f.tmp" "$f.new"
    done

    if cmp -s "$f" "$f.new"; then
        rm -f "$f.new"
    elif [[ $CHECK -eq 1 ]]; then
        rm -f "$f.new"
        echo "DRIFT: $(basename "$f")"
        drift=1
    else
        cat "$f.new" > "$f" && rm -f "$f.new"
        echo "updated: $(basename "$f")"
        changed=1
    fi
done

if [[ $CHECK -eq 1 ]]; then
    [[ $drift -eq 0 ]] && { echo "All in sync."; exit 0; } || { echo "Out of sync — run scripts/sync-codes.sh"; exit 1; }
fi
[[ $changed -eq 0 ]] && echo "All in sync."
exit 0

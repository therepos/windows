# irm "https://github.com/therepos/windows/raw/main/apps/lagcheck.ps1?$(Get-Random)" | iex
# Purpose: Find what makes a Windows PC laggy: samples CPU, memory, kernel pool, disk and processes, times real actions
# =============================================================================
# Usage:
#   1 = Lag check   3-5 minutes, opens a few windows; leave the PC alone until it finishes
#   2 = Shortcut    'lagcheck' shortcut on or off (runs a local copy in %LOCALAPPDATA%\lagcheck)
#   0 = Exit
#
# Output:
#   Diag Lag <model> yyyyMMdd-HHmm.txt (folder asked, default Downloads)
#
# Note:
#   Needs admin (asks once)
# =============================================================================

$ScriptUrl = 'https://github.com/therepos/windows/raw/main/apps/lagcheck.ps1'
$Version   = '2027.01.03.2'

# >>> elevate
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
# <<< elevate

$OutDir = $null
$Stamp = Get-Date -Format 'yyyyMMdd-HHmm'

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
if (-not (Test-Admin)) { Start-Elevated $ScriptUrl; return }

$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference    = 'SilentlyContinue'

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

# >>> report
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
# <<< report

# Lag check helpers for the section runspace
$RsInit += "`n" + @'
function Get-RegValue([string]$Path, [string]$Name) {
    try { (Get-ItemProperty -LiteralPath $Path -Name $Name -ErrorAction Stop).$Name } catch { $null }
}
function Show-RegValues([string]$Path, [string[]]$Names) {
    $rows = foreach ($n in $Names) {
        $v = Get-RegValue $Path $n
        [pscustomobject]@{ Key = $Path; Value = $n; Data = $(if ($null -eq $v) { '(not set)' } else { "$v" }) }
    }
    $rows | Format-Table -AutoSize
}
function Get-Events($Filter, [int]$Max = 50) {
    try { @(Get-WinEvent -FilterHashtable $Filter -MaxEvents $Max -ErrorAction Stop) } catch { @() }
}
function Get-DirSize([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return [pscustomobject]@{ Folder = $Path; SizeMB = 'n/a'; Files = 0 } }
    $m = Get-ChildItem -LiteralPath $Path -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum
    [pscustomobject]@{ Folder = $Path; SizeMB = [math]::Round($m.Sum / 1MB); Files = $m.Count }
}
function Get-CompanyOf([string]$file) {
    try { if ($file -and (Test-Path -LiteralPath $file)) { [Diagnostics.FileVersionInfo]::GetVersionInfo($file).CompanyName } } catch { $null }
}
# Performance counter names are localised; map the English names through the Perflib index
function Get-CounterMap {
    if ($null -ne $global:CounterMap) { return $global:CounterMap }
    $map = @{}
    try {
        $en  = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Perflib\009').Counter
        $loc = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Perflib\CurrentLanguage').Counter
        $byIndex = @{}
        for ($i = 0; $i + 1 -lt $loc.Count; $i += 2) { $byIndex[$loc[$i]] = $loc[$i + 1] }
        for ($i = 0; $i + 1 -lt $en.Count; $i += 2) {
            if ($byIndex.ContainsKey($en[$i]) -and -not $map.ContainsKey($en[$i + 1])) { $map[$en[$i + 1]] = $byIndex[$en[$i]] }
        }
    } catch {}
    $global:CounterMap = $map
    return $map
}
function ConvertTo-LocalCounter([string]$path) {
    if ($path -match '^\\([^\\(]+)(\([^)]*\))?\\(.+)$') {
        $map = Get-CounterMap
        $obj = $matches[1]; $inst = $matches[2]; $ctr = $matches[3]
        if ($map[$obj]) { $obj = $map[$obj] }
        if ($map[$ctr]) { $ctr = $map[$ctr] }
        return "\$obj$inst\$ctr"
    }
    return $path
}
# The PROCESSES sample; taken again (2 s, no company names) when that section timed out and its runspace was replaced
function Get-ProcRows {
    if ($null -ne $global:ProcRows) { return $global:ProcRows }
    $s1 = @{}
    Get-Process | ForEach-Object { try { $s1[$_.Id] = $_.TotalProcessorTime.TotalMilliseconds } catch {} }
    $sw = [Diagnostics.Stopwatch]::StartNew(); Start-Sleep -Seconds 2
    $procs = @(Get-Process); $elapsed = $sw.Elapsed.TotalMilliseconds
    if (-not $procs.Count) { return $null }
    $n = [Math]::Max(1, [int]$env:NUMBER_OF_PROCESSORS)
    $rows = foreach ($p in $procs) {
        $pct = $null
        try { if ($s1.ContainsKey($p.Id)) { $pct = [math]::Round(($p.TotalProcessorTime.TotalMilliseconds - $s1[$p.Id]) / $elapsed / $n * 100, 1) } } catch {}
        [pscustomobject]@{ Name = $p.ProcessName; PID = $p.Id; 'CPU%' = $pct; WS_MB = [math]::Round($p.WorkingSet64 / 1MB); Handles = $p.HandleCount }
    }
    $global:ProcRows = @($rows)
    return $global:ProcRows
}
function Measure-Ms([scriptblock]$sb) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    try { [void](& $sb) } catch {}
    return [math]::Round($sw.Elapsed.TotalMilliseconds, 1)
}
'@

# Samples, times real actions and reads settings; each finding goes through Add-Flag to the checks at the top
$LagSections = @(
'SYSTEM MAP', $SystemMapSection,
'HEALTH SUMMARY', {
    $up = (Get-Date) - $os.LastBootUpTime
    '---- At a glance ----'
    Row 'Windows:' "$($os.Caption) build $($os.BuildNumber)"
    Row 'Model:' "$($cs.Manufacturer) $ModelName"
    Row 'CPU:' "$($cpu.Name) ($($cpu.NumberOfCores)c/$($cpu.NumberOfLogicalProcessors)t)"
    Row 'RAM:' ('{0:n1}G' -f ($cs.TotalPhysicalMemory / 1GB))
    Row 'Uptime:' ('{0}d {1}h' -f $up.Days, $up.Hours)
    Row 'User:' $env:USERNAME
    ''
    '---- Checks (auto-detected, check these first) ----'
    '[[CHECKS]]'
},
'OS AND BOOT', {
    $ntv = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $uptime = (Get-Date) - $os.LastBootUpTime
    OrNone ([pscustomobject]@{
        OS            = "$($os.Caption) $(Get-RegValue $ntv 'DisplayVersion') build $($os.BuildNumber).$(Get-RegValue $ntv 'UBR')"
        Architecture  = $os.OSArchitecture
        Installed     = $os.InstallDate
        LastBoot      = $os.LastBootUpTime
        UptimeDays    = [math]::Round($uptime.TotalDays, 1)
        Manufacturer  = $cs.Manufacturer
        Model         = "$($cs.Model) / $((Get-CimInstance Win32_ComputerSystemProduct).Version)"
        SystemType    = $cs.SystemType
        BIOS          = "$((Get-CimInstance Win32_BIOS).SMBIOSBIOSVersion) ($((Get-CimInstance Win32_BIOS).ReleaseDate))"
        CPU           = $cpu.Name
        Cores         = "$($cpu.NumberOfCores) cores / $($cpu.NumberOfLogicalProcessors) threads"
        CPU_MaxMHz    = $cpu.MaxClockSpeed
        CPU_NowMHz    = $cpu.CurrentClockSpeed
        CPU_LoadNow   = "$($cpu.LoadPercentage) %"
        RAM_GB        = [math]::Round($cs.TotalPhysicalMemory / 1GB, 1)
    } | Format-List)
    if ($uptime.TotalDays -gt 7) { Add-Flag "PC has not been restarted for $([math]::Round($uptime.TotalDays)) days (uptime). Try Restart, not Shut down." 'restart' "$([math]::Round($uptime.TotalDays)) days without one" }
    if ($cs.TotalPhysicalMemory -lt 7.5GB) { Add-Flag "Only $([math]::Round($cs.TotalPhysicalMemory / 1GB, 1)) GB RAM installed." 'lowram' "$([math]::Round($cs.TotalPhysicalMemory / 1GB)) GB" }

    $fast = Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' 'HiberbootEnabled'
    "Fast startup (HiberbootEnabled): $(if ($null -eq $fast) { '(not set)' } else { $fast })"
    Sub "Last boots (Kernel-Boot event 27: boot type 0x0 = full, 0x1 = fast startup, 0x2 = resume)"
    $boots = Get-Events @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Boot'; Id = 27 } 6
    OrNone ($boots | Select-Object TimeCreated, @{n = 'Message'; e = { Short $_.Message 120 } } | Format-Table -AutoSize)
    if ($fast -eq 1 -and $boots -and -not ($boots | Where-Object { $_.Message -match '0x0\b' })) {
        Add-Flag "No full restart in the last $($boots.Count) boots (fast startup only). A real Restart clears the kernel session." 'restart' 'Shut down does not count as one'
    }
},

'MEMORY AND PAGE FILE', {
    $totalMB = $os.TotalVisibleMemorySize / 1KB
    $freeMB  = $os.FreePhysicalMemory / 1KB
    $usedPct = [math]::Round(100 - ($freeMB / $totalMB * 100))
    OrNone ([pscustomobject]@{
        InstalledGB      = [math]::Round($cs.TotalPhysicalMemory / 1GB, 2)
        UsableGB         = [math]::Round($totalMB / 1KB, 2)
        HardwareReservedMB = [math]::Round(($cs.TotalPhysicalMemory / 1MB) - $totalMB)
        FreeGB           = [math]::Round($freeMB / 1KB, 2)
        InUsePercent     = $usedPct
        CommitUsedGB     = [math]::Round(($os.TotalVirtualMemorySize - $os.FreeVirtualMemory) / 1MB, 2)
        CommitLimitGB    = [math]::Round($os.TotalVirtualMemorySize / 1MB, 2)
        AutoPageFile     = $cs.AutomaticManagedPagefile
    } | Format-List)
    Sub "Modules"
    OrNone (Get-CimInstance Win32_PhysicalMemory | Select-Object BankLabel, @{n = 'GB'; e = { [math]::Round($_.Capacity / 1GB, 1) }}, Speed, ConfiguredClockSpeed, Manufacturer, PartNumber | Format-Table -AutoSize)
    Sub "Page file"
    OrNone (Get-CimInstance Win32_PageFileUsage | Select-Object Name, AllocatedBaseSize, CurrentUsage, PeakUsage | Format-Table -AutoSize)
    $mc = Get-Process 'Memory Compression' -ErrorAction SilentlyContinue
    if ($mc) { "Memory Compression process: $([math]::Round($mc.WorkingSet64 / 1MB)) MB" }
    if ($usedPct -ge 85) { Add-Flag "RAM is $usedPct % in use. The PC is short of memory (see top processes)." 'memory' "$usedPct % in use" }
    $commitPct = ($os.TotalVirtualMemorySize - $os.FreeVirtualMemory) / $os.TotalVirtualMemorySize * 100
    if ($commitPct -ge 90) { Add-Flag "Commit charge is $([math]::Round($commitPct)) % of the limit. Page file nearly exhausted." 'memory' }
    if (($cs.TotalPhysicalMemory / 1MB - $totalMB) -gt 1024) { Add-Flag "$([math]::Round(($cs.TotalPhysicalMemory / 1MB) - $totalMB)) MB of RAM is hardware reserved (BIOS / iGPU)." }
},

'POWER AND THERMAL', {
    $bat = Get-CimInstance Win32_Battery | Select-Object -First 1
    $onBattery = ($bat -and $bat.BatteryStatus -eq 1)
    "Battery: $(if ($bat) { "present, status $($bat.BatteryStatus) (1 = discharging, 2 = on AC), charge $($bat.EstimatedChargeRemaining) %" } else { 'none (desktop)' })"
    OrNone (& powercfg /getactivescheme 2>&1)
    $ovKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\User\PowerSchemes'
    $ovNames = @{ '961cc777-2547-4f9d-8174-7d86181b8a7a' = 'Best power efficiency'; '00000000-0000-0000-0000-000000000000' = 'Balanced'; 'ded574b5-45a0-4f42-8737-46345c09c238' = 'Best performance'; '3af9b8d9-7c97-431d-ad78-34a8bfea439f' = 'Better performance' }
    foreach ($n in 'ActiveOverlayAcPowerScheme', 'ActiveOverlayDcPowerScheme') {
        $g = Get-RegValue $ovKey $n
        if ($g) { ("Power mode ({0}): {1} {2}" -f $n.Substring(13, 2), $g, $(if ($ovNames["$g".ToLower()]) { "= $($ovNames["$g".ToLower()])" } else { '' })) }
    }
    Sub "Max processor state (PROCTHROTTLEMAX, hex: 0x64 = 100 %)"
    OrNone ((& powercfg /query SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMAX 2>&1) | Where-Object { $_ -match 'Power Setting|AC Power|DC Power' })
    Sub "Thermal zones"
    $tz = Get-CimInstance -Namespace root/wmi -ClassName MSAcpi_ThermalZoneTemperature -ErrorAction SilentlyContinue
    if ($tz) {
        OrNone ($tz | Select-Object InstanceName, @{n = 'TempC'; e = { [math]::Round($_.CurrentTemperature / 10 - 273.15, 1) }} | Format-Table -AutoSize)
        $hot = $tz | Where-Object { ($_.CurrentTemperature / 10 - 273.15) -ge 90 }
        if ($hot) { Add-Flag "A thermal zone reports $([math]::Round($hot[0].CurrentTemperature / 10 - 273.15)) C. Possible overheating / throttling." 'slowcpu' "$([math]::Round($hot[0].CurrentTemperature / 10 - 273.15)) C inside" }
    } else { '(not exposed by this firmware)' }
    # Idle CPUs clock down on purpose: a low clock only means throttling while the CPU is busy
    if ($cpu.CurrentClockSpeed -and $cpu.MaxClockSpeed -and $cpu.CurrentClockSpeed -lt ($cpu.MaxClockSpeed * 0.5) -and $cpu.LoadPercentage -ge 30) {
        Add-Flag "CPU reports $($cpu.CurrentClockSpeed) MHz of $($cpu.MaxClockSpeed) MHz max right now (possible throttling or power saving)."
    }
    if ($onBattery) { 'NOTE: on battery; Windows limits performance and WinSAT will refuse to run.' }
},

'LIVE COUNTERS (10 S IDLE)', {
    $wanted = @(
        '\Processor(_Total)\% Processor Time', '\Processor(_Total)\% Interrupt Time', '\Processor(_Total)\% DPC Time',
        '\Processor Information(_Total)\% Processor Performance', '\System\Processor Queue Length', '\System\Context Switches/sec',
        '\Memory\Available MBytes', '\Memory\Pages Input/sec', '\Memory\Page Faults/sec', '\Memory\% Committed Bytes In Use',
        '\Memory\Pool Nonpaged Bytes', '\Memory\Pool Paged Bytes', '\Paging File(_Total)\% Usage',
        '\PhysicalDisk(_Total)\Avg. Disk sec/Read', '\PhysicalDisk(_Total)\Avg. Disk sec/Write', '\PhysicalDisk(_Total)\Avg. Disk Queue Length',
        '\PhysicalDisk(_Total)\% Idle Time', '\PhysicalDisk(_Total)\Disk Transfers/sec', '\PhysicalDisk(*)\Avg. Disk sec/Transfer',
        '\Process(_Total)\Handle Count', '\Process(_Total)\Thread Count'
    )
    $paths = @($wanted | ForEach-Object { ConvertTo-LocalCounter $_ })
    $data = Get-Counter -Counter $paths -SampleInterval 2 -MaxSamples 5 -ErrorAction SilentlyContinue
    $rows = @()
    if ($data) {
        $rows = $data.CounterSamples | Group-Object Path | ForEach-Object {
            $m = $_.Group | Measure-Object CookedValue -Average -Maximum
            [pscustomobject]@{ Counter = ($_.Name -replace '^\\\\[^\\]+', ''); Avg = [math]::Round($m.Average, 3); Max = [math]::Round($m.Maximum, 3) }
        }
    }
    OrNone ($rows | Format-Table -AutoSize)
    if (-not $rows) { 'Get-Counter returned nothing (counters disabled or names not resolvable).'; return }
    $avg = {
        param($eng)
        $loc = (ConvertTo-LocalCounter $eng).ToLower()
        $r = $rows | Where-Object { $_.Counter.ToLower() -eq $loc } | Select-Object -First 1
        if ($r) { $r.Avg } else { $null }
    }
    $v = & $avg '\Processor(_Total)\% Processor Time';           if ($v -ge 50) { Add-Flag "CPU averaged $([math]::Round($v)) % while idle. Something is burning CPU (see top processes)." 'cpu' }
    $i = & $avg '\Processor(_Total)\% Interrupt Time'; $d = & $avg '\Processor(_Total)\% DPC Time'
    if (($i + $d) -ge 8) { Add-Flag "Interrupt + DPC time is $([math]::Round($i + $d, 1)) %. A driver (GPU, network, storage, audio) is misbehaving." 'driver' }
    # Idle CPUs clock down on purpose: a low speed only means throttling while the CPU is busy
    $busy = & $avg '\Processor(_Total)\% Processor Time'
    $v = & $avg '\Processor Information(_Total)\% Processor Performance'; if ($null -ne $v -and $v -lt 60 -and $busy -ge 30) { Add-Flag "CPU running at $([math]::Round($v)) % of its base speed while $([math]::Round($busy)) % busy (power saving or thermal throttling)." 'slowcpu' }
    $v = & $avg '\Memory\Available MBytes';                      if ($null -ne $v -and $v -lt 1024) { Add-Flag "Only $([math]::Round($v)) MB of RAM available." 'memory' "only $([math]::Round($v)) MB free" }
    $v = & $avg '\Memory\Pages Input/sec';                       if ($v -ge 50) { Add-Flag "Hard page faults $([math]::Round($v))/s while idle: Windows is swapping to disk (RAM shortage)." 'memory' }
    $v = & $avg '\PhysicalDisk(_Total)\Avg. Disk sec/Read';      if ($v -ge 0.02) { Add-Flag "Disk read latency averages $([math]::Round($v * 1000)) ms (healthy SSD: under 1 ms, HDD: under 15 ms)." 'disk' }
    $v = & $avg '\PhysicalDisk(_Total)\Avg. Disk sec/Write';     if ($v -ge 0.03) { Add-Flag "Disk write latency averages $([math]::Round($v * 1000)) ms." 'disk' }
    $v = & $avg '\PhysicalDisk(_Total)\Avg. Disk Queue Length';  if ($v -ge 2) { Add-Flag "Disk queue length averages $([math]::Round($v, 1)) while idle: the disk is the bottleneck." 'disk' }
    $v = & $avg '\PhysicalDisk(_Total)\% Idle Time';             if ($null -ne $v -and $v -lt 50) { Add-Flag "Disk is busy $([math]::Round(100 - $v)) % of the time while idle." 'disk' "busy $([math]::Round(100 - $v)) % of the time" }
    $v = & $avg '\Memory\Pool Nonpaged Bytes';                   if ($v -ge 1.5GB) { Add-Flag "Nonpaged pool is $([math]::Round($v / 1GB, 1)) GB: kernel memory leak (KERNEL POOL names the holder)." 'leak' }
    $v = & $avg '\Memory\Pool Paged Bytes';                      if ($v -ge 4GB) { Add-Flag "Paged pool is $([math]::Round($v / 1GB, 1)) GB: kernel memory leak (KERNEL POOL names the holder)." 'leak' }
    $v = & $avg '\Process(_Total)\Handle Count'; $pc = @(Get-Process).Count
    # Busy managed PCs run 400+ processes at ~500 handles each; only a high average points at a leak
    if ($v -ge 150000 -and $pc -and ($v / $pc) -ge 1000) { Add-Flag "$([math]::Round($v)) handles open system-wide ($([math]::Round($v / $pc)) per process): a process is leaking handles." 'leak' }
},

'KERNEL POOL (TOP TAGS)', {
    if ([IntPtr]::Size -ne 8) { '(64-bit PowerShell only)'; return }
    if (-not ('SysInfo.Pool1' -as [type])) {
        Add-Type -Namespace SysInfo -Name Pool1 -MemberDefinition '[DllImport("ntdll.dll")] public static extern int NtQuerySystemInformation(int infoClass, IntPtr buffer, int length, out int returned);'
    }
    $M = [Runtime.InteropServices.Marshal]
    $len = 4MB; $need = 0; $st = -1; $buf = [IntPtr]::Zero
    foreach ($try in 1..3) {
        $buf = $M::AllocHGlobal($len)
        # 22 = SystemPoolTagInformation: a count, then one 40-byte record per tag
        $st = [SysInfo.Pool1]::NtQuerySystemInformation(22, $buf, $len, [ref]$need)
        if ($st -eq 0) { break }
        $M::FreeHGlobal($buf); $buf = [IntPtr]::Zero
        $len = [Math]::Max($len * 2, $need + 64KB)
    }
    if ($st -ne 0) { 'Pool tag query failed (status 0x{0:X8}).' -f $st; return }
    $n = $M::ReadInt32($buf)
    $tags = for ($i = 0; $i -lt $n; $i++) {
        $o = 8 + 40 * $i
        $paged = $M::ReadInt64($buf, $o + 16); $non = $M::ReadInt64($buf, $o + 32)
        if (($paged + $non) -lt 1MB) { continue }
        $tag = -join (0..3 | ForEach-Object { $b = $M::ReadByte($buf, $o + $_); if ($b -ge 32 -and $b -lt 127) { [char]$b } else { '?' } })
        [pscustomobject]@{ Tag = $tag; PagedMB = [long]($paged / 1MB); NonPagedMB = [long]($non / 1MB); TotalMB = [long](($paged + $non) / 1MB); Holder = '' }
    }
    $M::FreeHGlobal($buf)
    $top = @($tags | Sort-Object TotalMB -Descending | Select-Object -First 12)
    if (-not $top) { '(no pool tag holds 1 MB or more)'; return }
    $known = [ordered]@{
        '^CM' = 'Windows registry'; '^Nt[fFx]' = 'NTFS file system'; '^File' = 'open file objects'
        '^FM' = 'filter manager (antivirus / sync filters)'; '^sm(Np|CB)' = 'memory compression store'
        '^EtwB' = 'event tracing buffers'; '^Mm(St|Ca)' = 'file cache mappings'; '^Toke' = 'security tokens'
        '^(Thre|Proc)' = 'threads / processes'
    }
    foreach ($t in $top) { foreach ($k in $known.Keys) { if ($t.Tag -cmatch $k) { $t.Holder = $known[$k]; break } } }
    # Unknown large tags: the driver file that contains the 4 letters usually owns them
    $scan = @($top | Where-Object { -not $_.Holder -and $_.TotalMB -ge 100 -and $_.Tag -notmatch '\?' })
    if ($scan) {
        $found = @{}
        $latin = [Text.Encoding]::GetEncoding(28591)
        foreach ($f in Get-ChildItem -LiteralPath "$env:SystemRoot\System32\drivers" -Filter *.sys -File) {
            if ($f.Length -gt 64MB) { continue }
            $txt = $null
            try { $txt = $latin.GetString([IO.File]::ReadAllBytes($f.FullName)) } catch {}
            if (-not $txt) { continue }
            foreach ($t in $scan) { if ($txt.IndexOf($t.Tag, [StringComparison]::Ordinal) -ge 0) { $found[$t.Tag] = @($found[$t.Tag]) + $f.Name } }
        }
        foreach ($t in $scan) {
            $files = @($found[$t.Tag] | Where-Object { $_ })
            $t.Holder = if ($files) { "driver? $(($files | Select-Object -First 4) -join ', ')" } else { 'Windows kernel (no driver file has this tag)' }
        }
    }
    OrNone ($top | Format-Table Tag, PagedMB, NonPagedMB, TotalMB, Holder -AutoSize)
    'Healthy: no tag above a few hundred MB. "driver?" = file that contains the tag letters (can be coincidence).'
    $limit = [Math]::Max(1024, $cs.TotalPhysicalMemory / 1MB * 0.05)
    $reg = ($top | Where-Object { $_.Tag -clike 'CM*' } | Measure-Object TotalMB -Sum).Sum
    if ($reg -ge $limit) {
        Add-Flag "Windows registry holds $([math]::Round($reg / 1024, 1)) GB of kernel memory (pool tags CM..): a program never releases its registry notifications (often a security or sync agent). Restart (not Shut down) clears it; if it returns, IT must trace the program." 'leak' "Windows registry, $([math]::Round($reg / 1024, 1)) GB"
    }
    foreach ($t in $top | Where-Object { $_.TotalMB -ge $limit -and $_.Tag -cnotlike 'CM*' }) {
        Add-Flag "Kernel pool tag '$($t.Tag)' holds $([math]::Round($t.TotalMB / 1024, 1)) GB ($($t.Holder)): kernel memory leak. Restart (not Shut down) clears it; if it returns, update or remove that driver." 'leak' "$($t.Holder -replace '^driver\? ', ''), $([math]::Round($t.TotalMB / 1024, 1)) GB"
    }
},

'PROCESSES (5 S SAMPLE)', {
    # The runspace lives on for a second check in the same window: drop the last sample
    $global:ProcRows = $null
    $s1 = @{}
    Get-Process | ForEach-Object { try { $s1[$_.Id] = $_.TotalProcessorTime.TotalMilliseconds } catch {} }
    $sw = [Diagnostics.Stopwatch]::StartNew(); Start-Sleep -Seconds 5
    $procs = Get-Process; $elapsed = $sw.Elapsed.TotalMilliseconds
    $rows = foreach ($p in $procs) {
        $pct = $null
        try { if ($s1.ContainsKey($p.Id)) { $pct = [math]::Round(($p.TotalProcessorTime.TotalMilliseconds - $s1[$p.Id]) / $elapsed / $cores * 100, 1) } } catch {}
        $path = $null; try { $path = $p.Path } catch {}
        $resp = ''; try { if ($p.MainWindowHandle -ne 0) { $resp = $(if ($p.Responding) { 'yes' } else { 'NO' }) } } catch {}
        $start = ''; try { $start = $p.StartTime.ToString('MM-dd HH:mm') } catch {}
        [pscustomobject]@{
            Name = $p.ProcessName; PID = $p.Id; 'CPU%' = $pct
            WS_MB = [math]::Round($p.WorkingSet64 / 1MB); Priv_MB = [math]::Round($p.PrivateMemorySize64 / 1MB)
            Handles = $p.HandleCount; Threads = $p.Threads.Count; Responding = $resp; Started = $start
            Company = (Get-CompanyOf $path)
        }
    }
    $global:ProcRows = $rows
    "Processes: $($procs.Count)   Threads: $(($rows | Measure-Object Threads -Sum).Sum)   Handles: $(($rows | Measure-Object Handles -Sum).Sum)"
    Sub "Top 15 by CPU (share of all $cores logical CPUs)"
    OrNone ($rows | Where-Object { $_.'CPU%' -gt 0 } | Sort-Object 'CPU%' -Descending | Select-Object -First 15 | Format-Table -AutoSize)
    Sub "Top 15 by working set"
    OrNone ($rows | Sort-Object WS_MB -Descending | Select-Object -First 15 | Format-Table -AutoSize)
    Sub "Top 10 by handle count"
    OrNone ($rows | Sort-Object Handles -Descending | Select-Object -First 10 Name, PID, Handles, Threads, WS_MB, Company | Format-Table -AutoSize)
    Sub "Totals per program name (top 15 by memory)"
    OrNone ($rows | Group-Object Name | ForEach-Object {
        [pscustomobject]@{ Name = $_.Name; Count = $_.Count; 'CPU%' = [math]::Round(($_.Group | Measure-Object 'CPU%' -Sum).Sum, 1); WS_MB = ($_.Group | Measure-Object WS_MB -Sum).Sum; Priv_MB = ($_.Group | Measure-Object Priv_MB -Sum).Sum }
    } | Sort-Object WS_MB -Descending | Select-Object -First 15 | Format-Table -AutoSize)
    Sub "Shell, search and system processes"
    $shellNames = '^(explorer|dwm|SearchIndexer|SearchHost|SearchApp|SearchUI|SearchProtocolHost|SearchFilterHost|StartMenuExperienceHost|ShellExperienceHost|RuntimeBroker|TextInputHost|msedgewebview2|WidgetService|Widgets|MsMpEng|NisSrv|sihost|ctfmon|OneDrive|Teams|ms-teams|csrss|lsass|System|Memory Compression|audiodg|WmiPrvSE|MoUsoCoreWorker|TiWorker|TrustedInstaller|CompatTelRunner|backgroundTaskHost|PhoneExperienceHost|CrossDeviceService|Cortana|fontdrvhost|spoolsv|SgrmBroker|SecurityHealthService|smartscreen)$'
    OrNone ($rows | Where-Object { $_.Name -match $shellNames } | Sort-Object Name | Format-Table -AutoSize)
    if ($isWin11 -and -not ($rows | Where-Object Name -eq 'SearchHost')) { Add-Flag "SearchHost.exe (Windows 11 Start search UI) is not loaded right now; it normally stays resident. It may have crashed." 'search' 'Start search is not running' }
    if (-not $isWin11 -and -not ($rows | Where-Object Name -eq 'SearchApp')) { Add-Flag "SearchApp.exe (Windows 10 Start search UI) is not loaded right now; it normally stays resident. It may have crashed." 'search' 'Start search is not running' }
    if (-not ($rows | Where-Object Name -eq 'StartMenuExperienceHost')) { Add-Flag "StartMenuExperienceHost.exe (Start menu host) is not loaded right now." 'desktop' 'the Start menu is not running' }
    $ex = $rows | Where-Object Name -eq 'explorer'
    if ($ex) {
        if (($ex | Measure-Object Handles -Sum).Sum -ge 6000) { Add-Flag "explorer.exe holds $(($ex | Measure-Object Handles -Sum).Sum) handles (leak, often a shell extension)." 'desktop' }
        if (($ex | Measure-Object WS_MB -Sum).Sum -ge 1000) { Add-Flag "explorer.exe uses $(($ex | Measure-Object WS_MB -Sum).Sum) MB." 'desktop' }
    } else { Add-Flag "explorer.exe is not running." 'desktop' 'Explorer is not running' }
    $hog = $rows | Where-Object { $_.'CPU%' -ge 25 } | Sort-Object 'CPU%' -Descending
    foreach ($h in $hog) { Add-Flag "$($h.Name) (PID $($h.PID), $($h.Company)) used $($h.'CPU%') % CPU during the idle sample." 'cpu' "$($h.Name)" }
    # Suspended Settings / Store-app frames report not responding while in the background
    $nr = $rows | Where-Object { $_.Responding -eq 'NO' -and $_.Name -notin 'SystemSettings', 'ApplicationFrameHost' }
    foreach ($n in $nr) { Add-Flag "Window of $($n.Name) (PID $($n.PID)) is NOT RESPONDING right now." 'frozen' "$($n.Name)" }
    Sub "Services inside the busiest svchost processes"
    $svc = Get-CimInstance Win32_Service
    $topSvc = $rows | Where-Object Name -eq 'svchost' | Sort-Object @{e = { $_.'CPU%' }; Descending = $true }, @{e = 'WS_MB'; Descending = $true } | Select-Object -First 6
    foreach ($t in $topSvc) {
        $names = ($svc | Where-Object ProcessId -eq $t.PID | ForEach-Object { $_.Name }) -join ', '
        ("PID {0,-6} CPU {1,5}%  WS {2,5} MB  -> {3}" -f $t.PID, $t.'CPU%', $t.WS_MB, $names)
    }
},

'TIMING TESTS', {
    # Open + read 4 KB of 300 random files. Healthy SSD: < 0.5 ms avg. HDD or AV-hooked: several ms.
    $rand = New-Object Random
    foreach ($set in @(@{ Name = 'System32'; Path = "$env:windir\System32"; Depth = 0 }, @{ Name = 'Program Files'; Path = $env:ProgramFiles; Depth = 3 })) {
        $files = @(Get-ChildItem -LiteralPath $set.Path -File -Recurse -Depth $set.Depth -ErrorAction SilentlyContinue | Where-Object Length -gt 8KB | Select-Object -First 4000)
        $pick = $files | Sort-Object { $rand.Next() } | Select-Object -First 300
        $buf = New-Object byte[] 4096; $n = 0; $max = 0; $sum = 0
        foreach ($f in $pick) {
            $t = [Diagnostics.Stopwatch]::StartNew()
            try {
                $fs = New-Object IO.FileStream($f.FullName, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete), 4096, [IO.FileOptions]::RandomAccess)
                [void]$fs.Read($buf, 0, 4096); $fs.Close(); $n++
            } catch {}
            $ms = $t.Elapsed.TotalMilliseconds; $sum += $ms; if ($ms -gt $max) { $max = $ms }
        }
        if ($n) {
            $avgMs = [math]::Round($sum / $n, 2)
            ("File open+read ({0}): {1} files, avg {2} ms, max {3} ms" -f $set.Name, $n, $avgMs, [math]::Round($max, 1))
            if ($avgMs -ge 2) { Add-Flag "Opening small files takes $avgMs ms on average ($($set.Name)). Slow disk or antivirus scanning every file." 'security' }
        } else { "File open test ($($set.Name)): no files read" }
    }
    $ms = Measure-Ms { Get-ChildItem -LiteralPath "$env:windir\System32" -Force }
    "List System32 folder (~4000 entries): $ms ms"
    $ms = Measure-Ms { Get-ChildItem -LiteralPath $env:USERPROFILE -Force }
    "List user profile folder: $ms ms"

    $times = foreach ($i in 1..3) { Measure-Ms { Start-Process cmd.exe -ArgumentList '/c exit' -WindowStyle Hidden -Wait } }
    "Start a process (cmd /c exit) x3: $($times -join ' / ') ms  (healthy: under 150 ms; high = security software hooking every start)"
    if (($times | Measure-Object -Minimum).Minimum -ge 500) { Add-Flag "Starting a trivial process takes $(($times | Measure-Object -Minimum).Minimum) ms. Security / monitoring software is slowing every launch." 'security' "$([math]::Round(($times | Measure-Object -Minimum).Minimum / 1000, 1)) s to start any program" }

    $times = foreach ($i in 1..3) {
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $p = Start-Process charmap.exe -PassThru
        while ($p -and -not $p.HasExited -and $p.MainWindowHandle -eq 0 -and $sw.ElapsedMilliseconds -lt 15000) { Start-Sleep -Milliseconds 25; $p.Refresh() }
        $t = $sw.ElapsedMilliseconds
        if ($p) { try { Stop-Process -Id $p.Id -Force } catch {} }
        $t
    }
    "Open a small Win32 window (charmap) x3: $($times -join ' / ') ms  (healthy: under 300 ms after the first)"
    if (($times | Select-Object -Skip 1 | Measure-Object -Minimum).Minimum -ge 1500) { Add-Flag "Opening a simple window takes $(($times | Select-Object -Skip 1 | Measure-Object -Minimum).Minimum) ms even when warm." 'desktop' 'windows open slowly' }

    try {
        $shell = New-Object -ComObject Shell.Application
        $times = foreach ($i in 1..2) {
            $before = @($shell.Windows() | ForEach-Object { $_.HWND })
            $sw = [Diagnostics.Stopwatch]::StartNew()
            Start-Process explorer.exe -ArgumentList "$env:SystemDrive\"
            $new = $null
            while ($sw.ElapsedMilliseconds -lt 20000) {
                $w = @($shell.Windows() | Where-Object { $before -notcontains $_.HWND })
                if ($w.Count -gt 0) { $new = $w[0]; break }
                Start-Sleep -Milliseconds 50
            }
            $t = $sw.ElapsedMilliseconds
            Start-Sleep -Milliseconds 400
            if ($new) { try { $new.Quit() } catch {} } else { $t = "timeout" }
            $t
        }
        "Open an Explorer window ($env:SystemDrive\) x2: $($times -join ' / ') ms  (healthy: under 800 ms)"
        $nums = @($times | Where-Object { $_ -is [long] -or $_ -is [int] })
        if ($times -contains 'timeout') { Add-Flag "An Explorer window did not open within 20 s." 'desktop' 'a folder window did not open' }
        elseif ($nums -and ($nums | Measure-Object -Minimum).Minimum -ge 3000) { Add-Flag "Opening an Explorer window takes $(($nums | Measure-Object -Minimum).Minimum) ms (shell extensions, mapped drives, OneDrive or disk)." 'desktop' "folder windows take $([math]::Round(($nums | Measure-Object -Minimum).Minimum / 1000, 1)) s to open" }
    } catch { "Explorer window test failed: $($_.Exception.Message)" }

    Sub "Windows Search index query (what Start search uses)"
    try {
        $conn = New-Object System.Data.OleDb.OleDbConnection("Provider=Search.CollatorDSO;Extended Properties='Application=Windows';")
        $open = Measure-Ms { $conn.Open() }
        "Connect to index: $open ms"
        $queries = @(
            @{ Name = 'file name starts with notepad'; Sql = "SELECT TOP 50 System.ItemPathDisplay FROM SYSTEMINDEX WHERE System.FileName LIKE 'notepad%'" },
            @{ Name = 'word search "setup"';           Sql = "SELECT TOP 50 System.ItemPathDisplay FROM SYSTEMINDEX WHERE CONTAINS(System.FileName, 'setup')" },
            @{ Name = 'anything in user profile';      Sql = "SELECT TOP 50 System.ItemPathDisplay FROM SYSTEMINDEX WHERE SCOPE='file:$env:USERPROFILE'" },
            @{ Name = 'installed app (Notepad)';       Sql = "SELECT TOP 20 System.ItemNameDisplay FROM SYSTEMINDEX WHERE System.Kind = 'program' AND CONTAINS(System.ItemNameDisplay, 'notepad')" }
        )
        foreach ($q in $queries) {
            # The timed block runs in a child scope: results go in a hashtable the caller can read
            $r = @{ n = 0; err = '' }
            $ms = Measure-Ms {
                try {
                    $cmd = $conn.CreateCommand(); $cmd.CommandText = $q.Sql; $cmd.CommandTimeout = 30
                    $rd = $cmd.ExecuteReader(); while ($rd.Read()) { $r.n++ }; $rd.Close()
                } catch { $r.err = $_.Exception.Message }
            }
            $n = $r.n; $err = $r.err
            ("Query '{0}': {1} ms, {2} rows {3}" -f $q.Name, $ms, $n, $(if ($err) { "ERROR $(Short $err 150)" } else { '' }))
            if ($ms -ge 2000) { Add-Flag "Search index query '$($q.Name)' took $ms ms (index busy or broken)." 'search' }
            if ($err) { Add-Flag "Search index query '$($q.Name)' failed: $(Short $err 100)" 'search' }
            elseif ($n -eq 0 -and $q.Name -eq 'anything in user profile') { Add-Flag "The search index returns nothing for the user profile: user files are not indexed (index empty or rebuilding)." 'search' 'personal files are not in the index' }
        }
        $conn.Close()
    } catch { "Could not open the Windows Search index: $($_.Exception.Message)"; Add-Flag "Windows Search index cannot be opened: $(Short $_.Exception.Message 120)" 'search' }
},

'WINDOWS SEARCH', {
    $ws = Get-CimInstance Win32_Service -Filter "Name='WSearch'"
    "WSearch service: $(if ($ws) { "$($ws.State), start mode $($ws.StartMode)" } else { 'NOT INSTALLED' })"
    if (-not $ws -or $ws.State -ne 'Running') { Add-Flag "Windows Search service (WSearch) is $(if ($ws) { $ws.State } else { 'missing' }). Start search cannot find files or apps without it." 'search' 'the search service is off' }
    $wsKey = 'HKLM:\SOFTWARE\Microsoft\Windows Search'
    Show-RegValues $wsKey @('SetupCompletedSuccessfully', 'DataDirectory')
    $enh = Get-RegValue "$wsKey\Gather\Windows\SystemIndex" 'EnableFindMyFiles'
    "Enhanced indexing (whole PC, EnableFindMyFiles): $(if ($null -eq $enh) { '(classic)' } else { $enh })"
    if ($enh -eq 1) { Add-Flag "Search is in Enhanced mode (indexes the whole PC). Heavy on CPU/disk; Classic is usually enough." }
    $dataDir = Get-RegValue $wsKey 'DataDirectory'
    if ($dataDir) {
        $dataDir = [Environment]::ExpandEnvironmentVariables($dataDir)
        Sub "Index files in $dataDir"
        OrNone (Get-ChildItem -LiteralPath (Join-Path $dataDir 'Applications\Windows') -File -ErrorAction SilentlyContinue | Where-Object { $_.Length -gt 10MB -or $_.Name -match '^Windows\.(edb|db)' } | Select-Object Name, @{n = 'MB'; e = { [math]::Round($_.Length / 1MB) }}, LastWriteTime | Format-Table -AutoSize)
        $db = Get-ChildItem -LiteralPath (Join-Path $dataDir 'Applications\Windows') -File -ErrorAction SilentlyContinue | Where-Object Name -match '^Windows\.(edb|db)$'
        if ($db -and $db.Length -gt 4GB) { Add-Flag "Search index database is $([math]::Round($db.Length / 1GB, 1)) GB. Very large; a rebuild with fewer locations helps." 'search' }
    }

    Sub "Catalog status (from the indexer itself)"
    $child = @'
$ErrorActionPreference = 'Stop'
Add-Type -TypeDefinition @"
using System; using System.Runtime.InteropServices;
namespace WSX {
 [ComImport, Guid("AB310581-AC80-11D1-8DF3-00C04FB6EF69"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
 public interface ISearchCatalogManager {
  [return: MarshalAs(UnmanagedType.LPWStr)] string get_Name();
  IntPtr GetParameter([MarshalAs(UnmanagedType.LPWStr)] string n);
  void SetParameter([MarshalAs(UnmanagedType.LPWStr)] string n, IntPtr v);
  void GetCatalogStatus(out int status, out int reason);
  void Reset(); void Reindex();
  void ReindexMatchingURLs([MarshalAs(UnmanagedType.LPWStr)] string p);
  void ReindexSearchRoot([MarshalAs(UnmanagedType.LPWStr)] string p);
  void put_ConnectTimeout(uint t); uint get_ConnectTimeout();
  void put_DataTimeout(uint t); uint get_DataTimeout();
  int NumberOfItems();
  void NumberOfItemsToIndex(out int inc, out int notif, out int high);
  [return: MarshalAs(UnmanagedType.LPWStr)] string URLBeingIndexed();
 }
 [ComImport, Guid("AB310581-AC80-11D1-8DF3-00C04FB6EF63"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
 public interface ISearchManager {
  [return: MarshalAs(UnmanagedType.LPWStr)] string GetIndexerVersionStr();
  void GetIndexerVersion(out uint major, out uint minor);
  IntPtr GetParameter([MarshalAs(UnmanagedType.LPWStr)] string n);
  void SetParameter([MarshalAs(UnmanagedType.LPWStr)] string n, IntPtr v);
  [return: MarshalAs(UnmanagedType.LPWStr)] string get_ProxyName();
  [return: MarshalAs(UnmanagedType.LPWStr)] string get_BypassList();
  void SetProxy(int a, int b, uint c, [MarshalAs(UnmanagedType.LPWStr)] string d, [MarshalAs(UnmanagedType.LPWStr)] string e);
  ISearchCatalogManager GetCatalog([MarshalAs(UnmanagedType.LPWStr)] string n);
 }
 [ComImport, Guid("7D096C5F-AC08-4F1F-BEB7-5C22C517CE39")] public class CSearchManager {}
}
"@
$m = [WSX.ISearchManager]([Activator]::CreateInstance([WSX.CSearchManager]))
"IndexerVersion=" + $m.GetIndexerVersionStr()
$c = $m.GetCatalog('SystemIndex')
$s = 0; $r = 0; $c.GetCatalogStatus([ref]$s, [ref]$r)
"Status=$s"; "PausedReason=$r"
"Items=" + $c.NumberOfItems()
$a = 0; $b = 0; $d = 0; $c.NumberOfItemsToIndex([ref]$a, [ref]$b, [ref]$d)
"ToIndex=$a"; "Notifications=$b"; "HighPriority=$d"
"Indexing=" + $c.URLBeingIndexed()
'@
    $enc = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($child))
    $out = @(& powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand $enc 2>&1 | ForEach-Object { "$_" })
    $statusNames = @('Idle', 'Paused', 'Recovering', 'Full crawl', 'Incremental crawl', 'Processing notifications', 'Shutting down')
    $reasonNames = @('none', 'high I/O', 'high CPU', 'high notification rate', 'low battery', 'low memory', 'low disk', 'delayed recovery', 'user active', 'external', 'upgrading')
    $kv = @{}
    foreach ($l in $out) { if ($l -match '^(\w+)=(.*)$') { $kv[$matches[1]] = $matches[2] } }
    if ($kv.Count -eq 0) { "(could not query: $(Short ($out -join ' ') 300))" }
    else {
        $st = [int]$kv['Status']; $rs = [int]$kv['PausedReason']
        "Indexer version : $($kv['IndexerVersion'])"
        "Status          : $st = $(if ($st -lt $statusNames.Count) { $statusNames[$st] } else { '?' })   paused reason: $rs = $(if ($rs -lt $reasonNames.Count) { $reasonNames[$rs] } else { '?' })"
        "Items in index  : $($kv['Items'])   waiting to index: $($kv['ToIndex'])   notifications: $($kv['Notifications'])   high priority: $($kv['HighPriority'])"
        "Indexing now    : $($kv['Indexing'])"
        if ($st -in 2, 3) { Add-Flag "Search index is $($statusNames[$st]) ($($kv['ToIndex']) items queued). Search gives partial results until it finishes." 'search' 'still building its index' }
        if ($st -eq 1) { Add-Flag "Search indexer is paused ($($reasonNames[$rs])). Results stay stale." 'search' 'indexing is paused' }
        if ([int]$kv['ToIndex'] -gt 50000) { Add-Flag "$($kv['ToIndex']) items are waiting to be indexed." 'search' }
        if ([int]$kv['Items'] -lt 5000) { Add-Flag "Search index holds only $($kv['Items']) items: it was reset recently or never finished." 'search' }
    }

    Sub "Web / cloud search settings (affects the Start search box)"
    Show-RegValues 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Search' @('BingSearchEnabled', 'CortanaConsent', 'SearchboxTaskbarMode')
    Show-RegValues 'HKCU:\Software\Microsoft\Windows\CurrentVersion\SearchSettings' @('IsDynamicSearchBoxEnabled', 'IsAADCloudSearchEnabled', 'IsMSACloudSearchEnabled', 'IsDeviceSearchHistoryEnabled')
    Show-RegValues 'HKCU:\Software\Policies\Microsoft\Windows\Explorer' @('DisableSearchBoxSuggestions')
    Show-RegValues 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search' @('DisableWebSearch', 'ConnectedSearchUseWeb', 'AllowCortana', 'AllowCloudSearch')
    $webOff = (Get-RegValue 'HKCU:\Software\Policies\Microsoft\Windows\Explorer' 'DisableSearchBoxSuggestions') -eq 1 -or (Get-RegValue 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\Windows Search' 'DisableWebSearch') -eq 1
    "Web results in Start search: $(if ($webOff) { 'disabled' } else { 'enabled (search waits on Bing; slow internet or proxy = spinning with no results)' })"

    Sub "Search / Start app packages"
    $pk = foreach ($n in 'Microsoft.Windows.Search', 'MicrosoftWindows.Client.CBS', 'MicrosoftWindows.Client.Core', 'Microsoft.Windows.StartMenuExperienceHost', 'Microsoft.Windows.ShellExperienceHost', 'Microsoft.Windows.Cortana', 'MicrosoftWindows.Client.WebExperience') {
        Get-AppxPackage -Name $n -ErrorAction SilentlyContinue | Select-Object Name, Version, Status, @{n = 'Installed'; e = { $_.InstallLocation -and (Test-Path -LiteralPath $_.InstallLocation) } }
    }
    OrNone ($pk | Format-Table -AutoSize)
    foreach ($p in $pk) { if ("$($p.Status)" -ne 'Ok') { Add-Flag "App package $($p.Name) status is '$($p.Status)' (Start/search UI package damaged)." 'desktop' } }

    Sub "Search events, last 7 days (Application log)"
    $ev = Get-Events @{ LogName = 'Application'; ProviderName = 'Microsoft-Windows-Search', 'Microsoft-Windows-Search-ProfileNotify', 'Microsoft-Windows-Search-Core'; StartTime = (Get-Date).AddDays(-7) } 20
    OrNone ($ev | Select-Object TimeCreated, Id, LevelDisplayName, @{n = 'Message'; e = { Short $_.Message 220 } } | Format-Table -AutoSize -Wrap)
    if ($ev | Where-Object { $_.Id -in 1006, 3083, 3084, 3105, 7042, 7040 -or $_.Message -match 'corrupt|reset|rebuil' }) { Add-Flag "Search log reports index corruption / reset / rebuild in the last 7 days." 'search' }
},

'STORAGE', {
    $pds = @(Get-PhysicalDisk)
    OrNone ($pds | Select-Object DeviceId, FriendlyName, MediaType, BusType, @{n = 'SizeGB'; e = { [math]::Round($_.Size / 1GB) }}, HealthStatus, OperationalStatus, FirmwareVersion | Format-Table -AutoSize)
    $sysDiskNo = (Get-Partition -DriveLetter $sysDrive -ErrorAction SilentlyContinue).DiskNumber
    $sysPd = $pds | Where-Object { "$($_.DeviceId)" -eq "$sysDiskNo" } | Select-Object -First 1
    "System drive $sysDrive`: is on disk $sysDiskNo = $($sysPd.FriendlyName) [$($sysPd.MediaType), $($sysPd.BusType)]"
    if ($sysPd -and $sysPd.MediaType -eq 'HDD') { Add-Flag "Windows runs from a mechanical hard disk (HDD). This alone causes slow windows and search; an SSD is the fix." 'disk' 'old-style hard disk, not an SSD' }
    if ($sysPd -and $sysPd.BusType -eq 'USB') { Add-Flag "Windows runs from a USB disk." 'disk' 'Windows runs from a USB disk' }
    foreach ($p in $pds) { if ("$($p.HealthStatus)" -ne 'Healthy') { Add-Flag "Disk '$($p.FriendlyName)' health is $($p.HealthStatus)." 'diskbad' } }
    Sub "Reliability counters (SMART)"
    $rel = $pds | Get-StorageReliabilityCounter -ErrorAction SilentlyContinue
    OrNone ($rel | Select-Object DeviceId, Temperature, TemperatureMax, Wear, PowerOnHours, ReadErrorsTotal, ReadErrorsUncorrected, WriteErrorsTotal, WriteErrorsUncorrected, ReadLatencyMax, WriteLatencyMax, FlushLatencyMax | Format-Table -AutoSize)
    foreach ($r in $rel) {
        if ($r.Wear -ge 80) { Add-Flag "SSD wear on disk $($r.DeviceId) is $($r.Wear) %." 'diskbad' "$($r.Wear) % worn" }
        if ($r.ReadErrorsUncorrected -gt 0 -or $r.WriteErrorsUncorrected -gt 0) { Add-Flag "Disk $($r.DeviceId) reports uncorrected read/write errors (failing drive)." 'diskbad' }
        if ($r.Temperature -ge 65) { Add-Flag "Disk $($r.DeviceId) is at $($r.Temperature) C." 'diskhot' "$($r.Temperature) C" }
    }
    Sub "Volumes"
    $vols = Get-Volume | Where-Object DriveLetter
    OrNone ($vols | Select-Object DriveLetter, FileSystemLabel, FileSystem, @{n = 'SizeGB'; e = { [math]::Round($_.Size / 1GB, 1) }}, @{n = 'FreeGB'; e = { [math]::Round($_.SizeRemaining / 1GB, 1) }}, @{n = 'FreePct'; e = { if ($_.Size) { [math]::Round($_.SizeRemaining / $_.Size * 100) } }}, HealthStatus, DriveType | Format-Table -AutoSize)
    $sv = $vols | Where-Object DriveLetter -eq $sysDrive
    if ($sv -and ($sv.SizeRemaining -lt 15GB -or ($sv.SizeRemaining / $sv.Size) -lt 0.10)) { Add-Flag "$sysDrive`: has only $([math]::Round($sv.SizeRemaining / 1GB, 1)) GB free. Windows needs 15-20 GB free to stay responsive." 'diskfull' "$([math]::Round($sv.SizeRemaining / 1GB, 1)) GB free" }
    "TRIM (DisableDeleteNotify, 0 = TRIM on): $((& fsutil behavior query DisableDeleteNotify 2>&1) -join ' | ')"
    Sub "Folder sizes"
    OrNone (@(
        Get-DirSize $env:TEMP
        Get-DirSize "$env:windir\Temp"
        Get-DirSize "$env:windir\SoftwareDistribution\Download"
        Get-DirSize "$env:ProgramData\Microsoft\Windows\WER"
        Get-DirSize "$env:LOCALAPPDATA\Microsoft\Windows\Explorer"
        Get-DirSize "$env:LOCALAPPDATA\Microsoft\Windows\INetCache"
    ) | Format-Table -AutoSize)
    Sub "Last WinSAT assessment (scores 1-9.9)"
    OrNone (Get-CimInstance Win32_WinSAT | Select-Object WinSATAssessmentState, CPUScore, MemoryScore, DiskScore, GraphicsScore, D3DScore, TimeTaken | Format-List)
    Sub "WinSAT disk test on $sysDrive`: (random 16 KB read, then sequential read)"
    foreach ($mode in '-ran -read', '-seq -read') {
        $o = @(& winsat.exe disk $mode.Split(' ') -drive $sysDrive 2>&1 | ForEach-Object { "$_" } | Where-Object { $_ -match 'Disk|Total Run Time|Error|battery|cannot|not supported|remote' })
        OrNone $o
        $m = $o | Where-Object { $_ -match 'Random 16\.0 Read\s+([\d.]+) MB/s' } | Select-Object -First 1
        if ($m -and $m -match '([\d.]+) MB/s') { $mbs = [double]$matches[1]; if ($mbs -lt 2) { Add-Flag "Random 16 KB read speed is $mbs MB/s (HDD-class). A healthy SSD does 20+ MB/s here." 'disk' } }
        $m = $o | Where-Object { $_ -match 'Sequential 64\.0 Read\s+([\d.]+) MB/s' } | Select-Object -First 1
        if ($m -and $m -match '([\d.]+) MB/s') { $mbs = [double]$matches[1]; if ($mbs -lt 150) { Add-Flag "Sequential read speed is $mbs MB/s (slow disk, bad cable or SATA mode)." 'disk' } }
    }
},

'GRAPHICS AND VISUAL SETTINGS', {
    $gpus = Get-CimInstance Win32_VideoController
    OrNone ($gpus | Select-Object Name, Status, DriverVersion, DriverDate, @{n = 'VRAM_MB'; e = { [math]::Round($_.AdapterRAM / 1MB) }}, CurrentHorizontalResolution, CurrentVerticalResolution, CurrentRefreshRate, VideoProcessor | Format-List)
    foreach ($g in $gpus) {
        if ($g.Name -match 'Basic Display|Basic Render') { Add-Flag "'$($g.Name)' is active: no real graphics driver installed. Everything on screen is drawn by the CPU." 'graphics' }
        if ("$($g.Status)" -ne 'OK') { Add-Flag "Graphics adapter '$($g.Name)' status is $($g.Status)." 'graphics' }
        if ($g.DriverDate -and $g.DriverDate -lt (Get-Date).AddYears(-4)) { "NOTE: driver for $($g.Name) dates from $($g.DriverDate.ToString('yyyy-MM-dd'))." }
    }
    $dwm = Get-ProcRows | Where-Object Name -eq 'dwm' | Sort-Object WS_MB -Descending | Select-Object -First 1
    if ($dwm) { "Desktop Window Manager: CPU $($dwm.'CPU%') %, $($dwm.WS_MB) MB, $($dwm.Handles) handles" }
    if ($dwm -and $dwm.WS_MB -ge 800) { Add-Flag "dwm.exe (Desktop Window Manager) uses $($dwm.WS_MB) MB: graphics driver memory leak, restart or update the driver." 'leak' 'graphics driver' }
    Sub "Settings"
    Show-RegValues 'HKLM:\SYSTEM\CurrentControlSet\Control\GraphicsDrivers' @('HwSchMode')
    Show-RegValues 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects' @('VisualFXSetting')
    Show-RegValues 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' @('EnableTransparency')
    Show-RegValues 'HKCU:\Control Panel\Desktop\WindowMetrics' @('MinAnimate')
    Show-RegValues 'HKCU:\Control Panel\Desktop' @('UserPreferencesMask', 'MenuShowDelay')
    "(VisualFXSetting: 0 = let Windows choose, 1 = best appearance, 2 = best performance, 3 = custom)"
    Sub "Explorer / Start preferences"
    Show-RegValues 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' @('LaunchTo', 'Start_TrackDocs', 'Start_IrisRecommendations', 'ShowRecent', 'ShowFrequent', 'ShowCloudFilesInQuickAccess', 'TaskbarDa', 'TaskbarMn', 'ShowCopilotButton')
    Show-RegValues 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer' @('ShowRecent', 'ShowFrequent', 'ShowCloudFilesInQuickAccess')
    "(LaunchTo: 1 = This PC, 2 = Home/Quick access. Home with cloud files on is a common slow-open cause.)"
},

'SECURITY SOFTWARE AND FILTERS', {
    $mp = Get-MpComputerStatus -ErrorAction SilentlyContinue
    if ($mp) { OrNone ($mp | Select-Object AMRunningMode, RealTimeProtectionEnabled, BehaviorMonitorEnabled, AntivirusSignatureAge, QuickScanAge, FullScanAge, QuickScanStartTime, QuickScanEndTime, FullScanStartTime, FullScanEndTime, IsTamperProtected | Format-List) }
    else { 'Defender status not available (another product may own real-time protection).' }
    Sub "Registered security products"
    $av = @(Get-CimInstance -Namespace root/SecurityCenter2 -ClassName AntiVirusProduct -ErrorAction SilentlyContinue)
    OrNone ($av | Select-Object displayName, @{n = 'state'; e = { '0x{0:X6}' -f $_.productState }}, timestamp, pathToSignedProductExe | Format-Table -AutoSize)
    $third = @($av | Where-Object { $_.displayName -notmatch 'Windows Defender|Microsoft Defender' })
    if ($third.Count -ge 1) { "Third-party antivirus: $(($third | ForEach-Object { $_.displayName }) -join ', ')" }
    # Defender in Passive or EDR Block mode leaves real-time scanning to the other product
    $defActive = $mp -and $mp.RealTimeProtectionEnabled -and ("$($mp.AMRunningMode)" -eq '' -or "$($mp.AMRunningMode)" -eq 'Normal')
    if ($third.Count -ge 2 -or ($third.Count -ge 1 -and $defActive)) {
        $names = @($third | ForEach-Object { $_.displayName }); if ($defActive) { $names = @('Microsoft Defender') + $names }
        Add-Flag "More than one real-time antivirus appears active ($($names -join ', ')). Two scanners double every file access." 'twoav' ($names -join ', ')
    }
    OrNone (Get-CimInstance -Namespace root/SecurityCenter2 -ClassName FirewallProduct -ErrorAction SilentlyContinue | Select-Object displayName | Format-Table -AutoSize)
    $msmp = Get-ProcRows | Where-Object Name -eq 'MsMpEng' | Select-Object -First 1
    if ($msmp -and $msmp.'CPU%' -ge 15) { Add-Flag "Defender (MsMpEng) was using $($msmp.'CPU%') % CPU: a scan is running or something keeps triggering scans." 'cpu' 'virus scan (Defender)' }
    Sub "Minifilter drivers (every file access passes through these; AV, backup, cloud sync)"
    OrNone (& fltmc.exe filters 2>&1)
    Sub "Virtualization-based security / Memory integrity"
    $dg = Get-CimInstance -ClassName Win32_DeviceGuard -Namespace root\Microsoft\Windows\DeviceGuard -ErrorAction SilentlyContinue
    if ($dg) {
        "VBS status: $($dg.VirtualizationBasedSecurityStatus) (2 = running)   services running: $($dg.SecurityServicesRunning -join ',') (1 = Credential Guard, 2 = HVCI/Memory integrity)"
        $gen = $null
        if ($cpu.Name -match 'i[3579]-(\d{3,5})') { $d = $matches[1]; $gen = [int]$(if ($d.Length -eq 5 -or ($d.Length -eq 4 -and $d[0] -eq '1')) { $d.Substring(0, 2) } elseif ($d.Length -eq 4) { $d.Substring(0, 1) } else { 1 }) }
        if ($dg.SecurityServicesRunning -contains 2 -and $gen -and $gen -lt 8) { Add-Flag "Memory integrity (HVCI) is on with a $gen`th-gen Intel CPU (no MBEC). Costs noticeable performance on this CPU." }
    } else { '(not available)' }
},

'STARTUP, TASKS, SERVICES', {
    $approved = @{}
    foreach ($root in 'HKCU', 'HKLM') {
        foreach ($sub in 'Run', 'Run32', 'StartupFolder') {
            $k = "${root}:\Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\$sub"
            $p = Get-ItemProperty -LiteralPath $k -ErrorAction SilentlyContinue
            if ($p) { foreach ($n in ($p.PSObject.Properties | Where-Object { $_.Name -notlike 'PS*' })) { $b = $n.Value; if ($b -is [byte[]] -and $b.Length -gt 0) { $approved[$n.Name] = $(if ($b[0] % 2 -eq 1) { 'disabled' } else { 'enabled' }) } } }
        }
    }
    $su = Get-CimInstance Win32_StartupCommand | ForEach-Object {
        $st = $approved[$_.Name]; if (-not $st) { $st = 'enabled' }
        $exe = $null; if ($_.Command -match '^"([^"]+)"' -or $_.Command -match '^(\S+\.exe)') { $exe = [Environment]::ExpandEnvironmentVariables($matches[1]) }
        [pscustomobject]@{ Name = $_.Name; State = $st; Location = $_.Location; Company = (Get-CompanyOf $exe); Command = (Short $_.Command 120) }
    }
    OrNone ($su | Sort-Object State, Name | Format-Table -AutoSize)
    $enabledCount = @($su | Where-Object State -eq 'enabled').Count
    "Enabled startup entries: $enabledCount"
    if ($enabledCount -ge 15) { Add-Flag "$enabledCount programs start with Windows. Each one costs memory and CPU at every logon." 'startup' "$enabledCount programs" }
    Sub "Non-Microsoft scheduled tasks that are enabled"
    $tasks = Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { $_.TaskPath -notlike '\Microsoft\*' -and $_.State -ne 'Disabled' }
    OrNone ($tasks | Select-Object TaskName, TaskPath, State, @{n = 'Triggers'; e = { ($_.Triggers | ForEach-Object { $_.CimClass.CimClassName -replace 'MSFT_Task|Trigger', '' }) -join ',' }}, @{n = 'Action'; e = { Short (($_.Actions | ForEach-Object { "$($_.Execute) $($_.Arguments)" }) -join '; ') 100 }} | Format-Table -AutoSize)
    Sub "Scheduled tasks running right now"
    OrNone (Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object State -eq 'Running' | Select-Object TaskName, TaskPath | Format-Table -AutoSize)
    Sub "Running services not from the Windows folder"
    $svcs = Get-CimInstance Win32_Service | Where-Object { $_.State -eq 'Running' -and $_.PathName -notmatch '\\Windows\\' }
    OrNone ($svcs | Select-Object Name, DisplayName, StartMode, ProcessId, @{n = 'Path'; e = { Short $_.PathName 90 }} | Sort-Object Name | Format-Table -AutoSize)
    "Running services total: $(@(Get-CimInstance Win32_Service | Where-Object State -eq 'Running').Count)   non-Windows: $(@($svcs).Count)"
    Sub "Key Windows services"
    OrNone (Get-CimInstance Win32_Service | Where-Object { $_.Name -in 'WSearch', 'SysMain', 'Themes', 'DiagTrack', 'wuauserv', 'DoSvc', 'BITS', 'WinDefend', 'Spooler', 'OneSyncSvc', 'ShellHWDetection', 'StorSvc', 'TrustedInstaller', 'cbdhsvc', 'UsoSvc', 'Schedule', 'FontCache', 'TabletInputService', 'TextInputManagementService', 'CDPSvc' -or $_.Name -like 'cbdhsvc_*' } | Select-Object Name, State, StartMode | Sort-Object Name | Format-Table -AutoSize)
},

'INSTALLED SOFTWARE', {
    $apps = Get-ItemProperty 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\Software\Wow6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*' -ErrorAction SilentlyContinue | Where-Object DisplayName | Sort-Object DisplayName -Unique
    "Installed programs: $(@($apps).Count)   Store apps (this user): $(@(Get-AppxPackage -ErrorAction SilentlyContinue).Count)"
    Sub "Programs known to run agents, scanners, overlays or 'optimizers'"
    $heavy = 'McAfee|Norton|Avast|AVG|Bitdefender|Kaspersky|ESET|Malwarebytes|Webroot|Trend Micro|Sophos|CrowdStrike|SentinelOne|Carbon Black|Cylance|Cortex|CCleaner|Advanced SystemCare|Driver Booster|IObit|Wallpaper Engine|Rainmeter|SupportAssist|HP Support|HP Wolf|Omen|Lenovo Vantage|Armoury|MSI Center|Dragon Center|iCUE|Razer|Logitech|LGHUB|Nahimic|Dropbox|OneDrive|Google Drive|iCloud|Teams|Zoom|Discord|Steam|Epic Games|Adobe|Creative Cloud|VMware|VirtualBox|Docker|Citrix|GlobalProtect|Cisco|FortiClient|Zscaler|Netskope|Tanium|Splashtop|TeamViewer|AnyDesk|Webex|Slack|Spotify|Bing Wallpaper|Booster|Optimizer|Cleaner|Toolbar|Updater|McAfee|WebAdvisor|Killer|Intel Driver|Dell Optimizer|Dell Digital|Waves|DTS|Dolby|Alienware|Acer|ASUS|Samsung Magician|Backup|Acronis|Carbonite|Norton 360|Avira|Comodo|360 Total|Baidu|Tencent|Kingsoft|WPS'
    OrNone ($apps | Where-Object { $_.DisplayName -match $heavy -or $_.Publisher -match $heavy } | Select-Object DisplayName, DisplayVersion, Publisher, InstallDate | Format-Table -AutoSize)
    Sub "Installed or updated in the last 30 days"
    $recent = $apps | Where-Object {
        $d = [datetime]::MinValue
        "$($_.InstallDate)" -match '^\d{8}$' -and [datetime]::TryParseExact("$($_.InstallDate)", 'yyyyMMdd', $null, 'None', [ref]$d) -and $d -gt (Get-Date).AddDays(-30)
    }
    OrNone ($recent | Select-Object DisplayName, DisplayVersion, Publisher, InstallDate | Format-Table -AutoSize)
},

'DRIVERS AND DEVICES', {
    Sub "Devices with problems"
    # 'Degraded' devices with no error code work normally; code 22 is disabled on purpose
    $bad = @(Get-ProblemDevices | Where-Object ConfigManagerErrorCode -ne 22)
    if ($bad) { OrNone ($bad | Select-Object Name, PNPClass, @{ n = 'Problem'; e = { $c = [int]$_.ConfigManagerErrorCode; "$c $($DevCodes[$c])" } } | Format-Table -AutoSize); foreach ($b in $bad) { Add-Flag "Device problem: $($b.Name) ($($b.PNPClass)) error code $($b.ConfigManagerErrorCode)." 'driver' "$($b.Name)" } }
    else { 'None.' }
    Sub "Display, storage, network, chipset drivers"
    $drv = Get-CimInstance Win32_PnPSignedDriver | Where-Object { $_.DeviceName -and $_.DeviceClass -in 'DISPLAY', 'NET', 'HDC', 'SCSIADAPTER', 'DISKDRIVE', 'MEDIA', 'BLUETOOTH', 'SYSTEM' }
    OrNone ($drv | Where-Object { $_.DeviceClass -ne 'SYSTEM' -or $_.DriverProviderName -notmatch 'Microsoft' } | Sort-Object DeviceClass, DeviceName | Select-Object DeviceClass, DeviceName, DriverVersion, DriverDate, DriverProviderName | Format-Table -AutoSize)
    Sub "Non-Microsoft kernel drivers running"
    $sd = Get-CimInstance Win32_SystemDriver | Where-Object { $_.State -eq 'Running' } | ForEach-Object {
        $path = $_.PathName -replace '^\\\?\?\\', '' -replace '^\\SystemRoot', $env:windir -replace '^System32', "$env:windir\System32"
        $co = Get-CompanyOf $path
        if ($co -and $co -notmatch 'Microsoft') { [pscustomobject]@{ Name = $_.Name; Company = $co; Path = (Short $path 80) } }
    }
    OrNone ($sd | Sort-Object Company, Name | Format-Table -AutoSize)
},

'WINDOWS UPDATE', {
    OrNone (Get-HotFix | Sort-Object InstalledOn -Descending | Select-Object HotFixID, Description, InstalledOn -First 10 | Format-Table -AutoSize)
    $pending = @()
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') { $pending += 'WindowsUpdate RebootRequired' }
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending') { $pending += 'CBS RebootPending' }
    if (Get-RegValue 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' 'PendingFileRenameOperations') { $pending += 'PendingFileRenameOperations' }
    "Pending reboot: $(if ($pending) { $pending -join ', ' } else { 'no' })"
    if ($pending) { Add-Flag "A reboot is pending ($($pending -join ', ')). Restart before judging anything else." 'restart' 'updates are waiting for it' }
    $pr = Get-ProcRows
    $serv = $pr | Where-Object { $_.Name -in 'TiWorker', 'TrustedInstaller', 'MoUsoCoreWorker', 'CompatTelRunner', 'wuauclt', 'UsoClient', 'MicrosoftEdgeUpdate', 'OneDriveSetup', 'DismHost' }
    if ($null -eq $pr) { '(process list not available)' }
    elseif ($serv) { OrNone ($serv | Select-Object Name, PID, 'CPU%', WS_MB | Format-Table -AutoSize); if ($serv | Where-Object { $_.'CPU%' -ge 5 }) { Add-Flag "Windows servicing/telemetry ($(($serv | ForEach-Object { $_.Name }) -join ', ')) is busy right now. Updates are installing in the background." 'update' } }
    else { 'No servicing processes running.' }
    Sub "Update services"
    OrNone (Get-CimInstance Win32_Service | Where-Object { $_.Name -in 'wuauserv', 'UsoSvc', 'DoSvc', 'BITS', 'TrustedInstaller', 'WaaSMedicSvc' } | Select-Object Name, State, StartMode | Format-Table -AutoSize)
    Sub "Component store (DISM CheckHealth)"
    OrNone (@(& dism.exe /Online /Cleanup-Image /CheckHealth 2>&1 | ForEach-Object { "$_" } | Where-Object { $_ -match '\S' -and $_ -notmatch '^\[=' }))
},

'NETWORK', {
    OrNone (Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object Status -eq 'Up' | Select-Object Name, InterfaceDescription, LinkSpeed, MediaType, DriverVersion | Format-Table -AutoSize)
    OrNone (@(& netsh.exe wlan show interfaces 2>&1 | ForEach-Object { "$_" } | Where-Object { $_ -match '^\s*(State|Radio type|Band|Channel|Receive rate|Transmit rate|Signal)\s*:' }))
    Sub "Proxy"
    Show-RegValues 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' @('ProxyEnable', 'ProxyServer', 'AutoConfigURL')
    OrNone (@(& netsh.exe winhttp show proxy 2>&1 | ForEach-Object { "$_" } | Where-Object { $_ -match '\S' }))
    if ((Get-RegValue 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' 'ProxyEnable') -eq 1 -or (Get-RegValue 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' 'AutoConfigURL')) { Add-Flag "A proxy / PAC script is configured. If it is unreachable, Start search and Store apps hang waiting for it." }
    Sub "Latency"
    $ms = Measure-Ms { Resolve-DnsName www.bing.com -ErrorAction Stop -DnsOnly }
    "DNS lookup www.bing.com: $ms ms"
    if ($ms -ge 1000) { Add-Flag "DNS lookup took $ms ms. Slow DNS makes web-enabled search spin." 'network' }
    foreach ($h in 'www.bing.com', 'www.microsoft.com') {
        $sw = [Diagnostics.Stopwatch]::StartNew(); $ok = $false
        try { $c = New-Object Net.Sockets.TcpClient; $ar = $c.BeginConnect($h, 443, $null, $null); $ok = $ar.AsyncWaitHandle.WaitOne(5000) -and $c.Connected; $c.Close() } catch {}
        "TCP connect $h`:443: $(if ($ok) { "$([math]::Round($sw.Elapsed.TotalMilliseconds)) ms" } else { 'FAILED / timeout' })"
        if (-not $ok -and $h -eq 'www.bing.com') { Add-Flag "Cannot reach www.bing.com. With web results enabled, Start search waits on it." 'network' }
    }
    $gw = (Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | Sort-Object RouteMetric | Select-Object -First 1).NextHop
    if ($gw) { $r = Test-Connection $gw -Count 3 -ErrorAction SilentlyContinue; "Ping gateway x3: $(if ($r) { ($r | ForEach-Object { $_.ResponseTime }) -join ' / ' } else { 'no reply' }) ms" }
    Sub "Mapped network drives (as seen by this elevated session)"
    $maps = @(Get-SmbMapping -ErrorAction SilentlyContinue)
    OrNone ($maps | Select-Object LocalPath, RemotePath, Status | Format-Table -AutoSize)
    OrNone (Get-CimInstance Win32_NetworkConnection -ErrorAction SilentlyContinue | Select-Object LocalName, RemoteName, Status, ConnectionState | Format-Table -AutoSize)
    foreach ($m in $maps) { if ("$($m.Status)" -ne 'OK') { Add-Flag "Mapped drive $($m.LocalPath) -> $($m.RemotePath) is $($m.Status). Explorer stalls on unreachable network drives." 'network' "drive $($m.LocalPath) cannot be reached" } }
    $pr = Get-ProcRows
    $od = $pr | Where-Object Name -eq 'OneDrive' | Select-Object -First 1
    "OneDrive running: $(if ($od) { "yes (CPU $($od.'CPU%') %, $($od.WS_MB) MB)" } elseif ($null -eq $pr) { '(process list not available)' } else { 'no' })"
},

'SHELL EXTENSIONS', {
    $roots = @(
        'HKLM:\SOFTWARE\Classes\*\shellex\ContextMenuHandlers', 'HKLM:\SOFTWARE\Classes\Directory\shellex\ContextMenuHandlers',
        'HKLM:\SOFTWARE\Classes\Directory\Background\shellex\ContextMenuHandlers', 'HKLM:\SOFTWARE\Classes\AllFilesystemObjects\shellex\ContextMenuHandlers',
        'HKLM:\SOFTWARE\Classes\Folder\shellex\ContextMenuHandlers', 'HKLM:\SOFTWARE\Classes\Drive\shellex\ContextMenuHandlers',
        'HKLM:\SOFTWARE\Classes\*\shellex\PropertySheetHandlers', 'HKLM:\SOFTWARE\Classes\Folder\shellex\ColumnHandlers',
        'HKLM:\SOFTWARE\Classes\*\shellex\DragDropHandlers', 'HKLM:\SOFTWARE\Classes\Directory\shellex\DragDropHandlers',
        'HKLM:\SOFTWARE\Classes\Directory\shellex\CopyHookHandlers',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\ShellIconOverlayIdentifiers',
        'HKCU:\SOFTWARE\Classes\*\shellex\ContextMenuHandlers', 'HKCU:\SOFTWARE\Classes\Directory\shellex\ContextMenuHandlers',
        'HKCU:\SOFTWARE\Classes\Directory\Background\shellex\ContextMenuHandlers'
    )
    $rows = foreach ($r in $roots) {
        foreach ($k in (Get-ChildItem -LiteralPath $r -ErrorAction SilentlyContinue)) {
            $clsid = (Get-ItemProperty -LiteralPath $k.PSPath -ErrorAction SilentlyContinue).'(default)'
            if (-not $clsid -or $clsid -notmatch '^\{') { $clsid = $k.PSChildName }
            if ($clsid -notmatch '^\{[0-9A-Fa-f-]+\}$') { continue }
            $dll = $null
            foreach ($c in "HKLM:\SOFTWARE\Classes\CLSID\$clsid\InprocServer32", "HKCU:\SOFTWARE\Classes\CLSID\$clsid\InprocServer32", "HKLM:\SOFTWARE\Classes\Wow6432Node\CLSID\$clsid\InprocServer32") {
                $d = (Get-ItemProperty -LiteralPath $c -ErrorAction SilentlyContinue).'(default)'
                if ($d) { $dll = [Environment]::ExpandEnvironmentVariables($d); break }
            }
            $co = Get-CompanyOf $dll
            [pscustomobject]@{ Type = ($r -replace '^HK(LM|CU):\\SOFTWARE\\(Classes\\)?', '' -replace '\\shellex', ''); Name = $k.PSChildName; Company = $(if ($co) { $co } elseif ($dll) { '?' } else { '(not registered)' }); Dll = (Short $dll 90) }
        }
    }
    $nonMs = @($rows | Where-Object { $_.Company -notmatch 'Microsoft' })
    "Total handlers: $(@($rows).Count)   non-Microsoft: $($nonMs.Count)"
    Sub "Non-Microsoft handlers (each runs inside Explorer when a window, menu or icon is drawn)"
    OrNone ($nonMs | Sort-Object Company, Type | Format-Table -AutoSize)
    if ($nonMs.Count -ge 12) { Add-Flag "$($nonMs.Count) non-Microsoft shell extensions are loaded into Explorer. Known slow-window cause; disable with ShellExView." 'desktop' }
    $overlays = @($rows | Where-Object Type -like '*ShellIconOverlayIdentifiers*')
    if ($overlays.Count -gt 15) { Add-Flag "$($overlays.Count) icon overlay handlers registered (Windows uses only 15; cloud sync apps fight over them)." }
},

'EVENT LOGS', {
    Sub "Errors in System + Application, last 3 days: count by source"
    $errs = @(Get-Events @{ LogName = 'System', 'Application'; Level = 1, 2; StartTime = (Get-Date).AddDays(-3) } 600)
    OrNone ($errs | Group-Object ProviderName, Id | Sort-Object Count -Descending | Select-Object -First 20 Count, Name | Format-Table -AutoSize)
    Sub "Newest 25 errors"
    OrNone ($errs | Select-Object -First 25 TimeCreated, LogName, ProviderName, Id, @{n = 'Message'; e = { Short $_.Message 260 } } | Format-Table -AutoSize -Wrap)

    Sub "Application hangs (1002) and crashes (1000), last 14 days"
    $hangs = @(Get-Events @{ LogName = 'Application'; ProviderName = 'Application Hang', 'Application Error'; StartTime = (Get-Date).AddDays(-14) } 200)
    OrNone ($hangs | ForEach-Object { [pscustomobject]@{ Kind = $(if ($_.Id -eq 1002) { 'hang' } else { 'crash' }); App = "$($_.Properties[0].Value)"; Module = $(if ($_.Id -eq 1000) { "$($_.Properties[3].Value)" } else { '' }) } } | Group-Object Kind, App, Module | Sort-Object Count -Descending | Select-Object -First 20 Count, Name | Format-Table -AutoSize)
    OrNone ($hangs | Select-Object -First 10 TimeCreated, Id, @{n = 'Message'; e = { Short $_.Message 200 } } | Format-Table -AutoSize -Wrap)
    $shellHang = $hangs | Where-Object { "$($_.Properties[0].Value)" -match '^(explorer|SearchHost|SearchApp|StartMenuExperienceHost|ShellExperienceHost|dwm)\.exe' }
    if ($shellHang) { Add-Flag "$(@($shellHang).Count) hang/crash events for the shell ($(($shellHang | ForEach-Object { "$($_.Properties[0].Value)" } | Sort-Object -Unique) -join ', ')) in 14 days." 'desktop' "it crashed $(@($shellHang).Count) times in 14 days" }

    Sub "Disk / storage warnings and errors, last 30 days (7, 11, 51, 55, 98, 129, 153, 157 = bad sectors, resets, NTFS damage)"
    # The same IDs are used by unrelated providers (filter manager, hypervisor, CPU power), so keep storage ones only
    $disk = @(Get-Events @{ LogName = 'System'; Id = 7, 11, 51, 55, 98, 129, 140, 153, 157; Level = 1, 2, 3; StartTime = (Get-Date).AddDays(-30) } 200 |
        Where-Object { $_.ProviderName -match '^(disk|Ntfs|Microsoft-Windows-Ntfs|volmgr|partmgr|Microsoft-Windows-StorPort)$|^(stor|iaStor)|nvme' })
    OrNone ($disk | Select-Object -First 40 TimeCreated, Id, ProviderName, @{n = 'Message'; e = { Short $_.Message 200 } } | Format-Table -AutoSize -Wrap)
    if ($disk) { Add-Flag "$($disk.Count) storage warning/error events in 30 days (IDs $(($disk | ForEach-Object Id | Sort-Object -Unique) -join ',')). The disk or its cable/driver is faulty." 'diskbad' }

    Sub "Hardware errors (WHEA warnings and errors), last 30 days"
    $whea = @(Get-Events @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-WHEA-Logger'; Level = 1, 2, 3; StartTime = (Get-Date).AddDays(-30) } 20)
    OrNone ($whea | Select-Object TimeCreated, Id, LevelDisplayName, @{n = 'Message'; e = { Short $_.Message 200 } } | Format-Table -AutoSize -Wrap)
    if ($whea) { Add-Flag "$($whea.Count) WHEA hardware error events in 30 days (CPU, memory, PCIe or firmware fault)." }

    Sub "Unexpected shutdowns / crashes (41, 6008, 1001), last 30 days"
    $crash = @(Get-Events @{ LogName = 'System'; Id = 41, 6008, 1001; StartTime = (Get-Date).AddDays(-30) } 20)
    OrNone ($crash | Select-Object TimeCreated, Id, ProviderName, @{n = 'Message'; e = { Short $_.Message 160 } } | Format-Table -AutoSize -Wrap)
    # Events 41 and 6008 are logged in pairs for one incident
    $n = [math]::Max(@($crash | Where-Object Id -eq 41).Count, @($crash | Where-Object Id -eq 6008).Count)
    if ($n) { Add-Flag "$n unexpected shutdowns / blue screens in 30 days." }

    Sub "Diagnostics-Performance, last 14 days (1xx boot, 2xx shutdown, 3xx standby, 4xx desktop responsiveness, 5xx Explorer)"
    $perf = @(Get-Events @{ LogName = 'Microsoft-Windows-Diagnostics-Performance/Operational'; StartTime = (Get-Date).AddDays(-14) } 300)
    OrNone ($perf | Group-Object Id | Sort-Object Count -Descending | Select-Object Count, Name | Format-Table -AutoSize)
    OrNone ($perf | Where-Object { $_.Id -ge 100 -and $_.Id -lt 200 } | Select-Object -First 5 TimeCreated, Id, @{n = 'Boot'; e = { Short $_.Message 200 } } | Format-Table -AutoSize -Wrap)
    OrNone ($perf | Where-Object { $_.Id -ge 400 } | Select-Object -First 20 TimeCreated, Id, LevelDisplayName, @{n = 'Message'; e = { Short $_.Message 220 } } | Format-Table -AutoSize -Wrap)
    $boot = $perf | Where-Object Id -eq 100 | Select-Object -First 1
    if ($boot -and $boot.Message -match 'Boot Duration\s*:\s*(\d+)ms') { $bs = [int]$matches[1] / 1000; "Last measured boot: $bs s"; if ($bs -ge 120) { Add-Flag "Last boot took $bs s (events 101-110 below name the slow drivers/services/apps)." 'boot' "$([math]::Round($bs)) s last time" } }
    $slow = $perf | Where-Object { $_.Id -in 101..110 } | Select-Object -First 15
    OrNone ($slow | Select-Object TimeCreated, Id, @{n = 'Message'; e = { Short $_.Message 200 } } | Format-Table -AutoSize -Wrap)
    if (@($perf | Where-Object { $_.Id -ge 500 -and $_.Id -lt 600 }).Count -ge 3) { Add-Flag "Windows logged $(@($perf | Where-Object { $_.Id -ge 500 -and $_.Id -lt 600 }).Count) Explorer responsiveness-degradation events in 14 days." 'desktop' }

    Sub "Store app deployment errors, last 7 days"
    OrNone (Get-Events @{ LogName = 'Microsoft-Windows-AppXDeploymentServer/Operational'; Level = 1, 2; StartTime = (Get-Date).AddDays(-7) } 10 | Select-Object TimeCreated, Id, @{n = 'Message'; e = { Short $_.Message 200 } } | Format-Table -AutoSize -Wrap)
    Sub "Shell-Core / TWinUI errors, last 7 days"
    OrNone (Get-Events @{ LogName = 'Microsoft-Windows-Shell-Core/Operational', 'Microsoft-Windows-TWinUI/Operational'; Level = 1, 2; StartTime = (Get-Date).AddDays(-7) } 15 | Select-Object TimeCreated, LogName, Id, @{n = 'Message'; e = { Short $_.Message 200 } } | Format-Table -AutoSize -Wrap)
},

'RELIABILITY AND CRASH DUMPS', {
    $stab = Get-CimInstance Win32_ReliabilityStabilityMetrics -ErrorAction SilentlyContinue | Sort-Object TimeGenerated -Descending | Select-Object -First 1
    if ($stab) { "Reliability index (1-10, Reliability Monitor): $($stab.SystemStabilityIndex) at $($stab.TimeGenerated)" }
    Sub "Reliability records, last 14 days"
    $rr = Get-CimInstance Win32_ReliabilityRecords -ErrorAction SilentlyContinue | Where-Object { $_.TimeGenerated -gt (Get-Date).AddDays(-14) }
    OrNone ($rr | Group-Object SourceName, ProductName | Sort-Object Count -Descending | Select-Object -First 15 Count, Name | Format-Table -AutoSize)
    OrNone ($rr | Sort-Object TimeGenerated -Descending | Select-Object -First 25 TimeGenerated, SourceName, EventIdentifier, ProductName, @{n = 'Message'; e = { Short $_.Message 150 } } | Format-Table -AutoSize -Wrap)
    Sub "Crash dumps"
    $md = @(Get-ChildItem -LiteralPath "$env:windir\Minidump" -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
    "Minidumps (blue screens): $($md.Count)$(if ($md) { ", newest $($md[0].LastWriteTime)" })"
    $lk = @(Get-ChildItem -LiteralPath "$env:windir\LiveKernelReports" -Recurse -File -ErrorAction SilentlyContinue | Where-Object LastWriteTime -gt (Get-Date).AddDays(-30))
    "Live kernel reports (driver hangs, GPU timeouts), last 30 days: $($lk.Count)"
    if ($lk) { OrNone ($lk | Select-Object -First 10 Name, LastWriteTime, @{n = 'MB'; e = { [math]::Round($_.Length / 1MB) }} | Format-Table -AutoSize); Add-Flag "$($lk.Count) live kernel reports in 30 days (a driver stopped responding; folder names say which: WATCHDOG, USB, PCI, NDIS...)." 'driver' }
    $wer = @(Get-ChildItem -LiteralPath "$env:ProgramData\Microsoft\Windows\WER\ReportQueue", "$env:ProgramData\Microsoft\Windows\WER\ReportArchive", "$env:LOCALAPPDATA\Microsoft\Windows\WER\ReportQueue", "$env:LOCALAPPDATA\Microsoft\Windows\WER\ReportArchive" -Directory -ErrorAction SilentlyContinue | Where-Object LastWriteTime -gt (Get-Date).AddDays(-14))
    "Error reports (WER), last 14 days: $($wer.Count)"
    OrNone ($wer | Group-Object { ($_.Name -split '_')[0, 1] -join '_' } | Sort-Object Count -Descending | Select-Object -First 15 Count, Name | Format-Table -AutoSize)
    Sub "Logged-on sessions"
    OrNone (@(& quser.exe 2>&1 | ForEach-Object { "$_" }))
}
)

# Screen result per finding key (Add-Flag <text> <key> <detail>): Rank 1 = lagging now, 2 = slows everyday use.
# Flags without a key are notes: counted on screen, listed in the report only
$LagAdvice = @{
    restart  = @{ Rank = 1; Say = 'Windows has not had a real restart'; Do = 'Restart now (Start > Power > Restart, not Shut down)' }
    memory   = @{ Rank = 1; Say = 'Memory is full, so Windows keeps moving things to disk'; Do = 'Close unneeded apps and browser tabs, then Restart' }
    leak     = @{ Rank = 1; Say = 'A system component is hoarding memory (a leak)'; Do = 'Restart (not Shut down). If it returns, show IT the report.' }
    cpu      = @{ Rank = 1; Say = 'A program keeps the processor busy'; Do = 'Close it, or wait if it is an update or a virus scan' }
    slowcpu  = @{ Rank = 1; Say = 'The processor is running slowed down (heat or power saving)'; Do = 'Plug in the charger, let it cool, keep the air vents clear' }
    disk     = @{ Rank = 1; Say = 'The disk is slow or busy'; Do = 'If it stays after a Restart, the disk needs replacing (with an SSD)' }
    diskbad  = @{ Rank = 1; Say = 'The disk reports faults'; Do = 'Back up all files now, then have the disk replaced' }
    diskfull = @{ Rank = 1; Say = 'The disk is almost full'; Do = "Free up space (the 'cleanup' script helps)" }
    frozen   = @{ Rank = 1; Say = 'A program is frozen'; Do = 'Close it (Task Manager > End task)' }
    graphics = @{ Rank = 1; Say = 'The graphics driver is missing or faulty'; Do = 'Install the graphics driver from the PC maker' }
    update   = @{ Rank = 1; Say = 'Windows is installing updates in the background'; Do = 'Let it finish, then Restart' }
    lowram   = @{ Rank = 2; Say = 'This PC has little memory'; Do = 'Keep fewer apps open, or add memory' }
    security = @{ Rank = 2; Say = 'Security software slows every program start and file open'; Do = 'On a work PC this is normal (ask IT). On a personal PC, keep one antivirus and remove the rest.' }
    twoav    = @{ Rank = 2; Say = 'Two antivirus programs run at once'; Do = 'Keep one antivirus: uninstall the extra one, or ask IT on a work PC' }
    startup  = @{ Rank = 2; Say = 'Many programs start with Windows'; Do = 'Turn off the unneeded ones: Task Manager > Startup apps' }
    boot     = @{ Rank = 2; Say = 'Starting Windows takes long'; Do = 'Turn off unneeded startup apps: Task Manager > Startup apps' }
    search   = @{ Rank = 2; Say = 'Windows search is not working properly'; Do = 'Restart. If it stays, rebuild the index: Settings > Search > Searching Windows.' }
    desktop  = @{ Rank = 2; Say = 'The desktop (Explorer, Start menu) is struggling'; Do = 'Restart. If it stays, show the report to whoever supports this PC.' }
    network  = @{ Rank = 2; Say = 'Slow network lookups make search and file windows wait'; Do = 'Check Wi-Fi or VPN; disconnect unused network drives' }
    driver   = @{ Rank = 2; Say = 'A hardware driver is misbehaving'; Do = 'Install driver and BIOS updates from the PC maker' }
    diskhot  = @{ Rank = 2; Say = 'The disk is running hot'; Do = 'Make sure the vents are clear and the laptop is on a hard surface' }
}

function Get-LagReport {
    $name = Get-LaptopModelName
    $os = Get-CimInstance Win32_OperatingSystem
    $cs = Get-CimInstance Win32_ComputerSystem
    $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
    $vars = @{
        ModelName = $name; os = $os; cs = $cs; cpu = $cpu; cores = [int]$env:NUMBER_OF_PROCESSORS
        sysDrive = $env:SystemDrive.Substring(0, 1); isWin11 = [int]$os.BuildNumber -ge 22000
    }
    $path = Get-FreeFile (Join-Path $OutDir "Diag Lag $(ConvertTo-OneWord $name) $Stamp.txt")
    Say ''
    Say '  Checking: 3-5 minutes, opens a few windows. Leave the PC alone.' 'Gray'
    Write-Host ''
    Write-Report $path 'LAG' "Computer: $env:COMPUTERNAME" '' '' $vars $LagSections 240 -Quiet
    Show-ReportResult $path $LagAdvice '1 thing slows this PC' '{0} things slow this PC' @(
        'Nothing found that slows this PC right now', 'Run it again while the PC is lagging')
    Say '  Holds computer and user names, IP addresses, network paths; no serials' 'Gray'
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

Set-WindowRight
Clear-Host
$last = '1'
while ($true) {
    $short = if (Test-Shortcut) { 'on' } else { 'off' }
    Write-Banner 'Lag Check'
    Write-Option '1' 'Lag check (3-5 min)'
    Write-Option '2' "Shortcut|[$short]  lagcheck"
    $choice = Read-Menu $last
    if ($choice -eq '0') { return }
    $last = $choice
    Clear-Host
    if ($choice -eq '1') {
        Write-Banner 'Lag Check > Lag check'
        $OutDir = Select-OutputFolder
        if ($OutDir) { break }
        Clear-Host
        continue
    }
    Write-Banner 'Lag Check > Shortcut'
    Switch-Shortcut
    if ((Read-Footer -Stay) -eq '0') { return }
    Clear-Host
}
Get-LagReport

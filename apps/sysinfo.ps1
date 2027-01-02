# irm "https://github.com/therepos/windows/raw/main/apps/sysinfo.ps1?$(Get-Random)" | iex
# Purpose: Write a health report of a Windows laptop or Android phone, or list its monitoring agents
# =============================================================================
# Usage:
#   1 = This Windows laptop
#   2 = Android phone (USB cable needed)
#   3 = Both
#   4 = Agents (monitoring software)
#   5 = Shortcut on or off (runs a local copy in %LOCALAPPDATA%\sysinfo)
#   0 = Exit
#
# Output:
#   Data System|Phone <model>, Scan Agents <pc> yyyyMMdd-HHmm.txt (folder asked, default Downloads)
#
# Note:
#   1 and 3 need admin (asks once)
# =============================================================================

$ScriptUrl = 'https://github.com/therepos/windows/raw/main/apps/sysinfo.ps1'
$Version   = '2027.01.03.3'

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
# Options 1 and 3 elevate when picked; the choice goes to the admin window in a marker in ProgramData,
# which an admin window of another account can read too
$MarkerFile = Join-Path $env:ProgramData 'sysinfo\run-choice.flag'

$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference    = 'SilentlyContinue'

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

# Android helpers for the section runspace
$RsInit += "`n" + @'
# --- Android (adb) ---
$BatHealth = @{ '1' = 'unknown'; '2' = 'good'; '3' = 'overheat'; '4' = 'dead'; '5' = 'over voltage'; '6' = 'failure'; '7' = 'cold' }
$BatStatus = @{ '1' = 'unknown'; '2' = 'charging'; '3' = 'discharging'; '4' = 'not charging'; '5' = 'full' }
function A { & $Adb -s $Serial @args 2>$null | ForEach-Object { "$_".TrimEnd() } }
function Get-Props {
    if (-not $global:Props) {
        $h = @{}
        foreach ($l in (A shell getprop)) { if ($l -match '^\[(.+?)\]: \[(.*)\]$') { $h[$matches[1]] = $matches[2] } }
        $global:Props = $h
    }
    $global:Props
}
function Get-PhoneBattery {
    $h = @{}
    foreach ($l in (A shell dumpsys battery)) { if ($l -match '^\s+([^:]+):\s*(.*)$') { $h[$matches[1].Trim()] = $matches[2].Trim() } }
    $h
}
# Cycle count and capacity, where the phone exposes them without root
function Get-PhoneCapacity {
    $r = @{}
    foreach ($n in 'cycle_count', 'charge_full', 'charge_full_design') {
        $x = "$(A shell cat "/sys/class/power_supply/battery/$n")".Trim()
        if ($x -match '^\d+$') { $r[$n] = [double]$x }
    }
    if ($r['charge_full'] -and $r['charge_full_design']) { $r['pct'] = [math]::Round($r['charge_full'] / $r['charge_full_design'] * 100) }
    $r
}
function Get-DataUse {
    $f = -split (@(A shell df -k /data) | Select-Object -Last 1)
    if ($f.Count -ge 4 -and $f[1] -match '^\d+$' -and [double]$f[1] -gt 0) {
        [pscustomobject]@{ TotalGB = [math]::Round([double]$f[1] / 1MB, 1); UsedGB = [math]::Round([double]$f[2] / 1MB, 1); Pct = [math]::Round([double]$f[2] / [double]$f[1] * 100) }
    }
}
function Get-Crashes { @(A logcat -d -b crash) }
function Get-CrashApps($lines) { foreach ($l in $lines) { if ($l -match 'Process: ([\w.:]+)' -or $l -match '>>> (\S+) <<<') { $matches[1] } } }
'@

# =====================================================================
#  OPTION 1 - WINDOWS LAPTOP
# =====================================================================
$LaptopSections = @(
'SYSTEM MAP', $SystemMapSection,
'HEALTH SUMMARY', {
    $os = Get-CimInstance Win32_OperatingSystem
    $cs = Get-CimInstance Win32_ComputerSystem
    $bios = Get-CimInstance Win32_BIOS
    $nt = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $up = (Get-Date) - $os.LastBootUpTime
    $last = Get-LastUpdate
    '---- At a glance ----'
    Row 'Windows:' "$($os.Caption) $($nt.DisplayVersion) build $($os.BuildNumber).$($nt.UBR)"
    Row 'Model:' "$($cs.Manufacturer) $ModelName"
    Row 'BIOS:' ('{0} ({1:yyyy-MM-dd})' -f $bios.SMBIOSBIOSVersion, $bios.ReleaseDate)
    Row 'Uptime:' ('{0}d {1}h (since {2:yyyy-MM-dd HH:mm})' -f $up.Days, $up.Hours, $os.LastBootUpTime)
    Row 'Memory free/total:' ('{0:n1}G/{1:n1}G' -f ($os.FreePhysicalMemory / 1MB), ($os.TotalVisibleMemorySize / 1MB))
    Row 'Last update:' $(if ($last) { '{0} on {1:yyyy-MM-dd}' -f $last.HotFixID, $last.InstalledOn } else { '(unknown)' })

    # Code 22 is a device disabled on purpose
    $bad = @(Get-ProblemDevices | Where-Object ConfigManagerErrorCode -ne 22)
    if ($bad.Count) { Add-Flag "$($bad.Count) device(s) with a driver problem - see DEVICES" 'driver' "$(($bad | Select-Object -First 2 | ForEach-Object { $_.Name }) -join ', ')" }
    foreach ($v in Get-FixedVolumes) {
        $p = [math]::Round(($v.Size - $v.SizeRemaining) / $v.Size * 100)
        $free = [math]::Round($v.SizeRemaining / 1GB, 1)
        if ($v.SizeRemaining -lt 15GB -or ($v.SizeRemaining / $v.Size) -lt 0.10) { Add-Flag "Drive $($v.DriveLetter): at $p%, $free GB free - see DISKS" 'diskfull' "$($v.DriveLetter): has $free GB free" }
    }
    foreach ($d in @(Get-PhysicalDisk)) {
        if ($d.HealthStatus -and "$($d.HealthStatus)" -ne 'Healthy') { Add-Flag "Disk $($d.FriendlyName): $($d.HealthStatus) - see DISKS" 'diskbad' }
        $r = $d | Get-StorageReliabilityCounter
        if ($r.Wear -ge 80) { Add-Flag "Disk $($d.FriendlyName): $($r.Wear)% worn - see DISKS" 'diskbad' "$($r.Wear) % worn" }
        if ($r.ReadErrorsUncorrected -gt 0) { Add-Flag "Disk $($d.FriendlyName): $($r.ReadErrorsUncorrected) uncorrected read errors - see DISKS" 'diskbad' 'read errors' }
    }
    foreach ($b in @(Get-Battery)) {
        if ($b.HealthPct -and $b.HealthPct -lt 80) { Add-Flag "Battery at $($b.HealthPct)% of design capacity ($($b.Cycles) cycles) - see BATTERY & POWER" 'battery' "$($b.HealthPct) % of its capacity when new" }
    }
    $pend = Get-PendingReboot
    if ($pend) { Add-Flag "Restart pending ($pend)" 'restart' }
    if ($last -and $last.InstalledOn -lt (Get-Date).AddDays(-60)) { Add-Flag "No update installed for $(((Get-Date) - $last.InstalledOn).Days) days - see UPDATES" 'updates' "$(((Get-Date) - $last.InstalledOn).Days) days since the last one" }
    if ((Get-SecureBoot) -eq 'off') { Add-Flag 'Secure Boot off - see SECURITY' 'protect' 'Secure Boot' }
    $tpm = Get-Tpm
    if ($tpm -and -not $tpm.TpmReady) { Add-Flag $(if ($tpm.TpmPresent) { 'TPM present but not ready - see SECURITY' } else { 'No TPM found - see SECURITY' }) 'protect' 'security chip (TPM)' }
    $bl = Get-BitLockerVolume -MountPoint $env:SystemDrive
    if ($bl -and "$($bl.ProtectionStatus)" -ne 'On') { Add-Flag "BitLocker protection off on $env:SystemDrive - see SECURITY" 'protect' 'disk encryption (BitLocker)' }
    $mp = Get-MpComputerStatus
    if ($mp -and $mp.AMRunningMode -eq 'Normal') {
        if (-not $mp.RealTimeProtectionEnabled) { Add-Flag 'Defender real-time protection off - see SECURITY' 'antivirus' 'it is switched off' }
        $age = ((Get-Date) - $mp.AntivirusSignatureLastUpdated).Days
        if ($age -gt 7) { Add-Flag "Defender signatures $age days old - see SECURITY" 'antivirus' "not updated for $age days" }
    }
    $k41 = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; ProviderName = 'Microsoft-Windows-Kernel-Power'; Id = 41; StartTime = (Get-Date).AddDays(-30) }).Count
    if ($k41) { Add-Flag "$k41 unexpected shutdown(s) in 30 days - see LOGS" 'crash' "$k41 sudden shutdown$(if ($k41 -ne 1) { 's' }) in 30 days" }
    $bsod = @(Get-ChildItem -LiteralPath "$env:windir\Minidump" -File | Where-Object LastWriteTime -gt (Get-Date).AddDays(-30)).Count
    if ($bsod) { Add-Flag "$bsod blue screen(s) in 30 days - see LOGS" 'crash' "$bsod blue screen$(if ($bsod -ne 1) { 's' }) in 30 days" }

    ''
    '---- Checks ----'
    '[[CHECKS]]'
},
'WINDOWS / BIOS', {
    $os = Get-CimInstance Win32_OperatingSystem
    $cs = Get-CimInstance Win32_ComputerSystem
    $bios = Get-CimInstance Win32_BIOS
    $nt = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $fast = (Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power').HiberbootEnabled
    [pscustomobject]@{
        Edition      = $nt.EditionID
        Version      = "$($os.Caption) $($nt.DisplayVersion) build $($os.BuildNumber).$($nt.UBR)"
        Architecture = $os.OSArchitecture
        Installed    = '{0:yyyy-MM-dd}' -f $os.InstallDate
        LastBoot     = '{0:yyyy-MM-dd HH:mm}' -f $os.LastBootUpTime
        FastStartup  = if ($fast -eq 1) { 'on (Shut down does not reset uptime)' } else { 'off' }
        TimeZone     = (Get-TimeZone).Id
        Manufacturer = $cs.Manufacturer
        Model        = "$($cs.Model) ($ModelName)"
        SystemType   = $cs.SystemType
        Hypervisor   = $cs.HypervisorPresent
        BIOS         = '{0} {1} ({2:yyyy-MM-dd})' -f $bios.Manufacturer, $bios.SMBIOSBIOSVersion, $bios.ReleaseDate
        BootMode     = if (Test-Path 'HKLM:\SYSTEM\CurrentControlSet\Control\SecureBoot\State') { 'UEFI' } else { 'Legacy BIOS' }
        Serial       = $bios.SerialNumber
    } | Format-List
},
'CPU', {
    Get-CimInstance Win32_Processor | Select-Object Name, NumberOfCores, NumberOfLogicalProcessors, MaxClockSpeed,
        @{ n = 'L2CacheMB'; e = { [math]::Round($_.L2CacheSize / 1KB, 1) } }, @{ n = 'L3CacheMB'; e = { [math]::Round($_.L3CacheSize / 1KB, 1) } },
        VirtualizationFirmwareEnabled, LoadPercentage | Format-List
},
'MEMORY', {
    $mem = @(Get-CimInstance Win32_PhysicalMemory)
    $mem | Select-Object @{ n = 'Slot'; e = { $_.DeviceLocator } }, @{ n = 'GB'; e = { [math]::Round($_.Capacity / 1GB) } }, Speed, ConfiguredClockSpeed,
        Manufacturer, @{ n = 'PartNumber'; e = { "$($_.PartNumber)".Trim() } } | Format-Table -AutoSize
    $os = Get-CimInstance Win32_OperatingSystem
    Row 'Slots used:' ('{0} of {1}' -f $mem.Count, (@(Get-CimInstance Win32_PhysicalMemoryArray) | Measure-Object MemoryDevices -Sum).Sum)
    Row 'Free/total:' ('{0:n1}G/{1:n1}G' -f ($os.FreePhysicalMemory / 1MB), ($os.TotalVisibleMemorySize / 1MB))
    Row 'Page file:' (OrNone ((Get-CimInstance Win32_PageFileUsage | ForEach-Object { "$($_.Name) $($_.AllocatedBaseSize)M, peak $($_.PeakUsage)M" }) -join '; '))
},
'GRAPHICS', {
    Get-CimInstance Win32_VideoController | Select-Object Name, DriverVersion, @{ n = 'DriverDate'; e = { '{0:yyyy-MM-dd}' -f $_.DriverDate } },
        @{ n = 'Resolution'; e = { if ($_.CurrentHorizontalResolution) { "$($_.CurrentHorizontalResolution)x$($_.CurrentVerticalResolution) @ $($_.CurrentRefreshRate)Hz" } } } | Format-List
    '---- Monitors ----'
    OrNone (Get-CimInstance -Namespace root\wmi WmiMonitorID | ForEach-Object { '{0} {1}' -f (Chars $_.ManufacturerName), (Chars $_.UserFriendlyName) })
},
'DISKS', {
    Get-PhysicalDisk | Sort-Object DeviceId | Select-Object DeviceId, FriendlyName, MediaType, BusType, @{ n = 'SizeGB'; e = { [math]::Round($_.Size / 1GB) } },
        HealthStatus, FirmwareVersion, SerialNumber | Format-Table -AutoSize
    '---- Reliability (blank = not reported by the disk) ----'
    OrNone (@(Get-PhysicalDisk | Sort-Object DeviceId) | ForEach-Object {
        $r = $_ | Get-StorageReliabilityCounter
        [pscustomobject]@{ Disk = $_.FriendlyName; TempC = $r.Temperature; WearPct = $r.Wear; PowerOnHours = $r.PowerOnHours
            ReadErrors = $r.ReadErrorsUncorrected; WriteErrors = $r.WriteErrorsUncorrected }
    } | Format-Table -AutoSize)
    Sub 'Volumes'
    Get-Volume | Where-Object DriveLetter | Sort-Object DriveLetter | Select-Object DriveLetter, FileSystemLabel, FileSystem, DriveType,
        @{ n = 'SizeGB'; e = { [math]::Round($_.Size / 1GB, 1) } }, @{ n = 'FreeGB'; e = { [math]::Round($_.SizeRemaining / 1GB, 1) } },
        @{ n = 'UsedPct'; e = { if ($_.Size) { [math]::Round(($_.Size - $_.SizeRemaining) / $_.Size * 100) } } }, HealthStatus | Format-Table -AutoSize
},
'SECURITY', {
    '---- BitLocker ----'
    OrNone (Get-BitLockerVolume | Select-Object MountPoint, VolumeStatus, ProtectionStatus, EncryptionMethod, EncryptionPercentage | Format-Table -AutoSize) '(not available on this edition)'
    Sub 'TPM'
    OrNone (Get-Tpm | Select-Object TpmPresent, TpmReady, TpmEnabled, ManufacturerIdTxt, ManufacturerVersion | Format-List) '(unavailable)'
    Sub 'Secure Boot'
    Get-SecureBoot
    Sub 'Antivirus registered'
    OrNone ((Get-CimInstance -Namespace root/SecurityCenter2 AntiVirusProduct).displayName -join ', ')
    Sub 'Microsoft Defender'
    OrNone (Get-MpComputerStatus | Select-Object AMRunningMode, RealTimeProtectionEnabled, AntivirusSignatureLastUpdated, QuickScanEndTime, FullScanEndTime | Format-List) '(unavailable)'
    Sub 'Firewall profiles'
    OrNone (Get-NetFirewallProfile | Select-Object Name, Enabled, DefaultInboundAction | Format-Table -AutoSize)
    Sub 'UAC'
    $uac = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\System'
    if ($uac.EnableLUA -eq 0) { 'off' } else { "on (ConsentPromptBehaviorAdmin=$($uac.ConsentPromptBehaviorAdmin))" }
},
'BATTERY & POWER', {
    $bats = @(Get-Battery)
    if ($bats.Count) {
        $bats | Format-List
        $est = $BatXml.BatteryReport.RuntimeEstimates
        if ($est) {
            Row 'Runtime at full charge:' $est.FullChargeCapacity.ActiveRuntime
            Row 'Runtime at design charge:' $est.DesignCapacity.ActiveRuntime
        }
        Sub 'Capacity history (last 10 periods)'
        @($BatXml.BatteryReport.History.HistoryEntry) | Select-Object -Last 10 | Select-Object StartDate, EndDate,
            @{ n = 'FullCharge_mWh'; e = { $_.FullChargeCapacity } }, @{ n = 'Design_mWh'; e = { $_.DesignCapacity } }, CycleCount | Format-Table -AutoSize
    } else {
        'No battery detected.'
    }
    Sub 'Power plan'
    powercfg /getactivescheme
    Sub 'Sleep states'
    powercfg /a
},
'NETWORK', {
    '---- Adapters ----'
    Get-NetAdapter | Sort-Object Status, Name | Select-Object Name, InterfaceDescription, Status, LinkSpeed, DriverVersion | Format-Table -AutoSize
    Sub 'MAC addresses'
    Get-NetAdapter | Sort-Object Name | ForEach-Object { '{0,-30} {1}' -f $_.Name, $_.MacAddress }
    Sub 'IP configuration'
    OrNone (Get-NetIPConfiguration | Where-Object IPv4Address | ForEach-Object {
        [pscustomobject]@{ Interface = $_.InterfaceAlias; IPv4 = ($_.IPv4Address.IPAddress -join ', '); Gateway = ($_.IPv4DefaultGateway.NextHop -join ', ')
            DNS = (@($_.DNSServer | Where-Object AddressFamily -eq 2).ServerAddresses -join ', ') }
    } | Format-Table -AutoSize)
    Sub 'Wi-Fi'
    OrNone (netsh wlan show interfaces | Where-Object { $_ -match '^\s+(Name|Description|State|SSID|Radio type|Band|Channel|Receive rate.*|Transmit rate.*|Signal)\s*:' } |
        ForEach-Object { $_.Trim() }) '(no Wi-Fi adapter)'
},
'DEVICES', {
    $bad = @(Get-ProblemDevices)
    if ($bad.Count) {
        $bad | Select-Object Name, PNPClass, @{ n = 'Problem'; e = { $c = [int]$_.ConfigManagerErrorCode; "$c $($DevCodes[$c])" } }, DeviceID | Format-Table -AutoSize
    } else {
        'All devices report OK.'
    }
},
'DRIVERS (THIRD-PARTY, NEWEST 40)', {
    Get-CimInstance Win32_PnPSignedDriver | Where-Object { $_.DeviceName -and $_.DriverProviderName -and $_.DriverProviderName -ne 'Microsoft' } |
        Sort-Object DeviceName, DriverVersion -Unique | Sort-Object DriverDate -Descending | Select-Object -First 40 DeviceName, DriverVersion,
        @{ n = 'Date'; e = { '{0:yyyy-MM-dd}' -f $_.DriverDate } }, DriverProviderName | Format-Table -AutoSize
},
'SOFTWARE', {
    $apps = @(Get-ItemProperty 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*', 'HKLM:\Software\Wow6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*' |
        Where-Object { $_.DisplayName -and $_.SystemComponent -ne 1 -and -not $_.ParentKeyName -and $_.ReleaseType -notmatch 'Update|Hotfix' } |
        Sort-Object DisplayName -Unique)
    "---- Installed apps ($($apps.Count)) ----"
    $apps | Select-Object DisplayName, DisplayVersion, Publisher | Format-Table -AutoSize
    Sub 'Startup items'
    OrNone (Get-CimInstance Win32_StartupCommand | Select-Object Name, Command, Location | Format-Table -AutoSize)
    Sub 'Optional features enabled beyond the defaults'
    # Enabled out of the box on Windows 10/11
    $defaults = 'MicrosoftWindowsPowerShellV2Root', 'MicrosoftWindowsPowerShellV2', 'Printing-PrintToPDFServices-Features', 'Printing-XPSServices-Features',
        'Printing-Foundation-Features', 'Printing-Foundation-InternetPrinting-Client', 'SearchEngine-Client-Package', 'MSRDC-Infrastructure',
        'WorkFolders-Client', 'MediaPlayback', 'WindowsMediaPlayer', 'Windows-Defender-Default-Definitions', 'SmbDirect', 'NetFx4-AdvSrvs',
        'WCF-Services45', 'WCF-TCP-PortSharing45', 'Internet-Explorer-Optional-amd64', 'Microsoft-RemoteDesktopConnection', 'Microsoft-SnippingTool', 'Recall'
    OrNone (Get-WindowsOptionalFeature -Online | Where-Object { $_.State -eq 'Enabled' -and $_.FeatureName -notin $defaults } | ForEach-Object FeatureName | Sort-Object)
},
'UPDATES', {
    '---- Recent updates (last 10) ----'
    OrNone (Get-HotFix | Where-Object InstalledOn | Sort-Object InstalledOn -Descending | Select-Object -First 10 HotFixID, Description,
        @{ n = 'InstalledOn'; e = { '{0:yyyy-MM-dd}' -f $_.InstalledOn } } | Format-Table -AutoSize)
    Sub 'Restart pending'
    $p = Get-PendingReboot
    if ($p) { "Yes ($p)" } else { 'No' }
},
'SERVICES', {
    '---- Automatic services not running (trigger-start and delayed ones left out) ----'
    OrNone (Get-CimInstance Win32_Service -Filter "StartMode='Auto' AND State<>'Running'" |
        Where-Object { -not $_.DelayedAutoStart -and -not (Test-Path -LiteralPath "HKLM:\SYSTEM\CurrentControlSet\Services\$($_.Name)\TriggerInfo") } |
        Select-Object Name, DisplayName, State, ExitCode | Format-Table -AutoSize)
},
'LOGS', {
    # Errors repeat; collapse them by message, then show the newest verbatim
    $since = (Get-Date).AddDays(-7)
    $ev = @(Get-WinEvent -FilterHashtable @{ LogName = 'System'; Level = 1, 2; StartTime = $since } -MaxEvents 1000)
    '---- System errors, last 7 days (count x message, numbers normalised) ----'
    OrNone ($ev | Group-Object { Norm "$($_.ProviderName) $($_.Id): $(Short (($_.Message -split '\r?\n')[0]) 140)" } | Sort-Object Count -Descending |
        Select-Object -First 20 | ForEach-Object { '{0,5} x {1}' -f $_.Count, $_.Name }) '(no errors logged)'
    Sub 'Most recent errors (last 10, verbatim)'
    OrNone ($ev | Select-Object -First 10 | ForEach-Object { '{0:yyyy-MM-dd HH:mm}  {1} {2}: {3}' -f $_.TimeCreated, $_.ProviderName, $_.Id, (Short $_.Message 200) })
    Sub 'App crashes and hangs, last 7 days (count x app)'
    OrNone (Get-WinEvent -FilterHashtable @{ LogName = 'Application'; ProviderName = 'Application Error', 'Application Hang'; StartTime = $since } |
        Group-Object { '{0} {1}' -f $(if ($_.ProviderName -eq 'Application Hang') { 'hang ' } else { 'crash' }), $_.Properties[0].Value } |
        Sort-Object Count -Descending | Select-Object -First 15 | ForEach-Object { '{0,5} x {1}' -f $_.Count, $_.Name })
    Sub 'Unexpected shutdowns and blue screens, last 30 days'
    OrNone (Get-WinEvent -FilterHashtable @{ LogName = 'System'; Id = 41, 6008, 1001; StartTime = (Get-Date).AddDays(-30) } |
        Where-Object { $_.Id -ne 1001 -or $_.ProviderName -match 'WER-SystemErrorReporting' } | Select-Object -First 15 |
        ForEach-Object { '{0:yyyy-MM-dd HH:mm}  {1} {2}: {3}' -f $_.TimeCreated, $_.ProviderName, $_.Id, (Short $_.Message 160) })
    $md = @(Get-ChildItem -LiteralPath "$env:windir\Minidump" -File | Sort-Object LastWriteTime -Descending)
    Row 'Minidumps:' $(if ($md.Count) { '{0}, newest {1:yyyy-MM-dd HH:mm}' -f $md.Count, $md[0].LastWriteTime } else { 'none' })
}
)

# Screen result per finding key (Add-Flag <text> <key> <detail>): Rank 1 = act now, 2 = worth fixing
$HealthAdvice = @{
    diskbad   = @{ Rank = 1; Say = 'The disk reports faults'; Do = 'Back up all files now, then have the disk replaced' }
    diskfull  = @{ Rank = 1; Say = 'A drive is almost full'; Do = "Free up space (the 'cleanup' script helps)" }
    antivirus = @{ Rank = 1; Say = 'Virus protection is off or out of date'; Do = 'Open Windows Security, turn protection on and update it' }
    restart   = @{ Rank = 1; Say = 'A restart is waiting'; Do = 'Restart now (Start > Power > Restart)' }
    updates   = @{ Rank = 1; Say = 'Windows has not been updated for a while'; Do = 'Settings > Windows Update > Check for updates' }
    hot       = @{ Rank = 1; Say = 'The battery is hot'; Do = 'Unplug the phone and let it cool' }
    storage   = @{ Rank = 1; Say = 'Storage is almost full'; Do = 'Delete unneeded photos, videos or apps' }
    patch     = @{ Rank = 1; Say = 'The phone has not had a security update for a while'; Do = 'Settings > System > Software update' }
    battery   = @{ Rank = 2; Say = 'The battery is worn'; Do = 'Have it replaced when it no longer lasts long enough' }
    protect   = @{ Rank = 2; Say = 'A security protection is off'; Do = 'Tell IT, or whoever set up this PC' }
    driver    = @{ Rank = 2; Say = 'A device has a driver problem'; Do = 'Install driver updates from the PC maker' }
    crash     = @{ Rank = 2; Say = 'The PC has crashed or lost power recently'; Do = 'If it keeps happening, show the report to whoever supports this PC' }
    appcrash  = @{ Rank = 2; Say = 'Apps have crashed'; Do = 'Update or reinstall the app that keeps crashing' }
}

# One live line while the report is written, then the result in plain words; the details stay in the report
function Write-HealthReport([string]$Path, [string]$Title, [string]$Subject, [string]$Hint, [string]$Thing, [string]$Privacy, [hashtable]$Vars, [object[]]$Sections) {
    Say ''
    Say "  Checking this ${Thing}: $Hint" 'Gray'
    Write-Host ''
    Write-Report $Path $Title $Subject '' '' $Vars $Sections -Quiet
    Show-ReportResult $Path $HealthAdvice "1 thing needs attention on this $Thing" "{0} things need attention on this $Thing" @(
        "No problems found on this $Thing")
    Say "  $Privacy" 'Gray'
}

function Get-LaptopReport {
    $name = Get-LaptopModelName
    Write-HealthReport (Get-FreeFile (Join-Path $OutDir "Data System $(ConvertTo-OneWord $name) $Stamp.txt")) 'WINDOWS' "Computer: $env:COMPUTERNAME" `
        '1-2 minutes' 'laptop' 'Holds serials, MACs and IPs: review before sharing' @{ ModelName = $name } $LaptopSections
}

# =====================================================================
#  OPTION 2 - ANDROID PHONE
# =====================================================================
function Sync-Path {
    $env:Path = [Environment]::GetEnvironmentVariable('Path','Machine') + ';' + [Environment]::GetEnvironmentVariable('Path','User')
}

function Ensure-Adb {
    Sync-Path
    if (Get-Command adb -ErrorAction SilentlyContinue) { return $true }

    Say ""
    Say "  ADB is not installed. Installing it now (about 8 MB)." 'Gray'
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
        Say "  Cannot auto-install: 'winget' is unavailable on this PC" 'Red'
        Say-More "Install 'App Installer' from the Microsoft Store, then try again"
        return $false
    }
    $script:Progress = $null
    [void](Invoke-Step 'Installing ADB' 'winget.exe' @('install', '--id', 'Google.PlatformTools', '-e',
        '--accept-source-agreements', '--accept-package-agreements', '--disable-interactivity') (Join-Path $env:LOCALAPPDATA 'sysinfo\install.log'))
    Sync-Path
    if (Get-Command adb -ErrorAction SilentlyContinue) { Say "  ADB installed" 'Green'; return $true }

    $guess = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links'
    if (Test-Path (Join-Path $guess 'adb.exe')) { $env:Path += ";$guess"; Say "  ADB installed" 'Green'; return $true }

    Say '  ADB is installed. Close this window and run the tool again to use it.' 'Yellow'
    return $false
}

# Returns the serial of the first authorised phone, or nothing on timeout
function Wait-ForPhone {
    Say ""
    Say-More "On the phone, do this first:"
    Say-More "  1. Settings > About phone > Software information"
    Say-More "     Tap 'Build number' 7 times to unlock Developer options"
    Say-More "  2. Settings > Developer options > turn on 'USB debugging'"
    Say-More "  3. Plug the phone into this laptop with a USB cable"
    Say-More "  4. Set the USB mode to 'File transfer' (swipe down to change it)"
    Say-More "  5. Unlock the screen and tap Allow on the debugging pop-up"
    Say ""
    $sw = [Diagnostics.Stopwatch]::StartNew()
    Write-LiveLine 'Waiting for the phone' $sw.Elapsed
    adb start-server | Out-Null
    $warned = $false
    for ($i = 0; $i -lt 120; $i++) {
        $list = @((adb devices) -split "`n" | Where-Object { $_ -match "`t" } | ForEach-Object { $_.Trim() })
        $ready = @($list | Where-Object { $_ -match "`tdevice$" })
        if ($ready.Count) { Say "  Phone connected and authorised" 'Green'; return ($ready[0] -split "`t")[0] }
        if (($list -match "`tunauthorized") -and -not $warned) {
            Say "  Phone seen, but not authorised yet" 'Yellow'
            Say-More "Unlock the screen and tap ALLOW (tick 'Always allow')"
            $warned = $true
        }
        for ($t = 0; $t -lt 8; $t++) { Write-LiveLine 'Waiting for the phone' $sw.Elapsed; Start-Sleep -Milliseconds 250 }
    }
    Say "  Timed out waiting for the phone" 'Red'
    Say-More "Try a different USB cable or port. On the phone, Developer options > 'Revoke USB debugging authorisations', then run this again."
}

$PhoneSections = @(
'SYSTEM MAP', {
    $p = Get-Props
    $b = Get-PhoneBattery
    $cap = Get-PhoneCapacity
    $d = Get-DataUse
    $memKb = if ("$(A shell cat /proc/meminfo)" -match 'MemTotal:\s+(\d+)') { [double]$matches[1] } else { 0 }
    $soc = "$($p['ro.soc.manufacturer']) $($p['ro.soc.model'])".Trim()
    if (-not $soc) { $soc = $p['ro.board.platform'] }
    $ip = if ("$(A shell ip -4 -o addr show wlan0)" -match 'inet ([\d.]+)') { $matches[1] } else { '-' }
    '{0} {1} ({2})  Android {3} (SDK {4})  patch {5}' -f $p['ro.product.manufacturer'], $p['ro.product.model'], $p['ro.product.device'],
        $p['ro.build.version.release'], $p['ro.build.version.sdk'], $p['ro.build.version.security_patch']
    Tree @(
        ('cpu      {0}  {1} cores' -f $soc, "$(A shell nproc)".Trim())
        ('memory   {0:n1}G' -f ($memKb / 1MB))
        $(if ($d) { 'storage  /data  {0}G/{1}G ({2}%)' -f $d.UsedGB, $d.TotalGB, $d.Pct } else { 'storage  /data  -' })
        ('battery  {0}%  {1}  health {2}  {3:n1}C{4}' -f $b['level'], $BatStatus[$b['status']], $BatHealth[$b['health']], ([double]$b['temperature'] / 10),
            $(if ($cap['pct']) { "  $($cap['pct'])% of design capacity" }))
        ('display  {0}  {1}' -f (@(A shell wm size)[0] -replace '.*:\s*', ''), (@(A shell wm density)[0] -replace '.*:\s*', ''))
        ('network  wlan0  {0}  {1} {2}' -f $ip, $p['gsm.operator.alpha'], $p['gsm.network.type'])
        ('apps     {0} user-installed, {1} disabled' -f @(A shell pm list packages -3).Count, @(A shell pm list packages -d).Count)
    )
},
'HEALTH SUMMARY', {
    $p = Get-Props
    $b = Get-PhoneBattery
    $cap = Get-PhoneCapacity
    $d = Get-DataUse
    $upS = [double](("$(A shell cat /proc/uptime)" -split ' ')[0])
    '---- At a glance ----'
    Row 'Model:' "$($p['ro.product.manufacturer']) $($p['ro.product.model'])"
    Row 'Android:' "$($p['ro.build.version.release']) (SDK $($p['ro.build.version.sdk'])), build $($p['ro.build.display.id'])"
    Row 'Security patch:' $p['ro.build.version.security_patch']
    Row 'Uptime:' ('{0}d {1}h' -f [math]::Floor($upS / 86400), [math]::Floor(($upS % 86400) / 3600))
    Row 'Battery:' "$($b['level'])%, $($BatStatus[$b['status']])"

    $patch = [datetime]::MinValue
    if ([datetime]::TryParseExact("$($p['ro.build.version.security_patch'])", 'yyyy-MM-dd', $null, 'None', [ref]$patch)) {
        $age = ((Get-Date) - $patch).Days
        if ($age -gt 90) { Add-Flag "Security patch is $age days old - check for a system update" 'patch' "$age days old" }
    }
    # Android health codes: 3 overheat, 7 cold (report note), 4 dead, 5 over voltage, 6 failure; 1 unknown, 2 good
    switch ("$($b['health'])") {
        '3' { Add-Flag "Battery health: $($BatHealth['3']) - see BATTERY" 'hot' 'overheating' }
        '7' { Add-Flag "Battery health: $($BatHealth['7']) - see BATTERY" }
        { $_ -in '4', '5', '6' } { Add-Flag "Battery health: $($BatHealth[$_]) - see BATTERY" 'battery' $BatHealth[$_] }
    }
    if ($cap['pct'] -and $cap['pct'] -lt 80) { Add-Flag "Battery at $($cap['pct'])% of design capacity - see BATTERY" 'battery' "$($cap['pct']) % of its capacity when new" }
    if ([double]$b['temperature'] -ge 450) { Add-Flag ('Battery at {0:n1}C - see BATTERY' -f ([double]$b['temperature'] / 10)) 'hot' ('{0:n0} C' -f ([double]$b['temperature'] / 10)) }
    if ($d -and $d.Pct -ge 85) { Add-Flag "Storage at $($d.Pct)% - see STORAGE" 'storage' "$($d.Pct) % used" }
    $cr = @(Get-CrashApps (Get-Crashes))
    if ($cr.Count) { Add-Flag "$($cr.Count) app crash(es) logged - see CRASHES" 'appcrash' "$((@($cr | Select-Object -Unique | Select-Object -First 2)) -join ', ')" }

    ''
    '---- Checks ----'
    '[[CHECKS]]'
},
'DEVICE', {
    $p = Get-Props
    foreach ($k in 'ro.product.manufacturer', 'ro.product.brand', 'ro.product.model', 'ro.product.device', 'ro.product.name',
            'ro.build.version.release', 'ro.build.version.sdk', 'ro.build.version.security_patch', 'ro.build.display.id', 'ro.build.fingerprint',
            'ro.build.date', 'ro.bootloader', 'gsm.version.baseband', 'ro.board.platform', 'ro.soc.manufacturer', 'ro.soc.model', 'ro.hardware',
            'ro.product.cpu.abi', 'ro.boot.verifiedbootstate', 'ro.boot.flash.locked', 'ro.crypto.state', 'ro.crypto.type', 'persist.sys.timezone') {
        if ($p[$k]) { '{0,-34} {1}' -f $k, $p[$k] }
    }
},
'CPU', {
    OrNone (@(A shell cat /proc/cpuinfo) | Where-Object { $_ -cmatch '^(Hardware|model name|Processor)\s*:' } | Sort-Object -Unique)
    Sub 'Cores by max clock'
    OrNone (@(A shell 'cat /sys/devices/system/cpu/cpu*/cpufreq/cpuinfo_max_freq') | Where-Object { $_ -match '^\d+$' } | Group-Object |
        Sort-Object { [int]$_.Name } | ForEach-Object { '{0} x {1:n2} GHz' -f $_.Count, ([double]$_.Name / 1e6) })
},
'MEMORY', {
    OrNone (@(A shell cat /proc/meminfo) | Where-Object { $_ -match '^(MemTotal|MemAvailable|SwapTotal|SwapFree):' })
    Sub 'Summary'
    OrNone (@(A shell dumpsys meminfo) | Where-Object { $_ -match '^\s*(Total RAM|Free RAM|Used RAM|Lost RAM|ZRAM):' } | ForEach-Object { $_.Trim() })
},
'STORAGE', {
    OrNone (@(A shell df -h) | Where-Object { $_ -match '^Filesystem' -or $_ -match '\s(/|/data|/system|/vendor|/product|/metadata|/storage/emulated)$' } | Select-Object -Unique)
},
'BATTERY', {
    OrNone (@(A shell dumpsys battery) | Where-Object { $_.Trim() })
    Sub 'Capacity (blank = not exposed by the phone)'
    $cap = Get-PhoneCapacity
    Row 'Cycle count:' $cap['cycle_count']
    Row 'Full charge (uAh):' $cap['charge_full']
    Row 'Design (uAh):' $cap['charge_full_design']
    Row 'Health:' $(if ($cap['pct']) { "$($cap['pct'])% of design capacity" })
},
'DISPLAY', {
    A shell wm size
    A shell wm density
    Row 'Screen timeout:' ('{0}s' -f ([double]"$(A shell settings get system screen_off_timeout)" / 1000))
    Row 'Peak refresh rate:' "$(A shell settings get system peak_refresh_rate)"
    Row 'Brightness:' $(if ("$(A shell settings get system screen_brightness_mode)" -eq '1') { 'auto' } else { 'manual' })
},
'NETWORK', {
    $p = Get-Props
    '---- Interfaces (up) ----'
    OrNone (@(A shell ip -br a) | Where-Object { $_ -notmatch '^(lo|dummy|sit|ip6tnl|ip_vti|ip6_vti|ip6gre|gre|tunl|erspan)' -and $_ -match '\s(UP|UNKNOWN)\s' })
    Sub 'Wi-Fi'
    OrNone (@(A shell dumpsys wifi) | Where-Object { $_ -match 'mWifiInfo' } | Select-Object -First 1 |
        ForEach-Object { Short ($_ -replace '.*mWifiInfo\s*', '' -replace '(BSSID|MAC): [0-9a-fA-F:]{17},\s*', '') 400 })
    Sub 'Mobile'
    Row 'Operator:' $p['gsm.operator.alpha']
    Row 'Network type:' $p['gsm.network.type']
},
'APPS', {
    $u = @(A shell pm list packages -3 | ForEach-Object { $_ -replace '^package:', '' } | Sort-Object)
    $d = @(A shell pm list packages -d | ForEach-Object { $_ -replace '^package:', '' } | Sort-Object)
    Row 'Total packages:' @(A shell pm list packages).Count
    Sub "User-installed ($($u.Count))"
    OrNone $u
    Sub "Disabled ($($d.Count))"
    OrNone $d
},
'POWER', {
    Row 'Battery saver:' $(if ("$(A shell settings get global low_power)" -eq '1') { 'on' } else { 'off' })
    OrNone (@(A shell dumpsys deviceidle) | Where-Object { $_ -match '^\s+(mDeepEnabled|mLightEnabled|mState|mLightState)=' } | ForEach-Object { $_.Trim() })
    Sub 'Apps exempt from battery optimisation'
    OrNone (@(A shell dumpsys deviceidle whitelist) | Where-Object { $_ -match '^user,' } | ForEach-Object { ($_ -split ',')[1] } | Sort-Object)
},
'CRASHES', {
    $c = Get-Crashes
    '---- Crashed apps (count x app) ----'
    OrNone (Get-CrashApps $c | Group-Object | Sort-Object Count -Descending | ForEach-Object { '{0,5} x {1}' -f $_.Count, $_.Name }) '(no crashes logged)'
    Sub 'Most recent crash lines (last 30, verbatim)'
    OrNone ($c | Where-Object { $_ -and $_ -notmatch '^-+ beginning of' } | Select-Object -Last 30)
}
)

function Get-PhoneReport {
    if (-not (Ensure-Adb)) { return }
    $serial = Wait-ForPhone
    if (-not $serial) { return }
    $adb = (Get-Command adb).Source
    $model = "$(& $adb -s $serial shell getprop ro.product.model)".Trim()
    Write-HealthReport (Get-FreeFile (Join-Path $OutDir "Data Phone $(ConvertTo-OneWord $model) $Stamp.txt")) 'ANDROID' "Device: $model" `
        'about a minute. Keep it plugged in and unlocked.' 'phone' 'Holds serials and IPs: review before sharing' `
        @{ Adb = $adb; Serial = $serial } $PhoneSections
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

# >>> agents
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
# <<< agents

# =====================================================================
#  OPTION 4 - AGENTS  (monitoring agents by process, service and driver; reads lists only, no network)
# =====================================================================
function Invoke-AgentScan {
    Reset-AgentReport
    Write-LiveLine 'Reading processes, services and drivers'
    $inv = $null
    try { $inv = Get-Inventory } catch {
        Say "  Could not read the process list: $(Get-ErrorText $_)" 'Red'
        return
    }
    $found = @(Find-Agents $inv)
    Add-AgentReportHead 'AGENT SCAN' $inv $found
    Add-ContentFlags $found

    Invoke-AgentSection 'Known agents' {
        Add-AgentSection 'KNOWN AGENTS'
        if (-not $found.Count) { Add-AgentLine 'None of the known products was found. See the third-party lists below for others.' }
        Add-AgentDetails $found
    }
    $knownSvc = @($Agents | ForEach-Object { $_.Svc })
    $knownDrv = @($Agents | ForEach-Object { $_.Drv })
    $script:ScanOther = 0
    Invoke-AgentSection 'Third-party services' {
        Add-AgentSection 'THIRD-PARTY SERVICES (running, not Microsoft)'
        Add-AgentLine ('{0,-32} {1,-30} {2}' -f 'Service', 'Publisher', 'Description')
        foreach ($s in @($inv.Svcs | Where-Object { $_.State -eq 'Running' } | Sort-Object Name)) {
            $fi = Get-FileInfoText (Resolve-ImagePath $s.PathName)
            if ($fi.Company -match '^Microsoft') { continue }
            $mark = if ($knownSvc -contains "$($s.Name)".ToLower()) { '*' } else { ' '; $script:ScanOther++ }
            Add-AgentLine ('{0,-32} {1,-30} {2}' -f ("$mark$($s.Name)"), $(if ($fi.Company) { $fi.Company } else { '(unknown)' }), "$($s.DisplayName)")
        }
        Add-AgentLine '* = part of a known agent above'
    }
    Invoke-AgentSection 'Third-party drivers' {
        Add-AgentSection 'THIRD-PARTY DRIVERS (running, not Microsoft)'
        Add-AgentLine ('{0,-32} {1,-30} {2}' -f 'Driver', 'Publisher', 'Description')
        foreach ($d in @($inv.Drvs | Where-Object { $_.State -eq 'Running' } | Sort-Object Name)) {
            $fi = Get-FileInfoText (Resolve-ImagePath $d.PathName)
            if ($fi.Company -match '^Microsoft') { continue }
            $mark = if ($knownDrv -contains "$($d.Name)".ToLower()) { '*' } else { ' ' }
            Add-AgentLine ('{0,-32} {1,-30} {2}' -f ("$mark$($d.Name)"), $(if ($fi.Company) { $fi.Company } else { '(unknown)' }), $(if ($fi.Description) { $fi.Description } else { "$($d.DisplayName)" }))
        }
    }
    $script:ScanProcs = 0
    Invoke-AgentSection 'Processes' {
        Add-AgentSection 'PROCESSES (name, count, publisher, description)'
        $svcPath = @{}
        foreach ($s in $inv.Svcs) { if ($s.ProcessId) { $svcPath[[int]$s.ProcessId] = Resolve-ImagePath $s.PathName } }
        foreach ($g in @($inv.Procs | Group-Object Name | Sort-Object Name)) {
            $script:ScanProcs++
            # Protected agents hide their path from a non-admin: their service gives it
            $path = ''
            foreach ($p in $g.Group) {
                if ($p.ExecutablePath) { $path = $p.ExecutablePath; break }
                if ($svcPath.ContainsKey([int]$p.ProcessId)) { $path = $svcPath[[int]$p.ProcessId]; break }
            }
            $fi = Get-FileInfoText $path
            Add-AgentLine ('{0,-34} {1,3}  {2,-30} {3}' -f $g.Name, $g.Count, $fi.Company, $fi.Description)
        }
    }
    Add-AgentSection 'NOTES'
    Add-AgentLine '- "Typically" describes the kind of product, not how it is set up on this PC.'
    Add-AgentLine '- Only known products are named. Monitoring tools that hide under other names show up in the'
    Add-AgentLine '  third-party lists and the process list: look up any unfamiliar publisher.'
    Add-AgentLine '- Kernel drivers and cloud-side inspection (firewalls, proxies, mail gateways) leave no process here.'
    Add-AgentLine '- This report holds names of programs, services and drivers and the PC name. No file contents,'
    Add-AgentLine '  no user files, no network data.'
    Add-AgentLine ''
    Add-AgentLine 'END OF REPORT'
    $file = Save-AgentReport 'Scan' 'No known monitoring product found.'

    Say ''
    if (-not $found.Count) {
        Say '  No known monitoring agent found' 'Green'
    } else {
        $wide = ($found | ForEach-Object { $_.Agent.Label.Length } | Measure-Object -Maximum).Maximum
        Say-List 'Known agents:' @($found | ForEach-Object {
            "{0}  {1}{2}" -f $_.Agent.Label.PadRight($wide), $Categories[$_.Agent.Cat].Name, $(if (-not $_.Running) { '  not running' })
        })
    }
    Say ("  {0} other third-party services, {1} processes listed in the report" -f $script:ScanOther, $script:ScanProcs) 'Gray'
    Show-AgentFlags
    Say ''
    if ($file) {
        Say '  Report saved:' 'Green'
        Say-More $file -Whole
    } else {
        Say '  Could not save the report file' 'Red'
    }
}

# Renamed from systeminfo: move its shortcut here and remove its local copy
function Move-OldName {
    try {
        $moved = $false
        foreach ($prof in @($PROFILE.CurrentUserAllHosts, $PROFILE.CurrentUserCurrentHost) | Select-Object -Unique) {
            if (-not $prof -or -not (Test-Path -LiteralPath $prof)) { continue }
            $text = [IO.File]::ReadAllText($prof)
            if ($text -notmatch '(?m)^function systeminfo ') { continue }
            # Keep the file's encoding (its BOM); a file without one is written in the ANSI code page, as 5.1 does
            $bytes = [IO.File]::ReadAllBytes($prof)
            $enc = [Text.Encoding]::Default
            if ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) { $enc = New-Object Text.UTF8Encoding $true }
            elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) { $enc = [Text.Encoding]::Unicode }
            elseif ($bytes.Length -ge 2 -and $bytes[0] -eq 0xFE -and $bytes[1] -eq 0xFF) { $enc = [Text.Encoding]::BigEndianUnicode }
            $text = [IO.File]::ReadAllText($prof, $enc)
            $text = [regex]::Replace($text, '(?m)^function systeminfo .*(\r?\n)?', '')
            [IO.File]::WriteAllText($prof, $text, $enc)
            $moved = $true
        }
        if ($moved) {
            if (-not (Test-Shortcut)) { Switch-Shortcut }
            Say "  Shortcut renamed: type sysinfo from now on" 'Gray'
        }
        $old = Join-Path $env:LOCALAPPDATA 'systeminfo'
        if (Test-Path -LiteralPath $old) { Remove-Item -LiteralPath $old -Recurse -Force }
    } catch {}
}

Set-WindowRight
Clear-Host
Move-OldName
# A fresh marker in an admin window: option 1 or 3 was picked in the window that opened this one
$pending = ''
if (Test-Path -LiteralPath $MarkerFile -ErrorAction SilentlyContinue) {
    try {
        $age = ((Get-Date) - (Get-Item -LiteralPath $MarkerFile -ErrorAction Stop).LastWriteTime).TotalMinutes
        $want = "$(Get-Content -LiteralPath $MarkerFile -TotalCount 1 -ErrorAction Stop)".Trim()
        if ((Test-Admin) -and $age -ge 0 -and $age -lt 5 -and ($want -in '1', '3')) { $pending = $want }
    } catch {}
    Remove-Item -LiteralPath $MarkerFile -Force -ErrorAction SilentlyContinue
}
$labels = @{ '1' = 'This Windows laptop'; '2' = 'Android phone'; '3' = 'Both'; '4' = 'Agents' }
$last = '1'
while ($true) {
    if ($pending) {
        $choice = $pending; $pending = ''
        # The menu showed in the other window; Esc at the question below brings it up here
    } else {
        $short = if (Test-Shortcut) { 'on' } else { 'off' }
        Write-Banner 'System Info Collector'
        Write-Option '1' 'This Windows laptop'
        Write-Option '2' 'Android phone (USB cable needed)'
        Write-Option '3' 'Both'
        Write-Option '4' 'Agents (monitoring software)'
        Write-Option '5' "Shortcut|[$short]  sysinfo"
        $choice = Read-Menu $last
    }
    if ($choice -eq '0') { return }
    if (($choice -in '1', '3') -and -not (Test-Admin)) {
        try {
            New-Item -ItemType Directory -Path ([IO.Path]::GetDirectoryName($MarkerFile)) -Force -ErrorAction Stop | Out-Null
            Set-Content -LiteralPath $MarkerFile -Value $choice -Encoding ASCII -ErrorAction Stop
        } catch {}
        Start-Elevated $ScriptUrl
        # Only reached when the admin window did not open
        Remove-Item -LiteralPath $MarkerFile -Force -ErrorAction SilentlyContinue
        return
    }
    $last = $choice
    Clear-Host
    if ($choice -ne '5') {
        Write-Banner "System Info Collector > $($labels[$choice])"
        $OutDir = Select-OutputFolder
        if ($OutDir) { break }
        Clear-Host
        continue
    }
    Write-Banner 'System Info Collector > Shortcut'
    Switch-Shortcut
    if ((Read-Footer -Stay) -eq '0') { return }
    Clear-Host
}
switch ($choice) {
    '1' { Get-LaptopReport }
    '2' { Get-PhoneReport }
    '3' { Get-LaptopReport; Get-PhoneReport }
    '4' { $script:AgentOutDir = $OutDir; Invoke-AgentScan }
}


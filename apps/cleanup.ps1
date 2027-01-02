# irm "https://github.com/therepos/windows/raw/main/apps/cleanup.ps1?$(Get-Random)" | iex
# Purpose: Clean up Windows: run Disk Cleanup, clear temp files, repair system files
# =============================================================================
# Usage:
#   1 = Quick clean   sweep the Desktop (if on), Disk Cleanup (system files too), temp folders, Recycle Bin (asks first)
#   2 = Deep clean    Quick clean, then Windows Update leftovers, old drivers, the component store, an old Windows.old
#   3 = Repair        DISM RestoreHealth, sfc /scannow, read-only disk check
#   4 = Settings      Sweep desktop on/off (off by default), Scheduled clean on/off, 'cleanup' shortcut (local copy in %LOCALAPPDATA%\cleanup)
#   0 = Exit
#
# Note:
#   Needs admin (asks once). Log: %LOCALAPPDATA%\cleanup\cleanup.log
#   Sweep desktop moves every file, folder and icon from your own Desktop into Downloads (never the shared
#   Public Desktop; a name already there gets " (2)"). Nothing in Downloads is ever deleted
#   Temp folders: files untouched for a day are deleted (each by its own date), then folders left empty
#   Windows.old is removed only when older than 10 days, so a new upgrade can still be undone
#   Deep clean asks for a restart first when Windows has one pending, and waits at most 60 minutes for the component store
#   Scheduled clean: a hidden Quick clean every 4 weeks (Sunday 13:00, or at next start if missed), without the
#   sweep and without emptying the Recycle Bin
# =============================================================================

$Version   = '2027.01.03.2'
$ScriptUrl = 'https://github.com/therepos/windows/raw/main/apps/cleanup.ps1'
$ToolDir   = Join-Path $env:LOCALAPPDATA 'cleanup'
$LocalCopy = Join-Path $ToolDir 'cleanup.ps1'
$LogFile   = Join-Path $ToolDir 'cleanup.log'
$SettingsFile = Join-Path $ToolDir 'settings.json'
$TaskName  = 'Cleanup'
$SageSet   = 77                            # cleanmgr /sagerun number: our own set of ticked categories
$StoreLimit = 60                           # minutes to wait for the component store
$RunMode   = ($args -contains '-Run')      # set by the scheduled task
$script:ProgressHidden = $RunMode          # the task runs hidden: no live line

$ProgressPreference = 'SilentlyContinue'

# Disk Cleanup categories (names under ...\Explorer\VolumeCaches). Never 'DownloadsFolder'.
$QuickCategories = @(
    'Active Setup Temp Folders', 'D3D Shader Cache', 'Delivery Optimization Files', 'Diagnostic Data Viewer database files',
    'Downloaded Program Files', 'Internet Cache Files', 'Old ChkDsk Files', 'Setup Log Files',
    'System error memory dump files', 'System error minidump files', 'Temporary Files', 'Temporary Setup Files',
    'Thumbnail Cache', 'Windows Error Reporting Files')
$DeepCategories = @(
    'Update Cleanup', 'Device Driver Packages', 'Windows Defender', 'Windows Upgrade Log Files',
    'Upgrade Discarded Files', 'Feedback Hub Archive log files', 'Language Pack')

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
$IsAdmin = Test-Admin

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
if (-not $IsAdmin -and -not $RunMode) { Start-Elevated $ScriptUrl; return }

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

function Format-Size([double]$bytes) {
    if ($bytes -ge 1GB) { return '{0:N1} GB' -f ($bytes / 1GB) }
    if ($bytes -ge 1MB) { return '{0:N0} MB' -f ($bytes / 1MB) }
    return '{0:N0} KB' -f [Math]::Ceiling([Math]::Max(0, $bytes) / 1KB)
}
function Write-LogLine([string]$Text) {
    try {
        New-Item -ItemType Directory -Path $ToolDir -Force | Out-Null
        Add-Content -LiteralPath $LogFile -Value "$(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')  $Text"
    } catch {}
}
function Get-FreeBytes {
    try { [long](Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$env:SystemDrive'" -ErrorAction Stop).FreeSpace } catch { [long]0 }
}

# =====================================================================
#  SETTINGS  (%LOCALAPPDATA%\cleanup\settings.json)
# =====================================================================
function Import-Settings {
    $s = [pscustomobject]@{ Sweep = $false }
    try {
        $saved = Get-Content -LiteralPath $SettingsFile -Raw -ErrorAction Stop | ConvertFrom-Json
        if ($null -ne $saved.Sweep) { $s.Sweep = [bool]$saved.Sweep }
    } catch {}
    return $s
}
function Save-Settings {
    try {
        New-Item -ItemType Directory -Path $ToolDir -Force | Out-Null
        $Settings | ConvertTo-Json | Set-Content -LiteralPath $SettingsFile -Encoding UTF8 -ErrorAction Stop
    } catch { Say "  Could not save settings: $($_.Exception.Message)" 'Red' }
}

# =====================================================================
#  STEPS
# =====================================================================
# Runs $Work as one step: "[ OK ] <label>  m:ss", with the text $Work returns after the label
function Invoke-Work([string]$Label, [scriptblock]$Work) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $ok = $true; $note = ''
    if ($script:Progress) { $script:Progress.Label = $Label }
    Write-LiveLine (Get-StepText $Label) $sw.Elapsed
    try { $note = "$(& $Work)" } catch { $ok = $false; $note = $_.Exception.Message; $script:WorkFailed++ }
    $text = if ($note) { "${Label}: $note" } else { $Label }
    Clear-LiveLine
    Write-StepResult $ok $text $sw.Elapsed
    Write-LogLine "$(if ($ok) { 'OK  ' } else { 'FAIL' })  $text"
}

# Everything on your own Desktop (icons too) goes to Downloads; nothing is overwritten. Never the shared
# Public Desktop: it belongs to every user of the PC
function Invoke-Sweep {
    $to = Get-DownloadsFolder
    $moved = 0; $left = 0
    $folders = @([Environment]::GetFolderPath('Desktop')) | Where-Object { $_ }
    foreach ($folder in $folders) {
        foreach ($item in @(Get-ChildItem -LiteralPath $folder -Force -ErrorAction SilentlyContinue)) {
            if ($item.Name -ieq 'desktop.ini') { continue }
            $base = [IO.Path]::GetFileNameWithoutExtension($item.Name)
            $ext  = [IO.Path]::GetExtension($item.Name)
            if ($item.PSIsContainer) { $base = $item.Name; $ext = '' }
            $dest = Join-Path $to $item.Name
            for ($n = 2; Test-Path -LiteralPath $dest; $n++) { $dest = Join-Path $to "$base ($n)$ext" }
            try {
                try { Move-Item -LiteralPath $item.FullName -Destination $dest -Force -ErrorAction Stop }
                catch {
                    # A folder cannot be moved to another drive: copy it, then remove the original
                    if (-not $item.PSIsContainer) { throw }
                    Copy-Item -LiteralPath $item.FullName -Destination $dest -Recurse -Force -ErrorAction Stop
                    Remove-Item -LiteralPath $item.FullName -Recurse -Force -ErrorAction Stop
                }
                $moved++
                Write-LogLine "      moved $($item.FullName) -> $dest"
            } catch {
                $left++
                Write-LogLine "      left  $($item.FullName): $($_.Exception.Message)"
            }
        }
    }
    if ($left) { throw "$moved moved to Downloads, $left in use and left (see the log)" }
    if ($moved) { "$moved moved to Downloads" } else { 'already clean' }
}

# Ticks our categories under one /sagerun number and runs Disk Cleanup with them (30-minute limit)
function Invoke-DiskCleanup([string[]]$Categories) {
    $root = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\VolumeCaches'
    $flag = 'StateFlags{0:D4}' -f $SageSet
    foreach ($key in @(Get-ChildItem -Path $root -ErrorAction Stop)) {
        Remove-ItemProperty -Path $key.PSPath -Name $flag -ErrorAction SilentlyContinue
        if ($Categories -contains $key.PSChildName) {
            Set-ItemProperty -Path $key.PSPath -Name $flag -Value 2 -Type DWord -ErrorAction Stop
        }
    }
    $p = Start-Process -FilePath 'cleanmgr.exe' -ArgumentList "/sagerun:$SageSet" -WindowStyle Hidden -PassThru -ErrorAction Stop
    $null = $p.Handle
    $limit = (Get-Date).AddMinutes(30)
    Wait-WithSpinner ({ $p.HasExited -or (Get-Date) -gt $limit }.GetNewClosure())
    if (-not $p.HasExited) {
        try { $p.Kill() } catch {}
        throw 'stopped after 30 minutes'
    }
}

# Files not touched for a day, each judged by its own date, so nothing a running program still uses;
# then folders left empty (unless new). Links to other folders are never followed.
function Clear-OldFiles([string]$Dir, [datetime]$Cut) {
    foreach ($item in @(Get-ChildItem -LiteralPath $Dir -Force -ErrorAction SilentlyContinue)) {
        if ($item.PSIsContainer) {
            if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
            Clear-OldFiles $item.FullName $Cut
            if ($item.LastWriteTime -lt $Cut) {
                try { [IO.Directory]::Delete($item.FullName, $false) } catch {}   # fails while it still has files
            }
        } elseif ($item.LastWriteTime -lt $Cut) {
            Remove-Item -LiteralPath $item.FullName -Force -ErrorAction SilentlyContinue
        }
    }
}
function Clear-TempFolders {
    $cut = (Get-Date).AddDays(-1)
    foreach ($dir in @($env:TEMP, (Join-Path $env:SystemRoot 'Temp')) | Select-Object -Unique) {
        if ($dir -and (Test-Path -LiteralPath $dir -PathType Container)) { Clear-OldFiles $dir $cut }
    }
}

# An update waiting for a restart, or a dism an earlier run left behind: the component store would wait for it
function Test-RestartFirst {
    $cv = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion'
    (Test-Path -Path "$cv\Component Based Servicing\RebootPending") -or
    (Test-Path -Path "$cv\WindowsUpdate\Auto Update\RebootRequired") -or
    [bool](Get-Process -Name 'dism' -ErrorAction SilentlyContinue)
}
# dism can hang for good, so it gets $StoreLimit minutes. It is left running, never killed: it may be changing
# system files. A restart ends it
function Invoke-ComponentStore {
    $limit = $StoreLimit
    $out = [IO.Path]::GetTempFileName()
    $p = Start-Process -FilePath 'dism.exe' -ArgumentList '/Online', '/Cleanup-Image', '/StartComponentCleanup' `
        -WindowStyle Hidden -PassThru -RedirectStandardOutput $out -ErrorAction Stop
    $null = $p.Handle      # keeps the exit code readable after it ends
    $clock = @{ Last = [DateTime]::UtcNow; Awake = 0.0 }
    Wait-WithSpinner ({
        $now = [DateTime]::UtcNow
        $gap = ($now - $clock.Last).TotalMinutes
        if ($gap -gt 0 -and $gap -lt 1) { $clock.Awake += $gap }   # a longer gap: the PC was asleep
        $clock.Last = $now
        $p.HasExited -or $clock.Awake -ge $limit
    }.GetNewClosure())
    $done = $p.HasExited
    if ($done) { $p.WaitForExit() }
    Get-Content -LiteralPath $out -ErrorAction SilentlyContinue | Where-Object { "$_".Trim() } |
        Select-Object -Last 10 | ForEach-Object { Write-LogLine "      $_" }
    if (-not $done) { throw "stopped waiting after $limit minutes" }
    Remove-Item -LiteralPath $out -Force -ErrorAction SilentlyContinue
    if ($p.ExitCode -notin 0, 3010) { throw ('error 0x{0:X8}' -f $p.ExitCode) }
    $script:StoreFailed = $false
    if ($p.ExitCode -eq 3010) { 'restart Windows to finish' }
}

function Invoke-Clean([switch]$Deep, [switch]$NoSweep) {
    if ($Deep -and (Test-RestartFirst)) {
        Write-LogLine 'Deep clean not started: Windows needs a restart first'
        Say '  Restart Windows first: an update or an earlier clean is unfinished' 'Yellow'
        Say '  Then run Deep clean again. Quick clean works without a restart.' 'Gray'
        return
    }
    $before = Get-FreeBytes
    Write-LogLine "==== $(if ($Deep) { 'Deep' } else { 'Quick' }) clean started ($(if ($RunMode) { 'scheduled' } else { 'manual' }), version $Version) ===="
    $categories = $QuickCategories
    $oldWin = "$env:SystemDrive\Windows.old"
    $oldNote = ''
    if ($Deep) {
        $categories += $DeepCategories
        if (Test-Path -LiteralPath $oldWin) {
            if ((Get-Item -LiteralPath $oldWin -Force).CreationTime -lt (Get-Date).AddDays(-10)) { $categories += 'Previous Installations' }
            else { $oldNote = '  Windows.old kept: newer than 10 days' }
        }
        Say '  Deep clean usually takes 10 to 30 minutes' 'Gray'
        Say ''
    }
    $sweep = $Settings.Sweep -and -not $NoSweep
    # Asked first, so the rest runs unattended; the scheduled clean never empties it
    $emptyBin = $false
    if (-not $RunMode) {
        $emptyBin = Read-Confirm 'Empty the Recycle Bin? Items are deleted for good.'
        if ($script:AskBack) { Write-LogLine '==== Stopped at the first question ===='; Say-Cancelled 'Nothing cleaned'; return }
        Say ''
    }
    $total = 2 + [int]$sweep + [int]$emptyBin + [int][bool]$Deep
    $i = 0
    $script:WorkFailed = 0
    if ($sweep) {
        $i++; $script:Progress = @{ Index = $i; Total = $total }
        Invoke-Work 'Sweep desktop' { Invoke-Sweep }
    }
    $i++; $script:Progress = @{ Index = $i; Total = $total }
    Invoke-Work 'Disk Cleanup' { Invoke-DiskCleanup $categories }
    $i++; $script:Progress = @{ Index = $i; Total = $total }
    Invoke-Work 'Temp folders' { Clear-TempFolders }
    if ($emptyBin) {
        $i++; $script:Progress = @{ Index = $i; Total = $total }
        Invoke-Work 'Recycle Bin' { Clear-RecycleBin -Force -ErrorAction SilentlyContinue }
    } else {
        Write-LogLine 'Recycle Bin kept'
    }
    if ($Deep) {
        $i++; $script:Progress = @{ Index = $i; Total = $total }
        $script:StoreFailed = $true
        Invoke-Work 'Component store' { Invoke-ComponentStore }
    }
    $script:Progress = $null
    $freed = (Get-FreeBytes) - $before
    $text = if ($freed -gt 1MB) { "Freed $(Format-Size $freed) on $env:SystemDrive" } else { "Nothing more to free on $env:SystemDrive" }
    Write-LogLine $text
    Say ''
    Say "  Completed: $($text.Substring(0, 1).ToLower())$($text.Substring(1))$(if ($script:WorkFailed) { ", $script:WorkFailed failed" })" $(if ($script:WorkFailed) { 'Yellow' } else { 'Green' })
    if ($oldNote) { Say $oldNote 'Gray' }
    if ($Deep -and $script:StoreFailed) {
        Say '  Component store not finished. Restart Windows, then try again.' 'Yellow'
        Say-More "Log: $LogFile" -Whole
    }
    if ($RunMode) { Show-Toast 'Cleanup done' $text }
}

function Invoke-Repair {
    Write-LogLine "==== Repair started (version $Version) ===="
    Say '  Repair can take 15 to 40 minutes' 'Gray'
    Say ''
    $steps = @(
        @{ Label = 'Windows image (DISM)';  Exe = 'dism.exe';   Args = @('/Online', '/Cleanup-Image', '/RestoreHealth') }
        @{ Label = 'System files (sfc)';    Exe = 'sfc.exe';    Args = @('/scannow') }
        @{ Label = 'Disk check (read-only)'; Exe = 'chkdsk.exe'; Args = @($env:SystemDrive, '/scan') }
    )
    $failed = 0
    for ($i = 0; $i -lt $steps.Count; $i++) {
        $script:Progress = @{ Index = $i + 1; Total = $steps.Count }
        if (-not (Invoke-Step $steps[$i].Label $steps[$i].Exe $steps[$i].Args $LogFile)) { $failed++ }
    }
    $script:Progress = $null
    Say ''
    if ($failed) {
        Say "  Completed: $($steps.Count - $failed) passed, $failed not fixed. Restart Windows, then run Repair again." 'Yellow'
        Say-More "Log: $LogFile" -Whole
    } else { Say '  Completed: Windows is healthy' 'Green' }
}

# Windows notification (shown as from Windows PowerShell); only used by the scheduled clean
function Show-Toast([string]$Title, [string]$Text) {
    try {
        $null = [Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
        $null = [Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime]
        $esc = [Security.SecurityElement]
        $xml = New-Object Windows.Data.Xml.Dom.XmlDocument
        $xml.LoadXml("<toast><visual><binding template='ToastGeneric'><text>$($esc::Escape($Title))</text>" +
            "<text>$($esc::Escape($Text))</text></binding></visual></toast>")
        $appId = '{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe'
        [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($appId).Show(
            [Windows.UI.Notifications.ToastNotification]::new($xml))
    } catch { Write-LogLine "Notification failed: $($_.Exception.Message)" }
}

# =====================================================================
#  SCHEDULED CLEAN
# =====================================================================
function Test-Task { [bool](Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue) }
function Switch-Task {
    try {
        if (Test-Task) {
            Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction Stop
            return
        }
        New-Item -ItemType Directory -Path $ToolDir -Force | Out-Null
        # The task runs the local copy
        if ($PSCommandPath -and $PSCommandPath -ine $LocalCopy) { Copy-Item -LiteralPath $PSCommandPath -Destination $LocalCopy -Force }
        elseif (-not $PSCommandPath -and -not (Save-ShortcutCopy $LocalCopy) -and -not (Test-Path -LiteralPath $LocalCopy)) {
            throw 'the download failed. Check the connection and try again.'
        }
        $user      = [Security.Principal.WindowsIdentity]::GetCurrent().Name
        $action    = New-ScheduledTaskAction -Execute 'powershell.exe' `
                        -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$LocalCopy`" -Run"
        $trigger   = New-ScheduledTaskTrigger -Weekly -WeeksInterval 4 -DaysOfWeek Sunday -At '13:00'
        $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Highest
        $settings  = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
                        -ExecutionTimeLimit (New-TimeSpan -Hours 2) -MultipleInstances IgnoreNew
        Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Principal $principal `
            -Settings $settings -Description 'Quick clean every 4 weeks (therepos/windows cleanup.ps1)' -Force -ErrorAction Stop | Out-Null
    } catch {
        Say "  Could not change the scheduled clean: $($_.Exception.Message)" 'Red'
    }
}

# Returns 'back' or 'quit'
function Show-Settings {
    $names = @{ '1' = 'Sweep desktop to Downloads'; '2' = 'Scheduled Quick clean'; '3' = 'Shortcut' }
    $k = ''
    while ($true) {
        $sweep = if ($Settings.Sweep) { 'on' } else { 'off' }
        $task  = if (Test-Task) { '[on]  every 4 weeks' } else { '[off]' }
        $short = if (Test-Shortcut) { 'on' } else { 'off' }
        Clear-Host
        Write-Banner 'Cleanup > Settings'
        Write-Option '1' "Sweep desktop to Downloads|[$sweep]"
        Write-Option '2' "Scheduled Quick clean|$task"
        Write-Option '3' "Shortcut|[$short]  cleanup"
        Write-Option '4' 'Back'
        $k = Read-Menu $k
        if ($k -eq '4') { return 'back' }
        if ($k -eq '0') { return 'quit' }
        Clear-Host
        Write-Banner "Cleanup > Settings > $($names[$k])"
        switch ($k) {
            '1' { $Settings.Sweep = -not $Settings.Sweep; Save-Settings }
            '2' { Switch-Task }
            '3' { Switch-Shortcut -KeepCopy:(Test-Task) }
        }
        if ((Read-Footer -Stay) -eq '0') { return 'quit' }
    }
}

# =====================================================================
#  MAIN
# =====================================================================
$Settings = Import-Settings
if ($RunMode) {
    if (-not $IsAdmin) { Write-LogLine 'Error: the scheduled clean is not running as admin. Turn it off and on again.'; exit 1 }
    Invoke-Clean -NoSweep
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
$last = ''
$labels = @{ '1' = 'Quick clean'; '2' = 'Deep clean'; '3' = 'Repair' }
while ($true) {
    Write-Banner 'Cleanup'
    Write-Option '1' 'Quick clean'
    Write-Option '2' 'Deep clean'
    Write-Option '3' 'Repair'
    Write-Option '4' 'Settings'
    $choice = Read-Menu $last
    if ($choice -eq '0') { break }
    if ($choice -eq '4') {
        if (@(Show-Settings) -contains 'quit') { break }
        Clear-Host
        continue
    }
    $last = $choice
    Clear-Host
    Write-Banner "Cleanup > $($labels[$choice])"
    switch ($choice) {
        '1' { Invoke-Clean }
        '2' { Invoke-Clean -Deep }
        '3' { Invoke-Repair }
    }
    if ((Read-Footer) -eq '0') { break }
    Clear-Host
}

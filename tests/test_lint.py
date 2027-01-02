#!/usr/bin/env python3
# Purpose: Tests of the lint: every check finds its planted mistake and passes the correct form
# =============================================================================
# Usage:
#   python3 -m unittest discover -s tests
# =============================================================================
"""SNIPPETS, MENUS and BLOCKS are the checks of lint-screens.py, read by one start of pwsh; FILES those of lint.sh, in
one run over a small copy of the repo. Each row: what the lint says, the mistakes, the correct forms."""

import importlib.util
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("screens", ROOT / "scripts/lint-screens.py")
screens = importlib.util.module_from_spec(spec)
spec.loader.exec_module(screens)

FENCE = "# " + "=" * 77
HEAD = f"""# irm "https://github.com/therepos/windows/raw/main/apps/tool.ps1?$(Get-Random)" | iex
# Purpose: Test tool
{FENCE}
$Version   = '2027.01.01.1'
$ScriptUrl = 'https://github.com/therepos/windows/raw/main/apps/tool.ps1'
# >>> say
# <<< say
# >>> menukey
# <<< menukey
# >>> shortcut
# <<< shortcut
# >>> progress
# <<< progress
# >>> layout
# <<< layout
"""
# No menu: a snippet stands in a function of its own, beside functions like those of the real scripts
SMALL = HEAD + """
function Log($msg, $color = 'Gray', [switch]$FileOnly, [switch]$More) {
    if ($More) { Say-More $msg } elseif (-not $FileOnly) { Say "  $msg" $color }
}
function Confirm-Action([string]$Prompt, [string]$Title, [switch]$Critical) {
    if ($Critical) { Read-Ask "$Prompt [y/N, v = view list]" } else { Read-Key "$Prompt [y/N, v = view list]" 'ynv' 'n' }
}
function Show-Page($Title) { Clear-Host; Write-Banner $Title }
function Get-Names($all) { ($all | Select-Object -Unique) -join ', ' }
function Test-It($names) {
CODE
}
Set-WindowRight
Write-Banner 'Test Tool'
"""
TOOL = HEAD + """
function Get-State { if ($task) { '[on]  Sun' } else { '[off]' } }
function Show-Settings {
    $labels = @{ '1' = 'Port'; '2' = 'Shortcut' }
    $k = ''
    while ($true) {
        $short = if (Test-Shortcut) { 'on' } else { 'off' }
        Clear-Host
        Write-Banner 'Test Tool > Settings'
        Write-Option '1' "Port|$port"
        Write-Option '2' "Shortcut|[$short]  tool"
        Write-Option '3' 'Back'
        $k = Read-Menu $k
        if ($k -eq '3') { return 'back' }
        if ($k -eq '0') { return 'quit' }
        Clear-Host
        Write-Banner "Test Tool > Settings > $($labels[$k])"
        switch ($k) {
            '1' { Set-Port }
            '2' { Switch-Shortcut }
        }
        if ((Read-Footer -Stay) -eq '0') { return 'quit' }
    }
}
Set-WindowRight
$last = ''
while ($true) {
    $awake = if (Test-Awake) { 'on' } else { 'off' }
    Clear-Host
    Write-Banner 'Test Tool'
    Write-Option '1' 'Copy (one way)'
    Write-Option '2' "Stay awake|[$awake]"
    Write-Option '3' "Weekly|$(Get-State)"
    Write-Option '4' 'Settings'
    $choice = Read-Menu $last
    if ($choice -eq '0') { break }
    $last = $choice
    Clear-Host
    if ($choice -eq '4') { if (@(Show-Settings) -contains 'quit') { break }; continue }
    if ($choice -eq '2') {
        Write-Banner 'Test Tool > Stay awake'
        Switch-Awake
        if ((Read-Footer -Stay) -eq '0') { break }
        continue
    }
    if ($choice -eq '3') { Write-Banner 'Test Tool > Weekly'; Switch-Weekly; [void](Read-Footer -Stay); continue }
    Write-Banner 'Test Tool > Copy'
    Copy-All
    if ((Read-Footer) -eq '0') { break }
}
"""

X72, X73 = "x" * 72, "x" * 73
LOOP = "foreach ($f in $all) { $n++; %s }"
SNIPPETS = [
    ("keep it to 72",
     [f"Say '  {X73}' 'Gray'", f"Log '{X73}'", f"Say-Cancelled '{X73}'", f"Confirm-Action '{X73}' 'a'", f"Confirm-Action -Title 'a' -Prompt '{X73}'",
      f"Read-Confirm '{X73}'", f"Say ('  {X73[:40]}' + '{X73[40:]}') 'Gray'", f"Say (\"  {X73} {{0}}\" -f $n) 'Gray'", f"$m = '{X73}'\nSay \"  $m\" 'Gray'",
      f'Say "  {X73}$(if ($a) {{ "b" }})" \'Gray\'', f"Say-List '{X73}' $names", f"Say @'\n  {X73}\n'@ 'Gray'"],
     [f"Say '  {X72}' 'Gray'", f"Log \"{X72}$(Get-Path $name)\"", f"Say ('  {X72}{{0:N0}}' -f $n) 'Gray'", f"Log '{X73}' -FileOnly", f"Say-More '{X73}'",
      f"if ($RunMode) {{ Log '{X73}' 'Red'; exit 1 }}", f'$w = if ($a) {{ \'sent away\' }} else {{ \'gone\' }}\nSay "  {X72[:70]} $w" \'Gray\'']),
    ("tag written by hand",
     ["Write-Host '[ OK ] Saved'", "Say '  [DONE] Saved' 'Green'", 'Write-Host "[INFO] a"', "Say '  [!] Saved' 'Green'", "$m = '[WARN] a'\nWrite-Host $m",
      "Log '[NOTE] a'", "[Console]::WriteLine('[FAIL] a')"],
     ["# [ OK ] in a comment", "Say '  Saved [2]' 'Green'", "$m = @{ a = '[on]' }"]),
    ("repeats its tag",
     ["Say '  Failed: no disk' 'Red'", "Say '  Success: saved' 'Green'", "Say '  An error occurred' 'Red'", "Log 'FAILED to save' 'Red'", 'Log "$name FAILED" \'Red\'',
      "Say '  Done.' 'Green'", "Log 'Warning: a' 'Yellow'", "Say \"  Not saved. Error: $e\" 'Red'", "Say \"  Failed to zip $f\" 'Red'",
      "Say '  Successfully saved' 'Green'", "Say '  Error - not zipped' 'Red'", "Say '  Warning - low disk space' 'Yellow'"],
     ["Say '  Completed: 3 updated, 1 failed' 'Yellow'", "Say '  Skipped' 'Gray'", "Log 'Skipped: open in a window'", "Say '  Errors are in the log' 'Gray'", "Say '  Done in 3 steps: zip, check, move' 'Gray'"]),
    ("Say-More",
     ["Write-Host 'Plain'", "Write-Host 'Plain' -ForegroundColor Cyan", "Say 'Heading'", "Say '    typed' 'Gray'", "Say '  plain' 'White'", "Log 'plain' 'DarkGray'",
      "$pad = '       '\nWrite-Host \"${pad}item\"", "$pad = ' ' * 6\nSay \"$pad$item\" 'Gray'", "Say-More 'text' 'Gray'", "Write-Output 'Saved'", "Write-Error 'Not saved'",
      "'Saved' | Out-Host", "[Console]::WriteLine('Saved')", "[Console]::Write(\"Saved $n\")", "echo 'Saved'", "Write-Warning $text",
      "[Console]::Error.WriteLine('Not saved')", "$Host.UI.WriteLine('Saved')"],
     ["Say-More 'Heading'\nSay-More '  - item'", "Write-Host ''", "Say ''", "Say-More $path -Whole", "Say-More 'a' -NoNewline\nWrite-Host ' b' -NoNewline",
      "$t = '  kept'\nif ($t) { Say $t 'Gray' }", "Write-Output $found", "'Saved'", "& $tool | Out-Null"]),
    ("a wait shows the live line",
     ["Say '  Searching...' 'Gray'", "Log 'Searching...'", "Say-More 'Searching...'", 'Log "Installing $name..."', 'Say "  Extracting $stem ..." \'Gray\'',
      "Say-More '3 - 5 minutes...'", "Say '  Installing 7-Zip' 'Gray'", "Say '  Checking if 7-Zip is there' 'Gray'", 'Say "  Reading $name" \'Gray\'', "Log 'No internet yet, waiting up to 10 min'", "Say '  Checking the plan. Nothing is copied yet.' 'Gray'"],
     ["Write-LiveLine 'Searching'", "Say-More '... and 3 more'", "Say '  Receiving needs a rule' 'Gray'", "Say '  Nothing found' 'Gray'", "Say '  Waiting list is empty' 'Gray'", "Say '  Building 3 has no printer' 'Gray'", "Say '  Checking: 3 minutes' 'Gray'", "Say '  Sharing   3 files' 'Gray'", "Say-More ($line.Substring(0, 60) + '...')",
      "Say ('  Last line: ' + $line.Substring(0, 60) + '...') 'Gray'", "Say-More 'Takes 3 - 5 minutes'", "Say-More '3 - 5 minutes'",
      "$cut = $line.Substring(0, 60)\nSay-More \"Last line: $cut...\""]),
    ("live line", ["Write-Host \"`r$n\" -NoNewline", "[Console]::Write(\"`r$n\")", "Write-Host ([char]0x2588)", "Write-Progress -Activity 'Copying'"],
     ["Write-LiveLine \"$n of $all  Copying\""]),
    ("job counter",
     [LOOP % c for c in ('Say-More "[$n/$($all.Count)] $f"', 'Say-More ("[{0}/{1}] {2}" -f $n, $all.Count, $f)', 'Say "  Copying file $n of $total" \'Gray\'',
                         'Say-More "Step $n/$total"', 'Log "$n/$total $f" -More', 'Write-Host "Copying $($n + 1) of $total"')]
     + ["foreach ($f in $all) { $n += 1; Say-More \"$n/$total\" }", "for ($i = 0; $i -lt 9; $i++) { Say-More \"$i of 9\" }", "$all | ForEach-Object { $n++; Say-More \"$n/$total\" }", "Say '  Step 2 of 3: zip' 'Gray'"],
     ['Say "  $used/$size GB used" \'Gray\'', LOOP % 'Say "  $used/$size GB used" \'Gray\'', LOOP % 'Write-LiveLine "$n of $total  Copying"',
      'while ($true) { $page++; Say "  A key opens one. Page $page of $pages" \'Gray\' }']),
    ("closing line reads as progress",
     ["Say \"  $ok of $all\" 'Green'", "Say ('  {0} of {1} copied' -f $ok, $all) 'Green'", "Say \"  $ok of $all files copied.\" 'Yellow'"],
     ["Say '  Completed: 3 copied' 'Green'", "Say ('  {0} of {1} top folders have no matching file' -f $n, $all) 'Yellow'",
      "Say \"  $used of $size GB used on $drive\" 'Gray'"]),
    ("has a short text for the screen", [f"Add-AgentFlag '{X73}'", f"Add-AgentFlag '{X73}' -Short '{X73}'"], [f"Add-AgentFlag '{X73}' -Short '{X72}'", f"Add-AgentFlag \"{X72}$name\""]),
    ("a list starts beside its heading",
     ["Say-More \"Skills: $($names -join ', ')\"", "Say ('  Skills: {0}' -f ($names -join ', ')) 'Gray'", "$all = $names -join ', '\nSay \"  Skills: $all\" 'Gray'",
      'Log "Skills: $(Get-Names $names)"', "Say ('  Skills: ' + ($names -join ', ')) 'Gray'", "Say \"  Skills: $([string]::Join(', ', $names))\" 'Gray'",
      "Say-More 'Skills:'\nforeach ($n in $names) { Say-More $n }", "Say '  Skills:' 'Gray'\nforeach ($n in $names) {\n    $x = $n\n    Say-More \"  $x\"\n}",
      "Say-More 'Skills:'\n$names | ForEach-Object { Say-More $_ }"],
     ["Say-List 'Skills:' $names 'Green'", "Say \"  Close $(Get-Names $names) first\" 'Yellow'", 'Say "  Folder: $folder" \'Gray\'',
      "Say-More 'These files are in both folders, with other content:'\nforeach ($n in $names) { Say-More \"  $n\" }",
      "Say '  Skills: 3' 'Gray'\nforeach ($n in $names) { Say-More $n }", "Say-More 'Drop files here:'\nwhile ($true) { Say-More \"  + $f\" }"]),
    ("a job with failures ends Yellow", ["Say \"  Completed: $ok updated, $bad failed\" $(if ($bad) { 'Red' } else { 'Green' })", "Say '  Completed: 1 copied, 2 failed' 'Green'", "Say '  Completed: 1 copied, 2 could not be copied' 'Green'"],
     ["Say \"  Completed: $ok updated, $bad failed\" $(if ($bad) { 'Yellow' } else { 'Green' })", "Say '  The update stopped' 'Red'"]),
    ("is a neutral fact: Gray", ["Say '  Nothing to copy' 'Green'", "Say \"  A -> ${n}: nothing to copy, all there\" 'Green'"], ["Say '  Nothing to copy' 'Gray'", "Say '  Nothing found that slows this PC' 'Green'", "Say '  Nothing to worry about' 'Green'"]),
    ("a failed save of settings says",
     ["Say \"  Settings not saved: $e\" 'Red'", "Say \"  Could not save the settings: $e\" 'Red'", "$s | Set-Content $SettingsFile -ErrorAction Stop\nSay \"  Could not save the day: $e\" 'Red'", "[System.IO.File]::WriteAllText($SettingsFile, $s)\nSay \"  Could not save the day: $e\" 'Red'"],
     ["Say \"  Could not save settings: $e\" 'Red'", "Say '  Settings stopped' 'Red'"]),
    ("a failed save must be seen", ["$s | ConvertTo-Json | Set-Content -LiteralPath $SettingsFile", "$s | Out-File $SettingsFile"], ["$s | Set-Content $SettingsFile -ErrorAction Stop", "Set-Content $file 'a'"]),
    ("use Say-Cancelled",
     ["Say '  Cancelled.' 'Gray'", "Say '  Cancelled by user.' 'Yellow'", "Say '  Folder unchanged.' 'Gray'", "Say '  Nothing removed.'"],
     ["Say-Cancelled 'Folder unchanged'", "Say '  Nothing to copy' 'Gray'", "Say '  Nothing copied: both folders already match' 'Gray'", "Say '  Kept the 2 newest restore points' 'Gray'"]),
    ("the version shows in the title", ['Say "  Test Tool $Version" \'Gray\'', 'Say-More "Running $Version"', 'Write-Host "v$script:Version"'],
     ["Write-LogLine \"Started (version $Version)\""]),
    ("no 'you' or 'your'", ["Say '  Close your apps' 'Gray'", "$t = @'\nIt is yours\n'@"], ["# your own", "$x = $n -eq 'you'  # not own text"]),
    ("press any key", ["Say-More 'Press any key'", "$t = 'Type it, then Enter'", "Say-More 'Hit Enter to go on'", "Say-More 'Press the Enter key'", "Say-More 'Press [Enter] when ready'",
      "$t = 'Type it, then enter.'"],
     ["Say-More 'Open Receive there, then enter the code shown'", "Say-More 'Press and hold the power button'", "Write-LiveLine 'Waiting, any key stops'"]),
    ("an output file is named", ["$out = \"filemap $env:COMPUTERNAME $Stamp\"", "$out = \"$(if ($a) { 'Find Files' } else { 'filemap' }) $pc $Stamp.txt\"", "$out = \"report-sync $(Get-Date -Format 'yyyyMMdd-HHmm').txt\""],
     ["$out = \"$(if ($a) { 'Find Files' } else { 'List Files' }) $pc $Stamp\"", "$out = \"Report FileSync $(Get-Date -Format 'yyyyMMdd-HHmm').txt\"", "$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'\n$out = \"$dir $stamp\""]),
    ("one sentence ends without a full stop",
     ["Say '  Nothing removed.' 'Gray'", "Say-More 'Drop files here (or a folder).'", "Say-Cancelled 'Kept.'", "Log \"$name not installed.\" 'Red'", "$t = 'No log yet.'\nSay \"  $t\" 'Gray'",
      "Say '  Type a number, e.g. 500.' 'Yellow'", "Say-More '1. Plug in the phone.'", "throw 'the plan is empty.'", "$a = @{ x = @{ Say = 'Full'; Do = 'Restart now (Start > Restart).' } }",
      "$note = @{ Text = \"$name on$v, but the download failed.\"; Color = 'Yellow' }", "Show-ReportResult $path $advice 'one' 'many' @('No problems found.')", "Read-Confirm 'Everything is erased.'", "Say-List 'Skills.' $names", "Say-Above 'It works in a new window.'"],
     ["Say '  Nothing found' 'Gray'", "Say '  Cannot open it. Try again.' 'Yellow'", "Say-More '1. Plug in the phone'", "Say-More '... and 3 more'", "Say \"  Not saved: $($_.Exception.Message)\" 'Red'", "throw 'the download failed. Try again.'",
      "Add-AgentLine 'None.'", "Write-LogLine 'Recycle Bin kept.'", "$a = @{ Do = 'Restart. If it stays, ask IT.' }", "$dir = @{ Text = 'a.b' }"]),
    ("two or more sentences keeps its full stops",
     ["Say '  Cannot open it. Try again' 'Yellow'", "Read-Confirm 'Close them? Save open work first'", "Read-Key 'Go on? It takes long [y/N]' 'yn' 'n'", "Say \"  Completed: $ok updated. Check the connection (again)\" 'Yellow'"],
     ["Read-Confirm 'Close them? Save open work first.'", "Read-Ask 'Split into how many MB? (0 = never) [500]'; $script:AskBack", "Say \"  Running. Folder: $path\" 'Gray'", "Say '  Restart when done. Start it now?' 'Gray'"]),
    ("ask with Read-Ask",
     ["$a = Read-Host 'Port'", "$a = [Console]::ReadLine()", "$k = [Console]::ReadKey($true)", "$a = $Host.UI.ReadLine()", "$k = $Host.UI.RawUI.ReadKey('NoEcho')",
      "$Host.UI.PromptForChoice('a', 'b', $c, 0)", 'Say "  $(Read-Host)" \'Gray\'', "Remove-Item $a -Confirm:$true", "Get-Credential", "pause", "cmd /c pause",
      "$a = [System.Console]::ReadLine()"],
     ["$a = Read-Ask 'Port'", "if ([Console]::KeyAvailable) { [void][Console]::ReadKey($true) }", "$null = [Console]::ReadKey($true)", "$t = 'Read-Host'", "# Read-Host",
      "$r = New-Object IO.StreamReader $log\n$first = $r.ReadLine()", "cmd /c exit"]),
    ("shows its default", ["Read-Key 'Go on?' 'yn' 'n'", 'Read-Key "Open [$name]?" \'yn\' \'n\'', "Read-Ask 'Go on? y/n'", "Read-Ask 'Go on (Y/N)'", "Read-Ask 'Go on? [y/n]'"],
     ["Read-Key 'Go on? [y/N]' 'yn' 'n'", "Read-Key 'Side? (a or b)' 'ab' 'a'", "Read-Confirm 'Delete it?'"]),
    ("the one Enter picks", ["Read-Key 'Go on? [y/N]' 'yn' 'y'", "Read-Key 'Go on? [Y/n]' 'yn' 'n'"], ['Read-Key "Next ${n}? [Y/n]" \'yn\' \'y\'']),
    ("needs Enter: Read-Confirm", ["Read-Key 'Delete the old copies? [y/N]' 'yn' 'n'", "Confirm-Action 'Replace 3 files?' 'a'", "Read-Key -Prompt 'Erase it? [y/N]' -Valid 'yn' -Default 'n'",
      "Read-Key 'The old archive will be deleted. Continue? [y/N]' 'yn' 'n'"],
     ["Confirm-Action 'Replace 3 files?' 'a' -Critical", "Confirm-Action 'Copy 3 files?' 'a'", "Read-Key 'Format the report as a table? [y/N]' 'yn' 'n'",
      "Read-Key 'Use the removable drive? [y/N]' 'yn' 'n'", "Read-Key 'Show removed files? [y/N]' 'yn' 'n'"]),
    ("leave out how to cancel",
     ["Read-Ask 'Folder (blank = menu)' -Blank; $script:AskBack", "Read-Ask 'Folder (blank = main menu)'; $script:AskBack", "Read-Ask 'Folder, leave empty to go back'",
      "Say-More 'Leave blank to cancel'", "Read-Ask 'Folder (blank = back)'; $script:AskBack", "Read-Ask 'Folder (blank = exit)'; $script:AskBack",
      "Read-Ask 'PC name (leave blank to return)'"],
     ["$a = Read-Ask 'Folder (blank = Downloads)'\nif ($script:AskBack) { return }"]),
    ("Back would count as the blank answer", ["$a = Read-Ask 'Folder (blank = Downloads)'\n$b = 1\n$c = 1\n$d = 1\n$e = 1"],
     ["$a = Read-Ask 'Folder (blank = keep)'", "$a = Read-Ask \"Port [$port]\"\nif (-not $a) { Say-Cancelled 'Port unchanged'; return }"]),
    ("without leading spaces", ["Read-Ask '  Port'"], ["Read-Ask 'Port'"]),
    # What the helpers draw, how a script ends, titles
    ("menu options use Write-Option", ["Say \"    1  -  Zip\"", "Say-More '1 - Zip'", "Say-More '[1] Zip'", "Write-Host '  0  Exit'"],
     ["Say-More '  1. Open Settings'", "Say '  3 drives found' 'Green'"]),
    ("draws the prompt", ["Read-Ask 'Choose 1-3'", "Write-Host '  Choose 0-3: '", "Read-Ask 'Select an option'", "Read-Ask 'Option'"],
     ["Read-Ask 'Choose a folder'", "Say-More 'Option 2 copies the missing files'"]),
    ("Exit ends the script", ["[Environment]::Exit(0)", "exit", "if ($a) { exit 1 }", "Stop-Process -Id $PID", "$Host.SetShouldExit(0)"],
     ["if ($RunMode) { exit 0 }", "return", "Stop-Process -Id $p.Id", "$exit = $true", "'exit'", "$r = @{ Exit = $p.ExitCode }"]),
    ("a title is the full path",
     ["Write-Banner 'Settings'", "$t = 'Settings'\nWrite-Banner $t", "Write-Banner \"Tool > $name\"", "Show-Page 'Settings'"],
     ["Write-Banner \"Test Tool > $name\"", "$top = 'Test Tool > Settings'\nWrite-Banner $top", "Write-Banner \"$name\"", "Show-Page 'Test Tool > Settings'"]),
    ("a row named Back", ["Write-Option '--' 'Drives'\nWrite-Option 'a' $name\n$k = Read-Menu"], []),
    ("never write a profile like this",
     ["Set-Content $PROFILE 'a'", "$p = $PROFILE.CurrentUserAllHosts\nAdd-Content -LiteralPath $p -Value 'a'", "'a' | Out-File $PROFILE", "'a' > $PROFILE", "[IO.File]::WriteAllText($PROFILE, 'a')"],
     ["Get-Content $PROFILE", "Set-Content $file 'a'", "Set-Content (Join-Path $profileDir 'a.txt') 'a'", "Add-ProfileLine 'a'", "[IO.File]::WriteAllText($PROFILE, 'a', $encoding)"]),
    ("with the ? in its name", ["Read-Confirm \"Remove $name?\"", "$t = \"$name? [y/N]\""], ["Read-Confirm \"Remove ${name}?\"", "if ($?) { return }", "$t = '$name?'"]),
    ("Split-Path -LiteralPath", ["Split-Path -LiteralPath $p -Parent", "Say-More \"$(Split-Path -Leaf -LiteralPath $p)\""], ["Split-Path -Path $p -Leaf", "Split-Path -LiteralPath $p"]),
    ("Missing closing", ["if ($a {"], []),
]

SHORT = "Write-Option '2' \"Shortcut|[$short]  tool\""
COPY = "Write-Option '1' 'Copy (one way)'"
PORT = "Write-Option '1' \"Port|$port\""
SETTINGS = "Write-Option '4' 'Settings'"
LAST = f"{SETTINGS}\n    Write-Option '5' \"Shortcut|[$short]  tool\""
BACK = "Write-Option '3' 'Back'"
MENUS = [       # (old, new) in TOOL
    ("the shortcut block and a Shortcut row",
     [(SHORT, "Write-Option '2' 'Speed|9'"), ("'2' { Switch-Shortcut }", "'2' { Set-Speed }"), ("# >>> shortcut\n# <<< shortcut\n", "")], [("", "")]),
    ("the Shortcut row is", [(SHORT, f"Write-Option '2' {r}") for r in ('"Shortcut|$short"', '"Shortcut|[$short]  other"', '"Shortcut: [$short]"', "'Shortcut'")], []),
    ("Shortcut is the last row", [(COPY, "Write-Option '1' \"Shortcut|[$short]  tool\"")],
     [(SETTINGS, LAST), (SETTINGS, LAST + "\n    if ($restart) { Write-Option '6' 'Restart now' }")]),
    ("a Settings menu with only Shortcut", [(PORT, "")], []),
    ("a row is 'label|value'",
     [(PORT, f"$pw = if ($p) {{ 'saved' }} else {{ 'not set' }}\n        Write-Option '1' {r}") for r in (
         '"Port|[$pw]"', "'Port|[8080]'", "'Port|(8080)'", '"Port: $port"', "'Port: 8080'", "'Port   8080'", '"Port [$port]"', '"Port ($port)"', "('Port'.PadRight(9) + $port)")],
     [(COPY, "Write-Option '1' 'Copy (one way)|A -> B (2)'"), ("\"Stay awake|[$awake]\"", "'Stay awake|[off]'")]),
    ("named for the thing", [(PORT, f"Write-Option '1' \"{v} port|$port\"") for v in ("Set", "Change", "Choose")], []),
    ("Read-Menu draws 0 Exit", [(SETTINGS, f"{SETTINGS}\n    Write-Option '9' 'Exit'"), (BACK, f"{BACK}\n        Write-Option '4' \"Main menu\"")], []),
    ("a row named Back", [(BACK, ""), (BACK, "Write-Option '3' 'Return'"), (BACK, "Write-Option '3' 'Back to menu'")], [(BACK, "Write-Option '<' 'Back'")]),
    ("one status line above it", [(COPY, "Say '  2 found' 'Gray'\n    Say '  1 is new' 'Yellow'\n    " + COPY)],
     [(COPY, "Say '  2 found' 'Gray'\n    Say-More '1 is new'\n    " + COPY), (COPY, "if ($a) { Say '  2 found' 'Gray' }\n    Say '  1 is new' 'Yellow'\n    " + COPY)]),
    ("Title Case", [("Test Tool", "Test tool"), ("Test Tool", "TEST TOOL")], [("Test Tool", "Add-in Setup for USB")]),
    ("repeats the name of the row", [("@{ '1' = 'Port';", "@{ '1' = 'Number';"), ("'Test Tool > Stay awake'", "'Test Tool > Awake'"), ("'Test Tool > Copy'", '"Test Tool > Copying $name"')],
     [("'Test Tool > Copy'", "'Test Tool > Copy (one way)'"), ("'Test Tool > Copy'", '"Test Tool > C$name"')]),
    ("a setting stops on its own screen", [("if ((Read-Footer -Stay) -eq '0') { return", "if ((Read-Footer) -eq '0') { return")], []),
    ("an on/off row stops", [("if ((Read-Footer -Stay) -eq '0') { break }", "if ((Read-Footer) -eq '0') { break }"), ("[void](Read-Footer -Stay)", "[void](Read-Footer)")],
     [("[void](Read-Footer -Stay)", "[void](Read-Footer -Stay:($choice -ne '1'))")]),
    ("no message after a switch or a setting",
     [("function Get-State", "function Switch-Awake { Say '  Awake' 'Gray' }\nfunction Get-State"), ("function Get-State", "function Set-Port { Log 'Port saved' 'Green' }\nfunction Log($m, $c) { Say \"  $m\" $c }\nfunction Get-State"),
      ("function Get-State", "function Switch-Weekly { Add-Task }\nfunction Add-Task { Say \"  Weekly update on. Next run: $next\" 'Green' }\nfunction Get-State"),
      ("'1' { Set-Port }", "'1' { Set-Port; Say '  Port saved' 'Green' }")],
     [("function Get-State", "function Switch-Awake { Say '  Could not turn on' 'Red' }\nfunction Copy-All { Say '  Completed: 3 copied' 'Green' }\nfunction Get-State")]),
    ("keeps the picked row highlighted", [("Read-Menu $last", "Read-Menu"), ("Read-Menu $k", "Read-Menu")], []),
    ("end the result with Read-Footer", [("Read-Footer", "Read-Result")], []),
    ("needs a main title", [("Write-Banner 'Test Tool'", "Write-Banner 'Test Tool > Main'")], []),
    ("the menukey block's functions without its markers", [("# >>> menukey\n# <<< menukey\n", "")], []),
    ("needs the say and menukey block above it", [("# >>> say\n", "if (-not (Test-Admin)) { Start-Elevated $ScriptUrl; return }\n# >>> say\n")],
     [("\nSet-WindowRight", "\nif (-not (Test-Admin)) { Start-Elevated $ScriptUrl; return }\nSet-WindowRight"), ("# >>> say\n", "function Start-Test { Start-Elevated $ScriptUrl }\n# >>> say\n")]),
    ("needs the menukey block above it", [("# <<< say\n", "# <<< say\nStart-Elevated $ScriptUrl\n")], []),
    ("the progress block's functions without its markers", [("# >>> progress\n# <<< progress\n", "Invoke-Step 'a' 'b'\n")], [("Copy-All", "Invoke-Step 'a' 'b'")]),
    ("no 'you' or 'your'", [("Purpose: Test", "Purpose: Your")], []),
]

BLOCKS = [      # (block, code) of sync-codes.sh
    ("line 4: tag written by hand", [("elevate", "function Start-Elevated {\nWrite-Host '[INFO] Asking' }")], []),
    ("line 4: no message after a switch", [("shortcut", "function Switch-Shortcut {\nSay \"  Shortcut added$v\" 'Green' }")], []),
    ("line 3: text on screen has no 'you'", [("elevate", "Say '  Asks for your yes' 'Gray'")], []),
    ("", [], [("say", "function Say($m) { Write-Host \"[ OK ] $m\" }"), ("menukey", "function Read-Ask { Write-Host '  1  Zip'; $k = [Console]::ReadKey($true); Read-Host }"),
              ("progress", "function Write-StepResult($Label) { Write-Host '[ OK ]' -NoNewline; Write-Host (' {0}' -f $Label) }\nWrite-StepResult 'a'"),
              ("elevate", "function Start-Elevated { [Environment]::Exit(0) }")]),
]


class Screens(unittest.TestCase):
    """The checks of lint-screens.py."""

    def test_every_check(self):
        cases = []                                          # (what the lint says or None, mistake, file)
        with tempfile.TemporaryDirectory() as tmp:
            def add(says, what, name, text):
                f = Path(tmp) / str(len(cases)) / name
                f.parent.mkdir()
                f.write_text(text)
                cases.append((says, what, str(f)))
            for table, name, build in (
                    (SNIPPETS, "tool.ps1", lambda code: SMALL.replace("CODE", code)),
                    (MENUS, "tool.ps1", lambda change: TOOL.replace(*change)),
                    (BLOCKS, "sync-codes.sh", lambda b: f"#!/usr/bin/env bash\n# your\nBLOCK_{b[0]}=$(cat <<'BLOCK'\n{b[1]}\nBLOCK\n)\necho 'your [INFO] a...'\n".replace("# your\n", ""))):
                for says, mistakes, correct in table:
                    for what in mistakes + correct:
                        self.assertTrue(table is not MENUS or what[0] in TOOL, what)
                        add(says if what in mistakes else None, what, name, build(what))
            add("no 'you'", "python", "a.py", '#!/usr/bin/env python3\n"""your"""\nprint("your file")  # you\n')
            add(None, "python", "b.py", '#!/usr/bin/env python3\n"""your"""\nprint("file")  # you\n')
            found = screens.problems([f for _, _, f in cases])
        for says, what, f in cases:
            with self.subTest(says=says, code=what):
                text = "\n".join(f"line {n}: {t}" for n, t in sorted(found[f]))
                self.assertIn(says, text) if says else self.assertEqual(text, "")


APP = HEAD + "Set-WindowRight\nWrite-Banner 'Test Tool'\n"
BAT = "@echo off\n:: Purpose: Test\n:: " + "=" * 76 + "\n:: Note: a\n:: " + "=" * 76 + "\necho a\n"
PYTHON = f"#!/usr/bin/env python3\n# Purpose: Test\n{FENCE}\nprint(1)\n"
BASH = f"#!/usr/bin/env bash\n# Purpose: Test\n{FENCE}\n# Usage:\n#   a.sh   test\n{FENCE}\necho a\n"
IP = "192.168." + "1.20"
FILES = [       # (file, correct text, old, new, what the lint says)
    ("apps/a.ps1", APP, "", "", ""),
    ("apps/b.ps1", APP, "main/apps/b.ps1?$", "main/apps/other.ps1?$", "bootstrap (line 1) is wrong"),
    ("apps/c.ps1", APP, "# irm ", "# run ", "line 1 must be the bootstrap"),
    ("apps/d.ps1", APP, "\nSet-WindowRight\n", "\n", "needs the layout block"),
    ("apps/e.ps1", APP, "# Purpose: ", "# About: ", "line 2 must be '# Purpose"),
    ("apps/f.ps1", APP, FENCE, "#", "line 3 must be the header fence"),
    ("apps/g.ps1", APP, FENCE, FENCE + "\n# Usage: a", "header comment block must end with a fence"),
    ("apps/h.ps1", APP, "$ScriptUrl = ", "$Url = ", "needs $ScriptUrl ="),
    ("apps/i.ps1", APP, "'2027.01.01.1'", "'1.2'", "needs $Version ="),
    ("apps/j.ps1", APP, "# <<< shortcut\n", "", "markers are not balanced"),
    ("apps/k.ps1", APP, "# >>> say\n# <<< say\n", "", "needs the say block"),
    ("apps/l.ps1", APP, "Set-WindowRight", "# caf\u00e9\nSet-WindowRight", "non-ASCII characters"),
    ("apps/m.ps1", APP, "Set-WindowRight", "# \\\\files01\\audit\nSet-WindowRight", "line 16: UNC path"),
    ("apps/n.ps1", APP, "Set-WindowRight", f"# {IP}\nSet-WindowRight", "line 16: LAN address"),
    ("apps/o.ps1", APP, "Set-WindowRight", "Set-WindowRight\nLog 'a\nSay 'Waiting...' 'Gray'", "line "),
    ("apps/p.ps1", APP, "Set-WindowRight", "Set-WindowRight\nSay '  Waiting...' 'Gray'", "line 17: a wait shows the live line"),
    ("apps/two-words.ps1", APP, "", "", "name must be one lowercase word"),
    ("apps/a.json", "{}\n", "", "", ""),
    ("apps/alone.json", "{}\n", "", "", "apps/ holds scripts only"),
    ("loose.ps1", "", "", "", "scripts belong in apps/"),
    ("apps/a.cmd", BAT, "", "", ""),
    ("apps/b.cmd", BAT, "@echo off", "rem", "line 1 must be '@echo off'"),
    ("apps/c.cmd", BAT, ":: Purpose", ":: About", "line 2 must be ':: Purpose"),
    ("apps/e.cmd", BAT, "\r\n", "\n", "needs CRLF line endings"),
    ("apps/a.py", PYTHON, "", "", ""),
    ("apps/b.py", PYTHON, "#!/usr/bin/env python3", "#!/usr/bin/python3", "line 1 must be '#!/usr/bin/env python3'"),
    ("apps/c.py", PYTHON, "# Purpose", "# About", "line 2 must be '# Purpose"),
    ("apps/d.py", PYTHON, "print(1)", "print(1", "python syntax error"),
    ("apps/e.py", PYTHON, "print(1)", "print('Press Enter')", "never write 'press Enter'"),
    ("scripts/a.sh", BASH, "", "", ""),
    ("scripts/b.sh", BASH, "echo a", "if", "bash syntax error"),
    ("scripts/c.sh", BASH, "echo a", "cd $1", "shellcheck warnings"),
    ("scripts/d.sh", BASH, "# Purpose", "# About", "line 2 must be '# Purpose"),
    ("scripts/e.sh", BASH, "# Usage:", "# Use:", "line 4 must be '# Usage:'"),
    ("scripts/f.sh", BASH, "test\n", "test\n#                 more of it\n", "Usage entries must be one line each"),
    ("README.md", "`\\\\server\\share`, 10.0.0.0/8, 10.0.19041.1\n", "", "", ""),
    ("AGENTS.md", "a\n", "a", f"{IP}, \\\\files01\\audit", "line 1: LAN address"),
]


class Lint(unittest.TestCase):
    """lint.sh in a small copy of the repo."""

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.repo = Path(tmp.name)
        shutil.copytree(ROOT / "scripts", self.repo / "scripts", ignore=shutil.ignore_patterns("__pycache__"))
        (self.repo / "apps").mkdir()

    def write(self, name, text):
        text = text.replace("apps/tool.ps1", name)
        (self.repo / name).write_bytes((text.replace("\n", "\r\n") if name.endswith(".cmd") else text).encode())

    def lint(self, *args):
        r = subprocess.run(["bash", "scripts/lint.sh", *args], cwd=self.repo, text=True, capture_output=True)
        return r.returncode, r.stdout + r.stderr

    def test_every_check(self):
        for name, text, *_ in FILES:
            if (self.repo / name).name not in ("two-words.ps1", "alone.json", "loose.ps1"):
                self.write(name, text)
        code, text = self.lint("--fix")
        self.assertEqual((code, text.splitlines()[-1]), (0, "[ OK ] All scripts pass."), text)
        # Blocks emptied again: what follows is about one line each
        for name, text, old, new, _ in FILES:
            self.write(name, text)
            data = (self.repo / name).read_bytes().decode()
            self.assertIn(old, data, name)
            (self.repo / name).write_bytes((data.replace(old, new) if old else data).encode())
        code, text = self.lint()
        self.assertEqual(code, 1, text)
        for name, _, _, _, says in FILES:
            with self.subTest(name=name, says=says):
                mine = [l for l in text.splitlines() if l.startswith(f"[FAIL] {name}: ")]
                self.assertTrue(any(says in l for l in mine) if says else not mine, mine)
        self.assertIn("[FAIL] scripts/sync-codes.sh: shared blocks out of sync", text)
        self.assertIn("[FAIL] apps/index.json: ", text)

    def test_a_check_that_stops_is_a_problem(self):
        (self.repo / "scripts/lint-facts.ps1").write_text("exit 1\n")
        self.write("apps/a.ps1", APP)
        self.assertIn("the check of the PowerShell code stopped", self.lint()[1])


if __name__ == "__main__":
    unittest.main()

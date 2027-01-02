#!/usr/bin/env python3
# Purpose: Tests of scripts/lint.sh and lint-screens.py: each check finds the planted mistake and passes the correct form
# =============================================================================
# Usage:
#   python3 -m unittest discover -s tests
# =============================================================================

import importlib.util
import os
import re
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
# A small script that keeps to every rule; lint.sh --fix fills its blocks
TOOL = f"""# irm "https://github.com/therepos/windows/raw/main/apps/tool.ps1?$(Get-Random)" | iex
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
# >>> layout
# <<< layout
function Log($msg, $color = 'Gray', [switch]$FileOnly, [switch]$More) {{
    if ($More) {{ Say-More $msg }} elseif (-not $FileOnly) {{ Say "  $msg" $color }}
}}
function Confirm-Action([string]$Prompt, [string]$Title) {{
    Read-Key "$Prompt [y/N, v = view list]" 'ynv' 'n'
}}
function Get-Names($all) {{ ($all | Select-Object -Unique) -join ', ' }}
function Get-State {{ if ($task) {{ '[on]  Sun' }} else {{ '[off]' }} }}
function Show-Settings {{
    $labels = @{{ '1' = 'Port'; '2' = 'Shortcut' }}
    $k = ''
    while ($true) {{
        $short = if (Test-Shortcut) {{ 'on' }} else {{ 'off' }}
        Clear-Host
        Write-Banner 'Test Tool > Settings'
        Write-Option '1' "Port|$port"
        Write-Option '2' "Shortcut|[$short]  tool"
        Write-Option '3' 'Back'
        $k = Read-Menu $k
        if ($k -eq '3') {{ return 'back' }}
        if ($k -eq '0') {{ return 'quit' }}
        Clear-Host
        Write-Banner "Test Tool > Settings > $($labels[$k])"
        switch ($k) {{
            '1' {{ Set-Port }}
            '2' {{ Switch-Shortcut }}
        }}
        if ((Read-Footer -Stay) -eq '0') {{ return 'quit' }}
    }}
}}
# CODE
Set-WindowRight
$last = ''
while ($true) {{
    $awake = if (Test-Awake) {{ 'on' }} else {{ 'off' }}
    Clear-Host
    Write-Banner 'Test Tool'
    Write-Option '1' 'Copy (one way)'
    Write-Option '2' "Stay awake|[$awake]"
    Write-Option '3' "Weekly|$(Get-State)"
    Write-Option '4' 'Settings'
    $choice = Read-Menu $last
    if ($choice -eq '0') {{ break }}
    $last = $choice
    Clear-Host
    if ($choice -eq '4') {{ if (@(Show-Settings) -contains 'quit') {{ break }}; continue }}
    if ($choice -eq '2') {{
        Write-Banner 'Test Tool > Stay awake'
        Switch-Awake
        if ((Read-Footer -Stay) -eq '0') {{ break }}
        continue
    }}
    if ($choice -eq '3') {{ Write-Banner 'Test Tool > Weekly'; Switch-Weekly; [void](Read-Footer -Stay); continue }}
    Write-Banner 'Test Tool > Copy'
    Copy-All
    if ((Read-Footer) -eq '0') {{ break }}
}}
"""


class ScreenCase(unittest.TestCase):
    def says(self, src, path="apps/tool.ps1"):
        return [p.partition(": ")[2] for p in screens.problems(path, src)]

    def add(self, code):
        """What the check says about the script with this code in a function of its own."""
        return self.says(TOOL.replace("# CODE", "function Test-It($names) {\n" + code + "\n}"))

    def change(self, old, new):
        """What the check says about the script with one place changed."""
        self.assertEqual(TOOL.count(old), 1, old)
        return self.says(TOOL.replace(old, new))

    def bad(self, text, *codes):
        for code in codes:
            with self.subTest(bad=code):
                self.assertIn(text, "\n".join(self.add(code)))

    def good(self, *codes):
        for code in codes:
            with self.subTest(good=code):
                self.assertEqual(self.add(code), [])


class Messages(ScreenCase):
    def test_the_sample_passes(self):
        self.assertEqual(self.says(TOOL), [])

    def test_a_message_or_question_is_at_most_72_characters(self):
        long = "x" * 73
        self.bad("keep it to 72", f"Say '  {long}' 'Gray'", f"Log '{long}'", f"Say-Cancelled '{long}'", f"Confirm-Action '{long}' 'a'",
                 f"Confirm-Action -Title 'a' -Prompt '{long}'", f"Read-Confirm '{long}'", f"Say ('  {long[:40]}' + '{long[40:]}') 'Gray'",
                 f"Say (\"  {long} {{0}}\" -f $n) 'Gray'", f"$m = '{long}'\nSay \"  $m\" 'Gray'", f'Say "  {long}$(if ($a) {{ "b" }})" \'Gray\'',
                 f"Say-List '{long}' $names")
        self.good(f"Say '  {long[1:]}' 'Gray'", f"Log \"{long[1:]}$(Get-Path $name)\"", f"Say ('  {long[1:]}{{0:N0}}' -f $n) 'Gray'",
                  f"Log '{long}' -FileOnly", f"Say-More '{long}'", f"if ($RunMode) {{ Log '{long}' 'Red'; exit 1 }}")

    def test_only_say_writes_a_tag(self):
        self.bad("tag written by hand", "Write-Host '[ OK ] Saved'", "Say '  [DONE] Saved' 'Green'", 'Write-Host "[INFO] a"', "Say '  [!] Saved' 'Green'",
                 "$m = '[WARN] a'", "Log '[NOTE] a'")
        self.good("# [ OK ] in a comment", "Say '  Saved [2]' 'Green'")

    def test_the_text_does_not_repeat_its_tag(self):
        self.bad("repeats its tag", "Say '  Failed: no disk' 'Red'", "Say '  Success: saved' 'Green'", "Say '  An error occurred' 'Red'",
                 "Log 'FAILED to save' 'Red'", "Log \"$name FAILED\" 'Red'", 'Say "  Done." \'Green\'', "Log 'Warning: a' 'Yellow'")
        self.good("Say '  Completed: 3 updated, 1 failed' 'Yellow'", "Say '  Skipped.' 'Gray'", "Log 'Skipped: open in a window.' 'Yellow'",
                  "Say '  Errors are in the log' 'Gray'")

    def test_other_text_goes_through_say_more(self):
        self.bad("Say-More", "Write-Host 'Plain'", "Write-Host 'Plain' -ForegroundColor Cyan", "Say 'Heading'", "Say '    typed' 'Gray'",
                 "Say '  plain' 'White'", "Log 'plain' 'DarkGray'", "$pad = '       '\nWrite-Host \"${pad}item\"", "$pad = '      '\nSay \"$pad$item\" 'Gray'",
                 "Say-More 'text' 'Gray'")
        self.good("Say-More 'Heading'\nSay-More '  - item'", "Write-Host ''", "Say ''", "Say-More $path -Whole", "Say-More 'a' -NoNewline\nWrite-Host ' b' -NoNewline",
                  "$t = '  kept'\nif ($t) { Say $t 'Gray' }")

    def test_a_wait_has_no_dots(self):
        self.bad("a wait shows the live line", "Say '  Searching...' 'Gray'", "Log 'Searching...'", "Say-More 'Searching...'", 'Log "Installing $name..."')
        self.good("Write-LiveLine 'Searching'", "Say-More '... and 3 more'", "Say '  Installing 7-Zip' 'Gray'")

    def test_one_live_line_and_no_counters(self):
        self.bad("live line", "Write-Host \"`r$n\" -NoNewline", "Write-Host ([char]0x2588)", "Write-Progress -Activity 'Copying'")
        self.bad("job counter", 'Say-More "[$n/$($all.Count)] $name"', 'Say-More ("[{0}/{1}] {2}" -f $n, $all, $name)', 'Say "  ($n of $all) $name" \'Gray\'',
                 'Log "$n/$all $name" -More')
        self.good('Write-LiveLine "$n of $all  Copying"', 'Say "  $n of $all folders have no file" \'Gray\'', 'Say-More "$a / b"')

    def test_a_list_stands_beside_its_heading(self):
        self.bad("a list starts beside its heading", "Say-More \"Skills: $($names -join ', ')\"", "Say ('  Skills: {0}' -f ($names -join ', ')) 'Gray'",
                 "$all = $names -join ', '\nSay \"  Skills: $all\" 'Gray'", 'Log "Skills: $(Get-Names $names)"', "Say ('  Skills: ' + ($names -join ', ')) 'Gray'",
                 "Say-More 'Skills:'\nforeach ($n in $names) { Say-More $n }", "Say '  Skills:' 'Gray'\nforeach ($n in $names) {\n    $x = $n\n    Say-More \"  $x\"\n}",
                 "Say-More 'Skills:'\n$names | ForEach-Object { Say-More $_ }")
        self.good("Say-List 'Skills:' $names 'Green'", "Say \"  Close $(Get-Names $names) first\" 'Yellow'", 'Say "  Folder: $folder" \'Gray\'',
                  "Say-More 'These files are in both folders, with other content:'\nforeach ($n in $names) { Say-More \"  $n\" }",
                  "Say '  Skills: 3' 'Gray'\nforeach ($n in $names) { Say-More $n }")

    def test_a_no_goes_through_say_cancelled(self):
        self.bad("use Say-Cancelled", "Say '  Cancelled.' 'Gray'", "Say '  Folder unchanged.' 'Gray'", "Say '  Nothing removed.'")
        self.good("Say-Cancelled 'Folder unchanged.'", "Say '  Nothing to copy.' 'Gray'")

    def test_the_version_is_in_the_title_only(self):
        self.bad("the version shows in the title", 'Say "  Test Tool $Version" \'Gray\'', 'Say-More "Running $Version"', 'Write-Host "v$script:Version"')
        self.good("Write-LogLine \"Started (version $Version)\"")

    def test_no_you_or_your(self):
        self.bad("no 'you' or 'your'", "Say '  Close your apps' 'Gray'", "$t = @'\nIt is yours\n'@")
        self.good("# your own", "$x = $n -eq 'you'  # not own text")
        self.assertIn("no 'you' or 'your'", "\n".join(self.says(TOOL.replace("Purpose: Test", "Purpose: Your"))))
        self.assertEqual(len(self.says('#!/usr/bin/env python3\n"""your"""\nprint("your file")  # you\n', "apps/a.py")), 1)


class Questions(ScreenCase):
    def test_only_the_helpers_ask(self):
        self.bad("ask with Read-Ask", "$a = Read-Host 'Port'", "$a = [Console]::ReadLine()", "$k = [Console]::ReadKey($true)", "$a = $Host.UI.ReadLine()",
                 "$Host.UI.PromptForChoice('a', 'b', $c, 0)", 'Say "  $(Read-Host)" \'Gray\'', "Remove-Item $a -Confirm:$true", "Get-Credential", "pause")
        self.good("$a = Read-Ask 'Port'", "if ([Console]::KeyAvailable) { [void][Console]::ReadKey($true) }", "$t = 'Read-Host'", "# Read-Host")

    def test_a_yes_no_question_shows_the_default_enter_picks(self):
        self.bad("shows its default", "Read-Key 'Go on?' 'yn' 'n'", 'Read-Key "Open [$name]?" \'yn\' \'n\'', "Read-Ask 'Go on? y/n'")
        self.bad("the one Enter picks", "Read-Key 'Go on? [y/N]' 'yn' 'y'", "Read-Key 'Go on? [Y/n]' 'yn' 'n'")
        self.good("Read-Key 'Go on? [y/N]' 'yn' 'n'", 'Read-Key "Next $n? [Y/n]" \'yn\' \'y\'', "Read-Key 'Side? (a or b)' 'ab' 'a'", "Read-Confirm 'Delete it?'")

    def test_the_text_does_not_say_how_to_cancel(self):
        self.bad("leave out how to cancel", "Read-Ask 'Folder (blank = menu)' -Blank; $script:AskBack", "Read-Ask 'Folder (blank = main menu)'; $script:AskBack",
                 "Read-Ask 'Folder, leave empty to go back'", "Say-More 'Leave blank to cancel'")
        self.good("$a = Read-Ask 'Folder (blank = Downloads)'\nif ($script:AskBack) { return }")

    def test_back_is_not_the_blank_answer(self):
        self.bad("Back would count as the blank answer", "$a = Read-Ask 'Folder (blank = Downloads)'\n$b = 1\n$c = 1\n$d = 1\n$e = 1")

    def test_no_spaces_in_front(self):
        self.bad("without leading spaces", "Read-Ask '  Port'")


class Menus(ScreenCase):
    def menu(self, text, old, new):
        with self.subTest(new=new):
            self.assertIn(text, "\n".join(self.change(old, new)))

    def same(self, old, new):
        with self.subTest(new=new):
            self.assertEqual(self.change(old, new), [])

    SHORT = "Write-Option '2' \"Shortcut|[$short]  tool\""
    COPY = "Write-Option '1' 'Copy (one way)'"
    PORT = "Write-Option '1' \"Port|$port\""
    AWAKE = "Write-Option '2' \"Stay awake|[$awake]\""

    def test_a_menu_script_offers_shortcut(self):
        self.menu("the shortcut block and a Shortcut row", self.SHORT, "Write-Option '2' 'Speed|9'")
        self.menu("the shortcut block and a Shortcut row", "'2' { Switch-Shortcut }", "'2' { Set-Speed }")
        self.menu("the shortcut block and a Shortcut row", "# >>> shortcut\n# <<< shortcut\n", "")
        self.assertEqual(self.says(TOOL[:TOOL.index("function Show-Settings")] + "Write-Banner 'Test Tool'\n"), [])    # no menu

    def test_the_shortcut_row(self):
        for row in ('"Shortcut|$short"', '"Shortcut|[$short]  other"', '"Shortcut: [$short]"', "'Shortcut'"):
            self.menu("the Shortcut row is", self.SHORT, f"Write-Option '2' {row}")
        self.menu("Shortcut is the last row", self.COPY, "Write-Option '1' \"Shortcut|[$short]  tool\"")
        row = "Write-Option '4' 'Settings'"
        last = f"{row}\n    Write-Option '5' \"Shortcut|[$short]  tool\""
        self.same(row, last)
        self.same(row, last + "\n    if ($restart) { Write-Option '6' 'Restart now' }")

    def test_settings_hold_more_than_shortcut(self):
        self.menu("a Settings menu with only Shortcut", self.PORT, "")

    def test_a_row_is_a_label_and_a_value(self):
        for row in ('"Port|[$port]"', "'Port|[8080]'", "'Port|(8080)'", '"Port: $port"', "'Port: 8080'", "'Port   8080'", '"Port [$port]"', '"Port ($port)"',
                    "('Port'.PadRight(9) + $port)", '"Port|[$pw]"'):
            with self.subTest(row=row):
                src = TOOL.replace(self.PORT, "$pw = if ($p) { 'saved' } else { 'not set' }\n        $port = '80'\n        Write-Option '1' " + row)
                self.assertIn("a row is 'label|value'", "\n".join(self.says(src)))
        self.same(self.COPY, "Write-Option '1' 'Copy (one way)|A -> B (2)'")
        self.same(self.AWAKE, "Write-Option '2' 'Stay awake|[off]'")

    def test_a_row_with_a_value_is_named_for_the_thing(self):
        for name in ("Set", "Change", "Choose"):
            self.menu("named for the thing", self.PORT, f"Write-Option '1' \"{name} port|$port\"")

    def test_only_read_menu_draws_rows_exit_and_the_prompt(self):
        self.menu("Read-Menu draws 0 Exit", "Write-Option '4' 'Settings'", "Write-Option '4' 'Settings'\n    Write-Option '9' 'Exit'")
        self.menu("no row leads to the main menu", "Write-Option '3' 'Back'", "Write-Option '3' 'Back'\n        Write-Option '4' \"Main menu\"")
        self.bad("menu options use Write-Option", "Say \"    1  -  Zip\"", "Say-More '1 - Zip'", "Say-More '[1] Zip'", "Write-Host '  0  Exit'")
        self.bad("draws the prompt", "Read-Ask 'Choose 1-3'", "Write-Host '  Choose 0-3: '", "Read-Ask 'Select an option'")
        self.good("Say-More '  1. Open Settings'", "Say '  3 drives found' 'Green'", "Read-Ask 'Choose a folder'")

    def test_exit_leaves_the_prompt(self):
        self.bad("Exit ends the script", "[Environment]::Exit(0)", "exit", "if ($a) { exit 1 }", "Stop-Process -Id $PID")
        self.good("if ($RunMode) { exit 0 }", "return", "Stop-Process -Id $p.Id", "$exit = $true", "'exit'")

    def test_every_submenu_has_back(self):
        self.menu("every menu but the main one has Back", "Write-Option '3' 'Back'", "")
        for name in ("Return", "Back to menu", "Cancel"):
            self.menu("the row that goes back is named Back", "Write-Option '3' 'Back'", f"Write-Option '3' '{name}'")
        self.bad("every menu but the main one has Back", "Write-Option '--' 'Drives'\nWrite-Option 'a' $name\n$k = Read-Menu")
        self.good("Write-Option '--' 'Drives'\nWrite-Option 'a' $name\nWrite-Option '<' 'Back'\n$k = Read-Menu")

    def test_a_title_is_the_path_in_title_case(self):
        path = "a title is the full path"
        self.bad(path, "Write-Banner 'Settings'", "$t = 'Settings'\nWrite-Banner $t", "Write-Banner \"Tool > $name\"")
        for title in ("'Settings'", "$t"):      # one problem: the main menu's own title stays the measure
            self.assertEqual(len(self.add(f"$t = 'Settings'\nWrite-Banner {title}")), 1, title)
        self.good("Write-Banner \"Test Tool > $name\"", "$top = 'Test Tool > Settings'\nWrite-Banner $top", "Write-Banner \"$name\"")
        for name in ("Test tool", "TEST TOOL"):
            with self.subTest(name):
                self.assertIn("Title Case", "\n".join(self.says(TOOL.replace("Test Tool", name))))
        self.assertEqual(self.says(TOOL.replace("Test Tool", "Add-in Setup for USB")), [])

    def test_a_title_reaches_the_screen_through_a_function(self):
        show = "function Show-Page($Title) { Clear-Host; Write-Banner $Title }\n"
        for title, count in (("Pages", 1), ("Test Tool > Settings", 0)):
            self.assertEqual(len(self.says(TOOL.replace("# CODE", show + f"Show-Page '{title}'"))), count)

    def test_a_title_repeats_the_row(self):
        text = "a title repeats the name of the row picked"
        self.menu(text, "@{ '1' = 'Port';", "@{ '1' = 'Number';")
        self.menu(text, "'Test Tool > Stay awake'", "'Test Tool > Awake'")
        self.menu(text, "'Test Tool > Copy'", '"Test Tool > Copying $name"')
        self.same("'Test Tool > Copy'", "'Test Tool > Copy (one way)'")
        self.same("'Test Tool > Copy'", '"Test Tool > C$name"')

    def test_a_switch_or_setting_does_not_stop(self):
        self.menu("a setting stops on its own screen", "if ((Read-Footer -Stay) -eq '0') { return 'quit' }", "if ((Read-Footer) -eq '0') { return 'quit' }")
        self.menu("an on/off row stops", "if ((Read-Footer -Stay) -eq '0') { break }", "if ((Read-Footer) -eq '0') { break }")
        self.menu("an on/off row stops", "[void](Read-Footer -Stay)", "[void](Read-Footer)")      # one of two switches
        self.same("[void](Read-Footer -Stay)", "[void](Read-Footer -Stay:($choice -ne '1'))")

    def test_a_menu_remembers_the_row_picked(self):
        text = "keeps the picked row highlighted"
        self.menu(text, "Read-Menu $last", "Read-Menu")
        self.menu(text, "Read-Menu $k", "Read-Menu")


class SharedBlocks(ScreenCase):
    def block(self, name, code):
        return screens.problems("scripts/sync-codes.sh", f"#!/usr/bin/env bash\n# your\nBLOCK_{name}=$(cat <<'BLOCK'\n{code}\nBLOCK\n)\necho 'your [INFO] a...'\n")

    def test_the_source_of_a_block_is_checked_with_its_own_line(self):
        found = self.block("elevate", "function Start-Elevated {\n    Write-Host '[INFO] Asking...' -ForegroundColor Gray\n}")
        self.assertEqual([f.split(":")[0] for f in found], ["scripts/sync-codes.sh|line 5"] * 2)
        self.assertEqual(len(self.block("elevate", "Say '  Asks for your yes' 'Gray'")), 1)

    def test_the_blocks_that_draw_and_the_named_exceptions_pass(self):
        self.assertEqual(self.block("say", "function Say($m) { Write-Host \"[ OK ] $m\" }"), [])
        self.assertEqual(self.block("menukey", "function Read-Ask { Write-Host '  1  Zip'; [Console]::ReadKey($true); Read-Host }"), [])
        self.assertEqual(self.block("progress", "function Write-StepResult { Write-Host '[ OK ]' -NoNewline; Write-Host (' {0}' -f $a) }"), [])
        self.assertEqual(self.block("elevate", "function Start-Elevated { [Environment]::Exit(0) }"), [])


class Lint(unittest.TestCase):
    """lint.sh in a small copy of the repo; pwsh and shellcheck are slow and not what these tests are about."""

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.repo = Path(tmp.name) / "repo"
        shutil.copytree(ROOT / "scripts", self.repo / "scripts", ignore=shutil.ignore_patterns("__pycache__"))
        (self.repo / "apps").mkdir()
        bin_dir = Path(tmp.name) / "bin"
        bin_dir.mkdir()
        for tool in ("pwsh", "shellcheck"):
            (bin_dir / tool).write_text("#!/bin/sh\nexit 0\n")
            (bin_dir / tool).chmod(0o755)
        self.env = {**os.environ, "PATH": f"{bin_dir}:{os.environ['PATH']}"}
        self.tool = self.repo / "apps/tool.ps1"
        self.tool.write_text(TOOL)

    def lint(self, *args):
        r = subprocess.run(["bash", "scripts/lint.sh", *args], cwd=self.repo, env=self.env, text=True, capture_output=True)
        return r.returncode, r.stdout + r.stderr

    def test_lint_runs_the_check_on_scripts_and_blocks(self):
        # Problems of the shared blocks are for the lint itself: here they are the ones it starts with
        known = len(screens.problems("scripts/sync-codes.sh", (ROOT / "scripts/sync-codes.sh").read_text()))
        code, text = self.lint("--fix")
        self.assertEqual((code, text.count("[FAIL]")), (bool(known), known), text)
        self.tool.write_text(self.tool.read_text().replace("# CODE", "function Test-It { Log 'Waiting...' }"))
        sync = self.repo / "scripts/sync-codes.sh"
        sync.write_text(re.sub(r"(BLOCK_downloads=.*\n)", r"\1Write-Host 'plain'\n", sync.read_text()))
        code, text = self.lint()
        self.assertEqual((code, text.count("[FAIL]")), (1, known + 2), text)
        self.assertIn("[FAIL] apps/tool.ps1: line", text)

    def test_a_check_that_stops_is_a_problem(self):
        (self.repo / "scripts/lint-screens.py").write_text("raise SystemExit(1)\n")
        self.assertIn("the check of what scripts show stopped", self.lint()[1])


if __name__ == "__main__":
    unittest.main()

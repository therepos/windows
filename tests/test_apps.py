#!/usr/bin/env python3
# Purpose: Tests of the scripts: their own functions run in pwsh, with stand-ins for Windows
# =============================================================================
# Usage:
#   python3 -m unittest discover -s tests
# =============================================================================
"""run() loads the functions of a script, without running the script, then runs the code of the test: first its stand-ins,
then the function under test. What Write-Host shows is the result, colours left out."""

import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
LOAD = """
$tree = [Management.Automation.Language.Parser]::ParseFile('%s', [ref]$null, [ref]$null)
foreach ($f in $tree.EndBlock.Statements) { if ($f -is [Management.Automation.Language.FunctionDefinitionAst]) { . ([scriptblock]::Create("$f")) } }
$script:LiveFrame = 0
function Start-Sleep { }
function Get-ConsoleWidth { 79 }
"""
COLOURS = "function Write-Host($Text, $ForegroundColor, $BackgroundColor, [switch]$NoNewline) { [Console]::Write($(if ($ForegroundColor -and \"$Text\".Trim()) { \"<$ForegroundColor>\" }) + $Text + $(if (-not $NoNewline) { \"`n\" })) }\n"


class Apps(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.tmp = Path(tmp.name)

    def run_code(self, app, code, colours=False):
        f = self.tmp / "test.ps1"
        f.write_text(LOAD % (ROOT / f"apps/{app}.ps1") + (COLOURS if colours else "") + f"$Tmp = '{self.tmp}'\n" + code)
        r = subprocess.run(["pwsh", "-NoProfile", "-File", str(f)], text=True, capture_output=True, timeout=60)
        self.assertEqual(r.stderr, "")
        return r.stdout

    def shows(self, text, out):
        """The text is on screen, wherever its line is cut"""
        self.assertIn(text, " ".join(out.split()))

    def test_shortcut_says_only_what_went_wrong(self):
        code = """
function Get-ShortcutCopy { "$Tmp/zipper/zipper.ps1" }
function Add-ProfileLine { } function Remove-ProfileLine { } function Unblock-File { } function Get-ExecutionPolicy { 'RemoteSigned' }
function Test-Shortcut { $on }
function Save-ShortcutCopy($copy) { if ($online -or -not (Test-Path $copy)) { "`$Version   = '1.2'" | Set-Content $copy }; $online }
$PSCommandPath = ''; $ScriptUrl = 'https://github.com/therepos/windows/raw/main/apps/zipper.ps1'
"""
        self.assertEqual(self.run_code("zipper", code + "$online = $true; Switch-Shortcut; $on = $true; Switch-Shortcut"), "")
        self.shows("[WARN] Could not download the latest version; kept the previous copy (version 1.2)", self.run_code("zipper", code + "Switch-Shortcut"))

    def test_shortcut_on_says_once_above_the_menu_where_the_name_works(self):
        code = """
function Get-ShortcutCopy { "$Tmp/zipper/zipper.ps1" } function Test-Shortcut { $on }
function Add-ProfileLine { } function Remove-ProfileLine { } function Unblock-File { } function Get-ExecutionPolicy { $policy }
function Save-ShortcutCopy($copy) { 'a' | Set-Content $copy; $true }
$PSCommandPath = ''; $policy = 'RemoteSigned'; $script:MenuRows = New-Object Collections.ArrayList; $ScriptUrl = 'https://github.com/therepos/windows/raw/main/apps/zipper.ps1'
function Show-Menu { Say-More '(rows)' } function Write-MenuRow { }
function Show-It { Write-Banner 'Zipper'; Write-Option '1' 'Zip'; $script:MenuTyped = $true; [void](Read-Menu '1') }
function Read-Host { '0' }
"""
        note = "[INFO] In a new PowerShell window, type: zipper (rows)"
        out = self.run_code("zipper", code + "Switch-Shortcut; Show-It; Say-More '--'; Show-It; $on = $true; Switch-Shortcut; Show-It")
        first, later = out.split("--")
        self.shows(note, first)
        self.assertNotIn("new PowerShell", later)
        out = self.run_code("zipper", code + "$policy = 'Restricted'; Switch-Shortcut; Show-It")
        self.assertNotIn("new PowerShell", out)

    ARRANGE = """
$Clock = [Diagnostics.Stopwatch]::StartNew(); $Sep = ','; $Stamp = '20270103-0900'; $NoHash = '[unreadable]'; $env:COMPUTERNAME = 'PC1'
$ArrangeProblems = 'Missing', 'Bad path', 'Clash', 'Different file there'
foreach ($d in 'from', 'to', 'down') { New-Item -ItemType Directory "$Tmp/$d" | Out-Null }
'a' | Set-Content "$Tmp/from/a.txt"; "From,To`na.txt,new/b.txt" | Set-Content "$Tmp/plan.csv"
function Read-PlanFile { "$Tmp/plan.csv" } function Read-TargetFolder { "$Tmp/from" } function Get-DownloadsFolder { "$Tmp/down" }
function Read-Ask { "$Tmp/to" } function Read-Confirm { throw 'needs Enter' }
"""

    def test_arrange_copies_after_one_key(self):
        out = self.run_code("filemap", self.ARRANGE + "function Read-Key($q, $keys, $default) { Say-More \"$q$keys$default\"; 'y' }\nStart-Arrange")
        self.shows("? [y/N]ynn", out)
        self.assertTrue((self.tmp / "to/new/b.txt").exists())
        self.assertEqual([f.name for f in (self.tmp / "down").iterdir()], ["Arrange Files PC1 20270103-0900.csv"])

    def test_arrange_checks_the_plan_in_the_live_line(self):
        out = self.run_code("filemap", self.ARRANGE + "function Read-Key { 'n' }\nfunction Test-Plan { Write-Host '(checks)' }\nStart-Arrange")
        self.shows("] Checking the plan, nothing is copied yet (checks)", out)

    def test_7zip_progress_in_the_live_line(self):
        fake = self.tmp / "7z"
        fake.write_text("#!/bin/bash\nprintf '  0%%\\b\\b\\b\\b    \\b\\b\\b\\b 45%% 12 + my docs/a b.docx\\r'; sleep 0.6; echo \"$*\" > \"$0.args\"; echo 'ERROR: disk full' >&2; exit 2\n")
        fake.chmod(0o755)
        out = self.run_code("zipper", "$SevenZip = \"$Tmp/7z\"; $ToolDir = $Tmp; $SevenZipLog = \"$Tmp/log\"\n$r = Invoke-SevenZip 'Zipping' @('a', '-t7z', 'x y')\nSay-More \"$($r.Code) $($r.Error)\"")
        self.shows("] Zipping 0:00", out)
        self.shows("] Zipping 45% my docs/a b.docx 0:00", out)
        self.shows("2 ERROR: disk full", out)
        self.assertEqual((self.tmp / "7z.args").read_text(), "a -bso0 -bsp1 -t7z x y\n")

    def test_filesync_reads_in_the_live_line(self):
        (self.tmp / "a").mkdir()
        (self.tmp / "b").mkdir()
        (self.tmp / "a/new.txt").write_text("a")
        out = self.run_code("filesync", "$Settings = @{ FolderA = \"$Tmp/a\"; FolderB = \"$Tmp/b\" }\n$c = Get-Comparison\nSay-More \"$($c.A.Map.Count) $($c.MissingB)\"")
        self.shows(f"A: {self.tmp}/a B: {self.tmp}/b", out)
        self.shows("] Reading A 0:00", out)
        self.shows("] Reading B 0:00", out)
        self.shows("1 /new.txt", out)
        self.assertNotIn("INFO", out)

    def test_result_of_a_step_clears_the_live_line(self):
        out = self.run_code("filesend", "Write-LiveLine 'Connecting'\nWrite-StepResult $false 'Not sent' ([TimeSpan]::Zero)")
        self.assertRegex(out, r"Connecting +\n +\n\[FAIL\] Not sent")

    def test_app_update_waits_in_the_live_line(self):
        out = self.run_code("appupdate", """
function Test-Running { $script:asked++; $script:asked -lt 3 }
function Get-CimInstance { } function Get-WindowState { 'hidden' } function Get-Process { } New-Alias taskkill.exe Get-Process
$script:Progress = @{ Index = 1; Total = 2 }; $ToolDir = $Tmp; $LogFile = "$Tmp/log"
$open = Close-AppProcesses @([pscustomobject]@{ Id = 5; ProcessName = 'chrome' })
Say-More "$($open.Count)"
""")
        self.shows("Closing chrome (PID 5) [", out)
        self.shows("] 1 of 2 Waiting for the apps to close 0:00", out)
        self.assertNotIn("Force", out)

    def test_failed_save_of_settings_says_the_same(self):
        for app, save in {"addinsetup": "Save-Settings", "agentinfo": "[void](Save-Settings @{ a = 1 })", "appupdate": "Save-Schedule", "awake": "Save-Settings",
                          "cleanup": "Save-Settings", "filemap": "Save-Settings", "filesend": "Export-Settings", "zipper": "Export-Settings"}.items():
            with self.subTest(app=app):
                # The settings file is a folder, so it cannot be written
                out = self.run_code(app, f"$ToolDir = $Tmp; $SettingsFile = \"$Tmp/settings.json\"; $Settings = @{{ a = 1 }}\nNew-Item -ItemType Directory $SettingsFile -Force | Out-Null\n{save}", colours=True)
                self.shows("<Red>[FAIL] Could not save settings: ", out)

    def test_cleanup_with_a_failure_ends_yellow(self):
        code = "$ToolDir = $Tmp; $LogFile = \"$Tmp/log\"; $QuickCategories = @(); $Settings = @{ Sweep = $false }; $env:SystemDrive = 'C:'\nfunction Get-FreeBytes { 5 } function Read-Confirm { $false } function Clear-TempFolders { }\n"
        out = self.run_code("cleanup", code + "function Invoke-DiskCleanup { throw 'stopped after 30 minutes' }\nInvoke-Clean", colours=True)
        self.shows("<Yellow>[WARN] Completed: nothing more to free on C:, 1 failed", out)
        out = self.run_code("cleanup", code + "function Invoke-DiskCleanup { }\nInvoke-Clean", colours=True)
        self.assertTrue(out.rstrip().endswith("Completed: nothing more to free on C:"), out)
        self.shows("<Green>[ OK ]", out)

    def test_filesync_nothing_to_copy_is_gray(self):
        out = self.run_code("filesync", "$Settings = @{ FolderA = 'a'; FolderB = 'b' }\nCopy-Missing 'A' 'B' @{} @()", colours=True)
        self.shows("<Gray>[INFO] A -> B: nothing to copy", out)

    def test_filesync_lists_failed_files_apart_from_unread_ones(self):
        code = """
$Settings = @{ FolderA = "$Tmp/a"; FolderB = "$Tmp/b" }; $Preview = 10
function Confirm-Action { $true } function Get-ParentPath { $Tmp } function New-Folder { } function Test-File { $false }
function Copy-File { throw 'disk full' }
"""
        out = self.run_code("filesync", code + "Copy-Missing 'A' 'B' @{ 'x.txt' = @{ FullName = 'x' } } @('x.txt')")
        self.shows("[WARN] Failed (1): x.txt: disk full", out)
        self.shows("[WARN] Not read (1): y.txt: no access", self.run_code("filesync", "Show-Errors @('y.txt: no access')"))

    def test_agent_warnings_are_short_on_screen_and_whole_in_the_report(self):
        long = "HTTPS to example.com is decrypted and inspected (certificate issued by CN=Example Gateway CA, O=Example)."
        out = self.run_code("agentinfo", f"""
$script:AgentFlags = New-Object System.Collections.Generic.List[string]; $script:AgentFlagLists = @{{}}
Add-AgentFlag '{long}' -Short 'HTTPS to example.com is decrypted and inspected' -More 'Certificate issued by: CN=Example Gateway CA, O=Example'
Add-AgentFlag 'Zscaler reacted to the peer transfer.' -Short 'Zscaler reacted: peer'
Add-AgentFlag 'Can typically read content:' @('a', 'b')
Show-AgentFlags; Say-More '--'
foreach ($f in $script:AgentFlags) {{ Say-More $f -Whole }}
""")
        screen, report = out.split("--")
        self.assertEqual(screen.split(), "[WARN] HTTPS to example.com is decrypted and inspected Certificate issued by: CN=Example Gateway CA, O=Example [WARN] Zscaler reacted to the peer transfer [WARN] Can typically read content: a b".split())
        self.shows(long, report)


if __name__ == "__main__":
    unittest.main()

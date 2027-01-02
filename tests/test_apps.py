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
"""
COLOURS = "function Write-Host($Text, $ForegroundColor, $BackgroundColor, [switch]$NoNewline) { [Console]::Write($(if (\"$Text\".Trim()) { \"<$ForegroundColor>\" }) + $Text + $(if (-not $NoNewline) { \"`n\" })) }\n"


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


if __name__ == "__main__":
    unittest.main()

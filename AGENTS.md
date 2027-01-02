# Agent rules

One-click Windows scripts for a non-technical user, run straight from GitHub `main`, so `main` must
always work. Proxmox tools: `therepos/proxmox`; MCP servers: `therepos/mcp`; Claude skills: `therepos/skills`.

<!-- BEGIN shared: only edit in therepos/.github -->
## Shared rules

Only edit in therepos/.github.
These apply in every therepos repo. This repo's own rules, outside this section, win where they differ.

### Owner

- The owner is non-technical. Discuss first and show a plan or mock; change nothing until the owner says "build".
- Answer with the conclusion in plain words, one to three sentences. Explain only when asked.
- Say what was verified and what was not, and name what the owner should try: most things cannot be tested from here.
- Before adding a rule to a repo, read the shared rules: if it is already there, add nothing; if it holds for
  every repo, add it in therepos/.github.
- When a new technical term comes up, propose a one-line entry for GLOSSARY.md in therepos/.github: it is the owner's
  recall aid for technical words, not for everyday ones.
- On a voice call, do not read results aloud: say they are in the chat, and keep the talk for discussing the approach.

### Corrections

- Scope: A correction covers the whole repo, old work and new. The place the owner names is where it was seen, not a
  limit, unless they say "only".
- Kind: A new name or value for one thing is a one-off: change it wherever that thing appears, with no rule or check.
  Anything new work could get wrong again, in how things look, read or behave, is a rule, even when it was seen once.
- List: Before answering, search every file in the repo, once for the words of the example and once for what the place
  does. Show every place found, those left out and why, any repo that shares it, and how many files were searched. Name
  any information or behaviour the change would remove. For a rule, show its wording first, in the owner's own words.
- Build: Change nothing before the owner says "build". Then change every listed place, and nothing else but the rule
  and its check. Each place still shows every fact it showed before (a version, a count, a note), unless the list said
  it would go.
- Lock: Change the line in AGENTS.md that covers the rule, or add one. Where the repo has a checker, add the check first
  and see it fail on the old places and on a new one that makes the mistake in other words; it passes only the
  exceptions on the list. Then fix the places, never the check.
- Report: Say how many places were found, fixed and left, and what the check cannot see.

### Documents

- Recall notes are written for the owner: README.md, docs/ and guides. Rules are written for assistants: AGENTS.md.
- History, reasons and plans go in AGENTS.md or log.md, never in recall notes.
- Recall notes start at `## Usage` with no title, use `##` headings only, and end with References, then Resources.
- Usage is one line: what it does and where.
- A tree shows names only, with nothing beside the lines. Notes go under the tree, in its order, as
  `- **label** - text`.
- A note is one line, about 100 characters and 180 at most. It opens with a plain word, never code.
- A note says what the item is for, or the one thing easily forgotten. Leave out what the name already says.
- `ci-readme.yml` checks recall notes with `.github/scripts/lint-readme.py` from therepos/.github.

### Files

- AGENTS.md sits at the repo root. CLAUDE.md holds only `@AGENTS.md`, so every assistant reads the same rules.
- Workflows are named `ci-<name>.yml`. Helpers used only by workflows live in `.github/scripts/`.
- Interface text is for non-technical users: short labels, no jargon, errors that say what to do.

### App icons

- A guide, not a formula: the owner likes an icon that feels subtly raised without trying hard.
- The mark is flat: one bold shape in few colours, with no glow, gradient or depth drawn on it.
- The raised feel comes from the tile: choose one whose edge the phone can show. A dark tile fades softly from
  top to bottom and is never pure black, which hides the edge.
- Draw it at the scale of the other therepos icons, and mock it beside them on a light and a dark wallpaper
  before building.

### Safety

- Never commit tokens, passwords, LAN IPs, serial numbers, MAC addresses or personal data: most repos are public.
  Write `<host-ip>` in examples.
- No AI model names in commits, comments or docs.
- Push to `main` only as this repo's own rules say; with no rule, ask first. In some repos a push to `main`
  publishes a release.
- Run negative tests on a temp copy, never via `git checkout`, which drops uncommitted edits.
- Check each edit landed before reporting it.
- In cloud sessions use `gh api repos/...`: `gh pr` and other GraphQL commands are blocked there.
<!-- END shared -->

## Layout

- Root: docs only (`AGENTS.md`, `CLAUDE.md`, `README.md`), plus `apps/`, `references/`, `scripts/`, `tests/`, `.github/`.
- `README.md`: recall notes (Shared rules > Documents). A new block or top-level file gets a line in its tree and a note.
- `references/<name>.html`: standalone explainers (not scripts), copied as-is into the pages site by
  `docgen-pages.py` and linked from `README.md` under References; light/dark via `prefers-color-scheme`, ASCII
  (HTML entities, not raw non-ASCII). Served at `therepos.github.io/windows/references/<name>.html`.
- `apps/<name>.ps1|.bat|.cmd|.py`: flat, one script per tool, `<name>` one lowercase word; a script's own data
  file sits beside it as `apps/<name>.json` (lint checks). Work tools (file-share inventory, audit knowledge base)
  live in a private repo, never here.
- `scripts/` (repo helpers, never run by users): `sync-codes.sh` shared blocks, `lint.sh` checks and safe
  fixes, `docgen-pages.py` the script page (therepos.github.io/windows, built and deployed by CI).
- `tests/`: `test_apps.py` runs functions of the scripts with stand-ins for Windows. `test_lint.py` plants each mistake that the lint must find (`scripts/lint.sh`; `lint-screens.py`, which reads the code through PowerShell's own
  parser, `lint-facts.ps1`) and the correct form that must pass; CI runs it after the lint. A new check gets a row there.
- Script page: title `Windows Scripts`, one row per script (its file name without the extension, e.g. `filemap`,
  purpose, icon buttons: copy command for bootstrap scripts, download for every script; hover text `Copy command` /
  `Download .<ext>`), GitHub icon link in the footer.
- `apps/index.json`: name and purpose of every bootstrap `.ps1`, written by `docgen-pages.py --index`
  (`lint.sh --fix` runs it; lint fails when it is stale). `apps/shortcuts.ps1` reads it from `main` to list every
  script and switch its shortcut on or off, so a new bootstrap script appears there with no other change.

## Scripts

- Prefer `.ps1` (no download, no SmartScreen, no Python); no `.bat` copy of the same tool.
- Windows PowerShell 5.1 syntax, ASCII only (5.1 misreads other characters in files without a BOM).
- Every bootstrap script defines `$ScriptUrl = 'https://github.com/therepos/windows/raw/main/apps/<name>.ps1'`.
- Shared blocks: code between `# >>> <name>` and `# <<< <name>` is copied from `scripts/sync-codes.sh`.
  Never edit inside the markers; edit the block, then run `scripts/lint.sh --fix`. Shared look and
  behaviour belongs in a block. Blocks:
  - `say`: status messages and the live line. `Say '  <text>' <colour>`: a line written with 2 spaces in front, in Green, Gray,
    Yellow or Red, is a status line: its tag takes their place (see Status messages); `Say-More '<text>'`: any
    other line, under the text of the messages, without a colour. `Write-LiveLine <text> [elapsed]` and `Clear-LiveLine` draw the live line.
    `Say-List '<heading>' <items> [colour]`: a message whose result is a list. `Write-Ask` prints the `[ASK?]` tag (for the `menukey` block only).
  - `menukey`: the menu look and input, the same as the `menu` block in therepos/proxmox: `Write-Banner` (title), `Write-Option` (one row),
    `Read-Menu <last key>` (draws the rows, `0` and the prompt, and returns the key picked), `Get-MenuPage` (rows of a long
    list that fit a page), `Read-Footer` (ends a result screen; `-Again '<Action>'` offers the action again; `-Stay` after a switch
    or a setting: no stop, see Menus), `Say-Cancelled` (a question answered no: back to the menu at once), `Read-Ask <prompt>` (a
    typed value, with `Esc Back` under it, see Status messages), `Read-Key` (a one-key question), `Read-Confirm` (critical y/N, needs Enter)
  - `downloads`: `Get-DownloadsFolder`, the real Downloads folder (default output); `Get-FreeFile <path>`, the path with ` (2)` when
    that file exists (see Output files)
  - `elevate`: `if (-not (Test-Admin)) { Start-Elevated $ScriptUrl; return }`, only when admin is needed, below the `say` and `menukey` blocks (lint checks).
    Re-runs the bootstrap, or the local copy when
    started from a shortcut, in an admin Windows Terminal window (Windows ignores the default-terminal
    setting for admin windows); classic console when Terminal is missing. Once it opens, the original
    window closes (only one window at a time); if the admin prompt is refused, it stays with `Cancelled`
    The admin window stays open at a PowerShell prompt when the script ends (`-NoExit`). It starts with `-NoProfile`, so a slow
    or failing profile never touches the script's screens; only the profile's shortcut lines are run, after the script, so
    the shortcut names work there (those of the account that approved the prompt).
  - `layout`: `Set-WindowRight` at top level before the first screen (after the elevate check, never in a
    hidden or scheduled run) puts the window on the right half of its screen. `Show-FolderLeft <folder>` after it
    puts File Explorer (the front window, else a new one on `<folder>`) on the left half of that same screen.
  - `shortcut`: every script with a menu offers Settings > `Shortcut   [on]  <name>` (the command to type, dimmed), or that row on the main menu
    (after the actions) when Settings would hold nothing else (lint checks); `Test-Shortcut` and `Switch-Shortcut` do it. It saves a local
    copy in `%LOCALAPPDATA%\<name>` and adds `function <name> { & "$env:LOCALAPPDATA\<name>\<name>.ps1" }`
    to the all-hosts profile (`$PROFILE.CurrentUserAllHosts`, so ISE, Terminal and pwsh share it; the
    per-host one is still read and cleaned; `Add-ProfileLine` / `Remove-ProfileLine` keep its encoding); nothing is fetched when it runs, and off/on downloads the latest copy (keeping the old one, with a warning, if the download fails).
    The block works on `$ScriptUrl`: a function that sets a local `$ScriptUrl` points it at another script (as `shortcuts.ps1` does).
  - `progress`: long steps (installs, downloads, updates) show the live line, `[ /  ] 4 of 7  <label>  1:23` (the count only when
    the total is known; none when `$script:ProgressHidden`). Set `$script:Progress = @{ Index; Total; Label }` per step and wait with
    `Wait-WithSpinner <done?> [label]`, or run a program with `Invoke-Step <label> <exe> <args> <log>`:
    output goes to the log, then `[ OK ] <label>  m:ss`, or `[FAIL]` with its last lines and the log path.
  - `agents`: the known monitoring agents and what each kind typically sees, `Get-Inventory`, `Find-Agents`, and the
    agent report (`Add-Agent*`, with `-Short` for the screen where a warning is over 72 characters, `Show-AgentFlags`, `Save-AgentReport` to `$script:AgentOutDir`, default Downloads). Used by `sysinfo`
    (option Agents) and `agentinfo` (Full test): add a product once, in the block.
  - `report`: the report engine of `sysinfo` and `lagcheck`: `Write-Report <path> <title> ... <sections>` runs each section
    (label, scriptblock) in a background runspace loaded from `$RsInit`, time-boxed; `Add-Flag` findings replace `[[CHECKS]]`.
    `Write-Report ... -Quiet` (needs `progress`) shows one live line and no result; `Show-ReportResult <path> <advice>
    <one> <many> <none>` then shows the result from `$script:ReportFindings` (`Add-Flag <text> <key> <detail>`) and
    `$script:ReportSkipped`.
    Also `ConvertTo-OneWord`, `Get-LaptopModelName`, `Select-OutputFolder`, `$SystemMapSection`. A script adds its own
    section helpers with `$RsInit += "`n" + @'...'@`.
- `$Version = 'yyyy.MM.dd.n'` near the top (`n` counts up within a day), bumped with every change. The title of the main menu
  shows it dimmed (`Zipper  v2027.01.02.3`), so the user can tell which copy runs; never a line of its own (lint checks both).
- Per-tool files (tools, settings, logs, local copy) go in `%LOCALAPPDATA%\<name>`, fetched without admin.
- The admin prompt can be approved with another account; the admin window then has that account's
  `%LOCALAPPDATA%`, `$PROFILE` and Downloads. A hand-over between the two windows goes through `%ProgramData%\<name>`
  (a marker file, deleted after use); elevate only for the options that need admin.
- Never `Set-Content` a profile (5.1 writes ANSI; lint checks): use the shortcut block's `Remove-ProfileLine` / `Add-ProfileLine`.
- Anything that closes apps, deletes or empties (Recycle Bin, temp, old copies) asks first with `Read-Confirm`, and a
  hidden or scheduled run never closes a windowed app or empties the Recycle Bin. Removable drives have no Recycle Bin.
- Secrets: never hard-coded; ask once, save DPAPI-encrypted (`ConvertFrom-SecureString`) in `settings.json`.
- A script that replaces its own saved copy still runs the old one: open the new one as its very last step, so Exit ends both,
  once the result was read and only when its version is newer (`shortcuts` > Update).
- Renaming a tool: on first run, move the old name's scheduled task, shortcut and files, then remove them.

## Status messages

All screens look the same here and in therepos/proxmox, and proxmox sets the look: messages, titles, menus, results,
colours and spacing. A rule that differs here says why; anything else that differs is a mistake.

- Five tags, each 6 wide. Four are added by `Say` from the colour: `[ OK ]` (Green) done or as it should be, `[INFO]` (Gray) a
  neutral fact, `Cancelled` or `Skipped`, `[WARN]` (Yellow) take care, or an entry to correct, `[FAIL]` (Red) it did
  not work. The fifth, `[ASK?]` (Magenta), comes before a question or a value to type.
- A screen starts at the left edge and is 79 wide, or as wide as a narrower window (`Get-ScreenWidth`): the rules of `Write-Banner` and `Read-Footer`
  are that wide, and `Say` continues a message that is wider under its own text, cut at a space, never a script by hand.
- One sentence on screen ends without a full stop (`Nothing removed`); two or more keep them, also the last (`Cannot open this folder. Try again.`).
  This holds for messages, the lines under them, questions and `Fix:` lines (lint checks), not for reports or text quoted from elsewhere.
- A message or question is one line of at most 72 characters, its values left out (lint checks): a summary. What goes on
  from it is a `Say-More` line.
- The text says the result without repeating the tag: no `DONE`, `FAILED`, `Error:`, `Warning:`. The last line of a job
  with several steps or items starts with `Completed:` and gives what worked and what did not (`Completed: 3 updated, 1 failed`),
  never `3 of 4`, which reads as progress. It is Yellow when anything failed; `Nothing to copy` is Gray (lint checks both).
  One plain action has no `Completed:` (`Firewall rule added`).
- All other text on a screen (a line that goes on, a list, a heading above a question, a path) has no tag and starts under
  the message text, 7 in (the 6 of the tag and a space), through `Say-More`, never typed spaces and never in a colour (lint
  checks): `Say-More '  - item'` for a list, `-Whole` for a path or command to copy. A result starts right under its title and
  the rule of `Read-Footer` right under the result, with no blank line between them (the blocks see to it).
- Every question and typed value goes through `Read-Ask 'Port'` (`-AsSecureString` for a password), `Read-Confirm` or `Read-Key`
  (`menukey` block; lint checks), never `Read-Host` or `[Console]::ReadLine`. They put the `[ASK?]` tag in front, so its text lines
  up with the messages. `Choose 0-N` under a menu keeps its 2 spaces. A y/n question shows its default, which Enter picks: `[y/N]` or `[Y/n]` (lint checks).
- No question is a dead end, as in therepos/proxmox. Under every question, `[y/N]` and hidden ones too, after an empty line, stands the
  row ` Esc  Back`, drawn as on a menu and gone once it is answered. Esc goes back to the screen the question came from; `<` is an
  ordinary character there. Enter alone keeps the value in brackets, or what the text says it does (`(blank = Downloads)`),
  and is Back where there is neither. So never `(blank = menu)` in the text (lint checks).
- Back returns nothing (`Read-Confirm` and `Read-Key`: no) and sets `$script:AskBack`. Back changes nothing: ask before the first
  change, or say what stays. It is never the blank answer or a yes: where blank means something, or the work goes on after a no
  (not `appupdate`'s `Close ... to retry?`: there Esc is a no and the update goes on), check `$script:AskBack` right after the question (lint checks the first): `if ($script:AskBack) { Say-Cancelled 'Folder unchanged'; return }`.
  A script whose menu leads to questions asks them inside the menu's loop, so Back shows the menu again (`filemap`, `sysinfo`, `lagcheck`).
- A status line whose result is a list has its first item beside the heading and the rest lined up under it, one to a line, all in one
  column: `Say-List 'Skills:' $names 'Green'` (`say` block; lint checks), never names with commas. `-Width` gives the lists of several headings the
  same column (`win11setup`). Only a list that is the screen's content, under a heading too long to share a line with (filesync's files), stands 2 in under it.
- While something runs there is one live line, `[ /  ] 3 of 7  Label  0:15`: the turning `/` sits where the tag comes, no drawn
  bar. It is replaced by `[ OK ] Label  0:15` or `[FAIL]`. Only `Write-LiveLine` draws it, and the next message clears it. A
  wait shows this line only, never a message too (`Reading A`, `Searching...`; lint checks); a program's own progress goes into it (zipper).
- On-screen text has no "you", "your", "yours" or "yourself" (lint checks), menus, questions, reports and the
  `# Purpose:` line (shown by `shortcuts.ps1`) included: name the thing instead (`Zip password needed once`, not
  `Your zip password is needed once`). Comments and docs are not covered. A word the script matches, or text quoted from
  another program, stays as it is: end that line with `# not own text`.
- Lint checks hand-written tags, repeated tags, own live lines and job counters printed as lines (`[3/40]`).

## Menus (see zipper.ps1)

- `Clear-Host`, `Write-Banner '<Tool Name>'` (Title Case; lint checks), then `Write-Option '1' 'Zip'` per option and
  `$k = Read-Menu $k`, which returns the key. A row is a short label, or `'label|value'` (`'Port|8080'`): the helper starts the values in one column,
  2 spaces after the longest label, and dims them, with no brackets (a note in round brackets may end a label: `Lag check (3-5 min)`). Only a switch has them, `[on]` (Green) or `[off]`, with
  what belongs to it behind it (`'Shortcut|[on]  zipper'`). A row with a value is named for the thing (`Day`, not `Set day`; lint checks).
- The helper draws a blank line, the rows, Back as ` Esc  Back`, `0 Exit` last and the prompt; a script never draws
  them itself (lint checks numbered rows, an Exit row and the prompt). Exit ends the script and leaves the PowerShell prompt (`break` / `return`, never
  `[Environment]::Exit`; lint checks).
- Three keys are the same on every screen: Esc is `Back`, one screen at a time, `>` or Right is `More` (drawn last, `More` above `Back`;
  neither has a number) and `0` exits. In a menu `<` and Left go back too, without being shown. Every menu but the main one has `Back` (lint checks);
  on the main menu Esc does nothing. There is no key that jumps to the main menu: the title shows how many times Esc goes back.
- Each key is a DarkGray block 5 wide; Back, More and Exit labels are dimmed. The key Enter picks (the default, the last
  choice) is a White block; Up/Down move it, Space or Enter picks it. The prompt `Choose 0-N [x]` is made from the rows; one
  keypress picks. Never write "press Enter" or "press any key" (lint checks); defaults show as `[value]` or `(blank = ...)`.
- Fixed options come first, in numbers. The rows of a list that grows (add-ins, PCs, drives, scripts) come after them, in letters:
  `Write-Option '--' 'PCs'` in front of them, then keys `a`, `b`, `c` ..., `'>' 'More'` and `'<' 'Back'`. It draws the heading
  and a line, or nothing when no fixed option comes before, and a dashed line between the last of them and `More` or `Back`, never an empty row. The prompt is then `Choose 0-2 or a-c`. A list too long for the
  window pages by `Get-MenuPage`, with `Page 1 of 2` at the end of its status line.
- A menu screen is the title, a status line if it needs one (lint checks: not two), then the menu: no text between the rows and the prompt.
- A title is the full path from the script's main menu, on every screen: `Zipper > Settings > Password` (lint checks that it starts with the main menu's
  title).
- One title per screen. Choosing an action clears the screen and shows `Write-Banner '<Tool> > <Option>'` above
  its result, `<Option>` as its row says it (lint checks); the action prints no title of its own. Log markers (`==== Update started ====`) go to the log file only;
  a menu value such as `last: 2026-12-21 23:45` shows the date and time only, counts stay in the log.
- Repeated-use tools end the result with `Read-Footer`: a rule, then ` Esc  Back` and `0 Exit`, Back
  highlighted, so Enter shows the menu it came from with the last choice as default (lint checks that `Read-Menu` gets a key; `1` too, from habit). Navigation
  (Settings, Back) skips it. An action the user repeats (zipper's Zip, Unzip) ends with `Read-Footer -Again '<Action>'`, which
  puts `1 <Action>` above them, and Enter runs it again on a fresh screen: the one row that therepos/proxmox does not have. One-shot tools
  run once and end at the prompt, with no pause.
- PowerShell ISE reads no single key, so there the same rows are answered by typing, and Back is `<` and Enter, shown as `<  Back`.
- Settings is a submenu `<Tool> > Settings`, saved between runs; blank keeps the current value. A failed save says
  `Could not save settings: <reason>` (lint checks).
- As few keys as possible: a switch or a setting is one pick and the same menu shows again at once, on any menu and at any
  depth, as in therepos/proxmox. Its row shows the result (`[on]`/`[off]` or the new value), so its branch ends with
  `Read-Footer -Stay`, which stops only after a warning or failure; the menu keeps the picked row highlighted (pass the
  last key to `Read-Menu`), so Space or Enter flips it back (lint checks). A question answered no or left blank ends with
  `Say-Cancelled 'Nothing removed'`, which shows the menu again at once too. Only a result to read that the menu does not
  show stops with a plain `Read-Footer`. What a switch does goes in its name, never in a message
  after it (`Shortcut added` vanishes unread; lint checks). Exception: a fact the row does not show
  (`In a new PowerShell window, type: zipper`): `Say-Above` puts it above the menu that shows again, once. Turning
  something on or off asks first only when the same key does not bring it straight back.
- Critical y/N (replace, delete, Recycle Bin, uninstall, `agentinfo`'s full test, which can raise a real alert) uses `Read-Confirm` (typed,
  needs Enter; blank is no; lint checks). A delete that skips the Recycle Bin or cannot be undone may ask to type a word (`Type yes to delete 3 files for good`).
  Other y/n questions stay one keypress (`Read-Key`).
- Status and instruction lines are terse: no filler such as "the copy of" or "then Enter" (`Restore paperless 2026-12-01`,
  `A key opens an item. Space marks several`).
- A list where several items can be chosen (as Restore in `setup-recovery.sh`, therepos/proxmox): `All`, `None` and `Done` as 1, 2
  and 3, then the items as letters, `name  [on]` (Green)/`[off]`, with `More` for the next page of a long list. A key opens that one item at once;
  Space marks the highlighted row (arrows move, Shift+arrows a range); Enter or `Done` goes on with the marked ones.
  Nothing but a critical y/N needs Enter after a typed answer.
- Colours (16 console colours, the same in therepos/proxmox): banner Cyan, info Gray, warnings Yellow, errors Red,
  done Green, `[ASK?]` Magenta (bright, so a question stands out; never the yellow of `[WARN]`), rules and dimmed
  options DarkGray.
- Output files: `<Kind> <Subject> yyyyMMdd-HHmm` (lint checks), device model names as one word with dashes; a second file in the
  same minute gets ` (2)`. Exceptions: zipper archives are `yyyyMMdd-HHmmss` (the transfer-archive name), and
  filesync keeps folders A and B for the session only (shared PCs).
- Reports follow `apps/report-pve.sh` in therepos/proxmox: title line, `SYSTEM MAP` (tree) and `HEALTH SUMMARY`
  (`!!` per issue) first, then `========== SECTION ==========` with `---- sub ----`, `END OF REPORT` last. Each section
  runs time-boxed and tolerant and filters noise (defaults, duplicates, repeats).
  Findings made while sections run go through `Add-Flag` and replace the `[[CHECKS]]` line in `HEALTH SUMMARY`.
- A report for a non-technical user (`lagcheck`, `sysinfo` laptop and phone) keeps the technical detail in the file: the
  screen shows one live line while it runs, then only what was found in plain words, worst first, one `Fix:` each
  (`N things slow this PC`, `N things need attention on this laptop`, or one Green line when nothing was found), the
  count of smaller notes, and the report path. Each finding's wording lives in one table per script (`$LagAdvice`,
  `$HealthAdvice`: key, rank, `Say`, `Do`); a flag without a key is a note for the report only.

## Headers

- `.ps1` line 1 the bootstrap `# irm "https://github.com/therepos/windows/raw/main/apps/<name>.ps1?$(Get-Random)" | iex`
  (`?$(Get-Random)` gets the latest version right after a merge, past GitHub's cache), or `# pwsh -File .\<name>.ps1`
  for scripts run locally. `.bat`/`.cmd`: `@echo off`, `::` comments, CRLF. `.py`: `#!/usr/bin/env python3`.
- Line 2 `# Purpose:` (`:: Purpose:`), then a fence; optional `# Usage:`, `# Output:`, `# Note:` closed by a fence.
- `# Usage:` lists commands or menu options only, one line each, descriptions in one column. Explanations
  live here, not in headers. Code comments only where the reason is not obvious, one line each.
- Concise standard terms (bootstrap, shared block, lint, fence).

## PowerShell pitfalls

- `"$var?"` reads a variable named `var?`: write `"${var}?..."` (lint checks).
- `Split-Path -LiteralPath <p> -Parent` (or `-Leaf`) fails in 5.1 (ambiguous parameter set): use `[IO.Path]::GetDirectoryName` / `GetFileName`.
- A function or an `if` returning a one-item array returns a plain string, so `[0]` is its first letter: wrap the call
  (or the whole `if`) in `@()`.
- An `Add-Type` type stays loaded for the whole session (a shortcut runs in the same one): give it a new name
  whenever its members change (`WinLayout.Api3`).
- `IsWindowVisible` is true for windows on another virtual desktop: also check DWM cloaking.
- `.BaseObject` on a hashtable reads a key; use `-is [hashtable]` / a cast for runspace results.
- Running a program (`taskkill.exe`, `winget.exe`) hides `Write-Progress` until the next call; draw progress
  as text lines instead.
- In Windows Terminal, `GetConsoleWindow()` returns a hidden window that reports visible; the real window
  is its owner (`GetAncestor(..., GA_ROOTOWNER)`).
- `Start-Process -Verb RunAs` cannot pass `;` or nested quotes through `wt.exe`: use `-EncodedCommand`.
- Never close Windows services (session 0) or relaunch helper processes; their own installer or app does.
- `dism` can hang for good, mostly with a restart pending: check for that first, give it a time limit, never kill it.
- `[Console]::ReadKey` fails in PowerShell ISE: `Read-Menu`, `Read-Ask` and `Read-Key` take typed answers there (filemap is meant to be pasted into it). `Read-Ask` shows its
  Back row above the question there.

## Before pushing

- `scripts/lint.sh --fix --changed origin/main` must pass (needs `pwsh`, `shellcheck`). `--fix` repairs the
  bootstrap, shared blocks and CRLF; fix the rest by hand. Block or lint changes re-check every script.
- CI lints every PR and push (all scripts weekly) and pushes safe fixes to the PR branch, never to `main`.
- Work on a branch and open a PR (`gh api repos/<owner>/<repo>/pulls`; GraphQL `gh pr` commands are blocked here);
  merge it yourself, without asking, as soon as lint is green.
- Scripts cannot be run here: say so and list what to test on Windows.
- Check quoting (`ConvertTo-Arg` for 7-Zip; `Invoke-Step` arguments with spaces need their own quotes), `-LiteralPath` for user paths, menus via `Read-Menu`,
  other prompts via `Read-Ask`, and that `Test-Path` on user text cannot print an error.
- Also never commit internal server or share names (lint flags UNC paths other than `\\server\share`, and LAN addresses) or employer
  and client names.

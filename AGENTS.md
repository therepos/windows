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
- When the owner corrects a name, wording or format, apply it everywhere in the same change and record the rule
  in AGENTS.md, so it is not corrected twice.
- Before adding a rule to a repo, read the shared rules: if it is already there, add nothing; if it holds for
  every repo, add it in therepos/.github.
- When a new technical term comes up, propose a one-line entry for GLOSSARY.md in therepos/.github: it is the owner's
  recall aid for technical words, not for everyday ones.
- On a voice call, do not read results aloud: say they are in the chat, and keep the talk for discussing the approach.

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

- Root: docs only (`AGENTS.md`, `CLAUDE.md`, `README.md`), plus `apps/`, `references/`, `scripts/`, `.github/`.
- `README.md`: recall notes (Shared rules > Documents). A new block or top-level file gets a line in its tree and a note.
- `references/<name>.html`: standalone explainers (not scripts), copied as-is into the pages site by
  `docgen-pages.py` and linked from `README.md` under References; light/dark via `prefers-color-scheme`, ASCII
  (HTML entities, not raw non-ASCII). Served at `therepos.github.io/windows/references/<name>.html`.
- `apps/<name>.ps1|.bat|.cmd|.py`: flat, one script per tool, `<name>` one lowercase word; a script's own data
  file sits beside it as `apps/<name>.json` (lint checks). Work tools (file-share inventory, audit knowledge base)
  live in a private repo, never here.
- `scripts/` (repo helpers, never run by users): `sync-codes.sh` shared blocks, `lint.sh` checks and safe
  fixes, `docgen-pages.py` the script page (therepos.github.io/windows, built and deployed by CI).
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
  - `say`: status messages and the live line. `Say '  <text>' <colour>`: a line indented 2 spaces in Green, Gray, Yellow or Red
    is a status line and gets its tag (see Status messages); `Say-More '<text>' <colour>`: any
    other line, under the text of the messages (Cyan headings, White lists, DarkGray details). `Write-LiveLine <text> [elapsed]` and `Clear-LiveLine` draw the live line.
    `Write-Ask` prints the `[ASK?]` tag and `Read-Ask <prompt>` reads a typed value after it.
  - `menukey`: the menu look and input: `Write-Banner`, `Write-Option` (key blocks), `Read-MenuKey` (one keypress;
    Up/Down move the White key; Left or Esc picks `Back` (`<`), Right picks `More` (`>`), where the menu has them), `Read-Footer` (ends a result screen; `-Again '<Action>'` offers the action again; `-Stay` after a switch or a setting: no stop, see Menus), `Say-Cancelled` (a question answered no: back to the menu at once), `Read-Confirm` (critical y/N, needs Enter)
  - `downloads`: `Get-DownloadsFolder`, the real Downloads folder (default output)
  - `elevate`: `if (-not (Test-Admin)) { Start-Elevated $ScriptUrl; return }`, only when admin is needed.
    Re-runs the bootstrap, or the local copy when
    started from a shortcut, in an admin Windows Terminal window (Windows ignores the default-terminal
    setting for admin windows); classic console when Terminal is missing. Once it opens, the original
    window closes (only one window at a time); if the admin prompt is refused, it stays with `Cancelled.`
    The admin window stays open at a PowerShell prompt when the script ends (`-NoExit`).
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
    agent report (`Add-Agent*`, `Save-AgentReport` to `$script:AgentOutDir`, default Downloads). Used by `sysinfo`
    (option Agents) and `agentinfo` (Full test): add a product once, in the block.
  - `report`: the report engine of `sysinfo` and `lagcheck`: `Write-Report <path> <title> ... <sections>` runs each section
    (label, scriptblock) in a background runspace loaded from `$RsInit`, time-boxed; `Add-Flag` findings replace `[[CHECKS]]`.
    `Write-Report ... -Quiet` (needs `progress`) shows one live line and no result; `Show-ReportResult <path> <advice>
    <one> <many> <none>` then shows the result from `$script:ReportFindings` (`Add-Flag <text> <key> <detail>`) and
    `$script:ReportSkipped`.
    Also `ConvertTo-OneWord`, `Get-LaptopModelName`, `Select-OutputFolder`, `$SystemMapSection`. A script adds its own
    section helpers with `$RsInit += "`n" + @'...'@`.
- `$Version = 'yyyy.MM.dd'` near the top (`.2` for a second change that day), bumped with every change, shown as a Gray
  `Version <v>` info line under the main menu banner, so the user can tell which copy runs (lint checks both).
- Per-tool files (tools, settings, logs, local copy) go in `%LOCALAPPDATA%\<name>`, fetched without admin.
- The admin prompt can be approved with another account; the admin window then has that account's
  `%LOCALAPPDATA%`, `$PROFILE` and Downloads. A hand-over between the two windows goes through `%ProgramData%\<name>`
  (a marker file, deleted after use); elevate only for the options that need admin.
- Never `Set-Content` a profile (5.1 writes ANSI): use the shortcut block's `Remove-ProfileLine` / `Add-ProfileLine`.
- Anything that closes apps, deletes or empties (Recycle Bin, temp, old copies) asks first with `Read-Confirm`, and a
  hidden or scheduled run never closes a windowed app or empties the Recycle Bin. Removable drives have no Recycle Bin.
- Secrets: never hard-coded; ask once, save DPAPI-encrypted (`ConvertFrom-SecureString`) in `settings.json`.
- Renaming a tool: on first run, move the old name's scheduled task, shortcut and files, then remove them.

## Status messages

One standard here and in therepos/proxmox; change both together.

- Five tags, each 6 wide. Four are added by `Say` from the colour: `[ OK ]` (Green) done or as it should be, `[INFO]` (Gray) a
  neutral fact, a wait, `Cancelled.` or `Skipped.`, `[WARN]` (Yellow) take care, or an entry to correct, `[FAIL]` (Red) it did
  not work. The fifth, `[ASK?]` (Magenta), comes before a question or a value to type.
- A screen is 79 wide, or as wide as a narrower window (`Get-ScreenWidth`): the rules of `Write-Banner` and `Read-Footer`
  are that wide, and `Say` continues a message that is wider under its own text, cut at a space, never a script by hand.
- The text says the result without repeating the tag: no `DONE`, `FAILED`, `Error:`, `Warning:`. The last line of a job
  with several steps or items starts with `Completed:` and gives what worked and what did not (`Completed: 3 updated, 1 failed`),
  never `3 of 4`, which reads as progress; one plain action does not (`Shortcut removed.`).
- All other text on a screen (a line that goes on, a list, a heading above a question, a path) has no tag and starts under
  the message text, 9 in (the 2 in front of the tag, the 6 of the tag and a space; 7 in therepos/proxmox, whose tags start at
  the edge), through `Say-More`, never typed spaces (lint checks): `Say-More '  - item' 'White'` for a list, `-Whole` for a path
  or command to copy.
- Every question and typed value starts with the `[ASK?]` tag, so its text lines up with the messages and the tag column is
  never empty (lint checks): `Read-Ask 'Port'` (`-AsSecureString` for a password), or `Write-Ask;` before a prompt of its
  own (`say` block). `Read-Confirm` and `Read-MenuKey` add the tag themselves; `Choose 0-N` under a menu keeps its 2 spaces.
- While something runs there is one live line, `[ /  ] 3 of 7  Label  0:15`: the turning `/` sits where the tag comes, no drawn
  bar. It is replaced by `[ OK ] Label  0:15` or `[FAIL]`. Only `Write-LiveLine` draws it.
- On-screen text has no "you", "your", "yours" or "yourself" (lint checks), menus, questions, reports and the
  `# Purpose:` line (shown by `shortcuts.ps1`) included: name the thing instead (`Zip password needed once`, not
  `Your zip password is needed once`). Comments and docs are not covered. A word the script matches, or text quoted from
  another program, stays as it is: end that line with `# not own text`.
- Lint checks hand-written tags, repeated tags and own live lines.

## Menus (see zipper.ps1)

- `Clear-Host`, `Write-Banner '<TOOL NAME IN CAPS>'`, then `Write-Option '1' 'Zip'` per option (short labels; the key is a
  DarkGray block, a trailing `[value]` DarkGray, `[on]` Green), `Write-Option '0' 'Exit'` last; Exit ends the script and
  leaves the PowerShell prompt (`break` / `return`, never `[Environment]::Exit`; lint checks).
  Back, More and Exit labels are dimmed. The key Enter picks (the default) is a White block; Up/Down move it, Space or
  Enter picks it; Left arrow or Esc picks `Back` and Right arrow `More` (nothing on a menu without them), the same as the menu helper in therepos/proxmox.
  `Back` and `More` show `<` and `>` in their key block, not a number, and the prompt leaves them out (`Choose 0-4`
  with Back as a fifth row); their hidden key does nothing. Typed menus (`$script:MenuTyped`, filemap) keep the number. A list continues past `9` with keys `a`, `b`, `c` ...
  (prompt `Choose 0-9, a-d`); only one too long for one screen (over 20 rows) pages with `More`
  (next page) and `Back` (previous page), `Page 1 of 2` on the status line, as `choose_long` there.
- Prompt `Choose 0-N`, one keypress. Never write "press Enter"; defaults show as `[value]` or `(blank = ...)`.
- One title per screen. Choosing an action clears the screen and shows `Write-Banner '<TOOL> > <Option>'` above
  its result; the action prints no title of its own. Log markers (`==== Update started ====`) go to the log file only;
  a menu value such as `[last: 2026-12-21 23:45]` shows the date and time only, counts stay in the log. Repeated-use tools
  then end the result with `Read-Footer` (`1 Menu`, `0 Exit`, Enter is Menu) and redraw the menu with the last choice as default
  (`Choose 0-N [1]`); navigation (Settings, Back) skips the footer. An action the user repeats (zipper's Zip, Unzip) ends with
  `Read-Footer -Again '<Action>'` (`1 <Action>`, `2 Menu`, `0 Exit`, Enter runs it again on a fresh screen). One-shot tools
  run once and end at the prompt, with no pause.
- The `[values]` of a menu start in one column, 3 spaces after the longest label that has one (lint checks; a list built
  while running pads its names with `PadRight`).
- Settings is a submenu `<TOOL> > Settings`: `Set <thing>   [current value]`, `<  Back`, `0  Exit`, saved between runs;
  blank keeps the current value.
- As few keys as possible: a switch or a setting is one pick and the same menu shows again at once, on any menu and at any
  depth, as in therepos/proxmox. Its row shows the result (`[on]`/`[off]` or the new value), so its branch ends with
  `Read-Footer -Stay`, which stops only after a warning or failure; the menu keeps the picked row highlighted (pass the
  last key to `Read-MenuKey`), so Space or Enter flips it back (lint checks). A question answered no or left blank ends with
  `Say-Cancelled 'Nothing removed.'`, which shows the menu again at once too. Only a result to read that the menu does not
  show stops with a plain `Read-Footer`. What a switch does goes in its name, never in a message after it. Turning
  something on or off asks first only when the same key does not bring it straight back.
- Critical y/N (replace, delete, Recycle Bin, uninstall) uses `Read-Confirm` (red, typed, needs Enter; blank is no).
  Other y/n questions stay one keypress.
- Status and instruction lines are terse: no filler such as "the copy of" or "then Enter" (`Restore paperless 2026-12-01`,
  `A key opens an item. Space marks several`).
- A list where several items can be chosen (as Restore in `setup-backup.sh`, therepos/proxmox): rows `name  [on]` (Green)/`[off]`,
  then `All`, `None`, `Done`, `Back`, with `More` for the next page of a long list. A key opens that one item at once;
  Space marks the highlighted row (arrows move, Shift+arrows a range); Enter or `Done` goes on with the marked ones.
  Nothing but a critical y/N needs Enter after a typed answer.
- Colours (16 console colours, the same in therepos/proxmox): banner Cyan, info Gray, warnings Yellow, errors Red,
  done Green, `[ASK?]` Magenta (bright, so a question stands out; never the yellow of `[WARN]`), rules and dimmed
  options DarkGray.
- Output files: `<Kind> <Subject> yyyyMMdd-HHmm`, device model names as one word with dashes; a second file in the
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
- Refinement: a rule recorded after the owner's correction gets a lint check when it can be checked mechanically.

## PowerShell pitfalls

- `"$var?"` reads a variable named `var?`: write `"${var}?..."`.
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
- `[Console]::ReadKey` fails in PowerShell ISE: a script meant to be pasted into ISE (filemap) keeps typed menu answers.

## Before pushing

- `scripts/lint.sh --fix --changed origin/main` must pass (needs `pwsh`, `shellcheck`). `--fix` repairs the
  bootstrap, shared blocks and CRLF; fix the rest by hand. Block or lint changes re-check every script.
- CI lints every PR and push (all scripts weekly) and pushes safe fixes to the PR branch, never to `main`.
- Work on a branch and open a PR (`gh api repos/<owner>/<repo>/pulls`; GraphQL `gh pr` commands are blocked here);
  merge it yourself, without asking, as soon as lint is green.
- Scripts cannot be run here: say so and list what to test on Windows.
- Check quoting (`ConvertTo-Arg` for 7-Zip; `Invoke-Step` arguments with spaces need their own quotes), `-LiteralPath` for user paths, menus via `[Console]::ReadKey`,
  other prompts via `Read-Ask`, and that `Test-Path` on user text cannot print an error.
- Also never commit internal server or share names (lint flags UNC paths other than `\\server\share`) or employer
  and client names.

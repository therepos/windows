## Usage

Visit [therepos.github.io/windows](https://therepos.github.io/windows/) for script commands and downloads.

## Structure

```
windows
├── AGENTS.md
├── CLAUDE.md
├── .github
│   └── workflows
├── apps
│   ├── <name>.ps1
│   ├── index.json
│   └── win11setup.json
├── references
└── scripts
    ├── sync-codes.sh
    ├── lint.sh
    └── docgen-pages.py
```

- **AGENTS.md** - the rules every script follows.
- **workflows** - on every change, GitHub checks the scripts, rebuilds the script page and deletes merged branches.
- **apps** - the scripts, one per tool.
  - **index.json** - the script list that `shortcuts` reads. Made by docgen-pages.py, so don't edit it.
  - **win11setup.json** - an optional preset for WinUtil, not used by `win11setup`.
- **references** - explainers shown on the script page's site.
- **sync-codes.sh** - script with the block `# >>> name` and `# <<< name` gets the same code.
- **lint.sh** - checks every script against `AGENTS.md` and fixes what is safe to fix.
- **docgen-pages.py** - builds the script page and `index.json` from the top lines of each script.

## Shared

```
sync-codes.sh
├── say
├── menukey
├── downloads
├── elevate
├── layout
├── shortcut
├── progress
├── agents
└── report
```

- **say** - coloured messages.
- **menukey** - the one-key menu and its questions: `<` back. `>` more. `Esc` main menu. `0` exits.
- **downloads** - finds the real Downloads folder.
- **elevate** - asks for admin and reopens the script in an admin window.
- **layout** - puts the script on the right half of the screen, File Explorer on the left.
- **shortcut** - adds a typed command that runs a saved copy. Turn it off and on to get the latest.
- **progress** - long steps shown as one progress line.
- **agents** - the known monitoring agents and what each one sees.
- **report** - builds the reports of `sysinfo` and `lagcheck`.

## References

- [Detection layers](https://therepos.github.io/windows/references/detection-layers.html) - where a file transfer can be seen on a managed laptop.

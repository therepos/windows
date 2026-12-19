## Usage

Visit [therepos.github.io/windows](https://therepos.github.io/windows/) for script commands and downloads.

## Structure

```
windows
├── AGENTS.md               # rules for AI agents
├── CLAUDE.md               # @AGENTS.md
├── .github
│   └── workflows
├── apps                    # one script per tool, one-word names
│   ├── index.json          # script list read by shortcuts.ps1 (generated)
│   └── win11setup.json     # optional WinUtil preset (separate from win11setup.ps1)
└── scripts
    ├── sync-blocks.sh      # standardise scripts (say, menukey, downloads, elevate, layout, shortcut, progress, agents, report)
    ├── lint.sh             # diagnose and repair scripts
    └── docgen-pages.py     # build github pages and apps/index.json
```

#!/usr/bin/env bash
# Purpose: Check scripts against AGENTS.md and fix what is safe to fix
# =============================================================================
# Usage:
#   scripts/lint.sh                    check all scripts, change nothing
#   scripts/lint.sh --fix              also fix bootstrap, shared blocks, line endings
#   scripts/lint.sh --changed <base>   only scripts changed since <base>
# =============================================================================
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 1

FIX=0
BASE=""
while (( $# )); do
    case "$1" in
        --fix)     FIX=1 ;;
        --changed) BASE="${2:?--changed needs a base, e.g. origin/main}"; shift ;;
        *)         echo "Unknown option '$1'"; exit 2 ;;
    esac
    shift
done

# Files that change the rules for every script: when one changes, check everything.
FULL_CHECK_TRIGGERS=(scripts/sync-codes.sh scripts/lint.sh .github/workflows/ci-lint.yml)

shopt -s nullglob
ALL=(apps/*.ps1 apps/*.bat apps/*.cmd apps/*.py scripts/*.sh scripts/*.py)

if [[ -n "$BASE" ]]; then
    mapfile -t CHANGED < <({ git diff --name-only --diff-filter=ACMR "$BASE"...HEAD
                             git diff --name-only --diff-filter=ACMR HEAD
                             git ls-files --others --exclude-standard; } 2>/dev/null | sort -u)
    full=0
    for t in "${FULL_CHECK_TRIGGERS[@]}"; do
        grep -qx "$t" < <(printf '%s\n' "${CHANGED[@]}") && { full=1; echo "[INFO] $t changed: checking every script"; }
    done
    if (( ! full )); then
        FILES=()
        for f in "${CHANGED[@]}"; do
            [[ -f "$f" ]] || continue
            for a in "${ALL[@]}"; do [[ "$f" == "$a" ]] && FILES+=("$f"); done
        done
        echo "[INFO] Checking ${#FILES[@]} changed script(s) since $BASE"
    fi
fi
if [[ -z "$BASE" ]] || (( full )); then FILES=("${ALL[@]}"); fi

REPO_RAW="https://github.com/therepos/windows/raw/main"
# ?$(Get-Random) makes GitHub serve the latest copy right after a merge (no 5-minute cache)
# shellcheck disable=SC2016
bootstrap() { printf '# irm "%s/%s?$(Get-Random)" | iex' "$REPO_RAW" "$1"; }
FENCE='# ============================================================================='
BFENCE=':: ============================================================================'

errors=0
bad() { printf '[FAIL] %s: %s\n' "$1" "$2"; errors=$((errors + 1)); }
line() { sed -n "${2}p" "$1" | tr -d '\r'; }
# The script's own lines: shared blocks left out
own() { tr -d '\r' < "$1" | sed '/^# >>> /,/^# <<< /d'; }

# --- Safe fixes --------------------------------------------------------------
if (( FIX )); then
    for f in "${FILES[@]}"; do
        case "$f" in
            *.ps1)
                l1="$(line "$f" 1)"; want="$(bootstrap "$f")"
                if [[ "$l1" == '# irm '* && "$l1" != "$want" ]]; then
                    awk -v w="$want" 'NR==1{print w; next} {print}' "$f" > "$f.tmp" && cat "$f.tmp" > "$f" && rm -f "$f.tmp"
                    echo "[FIX ] $f: bootstrap"
                fi ;;
            *.bat|*.cmd)
                if grep -qv $'\r$' < <(sed -n '$!p' "$f"); then
                    sed -i 's/\r$//; s/$/\r/' "$f"
                    echo "[FIX ] $f: CRLF line endings"
                fi ;;
        esac
    done
    scripts/sync-codes.sh | sed -n 's/^updated: /[FIX ] shared blocks: /p'
    python3 scripts/docgen-pages.py --index | sed -n 's/^updated: /[FIX ] script list: /p'
fi

for tool in shellcheck pwsh; do
    command -v "$tool" >/dev/null || { echo "[FAIL] $tool not installed"; exit 1; }
done

# header_ok <file> <fence> <first-fence-line>: fence on that line; any comment
# block right after it must end with a closing fence
header_ok() {
    local f="$1" fence="$2" n="$3" prefix="${2%% *}" last
    [[ "$(line "$f" "$n")" == "$fence" ]] || { bad "$f" "line $n must be the header fence"; return; }
    last="$(tr -d '\r' < "$f" | awk -v s=$((n + 1)) -v p="$prefix" 'NR>=s { if (index($0, p) == 1) l=$0; else exit } END { print l }')"
    [[ -z "$last" || "$last" == "$fence" ]] || bad "$f" "header comment block must end with a fence"
}

# --- Layout: scripts live in apps/ with one-word names --------------------------
for f in *.ps1 *.bat *.cmd *.py *.sh; do bad "$f" "scripts belong in apps/ (or scripts/ for repo helpers), not the root"; done
for f in "${FILES[@]}"; do
    [[ "$f" == apps/* ]] || continue
    [[ "$f" =~ ^apps/[a-z0-9]+\.(ps1|bat|cmd|py)$ ]] || bad "$f" "name must be one lowercase word"
done
# apps/ holds scripts, index.json and a script's own data file (<name>.json beside <name>.ps1)
for f in apps/*; do
    [[ "$f" =~ ^apps/[a-z0-9]+\.(ps1|bat|cmd|py)$ || "$f" == apps/index.json ]] && continue
    [[ "$f" =~ ^apps/([a-z0-9]+)\.json$ && -f "apps/${BASH_REMATCH[1]}.ps1" ]] && continue
    bad "$f" "apps/ holds scripts only (plus index.json and <script>.json data files)"
done
# Work details never go in this public repo: no UNC paths except the \\server\share placeholder
while IFS= read -r hit; do
    bad "${hit%%:*}" "line $(cut -d: -f2 <<<"$hit"): UNC path (internal server or share name?): use \\\\server\\share in examples"
done < <(grep -nE '\\\\[A-Za-z0-9][A-Za-z0-9.$-]*\\[A-Za-z0-9$]' apps/* AGENTS.md README.md 2>/dev/null | grep -vF '\\server\share')

# --- PowerShell --------------------------------------------------------------
PS=()
for f in "${FILES[@]}"; do
    [[ "$f" == *.ps1 ]] || continue
    PS+=("$f")
    l1="$(line "$f" 1)"
    if [[ "$l1" == '# irm '* ]]; then
        [[ "$l1" == "$(bootstrap "$f")" ]] || bad "$f" "bootstrap (line 1) is wrong (scripts/lint.sh --fix)"
        { grep -q '^# >>> layout$' "$f" && grep -q '^Set-WindowRight$' "$f"; } \
            || bad "$f" "needs the layout block and a top-level 'Set-WindowRight' call before the first screen"
        if grep -q "Choose 0-" <<<"$(own "$f")"; then
            { grep -q '^# >>> shortcut$' "$f" && grep -Eq 'Switch-Shortcut' "$f"; } \
                || bad "$f" "a script with a menu needs the shortcut block and a Shortcut row"
        fi
    elif [[ "$l1" != '# pwsh -File '* ]]; then
        bad "$f" "line 1 must be the bootstrap ('# irm ... | iex' or '# pwsh -File ...')"
    fi
    [[ "$(line "$f" 2)" == "# Purpose: "* ]] || bad "$f" "line 2 must be '# Purpose: ...'"
    header_ok "$f" "$FENCE" 3
    if [[ "$l1" == '# irm '* ]]; then
        grep -Fqx "\$ScriptUrl = 'https://github.com/therepos/windows/raw/main/$f'" < <(tr -d '\r' < "$f" | sed -E 's/^\$ScriptUrl +=/$ScriptUrl =/') \
            || bad "$f" "needs \$ScriptUrl = 'https://github.com/therepos/windows/raw/main/$f'"
        grep -Eq "^\\\$Version +=  *'[0-9]{4}\.[0-9]{2}\.[0-9]{2}\.[0-9]+'" "$f" || bad "$f" "needs \$Version = 'yyyy.MM.dd.n' near the top"
        grep -Eq "Write-Banner '[^'>]+'" <<<"$(own "$f")" || bad "$f" "needs a main title without ' > ' (Write-Banner 'Zipper'): it shows the version"
        grep -Eq 'Say[^|;]*Version \$Version' <<<"$(own "$f")" && bad "$f" "the version shows in the title of the main menu (Write-Banner), not on a line of its own"
    fi
    # Shared-block markers: each >>> has its <<< (an open marker makes sync-codes.sh drop the rest of the file)
    m="$(tr -d '\r' < "$f" | sed -nE 's/^# (>>>|<<<) ([a-z]+)$/\1 \2/p')"
    awk '$1==">>>" { if (open != "") bad=1; open=$2; next } $1=="<<<" { if (open != $2) bad=1; open="" } END { exit (bad || open != "") }' <<<"$m" \
        || bad "$f" "shared-block markers are not balanced (# >>> name ... # <<< name)"
    grep -Eiq 'press enter|then enter' <<<"$(own "$f")" && bad "$f" "never write 'press Enter' (Enter picks the default)"
    # Menus: rows via Write-Option, drawn by Read-Menu, repeated-use menus end each result with Read-Footer
    o="$(own "$f")"
    grep -Eq 'Say \(?"    [0-9]  -  ' <<<"$o" && bad "$f" "menu options use Write-Option '<key>' '<label>|<value>' (menukey block)"
    grep -Eq "Write-Option .0. |Write-Option .* 'Main menu'" <<<"$o" && bad "$f" "Read-Menu draws 0 Exit itself, and no row leads to the main menu: Esc goes back one screen at a time"
    grep -Eq "Write-Banner ['\"][A-Z0-9 -]{4,}( > |['\"])" <<<"$o" && bad "$f" "titles are in Title Case (Write-Banner 'File Sync > Settings')"
    if grep -Eq 'Read-Menu \$last' <<<"$o" && ! grep -q 'Read-Footer' <<<"$o"; then
        bad "$f" "a menu that returns after each result must end the result with Read-Footer"
    fi
    grep -Fq '[Environment]::Exit' <<<"$o" && bad "$f" "Exit ends the script (break / return) and leaves the PowerShell prompt: no [Environment]::Exit"
    for b in menukey:'Write-Option|Write-Banner|Read-Footer|Read-Confirm|Read-Menu|Read-Key' progress:'Invoke-Step|Wait-WithSpinner|Write-StepResult'; do
        if grep -Eq "(^|[^-])(${b#*:})\\b" <<<"$o" && ! grep -q "^# >>> ${b%%:*}$" "$f"; then
            bad "$f" "uses the ${b%%:*} block's functions without its markers"
        fi
    done
    # Status messages: Say adds the tag from the colour, Write-LiveLine draws the one live line
    grep -Eq '^[^#]*\[( OK |INFO|WARN|FAIL)\]' <<<"$o" && bad "$f" "tag written by hand: Say adds it from the colour (Green, Gray, Yellow, Red)"
    grep -Eq "(Say|Log) \(?[\"'] *(DONE|Done|FAILED|Failed|SKIPPED|ERROR|Error|WARNING|Warning)( -|:|\.)" <<<"$o" \
        && bad "$f" "status text repeats its tag (DONE, FAILED, Warning:): say only the result"
    grep -vq 'Page \$' < <(grep -E "^[^#]*Say .* of \\$.*'(Green|Yellow)'" <<<"$o") \
        && bad "$f" "closing line reads as progress (3 of 4): say 'Completed: 3 updated, 1 failed'"
    grep -Eq '"`r|0x2588' <<<"$(grep Write-Host <<<"$o")" && bad "$f" "own live line or bar: use Write-LiveLine and Clear-LiveLine (say block)"
    grep -q '^# >>> say$' "$f" || bad "$f" "needs the say block"
    LC_ALL=C grep -q '[^[:print:][:space:]]' "$f" && bad "$f" "non-ASCII characters (Windows PowerShell 5.1 misreads them)"
    grep -Eq 'Split-Path [^|;)}]*-LiteralPath[^|;)}]*-(Parent|Leaf|Qualifier|NoQualifier)|Split-Path [^|;)}]*-(Parent|Leaf|Qualifier|NoQualifier)[^|;)}]*-LiteralPath' "$f" && bad "$f" "Split-Path -LiteralPath cannot take -Parent/-Leaf in 5.1: use [IO.Path]::GetDirectoryName / GetFileName"
done
if (( ${#PS[@]} )); then
    PARSE="$(mktemp --suffix=.ps1)"
    cat > "$PARSE" <<'PWSH'
foreach ($f in $args) {
    $t = $null; $e = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path -LiteralPath $f).Path, [ref]$t, [ref]$e)
    foreach ($x in $e) { "{0}|line {1}: {2}" -f $f, $x.Extent.StartLineNumber, $x.Message }
}
PWSH
    while IFS= read -r msg; do [[ -n "$msg" ]] && bad "${msg%%|*}" "${msg#*|}"; done < <(pwsh -NoProfile -File "$PARSE" "${PS[@]}")
    rm -f "$PARSE"
fi

# --- Switches and settings show their menu again at once (Read-Footer -Stay), at any depth ---
while IFS='|' read -r f msg; do [[ -z "$f" ]] || bad "$f" "$msg"; done < <(python3 - "${PS[@]}" <<'PY'
import re, sys
block = re.compile(r"^# >>> (\w+)\n.*?^# <<< \1$", re.S | re.M)
for f in sys.argv[1:]:
    src = open(f, encoding="utf-8").read().replace("\r", "")
    src = block.sub(lambda m: "\n" * m.group(0).count("\n"), src)
    # Names whose value is on or off: variables set to 'on'/'off', functions that return them
    onoff = lambda text: re.search(r"['\"]\[?on\b[^'\"]*['\"]", text) and re.search(r"'\[?off\]?'", text)
    funcs = dict(re.findall(r"^function ([\w-]+)(.*?^\}|.*?\}$)", src, re.S | re.M))
    for m in re.finditer(r"^( *)(?::\w+ )?while \(.*?\) \{\n(.*?)^\1\}", src, re.S | re.M):
        body, n = m.group(2), src[:m.start()].count("\n") + 1
        rows = re.findall(r"^\s*Write-Option .*", body, re.M)
        if not rows:
            continue
        switches = [r for r in rows if "[on]" in r or "[off]" in r
                    or any(onoff(l) for v in re.findall(r"\$(\w+)", r) for l in re.findall(r"^\s*\$" + v + r" *=.*", body, re.M))
                    or any(onoff(funcs.get(c, "")) for c in re.findall(r"\(([A-Z]\w+-\w+)", r))]
        settings = re.search(r"Write-Banner ['\"][^'\"]*> Settings['\"]", body)
        if settings and re.search(r"Read-Footer(?! -Stay)", body):
            print(f"{f}|line {n}: a setting stops on its own screen: end it with Read-Footer -Stay, the menu row shows the result")
        elif switches and "Read-Footer -Stay" not in body and "Read-Footer" in body:
            print(f"{f}|line {n}: an on/off row stops on its own screen: end its branch with Read-Footer -Stay")
        if (settings or switches) and re.search(r"Read-Menu\)?\s*$", body, re.M):
            print(f"{f}|line {n}: a menu of switches or settings keeps the picked row highlighted: pass the last key to Read-Menu")
        if settings and all(re.search(r"Shortcut|'Back'|'Exit'", r) for r in rows):
            print(f"{f}|line {n}: a Settings menu with only Shortcut: put Shortcut on the main menu")
    # Rows: 'label|value', which Read-Menu lines up; only a switch has brackets; a row with a value is named for the thing
    for i, line in enumerate(src.split("\n"), 1):
        row = re.match(r"\s*(?:if \(.*?\) \{ |foreach .*?\{ |for .*?\{ )?Write-Option \S+ (.*)", line)
        if row:
            text = row.group(1)
            if re.search(r"Shortcut\b(?!\|\[\$short\]  \w+\")", text):
                print(f"{f}|line {i}: the Shortcut row is \"Shortcut|[$short]  <name>\"")
            elif re.search(r"\S +\[|\|\[(?!\$)(?!on\]|off\])|PadRight", text):
                print(f"{f}|line {i}: a row is 'label|value' (Write-Option '1' 'Port|8080'), with no spaces or brackets; only a switch shows [on] or [off]")
            elif re.match(r"['\"]Set .*\|", text):
                print(f"{f}|line {i}: a row with a value is named for the thing: 'Day|Sun', not 'Set day'")
        q = re.search(r"Read-Key (['\"])(.*?)\1 ", line)
        if q and not re.search(r"\[(y/N|Y/n)", q.group(2)):
            print(f"{f}|line {i}: a one-key question shows its default: Read-Key 'Continue anyway? [y/N]' 'yn' 'n'")
    main = re.search(r"Write-Banner '([^'>]+)'", src)
    for i, line in enumerate(src.split("\n"), 1):
        b = re.search(r"Write-Banner (['\"])(.*?)(?: > .*)?\1", line)
        if b and main and not line.lstrip().startswith("#") and b.group(2) != main.group(1):
            print(f"{f}|line {i}: a title is the full path from the main menu: '{main.group(1)} > ...'")
        if re.search(r"Say ['\"]  (Cancelled|Nothing (changed|removed|deleted|erased|copied)|Unchanged|Kept)\b[^'\"]*['\"] 'Gray'", line):
            print(f"{f}|line {i}: a cancelled question: use Say-Cancelled, so the menu shows again at once")
        if not line.lstrip().startswith("#"):
            # A list beside its heading: the heading's line, then Say-More for each item
            after = src.split("\n")[i] if i < src.count("\n") + 1 else ""
            if re.search(r"Say(?:-More)? (['\"]).*:\1", line) and re.search(r"foreach.*Say-More", after, re.I) \
                    or re.search(r"Say(?:-More)? (['\"]) *\w[\w ]*: +\$\(.*-join ', '\)\1", line):
                print(f"{f}|line {i}: a list starts beside its heading, one item to a line: Say-List 'Skills:' $names 'Green'")
            # A question goes through Read-Ask, Read-Confirm or Read-Key: they add the [ASK?] tag and show the way back
            if re.search(r"\bRead-Host\b|\[Console\]::ReadLine|\bWrite-Ask\b|-Confirm:?\$true", line):
                print(f"{f}|line {i}: ask with Read-Ask, Read-Confirm or Read-Key (menukey block): they show Esc Back")
            if re.search(r"Read-(?:Ask|Confirm|Key) \(?(['\"]) ", line):
                print(f"{f}|line {i}: pass the question without leading spaces; the helper adds the [ASK?] tag")
            a = re.search(r"Read-Ask (?:(['\"])(.*)|\S)", line)
            if a and re.search(r"blank = (?:menu|back|cancel)", a.group(2) or ""):
                print(f"{f}|line {i}: leave out how to cancel: the rows under the question say it")
            # Where Enter alone is an answer (a value in brackets, blank = ..., -Blank), Back must not count as that answer
            if a and re.search(r"\[\$|\(blank = (?!keep)|-Blank", line) and "AskBack" not in "".join(src.split("\n")[i - 1:i + 3]) \
                    and not re.search(r"if \(-not \$\w+\) \{ Say-Cancelled", src.split("\n")[i]):
                print(f"{f}|line {i}: Back would count as the blank answer here: if ($script:AskBack) {{ Say-Cancelled '...'; return }}")
PY
)

# --- Messages and questions: one line of at most 72 characters, a wait as the live line. Text beside them starts under
# their text: Say-More holds the indent, never typed spaces (shared blocks too) ---
while IFS='|' read -r f msg; do [[ -z "$f" ]] || bad "$f" "$msg"; done < <(python3 - "${PS[@]}" <<'PY'
import re, sys
typed = re.compile(r"""\b(Say|Log|Write-Host)\s+\(?(['"])(?:`n)*( +)(?=[^\s'"])""")
plain = re.compile(r"""'(?:White|Cyan|DarkGray|Magenta|DarkCyan)'""")
message = re.compile(r"""\b(Say|Say-List|Read-Ask|Read-Confirm|Read-Key) \(?(['"])( *)(\S.*?)\2""")
value = re.compile(r"\$\((?:[^()]|\((?:[^()]|\([^()]*\))*\))*\)|\$\{?\w+(?::\w+)?\}?(?:\.\w+)*")
menukey = re.compile(r"^# >>> menukey\n.*?^# <<< menukey$", re.S | re.M)
for f in sys.argv[1:]:
    # The menukey block draws the titles and menus, 2 in
    src = menukey.sub(lambda m: "\n" * m.group(0).count("\n"), open(f, encoding="utf-8").read().replace("\r", ""))
    for i, line in enumerate(src.split("\n"), 1):
        if line.lstrip().startswith("#"):
            continue
        for m in message.finditer(line):
            text = value.sub("", m.group(4))
            if (m.group(1) != "Say" or m.group(3) == "  ") and len(text) > 72:
                print(f"{f}|line {i}: {m.group(1)} text is {len(text)} characters; keep it to 72, a summary")
            if m.group(1) == "Say" and text.endswith("..."):
                print(f"{f}|line {i}: a wait shows the live line: Write-LiveLine 'Searching', then Clear-LiveLine")
        if re.search(r"Say-More .*?['\")] '(?:White|Gray|Cyan|DarkGray|Yellow|Red|Green)'", line.split("; Say '")[0].split('; Say "')[0]):
            print(f"{f}|line {i}: Say-More takes no colour: only the tag of a message has one")
        for m in typed.finditer(line):
            cmd, quote, gap = m.groups()
            rest = line[m.end():]
            # Say '  text' in a tag's colour is a message itself: look for the colour behind the text
            end = re.search(re.escape(quote) + r"(?=[\s;)}]|$)", rest)
            if cmd == "Say" and len(gap) == 2 and not plain.search(rest[end.end():].split(";")[0] if end else ""):
                continue
            # a title, a tag, or a word after other text on the same line
            if cmd == "Write-Host" and (len(gap) == 1 or rest.startswith("[")):
                continue
            print(f"{f}|line {i}: text beside messages starts under their text: Say-More 'text' (say block), no typed spaces")
PY
)

# --- Text on screen has no "you" or "your": shared blocks, here-strings and the Purpose line too ---
while IFS='|' read -r f msg; do [[ -z "$f" ]] || bad "$f" "$msg"; done < <(python3 - "${FILES[@]}" <<'PY'
import ast, re, sys
YOU = re.compile(r"\b(you|your|yours|yourself|yourselves)\b", re.I)
def code(line):  # a PowerShell line without its comment (a # outside quotes, at the start of a word)
    quote = ""
    for i, c in enumerate(line):
        if quote:
            quote = "" if c == quote else quote
        elif c in "'\"":
            quote = c
        elif c == "#" and (i == 0 or line[i - 1] in " \t;{}()"):
            return line[:i]
    return line
for f in sys.argv[1:]:
    if not re.match(r"apps/.*\.(ps1|py)$", f):
        continue
    src = open(f, encoding="utf-8", errors="replace").read().replace("\r", "")
    lines = src.split("\n")
    hits = {i for i, l in enumerate(lines, 1) if l.startswith("# Purpose:") and YOU.search(l)}
    if f.endswith(".ps1"):
        hits |= {i for i, l in enumerate(lines, 1) if YOU.search(code(l))}
    else:
        try:
            tree = ast.parse(src)
        except SyntaxError:
            continue  # reported below
        docs = {id(n.value) for n in ast.walk(tree) if isinstance(n, ast.Expr)}
        hits |= {n.lineno for n in ast.walk(tree)
                 if isinstance(n, ast.Constant) and isinstance(n.value, str) and id(n) not in docs and YOU.search(n.value)}
    for i in sorted(hits):
        if "# not own text" not in lines[i - 1]:
            print(f"{f}|line {i}: text on screen has no 'you' or 'your': name the thing ('Zip password needed once')")
PY
)

# --- Batch -------------------------------------------------------------------
for f in "${FILES[@]}"; do
    [[ "$f" == *.bat || "$f" == *.cmd ]] || continue
    [[ "$(line "$f" 1 | tr 'A-Z' 'a-z')" == "@echo off" ]] || bad "$f" "line 1 must be '@echo off'"
    [[ "$(line "$f" 2)" == ":: Purpose: "* ]] || bad "$f" "line 2 must be ':: Purpose: ...'"
    header_ok "$f" "$BFENCE" 3
    grep -qv $'\r$' < <(sed -n '$!p' "$f") && bad "$f" "needs CRLF line endings (scripts/lint.sh --fix)"
done

# --- Python ------------------------------------------------------------------
for f in "${FILES[@]}"; do
    [[ "$f" == *.py ]] || continue
    [[ "$(line "$f" 1)" == "#!/usr/bin/env python3" ]] || bad "$f" "line 1 must be '#!/usr/bin/env python3'"
    [[ "$(line "$f" 2)" == "# Purpose: "* ]] || bad "$f" "line 2 must be '# Purpose: ...'"
    header_ok "$f" "$FENCE" 3
    python3 -m py_compile "$f" 2>/dev/null || bad "$f" "python syntax error"
    [[ "$f" == apps/* ]] && grep -Eiq 'press enter|then enter' "$f" && bad "$f" "never write 'press Enter'"
done
find . -name __pycache__ -type d -prune -exec rm -rf {} + 2>/dev/null

# --- Repo helpers ------------------------------------------------------------
for f in "${FILES[@]}"; do
    [[ "$f" == scripts/*.sh ]] || continue
    bash -n "$f" 2>/dev/null || bad "$f" "bash syntax error (bash -n)"
    shellcheck -S warning "$f" >/dev/null || bad "$f" "shellcheck warnings (shellcheck -S warning $f)"
    [[ "$(line "$f" 2)" == "# Purpose: "* ]] || bad "$f" "line 2 must be '# Purpose: ...'"
    [[ "$(line "$f" 4)" == "# Usage:" ]] || bad "$f" "line 4 must be '# Usage:'"
    awk 'NR>4 && /^# =/ {exit} NR>4 && /^#           *[^ ]/ {found=1} END {exit !found}' "$f" \
        && bad "$f" "Usage entries must be one line each (no wrapping)"
done

# --- Script list: apps/index.json is current (all scripts; fast) ---
while IFS= read -r msg; do bad "${msg%%:*}" "${msg#*: }"; done < <(python3 scripts/docgen-pages.py --check)

# --- Shared-block copies match the source (all scripts; fast) ----------------
scripts/sync-codes.sh --check >/dev/null || bad "scripts/sync-codes.sh" "shared blocks out of sync (scripts/lint.sh --fix)"

if (( errors )); then
    echo "$errors problem(s)."
    exit 1
fi
echo "[ OK ] All scripts pass."

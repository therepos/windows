#!/usr/bin/env python3
# Purpose: Check what the PowerShell scripts show on screen against AGENTS.md (run by lint.sh)
# =============================================================================
# Usage:
#   scripts/lint-screens.py <file>...   apps/*.ps1, apps/*.py and sync-codes.sh: one line per problem, file|line N: text
# =============================================================================
"""Reads the PowerShell as tokens, so a message is found in quotes of either kind, built with -f or +, held in a
variable, or passed through a function that only hands it on (Log, Confirm-Action). Shared blocks are read once, in
sync-codes.sh. In a text, VALUE stands for a value and NAMES for a list joined with commas."""

import ast
import os
import re
import sys

VALUE, NAMES = "\0", "\1"
COLOURS = {"green", "yellow", "red", "gray", "white", "cyan", "darkgray", "magenta", "darkcyan", "blue", "black",
           "darkgreen", "darkyellow", "darkred", "darkblue", "darkmagenta"}
TAGGED = {"green", "yellow", "red", "gray"}
# What the commands of the shared blocks do with their first value, and their on/off switches
KINDS = {"say": "say", "say-more": "more", "say-list": "list", "say-cancelled": "cancelled", "write-liveline": "live",
         "write-host": "host", "write-warning": "host", "write-banner": "title",
         "read-ask": "ask", "read-confirm": "ask", "read-key": "ask"}
SWITCHES = {"whole", "nonewline", "assecurestring", "blank", "stay", "footer"}

# Exceptions, each with its reason
DRAWS = {"say", "menukey"}                  # blocks that draw the messages and menus themselves
HAND_TAGS = {"write-stepresult"}            # the result of a step: its time is dimmed, which Say cannot do
CLOSES_WINDOW = {"start-elevated"}          # only the admin window stays open
HIDDEN = "runmode"                          # if ($RunMode) { ... }: a scheduled run, nothing on screen

TAG = "tag written by hand: Say adds it from the colour (Green, Gray, Yellow, Red)"


# --- Tokens -------------------------------------------------------------------
class Tok:
    __slots__ = ("kind", "val", "start", "end", "parts")

    def __init__(self, kind, val, start, end, parts=None):
        self.kind, self.val, self.start, self.end, self.parts = kind, val, start, end, parts


LEX = re.compile(r"""
    (?P<skip>[ \t]+|`\n|\#[^\n]*|<\#.*?\#>)
  | (?P<here>@(?P<q>['"])[ \t]*\n.*?\n(?P=q)@)
  | (?P<str>'(?:[^']|'')*')
  | (?P<dq>")
  | (?P<open>[$@]?\(|@?\{)
  | (?P<close>[)}])
  | (?P<sep>\n|;|\|\|?|&&)
  | (?P<comma>,)
  | (?P<var>[$@](?:\{[^}]*\}|(?:\w+:(?=\w))?\w+|[?^$]))
  | (?P<word>(?:`.|[^\s'"(){};|,$`])+|.)
""", re.X | re.S)
IN_STRING = re.compile(r"`(?P<esc>.)|\"(?P<dbl>\")|(?P<end>\")|(?P<sub>\$\()|\$(?:\{(?P<brace>[^}]*)\}|(?P<name>(?:\w+:(?=\w))?\w+))", re.S)


def lex(src, pos=0, nested=False):
    """Tokens from pos; nested: up to the ) that ends a $( in a string. Returns them and where it stopped."""
    out, depth = [], 0
    while pos < len(src):
        m = LEX.match(src, pos)
        kind, text, end = m.lastgroup, m.group(), m.end()
        if kind == "q" or text.startswith(("@'", '@"')) and m.group("here"):
            out.append(Tok("here", text, pos, end))
        elif kind == "skip":
            pass
        elif kind == "str":
            out.append(Tok("str", "", pos, end, [("t", text[1:-1].replace("''", "'"))]))
        elif kind == "dq":
            parts, end = string(src, end)
            out.append(Tok("str", "", pos, end, parts))
        else:
            if kind == "open":
                depth += 1
            elif kind == "close":
                if nested and not depth:
                    return out, end
                depth -= 1
            elif kind == "var":
                text = text[1:].strip("{}").lower()
            out.append(Tok(kind, text, pos, end))
        pos = end
    return out, pos


def string(src, pos):
    """The parts of a "..." from after its quote: ("t", text), ("v", variable) and ("x", tokens of a $(...))."""
    parts, last = [], pos
    while True:
        m = IN_STRING.search(src, pos)
        if not m:
            return parts + [("t", src[last:])], len(src)
        if m.start() > last:
            parts.append(("t", src[last:m.start()]))
        pos = last = m.end()
        if m["end"]:
            return parts, pos
        if m["esc"] or m["dbl"]:
            parts.append(("t", {"n": "\n", "r": "\r", "t": "\t"}.get(m["esc"], m["esc"]) or '"'))
        elif m["sub"]:
            toks, pos = lex(src, pos, nested=True)
            last = pos
            parts.append(("x", toks))
        else:
            parts.append(("v", (m["brace"] or m["name"]).lower()))


def closing(toks):
    """Index of the bracket that closes each open one."""
    out, stack = {}, []
    for i, t in enumerate(toks):
        if t.kind == "open":
            stack.append(i)
        elif t.kind == "close" and stack:
            out[stack.pop()] = i
    for i in stack:
        out[i] = len(toks) - 1
    return out


def lists(toks):
    """toks, and the tokens of every $(...) inside its strings."""
    yield toks
    for t in toks:
        for kind, sub in t.parts or ():
            if kind == "x":
                yield from lists(sub)


def split(toks, *words):
    """toks cut at these operators, outside brackets."""
    out, depth = [[]], 0
    for t in toks:
        depth += {"open": 1, "close": -1}.get(t.kind, 0)
        if not depth and t.kind == "word" and t.val.lower() in words:
            out.append([])
        else:
            out[-1].append(t)
    return out


class Call:
    """One command: its arguments in order, the named ones, and where it stands."""

    def __init__(self, name, toks, i, close, switches=frozenset()):
        self.name, self.pos, self.args, self.named, self.end = name, toks[i].start, [], {}, toks[i].end
        args, j, key = [], i + 1, None
        while j < len(toks) and toks[j].kind not in ("sep", "close"):
            k = close.get(j, j) + 1
            while k < len(toks) and toks[k].start == toks[k - 1].end and toks[k].kind not in ("sep", "close", "comma"):
                k = close.get(k, k) + 1
            args.append(toks[j:k])
            self.end, j = toks[k - 1].end, k
        joined = False
        for a in args:
            first = a[0]
            if first.kind == "comma":
                joined = True
                a = a[1:]
                if not a:
                    continue
            if joined and self.args:
                self.args[-1] = self.args[-1] + a      # a, b: one argument
                joined = False
                continue
            m = re.fullmatch(r"-([A-Za-z]\w*)(:?)", a[0].val) if a[0].kind == "word" else None
            if m and key is None:
                name = m[1].lower()
                if m[2]:
                    self.named[name] = a[1:]
                elif name in SWITCHES | set(switches):
                    self.named[name] = []
                else:
                    key = name
            elif key:
                self.named[key] = a
                key = None
            else:
                self.args.append(a)
        if key:
            self.named[key] = []


class Func:
    def __init__(self, name, start, end, params, switches, body):
        self.name, self.start, self.end, self.params, self.switches, self.body = name, start, end, params, switches, body


# --- One script ---------------------------------------------------------------
class Script:
    def __init__(self, path, src, blocks=()):
        self.path, self.src, self.blocks = path, src, blocks
        self.toks, _ = lex(src)
        self.close = closing(self.toks)
        self.all = [(t, closing(t)) for t in lists(self.toks)]
        self.funcs = self.functions()
        self.hidden = [(self.toks[i].start, self.toks[self.close[i]].end) for i in self.guards(rf"\$?{HIDDEN}")]
        # A function that only a scheduled run calls shows nothing either
        for f in self.funcs if self.hidden else ():
            used = [c.pos for c in self.calls(f.name)]
            if used and all(any(a <= p < b for a, b in self.hidden) for p in used):
                self.hidden.append((f.start, f.end))
        self.found = {}
        self.cache = {}

    def line(self, pos):
        return self.src.count("\n", 0, pos) + 1

    def bad(self, pos, text):
        self.found.setdefault((self.line(pos), text))

    def block(self, pos):
        return next((n for n, a, b in self.blocks if a <= pos < b), "")

    def func(self, pos):
        return min((f for f in self.funcs if f.start <= pos < f.end), key=lambda f: f.end - f.start, default=None)

    def functions(self):
        out, toks = [], self.toks
        for i, t in enumerate(toks):
            if t.kind != "word" or t.val.lower() != "function" or i + 2 >= len(toks) or toks[i + 1].kind != "word":
                continue
            j, params, switches = i + 2, [], set()
            head = []
            if toks[j].val == "(":
                head, j = toks[j + 1:self.close[j]], self.close[j] + 1
            if j >= len(toks) or toks[j].val != "{":
                continue
            body = toks[j + 1:self.close[j]]
            k = next((n for n in range(j + 1, self.close[j]) if toks[n].kind != "sep"), None)
            if not head and k and toks[k].val.lower() == "param" and toks[k + 1].val == "(":
                head = toks[k + 2:self.close[k + 1]]
            for part in self.commas(head):
                v = next((t for t in part if t.kind == "var"), None)
                if v:
                    params.append(v.val)
                    if any(t.kind == "word" and "[switch]" in t.val.lower() for t in part):
                        switches.add(v.val)
            out.append(Func(toks[i + 1].val.lower(), t.start, toks[self.close[j]].end, params, switches, body))
        return out

    @staticmethod
    def commas(toks):
        out, depth = [[]], 0
        for t in toks:
            depth += {"open": 1, "close": -1}.get(t.kind, 0)
            if t.kind == "comma" and not depth:
                out.append([])
            else:
                out[-1].append(t)
        return out

    def guards(self, condition, start=0, end=None):
        """The { of every block that runs when the condition holds: if (...) {, and '3' { in a switch."""
        for i, t in enumerate(self.toks):
            if t.start < start or end is not None and t.end > end or t.val != "{":
                continue
            j = i - 1
            if j >= 0 and self.toks[j].val == ")":
                j = next(k for k, c in self.close.items() if c == j)
                if self.toks[j - 1].val.lower() in ("if", "elseif") and re.fullmatch(condition, self.raw(j + 1, self.close[j]), re.I):
                    yield i
            elif j >= 0 and self.toks[j].kind == "str" and re.fullmatch(condition, self.raw(j, j + 1), re.I):
                yield i

    def raw(self, i, j):
        return self.src[self.toks[i].start:self.toks[j - 1].end] if i < j else ""

    def calls(self, *names, extra=None):
        """Every call of these commands, also inside brackets and the $(...) of a string."""
        for toks, close in self.all:
            for i, t in enumerate(toks):
                if t.kind != "word" or t.val.lower() not in names:
                    continue
                if i and toks[i - 1].kind == "word" and toks[i - 1].val.lower() == "function":
                    continue
                if i + 1 < len(toks) and toks[i + 1].val in ("=", "-eq"):
                    continue
                f = next((f for f in self.funcs if f.name == t.val.lower()), None)
                yield Call(t.val.lower(), toks, i, close, f.switches if f else ())

    # --- Texts ---
    def assigned(self, name, pos):
        """The texts a variable can hold here, when every one of its values in this function can be read; else None."""
        f = self.func(pos)
        key = (name, f and f.start)
        if key not in self.cache:
            self.cache[key] = None                          # a variable made from itself
            self.cache[key] = self.values(name, f) or (self.values(name, None) if f and name not in f.params else None)
        return self.cache[key]

    def values(self, name, f, parts=False):
        """parts: what it can start with, when more is added later."""
        if f and name in f.params:
            return None
        out, toks = [], self.toks
        for i, t in enumerate(toks):
            if t.kind != "var" or t.val != name or self.func(t.start) is not f or i + 1 >= len(toks):
                continue
            op = toks[i + 1].val.lower()
            if op in ("+=", "in", "++") and not parts:
                return None
            if op != "=":
                continue
            out += self.texts(self.statement(i + 2), t.start)
        return out

    def statement(self, i):
        """The tokens of an expression that starts at i, an else on the next line too."""
        j, toks = i, self.toks
        while j < len(toks) and toks[j].kind != "close":
            if toks[j].kind == "sep":
                k = j
                while k < len(toks) and toks[k].val == "\n":
                    k += 1
                if k >= len(toks) or toks[k].val.lower() not in ("else", "elseif") or toks[j].val != "\n":
                    break
                j = k
            j = self.close.get(j, j) + 1
        return [t for t in toks[i:j] if t.val != "\n"]

    def text(self, t, pos, whole=False):
        """What a string shows. whole: variables with one known text are filled in (titles)."""
        out = ""
        for kind, part in t.parts:
            if kind == "t":
                out += part
            elif kind == "x":
                out += NAMES if self.joined(part, pos) else VALUE
            else:
                known = self.assigned(part, pos)
                if known and (all(k and not k.strip(" ") for k in known) or whole and len(known) == 1):
                    out += known[0]
                elif known and all(k == NAMES for k in known):
                    out += NAMES
                else:
                    out += VALUE
        return out

    def joined(self, toks, pos):
        """Is this a list of names joined with commas, here or by a function that does nothing else?"""
        while toks and toks[0].val in ("(", "$(", "@(") and closing(toks)[0] == len(toks) - 1:
            toks = toks[1:-1]
        cut = split(toks, "-join")
        if len(cut) == 2 and len(cut[1]) == 1 and cut[1][0].kind == "str":
            return self.text(cut[1][0], pos).strip() == ","
        if toks and toks[0].kind == "word":
            f = next((f for f in self.funcs if f.name == toks[0].val.lower()), None)
            return bool(f and f.body and not any(t.kind == "sep" and t.val != "|" for t in f.body) and self.joined(f.body, pos))
        return False

    def texts(self, toks, pos, whole=False):
        """Every text an argument or expression can be."""
        toks = [t for t in toks if t.val != "\n"]
        if not toks:
            return [VALUE]
        close = closing(toks)
        if toks[0].val in ("(", "$(", "@(") and close[0] == len(toks) - 1:
            return self.texts(toks[1:-1], pos, whole)
        if toks[0].kind == "word" and toks[0].val.lower() in ("if", "switch"):
            out = []
            for i, t in enumerate(toks):
                if t.val == "{" and i in close and not any(a < i < b for a, b in close.items()):
                    out += self.texts(toks[i + 1:close[i]], pos, whole)
            return out or [VALUE]
        cut = split(toks, "-f")
        if len(cut) == 2:
            values = [NAMES if self.joined(v, pos) or v and self.texts(v, pos) == [NAMES] else VALUE for v in self.commas(cut[1])]

            def put(m):
                n = int(m[1])
                return values[n] if n < len(values) else VALUE
            return [re.sub(r"\{(\d+)[^}]*\}", put, t) for t in self.texts(cut[0], pos, whole)]
        cut = split(toks, "+")
        if len(cut) > 1 and cut[0]:
            return ["".join(self.texts(c, pos, whole)[0] for c in cut)]
        if self.joined(toks, pos):
            return [NAMES]
        if len(toks) == 3 and toks[0].kind == "str" and toks[1].val == "*" and toks[2].val.isdigit():
            return [self.text(toks[0], pos) * int(toks[2].val)]
        if len(toks) == 1:
            t = toks[0]
            if t.kind == "str":
                held = [p for p in t.parts if p[0] != "t" or p[1].strip()]
                if len(held) == 1 and held[0][0] == "v" and t.parts[-1] is held[0]:     # "  $msg": its texts are the message
                    known = self.assigned(held[0][1], pos)
                    if known:
                        return ["".join(p[1] for p in t.parts[:-1]) + k for k in known]
                return [self.text(t, pos, whole)]
            if t.kind == "var":
                return self.assigned(t.val, pos) or [VALUE]
            if t.kind == "word":
                return [t.val]
        return [VALUE]

    # --- Wrappers: functions that hand a value on to a command of the blocks as its text ---
    def wrappers(self):
        """{function: {parameter: (kind, text in front)}}"""
        out = {"say-cancelled": {"text": ("cancelled", "")}}
        for _ in range(2):
            for c in list(self.calls(*KINDS, *out)):
                f = self.func(c.pos)
                if not f or f.name in KINDS or self.block(c.pos):
                    continue
                for kind, front, arg in self.shown(c, out):
                    if len(arg) != 1 or arg[0].kind not in ("var", "str"):
                        continue
                    parts = arg[0].parts or [("v", arg[0].val)]
                    lead = ""
                    if parts[0][0] == "t" and not parts[0][1].strip(" "):
                        lead, parts = parts[0][1], parts[1:]
                    rest = "".join(p[1] for p in parts[1:] if p[0] == "t")
                    if parts and parts[0][0] == "v" and parts[0][1] in f.params \
                            and not re.search(r"\w", re.sub(r"\[[^\]]*\]", "", rest)):
                        known = out.setdefault(f.name, {})
                        if known.get(parts[0][1], ("more",))[0] in ("more", "host"):
                            known[parts[0][1]] = (kind, front + lead)
        return out

    def shown(self, c, wraps):
        """(kind, text in front, argument) for each value of a call that reaches the screen."""
        if c.name in KINDS:
            arg = c.args[0] if c.args else c.named.get("object") or c.named.get("prompt")
            if arg:
                yield KINDS[c.name], "", arg
            return
        f = next(f for f in self.funcs if f.name == c.name)
        if "fileonly" in c.named:                           # Log -FileOnly: the log only
            return
        places = [p for p in f.params if p not in f.switches and p not in c.named]
        for p, (kind, front) in wraps[c.name].items():
            arg = c.named.get(p) or (c.args[places.index(p)] if p in places and places.index(p) < len(c.args) else None)
            if arg:
                yield ("more", "", arg) if "more" in c.named else (kind, front, arg)

    # --- Checks ---
    def check(self):
        self.wraps = self.wrappers()
        self.screens = [(c, kind, front, arg) for c in self.calls(*KINDS, *self.wraps) for kind, front, arg in self.shown(c, self.wraps)
                        if not any(a <= c.pos < b for a, b in self.hidden) and self.block(c.pos) not in DRAWS]
        for c, kind, front, arg in self.screens:
            if kind not in ("title", "live"):
                for t in dict.fromkeys(self.texts(arg, c.pos)):
                    self.message(c, kind, front + t)
            if kind != "title" and re.search(r"\$\{?(?:script:)?Version\b", self.src[c.pos:c.end], re.I):
                self.bad(c.pos, "the version shows in the title of the main menu (Write-Banner), not on a line of its own")
        self.headings()
        self.input()
        if not self.blocks:
            self.menus()
        return [f"{self.path}|line {n}: {text}" for n, text in sorted(self.found)]

    def message(self, c, kind, text):
        bad = lambda says: self.bad(c.pos, says)
        words = re.sub(f"[{VALUE}{NAMES}]", "", text)
        lead = len(text.lstrip("\n")) - len(text.lstrip("\n ")) if text.strip() else 0
        plain = text.strip()
        f = self.func(c.pos)
        tag = f and f.name in HAND_TAGS
        colour = self.texts(c.args[1], c.pos)[0].lower() if len(c.args) > 1 else ""
        # Tags: Say adds them, and the text does not repeat them
        if kind != "ask" and re.search(r"[^. ]\.\.\.?$", plain):
            bad("a wait shows the live line: Write-LiveLine 'Searching', then Clear-LiveLine; no dots at the end")
        if re.match(r"\[(?: OK |INFO|WARN|FAIL|ASK\?|[A-Z]{2,7}|[!*+xi-])\]", plain):
            if not tag:
                bad(TAG)
            return
        if kind in ("say", "list", "more") and re.match(
                r"(?i:(?:done|failed|error|warning|success|successful|successfully|info|note|ok)(?: -|:|\.|!|$)|(?:an )?error(?: has)? occurr?ed)|(?:.*\W)?(?:DONE|FAILED|SKIPPED|ERROR|WARNING)\b", plain):
            bad("status text repeats its tag (DONE, FAILED, Warning:): say only the result")
        # One line, a summary
        if kind in ("list", "ask", "cancelled") or kind == "say" and lead == 2:
            if len(words.strip()) > 72:
                bad(f"{'question' if kind == 'ask' else 'message'} is {len(words.strip())} characters without its values; keep it to 72, a summary")
        if re.match(rf"[\[(]?[{VALUE}\d]+ ?/ ?[{VALUE}\d]+[\])]?(?:\s|$)|[\[(][{VALUE}\d]+ of [{VALUE}\d]+[\])]", plain):
            bad("a job counter printed as lines: the one live line shows it (Write-LiveLine '3 of 40  Copying')")
        # Where text stands: under the text of the messages, through Say-More
        beside = "text beside messages starts under their text: Say-More 'text' (say block), no typed spaces"
        if kind == "say" and plain and text != VALUE and text != NAMES:
            if lead == 0:
                bad("text without a tag goes through Say-More; a message starts with 2 spaces, where its tag comes")
            elif lead != 2 or colour in COLOURS - TAGGED:
                bad(beside)
        if kind == "more" and len(c.args) > 1 and c.name == "say-more" or kind == "more" and "foregroundcolor" in c.named:
            bad("Say-More takes no colour: only the tag of a message has one")
        if kind == "host" and plain and not tag:
            if "\r" in text or "0x2588" in self.src[c.pos:c.end]:
                bad("own live line or bar: use Write-LiveLine and Clear-LiveLine (say block)")
            # A cell of the row that Say-More -NoNewline began
            elif not ("nonewline" in c.named and lead == 1):
                bad(beside)
        # Rows, keys and the prompt are drawn by Read-Menu
        if re.match(r"(?:\d +- +|\[\d\] +|\d\) +|0 +Exit\b)", plain):
            bad("menu options use Write-Option '<key>' '<label>|<value>' (menukey block)")
        if re.match(rf"(?:Choose|Choice|Select|Pick|Your choice|Option)(?: an? option| a number)?\b[ (\[]*(?:\d|:|{VALUE} ?[-:]|$)", plain, re.I):
            bad("Read-Menu draws the prompt under a menu and reads the key")
        if re.search(r"\b(?:blank|empty|nothing)\b[^).]*\b(?:menu|(?:go|goes) back|= back|cancels?|= exit)\b", plain, re.I):
            bad("leave out how to cancel: the rows under the question say it")
        if f"{NAMES}" in plain and re.match(rf"\w[^:{VALUE}{NAMES}]*: +{NAMES}[.)]?$", plain):
            bad("a list starts beside its heading, one item to a line: Say-List 'Skills:' $names 'Green'")
        if kind == "say" and colour in ("gray", "") and re.match(
                r"(?:Cancelled|Nothing (?:was )?(?:changed|removed|deleted|erased|copied|saved)|Unchanged|Kept)\b|[^.]* unchanged\.?$", plain):
            bad("a cancelled question: use Say-Cancelled, so the menu shows again at once")
        if kind == "ask":
            self.question(c, text, plain)

    def question(self, c, text, plain):
        if text.startswith(" "):
            self.bad(c.pos, "pass the question without leading spaces; the helper adds the [ASK?] tag")
        default = re.search(r"\[(?:(y/N)|(Y/n))", plain)
        if c.name == "read-key":
            keys = self.texts(c.args[1], c.pos)[0] if len(c.args) > 1 else ""
            picks = self.texts(c.args[2], c.pos)[0] if len(c.args) > 2 else ""
            if "y" in keys and "n" in keys:
                if not default:
                    self.bad(c.pos, "a one-key question shows its default: Read-Key 'Continue anyway? [y/N]' 'yn' 'n'")
                elif picks != VALUE and picks != ("n" if default[1] else "y"):
                    self.bad(c.pos, "the default shown is the one Enter picks: [y/N] with 'n', [Y/n] with 'y'")
        elif c.name == "read-ask" and re.search(r"\by/n\b", plain):
            self.bad(c.pos, "a y/n question shows its default: Read-Key 'Continue anyway? [y/N]' 'yn' 'n'")

    def headings(self):
        """A heading, then a loop that writes its items under it."""
        for c, kind, front, arg in self.screens:
            if kind not in ("say", "more"):
                continue
            text = self.texts(arg, c.pos)[0].strip()
            if not text.endswith(":"):
                continue
            i = next((i for i, t in enumerate(self.toks) if t.start >= c.end and t.kind != "sep"), None)
            if i is None:
                continue
            j = i
            while j < len(self.toks) and self.toks[j].val != "{" and self.toks[j].val != "\n":
                j = self.close.get(j, j) + 1
            if j >= len(self.toks) or self.toks[j].val != "{" or "foreach" not in self.raw(i, j).lower():
                continue
            start, end = self.toks[j].start, self.toks[self.close[j]].end
            item = next((a for d, k, _, a in self.screens if k == "more" and start < d.pos < end), None)
            # A heading too long to share a line with has its list 2 in under it
            if item and not (len(text) > 30 and self.texts(item, c.pos)[0].startswith("  ")):
                self.bad(c.pos, "a list starts beside its heading, one item to a line: Say-List 'Skills:' $names 'Green'")

    def input(self):
        """Questions asked another way, and how a script ends."""
        bare = list(re.sub(r"[^\n]", " ", self.src))
        for toks, _ in self.all:
            for t in toks:
                if t.kind == "str" and self.block(t.start) not in DRAWS and re.search(r"\[(?: OK |INFO|WARN|FAIL|ASK\?)\]", self.text(t, t.start)):
                    f = self.func(t.start)
                    if not (f and f.name in HAND_TAGS):
                        self.bad(t.start, TAG)
                if t.kind not in ("str", "here", "sep"):
                    bare[t.start:t.end] = self.src[t.start:t.end]
        bare = "".join(bare)
        asks = (r"\bRead-Host\b|\bWrite-Ask\b|\[(?:System\.)?Console\]::Read(?:Line)?\b(?!Key)|\bPromptForChoice\b|\bUI\.ReadLine|\bGet-Credential\b|-Confirm:?\$true"
                r"|(?m:^|[;{]) *(?:pause|choice(?:\.exe)?)\b"
                # a key that is thrown away only ends a wait
                r"|(?<!\[void\])(?<!\$null = )(?:\[(?:System\.)?Console\]::ReadKey\b|\$Host\.UI\.RawUI\.ReadKey\b)(?![^\n;}]*\| *Out-Null)")
        ends = r"\[(?:System\.)?Environment\]::Exit\b|\bSetShouldExit\b|\bStop-Process\b[^\n;}]*\$PID\b|(?m:^|[;{}]) *exit\b"
        for m in re.finditer(asks, bare, re.I):
            if self.block(m.start()) not in DRAWS:
                self.bad(m.start() + len(m[0]) - len(m[0].lstrip(" ;{")), "ask with Read-Ask, Read-Confirm or Read-Key (menukey block): they show Esc Back")
        for m in re.finditer(r"\bWrite-Progress\b", bare, re.I):
            self.bad(m.start(), "own live line or bar: use Write-LiveLine and Clear-LiveLine (say block)")
        for m in re.finditer(ends, bare, re.I):
            f = self.func(m.end())
            if not any(a <= m.end() <= b for a, b in self.hidden) and not (f and f.name in CLOSES_WINDOW):
                self.bad(m.end() - 1, "Exit ends the script (break / return) and leaves the PowerShell prompt")

    # --- Menus ---
    def menus(self):
        titles = [(c, t) for c, kind, _, arg in self.screens if kind == "title" for t in self.texts(arg, c.pos, whole=True)]
        tops = [(c, t) for c, t in titles if c.name == "write-banner" and " > " not in t and VALUE not in t]
        main = next((t for c, t in tops if not self.func(c.pos)), tops[0][1] if tops else None)
        menus, rows, last = [], [], 0
        options = sorted([c for c in self.calls("write-option") if len(c.args) > 1] + list(self.calls("read-menu")), key=lambda c: c.pos)
        for c in options:
            if c.name == "write-option":
                rows.append((c, self.texts(c.args[0], c.pos)[0], [t for t in self.texts(c.args[1], c.pos)]))
                continue
            f = self.func(c.pos)
            mine = [r for r in rows if self.func(r[0].pos) is f]
            rows = []
            if mine:
                start = max([last] + ([f.start] if f else [0]))
                title = next((t for b, t in reversed(titles) if start <= b.pos < mine[0][0].pos), "")
                menus.append((c, title, mine))
            last = c.pos
        for c, _, rows in menus:
            for r in rows:
                self.row(*r)
        for c, title, rows in menus:
            self.menu(c, title, rows, main)
        self.titles(titles, main, menus)
        if menus:
            shortcut = [c for _, _, rows in menus for c, _, texts in rows if any(t.startswith("Shortcut") for t in texts)]
            if "# >>> shortcut" not in self.full or not shortcut or not list(self.calls("switch-shortcut")):
                self.bad(menus[-1][0].pos, "a script with a menu has the shortcut block and a Shortcut row, in Settings or last on the main menu")

    def row(self, c, key, texts):
        stem = os.path.basename(self.path).rsplit(".", 1)[0]
        for text in texts:
            label, _, value = text.partition("|")
            if label.startswith("Shortcut"):
                if not re.fullmatch(rf"Shortcut\|\[{VALUE}\]  {stem}", text):
                    self.bad(c.pos, f'the Shortcut row is "Shortcut|[$short]  {stem}"')
                continue
            held = re.match(r"\[\$\(?(\w+)", value and self.src[c.pos:c.end].partition("|")[2])
            known = self.assigned(held[1].lower(), c.pos) if held else None
            if re.search(rf"  |\[|: *[{VALUE}\d]|\([{VALUE}]\)", label) or "PadRight" in self.src[c.pos:c.end] or re.match(r" |\(", value) \
                    or value.startswith("[") and not re.match(r"\[(?:on|off)\]", value) \
                    and not (value.startswith(f"[{VALUE}]") and (not known or set(known) <= {"on", "off"})):
                self.bad(c.pos, "a row is 'label|value' (Write-Option '1' 'Port|8080'), with no spaces or brackets; only a switch shows [on] or [off]")
            elif value and re.match(r"(?:Set|Change|Edit|Choose|Select|Pick) ", label):
                self.bad(c.pos, "a row with a value is named for the thing: 'Day|Sun', not 'Set day'")
            if key == "0" or re.match(r"(?:Exit|Quit|Main menu)$", label, re.I):
                self.bad(c.pos, "Read-Menu draws 0 Exit itself, and no row leads to the main menu: Esc goes back one screen at a time")

    def onoff(self, c, texts):
        """Does the row show [on] or [off]: in its text, a variable or what a function returns?"""
        if any(re.search(r"\|\[(?:on|off)\]", t) for t in texts):
            return True
        code = self.src[c.pos:c.end]
        for v in re.findall(r"\|\[?\$(\w+)", code):
            f = self.func(c.pos)
            known = self.values(v.lower(), f, True) or self.values(v.lower(), None, True) or []
            if any(re.match(r"\[?on\b", k) for k in known) and any(re.match(r"\[?off\b", k) for k in known):
                return True
        for name in re.findall(r"(?:\|\$| )\(([A-Z]\w+-\w+)", code):
            f = next((f for f in self.funcs if f.name == name.lower()), None)
            if f and re.search(r"['\"]\[?on\b[^'\"]*['\"]", self.src[f.start:f.end]) and re.search(r"'\[?off\]?'", self.src[f.start:f.end]):
                return True
        return False

    def menu(self, c, title, rows, main):
        labels = [(r, {t.partition("|")[0] for t in r[2]}) for r in rows]
        if title != main:
            other = next((r for r, names in labels if any(re.match(r"(?:Return|Go back|Previous|Cancel|Close)\b|Back .", n, re.I) for n in names)), None)
            if other:
                self.bad(other[0].pos, "the row that goes back is named Back")
            elif not any("Back" in names for _, names in labels):
                self.bad(c.pos, "every menu but the main one has Back: Write-Option '<' 'Back'")
        switches = [r for r in rows if self.onoff(r[0], r[2])]
        settings = title.endswith("> Settings")
        if (title == main or settings or switches) and not c.args:
            self.bad(c.pos, "a menu keeps the picked row highlighted: pass the last key to Read-Menu")
        if settings and all(names & {"Shortcut", "Back"} for _, names in labels):
            self.bad(c.pos, "a Settings menu with only Shortcut: put Shortcut on the main menu")
        if title == main:
            at = next((i for i, (_, names) in enumerate(labels) if "Shortcut" in names), None)
            # A row that comes and goes stands last, so the other keys stay the same (tweaks: Restart now)
            after = [r for r, _ in labels[at + 1:] if not self.conditional(r[0].pos)] if at is not None else []
            if after:
                self.bad(after[0][0].pos, "Shortcut is the last row of the main menu, after the actions")
        start, end = self.loop(c.pos)
        footers = [f for f in self.calls("read-footer") if start <= f.pos < end]
        stops = lambda found: [f for f in found if "stay" not in f.named]
        if settings:
            for f in stops(footers):
                self.bad(f.pos, "a setting stops on its own screen: end it with Read-Footer -Stay, the menu row shows the result")
            return
        picked = lambda key: [(self.toks[i].start, self.toks[self.close[i]].end) for i in
                              self.guards(rf"\$\w+ -eq '{re.escape(key)}'|'{re.escape(key)}'", start, end)]
        of = {r[1]: [f for f in footers if any(a <= f.pos < b for a, b in picked(r[1]))] for r in rows if VALUE not in r[1]}
        shared = [f for f in footers if not any(f in found for found in of.values())]
        for r in switches:
            mine = of.get(r[1]) or ([] if any("stay" in f.named for f in shared) else shared)
            for f in stops(mine):
                self.bad(f.pos, "an on/off row stops on its own screen: end its branch with Read-Footer -Stay")

    def conditional(self, pos):
        line = self.src[self.src.rfind("\n", 0, pos) + 1:pos]
        return bool(re.match(r"\s*if \(", line))

    def loop(self, pos):
        """The innermost while or do around a place, else its function."""
        best = None
        for i, j in self.close.items():
            a, b = self.toks[i], self.toks[j]
            if a.val == "{" and a.start < pos < b.start and i:
                k = i - 1
                if self.toks[k].val == ")":
                    k = next(n for n, m in self.close.items() if m == k) - 1
                if self.toks[k].val.lower() in ("while", "do") and (not best or a.start > best[0]):
                    best = (a.start, b.end)
        f = self.func(pos)
        return best or ((f.start, f.end) if f else (0, len(self.src)))

    def titles(self, titles, main, menus):
        if not main:
            return
        small = {"and", "or", "of", "to", "the", "for", "in", "a", "on", "by", "with"}
        if re.fullmatch(r"[A-Z0-9 -]{4,}", main) or any(w[0].islower() and w not in small for w in main.split()):
            self.bad(next(c.pos for c, t in titles if t == main), "titles are in Title Case (Write-Banner 'File Sync > Settings')")
        bare = lambda s: re.sub(r" \([^)]*\)$", "", s)          # a row's note in round brackets may be left out
        for c, title in titles:
            first = title.split(" > ")[0]
            if VALUE in first:
                continue
            if first != main:
                self.bad(c.pos, f"a title is the full path from the main menu: '{main} > ...'")
                continue
            path, _, name = title.rpartition(" > ")
            for _, menu, rows in menus:
                if not path or menu != path:
                    continue
                labels = {key: {bare(t.partition("|")[0]) for t in texts} for _, key, texts in rows}
                names = {n for l in labels.values() for n in l}
                if any(n.startswith(VALUE) for n in names):
                    continue
                table = self.table(c)
                if name == VALUE and table:
                    for key, text, pos in table:
                        if key in labels and bare(text) not in labels[key]:
                            self.bad(pos, f"a title repeats the name of the row picked: '{sorted(labels[key])[0]}', not '{text}'")
                elif name != VALUE and not any(re.fullmatch(re.escape(bare(name)).replace(re.escape(VALUE), ".+"), n) for n in names):
                    self.bad(c.pos, "a title repeats the name of the row picked")

    def table(self, c):
        """(key, title, place) from the table of a title such as "Zipper > $($labels[$k])"."""
        m = re.search(r"\$\(\$(\w+)\[\$\w+\]\)\"", self.src[c.pos:c.end])
        if not m:
            return []
        f = self.func(c.pos)
        for i, t in enumerate(self.toks):
            if t.kind == "var" and t.val == m[1].lower() and self.func(t.start) is f and self.raw(i + 1, i + 3) == "= @{":
                inner = self.toks[i + 3:self.close[i + 2]]
                return [(self.text(a, a.start), self.text(b, b.start), b.start) for a, eq, b in zip(inner, inner[1:], inner[2:])
                        if a.kind == b.kind == "str" and eq.val == "="]
        return []


# --- Files --------------------------------------------------------------------
BLOCK = re.compile(r"^# >>> (\w+)\n.*?^# <<< \1$", re.S | re.M)
SOURCE = re.compile(r"^BLOCK_(\w+)=\$\(cat <<'BLOCK'\n(.*?)^BLOCK$", re.S | re.M)


def blank(text):
    return re.sub(r"[^\n]", " ", text)


def parts(path, src):
    """The script's own code, or the shared blocks of sync-codes.sh, each in its place in the file."""
    if not path.endswith(".sh"):
        return BLOCK.sub(lambda m: blank(m[0]), src), ()
    out, last, blocks = "", 0, []
    for m in SOURCE.finditer(src):
        out += blank(src[last:m.start(2)]) + m[2]
        last = m.end(2)
        blocks.append((m[1], m.start(2), m.end(2)))
    return out + blank(src[last:]), blocks


def asked_back(path, own):
    """Where Enter alone is an answer (a value in brackets, blank = ..., -Blank), Back must not count as that answer."""
    lines = own.split("\n")
    for i, line in enumerate(lines):
        if re.search(r"Read-Ask \S", line) and not line.lstrip().startswith("#") \
                and re.search(r"\[\$|\(blank = (?!keep)|-Blank", line) and "AskBack" not in "".join(lines[i:i + 4]) \
                and not re.search(r"if \(-not \$\w+\) \{ Say-Cancelled", "".join(lines[i + 1:i + 2])):
            yield f"{path}|line {i + 1}: Back would count as the blank answer here: if ($script:AskBack) {{ Say-Cancelled '...'; return }}"


YOU = re.compile(r"\b(you|your|yours|yourself|yourselves)\b", re.I)


def code(line):
    """A PowerShell line without its comment (a # outside quotes, at the start of a word)."""
    quote = ""
    for i, c in enumerate(line):
        if quote:
            quote = "" if c == quote else quote
        elif c in "'\"":
            quote = c
        elif c == "#" and (i == 0 or line[i - 1] in " \t;{}()"):
            return line[:i]
    return line


def says_you(path, src, own):
    lines = src.split("\n")
    hits = {i for i, l in enumerate(lines, 1) if l.startswith("# Purpose:") and YOU.search(l)} if path.startswith("apps/") else set()
    if path.endswith(".py"):
        try:
            tree = ast.parse(src)
        except SyntaxError:
            return                                          # reported by lint.sh
        docs = {id(n.value) for n in ast.walk(tree) if isinstance(n, ast.Expr)}
        hits |= {n.lineno for n in ast.walk(tree)
                 if isinstance(n, ast.Constant) and isinstance(n.value, str) and id(n) not in docs and YOU.search(n.value)}
    else:
        hits |= {i for i, l in enumerate(own.split("\n"), 1) if YOU.search(l) and YOU.search(code(l))}
    for i in sorted(hits):
        if "# not own text" not in lines[i - 1]:
            yield f"{path}|line {i}: text on screen has no 'you' or 'your': name the thing ('Zip password needed once')"


def problems(path, src):
    src = src.replace("\r", "")
    own, blocks = parts(path, src)
    found = list(says_you(path, src, own))
    if not path.endswith(".py"):
        script = Script(path, own, blocks)
        script.full = src
        found += script.check() + list(asked_back(path, own) if not blocks else ())
    return found


if __name__ == "__main__":
    for name in sys.argv[1:]:
        if re.search(r"(?:^|/)apps/.*\.(?:ps1|py)$|(?:^|/)sync-codes\.sh$", name):
            with open(name, encoding="utf-8", errors="replace") as f:
                for found in problems(name, f.read()):
                    print(found)

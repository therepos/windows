#!/usr/bin/env python3
# Purpose: Check the PowerShell scripts, mostly what they show on screen, against AGENTS.md (run by lint.sh)
# =============================================================================
# Usage:
#   scripts/lint-screens.py <file>...   apps/*.ps1, apps/*.py and sync-codes.sh: one line per problem, file|line N: text
# =============================================================================
"""PowerShell's own parser reads the scripts (lint-facts.ps1: see its header for what it hands over); the checks here
work on those facts. Shared blocks are read once, in sync-codes.sh."""

import ast
import json
import os
import re
import subprocess
import sys
from collections import namedtuple
from pathlib import Path

HERE = os.path.dirname(os.path.abspath(__file__))
V, NAMES = "\0", "\1"            # in a text: a value, and a list joined with commas
TAGGED = {"green", "yellow", "red", "gray"}
PLAIN = {"white", "cyan", "darkgray", "magenta", "darkcyan", "blue", "black"}
KINDS = {"say": "say", "say-more": "more", "say-above": "more", "say-list": "list", "say-cancelled": "cancelled", "write-liveline": "live",
         "write-banner": "title", "read-ask": "ask", "read-confirm": "ask", "read-key": "ask",
         **dict.fromkeys(("write-host", "write-output", "echo", "write-error", "write-warning", "write-information", "out-host",
                          *(at + do for at in ("[console]::", "[console]::out.", "[console]::error.", "$host.ui.") for do in ("write", "writeline"))), "host")}

# Exceptions, each with its reason
DRAWS = {"say", "menukey"}           # the blocks that draw the messages and menus themselves
HAND_TAGS = {"write-stepresult"}     # the result of a step: its time is dimmed, which Say cannot do
CLOSES_WINDOW = {"start-elevated"}   # only the admin window stays open
HIDDEN = "$runmode"                  # if ($RunMode) { ... }: a scheduled run, nothing on screen

BESIDE = "text beside messages starts under their text: Say-More 'text' (say block), no typed spaces"
LIVE = "own live line or bar: use Write-LiveLine and Clear-LiveLine (say block)"
LIST = "a list starts beside its heading, one item to a line: Say-List 'Skills:' $names 'Green'"
CANCEL = "leave out how to cancel: the rows under the question say it"
SWITCHED = "no message after a switch or a setting: it vanishes unread, and the row shows the new state (Say-Above for a fact it does not show)"

# One text that reaches the screen. raw: with its values marked; text: V for a value, or the text it always is
Shown = namedtuple("Shown", "call kind raw text colour")


def fill(raw):
    return re.sub(r"<<(.*?)(?:=(.*?))?>>", lambda m: NAMES if m[1] == "," else V if m[2] is None else m[2], raw, flags=re.S)


def words(raw):
    """The text without its values; a text that is nothing but a value is its own text."""
    bare = re.sub(r"<<.*?>>", "", raw, flags=re.S)
    return bare if bare.strip() else re.sub(f"[{V}{NAMES}]", "", fill(raw))


class Unit:
    def __init__(self, facts, source):
        self.__dict__.update(facts)
        self.source, self.found = source, set()
        self.calls.sort(key=lambda c: c["at"])
        for c in self.calls:
            c["named"] = {k: v for k, *v in c["args"] if k}
            c["args"] = [v for k, *v in c["args"] if not k]
        # A scheduled run shows nothing, nor does a function that only it calls
        hidden = lambda c: any(w[0] == "if" and w[2].lower() == HIDDEN for w in c["where"])
        only = {f for f in self.funcs if self.named(f) and all(map(hidden, self.named(f)))}
        self.calls = [c for c in self.calls if not hidden(c) and c["func"] not in only]
        self.wraps = self.wrappers()
        self.shown = [s for c in self.calls for s in self.shows(c)]

    def named(self, *names):
        return [c for c in self.calls if c["name"] in names]

    def bad(self, line, says):
        self.found.add((line if isinstance(line, int) else line["line"], says))

    def first(self, call, n, name=None):
        """The first text of a call's argument, by its place or its name; '' without one."""
        texts = call["named"].get(name) or call["args"][n:n + 1] and call["args"][n]
        return fill(texts[0][0]) if texts and texts[0] else ""

    # --- What reaches the screen ---
    def wrappers(self):
        """Functions that hand a parameter on as the text of a message, question or title: {name: {parameter: (kind, spaces in front)}}"""
        out = {}
        for _ in range(2):                                  # a wrapper of a wrapper too
            self.wraps = out
            for c in self.calls:
                for s in self.shows(c):
                    m = re.match(r"( *)<<\$(\w+)(?:=.*?)?>>(.*)", s.raw, re.S)
                    if m and m[2].lower() in self.funcs.get(c["func"], {}).get("params", ()) and c["func"] not in {*KINDS, *HAND_TAGS} \
                            and not re.search(r"\w", re.sub(r"<<.*?>>|\[.*?\]", "", m[3])):
                        known = out.setdefault(c["func"], {})
                        if known.get(m[2].lower(), ("more",))[0] in ("more", "host"):
                            known[m[2].lower()] = (s.kind, m[1])
        return out

    def shows(self, c):
        if c["name"] in KINDS:
            places = [(KINDS[c["name"]], "", c["args"][0] if c["args"] else c["named"].get("prompt") or c["named"].get("object"))]
        elif c["name"] in self.wraps and "fileonly" not in c["named"]:          # Log -FileOnly: the log only
            f = self.funcs[c["name"]]
            order = [p for p in f["params"] if p not in f["switches"] and p not in c["named"]]
            given = {**dict(zip(order, c["args"])), **c["named"]}
            places = [("more", "", given.get(p)) if "more" in c["named"] else (kind, front, given.get(p))
                      for p, (kind, front) in self.wraps[c["name"]].items()]
        else:
            return
        colour = self.first(c, 1, "foregroundcolor").lower()
        for kind, front, arg in places:
            for raw in arg[0] if arg else ():
                yield Shown(c, kind, front + raw, front + fill(raw), colour)

    # --- Checks: messages ---
    def message(self, s):
        c, kind, text, plain = s.call, s.kind, s.text, s.text.strip()
        says = lambda problem: self.bad(c, problem)
        lead = len(text.strip("\n")) - len(text.strip("\n").lstrip(" "))
        drawn = c["func"] in HAND_TAGS
        if "$version" in c["src"].lower().replace("$script:", "$"):
            says("the version shows in the title of the main menu (Write-Banner), not on a line of its own")
        if not plain or kind == "live":
            return
        if c["func"].startswith("switch-") and kind == "say" and s.colour in ("green", "gray"):
            says(SWITCHED)
        if re.search(r"\.\.\.?$", plain) and re.search(r"\w", words(s.raw)) and not re.search(r"\.Substring\([^<]*>>\.+$", s.raw) and kind != "ask":
            says("a wait shows the live line: Write-LiveLine 'Searching', then Clear-LiveLine; no dots at the end")
        # The same colour and words for the same thing, in every script
        if kind == "say":
            colours = {fill(t).lower() for t in c["args"][1][0]} if len(c["args"]) > 1 else {"gray"}
            if plain.startswith("Completed:") and ("red" in colours or re.search("failed|could not", plain) and colours == {"green"}):
                says("a job with failures ends Yellow: Red is for what did not work at all")
            if re.search(r"\bnothing to (?!worry\b)\w+", plain, re.I) and colours & {"green", "yellow", "red"}:
                says("'Nothing to copy' is a neutral fact: Gray")
            saves = any(x["func"] == c["func"] and "$settingsfile" in x["src"].lower() for x in self.named("set-content", "out-file", "[io.file]::writealltext"))
            if (saves and "red" in colours or re.search(r"\bsettings?\b", plain, re.I)) and re.search(r"\bnot (?:be )?saved?\b|\bcannot save", plain, re.I) and not plain.startswith("Could not save settings:"):
                says("a failed save of settings says: Could not save settings: <reason>")
        if kind == "say" and s.colour in ("gray", "") and WAIT.search(re.sub(r"\.$", "", plain)):
            says("a wait shows the live line only, no message too: Write-LiveLine 'Reading A'")
        if re.match(r"\[(?: OK |INFO|WARN|FAIL|ASK\?|[A-Z]{2,7}|[!*+xi-])\]", plain):
            return None if drawn else says("tag written by hand: Say adds it from the colour (Green, Gray, Yellow, Red)")
        # The text does not repeat the tag
        if re.match(r"(?:done|failed|success|successful|successfully|info|note|ok)(?: -|:|\.|!|$)|(?:failed to|successfully|error -|warning -) |(?:an )?error(?: has)? occurr?ed", plain, re.I) \
                or re.search(r"\b(?:error|warning):", plain, re.I) or re.search(r"\b(?:DONE|FAILED|SKIPPED|ERROR|WARNING)\b", plain):
            says("status text repeats its tag (DONE, FAILED, Warning:): say only the result")
        long = len(words(s.raw).strip())
        if long > 72 and (kind in ("list", "ask", "cancelled") or kind == "say" and lead == 2):
            says(f"{'question' if kind == 'ask' else 'message'} is {long} characters without its values; keep it to 72, a summary")
        # Where it stands, and its colour
        if kind == "say" and text not in (V, NAMES) and lead == 0:
            says("text without a tag goes through Say-More; a message starts with 2 spaces, where its tag comes")
        elif kind == "say" and (lead != 2 and text not in (V, NAMES) or s.colour in PLAIN):
            says(BESIDE)
        if kind == "more" and c["name"] == "say-more" and s.colour:
            says("Say-More takes no colour: only the tag of a message has one")
        if kind == "host" and "\r" in text:
            says(LIVE)
        # Write-Output of a value is what a function returns; ' b' -NoNewline is a cell of the row that Say-More -NoNewline began
        elif kind == "host" and not drawn and (words(s.raw).strip() or c["name"] not in ("write-output", "echo")) \
                and not ("nonewline" in c["named"] and lead == 1):
            says(BESIDE)
        if kind != "ask" and (self.counter(s) or re.match(r"\[\d+/\d+\]|\(?Step \d+ ?(?:/|of) ?\d+", plain)):
            says("a job counter printed as lines: the one live line shows it (Write-LiveLine '3 of 40  Copying')")
        elif kind == "say" and re.search(rf"[{V}\d] of [{V}\d]+(?:\.?$|(?: \S+){{0,2}} (?:(?!used\b)\w+ed|done|sent|ok)\b)", plain) and "Page " not in plain:
            says("closing line reads as progress (3 of 4): say 'Completed: 3 updated, 1 failed'")
        if re.match(rf"\w[^:{V}{NAMES}]*: +{NAMES}[.)]?$", plain):
            says(LIST)
        if kind == "say" and (re.match(r"Cancelled\b", plain) or s.colour in ("gray", "") and re.match(
                r"Nothing (?:was )?(?:changed|removed|deleted|erased|copied|saved)(?:\.|$)|(?:Unchanged|Kept)\.?$|[^.]* unchanged\.?$", plain)):
            says("a cancelled question: use Say-Cancelled, so the menu shows again at once")
        # What the helpers draw or say
        if re.match(r"(?:\d +- +(?!\d)|\[\d\] +|\d\) +|0 +Exit\b)", plain):
            says("menu options use Write-Option '<key>' '<label>|<value>' (menukey block)")
        if re.match(rf"(?:(?:Choose|Choice|Select|Pick)(?: an? option| a number)?\b[ (\[]*(?:\d|:|{V} ?[-:]|$)|(?:Your choice|Option)(?: \d-\d)?:?$)", plain, re.I):
            says("Read-Menu draws the prompt under a menu and reads the key")
        if re.search(r"\b(?:blank|empty|nothing)\b[^).]*(?:\b(?:menu|(?:go|goes) back|cancels?)|= ?(?:back|exit))\b|\b(?:blank|empty) to return\b", plain, re.I):
            says(CANCEL)

    def full_stop(self, c, text):
        """One sentence ends without a full stop, two or more keep them, also the last."""
        text = text.strip()
        while (bare := re.sub(r"\s*\[[^\]]*\]$|(?<=\?)\s*\([^)]*\)$", "", text)) != text:      # [y/N], [8080] and (blank = ...) after a question
            text = bare
        parts = re.split(rf"(?<=[.!?])(?<!e\.g\.)(?<!^\d\.)['\")]*\s+(?=[A-Z\d'\"({V}])", text)
        if len(parts) == 1 and re.search(r"[^.]\.['\")]*$", text):
            self.bad(c, "a message of one sentence ends without a full stop")
        elif len(parts) > 1 and re.search(r"[\w)'\"%]$", text) and not re.search(r"[.!?]['\")]*$", text):
            self.bad(c, "a message of two or more sentences keeps its full stops, also at its end")

    def counter(self, s):
        """Does '$n of $all' count the loop it is printed in?"""
        loops = {w[1] for w in s.call["where"] if w[0] == "loop"}
        for m in re.finditer(r"(Page )?<<((?:(?!>>).)*)>> ?(?:/|of) ?(?:<<|\d)", s.raw, re.S):
            if not m[1] and any(loops & set(at) and re.search(re.escape(name) + r"\b", m[2], re.I) for name, at in self.counts):
                return True
        return False

    def question(self, s):
        c, plain = s.call, s.text.strip()
        default = re.search(r"\[(?:(y/N)|Y/n)", plain)
        if s.text.startswith(" "):
            self.bad(c, "pass the question without leading spaces; the helper adds the [ASK?] tag")
        keys, picks = self.first(c, 1, "valid"), self.first(c, 2, "default")
        if c["name"] == "read-key" and "y" in keys and "n" in keys:
            if not default:
                self.bad(c, "a one-key question shows its default: Read-Key 'Continue anyway? [y/N]' 'yn' 'n'")
            elif picks in ("y", "n") and picks != ("n" if default[1] else "y"):
                self.bad(c, "the default shown is the one Enter picks: [y/N] with 'n', [Y/n] with 'y'")
        if c["name"] == "read-ask" and re.search(r"\b(?:y/n|Y/N)\b", plain):
            self.bad(c, "a y/n question shows its default: Read-Key 'Continue anyway? [y/N]' 'yn' 'n'")
        one_key = c["name"] == "read-key" and "y" in keys or "critical" in self.funcs.get(c["name"], {}).get("switches", ()) and "critical" not in c["named"]
        # A removable drive is no removal, and looking at what was removed changes nothing
        if one_key and re.search(r"\b(?:delet|eras|replac|overwrit|uninstall|remov(?!abl)|wip[ei])|\bempty the\b", plain, re.I) and not re.match("(?:Show|View|List) ", plain):
            self.bad(c, "a critical question (delete, replace, erase, uninstall) needs Enter: Read-Confirm")

    def headings(self):
        """A heading, then a loop that writes its items under it."""
        for s in self.shown:
            if s.kind in ("say", "more") and s.text.rstrip().endswith(":") and s.call["next"]:
                item = next((i for i in self.shown if i.kind == "more" and ["loop", s.call["next"]] in [w[:2] for w in i.call["where"]]), None)
                # A heading too long to share a line with has its list 2 in under it
                if item and not (len(s.text.strip()) > 30 and item.text.startswith("  ")):
                    self.bad(s.call, LIST)

    # --- Checks: input, files, syntax ---
    def commands(self):
        for c in self.calls:
            name, src = c["name"], c["src"]
            method = name.rpartition(".")[2].rpartition("::")[2]
            console = name.startswith(("[console]::", "$host."))            # not the ReadLine of a file
            if name in ("read-host", "write-ask", "get-credential", "pause", "choice", "choice.exe", "-confirm") \
                    or name in ("cmd", "cmd.exe") and re.search(r"/c\W+(?:pause|choice)\b", src, re.I) \
                    or console and (method in ("readline", "promptforchoice") or method in ("readkey", "read") and not c["unused"]):       # unused: it only ends a wait
                self.bad(c, "ask with Read-Ask, Read-Confirm or Read-Key (menukey block): they show Esc Back")
            if name == "add-agentflag":
                texts, short = (c["args"] or [[[]]])[0][0], c["named"].get("short", [[]])[0]
                if max((len(words(t)) for t in short or texts), default=0) > 72:
                    self.bad(c, "a warning over 72 characters has a short text for the screen: Add-AgentFlag '<report>' -Short '<screen>'")
            if name == "write-progress" or KINDS.get(name) == "host" and "0x2588" in src:
                self.bad(c, LIVE)
            if name == "out-host":
                self.bad(c, BESIDE)
            if (name == "exit" or method in ("exit", "setshouldexit") or name == "stop-process" and re.search(r"\$PID\b", src, re.I)) \
                    and c["func"] not in CLOSES_WINDOW:
                self.bad(c, "Exit ends the script (break / return) and leaves the PowerShell prompt")
            if (name in ("set-content", "add-content", "out-file", ">") or method.startswith(("writeall", "appendall")) and len(c["args"]) < 3) \
                    and re.search(r"\$profile\b", src + str(c["args"]) + str(c["named"]), re.I):
                self.bad(c, "never write a profile like this (5.1 changes its encoding): Add-ProfileLine and Remove-ProfileLine (shortcut block)")
            if name in ("set-content", "out-file") and "$settingsfile" in src.lower() and not re.search(r"-ErrorAction Stop\b", src, re.I):
                self.bad(c, "a failed save must be seen: Set-Content (or Out-File) ... -ErrorAction Stop, so catch says 'Could not save settings'")
            if name == "split-path" and "literalpath" in c["named"] and len(c["named"]) > 1:
                self.bad(c, "Split-Path -LiteralPath cannot take -Parent/-Leaf in 5.1: use [IO.Path]::GetDirectoryName / GetFileName")
            if name == "$?":
                self.bad(c, f'"{src}" reads a variable with the ? in its name: write "${{name}}?"')

    # --- Checks: menus and titles ---
    def menus(self):
        """(Read-Menu call, title, [(call, key, texts)]) for each menu; the main menu is the one whose title has no ' > '."""
        titles = [s for s in self.shown if s.kind == "title"]
        main = [s.text for s in titles if " > " not in s.text and V not in s.text]
        top = [s.text for s in titles if s.text in main and not s.call["func"] and s.call["name"] == "write-banner"]
        main = (top or main or [""])[0]
        if "\n$Version" in self.source and not main:
            self.bad(1, "needs a main title without ' > ' (Write-Banner 'Zipper'): it shows the version")
        out, rows, start = [], [], 0
        for c in self.named("write-option", "read-menu"):
            if c["name"] == "write-option":
                if len(c["args"]) > 1:
                    rows.append((c, self.first(c, 0), [fill(t) for t in c["args"][1][0]]))
                continue
            mine = [r for r in rows if r[0]["func"] == c["func"]]
            above = [s for s in self.shown if start <= s.call["at"] < c["at"] and s.call["func"] == c["func"]]
            title = next((s for s in reversed(above) if s.kind == "title" and mine and s.call["at"] < mine[0][0]["at"]), None)
            if mine:
                out.append((c, title.text if title else "", mine))
                # Status lines that always show, side by side above the rows
                lines = [s for s in above if s.kind == "say" and s.text.strip() and s.call["where"] == c["where"] and s.call["at"] > (title.call["at"] if title else 0)]
                if len({s.call["at"] for s in lines}) > 1:
                    self.bad(lines[-1].call, "a menu has one status line above it: put the rest under it with Say-More")
            rows, start = [], c["at"]
        for menu in out:
            for row in menu[2]:
                self.row(*row)
            self.menu(*menu, main)
        self.titles(titles, main, out)
        if out:
            if not self.named("read-footer"):
                self.bad(out[-1][0], "a menu that returns after each result must end the result with Read-Footer")
            shortcut = any(t.startswith("Shortcut") for _, _, rows in out for r in rows for t in r[2])
            if "# >>> shortcut" not in self.source or not shortcut or not self.named("switch-shortcut"):
                self.bad(out[-1][0], "a script with a menu has the shortcut block and a Shortcut row, in Settings or last on the main menu")

    def row(self, c, key, texts):
        name = os.path.basename(self.file).rsplit(".", 1)[0]
        for text in texts:
            label, _, value = text.partition("|")
            if label.startswith("Shortcut"):
                if not re.fullmatch(rf"Shortcut\|\[(?:on|off|{V})\]  {name}", text):
                    self.bad(c, f'the Shortcut row is "Shortcut|[$short]  {name}"')
            elif re.search(rf"  |\[|: *[{V}\d]|\({V}\)", label) or "PadRight" in c["src"] or re.match(rf" |\(|\[(?!(?:on|off|{V})\])", value):
                self.bad(c, "a row is 'label|value' (Write-Option '1' 'Port|8080'), with no spaces or brackets; only a switch shows [on] or [off]")
            elif value and re.match(r"(?:Set|Change|Edit|Choose|Select|Pick) ", label):
                self.bad(c, "a row with a value is named for the thing: 'Day|Sun', not 'Set day'")
            if key == "0" or re.match(r"(?:Exit|Quit|Main menu)$", label, re.I):
                self.bad(c, "Read-Menu draws 0 Exit itself, and no row leads to the main menu: Esc goes back one screen at a time")

    def menu(self, c, title, rows, main):
        labels = [{t.partition("|")[0] for t in texts} for _, _, texts in rows]
        every, settings = set().union(*labels), title.endswith("> Settings")
        switches = [key for _, key, texts in rows if any(re.search(r"\|\[(?:on|off)\]", t) for t in texts)]
        if title != main and "Back" not in every:
            self.bad(c, "every menu but the main one has a row named Back: Write-Option '<' 'Back'")
        if (title == main or settings or switches) and not c["args"]:
            self.bad(c, "a menu keeps the picked row highlighted: pass the last key to Read-Menu")
        if settings and every <= {"Shortcut", "Back"}:
            self.bad(c, "a Settings menu with only Shortcut: put Shortcut on the main menu")
        if title == main and {"Shortcut"} in labels:
            # A row that comes and goes stands last, so the other keys stay the same (tweaks: Restart now)
            after = [r for r, _, _ in rows[labels.index({"Shortcut"}) + 1:] if r["where"] == c["where"]]
            if after:
                self.bad(after[0], "Shortcut is the last row of the main menu, after the actions")
        # A switch or a setting does not stop: every Read-Footer in this menu's loop that its key reaches has -Stay
        loop = ([w[1] for w in c["where"] if w[0] == "loop"] or [None])[-1]
        footers = [f for f in self.named("read-footer") if f["func"] == c["func"] and (loop is None or loop in [w[1] for w in f["where"]])]
        keys = lambda f: {m[1] for w in f["where"] for m in [re.fullmatch(r"(?:\$\w+ -eq )?'(.)'", w[2])] if m and w[0] in ("if", "case")}
        for key in switches:
            own = [f for f in footers if key in keys(f)]
            shared = [f for f in footers if not keys(f)]
            for f in own or ([] if any("stay" in f["named"] for f in shared) else shared):
                if "stay" not in f["named"]:
                    self.bad(f, "an on/off row stops on its own screen: end its branch with Read-Footer -Stay")
        for f in footers if settings else ():
            if "stay" not in f["named"]:
                self.bad(f, "a setting stops on its own screen: end it with Read-Footer -Stay, the menu row shows the result")
        # What their keys run says nothing but what went wrong
        rows_shown = {key for _, key, _ in rows} if settings else set(switches)
        mine = [x for x in self.calls if x["func"] == c["func"] and keys(x) & rows_shown]
        ran = {x["name"] for x in mine}
        for _ in range(3):
            ran |= {x["name"] for x in self.calls if x["func"] in ran and x["name"] in self.funcs}
        for s in self.shown:
            if s.kind == "say" and s.colour == "green" and (s.call in mine or s.call["func"] in ran):
                self.bad(s.call, SWITCHED)

    def titles(self, titles, main, menus):
        small = {"and", "or", "of", "to", "the", "for", "in", "a", "on", "by", "with"}
        bare = lambda s: re.sub(r" \([^)]*\)$", "", s)          # a row's note in round brackets may be left out
        for s in titles:
            path, _, name = s.text.rpartition(" > ")
            first = s.text.split(" > ")[0]
            if s.text == main and (re.fullmatch(r"[A-Z0-9 -]{4,}", main) or any(w[0].islower() and w not in small for w in main.split())):
                self.bad(s.call, "titles are in Title Case (Write-Banner 'File Sync > Settings')")
            if V not in first and first != main:
                self.bad(s.call, f"a title is the full path from the main menu: '{main} > ...'")
            for _, title, rows in menus:
                labels = {key: {bare(t.partition("|")[0]) for t in texts} for _, key, texts in rows}
                every = set().union(*labels.values())
                if not path or title != path or any(n.startswith(V) for n in every):
                    continue
                table = re.search(r"<<\$\((\$\w+)\[\$\w+\]\)>>$", s.raw)
                for t in self.tables if table else ():
                    if t["name"] == table[1].lower() and t["func"] == s.call["func"]:
                        for key, text, line in t["rows"]:
                            if key in labels and bare(text) not in labels[key]:
                                self.bad(line, f"a title repeats the name of the row picked: '{min(labels[key])}', not '{text}'")
                if name != V and not any(re.fullmatch(re.escape(bare(name)).replace(re.escape(V), ".+"), n) for n in every):
                    self.bad(s.call, "a title repeats the name of the row picked")

    # --- All of them ---
    def check(self):
        for line, says in self.errors:
            self.bad(line, says)
        for block, names in (("menukey", r"write-option|write-banner|read-(footer|confirm|menu|key|ask)"), ("progress", "invoke-step|wait-withspinner|write-stepresult")):
            used = [c for c in self.calls if re.fullmatch(names, c["name"])]
            if used and not self.block and f"# >>> {block}\n" not in self.source:
                self.bad(used[0], f"uses the {block} block's functions without its markers")
        for c in self.named("start-elevated") if not self.block else ():
            # At the top of the script, a helper exists only once its block has run; in a function, once the function is called
            below = [b for b in ("say", "menukey") if self.source.find(f"\n# >>> {b}\n") < 0 or self.source.count("\n", 0, self.source.find(f"\n# <<< {b}\n")) + 2 > c["line"]]
            if not c["func"] and below:
                self.bad(c, f"Start-Elevated needs the {' and '.join(below)} block above it: its messages do not exist yet")
        if self.block not in DRAWS:
            for s in self.shown:
                if s.kind != "title":
                    self.message(s)
                    self.full_stop(s.call, s.text)
                if s.kind == "ask":
                    self.question(s)
            # Texts that a message shows later: the reason of a failure, the tables of advice, the result of a report
            for c in self.named("throw", "said", "show-reportresult", "write-healthreport"):
                for arg in [*c["args"], *c["named"].values()]:
                    for raw in arg[0]:
                        self.full_stop(c, fill(raw))
            self.headings()
            self.commands()
        if not self.block:
            self.menus()
        self.asked_back()
        self.wording()
        return self.found

    def asked_back(self):
        """Where Enter alone is an answer (a value in brackets, blank = ..., -Blank), Back must not count as that answer."""
        lines = self.code.split("\n")
        for c in self.named("read-ask") if not self.block else ():
            if re.search(r"\[\$|\(blank = (?!keep)|-Blank", c["src"]) and "AskBack" not in "".join(lines[c["line"] - 1:c["line"] + 3]) \
                    and not re.search(r"if \(-not \$\w+\) \{ Say-Cancelled", lines[c["line"]]):
                self.bad(c, "Back would count as the blank answer here: if ($script:AskBack) { Say-Cancelled '...'; return }")

    def wording(self):
        """Words that no text has, wherever it is kept."""
        lines = self.source.split("\n")
        for n, line in enumerate(self.code.split("\n"), 1):
            if YOU.search(line) and "# not own text" not in lines[n - 1]:
                self.bad(n, NO_YOU)
            named = re.search(r'"([^"]*?) \$(?:Stamp\b|\(Get-Date -Format .yyyyMMdd-HHmm.\))', line)
            if named and not all(re.match("[A-Z][a-z]+ [A-Z]", name) for name in re.findall(r"\{ '([^']+)' \}", named[1]) or [named[1]]):
                self.bad(n, "an output file is named '<Kind> <Subject> yyyyMMdd-HHmm', each word with a capital: 'List Files'")
            if PRESS.search(line):
                self.bad(n, "never write 'press Enter' or 'press any key' (Enter picks the default)")


YOU = re.compile(r"\b(you|your|yours|yourself|yourselves)\b", re.I)
PRESS = re.compile(r"\b(?:press|hit|push) (?:the )?\W?(?:any key|a key|enter|return|space)\b|(?-i:\bthen Enter\b)|\bthen enter\b(?! \w)", re.I)
# 'Reading A', not a sentence about a thing ('Building 3 has no printer')
WAIT = re.compile(r"^(?!(?:Noth|Miss|Everyth|Anyth|Exist|Remain)ing)(?!(?:(?!\b(?:if|whether|that|what|which)\b)[^.])*\b(?:is|are|was|has|have|needs?|takes?|can|works?)\b)"
                  r"[A-Z][a-z]+ing\b(?! {2})[^:]*$|\bwaiting (?:up to|for|[\d\0])")
NO_YOU = "text on screen has no 'you' or 'your': name the thing ('Zip password needed once')"


def python_says_you(source):
    try:
        tree = ast.parse(source)
    except SyntaxError:
        return                                              # reported by lint.sh
    docs = {id(n.value) for n in ast.walk(tree) if isinstance(n, ast.Expr)}
    for n in ast.walk(tree):
        if isinstance(n, ast.Constant) and isinstance(n.value, str) and id(n) not in docs and YOU.search(n.value):
            yield n.lineno, NO_YOU


def problems(files):
    """{file: {(line, problem)}}"""
    sources = {f: Path(f).read_text(encoding="utf-8", errors="replace").replace("\r", "") for f in files}
    found = {f: set() for f in files}
    for f, source in sources.items():
        if YOU.search(source.partition("\n# Purpose:")[2].partition("\n")[0]) and not f.endswith(".sh"):
            found[f].add((2, NO_YOU))
        if f.endswith(".py"):
            found[f] |= set(python_says_you(source))
    read = [f for f in files if not f.endswith(".py")]
    if read:
        out = subprocess.run(["pwsh", "-NoProfile", "-File", os.path.join(HERE, "lint-facts.ps1"), *read], check=True, stdout=subprocess.PIPE)
        for facts in json.loads(out.stdout):
            found[facts["file"]] |= Unit(facts, sources[facts["file"]]).check()
    return found


if __name__ == "__main__":
    wanted = [f for f in sys.argv[1:] if re.search(r"(?:^|/)apps/.*\.(?:ps1|py)$|(?:^|/)sync-codes\.sh$", f)]
    for name, all_found in problems(wanted).items():
        for number, says in sorted(all_found):
            print(f"{name}|line {number}: {says}")

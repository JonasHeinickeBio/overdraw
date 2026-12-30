#!/usr/bin/env python3
"""Gate the code citations in `docs/RULES.md` against the code they point at.

The rulebook cites the implementation of every rule as ``file.gd:LINE[-LAST]``.
A citation is a promise about *what code sits at those lines*, so any edit that
moves lines in a cited file breaks it. The policy in `AGENTS.md` is to re-derive
the cites in the same PR as a line-shifting change; this script is the teeth.

Every cite is verified by content, never by arithmetic on line numbers. Four
independent checks, because each covers the others' blind spots:

``band``
    The range has to delimit real code: resolved file, in-bounds, not blank, not
    opening or closing on a blank line, and not stopping in the middle of the
    comment block that documents the next construct.

``quote``
    What the rulebook's own sentence says the cited code is: a symbol it names
    (``hit()``, ``parachute_held``) or a fragment it copies (``var copies := 1
    if n == 0 else n``, ``"<seat> finds the deck exhausted"``). Content only, so
    it works on a shallow clone, and it catches a line number edited into
    contradiction with the sentence around it. It fires wherever the rulebook
    quotes; where a rule is only described in prose, the next check is the one
    holding the line.

``drift``
    The content that same range held at the last revision the rulebook was
    derived at - the newest commit touching `docs/RULES.md`. That content is
    looked up in the file as it stands now: exact window match first, then a
    difflib best-window scan. A match at another range means the code moved; no
    match means the cited code is gone. Needs history, so it reports itself off
    (never vacuously green) on a checkout that has none.

``refs``
    The document's own shape: every `file.gd` mentioned has to exist in the tree,
    and every `§4.3` cross-reference has to name a section of the rulebook.

Verdicts are OK / STALE (the content exists, elsewhere - its true range is
printed) / UNRESOLVABLE (the file, the range or the content is gone). Only
positive evidence of a wrong location fails, so paraphrase cannot raise a false
alarm: an anchor too loose to score, or one that lands inside the same construct
as the cite, becomes a note under `-v` and passes.

Any STALE or UNRESOLVABLE exits 1, except cites named in BASELINE_EXCEPTIONS,
which `--baseline N` has to account for exactly, so an exception can never be
added in silence. Fixing the rulebook is the preferred fix, always.

Usage:
    tools/citecheck.py [--root DIR] [--baseline N] [-v] [--quiet]

Exit codes: 0 clean - 1 stale/unresolvable cites or a baseline mismatch -
2 the rulebook cannot be read.
"""

from __future__ import annotations

import argparse
import difflib
import os
import re
import subprocess
import sys
import time
from collections import defaultdict
from dataclasses import dataclass, field

RULES = "docs/RULES.md"

#: Extensions whose files can be cited by line number.
CODE_EXT = ("gd", "tscn", "cfg", "json", "md")

#: Preference order when a bare basename exists in several directories.
PREFERRED_DIRS = ("scripts/core/", "scripts/cli/", "scripts/ui/",
                  "scripts/tools/", "tests/", "docs/")

#: Cites that cannot be fixed in the rulebook: ``{"file.gd:12-34": "why"}``.
#: Meant to stay empty; every entry needs a reason a reviewer can check.
BASELINE_EXCEPTIONS: dict[str, str] = {}

PATH = r"(?:res://)?[A-Za-z0-9_./-]+\.(?:" + "|".join(CODE_EXT) + r")"
CITE_RE = re.compile(rf"(?P<path>{PATH}):(?P<start>\d+)(?:[ \t]*-[ \t]*(?P<end>\d+))?")
MENTION_RE = re.compile(rf"(?<![\w:/.-])(?P<path>{PATH})(?![\w./-])")
FENCE_RE = re.compile(r"^[ \t]*(?P<tick>```|~~~)")
SNIPPET_RE = re.compile(r"`([^`\n]+)`")
SYMBOL_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*(?:\(\))?$")
KEYWORD_RE = re.compile(
    r"^(?:for|if|elif|else|var|const|func|return|match|while|assert|static|"
    r"enum|extends|class_name)\b"
)
CODE_SHAPE_RE = re.compile(r"[():=%]|\.(?:size|new|append|get|has|is_empty)\b")
PLACEHOLDER_RE = re.compile(r"%[sdutfv]|\{[a-z_]+\}|<[^<>]*>")
WORD_RE = re.compile(r"[^A-Za-z0-9]+")
#: A top-level GDScript construct: unindented, and not a comment line.
TOPLEVEL_RE = re.compile(r"^[^ \t#]")
#: How far a snippet may sit from a cite and still argue for it: this rulebook
#: pairs `sym` with `file:line` in the same breath, and a symbol named further
#: away is talking about something else. Measured on the current rulebook: at
#: 64 characters the "worth nothing (`round_base` adds 0) ... unique values
#: (`player.gd:29-37`)" sentence starts blaming `round_base` on a cite that
#: points at `unique_numbers()`, which it supports perfectly.
MAX_ANCHOR_GAP = 40
#: Where one sentence (or table cell, or list item) ends inside a context block.
BREAK_RE = re.compile(r"(?<=[.:;!?])[ \t]+|(?<=[^\s-])--[ \t]+|[ \t]+\|[ \t]+")
LIST_RE = re.compile(r"^(?:[-*]|\d+\.)[ \t]")

#: A numbered heading in the rulebook, as ``### 4.3 Duplicate = BUST``.
SECTION_RE = re.compile(r"^#{2,6}[ \t]+(?P<num>\d+(?:\.\d+)*)[. \t]", re.MULTILINE)
#: A cross-reference to one of those headings, as ``see §7.1``.
REF_RE = re.compile(r"§(?P<num>\d+(?:\.\d+)*)")
#: A line that starts a GDScript construct, possibly behind its annotations.
DECL_RE = re.compile(r"(?:static )?(?:func|class|enum|const|var|signal|extends|class_name)\b")
#: Rulebook words that read like identifiers but are CLI vocabulary or prose,
#: never a GDScript symbol to look up (`hit` the rule, `hit()` the method).
PROSE_WORDS = {
    "action", "autoall", "cmd", "csv", "drop", "help", "hit", "json", "jsonl",
    "main", "new", "next", "off", "on", "quit", "score", "seed", "sim", "stay",
    "status",
}

#: Grammar words a copied fragment shares with the code no matter what it cites.
STOP_WORDS = {
    "a", "an", "and", "at", "by", "for", "from", "in", "is", "it", "no", "not",
    "of", "on", "or", "so", "that", "the", "to", "true", "false", "null", "was",
    "with",
}

OK_ANCHOR = 0.80      #: anchor tokens this well covered by the band -> band confirmed
STALE_ANCHOR = 0.90   #: ...and another window this well covered -> band looks wrong
STALE_MARGIN = 0.20   #: ...and it must beat the band by at least this much
DRIFT_ACCEPT = 0.60   #: best-window similarity that still counts as "content found"
OK_DRIFT = 0.95       #: at the cited range, this well matched -> nothing moved


@dataclass
class Anchor:
    """A snippet of code the rulebook quotes or names next to a cite."""

    kind: str  # "symbol" -> exact lookup, "text" -> token recall
    raw: str
    words: tuple[str, ...]  # distinctive tokens, for a text anchor
    name: str = ""  # the identifier, for a symbol anchor


@dataclass
class Cite:
    """One ``file:line`` citation, as written in the rulebook."""

    line: int  # 1-based line in docs/RULES.md
    text: str  # the citation as written
    ref: str  # the path as written
    start: int
    end: int
    offset: int  # offset inside its context unit, for anchor attribution
    block: int = -1  # the context block this cite was read from, for sibling cites
    anchors: list[Anchor] = field(default_factory=list)
    notes: list[str] = field(default_factory=list)
    path: str | None = None  # resolved repo-relative path, filled by check()

    @property
    def band(self) -> str:
        return f":{self.start}" if self.start == self.end else f":{self.start}-{self.end}"

    @property
    def span(self) -> range:
        return range(self.start, self.end + 1)


@dataclass
class Problem:
    """One cite that is not pointing where it claims."""

    cite: Cite
    gone: bool  # False -> STALE (found elsewhere), True -> UNRESOLVABLE
    why: str

    @property
    def verdict(self) -> str:
        return "UNRESOLVABLE" if self.gone else "STALE"


# --------------------------------------------------------------------- the tree
class Code:
    """One cited file, read once: its lines plus the indexes the anchors need."""

    def __init__(self, path: str, lines: list[str]) -> None:
        self.path = path
        self.lines = lines
        self.stripped = [line.strip() for line in lines]
        self.non_blank = [n for n, line in enumerate(self.stripped, 1) if line]
        # Non-blank lines joined by a single space, with the offset each one
        # starts at: lets a whole band be looked up with one string search.
        parts: list[str] = []
        starts: dict[int, int] = {}
        pos = 0
        for n in self.non_blank:
            starts[pos] = n
            parts.append(self.stripped[n - 1])
            pos += len(self.stripped[n - 1]) + 1
        self.compact = " ".join(parts)
        self.starts = starts
        self.word_lines = [words(line) for line in lines]
        self.posting: dict[str, list[int]] = defaultdict(list)
        for number, token_list in enumerate(self.word_lines, 1):
            for token in set(token_list):
                self.posting[token].append(number)

    def find(self, needle: str) -> list[int]:
        """1-based line numbers where a band of content starts, exactly."""
        out: list[int] = []
        at = self.compact.find(needle)
        while at >= 0:
            line = self.starts.get(at)
            if line is not None:
                out.append(line)
            at = self.compact.find(needle, at + 1)
        return out

    def span_end(self, start: int, size: int) -> int:
        """Last line of a run of `size` non-blank lines beginning at or after `start`."""
        first = next((i for i, n in enumerate(self.non_blank) if n >= start), 0)
        return self.non_blank[min(first + size - 1, len(self.non_blank) - 1)]

    def band_words(self, start: int, end: int) -> tuple[str, ...]:
        return tuple(t for n in range(start, min(end, len(self.lines)) + 1)
                     for t in self.word_lines[n - 1])

class Tree:
    """The working tree the rulebook is checked against, plus its history."""

    def __init__(self, root: str) -> None:
        self.root = os.path.abspath(root)
        self._code: dict[str, Code] = {}
        self._blobs: dict[tuple[str, str], list[str] | None] = {}
        self.by_path: dict[str, str] = {}
        self.by_name: dict[str, list[str]] = defaultdict(list)
        for dirpath, dirs, files in os.walk(self.root):
            skip = {".git", ".godot", ".venv", "node_modules", "build", "dist"}
            dirs[:] = sorted(d for d in dirs if d not in skip)
            for name in sorted(files):
                rel = os.path.relpath(os.path.join(dirpath, name), self.root).replace(os.sep, "/")
                self.by_path[rel] = os.path.join(self.root, rel)
                self.by_name[name].append(rel)

    def resolve(self, ref: str) -> str | None:
        """Repo-relative path for a cited ref, or None when no such file exists."""
        if ref in self.by_path:
            return ref
        candidates = sorted(set(self.by_name.get(os.path.basename(ref), [])))
        if not candidates:
            return None
        if len(candidates) == 1:
            return candidates[0]
        for prefix in PREFERRED_DIRS:
            hits = [c for c in candidates if c.startswith(prefix)]
            if hits:
                candidates = hits
        return candidates[0]

    def code(self, rel: str) -> Code:
        if rel not in self._code:
            with open(self.by_path[rel], encoding="utf-8", errors="replace") as handle:
                self._code[rel] = Code(rel, handle.read().split("\n"))
        return self._code[rel]

    def git(self, *args: str) -> str | None:
        done = subprocess.run(  # noqa: S603  fixed argv, no shell, read-only
            ("git", "-C", self.root, *args), capture_output=True, text=True, check=False,
        )
        return done.stdout if done.returncode == 0 else None

    def verified_rev(self) -> str | None:
        """Newest commit that changed the rulebook: the revision its cites were derived at.

        None when the checkout has no usable history (a shallow CI clone, or no
        repository at all), which switches the drift layer off and says so
        rather than letting it pass everything.
        """
        if self.git("rev-parse", "--git-dir") is None:
            return None
        if (self.git("rev-parse", "--is-shallow-repository") or "").strip() == "true":
            return None
        return (self.git("log", "-1", "--format=%H", "--", RULES) or "").strip() or None

    def lines_at(self, rev: str, rel: str) -> list[str] | None:
        """Lines of `rel` at `rev`, or None when it did not exist there."""
        key = (rev, rel)
        if key not in self._blobs:
            shown = self.git("show", f"{rev}:{rel}")
            self._blobs[key] = shown.split("\n") if shown is not None else None
        return self._blobs[key]


# ------------------------------------------------------------------ extraction
def blank_fenced(text: str) -> list[str]:
    """The rulebook with fenced code blocks blanked: a cite inside one is an example."""
    out: list[str] = []
    fence: str | None = None
    for line in text.split("\n"):
        mark = FENCE_RE.match(line)
        if mark:
            if fence is None:
                fence = mark.group("tick")
            elif mark.group("tick") == fence:
                fence = None
            out.append("")
            continue
        out.append("" if fence else line)
    return out


def blocks(doc: list[str]) -> list[list[tuple[int, str]]]:
    """Context blocks: one prose paragraph, or one markdown table row.

    A cite's argument is its sentence, and sentences here wrap across lines, so
    the block, not the line, is the text an anchor is read from. A heading or a
    blank line ends a block; a table row never joins its neighbours, because
    each row carries its own cites.
    """
    out: list[list[tuple[int, str]]] = []
    current: list[tuple[int, str]] = []
    for number, line in enumerate(doc, 1):
        text = line.strip()
        if not text or text.startswith("#"):
            if current:
                out.append(current)
                current = []
            continue
        if text.startswith("|"):
            if current:
                out.append(current)
                current = []
            out.append([(number, text)])
            continue
        current.append((number, text))
    if current:
        out.append(current)
    return out


def contexts(block: list[tuple[int, str]]) -> list[tuple[int, str, int]]:
    """Split a block into the units an anchor can be read against.

    Returns (doc line, text, offset of that text inside the joined block) for
    each sentence, list item or table cell. A snippet argues with the cites in
    its own unit and with no others: that is what stops a symbol named two
    sentences away from being blamed on this cite.
    """
    joined, line_start, pos = [], {}, 0
    for number, text in block:
        line_start[pos] = number
        joined.append(text)
        pos += len(text) + 1
    flat = " ".join(joined)

    # A wrapped sentence is one unit: the argument is the sentence, not the
    # physical line it was typed on. A new list item does start a new unit.
    cuts = {match.end() for match in BREAK_RE.finditer(flat)}
    for offset in line_start:
        if offset and LIST_RE.match(flat[offset:]):
            cuts.add(offset)
    cuts.discard(len(flat))
    bounds = sorted(cuts | {len(flat)})

    out: list[tuple[int, str, int]] = []
    start = 0
    for stop in bounds:
        piece = flat[start:stop]
        if piece.strip():
            number = max(n for offset, n in line_start.items() if offset <= start)
            out.append((number, piece, start))
        start = stop
    return out


def words(text: str) -> tuple[str, ...]:
    """Normalized tokens: identifiers split on `_`, `%s` and `<seat>` holes dropped.

    That is what lets a quoted log line match the string literal behind it:
    `"<seat> banks <n> (total <t>)"` and `"%s banks %d (total %d)"` both reduce
    to `banks total`.
    """
    cleaned = PLACEHOLDER_RE.sub(" ", text).replace("_", " ")
    return tuple(t for t in WORD_RE.split(cleaned.lower()) if t)


def distinctive(tokens: tuple[str, ...]) -> tuple[str, ...]:
    """The tokens that actually identify a fragment: not grammar, not noise."""
    return tuple(t for t in tokens if t not in STOP_WORDS and len(t) > 1)


def anchors_of(snippet: str) -> list[Anchor]:
    """The code claim inside one backticked span, or none when it is not a claim."""
    snippet = snippet.strip()
    if not snippet or not any(ch.isalpha() for ch in snippet):
        return []  # a bare number, a card face, a dash
    if CITE_RE.fullmatch(snippet) or MENTION_RE.fullmatch(snippet):
        return []  # the span is a file reference, not code
    symbol = SYMBOL_RE.match(snippet)
    if symbol:
        name = snippet[:-2] if snippet.endswith("()") else snippet
        if name in PROSE_WORDS or (name.islower() and len(name) < 4):
            return []  # prose vocabulary ("drop", "seed"), not a symbol
        return [Anchor("symbol", snippet, (name.lower(),), name)]
    shaped = CODE_SHAPE_RE.search(snippet) or KEYWORD_RE.match(snippet)
    if '"' in snippet or "'" in snippet or shaped:
        kept = distinctive(words(snippet))
        # Two identifying tokens, or one long enough to be unambiguous. A single
        # short one (`card = null`, `g <= 0`) is how the rulebook names a value,
        # not a claim about where the code is.
        if len(kept) >= 2 or (len(kept) == 1 and len(kept[0]) >= 5):
            return [Anchor("text", snippet, kept)]
    return []


def gap(cite_start: int, cite_end: int, snippet: range) -> int:
    """Character distance between a cite and a snippet, 0 when they touch."""
    if snippet.stop <= cite_start:
        return cite_start - snippet.stop
    if snippet.start >= cite_end:
        return snippet.start - cite_end
    return 0


def collect_cites(doc: list[str]) -> tuple[list[Cite], set[str]]:
    """Every numbered cite, carrying the snippets that argue for it.

    Also returns the refs used as cites, so the file-mention pass can skip them.
    A snippet belongs to the closest cite in its own context unit - the sentence,
    list item or table cell it was written in - and only within
    ``MAX_ANCHOR_GAP`` characters: attribution by adjacency is what makes the
    rulebook's own wording usable as an anchor.
    """
    cites: list[Cite] = []
    referenced: set[str] = set()
    for block_id, block in enumerate(blocks(doc)):
        units = contexts(block)
        found: list[Cite] = []
        for number, text, base in units:
            for match in CITE_RE.finditer(text):
                found.append(
                    Cite(
                        line=number,
                        text=match.group(0),
                        ref=match.group("path"),
                        start=int(match.group("start")),
                        end=int(match.group("end") or match.group("start")),
                        offset=base + match.start(),
                        block=block_id,
                    )
                )
        if not found:
            continue
        referenced.update(cite.ref for cite in found)
        for _number, text, base in units:
            in_unit = [c for c in found if base <= c.offset < base + len(text)]
            for match in SNIPPET_RE.finditer(text):
                span = range(base + match.start(), base + match.end())
                near = [c for c in in_unit
                        if gap(c.offset, c.offset + len(c.text), span) <= MAX_ANCHOR_GAP]
                if not near:
                    continue  # no cite here this snippet is about
                owner = min(near, key=lambda c: (gap(c.offset, c.offset + len(c.text), span),
                                                 c.offset))
                owner.anchors.extend(anchors_of(match.group(1)))
        cites.extend(found)
    return cites, referenced


def band_problems(code: Code, cite: Cite) -> list[Problem]:
    """Is the range itself well-formed, independent of what it points at?

    A citation is read as "the code from here to here", so the range has to
    actually delimit that code: a blank line at either end mis-states where the
    construct is, and a range that stops part-way through the comment block
    heading the next construct claims a comment that describes something else.
    """
    out: list[Problem] = []
    head, tail = cite.start - 1, cite.end - 1
    if not code.stripped[head]:
        first = next((n for n in code.non_blank if n > head), len(code.lines))
        out.append(Problem(cite, False, f"the range opens on a blank line; "
                                        f"the code starts at :{first}"))
    if not code.stripped[tail]:
        last = max((n for n in code.non_blank if n <= tail), default=cite.start)
        out.append(Problem(cite, False,
                           f"the range ends on a blank line; the code ends at :{last}"))
    elif code.stripped[tail].startswith("#"):
        # A comment belongs to the construct under it, so a range ending on the
        # comment only says something about that construct if it includes it.
        following = next((n for n in range(cite.end, len(code.lines) + 1)
                          if code.stripped[n - 1]), None)
        if following and DECL_RE.match(code.stripped[following - 1]):
            out.append(Problem(cite, False, f"the range ends on a comment documenting "
                                            f":{following}, which it does not include"))
    return out


# ------------------------------------------------------------------ matching
def indent(line: str) -> int:
    return len(line) - len(line.lstrip("\t "))


def definition_block(lines: list[str], hit: int) -> range:
    """The whole construct a line declares, when it declares one.

    `func use_action_on()` is on line 148 and the rulebook cites the ANCHOR
    branch of it at 161-165: a cite inside the construct it names is a correct
    cite. Only an unindented line owns a construct; a use inside a body owns
    that one line.
    """
    first = lines[hit - 1]
    if not first.strip() or indent(first):
        return range(hit, hit + 1)
    end, probe = hit, hit
    while probe < len(lines):
        line = lines[probe]
        probe += 1
        if not line.strip():
            continue
        if indent(line) <= indent(first):
            break
        end = probe
    return range(hit, end + 1)


def enclosing_block(code: Code, at: int) -> range:
    """The construct a cited range belongs to: its top-level declaration and body."""
    head = max((n for n in range(1, at + 1) if TOPLEVEL_RE.match(code.lines[n - 1])), default=at)
    return definition_block(code.lines, head)


def recall(wanted: tuple[str, ...], have: tuple[str, ...]) -> float:
    """Share of the anchor's token stream the window accounts for, in order."""
    if not wanted:
        return 1.0
    matcher = difflib.SequenceMatcher(a=list(wanted), b=list(have), autojunk=False)
    return sum(block.size for block in matcher.get_matching_blocks()) / len(wanted)


PATTERNS: dict[str, re.Pattern[str]] = {}


def symbol_pattern(name: str) -> re.Pattern[str]:
    """The identifier as itself, not as the tail of a longer one.

    A leading `.` counts: `Bot.choose_action_target(...)` and `p.bust()` are
    uses of the symbol the rulebook names.
    """
    pattern = PATTERNS.get(name)
    if pattern is None:
        pattern = PATTERNS[name] = re.compile(rf"(?<![A-Za-z0-9_]){re.escape(name)}\b")
    return pattern


def symbol_hits(code: Code, name: str) -> list[int]:
    """1-based lines of the cited file carrying the identifier."""
    pattern = symbol_pattern(name)
    return [n for n, line in enumerate(code.lines, 1) if pattern.search(line)]


def holds(code: Code, hits: list[int], band: range) -> bool:
    """Does the band carry the symbol, or sit inside a construct that declares it?"""
    return any(hit in band or band.start in definition_block(code.lines, hit) for hit in hits)


def best_line(code: Code, anchor: Anchor, floor: float) -> tuple[int, float]:
    """The line outside the band that fits the anchor best, over cheap candidates only.

    Candidates are the lines carrying at least one of the anchor's tokens, which
    is every line a quote could match better: a full scan of a 900-line file per
    cite is what would put this gate over its time budget.
    """
    seen = {n for token in anchor.words for n in code.posting.get(token, ())}
    best_line, best_score = 0, floor
    for number in sorted(seen):
        score = recall(anchor.words, code.word_lines[number - 1])
        if score > best_score:
            best_line, best_score = number, score
    return best_line, best_score


def quote_problems(cite: Cite, code: Code, siblings: list[Cite]) -> list[Problem]:
    """Check the rulebook's own description of the cited band, snippet by snippet."""
    problems: list[Problem] = []
    lines = code.lines
    band_slice = slice(cite.start - 1, cite.end)
    home = enclosing_block(code, cite.start)
    for anchor in cite.anchors:
        if anchor.kind == "symbol":
            hits = symbol_hits(code, anchor.name)
            if not hits:
                cite.notes.append(f"`{anchor.raw}` is not in {cite.path} (named in passing)")
                continue
            if holds(code, hits, cite.span):
                continue
            if any(other.path == cite.path and holds(code, hits, other.span) for other in siblings):
                cite.notes.append(f"`{anchor.raw}` also argues for a sibling cite")
                continue
            near = min(hits, key=lambda n: min(abs(n - cite.start), abs(n - cite.end)))
            true = definition_block(lines, near)
            tail = f"-{true.stop - 1}" if true.stop - 1 > true.start else ""
            problems.append(Problem(cite, False, f"`{anchor.raw}` is at :{true.start}{tail}, "
                                                 f"not {cite.band}"))
            continue
        band_score = max(
            recall(anchor.words, words(" ".join(lines[band_slice]))),
            recall(anchor.words, code.band_words(home.start, home.stop - 1)),
            max((recall(anchor.words, code.word_lines[n - 1]) for n in cite.span), default=0.0),
        )
        if band_score >= OK_ANCHOR:
            continue
        number, score = best_line(code, anchor, band_score)
        if score >= STALE_ANCHOR and score - band_score >= STALE_MARGIN and number:
            if number in home:
                cite.notes.append(f"`{anchor.raw}` is at :{number}, in the same construct "
                                  f"as the cite")
                continue
            problems.append(Problem(
                cite, False, f"`{anchor.raw}` reads best at :{number} ({score:.2f}), "
                f"not {cite.band} ({band_score:.2f})"))
        else:  # too paraphrastic to confirm either way: no claim, so no failure
            cite.notes.append(f"`{anchor.raw}` scores only {band_score:.2f} on the cited band")
    return problems


def drift_problem(tree: Tree, rev: str, cite: Cite) -> Problem | None:
    """Did the content this range held at `rev` move, change, or disappear?"""
    assert cite.path is not None
    old = tree.lines_at(rev, cite.path)
    if old is None:
        return Problem(cite, True, f"{cite.path} does not exist at {rev[:7]}, "
                                   f"so nothing backs this cite")
    if cite.end > len(old):
        return Problem(cite, True, f"{cite.ref}{cite.band} is past the end of {cite.path} "
                                   f"at {rev[:7]} ({len(old)} lines)")
    band = old[cite.start - 1:cite.end]
    want = [line.strip() for line in band if line.strip()]
    if not want:
        return Problem(cite, True, f"{cite.ref}{cite.band} was blank at {rev[:7]}")
    code = tree.code(cite.path)
    needle = " ".join(want)
    size = len(want)
    # Blank lines carry no content, so a band that opens on one is expected to
    # match at the first line inside it that does.
    home = cite.start + next(i for i, line in enumerate(band) if line.strip())
    found = code.find(needle)
    if home in found:
        return None
    if found:  # exact content, different place: the code moved, the range did not follow
        where = ", ".join(f":{n}-{code.span_end(n, size)}" for n in found[:4])
        return Problem(cite, False, f"the code cited here is now at {where}")
    # The content is not in the file whole any more: it was edited, or moved and
    # edited. Reconstruct where it came from with a difflib best-window scan.
    # Candidates: the neighbourhood of the cited range, plus every line holding
    # the band's rarest token - so a long move is still found, cheaply.
    candidates = {n for n in range(max(1, cite.start - 40), cite.start + 41)}
    keys = [t for t in anchor_tokens(needle) if t in code.posting]
    if size > 1 and keys:
        candidates.update(code.posting[min(keys, key=lambda t: len(code.posting[t]))])
    best, best_start = 0.0, cite.start
    for number in sorted(candidates):
        text = " ".join(line for line in code.stripped[number - 1:number - 1 + len(want)] if line)
        ratio = difflib.SequenceMatcher(a=needle, b=text, autojunk=False).ratio()
        if ratio > best:
            best, best_start = ratio, number
    if best_start == cite.start:
        if best >= OK_DRIFT:
            return None
        cite.notes.append(f"content edited in place since {rev[:7]} ({best:.2f}), "
                          f"but the range still lands on it")
        return None
    if best >= DRIFT_ACCEPT:
        return Problem(cite, False, f"the closest match to {rev[:7]}{cite.band} is now "
                                    f":{best_start}-{code.span_end(best_start, size)} ({best:.2f})")
    return Problem(cite, True, f"nothing in {cite.path} matches what it held at "
                               f"{rev[:7]}{cite.band} (best {best:.2f})")


def anchor_tokens(needle: str) -> tuple[str, ...]:
    """Distinctive tokens of a quoted band, for picking a cheap search key."""
    kept = distinctive(words(needle))
    return kept or words(needle)


# ------------------------------------------------------------------------ run
def doc_ref_problems(doc: list[str], tree: Tree, referenced: set[str],
                     sections: set[str]) -> list[Problem]:
    """The document's own shape: mentioned files exist, referenced sections exist.

    A bare `cli.gd` in prose is not a citation, but it is still a claim that the
    file is there; `§4.3` is a promise that the rulebook has a section 4.3, which
    a renumber can break without touching a single line of code.
    """
    out: list[Problem] = []
    # start == end == 0: these references carry no code range, only a place in
    # the rulebook, which is all a reader needs to fix them.
    for number, line in enumerate(doc, 1):
        for match in MENTION_RE.finditer(line):
            ref = match.group("path")
            if ref not in referenced and tree.resolve(ref) is None:
                out.append(Problem(Cite(number, ref, ref, 0, 0, match.start()), True,
                                   f"{ref} is referred to but is not in the tree"))
        for match in REF_RE.finditer(line):
            if match.group("num") not in sections:
                ref = f"\u00a7{match.group('num')}"
                out.append(Problem(Cite(number, ref, ref, 0, 0, match.start()), True,
                                   f"{ref} names no section of {RULES}"))
    return out


def check(tree: Tree) -> tuple[list[Cite], list[Problem], list[Problem]]:
    """Verify every cite: returns the cites, the failures, and the baselined ones."""
    doc_file = os.path.join(tree.root, RULES)
    if not os.path.isfile(doc_file):  # a rulebook that is not there is not verified
        print(f"citecheck: no {RULES} under {tree.root}", file=sys.stderr)
        raise SystemExit(2)
    with open(doc_file, encoding="utf-8", errors="replace") as handle:
        doc = blank_fenced(handle.read())

    sections = set(SECTION_RE.findall("\n".join(doc)))
    cites, referenced = collect_cites(doc)
    for cite in cites:
        cite.path = tree.resolve(cite.ref)

    problems: list[Problem] = []
    for cite in cites:
        if cite.path is None:
            problems.append(Problem(cite, True, f"no {cite.ref} in the tree"))
            continue
        code = tree.code(cite.path)
        if cite.start < 1 or cite.start > cite.end or cite.end > len(code.lines):
            problems.append(Problem(cite, True, f"{cite.path} has {len(code.lines)} lines; "
                                                f"the cite claims {cite.band}"))
        elif not any(line.strip() for line in code.lines[cite.start - 1:cite.end]):
            problems.append(Problem(cite, True, f"{cite.ref}{cite.band} is blank"))
        else:
            siblings = [o for o in cites if o.block == cite.block and o is not cite]
            problems.extend(band_problems(code, cite))
            problems.extend(quote_problems(cite, code, siblings))

    rev = tree.verified_rev()
    if rev:
        for cite in cites:
            if cite.path is None:
                continue
            problem = drift_problem(tree, rev, cite)
            if problem:
                problems.append(problem)

    problems.extend(doc_ref_problems(doc, tree, referenced, sections))

    baselined = [p for p in problems if p.cite.text in BASELINE_EXCEPTIONS]
    return cites, [p for p in problems if p not in baselined], baselined


def report(cites: list[Cite], problems: list[Problem], baselined: list[Problem], rev: str | None,
           elapsed: float, args: argparse.Namespace) -> None:
    """Print what failed, then the verdict line in the shape `tools/check.sh` expects."""
    if problems and not args.quiet:
        print(f"citecheck: {len(problems)} problem(s) across "
              f"{len({p.cite.text for p in problems})} of {len(cites)} citations")
        for problem in sorted(problems, key=lambda p: (p.cite.line, p.cite.offset)):
            print(f"  {problem.verdict:12s} {RULES}:{problem.cite.line:<4d} "
                  f"{problem.cite.text:32s} {problem.why}")
    for problem in baselined:
        print(f"  {'BASELINED':12s} {RULES}:{problem.cite.line:<4d} {problem.cite.text:32s} "
              f"{problem.why} -- {BASELINE_EXCEPTIONS[problem.cite.text]}")
    if args.verbose:
        notes = [(cite, note) for cite in cites for note in cite.notes]
        print(f"citecheck: {len(cites)} cites over {len({c.path for c in cites if c.path})} files; "
              f"quote anchors on {sum(1 for c in cites if c.anchors)}, notes on "
              f"{len({c.text for c, _ in notes})}; drift layer "
              f"{'on, verified at ' + rev[:7] if rev else 'off (no history in this checkout)'}")
        for cite, note in notes:
            print(f"  note         {RULES}:{cite.line:<4d} {cite.text:32s} {note}")
    stale = sum(1 for p in problems if not p.gone)
    gone = len(problems) - stale
    extra = f", {len(baselined)} baselined" if baselined else ""
    if problems:
        print(f"FAIL: {len(cites)} RULES.md cites checked - {stale} stale, {gone} unresolvable"
              f" in {elapsed:.1f}s{extra}")
    else:
        print(f"PASS: {len(cites)} RULES.md cites resolve by content in {elapsed:.1f}s{extra}")


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(
        description="Verify the code citations in docs/RULES.md by content.")
    parser.add_argument("--root", default=os.path.dirname(
        os.path.dirname(os.path.abspath(__file__))),
        help="repository root (default: the parent of tools/)")
    parser.add_argument("--baseline", type=int, metavar="N",
                        help=f"accept N broken cites; must equal "
                             f"len(BASELINE_EXCEPTIONS) = {len(BASELINE_EXCEPTIONS)}")
    parser.add_argument("-v", "--verbose", action="store_true",
                        help="show anchor coverage and per-cite notes")
    parser.add_argument("--quiet", action="store_true", help="print only the verdict line")
    args = parser.parse_args(argv)

    if args.baseline is not None and args.baseline != len(BASELINE_EXCEPTIONS):
        print(f"FAIL: citecheck: --baseline {args.baseline} but BASELINE_EXCEPTIONS "
              f"documents {len(BASELINE_EXCEPTIONS)}. Fix the rulebook, or add the cite "
              f"and its reason there.")
        return 1

    started = time.perf_counter()
    tree = Tree(args.root)
    rev = tree.verified_rev()
    cites, problems, baselined = check(tree)
    report(cites, problems, baselined, rev, time.perf_counter() - started, args)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

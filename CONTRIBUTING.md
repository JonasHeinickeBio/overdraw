# Contributing to Overdraw

Overdraw is a push-your-luck card game in Godot 4.8 / GDScript: a seeded, node-free rules engine
(`scripts/core/`) with two front ends — the Godot UI, and a headless CLI an agent or a script can
play end to end. [AGENTS.md](AGENTS.md) is the canonical rule set; [README.md](README.md) is the
user doc, [docs/RULES.md](docs/RULES.md) the rulebook. **Conduct:** be direct, review kind.

## Setup

```bash
export GODOT=/path/to/Godot_v4.8-stable_linux.x86_64   # or PATH it as godot/godot4
godot --headless --import --path .   # once per clone: builds the class_name cache
./overdraw cmd new 1 2 42 status hit stay              # CLI; `godot --path .` for the GUI
```

[Godot 4.8](https://godotengine.org/download), standard build — nothing else to install. GUT 9.7.1
is **vendored** in `addons/gut/`, not a submodule, because the addon major tracks the engine major:
a newer GUT does not parse on an older engine ([pairing table](AGENTS.md#common-pitfalls)), so a GUT
update replaces that directory's contents in the PR that bumps the engine. `./overdraw` and
`tools/check.sh` read `$GODOT`, else `godot`/`godot4` on `PATH`.

## The gate

```bash
./tools/check.sh   # six stages, non-zero on the first failure; it is what CI runs too
```

1. **import** — compiles everything, rebuilds the `class_name` cache.
2. **parse** — `--check-only` per `.gd`: import *prints* parse errors, still exits 0.
3. **GUT** — `res://tests` under a timeout, gated on its output, not its exit code.
4. **GUI boot** — runs `scenes/main.tscn` headless for 20 frames: the real entry point.
5. **UI drive** — `scripts/tools/ui_smoke.gd` presses the real handlers (START, HIT…).
6. **cites** — `tools/citecheck.py` re-checks every `docs/RULES.md` `file:line` by content.

Tests are `test_*.gd` under `tests/`, on a fixed non-zero seed (`0` is the clock) — see
[AGENTS.md § Testing](AGENTS.md#testing). For one file, `-gselect` narrows what `-gdir`
collected, so alone it matches nothing and exits 1:

```bash
godot --headless --path . -s res://addons/gut/gut_cmdln.gd -gdir=res://tests -gselect=scoring -gexit
```

## House rules that bite

- **The engine stays pure, and randomness stays in the engine.** `scripts/core/` is `RefCounted`
  only — no `Node`, no signals, no `print`, no file I/O — and owns the only
  `RandomNumberGenerator`. A UI that rolls its own dice breaks the promise the tests, the repros and
  the shipped binary all stand on.
- **A `docs/RULES.md` cite is a claim about the code.** Moving a line in a cited file keeps
  the tests green and fails stage 6, so re-derive the cites **in the same PR**: `tools/citecheck.py
  -v` names them and where the content went, and RULES.md itself is checked at its last commit.
- **CLI transcripts are a byte-identity contract.** `docs/RULES.md` Appendix C publishes the
  reference md5 of `./overdraw cmd "new 1 2 12345" autoall`, and `tests/test_cli_profiles.gd`
  pins `sim 12 3 7` and `new`/`status`: rewording a command fails those locks on purpose,
  because agents and scripts parse this text.
- **One file, one owner per PR**, except `CHANGELOG.md`, where every PR adds a bullet
  under `## [Unreleased]`: when a rebase collides there, keep **all** the bullets.
- **Docs carry no hardcoded test counts.** README and AGENTS.md say so in words: stage 3
  prints the live numbers, CI gates what matters. Add a test, not a count.
- **No AI attribution in commits** — no `Co-Authored-By:` trailer, no "Generated with …" line: the
  third checkbox on the [PR template](.github/PULL_REQUEST_TEMPLATE.md) and a rule in [AGENTS.md
  § Commit & PR Guidelines](AGENTS.md#commit--pr-guidelines), which also fixes tabs and naming.

## Pull requests

Fork → branch per logical part → PR from the template → push until CI is green → a
maintainer merges. Subjects are conventional-ish (`feat:`, `fix:`, `docs:`, `chore:`).

## Releases

Maintainers only — never tag from a fork or a PR branch. A `v*` tag on `main` runs
[.github/workflows/release.yml](.github/workflows/release.yml): it exports Linux, Windows and Web
from the committed `export_presets.cfg` — a local build is the same command, and only the editor's
Export tab rewrites that file — publishes the assets, deploys the web build to Pages, and writes its
body from that tag's own `CHANGELOG.md` section, so cut the section with the tag. Native assets also
live under `releases/latest/download/`, so those URLs never rot: [docs/BUILD.md](docs/BUILD.md).

## Reporting bugs

File it with the [bug template](https://github.com/JonasHeinickeBio/overdraw/issues/new/choose): the
smallest sequence that shows the bug, as one command, on a non-zero seed:

```bash
./overdraw cmd new 1 2 42 hit status      # a batch: ./overdraw cmd sim 20 3 7 csv
./overdraw.x86_64 --headless ++ --cmd "new 1 2 42" --cmd status   # no Godot install
```

`json on` adds a machine-readable snapshot per command — better at locating a bad state than prose,
and re-runnable headlessly. If the gate is red, paste the output: each stage names what it checked.

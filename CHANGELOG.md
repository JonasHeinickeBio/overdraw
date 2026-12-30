# Changelog

All notable changes to Overdraw are documented here.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/)
and the project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

Version sections are ordered newest first. **Dates are merge dates (UTC)** — the
date each release tag was cut at, taken from the merge commit the tag points at
(`v0.2.0` → `e1e0995`, `v0.1.2` → `ddbf751`, `v0.1.1` → `db05b72`, `v0.1.0` → `a8bb562`).
Each entry names the pull request that landed it; a `#NN` reference is a PR on
the [GitHub repository](https://github.com/JonasHeinickeBio/overdraw).

## [Unreleased]

Changes merged to `main` after the `v0.2.1` tag, not yet in a release.

### Added

- `tools/citecheck.py`, a stdlib-only checker that re-verifies every `file:line`
  citation in `docs/RULES.md` against the code it points at, by content and never
  by line arithmetic: the range must delimit real code, the fragment or symbol the
  rulebook quotes next to it must be there, the bytes the same range held at the
  last revision the rulebook was re-derived at must still be there, and the
  document's own `§n` and file references must resolve. Wired into
  `tools/check.sh` as stage 6, so moving lines in a cited file now fails the gate
  instead of silently invalidating the rulebook. The 12 problems it reported on
  arrival are fixed in the same PR; none baselined. (#51)

### Continuous integration

- `fetch-depth: 0` on the CI checkout. Citecheck's drift layer compares each cited
  range against the code at the last rulebook revision, so with the default depth
  of 1 it has no history and announces itself off: stage 6 was running three of
  its four layers in CI, and the 126 cites with nothing quoted next to them were
  covered by range shape alone. The gate step now echoes the layer state and fails
  if the drift layer is off, so losing the history turns the build red rather than
  quietly halving the check. (#52)
- The CI gate step's comment now lists all six stages — it described five and
  predated the citation stage. (#52)

### Documentation

- `AGENTS.md` handed off to the post-#49 CLI layout: the command engine is
  `scripts/cli/cli_session.gd` (`CliSession`, which returns text instead of
  printing it) behind two printers — `cli.gd` for the dev `-s` route and
  `cli_runner.gd` for the native exported route — in Key Facts, the architecture
  tree, the `_cmd_new` seat-naming note, the `ARG_MAX`/`NUMERIC_ARGS`/`ARG_WORDS`
  arity note and the `json` emit note. (#52)
- The exported-binary pitfall narrowed accordingly: it keeps the 4.6 `-s →
  run/main_scene` history, the 1h11m CI cost and the `timeout` discipline, drops
  the `--main-pack` advice that #49 made obsolete, and documents what replaced it
  — `++ --cmd` / `++ --cli` on the shipped binary with no engine install, `++` as
  the start of `OS.get_cmdline_user_args()`, why `--headless` is mandatory without
  a display, the exported route's exit-1-on-failure against the wrapper's
  always-0 contract, and that a Web build has no CLI at all. (#52)

## [0.2.1] - 2026-12-30

Tag `v0.2.1`; PRs #40, #42 and #44–#49. Shipped as
`overdraw.x86_64` and `overdraw-web-v0.2.1.zip`, each with a `.sha256`, exported
with the **Godot 4.8** release templates.

The headline of this release is the shipped binary becoming an agent target in
its own right: `./overdraw.x86_64 --headless ++ --cmd "new 1 2 42" --cmd autoall`
drives the rules engine from inside the export, which Godot 4.6+ made impossible
with the `-s/--script` route. Everything else here is guardrails — the README
CLI reference, the suite runtime, and the release notes themselves are now
machine-checked against the code.

### Added

- Machine-readable guard that fails `tools/check.sh` when the README CLI
  reference drifts from the CLI command table (`tests/test_readme_commands.gd`). (#44)
- Wall-clock runtime budget on the GUT stage of `tools/check.sh`, overridable
  via `GUT_BUDGET_SECS` (default 45 s), so slow-but-green creep is a red gate. (#45)
- Native exported-CLI mode: the release binary runs the headless agent CLI
  itself (`./overdraw.x86_64 --headless ++ --cmd "new 1 2 42" --cmd autoall`, or
  `++ --cli` with piped stdin), because Godot 4.6+ export templates ignore
  `-s/--script` and silently boot the main scene. The command engine moved out of
  `scripts/cli/cli.gd` into `CliSession` (`scripts/cli/cli_session.gd`), which
  returns its text instead of printing it, so both front ends print the same
  transcript and it is now testable in-process (`tests/test_cli_session.gd`,
  `tests/test_cli_runner.gd`). Closes #43. (#49)

### Continuous integration

- Release notes no longer advertise the `-s/--script` headless CLI invocation,
  which hangs on a Godot 4.6+ exported binary. (#42)

### Documentation

- `AGENTS.md`: commit the generated `.uid` sidecar with any new `.gd`, the
  exported-binary `--script` pitfall, and refreshed live suite counts; the
  `tools/check.sh` engine note in the pre-commit header moved 4.3+ → 4.8. (#40)
- Corrected the documented suite counts to the live 156 tests / 4917 asserts /
  13 scripts. (#46)
- `AGENTS.md` no longer hard-codes test/assert/smoke counts at all; it points at
  the live sources (`tools/check.sh` stages 3 and 5), because each committed count
  was already stale on arrival. (#47, superseding the count bumps of #46)
- `CHANGELOG.md` itself: this file, reconstructed from the merge commits on `main`,
  the release tags and the published release bodies and asset lists rather than
  from memory. (#48)

## [0.2.0] - 2026-12-30

Tag `v0.2.0` (`e1e0995`); PRs #28–#39 and #41. Shipped as `overdraw.x86_64` and
`overdraw-web-v0.2.0.zip`, each with a `.sha256`, exported with the **Godot 4.8**
release templates.

The headline of this release is the engine move **4.3 → 4.8** with the test
framework re-vendored **9.4.0 → 9.7.1** in one change (the two must move
together), plus the game becoming **playable in the browser from a link** via
GitHub Pages.

### Added

- Optional procedural UI sound cues — HIT draw tick, STAY bank, bust, and an
  overdraw/win fanfare — synthesised in GDScript with no licensed or committed
  audio, muted by default, with a menu **Sound** switch. (#33)
- The retired card pile is now surfaced in CLI output and as a top-level
  `retired` key in the `json` snapshot. (#31)
- The Web/WASM build is published to GitHub Pages on release tags, so the game
  is playable from a link. (#35)

### Changed

- Pinned engine moved from Godot **4.3-stable to 4.8-stable** (`ci.yml`,
  `release.yml`, `project.godot` config/features, and the docs/toolchain pins). (#38)
- Vendored GUT re-vendored from **9.4.0 to 9.7.1**, in the same change as the
  engine bump. (#38)
- Committed the Godot 4.8 import sidecars (`*.uid` files and rewritten `*.import`
  keys) so a 4.8 editor run leaves the tree clean. (#38)

### Fixed

- The menu's **How to play** now shows the rules in the visible menu layer; it
  previously wrote them into the hidden table layer, so the click changed nothing
  on screen. (#36)
- Bot turns now print the Squall `— discarded` marker for forced draws, matching
  the human action path. (#37)

### Continuous integration

- The headless-Chrome web smoke now proves a synthesised click lands (pixel-diff
  gate), not only that the page rendered. (#32)
- The GUT check stage is gated on its own log/stderr as well as its exit code, so
  a broken addon load can no longer ride through green. (#29)
- The GUT check stage is additionally gated on stderr under a hang timeout, with an
  engine-conditional allowlist. (#34)
- The exported pack is smoked through an editor binary and the step is capped:
  Godot demoted `--script` to editor-only in 4.6, so an exported 4.6+ binary
  silently ignored it and hung the job. (#41)

### Documentation

- Tested-Godot-versions table added to `docs/BUILD.md` (4.3 → 4.8 all green). (#28)
- Corrected stale `AGENTS.md` testing/status claims and re-captured the
  action-prompt screenshot. (#30)
- `docs/RULES.md` citations re-derived after the #37 and #38 file edits. (#39)

## [0.1.2] - 2026-12-29

Tag `v0.1.2` (`ddbf751`); PRs #25–#27. Shipped as `overdraw.x86_64` plus
`overdraw-web-v0.1.2.zip` (each with a `.sha256`), exported with the Godot 4.3
release templates.

### Fixed

- The table layer is hidden at its own root, so menu clicks land: previously the
  outer full-screen table layer stayed visible over the menu and swallowed every
  pick, leaving the shipped Web and windowed-desktop build unclickable. (#27)
- During `ACTION_PENDING` the acting seat is no longer repeated in the opponents
  row, so a hand is not drawn twice under the "Play X on:" prompt. (#27)

### Continuous integration

- The web build is booted in headless Chrome in the Release workflow, proving it
  actually runs in a browser rather than only checking archive bytes. (#26)

### Documentation

- `docs/RULES.md` citations re-verified against the current engine, and the
  retired-pile behaviour from #22 documented. (#25)

## [0.1.1] - 2026-12-29

Tag `v0.1.1` (`db05b72`); PRs #11–#16, #18, #19, #21–#24. Shipped as
`overdraw.x86_64` plus the first browser build `overdraw-web-v0.1.1.zip` (each with
a `.sha256`), exported with the Godot 4.3 release templates.

### Added

- Machine-readable JSON output in the CLI (`json [on|off]`), backed by a new
  pure `CliReport.snapshot`. (#11)
- Machine-readable per-game `sim` stats export (`csv` / `jsonl`). (#19)
- Local hotseat (pass-and-play) for 2–4 human players on one device. (#18)
- HTML5 (Web/WASM) build exported in the Release workflow, thread-free so it runs
  on plain static hosting. (#21)

### Changed

- Quote-aware argument parsing in the CLI so a seat name with a space is
  addressable, e.g. `action "Bot 2"`. (#15)

### Fixed

- `sim` now derives one seed base and offsets it per game, so a multi-game run no
  longer re-seeds from the clock and produces identical deals. (#11)
- Engine: cards that leave play are tracked in a `GameState.retired` pile, and a
  Squall forced draw that flips an action card is now discarded and logged instead
  of vanishing silently. (#22)
- UI: the round table rows are stacked for real in a `VBoxContainer`; previously
  all five rows piled into one band at the top of the window. (#23)

### Continuous integration

- Headless GUI smoke added to the quality gate (boot the main scene, then drive
  the button handlers), plus a bot-seat naming guard and a `workflow_dispatch`
  trigger. (#12)

### Testing

- Engine property/fuzz harness driving 186 bot-driven games per run and asserting
  the rule invariants after every engine call. (#14)

### Documentation

- Complete rules reference added at `docs/RULES.md`. (#13)
- README gameplay screenshots and a capture helper. (#16)
- The `docs/BUILD.md` web "known gap" note made structure-agnostic. (#24)

## [0.1.0] - 2026-12-29

Tag `v0.1.0` (`a8bb562`); PRs #1–#10. First tagged release; shipped as a single
`overdraw.x86_64` asset plus its `.sha256`, exported with the Godot 4.3 release
templates (no browser build yet).

### Added

- Core rules engine — cards, 94-card deck, per-seat players, the game-state phase
  machine, and the expected-value push-your-luck bots — as pure `RefCounted`
  scripts, deterministic given names and a seed. (#2)
- GUT test suite: deck, game-state, scoring and bot coverage (59 tests). (#3)
- Headless interactive CLI with a one-shot `cmd` mode, plus the `./overdraw`
  launcher script. (#4)
- Godot GUI frontend — start menu, round table, rules panel and game log built
  entirely in code. (#5)
- Vendored GUT 9.4.0 test framework at `addons/gut/` (source, not a submodule). (#1)

### Changed

- `cmd` one-shot arguments are grouped by command arity instead of re-split at
  every command word, so quoted and unquoted forms agree. (#8)

### Continuous integration

- README, `AGENTS.md`, pre-commit config, the `tools/check.sh` quality gate, and
  the `ci.yml` workflow. (#6)
- GitHub PR and issue templates. (#7)
- `release.yml`: exports a Linux x86_64 build on `v*` tags and attaches it plus a
  `sha256` to a GitHub Release. (#9)

### Fixed

- The shipped `sha256` asset now verifies where it is downloaded (hashed by bare
  filename, and checked in the smoke step). (#10)

[unreleased]: https://github.com/JonasHeinickeBio/overdraw/compare/v0.2.1...HEAD
[0.2.1]: https://github.com/JonasHeinickeBio/overdraw/releases/tag/v0.2.1
[0.2.0]: https://github.com/JonasHeinickeBio/overdraw/releases/tag/v0.2.0
[0.1.2]: https://github.com/JonasHeinickeBio/overdraw/releases/tag/v0.1.2
[0.1.1]: https://github.com/JonasHeinickeBio/overdraw/releases/tag/v0.1.1
[0.1.0]: https://github.com/JonasHeinickeBio/overdraw/releases/tag/v0.1.0

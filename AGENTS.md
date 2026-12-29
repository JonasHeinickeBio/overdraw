# AGENTS.md — Overdraw

Canonical guide for agents working in this repo. `CLAUDE.md` is only an import of
this file; README.md is the human-facing doc. **This is a Godot 4.3 / GDScript
project — there is no Python here**, so the usual ruff/mypy/pytest gates do not
apply. The equivalent gates are in `tools/check.sh`.

## Quick Start / Essential Commands

The Godot binary location is machine-specific. Point at it once:

```bash
export GODOT=/path/to/Godot_v4.3-stable_linux.x86_64   # 4.3+ standard build
# or put it on PATH as `godot` (the wrapper also accepts `godot4`)
```

One-time, on a fresh clone (nothing else works before it — see Common Pitfalls):

```bash
godot --headless --editor --quit --path .   # imports the project, generates the
                                            # .godot/ class_name cache
```

Then:

```bash
tools/check.sh                # THE gate: import + parse + GUT + headless GUI smoke.
godot --headless --path . -s res://addons/gut/gut_cmdln.gd \
  -gdir=res://tests -ginclude_subdirs -gexit       # tests only
godot --headless --path . --quit-after 20          # GUI boot smoke (20 frames)
godot --headless --path . -s res://scripts/tools/ui_smoke.gd  # UI drive smoke
godot --path .                # run the GUI (or open project.godot, press F5)
./overdraw                    # run the headless CLI (reads commands from stdin)
./overdraw cmd "new 1 2 42" "status" "hit" "stay"  # one-shot CLI (quoting optional)
./overdraw cmd new 1 2 42 status hit stay           # the same four commands, unquoted
printf 'new 1 2 42\nautoall\n' | ./overdraw        # scripted CLI via stdin
GODOT=/path/to/godot ./overdraw                    # wrapper with an explicit binary
```

Run from anywhere in the repo; both scripts resolve the project root from their
own location, so `--path .` is only needed when you call `godot` yourself.

## Key Facts

- **Engine:** Godot **4.3** (`config/features=PackedStringArray("4.3")`), renderer
  `gl_compatibility`, main scene `res://scenes/main.tscn`, window 1280×720 with
  `canvas_items` stretch.
- **Language:** GDScript only. No C#, no shaders, no addons of our own.
- **Tests:** [GUT](https://github.com/bitwes/Gut) **9.4.0**, vendored in
  `addons/gut/` — **not** a submodule. 9.4.0 is the last release that loads on
  Godot 4.3; the 9.7.x line requires Godot 4.7.
- **Determinism:** `GameState.start_game(names, seed)` seeds a
  `RandomNumberGenerator`; the same seed plus the same command sequence always
  produces the same game. Seed `0` means "take the clock" and is *not*
  reproducible — never use it in a test.
- **Two frontends, one engine:** the Godot UI (`scripts/ui/main.gd`) and the
  headless CLI (`scripts/cli/cli.gd`, an `extends SceneTree` script run with
  `-s`) both drive the same `GameState`. The CLI exists so agents can play the
  game end-to-end without a display.
- **Rules constants** live in one place: `GameState.TARGET_SCORE` (200),
  `Card.MAX_NUMBER` (12), `Card.OVERDRAW_COUNT` (7), `Card.OVERDRAW_BONUS` (15),
  `Deck.TOTAL_CARDS` (94). Read them instead of hardcoding the numbers.

## Architecture

```
scripts/core/   pure rules engine — all RefCounted, no Node, no signals, no autoload,
                no File/DirAccess, no print:
    card.gd        Card          card data + deck-wide constants (Kind enum)
    deck.gd        Deck          94-card deck, Fisher-Yates shuffle over a seeded RNG,
                                 draw()/peek_top()/remaining_number_counts()
    player.gd      PlayerState   per-seat state: round_cards, flags, round_score()
    game_state.gd  GameState     the state machine: Phase enum, turns, hit/stay,
                                 actions, round scoring, win check, engine log
    bot.gd         Bot           expected-value push-your-luck AI (hit/stay + target pick)
scripts/cli/    headless frontend (SceneTree script, stdin session + one-shot `cmd` mode)
scripts/ui/     Godot frontend (Control script that builds its own scene tree in code;
                scenes/main.tscn is a one-node shell on purpose)
scripts/tools/  gate-only helpers, not gameplay code (ui_smoke.gd drives the UI headlessly)
tests/          GUT test scripts
tools/check.sh  the quality gate (import, parse, GUT, headless GUI smoke)
overdraw        bash wrapper around `godot --headless -s res://scripts/cli/cli.gd --`
```

Seat naming is a working convention, not cosmetics: `main.gd _is_bot()` recognises
a bot by its `Bot` name prefix, and both frontends number bots from **1**
(`Bot 1..N`). The UI names the local seat `You` and its extra hot seats
`Player 2..N`; the CLI names its human seats `Human 1..N`. `ui_smoke.gd` asserts
the `You` / `Bot 1..N` spelling so the two frontends cannot drift apart silently.

Both frontends consume `GameState` and nothing else. Rule changes go in
`scripts/core`, never in the UI or CLI. The engine never calls into a frontend;
frontends read public state (`players`, `phase`, `current`, `deck`, `log`,
`pending_action`, `winner`) and call `hit()`, `stay()`, `use_action_on(i)`,
`discard_action()`, `next_round()`.

## Environment

- **No secrets, nothing to configure.** No API keys, no `.env`, no network access
  at runtime. `.gitignore` blocks `.env*`, `*.pem`, `*.key`, `.godot/`, `build/`,
  `dist/`; `export_presets.cfg` is ignored too, so an export preset you create
  locally is not versioned.
- The only machine-specific fact is where the Godot binary lives → `$GODOT`
  (honoured by both `overdraw` and `tools/check.sh`), else `godot`/`godot4` on
  `PATH`.
- If you use direnv, a `.envrc` with `export GODOT=...` is fine; `.direnv/` is
  ignored.

## Testing

Gate: `tools/check.sh` — five stages, non-zero on the first failure:
`import` → `--check-only` per `.gd` file → GUT → **headless GUI boot**
(`--headless --quit-after 20`, the real main scene) → **headless UI drive**
(`-s res://scripts/tools/ui_smoke.gd`).

GUT only reaches `scripts/core`, so the last two stages are the only automated
coverage for `scripts/ui/main.gd`. They cannot trust the exit code: Godot exits
**0** even when a script threw at runtime (measured on 4.3.stable), so
`tools/check.sh` also greps the run's output for `ERROR:`, `SCRIPT ERROR` and
`Parse Error`, and wraps both runs in `timeout` because a script error that skips
a SceneTree script's `quit()` leaves the engine running forever.

The one accepted exception is the engine's own exit-time resource-leak report,
`ERROR: N RID allocations of type … were leaked at exit.` — a clean boot of this
project prints exactly three such lines (dummy renderer textures, shaped text
data, fonts). They come from the headless teardown, not from Overdraw, so the
gate filters that single line shape and nothing else, and prints how many it
filtered. `WARNING: … leaked` lines are not gated at all. To see what a run
really printed, run the stage by hand (see Quick Start).

`scripts/tools/ui_smoke.gd` presses the buttons for you: START (and the seat
names it produces), "How to play", HIT, STAY, NEXT ROUND, an Anchor target, a
Squall drop, and the bot timer's callback, on a fixed seed and with the deck
stacked where a specific card is needed. It prints `UI_SMOKE_OK` plus a check
count, or `UI_SMOKE_FAIL: <what>` and exit 1. Keep it in sync when you rename a
UI handler — it calls those handlers by name on purpose, so that it tests the
same code a click does.

GUT discovers files matching **`test_*.gd`** under `res://tests` (prefix `test_`,
suffix `.gd`) — anything else is never collected, so `tests/card_test.gd` will
not run. With `-ginclude_subdirs`, `tests/**/*.gd` is scanned recursively.

Adding a test:

```gdscript
extends GutTest                 # the class comes from the vendored addons/gut

func test_duplicate_number_busts() -> void:
	var s := GameState.new()
	var names: Array[String] = ["A", "B"]
	s.start_game(names, 1234)     # a fixed non-zero seed, always (0 = the clock)
	s.deck._cards.clear()         # stack the deck: draw() is pop_back(), so the
	s.deck._cards.append(Card.number(5))   # LAST appended card is drawn first
	s.players[0].round_cards.clear()       # known row instead of the opening card:
	s.players[0].round_cards.append(Card.number(5))  # seat 0 already holds the 5
	s.players[0].parachute_held = false    # else a held Parachute eats the bust
	s.hit()                        # seat 0 acts first in round 1
	assert_true(s.players[0].busted, "a duplicate number must bust the round")
```

`tests/test_*.gd` use exactly these helpers and comments — read them before
inventing a new setup pattern.

Rules of thumb:
- Deterministic seeds only (never 0), so a failure is reproducible from CI logs.
- `state.deck._cards` manipulation is the supported way to force a deal; the
  engine also keeps `log: Array[String]` — assert on it for order-dependent bugs.
- The engine signals misuse with `assert` (hit outside TURN, drawing from an
  empty deck, targeting yourself). Those are real failures — fix the test's
  command sequence, do not delete the assert to make a test pass.
- While iterating, run one script or one substring of names:
  `godot --headless --path . -s res://addons/gut/gut_cmdln.gd
  -gtest=res://tests/test_game_state.gd -gexit` (or `-gdir=res://tests/sub
  -ginclude_subdirs`, or `-gselect=scoring`). Add `-gh` to any GUT invocation to
  print the full option list; unknown `-g…` flags abort with
  `Unknown arguments:` and exit 1. GUT also reads `res://.gutconfig.json` when it
  exists (pass `-gconfig=` to ignore it).

## Code Style

- **Tabs for indentation** (every existing file uses tabs; Godot shows a tab as
  4 columns). Indentation must be consistent inside a file — Godot refuses to
  mix.
- Typed GDScript: annotate parameters, return types and `var x := ...` where the
  type is not obvious. `var p := players[i]`, not `var p = players[i]`.
- `snake_case` functions/variables, `PascalCase` class names (`PlayerState`, not
  `Player`) and node names, `SCREAMING_SNAKE_CASE` constants, `_leading_underscore`
  for private helpers.
- Global classes are declared with `class_name` at the top of the file (engine
  classes only); frontends use `extends SceneTree` / `extends Control`.
- Doc comments use `##`, and the header of each engine file states what it owns —
  keep that up to date when you change the rules.
- Section dividers (`# ------ name ------`) exist in every larger file; follow
  them rather than inventing a new layout.
- Keep the engine pure: no `Node`, no `print` (the frontends print), no signals,
  no file access in `scripts/core`.

## Common Pitfalls

- **First run must import.** On a fresh clone (or after a `rm -rf .godot`) every
  `class_name` reference fails to parse — `GameState`, `Card`, `Deck` are unknown
  identifiers until `godot --headless --editor --quit --path .` has written
  `.godot/global_script_class_cache.cfg`. Symptom: `Parse Error: Identifier
  "GameState" not declared in the current scope`, and GUT says it outright:
  "Some GUT class_names have not been imported. Please restart the Editor or run
  godot --headless --import". `godot --headless --import --path .` is the
  dedicated spelling of the same thing. Run the import, then retry.
- **Do not add node dependencies to `scripts/core`.** No `Node`, no `preload` of
  scenes, no `Engine.get_main_loop()`. The moment the engine needs a scene tree,
  the CLI and the tests stop being trustworthy.
- **The CLI only sees arguments after `--`.** `overdraw` passes them correctly;
  if you call `godot -s res://scripts/cli/cli.gd` by hand, put user args after
  `--` or they are parsed as engine flags. In `cmd` mode the arguments are
  flattened and re-grouped by command arity (`ARG_MAX`, narrowed by
  `NUMERIC_ARGS` and `ARG_WORDS` in `cli.gd`), so the *shell's* quoting carries no
  meaning: `cmd "new 1 2 42" "hit"`, `cmd "new 1 2 42 hit"` and
  `cmd new 1 2 42 hit` all run the same two commands, and an argument that is
  also a command word survives (`action drop` is one command). A slot that only
  accepts `on`/`off` (`json`) is why a bare `json` in the middle of a `cmd` line
  does not eat the command after it. What does carry meaning is a double-quoted
  span *inside* a line: `split_words` makes it one argument, so
  `action "Bot 2"` reaches the seat called `Bot 2`; unquoted, a name is one word.
  Each `cmd` run is a fresh process, so state does not carry over between
  invocations.
- **The CLI cannot read a live terminal.** Godot's `FileAccess` opens regular
  files only, so `/dev/stdin` works with `./overdraw < cmds.txt`, and a *pipe*
  (`printf ... | ./overdraw`) is drained by `/bin/cat` in one go. Typing by hand
  therefore needs Ctrl-D before anything runs; piping or `cmd` mode is the
  intended way to drive it.
- **A draw ends the seat's turn, a bust included**; only a pending Anchor/Squall
  keeps the actor in place (phase `ACTION_PENDING`). So capture the acting player
  *before* calling `hit()` — afterwards `state.current` is already the next seat.
  `hit()` also returns `card = null` when the deck is exhausted; both frontends
  print that case, so keep any new caller null-safe.
- **Never seed with 0** in tests or in a bug report you want reproduced — 0 means
  "random from the clock".
- **`sim` derives one seed base, then `base + game`.** Passing `0` straight to
  `start_game` per game made the engine reseed from the wall clock once per game,
  so every game in a sub-second run shared one seed and reported identical results
  (e.g. `20-0-0`). `_cmd_sim` now picks `seed` (or the clock when `seed == 0`)
  *once* and offsets it per game, so `sim N bots 0` varies between games while a
  non-zero seed stays reproducible.
- **`json` mode is a pure read, not a second engine.** `scripts/cli/report.gd`
  (`CliReport.snapshot`) turns a `GameState` into a JSON-safe Dictionary
  (dict/array/string/int/float/bool only, never an `Object`) and mutates nothing.
  `cli.gd` prints one compact `JSON.stringify` line per game command
  (`JSON_COMMANDS`) *after* its human output, so prose stays byte-identical when
  off; agents read the last JSON line. New game commands go in `JSON_COMMANDS`;
  meta commands (`help`, `json`, `sim`, quit) never emit. Keep `snapshot` side-
  effect free and add any new field as JSON-safe data only.
- **GUT is vendored.** Update it by replacing the contents of `addons/gut/`, not
  by adding a submodule. Version must match the engine, or the addon fails to
  load and every test run dies before your tests:

  | Godot | GUT |
  |-------|-----|
  | 4.3 – 4.4 | **9.4.0** (this project) |
  | 4.5 | 9.5.0 |
  | 4.6 | 9.6.1 |
  | 4.7 | 9.7.1 |

- **A file that is not named `test_*.gd` is never collected** (e.g.
  `card_test.gd`) — GUT then reports `Tests: 0` and logs "Nothing was run.",
  which is not a pass even though nothing failed. Read the Tests count in the
  summary after adding a file.
- `Deck.draw()` asserts on an empty deck. Long rounds with 8 seats can approach
  the 94-card limit, so `GameState` guards its own draw sites: `hit()` on an
  exhausted deck logs it, passes the turn and returns `card = null`, and Squall
  forces fewer than three draws. A frontend printing `result["card"]` must
  tolerate that null. The assert stays as the invariant for unguarded callers —
  a real reshuffle rule would be a gameplay decision, not a way to silence it.
- The UI builds its whole scene tree in code from one `Control` node, so
  `scenes/main.tscn` edits by the editor can be misleading — the real layout
  lives in `scripts/ui/main.gd`.
- **A `-s` SceneTree script's `_initialize()` runs before the first frame.** A node
  you `root.add_child()` there has *not* had its `_ready()` yet, so reading the
  members `_ready()` builds (anything in `ui_smoke.gd`) fails with `Invalid access
  to property ... on a base object of type 'Nil'`. Do the work from `_process()`,
  and remember that an error thrown there skips your `quit()` — which leaves the
  engine running, i.e. a hanging CI job (the gate's `timeout` is what stops it).
- **`--quit-after <N>` needs N ≥ 1.** `--quit-after 0` never quits. `20` frames is
  enough for `_ready()`, one layout pass and the bot `Timer` to be set up.

## Documentation

- **README.md** — user-facing: rules, how to run, CLI reference.
- **AGENTS.md** (this file) — canonical for agents. Update it when commands,
  layout, versions or the gate change.
- **CLAUDE.md** — must stay exactly `@AGENTS.md`. Never duplicate content there;
  if two agent docs disagree, merge into this file.

## Current Status

MVP complete: rules engine (`scripts/core`), bot opponent (`Bot`), headless
agent-playable CLI (`scripts/cli` + `./overdraw`), GUI (menu, table, log, bot
turns), GUT test suite (59 tests), a GDScript parse gate plus a headless GUI
smoke (`tools/check.sh` + `scripts/tools/ui_smoke.gd`) and GitHub Actions CI
(`.github/workflows/ci.yml`, also runnable by hand via `workflow_dispatch`).
Known gaps: single-device local play only (no networking), placeholder art, no
exported builds; the GUI smoke presses handlers but does not check pixels.

## Commit & PR Guidelines

- Short, conventional-ish subjects: `feat: squall stops on bust`,
  `fix: turn order after a banked seat`, `test: overdraw scoring`, `docs:`,
  `chore:`. Optional body explaining *why*.
- One logical part per commit/PR; keep engine changes and their test changes
  together, UI-only changes separate.
- Run `tools/check.sh` before committing or pushing; do not push a red gate.
- **No AI attribution** — no `Co-Authored-By:` trailers, no "Generated with …"
  lines.

## Security

- No secrets in the repo, ever. `.gitignore` already excludes `.env`, `.env.*`
  (except `.env.example`), `*.pem` and `*.key`; pre-commit also runs
  `detect-private-key`.
- Nothing here is a network service: the game runs offline, the CLI runs only
  local code. Do not add telemetry, remote asset downloads or third-party
  addons without a review — addons are vendored source that ships with the game.
- CI runs on `ubuntu-latest` with a pinned Godot 4.3 download URL, and runs only
  `tools/check.sh`. Do not add secrets or push-triggered deployments to it.

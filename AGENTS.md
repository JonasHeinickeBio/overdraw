# AGENTS.md — Overdraw

Canonical guide for agents working in this repo. `CLAUDE.md` is only an import of
this file; README.md is the human-facing doc. **This is a Godot 4.8 / GDScript
project — there is no Python here**, so the usual ruff/mypy/pytest gates do not
apply. The equivalent gates are in `tools/check.sh`.

## Quick Start / Essential Commands

The Godot binary location is machine-specific. Point at it once:

```bash
export GODOT=/path/to/Godot_v4.8-stable_linux.x86_64   # 4.8 standard build
# or put it on PATH as `godot` (the wrapper also accepts `godot4`)
```

One-time, on a fresh clone (nothing else works before it — see Common Pitfalls):

```bash
godot --headless --editor --quit --path .   # imports the project, generates the
                                            # .godot/ class_name cache
```

Then:

```bash
tools/check.sh                # THE gate: import, parse, GUT, GUI boot, GUI drive,
                              #            RULES.md citations.
godot --headless --path . -s res://addons/gut/gut_cmdln.gd \
  -gdir=res://tests -ginclude_subdirs -gexit       # tests only
godot --headless --path . --quit-after 20          # GUI boot smoke (20 frames)
godot --headless --path . -s res://scripts/tools/ui_smoke.gd  # UI drive smoke
python3 tools/citecheck.py -v # RULES.md citations only, with how each one was checked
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

- **Engine:** Godot **4.8** (`config/features=PackedStringArray("4.8")`), renderer
  `gl_compatibility`, main scene `res://scenes/main.tscn`, window 1280×720 with
  `canvas_items` stretch.
- **Language:** GDScript only. No C#, no shaders, no addons of our own.
- **Tests:** [GUT](https://github.com/bitwes/Gut) **9.7.1**, vendored in
  `addons/gut/` — **not** a submodule. The vendored GUT major tracks the engine
  major: 9.7.1 is the release for Godot 4.8, and it does not parse on older
  engines, so engine and GUT move together (see the pairing table under Common
  Pitfalls).
- **Determinism:** `GameState.start_game(names, seed)` seeds a
  `RandomNumberGenerator`; the same seed plus the same command sequence always
  produces the same game. Seed `0` means "take the clock" and is *not*
  reproducible — never use it in a test.
- **Two frontends, one engine:** the Godot UI (`scripts/ui/main.gd`) and the
  headless CLI both drive the same `GameState`; the CLI exists so agents can play
  the game end-to-end without a display, including inside a shipped binary with no
  engine installed. The CLI's command engine is `scripts/cli/cli_session.gd`
  (`class_name CliSession extends RefCounted` — the command table, the one-shot
  splitter, dispatch and the bot drivers); it *returns* its text and never prints,
  so two printers can mount it: `scripts/cli/cli.gd` (the dev route, an
  `extends SceneTree` script run with `-s`, which is what `./overdraw` execs) and
  `scripts/cli/cli_runner.gd` (the native route: `main.gd`'s `_ready` adds it
  instead of building the interface when an exported binary is given
  `++ --cmd` / `++ --cli`). Same commands, same bytes, either way.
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
scripts/cli/    the headless CLI: cli_session.gd (CliSession — the command engine:
                  table, splitter, dispatch, bot drivers; RefCounted, returns text
                  and never prints) + cli.gd (dev printer, SceneTree script for -s)
                  + cli_runner.gd (native printer for exported builds)
                  + report.gd (CliReport — the json snapshot)
scripts/ui/     Godot frontend (Control script that builds its own scene tree in code;
                scenes/main.tscn is a one-node shell on purpose)
scripts/tools/  dev/gate helpers, not gameplay code (ui_smoke.gd drives the UI
                  headlessly; capture_shots.gd re-renders the README screenshots,
                  which needs a display — see Common Pitfalls)
tests/          GUT test scripts
tools/check.sh  the quality gate (import, parse, GUT, GUI boot, GUI drive, cites)
tools/citecheck.py
              stage 6: re-verifies every docs/RULES.md `file:line` against the code
overdraw        bash wrapper around `godot --headless -s res://scripts/cli/cli.gd --`
```

Seat naming is a working convention, not cosmetics: `main.gd bot_named()` is the
contract — a seat is bot-driven exactly when its name starts with `Bot` — and
`main.gd seat_names(total, humans)` is what produces the names. Bots are numbered
from **1** and *counted*, not read off the seat index (`Bot 1..N`), which is how
the CLI names them too (`cli_session.gd` `_cmd_new`: `Human 1..N`, `Bot 1..N`).
With one local human the UI names that seat `You`; as soon as the menu's
**Humans** control asks for two or more, the human seats are `Player 1..h` and
`You` is not used at all. A table with `humans >= 2` is pass-and-play: the only
hand on screen is the one belonging to the human holding the device, and every
change of hands stops at a "Pass to Player N — press READY" gate before that
player's turn is drawn.

Two more UI contracts a change has to keep. The menu's five settings (Players,
Humans, Seed, Sound, Colorblind) are all `main.gd` persists: written at START to
`user://overdraw.cfg`, read back at `_ready()`, and an unreadable or unusable file
falls back to the built defaults without printing anything (a `ConfigFile` parse error
on stderr fails the gate's GUI stages). Any driver that instantiates the scene — a
test, `ui_smoke`, `capture_shots` — has to inject `settings_path` before `add_child()`,
or it reads the player's own file and writes its test values into it. And the keyboard —
Space draws, Enter takes whatever the screen is offering — reaches the engine only by
calling the same `_on_*` handler its button is wired to, so the pass-gate guard inside
those handlers covers a key press too; `_key_is_taken()` stands the layer down when a
focused control has to answer the press itself, which is why the four table buttons are
built `FOCUS_NONE` (`_big_button`): a clicked button keeps the focus, and Enter would
otherwise answer with the HIT that was just clicked. `docs/RULES.md §12` is the rule
version of both.
`ui_smoke.gd` asserts the `You` / `Bot 1..N` spelling and
`tests/test_hotseat_ui.gd` pins `seat_names()` and `bot_named()`, so the two
frontends cannot drift apart silently.

Both frontends consume `GameState` and nothing else. Rule changes go in
`scripts/core`, never in the UI or CLI. The engine never calls into a frontend;
frontends read public state (`players`, `phase`, `current`, `deck`, `log`,
`pending_action`, `winner`) and call `hit()`, `stay()`, `use_action_on(i)`,
`discard_action()`, `next_round()`.

## Environment

- **No secrets, nothing to configure.** No API keys, no `.env`, no network access
  at runtime. `.gitignore` blocks `.env*`, `*.pem`, `*.key`, `.godot/`, `build/`,
  `dist/`. `export_presets.cfg` is **not** ignored: it is committed as the single
  source of truth for the three release presets and the release job exports
  straight from it, so a preset change is a reviewed diff — but the editor's Export
  tab can rewrite it, so never commit churn you did not export and test
  (`docs/BUILD.md`).
- The only machine-specific fact is where the Godot binary lives → `$GODOT`
  (honoured by both `overdraw` and `tools/check.sh`), else `godot`/`godot4` on
  `PATH`.
- If you use direnv, a `.envrc` with `export GODOT=...` is fine; `.direnv/` is
  ignored.

## Testing

Gate: `tools/check.sh` — six stages, non-zero on the first failure:
`import` → `--check-only` per `.gd` file → GUT → **headless GUI boot**
(`--headless --quit-after 20`, the real main scene) → **headless UI drive**
(`-s res://scripts/tools/ui_smoke.gd`) → **rulebook citations**
(`python3 tools/citecheck.py`, stdlib only, no engine).

GUT no longer stops at `scripts/core`: `tests/test_hotseat_ui.gd` preloads
`scripts/ui/main.gd` and pins its static seat functions, and
`tests/test_ui_picking.gd` instantiates `scenes/main.tscn` and clicks it for
real (see below). The last two stages still earn their place: they run the real
main scene as the engine's own `main_scene`, and drive the whole handler
sequence in one process, which no GUT script does.

No stage can trust the exit code alone: Godot exits **0** even when a script threw
at runtime (measured on 4.3.stable and 4.8.stable). So stages 3 to 6 all gate on
the run's output (stage 6 requires its `PASS:` line, not just a zero), and 3, 4
and 5 run under `timeout` (a script error that skips a
SceneTree script's `quit()` leaves the engine running forever; a newer GUT on an
older engine does not even fail fast — it hangs). Stage 3 tees the GUT run to a log
and fails on any `SCRIPT ERROR`, `USER ERROR` or `Parse Error` line except two
allowlisted shapes: the engine's exit-time RID-leak report (shared with stages 4
and 5, see below), and `addons/gut/gut_loader.gd:35`'s `Nil`-to-`bool` `SCRIPT
ERROR` — but only on engines ≥ 4.6 (the gate asks `godot --version`; an unparsable
version means strict). That second entry is a guard for a *mismatched* pairing: GUT
9.4.0 read the `debug/gdscript/warnings/exclude_addons` setting that Godot 4.6
removed, so old GUT on a new engine logs it once per run and still exits 0 (see
`docs/BUILD.md`). It does **not** fire on this project's pinned pair: vendored GUT
9.7.1 on Godot 4.8 reads the newer per-directory include/exclude API instead, so
stage 3 filters **zero** lines — that pairing rule (the vendored GUT major tracks
the engine major) is why the bump moved both at once. The tee is only for that
grep: the run still streams, so stage 3 prints GUT's own summary.

The one accepted exception for the RID-leak report, in all three output-gated
stages, is the engine's own exit-time resource-leak line,
`ERROR: N RID allocations of type … were leaked at exit.` — a clean boot of this
project prints exactly three such lines (dummy renderer textures, shaped text
data, fonts). They come from the headless teardown, not from Overdraw, so the
gate filters that single line shape and nothing else, and prints how many it
filtered. `WARNING: … leaked` lines are not gated at all. To see what a run
really printed, run the stage by hand (see Quick Start).

Stage 6 is the only gate that reads documentation, and the only one that needs
Python (any `python3` on PATH; no package, no venv, nothing to install). A
`docs/RULES.md` citation claims what the code at those lines says, so the stage
checks content, never arithmetic: the range has to resolve and delimit real code;
the symbol or fragment the rulebook quotes next to it has to be there; and the
bytes the range held at the last revision the rulebook was re-derived at have to
still be there. Each of those catches what the others cannot — a wrong number
edited in by hand is caught by the quote, a file that gained lines above a cite is
caught by the drift, and a range left straddling a blank line is caught by the
shape check. `--baseline N` exists to account for a broken cite that cannot be
fixed in the rulebook, and it refuses to run unless `N` equals the number of cites
listed in `BASELINE_EXCEPTIONS` in the script, so an exception has to be a
reviewed line of code, not a flag. On a shallow checkout (CI's `actions/checkout`
default) the drift half has no history to compare against, announces itself off,
and the other three checks are what runs.

`scripts/tools/ui_smoke.gd` presses the buttons for you: START (and the seat
names it produces), the menu's "How to play" rules card, HIT, STAY, NEXT ROUND, an
Anchor target, a Squall drop, and the bot timer's callback, on a fixed seed and
with the deck stacked where a specific card is needed. It prints `UI_SMOKE_OK`
plus a check count (the live number `tools/check.sh` stage 5 shows), or
`UI_SMOKE_FAIL: <what>` and
exit 1. Keep
it in sync when you rename a UI handler — it calls those handlers by name on
purpose, because that is what lets one headless run cover the whole table. What
it does *not* do is deliver a click: driving handlers directly never asks
whether the on-screen control would have received the event, which is exactly
how #20 shipped. So it also asserts the layer toggles at their own roots
(`menu.visible`, `table_root.visible`, the inner `table` visible in the tree),
and reads the live opponents row (`_opponents_listed()`) in both TURN and
ACTION_PENDING — the gate for the acting seat being drawn twice. Since #36 the
rules step proves the same way: after `_show_rules()` it asserts the rules card is
`is_visible_in_tree()` with no hidden ancestor (not merely that some label holds a
string — the pre-#36 version wrote into `message_label`, which lives in the hidden
table layer and painted zero pixels), that showing it does not uncover the table,
and that Close returns to the menu. Real mouse
picking lives in `tests/test_ui_picking.gd`: five tests that resize the headless
Window to 1280x720, instantiate the main scene, and push `InputEventMouseButton`
press+release through `get_tree().root.push_input`, so the engine's own hit-test
decides — including a negative control that rebuilds the broken tree and asserts
the click lands nowhere.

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
  -ginclude_subdirs`). `-gselect=scoring` is not one of those forms: it filters
  script names inside the directories it was already given, so it needs `-gdir`
  with it, and alone it collects nothing and aborts. Add `-gh` to any GUT
  invocation to print the full option list; unknown `-g…` flags abort with
  `Unknown arguments:` and exit 1. GUT also reads `res://.gutconfig.json` when it
  exists (pass `-gconfig=` to ignore it); a command-line `-gdir` replaces its
  `dirs` rather than adding to them, so the pin wins over any config file.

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

- **Moving lines breaks the rulebook, silently.** Every `file:line` in
  `docs/RULES.md` is a claim about the code at that range, and inserting or
  deleting a line in a cited file breaks it while every test still passes —
  nothing else in the gate reads the rulebook. Re-derive the affected citations in
  the same PR that moved the code: run `python3 tools/citecheck.py -v` (stage 6
  does it too), open each STALE line it reports, and fix the range to where the
  content actually is now, not by adding the offset — the report's own
  "is now at :N-M" is the answer, and the quote next to the cite tells you whether
  the range it names is still the one the sentence means. Bare `§n` cross-references
  and bare file names in the rulebook are checked too, so renumbering a section or
  renaming a file cannot leave a dangling pointer behind.
- **Stage 6 goes falsely red until the rulebook commit lands.** The drift layer
  (`tools/citecheck.py:271-282`; `drift_problem` at `tools/citecheck.py:626-676`)
  checks each cite against the code at the newest commit touching `docs/RULES.md`, not
  the working tree — so after moving code and re-deriving the cites, every cite below
  the change reads `STALE … the code cited here is now at :N` until `docs/RULES.md` is
  committed. Judge a band on its merits only after that commit: ignore the `why` lines
  saying `the code cited here is now at` (the drift layer) — quote and shape checks
  read the working tree.
- **First run must import.** On a fresh clone (or after a `rm -rf .godot`) every
  `class_name` reference fails to parse — `GameState`, `Card`, `Deck` are unknown
  identifiers until `godot --headless --editor --quit --path .` has written
  `.godot/global_script_class_cache.cfg`. Symptom: `Parse Error: Identifier
  "GameState" not declared in the current scope`, and GUT says it outright:
  "Some GUT class_names have not been imported. Please restart the Editor or run
  godot --headless --import". `godot --headless --import --path .` is the
  dedicated spelling of the same thing. Run the import, then retry. The same
  import is what creates each `*.gd`'s `*.uid` sidecar (see the next bullet).
- **A PR that adds a `.gd` file must run the 4.8 import and commit the generated
  `*.gd.uid` sidecar.** Godot 4.4+ writes one `*.uid` next to every script on the
  first import and this project commits them — `.gitignore` covers only `.godot/`,
  never `*.uid`. A script authored on a pre-4.4 base has no sidecar, so the next
  4.8 import (local or CI) leaves it untracked, `git status` goes dirty, and the
  `docs/BUILD.md` "check.sh leaves `git status` clean" claim rots; that is how
  `tests/test_cli_discard_marker.gd` arrived in #37. So:
  `godot --headless --editor --quit --path .`, then `git add` the new `*.uid`
  (plus any rewritten `*.import`) before opening the PR.
- **Do not add node dependencies to `scripts/core`.** No `Node`, no `preload` of
  scenes, no `Engine.get_main_loop()`. The moment the engine needs a scene tree,
  the CLI and the tests stop being trustworthy.
- **An exported binary ignores `-s, --script` from Godot 4.6 up.** The engine's
  own availability legend demotes the flag to editor-only in 4.6 (official export
  templates are not built with `disable_path_overrides=false`), so
  `./overdraw.x86_64 --headless -s res://scripts/cli/cli.gd -- cmd …` does not
  error — it runs `run/main_scene` instead and never exits. Measured on the
  then-single `cli.gd`: 4.3 export templates run it (exit 0, prints the round),
  4.8 templates hang 25/25 runs; it burned 1h11m of CI before it was pinned down.
  So never put `-s` behind an exported binary, and keep `timeout` on every smoke
  command so a hang goes red in seconds. No workaround is needed any more either:
  the CLI is now served *by* `run/main_scene`, so a shipped binary drives it with
  no engine install — `./overdraw.x86_64 --headless ++ --cmd "new 1 2 42" --cmd
  status`, or a whole session piped to `./overdraw.x86_64 --headless ++ --cli`.
  `++` is what starts the user-argument list (`OS.get_cmdline_user_args()`), and
  `--headless` is required wherever there is no display, because an export creates
  its window before any script runs. Two behaviours differ from the `./overdraw`
  wrapper on purpose: the exported route exits 1 when a command failed
  (`CliSession.failed`) or nothing was given, where the wrapper has always exited 0
  — the published contract; and a Web build gets no argv and no stdin at all, so
  the CLI stays a native-export feature. Full write-up: "Running it" in
  `docs/BUILD.md`.
- **The CLI only sees arguments after `--`.** `overdraw` passes them correctly;
  if you call `godot -s res://scripts/cli/cli.gd` by hand, put user args after
  `--` or they are parsed as engine flags. In `cmd` mode the arguments are
  flattened and re-grouped by command arity (`ARG_MAX`, narrowed by `NUMERIC_ARGS`
  and `ARG_WORDS` in `cli_session.gd`), so the *shell's* quoting carries no
  meaning: `cmd "new 1 2 42" "hit"`, `cmd "new 1 2 42 hit"` and
  `cmd new 1 2 42 hit` all run the same two commands, and an argument that is
  also a command word survives (`action drop` is one command). A slot that only
  accepts `on`/`off` (`json`) or a profile word, a profile letter, `csv`, `jsonl`
  and `--runs` (`matchup`, both via `ARG_WORDS`) is why a bare `json` in the middle
  of a `cmd` line does not eat the command after it; `sim`'s seats slot takes a
  profile letters word (`rbcr`) or a glued count-and-pattern (`5rb`) as well as an
  integer, and any short word there stays with `sim` (`_is_profile_token`) so the
  command can refuse a typo with one usage error instead of the line breaking in
  two. What does carry meaning is a double-quoted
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
- **A visible full-screen container eats every click below it.** Godot's hit-test
  (`Viewport::_gui_find_control_at_pos`, 4.3) returns the topmost sibling that is
  visible, contains the point and is *not* `MOUSE_FILTER_IGNORE` — a `Container`'s
  default `MOUSE_FILTER_PASS` still counts as a hit. So toggling a layer with
  `set_anchors_and_offsets_preset(PRESET_FULL_RECT)` has to hide that node itself
  (`table_root`), never only its inner content child (`table`): the parent stays
  visible, covers the window and, being a root child drawn above the menu, wins
  every pick. That was issue #20 (menu dead in the shipped Web build). Set
  `mouse_filter = MOUSE_FILTER_IGNORE` on such a layer as well — it does not
  disable its own children — and prove any change to it with
  `tests/test_ui_picking.gd`, which resizes the headless Window to 1280x720 and
  clicks through `push_input`. Handler-pressing checks cannot see this class of bug.
- **`sim` derives one seed base, then `base + game`.** Passing `0` straight to
  `start_game` per game made the engine reseed from the wall clock once per game,
  so every game in a sub-second run shared one seed and reported identical results
  (e.g. `20-0-0`). `_cmd_sim` now picks `seed` (or the clock when `seed == 0`)
  *once* and offsets it per game, so `sim N bots 0` varies between games while a
  positive seed stays reproducible. A **negative** seed is refused by both batched
  commands, not clamped: counting up from below zero crosses the `0` the engine
  treats as random, which would leave the report printing one seed and replaying
  another. `_cmd_matchup` batches the same way (one base,
  `base + game`), and hands each game its two seat profiles by parity, so a seeded
  head-to-head replays byte for byte and neither profile keeps the first-to-act seat.
- **`json` mode is a pure read, not a second engine.** `scripts/cli/report.gd`
  (`CliReport.snapshot`) turns a `GameState` into a JSON-safe Dictionary
  (dict/array/string/int/float/bool only, never an `Object`) and mutates nothing.
  `cli_session.gd` emits one compact `JSON.stringify` line per game command
  (`JSON_COMMANDS`) *after* that command's human output, which the printer prints
  verbatim, so prose stays byte-identical when off; agents read the last JSON
  line. New game commands go in `JSON_COMMANDS`; meta commands (`help`, `json`,
  `sim`, `matchup`, quit) never emit — `matchup` runs its own games, so there is no
  session state to snapshot. Keep `snapshot` side-effect free and add any new field
  as JSON-safe data only.
- **GUT is vendored.** Update it by replacing the contents of `addons/gut/`, not
  by adding a submodule. The vendored GUT major tracks the engine major; if they
  drift the addon fails to load (a newer GUT does not even parse on an older
  engine) and every test run dies before your tests:

  | Godot | GUT |
  |-------|-----|
  | 4.3 – 4.4 | 9.4.0 |
  | 4.5 | 9.5.0 |
  | 4.6 | 9.6.1 |
  | 4.7 | 9.7.1 |
  | 4.8 | **9.7.1** (this project) |

  Measured on the 2026-12-29 compat spike (full `tools/check.sh`, see
  `docs/BUILD.md`): 9.4.0 also *ran* this suite on 4.5–4.8 because it contains no
  `double()`/`stub()`/`spy()` calls (the 4.5 vararg change never fires), but it is
  unsupported past 4.4 and, from 4.6 up, logs the `exclude_addons` `SCRIPT ERROR`
  that the 9.7.1 loader no longer produces. Do not generalise that to future tests.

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
- **A MarginContainer puts every child at the same rect** — it is a frame, not a
  stacker. Five rows added straight to one overlap in a single minimum-height band
  and no size flag rescues them; that was `main.gd`'s table until the rows got one
  `VBoxContainer` between them and the margin (`_build_table`). Containers only
  honour `size_flags_vertical` on their *own* children, so a row that must grow has
  to sit in a real BoxContainer. The headless gate cannot see a broken layout (it
  asserts no pixels), so `scripts/tools/capture_shots.gd` now fails the capture if
  the rows stop stacking one below the other.
- **Godot 4.3 can blame the wrong line for a bad quote inside an array literal.** A
  mismatched `"` in one element of a `const A = [...]` comes back as
  `Parse Error: Expected closing "]"` pointing *past* the real culprit. When a parse
  error makes no sense, bisect the literal (cut elements out and re-run
  `--check-only`) before trusting the reported line.
- **GDScript has no adjacent-string-literal concatenation.** `"a" "b"` is a parse
  error, not `"ab"`: join with `+`, and use `\n` inside one literal for a long line.
  (The C/Python habit is what produces the misleading error just above.)
- **A `-s` driver cannot infer types from untyped UI members.** `main.gd` has no
  `class_name`, so `var label := ui.message_label` dies with "Cannot infer the type
  of 'label' variable" — write the type (`var label: Label = ui.message_label`) or
  touch the member directly through the untyped value. The same applies to
  `for child in ui.table.get_children()`: cast to `Control` before using
  `get_global_rect()`, and say `as Control` on `get_parent()`.
- **`--headless` draws nothing.** A headless run uses the `RendererDummy` backend,
  so `--write-movie`, `SubViewport` and window readback all give zero pixels while
  still exiting 0 — do not chase it, screenshot capture needs an X display:
  `Xvfb :78 -screen 0 1280x720x24 &` then `DISPLAY=:78 godot --path . -s
  res://scripts/tools/capture_shots.gd` (`Xvfb` is not on `PATH` here; a working
  copy sits in the kf6-core24 snap, and on this box `xvfb-run` exported `DISPLAY`
  but left Godot unable to connect to it, so start the server by hand). Start it on
  a display nobody holds: a leftover `/tmp/.78-lock` makes the new server die with
  "Server is already active for display 78", and the owner may be another worker's
  live Xvfb, so pick the next free number instead of killing it. Kill your own when
  done, by the PID you recorded from `$!` — never `pkill -f "Xvfb :78"`, whose
  pattern also matches the shell that runs it.

## Documentation

- **README.md** — user-facing: rules, how to run, CLI reference.
- **docs/RULES.md** — the full rulebook: every edge case and worked example, cited
  to `file:line` in `scripts/core` (plus `scripts/cli/cli_session.gd` and
  `scripts/ui/main.gd` where a limit lives in a frontend). It outranks the README's
  short summary wherever the wording differs, so link it instead of restating it —
  and update it with any rule change. Cite the **content**, in the form the
  rulebook's own sentence can be read against it: quote the symbol or the line you
  point at, because `tools/citecheck.py` uses exactly that to verify the range, and
  a cite with nothing quoted next to it is verified only against drift. Any range
  you add has to open and close on real code (not a blank line, not halfway down a
  comment block), and after moving code in a cited file, re-derive the cites in the
  same PR — stage 6 fails otherwise. Prefer a section cross-reference (`§4.3`) or a
  symbol name over a bare line range when the rule, not the code, is the point;
  nothing outside this repository may be cited in `file:line` form, since the
  checker can only resolve what is in the tree.
- **docs/BUILD.md** — how to build an exported binary (the export presets are
  committed in `export_presets.cfg`, which is what the release job exports from).
- **docs/images/** — the README screenshots. `.gdignore` keeps them out of the
  import pass and the exported build; `scripts/tools/capture_shots.gd` regenerates
  them, which needs a display (see Common Pitfalls). It writes `$SHOTS_OUT`
  (default `/tmp/opencode/shots/out`) as `1_menu.png` … `5_hotseat_ready.png` and
  prints `SHOTS_OK`, or `SHOTS_FAIL: <what>` when a table row has no height, rows
  overlap, or a frame came back with no pixels; commit them here renamed
  `01-main-menu.png` … `05-hotseat-ready.png`, the names the README links.
  **Byte stability is a within-environment claim, not a cross-day one.** At a given
  revision, runs in one render environment reproduce the same PNGs (the 2026-12-30
  capture double-ran byte-identical across all five), so inside that run-pair a
  re-capture that fixed one defect leaves the other four `cmp`-identical. Across
  days that expectation is false: the host's font and anti-aliasing state moved
  between 2026-12-29 and 2026-12-30, and re-shooting frames the UI code had not
  touched at all came back differing by thousands of pixels with the code-driven
  pixel-delta at `(0, 0)` — environment drift, not a rendering of new work. So the
  set has one baseline and it is the run it came from: recapture **all five** shots
  from one double-run, commit them together, and put the five md5s in the commit
  message, rather than replacing one frame against an older environment.
- **AGENTS.md** (this file) — canonical for agents. Update it when commands,
  layout, versions or the gate change. It deliberately carries **no test, assert
  or file counts**: the live suite size moves with every merged PR and quoting it
  here has already drifted repeatedly, so this file points at README's Testing
  section and at `tools/check.sh` (stage 3 prints the live count) instead of a
  number. Don't reintroduce counts here.
- **CLAUDE.md** — must stay exactly `@AGENTS.md`. Never duplicate content there;
  if two agent docs disagree, merge into this file.

## Current Status

MVP complete: the rules engine (`scripts/core`), the bot opponent (`Bot`), the
headless agent-playable CLI (`scripts/cli` + `./overdraw`), the GUI (menu with a
Humans control, table, log, bot turns, local pass-and-play for 2-4 humans behind a
READY gate), a GUT suite (current counts: README's Testing section, or run
`tools/check.sh` — stage 3 prints the live count, and it grows with
every PR), a GDScript parse gate, a headless GUI smoke (`tools/check.sh` +
`scripts/tools/ui_smoke.gd`) and a citation gate for the rulebook
(`tools/citecheck.py`, stage 6), GitHub Actions CI (`.github/workflows/ci.yml`, also
runnable by hand via `workflow_dispatch`), a tagged release workflow exporting both
a Linux x86_64 binary and a WebAssembly build (`.github/workflows/release.yml`):
`v0.1.0` shipped the Linux binary, `v0.1.1` added the Web build, `v0.1.2` fixed
the swallowed menu clicks of issue #20, and **`v0.2.0`** (current) moved the
project to Godot 4.8 + vendored GUT 9.7.1 (both assets with sha256 sidecars); the
full rulebook (`docs/RULES.md`) and real
gameplay screenshots in the README.
Known gaps: single-device local play only (no networking), placeholder art, and no
pixel check in CI — the GUI smoke presses handlers without looking at the screen,
and the capture tool that would catch a visual regression is not a gate.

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
- CI runs on `ubuntu-latest` with a pinned Godot 4.8 download URL. Its one gate is
  `tools/check.sh`, run as `./tools/check.sh | tee /tmp/overdraw-check.log` under an
  explicit `set -o pipefail` — GitHub's default shell does not enable pipefail, so
  without it a failing gate would report the exit status of `tee` rather than its
  own. Stage 6 of that gate runs `tools/citecheck.py` with `-v`, so the log already
  carries the citation layer-coverage line; the step then greps it for `drift layer
  on`, failing the job when the checkout lost the history that layer needs
  (`fetch-depth: 0`). Do not add secrets or push-triggered deployments to it.

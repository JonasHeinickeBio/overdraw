# Overdraw

▶ Play in the browser: <https://jonasheinickebio.github.io/overdraw/>

A push-your-luck card game, built in Godot 4.8 with GDScript. You collect
number cards and try to hold as many *different* values as you can before you
draw a duplicate and lose the round — bank early and you're safe, bank late and
you're rich, and the first player to 200 points across rounds wins. The project
is built around one idea: the entire rules engine (`scripts/core/`) is a pure,
seeded, node-free state machine, so the same game that renders in the Godot UI
also runs headlessly through a command-line frontend designed to be played
end-to-end by an AI agent or a shell script.

---

## Rules

**Goal.** First player to reach **200 total points** across rounds wins. The
target is checked at the end of each round, and the **highest total** over it wins:
several players can cross 200 in the same round, and seat order only decides an
exact tie.

### Deck composition — 94 cards

| Count | Cards | Copies | Effect |
|------:|-------|--------|--------|
| 79 | number cards | `0` ×1; each `1`–`12` in *N* copies | worth their face value |
| 4 | bonus cards | `+2` ×2, `+6` ×1, `+10` ×1 | added to the round base |
| 2 | multiplier card | `×2` ×2 | doubles the round base |
| 3 | **Anchor** | | force an opponent to bank their round immediately |
| 3 | **Squall** | | force an opponent to draw 3 cards (a bust stops the rest) |
| 3 | **Parachute** | | kept in hand; cancels one bust (one duplicate draw) |

79 + 4 + 2 + 9 = 94. Number 0 is worth nothing but is still a number: it fills one
of the seven unique slots an Overdraw counts. It has exactly one copy in the deck,
though, so no duplicate draw can ever be a `0` — the lowest number that can bust
you is `2`, and only once you are already holding one.

### Round flow

1. **Opening deal.** Every player takes one card. A number or modifier card
   stays in their row; a **Parachute** is held in hand; an **Anchor** or
   **Squall** showing up in the opening deal is discarded (there is no target
   yet).
2. **Turns.** Starting from the dealer seat (which rotates each round), players
   alternate:
   - **HIT** — draw one card. Drawing a number you already hold is a **BUST**:
     you lose everything gathered this round (unless you hold a Parachute,
     which is spent to absorb the duplicate). Drawing **Anchor** or **Squall**
     pauses the turn until you choose a target (`action`) or drop the card
     (`drop`); your turn then continues.
   - **STAY** — bank the round and sit out until the round ends.
   - A HIT always ends the seat's turn — a bust included — except while an
     Anchor or Squall is waiting for a target. If the deck has run out, the
     HIT draws nothing and just passes the turn (no reshuffle mid-round).
   - Reach **7 unique numbers** and you trigger **OVERDRAW**: a flat +15 at
     scoring — and the round continues, you may keep drawing.
3. **Round end.** When no player is left in play, everyone who did not bust
   scores. Then the next round starts with a fresh shuffled deck.

### Scoring

```
round score = (sum of number values + sum of bonus values) × multiplier + 15 × overdraw
```

`multiplier` is 2 when the row holds a `×2` card, otherwise 1. Overdraw
contributes the flat 15 shown above, once per round.

Full rules reference, including every edge case and a worked scoring example:
[`docs/RULES.md`](docs/RULES.md). Where this summary and that document differ in
wording, `docs/RULES.md` and the code are authoritative.

---

## Screenshots

Real frames captured from the running game (see
[`scripts/tools/capture_shots.gd`](scripts/tools/capture_shots.gd) — it needs a
display, so it runs under Xvfb rather than in CI).

| | |
|:--:|:--:|
| ![Main menu](docs/images/01-main-menu.png) | ![Round in progress](docs/images/02-round-table.png) |
| **Main menu** — the Players, Humans, Seed and Sound rows, then START. | **Mid-round table** — rival rows, bust risk, the log, your chips and your round total. |
| ![Action prompt](docs/images/03-action-prompt.png) | ![Hotseat hand-off](docs/images/05-hotseat-ready.png) |
| **Action prompt** — a drawn Anchor waiting for a target: one button per live rival, plus Drop. | **Pass and play** — two humans on one device: the next player's hand stays hidden until they press READY. |
| ![Win banner](docs/images/04-win-banner.png) | |
| **Game over** — the win line over the final scoreboard. | |

---

## How to run

You need [Godot 4.8](https://godotengine.org/download) (standard build, GDScript
is enough). Nothing else to install — the test framework is vendored.

### GUI

```bash
godot --path .          # or open project.godot in the editor and press F5
```

Pick the number of seats (2–8), how many of them are humans sharing this device
(1 = you against bots, which is the default), set a seed (0 = random) and press
**START** — or press Enter, which is START while the menu is showing. Bots play
themselves with a short delay so turns stay readable; "How to play" opens the rules as
a card on the menu, and **Close** puts the menu back. Seats, humans, seed, the
**Sound** switch and the **Colorblind** switch below are kept for the next run, in
`user://overdraw.cfg` (Godot's per-user data folder: on Linux
`~/.local/share/godot/app_userdata/Overdraw/`). Delete that file to start over from
the defaults; a file that is missing or unreadable uses them by itself.

**Colorblind** is an opt-in palette for the card faces: six of the Okabe-Ito colours,
chosen to stay apart when red and green do not, with a shape drawn in the corner of
every special kind (triangle on a bonus, diamond on the multiplier, square on an
Anchor, disc on a Squall, cross on a Parachute) so that no card is told apart by
colour alone. Number cards keep the plain paper face they have always had — their
digits already say which card they are. The switch is off by default, applies to the
table already in play, and is remembered like the rest of the menu.

At the table, **Space draws** (HIT) and **Enter** does the one thing the screen is
asking for — READY at a hand-off, NEXT ROUND at the end of a round, otherwise bank
(STAY). Both keys call the same handlers the buttons are wired to, so a turn that is
not yours is not yours by keyboard either. No table button holds a key, so Enter after
clicking HIT still means bank rather than "draw again", and a press aimed at the field
you are typing a seed into stays with that field.

Local hotseat (pass-and-play) for 2-4 players: the table shows only the hand of
the player whose turn it is and asks for a READY press every time the device
changes hands; while that hand-off is up, the event log and status line hide the
previous player's card faces too, so the next player cannot read a hand off the
record. Optional UI sound cues (a menu **Sound** switch, off by default)
are synthesised at load, so the game ships no audio files.

### Prebuilt builds

[Releases](https://github.com/JonasHeinickeBio/overdraw/releases) carries two
prebuilt builds: the Linux x86_64 binary, and `overdraw-web-<tag>.zip` — the same
game compiled to WebAssembly. Unzip that one, serve the folder
(`python3 -m http.server`) and open `index.html`. The Linux binary is also the
agent CLI: it takes commands with no Godot install (see
[CLI (headless)](#cli-headless)). [docs/BUILD.md](docs/BUILD.md)
covers how both are made, how to verify them, and what is not wired up yet.

### On a phone

The browser build — [Pages](https://jonasheinickebio.github.io/overdraw/) and the
`overdraw-web-<tag>.zip` on Releases — is set up for touch: the viewport is
locked to the device (no pinch or double-tap zoom), the page cannot be scrolled,
pulled or rubber-banded, and the canvas is sized to the window.

The table is designed at 1280×720 and the game keeps that aspect rather than
stretching it, so a phone held upright gets the whole menu in a short band across
the middle of the screen (measured at 390×844: the canvas is 390×844, the game
draws 390×219 inside it). **Rotate to landscape** and it fills the screen
instead — at 844×390 the table is 693×390.

Those rules are added to the exported `index.html` by the release workflow's
"Patch web shell for phones" step, so a build you export yourself with the
commands in [docs/BUILD.md](docs/BUILD.md) is Godot's stock shell without them.

### CLI (headless)

Two front ends run the same command set: `./overdraw` in a checkout (needs a Godot
install), and the release binary on its own (needs nothing). Both print the same
transcript, byte for byte.

```bash
./overdraw                              # stdin session (pipe commands in, or type + Ctrl-D)
GODOT=/path/to/godot ./overdraw         # if godot / godot4 are not on PATH
./overdraw cmd "new 1 2 42" "hit" "stay" # one-shot: run the commands, then exit
./overdraw cmd new 1 2 42 hit stay      # same thing, unquoted
printf 'new 1 2 42\nautoall\n' | ./overdraw   # scripted, via stdin
```

The wrapper resolves the binary in this order: `$GODOT`, then `godot`, then
`godot4` on `PATH`, then runs
`godot --headless --path <repo> -s res://scripts/cli/cli.gd -- <your args>`. The
trailing `--` matters: everything after it reaches `OS.get_cmdline_user_args()`.

The [release binary](docs/BUILD.md) is the same CLI with no engine install — `++`
starts its user-argument list, one `--cmd` per command line, or `--cli` to read
them from stdin:

```bash
./overdraw.x86_64 --headless ++ --cmd "new 1 2 42" --cmd autoall
printf 'new 1 2 42\nautoall\n' | ./overdraw.x86_64 --headless ++ --cli
```

`--headless` is required wherever there is no display: an export opens its window
before any script runs, so the CLI cannot drop to headless by itself. One command
line per `--cmd` (`--cmd=<line>` works too), and the exit status is 1 when any
command failed, so a script can tell a good run from one that printed a complaint.
Everything below — the command table, the quoting rules, `json` mode — is shared by
both front ends.

> In `cmd` mode quoting is optional: a command word starts a new command, so
> `"new 1 2 42" "status"` and `new 1 2 42 status` run the same two commands.
> The words after it are grouped by each command's arguments — `action` takes a
> target (so `action drop` is one command), the number-taking commands accept
> only numbers (`sim` also takes a profile-slot word like `rbcr` or `5rb`, and a word it
> cannot use there is refused by `sim` itself), `json` only `on`/`off` and
> `matchup` its profile words and their letters plus `csv`, `jsonl` and `--runs` (so a
> bare `json` never swallows the command after it). Each `cmd` invocation is its own
> process, so a game never carries over between them; use the piped stdin form
> for a multi-command session.
>
> Inside a command line, `"quotes"` group the words between them into a single
> argument, which is how you reach a seat whose name contains a space:
> `action "Bot 2"`.  Unquoted a name is one word, so `action Bot 2` looks for a
> seat called `Bot` and fails.  In `cmd` mode that means nesting the quotes
> inside one argument, as in `cmd 'action "Bot 2"'`.

### CLI command reference

| Command | Aliases | Description |
|---------|---------|-------------|
| `new <humans> <bots> [seed]` | | Start a game. 1–7 humans, 0–7 bots, 2–8 seats total (defaults `1 2 0`). `seed` 0 or omitted = seeded from the clock, i.e. not reproducible. |
| `status` | | Round number, phase, cards left in the deck, and for every seat: index, name, total score, round status and the cards held. Also shows a pending action and the winner. |
| `hit` | `h` | Current player draws one card and their turn ends (a bust included); prints the card and whether it busted, was saved by a Parachute, triggered Overdraw, or opened a pending action. On an exhausted deck nothing is drawn and the turn just passes. |
| `stay` | `s` | Current player banks the round and sits out. |
| `action <n\|name>` | | Play the pending Anchor/Squall on another active player, by seat index (`status` prints them) or exact name — quote a name that contains a space: `action "Bot 2"`. Without an argument the bot heuristic picks the highest projected score. |
| `drop` | | Discard the pending action instead of playing it. |
| `next` | | Start the next round (only valid at round end). |
| `auto` | | Hand the table to the bots: bot seats play themselves until a human seat is up or the round ends (then `next` resumes). |
| `autoall` | | Bot-play everything, your seats included, rounds advancing automatically, until a winner. |
| `profile <seat> <profile>` | | Play the bot in seat `seat` (its index, or its exact name — quote it: `profile "Bot 2" cautious`) with the given profile — `reckless`, `balanced` or `cautious`, or the letter that names one (`r`, `b`, `c`) — instead of the rotation `new` assigns, from that seat's next decision. Bot seats only; the override belongs to the game, so the next `new` drops it. |
| `matchup <profileA> <profileB> [--runs] <games> [seed] [csv\|jsonl]` | | Play `games` two-player bot-only games with profileA against profileB and report the head-to-head: wins per side (A and B name the order you typed them, not the seat), unfinished games, average rounds, average points per player and the seed used. Each profile slot takes a word or its letter, so `matchup r b 10` is `matchup reckless balanced 10`; a multi-letter token (`rb`) is `sim`'s seats slot, not a profile, and is refused. `games` is 1–200 games per command by default (raised with `--runs`, max 2000, for a longer measurement than three reports; the flag is not a multiplier — one count follows it). The two profiles take the dealer seat on alternate games, so the first-to-act edge cancels out. Games are seeded `seed`, `seed+1`, … so a positive seed replays the report (`0` or omitted runs on the clock; a negative seed is refused because it would cross that `0`). The optional trailing `csv` or `jsonl` also prints one machine-readable line per game (see [Per-game stats export](#per-game-stats-export)), after the report. |
| `sim <games> <bots\|rbc> [seed] [csv\|jsonl]` | | Play `games` bot-only games (1–10000, and games × seats at most 20000 — one command is capped so it cannot run for an hour) and report average rounds, average score and wins per bot. The second slot is a seat count (2–8 — the seats then run the reckless/balanced/cautious rotation), one letter per seat, so `rbcr` is four seats: reckless, balanced, cautious, reckless, or the two glued, a seat count in front of a pattern that cycles across it, so `5rb` is five seats `rbrbr`. A slot that names the seats records the composition in its report (`4 bots (rbcr)`). The optional trailing `csv` or `jsonl` also prints one machine-readable line per game (see [Per-game stats export](#per-game-stats-export)), after the summary. Games are seeded `seed`, `seed+1`, … so a positive seed replays the batch (`0` or omitted runs on the clock; a negative seed is refused). |
| `log [n]` | | Print the last `n` engine log lines (default 15, the engine keeps the last 500). |
| `json [on\|off]` | | Toggle machine-readable output. With it on, every game command also prints one compact JSON object — `{"cmd", "ok", "error", "state"}` — on its own line, after its human output. Bare `json` flips it; off by default. |
| `help` | | The command list. |
| `quit` | `q`, `exit` | Leave the session. |

Every turn prompt also prints the acting player's projected score and bust
probability, so an agent can decide without re-implementing the math.

### Example agent session

```bash
$ ./overdraw cmd new 1 2 42 status hit stay    # or: cmd "new 1 2 42" "status" "hit" "stay"
Game started: Human 1, Bot 1, Bot 2
  -> Human 1's turn (total 0, round 10, bust risk 9%)
--- Round 1 | phase: TURN | deck: 91 left ---
>> [0] Human 1   total=0    in play    round=[10]
   [1] Bot 1     total=0    in play    round=[10]
   [2] Bot 2     total=0    in play    round=[6]
Human 1 drew 5
  -> Bot 1's turn (total 0, round 10, bust risk 9%)
Bot 1 banks 10.
  -> Bot 2's turn (total 0, round 6, bust risk 6%)

$ ./overdraw cmd sim 50 3 7        # or: 50 bot-only games on a fixed seed
sim: 50 games (50 completed), 3 bots — avg 8.6 rounds, avg 173 pts/player
  Bot 1: 23 wins
  Bot 2: 12 wins
  Bot 3: 15 wins
```

The numbers are illustrative (they depend on the deal); the *shape* is the
contract. Every state-changing command prints one outcome line plus a `->` turn
prompt naming the next actor, its projected round score and its bust
probability, and `status` always lists every seat with `>>` marking the actor —
enough for an agent to play without re-implementing the rules.

### Machine-readable output (`json`)

Agents should not have to parse prose. `json on` makes every game command print
one extra line, after its human output: a single-line JSON object
`{"cmd", "ok", "error", "state"}`. `state` is a full machine view of the game
(phase, round, deck size, the retired pile, and, for every seat, its scores, flags and cards);
`ok` is `false` with `error` set when the command was a no-op (no game, wrong
phase, bad target). Read the **last** JSON line of stdout for the state after
your last command. Bare `json` toggles it and `json off` turns it back off.

```bash
$ ./overdraw cmd "new 1 1 7 json on status"
Game started: Human 1, Bot 1
  -> Human 1's turn (total 0, round 1, bust risk 0%)
JSON output: on
--- Round 1 | phase: TURN | deck: 92 left ---
>> [0] Human 1   total=0    in play    round=[1]
   [1] Bot 1     total=0    in play    round=[11]
{"cmd":"status","error":null,"ok":true,"state":{…}}
```

The line above is truncated for reading; expanded (and exactly as the CLI emits
it, minus the wrapping), that `state` is:

```json
{
  "cmd": "status", "ok": true, "error": null,
  "state": {
    "phase": "TURN", "round_number": 1, "deck_size": 92, "retired": [], "current": 0, "winner": -1,
    "players": [
      { "name": "Human 1", "total_score": 0, "active": true, "banked": false,
        "busted": false, "parachute_held": false, "overdraw": false,
        "round_base": 1, "round_score": 1, "projected_score": 1, "bust_probability": 0,
        "round_cards": [ { "kind": "number", "value": 1, "display": "1" } ] },
      { "name": "Bot 1", "total_score": 0, "active": true, "banked": false,
        "busted": false, "parachute_held": false, "overdraw": false,
        "round_base": 11, "round_score": 11, "projected_score": 11,
        "bust_probability": 0.108695652173913,
        "round_cards": [ { "kind": "number", "value": 11, "display": "11" } ] }
    ]
  }
}
```

On stdout the whole object is one line. `state` is `null` before the first `new`.

### Per-game stats export

`sim` is for balance tuning and CI trend tracking, so its summary can be followed
by machine-readable rows, and `matchup` takes the same tail.  A trailing `csv`
prints a `seed,winner,rounds,score_*` table and a trailing `jsonl` prints one JSON
object per game, in both cases **after** the usual human summary (which is always
printed).  Nothing is emitted without the word, and every game in a run is seeded
off one base, so a positive seed makes the rows byte-identical between runs.

Both commands write the same schema — `sim` with one column per seat, `matchup`
with two:

| csv column | jsonl key | meaning |
|------------|-----------|---------|
| `seed` | `seed` | that game's own seed (`seed`, `seed+1`, … — one per game) |
| `winner` | `winner` | the winning seat's 0-based index, `-1` if no game-over was reached |
| `rounds` | `rounds` | rounds that game played |
| `score_<n>` | `scores[n]` | seat `n`'s final total; csv has one column per seat, jsonl one array |
| — | `busts[n]` | per seat: how many rounds it busted in |
| — | `overdraws[n]` | per seat: how many rounds it banked after an Overdraw |
| `profiles` | `profiles` | which profile ran each seat, one letter per seat — `r` reckless, `b` balanced, `c` cautious |

`profiles` is always there and always one letter per seat, so a reader never has to
guess what `winner: 2` meant: an integer seat count records the rotation it played
(`rbc` for three bots), a `sim` letters batch records the table it was given (`rrbc`,
or `5rb`, which is the same rule — the pattern cycles, so that row says `rbrbr`), and
`matchup` records the two sides — which swap every game, so it is the only field
that says who was where.  jsonl keys come out in alphabetical order (that is what
the serializer does), which is why `busts` leads the line.

```bash
$ ./overdraw cmd sim 3 3 7 csv
sim: 3 games (3 completed), 3 bots — avg 9.7 rounds, avg 194 pts/player
  Bot 1: 0 wins
  Bot 2: 0 wins
  Bot 3: 3 wins
seed,winner,rounds,score_0,score_1,score_2,profiles
7,2,9,200,136,207,rbc
8,2,11,205,201,215,rbc
9,2,9,200,174,209,rbc

$ ./overdraw cmd sim 3 3 7 jsonl | tail -1   # the object for the 3rd game
{"busts":[2,3,1],"overdraws":[0,0,0],"profiles":"rbc","rounds":9,"scores":[200,174,209],"seed":9,"winner":2}
```

A batch that names its seats by profile — `rrbc` below, four seats and two of them
reckless — exports the same shape with one more score column, and says so in its own
summary:

```bash
$ ./overdraw cmd sim 2 rrbc 7 csv
sim: 2 games (2 completed), 4 bots (rrbc) — avg 6.5 rounds, avg 153 pts/player
  Bot 1: 0 wins
  Bot 2: 0 wins
  Bot 3: 2 wins
  Bot 4: 0 wins
seed,winner,rounds,score_0,score_1,score_2,score_3,profiles
7,2,8,143,197,207,167,rrbc
8,2,5,104,128,200,76,rrbc
```

`matchup` writes the two-seat version, where the alternating `profiles` column is
what makes a long head-to-head plottable per side:

```bash
$ ./overdraw cmd matchup reckless cautious 5 401 csv
matchup: 5 games (5 completed), A=reckless vs B=cautious — avg 9.8 rounds, avg 181 pts/player
  A (reckless): 2 wins
  B (cautious): 3 wins
  drawn/unfinished: 0
  seat swap: A dealt 3 games, B dealt 2 (odd games flip the sides)
  seed: 401
seed,winner,rounds,score_0,score_1,profiles
401,1,9,153,200,rc
402,1,8,150,207,cr
403,1,11,143,205,rc
404,1,10,155,207,cr
405,1,11,182,209,rc

$ ./overdraw cmd matchup reckless cautious 5 401 jsonl | tail -1   # the last game
{"busts":[5,2],"overdraws":[0,0],"profiles":"rc","rounds":11,"scores":[182,209],"seed":405,"winner":1}
```

---

## Testing

```bash
tools/check.sh
```

That is the whole gate (the game is pure GDScript, so no ruff/mypy/pytest), and
it is six stages: import the project, parse-check every `.gd` file with
`--check-only`, run the GUT suite (which has to stay error-free in its output and
inside a wall-clock budget), boot the GUI headlessly twice — the main scene for
20 frames and the scripted UI-smoke driver `scripts/tools/ui_smoke.gd`, which
calls the handlers the buttons are wired to — and re-verify every `file:line`
citation in `docs/RULES.md` with `tools/citecheck.py`. Non-zero exit on any
failure. Use `GODOT=/path/to/godot tools/check.sh` when the binary is not on
`PATH`.

The GUI steps still earn their place: GUT covers `scripts/core` and drives the UI
too (`tests/test_hotseat_ui.gd` pins the seat naming, `tests/test_ui_picking.gd`
clicks the real scene, `tests/test_ui_settings.gd` the menu's remembered settings),
but only stages 4 and 5 boot `scenes/main.tscn` the way
the engine does, in a process that runs the whole frame loop. Godot exits **0**
even when a script threw at runtime, so those steps also fail on any `ERROR:`,
`SCRIPT ERROR` or `Parse Error` line on stderr — except the engine's own
exit-time `N RID allocations of type … were leaked at exit` reports, which a
clean headless boot prints too and which no project code can prevent (the filter
is that one line shape, nothing else, and the count is echoed on the PASS line).

Tests run under [GUT](https://github.com/bitwes/Gut) 9.7.1, vendored in
`addons/gut/` (no submodule — the vendored GUT tracks the engine, and 9.7.1 is
the release that loads on Godot 4.8). The suite carries no committed count on
purpose: `tools/check.sh` stage 3 prints the live number of tests, asserts and
scripts, and it grows with every PR. GUT only picks up files named `test_*.gd`
under `res://tests`. To run it directly:

```bash
godot --headless --editor --quit --path .      # once, to build the class_name cache
godot --headless --path . -s res://addons/gut/gut_cmdln.gd \
  -gdir=res://tests -ginclude_subdirs -gexit
```

Two of those scripts guard this file rather than the game:
`tests/test_readme_commands.gd` parses the [CLI command reference](#cli-command-reference)
table and the fenced `json` example above and compares them against what
`cli_session.gd`'s `HELP` prints and `CliReport.snapshot()` returns — command words
and aliases, each command's argument slots (including the optional ones, which is
how `sim`'s `csv|jsonl` and `json`'s `on|off` stay documented), and the `state` keys.
Its sister `tests/test_readme_cli.gd` reads that same table through the first
script's own parser and pins the words it advertises to the three surfaces that
decide what the CLI actually runs — `COMMAND_WORDS`, the `match cmd:` arms of
`_handle`, and `ARG_MAX` — then proves the result at runtime by handing each word
to `run_line` and asking whether a handler took it.
Writing a command in one place and not the other fails the gate instead of quietly
misleading whoever reads it first. The transcript both front ends print is guarded
too: `tests/test_cli_session.gd` pins what each command returns, and
`tests/test_cli_runner.gd` pins the argument rule that decides whether an exported
binary shows the game or the CLI.

---

## Project layout

```
overdraw/
├── overdraw                # bash wrapper: launches the headless CLI
├── project.godot           # Godot 4.8 project (main scene: scenes/main.tscn)
├── tools/check.sh          # quality gate: import, parse, GUT, GUI boot, GUI drive, cites
├── addons/gut/             # GUT 9.7.1, vendored
├── scenes/main.tscn        # one Control node; the UI is built in code
├── docs/RULES.md           # full rulebook, cited to the engine
├── docs/images/            # README screenshots (`.gdignore`: not game assets)
├── scripts/
│   ├── core/               # pure rules engine — no nodes, no signals, no I/O
│   │   ├── card.gd         # card data + deck constants (Card)
│   │   ├── deck.gd         # 94-card deck, shuffle/draw (Deck)
│   │   ├── player.gd       # per-player round + total state and scoring (PlayerState)
│   │   ├── game_state.gd   # the state machine: phases, turns, rounds (GameState)
│   │   └── bot.gd          # expected-value push-your-luck AI (Bot)
│   ├── cli/cli_session.gd  # the CLI command engine (returns text; no printing)
│   ├── cli/cli.gd          # dev-route frontend: a `-s` SceneTree printer
│   ├── cli/cli_runner.gd   # exported-binary frontend (native `++ --cmd` route)
│   ├── cli/report.gd       # the `json` mode snapshot (CliReport)
│   ├── tools/ui_smoke.gd   # headless UI driver used by the gate (not gameplay code)
│   ├── tools/capture_shots.gd  # README screenshot generator (needs a display)
│   └── ui/main.gd          # Godot frontend (menu + table, built in code)
└── tests/                  # GUT test scripts (extend GutTest)
```

---

## Development notes

- **Keep the engine pure.** Everything in `scripts/core/` extends `RefCounted`,
  touches no `Node`, no signals, no files and no `print`, and is deterministic
  given the seed passed to `GameState.start_game(names, seed)`. The CLI, the UI
  and the tests only ever *drive and read* `GameState` — that is what makes the
  game scriptable, and it is what makes the tests headless.
- Add a rule change by editing `scripts/core`, then extend the CLI output and the
  tests; the UI reads the same state and needs no parallel implementation.
- `class_name` globals (`Card`, `Deck`, `PlayerState`, `GameState`, `Bot`,
  `CliSession`) only
  resolve after the project has been imported once
  (`godot --headless --editor --quit --path .`). A fresh clone must do that
  before the CLI or tests will run.
- The renderer is `gl_compatibility` and the window uses `canvas_items` stretch,
  so it runs on old GPUs and in CI without a display server.

---

## IP notice

Overdraw is an original game: its name, card names, wording and placeholder art
are original work. It is not affiliated with, endorsed by, or sponsored by any
publisher of any similar game, and it borrows no content from any commercial
product. It is inspired by the push-your-luck card-game genre in general.

## License

[MIT](LICENSE) © 2026 Jonas Heinicke
